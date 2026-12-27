//! Background download and install of the VB-CABLE virtual audio driver.
//!
//! The driver files themselves are never bundled in this app or its setup
//! program. The official zip is downloaded unchanged from vb-audio.com,
//! unpacked in a temp folder, and the vendor's own setup program is run
//! (with the usual Windows admin prompt), so the user stays in control.

use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// Official download page file for the VB-CABLE driver pack.
pub const DRIVER_URL: &str =
    "https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip";

/// Vendor page for users who prefer to download it by hand.
pub const DRIVER_PAGE_URL: &str = "https://vb-audio.com/Cable/";

/// State of one background download/install job, shared with the UI thread.
#[derive(Clone, Debug, Default)]
pub enum JobState {
    #[default]
    Idle,
    Downloading { received: u64, total: u64 },
    Extracting,
    /// The vendor setup program is being started (admin prompt may appear).
    LaunchingInstaller,
    /// The vendor setup window is open; the user finishes the install there.
    WaitingInstaller,
    /// Install finished and the cable device is already visible.
    Done,
    /// Install finished, but Windows must restart before the cable appears.
    DoneNeedsReboot,
    Failed(String),
}

impl JobState {
    pub fn is_busy(&self) -> bool {
        matches!(
            self,
            JobState::Downloading { .. }
                | JobState::Extracting
                | JobState::LaunchingInstaller
                | JobState::WaitingInstaller
        )
    }

    /// Short key used to notice state changes in the UI.
    pub fn key(&self) -> &'static str {
        match self {
            JobState::Idle => "idle",
            JobState::Downloading { .. } => "downloading",
            JobState::Extracting => "extracting",
            JobState::LaunchingInstaller => "launching",
            JobState::WaitingInstaller => "waiting",
            JobState::Done => "done",
            JobState::DoneNeedsReboot => "reboot",
            JobState::Failed(_) => "failed",
        }
    }
}

pub type SharedState = Arc<Mutex<JobState>>;

pub fn new_shared() -> SharedState {
    Arc::new(Mutex::new(JobState::Idle))
}

fn set(state: &SharedState, value: JobState) {
    if let Ok(mut g) = state.lock() {
        *g = value;
    }
}

/// Folder that holds the downloaded zip and the unpacked driver pack.
pub fn cache_dir() -> PathBuf {
    std::env::temp_dir().join("SilentRecorderDriver")
}

fn zip_path() -> PathBuf {
    cache_dir().join("VBCABLE_Driver_Pack46.zip")
}

fn setup_exe_path() -> PathBuf {
    cache_dir().join("extracted").join("VBCABLE_Setup_x64.exe")
}

/// True when the pack was already downloaded and unpacked earlier.
pub fn is_unpacked() -> bool {
    setup_exe_path().exists()
}

/// Starts the download+install job on a background thread.
/// Returns false when a job is already running.
pub fn start_background(state: SharedState) -> bool {
    {
        let g = state.lock().unwrap();
        if g.is_busy() {
            return false;
        }
    }
    std::thread::spawn(move || {
        let result = run(&state, true);
        if let Err(e) = result {
            set(&state, JobState::Failed(e));
        }
    });
    true
}

/// Runs the whole job on the current thread (used by the setup program).
/// Returns Ok(true) when the cable is ready, Ok(false) when a restart is needed.
pub fn run_sync() -> Result<bool, String> {
    let state = new_shared();
    run(&state, true)
}

/// Runs only the download and unpack steps (used for checks and tests).
pub fn download_sync() -> Result<PathBuf, String> {
    let state = new_shared();
    download_and_unpack(&state)
}

/// Runs the full job for the setup program (`--install-driver`).
/// Prints one line per state so the installer log stays readable.
pub fn run_cli_install() -> i32 {
    let state = new_shared();
    let worker_state = state.clone();
    // The job runs on a worker so this thread can print every state change
    // until the worker finishes.
    let worker = std::thread::spawn(move || run(&worker_state, true));
    let mut last = String::new();
    loop {
        let key = state.lock().unwrap().key().to_string();
        if key != last {
            println!("DRIVER_JOB {key}");
            last = key;
        }
        if worker.is_finished() {
            break;
        }
        std::thread::sleep(Duration::from_millis(150));
    }
    match worker.join() {
        Ok(Ok(true)) => {
            println!("DRIVER_READY");
            0
        }
        Ok(Ok(false)) => {
            println!("DRIVER_NEEDS_REBOOT");
            0
        }
        Ok(Err(e)) => {
            eprintln!("DRIVER_ERROR {e}");
            4
        }
        Err(_) => {
            eprintln!("DRIVER_ERROR worker thread failed");
            4
        }
    }
}

fn run(state: &SharedState, launch_installer: bool) -> Result<bool, String> {
    // Nothing to do when the cable is already on this computer.
    if crate::win::find_cable_device().is_some() {
        set(state, JobState::Done);
        return Ok(true);
    }
    let setup = download_and_unpack(state)?;
    if !launch_installer {
        return Ok(false);
    }
    set(state, JobState::LaunchingInstaller);
    crate::win::install_driver_package(&setup.to_string_lossy())?;
    set(state, JobState::WaitingInstaller);
    wait_for_vendor_setup();
    // The unpacked driver pack is not needed after the installer closes.
    let _ = std::fs::remove_dir_all(cache_dir());
    if crate::win::find_cable_device().is_some() {
        set(state, JobState::Done);
        Ok(true)
    } else {
        set(state, JobState::DoneNeedsReboot);
        Ok(false)
    }
}

