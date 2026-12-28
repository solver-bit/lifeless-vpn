//! QUIC-транспорт Lifeless v2.
//!
//! TCP-режим мультиплексирует все потоки поверх одного TCP-соединения и
//! страдает от head-of-line blocking. QUIC-режим открывает отдельный
//! двунаправленный stream на каждый SOCKS5-запрос: потеря пакета в одном
//! stream не блокирует остальные.
//!
//! Аутентификация: TLS-сертификат сервера пиннится по BLAKE3-отпечатку
//! (`certfp` в профиле), клиент подтверждает ключ challenge-response'ом на
//! базе `client_auth_key`. Внутри stream после подтверждения идёт обычный
//! TCP-байтовый поток.

use anyhow::{bail, Context, Result};
use bytes::Bytes;
use rustls::pki_types::pem::PemObject;
use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream, UdpSocket};
use tokio::sync::{mpsc, Mutex};
use tracing::{debug, info, warn};

use crate::client::{
    direct_pipe, should_tunnel, socks_handshake, socks_reply, socks_reply_udp, ClientCfg,
};
use crate::config::Profile;
use crate::crypto::{self, KEY_LEN};
use crate::protocol::{decode_addr, encode_addr};
use crate::udp;
use crate::util;

/// Новый ALPN маскируется под HTTP/3; старый оставлен вторым, чтобы уже
/// выданные профили продолжали работать. Сервер выбирает h3, если клиент
/// его предложил.
const ALPN_H3: &[u8] = b"h3";
const ALPN_LEGACY: &[u8] = b"lifeless/2";

fn alpn_protocols() -> Vec<Vec<u8>> {
    vec![ALPN_H3.to_vec(), ALPN_LEGACY.to_vec()]
}
const HELLO: u8 = 0x4c;
const OP_PING: u8 = 0;
const OP_CONNECT: u8 = 1;
const STATUS_OK: u8 = 0;
const STATUS_ERR: u8 = 1;
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(10);
const IDLE_TIMEOUT: Duration = Duration::from_secs(60);

// ---------------------------------------------------------------------------
// Сертификаты и rustls
// ---------------------------------------------------------------------------

#[derive(Debug)]
struct PinnedVerifier {
    fp: [u8; 32],
    supported: rustls::crypto::WebPkiSupportedAlgorithms,
}

impl rustls::client::danger::ServerCertVerifier for PinnedVerifier {
    fn verify_server_cert(
        &self,
        end_entity: &rustls::pki_types::CertificateDer<'_>,
        _intermediates: &[rustls::pki_types::CertificateDer<'_>],
        _server_name: &rustls::pki_types::ServerName<'_>,
        _ocsp_response: &[u8],
        _now: rustls::pki_types::UnixTime,
    ) -> std::result::Result<rustls::client::danger::ServerCertVerified, rustls::Error> {
        if blake3::hash(end_entity.as_ref()).as_bytes() == &self.fp {
            Ok(rustls::client::danger::ServerCertVerified::assertion())
        } else {
            Err(rustls::Error::General(
                "QUIC: отпечаток сертификата не совпал".into(),
            ))
        }
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &rustls::pki_types::CertificateDer<'_>,
        dss: &rustls::DigitallySignedStruct,
    ) -> std::result::Result<rustls::client::danger::HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls12_signature(message, cert, dss, &self.supported)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &rustls::pki_types::CertificateDer<'_>,
        dss: &rustls::DigitallySignedStruct,
    ) -> std::result::Result<rustls::client::danger::HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(message, cert, dss, &self.supported)
    }

    fn supported_verify_schemes(&self) -> Vec<rustls::SignatureScheme> {
        self.supported.supported_schemes()
    }
}

fn crypto_provider() -> Arc<rustls::crypto::CryptoProvider> {
    Arc::new(rustls::crypto::aws_lc_rs::default_provider())
}

fn client_config(fp: [u8; 32]) -> Result<quinn::ClientConfig> {
    let provider = rustls::crypto::aws_lc_rs::default_provider();
    let supported = provider.signature_verification_algorithms;
    let mut cfg = rustls::ClientConfig::builder_with_provider(Arc::new(provider))
        .with_safe_default_protocol_versions()
        .context("rustls: протоколы")?
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(PinnedVerifier { fp, supported }))
        .with_no_client_auth();
    cfg.alpn_protocols = alpn_protocols();

    let crypto = quinn::crypto::rustls::QuicClientConfig::try_from(cfg)
        .context("rustls -> QUIC client")?;
    let mut cc = quinn::ClientConfig::new(Arc::new(crypto));
    let mut tc = quinn::TransportConfig::default();
    tc.keep_alive_interval(Some(Duration::from_secs(10)));
    tc.max_idle_timeout(Some(
        quinn::IdleTimeout::try_from(IDLE_TIMEOUT).context("idle timeout")?,
    ));
    tc.congestion_controller_factory(Arc::new(quinn::congestion::BbrConfig::default()));
    // UDP-релей: QUIC DATAGRAM для игр/VoIP.
    tc.datagram_receive_buffer_size(Some(1 << 20));
    tc.datagram_send_buffer_size(1 << 20);
    cc.transport_config(Arc::new(tc));
    Ok(cc)
}

fn load_certs(path: &Path) -> Result<Vec<rustls::pki_types::CertificateDer<'static>>> {
    let certs = rustls::pki_types::CertificateDer::pem_file_iter(path)
        .with_context(|| format!("сертификат: {}", path.display()))?
        .collect::<std::result::Result<Vec<_>, _>>()
        .context("разбор PEM-сертификата")?;
    if certs.is_empty() {
        bail!("в {} нет сертификата", path.display());
    }
    Ok(certs)
}

