//! Формат профиля Lifeless v2 и реестр профилей.
//!
//! Пользователь никогда не редактирует бинарные ключи вручную:
//! сервер пишет `server.conf` и `client.conf`, файл client.conf можно
//! передать как строку, QR/копипастом или файлом — одна команда на клиенте.

use anyhow::{bail, Context, Result};
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine;
use std::collections::BTreeMap;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};

use crate::crypto::{client_auth_key, ClientKey, KEY_LEN};

pub const MAGIC: &str = "lifeless://v2";
pub const VERSION: u32 = 2;
/// Сетевые режимы (tls_mimic / binary obfs / obfs off). Ключ выводит сам сервер.
pub const NETMODE_BIT: u8 = 1;
/// Транспортно-нейтральный режим (QUIC/другое и UDP-миграция).
pub const ANY_MODE_BIT: u8 = 2;

const DELIM: char = '\u{0822}';

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NodeMode {
    Profile,
    Direct,
    Socks5,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ClientMode {
    /// Полная VPN-подобная маршрутизация всей системы через прокси.
    Vpn,
    /// SOCKS5, но подключения к серверам Lifeless — напрямую.
    Local,
}

pub fn node_mode_from_tag(tag: &str) -> (NodeMode, String) {
    if tag == "direct" {
        (NodeMode::Direct, String::new())
    } else if let Some(p) = tag.strip_prefix("socks5@") {
        (NodeMode::Socks5, p.to_string())
    } else if tag == "lifeless@v2" || tag.starts_with("lifeless") {
        (NodeMode::Profile, tag.to_string())
    } else {
        (NodeMode::Direct, String::new())
    }
}

/// Представление записи клиентского профиля (как в Hysteria/CVL: одна строка — можно передать).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Profile {
    pub tag: String,
    pub addr: SocketAddr,
    pub obfs: String,
    pub auth: String,
    pub up_mbps: u32,
    pub down_mbps: u32,
    pub mode: u8,
    /// Транспорт: `tcp` (по умолчанию) или `quic`.
    pub transport: String,
    /// BLAKE3-отпечаток DER-сертификата для QUIC.
    pub cert_fp: Option<String>,
    /// SNI для QUIC. None — не отправлять SNI (TLS ServerName = IP сервера).
    pub sni: Option<String>,
    /// Группа: клиенты с одинаковой группой делят master-секрет.
    pub group: Option<String>,
    /// Для writable реестров — файл с master-секретом.
    pub master_file: Option<PathBuf>,
}

fn get<'a>(m: &'a BTreeMap<&'a str, &'a str>, k: &str) -> Result<&'a str> {
    m.get(k).copied().with_context(|| format!("в профиле нет поля `{k}`"))
}

impl Profile {
    pub fn parse_line(line: &str) -> Result<Self> {
        let line = line.trim();
        let rest = line
            .strip_prefix(MAGIC)
            .with_context(|| format!("строка не начинается с {MAGIC}"))?;
        let mut m = BTreeMap::new();
        for seg in rest.trim_start_matches('?').split('&') {
            if seg.is_empty() {
                continue;
            }
            let (k, v) = seg
                .split_once('=')
                .with_context(|| format!("поле `{seg}` без значения"))?;
            m.insert(k, v);
        }
        if let Ok(v) = get(&m, "v")?.parse::<u32>() {
            if v != VERSION {
                bail!("профиль версии {v}, поддерживается только {VERSION}");
            }
        }
        Ok(Self {
            tag: get(&m, "tag")?.to_string(),
            addr: get(&m, "addr")?.parse().context("addr должен быть host:port")?,
            obfs: get(&m, "obfs")?.to_string(),
            auth: get(&m, "auth")?.to_string(),
            up_mbps: get(&m, "upmbps").unwrap_or("0").parse().unwrap_or(0),
            down_mbps: get(&m, "downmbps").unwrap_or("0").parse().unwrap_or(0),
            mode: get(&m, "mode").unwrap_or("1").parse().unwrap_or(NETMODE_BIT),
            transport: m.get("transport").map(|s| s.to_string()).unwrap_or_else(|| "tcp".into()),
            cert_fp: m.get("certfp").map(|s| s.to_string()).filter(|s| !s.is_empty()),
            sni: m.get("sni").map(|s| s.to_string()).filter(|s| !s.is_empty()),
            group: m.get("group").map(|s| s.to_string()).filter(|s| !s.is_empty()),
            master_file: m.get("mf").map(PathBuf::from),
        })
    }

