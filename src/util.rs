//! Мелкие утилиты: монкот, случайность, сокеты, таймеры.

use std::io::Write;
use std::net::SocketAddr;
use std::time::Duration;
use tokio::net::TcpStream;

static RNG: std::sync::OnceLock<BlakeRng> = std::sync::OnceLock::new();

/// Быстрый CSPRNG на BLAKE3, подмешанный системной энтропией.
struct BlakeRng {
    state: std::sync::Mutex<[u8; 32]>,
    counter: std::sync::atomic::AtomicU64,
}

impl BlakeRng {
    fn next_u64(&self) -> u64 {
        let mut st = self.state.lock().unwrap();
        let c = self.counter.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let mut hasher = blake3::Hasher::new();
        hasher.update(&*st);
        hasher.update(&c.to_le_bytes());
        let out = hasher.finalize();
        st.copy_from_slice(out.as_bytes());
        let mut b = [0u8; 8];
        b.copy_from_slice(&out.as_bytes()[..8]);
        u64::from_le_bytes(b)
    }
}

fn rng() -> &'static BlakeRng {
    RNG.get_or_init(|| {
        // Критично для эфемерных X25519-ключей и паддинга: состояние должно
        // быть непредсказуемым. Константный seed здесь недопустим.
        let mut seed = [0u8; 32];
        getrandom::getrandom(&mut seed).expect("нет доступа к /dev/urandom");
        BlakeRng {
            state: std::sync::Mutex::new(seed),
            counter: std::sync::atomic::AtomicU64::new(0),
        }
    })
}

pub fn rng_u32() -> u32 {
    rng().next_u64() as u32
}

pub fn rng_fill(buf: &mut [u8]) {
    for c in buf.chunks_mut(8) {
        let v = rng().next_u64().to_le_bytes();
        c.copy_from_slice(&v[..c.len()]);
    }
}

pub fn rng_f64() -> f64 {
    (rng().next_u64() >> 11) as f64 / (1u64 << 53) as f64
}

/// Джиттер в пределах ±pct.
pub fn jitter(d: Duration, pct: f64) -> Duration {
    let scale = 1.0 + (rng_f64() * 2.0 - 1.0) * pct;
    d.mul_f64(scale.clamp(0.2, 3.0))
}

/// Шейпер скорости на основе расписания отправки.
///
/// Хранит момент, к которому «разрешено» отправить следующий байт. Такой
/// подход компенсирует дребезг таймера tokio: если сон оказался длиннее
/// расчётного, следующий вызов подождёт меньше, и средняя скорость не
/// «уплывает» на десятки процентов при мелких кадрах.
///
/// bps — биты в секунду, как в `upmbps`/`downmbps`.
pub struct Shaper {
    bps: u64,
    next: std::time::Instant,
}

impl Shaper {
    pub fn new(bps: u64) -> Option<Self> {
        if bps == 0 {
            return None;
        }
        Some(Self {
            bps,
            next: std::time::Instant::now(),
        })
    }

    /// Сколько наносекунд ждать, чтобы пропустить n байт.
    pub fn wait_nanos(&mut self, n: usize) -> u64 {
        let now = std::time::Instant::now();
        // Долг за простой ограничиваем: длинная пауза не должна разрешать
        // огромный всплеск, но и перерасход таймера на прошлом куске надо
        // компенсировать, иначе мелкие кадры систематически замедляют поток.
        const MAX_CATCHUP: Duration = Duration::from_millis(100);
        if now.saturating_duration_since(self.next) > MAX_CATCHUP {
            self.next = now - MAX_CATCHUP;
        }
        let need_ns = (n as u128 * 8_000_000_000u128 / self.bps as u128) as u64;
        self.next += Duration::from_nanos(need_ns);
        self.next.saturating_duration_since(now).as_nanos() as u64
    }
}

pub async fn sleep_nanos(n: u64) {
    if n > 0 {
        tokio::time::sleep(Duration::from_nanos(n)).await;
    }
}

/// Пара шейперов up/down, общая для всех потоков одного клиента.
///
/// Сон выполняется вне блокировки, поэтому медленный поток не мешает
/// остальным: они лишь ждут своей очереди по общему расписанию.
pub struct ShaperPair {
    up: tokio::sync::Mutex<Option<Shaper>>,
    down: tokio::sync::Mutex<Option<Shaper>>,
}

