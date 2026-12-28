//! Reality-like fallback: неопознанные TLS-соединения прозрачно
//! проксируются на настоящий cover-сайт. До аутентификации сервер не
//! отправляет ни одного своего байта в туннельной ветке.
//!
//! Защита от SSRF/открытого прокси: allowlist SNI, проверка IP,
//! лимиты на соединения/байты/время, TLS alert вместо `malformed`.

use anyhow::{bail, Context, Result};
use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::net::TcpStream;
use tracing::debug;

pub const ALERT_HANDSHAKE_FAILURE: &[u8] = &[0x15, 0x03, 0x03, 0x00, 0x02, 0x02, 0x28];
pub const ALERT_UNRECOGNIZED_NAME: &[u8] = &[0x15, 0x03, 0x03, 0x00, 0x02, 0x02, 0x70];

#[derive(Clone)]
pub struct FallbackCfg {
    /// `host:port` cover-сайта. Может быть доменом.
    pub target: String,
    /// Ожидаемый SNI (для логов/allowlist по умолчанию).
    pub sni: String,
    /// Разрешённые SNI; пустой список — разрешить любой.
    pub allow: Vec<String>,
    /// Идти на IP из SNI, а не на фиксированный target. По умолчанию off.
    pub follow_sni: bool,
    pub max_conns: usize,
    pub idle_secs: u64,
    pub max_bytes: u64,
    pub max_secs: u64,
}

struct ActiveGuard<'a> {
    active: &'a AtomicUsize,
}

impl Drop for ActiveGuard<'_> {
    fn drop(&mut self) {
        self.active.fetch_sub(1, Ordering::Relaxed);
    }
}

/// Проксировать соединение на cover-сайт.
///
/// `first_record` уже прочитан из клиента; остальные байты читаются из
/// `tcp` как есть. Возвращает Ok и после ошибок upstream: зонду не нужно
/// знать, что cover недоступен.
pub async fn serve(
    mut tcp: TcpStream,
    first_record: Vec<u8>,
    sni: Option<String>,
    cfg: &FallbackCfg,
    active: &AtomicUsize,
) -> Result<()> {
    if first_record.is_empty() {
        return Ok(());
    }
    if !sni_allowed(sni.as_deref(), &cfg.allow) {
        debug!(?sni, "fallback: SNI не в allowlist");
        let _ = tcp.write_all(ALERT_UNRECOGNIZED_NAME).await;
        return Ok(());
    }

    if active.fetch_add(1, Ordering::Relaxed) >= cfg.max_conns {
        active.fetch_sub(1, Ordering::Relaxed);
        debug!("fallback: достигнут max_conns");
        return Ok(());
    }
    let _guard = ActiveGuard { active };

    let target = if cfg.follow_sni {
        let Some(sni) = sni.as_deref() else {
            return Ok(());
        };
        match split_host_port(&cfg.target) {
            Ok((_, port)) => format!("{sni}:{port}"),
            Err(_) => return Ok(()),
        }
    } else {
        cfg.target.clone()
    };

    let addr = match resolve_cover(&target, cfg.follow_sni).await {
        Ok(a) => a,
        Err(e) => {
            debug!("fallback: resolve {target}: {e}");
            let _ = tcp.write_all(ALERT_HANDSHAKE_FAILURE).await;
            return Ok(());
        }
    };
    let mut up = match tokio::time::timeout(Duration::from_secs(5), TcpStream::connect(addr)).await {
        Ok(Ok(s)) => s,
        Ok(Err(e)) => {
            debug!("fallback: connect {addr}: {e}");
            let _ = tcp.write_all(ALERT_HANDSHAKE_FAILURE).await;
            return Ok(());
        }
        Err(_) => {
            debug!("fallback: connect timeout {addr}");
            let _ = tcp.write_all(ALERT_HANDSHAKE_FAILURE).await;
            return Ok(());
        }
    };
    up.set_nodelay(true).ok();

    if let Err(e) = tokio::time::timeout(
        Duration::from_secs(5),
        up.write_all(&first_record),
    )
    .await
    {
        debug!("fallback: write CH: {e}");
        return Ok(());
    }

    let (mut cr, mut cw) = tcp.into_split();
    let (mut ur, mut uw) = up.into_split();
    let total = Arc::new(AtomicU64::new(0));
    let idle = Duration::from_secs(cfg.idle_secs.max(1));
    let a = copy_limited(&mut cr, &mut uw, &total, cfg.max_bytes, idle);
    let b = copy_limited(&mut ur, &mut cw, &total, cfg.max_bytes, idle);
    let deadline = tokio::time::Instant::now() + Duration::from_secs(cfg.max_secs.max(1));
    tokio::select! {
        _ = tokio::time::sleep_until(deadline) => {
            debug!("fallback: max_secs");
        }
        _ = async {
            let _ = tokio::join!(a, b);
        } => {}
    }
    Ok(())
}