fn load_key(path: &Path) -> Result<rustls::pki_types::PrivateKeyDer<'static>> {
    rustls::pki_types::PrivateKeyDer::from_pem_file(path)
        .with_context(|| format!("разбор PEM-ключа: {}", path.display()))
}

fn server_config(cert: &Path, key: &Path) -> Result<quinn::ServerConfig> {
    let certs = load_certs(cert)?;
    let key = load_key(key)?;
    let mut cfg = rustls::ServerConfig::builder_with_provider(crypto_provider())
        .with_safe_default_protocol_versions()
        .context("rustls: протоколы")?
        .with_no_client_auth()
        .with_single_cert(certs, key)
        .context("rustls: сертификат сервера")?;
    cfg.alpn_protocols = alpn_protocols();

    let crypto = quinn::crypto::rustls::QuicServerConfig::try_from(cfg)
        .context("rustls -> QUIC server")?;
    let mut sc = quinn::ServerConfig::with_crypto(Arc::new(crypto));
    let mut tc = quinn::TransportConfig::default();
    tc.keep_alive_interval(Some(Duration::from_secs(10)));
    tc.max_idle_timeout(Some(
        quinn::IdleTimeout::try_from(IDLE_TIMEOUT).context("idle timeout")?,
    ));
    tc.congestion_controller_factory(Arc::new(quinn::congestion::BbrConfig::default()));
    // UDP-релей: QUIC DATAGRAM для игр/VoIP.
    tc.datagram_receive_buffer_size(Some(1 << 20));
    tc.datagram_send_buffer_size(1 << 20);
    sc.transport_config(Arc::new(tc));
    Ok(sc)
}

fn cert_fp(profile: &Profile) -> Result<[u8; 32]> {
    let hex_fp = profile
        .cert_fp
        .as_ref()
        .context("в профиле нет certfp для QUIC")?;
    let raw = hex::decode(hex_fp).context("certfp: не hex")?;
    if raw.len() != 32 {
        bail!("certfp: нужно 32 байта");
    }
    let mut fp = [0u8; 32];
    fp.copy_from_slice(&raw);
    Ok(fp)
}

// ---------------------------------------------------------------------------
// Сервер
// ---------------------------------------------------------------------------

/// Датаграмма от клиента к ассоциации.
struct UdpIn {
    host: String,
    port: u16,
    payload: Bytes,
}

#[allow(clippy::too_many_arguments)]
pub async fn run_server(
    addr: SocketAddr,
    cert: PathBuf,
    key: PathBuf,
    auth: std::sync::Arc<std::sync::RwLock<Vec<crate::server::AuthKey>>>,
    routing: std::sync::Arc<std::sync::RwLock<crate::transport::Routing>>,
    limits: std::sync::Arc<crate::server::LimitRegistry>,
    udp_cfg: udp::UdpConfig,
) -> Result<()> {
    let cfg = server_config(&cert, &key)?;
    let endpoint = quinn::Endpoint::server(cfg, addr)
        .with_context(|| format!("не удалось занять UDP {addr} (порт занят?)"))?;
    info!(%addr, "QUIC-сервер Lifeless v2 слушает");
    let assoc_count = Arc::new(AtomicUsize::new(0));
    while let Some(incoming) = endpoint.accept().await {
        let auth = auth.clone();
        let routing = routing.clone();
        let limits = limits.clone();
        let assoc_count = assoc_count.clone();
        tokio::spawn(async move {
            match incoming.await {
                Ok(conn) => {
                    handle_connection(conn, auth, routing, limits, udp_cfg, assoc_count).await
                }
                Err(e) => debug!("QUIC handshake: {e}"),
            }
        });
    }
    Ok(())
}

async fn handle_connection(
    conn: quinn::Connection,
    auth: std::sync::Arc<std::sync::RwLock<Vec<crate::server::AuthKey>>>,
    routing: std::sync::Arc<std::sync::RwLock<crate::transport::Routing>>,
    limits: std::sync::Arc<crate::server::LimitRegistry>,
    udp_cfg: udp::UdpConfig,
    assoc_count: Arc<AtomicUsize>,
) {
    debug!("QUIC: соединение принято");
    let assocs: Arc<Mutex<HashMap<u32, mpsc::Sender<UdpIn>>>> =
        Arc::new(Mutex::new(HashMap::new()));
    {
        let conn = conn.clone();
        let assocs = assocs.clone();
        tokio::spawn(async move { datagram_loop(conn, assocs).await });
    }
    loop {
        match conn.accept_bi().await {
            Ok((send, recv)) => {
                debug!("QUIC: accept_bi OK");
                let conn = conn.clone();
                let assocs = assocs.clone();
                let assoc_count = assoc_count.clone();
                let auth = auth.clone();
                let routing = routing.clone();
                let limits = limits.clone();
                tokio::spawn(async move {
                    let mut send = send;
                    if let Err(e) =
                        handle_stream(
                            &mut send,
                            recv,
                            auth,
                            routing,
                            limits,
                            conn,
                            assocs,
                            udp_cfg,
                            assoc_count,
                        )
                            .await
                    {
                        debug!("QUIC stream: {e}");
                    }
                    let _ = send.finish();
                });
            }
            Err(e) => {
                debug!("QUIC accept_bi: {e}");
                break;
            }
        }
    }
}

