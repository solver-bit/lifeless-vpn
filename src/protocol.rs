//! Протокол приложения поверх зашифрованного канала.
//!
//! Кадры: `[u8 cmd][u16 BE len][payload]`, len == 0 — короткий кадр без payload.
//! Неизвестные команды у хостов игнорируются (совместимость). Если для
//! команды зарегистрирован обработчик в пуле — кадр отдаётся ему.

use bytes::{Buf, BufMut};

pub const PROTO_VERSION: u8 = 2;

pub const CMD_AUTH: u8 = 0x10;
/// Служебное подтверждение ключей после X25519-рукопожатия.
pub const AUTH_CONFIRM: &[u8] = b"lifeless/v2/key-confirm";
pub const CMD_CONNECT: u8 = 0x01;
pub const CMD_DATA: u8 = 0x02;
pub const CMD_CLOSE: u8 = 0x03;
pub const CMD_OK: u8 = 0x04;
pub const CMD_ERR: u8 = 0x05;
pub const CMD_PING: u8 = 0x11;
pub const CMD_PONG: u8 = 0x12;
pub const CMD_SID: u8 = 0x13;
pub const CMD_TASKS: u8 = 0x09;
pub const CMD_STATS: u8 = 0x8a;

pub const MAX_PAYLOAD: u16 = 65000;

#[derive(Clone, Debug)]
pub struct Frame {
    pub cmd: u8,
    pub payload: bytes::Bytes,
}

impl Frame {
    pub fn new(cmd: u8, payload: impl Into<bytes::Bytes>) -> Self {
        Self { cmd, payload: payload.into() }
    }

    pub fn short(cmd: u8) -> Self {
        Self { cmd, payload: bytes::Bytes::new() }
    }

    pub fn encode(&self) -> Vec<u8> {
        let mut v = Vec::with_capacity(3 + self.payload.len());
        v.put_u8(self.cmd);
        v.put_u16(self.payload.len() as u16);
        v.extend_from_slice(&self.payload);
        v
    }
}

/// Накопитель: вытаскивает кадры из потока байт.
#[derive(Default)]
pub struct FrameDecoder {
    buf: Vec<u8>,
    pub frames: Vec<Frame>,
}

impl FrameDecoder {
    pub fn new() -> Self {
        Self { buf: Vec::with_capacity(4096), frames: Vec::new() }
    }

    /// Возвращает false при фатальной ошибке (неверная длина).
    pub fn recv(&mut self, data: &[u8]) -> bool {
        self.buf.extend_from_slice(data);
        loop {
            if self.buf.len() < 3 {
                return true;
            }
            let len = u16::from_be_bytes([self.buf[1], self.buf[2]]) as usize;
            if len > MAX_PAYLOAD as usize {
                return false;
            }
            if self.buf.len() < 3 + len {
                return true;
            }
            let cmd = self.buf[0];
            let payload = bytes::Bytes::copy_from_slice(&self.buf[3..3 + len]);
            self.buf.drain(..3 + len);
            self.frames.push(Frame { cmd, payload });
        }
    }

    pub fn take(&mut self) -> Vec<Frame> {
        std::mem::take(&mut self.frames)
    }

    pub fn is_empty(&self) -> bool {
        self.buf.is_empty() && self.frames.is_empty()
    }
}

/// Адрес в CONNECT-кадре: [atyp][addr][port].
const ATYP_IPV4: u8 = 0x01;
const ATYP_DOMAIN: u8 = 0x03;
const ATYP_IPV6: u8 = 0x04;

pub fn encode_addr(host: &str, port: u16) -> Vec<u8> {
    let mut v = Vec::with_capacity(host.len() + 20);
    if let Ok(ip) = host.parse::<std::net::Ipv4Addr>() {
        v.push(ATYP_IPV4);
        v.extend_from_slice(&ip.octets());
    } else if let Ok(ip) = host.parse::<std::net::Ipv6Addr>() {
        v.push(ATYP_IPV6);
        v.extend_from_slice(&ip.octets());
    } else {
        v.push(ATYP_DOMAIN);
        v.push(host.len() as u8);
        v.extend_from_slice(host.as_bytes());
    }
    v.put_u16(port);
    v
}

pub fn decode_addr(b: &[u8]) -> anyhow::Result<(String, u16)> {
    let (host, port, _) = decode_addr_prefix(b)?;
    Ok((host, port))
}

/// Разобрать `[atyp][addr][port]` и вернуть, сколько байт занял адрес.
///
/// Нужен UDP-датаграммам: после адреса сразу идёт payload.
pub fn decode_addr_prefix(mut b: &[u8]) -> anyhow::Result<(String, u16, usize)> {
    use anyhow::{bail, Context};
    if b.is_empty() {
        bail!("short addr");
    }
    let total = b.len();
    let atyp = b.get_u8();
    let host = match atyp {
        ATYP_IPV4 => {
            if b.len() < 4 {
                bail!("short ipv4");
            }
            let ip = std::net::Ipv4Addr::new(b[0], b[1], b[2], b[3]);
            b.advance(4);
            ip.to_string()
        }
        ATYP_IPV6 => {
            if b.len() < 16 {
                bail!("short ipv6");
            }
            let mut x = [0u8; 16];
            x.copy_from_slice(&b[..16]);
            b.advance(16);
            std::net::Ipv6Addr::from(x).to_string()
        }
        ATYP_DOMAIN => {
            if b.is_empty() {
                bail!("short domain");
            }
            let n = b.get_u8() as usize;
            if b.len() < n {
                bail!("short domain body");
            }
            let s = std::str::from_utf8(&b[..n]).context("bad domain utf8")?.to_string();
            b.advance(n);
            s
        }
        _ => bail!("bad atyp {atyp}"),
    };
    if b.len() < 2 {
        bail!("short port");
    }
    let port = b.get_u16();
    Ok((host, port, total - b.len()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frames_roundtrip() {
        let mut d = FrameDecoder::new();
        let f = Frame::new(CMD_DATA, b"hello".to_vec());
        let mut bytes = f.encode();
        bytes.extend_from_slice(&Frame::short(CMD_PING).encode());
        // режем в произвольных местах
        for chunk in bytes.chunks(4) {
            assert!(d.recv(chunk));
        }
        let frames = d.take();
        assert_eq!(frames.len(), 2);
        assert_eq!(&frames[0].payload[..], b"hello");
        assert_eq!(frames[1].cmd, CMD_PING);
    }

    #[test]
    fn auth_confirm_frame_roundtrip() {
        let f = Frame::new(CMD_AUTH, AUTH_CONFIRM.to_vec());
        let mut d = FrameDecoder::new();
        assert!(d.recv(&f.encode()));
        let frames = d.take();
        assert_eq!(frames.len(), 1);
        assert_eq!(frames[0].cmd, CMD_AUTH);
        assert_eq!(frames[0].payload.as_ref(), AUTH_CONFIRM);
    }

    #[test]
    fn addr_roundtrip() {
        for (h, p) in [("example.com", 443u16), ("127.0.0.1", 80), ("::1", 8080)] {
            let e = encode_addr(h, p);
            let (h2, p2) = decode_addr(&e).unwrap();
            assert_eq!((h2.as_str(), p2), (h, p));
            let (_, _, used) = decode_addr_prefix(&e).unwrap();
            assert_eq!(used, e.len());
        }
    }
}
