//! `lifeless gen` — мастер генерация: создаёт всё за одну команду.
//!
//! Результат в папке:
//! ```text
//!   server.conf    — конфиг сервера (секрет! держать только на VPS)
//!   server.key     — транспортный ключ сервера
//!   client.conf    — то, что отдаём клиенту (одна команда/строка, без секретов сервера)
//!   client.master  — мастер-секрет клиента (нужен только owner'у, для перевыпуска)
//!   nodes.db       — изначальный реестр клиента
//! ```

use anyhow::{Context, Result};
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::path::{Path, PathBuf};

use crate::config::{self, Profile, ServerConf, NETMODE_BIT};
use crate::crypto::Master;

pub struct GenOpts {
    pub dir: PathBuf,
    pub domain: String,
    pub listen: String,
    pub port: u16,
    pub ipv6: bool,
    pub up_mbps: u32,
    pub down_mbps: u32,
    pub blacklist: Vec<String>,
    pub obfs: String,
    /// Сгенерировать QUIC-сертификат и включить QUIC-профиль.
    pub quic: bool,
    /// Reality-like fallback: cover `host:port`.
    pub fallback: Option<String>,
    pub fallback_sni: Option<String>,
}

pub fn run(o: &GenOpts) -> Result<()> {
    let dir = &o.dir;
    std::fs::create_dir_all(dir)?;
    let master = Master::generate()?;

    // 1. Ядро сети: домен или IP
    let addr = resolve(&o.domain, o.port)?;
    let mut listen = Vec::new();
    for l in o.listen.split(',') {
        let l = l.trim();
        if l.is_empty() {
            continue;
        }
        if let Ok(a) = l.parse::<SocketAddr>() {
            listen.push(a);
        } else {
            listen.push(format!("{l}:{}", o.port).parse()?);
        }
    }
    if listen.is_empty() {
        listen.push(SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), o.port));
    }
    if o.ipv6 {
        listen.push(SocketAddr::new(IpAddr::V6(std::net::Ipv6Addr::UNSPECIFIED), o.port));
    }

    // 2. Параметры клиента
    let obfs = config::make_obfs(&o.obfs, &[]);
    let ck = master.client_key();
    let auth = ck.to_hex();
    let client_key_file = dir.join("client.master");
    std::fs::write(&client_key_file, master.to_file())?;

    // 2a. QUIC: самоподписанный сертификат + отпечаток в профиле клиента.
    let (cert_fp, quic_addr) = if o.quic {
        // Не пишем в сертификат название проекта: активный зонд не должен
        // получать стабильный маркер. CN случайный, клиент всё равно пиннит
        // сертификат по BLAKE3-отпечатку.
        let cn = format!("node-{:08x}.local", crate::util::rng_u32());
        let mut params = rcgen::CertificateParams::new(vec![cn.clone()])?;
        params
            .distinguished_name
            .push(rcgen::DnType::CommonName, cn);
        let signing_key = rcgen::KeyPair::generate()?;
        let cert = params.self_signed(&signing_key)?;
        std::fs::write(dir.join("quic-cert.pem"), cert.pem())?;
        std::fs::write(dir.join("quic-key.pem"), signing_key.serialize_pem())?;
        let fp = blake3::hash(cert.der().as_ref()).to_hex().to_string();
        (
            Some(fp),
            Some(SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), o.port)),
        )
    } else {
        (None, None)
    };
    // SNI отправляем только если оператор дал настоящее имя; для IP SNI
    // бессмысленен и является лишним маркером.
    let sni = if o.quic && o.domain.parse::<IpAddr>().is_err() {
        Some(o.domain.clone())
    } else {
        None
    };

    let tag = "lifeless-node-fast".to_string();
    let profile = Profile {
        tag: tag.clone(),
        addr,
        obfs: obfs.clone(),
        auth: auth.clone(),
        up_mbps: o.up_mbps,
        down_mbps: o.down_mbps,
        mode: NETMODE_BIT,
        transport: if o.quic { "quic".into() } else { "tcp".into() },
        cert_fp: cert_fp.clone(),
        sni: sni.clone(),
        group: None,
        master_file: None,
    };

    // Второй профиль («медленный») — часто, если у сервера два адреса.
    // Здесь один адрес — дублируем профиль с tag для роутинга.
    let fallback_sni = o
        .fallback_sni
        .clone()
        .or_else(|| config::obfs_sni(&obfs));
    let fallback = o.fallback.clone();
    let fallback_allow = if fallback.is_some() {
        fallback_sni.iter().cloned().collect()
    } else {
        Vec::new()
    };
    let conf = ServerConf {
        listen: listen.clone(),
        quic: quic_addr,
        obfs: obfs.clone(),
        auth: vec![("main".to_string(), auth.clone())],
        up_mbps: o.up_mbps,
        down_mbps: o.down_mbps,
        censor_blacklist: o.blacklist.clone(),
        TLS_SAN: vec![o.domain.clone()],
        version: config::VERSION,
        fastopen: true,
        udp: o.quic,
        udp_allow_private: false,
        fallback,
        fallback_sni,
        fallback_allow,
        fallback_follow_sni: false,
        fallback_max_conns: 256,
        fallback_idle_secs: 45,
        fallback_max_bytes: 8 * 1024 * 1024,
        fallback_max_secs: 120,
        reality_skew_secs: 300,
        reality_early_timeout_ms: 500,
        reality_ch_timeout_ms: 2000,
        disable_udp: false,
    };
    write_server_conf(&dir.join("server.conf"), &conf, &master)?;
    std::fs::write(dir.join("server.key"), master.server_key().iter().map(|b| format!("{b:02x}")).collect::<String>() + "\n")?;

    // client.conf — самое важное: клиент не должен получить server.key
    let export = {
        let mut variants = vec![profile.clone()];
        // если задан второй SNI-порт, добавляем ещё один «медленный» профиль для роутинга
        let mut p2 = profile.clone();
        p2.tag = "lifeless-node-standby".into();
        variants.push(p2);
        Profile::encode_list(&variants)
    };
    std::fs::write(dir.join("client.conf"), &export)?;
    let db = crate::config::NodeDb {
        path: dir.join("nodes.db"),
        profiles: vec![profile.clone()],
    };
    db.save()?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        for f in ["server.conf", "server.key", "client.conf", "client.master", "nodes.db"] {
            let _ = std::fs::set_permissions(dir.join(f), std::fs::Permissions::from_mode(0o600));
        }
        if o.quic {
            for f in ["quic-cert.pem", "quic-key.pem"] {
                let _ = std::fs::set_permissions(dir.join(f), std::fs::Permissions::from_mode(0o600));
            }
        }
    }

    println!();
    println!("✅ Готово! Узел: {addr}");
    if o.quic {
        println!("   QUIC (UDP): {} (сертификат quic-cert.pem)", quic_addr.unwrap());
    }
    if let Some(f) = &o.fallback {
        println!("   Reality fallback (TCP): {f}");
    }
    println!();
    println!("📤 На сервер (VPS):");
    println!("   lifeless serve -c {}", dir.join("server.conf").display());
    println!("   (нужен root для порта :443)");
    println!();
    println!("📱 На клиент: передайте файл {}", dir.join("client.conf").display());
    println!("   lifeless connect -c client.conf      # всё как SOCKS5 на 127.0.0.1:1080");
    println!();
    println!("🔐 Секреты: {}", dir.join("client.master").display());
    println!("   Держите ТОЛЬКО у себя. Он умеет выпускать клиентские ключи заново.");
    println!();
    Ok(())
}

