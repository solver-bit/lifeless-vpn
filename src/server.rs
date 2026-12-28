//! Серверная сторона транспорта: рукопожатие (включая продолжение канала
//! после смены сети) и мультиплексор потоков.

use anyhow::{bail, Result};
use bytes::Bytes;
use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::Arc;
use tokio::sync::Mutex;
use std::time::{Duration, Instant};
use tokio::net::TcpStream;
use tokio::sync::mpsc;
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tracing::debug;

use crate::crypto::{self, Cipher, KEY_LEN};
use crate::obfs::{self, Layer, SecureChannel};
use crate::protocol::{
    encode_addr, AUTH_CONFIRM, CMD_AUTH, CMD_CLOSE, CMD_CONNECT, CMD_DATA, CMD_ERR, CMD_OK, CMD_PING,
    CMD_PONG, CMD_SID, CMD_STATS, Frame, FrameDecoder,
};
use crate::transport::{build_frame, ClientCredentials, FRAME_HDR, FLAG_FIN, FLAG_OPEN};
use crate::util;

/// Глубина очередей на канал. 128 кадров по ~16 КБ — это ~2 МБ на
/// направление; дальше включается backpressure через TCP/канал.
const SERVER_EVENT_QUEUE: usize = 64;
const TUNNEL_EVENT_QUEUE: usize = 64;
/// Если target не принимает данные, не держим туннель и канал вечно.
const UPSTREAM_WRITE_TIMEOUT: Duration = Duration::from_secs(30);
/// Клиент шлёт DATA кусками по 16 КБ; всё, что больше, — нарушение протокола
/// и способ раздуть очередь. Закрываем такой канал.
const MAX_CLIENT_DATA: usize = 16 * 1024;

fn rec_hdr(kind: u8, len: usize) -> [u8; 5] {
    let mut h = [0u8; 5];
    util::rng_fill(&mut h[..3]);
    h[0] = kind;
    h[3] = (len >> 8) as u8;
    h[4] = len as u8;
    h
}

/// Проверка ClientHello и извлечение пиннинга.
async fn accept_client_hello<R: tokio::io::AsyncRead + Unpin>(
    rr: &mut obfs::RecordReader<R>,
    layer: Layer,
) -> Result<()> {
    if layer != Layer::Tls {
        return Ok(());
    }
    let (kind, data) = rr.read_record().await.map_err(|e| anyhow::anyhow!("{e}"))?;
    if kind != obfs::REC_HANDSHAKE {
        bail!("not client hello");
    }
    // Валидность ClientHello больше не привязана к статичному пину:
    // ключи подтверждаются AEAD-кадром CMD_AUTH после X25519.
    let _ = obfs::parse_client_hello(&data)?;
    Ok(())
}

/// Полное серверное рукопожатие канала.
pub struct Accepted {
    pub channel: Arc<Channel>,
    /// id auth-ключа, которым аутентифицирован канал (для общих лимитов).
    pub key_id: [u8; 8],
}

#[derive(Clone, Copy)]
pub struct AuthKey {
    pub id: [u8; 8],
    pub key: [u8; KEY_LEN],
}

impl ServerHandshake {
    pub fn first_key(&self) -> Result<[u8; KEY_LEN]> {
        self.auths
            .read()
            .unwrap()
            .first()
            .map(|a| a.key)
            .context("в server.conf нет ни одного auth-ключа")
    }

    pub fn key_by_id(&self, id: &[u8; 8]) -> Option<[u8; KEY_LEN]> {
        self.auths
            .read()
            .unwrap()
            .iter()
            .find(|a| &a.id == id)
            .map(|a| a.key)
    }

    /// Снимок ключей на время рукопожатия, чтобы не держать read-lock
    /// через await и не мешать SIGHUP-перезагрузке.
    pub fn auth_snapshot(&self) -> Vec<AuthKey> {
        self.auths.read().unwrap().clone()
    }
}

/// Общие лимиты одного клиента (по auth key id).
pub struct ClientLimiter {
    shapers: Arc<util::ShaperPair>,
    tunnels: AtomicUsize,
}

impl ClientLimiter {
    pub async fn shape_up(&self, n: usize) {
        self.shapers.shape_up(n).await;
    }

    pub async fn shape_down(&self, n: usize) {
        self.shapers.shape_down(n).await;
    }
}

/// RAII-счётчик туннеля: уменьшает общий лимит при закрытии/ошибке.
pub struct TunnelGuard {
    limiter: Arc<ClientLimiter>,
}

impl TunnelGuard {
    pub fn limiter(&self) -> &Arc<ClientLimiter> {
        &self.limiter
    }
}

impl Drop for TunnelGuard {
    fn drop(&mut self) {
        self.limiter.tunnels.fetch_sub(1, Ordering::Relaxed);
    }
}

/// Реестр лимитов всех клиентов сервера.
///
/// Один и тот же key id делит скорость и лимит туннелей между всеми TCP-
/// каналами и QUIC-соединениями клиента. Клиенты без key id (старый формат)
/// попадают на первый ключ и общий лимит.
pub struct LimitRegistry {
    clients: std::sync::Mutex<HashMap<[u8; 8], Arc<ClientLimiter>>>,
    up_bps: u64,
    down_bps: u64,
    max_tunnels: usize,
}

impl LimitRegistry {
    pub fn new(up_bps: u64, down_bps: u64, max_tunnels: usize) -> Arc<Self> {
        Arc::new(Self {
            clients: std::sync::Mutex::new(HashMap::new()),
            up_bps,
            down_bps,
            max_tunnels,
        })
    }

    fn client(&self, id: [u8; 8]) -> Arc<ClientLimiter> {
        let mut clients = self.clients.lock().unwrap();
        clients
            .entry(id)
            .or_insert_with(|| {
                Arc::new(ClientLimiter {
                    shapers: util::ShaperPair::new(self.up_bps, self.down_bps),
                    tunnels: AtomicUsize::new(0),
                })
            })
            .clone()
    }

    /// Попытаться открыть туннель; None — исчерпан общий лимит клиента.
    pub fn open_tunnel(&self, id: [u8; 8]) -> Option<TunnelGuard> {
        let limiter = self.client(id);
        let prev = limiter.tunnels.fetch_add(1, Ordering::Relaxed);
        if prev >= self.max_tunnels {
            limiter.tunnels.fetch_sub(1, Ordering::Relaxed);
            None
        } else {
            Some(TunnelGuard { limiter })
        }
    }
}

