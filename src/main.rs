//! Lifeless Protocol v2
//!
//! Шифрование: X25519 + XChaCha20-Poly1305 (AEAD), BLAKE3-KDF.
//! Скрытность: TLS-1.3-мимикрия (GREASE, ClientHello, malformed, пиннинг),
//! паддинг, дробление записей, маскировка ошибок.
//! Простота: `gen` -> `serve` -> `connect`.

mod client;
mod config;
mod crypto;
mod fallback;
mod gen;
mod obfs;
mod protocol;
mod quic;
mod server;
mod transport;
mod udp;
mod util;

use anyhow::{bail, Context, Result};
use clap::{Parser, Subcommand};
use std::net::SocketAddr;
use std::path::PathBuf;

#[derive(Parser)]
#[command(name = "lifeless", version, about = "Lifeless Protocol v2 — шифрованный и скрытный туннель")]
struct Cli {
    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    /// Всё за одну команду: ключи, конфиг сервера, конфиг клиента
    Gen {
        /// Домен или IP вашего сервера
        #[arg(long)]
        domain: String,
        /// Порт (по умолчанию 443)
        #[arg(long, default_value_t = 443)]
        port: u16,
        /// Куда писать файлы
        #[arg(long, default_value = "lifeless-conf")]
        dir: PathBuf,
        /// Слушать на этих адресах (через запятую), по умолчанию 0.0.0.0
        #[arg(long, default_value = "")]
        listen: String,
        /// Слушать ещё и по IPv6
        #[arg(long)]
        ipv6: bool,
        /// Ограничение скорости клиента, Мбит/с (0 — без лимита)
        #[arg(long, default_value_t = 0)]
        up_mbps: u32,
        #[arg(long, default_value_t = 0)]
        down_mbps: u32,
        /// Режим маскировки: tls (по умолчанию), binary, gen
        #[arg(long, default_value = "tls")]
        obfs: String,
        /// Домены/адреса, заблокированные в вашей стране (для автопереноса)
        #[arg(long, value_delimiter = ',')]
        blacklist: Vec<String>,
        /// Включить QUIC-транспорт (UDP) и сгенерировать сертификат
        #[arg(long)]
        quic: bool,
        /// Reality-like fallback: cover host:port для TCP/@tls
        #[arg(long)]
        fallback: Option<String>,
        /// SNI cover-сайта (по умолчанию из obfs)
        #[arg(long)]
        fallback_sni: Option<String>,
    },
    /// Запустить сервер (на VPS)
    Serve {
        #[arg(short, long, default_value = "server.conf")]
        config: PathBuf,
    },
    /// Подключиться и поднять локальный SOCKS5 (на клиенте)
    Connect {
        /// Профиль: файл client.conf, base64-строка или open-строка
        #[arg(short, long)]
        config: Option<String>,
        /// SOCKS5 порт
        #[arg(long, default_value = "127.0.0.1:1080")]
        socks: SocketAddr,
        /// Локальный API со статусом
        #[arg(long, default_value = "127.0.0.1:9999")]
        api: SocketAddr,
        /// Полный VPN-режим (весь трафик приложений через туннель)
        #[arg(long)]
        vpn: bool,
        /// Ограничение скорости клиента, Мбит/с
        #[arg(long, default_value_t = 0)]
        up_mbps: u32,
        #[arg(long, default_value_t = 0)]
        down_mbps: u32,
    },
    /// Проверить конфиг, узнать реальную задержку и скорость до сервера
    Check {
        #[arg(short, long)]
        config: Option<String>,
    },
    /// Перевыпустить клиентский ключ (старый перестаёт работать)
    Revoke {
        #[arg(long, default_value = "lifeless-conf")]
        dir: PathBuf,
        /// Имя auth-записи; сейчас сервер принимает только первую
        #[arg(long)]
        name: Option<String>,
        /// Путь к client.conf (по умолчанию <dir>/client.conf)
        #[arg(long)]
        client_conf: Option<PathBuf>,
        /// Не обновлять client.conf, только сервер и мастер
        #[arg(long)]
        no_client: bool,
    },
    /// Показать статус работающего клиента
    Status {
        #[arg(long, default_value = "127.0.0.1:9999")]
        api: SocketAddr,
    },
    /// Посчитать BLAKE3-отпечаток QUIC-сертификата для `certfp`
    Certfp {
        #[arg(long, default_value = "quic-cert.pem")]
        cert: PathBuf,
        /// Заодно обновить certfp во всех профилях этого client.conf
        #[arg(long)]
        update: Option<PathBuf>,
    },
}

