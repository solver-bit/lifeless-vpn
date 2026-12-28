//! Слой маскировки.
//!
//! Клиент поднимает сессию на 1-RTT: отсылает «ClientHello» (с GREASE и
//! малформед-записями — как настоящий TLS 1.3-клиент), сервер отвечает
//! малформед-записями и «ServerHello», после чего payload идёт обычными
//! application_data-записями. Без ключа ответ неотличим от неудачного
//! TLS-рукопожатия, а записи распределяются по 1..0x4000 байт, как у Chrome.
//!
//! Бинарный режим: каждый пакет — 4 случайных префиксных байта (encryption
//! tag), 2 байта длины, payload; пакеты в обе стороны одинаковы по форме.

use anyhow::{bail, Context, Result};
use std::io;
use std::sync::atomic::{AtomicU8, AtomicU64, Ordering, AtomicBool};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

use crate::crypto::{Cipher, KEY_LEN, MAX_PACKET, TAG_LEN};

pub const CH_RANDOM_LEN: usize = 32;
pub const REC_HANDSHAKE: u8 = 0x16;
pub const REC_CCS: u8 = 0x14;
pub const REC_APP: u8 = 0x17;
pub const VER_10: [u8; 2] = [0x03, 0x01];
pub const VER_12: [u8; 2] = [0x03, 0x03];
pub const REC_MAX: usize = 0x4000;

/// Смещение session_id в нашем ClientHello: 5 (record) + 4 (handshake) +
/// 2 (version) + 32 (random) + 1 (sid_len).
pub const CH_SID_OFFSET: usize = 44;
pub const CH_SID_LEN: usize = 32;
pub const CH_MAC_LEN: usize = 16;
pub const CH_MAC_CONTEXT: &[u8] = b"lifeless/v2/ch";
pub const EARLY_TAG_CONTEXT: &[u8] = b"lifeless/v2/early";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Layer {
    Tls,
    Binary,
}

impl Layer {
    pub fn from_obfs(obfs: &str) -> Self {
        if crate::config::obfs_name(obfs) == "binary" {
            Layer::Binary
        } else {
            Layer::Tls
        }
    }
}

fn ioerr(e: anyhow::Error) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, e.to_string())
}

/// Случайный размер application_data-записи (распределение как у Chrome).
pub fn app_record_len() -> usize {
    // 1..0x4000 с уклоном в мелкие и средние размеры
    let r = crate::util::rng_u32() as usize;
    let mode = r % 100;
    if mode < 35 {
        // маленькие: заголовки и тексты
        1 + (r / 100) % 300
    } else if mode < 90 {
        // средние
        300 + (r / 100) % 4000
    } else {
        // полные
        REC_MAX - (r % 32)
    }
}

/// GREASE-значения (RFC 8701): 0x0a0a, 0x1a1a, ... 0xfafa
fn grease() -> u16 {
    let b = (crate::util::rng_u32() % 16) as u16;
    0x0a0a | (b << 4) | (b << 12)
}

/// Собранный ClientHello: запись целиком, канонический вид для MAC
/// (session_id обнулён), timestamp и SNI.
pub struct BuiltClientHello {
    pub record: Vec<u8>,
    pub canon: Vec<u8>,
    pub ts: u32,
    pub sni: String,
}