fn resolve(domain: &str, port: u16) -> Result<SocketAddr> {
    if let Ok(a) = format!("{domain}:{port}").parse::<SocketAddr>() {
        return Ok(a);
    }
    use std::net::ToSocketAddrs;
    let a = (domain, port)
        .to_socket_addrs()
        .with_context(|| format!("не удалось резолвить {domain}"))?
        .next()
        .context("DNS вернул пустой ответ")?;
    Ok(a)
}

pub(crate) fn write_server_conf(path: &Path, c: &ServerConf, m: &Master) -> Result<()> {
    let mut s = String::new();
    for l in &c.listen {
        s.push_str(&format!("listen: {l}\n"));
    }
    if let Some(q) = c.quic {
        s.push_str(&format!("quic: {q}\n"));
    }
    s.push_str(&format!("obfs: {}\n", c.obfs));
    for (name, key) in &c.auth {
        s.push_str(&format!("auth: {name},{key}\n"));
    }
    s.push_str(&format!("upmbps: {}\n", c.up_mbps));
    s.push_str(&format!("downmbps: {}\n", c.down_mbps));
    if c.udp {
        s.push_str("udp: on\n");
    }
    if c.udp_allow_private {
        s.push_str("udp_allow_private: on\n");
    }
    if let Some(f) = &c.fallback {
        s.push_str(&format!("fallback: {f}\n"));
    }
    if let Some(sni) = &c.fallback_sni {
        s.push_str(&format!("fallback_sni: {sni}\n"));
    }
    if !c.fallback_allow.is_empty() {
        s.push_str(&format!("fallback_allow: {}\n", c.fallback_allow.join(",")));
    }
    if c.fallback_follow_sni {
        s.push_str("fallback_follow_sni: on\n");
    }
    if c.fallback_max_conns != 256 {
        s.push_str(&format!("fallback_max_conns: {}\n", c.fallback_max_conns));
    }
    if c.fallback_idle_secs != 45 {
        s.push_str(&format!("fallback_idle_secs: {}\n", c.fallback_idle_secs));
    }
    if c.fallback_max_bytes != 8 * 1024 * 1024 {
        s.push_str(&format!("fallback_max_bytes: {}\n", c.fallback_max_bytes));
    }
    if c.fallback_max_secs != 120 {
        s.push_str(&format!("fallback_max_secs: {}\n", c.fallback_max_secs));
    }
    if c.reality_skew_secs != 300 {
        s.push_str(&format!("reality_skew_secs: {}\n", c.reality_skew_secs));
    }
    if c.reality_early_timeout_ms != 500 {
        s.push_str(&format!(
            "reality_early_timeout_ms: {}\n",
            c.reality_early_timeout_ms
        ));
    }
    if c.reality_ch_timeout_ms != 2000 {
        s.push_str(&format!(
            "reality_ch_timeout_ms: {}\n",
            c.reality_ch_timeout_ms
        ));
    }
    if !c.censor_blacklist.is_empty() {
        s.push_str(&format!("blacklist: {}\n", c.censor_blacklist.join(",")));
    }
    if !c.TLS_SAN.is_empty() {
        s.push_str(&format!("san: {}\n", c.TLS_SAN.join(",")));
    }
    std::fs::write(path, s)?;
    let _ = m;
    Ok(())
}
