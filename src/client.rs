//! Клиент Lifeless v2
//! - SOCKS5 для браузера/ОС (одна настройка)
//! - полный VPN-режим (всё через сервер)
//! - защита от утечек: пока нет канала — трафик не пропускается
//! - несколько узлов в группе, автоматический выбор
//! - локальный API метрик (http://127.0.0.1:9999)

use anyhow::{bail, Context, Result};
use bytes::Bytes;
use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::mpsc;
use tracing::{info, warn};

use crate::config::{self, NodeMode, Profile, NETMODE_BIT};
use crate::crypto::KEY_LEN;
use crate::obfs::Layer;
use crate::protocol::{encode_addr, CMD_CLOSE, CMD_DATA, CMD_ERR, CMD_OK, CMD_PONG};
use crate::transport::{AppFrame, ClientCredentials, Pool, Routing, FLAG_FIN};
use crate::util;

/// Глубина очереди кадров от каналов к диспетчеру. При переполнении
/// читатели каналов останавливаются — это backpressure, а не рост памяти.
const CLIENT_FRAME_QUEUE: usize = 256;
/// Сколько ждать записи в локальный сокет, прежде чем закрыть поток.
const LOCAL_WRITE_TIMEOUT: Duration = Duration::from_secs(30);

pub struct ClientCfg {
    pub socks: SocketAddr,
    pub api: SocketAddr,
    pub profiles: Vec<Profile>,
    pub vpn: bool,
    pub up_bps: u64,
    pub down_bps: u64,
}

pub struct ProxyStream {
    pub tid: u64,
    /// Локальная сторона (клиент), только запись. None — пока соединение не открыто.
    pub local_write: Option<tokio::net::tcp::OwnedWriteHalf>,
    pub pending: Vec<Bytes>,
    pub pending_bytes: usize,
    pub fin: bool,
    /// Подтверждение CONNECT от сервера (OK/ERR).
    pub conn_tx: Option<tokio::sync::oneshot::Sender<Result<(), String>>>,
}

pub struct Dispatcher {
    pub pool: Arc<Pool>,
    pub profile: Profile,
    pub vpn: bool,
    pub active: AtomicBool,
    pub errs: AtomicU64,
    pub count: AtomicU64,
    pub next_id: AtomicU64,
    pub streams: Mutex<HashMap<u64, Arc<tokio::sync::Mutex<ProxyStream>>>>,
    pub rtt_ms: AtomicU64,
    /// Проверка зацепа: линк жив.
    pub link_ok: AtomicBool,
}

impl Dispatcher {
    pub fn new(pool: Arc<Pool>, profile: Profile, vpn: bool) -> Arc<Self> {
        Arc::new(Self {
            pool,
            profile,
            vpn,
            active: AtomicBool::new(true),
            errs: AtomicU64::new(0),
            count: AtomicU64::new(0),
            next_id: AtomicU64::new(1),
            streams: Mutex::new(HashMap::new()),
            rtt_ms: AtomicU64::new(0),
            link_ok: AtomicBool::new(false),
        })
    }

    /// Идёт ли поток через туннель (а не напрямую).
    ///
    /// По умолчанию (SOCKS5-режим) — всё через туннель, кроме адреса самого
    /// сервера (иначе петля). В `--vpn` дополнительно не трогаем loopback.
    pub fn use_tunnel(&self, host: &str) -> bool {
        should_tunnel(host, self.profile.addr.ip(), self.vpn)
    }
}

/// Общая логика обхода: сам сервер и (в VPN-режиме) loopback идут напрямую.
pub(crate) fn should_tunnel(host: &str, server_ip: std::net::IpAddr, vpn: bool) -> bool {
    if host == server_ip.to_string() {
        return false;
    }
    if vpn && is_local(host) {
        return false;
    }
    true
}

fn is_local(host: &str) -> bool {
    if host == "localhost" {
        return true;
    }
    match host.parse::<std::net::IpAddr>() {
        Ok(ip) => ip.is_loopback() || ip.is_unspecified(),
        Err(_) => false,
    }
}

