//! Криптоядро Lifeless v2.
//!
//! Один мастер-секрет (32 байта) -> через BLAKE3 keyed-hash выводится
//! Fish-ключ сервера и ключ клиента. Канал (сессия) защищён:
//!   X25519 (эфемерный)  ->  XChaCha20-Poly1305 (AEAD)
//! Каждый пакет пломбируется 16-байтовым tag'ом, порядковый номер пакета
//! входит в nonce и в AAD — пакеты нельзя ни подделать, ни переставить,
//! ни отрезать/переиграть (replay).

use anyhow::{bail, Context, Result};
use chacha20poly1305::aead::{AeadInPlace, KeyInit};
use chacha20poly1305::{Key, Tag, XChaCha20Poly1305, XNonce};
use std::sync::atomic::{AtomicU64, Ordering};
use subtle::ConstantTimeEq;
use zeroize::Zeroize;

pub const KEY_LEN: usize = 32;
pub const NONCE_LEN: usize = 24;
pub const TAG_LEN: usize = 16;
/// Максимальный размер защищённого пакета (голова + полезная нагрузка + tag).
pub const MAX_PACKET: usize = 1472;

const MASTER_FILE_PREFIX: &str = "LFLS2";

/// Мастер-секрет профиля.
#[derive(Clone)]
pub struct Master {
    key: [u8; KEY_LEN],
    pub salt: [u8; 16],
    pub epoch: u32,
}

impl std::fmt::Debug for Master {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Master(<redacted>)")
    }
}

impl Drop for Master {
    fn drop(&mut self) {
        self.key.zeroize();
    }
}

fn random<const N: usize>() -> Result<[u8; N]> {
    let mut b = [0u8; N];
    getrandom::getrandom(&mut b).map_err(|e| anyhow::anyhow!("нет доступа к /dev/urandom: {e}"))?;
    Ok(b)
}

impl Master {
    pub fn generate() -> Result<Self> {
        Ok(Self {
            key: random()?,
            salt: random()?,
            epoch: 1,
        })
    }

    pub fn from_hex(s: &str) -> Result<Self> {
        let raw = hex::decode(s.trim()).map_err(|_| anyhow::anyhow!("мастер-ключ: не hex"))?;
        // Формат: [32 secret][16 salt][4 epoch le]
        if raw.len() < KEY_LEN + 16 + 4 {
            bail!("мастер-ключ слишком короткий");
        }
        let mut key = [0u8; KEY_LEN];
        key.copy_from_slice(&raw[..KEY_LEN]);
        let mut salt = [0u8; 16];
        salt.copy_from_slice(&raw[KEY_LEN..KEY_LEN + 16]);
        let epoch = u32::from_le_bytes(raw[KEY_LEN + 16..KEY_LEN + 20].try_into().unwrap());
        Ok(Self { key, salt, epoch })
    }

    pub fn to_hex(&self) -> String {
        let mut v = Vec::with_capacity(52);
        v.extend_from_slice(&self.key);
        v.extend_from_slice(&self.salt);
        v.extend_from_slice(&self.epoch.to_le_bytes());
        hex::encode(v)
    }

    /// Ротация мастер-секрета: новый secret, новый salt и следующий epoch.
    /// Старый `client_key()` после этого уже не выводится.
    pub fn rotate(&mut self) -> Result<()> {
        self.key = random()?;
        self.salt = random()?;
        self.epoch = self.epoch.checked_add(1).unwrap_or(1).max(1);
        Ok(())
    }

    /// Общий файл конфигурации `master.key`.
    pub fn to_file(&self) -> String {
        format!("{MASTER_FILE_PREFIX}{}\n", self.to_hex())
    }

    pub fn from_file(s: &str) -> Result<Self> {
        for line in s.lines() {
            let line = line.trim();
            if let Some(v) = line.strip_prefix(MASTER_FILE_PREFIX) {
                return Self::from_hex(v);
            }
        }
        bail!("в файле нет строки {MASTER_FILE_PREFIX}<hex>")
    }