    pub fn to_line(&self) -> String {
        let mut s = format!(
            "{MAGIC}?v={VERSION}&tag={tag}&addr={addr}&obfs={obfs}&auth={auth}&upmbps={up}&downmbps={down}&mode={mode}",
            tag = self.tag,
            addr = self.addr,
            obfs = urlencode(&self.obfs),
            auth = self.auth,
            up = self.up_mbps,
            down = self.down_mbps,
            mode = self.mode,
        );
        if self.transport != "tcp" {
            s.push_str("&transport=");
            s.push_str(&urlencode(&self.transport));
        }
        if let Some(fp) = &self.cert_fp {
            s.push_str("&certfp=");
            s.push_str(&urlencode(fp));
        }
        if let Some(sni) = &self.sni {
            s.push_str("&sni=");
            s.push_str(&urlencode(sni));
        }
        if let Some(g) = &self.group {
            s.push_str("&group=");
            s.push_str(&urlencode(g));
        }
        s
    }

    /// Кодирование в base64url для «одной строки» (копипаст/QR).
    pub fn encode(&self) -> String {
        URL_SAFE_NO_PAD.encode(self.to_line().as_bytes())
    }

    /// Декодирование: принимает и голый base64url, и open-строку.
    pub fn decode(s: &str) -> Result<Vec<Self>> {
        let s = s.trim();
        if s.starts_with(MAGIC) {
            return Ok(vec![Self::parse_line(s)?]);
        }
        let raw = URL_SAFE_NO_PAD
            .decode(s)
            .context("не удалось декодировать профиль (base64url)")?;
        let text = String::from_utf8(raw).context("профиль не UTF-8")?;
        let items: Vec<Profile> = text
            .split(DELIM)
            .map(|l| l.trim())
            .filter(|l| !l.is_empty())
            .map(Self::parse_line)
            .collect::<Result<_>>()?;
        if items.is_empty() {
            bail!("пустой список профилей");
        }
        Ok(items)
    }

    /// Кодирование списка профилей (медленный/быстрый ядра = два профиля).
    pub fn encode_list(list: &[Profile]) -> String {
        URL_SAFE_NO_PAD.encode(list.iter().map(|p| p.to_line()).collect::<Vec<_>>().join(&DELIM.to_string()))
    }

    pub fn client_auth_key(&self) -> Result<[u8; KEY_LEN]> {
        let ck = ClientKey::from_hex(&self.auth)?;
        Ok(client_auth_key(&ck.0))
    }

    /// «Горизонтальные» пиры из реестра (тот же master-секрет, другие адреса).
    pub fn siblings(&self, all: &[Profile]) -> Vec<SocketAddr> {
        let Some(g) = &self.group else { return vec![] };
        all.iter()
            .filter(|p| p.group.as_ref() == Some(g) && p.addr != self.addr)
            .map(|p| p.addr)
            .collect()
    }
}

fn urlencode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => out.push(b as char),
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

pub fn deobfs_sni(obfs: &str) -> Vec<(u16, String)> {
    let mut out = Vec::new();
    if let Some((_, rest)) = obfs.split_once(':') {
        for t in rest.split(':') {
            if let Some(v) = t.strip_prefix("sni=") {
                if let Some((p, san)) = v.split_once(',') {
                    if let Ok(p) = p.parse::<u16>() {
                        out.push((p, san.to_string()));
                    }
                }
            }
        }
    }
    out
}

