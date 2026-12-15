//! Recording engine: window-direct video (WGC) + per-app WASAPI audio
//! into one ffmpeg process.
//!
//! Video path: Windows.Graphics.Capture takes frames from the window's own
//! composited output, not from screen pixels. Moving or covering the
//! window does not change the recording; minimizing does — Windows stops
//! composing a minimized window's frames, so the optional window lock
//! (see `win::MinimizeLock`) keeps the recorded window restored while a
//! window recording runs. Frames arrive as packed BGRA rows on a named
//! pipe, which ffmpeg reads as rawvideo.
//! Audio path: the capture library taps only the chosen process tree, so
//! other apps never reach the recording. ffmpeg receives raw s16le PCM on
//! stdin and muxes it with the H.264 video.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use crate::win::OutputMuteGuard;

/// Everything needed to start one recording.
#[derive(Clone)]
pub struct Settings {
    /// "window" or "screen"
    pub source_kind: String,
    /// Window title (display/diagnostics only; capture uses hwnd).
    pub window_title: String,
    /// Window handle for direct window capture (WGC). Ignored in screen
    /// mode, where the primary monitor is captured instead.
    pub hwnd: isize,
    /// Window rectangle on the screen (diagnostics only).
    pub window_x: i32,
    pub window_y: i32,
    pub window_w: i32,
    pub window_h: i32,
    /// process id whose audio is captured (0 = whole system)
    pub pid: u32,
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    pub video_kbps: u32,
    pub audio_kbps: u32,
    /// "app" | "cable" | "system" | "none"
    pub audio_mode: String,
    /// render device id used when `audio_mode` is "cable"
    pub audio_device: String,
    /// mute the default output while recording
    pub mute_output: bool,
    /// keep the recorded window from staying minimized (window mode only)
    pub lock_window: bool,
    pub draw_mouse: bool,
    pub output_path: String,
}

pub struct ActiveRecording {
    child: Child,
    /// Only set when there is no audio stream (then "q" ends ffmpeg cleanly).
    stdin: Option<std::process::ChildStdin>,
    started: Instant,
    stop_flag: Arc<AtomicBool>,
    audio_thread: Option<std::thread::JoinHandle<()>>,
    mute_guard: Option<OutputMuteGuard>,
    /// Keeps the recorded window restored; released when recording ends.
    minimize_lock: Option<crate::win::MinimizeLock>,
    stderr_tail: Arc<std::sync::Mutex<Vec<String>>>,
    /// Direct window capture (window mode only). Stopped before ffmpeg ends.
    capture: Option<crate::wgc::CaptureHandle>,
    /// Forwards captured frames to the video pipe; joined on stop.
    writer_thread: Option<std::thread::JoinHandle<()>>,
    pub output_path: String,
}

#[derive(Clone, Copy)]
pub struct Progress {
    pub elapsed_secs: u64,
    pub frames: u64,
    pub size_bytes: u64,
}

fn ffmpeg_path() -> PathBuf {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let bundled = dir.join("binaries").join("ffmpeg.exe");
            if bundled.exists() {
                return bundled;
            }
            let flat = dir.join("ffmpeg.exe");
            if flat.exists() {
                return flat;
            }
        }
    }
    PathBuf::from("ffmpeg")
}

/// Make a relative output name land in %USERPROFILE%\Videos\SilentRecorder.
fn absolute_output(raw: &str) -> PathBuf {
    let p = PathBuf::from(raw);
    if p.is_absolute() {
        return p;
    }
    let home = std::env::var_os("USERPROFILE")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    let name = p
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "recording.mp4".to_string());
    home.join("Videos").join("SilentRecorder").join(name)
}