impl ShaperPair {
    pub fn new(up_bps: u64, down_bps: u64) -> std::sync::Arc<Self> {
        std::sync::Arc::new(Self {
            up: tokio::sync::Mutex::new(Shaper::new(up_bps)),
            down: tokio::sync::Mutex::new(Shaper::new(down_bps)),
        })
    }

    pub async fn shape_up(&self, n: usize) {
        let wait = {
            let mut guard = self.up.lock().await;
            guard
                .as_mut()
                .map(|s| s.wait_nanos(n))
                .unwrap_or(0)
        };
        sleep_nanos(wait).await;
    }

    pub async fn shape_down(&self, n: usize) {
        let wait = {
            let mut guard = self.down.lock().await;
            guard
                .as_mut()
                .map(|s| s.wait_nanos(n))
                .unwrap_or(0)
        };
        sleep_nanos(wait).await;
    }
}

/// Копия TcpStream без fd'ов (dup) — чтобы два таска читали/писали независимо
/// без мьютексов и не мешая друг другу закрывать соединение.
///
/// На Windows `std::os::fd` нет: функция там не используется, поэтому
/// возвращаем Unsupported, не ломая сборку под x86_64-pc-windows-gnu.
#[cfg(unix)]
pub fn try_clone_stream(s: &TcpStream) -> std::io::Result<TcpStream> {
    use std::os::fd::AsRawFd;
    let fd = s.as_raw_fd();
    let dup = unsafe { libc::dup(fd) };
    if dup < 0 {
        return Err(std::io::Error::last_os_error());
    }
    let std_stream = unsafe { <std::net::TcpStream as std::os::fd::FromRawFd>::from_raw_fd(dup) };
    std_stream.set_nonblocking(true)?;
    TcpStream::from_std(std_stream)
}

#[cfg(not(unix))]
pub fn try_clone_stream(_s: &TcpStream) -> std::io::Result<TcpStream> {
    Err(std::io::Error::new(
        std::io::ErrorKind::Unsupported,
        "try_clone_stream не реализован на этой платформе",
    ))
}

pub fn set_nodelay(s: &TcpStream) {
    let _ = s.set_nodelay(true);
}

/// UDP-сокет, «прижатый» к адресу сервера (для NAT: не рвётся при смене сети).
pub fn bind_connected(dst: SocketAddr) -> std::io::Result<std::net::UdpSocket> {
    let domain = if dst.is_ipv4() {
        socket2::Domain::IPV4
    } else {
        socket2::Domain::IPV6
    };
    let sock = socket2::Socket::new(domain, socket2::Type::DGRAM, Some(socket2::Protocol::UDP))?;
    sock.set_nonblocking(true)?;
    let _ = sock.set_recv_buffer_size(1 << 20);
    let _ = sock.set_send_buffer_size(1 << 20);
    sock.connect(&dst.into())?;
    Ok(sock.into())
}

/// Отправить строку в stdout без паники.
pub fn outln(s: impl AsRef<str>) {
    let mut o = std::io::stdout();
    let _ = writeln!(o, "{}", s.as_ref());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shaper_limits() {
        let mut s = Shaper::new(80_000_000).unwrap(); // 80 Мбит/с = 10 МБ/с
        // Шейпер возвращает задержку до общего дедлайна, поэтому при
        // последовательных вызовах без сна она растёт на время каждого куска.
        let mut last = 0u64;
        for _ in 0..1000 {
            last = s.wait_nanos(64 * 1024);
        }
        // 1000 * 64КБ = 62.5 МБ => ~6.55 сек
        assert!(last > 5_000_000_000 && last < 8_000_000_000, "{last}");
    }
}

pub fn now_nanos() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(0)
}

/// Форматирование скорости.
pub fn human_rate(bytes: u64, secs: f64) -> String {
    let bps = bytes as f64 / secs.max(0.001);
    format!("{:.1} Мбит/с", bps * 8.0 / 1_000_000.0)
}

/// Парсинг "100" / "100mbps" / "1.5gbit" в биты/с.
pub fn parse_bps(s: &str) -> u64 {
    let t = s.trim().to_ascii_lowercase();
    let num: String = t.chars().take_while(|c| c.is_ascii_digit() || *c == '.').collect();
    let v: f64 = num.parse().unwrap_or(0.0);
    let mul = if t.ends_with("gbps") || t.ends_with("gbit") {
        1e9
    } else if t.ends_with("kbps") || t.ends_with("kbit") {
        1e3
    } else {
        1e6 // по умолчанию мегабиты
    };
    (v * mul) as u64
}