pub struct ServerHandshake {
    /// Все активные auth-ключи. Сервер выбирает по key-id нового клиента,
    /// а старым клиентам без key-id отдаёт первый ключ. Общий Arc с
    /// reload-задачей: SIGHUP обновляет список без перезапуска.
    pub auths: Arc<std::sync::RwLock<Vec<AuthKey>>>,
    pub layer: Layer,
    /// Reality-like fallback; None — старое поведение без probe-resistance.
    pub reality: Option<RealityCfg>,
    pub replay: Arc<std::sync::Mutex<ReplayCache>>,
}

pub struct RealityCfg {
    pub fallback: crate::fallback::FallbackCfg,
    pub active: AtomicUsize,
    pub skew_secs: u64,
    pub early_timeout: Duration,
    pub ch_timeout: Duration,
}

pub struct ReplayCache {
    map: HashMap<[u8; 16], Instant>,
    order: std::collections::VecDeque<[u8; 16]>,
    ttl: Duration,
    max: usize,
}

impl ReplayCache {
    pub fn new(max: usize, ttl: Duration) -> Self {
        Self {
            map: HashMap::new(),
            order: std::collections::VecDeque::new(),
            ttl,
            max: max.max(1),
        }
    }

    /// true — новая пара; false — replay.
    pub fn check_and_insert(&mut self, ts: u32, nonce: &[u8; 12]) -> bool {
        let now = Instant::now();
        while let Some(front) = self.order.front() {
            let key = *front;
            match self.map.get(&key) {
                Some(t) if now.duration_since(*t) > self.ttl => {
                    self.order.pop_front();
                    self.map.remove(&key);
                }
                _ => break,
            }
        }
        let mut key = [0u8; 16];
        key[..4].copy_from_slice(&ts.to_be_bytes());
        key[4..].copy_from_slice(nonce);
        if self.map.contains_key(&key) {
            return false;
        }
        self.map.insert(key, now);
        self.order.push_back(key);
        while self.order.len() > self.max {
            if let Some(old) = self.order.pop_front() {
                self.map.remove(&old);
            }
        }
        true
    }
}

#[derive(Default)]
pub struct SessionStore {
    map: HashMap<[u8; 16], [u8; KEY_LEN]>,
    order: std::collections::VecDeque<[u8; 16]>,
}

impl SessionStore {
    pub fn insert(&mut self, sid: [u8; 16], k: [u8; KEY_LEN]) {
        if self.map.get(&sid).is_some() {
            return;
        }
        self.map.insert(sid, k);
        self.order.push_back(sid);
        while self.order.len() > 512 {
            let old = self.order.pop_front().unwrap();
            self.map.remove(&old);
        }
    }
    pub fn get(&self, sid: &[u8; 16]) -> Option<[u8; KEY_LEN]> {
        self.map.get(sid).copied()
    }
}

pub enum HandshakeOutcome {
    Tunnel(Accepted),
    Fallback {
        tcp: TcpStream,
        first_record: Vec<u8>,
        sni: Option<String>,
        reason: &'static str,
    },
}

struct ChMeta {
    canon: Vec<u8>,
    ts: u32,
    sni: Option<String>,
}

struct CgData {
    has_resume: bool,
    cli_send_seq: u64,
    cli_recv_seq: u64,
    cli_pub: [u8; 32],
    key_id: Option<[u8; 8]>,
    resume_tag: [u8; 8],
}

enum CgError {
    EarlyTag,
    Read(anyhow::Error),
}

/// Прочитать первый TLS-record, не заглядывая в следующие байты.
async fn read_first_tls_record(tcp: &mut TcpStream, timeout: Duration) -> Result<Vec<u8>> {
    let mut hdr = [0u8; 5];
    tokio::time::timeout(timeout, tcp.read_exact(&mut hdr))
        .await
        .context("CH header timeout")??;
    let len = u16::from_be_bytes([hdr[3], hdr[4]]) as usize;
    if len == 0 || len > 16384 + 2048 {
        bail!("bad record len");
    }
    if hdr[0] != obfs::REC_HANDSHAKE || hdr[1] != 0x03 || !(0x01..=0x03).contains(&hdr[2]) {
        bail!("not a TLS handshake record");
    }
    let mut rec = Vec::with_capacity(5 + len);
    rec.extend_from_slice(&hdr);
    rec.resize(5 + len, 0);
    tokio::time::timeout(timeout, tcp.read_exact(&mut rec[5..]))
        .await
        .context("CH body timeout")??;
    Ok(rec)
}