/// ffmpeg arguments: H.264 in MP4, scaled and padded to the chosen size.
/// Video comes from a named pipe as raw BGRA (input 0); audio, when
/// present, is s16le PCM on stdin (input 1).
pub fn build_args(s: &Settings, has_audio: bool, frame_w: u32, frame_h: u32, pipe: &str) -> Vec<String> {
    let fps = s.fps.to_string();
    let mut a: Vec<String> = Vec::new();
    for v in ["-hide_banner", "-loglevel", "info", "-y"] {
        a.push(v.into());
    }
    // Window frames: raw BGRA from the capture pipe.
    let fw = (frame_w.max(2) / 2) * 2;
    let fh = (frame_h.max(2) / 2) * 2;
    for v in [
        "-f",
        "rawvideo",
        "-pix_fmt",
        "bgra",
        "-s",
        &format!("{fw}x{fh}"),
        "-r",
        &fps,
        "-i",
        pipe,
    ] {
        a.push(v.to_string());
    }

    if has_audio {
        for v in ["-f", "s16le", "-ar", "48000", "-ac", "2", "-i", "pipe:0"] {
            a.push(v.into());
        }
    }

    a.push("-map".into());
    a.push("0:v".into());
    if has_audio {
        a.push("-map".into());
        a.push("1:a".into());
    }

    a.push("-vf".into());
    a.push(format!(
        "scale={}:{}:flags=lanczos:force_original_aspect_ratio=decrease,pad={}:{}:(ow-iw)/2:(oh-ih)/2,setsar=1,fps={}",
        s.width, s.height, s.width, s.height, fps
    ));

    for v in ["-c:v", "libx264", "-preset", "veryfast", "-tune", "zerolatency", "-pix_fmt", "yuv420p"] {
        a.push(v.into());
    }
    a.push("-b:v".into());
    a.push(format!("{}k", s.video_kbps));
    a.push("-maxrate".into());
    a.push(format!("{}k", s.video_kbps));
    a.push("-bufsize".into());
    a.push(format!("{}k", s.video_kbps.saturating_mul(2)));
    a.push("-g".into());
    a.push(fps.clone());
    a.push("-keyint_min".into());
    a.push(fps);

    if has_audio {
        a.push("-c:a".into());
        a.push("aac".into());
        a.push("-b:a".into());
        a.push(format!("{}k", s.audio_kbps));
        a.push("-ar".into());
        a.push("48000".into());
        a.push("-ac".into());
        a.push("2".into());
        a.push("-shortest".into());
    }

    for v in ["-movflags", "+faststart"] {
        a.push(v.into());
    }
    a.push(s.output_path.clone());
    a
}


#[cfg(windows)]
fn build_target(s: &Settings) -> Result<capture_system_or_process_audio::CaptureTarget, String> {
    use capture_system_or_process_audio::*;
    if s.audio_mode == "cable" {
        let id = if s.audio_device.is_empty() {
            crate::win::find_cable_device()
                .ok_or_else(|| "virtual cable not found".to_string())?
                .id
        } else {
            s.audio_device.clone()
        };
        return CaptureTarget::device(id)
            .map_err(|e| format!("invalid virtual cable device: {e}"));
    }
    if s.audio_mode == "app" && s.pid != 0 {
        if let Ok(catalog) = discover_query(&DiscoveryQuery::default()) {
            if let Some(t) = catalog.applications.iter().find(|a| a.pid() == Some(s.pid)).cloned() {
                return Ok(t.with_scope(ProcessScope::Tree));
            }
            if let Some(t) = catalog.processes.iter().find(|a| a.pid() == Some(s.pid)).cloned() {
                return Ok(t.with_scope(ProcessScope::Tree));
            }
        }
        let generation = crate::win::process_generation(s.pid)
            .ok_or_else(|| "target process is not running".to_string())?;
        CaptureTarget::process(
            ProcessIdentity { pid: s.pid, generation },
            ProcessScope::Tree,
            OnRootExit::Stop,
        )
        .map_err(|e| format!("invalid audio target: {e}"))
    } else {
        Ok(CaptureTarget::default_output(DefaultDeviceMode::Follow))
    }
}

