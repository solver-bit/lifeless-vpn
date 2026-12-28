//! Транспорт Lifeless v2 — канал и мультиплексор.
//!
//! Один канал = TCP → маскировка (TLS-мимикрия / binary) → AEAD.
//! Поверх каналов — мультиплексор: много потоков на канале, несколько
//! каналов на узел, миграция (NAT сдвинулся — канал «продолжается»).

use anyhow::{bail, Context, Result};
use bytes::Bytes;
use std::collections::{HashMap, HashSet};
use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Weak};
use std::time::{Duration, Instant};
use tokio::io::AsyncWriteExt as _;
use tokio::sync::Mutex;
use tokio::net::{TcpSocket, TcpStream};
use tokio::sync::mpsc;
use tracing::debug;

use crate::crypto::{self, Cipher, KEY_LEN};
use crate::obfs::{self, Layer, RecordReader, RecordWriter};
use crate::protocol::{
    AUTH_CONFIRM, CMD_AUTH, CMD_CLOSE, CMD_CONNECT, CMD_DATA, CMD_ERR, CMD_OK, CMD_PING, CMD_PONG,
    CMD_SID, CMD_STATS, FrameDecoder,
};
use crate::util;

pub const TID_NONE: u64 = 0;
pub const FLAG_OPEN: u8 = 1;
pub const FLAG_FIN: u8 = 2;
/// Служебный заголовок DATA: tid(8) + flags(1) + pad(1).
pub const FRAME_HDR: usize = 10;

// ---------------------------------------------------------------------------
// TCP + маскировка + AEAD
// ---------------------------------------------------------------------------

pub async fn open_tcp(addr: SocketAddr) -> Result<TcpStream> {
    let mut last = None;
    for i in 0..3u64 {
        let sock = if addr.is_ipv4() {
            TcpSocket::new_v4()?
        } else {
            TcpSocket::new_v6()?
        };
        sock.set_nodelay(true)?;
        match sock.connect(addr).await {
            Ok(s) => {
                s.set_nodelay(true).ok();
                return Ok(s);
            }
            Err(e) => {
                last = Some(e);
                tokio::time::sleep(Duration::from_millis(150 * (i + 1))).await;
            }
        }
    }
    Err(last.unwrap()).with_context(|| format!("подключение к {addr}"))
}

fn random_pad() -> u8 {
    // 40% кадров — с паддингом, маскирующим размер.
    match util::rng_u32() % 10 {
        0..=5 => 0,
        _ => (2 + util::rng_u32() % 40) as u8,
    }
}

/// Собирает исходящий кадр.
pub fn build_frame(cmd: u8, tid: u64, flags: u8, data: &[u8]) -> Vec<u8> {
    if cmd == CMD_DATA {
        let pad = random_pad();
        let len = FRAME_HDR + data.len() + pad as usize;
        let mut v = Vec::with_capacity(3 + len);
        v.push(cmd);
        v.extend_from_slice(&(len as u16).to_be_bytes());
        v.extend_from_slice(&tid.to_le_bytes());
        v.push(flags);
        v.push(pad);
        v.extend_from_slice(data);
        if pad > 0 {
            let mut p = vec![0u8; pad as usize];
            util::rng_fill(&mut p);
            v.extend_from_slice(&p);
        }
        v
    } else {
        let mut v = Vec::with_capacity(3 + data.len());
        v.push(cmd);
        v.extend_from_slice(&(data.len() as u16).to_be_bytes());
        v.extend_from_slice(data);
        v
    }
}

/// Один зашифрованный канал (TCP-соединение).
pub struct Channel {
    w: Mutex<RecordWriter<tokio::net::tcp::OwnedWriteHalf>>,
    r: Mutex<RecordReader<tokio::net::tcp::OwnedReadHalf>>,
    tx_cipher: Mutex<Cipher>,
    rx_cipher: Mutex<Cipher>,
    pub alive: AtomicBool,
}