/// Цикл доставки фреймов с сервера в локальные потоки.
pub async fn dispatcher_loop(d: Arc<Dispatcher>, mut rx: mpsc::Receiver<AppFrame>) {
    while let Some(f) = rx.recv().await {
        tracing::debug!("dispatch cmd=0x{:02x} tid={}", f.cmd, f.tid);
        match f.cmd {
            CMD_DATA => {
                let st = d.streams.lock().unwrap().get(&f.tid).cloned();
                let Some(st) = st else { continue };
                let mut s = st.lock().await;
                if f.flags & FLAG_FIN != 0 {
                    s.fin = true;
                    if let Some(mut w) = s.local_write.take() {
                        let _ = w.shutdown().await;
                    }
                    drop(s);
                    d.streams.lock().unwrap().remove(&f.tid);
                    d.pool.close_stream(f.tid).await;
                    continue;
                }
                match s.local_write.as_mut() {
                    Some(w) => {
                        let ok = matches!(
                            tokio::time::timeout(LOCAL_WRITE_TIMEOUT, w.write_all(&f.data)).await,
                            Ok(Ok(()))
                        );
                        if !ok {
                            warn!("поток tid={} не принимает данные, закрываю", f.tid);
                            let _ = w.shutdown().await;
                            s.fin = true;
                            drop(s);
                            let _ = d
                                .pool
                                .send_stream(CMD_CLOSE, f.tid, 0, &f.tid.to_le_bytes())
                                .await;
                            d.streams.lock().unwrap().remove(&f.tid);
                            d.pool.close_stream(f.tid).await;
                            continue;
                        }
                    }
                    None => {
                        if s.pending_bytes + f.data.len() > 4 * 1024 * 1024 {
                            warn!("поток tid={} переполнил буфер до CONNECT-ack", f.tid);
                            s.fin = true;
                            if let Some(mut w) = s.local_write.take() {
                                let _ = w.shutdown().await;
                            }
                            drop(s);
                            d.streams.lock().unwrap().remove(&f.tid);
                            continue;
                        }
                        s.pending_bytes += f.data.len();
                        s.pending.push(f.data);
                    }
                }
            }
            CMD_OK => {
                let st = d.streams.lock().unwrap().get(&f.tid).cloned();
                if let Some(st) = st {
                    let mut s = st.lock().await;
                    if let Some(tx) = s.conn_tx.take() {
                        let _ = tx.send(Ok(()));
                    }
                }
            }
            CMD_ERR => {
                d.errs.fetch_add(1, Ordering::Relaxed);
                let st = d.streams.lock().unwrap().remove(&f.tid);
                d.pool.close_stream(f.tid).await;
                if let Some(st) = st {
                    let mut s = st.lock().await;
                    if let Some(tx) = s.conn_tx.take() {
                        let _ = tx.send(Err("upstream failed".to_string()));
                        if let Some(mut w) = s.local_write.take() {
                            let _ = w.write_all(&[0x05, 0x05, 0x00, 0x01, 0, 0, 0, 0, 0, 0]).await;
                            let _ = w.shutdown().await;
                        }
                        continue;
                    }
                    // fallback для стримов без conn_tx
                    if let Some(mut w) = s.local_write.take() {
                        let _ = w.write_all(&[0x05, 0x05, 0x00, 0x01, 0, 0, 0, 0, 0, 0]).await;
                        let _ = w.shutdown().await;
                    }
                }
            }
            CMD_PONG => {
                if f.data.len() >= 8 {
                    let ts = u64::from_le_bytes(f.data[..8].try_into().unwrap());
                    let ms = util::now_nanos().saturating_sub(ts) / 1_000_000;
                    d.rtt_ms.store(ms, Ordering::Relaxed);
                    d.link_ok.store(true, Ordering::Relaxed);
                }
            }
            _ => {}
        }
    }
}