/// Собирает ClientHello, похожий на Chrome. В session_id кладётся
/// `ts(4) || nonce(12) || mac(16)`, чтобы сервер мог отличить своего
/// клиента до отправки `SG`.
pub fn build_client_hello(auth_key: &[u8; KEY_LEN], sni: &str, ts: u32) -> BuiltClientHello {
    let g = grease();
    let sni_bytes = sni.as_bytes();
    let mut ext = Vec::new();

    // server_name
    let mut sn_data = Vec::new();
    sn_data.extend_from_slice(&((sni_bytes.len() + 3) as u16).to_be_bytes());
    sn_data.push(0);
    sn_data.extend_from_slice(&(sni_bytes.len() as u16).to_be_bytes());
    sn_data.extend_from_slice(sni_bytes);
    ext.extend_from_slice(&0x0000u16.to_be_bytes());
    ext.extend_from_slice(&(sn_data.len() as u16).to_be_bytes());
    ext.extend_from_slice(&sn_data);

    // extended_master_secret / renegotiation_info / status_request / ec_point_formats
    for (e, body) in [
        (0x0017u16, &[][..]),
        (0xff01, &[1, 0][..]),
        (0x0005, &[1, 0, 0, 0, 0][..]),
        (0x000b, &[1, 0][..]),
    ] {
        ext.extend_from_slice(&e.to_be_bytes());
        ext.extend_from_slice(&(body.len() as u16).to_be_bytes());
        ext.extend_from_slice(body);
    }

    // supported_groups
    ext.extend_from_slice(&0x000au16.to_be_bytes());
    ext.extend_from_slice(&6u16.to_be_bytes());
    ext.extend_from_slice(&4u16.to_be_bytes());
    ext.extend_from_slice(&0x001du16.to_be_bytes());
    ext.extend_from_slice(&0x0017u16.to_be_bytes());

    // signature_algorithms
    ext.extend_from_slice(&0x000du16.to_be_bytes());
    ext.extend_from_slice(&12u16.to_be_bytes());
    ext.extend_from_slice(&10u16.to_be_bytes());
    ext.extend_from_slice(&[0x04, 0x03, 0x08, 0x04, 0x04, 0x01, 0x05, 0x03, 0x08, 0x05]);

    // supported_versions
    ext.extend_from_slice(&0x002bu16.to_be_bytes());
    ext.extend_from_slice(&3u16.to_be_bytes());
    ext.extend_from_slice(&[0x02, 0x03, 0x04]);

    // key_share: GREASE + x25519, длины согласованы
    let mut shares = Vec::with_capacity(72);
    shares.extend_from_slice(&g.to_be_bytes());
    shares.extend_from_slice(&32u16.to_be_bytes());
    let mut fill = [0u8; 32];
    crate::util::rng_fill(&mut fill);
    shares.extend_from_slice(&fill);
    shares.extend_from_slice(&0x001du16.to_be_bytes());
    shares.extend_from_slice(&32u16.to_be_bytes());
    let mut fill2 = [0u8; 32];
    crate::util::rng_fill(&mut fill2);
    shares.extend_from_slice(&fill2);
    ext.extend_from_slice(&0x0033u16.to_be_bytes());
    ext.extend_from_slice(&((2 + shares.len()) as u16).to_be_bytes());
    ext.extend_from_slice(&(shares.len() as u16).to_be_bytes());
    ext.extend_from_slice(&shares);

    // session_ticket
    ext.extend_from_slice(&0x0023u16.to_be_bytes());
    ext.extend_from_slice(&0u16.to_be_bytes());

    let mut body = Vec::with_capacity(512);
    body.extend_from_slice(&[0x03, 0x03]);
    let mut random = [0u8; 32];
    crate::util::rng_fill(&mut random);
    let sid_len = CH_SID_LEN;
    let mut ciphers = Vec::new();
    for c in [
        g,
        0x1301u16,
        0x1302,
        0x1303,
        0xc02b,
        0xc02f,
        0xc02c,
        0xc030,
        0xcca9,
        0xcca8,
        0xc013,
        0xc014,
        0x009c,
        0x009d,
        0x002f,
        0x0035,
    ] {
        ciphers.extend_from_slice(&c.to_be_bytes());
    }
    ciphers.extend_from_slice(&[0x01, 0x00]); // null compression

    body.extend_from_slice(&random);
    body.push(sid_len as u8);
    // Пока нули: MAC считается по каноническому виду, потом заполним.
    body.extend_from_slice(&[0u8; CH_SID_LEN]);
    body.extend_from_slice(&(ciphers.len() as u16).to_be_bytes());
    body.extend_from_slice(&ciphers);
    body.push(1); // compression methods len
    body.push(0);
    body.extend_from_slice(&(ext.len() as u16).to_be_bytes());
    body.extend_from_slice(&ext);

    let mut hs = Vec::with_capacity(body.len() + 4);
    hs.push(0x01); // client_hello
    let l = body.len() as u32;
    hs.extend_from_slice(&l.to_be_bytes()[1..]);
    hs.extend_from_slice(&body);

    // Запись: заголовок с реальной длиной (как у настоящего TLS 1.3).
    let mut out = vec![REC_HANDSHAKE, VER_10[0], VER_10[1]];
    out.extend_from_slice(&(hs.len() as u16).to_be_bytes());
    out.extend_from_slice(&hs);

    let mut canon = out.clone();
    canon[CH_SID_OFFSET..CH_SID_OFFSET + CH_SID_LEN].fill(0);
    let mac = ch_mac_from_canon(auth_key, &canon);
    let mut nonce = [0u8; 12];
    crate::util::rng_fill(&mut nonce);
    out[CH_SID_OFFSET..CH_SID_OFFSET + 4].copy_from_slice(&ts.to_be_bytes());
    out[CH_SID_OFFSET + 4..CH_SID_OFFSET + 16].copy_from_slice(&nonce);
    out[CH_SID_OFFSET + 16..CH_SID_OFFSET + 32].copy_from_slice(&mac);

    BuiltClientHello {
        record: out,
        canon,
        ts,
        sni: sni.to_string(),
    }
}