impl Channel {
    pub async fn send(&self, cmd: u8, tid: u64, flags: u8, data: &[u8]) -> std::io::Result<()> {
        let frame = build_frame(cmd, tid, flags, data);
        self.raw_send(&frame).await
    }

    pub async fn raw_send(&self, payload: &[u8]) -> std::io::Result<()> {
        if !self.alive.load(Ordering::Relaxed) {
            return Err(std::io::Error::new(std::io::ErrorKind::BrokenPipe, "closed"));
        }
        // Держим оба лока на весь кадр: иначе другой поток может вклиниться
        // между record-кусками и сломать границы кадра.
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
                    tracing::debug!("cli Channel::recv read error: {}", e);
                    return Err(e);
                }
            };
            if kind != obfs::REC_APP { continue; }
            match self.rx_cipher.lock().await.open(&mut data) {
                Ok(()) => return Ok(data),
                Err(e) => {
                    tracing::debug!("cli Channel::recv AEAD error: {}", e);
                    return Err(std::io::Error::new(
                        std::io::ErrorKind::InvalidData, e.to_string()));
                }
            }
        }
    }
}

/// Что клиент передаёт в рукопожатии (позволяет «продолжить» старый канал).
#[derive(Default, Clone)]
pub struct ResumeInfo {
    pub session: Option<[u8; 32]>,
    pub send_seq: u64,
    pub recv_seq: u64,
}

/// Маршрутизация клиент→сервер (rewrite/direct/socks5 + чёрный список).
#[derive(Clone, Default)]
pub struct Routing {
    pub rewrite: bool,
    pub direct: bool,
    pub socks5: Option<String>,
    /// Заблокированные хосты: "example.com" или "*.example.com".
    pub blacklist: Vec<String>,
}

impl Routing {
    pub fn is_blocked(&self, host: &str) -> bool {
        let h = host.to_ascii_lowercase();
        self.blacklist.iter().any(|e| {
            let e = e.to_ascii_lowercase();
            if let Some(suf) = e.strip_prefix("*.") {
                h == suf || h.ends_with(&format!(".{suf}"))
            } else {
                h == e
            }
        })
    }

    /// Все ли ключи задействованы (rewrite режим включен).
    pub fn headers(&self, host: &str) -> Vec<(String, String)> {
        let mut v = Vec::new();
        if self.rewrite {
            v.push(("lifeless-rewrite".into(), host.into()));
        }
        if self.direct {
            v.push(("lifeless-headers".into(), "direct".into()));
        }
        if let Some(s5) = &self.socks5 {
            v.push(("lifeless-proxy".into(), s5.clone()));
        }
        v
    }
}

pub struct ClientCredentials {
    pub auth_key: [u8; KEY_LEN],
    pub layer: Layer,
    /// SNI для ClientHello и fallback-cover.
    pub sni: String,
}

impl ClientCredentials {
    pub fn new(auth_key: [u8; KEY_LEN], layer: Layer, sni: impl Into<String>) -> Self {
        Self {
            auth_key,
            layer,
            sni: sni.into(),
        }
    }
}

