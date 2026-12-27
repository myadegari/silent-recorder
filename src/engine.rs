//! Silent Recorder engine: the native Rust side of the Flutter app.
//!
//! Flutter draws the screen. This program does all Windows work: window
//! list, per-app audio capture, cable routing and driver install.
//! The two sides talk with one JSON object per line on stdin/stdout.
//!
//! Commands (Flutter -> engine), each with an "id":
//!   ping, list_windows, detect_cable, routing {pid},
//!   route_to_cable {pid}, unroute {pid}, start_recording {...},
//!   stop_recording, recording_status, install_driver, driver_status,
//!   open_url {url}, install_driver_manual {path?}, pick_folder,
//!   pick_setup_file
//! Replies (engine -> Flutter): {"id":n,"ok":true,"result":...} and
//! unsolicited {"event":"driver","state":{...}} messages.

mod driver;
mod mic;
mod recorder;
mod win;
mod wgc;

use std::io::{BufRead, Write};
use std::sync::mpsc::{channel, Sender};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};

type Out = Sender<String>;

fn send(out: &Out, value: Value) {
    let _ = out.send(value.to_string());
}

/// Build number of the running Windows (for example 19045), or None when it
/// cannot be read. RtlGetVersion reports the real version without a manifest.
#[cfg(windows)]
fn windows_build_number() -> Option<u32> {
    #[repr(C)]
    struct OsVersionInfoW {
        size: u32,
        major: u32,
        minor: u32,
        build: u32,
        platform: u32,
        csd: [u16; 128],
    }
    type RtlGetVersionFn = unsafe extern "system" fn(*mut OsVersionInfoW) -> i32;
    extern "system" {
        fn GetModuleHandleW(module: *const u16) -> *mut core::ffi::c_void;
        fn GetProcAddress(
            module: *mut core::ffi::c_void,
            name: *const u8,
        ) -> *const core::ffi::c_void;
    }
    unsafe {
        let ntdll: Vec<u16> = "ntdll.dll\0".encode_utf16().collect();
        let module = GetModuleHandleW(ntdll.as_ptr());
        if module.is_null() {
            return None;
        }
        let proc = GetProcAddress(module, b"RtlGetVersion\0".as_ptr());
        if proc.is_null() {
            return None;
        }
        let f: RtlGetVersionFn = std::mem::transmute(proc);
        let mut info: OsVersionInfoW = std::mem::zeroed();
        info.size = std::mem::size_of::<OsVersionInfoW>() as u32;
        if f(&mut info) == 0 {
            Some(info.build)
        } else {
            None
        }
    }
}

#[cfg(not(windows))]
fn windows_build_number() -> Option<u32> {
    None
}

/// Recording needs Windows 10 version 1903 (build 18362) or newer for
/// Windows Graphics Capture. Returns a clear error on older builds.
fn check_windows_support() -> Result<(), String> {
    if let Some(build) = windows_build_number() {
        if build < 18362 {
            return Err(format!(
                "This Windows version (build {build}) is too old. Silent Recorder needs Windows 10 version 1903 (build 18362) or newer."
            ));
        }
    }
    Ok(())
}

fn reply(out: &Out, id: Value, ok: bool, payload: Value) {
    let mut m = serde_json::Map::new();
    m.insert("id".into(), id);
    m.insert("ok".into(), Value::Bool(ok));
    if ok {
        m.insert("result".into(), payload);
    } else {
        m.insert("error".into(), payload);
    }
    send(out, Value::Object(m));
}

struct Engine {
    rec: Option<recorder::ActiveRecording>,
    routed_pid: Option<u32>,
    previous_output: Option<String>,
    driver_job: driver::SharedState,
}

impl Engine {
    fn cable_json() -> Value {
        match win::find_cable_device() {
            Some(d) => json!({"id": d.id, "name": d.name}),
            None => Value::Null,
        }
    }

    fn route_to_cable(&mut self, pid: u32) -> Result<Value, String> {
        if self.rec.is_some() {
            return Err("recording is running".into());
        }
        let cable = win::find_cable_device()
            .ok_or_else(|| "virtual cable is not installed".to_string())?;
        // A new target must not inherit the old target's route.
        self.restore_route();
        let previous = win::persisted_output_device(pid);
        let pids = win::process_pids_with_same_name(pid);
        win::set_output_device(&pids, Some(&cable.id))?;
        self.previous_output = previous;
        self.routed_pid = Some(pid);
        Ok(json!({"cable": {"id": cable.id, "name": cable.name}}))
    }