    fn derive(&self, label: &[u8]) -> [u8; KEY_LEN] {
        let mut h = blake3::Hasher::new_keyed(&self.key);
        h.update(&self.salt);
        h.update(&self.epoch.to_le_bytes());
        h.update(label);
        let mut out = [0u8; KEY_LEN];
        out.copy_from_slice(h.finalize().as_bytes());
        out
    }

    /// Ключ клиента (секрет, который знает только владелец клиента).
    pub fn client_key(&self) -> ClientKey {
        ClientKey(self.derive(b"lifeless/v2/client"))
    }

    /// Ключ транспортного слоя сервера (сервер получает только его).
    pub fn server_key(&self) -> [u8; KEY_LEN] {
        self.derive(b"lifeless/v2/server")
    }
}

pub struct ClientKey(pub [u8; KEY_LEN]);

impl ClientKey {
    pub fn to_hex(&self) -> String {
        hex::encode(self.0)
    }

    pub fn from_hex(s: &str) -> Result<Self> {
        let raw = hex::decode(s.trim()).map_err(|_| anyhow::anyhow!("client key: не hex"))?;
        if raw.len() != KEY_LEN {
            bail!("client key: нужен ровно 32 байта");
        }
        let mut k = [0u8; KEY_LEN];
        k.copy_from_slice(&raw);
        Ok(Self(k))
    }
}

/// Детерминированное «цензурное» состояние сервера (журнал записей).
/// Обе стороны вычисляют одинаковым, чтобы клиент мог спросить сервер о блокировках.
pub fn censor_state(server_key: &[u8; KEY_LEN], addrs: &[&str]) -> [u8; 32] {
    let mut h = blake3::Hasher::new_keyed(server_key);
    h.update(b"lifeless/v2/censor");
    let mut v: Vec<&str> = addrs.to_vec();
    v.sort_unstable();
    for a in v {
        h.update(a.as_bytes());
        h.update(b"\n");
    }
    *h.finalize().as_bytes()
}

/// Ключ KDF для конкретного клиентского профиля (ibt).
pub fn client_auth_key(client_key: &[u8; KEY_LEN]) -> [u8; KEY_LEN] {
    let mut h = blake3::Hasher::new_keyed(client_key);
    h.update(b"lifeless/v2/auth");
    *h.finalize().as_bytes()
}

/// Публичный идентификатор auth-ключа для multi-auth: не раскрывает ключ,
/// но позволяет серверу выбрать нужный из нескольких записей `auth:`.
pub fn auth_key_id(auth_key: &[u8; KEY_LEN]) -> [u8; 8] {
    let h = blake3::keyed_hash(auth_key, b"lifeless/v2/key-id");
    let mut id = [0u8; 8];
    id.copy_from_slice(&h.as_bytes()[..8]);
    id
}

/// Готовый AEAD-контекст для одного направления записи/чтения.
pub struct Cipher {
    aead: XChaCha20Poly1305,
    /// Префикс nonce, уникальный для ключа (направление).
    nonce_prefix: [u8; 4],
    /// Счётчик пакетов. Стартует с отправленного контекста (для минимизации).
    send_seq: AtomicU64,
    recv_seq: u64,
}

impl Cipher {
    pub fn new(key: &[u8; KEY_LEN], nonce_prefix: [u8; 4], recv_seq: u64, send_seq: u64) -> Self {
        Self {
            aead: XChaCha20Poly1305::new(Key::from_slice(key)),
            nonce_prefix,
            send_seq: AtomicU64::new(send_seq),
            recv_seq,
        }
    }

    #[inline]
    fn nonce(prefix: [u8; 4], seq: u64) -> XNonce {
        let mut n = [0u8; NONCE_LEN];
        n[..4].copy_from_slice(&prefix);
        n[4..12].copy_from_slice(&seq.to_le_bytes());
        XNonce::from(n)
    }

    #[inline]
    fn aad(seq: u64) -> [u8; 8] {
        seq.to_le_bytes()
    }