pub async fn server_handshake(tcp: TcpStream, hs: &ServerHandshake) -> Result<HandshakeOutcome> {
    if hs.layer != Layer::Tls {
        let (rd, wr) = tcp.into_split();
        let mut rr = obfs::RecordReader::new(rd, hs.layer);
        let mut rw = obfs::RecordWriter::new(wr, hs.layer);
        let cg = match read_cg(&mut rr, hs, None, None).await {
            Ok(cg) => cg,
            Err(CgError::Read(e)) => return Err(e),
            Err(CgError::EarlyTag) => unreachable!(),
        };
        let key = match cg.key_id {
            Some(id) => hs
                .key_by_id(&id)
                .context("клиент прислал неизвестный auth key-id")?,
            None => hs.first_key()?,
        };
        return finish_handshake(rr, rw, &key, cg)
            .await
            .map(HandshakeOutcome::Tunnel);
    }

    let mut tcp = tcp;
    let ch_timeout = hs
        .reality
        .as_ref()
        .map(|r| r.ch_timeout)
        .unwrap_or(Duration::from_secs(2));
    let first = match read_first_tls_record(&mut tcp, ch_timeout).await {
        Ok(r) => r,
        Err(e) => {
            if hs.reality.is_some() {
                return Ok(HandshakeOutcome::Fallback {
                    tcp,
                    first_record: Vec::new(),
                    sni: None,
                    reason: "bad first record",
                });
            }
            let (_, wr) = tcp.into_split();
            let mut rw = obfs::RecordWriter::new(wr, hs.layer);
            let _ = rw.write_malformed().await;
            let _ = rw.flush().await;
            bail!("client hello: {e}");
        }
    };

    let info = match obfs::parse_client_hello_full(&first) {
        Ok(i) => Some(i),
        Err(e) => {
            if hs.reality.is_some() {
                return Ok(HandshakeOutcome::Fallback {
                    tcp,
                    first_record: first,
                    sni: None,
                    reason: "bad client hello",
                });
            }
            // Без fallback не ломаем старых клиентов: старому серверу
            // достаточно было random в теле ClientHello.
            if obfs::parse_client_hello(&first[5..]).is_err() {
                let (_, wr) = tcp.into_split();
                let mut rw = obfs::RecordWriter::new(wr, hs.layer);
                let _ = rw.write_malformed().await;
                let _ = rw.flush().await;
                bail!("client hello: {e}");
            }
            None
        }
    };
    let sni = info.as_ref().and_then(|i| i.sni.clone());

    let mut meta = None;
    let mut selected_key = None;
    if let Some(reality) = &hs.reality {
        let info = info.as_ref().expect("reality требует разобранный CH");
        let now = util::now_nanos() / 1_000_000_000;
        let mut last_err = None;
        let auths = hs.auth_snapshot();
        for auth in &auths {
            match obfs::verify_client_hello(&first, &auth.key, now, reality.skew_secs) {
                Ok((ts, nonce)) => {
                    selected_key = Some(auth.key);
                    let fresh = hs.replay.lock().unwrap().check_and_insert(ts, &nonce);
                    if !fresh {
                        return Ok(HandshakeOutcome::Fallback {
                            tcp,
                            first_record: first,
                            sni,
                            reason: "replay",
                        });
                    }
                    meta = Some(ChMeta {
                        canon: info.canon.clone(),
                        ts,
                        sni: info.sni.clone(),
                    });
                    break;
                }
                Err(e) => last_err = Some(e),
            }
        }
        if selected_key.is_none() {
            debug!(
                "fallback: CH MAC: {}",
                last_err
                    .map(|e| e.to_string())
                    .unwrap_or_else(|| "нет auth-ключей".into())
            );
            return Ok(HandshakeOutcome::Fallback {
                tcp,
                first_record: first,
                sni,
                reason: "bad mac",
            });
        }
    }

    let (rd, wr) = tcp.into_split();
    let mut rr = obfs::RecordReader::new(rd, hs.layer);
    let mut rw = obfs::RecordWriter::new(wr, hs.layer);
    let cg = match read_cg(&mut rr, hs, meta.as_ref(), selected_key.as_ref()).await {
        Ok(cg) => cg,
        Err(CgError::EarlyTag) => {
            let rd = rr.into_inner();
            let wr = rw.into_inner();
            let tcp = rd.reunite(wr).map_err(|e| anyhow::anyhow!("reunite: {e}"))?;
            return Ok(HandshakeOutcome::Fallback {
                tcp,
                first_record: first,
                sni,
                reason: "early tag",
            });
        }
        Err(CgError::Read(e)) => {
            if hs.reality.is_some() {
                let rd = rr.into_inner();
                let wr = rw.into_inner();
                let tcp = rd.reunite(wr).map_err(|e| anyhow::anyhow!("reunite: {e}"))?;
                return Ok(HandshakeOutcome::Fallback {
                    tcp,
                    first_record: first,
                    sni,
                    reason: "no cg",
                });
            }
            return Err(e);
        }
    };
    let key = match selected_key {
        Some(key) => key,
        None => match cg.key_id {
            Some(id) => hs
                .key_by_id(&id)
                .context("клиент прислал неизвестный auth key-id")?,
            None => hs.first_key()?,
        },
    };
    finish_handshake(rr, rw, &key, cg)
        .await
        .map(HandshakeOutcome::Tunnel)
}

async fn read_cg(
    rr: &mut obfs::RecordReader<tokio::net::tcp::OwnedReadHalf>,
    hs: &ServerHandshake,
    meta: Option<&ChMeta>,
    selected_key: Option<&[u8; KEY_LEN]>,
) -> std::result::Result<CgData, CgError> {
    let timeout = if meta.is_some() {
        hs.reality
            .as_ref()
            .map(|r| r.early_timeout)
            .unwrap_or(Duration::from_secs(6))
    } else {
        Duration::from_secs(6)
    };
    let deadline = tokio::time::Instant::now() + timeout;
    let want_early = meta.is_some();
    let mut got = Vec::with_capacity(128);
    let mut parsed = false;
    let mut has_resume = false;
    let mut cli_send_seq = 0u64;
    let mut cli_recv_seq = 0u64;
    let mut cli_pub = [0u8; 32];
    let mut key_id = None;
    let mut resume_tag = [0u8; 8];

    while !parsed {
        let (kind, data) = match tokio::time::timeout_at(deadline, rr.read_record()).await {
            Ok(Ok(v)) => v,
            Ok(Err(e)) => return Err(CgError::Read(anyhow::anyhow!("{e}"))),
            Err(_) => return Err(CgError::Read(anyhow::anyhow!("таймаут CG"))),
        };
        if kind != obfs::REC_APP {
            continue;
        }
        got.extend_from_slice(&data);
        if got.len() < 1 + 8 + 8 + 32 {
            continue;
        }
        let mut i = 0;
        let flags = got[i];
        has_resume = flags & 1 != 0;
        let has_key_id = flags & 2 != 0;
        i += 1;
        if has_resume {
            if got.len() < i + 4 {
                continue;
            }
            i += 4;
        }
        let need = i
            + 8
            + 8
            + 32
            + if has_key_id { 8 } else { 0 }
            + if has_resume { 8 } else { 0 };
        let total = need + if want_early { 32 } else { 0 };
        if got.len() < total {
            continue;
        }
        cli_send_seq = u64::from_le_bytes(got[i..i + 8].try_into().unwrap());
        i += 8;
        cli_recv_seq = u64::from_le_bytes(got[i..i + 8].try_into().unwrap());
        i += 8;
        cli_pub.copy_from_slice(&got[i..i + 32]);
        i += 32;
        if has_key_id {
            let mut id = [0u8; 8];
            id.copy_from_slice(&got[i..i + 8]);
            key_id = Some(id);
            i += 8;
        }
        if has_resume {
            resume_tag.copy_from_slice(&got[i..i + 8]);
        }
        if let Some(meta) = meta {
            let Some(key) = selected_key else {
                return Err(CgError::Read(anyhow::anyhow!(
                    "Reality: не выбран auth-ключ"
                )));
            };
            let expect = obfs::early_tag(key, &meta.canon, &cli_pub, meta.ts);
            if !crypto::ct_eq_bytes(&got[need..need + 32], &expect) {
                return Err(CgError::EarlyTag);
            }
        }
        parsed = true;
    }

    Ok(CgData {
        has_resume,
        cli_send_seq,
        cli_recv_seq,
        cli_pub,
        key_id,
        resume_tag,
    })
}