/// Reader thread: per-app WASAPI audio converted to s16le -> ffmpeg stdin.
#[cfg(windows)]
fn spawn_audio(
    settings: Settings,
    mut stdin: std::process::ChildStdin,
    stop: Arc<AtomicBool>,
) -> std::thread::JoinHandle<()> {
    std::thread::spawn(move || {
        use capture_system_or_process_audio::*;
        let Ok(target) = build_target(&settings) else {
            return;
        };
        let Ok(fmt) = Format::new(
            SampleType::I16,
            ByteOrder::Little,
            48_000,
            2,
            Layout::Known(Arc::from([Channel::FrontLeft, Channel::FrontRight])),
        ) else {
            return;
        };
        let req = request(vec![target])
            .with_mixer_config(MixerConfig { silence_on_idle: true, ..Default::default() })
            .with_output_converter(Some(OutputConverterConfig::new(fmt, DitherMode::Tpdf)));
        let Ok(mut manager) = CaptureManager::open(req) else {
            return;
        };
        let mut buf = vec![0u8; 480 * 4];
        while !stop.load(Ordering::Relaxed) {
            match manager.read_into(&mut buf, 480, Duration::from_millis(200)) {
                Ok(res) => {
                    let n = res.frames * 4;
                    if n > 0 && stdin.write_all(&buf[..n]).is_err() {
                        break;
                    }
                }
                Err(_) => {
                    if stop.load(Ordering::Relaxed) {
                        break;
                    }
                    std::thread::sleep(Duration::from_millis(20));
                }
            }
        }
        manager.stop(Stop::Drain);
        manager.wait_cleanup(Duration::from_secs(2));
        let _ = stdin.flush();
    })
}