/// Единственный reader QUIC DATAGRAM на соединение. Демультиплексирует по assoc_id.
async fn datagram_loop(
    conn: quinn::Connection,
    assocs: Arc<Mutex<HashMap<u32, mpsc::Sender<UdpIn>>>>,
) {
    loop {
        let dg = match conn.read_datagram().await {
            Ok(dg) => dg,
            Err(e) => {
                debug!("QUIC read_datagram: {e}");
                break;
            }
        };
        let d = match udp::decode_datagram(&dg) {
            Ok(d) => d,
            Err(e) => {
                debug!("QUIC UDP datagram: {e}");
                continue;
            }
        };
        debug!("QUIC UDP: assoc={} seq={} {}:{}", d.assoc_id, d.seq, d.host, d.port);
        let tx = assocs.lock().await.get(&d.assoc_id).cloned();
        let Some(tx) = tx else {
            debug!("QUIC UDP: нет ассоциации {}", d.assoc_id);
            continue;
        };
        let payload = Bytes::copy_from_slice(d.payload);
        if tx
            .send(UdpIn {
                host: d.host,
                port: d.port,
                payload,
            })
            .await
            .is_err()
        {
            assocs.lock().await.remove(&d.assoc_id);
        }
    }
}

#[allow(clippy::too_many_arguments)]
async fn handle_stream(
    send: &mut quinn::SendStream,
    mut recv: quinn::RecvStream,
    auth: std::sync::Arc<std::sync::RwLock<Vec<crate::server::AuthKey>>>,
    routing: std::sync::Arc<std::sync::RwLock<crate::transport::Routing>>,
    limits: std::sync::Arc<crate::server::LimitRegistry>,
    conn: quinn::Connection,
    assocs: Arc<Mutex<HashMap<u32, mpsc::Sender<UdpIn>>>>,
    udp_cfg: udp::UdpConfig,
    assoc_count: Arc<AtomicUsize>,
) -> Result<()> {
    debug!("QUIC: stream start");
    let hello = recv.read_u8().await?;
    if hello != HELLO {
        bail!("QUIC: нет hello");
    }
    let mut challenge = [0u8; 32];
    util::rng_fill(&mut challenge);
    send.write_all(&challenge).await?;
    debug!("QUIC: challenge sent");

    let mut tag = [0u8; 32];
    recv.read_exact(&mut tag).await?;
    // Снимок под read-lock: сравнение синхронное, await внутри не держим.
    let client_id = auth
        .read()
        .unwrap()
        .iter()
        .find(|k| crypto::ct_eq_bytes(&tag, blake3::keyed_hash(&k.key, &challenge).as_bytes()))
        .map(|k| k.id);
    let Some(client_id) = client_id else {
        bail!("QUIC: неверный auth-ключ");
    };

    let op = recv.read_u8().await?;
    match op {
        OP_PING => {
            send.write_all(&[STATUS_OK]).await?;
        }
        OP_CONNECT => {
            let mut lb = [0u8; 2];
            recv.read_exact(&mut lb).await?;
            let len = u16::from_be_bytes(lb) as usize;
            if len == 0 || len > 512 {
                bail!("QUIC: некорректная длина адреса");
            }
            let mut ab = vec![0u8; len];
            recv.read_exact(&mut ab).await?;
            let (host, port) = decode_addr(&ab)?;
            debug!("QUIC CONNECT {host}:{port}");
            if routing.read().unwrap().is_blocked(&host) {
                debug!("QUIC CONNECT {host}:{port}: blacklist");
                send.write_all(&[STATUS_ERR]).await?;
                return Ok(());
            }
            let Some(guard) = limits.open_tunnel(client_id) else {
                debug!("QUIC CONNECT {host}:{port}: лимит туннелей клиента");
                send.write_all(&[STATUS_ERR]).await?;
                return Ok(());
            };
            match connect_upstream(&host, port).await {
                Ok(up) => {
                    send.write_all(&[STATUS_OK]).await?;
                    proxy(up, send, &mut recv, guard.limiter().clone()).await;
                }
                Err(e) => {
                    debug!("QUIC upstream {host}:{port}: {e}");
                    send.write_all(&[STATUS_ERR]).await?;
                }
            }
        }
        udp::OP_UDP_ASSOCIATE => {
            let mut idb = [0u8; 4];
            recv.read_exact(&mut idb).await?;
            let assoc_id = u32::from_be_bytes(idb);
            let mut flags = [0u8; 1];
            recv.read_exact(&mut flags).await?;
            let mut idle = [0u8; 2];
            recv.read_exact(&mut idle).await?;
            let _ = u16::from_be_bytes(idle);

            if !udp_cfg.enabled {
                send.write_all(&[STATUS_ERR]).await?;
                return Ok(());
            }
            let max_dg = conn.max_datagram_size().unwrap_or(0);
            if max_dg == 0 {
                debug!("QUIC UDP: peer не поддерживает DATAGRAM");
                send.write_all(&[STATUS_ERR]).await?;
                return Ok(());
            }
            if assocs.lock().await.contains_key(&assoc_id) {
                debug!("QUIC UDP: assoc_id {assoc_id} уже занят");
                send.write_all(&[STATUS_ERR]).await?;
                return Ok(());
            }
            if assoc_count.load(Ordering::Relaxed) >= udp_cfg.max_assoc {
                debug!("QUIC UDP: достигнут лимит ассоциаций");
                send.write_all(&[STATUS_ERR]).await?;
                return Ok(());
            }

            let (tx, rx) = mpsc::channel(256);
            assocs.lock().await.insert(assoc_id, tx);
            assoc_count.fetch_add(1, Ordering::Relaxed);

            let v4 = UdpSocket::bind("0.0.0.0:0").await;
            let v6 = UdpSocket::bind("[::]:0").await.ok();
            let v4 = match v4 {
                Ok(s) => s,
                Err(e) => {
                    debug!("QUIC UDP: bind v4: {e}");
                    assocs.lock().await.remove(&assoc_id);
                    assoc_count.fetch_sub(1, Ordering::Relaxed);
                    send.write_all(&[STATUS_ERR]).await?;
                    return Ok(());
                }
            };

            // Консервативный лимит: заголовок + худший случай IPv6-адреса.
            let max_payload = max_dg.saturating_sub(udp::DATAGRAM_HEADER + 1 + 16 + 2);
            send.write_all(&[STATUS_OK]).await?;
            send.write_all(&assoc_id.to_be_bytes()).await?;
            send.write_all(&(max_payload.min(u16::MAX as usize) as u16).to_be_bytes())
                .await?;
            debug!("QUIC UDP: ассоциация {assoc_id} открыта, max_payload={max_payload}");

            let result = udp_assoc_task(
                send, recv, conn, rx, assoc_id, v4, v6, udp_cfg,
            )
            .await;
            assocs.lock().await.remove(&assoc_id);
            assoc_count.fetch_sub(1, Ordering::Relaxed);
            debug!("QUIC UDP: ассоциация {assoc_id} закрыта");
            if let Err(e) = result {
                debug!("QUIC UDP assoc {assoc_id}: {e}");
            }
        }
        _ => bail!("QUIC: неизвестная операция {op}"),
    }
    Ok(())
}