impl Dispatcher {
    pub async fn open_stream(
        self: &Arc<Self>,
        host: &str,
        port: u16,
    ) -> Result<(
        Arc<tokio::sync::Mutex<ProxyStream>>,
        tokio::sync::oneshot::Receiver<Result<(), String>>,
    )> {
        let tid = (self.next_id.fetch_add(1, Ordering::Relaxed) << 20) | (util::rng_u32() as u64 & 0xfffff);
        let (conn_tx, conn_rx) = tokio::sync::oneshot::channel();
        let st = Arc::new(tokio::sync::Mutex::new(ProxyStream {
            tid,
            local_write: None,
            pending: vec![],
            pending_bytes: 0,
            fin: false,
            conn_tx: Some(conn_tx),
        }));
        self.streams.lock().unwrap().insert(tid, st.clone());
        self.count.fetch_add(1, Ordering::Relaxed);
        let mut payload = Vec::with_capacity(host.len() + 32);
        payload.extend_from_slice(&tid.to_le_bytes());
        payload.extend_from_slice(&encode_addr(host, port));
        if let Err(e) = self.pool.send_connect(tid, &payload).await {
            self.streams.lock().unwrap().remove(&tid);
            self.pool.close_stream(tid).await;
            bail!("{e}");
        }
        Ok((st, conn_rx))
    }
}

/// Возвращает `(cmd, host, port, atyp)`; cmd — 1 (CONNECT) или 3 (UDP ASSOCIATE).
pub(crate) async fn socks_handshake(sock: &mut TcpStream) -> Result<(u8, String, u16, u8)> {
    let mut hdr = [0u8; 2];
    sock.read_exact(&mut hdr).await?;
    if hdr[0] != 5 || hdr[1] == 0 {
        bail!("not socks5");
    }
    let mut methods = vec![0u8; hdr[1] as usize];
    sock.read_exact(&mut methods).await?;
    if !methods.contains(&0x00) {
        sock.write_all(&[5, 0xff]).await?;
        bail!("no auth method");
    }
    sock.write_all(&[5, 0]).await?;
    let mut req = [0u8; 4];
    sock.read_exact(&mut req).await?;
    if req[1] != 1 && req[1] != 3 {
        bail!("only CONNECT / UDP ASSOCIATE");
    }
    let host = match req[3] {
        1 => {
            let mut a = [0u8; 4];
            sock.read_exact(&mut a).await?;
            std::net::Ipv4Addr::from(a).to_string()
        }
        4 => {
            let mut a = [0u8; 16];
            sock.read_exact(&mut a).await?;
            std::net::Ipv6Addr::from(a).to_string()
        }
        3 => {
            let mut l = [0u8; 1];
            sock.read_exact(&mut l).await?;
            let mut d = vec![0u8; l[0] as usize];
            sock.read_exact(&mut d).await?;
            String::from_utf8(d)?
        }
        _ => bail!("bad atyp"),
    };
    let mut p = [0u8; 2];
    sock.read_exact(&mut p).await?;
    Ok((req[1], host, u16::from_be_bytes(p), req[3]))
}

pub(crate) async fn socks_reply(sock: &mut TcpStream, ok: bool) {
    let rep = if ok { 0x00 } else { 0x05 };
    let _ = sock.write_all(&[0x05, rep, 0x00, 0x01, 0, 0, 0, 0, 0, 0]).await;
}

/// Ответ на UDP ASSOCIATE с реальным адресом локального UDP-сокета.
pub(crate) async fn socks_reply_udp(sock: &mut TcpStream, addr: SocketAddr) -> Result<()> {
    match addr {
        SocketAddr::V4(a) => {
            let mut r = vec![0x05, 0x00, 0x00, 0x01];
            r.extend_from_slice(&a.ip().octets());
            r.extend_from_slice(&a.port().to_be_bytes());
            sock.write_all(&r).await?;
        }
        SocketAddr::V6(a) => {
            let mut r = vec![0x05, 0x00, 0x00, 0x04];
            r.extend_from_slice(&a.ip().octets());
            r.extend_from_slice(&a.port().to_be_bytes());
            sock.write_all(&r).await?;
        }
    }
    Ok(())
}