async fn copy_limited<R, W>(
    r: &mut R,
    w: &mut W,
    total: &AtomicU64,
    max_bytes: u64,
    idle: Duration,
) -> Result<()>
where
    R: AsyncRead + Unpin,
    W: AsyncWrite + Unpin,
{
    let mut buf = vec![0u8; 16 * 1024];
    loop {
        let n = match tokio::time::timeout(idle, r.read(&mut buf)).await {
            Ok(Ok(0)) => break,
            Ok(Ok(n)) => n,
            Ok(Err(e)) => return Err(e.into()),
            Err(_) => break,
        };
        let before = total.fetch_add(n as u64, Ordering::Relaxed);
        if before + n as u64 > max_bytes {
            debug!("fallback: max_bytes");
            break;
        }
        w.write_all(&buf[..n]).await?;
    }
    let _ = w.shutdown().await;
    Ok(())
}

/// Разрешён ли SNI по allowlist. `*.example.com` — только поддомены и
/// сам `example.com`.
pub fn sni_allowed(sni: Option<&str>, allow: &[String]) -> bool {
    if allow.is_empty() {
        return true;
    }
    let Some(sni) = sni else {
        return false;
    };
    let s = sni.trim_end_matches('.').to_ascii_lowercase();
    if s.is_empty() || s.len() > 253 || s.contains('\0') || s.parse::<IpAddr>().is_ok() {
        return false;
    }
    allow.iter().any(|p| {
        let p = p.trim_end_matches('.').to_ascii_lowercase();
        if let Some(suf) = p.strip_prefix("*.") {
            s == suf || s.ends_with(&format!(".{suf}"))
        } else {
            s == p
        }
    })
}

fn split_host_port(target: &str) -> Result<(String, u16)> {
    let (host, port) = if let Some(rest) = target.strip_prefix('[') {
        let (h, p) = rest.split_once(']').context("fallback: [host]")?;
        let p = p.strip_prefix(':').context("fallback: порт")?;
        (h.to_string(), p)
    } else {
        let (h, p) = target.rsplit_once(':').context("fallback: host:port")?;
        (h.to_string(), p)
    };
    let port: u16 = port.parse().context("fallback: порт")?;
    if host.is_empty() {
        bail!("fallback: пустой host");
    }
    Ok((host, port))
}

async fn resolve_cover(target: &str, follow_sni: bool) -> Result<SocketAddr> {
    let (host, port) = split_host_port(target)?;
    if let Ok(ip) = host.parse::<IpAddr>() {
        if follow_sni && crate::udp::is_forbidden_ip(ip) {
            bail!("адрес {ip} запрещён");
        }
        if !follow_sni && !ip.is_loopback() && crate::udp::is_forbidden_ip(ip) {
            bail!("адрес {ip} запрещён");
        }
        return Ok(SocketAddr::new(ip, port));
    }
    let addrs = tokio::time::timeout(
        Duration::from_secs(5),
        tokio::net::lookup_host((host.as_str(), port)),
    )
    .await
    .context("DNS timeout")??;
    let mut v: Vec<SocketAddr> = addrs.collect();
    if v.is_empty() {
        bail!("DNS: пустой ответ");
    }
    for a in &v {
        if crate::udp::is_forbidden_ip(a.ip()) {
            bail!("{host} -> {} запрещён", a.ip());
        }
    }
    Ok(v.iter().find(|a| a.is_ipv4()).copied().unwrap_or(v[0]))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn allowlist() {
        let allow = vec!["www.microsoft.com".to_string(), "*.example.com".to_string()];
        assert!(sni_allowed(Some("www.microsoft.com"), &allow));
        assert!(sni_allowed(Some("WWW.MICROSOFT.COM."), &allow));
        assert!(sni_allowed(Some("a.example.com"), &allow));
        assert!(sni_allowed(Some("example.com"), &allow));
        assert!(!sni_allowed(Some("evil.com"), &allow));
        assert!(!sni_allowed(Some("127.0.0.1"), &allow));
        assert!(!sni_allowed(None, &allow));
        assert!(sni_allowed(Some("anything"), &[]));
    }

    #[tokio::test]
    async fn cover_ip_policy() {
        assert!(resolve_cover("1.1.1.1:443", false).await.is_ok());
        assert!(resolve_cover("10.0.0.1:443", false).await.is_err());
        assert!(resolve_cover("127.0.0.1:8443", false).await.is_ok());
        assert!(resolve_cover("127.0.0.1:8443", true).await.is_err());
    }

    #[test]
    fn host_port() {
        assert_eq!(
            split_host_port("www.microsoft.com:443").unwrap(),
            ("www.microsoft.com".to_string(), 443)
        );
        assert_eq!(
            split_host_port("[::1]:8443").unwrap(),
            ("::1".to_string(), 8443)
        );
        assert!(split_host_port("nohost").is_err());
    }
}