/// Принять IPv6-датаграмму; если IPv6-сокета нет, ветка просто не готова.
async fn recv_v6(
    sock: &Option<UdpSocket>,
    buf: &mut [u8],
) -> std::io::Result<(usize, SocketAddr)> {
    match sock {
        Some(s) => s.recv_from(buf).await,
        None => std::future::pending().await,
    }
}

async fn send_udp_reply(
    conn: &quinn::Connection,
    assoc_id: u32,
    seq: &mut u32,
    host: &str,
    port: u16,
    payload: &[u8],
) -> Result<()> {
    let dg = udp::encode_datagram(assoc_id, *seq, host, port, payload);
    *seq = seq.wrapping_add(1);
    let max = conn.max_datagram_size().unwrap_or(0);
    if dg.len() > max {
        debug!("QUIC UDP: ответ {} байт > MTU {}, дроп", dg.len(), max);
        return Ok(());
    }
    match conn.send_datagram(Bytes::from(dg)) {
        Ok(()) => Ok(()),
        Err(quinn::SendDatagramError::TooLarge) => {
            debug!("QUIC UDP: TooLarge, дроп");
            Ok(())
        }
        Err(e) => Err(anyhow::anyhow!("send_datagram: {e}")),
    }
}

/// Разрешить target и проверить его на SSRF. Домены резолвятся один раз
/// на запись в target-таблице.
async fn resolve_udp_target(host: &str, port: u16, allow_private: bool) -> Result<SocketAddr> {
    if !udp::port_allowed(port) {
        bail!("порт {port} запрещён");
    }
    if let Ok(ip) = host.parse::<IpAddr>() {
        if !allow_private && udp::is_forbidden_ip(ip) {
            bail!("адрес {ip} запрещён (private/loopback/multicast)");
        }
        return Ok(SocketAddr::new(ip, port));
    }
    let target = format!("{host}:{port}");
    let addrs = tokio::time::timeout(HANDSHAKE_TIMEOUT, async {
        let mut it = tokio::net::lookup_host(&target)
            .await
            .with_context(|| format!("DNS: {target}"))?;
        let mut v = Vec::new();
        while let Some(a) = it.next() {
            v.push(a);
        }
        Ok::<_, anyhow::Error>(v)
    })
    .await
    .context("DNS timeout")??;
    if addrs.is_empty() {
        bail!("DNS: пустой ответ");
    }
    if !allow_private {
        for a in &addrs {
            if udp::is_forbidden_ip(a.ip()) {
                bail!("DNS {host} -> {} запрещён", a.ip());
            }
        }
    }
    Ok(addrs.iter().find(|a| a.is_ipv4()).copied().unwrap_or(addrs[0]))
}