/// Серверная конфигурация (никогда целиком не попадает на клиент).
#[derive(Clone, Debug)]
pub struct ServerConf {
    pub listen: Vec<SocketAddr>,
    /// UDP-адрес для QUIC (если задан).
    pub quic: Option<SocketAddr>,
    pub obfs: String,
    /// Записи клиентов: имя -> auth-ключ.
    pub auth: Vec<(String, String)>,
    pub up_mbps: u32,
    pub down_mbps: u32,
    /// Домены, заблокированные в стране (нужен rewrite).
    pub censor_blacklist: Vec<String>,
    /// Валидные SNI для мимикрии.
    pub TLS_SAN: Vec<String>,
    pub version: u32,
    pub fastopen: bool,
    /// UDP-релей поверх QUIC DATAGRAM. По умолчанию выключен.
    pub udp: bool,
    /// Разрешать UDP на private/loopback адреса. Только для тестов.
    pub udp_allow_private: bool,
    /// Reality-like fallback: куда проксировать неопознанные TLS-соединения.
    pub fallback: Option<String>,
    pub fallback_sni: Option<String>,
    pub fallback_allow: Vec<String>,
    pub fallback_follow_sni: bool,
    pub fallback_max_conns: usize,
    pub fallback_idle_secs: u64,
    pub fallback_max_bytes: u64,
    pub fallback_max_secs: u64,
    pub reality_skew_secs: u64,
    pub reality_early_timeout_ms: u64,
    pub reality_ch_timeout_ms: u64,
    pub disable_udp: bool,
}

pub const OBFS_TLS: &str = "tls";
pub const OBFS_BINARY: &str = "binary";
pub const OBFS_TLS_QUIC: &str = "tls:quic";

pub fn valid_obfs(obfs: &str) -> bool {
    let s = match obfs.strip_prefix('@') {
        Some(s) => s,
        None => return false,
    };
    let Some((name, rest)) = s.split_once(':') else {
        return name_ok(s);
    };
    if !name_ok(name) {
        return false;
    }
    rest.split(':').all(|t| {
        if t == "quic" {
            return name == OBFS_TLS;
        }
        let Some(v) = t.strip_prefix("sni=") else { return false };
        let Some((port, san)) = v.split_once(',') else { return false };
        port.parse::<u16>().is_ok() && !san.is_empty()
    })
}

fn name_ok(name: &str) -> bool {
    matches!(name, "tls" | "binary" | "gen")
}

/// Удобная сборка строки obfs.
pub fn make_obfs(name: &str, sni: &[(u16, String)]) -> String {
    let _ = OBFS_BINARY;
    let mut s = format!("@{name}");
    for (port, san) in sni {
        s.push_str(&format!(":sni={port},{san}"));
    }
    if name == "tls" && sni.is_empty() {
        s.push_str(":sni=443,www.microsoft.com");
    }
    s
}

fn parse_flag(v: &str) -> Result<bool> {
    match v {
        "on" | "true" | "1" | "yes" => Ok(true),
        "off" | "false" | "0" | "no" => Ok(false),
        other => bail!("ожидается on/off, получено `{other}`"),
    }
}

/// SNI из строки obfs (`@tls:sni=443,www.microsoft.com`).
pub fn obfs_sni(obfs: &str) -> Option<String> {
    for part in obfs.split(':') {
        if let Some(v) = part.strip_prefix("sni=") {
            if let Some((_port, sni)) = v.split_once(',') {
                let sni = sni.trim();
                if !sni.is_empty() {
                    return Some(sni.to_string());
                }
            }
        }
    }
    None
}