/// Клиентское рукопожатие → готовый канал.
pub async fn client_channel(addr: SocketAddr, cred: &ClientCredentials, resume: &ResumeInfo) -> Result<Channel> {
    let tcp = open_tcp(addr).await?;
    let (rd, wr) = tcp.into_split();
    let mut rr = RecordReader::new(rd, cred.layer);
    let mut rw = RecordWriter::new(wr, cred.layer);

    let mut client_hello = None;
    if cred.layer == Layer::Tls {
        let ts = (util::now_nanos() / 1_000_000_000) as u32;
        let ch = obfs::build_client_hello(&cred.auth_key, &cred.sni, ts);
        rw.write_record_raw(&ch.record)
            .await
            .map_err(|e| anyhow::anyhow!("{e}"))?;
        rw.flush().await.map_err(|e| anyhow::anyhow!("{e}"))?;
        client_hello = Some(ch);
    }

    let mut sk = [0u8; 32];
    util::rng_fill(&mut sk);
    let secret = x25519_dalek::StaticSecret::from(sk);
    let my_pub = x25519_dalek::PublicKey::from(&secret).to_bytes();

    // CG: [flags u8][(resume_sec u32)?][send_seq u64][recv_seq u64][pub 32]
    //     [key_id 8][(resume_tag 8)?][(early_tag 32)?]
    // flags: bit0 — resume, bit1 — есть key_id (multi-auth).
    let mut cg = Vec::with_capacity(72);
    let mut cg_flags = 0u8;
    if resume.session.is_some() {
        cg_flags |= 1;
    }
    cg_flags |= 2;
    cg.push(cg_flags);
    if resume.session.is_some() {
        cg.extend_from_slice(&(util::rng_u32() % 10_000).to_be_bytes());
    }
    cg.extend_from_slice(&resume.send_seq.to_le_bytes());
    cg.extend_from_slice(&resume.recv_seq.to_le_bytes());
    cg.extend_from_slice(&my_pub);
    cg.extend_from_slice(&crypto::auth_key_id(&cred.auth_key));
    if resume.session.is_some() {
        // привязка продолжения к старой сессии (без раскрытия ключей)
        let s = resume.session.unwrap();
        let tag = blake3::keyed_hash(&cred.auth_key, &s);
        cg.extend_from_slice(&tag.as_bytes()[..8]);
    }
    if let Some(ch) = &client_hello {
        cg.extend_from_slice(&obfs::early_tag(&cred.auth_key, &ch.canon, &my_pub, ch.ts));
    }
    rw.write_data(&cg).await.map_err(|e| anyhow::anyhow!("hs: {e}"))?;
    rw.flush().await.map_err(|e| anyhow::anyhow!("{e}"))?;

    // SG: [flags u8][sv_pub 32][sid 16] (+ extra через AEAD-кадр)
    let mut srv_pub = [0u8; 32];
    let mut sid = [0u8; 16];
    let mut got = 0usize;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(6);
    let mut sg = Vec::with_capacity(64);
    let mut sid_done = false;
    while !sid_done {
        let (kind, data) = tokio::time::timeout_at(deadline, rr.read_record())
            .await
            .map_err(|_| anyhow::anyhow!("таймаут рукопожатия с {addr}"))?
            .map_err(|e| anyhow::anyhow!("{e}"))?;
        if kind != obfs::REC_APP {
            continue;
        }
        sg.extend_from_slice(&data);
        if got < 33 && sg.len() >= 33 {
            srv_pub.copy_from_slice(&sg[1..33]);
            got = 33;
        }
        if sg.len() >= 49 {
            sid.copy_from_slice(&sg[33..49]);
            sid_done = true;
        }
    }
    if sg[0] != 2 {
        bail!("сервер отклонил ключ (auth не совпал)");
    }
    let shared = secret.diffie_hellman(&x25519_dalek::PublicKey::from(srv_pub));
    if !shared.was_contributory() {
        bail!("x25519: нулевой секрет");
    }
    let (tx, rx, txp, rxp) =
        session_dirs(shared.as_bytes(), &my_pub, &srv_pub, &cred.auth_key, &sid, true);
    let ch = Channel {
        w: Mutex::new(rw),
        r: Mutex::new(rr),
        tx_cipher: Mutex::new(Cipher::new(&tx, txp, 0, resume.send_seq)),
        rx_cipher: Mutex::new(Cipher::new(&rx, rxp, resume.recv_seq, 0)),
        alive: AtomicBool::new(true),
    };

    // Взаимное подтверждение ключей: клиент шлёт AEAD-кадр, сервер отвечает
    // таким же. Это ловит несовпадение auth-ключа до открытия потоков.
    ch.send(CMD_AUTH, 0, 0, AUTH_CONFIRM)
        .await
        .map_err(|e| anyhow::anyhow!("key confirm: {e}"))?;
    let mut dec = FrameDecoder::new();
    let deadline = tokio::time::Instant::now() + Duration::from_secs(6);
    loop {
        let data = tokio::time::timeout_at(deadline, ch.recv())
            .await
            .map_err(|_| anyhow::anyhow!("таймаут подтверждения ключа с {addr}"))?
            .map_err(|e| anyhow::anyhow!("{e}"))?;
        if !dec.recv(&data) {
            bail!("битый кадр подтверждения ключа");
        }
        for f in dec.take() {
            if f.cmd == CMD_AUTH && f.payload.as_ref() == AUTH_CONFIRM {
                return Ok(ch);
            }
        }
    }
}