async fn finish_handshake(
    mut rr: obfs::RecordReader<tokio::net::tcp::OwnedReadHalf>,
    mut rw: obfs::RecordWriter<tokio::net::tcp::OwnedWriteHalf>,
    auth: &[u8; KEY_LEN],
    cg: CgData,
) -> Result<Accepted> {
    debug!(
        "CG resume={} seqs={}/{}",
        cg.has_resume, cg.cli_send_seq, cg.cli_recv_seq
    );
    let mut sk = [0u8; 32];
    util::rng_fill(&mut sk);
    let secret = x25519_dalek::StaticSecret::from(sk);
    let my_pub = x25519_dalek::PublicKey::from(&secret).to_bytes();
    let shared = secret.diffie_hellman(&x25519_dalek::PublicKey::from(cg.cli_pub));
    if !shared.was_contributory() {
        bail!("x25519 zero");
    }
    let mut sid = [0u8; 16];
    util::rng_fill(&mut sid);
    let (tx, rx, txp, rxp) = crate::transport::session_dirs(
        shared.as_bytes(),
        &cg.cli_pub,
        &my_pub,
        auth,
        &sid,
        false,
    );
    let _ = cg.resume_tag;
    let sg = {
        let mut v = Vec::with_capacity(49);
        v.push(2u8);
        v.extend_from_slice(&my_pub);
        v.extend_from_slice(&sid);
        v
    };
    rw.write_data(&sg).await.map_err(|e| anyhow::anyhow!("{e}"))?;
    rw.flush().await.map_err(|e| anyhow::anyhow!("{e}"))?;

    let channel = Channel {
        w: Mutex::new(rw),
        r: Mutex::new(rr),
        tx_cipher: Mutex::new(Cipher::new(&tx, txp, cg.cli_recv_seq, 0)),
        rx_cipher: Mutex::new(Cipher::new(&rx, rxp, 0, cg.cli_send_seq)),
        alive: AtomicBool::new(true),
        sid,
    };

    let mut dec = FrameDecoder::new();
    let deadline = tokio::time::Instant::now() + Duration::from_secs(6);
    loop {
        let data = tokio::time::timeout_at(deadline, channel.recv())
            .await
            .map_err(|_| anyhow::anyhow!("таймаут подтверждения ключа клиента"))?
            .map_err(|e| anyhow::anyhow!("{e}"))?;
        if !dec.recv(&data) {
            bail!("битый кадр подтверждения ключа клиента");
        }
        let mut confirmed = false;
        for f in dec.take() {
            if f.cmd == CMD_AUTH && f.payload.as_ref() == AUTH_CONFIRM {
                confirmed = true;
            }
        }
        if confirmed {
            break;
        }
    }
    channel
        .send(&build_frame(CMD_AUTH, 0, 0, AUTH_CONFIRM))
        .await
        .map_err(|e| anyhow::anyhow!("key confirm: {e}"))?;
    Ok(Accepted {
        channel: Arc::new(channel),
        key_id: crypto::auth_key_id(auth),
    })
}

/// Канал на сервере.
pub struct Channel {
    w: Mutex<obfs::RecordWriter<tokio::net::tcp::OwnedWriteHalf>>,
    r: Mutex<obfs::RecordReader<tokio::net::tcp::OwnedReadHalf>>,
    tx_cipher: Mutex<Cipher>,
    rx_cipher: Mutex<Cipher>,
    pub alive: AtomicBool,
    pub sid: [u8; 16],
}

impl Channel {
    pub async fn send(&self, payload: &[u8]) -> std::io::Result<()> {
        if !self.alive.load(Ordering::Relaxed) {
            return Err(std::io::Error::new(std::io::ErrorKind::BrokenPipe, "closed"));
        }
        // Весь кадр пишется под одним локом: record-куски разных кадров
        // не должны перемешиваться.
        let cipher = self.tx_cipher.lock().await;
        let mut w = self.w.lock().await;
        let mut off = 0;
        while off < payload.len() {
            let n = obfs::app_record_len().min(payload.len() - off).max(1);
            let mut chunk = payload[off..off + n].to_vec();
            cipher.seal(&mut chunk);
            w.write_record(obfs::REC_APP, &chunk).await?;
            off += n;
        }
        w.flush().await?;
        Ok(())
    }

    pub async fn recv(&self) -> std::io::Result<Vec<u8>> {
        loop {
            let (kind, mut data) = match {
                let mut r = self.r.lock().await;
                r.read_record().await
            } {
                Ok(v) => v,
                Err(e) => {
                    tracing::debug!("srv Channel::recv read error: {}", e);
                    return Err(e);
                }
            };
            if kind != obfs::REC_APP { continue; }
            match self.rx_cipher.lock().await.open(&mut data) {
                Ok(()) => return Ok(data),
                Err(e) => {
                    tracing::debug!("srv Channel::recv AEAD error: {}", e);
                    return Err(std::io::Error::new(
                        std::io::ErrorKind::InvalidData, e.to_string()));
                }
            }
        }
    }
}

/// Мутабельное состояние потока на сервере.
pub struct ServerStream {
    pub slot: Arc<Channel>,
    pub upstream: Option<Arc<UpstreamW>>,
}

pub struct UpstreamW(pub Arc<tokio::sync::Mutex<tokio::net::tcp::OwnedWriteHalf>>);

pub type ServerSink = mpsc::UnboundedSender<ServerEvent>;