fn init_logging(quiet: bool) {
    let filter = if quiet {
        "warn".to_string()
    } else {
        std::env::var("RUST_LOG").unwrap_or_else(|_| "info".to_string())
    };
    let _ = tracing_subscriber::fmt()
        .with_env_filter(tracing_subscriber::EnvFilter::new(filter))
        .with_target(false)
        .try_init();
}

#[tokio::main(flavor = "multi_thread")]
async fn main() -> Result<()> {
    let cmd = Cli::parse().cmd;
    match cmd {
        Cmd::Gen {
            domain,
            port,
            dir,
            listen,
            ipv6,
            up_mbps,
            down_mbps,
            obfs,
            blacklist,
            quic,
            fallback,
            fallback_sni,
        } => {
            init_logging(false);
            let o = gen::GenOpts {
                dir,
                domain,
                listen,
                port,
                ipv6,
                up_mbps,
                down_mbps,
                blacklist,
                obfs,
                quic,
                fallback,
                fallback_sni,
            };
            gen::run(&o)
        }
        Cmd::Serve { config } => {
            init_logging(false);
            let text = std::fs::read_to_string(&config)
                .with_context(|| format!("не могу прочитать {}", config.display()))?;
            let conf = config::parse_server_conf(&text)?;
            // мастер-секрет ищется рядом с конфигом: *.master или master.key
            let mf = find_master(config.parent().unwrap_or_else(|| std::path::Path::new(".")))?;
            let master = crypto::Master::from_file(&std::fs::read_to_string(&mf)?)
                .with_context(|| format!("мастер-секрет: {}", mf.display()))?;
            let mut settings = server::ServerSettings::from_conf(&conf, master)?;
            settings.config_path = Some(config.clone());
            if settings.quic.is_some() {
                let dir = config.parent().unwrap_or_else(|| std::path::Path::new("."));
                settings.quic_cert = Some(dir.join("quic-cert.pem"));
                settings.quic_key = Some(dir.join("quic-key.pem"));
            }
            server::run(settings).await
        }
        Cmd::Connect { config, socks, api, vpn, up_mbps, down_mbps } => {
            init_logging(false);
            let input = match config {
                Some(c) => c,
                None => {
                    for cand in ["client.conf", "client.master", "lifeless-conf/client.conf"] {
                        if std::path::Path::new(cand).exists() {
                            eprintln!("ℹ️  использую {}", cand);
                            return connect_from(cand, socks, api, vpn, up_mbps, down_mbps).await;
                        }
                    }
                    bail!("укажите профиль: lifeless connect -c client.conf");
                }
            };
            connect_from(&input, socks, api, vpn, up_mbps, down_mbps).await
        }
        Cmd::Check { config } => {
            init_logging(false);
            let input = config.context("укажите профиль: lifeless check -c client.conf")?;
            check(&input).await
        }
        Cmd::Revoke { dir, name, client_conf, no_client } => {
            init_logging(false);
            revoke(&dir, name, client_conf, no_client)
        }
        Cmd::Status { api } => status(api).await,
        Cmd::Certfp { cert, update } => certfp(&cert, update),
    }
}

fn certfp(cert: &std::path::Path, update: Option<PathBuf>) -> Result<()> {
    use rustls::pki_types::pem::PemObject as _;
    let mut certs = rustls::pki_types::CertificateDer::pem_file_iter(cert)
        .with_context(|| format!("сертификат: {}", cert.display()))?;
    let der = certs
        .next()
        .with_context(|| format!("в {} нет сертификата", cert.display()))??;
    let fp = blake3::hash(der.as_ref()).to_hex().to_string();
    println!("certfp: {fp}");
    if let Some(path) = update {
        let raw = std::fs::read_to_string(&path)
            .with_context(|| format!("не могу прочитать {}", path.display()))?;
        let mut profiles = config::parse_any_export(&raw)?;
        for p in &mut profiles {
            p.cert_fp = Some(fp.clone());
        }
        config::write_secure(&path, &config::Profile::encode_list(&profiles))?;
        println!("✅ certfp обновлён в {} профилях {}", profiles.len(), path.display());
    }
    Ok(())
}

fn find_master(dir: &std::path::Path) -> Result<PathBuf> {
    for name in ["client.master", "master.key", "server.master"] {
        let p = dir.join(name);
        if p.exists() {
            return Ok(p);
        }
    }
    bail!("рядом с конфигом нет мастер-файла (*.master)")
}