#[allow(clippy::too_many_arguments)]
async fn udp_assoc_task(
    send: &mut quinn::SendStream,
    mut recv: quinn::RecvStream,
    conn: quinn::Connection,
    mut rx: mpsc::Receiver<UdpIn>,
    assoc_id: u32,
    v4: UdpSocket,
    v6: Option<UdpSocket>,
    cfg: udp::UdpConfig,
) -> Result<()> {
    let idle = Duration::from_secs(cfg.idle_secs.max(1));
    let mut last = Instant::now();
    let mut targets: HashMap<(String, u16), SocketAddr> = HashMap::new();
    let mut seq = 0u32;
    let mut ctl = [0u8; 1];
    let mut buf4 = vec![0u8; 65535];
    let mut buf6 = vec![0u8; 65535];

    loop {
        let deadline = tokio::time::Instant::from_std(last + idle);
        tokio::select! {
            _ = tokio::time::sleep_until(deadline) => {
                debug!("QUIC UDP: ассоциация {assoc_id} закрыта по idle timeout");
                break;
            }
            r = recv.read(&mut ctl) => {
                match r {
                    Ok(Some(1)) if ctl[0] == udp::OP_UDP_KEEPALIVE => last = Instant::now(),
                    Ok(Some(1)) if ctl[0] == udp::OP_UDP_CLOSE => break,
                    Ok(Some(1)) => {}
                    Ok(Some(_)) => break,
                    Ok(None) | Err(_) => break,
                }
            }
            Some(inp) = rx.recv() => {
                last = Instant::now();
                let key = (inp.host.clone(), inp.port);
                if !targets.contains_key(&key) && targets.len() >= cfg.max_targets {
                    debug!("QUIC UDP: лимит target'ов в ассоциации {assoc_id}");
                    continue;
                }
                let addr = match resolve_udp_target(&inp.host, inp.port, cfg.allow_private).await {
                    Ok(a) => a,
                    Err(e) => {
                        debug!("QUIC UDP target {}:{}: {e}", inp.host, inp.port);
                        continue;
                    }
                };
                let sock = if addr.is_ipv4() {
                    &v4
                } else if let Some(v6) = v6.as_ref() {
                    v6
                } else {
                    debug!("QUIC UDP: нет IPv6-сокета для {addr}");
                    continue;
                };
                match sock.send_to(&inp.payload, addr).await {
                    Ok(_) => {
                        targets.insert(key, addr);
                    }
                    Err(e) => debug!("QUIC UDP send_to {addr}: {e}"),
                }
            }
            r = v4.recv_from(&mut buf4) => {
                match r {
                    Ok((n, src)) => {
                        last = Instant::now();
                        let key = targets.iter().find(|(_, a)| **a == src).map(|(k, _)| k.clone());
                        if let Some((host, port)) = key {
                            send_udp_reply(&conn, assoc_id, &mut seq, &host, port, &buf4[..n]).await?;
                        } else {
                            debug!("QUIC UDP: ответ от неизвестного {src}");
                        }
                    }
                    Err(e) => debug!("QUIC UDP recv v4: {e}"),
                }
            }
            r = recv_v6(&v6, &mut buf6) => {
                match r {
                    Ok((n, src)) => {
                        last = Instant::now();
                        let key = targets.iter().find(|(_, a)| **a == src).map(|(k, _)| k.clone());
                        if let Some((host, port)) = key {
                            send_udp_reply(&conn, assoc_id, &mut seq, &host, port, &buf6[..n]).await?;
                        } else {
                            debug!("QUIC UDP: ответ от неизвестного {src}");
                        }
                    }
                    Err(e) => debug!("QUIC UDP recv v6: {e}"),
                }
            }
        }
    }
    let _ = send.write_all(&[udp::OP_UDP_CLOSE]).await;
    Ok(())
}

async fn connect_upstream(host: &str, port: u16) -> Result<TcpStream> {
    let target = format!("{host}:{port}");
    let addr = tokio::time::timeout(HANDSHAKE_TIMEOUT, async {
        let mut it = tokio::net::lookup_host(&target)
            .await
            .with_context(|| format!("DNS: {target}"))?;
        it.next().context("DNS: пустой ответ")
    })
    .await
    .context("DNS timeout")??;
    tokio::time::timeout(HANDSHAKE_TIMEOUT, crate::transport::open_tcp(addr))
        .await
        .context("upstream timeout")?
}

async fn proxy(
    up: TcpStream,
    send: &mut quinn::SendStream,
    recv: &mut quinn::RecvStream,
    limiter: std::sync::Arc<crate::server::ClientLimiter>,
) {
    let (mut ur, mut uw) = up.into_split();
    let a = {
        let limiter = limiter.clone();
        async move {
            let mut buf = vec![0u8; 16 * 1024];
            loop {
                let n = match recv.read(&mut buf).await {
                    Ok(Some(n)) if n > 0 => n,
                    _ => break,
                };
                limiter.shape_up(n).await;
                if uw.write_all(&buf[..n]).await.is_err() {
                    break;
                }
            }
            let _ = uw.shutdown().await;
        }
    };
    let b = async move {
        let mut buf = vec![0u8; 16 * 1024];
        loop {
            let n = match ur.read(&mut buf).await {
                Ok(0) | Err(_) => break,
                Ok(n) => n,
            };
            limiter.shape_down(n).await;
            if send.write_all(&buf[..n]).await.is_err() {
                break;
            }
        }
    };
    tokio::join!(a, b);
}

// ---------------------------------------------------------------------------
// Клиент
// ---------------------------------------------------------------------------

struct Stats {
    connected: AtomicBool,
    streams: AtomicU64,
    errors: AtomicU64,
    up: AtomicU64,
    down: AtomicU64,
    rtt_ms: AtomicU64,
    udp_assoc: AtomicU64,
    udp_datagrams: AtomicU64,
}

impl Stats {
    fn new() -> Self {
        Self {
            connected: AtomicBool::new(false),
            streams: AtomicU64::new(0),
            errors: AtomicU64::new(0),
            up: AtomicU64::new(0),
            down: AtomicU64::new(0),
            rtt_ms: AtomicU64::new(0),
            udp_assoc: AtomicU64::new(0),
            udp_datagrams: AtomicU64::new(0),
        }
    }
}

struct QuicState {
    slot: Mutex<Option<(quinn::Endpoint, quinn::Connection)>>,
    assocs: Arc<Mutex<HashMap<u32, mpsc::Sender<Bytes>>>>,
    next_assoc: AtomicU32,
    stats: Arc<Stats>,
}

fn server_name(addr: SocketAddr, sni: Option<&str>) -> String {
    match sni {
        Some(s) if !s.is_empty() => s.to_string(),
        // Без SNI: quinn/rustls получают IP и не отправляют SNI.
        _ => addr.ip().to_string(),
    }
}

async fn connect_quic(
    addr: SocketAddr,
    fp: [u8; 32],
    name: String,
) -> Result<(quinn::Endpoint, quinn::Connection)> {
    debug!("QUIC: создаю endpoint");
    let bind: SocketAddr = if addr.is_ipv4() {
        "0.0.0.0:0".parse().unwrap()
    } else {
        "[::]:0".parse().unwrap()
    };
    let mut endpoint = quinn::Endpoint::client(bind)?;
    debug!("QUIC: endpoint создан, собираю client config");
    endpoint.set_default_client_config(client_config(fp)?);
    debug!("QUIC: config установлен, подключаюсь");
    let conn = tokio::time::timeout(HANDSHAKE_TIMEOUT, async {
        endpoint
            .connect(addr, &name)
            .context("QUIC connect")?
            .await
            .context("QUIC handshake")
    })
    .await
    .context("QUIC timeout")??;
    debug!("QUIC: соединение установлено");
    Ok((endpoint, conn))
}