pub enum ServerEvent {
    Data { tid: u64, flags: u8, data: Bytes, slot: Arc<Channel> },
    Close { tid: u64 },
    Control(Frame),
    Ping { ts: Vec<u8> },
}

// ---------------------------------------------------------------------------
// Сервер
// ---------------------------------------------------------------------------

use crate::config::{self, OBFS_TLS};
use crate::crypto::{client_auth_key, Master};
use anyhow::Context as _;
use tokio::net::TcpListener;
use tokio::sync::Mutex as AsyncMutex;

pub struct ServerSettings {
    pub listen: Vec<SocketAddr>,
    /// UDP-адрес QUIC, если включён.
    pub quic: Option<SocketAddr>,
    pub quic_cert: Option<std::path::PathBuf>,
    pub quic_key: Option<std::path::PathBuf>,
    pub obfs: String,
    pub master: Master,
    /// auth-ключи клиентов.
    pub auth: Vec<[u8; KEY_LEN]>,
    pub up_bps: u64,
    pub down_bps: u64,
    pub blacklist: Vec<String>,
    pub max_tunnels_per_client: usize,
    pub udp: bool,
    pub udp_allow_private: bool,
    pub fallback: Option<crate::fallback::FallbackCfg>,
    pub reality_skew_secs: u64,
    pub reality_early_timeout: Duration,
    pub reality_ch_timeout: Duration,
    /// Путь к server.conf для SIGHUP-перезагрузки auth/blacklist.
    pub config_path: Option<std::path::PathBuf>,
}

impl ServerSettings {
    pub fn from_conf(c: &config::ServerConf, master: Master) -> Result<Self> {
        let mut auth = Vec::new();
        for (_name, hexkey) in &c.auth {
            let ck = crate::crypto::ClientKey::from_hex(hexkey)?;
            auth.push(client_auth_key(&ck.0));
        }
        let fallback_sni = c
            .fallback_sni
            .clone()
            .or_else(|| config::obfs_sni(&c.obfs))
            .unwrap_or_else(|| "www.microsoft.com".to_string());
        let fallback = c.fallback.as_ref().map(|target| crate::fallback::FallbackCfg {
            target: target.clone(),
            sni: fallback_sni.clone(),
            allow: if c.fallback_allow.is_empty() {
                vec![fallback_sni.clone()]
            } else {
                c.fallback_allow.clone()
            },
            follow_sni: c.fallback_follow_sni,
            max_conns: c.fallback_max_conns,
            idle_secs: c.fallback_idle_secs,
            max_bytes: c.fallback_max_bytes,
            max_secs: c.fallback_max_secs,
        });
        Ok(Self {
            listen: c.listen.clone(),
            quic: c.quic,
            quic_cert: None,
            quic_key: None,
            obfs: c.obfs.clone(),
            master,
            auth,
            up_bps: c.up_mbps as u64 * 1_000_000,
            down_bps: c.down_mbps as u64 * 1_000_000,
            blacklist: c.censor_blacklist.clone(),
            max_tunnels_per_client: 512,
            udp: c.udp,
            udp_allow_private: c.udp_allow_private,
            fallback,
            reality_skew_secs: c.reality_skew_secs,
            reality_early_timeout: Duration::from_millis(c.reality_early_timeout_ms),
            reality_ch_timeout: Duration::from_millis(c.reality_ch_timeout_ms),
            config_path: None,
        })
    }
}

struct ServerState {
    hs: ServerHandshake,
    routing: Arc<std::sync::RwLock<crate::transport::Routing>>,
    limits: Arc<LimitRegistry>,
}

pub async fn run(settings: ServerSettings) -> Result<()> {
    if settings.auth.is_empty() {
        bail!("в server.conf нет ни одного auth-ключа");
    }
    let auths: Vec<AuthKey> = settings
        .auth
        .iter()
        .map(|key| AuthKey {
            id: crypto::auth_key_id(key),
            key: *key,
        })
        .collect();
    let auths = Arc::new(std::sync::RwLock::new(auths));
    let routing = crate::transport::Routing {
        rewrite: false,
        direct: false,
        socks5: None,
        blacklist: settings.blacklist.clone(),
    };
    let routing = Arc::new(std::sync::RwLock::new(routing));
    let reality = settings.fallback.clone().map(|fb| RealityCfg {
        fallback: fb,
        active: AtomicUsize::new(0),
        skew_secs: settings.reality_skew_secs,
        early_timeout: settings.reality_early_timeout,
        ch_timeout: settings.reality_ch_timeout,
    });
    let replay_ttl = Duration::from_secs(settings.reality_skew_secs.saturating_mul(2).max(1));
    let replay = Arc::new(std::sync::Mutex::new(ReplayCache::new(8192, replay_ttl)));
    let hs = ServerHandshake {
        auths: auths.clone(),
        layer: Layer::from_obfs(&settings.obfs),
        reality,
        replay,
    };
    if settings.fallback.is_some() {
        tracing::info!("Reality-like fallback включён: неопознанный TLS уходит на cover");
    }
    let quic_routing = routing.clone();
    let limits = LimitRegistry::new(
        settings.up_bps,
        settings.down_bps,
        settings.max_tunnels_per_client,
    );
    let quic_limits = limits.clone();
    let state = Arc::new(ServerState {
        hs,
        routing: routing.clone(),
        limits,
    });
    let mut handles = Vec::new();
    if let Some(addr) = settings.quic {
        let cert = settings
            .quic_cert
            .clone()
            .context("QUIC включён, но не задан путь к сертификату")?;
        let key = settings
            .quic_key
            .clone()
            .context("QUIC включён, но не задан путь к ключу")?;
        for p in [&cert, &key] {
            if !p.exists() {
                bail!("нет файла {} (нужен для QUIC)", p.display());
            }
        }
        let auth = auths.clone();
        let udp_cfg = crate::udp::UdpConfig {
            enabled: settings.udp,
            allow_private: settings.udp_allow_private,
            ..Default::default()
        };
        if settings.udp {
            tracing::info!("UDP-релей включён (QUIC DATAGRAM, SOCKS5 UDP ASSOCIATE)");
        } else {
            tracing::info!("UDP-релей выключен (udp: off)");
        }
        handles.push(tokio::spawn(async move {
            if let Err(e) = crate::quic::run_server(
                addr,
                cert,
                key,
                auth,
                quic_routing,
                quic_limits,
                udp_cfg,
            )
            .await
            {
                tracing::error!("QUIC-сервер остановлен: {e}");
            }
        }));
    }
    for addr in settings.listen.clone() {
        let listener = TcpListener::bind(addr)
            .await
            .with_context(|| format!("не удалось занять {addr} (порт занят? нужен root для :443?)"))?;
        tracing::info!(%addr, obfs = %settings.obfs, "сервер Lifeless v2 слушает");
        let st = state.clone();
        let limit = settings.max_tunnels_per_client;
        handles.push(tokio::spawn(async move {
            serve_listener(listener, st, limit).await;
        }));
    }
    if let Some(path) = settings.config_path.clone() {
        let auths = auths.clone();
        let routing = routing.clone();
        handles.push(tokio::spawn(async move {
            reload_loop(path, auths, routing).await;
        }));
    }
    for h in handles {
        let _ = h.await;
    }
    Ok(())
}