pub fn session_dirs(
    shared: &[u8; 32],
    client_pub: &[u8; 32],
    server_pub: &[u8; 32],
    auth: &[u8; KEY_LEN],
    sid: &[u8; 16],
    initiator: bool,
) -> ([u8; KEY_LEN], [u8; KEY_LEN], [u8; 4], [u8; 4]) {
    let mut h = blake3::Hasher::new_keyed(shared);
    h.update(b"lifeless/v2/x");
    h.update(client_pub);
    h.update(server_pub);
    h.update(sid);
    let ts = h.finalize();
    let mut k = blake3::Hasher::new_keyed(auth);
    k.update(ts.as_bytes());
    let master: [u8; KEY_LEN] = *k.finalize().as_bytes();
    obfs::dir_keys(&master, initiator)
}

// ---------------------------------------------------------------------------
// Мультиплексор
// ---------------------------------------------------------------------------

#[derive(Clone)]
pub struct AppFrame {
    pub cmd: u8,
    pub tid: u64,
    pub flags: u8,
    pub data: Bytes,
}

pub type Sink = mpsc::Sender<AppFrame>;

/// Задержка перед следующей попыткой открыть канал: 2, 4, 8, 16, 30, 30…
fn backoff_secs(fails: u32) -> u64 {
    (1u64 << fails.min(5)).min(30)
}

struct Slot {
    channel: Arc<Channel>,
    open: Instant,
    bytes: AtomicU64,
    streams: AtomicUsize,
}

pub struct Pool {
    pub cred: ClientCredentials,
    pub sink: Sink,
    pub addr: SocketAddr,
    pub peers: Vec<SocketAddr>,
    pub up_bps: u64,
    pub down_bps: u64,
    slots: Mutex<Vec<Arc<Slot>>>,
    /// Привязка TCP-потока к каналу. Все кадры одного tid идут только в
    /// этот канал, иначе сервер (у которого таблица tunnels живёт в канале)
    /// ответит CMD_ERR, а порядок DATA может перемешаться.
    streams: Mutex<HashMap<u64, Arc<Slot>>>,
    up_shaper: Mutex<Option<crate::util::Shaper>>,
    down_shaper: Mutex<Option<crate::util::Shaper>>,
    opening: AtomicBool,
    fail_count: AtomicU32,
    next_retry: Mutex<Instant>,
    pub rtt_us: AtomicU64,
    pub stop: AtomicBool,
    pub sent: AtomicU64,
    pub recv: AtomicU64,
    pub max_conns: usize,
    pub min_conns: usize,
    pub routing: Routing,
    pub connect_error: Mutex<Option<String>>,
    me: Weak<Pool>,
}

