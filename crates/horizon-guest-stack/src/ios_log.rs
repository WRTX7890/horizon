//! iOS: an early log file in the app's Documents folder. The console has no
//! Xcode attached, stderr is `/dev/null`, so panics and startup messages vanish
//! without it. The launch UI shows this file through Files (UIFileSharingEnabled).
//!
//! Written through a plain `File` behind a `Mutex`: startup's own log. Nothing
//! here can panic (every failure is ignored), because this code is itself how
//! startup failures become visible.

use std::fs::OpenOptions;
use std::io::Write;
use std::sync::Mutex;
use std::sync::OnceLock;

static LOG: OnceLock<Mutex<Option<std::fs::File>>> = OnceLock::new();

/// The log file's path: `<Documents>/horizon-ios.log` of this app's container.
#[cfg(target_os = "ios")]
fn documents_dir() -> Option<std::path::PathBuf> {
    // The container path is `$HOME/Documents` for an app-store style sandbox:
    // HOME points at the container. Read it through the environment, which the
    // container sets, rather than Cocoa APIs (this crate has no objc2 link).
    let home = std::env::var_os("HOME")?;
    let mut path = std::path::PathBuf::from(home);
    path.push("Documents");
    std::fs::create_dir_all(&path).ok()?;
    Some(path)
}

/// Opens the log once; later calls append. A directory change between calls
/// (none in practice) only reuses the already open file.
#[cfg(target_os = "ios")]
fn log_file() -> Option<&'static Mutex<Option<std::fs::File>>> {
    LOG.get_or_init(|| {
        let file = documents_dir().and_then(|dir| {
            OpenOptions::new()
                .create(true)
                .append(true)
                .truncate(false)
                .open(dir.join("horizon-ios.log"))
                .ok()
        });
        Mutex::new(file)
    })
    .into()
}

/// Appends one line with a timestamp to the iOS log, best effort.
/// Off iOS this does nothing (other platforms have a working stderr).
pub fn log(args: std::fmt::Arguments<'_>) {
    #[cfg(target_os = "ios")]
    {
        let Some(lock) = log_file() else {
            return;
        };
        let Ok(mut guard) = lock.lock() else {
            return;
        };
        let Some(file) = guard.as_mut() else {
            return;
        };
        let stamp = chrono_like_now();
        let _ = writeln!(file, "[{stamp}] {args}");
        let _ = file.flush();
    }
    #[cfg(not(target_os = "ios"))]
    {
        let _ = args;
    }
}

/// A wall-clock timestamp without pulling chrono into this low-level crate:
/// seconds since the epoch, the same shape the launcher shows in log names.
#[cfg(target_os = "ios")]
fn chrono_like_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |passed| passed.as_secs())
}

/// Installs a panic hook that logs panics to the same file (message, location),
/// then keeps the default hook's stderr behavior. On iOS the default hook's
/// output is lost with stderr, so this is the only trace a panic leaves.
#[cfg(target_os = "ios")]
pub fn install_panic_logging() {
    let default = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        log(format_args!("PANIC: {info}"));
        default(info);
    }));
}

#[cfg(not(target_os = "ios"))]
pub fn install_panic_logging() {}