/// SIGHUP: перечитать `auth:` и `blacklist:` из того же `server.conf`.
///
/// Список ключей обновляется атомарно: уже установленные каналы продолжают
/// работать, новые рукопожатия используют новый набор.
async fn reload_loop(
    path: std::path::PathBuf,
    auths: Arc<std::sync::RwLock<Vec<AuthKey>>>,
    routing: Arc<std::sync::RwLock<crate::transport::Routing>>,
) {
    #[cfg(unix)]
    {
        use tokio::signal::unix::{signal, SignalKind};
        let mut hup = match signal(SignalKind::hangup()) {
            Ok(s) => s,
            Err(e) => {
                tracing::warn!("не удалось подписаться на SIGHUP: {e}");
                return;
            }
        };
        while hup.recv().await.is_some() {
            match reload_once(&path, &auths, &routing) {
                Ok((keys, blocked)) => tracing::info!(
                    "конфиг перечитан по SIGHUP: ключей {keys}, blacklist-записей {blocked}"
                ),
                Err(e) => tracing::warn!(
                    "SIGHUP: не удалось перечитать {}: {e}; оставляю старые ключи",
                    path.display()
                ),
            }
        }
    }
    #[cfg(not(unix))]
    {
        let _ = (path, auths, routing);
    }
}

fn reload_once(
    path: &std::path::Path,
    auths: &Arc<std::sync::RwLock<Vec<AuthKey>>>,
    routing: &Arc<std::sync::RwLock<crate::transport::Routing>>,
) -> Result<(usize, usize)> {
    let text = std::fs::read_to_string(path)
        .with_context(|| format!("не могу прочитать {}", path.display()))?;
    let conf = crate::config::parse_server_conf(&text)?;
    let mut fresh = Vec::with_capacity(conf.auth.len());
    for (_name, hexkey) in &conf.auth {
        let ck = crypto::ClientKey::from_hex(hexkey)?;
        let key = client_auth_key(&ck.0);
        fresh.push(AuthKey {
            id: crypto::auth_key_id(&key),
            key,
        });
    }
    if fresh.is_empty() {
        bail!("в новом server.conf нет ни одного auth-ключа");
    }
    let blocked = conf.censor_blacklist.len();
    *auths.write().unwrap() = fresh;
    routing.write().unwrap().blacklist = conf.censor_blacklist;
    Ok((conf.auth.len(), blocked))
}

async fn serve_listener(listener: TcpListener, state: Arc<ServerState>, max_tunnels: usize) {
    let active = Arc::new(AtomicUsize::new(0));
    loop {
        let (sock, peer) = match listener.accept().await {
            Ok(x) => x,
            Err(_) => continue,
        };
        if active.load(Ordering::Relaxed) >= max_tunnels * 4 {
            drop(sock);
            continue;
        }
        let st = state.clone();
        let active = active.clone();
        active.fetch_add(1, Ordering::Relaxed);
        tokio::spawn(async move {
            let res = handle_channel(sock, st).await;
            if let Err(e) = res {
                debug!(%peer, "канал закрыт: {e}");
            }
            active.fetch_sub(1, Ordering::Relaxed);
        });
    }
}