impl Pool {
    pub fn new(
        cred: ClientCredentials,
        addr: SocketAddr,
        peers: Vec<SocketAddr>,
        sink: Sink,
        up_bps: u64,
        down_bps: u64,
        routing: Routing,
    ) -> Arc<Self> {
        let mut me: Weak<Pool> = Weak::new();
        let pool = Arc::new_cyclic(|w| {
            me = w.clone();
            Self {
                cred,
                sink,
                addr,
                peers,
                up_bps,
                down_bps,
                slots: Mutex::new(Vec::new()),
                streams: Mutex::new(HashMap::new()),
                up_shaper: Mutex::new(util::Shaper::new(up_bps)),
                down_shaper: Mutex::new(util::Shaper::new(down_bps)),
                opening: AtomicBool::new(false),
                fail_count: AtomicU32::new(0),
                next_retry: Mutex::new(Instant::now()),
                rtt_us: AtomicU64::new(0),
                stop: AtomicBool::new(false),
                sent: AtomicU64::new(0),
                recv: AtomicU64::new(0),
                max_conns: 8,
                min_conns: 1,
                routing,
                connect_error: Mutex::new(None),
                me,
            }
        });
        pool
    }

    /// Открыть первый канал (единственный разом).
    pub async fn connect_first(self: &Arc<Self>) -> Result<()> {
        self.open_channel(ResumeInfo::default()).await.map(|_| ())
    }

    /// Открыть новый канал (с защитой от гонки — не больше max_conns).
    pub async fn open_channel(self: &Arc<Self>, resume: ResumeInfo) -> Result<Arc<Slot>> {
        if self.slots.lock().await.len() >= self.max_conns {
            bail!("достигнут лимит каналов");
        }
        let addr = self.pick_node();
        let ch = match client_channel(addr, &self.cred, &resume).await {
            Ok(c) => c,
            Err(e) => {
                *self.connect_error.lock().await = Some(e.to_string());
                if addr != self.addr {
                    client_channel(self.addr, &self.cred, &resume).await?
                } else {
                    return Err(e);
                }
            }
        };
        let slot = Arc::new(Slot {
            channel: Arc::new(ch),
            open: Instant::now(),
            bytes: AtomicU64::new(0),
            streams: AtomicUsize::new(0),
        });
        self.slots.lock().await.push(slot.clone());
        Pool::spawn_reader(self.clone(), slot.clone());
        Ok(slot)
    }

    /// Полные метрики очереди (нагрузка на все каналы).
    pub async fn queued_bytes(&self) -> u64 {
        self.slots.lock().await.iter().map(|s| s.bytes.load(Ordering::Relaxed)).sum()
    }

    pub async fn reset_queued(&self) {
        for s in self.slots.lock().await.iter() {
            // streams — это текущее число живых потоков, его нельзя сбрасывать
            // вместе с байтовым счётчиком.
            s.bytes.store(0, Ordering::Relaxed);
        }
    }

    async fn shape_up(&self, n: usize) {
        let wait = {
            let mut guard = self.up_shaper.lock().await;
            guard
                .as_mut()
                .map(|shaper| shaper.wait_nanos(n))
                .unwrap_or(0)
        };
        util::sleep_nanos(wait).await;
    }

    async fn shape_down(&self, n: usize) {
        let wait = {
            let mut guard = self.down_shaper.lock().await;
            guard
                .as_mut()
                .map(|shaper| shaper.wait_nanos(n))
                .unwrap_or(0)
        };
        util::sleep_nanos(wait).await;
    }

    /// Привязать новый tid к выбранному каналу и отправить CMD_CONNECT.
    pub async fn send_connect(&self, tid: u64, data: &[u8]) -> Result<()> {
        let (ch, slot) = self
            .pick()
            .await
            .context("нет активного канала (проверьте сеть/ключ)")?;

        self.streams.lock().await.insert(tid, slot.clone());
        slot.streams.fetch_add(1, Ordering::Relaxed);

        let frame = build_frame(CMD_CONNECT, tid, FLAG_OPEN, data);
        slot.bytes.fetch_add(frame.len() as u64, Ordering::Relaxed);
        self.sent.fetch_add(frame.len() as u64, Ordering::Relaxed);
        self.shape_up(frame.len()).await;

        if let Err(e) = ch.raw_send(&frame).await {
            self.close_stream(tid).await;
            return Err(e).context("канал разорван");
        }
        Ok(())
    }