pub fn start(s: &Settings) -> Result<ActiveRecording, String> {
    if s.width == 0 || s.height == 0 {
        return Err("invalid resolution".into());
    }
    if s.source_kind != "window" && s.source_kind != "screen" {
        return Err(format!("unknown source kind: {}", s.source_kind));
    }
    if s.source_kind == "window" && s.hwnd == 0 {
        return Err("no window selected for direct capture".into());
    }
    if s.source_kind == "window" && s.window_title.trim().is_empty() {
        return Err("no window selected".into());
    }
    if s.audio_mode == "app" && s.pid == 0 {
        return Err("no app selected for audio".into());
    }
    if s.source_kind == "screen"
        && (s.audio_mode == "app" || s.audio_mode == "cable")
    {
        return Err(
            "screen mode has no single-program audio; choose system or none".into(),
        );
    }

    let mut settings = s.clone();
    settings.output_path = absolute_output(&s.output_path).to_string_lossy().into_owned();
    let out = Path::new(&settings.output_path);
    if let Some(parent) = out.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent).map_err(|e| format!("output folder: {e}"))?;
        }
    }

    let has_audio = settings.audio_mode == "app"
        || settings.audio_mode == "cable"
        || settings.audio_mode == "system";
    let ffmpeg = ffmpeg_path();

    // One capture session for the whole recording. Frames go to a channel;
    // a writer thread below forwards them to ffmpeg's video pipe.
    let (frame_tx, frame_rx) =
        std::sync::mpsc::sync_channel::<crate::wgc::CapturedFrame>(8);
    #[cfg(windows)]
    let capture = {
        let tx_screen = frame_tx.clone();
        let tx_window = frame_tx.clone();
        drop(frame_tx);
        if settings.source_kind == "screen" {
            crate::wgc::start_monitor_capture(
                settings.draw_mouse,
                settings.fps,
                move |frame| {
                    let _ = tx_screen.try_send(frame);
                },
            )
            .map_err(|e| format!("screen capture unavailable: {e}"))?
        } else {
            crate::wgc::start_capture(
                settings.hwnd,
                settings.draw_mouse,
                settings.fps,
                move |frame| {
                    let _ = tx_window.try_send(frame);
                },
            )
            .map_err(|e| format!("window capture unavailable: {e}"))?
        }
    };
    #[cfg(windows)]
    let (frame_w, frame_h) = (capture.width, capture.height);
    #[cfg(not(windows))]
    let (frame_w, frame_h) = (settings.width, settings.height);

    let pipe_name = format!(
        r"\\.\pipe\SilentRecorderWgc{}",
        std::process::id()
    );
    let args = build_args(&settings, has_audio, frame_w, frame_h, &pipe_name);

    // Named pipe server for video frames. ffmpeg connects as client.
    #[cfg(windows)]
    let pipe_server = crate::wgc::PipeServer::create(&pipe_name)
        .map_err(|e| format!("video pipe: {e}"))?;
    #[cfg(not(windows))]
    let pipe_server: Option<()> = None;

    let mut cmd = Command::new(&ffmpeg);
    let mut cmd = Command::new(&ffmpeg);
    cmd.args(&args)
        .stdin(if has_audio { Stdio::piped() } else { Stdio::null() })
        .stdout(Stdio::null())
        .stderr(Stdio::piped());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    let mut child = cmd
        .spawn()
        .map_err(|e| format!("cannot start ffmpeg ({}): {e}", ffmpeg.display()))?;

    let tail = Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
    if let Some(mut err) = child.stderr.take() {
        let tail = tail.clone();
        std::thread::spawn(move || {
            use std::io::BufRead;
            for line in std::io::BufReader::new(&mut err).lines() {
                let Ok(line) = line else { break };
                let mut g = tail.lock().unwrap();
                g.push(line);
                if g.len() > 40 {
                    g.remove(0);
                }
            }
        });
    }

    // Writer thread: pipe connect, then cropped BGRA frames ffmpeg input 0.
    #[cfg(windows)]
    let writer_thread = Some({
        let fw = (frame_w.max(2) / 2) * 2;
        let fh = (frame_h.max(2) / 2) * 2;
        // Connect here (blocks until ffmpeg opens its end), then hand the
        // raw handle to the writer thread. PipeServer must not be dropped
        // twice, so forget it and let the File own the handle.
        let raw = pipe_server.handle().0 as usize;
        let server_handle = pipe_server.handle();
        let _ = server_handle;
        if pipe_server.wait_connected().is_err() {
            let _ = child.kill();
            return Err("ffmpeg did not connect to the video pipe".into());
        }
        std::mem::forget(pipe_server);
        std::thread::spawn(move || {
            use std::io::Write;
            use std::os::windows::io::FromRawHandle;
            let mut file = unsafe {
                std::fs::File::from_raw_handle(raw as std::os::windows::io::RawHandle)
            };
            let mut buf = vec![0u8; fw as usize * 4 * fh as usize];
            while let Ok(frame) = frame_rx.recv() {
                if frame.width < fw || frame.height < fh {
                    continue;
                }
                let row_src = frame.width as usize * 4;
                let row_dst = fw as usize * 4;
                for row in 0..fh as usize {
                    let src_off = row * row_src;
                    let dst_off = row * row_dst;
                    if src_off + row_dst <= frame.bgra.len() {
                        buf[dst_off..dst_off + row_dst]
                            .copy_from_slice(&frame.bgra[src_off..src_off + row_dst]);
                    }
                }
                if file.write_all(&buf).is_err() {
                    break;
                }
            }
            let _ = file.flush();
        })
    });
    #[cfg(not(windows))]
    let writer_thread: Option<std::thread::JoinHandle<()>> = {
        drop(frame_rx);
        let _ = pipe_server;
        None
    };

    #[cfg(not(windows))]
    let capture: Option<crate::wgc::CaptureHandle> = None;
    #[cfg(windows)]
    let capture = Some(capture);

    let stop_flag = Arc::new(AtomicBool::new(false));

    // Whole-output mute keeps the recording intact: process-loopback audio is
    // tapped before the endpoint mute. It silences every app, so it is opt-in.
    let mute_guard = if settings.mute_output {
        OutputMuteGuard::mute()
    } else {
        None
    };

    let mut stdin_handle = None;
    let audio_thread = if has_audio {
        let stdin = child.stdin.take().ok_or("ffmpeg stdin unavailable")?;
        #[cfg(windows)]
        {
            Some(spawn_audio(settings.clone(), stdin, stop_flag.clone()))
        }
        #[cfg(not(windows))]
        {
            drop(stdin);
            None
        }
    } else {
        stdin_handle = child.stdin.take();
        None
    };

    // Window mode only: while the user opted in, keep the recorded window
    // out of the minimized state so WGC keeps delivering frames. The
    // capture session is already running at this point.
    let minimize_lock = if settings.source_kind == "window" && settings.lock_window {
        crate::win::MinimizeLock::engage(settings.hwnd)
    } else {
        None
    };

    Ok(ActiveRecording {
        child,
        stdin: stdin_handle,
        started: Instant::now(),
        stop_flag,
        audio_thread,
        mute_guard,
        minimize_lock,
        stderr_tail: tail,
        capture,
        writer_thread,
        output_path: settings.output_path,
    })
}