fn download_and_unpack(state: &SharedState) -> Result<PathBuf, String> {
    let setup = setup_exe_path();
    if setup.exists() {
        return Ok(setup);
    }
    let dir = cache_dir();
    std::fs::create_dir_all(&dir).map_err(|e| format!("cannot create temp folder: {e}"))?;
    download_zip(state, &dir)?;
    set(state, JobState::Extracting);
    extract(&zip_path(), &dir.join("extracted"))?;
    let setup = setup_exe_path();
    if !setup.exists() {
        return Err("the downloaded pack has no VBCABLE_Setup_x64.exe".into());
    }
    Ok(setup)
}

fn system_tool(name: &str) -> PathBuf {
    let sys = Path::new("C:\\Windows\\System32").join(name);
    if sys.exists() {
        sys
    } else {
        PathBuf::from(name)
    }
}

fn no_window(cmd: &mut Command) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
}

/// Size announced by the server, or 0 when it does not say.
fn total_size() -> u64 {
    let out = Command::new(system_tool("curl.exe"))
        .args(["-sI", "-L", "--max-time", "30", DRIVER_URL])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .output();
    let Ok(out) = out else { return 0 };
    let text = String::from_utf8_lossy(&out.stdout).to_lowercase();
    // With redirects the last content-length line is the file size.
    text.lines()
        .filter_map(|l| {
            let v = l.trim().strip_prefix("content-length:")?;
            v.trim().parse::<u64>().ok()
        })
        .last()
        .unwrap_or(0)
}

fn download_zip(state: &SharedState, dir: &Path) -> Result<(), String> {
    let zip = zip_path();
    // Reuse a complete zip from an earlier run.
    if let Ok(meta) = std::fs::metadata(&zip) {
        if meta.len() > 500_000 {
            return Ok(());
        }
    }
    let part = dir.join("VBCABLE_Driver_Pack46.zip.part");
    let _ = std::fs::remove_file(&part);
    let total = total_size();
    let mut cmd = Command::new(system_tool("curl.exe"));
    cmd.args(["-L", "--fail", "--retry", "3", "--connect-timeout", "30", "-o"])
        .arg(&part)
        .arg(DRIVER_URL)
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    no_window(&mut cmd);
    let mut child = cmd
        .spawn()
        .map_err(|e| format!("cannot start the download (curl): {e}"))?;
    set(state, JobState::Downloading { received: 0, total });
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                if !status.success() {
                    return Err(format!("download failed (curl exit {})", status.code().unwrap_or(-1)));
                }
                break;
            }
            Ok(None) => {
                let received = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
                set(state, JobState::Downloading { received, total });
                std::thread::sleep(Duration::from_millis(120));
            }
            Err(e) => return Err(format!("download wait: {e}")),
        }
    }
    let len = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
    if len < 100_000 {
        return Err("the downloaded file is too small; the download may be broken".into());
    }
    std::fs::rename(&part, &zip).map_err(|e| format!("cannot save the download: {e}"))?;
    Ok(())
}

fn extract(zip: &Path, dest: &Path) -> Result<(), String> {
    let _ = std::fs::remove_dir_all(dest);
    std::fs::create_dir_all(dest).map_err(|e| format!("cannot create folder: {e}"))?;
    // tar.exe ships with Windows 10 and later.
    let mut cmd = Command::new(system_tool("tar.exe"));
    cmd.arg("-xf").arg(zip).arg("-C").arg(dest)
        .stdout(Stdio::null())
        .stderr(Stdio::piped());
    no_window(&mut cmd);
    match cmd.status() {
        Ok(s) if s.success() => return Ok(()),
        _ => {}
    }
    // Fallback: PowerShell's Expand-Archive.
    let script = format!(
        "Expand-Archive -LiteralPath '{}' -DestinationPath '{}' -Force",
        zip.to_string_lossy().replace('\'', "''"),
        dest.to_string_lossy().replace('\'', "''")
    );
    let mut fallback = Command::new(system_tool("powershell.exe"));
    fallback
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", &script])
        .stdout(Stdio::null())
        .stderr(Stdio::piped());
    no_window(&mut fallback);
    let out = fallback
        .output()
        .map_err(|e| format!("cannot unpack the driver pack: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        Err(format!(
            "cannot unpack the driver pack: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ))
    }
}

fn process_running(image_name: &str) -> bool {
    let mut cmd = Command::new(system_tool("tasklist.exe"));
    cmd.args(["/FI", &format!("IMAGENAME eq {image_name}")])
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    no_window(&mut cmd);
    match cmd.output() {
        Ok(out) => String::from_utf8_lossy(&out.stdout)
            .to_lowercase()
            .contains(&image_name.to_lowercase()),
        Err(_) => false,
    }
}

/// Waits until the vendor setup program closes. Gives it a few seconds to
/// appear first, so a fast failure is not mistaken for success.
fn wait_for_vendor_setup() {
    let start = Instant::now();
    let mut seen = false;
    loop {
        let running = process_running("VBCABLE_Setup_x64.exe");
        if running {
            seen = true;
        }
        if seen && !running {
            return;
        }
        if !seen && start.elapsed() > Duration::from_secs(20) {
            return;
        }
        std::thread::sleep(Duration::from_secs(1));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn url_is_the_official_zip() {
        assert!(DRIVER_URL.starts_with("https://download.vb-audio.com/"));
        assert!(DRIVER_URL.ends_with(".zip"));
    }

    #[test]
    fn busy_states_are_the_working_ones() {
        assert!(JobState::Downloading { received: 0, total: 0 }.is_busy());
        assert!(JobState::Extracting.is_busy());
        assert!(!JobState::Idle.is_busy());
        assert!(!JobState::Done.is_busy());
        assert!(!JobState::Failed("x".into()).is_busy());
    }
}