    /// Отправить DATA/FIN/CLOSE только в канал, к которому привязан поток.
    pub async fn send_stream(&self, cmd: u8, tid: u64, flags: u8, data: &[u8]) -> Result<()> {
        let slot = {
            let mut map = self.streams.lock().await;
            match map.get(&tid) {
                Some(slot) if slot.channel.alive.load(Ordering::Relaxed) => slot.clone(),
                Some(_) => {
                    map.remove(&tid);
                    bail!("канал потока tid={tid} закрыт");
                }
                None => bail!("поток tid={tid} не привязан к каналу"),
            }
        };

        let frame = build_frame(cmd, tid, flags, data);
        slot.bytes.fetch_add(frame.len() as u64, Ordering::Relaxed);
        self.sent.fetch_add(frame.len() as u64, Ordering::Relaxed);
        self.shape_up(frame.len()).await;
        slot.channel
            .raw_send(&frame)
            .await
            .context("канал разорван")
    }

    /// Снять привязку после FIN/CLOSE или ошибки.
    pub async fn close_stream(&self, tid: u64) {
        let removed = self.streams.lock().await.remove(&tid);
        if let Some(slot) = removed {
            let _ = slot
                .streams
                .fetch_update(Ordering::Relaxed, Ordering::Relaxed, |v| {
                    Some(v.saturating_sub(1))
                });
        }
    }

    fn pick_node(&self) -> SocketAddr {
        if self.peers.is_empty() {
            return self.addr;
        }
        let all: Vec<SocketAddr> = std::iter::once(self.addr).chain(self.peers.iter().copied()).collect();
        let buckets: Vec<_> = all.iter().map(|a| pingora_ketama::Bucket::new(*a, 1000)).collect();
        let c = pingora_ketama::Continuum::new(&buckets);
        let key = util::rng_u32().to_le_bytes();
        c.node(&key).unwrap_or(self.addr)
    }

    fn spawn_reader(this: Arc<Self>, slot: Arc<Slot>) {
        let sink = this.sink.clone();
        let ch = slot.channel.clone();
        let me = this;
        tokio::spawn(async move {
            let mut dec = crate::protocol::FrameDecoder::new();
            loop {
                let data = match Channel::recv(&ch).await {
                    Ok(d) => d,
                    Err(e) => {
                        tracing::debug!("cli reader break: {}", e);
                        break;
                    }
                };
                me.recv.fetch_add(data.len() as u64, Ordering::Relaxed);
                me.shape_down(data.len()).await;
                if !dec.recv(&data) {
                    debug!("битый кадр, закрываю канал");
                    break;
                }
                for f in dec.take() {
                    if !me.on_frame(f, &sink).await {
                        return;
                    }
                }
            }
            slot.channel.alive.store(false, Ordering::Relaxed);

            // Канал умер — все потоки, привязанные к нему, уже не смогут
            // общаться с сервером. Снимаем привязки и будим локальные SOCKS-
            // потоки через CMD_ERR, иначе они могли бы висеть до таймаута.
            let dead = {
                let mut map = me.streams.lock().await;
                let mut tids = Vec::new();
                for (tid, bound) in map.iter() {
                    if Arc::ptr_eq(bound, &slot) {
                        tids.push(*tid);
                    }
                }
                for tid in &tids {
                    map.remove(tid);
                }
                tids
            };
            if !dead.is_empty() {
                let _ = slot
                    .streams
                    .fetch_update(Ordering::Relaxed, Ordering::Relaxed, |_| Some(0));
                for tid in dead {
                    if sink
                        .send(AppFrame {
                            cmd: CMD_ERR,
                            tid,
                            flags: 0,
                            data: Bytes::new(),
                        })
                        .await
                        .is_err()
                    {
                        break;
                    }
                }
            }

            me.slots
                .lock()
                .await
                .retain(|s| !Arc::ptr_eq(s, &slot) || s.channel.alive.load(Ordering::Relaxed));
        });
    }