/// Чтение server.conf (строки `key: value`).
pub fn parse_server_conf(text: &str) -> Result<ServerConf> {
    let mut listen = Vec::new();
    let mut quic = None;
    let mut obfs = String::new();
    let mut auth = Vec::new();
    let (mut up, mut down) = (0u32, 0u32);
    let mut blacklist = Vec::new();
    let mut san = Vec::new();
    let mut udp = false;
    let mut udp_allow_private = false;
    let mut fallback = None;
    let mut fallback_sni = None;
    let mut fallback_allow = Vec::new();
    let mut fallback_follow_sni = false;
    let mut fallback_max_conns = 256usize;
    let mut fallback_idle_secs = 45u64;
    let mut fallback_max_bytes = 8 * 1024 * 1024u64;
    let mut fallback_max_secs = 120u64;
    let mut reality_skew_secs = 300u64;
    let mut reality_early_timeout_ms = 500u64;
    let mut reality_ch_timeout_ms = 2000u64;
    for raw in text.lines() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if let Some(v) = line.strip_prefix("listen:") {
            listen.push(v.trim().parse::<SocketAddr>().context("bad listen addr")?);
        } else if let Some(v) = line.strip_prefix("quic:") {
            quic = Some(v.trim().parse::<SocketAddr>().context("bad quic addr")?);
        } else if let Some(v) = line.strip_prefix("obfs:") {
            obfs = v.trim().to_string();
        } else if let Some(v) = line.strip_prefix("auth:") {
            let v = v.trim();
            let (name, key) = v.split_once(',').context("auth: имя,ключ")?;
            auth.push((name.trim().to_string(), key.trim().to_string()));
        } else if let Some(v) = line.strip_prefix("upmbps:") {
            up = v.trim().parse().unwrap_or(0);
        } else if let Some(v) = line.strip_prefix("downmbps:") {
            down = v.trim().parse().unwrap_or(0);
        } else if let Some(v) = line.strip_prefix("blacklist:") {
            blacklist.extend(
                v.trim()
                    .split(',')
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty()),
            );
        } else if let Some(v) = line.strip_prefix("san:") {
            san.extend(v.trim().split(',').map(|s| s.trim().to_string()).filter(|s| !s.is_empty()));
        } else if let Some(v) = line.strip_prefix("udp:") {
            udp = parse_flag(v.trim()).with_context(|| format!("udp: {v}"))?;
        } else if let Some(v) = line.strip_prefix("udp_allow_private:") {
            udp_allow_private =
                parse_flag(v.trim()).with_context(|| format!("udp_allow_private: {v}"))?;
        } else if let Some(v) = line.strip_prefix("fallback:") {
            fallback = Some(v.trim().to_string());
        } else if let Some(v) = line.strip_prefix("fallback_sni:") {
            fallback_sni = Some(v.trim().to_string());
        } else if let Some(v) = line.strip_prefix("fallback_allow:") {
            fallback_allow.extend(
                v.trim()
                    .split(',')
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty()),
            );
        } else if let Some(v) = line.strip_prefix("fallback_follow_sni:") {
            fallback_follow_sni =
                parse_flag(v.trim()).with_context(|| format!("fallback_follow_sni: {v}"))?;
        } else if let Some(v) = line.strip_prefix("fallback_max_conns:") {
            fallback_max_conns = v.trim().parse().context("fallback_max_conns")?;
        } else if let Some(v) = line.strip_prefix("fallback_idle_secs:") {
            fallback_idle_secs = v.trim().parse().context("fallback_idle_secs")?;
        } else if let Some(v) = line.strip_prefix("fallback_max_bytes:") {
            fallback_max_bytes = v.trim().parse().context("fallback_max_bytes")?;
        } else if let Some(v) = line.strip_prefix("fallback_max_secs:") {
            fallback_max_secs = v.trim().parse().context("fallback_max_secs")?;
        } else if let Some(v) = line.strip_prefix("reality_skew_secs:") {
            reality_skew_secs = v.trim().parse().context("reality_skew_secs")?;
        } else if let Some(v) = line.strip_prefix("reality_early_timeout_ms:") {
            reality_early_timeout_ms =
                v.trim().parse().context("reality_early_timeout_ms")?;
        } else if let Some(v) = line.strip_prefix("reality_ch_timeout_ms:") {
            reality_ch_timeout_ms = v.trim().parse().context("reality_ch_timeout_ms")?;
        }
    }
    if listen.is_empty() {
        bail!("в конфиге нет `listen:`");
    }
    if !valid_obfs(&obfs) {
        bail!("некорректный obfs `{obfs}` (пример: @tls:sni=443,www.microsoft.com)");
    }
    if auth.is_empty() {
        bail!("в конфиге нет `auth:`");
    }
    Ok(ServerConf {
        listen,
        quic,
        obfs,
        auth,
        up_mbps: up,
        down_mbps: down,
        censor_blacklist: blacklist,
        TLS_SAN: san,
        version: VERSION,
        fastopen: true,
        udp,
        udp_allow_private,
        fallback,
        fallback_sni,
        fallback_allow,
        fallback_follow_sni,
        fallback_max_conns,
        fallback_idle_secs,
        fallback_max_bytes,
        fallback_max_secs,
        reality_skew_secs,
        reality_early_timeout_ms,
        reality_ch_timeout_ms,
        disable_udp: false,
    })
}

pub fn parse_client_conf(text: &str) -> Result<Vec<Profile>> {
    Profile::decode(text)
}