async fn handle_channel(tcp: TcpStream, state: Arc<ServerState>) -> Result<()> {
    tcp.set_nodelay(true).ok();
    let peer = tcp.peer_addr().ok();
    let outcome = server_handshake(tcp, &state.hs).await?;
    let accepted = match outcome {
        HandshakeOutcome::Tunnel(a) => a,
        HandshakeOutcome::Fallback {
            tcp,
            first_record,
            sni,
            reason,
        } => {
            if let Some(reality) = &state.hs.reality {
                debug!(?peer, ?sni, reason, "fallback на cover");
                let _ = crate::fallback::serve(
                    tcp,
                    first_record,
                    sni,
                    &reality.fallback,
                    &reality.active,
                )
                .await;
            }
            return Ok(());
        }
    };
    let ch = accepted.channel;
    let client_id = accepted.key_id;
    // Ограниченная очередь событий канала: если upstream/клиент не успевает,
    // чтение из сокета останавливается, а не копит память без предела.
    let (tx, mut rx) = mpsc::channel::<ServerEvent>(SERVER_EVENT_QUEUE);
    // читатель канала
    let ch_rd = ch.clone();
    let tx_rd = tx.clone();
    let reader = tokio::spawn(async move {
        let mut dec = FrameDecoder::new();
        loop {
            let data = match ch_rd.recv().await {
                Ok(d) => d,
                Err(e) => {
                    tracing::debug!("srv reader break: {}", e);
                    break;
                }
            };
            if !dec.recv(&data) {
                break;
            }
            for f in dec.take() {
                tracing::debug!("srv rx cmd=0x{:02x} len={}", f.cmd, f.payload.len());
                match f.cmd {
                    CMD_DATA => {
                        if f.payload.len() < FRAME_HDR {
                            continue;
                        }
                        let tid = u64::from_le_bytes(f.payload[0..8].try_into().unwrap());
                        let flags = f.payload[8];
                        let pad = f.payload[9] as usize;
                        if f.payload.len() < FRAME_HDR + pad {
                            continue;
                        }
                        let payload = f.payload.slice(FRAME_HDR..f.payload.len() - pad);
                        if payload.len() > MAX_CLIENT_DATA {
                            tracing::warn!(
                                "клиент прислал DATA {} байт (лимит {}), закрываю канал",
                                payload.len(),
                                MAX_CLIENT_DATA
                            );
                            return;
                        }
                        let ev = ServerEvent::Data {
                            tid,
                            flags,
                            data: payload,
                            slot: ch_rd.clone(),
                        };
                        if tx_rd.send(ev).await.is_err() {
                            return;
                        }
                    }
                    CMD_CONNECT | CMD_OK | CMD_ERR | CMD_CLOSE => {
                        if tx_rd.send(ServerEvent::Control(f)).await.is_err() {
                            return;
                        }
                    }
                    CMD_PING => {
                        let ev = ServerEvent::Ping { ts: f.payload.to_vec() };
                        if tx_rd.send(ev).await.is_err() {
                            return;
                        }
                    }
                    _ => {}
                }
            }
        }
    });

    let tunnels_arc: Arc<AsyncMutex<HashMap<u64, Arc<AsyncMutex<Tunnel>>>>> =
        Arc::new(AsyncMutex::new(HashMap::new()));
    let (ev_tx, mut ev_rx) = mpsc::channel::<TunnelEvent>(TUNNEL_EVENT_QUEUE);
    loop {
        tokio::select! {
            maybe_ev = rx.recv() => {
                let Some(ev) = maybe_ev else { break };
                match ev {
            ServerEvent::Data { tid, flags, data, slot } => {
                if let Some(t) = tunnels_arc.lock().await.get(&tid).cloned() {
                    if flags & FLAG_FIN != 0 {
                        // маркер конца потока от клиента
                        let t = t.lock().await;
                        let _ = t.finish().await;
                        continue;
                    }
                    // Пишем в upstream последовательно, в порядке кадров.
                    // Spawn на каждый DATA-кадр ломал порядок байтов.
                    let res = {
                        let t = t.lock().await;
                        t.from_client(data).await
                    };
                    if let Err(e) = res {
                        tracing::debug!("upstream write tid={tid}: {e}");
                        tunnels_arc.lock().await.remove(&tid);
                        let _ = ch
                            .send(&build_frame(CMD_ERR, tid, 0, &tid.to_le_bytes()))
                            .await;
                    }
                } else {
                    let _ = slot.send(&build_frame(CMD_ERR, tid, 0, &tid.to_le_bytes()));
                }
            }
            ServerEvent::Control(f) => {
                if f.cmd == CMD_CONNECT {
                    if f.payload.len() < 8 { continue; }
                    let tid = u64::from_le_bytes(f.payload[0..8].try_into().unwrap());
                    let Ok((host, port)) = crate::protocol::decode_addr(&f.payload[8..]) else {
                        let _ = ch.send(&build_frame(CMD_ERR, tid, 0, &tid.to_le_bytes())).await;
                        continue;
                    };
                    tracing::debug!("CMD_CONNECT tid={} target={}:{}", tid, host, port);
                    let Some(guard) = state.limits.open_tunnel(client_id) else {
                        tracing::debug!("лимит туннелей клиента исчерпан (tid={tid})");
                        let _ = ch.send(&build_frame(CMD_ERR, tid, 0, &tid.to_le_bytes())).await;
                        continue;
                    };
                    let ch2 = ch.clone();
                    let ev = ev_tx.clone();
                    let routing = state.routing.read().unwrap().clone();
                    let tunnels_arc2 = tunnels_arc.clone();
                    tokio::spawn(async move {
                        tracing::debug!("Tunnel::start tid={} begin", tid);
                        match Tunnel::start(
                            tid,
                            host.clone(),
                            port,
                            ch2.clone(),
                            ev.clone(),
                            routing,
                            guard,
                        )
                        .await
                        {
                            Ok(t) => {
                                tracing::debug!("Tunnel::start tid={} OK (upstream {}:{})", tid, host, port);
                                let twin = Arc::new(AsyncMutex::new(t));
                                tunnels_arc2.lock().await.insert(tid, twin);
                                let _ = ch2.send(&build_frame(CMD_OK, tid, 0, &tid.to_le_bytes())).await;
                                tracing::debug!("CMD_OK sent tid={}", tid);
                            }
                            Err(e) => {
                                tracing::debug!("Tunnel::start tid={} FAILED: {}", tid, e);
                                let _ = ch2.send(&build_frame(CMD_ERR, tid, 0, &tid.to_le_bytes())).await;
                            }
                        }
                    });
                    continue;
                } else if f.cmd == CMD_CLOSE {
                    let tid = u64::from_le_bytes(f.payload[..8.min(f.payload.len())].to_vec().try_into().unwrap_or([0; 8]));
                    tunnels_arc.lock().await.remove(&tid);
                }
            }
            ServerEvent::Ping { ts } => {
                if !ts.is_empty() {
                    let _ = ch.send(&build_frame(CMD_PONG, 0, 0, &ts)).await;
                }
            }
            ServerEvent::Close { tid } => {
                tunnels_arc.lock().await.remove(&tid);
            }
                }
            }
            maybe_tev = ev_rx.recv() => {
                let Some(tev) = maybe_tev else { break };
                match tev {
                    TunnelEvent::Data { tid, data } => {
                        let _ = ch.send(&build_frame(CMD_DATA, tid, 0, &data)).await;
                    }
                    TunnelEvent::Eof { tid } => {
                        let _ = ch.send(&build_frame(CMD_DATA, tid, FLAG_FIN, b"")).await;
                        tunnels_arc.lock().await.remove(&tid);
                    }
                }
            }
        }
    }
    drop(ch);
    reader.abort();
    Ok(())
}

pub enum TunnelEvent {
    Data { tid: u64, data: Vec<u8> },
    Eof { tid: u64 },
}

/// Один проксируемый поток.
pub struct Tunnel {
    pub tid: u64,
    pub up: Arc<AsyncMutex<tokio::net::tcp::OwnedWriteHalf>>,
    /// Общий лимит клиента + счётчик туннелей (уменьшается при Drop).
    guard: TunnelGuard,
    /// Чтение из upstream. При закрытии туннеля его нужно прервать, иначе
    /// задача продолжит вычитывать upstream и слать orphan-DATA клиенту.
    down_task: Option<tokio::task::JoinHandle<()>>,
    pub eof_sent: bool,
}