    /// Шифрует буфер (in place), возвращает номер пакета.
    pub fn seal(&self, buf: &mut Vec<u8>) -> u64 {
        let seq = self.send_seq.fetch_add(1, Ordering::Relaxed);
        let tag = self
            .aead
            .encrypt_in_place_detached(&Self::nonce(self.nonce_prefix, seq), &Self::aad(seq), buf)
            .expect("AEAD seal");
        buf.extend_from_slice(tag.as_slice());
        seq
    }

    /// Расшифровывает буфер (in place; tag обрезается).
    pub fn open(&mut self, buf: &mut Vec<u8>) -> Result<()> {
        if buf.len() < TAG_LEN {
            bail!("пакет короче tag");
        }
        let seq = self.recv_seq;
        self.recv_seq = self.recv_seq.wrapping_add(1);
        let tl = buf.len() - TAG_LEN;
        let tag = Tag::clone_from_slice(&buf[tl..]);
        buf.truncate(tl);
        self.aead
            .decrypt_in_place_detached(&Self::nonce(self.nonce_prefix, seq), &Self::aad(seq), buf, &tag)
            .map_err(|_| anyhow::anyhow!("AEAD: пакет не прошёл проверку"))?;
        Ok(())
    }

    /// Сколько пакетов уже отправлено (для миграции / смены носителя).
    pub fn send_counter(&self) -> u64 {
        self.send_seq.load(Ordering::Relaxed)
    }
}

/// Сравнение ключей за константное время.
pub fn ct_eq(a: &[u8; KEY_LEN], b: &[u8; KEY_LEN]) -> bool {
    a.ct_eq(b).into()
}

/// Сравнение байтов за константное время.
pub fn ct_eq_bytes(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && a.ct_eq(b).into()
}

/// X25519-разделяемый секрет -> 32-байтовый ключ сессии.
pub fn session_key(shared: &[u8; 32], context: &[u8]) -> [u8; KEY_LEN] {
    *blake3::keyed_hash(shared, context).as_bytes()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn seal_open_roundtrip() {
        let m = Master::generate().unwrap();
        let ck = m.client_key();
        let key = ck.0;
        let mut a = Cipher::new(&key, [1, 2, 3, 4], 0, 0);
        let mut b = Cipher::new(&key, [1, 2, 3, 4], 0, 0);
        let mut buf = b"hello lifeless".to_vec();
        a.seal(&mut buf);
        b.open(&mut buf).unwrap();
        assert_eq!(&buf, b"hello lifeless");

        // Подмена байта -> ошибка
        let mut bad = b"tamper".to_vec();
        a.seal(&mut bad);
        bad[1] ^= 0xff;
        assert!(b.open(&mut bad).is_err());
    }

    #[test]
    fn replay_rejected() {
        let m = Master::generate().unwrap();
        let key = m.client_key().0;
        let mut a = Cipher::new(&key, [9; 4], 0, 0);
        let mut b = Cipher::new(&key, [9; 4], 0, 0);
        let mut p1 = b"one".to_vec();
        a.seal(&mut p1);
        b.open(&mut p1.clone()).unwrap();
        assert!(b.open(&mut p1).is_err(), "повтор пакета должен падать");
    }

    #[test]
    fn auth_key_id_is_stable_and_distinct() {
        let a = [1u8; KEY_LEN];
        let b = [2u8; KEY_LEN];
        assert_eq!(auth_key_id(&a), auth_key_id(&a));
        assert_ne!(auth_key_id(&a), auth_key_id(&b));
    }

    #[test]
    fn master_rotate_changes_client_key() {
        let mut m = Master::generate().unwrap();
        let before = m.client_key().to_hex();
        let epoch = m.epoch;
        m.rotate().unwrap();
        assert_ne!(before, m.client_key().to_hex());
        assert_eq!(m.epoch, epoch + 1);
        let restored = Master::from_file(&m.to_file()).unwrap();
        assert_eq!(restored.client_key().to_hex(), m.client_key().to_hex());
    }

    #[test]
    fn master_file_roundtrip() {
        let m = Master::generate().unwrap();
        let s = m.to_file();
        let m2 = Master::from_file(&s).unwrap();
        assert_eq!(m.to_hex(), m2.to_hex());
    }
}