pub struct ClientHelloInfo {
    pub random: [u8; 32],
    pub session_id: Vec<u8>,
    pub sni: Option<String>,
    /// ClientHello с обнулённым session_id (только если sid_len == 32).
    pub canon: Vec<u8>,
}

fn ch_mac_from_canon(auth_key: &[u8; KEY_LEN], canon: &[u8]) -> [u8; CH_MAC_LEN] {
    let mut h = blake3::Hasher::new_keyed(auth_key);
    h.update(CH_MAC_CONTEXT);
    h.update(canon);
    let hash = h.finalize();
    let mut mac = [0u8; CH_MAC_LEN];
    mac.copy_from_slice(&hash.as_bytes()[..CH_MAC_LEN]);
    mac
}

pub fn client_hello_canon(record: &[u8]) -> Result<Vec<u8>> {
    if record.len() < CH_SID_OFFSET + CH_SID_LEN
        || record[CH_SID_OFFSET - 1] as usize != CH_SID_LEN
    {
        bail!("ClientHello: session_id не 32 байта");
    }
    let mut c = record.to_vec();
    c[CH_SID_OFFSET..CH_SID_OFFSET + CH_SID_LEN].fill(0);
    Ok(c)
}

pub fn ch_mac(auth_key: &[u8; KEY_LEN], record: &[u8]) -> Result<[u8; CH_MAC_LEN]> {
    Ok(ch_mac_from_canon(auth_key, &client_hello_canon(record)?))
}

/// Вторая метка, которую клиент отправляет в конце CG до получения SG.
pub fn early_tag(
    auth_key: &[u8; KEY_LEN],
    canon: &[u8],
    cli_pub: &[u8; 32],
    ts: u32,
) -> [u8; 32] {
    let ch_hash = blake3::hash(canon);
    let mut input = Vec::with_capacity(EARLY_TAG_CONTEXT.len() + 32 + 32 + 4);
    input.extend_from_slice(EARLY_TAG_CONTEXT);
    input.extend_from_slice(ch_hash.as_bytes());
    input.extend_from_slice(cli_pub);
    input.extend_from_slice(&ts.to_be_bytes());
    *blake3::keyed_hash(auth_key, &input).as_bytes()
}

/// Разбор полного TLS-record ClientHello: random, session_id, SNI.
pub fn parse_client_hello_full(record: &[u8]) -> Result<ClientHelloInfo> {
    if record.len() < 5 + 4 + 2 + 32 + 1 + 32 {
        bail!("короткий ClientHello");
    }
    if record[0] != REC_HANDSHAKE || record[1] != VER_10[0] || !(0x01..=0x03).contains(&record[2]) {
        bail!("не TLS handshake");
    }
    let rec_len = u16::from_be_bytes([record[3], record[4]]) as usize;
    if rec_len == 0 || record.len() < 5 + rec_len {
        bail!("битая длина record");
    }
    let hs = &record[5..5 + rec_len];
    if hs.len() < 4 + 2 + 32 + 1 || hs[0] != 0x01 {
        bail!("не ClientHello");
    }
    let hs_len = ((hs[1] as usize) << 16) | ((hs[2] as usize) << 8) | hs[3] as usize;
    if hs_len + 4 > hs.len() {
        bail!("битая длина ClientHello");
    }
    let body = &hs[4..4 + hs_len];
    if body.len() < 2 + 32 + 1 {
        bail!("короткое тело ClientHello");
    }
    let mut random = [0u8; 32];
    random.copy_from_slice(&body[2..34]);
    let sid_len = body[34] as usize;
    if body.len() < 35 + sid_len {
        bail!("короткий session_id");
    }
    let session_id = body[35..35 + sid_len].to_vec();
    let mut pos = 35 + sid_len;
    if body.len() < pos + 2 {
        bail!("нет cipher_suites");
    }
    let cipher_len = u16::from_be_bytes([body[pos], body[pos + 1]]) as usize;
    pos += 2 + cipher_len;
    if body.len() < pos + 1 {
        bail!("нет compression");
    }
    let comp_len = body[pos] as usize;
    pos += 1 + comp_len;
    if body.len() < pos + 2 {
        bail!("нет extensions");
    }
    let ext_len = u16::from_be_bytes([body[pos], body[pos + 1]]) as usize;
    pos += 2;
    if body.len() < pos + ext_len {
        bail!("короткие extensions");
    }
    let ext_end = pos + ext_len;
    let mut sni = None;
    while pos + 4 <= ext_end {
        let etype = u16::from_be_bytes([body[pos], body[pos + 1]]);
        let elen = u16::from_be_bytes([body[pos + 2], body[pos + 3]]) as usize;
        pos += 4;
        if pos + elen > ext_end {
            bail!("битая extension");
        }
        if etype == 0x0000 {
            let d = &body[pos..pos + elen];
            if d.len() >= 5 {
                let list_len = u16::from_be_bytes([d[0], d[1]]) as usize;
                let mut p = 2;
                let end = (2 + list_len).min(d.len());
                while p + 3 <= end {
                    let name_type = d[p];
                    let nlen = u16::from_be_bytes([d[p + 1], d[p + 2]]) as usize;
                    p += 3;
                    if p + nlen > end {
                        break;
                    }
                    if name_type == 0 {
                        if let Ok(s) = std::str::from_utf8(&d[p..p + nlen]) {
                            sni = Some(s.to_string());
                        }
                        break;
                    }
                    p += nlen;
                }
            }
        }
        pos += elen;
    }
    let canon = if session_id.len() == CH_SID_LEN {
        client_hello_canon(record)?
    } else {
        Vec::new()
    };
    Ok(ClientHelloInfo {
        random,
        session_id,
        sni,
        canon,
    })
}

