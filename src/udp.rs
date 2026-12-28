//! UDP-релей поверх QUIC DATAGRAM.
//!
//! SOCKS5 `UDP ASSOCIATE` на клиенте принимает датаграммы от приложения,
//! упаковывает их в QUIC DATAGRAM и отправляет на сервер. Сервер держит
//! один UDP-сокет на ассоциацию и пересылает payload target'у. Ответы
//! возвращаются тем же путём.
//!
//! Формат data-датаграммы:
//! `[ver u8][flags u8][assoc_id u32 BE][seq u32 BE][atyp/addr/port][payload]`.
//! Control stream (надёжный, после HELLO/challenge/tag):
//! `OP_UDP_ASSOCIATE`, `OP_UDP_KEEPALIVE`, `OP_UDP_CLOSE`.

use anyhow::{bail, Result};
use bytes::BufMut;
use std::net::{IpAddr, Ipv4Addr};

pub const DATAGRAM_VERSION: u8 = 1;
/// ver + flags + assoc_id + seq.
pub const DATAGRAM_HEADER: usize = 10;

pub const OP_UDP_ASSOCIATE: u8 = 0x02;
pub const OP_UDP_KEEPALIVE: u8 = 0x03;
pub const OP_UDP_CLOSE: u8 = 0x04;

/// Настройки серверной стороны UDP-релея.
#[derive(Clone, Copy, Debug)]
pub struct UdpConfig {
    pub enabled: bool,
    pub idle_secs: u64,
    pub max_assoc: usize,
    pub max_targets: usize,
    /// Разрешать private/loopback target'ы. Только для локальных тестов.
    pub allow_private: bool,
}

impl Default for UdpConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            idle_secs: 60,
            max_assoc: 256,
            max_targets: 64,
            allow_private: false,
        }
    }
}

/// Собрать data-датаграмму.
pub fn encode_datagram(assoc_id: u32, seq: u32, host: &str, port: u16, payload: &[u8]) -> Vec<u8> {
    let addr = crate::protocol::encode_addr(host, port);
    let mut out = Vec::with_capacity(DATAGRAM_HEADER + addr.len() + payload.len());
    out.put_u8(DATAGRAM_VERSION);
    out.put_u8(0);
    out.put_u32(assoc_id);
    out.put_u32(seq);
    out.extend_from_slice(&addr);
    out.extend_from_slice(payload);
    out
}

pub struct Datagram<'a> {
    pub assoc_id: u32,
    pub seq: u32,
    pub host: String,
    pub port: u16,
    pub payload: &'a [u8],
}

pub fn decode_datagram(buf: &[u8]) -> Result<Datagram<'_>> {
    if buf.len() < DATAGRAM_HEADER + 1 {
        bail!("короткая UDP-датаграмма");
    }
    if buf[0] != DATAGRAM_VERSION {
        bail!("неизвестная версия UDP-датаграммы {}", buf[0]);
    }
    let assoc_id = u32::from_be_bytes(buf[2..6].try_into().unwrap());
    let seq = u32::from_be_bytes(buf[6..10].try_into().unwrap());
    let (host, port, used) = crate::protocol::decode_addr_prefix(&buf[DATAGRAM_HEADER..])?;
    let payload = &buf[DATAGRAM_HEADER + used..];
    Ok(Datagram { assoc_id, seq, host, port, payload })
}

/// Быстро достать assoc_id для демультиплекса, не разбирая адрес.
pub fn peek_assoc_id(buf: &[u8]) -> Option<u32> {
    if buf.len() >= 6 && buf[0] == DATAGRAM_VERSION {
        Some(u32::from_be_bytes(buf[2..6].try_into().ok()?))
    } else {
        None
    }
}

/// SOCKS5 UDP request/response: `[RSV 2][FRAG 1][atyp/addr/port][payload]`.
pub fn encode_socks_udp(host: &str, port: u16, payload: &[u8]) -> Vec<u8> {
    let addr = crate::protocol::encode_addr(host, port);
    let mut out = Vec::with_capacity(3 + addr.len() + payload.len());
    out.extend_from_slice(&[0, 0, 0]);
    out.extend_from_slice(&addr);
    out.extend_from_slice(payload);
    out
}

pub struct SocksUdp<'a> {
    pub host: String,
    pub port: u16,
    pub payload: &'a [u8],
}

pub fn decode_socks_udp(buf: &[u8]) -> Result<SocksUdp<'_>> {
    if buf.len() < 4 {
        bail!("короткий SOCKS UDP");
    }
    if buf[2] != 0 {
        bail!("SOCKS UDP fragmentation не поддерживается");
    }
    let (host, port, used) = crate::protocol::decode_addr_prefix(&buf[3..])?;
    let payload = &buf[3 + used..];
    Ok(SocksUdp { host, port, payload })
}