async fn connect_from(
    input: &str,
    socks: SocketAddr,
    api: SocketAddr,
    vpn: bool,
    up_mbps: u32,
    down_mbps: u32,
) -> Result<()> {
    let profiles = load_profiles(input)?;
    let first = profiles.first();
    let up = if up_mbps > 0 {
        up_mbps
    } else {
        first.map(|p| p.up_mbps).unwrap_or(0)
    };
    let down = if down_mbps > 0 {
        down_mbps
    } else {
        first.map(|p| p.down_mbps).unwrap_or(0)
    };
    let cfg = client::ClientCfg {
        socks,
        api,
        profiles,
        vpn,
        up_bps: util::parse_bps(&up.to_string()),
        down_bps: util::parse_bps(&down.to_string()),
    };
    client::run(cfg).await
}

fn load_profiles(input: &str) -> Result<Vec<config::Profile>> {
    let p = std::path::Path::new(input);
    if p.exists() {
        let text = std::fs::read_to_string(p)?;
        // re-выпуск: если файл — это мастер-секрет, довыпускаем профиль из соседнего client.conf
        return config::parse_any_export(&text);
    }
    config::parse_any_export(input)
}

async fn check(input: &str) -> Result<()> {
    let profiles = load_profiles(input)?;
    let mut failed = 0usize;
    for p in &profiles {
        println!("🔎 проверяю {} ({})", p.addr, p.tag);
        if p.transport == "quic" {
            let t0 = std::time::Instant::now();
            match quic::check(p).await {
                Ok(()) => {
                    let ms = t0.elapsed().as_millis();
                    println!("   ✅ QUIC + подтверждение ключа OK за {ms} мс");
                }
                Err(e) => {
                    failed += 1;
                    println!("   ❌ QUIC: {e}");
                }
            }
            continue;
        }
        let key = p.client_auth_key()?;
        let sni = config::obfs_sni(&p.obfs)
            .unwrap_or_else(|| "www.microsoft.com".to_string());
        let cred = transport::ClientCredentials::new(key, obfs::Layer::from_obfs(&p.obfs), sni);
        let t0 = std::time::Instant::now();
        match transport::client_channel(p.addr, &cred, &transport::ResumeInfo::default()).await {
            Ok(_ch) => {
                let ms = t0.elapsed().as_millis();
                println!("   ✅ рукопожатие и подтверждение ключа OK за {ms} мс");
            }
            Err(e) => {
                failed += 1;
                println!("   ❌ {e}");
            }
        }
    }
    if failed > 0 {
        bail!("проверка не пройдена: ошибок {failed} из {}", profiles.len());
    }
    Ok(())
}