pub fn stop(rec: &mut ActiveRecording) -> Result<String, String> {
    if let Some(mut cap) = rec.capture.take() {
        cap.stop();
    }
    rec.stop_flag.store(true, Ordering::Relaxed);
    if let Some(t) = rec.audio_thread.take() {
        let _ = t.join();
    }
    // Capture thread ended -> frame channel closed -> writer closes the
    // video pipe, so ffmpeg sees EOF on input 0 too.
    if let Some(t) = rec.writer_thread.take() {
        let _ = t.join();
    }
    if let Some(mut stdin) = rec.stdin.take() {
        let _ = stdin.write_all(b"q");
        let _ = stdin.flush();
    }
    // Closing the PCM pipe makes ffmpeg finalize the MP4. Give it time, then
    // stop it hard so the UI never hangs.
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        match rec.child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) => {
                if Instant::now() > deadline {
                    let _ = rec.child.kill();
                    let _ = rec.child.wait();
                    break;
                }
                std::thread::sleep(Duration::from_millis(100));
            }
            Err(e) => return Err(format!("ffmpeg wait: {e}")),
        }
    }
    if let Some(g) = rec.mute_guard.take() {
        g.restore();
    }
    if let Some(mut lock) = rec.minimize_lock.take() {
        lock.release();
    }
    Ok(rec.output_path.clone())
}

impl ActiveRecording {
    pub fn progress(&self) -> Progress {
        let elapsed_secs = self.started.elapsed().as_secs();
        let size_bytes = std::fs::metadata(&self.output_path).map(|m| m.len()).unwrap_or(0);
        let mut frames = 0u64;
        {
            let tail = self.stderr_tail.lock().unwrap();
            for line in tail.iter().rev() {
                if let Some(i) = line.rfind("frame=") {
                    let digits: String = line[i + 6..].chars().take_while(|c| c.is_ascii_digit()).collect();
                    if let Ok(v) = digits.parse::<u64>() {
                        frames = v;
                        break;
                    }
                }
            }
        }
        Progress { elapsed_secs, frames, size_bytes }
    }
}

impl Drop for ActiveRecording {
    fn drop(&mut self) {
        // A recording dropped without `stop()` (error paths) must still
        // give the recorded window its minimize box back.
        if let Some(mut lock) = self.minimize_lock.take() {
            lock.release();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample() -> Settings {
        Settings {
            source_kind: "window".into(),
            hwnd: 1234,
            window_title: "Player".into(),
            window_x: 0,
            window_y: 0,
            window_w: 1920,
            window_h: 1040,
            pid: 42,
            width: 1280,
            height: 720,
            fps: 30,
            video_kbps: 6000,
            audio_kbps: 160,
            audio_mode: "app".into(),
            audio_device: String::new(),
            mute_output: false,
            lock_window: true,
            draw_mouse: true,
            output_path: "out.mp4".into(),
        }
    }

    #[test]
    fn args_include_window_and_app_audio() {
        let joined = build_args(&sample(), true, 1920, 1040, r"\.\pipe	est").join(" ");
        assert!(joined.contains("rawvideo"));
        assert!(joined.contains("-s 1920x1040"));
        assert!(joined.contains(r"\.\pipe	est"));
        assert!(joined.contains("s16le"));
        assert!(joined.contains("pipe:0"));
        assert!(joined.contains("libx264"));
        assert!(joined.contains("6000k"));
        assert!(joined.contains("1280:720"));
        assert!(joined.contains("-shortest"));
    }

    #[test]
    fn args_clamp_region() {
        let mut s = sample();
        // Odd frame sizes are rounded down to even for yuv420p.
        s.window_w = 1025;
        let joined = build_args(&s, false, 1025, 769, r"\.\pipe	est").join(" ");
        assert!(joined.contains("-s 1024x768"), "joined: {joined}");
        assert!(joined.contains("-pix_fmt bgra"), "joined: {joined}");
    }

    #[test]
    fn args_cable_audio_uses_pcm_pipe() {
        let mut s = sample();
        s.audio_mode = "cable".into();
        s.audio_device = "cable-id".into();
        let joined = build_args(&s, true, 1920, 1040, r"\.\pipe	est").join(" ");
        assert!(joined.contains("s16le"));
        assert!(joined.contains("pipe:0"));
    }

    #[test]
    fn args_screen_without_audio() {
        let mut s = sample();
        s.source_kind = "screen".into();
        s.draw_mouse = false;
        let joined = build_args(&s, false, 1920, 1040, r"\.\pipe	est").join(" ");
        assert!(joined.contains(r"\.\pipe	est"));
        assert!(!joined.contains("-draw_mouse"), "joined: {joined}");
        assert!(!joined.contains("s16le"));
        assert!(!joined.contains("aac"));
    }
}