/// Проверить MAC/окно времени ClientHello. Возвращает `(ts, nonce)`.
pub fn verify_client_hello(
    record: &[u8],
    auth_key: &[u8; KEY_LEN],
    now_secs: u64,
    skew_secs: u64,
) -> Result<(u32, [u8; 12])> {
    let info = parse_client_hello_full(record)?;
    if info.session_id.len() != CH_SID_LEN {
        bail!("ClientHello: session_id не 32 байта");
    }
    let ts = u32::from_be_bytes(info.session_id[0..4].try_into().unwrap());
    let now = now_secs as i64;
    if (now - ts as i64).abs() > skew_secs as i64 {
        bail!("ClientHello: timestamp вне окна");
    }
    let expect = ch_mac(auth_key, record)?;
    if !crate::crypto::ct_eq_bytes(&info.session_id[16..32], &expect) {
        bail!("ClientHello: неверный MAC");
    }
    let mut nonce = [0u8; 12];
    nonce.copy_from_slice(&info.session_id[4..16]);
    Ok((ts, nonce))
}

/// Разбор ClientHello из тела записи (без заголовка записи).
pub fn parse_client_hello(data: &[u8]) -> Result<[u8; 32]> {
    if data.len() < 38 || data[0] != 0x01 {
        bail!("not a client hello");
    }
    let body_len = ((data[1] as usize) << 16) | ((data[2] as usize) << 8) | data[3] as usize;
    if body_len + 4 > data.len() {
        bail!("short client hello");
    }
    let mut pin = [0u8; 32];
    pin.copy_from_slice(&data[6..38]);
    Ok(pin)
}

/// Читает ClientHello-запись (или малформед) и достаёт пиннинг.
/// Возвращает (увидели_grease, пиннинг).
pub async fn read_client_hello<R: AsyncRead + Unpin>(r: &mut R, buf: &mut Vec<u8>) -> Result<[u8; 32]> {
    let mut hdr = [0u8; 5];
    r.read_exact(&mut hdr).await?;
    let len = u16::from_be_bytes([hdr[3], hdr[4]]) as usize;
    if len == 0 || len > 16384 + 2048 {
        bail!("bad record len");
    }
    buf.resize(len, 0);
    r.read_exact(buf).await?;
    if hdr[0] != REC_HANDSHAKE {
        bail!("first record is not handshake");
    }
    // Заголовок ClientHello
    if buf.len() < 38 || buf[0] != 0x01 {
        bail!("not a client hello");
    }
    let body_len = ((buf[1] as usize) << 16) | ((buf[2] as usize) << 8) | buf[3] as usize;
    if body_len + 4 > buf.len() {
        bail!("short client hello");
    }
    // body: [0]=handshake_type, [1..4]=len, [4..6]=version, [6..38]=random
    let mut pin = [0u8; 32];
    pin.copy_from_slice(&buf[6..38]);
    Ok(pin)
}