pub(crate) async fn direct_pipe(mut client: TcpStream, host: &str, port: u16) -> Result<()> {
    let mut up = tokio::time::timeout(Duration::from_secs(10), async {
        use tokio::net::lookup_host;
        let addr = lookup_host((host, port)).await?.next().context("нет адреса")?;
        crate::transport::open_tcp(addr).await
    })
    .await
    .context("таймаут")??;
    socks_reply(&mut client, true).await;
    let (mut cr, mut cw) = client.split();
    let (mut ur, mut uw) = up.split();
    let a = async {
        let mut buf = vec![0u8; 16 * 1024];
        loop {
            match cr.read(&mut buf).await {
                Ok(0) | Err(_) => break,
                Ok(n) => {
                    if uw.write_all(&buf[..n]).await.is_err() {
                        break;
                    }
                }
            }
        }
        let _ = uw.shutdown().await;
    };
    let b = async {
        let mut buf = vec![0u8; 16 * 1024];
        loop {
            match ur.read(&mut buf).await {
                Ok(0) | Err(_) => break,
                Ok(n) => {
                    if cw.write_all(&buf[..n]).await.is_err() {
                        break;
                    }
                }
            }
        }
        let _ = cw.shutdown().await;
    };
    tokio::join!(a, b);
    Ok(())
}

async fn handle_socks(sock: TcpStream, d: Arc<Dispatcher>) -> Result<()> {
    sock.set_nodelay(true).ok();
    let mut sock = sock;
    let (cmd, host, port, _atyp) = socks_handshake(&mut sock).await?;
    if cmd != 1 {
        // UDP-релей реализован только поверх QUIC: в TCP-канале нет
        // неупорядоченных датаграмм, а length-prefix вернул бы HOL.
        socks_reply(&mut sock, false).await;
        bail!("UDP ASSOCIATE доступен только в режиме transport=quic");
    }

    let tunnel = d.use_tunnel(&host);
    if !tunnel {
        return direct_pipe(sock, &host, port).await;
    }

    // kill-switch: нет живого канала — сразу отказ, никакого «прямого» обхода
    if d.pool.alive_channels().await == 0 {
        d.errs.fetch_add(1, Ordering::Relaxed);
        socks_reply(&mut sock, false).await;
        bail!("нет канала до сервера (утечек не будет — соединение отклонено)");
    }

    let (st, conn_rx) = d.open_stream(&host, port).await?;

    // Ждём подтверждения от сервера с таймаутом
    match tokio::time::timeout(Duration::from_secs(10), conn_rx).await {
        Ok(Ok(Ok(()))) => {
            socks_reply(&mut sock, true).await;
        }
        Ok(Ok(Err(e))) => {
            socks_reply(&mut sock, false).await;
            let tid = st.lock().await.tid;
            d.streams.lock().unwrap().remove(&tid);
            d.pool.close_stream(tid).await;
            bail!("upstream: {e}");
        }
        Ok(Err(_)) | Err(_) => {
            socks_reply(&mut sock, false).await;
            let tid = st.lock().await.tid;
            d.streams.lock().unwrap().remove(&tid);
            d.pool.close_stream(tid).await;
            bail!("timeout waiting for CONNECT ack");
        }
    }

    // Теперь sock.into_split() — после socks_reply
    let (read_half, write_half) = sock.into_split();
    let (tid, pending) = {
        let mut s = st.lock().await;
        s.local_write = Some(write_half);
        s.pending_bytes = 0;
        (s.tid, std::mem::take(&mut s.pending))
    };
    // Выгребаем буфер, накопленный до CONNECT-ack. Медленное приложение не
    // должно вечно держать лок потока: по таймауту закрываем именно его.
    let mut stalled = false;
    for data in pending {
        let mut s = st.lock().await;
        let Some(w) = s.local_write.as_mut() else {
            stalled = true;
            break;
        };
        let ok = matches!(
            tokio::time::timeout(LOCAL_WRITE_TIMEOUT, w.write_all(&data)).await,
            Ok(Ok(()))
        );
        if !ok {
            stalled = true;
            break;
        }
    }
    if stalled {
        let _ = d.pool.send_stream(CMD_CLOSE, tid, 0, &tid.to_le_bytes()).await;
        d.streams.lock().unwrap().remove(&tid);
        d.pool.close_stream(tid).await;
        bail!("локальный сокет не принимает данные (таймаут записи)");
    }
    // БАГ A: читаем из read_half локально, БЕЗ lock
    let mut read_half = read_half;
    let mut buf = vec![0u8; 16 * 1024];
    loop {
        match read_half.read(&mut buf).await {
            Ok(0) | Err(_) => break,
            Ok(n) => {
                if d.pool.send_stream(CMD_DATA, tid, 0, &buf[..n]).await.is_err() {
                    break;
                }
            }
        }
    }
    // После цикла: послать FIN и CLOSE в тот же канал, где открывался поток.
    let _ = d.pool.send_stream(CMD_DATA, tid, FLAG_FIN, &[]).await;
    let _ = d.pool.send_stream(CMD_CLOSE, tid, 0, &tid.to_le_bytes()).await;
    d.streams.lock().unwrap().remove(&tid);
    d.pool.close_stream(tid).await;
    Ok(())
}