/// Заменить ключ у одной записи `auth: имя,ключ`, сохранив комментарии,
/// неизвестные поля и порядок строк. Нужен для `revoke`, чтобы не
/// пересобирать server.conf целиком.
pub fn replace_auth_key(text: &str, name: &str, new_key: &str) -> Result<String> {
    let mut out = String::with_capacity(text.len() + 8);
    let mut found = false;
    for line in text.lines() {
        let trimmed = line.trim_start();
        if let Some(rest) = trimmed.strip_prefix("auth:") {
            let (n, _) = rest
                .trim()
                .split_once(',')
                .with_context(|| format!("auth: ожидается имя,ключ в строке `{line}`"))?;
            if n.trim() == name {
                if found {
                    bail!("в server.conf несколько auth-записей с именем `{name}`");
                }
                let indent = &line[..line.len() - trimmed.len()];
                out.push_str(indent);
                out.push_str(&format!("auth: {},{}", n.trim(), new_key));
                out.push('\n');
                found = true;
                continue;
            }
        }
        out.push_str(line);
        out.push('\n');
    }
    if !found {
        bail!("в server.conf нет auth-записи `{name}`");
    }
    Ok(out)
}

/// Атомарно записать секретный файл с правами 0600.
pub fn write_secure(path: &Path, contents: &str) -> Result<()> {
    use std::time::{SystemTime, UNIX_EPOCH};
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    std::fs::create_dir_all(parent)?;
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let tmp = parent.join(format!(
        ".{}.tmp.{}.{}",
        path.file_name().and_then(|s| s.to_str()).unwrap_or("secret"),
        std::process::id(),
        stamp
    ));
    std::fs::write(&tmp, contents).with_context(|| format!("запись {}", tmp.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o600))?;
    }
    if let Err(e) = std::fs::rename(&tmp, path) {
        let _ = std::fs::remove_file(&tmp);
        return Err(e).with_context(|| format!("переименование в {}", path.display()));
    }
    Ok(())
}

pub struct NodeDb {
    pub path: PathBuf,
    pub profiles: Vec<Profile>,
}

impl NodeDb {
    pub fn load_or_create(path: &Path, default: &str) -> Result<Self> {
        if let Ok(text) = std::fs::read_to_string(path) {
            if !text.trim().is_empty() {
                let profiles = Profile::decode(&text).context("профиль клиента повреждён")?;
                return Ok(Self { path: path.to_path_buf(), profiles });
            }
        }
        let profiles = Profile::decode(default)?;
        Ok(Self { path: path.to_path_buf(), profiles })
    }

    pub fn save(&self) -> Result<()> {
        if let Some(dir) = self.path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        std::fs::write(&self.path, Profile::encode_list(&self.profiles))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&self.path, std::fs::Permissions::from_mode(0o600))?;
        }
        Ok(())
    }
}

/// Первое подключение: забираем пару профилей и раскладываем их
/// в реестр. Возвращает обновлённый список.
pub fn merge_export(list: &[Profile], db: &mut NodeDb) -> Result<usize> {
    let mut added = 0;
    for p in list {
        if !db.profiles.iter().any(|x| x.addr == p.addr && x.tag == p.tag) {
            db.profiles.push(p.clone());
            added += 1;
        }
    }
    db.save()?;
    Ok(added)
}

/// Разбор сырых CLI/строк в профили (файл/строка/экспорт).
pub fn parse_any(input: &str) -> Result<Vec<Profile>> {
    let trimmed = input.trim();
    let content = if !trimmed.contains(MAGIC) && Path::new(trimmed).exists() {
        std::fs::read_to_string(trimmed)?
    } else {
        trimmed.to_string()
    };
    let mut all = Vec::new();
    for line in content.lines() {
        let l = line.trim();
        if l.is_empty() || l.starts_with('#') {
            continue;
        }
        all.extend(Profile::decode(l)?);
    }
    if all.is_empty() {
        bail!("ни одного профиля не найдено");
    }
    Ok(all)
}

pub fn parse_any_export(input: &str) -> Result<Vec<Profile>> {
    let trimmed = input.trim();
    let content = if Path::new(trimmed).is_file() {
        std::fs::read_to_string(trimmed)?
    } else {
        trimmed.to_string()
    };
    Profile::decode(&content)
}

pub fn obfs_name(obfs: &str) -> &str {
    obfs.split_once(':').map(|(a, _)| a).unwrap_or(obfs)
}