/// Ширина записи для исходящего потока.
pub struct RecordWriter<W> {
    w: W,
    layer: Layer,
}

impl<W: AsyncWrite + Unpin> RecordWriter<W> {
    pub fn new(w: W, layer: Layer) -> Self {
        Self { w, layer }
    }

    /// Вернуть нижележащий поток (для reunite после fallback).
    pub fn into_inner(self) -> W {
        self.w
    }

    pub async fn write_record(&mut self, kind: u8, payload: &[u8]) -> io::Result<()> {
        match self.layer {
            Layer::Tls => {
                self.w.write_all(&[kind, VER_12[0], VER_12[1]]).await?;
                self.w
                    .write_all(&(payload.len() as u16).to_be_bytes())
                    .await?;
                self.w.write_all(payload).await?;
            }
            Layer::Binary => {
                let mut hdr = [0u8; 5];
                crate::util::rng_fill(&mut hdr[..3]);
                hdr[3..].copy_from_slice(&(payload.len() as u16).to_be_bytes());
                self.w.write_all(&hdr).await?;
                self.w.write_all(payload).await?;
            }
        }
        Ok(())
    }

    /// Дробит произвольный payload на «натуральные» записи.
    pub async fn write_data(&mut self, data: &[u8]) -> io::Result<()> {
        let mut off = 0;
        while off < data.len() {
            let n = match self.layer {
                Layer::Tls => app_record_len().min(data.len() - off).max(1),
                Layer::Binary => (1 + (crate::util::rng_u32() as usize % 1360)).min(data.len() - off),
            };
            self.write_record(REC_APP, &data[off..off + n]).await?;
            off += n;
        }
        Ok(())
    }

    /// Прямая запись сырых байт в сокет (без framing).
    pub async fn raw_write(&mut self, payload: &[u8]) -> io::Result<()> {
        self.w.write_all(payload).await?;
        self.w.flush().await
    }

    pub async fn write_record_raw(&mut self, payload: &[u8]) -> io::Result<()> {
        self.w.write_all(payload).await?;
        self.w.flush().await
    }

    /// Малформед-запись (грейс фингерпринта).
    pub async fn write_malformed(&mut self) -> io::Result<()> {
        let mut body = [0u8; 4];
        crate::util::rng_fill(&mut body);
        self.w.write_all(&[REC_HANDSHAKE, 0, 0, 0, 0]).await?;
        self.w.write_all(&body).await
    }

    pub async fn flush(&mut self) -> io::Result<()> {
        self.w.flush().await
    }
}

/// Читатель записей.
pub struct RecordReader<R> {
    /// Внутренний поток (публичный: нужен для Send-безопасного чтения).
    pub r: R,
    layer: Layer,
    pub buf: Vec<u8>,
    pub max_record: usize,
    /// Счётчик «мусорных» записей (malformed) — для статистики.
    pub malformed: AtomicU64,
    pub first_record: AtomicBool,
    pub last_kind: AtomicU8,
}

impl<R: AsyncRead + Unpin> RecordReader<R> {
    pub fn into_inner(self) -> R {
        self.r
    }

    pub fn new(r: R, layer: Layer) -> Self {
        Self {
            r,
            layer,
            buf: Vec::with_capacity(REC_MAX + 64),
            max_record: if layer == Layer::Tls { 16384 + 2048 } else { MAX_PACKET + 64 },
            malformed: AtomicU64::new(0),
            first_record: AtomicBool::new(true),
            last_kind: AtomicU8::new(REC_APP),
        }
    }

    /// Сырое чтение из сокета.
    pub async fn read_raw(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        self.r.read(buf).await
    }

    pub async fn read_raw_exact(&mut self, buf: &mut [u8]) -> io::Result<()> {
        self.r.read_exact(buf).await.map(|_| ())
    }

    /// Читает одну запись. Возвращает (kind, data). kind == 0 — очередная
    /// малформед-запись: её содержимое уже пропущено.
    pub async fn read_record(&mut self) -> io::Result<(u8, Vec<u8>)> {
        let mut hdr = [0u8; 5];
        self.r.read_exact(&mut hdr).await?;
        let kind = hdr[0];
        let len = u16::from_be_bytes([hdr[3], hdr[4]]) as usize;
        if len > self.max_record {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "record too big"));
        }
        self.buf.resize(len, 0);
        self.r.read_exact(&mut self.buf).await?;
        self.first_record.store(false, Ordering::Relaxed);
        self.last_kind.store(kind, Ordering::Relaxed);
        Ok((kind, std::mem::take(&mut self.buf)))
    }
}