    /// true — кадр обработан; false — получатель закрыт, читатель может выйти.
    async fn on_frame(&self, f: crate::protocol::Frame, sink: &Sink) -> bool {
        match f.cmd {
            CMD_DATA => {
                if f.payload.len() < FRAME_HDR {
                    return true;
                }
                let tid = u64::from_le_bytes(f.payload[0..8].try_into().unwrap());
                tracing::debug!("cli rx DATA tid={}", tid);
                let flags = f.payload[8];
                let pad = f.payload[9] as usize;
                if f.payload.len() < FRAME_HDR + pad {
                    return true;
                }
                let data = f.payload.slice(FRAME_HDR..f.payload.len() - pad);
                sink.send(AppFrame {
                    cmd: CMD_DATA,
                    tid,
                    flags,
                    data,
                })
                .await
                .is_ok()
            }
            CMD_PONG => {
                if f.payload.len() >= 8 {
                    let ts = u64::from_le_bytes(f.payload[..8].try_into().unwrap());
                    let rtt = util::now_nanos().saturating_sub(ts) / 1000;
                    self.rtt_us.store(rtt, Ordering::Relaxed);
                }
                true
            }
            CMD_STATS => true,
            _ => {
                let (tid, data) = if f.payload.len() >= 8 {
                    let t = u64::from_le_bytes(f.payload[0..8].try_into().unwrap());
                    (t, f.payload.slice(8..))
                } else {
                    (0u64, f.payload.clone())
                };
                tracing::debug!("cli rx cmd=0x{:02x} tid={}", f.cmd, tid);
                sink.send(AppFrame {
                    cmd: f.cmd,
                    tid,
                    flags: 0,
                    data,
                })
                .await
                .is_ok()
            }
        }
    }

    /// Отправить кадр по наименее загруженному каналу.
    pub async fn send(&self, cmd: u8, tid: u64, flags: u8, data: &[u8]) -> Result<()> {
        let (ch, frame) = {
            let (ch, slot) = self.pick().await.context("нет активного канала (проверьте сеть/ключ)")?;
            let frame = build_frame(cmd, tid, flags, data);
            slot.bytes.fetch_add(frame.len() as u64, Ordering::Relaxed);
            self.sent.fetch_add(frame.len() as u64, Ordering::Relaxed);
            (ch, frame)
        };
        self.shape_up(frame.len()).await;
        ch.raw_send(&frame).await.context("канал разорван")
    }

    /// Отправить кадр в конкретный канал (ответы на CONNECT и т.п.).
    pub async fn send_on(&self, ch: &Arc<Channel>, cmd: u8, tid: u64, flags: u8, data: &[u8]) -> Result<()> {
        let frame = build_frame(cmd, tid, flags, data);
        self.sent.fetch_add(frame.len() as u64, Ordering::Relaxed);
        self.shape_up(frame.len()).await;
        ch.raw_send(&frame).await.context("канал разорван")
    }

    /// Отправить готовый кадр в конкретный канал (пинг и т.п.).
    pub async fn send_offload(self: &Arc<Self>, cmd: u8, tid: u64, flags: u8, data: &[u8]) -> Result<()> {
        self.send(cmd, tid, flags, data).await
    }

    async fn pick(&self) -> Option<(Arc<Channel>, Arc<Slot>)> {
        let slots = self.slots.lock().await;
        slots
            .iter()
            .filter(|s| s.channel.alive.load(Ordering::Relaxed))
            .min_by_key(|s| s.bytes.load(Ordering::Relaxed) * 16 + s.streams.load(Ordering::Relaxed) as u64)
            .map(|s| (s.channel.clone(), s.clone()))
    }

    pub async fn alive_channels(&self) -> usize {
        self.slots
            .lock()
            .await
            .iter()
            .filter(|s| s.channel.alive.load(Ordering::Relaxed))
            .count()
    }