pub fn obfs_has_quic(obfs: &str) -> bool {
    obfs.split(':').nth(1).map(|s| s == "quic").unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn replace_auth_preserves_other_fields() {
        let text = "# comment\nlisten: 127.0.0.1:443\nauth: main,aaaa\nauth: phone,bbbb\nblacklist: example.com\nsan: example.com\n";
        let out = replace_auth_key(text, "main", "cccc").unwrap();
        assert!(out.contains("# comment"));
        assert!(out.contains("auth: main,cccc"));
        assert!(out.contains("auth: phone,bbbb"));
        assert!(out.contains("blacklist: example.com"));
        assert!(out.contains("san: example.com"));
        assert!(replace_auth_key(text, "missing", "dddd").is_err());
    }

    #[test]
    fn write_secure_sets_0600() {
        let dir = std::env::temp_dir().join(format!(
            "lifeless-config-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let p = dir.join("secret.conf");
        write_secure(&p, "auth: main,aa\n").unwrap();
        assert_eq!(std::fs::read_to_string(&p).unwrap(), "auth: main,aa\n");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(&p).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode, 0o600);
        }
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn profile_roundtrip() {
        let p = Profile {
            tag: "узел-1".into(),
            addr: "203.0.113.10:443".parse().unwrap(),
            obfs: make_obfs(OBFS_TLS, &[]),
            auth: "ab".repeat(32),
            up_mbps: 100,
            down_mbps: 200,
            mode: NETMODE_BIT,
            transport: "quic".into(),
            cert_fp: Some("ab".repeat(32)),
            sni: Some("cdn.example.net".into()),
            group: Some("g1".into()),
            master_file: None,
        };
        let line = p.to_line();
        let q = Profile::parse_line(&line).unwrap();
        assert_eq!(p.addr, q.addr);
        assert_eq!(p.group, q.group);
        assert_eq!(p.transport, q.transport);
        assert_eq!(p.cert_fp, q.cert_fp);
        assert_eq!(p.sni, q.sni);
        let enc = Profile::encode_list(&[p.clone(), p.clone()]);
        let back = Profile::decode(&enc).unwrap();
        assert_eq!(back.len(), 2);
        assert_eq!(back[0].addr, p.addr);
    }

    #[test]
    fn server_conf_udp_flags() {
        let base = "listen: 127.0.0.1:4433\nobfs: @tls:sni=443,www.microsoft.com\nauth: main,aa\n";
        let off = parse_server_conf(base).unwrap();
        assert!(!off.udp);
        assert!(!off.udp_allow_private);

        let on = parse_server_conf(&format!("{base}udp: on\nudp_allow_private: true\n")).unwrap();
        assert!(on.udp);
        assert!(on.udp_allow_private);

        assert!(parse_server_conf(&format!("{base}udp: maybe\n")).is_err());
    }

    #[test]
    fn server_conf_fallback() {
        let base = "listen: 127.0.0.1:4433\nobfs: @tls:sni=443,www.microsoft.com\nauth: main,aa\n";
        let c = parse_server_conf(&format!(
            "{base}fallback: www.microsoft.com:443\nfallback_sni: www.microsoft.com\nfallback_allow: www.microsoft.com,*.example.com\nfallback_follow_sni: on\nfallback_max_conns: 10\n"
        ))
        .unwrap();
        assert_eq!(c.fallback.as_deref(), Some("www.microsoft.com:443"));
        assert_eq!(c.fallback_sni.as_deref(), Some("www.microsoft.com"));
        assert_eq!(c.fallback_allow.len(), 2);
        assert!(c.fallback_follow_sni);
        assert_eq!(c.fallback_max_conns, 10);
        assert_eq!(c.reality_skew_secs, 300);
    }

    #[test]
    fn obfs_sni_parse() {
        assert_eq!(obfs_sni("@tls:sni=443,www.microsoft.com").as_deref(), Some("www.microsoft.com"));
        assert_eq!(obfs_sni("@tls:sni=443,cover.example.com:sni=8443,x.example").as_deref(), Some("cover.example.com"));
        assert_eq!(obfs_sni("@binary"), None);
        assert_eq!(obfs_sni("@tls"), None);
    }

    #[test]
    fn obfs_validation() {
        assert!(valid_obfs(&make_obfs(OBFS_TLS, &[])));
        assert!(valid_obfs("@binary"));
        assert!(valid_obfs("@tls:quic:sni=443,cdn.example.com"));
        assert!(!valid_obfs("tls"));
        assert!(!valid_obfs("@nope"));
    }
}