fn spawn_datagram_reader(
    conn: quinn::Connection,
    assocs: Arc<Mutex<HashMap<u32, mpsc::Sender<Bytes>>>>,
    stats: Arc<Stats>,
) {
    tokio::spawn(async move {
        loop {
            match conn.read_datagram().await {
                Ok(dg) => {
                    stats.udp_datagrams.fetch_add(1, Ordering::Relaxed);
                    let Some(assoc_id) = udp::peek_assoc_id(&dg) else {
                        continue;
                    };
                    let tx = assocs.lock().await.get(&assoc_id).cloned();
                    if let Some(tx) = tx {
                        if tx.send(dg).await.is_err() {
                            assocs.lock().await.remove(&assoc_id);
                        }
                    }
                }
                Err(e) => {
                    debug!("QUIC read_datagram: {e}");
                    break;
                }
            }
        }
    });
}

async fn ensure_conn(
    state: &Arc<QuicState>,
    addr: SocketAddr,
    fp: [u8; 32],
    name: String,
) -> Result<quinn::Connection> {
    let mut guard = state.slot.lock().await;
    if let Some((_, conn)) = guard.as_ref() {
        if conn.close_reason().is_none() {
            return Ok(conn.clone());
        }
    }
    let (endpoint, conn) = connect_quic(addr, fp, name).await?;
    *guard = Some((endpoint, conn.clone()));
    drop(guard);
    spawn_datagram_reader(conn.clone(), state.assocs.clone(), state.stats.clone());
    Ok(conn)
}

pub async fn run_client(cfg: &ClientCfg, profile: Profile) -> Result<()> {
    let auth = profile.client_auth_key()?;
    let fp = cert_fp(&profile)?;
    let server_ip = profile.addr.ip();
    let name = server_name(profile.addr, profile.sni.as_deref());
    let stats = Arc::new(Stats::new());
    let state = Arc::new(QuicState {
        slot: Mutex::new(None),
        assocs: Arc::new(Mutex::new(HashMap::new())),
        next_assoc: AtomicU32::new(1),
        stats: stats.clone(),
    });

    match ensure_conn(&state, profile.addr, fp, name.clone()).await {
        Ok(_) => {
            stats.connected.store(true, Ordering::Relaxed);
            info!(node = %profile.addr, "QUIC-соединение установлено");
        }
        Err(e) => warn!(node = %profile.addr, "пока нет QUIC-связи: {e}"),
    }

    {
        let stats = stats.clone();
        let api = cfg.api;
        tokio::spawn(async move { api_server(api, stats).await });
    }

    let listener = TcpListener::bind(cfg.socks).await?;
    let shapers = util::ShaperPair::new(cfg.up_bps, cfg.down_bps);
    println!(
        "✅ Lifeless v2/QUIC подключён. SOCKS5: socks5://{}  (профиль «{}»)",
        cfg.socks, profile.tag
    );
    println!(
        "   VPN-режим: {}. Статус: http://{}/",
        if cfg.vpn { "ДА" } else { "нет" },
        cfg.api
    );

    loop {
        let (sock, _peer) = listener.accept().await?;
        let state = state.clone();
        let addr = profile.addr;
        let vpn = cfg.vpn;
        let shapers = shapers.clone();
        let name = name.clone();
        tokio::spawn(async move {
            state.stats.streams.fetch_add(1, Ordering::Relaxed);
            if let Err(e) = handle_socks(
                sock,
                state.clone(),
                addr,
                fp,
                auth,
                server_ip,
                vpn,
                shapers,
                name,
            )
            .await
            {
                state.stats.errors.fetch_add(1, Ordering::Relaxed);
                state.stats.connected.store(false, Ordering::Relaxed);
                debug!("QUIC SOCKS-поток: {e}");
            }
        });
    }
}