pub async fn run(cfg: ClientCfg) -> Result<()> {
    let profile = cfg.profiles.first().context("нет ни одного профиля")?.clone();
    if profile.transport == "quic" {
        return crate::quic::run_client(&cfg, profile).await;
    }
    let auth_key: [u8; KEY_LEN] = profile.client_auth_key()?;
    let sni = config::obfs_sni(&profile.obfs)
        .unwrap_or_else(|| "www.microsoft.com".to_string());
    let cred = ClientCredentials::new(auth_key, Layer::from_obfs(&profile.obfs), sni);
    let (sink, rx) = mpsc::channel(CLIENT_FRAME_QUEUE);
    let peers = profile.siblings(&cfg.profiles);
    let pool = Pool::new(
        cred,
        profile.addr,
        peers,
        sink,
        cfg.up_bps,
        cfg.down_bps,
        Routing { rewrite: false, direct: false, socks5: None, blacklist: vec![] },
    );
    match pool.connect_first().await {
        Ok(_) => info!(node = %profile.addr, "соединение с сервером установлено"),
        Err(e) => warn!(node = %profile.addr, "пока нет связи с сервером: {e}"),
    }
    let d = Dispatcher::new(pool.clone(), profile.clone(), cfg.vpn);
    {
        let d2 = d.clone();
        tokio::spawn(async move { dispatcher_loop(d2, rx).await });
    }
    {
        let p2 = pool.clone();
        tokio::spawn(async move { p2.maintenance().await });
    }

    {
        let d4 = d.clone();
        tokio::spawn(async move { api_server(d4, cfg.api).await });
    }
    let listener = TcpListener::bind(cfg.socks).await?;
    println!("✅ Lifeless v2 подключён. SOCKS5: socks5://{}  (профиль «{}»)", cfg.socks, profile.tag);
    println!("   VPN-режим: {}. Статус: http://{}/", if cfg.vpn { "ДА" } else { "нет" }, cfg.api);
    loop {
        let (sock, _peer) = listener.accept().await?;
        let d = d.clone();
        tokio::spawn(async move {
            if let Err(e) = handle_socks(sock, d).await {
                tracing::debug!("поток закрыт: {e}");
            }
        });
    }
}

async fn api_server(d: Arc<Dispatcher>, addr: SocketAddr) {
    let Ok(listener) = TcpListener::bind(addr).await else { return };
    loop {
        let Ok((mut s, _)) = listener.accept().await else { continue };
        let body = format!(
            "{{\"node\":\"{}\",\"up\":{},\"down\":{},\"channels\":{},\"rtt_ms\":{},\"streams\":{},\"errors\":{}}}\n",
            d.profile.addr,
            d.pool.sent.load(Ordering::Relaxed),
            d.pool.recv.load(Ordering::Relaxed),
            d.pool.alive_channels().await,
            d.rtt_ms.load(Ordering::Relaxed),
            d.streams.lock().unwrap().len(),
            d.errs.load(Ordering::Relaxed),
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

pub fn mode_of(p: &Profile) -> (NodeMode, String) {
    config::node_mode_from_tag(&p.tag)
}

pub fn mode_bit() -> u8 {
    NETMODE_BIT
}