/// Полноценный защищённый дуплекс после рукопожатия.
pub struct SecureChannel<W, R> {
    pub w: RecordWriter<W>,
    pub r: RecordReader<R>,
    /// Cipher для отправки.
    pub tx: Cipher,
    /// Cipher для приёма.
    pub rx: Cipher,
}

impl<W: AsyncWrite + Unpin, R: AsyncRead + Unpin> SecureChannel<W, R> {
    pub async fn send(&mut self, payload: &[u8]) -> io::Result<()> {
        let mut buf = Vec::with_capacity(payload.len() + TAG_LEN);
        buf.extend_from_slice(payload);
        self.tx.seal(&mut buf);
        self.w.write_data(&buf).await?;
        self.w.flush().await
    }

    pub async fn recv(&mut self) -> io::Result<Vec<u8>> {
        loop {
            let (kind, mut data) = self.r.read_record().await?;
            if kind != REC_APP {
                // смена ключей / предупреждения / мусор — тихо пропускаем
                self.r.malformed.fetch_add(1, Ordering::Relaxed);
                continue;
            }
            return self
                .rx
                .open(&mut data)
                .map(|_| data)
                .map_err(ioerr);
        }
    }
}

/// Сгенерировать RX/TX ключи из общего секрета.
pub fn dir_keys(secret: &[u8; KEY_LEN], initiator: bool) -> ([u8; KEY_LEN], [u8; KEY_LEN], [u8; 4], [u8; 4]) {
    let mut h = blake3::Hasher::new_keyed(secret);
    h.update(b"lifeless/v2/dirs");
    let okm = *h.finalize().as_bytes();
    let mut h2 = blake3::Hasher::new();
    h2.update(&okm);
    h2.update(b"i2r");
    let i2r = *h2.finalize().as_bytes();
    let mut h3 = blake3::Hasher::new();
    h3.update(&okm);
    h3.update(b"r2i");
    let r2i = *h3.finalize().as_bytes();
    let pfxi = [b'I', b'2', b'R', 2];
    let pfxr = [b'R', b'2', b'I', 2];
    if initiator {
        (i2r, r2i, pfxi, pfxr)
    } else {
        (r2i, i2r, pfxr, pfxi)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const KEY: [u8; KEY_LEN] = [0x42; KEY_LEN];

    #[test]
    fn client_hello_mac_and_sni() {
        let ch = build_client_hello(&KEY, "www.microsoft.com", 1_700_000_000);
        let info = parse_client_hello_full(&ch.record).unwrap();
        assert_eq!(info.sni.as_deref(), Some("www.microsoft.com"));
        assert_eq!(info.session_id.len(), 32);
        let (ts, nonce) = verify_client_hello(&ch.record, &KEY, 1_700_000_100, 300).unwrap();
        assert_eq!(ts, 1_700_000_000);
        assert_eq!(&info.session_id[4..16], &nonce);

        let mut bad = ch.record.clone();
        bad[80] ^= 1;
        assert!(verify_client_hello(&bad, &KEY, 1_700_000_100, 300).is_err());

        // старый разбор (тело handshake) всё ещё достаёт random
        let pin = parse_client_hello(&ch.record[5..]).unwrap();
        assert_eq!(pin.len(), 32);
    }

    #[test]
    fn client_hello_rejects_old_ts() {
        let ch = build_client_hello(&KEY, "www.microsoft.com", 1000);
        assert!(verify_client_hello(&ch.record, &KEY, 10_000, 300).is_err());
    }

    #[test]
    fn early_tag_binds_pub_and_ch() {
        let ch = build_client_hello(&KEY, "www.microsoft.com", 1_700_000_000);
        let pub1 = [1u8; 32];
        let pub2 = [2u8; 32];
        let t1 = early_tag(&KEY, &ch.canon, &pub1, ch.ts);
        assert_eq!(t1, early_tag(&KEY, &ch.canon, &pub1, ch.ts));
        assert_ne!(t1, early_tag(&KEY, &ch.canon, &pub2, ch.ts));

        let mut bad_canon = ch.canon.clone();
        let n = bad_canon.len() - 1;
        bad_canon[n] ^= 1;
        assert_ne!(t1, early_tag(&KEY, &bad_canon, &pub1, ch.ts));
    }
}