    /// Открыть канал в фоне, не плодя параллельные попытки.
    fn spawn_open(self: &Arc<Self>) {
        if self.opening.swap(true, Ordering::SeqCst) {
            return;
        }
        let me = self.me.upgrade().expect("pool alive");
        tokio::spawn(async move {
            let result = me.open_channel(ResumeInfo::default()).await;
            me.opening.store(false, Ordering::SeqCst);
            if result.is_ok() {
                me.fail_count.store(0, Ordering::Relaxed);
                *me.next_retry.lock().await = Instant::now();
            } else {
                let n = me.fail_count.fetch_add(1, Ordering::Relaxed).saturating_add(1);
                let jitter = (util::rng_u32() % 1000) as u64;
                *me.next_retry.lock().await = Instant::now()
                    + Duration::from_secs(backoff_secs(n))
                    + Duration::from_millis(jitter);
            }
        });
    }

    /// Периодическое обслуживание: пинги, докачка числа каналов, чистка.
    pub async fn maintenance(self: Arc<Self>) {
        // Работаем с Pool по значению Arc (Stream будущего Send предикат по полям).
        let mut tick = 0u64;
        let mut last_sent = self.sent.load(Ordering::Relaxed);
        let mut last_recv = self.recv.load(Ordering::Relaxed);
        loop {
            tokio::time::sleep(Duration::from_millis(500)).await;
            if self.stop.load(Ordering::Relaxed) {
                return;
            }
            tick += 1;
            let alive = self.alive_channels().await;
            if alive == 0 && tick % 2 == 0 {
                let now = Instant::now();
                let retry_at = *self.next_retry.lock().await;
                if now >= retry_at {
                    self.spawn_open();
                }
            }
            if tick % 20 == 0 {
                let ts = util::now_nanos().to_le_bytes();
                let me = self.me.upgrade().expect("pool alive");
                let _ = me.send_offload(CMD_PING, 0, 0, &ts).await;
            }
            // адаптивно добавляем каналы при насыщении. Считаем обе стороны:
            // при скачивании sent почти нулевой, а recv — основной трафик.
            let sent_now = self.sent.load(Ordering::Relaxed);
            let recv_now = self.recv.load(Ordering::Relaxed);
            let sent_delta = sent_now.saturating_sub(last_sent);
            let recv_delta = recv_now.saturating_sub(last_recv);
            last_sent = sent_now;
            last_recv = recv_now;
            let bytes_per_sec = (sent_delta + recv_delta) * 2;
            if alive > 0 && alive < self.max_conns {
                if self.rtt_us.load(Ordering::Relaxed) > 400_000 || bytes_per_sec > 4 << 20 {
                    self.spawn_open();
                }
            }
            self.slots
                .lock()
                .await
                .retain(|s| s.channel.alive.load(Ordering::Relaxed));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reconnect_backoff_grows_and_caps() {
        assert_eq!(backoff_secs(1), 2);
        assert_eq!(backoff_secs(2), 4);
        assert_eq!(backoff_secs(3), 8);
        assert_eq!(backoff_secs(4), 16);
        assert_eq!(backoff_secs(5), 30);
        assert_eq!(backoff_secs(50), 30);
    }

    #[test]
    fn frame_padding_roundtrip_semantics() {
        let data = b"payload";
        let f = build_frame(CMD_DATA, 42, FLAG_OPEN, data);
        assert_eq!(f[0], CMD_DATA);
        let len = u16::from_be_bytes([f[1], f[2]]) as usize;
        assert_eq!(f.len(), 3 + len);
        assert_eq!(u64::from_le_bytes(f[3..11].try_into().unwrap()), 42);
        assert_eq!(f[11], FLAG_OPEN);
        let pad = f[12] as usize;
        assert_eq!(&f[13..13 + data.len()], data);
        assert_eq!(f.len(), 13 + data.len() + pad);
    }
}