#[allow(clippy::too_many_arguments)]
async fn handle_socks(
    sock: TcpStream,
    state: Arc<QuicState>,
    addr: SocketAddr,
    fp: [u8; 32],
    auth: [u8; KEY_LEN],
    server_ip: IpAddr,
    vpn: bool,
    shapers: std::sync::Arc<util::ShaperPair>,
    name: String,
) -> Result<()> {
    let mut sock = sock;
    sock.set_nodelay(true).ok();
    let (cmd, host, port, _atyp) = socks_handshake(&mut sock).await?;

    // UDP ASSOCIATE обрабатывается до should_tunnel: DST 0.0.0.0:0
    // в --vpn иначе считался бы локальным и уходил в direct.
    if cmd == 3 {
        return handle_udp_associate(sock, state, addr, fp, auth, name).await;
    }
    if cmd != 1 {
        socks_reply(&mut sock, false).await;
        bail!("SOCKS: поддерживается только CONNECT и UDP ASSOCIATE");
    }

    if !should_tunnel(&host, server_ip, vpn) {
        return direct_pipe(sock, &host, port).await;
    }

    let conn = ensure_conn(&state, addr, fp, name).await?;
    state.stats.connected.store(true, Ordering::Relaxed);
    state
        .stats
        .rtt_ms
        .store(conn.rtt().as_millis() as u64, Ordering::Relaxed);

    let (mut send, mut recv) = conn.open_bi().await.context("QUIC open_bi")?;
    send.write_all(&[HELLO]).await?;
    let mut challenge = [0u8; 32];
    recv.read_exact(&mut challenge).await?;
    let tag = blake3::keyed_hash(&auth, &challenge);
    send.write_all(tag.as_bytes()).await?;

    send.write_all(&[OP_CONNECT]).await?;
    let ab = encode_addr(&host, port);
    let len = u16::try_from(ab.len()).context("адрес слишком длинный")?;
    send.write_all(&len.to_be_bytes()).await?;
    send.write_all(&ab).await?;

    let mut status = [0u8; 1];
    recv.read_exact(&mut status).await?;
    if status[0] != STATUS_OK {
        socks_reply(&mut sock, false).await;
        bail!("QUIC: upstream отклонил {host}:{port}");
    }
    socks_reply(&mut sock, true).await;

    let (mut cr, mut cw) = sock.into_split();
    let stats_up = state.stats.clone();
    let up = {
        let shapers = shapers.clone();
        async move {
            let mut buf = vec![0u8; 16 * 1024];
            loop {
                match cr.read(&mut buf).await {
                    Ok(0) | Err(_) => break,
                    Ok(n) => {
                        shapers.shape_up(n).await;
                        if send.write_all(&buf[..n]).await.is_err() {
                            break;
                        }
                        stats_up.up.fetch_add(n as u64, Ordering::Relaxed);
                    }
                }
            }
            let _ = send.finish();
        }
    };
    let stats_down = state.stats.clone();
    let down = async move {
        let mut buf = vec![0u8; 16 * 1024];
        loop {
            match recv.read(&mut buf).await {
                Ok(Some(n)) if n > 0 => {
                    shapers.shape_down(n).await;
                    if cw.write_all(&buf[..n]).await.is_err() {
                        break;
                    }
                    stats_down.down.fetch_add(n as u64, Ordering::Relaxed);
                }
                _ => break,
            }
        }
        let _ = cw.shutdown().await;
    };
    tokio::join!(up, down);
    Ok(())
}

/// SOCKS5 UDP ASSOCIATE: control TCP + локальный UDP-сокет + QUIC DATAGRAM.
async fn handle_udp_associate(
    mut sock: TcpStream,
    state: Arc<QuicState>,
    addr: SocketAddr,
    fp: [u8; 32],
    auth: [u8; KEY_LEN],
    name: String,
) -> Result<()> {
    let conn = ensure_conn(&state, addr, fp, name).await?;
    state.stats.connected.store(true, Ordering::Relaxed);
    let client_max = conn
        .max_datagram_size()
        .context("QUIC DATAGRAM не поддерживается сервером")?;

    let udp = UdpSocket::bind("127.0.0.1:0").await?;
    let local = udp.local_addr()?;

    let (mut send, mut recv) = conn.open_bi().await.context("QUIC open_bi")?;
    send.write_all(&[HELLO]).await?;
    let mut challenge = [0u8; 32];
    recv.read_exact(&mut challenge).await?;
    let tag = blake3::keyed_hash(&auth, &challenge);
    send.write_all(tag.as_bytes()).await?;

    let assoc_id = state.next_assoc.fetch_add(1, Ordering::Relaxed).max(1);
    send.write_all(&[udp::OP_UDP_ASSOCIATE]).await?;
    send.write_all(&assoc_id.to_be_bytes()).await?;
    send.write_all(&[0u8]).await?;
    send.write_all(&60u16.to_be_bytes()).await?;

    let mut status = [0u8; 1];
    recv.read_exact(&mut status).await?;
    if status[0] != STATUS_OK {
        socks_reply(&mut sock, false).await;
        bail!("QUIC: UDP ASSOCIATE отклонён сервером");
    }
    let mut sid = [0u8; 4];
    recv.read_exact(&mut sid).await?;
    let sid = u32::from_be_bytes(sid);
    if sid != assoc_id {
        socks_reply(&mut sock, false).await;
        bail!("QUIC: сервер вернул чужой assoc_id");
    }
    let mut mp = [0u8; 2];
    recv.read_exact(&mut mp).await?;
    let server_max = u16::from_be_bytes(mp) as usize;
    if server_max == 0 {
        socks_reply(&mut sock, false).await;
        bail!("QUIC: сервер не разрешил UDP");
    }
    let max_payload = client_max.min(server_max);

    let (tx, mut rx) = mpsc::channel(256);
    state.assocs.lock().await.insert(assoc_id, tx);
    state.stats.udp_assoc.fetch_add(1, Ordering::Relaxed);
    if let Err(e) = socks_reply_udp(&mut sock, local).await {
        state.assocs.lock().await.remove(&assoc_id);
        state.stats.udp_assoc.fetch_sub(1, Ordering::Relaxed);
        return Err(e);
    }

    let mut app_map: HashMap<(String, u16), SocketAddr> = HashMap::new();
    let mut last_app: Option<SocketAddr> = None;
    let mut seq = 0u32;
    let mut buf = vec![0u8; 65535];
    let mut ctl = [0u8; 1];
    let mut ctl_q = [0u8; 1];
    let mut keepalive = tokio::time::interval(Duration::from_secs(20));

    loop {
        tokio::select! {
            r = sock.read(&mut ctl) => {
                match r {
                    Ok(0) | Err(_) => break,
                    Ok(_) => {}
                }
            }
            r = recv.read(&mut ctl_q) => {
                match r {
                    Ok(Some(1)) if ctl_q[0] == udp::OP_UDP_CLOSE => break,
                    Ok(None) | Err(_) => break,
                    Ok(Some(_)) => {}
                }
            }
            maybe = rx.recv() => {
                let Some(dg) = maybe else { break };
                let d = match udp::decode_datagram(&dg) {
                    Ok(d) => d,
                    Err(e) => {
                        debug!("QUIC UDP ответ: {e}");
                        continue;
                    }
                };
                if d.assoc_id != assoc_id {
                    continue;
                }
                let host = d.host;
                let port = d.port;
                let app = app_map.get(&(host.clone(), port)).copied().or(last_app);
                if let Some(app) = app {
                    let pkt = udp::encode_socks_udp(&host, port, d.payload);
                    if udp.send_to(&pkt, app).await.is_ok() {
                        state.stats.down.fetch_add(d.payload.len() as u64, Ordering::Relaxed);
                    }
                }
            }
            r = udp.recv_from(&mut buf) => {
                let (n, src) = match r {
                    Ok(v) => v,
                    Err(e) => {
                        debug!("QC UDP recv: {e}");
                        break;
                    }
                };
                let p = match udp::decode_socks_udp(&buf[..n]) {
                    Ok(p) => p,
                    Err(e) => {
                        debug!("SOCKS UDP: {e}");
                        continue;
                    }
                };
                app_map.insert((p.host.clone(), p.port), src);
                last_app = Some(src);
                if p.payload.len() > max_payload {
                    debug!("QC UDP: {} байт > max_payload {}, дроп", p.payload.len(), max_payload);
                    continue;
                }
                let dg = udp::encode_datagram(assoc_id, seq, &p.host, p.port, p.payload);
                seq = seq.wrapping_add(1);
                match conn.send_datagram(Bytes::from(dg)) {
                    Ok(()) => {
                        state.stats.up.fetch_add(p.payload.len() as u64, Ordering::Relaxed);
                    }
                    Err(quinn::SendDatagramError::TooLarge) => {
                        debug!("QC UDP: TooLarge, дроп");
                    }
                    Err(e) => {
                        debug!("QC UDP send_datagram: {e}");
                        break;
                    }
                }
            }
            _ = keepalive.tick() => {
                if send.write_all(&[udp::OP_UDP_KEEPALIVE]).await.is_err() {
                    break;
                }
            }
        }
    }

    state.assocs.lock().await.remove(&assoc_id);
    state.stats.udp_assoc.fetch_sub(1, Ordering::Relaxed);
    let _ = send.write_all(&[udp::OP_UDP_CLOSE]).await;
    let _ = send.finish();
    Ok(())
}