impl Drop for Tunnel {
    fn drop(&mut self) {
        if let Some(task) = self.down_task.take() {
            task.abort();
        }
    }
}

impl Tunnel {
    #[allow(clippy::too_many_arguments)]
    pub async fn start(
        tid: u64,
        host: String,
        port: u16,
        ch: Arc<Channel>,
        ev: mpsc::Sender<TunnelEvent>,
        routing: crate::transport::Routing,
        guard: TunnelGuard,
    ) -> Result<Self> {
        if routing.is_blocked(&host) {
            bail!("host {host} заблокирован blacklist");
        }
        tracing::debug!("Tunnel::start tid={} target={}:{}", tid, host, port);
        let target = format!("{host}:{port}");
        let mut up: TcpStream = tokio::time::timeout(Duration::from_secs(5), async move {
            let addr = match target.parse::<SocketAddr>() {
                Ok(a) => a,
                Err(_) => {
                    let mut it = tokio::net::lookup_host(&target)
                        .await
                        .with_context(|| format!("DNS: {target}"))?;
                    it.next().context("DNS: адрес не найден")?
                }
            };
            crate::transport::open_tcp(addr).await
        })
        .await
        .context("upstream timeout")??;
        tracing::debug!("Tunnel::start tid={} upstream connected", tid);
        let (ur, uw) = up.into_split();
        let uw = Arc::new(AsyncMutex::new(uw));
        let ur = Arc::new(AsyncMutex::new(ur));
        let ev2 = ev.clone();
        let limiter = guard.limiter().clone();
        let down_task = tokio::spawn(async move {
            let mut buf = vec![0u8; 16 * 1024];
            loop {
                let n = {
                    let mut r = ur.lock().await;
                    use tokio::io::AsyncReadExt;
                    match r.read(&mut buf).await {
                        Ok(0) | Err(_) => 0,
                        Ok(n) => n,
                    }
                };
                if n == 0 {
                    break;
                }
                limiter.shape_down(n).await;
                let ev = TunnelEvent::Data {
                    tid,
                    data: buf[..n].to_vec(),
                };
                if ev2.send(ev).await.is_err() {
                    break;
                }
            }
            let _ = ev2.send(TunnelEvent::Eof { tid }).await;
        });
        let _ = ch;
        Ok(Self {
            tid,
            up: uw,
            guard,
            down_task: Some(down_task),
            eof_sent: false,
        })
    }

    pub async fn from_client(&self, data: Bytes) -> Result<()> {
        use tokio::io::AsyncWriteExt;
        self.guard.limiter().shape_up(data.len()).await;
        let mut w = self.up.lock().await;
        match tokio::time::timeout(UPSTREAM_WRITE_TIMEOUT, w.write_all(&data)).await {
            Ok(Ok(())) => Ok(()),
            Ok(Err(e)) => Err(e.into()),
            Err(_) => anyhow::bail!("таймаут записи в upstream"),
        }
    }

    pub async fn finish(&self) -> Result<()> {
        use tokio::io::AsyncWriteExt;
        let mut w = self.up.lock().await;
        let _ = w.shutdown().await;
        Ok(())
    }
}

pub fn default_obfs() -> String {
    config::make_obfs(OBFS_TLS, &[])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn replay_cache_rejects_duplicate() {
        let mut c = ReplayCache::new(8, Duration::from_secs(10));
        let nonce = [7u8; 12];
        assert!(c.check_and_insert(100, &nonce));
        assert!(!c.check_and_insert(100, &nonce));
        let mut n2 = nonce;
        n2[0] = 8;
        assert!(c.check_and_insert(100, &n2));
    }

    #[test]
    fn limit_registry_counts_tunnels_per_client() {
        let reg = LimitRegistry::new(0, 0, 2);
        let a = [1u8; 8];
        let b = [2u8; 8];
        let g1 = reg.open_tunnel(a).expect("первый туннель");
        let _g2 = reg.open_tunnel(a).expect("второй туннель");
        assert!(reg.open_tunnel(a).is_none(), "третий должен упереться в лимит");
        // Другой клиент имеет собственный лимит.
        let _g3 = reg.open_tunnel(b).expect("лимит другого клиента");
        drop(g1);
        let _g4 = reg.open_tunnel(a).expect("после закрытия место освободилось");
    }

    #[test]
    fn reload_updates_auths_and_blacklist_atomically() {
        let dir = std::env::temp_dir().join(format!(
            "lifeless-reload-test-{}-{}",
            std::process::id(),
            util::now_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("server.conf");
        let hex1 = "11".repeat(32);
        let hex2 = "22".repeat(32);
        std::fs::write(
            &path,
            format!(
                "listen: 127.0.0.1:0\nobfs: @tls:sni=443,www.microsoft.com\n\
                 auth: main,{hex1}\nauth: phone,{hex2}\n\
                 blacklist: example.com,*.example.org\n"
            ),
        )
        .unwrap();

        let auths = Arc::new(std::sync::RwLock::new(Vec::new()));
        let routing = Arc::new(std::sync::RwLock::new(crate::transport::Routing::default()));
        let (n, blocked) = reload_once(&path, &auths, &routing).unwrap();
        assert_eq!((n, blocked), (2, 2));
        {
            let keys = auths.read().unwrap();
            assert_eq!(keys.len(), 2);
            let k1 = client_auth_key(&[0x11u8; 32]);
            assert_eq!(keys[0].key, k1);
            assert_eq!(keys[0].id, crypto::auth_key_id(&k1));
            assert_eq!(keys[1].key, client_auth_key(&[0x22u8; 32]));
        }
        {
            let r = routing.read().unwrap();
            assert!(r.is_blocked("example.com"));
            assert!(r.is_blocked("sub.example.org"));
            assert!(!r.is_blocked("other.net"));
        }

        // Конфиг без auth не должен затирать рабочие ключи.
        std::fs::write(&path, "listen: 127.0.0.1:0\n").unwrap();
        assert!(reload_once(&path, &auths, &routing).is_err());
        assert_eq!(auths.read().unwrap().len(), 2);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