    fn restore_route(&mut self) {
        if let Some(pid) = self.routed_pid.take() {
            let pids = win::process_pids_with_same_name(pid);
            let _ = win::set_output_device(&pids, self.previous_output.as_deref());
            self.previous_output = None;
        }
    }

    fn start_recording(&mut self, req: &Value) -> Result<Value, String> {
        check_windows_support()?;
        if self.rec.is_some() {
            return Err("already recording".into());
        }
        let pid = req.get("pid").and_then(Value::as_u64).unwrap_or(0) as u32;
        let source_kind = req
            .get("source_kind")
            .and_then(Value::as_str)
            .unwrap_or("window")
            .to_string();
        if source_kind != "window" && source_kind != "screen" {
            return Err(format!("unknown source_kind: {source_kind}"));
        }
        let screen = source_kind == "screen";
        // Resolve the exact window the user picked. The UI sends its
        // handle (hwnd); pid alone is ambiguous for apps with several
        // windows and stale after a restart, so hwnd wins when present.
        // Audio, routing and cable checks below use the pid of this
        // exact window, read back from the fresh lookup.
        let hwnd = req.get("hwnd").and_then(Value::as_i64).unwrap_or(0) as isize;
        // Explicit pick only: window mode needs a handle (current UI)
        // or, for older callers, a pid. Neither means no pick was made,
        // so recording must not start on a guessed window.
        if !screen && pid == 0 && hwnd == 0 {
            return Err("no window selected; choose a window or the full screen first".into());
        }
        // Screen mode needs no window at all: the monitor is captured
        // directly and no pid is required for the picture.
        let fresh = if screen {
            None
        } else if hwnd != 0 {
            Some(
                win::window_for_hwnd(hwnd)
                    .ok_or_else(|| "the selected window is closed".to_string())?,
            )
        } else {
            Some(
                win::window_for_pid(pid)
                    .ok_or_else(|| "the selected window is closed".to_string())?,
            )
        };
        // A handle can be reused after its window closes. When the
        // caller sent both handle and pid, they must still agree;
        // otherwise the pick is stale and the user must pick again.
        // (Legacy pid-only calls keep the old first-window lookup.)
        if let Some(w) = &fresh {
            if hwnd != 0 && pid != 0 && w.pid != pid {
                return Err(
                    "the selected window has changed; pick the window again".into(),
                );
            }
        }
        let pid = fresh.as_ref().map(|w| w.pid).unwrap_or(pid);
        if let Some(w) = &fresh {
            if win::is_shell_utility(&w.process_name) {
                return Err(format!(
                    "shell/terminal windows cannot be recorded: {} ({}); pick another window or the full screen",
                    w.title.strip_prefix("C:\\Windows\\System32\\").unwrap_or(&w.title),
                    w.process_name
                ));
            }
        }
        let mode = req
            .get("audio_mode")
            .and_then(Value::as_str)
            .unwrap_or("app")
            .to_string();
        if screen && (mode == "app" || mode == "app_mic" || mode == "cable") {
            return Err(
                "screen mode has no single-program audio; choose system or none".into(),
            );
        }
        let mut audio_device = String::new();
        if mode == "cable" {
            let cable = win::find_cable_device()
                .ok_or_else(|| "virtual cable is not installed".to_string())?;
            audio_device = cable.id.clone();
            if let win::Routing::Elsewhere(name) = win::routing_for(pid, &cable.id) {
                // The app plays on another device (restarted, or output was
                // changed): switch its output to the cable now and remember
                // the old route so it is restored when the app closes.
                self.restore_route();
                self.previous_output = win::persisted_output_device(pid);
                let pids = win::process_pids_with_same_name(pid);
                win::set_output_device(&pids, Some(&cable.id))?;
                self.routed_pid = Some(pid);
                let mut on_cable = false;
                for _ in 0..10 {
                    if matches!(win::routing_for(pid, &cable.id), win::Routing::OnCable) {
                        on_cable = true;
                        break;
                    }
                    std::thread::sleep(Duration::from_millis(100));
                }
                if !on_cable {
                    return Err(format!("STILL_ELSEWHERE:{name}"));
                }
            }
        }
        let output = req
            .get("output_path")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        let output_path = if output.trim().is_empty() {
            let stamp = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map(|d| d.as_secs())
                .unwrap_or(0);
            format!("recording-{stamp}.mp4")
        } else {
            output
        };
        let num = |key: &str, fallback: u64| {
            req.get(key).and_then(Value::as_u64).unwrap_or(fallback) as u32
        };
        let settings = recorder::Settings {
            source_kind: source_kind.clone(),
            hwnd: fresh.as_ref().map(|w| w.hwnd).unwrap_or(0),
            window_title: fresh.as_ref().map(|w| w.title.clone()).unwrap_or_default(),
            pid,
            width: num("width", 1280),
            height: num("height", 720),
            fps: num("fps", 30),
            video_kbps: num("video_kbps", 6000),
            audio_kbps: num("audio_kbps", 160),
            audio_mode: mode,
            audio_device,
            mute_output: req.get("mute_output").and_then(Value::as_bool).unwrap_or(false),
            lock_window: req.get("lock_window").and_then(Value::as_bool).unwrap_or(false),
            draw_mouse: req.get("draw_mouse").and_then(Value::as_bool).unwrap_or(true),
            output_path,
        };
        let rec = recorder::start(&settings)?;
        let path = rec.output_path.clone();
        self.rec = Some(rec);
        Ok(json!({"path": path}))
    }