/// Адреса, которые сервер не должен достигать по просьбе клиента.
///
/// Это защита от SSRF/open relay: private, loopback, link-local, CGNAT,
/// multicast, unspecified и IPv4-mapped private.
pub fn is_forbidden_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => {
            let o = v4.octets();
            let cgnat = o[0] == 100 && (o[1] & 0xc0) == 64;
            v4.is_loopback()
                || v4.is_private()
                || v4.is_link_local()
                || v4.is_multicast()
                || v4.is_unspecified()
                || v4.is_broadcast()
                || cgnat
                || o[0] == 0
        }
        IpAddr::V6(v6) => {
            let seg = v6.segments();
            // IPv4-mapped (::ffff:a.b.c.d) и устаревший IPv4-compatible
            // (::a.b.c.d) не должны обходить private/loopback-проверку.
            let compat = if seg[..6].iter().all(|s| *s == 0) {
                Some(Ipv4Addr::new(
                    (seg[6] >> 8) as u8,
                    seg[6] as u8,
                    (seg[7] >> 8) as u8,
                    seg[7] as u8,
                ))
            } else {
                None
            };
            let v4_private = v6
                .to_ipv4_mapped()
                .or(compat)
                .map(|v4| {
                    let o = v4.octets();
                    v4.is_loopback()
                        || v4.is_private()
                        || v4.is_link_local()
                        || v4.is_unspecified()
                        || (o[0] == 100 && (o[1] & 0xc0) == 64)
                })
                .unwrap_or(false);
            let site_local = (v6.segments()[0] & 0xffc0) == 0xfec0;
            v6.is_loopback()
                || v6.is_unique_local()
                || v6.is_unicast_link_local()
                || v6.is_multicast()
                || v6.is_unspecified()
                || v4_private
                || site_local
        }
    }
}

/// Порты, которые разрешено релеить: high ports, DNS, NTP, QUIC/HTTP3.
pub fn port_allowed(port: u16) -> bool {
    port >= 1024 || port == 53 || port == 123 || port == 443
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{Ipv4Addr, Ipv6Addr};

    #[test]
    fn datagram_roundtrip() {
        for (h, p) in [("127.0.0.1", 9090u16), ("::1", 5353), ("example.com", 443)] {
            let e = encode_datagram(7, 42, h, p, b"hello");
            let d = decode_datagram(&e).unwrap();
            assert_eq!(d.assoc_id, 7);
            assert_eq!(d.seq, 42);
            assert_eq!(d.host, h);
            assert_eq!(d.port, p);
            assert_eq!(d.payload, b"hello");
            assert_eq!(peek_assoc_id(&e), Some(7));
        }
    }

    #[test]
    fn socks_udp_roundtrip() {
        for (h, p) in [("1.2.3.4", 53u16), ("::1", 123), ("localhost", 9090)] {
            let e = encode_socks_udp(h, p, b"payload");
            let d = decode_socks_udp(&e).unwrap();
            assert_eq!(d.host, h);
            assert_eq!(d.port, p);
            assert_eq!(d.payload, b"payload");
        }
        assert!(decode_socks_udp(&[0, 0, 1]).is_err());
        assert!(decode_socks_udp(&[0, 0, 1, 1, 0, 0, 0, 0, 0, 0]).is_err());
    }

    #[test]
    fn forbidden_targets() {
        for ip in [
            "127.0.0.1",
            "10.0.0.1",
            "172.16.0.1",
            "192.168.0.1",
            "169.254.169.254",
            "100.64.0.1",
            "224.0.0.1",
            "0.0.0.0",
            "::1",
            "fc00::1",
            "fe80::1",
            "ff02::1",
            "::ffff:127.0.0.1",
            "::127.0.0.1",
        ] {
            assert!(is_forbidden_ip(ip.parse().unwrap()), "{ip} должен быть запрещён");
        }
        for ip in ["1.1.1.1", "8.8.8.8", "2606:4700:4700::1111"] {
            assert!(!is_forbidden_ip(ip.parse().unwrap()), "{ip} должен быть разрешён");
        }
    }

    #[test]
    fn port_policy() {
        assert!(port_allowed(53));
        assert!(port_allowed(123));
        assert!(port_allowed(443));
        assert!(port_allowed(9090));
        assert!(!port_allowed(22));
        assert!(!port_allowed(80));
        assert!(!port_allowed(0));
    }


}