fn revoke(
    dir: &std::path::Path,
    name: Option<String>,
    client_conf: Option<PathBuf>,
    no_client: bool,
) -> Result<()> {
    let mf = find_master(dir)?;
    let server_path = dir.join("server.conf");
    if !server_path.exists() {
        bail!("нет server.conf в {}", dir.display());
    }
    let client_path = client_conf.unwrap_or_else(|| dir.join("client.conf"));

    let mut master = crypto::Master::from_file(&std::fs::read_to_string(&mf)?)?;
    let old_key = master.client_key().to_hex();
    let server_text = std::fs::read_to_string(&server_path)?;
    let conf = config::parse_server_conf(&server_text)?;

    let target_name = match name {
        Some(n) => n,
        None => conf
            .auth
            .first()
            .context("в server.conf нет auth-записей")?
            .0
            .clone(),
    };
    if !conf.auth.iter().any(|(n, _)| n == &target_name) {
        bail!("в server.conf нет auth-записи `{target_name}`");
    }

    master.rotate()?;
    let new_key = master.client_key().to_hex();
    let new_server = config::replace_auth_key(&server_text, &target_name, &new_key)?;
    let new_master = master.to_file();

    // Сначала готовим client.conf и проверяем, что в нём есть старый ключ.
    // Ничего не пишем, пока все данные не согласованы.
    let new_client = if no_client || !client_path.exists() {
        None
    } else {
        let raw = std::fs::read_to_string(&client_path)?;
        let mut profiles = config::parse_any_export(&raw)?;
        let mut changed = 0usize;
        for p in &mut profiles {
            if p.auth == old_key {
                p.auth = new_key.clone();
                changed += 1;
            }
        }
        if changed == 0 {
            bail!(
                "в {} нет профилей со старым auth; используйте --no-client, \
                 если ротируете только сервер",
                client_path.display()
            );
        }
        Some(config::Profile::encode_list(&profiles))
    };

    // Бэкапы на время записи. После успеха удаляем: старый секрет больше не нужен.
    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let targets: Vec<(&std::path::Path, Option<&str>)> = vec![
        (&mf, Some(new_master.as_str())),
        (&client_path, new_client.as_deref()),
        (&server_path, Some(new_server.as_str())),
    ];
    let mut backups = Vec::new();
    for (path, _) in &targets {
        if path.exists() {
            let backup = PathBuf::from(format!("{}.bak.revoke.{stamp}", path.display()));
            std::fs::copy(path, &backup)
                .with_context(|| format!("бэкап {}", path.display()))?;
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                let _ = std::fs::set_permissions(&backup, std::fs::Permissions::from_mode(0o600));
            }
            backups.push(((*path).to_path_buf(), backup));
        }
    }

    let write_result: Result<()> = (|| {
        config::write_secure(&mf, &new_master)?;
        if let Some(text) = &new_client {
            config::write_secure(&client_path, text)?;
        }
        config::write_secure(&server_path, &new_server)?;
        Ok(())
    })();

    if let Err(e) = write_result {
        for (path, backup) in &backups {
            let _ = std::fs::copy(backup, path);
        }
        for (_, backup) in &backups {
            let _ = std::fs::remove_file(backup);
        }
        return Err(e);
    }
    for (_, backup) in &backups {
        let _ = std::fs::remove_file(backup);
    }

    println!("✅ Мастер ротирован, обновлён {}", server_path.display());
    if new_client.is_some() {
        println!("✅ Новый профиль: {}", client_path.display());
    } else if !no_client {
        println!("⚠️ {} не найден; новый профиль нужно выпустить из master", client_path.display());
    }
    println!(
        "   Отправьте `serve` SIGHUP (или перезапустите его), чтобы применить новые ключи."
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config::{Profile, NETMODE_BIT};

    #[test]
    fn revoke_rotates_master_server_and_client() {
        let dir = std::env::temp_dir().join(format!(
            "lifeless-revoke-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();

        let master = crypto::Master::generate().unwrap();
        let old_key = master.client_key().to_hex();
        std::fs::write(dir.join("client.master"), master.to_file()).unwrap();

        let server_text = format!(
            "# keep this comment\nlisten: 127.0.0.1:4433\nobfs: @tls:sni=443,www.microsoft.com\n\
             auth: main,{old_key}\nblacklist: example.com\nsan: example.com\n"
        );
        std::fs::write(dir.join("server.conf"), &server_text).unwrap();

        let profile = Profile {
            tag: "test".into(),
            addr: "127.0.0.1:4433".parse().unwrap(),
            obfs: "@tls:sni=443,www.microsoft.com".into(),
            auth: old_key.clone(),
            up_mbps: 0,
            down_mbps: 0,
            mode: NETMODE_BIT,
            transport: "tcp".into(),
            cert_fp: None,
            sni: None,
            group: None,
            master_file: None,
        };
        std::fs::write(
            dir.join("client.conf"),
            Profile::encode_list(&[profile]),
        )
        .unwrap();

        revoke(&dir, None, None, false).unwrap();

        let raw_server = std::fs::read_to_string(dir.join("server.conf")).unwrap();
        assert!(raw_server.contains("# keep this comment"));
        assert!(raw_server.contains("blacklist: example.com"));
        assert!(raw_server.contains("san: example.com"));

        let conf = config::parse_server_conf(&raw_server).unwrap();
        let new_key = conf.auth[0].1.clone();
        assert_ne!(new_key, old_key);

        let new_master =
            crypto::Master::from_file(&std::fs::read_to_string(dir.join("client.master")).unwrap())
                .unwrap();
        assert_eq!(new_master.client_key().to_hex(), new_key);

        let profiles =
            config::parse_any_export(&std::fs::read_to_string(dir.join("client.conf")).unwrap())
                .unwrap();
        assert_eq!(profiles.len(), 1);
        assert_eq!(profiles[0].auth, new_key);

        let _ = std::fs::remove_dir_all(&dir);
    }
}

async fn status(api: SocketAddr) -> Result<()> {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let mut s = tokio::net::TcpStream::connect(api)
        .await
        .with_context(|| format!("клиент не запущен? ({} недоступен)", api))?;
    s.write_all(b"GET / HTTP/1.1\r\nHost: localhost\r\n\r\n").await?;
    let mut buf = String::new();
    s.read_to_string(&mut buf).await?;
    if let Some(i) = buf.find("\r\n\r\n") {
        println!("{}", buf[i + 4..].trim());
    } else {
        println!("{buf}");
    }
    Ok(())
}