pub async fn check(profile: &Profile) -> Result<()> {
    debug!("QUIC check: start");
    let auth = profile.client_auth_key()?;
    let fp = cert_fp(profile)?;
    let name = server_name(profile.addr, profile.sni.as_deref());
    debug!("QUIC check: подключаюсь");
    let (_endpoint, conn) = connect_quic(profile.addr, fp, name).await?;
    debug!("QUIC check: connected");
    let (mut send, mut recv) = conn.open_bi().await.context("QUIC open_bi")?;
    debug!("QUIC check: stream открыт");
    send.write_all(&[HELLO]).await?;
    let mut challenge = [0u8; 32];
    recv.read_exact(&mut challenge).await?;
    debug!("QUIC check: challenge получен");
    let tag = blake3::keyed_hash(&auth, &challenge);
    send.write_all(tag.as_bytes()).await?;
    send.write_all(&[OP_PING]).await?;
    let mut status = [0u8; 1];
    recv.read_exact(&mut status).await?;
    debug!("QUIC check: status {}", status[0]);
    if status[0] == STATUS_OK {
        Ok(())
    } else {
        bail!("QUIC: сервер отклонил ключ")
    }
}

async fn api_server(addr: SocketAddr, stats: Arc<Stats>) {
    let Ok(listener) = TcpListener::bind(addr).await else { return };
    loop {
        let Ok((mut s, _)) = listener.accept().await else { continue };
        let body = format!(
            "{{\"node\":\"quic\",\"up\":{},\"down\":{},\"channels\":{},\"rtt_ms\":{},\"streams\":{},\"errors\":{},\"udp_assoc\":{},\"udp_datagrams\":{}}}\n",
            stats.up.load(Ordering::Relaxed),
            stats.down.load(Ordering::Relaxed),
            if stats.connected.load(Ordering::Relaxed) { 1 } else { 0 },
            stats.rtt_ms.load(Ordering::Relaxed),
            stats.streams.load(Ordering::Relaxed),
            stats.errors.load(Ordering::Relaxed),
            stats.udp_assoc.load(Ordering::Relaxed),
            stats.udp_datagrams.load(Ordering::Relaxed),
        );
        let resp = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
            body.len(),
            body
        );
        let _ = s.write_all(resp.as_bytes()).await;
        let _ = s.shutdown().await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn alpn_prefers_h3_with_legacy_fallback() {
        let alpn = alpn_protocols();
        assert_eq!(alpn[0], b"h3");
        assert!(alpn.iter().any(|p| p == ALPN_LEGACY));
    }

    #[test]
    fn sni_defaults_to_ip_but_can_be_overridden() {
        let addr: SocketAddr = "203.0.113.10:443".parse().unwrap();
        assert_eq!(server_name(addr, None), "203.0.113.10");
        assert_eq!(server_name(addr, Some("cdn.example.net")), "cdn.example.net");
    }

    #[test]
    fn post_quantum_hybrid_enabled() {
        let provider = rustls::crypto::aws_lc_rs::default_provider();
        assert!(
            provider
                .kx_groups
                .iter()
                .any(|g| g.name() == rustls::NamedGroup::X25519MLKEM768),
            "X25519MLKEM768 отсутствует: проверьте features rustls prefer-post-quantum/aws_lc_rs"
        );
    }
}