    fn handle(&mut self, req: &Value, out: &Out) {
        let id = req.get("id").cloned().unwrap_or(Value::Null);
        let cmd = req.get("cmd").and_then(Value::as_str).unwrap_or("");
        let result: Result<Value, String> = (|| match cmd {
            "ping" => {
                check_windows_support()?;
                Ok(json!({"version": env!("CARGO_PKG_VERSION")}))
            }
            "list_windows" => {
                let windows: Vec<Value> = win::list_windows()
                    .iter()
                    .map(|w| {
                        json!({
                            "hwnd": w.hwnd, "title": w.title, "pid": w.pid,
                            "process_name": w.process_name,
                            "x": w.x, "y": w.y,
                            "width": w.width, "height": w.height,
                            "subtitle": w.subtitle(),
                        })
                    })
                    .collect();
                Ok(json!({"windows": windows}))
            }
            "detect_cable" => Ok(json!({"cable": Self::cable_json()})),
            "routing" => {
                let pid = req.get("pid").and_then(Value::as_u64).unwrap_or(0) as u32;
                let cable = win::find_cable_device()
                    .ok_or_else(|| "virtual cable is not installed".to_string())?;
                Ok(match win::routing_for(pid, &cable.id) {
                    win::Routing::OnCable => json!({"kind": "on_cable"}),
                    win::Routing::Elsewhere(name) => {
                        json!({"kind": "elsewhere", "device": name})
                    }
                    win::Routing::NoAudio => json!({"kind": "no_audio"}),
                })
            }
            "route_to_cable" => {
                let pid = req.get("pid").and_then(Value::as_u64).unwrap_or(0) as u32;
                self.route_to_cable(pid)
            }
            "unroute" => {
                self.restore_route();
                Ok(json!({}))
            }
            "start_recording" => self.start_recording(req),
            "stop_recording" => match self.rec.take() {
                Some(mut rec) => Ok(json!({"path": recorder::stop(&mut rec)?})),
                None => Err("not recording".into()),
            },
            "recording_status" => {
                let alive = self.rec.as_mut().map(|r| r.is_alive());
                Ok(match alive {
                    Some(true) => {
                        let rec = self.rec.as_ref().unwrap();
                        let p = rec.progress();
                        json!({
                            "recording": true,
                            "elapsed_secs": p.elapsed_secs,
                            "frames": p.frames,
                            "size_bytes": p.size_bytes,
                            "path": rec.output_path,
                            "audio_error": rec.audio_error(),
                        })
                    }
                    Some(false) => {
                        // ffmpeg ended on its own (crash, or the audio pipe
                        // closed after an audio failure). Release the guards
                        // and tell the UI, instead of showing a timer that
                        // keeps running.
                        let mut rec = self.rec.take().unwrap();
                        let reason = rec
                            .audio_error()
                            .unwrap_or_else(|| "ffmpeg stopped unexpectedly".to_string());
                        let _ = recorder::stop(&mut rec);
                        json!({"recording": false, "error": format!("recording stopped: {reason}")})
                    }
                    None => json!({"recording": false}),
                })
            }
            "show_in_folder" => {
                let path = req.get("path").and_then(Value::as_str).unwrap_or("");
                win::show_in_folder(path)?;
                Ok(json!({}))
            }
            "install_driver" => Ok(json!({
                "started": driver::start_background(self.driver_job.clone())
            })),
            "driver_status" => Ok(json!({"state": driver_state_json(&self.driver_job)})),
            "install_driver_manual" => {
                let setup = req
                    .get("path")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|p| !p.is_empty())
                    .ok_or_else(|| "no setup file selected".to_string())?;
                win::install_driver_package(setup)?;
                Ok(json!({"started": true}))
            }
            "open_url" => {
                let url = req.get("url").and_then(Value::as_str).unwrap_or("");
                win::open_url(url)?;
                Ok(json!({}))
            }
            "pick_folder" => Ok(json!({
                "path": rfd::FileDialog::new().pick_folder().map(|p| p.to_string_lossy().into_owned())
            })),
            "pick_setup_file" => {
                let file = rfd::FileDialog::new()
                    .set_title("VBCABLE_Setup_x64.exe")
                    .add_filter("VB-CABLE setup", &["exe"])
                    .pick_file();
                Ok(json!({
                    "path": file.map(|p| p.to_string_lossy().into_owned())
                }))
            }
            _ => Err(format!("unknown command: {cmd}")),
        })();
        match result {
            Ok(v) => reply(out, id, true, v),
            Err(e) => reply(out, id, false, Value::String(e)),
        }
    }
}

fn driver_state_json(state: &driver::SharedState) -> Value {
    match &*state.lock().unwrap() {
        driver::JobState::Idle => json!({"kind": "idle"}),
        driver::JobState::Downloading { received, total } => {
            json!({"kind": "downloading", "received": received, "total": total})
        }
        driver::JobState::Extracting => json!({"kind": "extracting"}),
        driver::JobState::LaunchingInstaller => json!({"kind": "launching"}),
        driver::JobState::WaitingInstaller => json!({"kind": "waiting"}),
        driver::JobState::Done => json!({"kind": "done"}),
        driver::JobState::DoneNeedsReboot => json!({"kind": "reboot"}),
        driver::JobState::Failed(e) => json!({"kind": "failed", "error": e}),
    }
}

fn main() {
    // The uninstaller runs: sr-engine.exe --remove-settings
    // Deletes the saved app settings of the current user.
    if std::env::args().nth(1).as_deref() == Some("--remove-settings") {
        let base = std::env::var_os("APPDATA")
            .or_else(|| std::env::var_os("LOCALAPPDATA"));
        if let Some(base) = base {
            let dir = std::path::PathBuf::from(base).join("SilentRecorder");
            let _ = std::fs::remove_dir_all(dir);
        }
        std::process::exit(0);
    }
    // The setup program runs: sr-engine.exe --install-driver
    // Downloads the official VB-CABLE zip, unpacks it, and starts the
    // vendor setup. This path does not read stdin, so it can run alone.
    if std::env::args().nth(1).as_deref() == Some("--install-driver") {
        std::process::exit(driver::run_cli_install());
    }
    let (tx, rx) = channel::<String>();
    // One writer thread owns stdout, so lines never mix.
    std::thread::spawn(move || {
        let stdout = std::io::stdout();
        let mut lock = stdout.lock();
        for line in rx {
            let _ = writeln!(lock, "{line}");
            let _ = lock.flush();
        }
    });

    let driver_job = driver::new_shared();
    // Report driver state changes to Flutter as they happen.
    {
        let job = driver_job.clone();
        let tx = tx.clone();
        std::thread::spawn(move || {
            let mut last = String::new();
            loop {
                let value = driver_state_json(&job);
                let text = value.to_string();
                if text != last {
                    last = text;
                    send(&tx, json!({"event": "driver", "state": value}));
                }
                std::thread::sleep(Duration::from_millis(200));
            }
        });
    }

    let mut engine = Engine {
        rec: None,
        routed_pid: None,
        previous_output: None,
        driver_job,
    };
    let stdin = std::io::stdin();
    for line in stdin.lock().lines() {
        let Ok(line) = line else { break };
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let Ok(req) = serde_json::from_str::<Value>(line) else {
            continue;
        };
        engine.handle(&req, &tx);
    }
    // Flutter closed the pipe (app closing): stop cleanly and put the
    // target app back on its old output.
    if let Some(mut rec) = engine.rec.take() {
        let _ = recorder::stop(&mut rec);
    }
    engine.restore_route();
}
