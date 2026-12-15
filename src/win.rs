//! Windows helpers used by the recorder: window list, maximize guard,
//! minimize lock and output mute guard.

#[cfg(windows)]
use windows::core::*;
#[cfg(windows)]
use windows::Win32::Foundation::*;
#[cfg(windows)]
use windows::Win32::Graphics::Dwm::*;
#[cfg(windows)]
use windows::Win32::Graphics::Gdi::*;
#[cfg(windows)]
use windows::Win32::Media::Audio::*;
#[cfg(windows)]
use windows::Win32::Media::Audio::Endpoints::*;
#[cfg(windows)]
use windows::Win32::System::Com::*;
#[cfg(windows)]
use windows::Win32::UI::WindowsAndMessaging::*;

/// Process image names of shell / terminal utilities. Their windows are
/// never offered as record targets and the engine refuses them, so a
/// recording can never start on a shell by mistake.
pub const SHELL_UTILITY_PROCESSES: &[&str] = &[
    "cmd.exe",
    "powershell.exe",
    "pwsh.exe",
    "windowsterminal.exe",
    "conhost.exe",
    "consent.exe",
    "explorer.exe",
];

/// True when `process_name` is a shell / terminal utility.
pub fn is_shell_utility(process_name: &str) -> bool {
    let lower = process_name.to_lowercase();
    SHELL_UTILITY_PROCESSES.iter().any(|n| n.eq_ignore_ascii_case(&lower))
}

/// One top-level window that can be recorded.
#[derive(Debug, Clone)]
pub struct WindowInfo {
    pub hwnd: isize,
    pub title: String,
    pub pid: u32,
    pub process_name: String,
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

impl WindowInfo {
    /// Short line for the window list.
    pub fn subtitle(&self) -> String {
        let name = if self.process_name.is_empty() {
            "unknown".to_string()
        } else {
            self.process_name.clone()
        };
        format!("{name}  ·  PID {}  ·  {}x{}", self.pid, self.width, self.height)
    }
}

/// List visible top-level windows with a title, excluding this app itself.
pub fn list_windows() -> Vec<WindowInfo> {
    #[cfg(windows)]
    {
        struct Ctx {
            out: Vec<WindowInfo>,
            own_pid: u32,
        }

        unsafe extern "system" fn enum_proc(hwnd: HWND, lparam: LPARAM) -> BOOL {
            let ctx = &mut *(lparam.0 as *mut Ctx);
            if !unsafe { IsWindowVisible(hwnd) }.as_bool() {
                return TRUE;
            }
            let len = unsafe { GetWindowTextLengthW(hwnd) };
            if len <= 0 {
                return TRUE;
            }
            let mut pid: u32 = 0;
            unsafe { GetWindowThreadProcessId(hwnd, Some(&mut pid)) };
            if pid == 0 || pid == ctx.own_pid {
                return TRUE;
            }
            // Skip cloaked windows (hidden UWP shells and similar).
            let mut cloak: i32 = 0;
            let _ = unsafe {
                DwmGetWindowAttribute(
                    hwnd,
                    DWMWA_CLOAKED,
                    &mut cloak as *mut _ as *mut _,
                    std::mem::size_of::<i32>() as u32,
                )
            };
            if cloak != 0 {
                return TRUE;
            }
            let name = process_name(pid);
            if is_shell_utility(&name) {
                return TRUE;
            }
            let mut buf = vec![0u16; len as usize + 1];
            let copied = unsafe { GetWindowTextW(hwnd, &mut buf) };
            if copied <= 0 {
                return TRUE;
            }
            buf.truncate(copied as usize);
            let title = String::from_utf16_lossy(&buf);
            let mut rect = RECT::default();
            let (mut x, mut y, mut w, mut h) = (0i32, 0i32, 0i32, 0i32);
            if unsafe { GetWindowRect(hwnd, &mut rect) }.is_ok() {
                x = rect.left;
                y = rect.top;
                w = rect.right - rect.left;
                h = rect.bottom - rect.top;
            }
            if w < 80 || h < 60 {
                return TRUE;
            }
            ctx.out.push(WindowInfo {
                hwnd: hwnd.0 as isize,
                title,
                pid,
                process_name: name,
                x,
                y,
                width: w,
                height: h,
            });
            TRUE
        }

        let mut ctx = Ctx { out: Vec::new(), own_pid: std::process::id() };
        unsafe {
            let _ = EnumWindows(Some(enum_proc), LPARAM(&mut ctx as *mut _ as isize));
        }
        ctx.out.sort_by_key(|w| w.title.to_lowercase());
        ctx.out
    }
    #[cfg(not(windows))]
    {
        Vec::new()
    }
}

/// Fresh info for the visible window owned by `pid`, if any.
pub fn window_for_pid(pid: u32) -> Option<WindowInfo> {
    list_windows().into_iter().find(|w| w.pid == pid)
}

/// Fresh info for one exact window handle, if that window is still open.
/// Selection is by hwnd, not only pid: an app with several windows (or a
/// restarted target) must record the window the user picked.
pub fn window_for_hwnd(hwnd: isize) -> Option<WindowInfo> {
    if hwnd == 0 {
        return None;
    }
    list_windows().into_iter().find(|w| w.hwnd == hwnd)
}

/// Primary screen size in pixels (0,0 when it cannot be read).
pub fn screen_size() -> (i32, i32) {
    #[cfg(windows)]
    unsafe {
        let w = GetSystemMetrics(SM_CXSCREEN);
        let h = GetSystemMetrics(SM_CYSCREEN);
        (w, h)
    }
    #[cfg(not(windows))]
    {
        (0, 0)
    }
}

#[cfg(windows)]
fn process_name(pid: u32) -> String {
    use windows::Win32::System::Threading::*;
    unsafe {
        let Ok(handle) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else {
            return String::new();
        };
        let mut buf = [0u16; 1024];
        let mut len = buf.len() as u32;
        let ok = QueryFullProcessImageNameW(handle, PROCESS_NAME_WIN32, PWSTR(buf.as_mut_ptr()), &mut len).is_ok();
        let _ = CloseHandle(handle);
        if !ok {
            return String::new();
        }
        let full = String::from_utf16_lossy(&buf[..len as usize]);
        full.rsplit('\\').next().unwrap_or(&full).to_string()
    }
}

/// Creation time of a process (FILETIME value), used as the capture generation.
#[cfg(windows)]
pub fn process_generation(pid: u32) -> Option<u64> {
    use windows::Win32::System::Threading::*;
    unsafe {
        let handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let mut creation = FILETIME::default();
        let mut exit = FILETIME::default();
        let mut kernel = FILETIME::default();
        let mut user = FILETIME::default();
        let ok = GetProcessTimes(
            handle,
            &mut creation,
            &mut exit,
            &mut kernel,
            &mut user,
        )
        .is_ok();
        let _ = CloseHandle(handle);
        if ok {
            Some((u64::from(creation.dwHighDateTime) << 32) | u64::from(creation.dwLowDateTime))
        } else {
            None
        }
    }
}

#[cfg(not(windows))]
pub fn process_generation(_pid: u32) -> Option<u64> {
    None
}

/// One active audio output device.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RenderDevice {
    pub id: String,
    pub name: String,
}

impl RenderDevice {
    /// True for a virtual cable such as VB-CABLE or Voicemeeter.
    pub fn is_virtual_cable(&self) -> bool {
        let n = self.name.to_lowercase();
        n.contains("cable") || n.contains("vb-audio") || n.contains("voicemeeter")
    }
}

/// Reads the id and the friendly name of one endpoint.
#[cfg(windows)]
fn device_info(device: &IMMDevice) -> Option<RenderDevice> {
    use windows::Win32::Devices::FunctionDiscovery::PKEY_Device_FriendlyName;
    unsafe {
        let id = String::from_utf16_lossy(device.GetId().ok()?.as_wide());
        let name = device
            .OpenPropertyStore(STGM_READ)
            .ok()
            .and_then(|store| store.GetValue(&PKEY_Device_FriendlyName).ok())
            .map(|v| v.to_string())
            .unwrap_or_default();
        Some(RenderDevice { id, name })
    }
}

/// Every active output device, in Windows order.
#[cfg(windows)]
pub fn list_render_devices() -> Vec<RenderDevice> {
    let mut out = Vec::new();
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let Ok(enumerator) = CoCreateInstance::<_, IMMDeviceEnumerator>(&MMDeviceEnumerator, None, CLSCTX_ALL)
        else {
            return out;
        };
        let Ok(collection) = enumerator.EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE) else {
            return out;
        };
        for i in 0..collection.GetCount().unwrap_or(0) {
            let Ok(device) = collection.Item(i) else { continue };
            if let Some(info) = device_info(&device) {
                out.push(info);
            }
        }
    }
    out
}

/// The output that Windows uses when an app has no routing rule.
#[cfg(windows)]
pub fn default_render_device() -> Option<RenderDevice> {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let enumerator: IMMDeviceEnumerator =
            CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL).ok()?;
        let device = enumerator.GetDefaultAudioEndpoint(eRender, eMultimedia).ok()?;
        device_info(&device)
    }
}

#[cfg(not(windows))]
pub fn default_render_device() -> Option<RenderDevice> {
    None
}

/// Process ids that have an audio session on one output device.
#[cfg(windows)]
fn session_pids(device_id: &str) -> Vec<u32> {
    use windows::core::HSTRING;
    let mut out = Vec::new();
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let Ok(enumerator) = CoCreateInstance::<_, IMMDeviceEnumerator>(&MMDeviceEnumerator, None, CLSCTX_ALL)
        else {
            return out;
        };
        let Ok(device) = enumerator.GetDevice(&HSTRING::from(device_id)) else {
            return out;
        };
        let Ok(manager) = device.Activate::<IAudioSessionManager2>(CLSCTX_ALL, None) else {
            return out;
        };
        let Ok(list) = manager.GetSessionEnumerator() else {
            return out;
        };
        for i in 0..list.GetCount().unwrap_or(0) {
            let Ok(session) = list.GetSession(i) else { continue };
            let Ok(control) = session.cast::<IAudioSessionControl2>() else { continue };
            if let Ok(pid) = control.GetProcessId() {
                if pid != 0 {
                    out.push(pid);
                }
            }
        }
    }
    out
}

#[cfg(not(windows))]
fn session_pids(_device_id: &str) -> Vec<u32> {
    Vec::new()
}

/// Where the audio of one process goes right now.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Routing {
    /// The process has a session on the virtual cable.
    OnCable,
    /// The process plays to another output device (name given).
    Elsewhere(String),
    /// The process has no audio session at all.
    NoAudio,
}

pub fn routing_for(pid: u32, cable_id: &str) -> Routing {
    if session_pids(cable_id).contains(&pid) {
        return Routing::OnCable;
    }
    for device in list_render_devices() {
        if device.id == cable_id {
            continue;
        }
        if session_pids(&device.id).contains(&pid) {
            return Routing::Elsewhere(device.name);
        }
    }
    Routing::NoAudio
}

#[cfg(not(windows))]
pub fn list_render_devices() -> Vec<RenderDevice> {
    Vec::new()
}

/// The cable's playback side (the device an app sends audio to).
pub fn find_cable_device() -> Option<RenderDevice> {
    let all = list_render_devices();
    all.iter()
        .find(|d| d.name.to_lowercase().contains("cable input"))
        .cloned()
        .or_else(|| all.into_iter().find(|d| d.is_virtual_cable()))
}

/// Starts a program or opens a link through the Windows shell.
#[cfg(windows)]
fn shell_execute(verb: &str, target: &str, params: Option<&str>) -> std::result::Result<(), String> {
    use windows::Win32::UI::Shell::ShellExecuteW;
    use windows::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;
    let verb: Vec<u16> = verb.encode_utf16().chain(std::iter::once(0)).collect();
    let target: Vec<u16> = target.encode_utf16().chain(std::iter::once(0)).collect();
    let params: Option<Vec<u16>> = params.map(|p| p.encode_utf16().chain(std::iter::once(0)).collect());
    unsafe {
        let result = ShellExecuteW(
            None,
            PCWSTR(verb.as_ptr()),
            PCWSTR(target.as_ptr()),
            params.as_ref().map(|p| PCWSTR(p.as_ptr())).unwrap_or(PCWSTR::null()),
            PCWSTR::null(),
            SW_SHOWNORMAL,
        );
        let code = result.0 as isize;
        if code <= 32 {
            Err(format!("Windows could not start it (code {code})"))
        } else {
            Ok(())
        }
    }
}

#[cfg(not(windows))]
fn shell_execute(_verb: &str, _target: &str, _params: Option<&str>) -> std::result::Result<(), String> {
    Err("not supported on this system".into())
}

/// Runs the vendor's own setup program with an admin prompt.
pub fn install_driver_package(setup_exe: &str) -> std::result::Result<(), String> {
    shell_execute("runas", setup_exe, None)
}

/// Opens a web page in the user's browser.
pub fn open_url(url: &str) -> std::result::Result<(), String> {
    shell_execute("open", url, None)
}

/// Finds the vendor driver pack next to the app, without copying it.
pub fn find_driver_pack() -> Option<std::path::PathBuf> {
    let exe = std::env::current_exe().ok()?;
    let dir = exe.parent()?.to_path_buf();
    let direct = dir.join("VBCABLE_Setup_x64.exe");
    if direct.exists() {
        return Some(direct);
    }
    for name in ["VBCABLE_Driver_Pack", "driver", "VBCABLE_Driver_Pack46"] {
        let candidate = dir.join(name).join("VBCABLE_Setup_x64.exe");
        if candidate.exists() {
            return Some(candidate);
        }
    }
    None
}

/// Plays an 880 Hz tone through the *default* endpoint obtained with
/// GetDefaultAudioEndpoint, so a persisted per-app route applies to it.
/// Used by `--beep-default` to prove cable routing with a real stream.
#[cfg(windows)]
/// Test helper: play one sine tone through the default endpoint, with a
/// chosen frequency. Returns when `seconds` have played.
pub fn play_tone_to_default_with_freq(seconds: f32, freq: f32) -> std::result::Result<(), String> {
    play_tone_impl(seconds, freq, None, true)
}

#[cfg(windows)]
fn play_tone_impl(seconds: f32, freq: f32, device_id: Option<&str>, announce: bool) -> std::result::Result<(), String> {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let enumerator: IMMDeviceEnumerator = CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL).map_err(|e| e.to_string())?;
        let device = match device_id {
            Some(id) => {
                use windows::core::HSTRING;
                enumerator.GetDevice(&HSTRING::from(id)).map_err(|e| e.to_string())?
            }
            None => enumerator.GetDefaultAudioEndpoint(eRender, eMultimedia).map_err(|e| e.to_string())?,
        };
        if announce {
            if let Some(info) = device_info(&device) {
                println!("DEFAULT {}", info.name);
                let _ = std::io::Write::flush(&mut std::io::stdout());
            }
        }
        let client: IAudioClient = device.Activate(CLSCTX_ALL, None).map_err(|e| e.to_string())?;
        let mix = client.GetMixFormat().map_err(|e| e.to_string())?;
        let wf = *mix;
        let block = wf.nBlockAlign as usize;
        if block == 0 { return Err("bad mix format".into()); }
        client.Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 3_000_000, 0, mix, None).map_err(|e| format!("cannot open device: {e}"))?;
        let render: IAudioRenderClient = client.GetService().map_err(|e| e.to_string())?;
        let frames = client.GetBufferSize().map_err(|e| e.to_string())?;
        client.Start().map_err(|e| e.to_string())?;
        println!("TONE_READY freq={freq}");
        let _ = std::io::Write::flush(&mut std::io::stdout());
        let channels = wf.nChannels.max(1) as usize;
        let rate = wf.nSamplesPerSec.max(8000) as f32;
        let is_float = wf.wBitsPerSample == 32;
        let sample = block / channels;
        let mut phase = 0f32;
        let start = std::time::Instant::now();
        while start.elapsed().as_secs_f32() < seconds {
            let padding = client.GetCurrentPadding().unwrap_or(0);
            let avail = frames.saturating_sub(padding);
            if avail == 0 { std::thread::sleep(std::time::Duration::from_millis(5)); continue; }
            let ptr = render.GetBuffer(avail).map_err(|e| e.to_string())?;
            let bytes = std::slice::from_raw_parts_mut(ptr, avail as usize * block);
            for f in 0..avail as usize {
                let value = phase.sin() * 0.45;
                phase += 2.0 * std::f32::consts::PI * freq / rate;
                if phase > 2.0 * std::f32::consts::PI { phase -= 2.0 * std::f32::consts::PI; }
                for c in 0..channels {
                    let off = f * block + c * sample;
                    if is_float { bytes[off..off+4].copy_from_slice(&value.to_le_bytes()); }
                    else { let v = (value * 32767.0) as i16; bytes[off..off+2].copy_from_slice(&v.to_le_bytes()); }
                }
            }
            render.ReleaseBuffer(avail, 0).map_err(|e| e.to_string())?;
            std::thread::sleep(std::time::Duration::from_millis(4));
        }
        let _ = client.Stop();
    }
    Ok(())
}

#[cfg(not(windows))]
pub fn play_tone_to_default_with_freq(_seconds: f32, _freq: f32) -> std::result::Result<(), String> {
    Err("not supported on this system".into())
}

pub fn play_tone_to_default(seconds: f32) -> std::result::Result<(), String> {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let enumerator: IMMDeviceEnumerator =
            CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL).map_err(|e| e.to_string())?;
        let device = enumerator
            .GetDefaultAudioEndpoint(eRender, eMultimedia)
            .map_err(|e| e.to_string())?;
        let info = device_info(&device);
        if let Some(info) = info {
            println!("DEFAULT {}", info.name);
            std::io::Write::flush(&mut std::io::stdout()).ok();
        }
        let device_id = device.GetId().map_err(|e| e.to_string())?;
        drop(device_id);
        let client: IAudioClient = device.Activate(CLSCTX_ALL, None).map_err(|e| e.to_string())?;
        let mix = client.GetMixFormat().map_err(|e| e.to_string())?;
        let wf = *mix;
        let block = wf.nBlockAlign as usize;
        if block == 0 {
            return Err("bad mix format".into());
        }
        client
            .Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 3_000_000, 0, mix, None)
            .map_err(|e| format!("cannot open device: {e}"))?;
        let render: IAudioRenderClient = client.GetService().map_err(|e| e.to_string())?;
        let frames = client.GetBufferSize().map_err(|e| e.to_string())?;
        client.Start().map_err(|e| e.to_string())?;
        println!("BEEP_READY");
        std::io::Write::flush(&mut std::io::stdout()).ok();
        let channels = wf.nChannels.max(1) as usize;
        let rate = wf.nSamplesPerSec.max(8000) as f32;
        let is_float = wf.wBitsPerSample == 32;
        let sample = block / channels;
        let mut phase = 0f32;
        let start = std::time::Instant::now();
        while start.elapsed().as_secs_f32() < seconds {
            let padding = client.GetCurrentPadding().unwrap_or(0);
            let avail = frames.saturating_sub(padding);
            if avail == 0 {
                std::thread::sleep(std::time::Duration::from_millis(5));
                continue;
            }
            let ptr = render.GetBuffer(avail).map_err(|e| e.to_string())?;
            let bytes = std::slice::from_raw_parts_mut(ptr, avail as usize * block);
            for f in 0..avail as usize {
                let value = phase.sin() * 0.45;
                phase += 2.0 * std::f32::consts::PI * 880.0 / rate;
                if phase > std::f32::consts::TAU {
                    phase -= std::f32::consts::TAU;
                }
                for c in 0..channels {
                    let off = f * block + c * sample;
                    if is_float {
                        bytes[off..off + 4].copy_from_slice(&value.to_le_bytes());
                    } else {
                        let v = (value * 32767.0) as i16;
                        bytes[off..off + 2].copy_from_slice(&v.to_le_bytes());
                    }
                }
            }
            render.ReleaseBuffer(avail, 0).map_err(|e| e.to_string())?;
            std::thread::sleep(std::time::Duration::from_millis(4));
        }
        let _ = client.Stop();
    }
    Ok(())
}

/// Test helper: play an 880 Hz tone into one output device (the cable).
#[cfg(windows)]
pub fn play_tone_to_device(device_id: &str, seconds: f32) -> std::result::Result<(), String> {
    use windows::core::HSTRING;
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let enumerator: IMMDeviceEnumerator =
            CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL).map_err(|e| e.to_string())?;
        let device = enumerator
            .GetDevice(&HSTRING::from(device_id))
            .map_err(|e| e.to_string())?;
        let client: IAudioClient = device.Activate(CLSCTX_ALL, None).map_err(|e| e.to_string())?;
        let mix = client.GetMixFormat().map_err(|e| e.to_string())?;
        let wf = *mix;
        let block = wf.nBlockAlign as usize;
        if block == 0 {
            return Err("bad mix format".into());
        }
        client
            .Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 3_000_000, 0, mix, None)
            .map_err(|e| format!("cannot open device: {e}"))?;
        let render: IAudioRenderClient = client.GetService().map_err(|e| e.to_string())?;
        let frames = client.GetBufferSize().map_err(|e| e.to_string())?;
        client.Start().map_err(|e| e.to_string())?;

        let channels = wf.nChannels.max(1) as usize;
        let rate = wf.nSamplesPerSec.max(8000) as f32;
        let is_float = wf.wBitsPerSample == 32;
        let sample = block / channels;
        let mut phase = 0f32;
        let start = std::time::Instant::now();
        while start.elapsed().as_secs_f32() < seconds {
            let padding = client.GetCurrentPadding().unwrap_or(0);
            let avail = frames.saturating_sub(padding);
            if avail == 0 {
                std::thread::sleep(std::time::Duration::from_millis(5));
                continue;
            }
            let ptr = render.GetBuffer(avail).map_err(|e| e.to_string())?;
            let bytes = std::slice::from_raw_parts_mut(ptr, avail as usize * block);
            for f in 0..avail as usize {
                let value = phase.sin() * 0.45;
                phase += 2.0 * std::f32::consts::PI * 880.0 / rate;
                if phase > std::f32::consts::TAU {
                    phase -= std::f32::consts::TAU;
                }
                for c in 0..channels {
                    let off = f * block + c * sample;
                    if is_float {
                        bytes[off..off + 4].copy_from_slice(&value.to_le_bytes());
                    } else {
                        let v = (value * 32767.0) as i16;
                        bytes[off..off + 2].copy_from_slice(&v.to_le_bytes());
                    }
                }
            }
            render.ReleaseBuffer(avail, 0).map_err(|e| e.to_string())?;
            std::thread::sleep(std::time::Duration::from_millis(4));
        }
        let _ = client.Stop();
    }
    Ok(())
}

/// Keeps one recorded window maximized while it is recorded.
///
/// Engage: save the placement, then maximize the window on the
/// monitor it is on now. While running, if the window is no longer
/// maximized — restored, or resized by an outside `SetWindowPos`
/// while staying "zoomed" — send `SW_RESTORE` then `SW_MAXIMIZE`.
/// `SW_MAXIMIZE` alone does nothing on an already-maximized window
/// (measured), so the toggle is what puts the right maximized
/// rectangle back, on whatever monitor the window is on now. No
/// monitor or rectangle math is needed here: Windows knows that
/// rectangle, and the capture/pipe path copes with any frame size
/// in between.
///
/// The watcher only acts on a settled rectangle (two reads 30 ms
/// apart agree), so it does not fight a drag or resize in progress.
/// After any successful re-maximize, the settled rectangle becomes
/// the new expected one, so a legitimate move to another monitor —
/// where Windows itself re-maximizes at the new size — is adopted,
/// not fought.
///
/// A minimized window is left alone; the minimize lock owns that.
/// On release the saved placement is put back, so the window returns
/// to the size, monitor, and minimized/maximized state it had when
/// recording started.
pub struct MaximizeGuard {
    hwnd: isize,
    original: WINDOWPLACEMENT,
    stop: std::sync::Arc<std::sync::atomic::AtomicBool>,
    thread: Option<std::thread::JoinHandle<()>>,
}

#[cfg(windows)]
fn window_rect(handle: HWND) -> Option<RECT> {
    let mut rect = RECT::default();
    unsafe { GetWindowRect(handle, &mut rect) }.ok()?;
    Some(rect)
}

#[cfg(windows)]
fn rects_close(a: &RECT, b: &RECT) -> bool {
    let tol = 8;
    (a.left - b.left).abs() <= tol
        && (a.top - b.top).abs() <= tol
        && (a.right - b.right).abs() <= tol
        && (a.bottom - b.bottom).abs() <= tol
}

/// The settled window rectangle: two reads a short time apart that
/// agree. A drag or shell resize moves between reads, so `None`
/// means "still moving, do nothing".
#[cfg(windows)]
fn rect_settled(handle: HWND) -> Option<RECT> {
    let first = window_rect(handle)?;
    std::thread::sleep(std::time::Duration::from_millis(30));
    let second = window_rect(handle)?;
    if rects_close(&first, &second) {
        Some(second)
    } else {
        None
    }
}

/// Maximizes `handle` the reliable way and waits briefly for it.
/// `SW_RESTORE` first matters when the window is already (wrongly)
/// maximized: `SW_MAXIMIZE` alone is then a no-op. Returns true when
/// the window is zoomed afterwards.
#[cfg(windows)]
fn remaximize(handle: HWND) -> bool {
    unsafe {
        let _ = ShowWindowAsync(handle, SW_RESTORE);
        let _ = ShowWindowAsync(handle, SW_MAXIMIZE);
    }
    let deadline = std::time::Instant::now() + std::time::Duration::from_millis(300);
    while std::time::Instant::now() < deadline {
        let done = unsafe { IsZoomed(handle) }.as_bool()
            && !unsafe { IsIconic(handle) }.as_bool();
        if done {
            return true;
        }
        std::thread::sleep(std::time::Duration::from_millis(5));
    }
    unsafe { IsZoomed(handle) }.as_bool()
}

impl MaximizeGuard {
    /// Maximizes `hwnd` and starts guarding it. Returns `None` when
    /// the window is gone, so a closed or reused handle is never
    /// maximized.
    pub fn engage(hwnd: isize) -> Option<Self> {
        #[cfg(windows)]
        {
            let handle = HWND(hwnd as *mut core::ffi::c_void);
            if hwnd == 0 || !unsafe { IsWindow(handle) }.as_bool() {
                return None;
            }
            let mut original = WINDOWPLACEMENT {
                length: std::mem::size_of::<WINDOWPLACEMENT>() as u32,
                ..Default::default()
            };
            if unsafe { GetWindowPlacement(handle, &mut original) }.is_err() {
                return None;
            }
            // A window that refuses to maximize (fixed size, own
            // policy) is still recorded: the watcher keeps asking at
            // a slow rate and the capture/pipe path copes with any size.
            let _ = remaximize(handle);
            if !unsafe { IsWindow(handle) }.as_bool() {
                return None;
            }
            let mut expected = rect_settled(handle);
            let stop = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
            let thread_stop = stop.clone();
            let watch_hwnd = hwnd;
            let thread = std::thread::spawn(move || {
                use std::sync::atomic::Ordering;
                let handle = HWND(watch_hwnd as *mut core::ffi::c_void);
                let mut last_try = std::time::Instant::now();
                while !thread_stop.load(Ordering::Relaxed) {
                    std::thread::sleep(std::time::Duration::from_millis(25));
                    if thread_stop.load(Ordering::Relaxed) {
                        break;
                    }
                    if !unsafe { IsWindow(handle) }.as_bool() {
                        break;
                    }
                    if unsafe { IsIconic(handle) }.as_bool() {
                        continue;
                    }
                    let zoomed = unsafe { IsZoomed(handle) }.as_bool();
                    let cur = match rect_settled(handle) {
                        Some(r) => r,
                        None => continue,
                    };
                    if !zoomed {
                        // Restored by the user or the app.
                        if last_try.elapsed() >= std::time::Duration::from_millis(500) {
                            last_try = std::time::Instant::now();
                            if remaximize(handle) {
                                if let Some(r) = rect_settled(handle) {
                                    expected = Some(r);
                                }
                            }
                        }
                        continue;
                    }
                    match expected {
                        None => {
                            expected = Some(cur);
                        }
                        Some(exp) if rects_close(&cur, &exp) => {}
                        Some(_) => {
                            // Zoomed but settled at a different size:
                            // an outside resize, or Windows put the
                            // window maximized on a new monitor. The
                            // toggle fixes the first case and is a
                            // no-op on the second (Windows already put
                            // it right, so the landed rectangle is the
                            // new expected one either way).
                            if last_try.elapsed() >= std::time::Duration::from_millis(500) {
                                last_try = std::time::Instant::now();
                                if remaximize(handle) {
                                    if let Some(r) = rect_settled(handle) {
                                        expected = Some(r);
                                    }
                                }
                            }
                        }
                    }
                }
            });
            Some(Self {
                hwnd,
                original,
                stop,
                thread: Some(thread),
            })
        }
        #[cfg(not(windows))]
        {
            let _ = hwnd;
            None
        }
    }

    /// Stops the watcher and puts the original placement back.
    pub fn release(&mut self) {
        use std::sync::atomic::Ordering;
        self.stop.store(true, Ordering::Relaxed);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
        #[cfg(windows)]
        {
            let handle = HWND(self.hwnd as *mut core::ffi::c_void);
            if unsafe { IsWindow(handle) }.as_bool() {
                let _ = unsafe { SetWindowPlacement(handle, &self.original) };
            }
        }
    }
}

impl Drop for MaximizeGuard {
    fn drop(&mut self) {
        self.release();
    }
}

/// Keeps one recorded window from staying minimized.
///
/// Windows stops composing the frames of a minimized window, so WGC
/// window capture gets no new frames while the window is minimized and
/// the recording freezes on its last frame. While a window recording
/// runs (and the user opted in), this guard:
/// 1. strips `WS_MINIMIZEBOX` from the window style, so its minimize
///    button is removed and the usual minimize commands do nothing;
/// 2. watches `IsIconic` on a short poll, and if the window still gets
///    minimized (taskbar thumbnail, `Win+Down`, `ShowWindow(SW_MINIMIZE)`,
///    the app itself), restores it with `SW_SHOWNOACTIVATE` — shown
///    without taking focus — and pushes it behind other windows.
///
/// On release the original style comes back, but only when the window
/// actually had a minimize box; a window that never had one keeps the
/// style it already had.
pub struct MinimizeLock {
    hwnd: isize,
    original_style: isize,
    stop: std::sync::Arc<std::sync::atomic::AtomicBool>,
    thread: Option<std::thread::JoinHandle<()>>,
}

fn set_window_style(hwnd: HWND, style: isize) {
    unsafe {
        SetWindowLongPtrW(hwnd, GWL_STYLE, style);
        let _ = SetWindowPos(
            hwnd,
            HWND(std::ptr::null_mut()),
            0,
            0,
            0,
            0,
            SWP_NOZORDER | SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
        );
    }
}

impl MinimizeLock {
    /// Engages the lock on `hwnd`. Returns `None` when the window is
    /// gone, so a closed or reused handle never gets a lock.
    pub fn engage(hwnd: isize) -> Option<Self> {
        #[cfg(windows)]
        {
            let handle = HWND(hwnd as *mut core::ffi::c_void);
            if hwnd == 0 || !unsafe { IsWindow(handle) }.as_bool() {
                return None;
            }
            let original_style = unsafe { GetWindowLongPtrW(handle, GWL_STYLE) };
            set_window_style(handle, original_style & !(WS_MINIMIZEBOX.0 as isize));
            let stop = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
            let thread_stop = stop.clone();
            // The raw handle crosses threads by value only; every use
            // stays a `Send`-free Win32 call on the numeric id.
            let watch_hwnd = hwnd;
            let thread = std::thread::spawn(move || {
                use std::sync::atomic::Ordering;
                let handle = HWND(watch_hwnd as *mut core::ffi::c_void);
                while !thread_stop.load(Ordering::Relaxed) {
                    std::thread::sleep(std::time::Duration::from_millis(15));
                    if thread_stop.load(Ordering::Relaxed) {
                        break;
                    }
                    if !unsafe { IsWindow(handle) }.as_bool() {
                        break;
                    }
                    if unsafe { IsIconic(handle) }.as_bool() {
                        // Bottom first, then show without focus, in one
                        // pass: the window never pops to the front.
                        let bottom = unsafe {
                            SetWindowPos(
                                handle,
                                HWND_BOTTOM,
                                0,
                                0,
                                0,
                                0,
                                SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
                            )
                        };
                        let _ = bottom;
                        unsafe {
                            ShowWindowAsync(handle, SW_SHOWNOACTIVATE);
                        }
                        let bottom2 = unsafe {
                            SetWindowPos(
                                handle,
                                HWND_BOTTOM,
                                0,
                                0,
                                0,
                                0,
                                SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
                            )
                        };
                        let _ = bottom2;
                    }
                }
            });
            Some(Self {
                hwnd,
                original_style,
                stop,
                thread: Some(thread),
            })
        }
        #[cfg(not(windows))]
        {
            let _ = hwnd;
            None
        }
    }

    /// Stops the watcher and puts the original window style back.
    pub fn release(&mut self) {
        use std::sync::atomic::Ordering;
        self.stop.store(true, Ordering::Relaxed);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
        #[cfg(windows)]
        {
            if self.original_style & (WS_MINIMIZEBOX.0 as isize) != 0 {
                let handle = HWND(self.hwnd as *mut core::ffi::c_void);
                if unsafe { IsWindow(handle) }.as_bool() {
                    set_window_style(handle, self.original_style);
                }
            }
        }
    }
}

impl Drop for MinimizeLock {
    fn drop(&mut self) {
        self.release();
    }
}

/// Mutes the default output and restores the previous state on drop.
pub struct OutputMuteGuard {
    #[cfg(windows)]
    was_muted: bool,
}

#[cfg(windows)]
fn with_default_output<R>(f: impl FnOnce(&IMMDevice) -> Result<R>) -> Result<R> {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let enumerator: IMMDeviceEnumerator = CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
        let device = enumerator.GetDefaultAudioEndpoint(eRender, eMultimedia)?;
        f(&device)
    }
}

impl OutputMuteGuard {
    pub fn mute() -> Option<Self> {
        #[cfg(windows)]
        {
            let was = with_default_output(|device| unsafe {
                let volume: IAudioEndpointVolume = device.Activate(CLSCTX_ALL, None)?;
                Ok(volume.GetMute()?.as_bool())
            })
            .ok()?;
            with_default_output(|device| unsafe {
                let volume: IAudioEndpointVolume = device.Activate(CLSCTX_ALL, None)?;
                volume.SetMute(true, std::ptr::null())?;
                Ok(())
            })
            .ok()?;
            Some(Self { was_muted: was })
        }
        #[cfg(not(windows))]
        {
            None
        }
    }

    pub fn restore(&self) {
        #[cfg(windows)]
        {
            if !self.was_muted {
                let _ = with_default_output(|device| unsafe {
                    let volume: IAudioEndpointVolume = device.Activate(CLSCTX_ALL, None)?;
                    volume.SetMute(false, std::ptr::null())?;
                    Ok(())
                });
            }
        }
    }
}

impl Drop for OutputMuteGuard {
    fn drop(&mut self) {
        self.restore();
    }
}

// ---------------------------------------------------------------------------
// Per-app output routing through Windows.Media.Internal.AudioPolicyConfig.
//
// This is the same (undocumented but widely used) interface that the
// Volume Mixer and EarTrumpet use to store a preferred output device per
// process. Setting it for the target app's processes makes Windows send
// that app's audio to the virtual cable, while every other app keeps the
// system default output. Passing a null device id clears the stored
// value, which returns the app to the system default.
//
// The interface only exists on Windows 10 1709 and later. The calls run
// on a short-lived worker thread with its own COM apartment.
// ---------------------------------------------------------------------------

#[cfg(windows)]
#[repr(C)]
struct SimpleGuid {
    d1: u32,
    d2: u16,
    d3: u16,
    d4: [u8; 8],
}

#[cfg(windows)]
mod combase {
    use std::ffi::c_void;
    extern "system" {
        pub fn RoInitialize(init_type: u32) -> i32;
        pub fn RoUninitialize();
        pub fn RoGetActivationFactory(class_id: *mut c_void, iid: *const super::SimpleGuid, factory: *mut *mut c_void) -> i32;
        pub fn WindowsCreateString(source: *const u16, length: u32, value: *mut *mut c_void) -> i32;
        pub fn WindowsDeleteString(value: *mut c_void) -> i32;
        pub fn WindowsGetStringRawBuffer(value: *mut c_void, length: *mut u32) -> *const u16;
    }
}

#[cfg(windows)]
const POLICY_CLASS: &str = "Windows.Media.Internal.AudioPolicyConfig";

/// Vtable slot of SetPersistedDefaultAudioEndpoint in the policy factory.
#[cfg(windows)]
const SLOT_SET_ENDPOINT: usize = 25;
/// Vtable slot of GetPersistedDefaultAudioEndpoint in the policy factory.
#[cfg(windows)]
const SLOT_GET_ENDPOINT: usize = 26;

#[cfg(windows)]
unsafe fn factory_guids() -> [SimpleGuid; 2] {
    [
        // Windows 10 1709+ / Windows 11 layout.
        SimpleGuid {
            d1: 0xab3d4648,
            d2: 0xe242,
            d3: 0x459f,
            d4: [0xb0, 0x2f, 0x54, 0x1c, 0x70, 0x30, 0x63, 0x24],
        },
        // Older Windows 10 layout (same method order).
        SimpleGuid {
            d1: 0x2a59116d,
            d2: 0x6c4f,
            d3: 0x45e0,
            d4: [0xa7, 0x4f, 0x70, 0x7e, 0x3f, 0xef, 0x92, 0x58],
        },
    ]
}

#[cfg(windows)]
unsafe fn create_hstring(text: &str) -> std::result::Result<*mut std::ffi::c_void, String> {
    let wide: Vec<u16> = text.encode_utf16().collect();
    let mut out: *mut std::ffi::c_void = std::ptr::null_mut();
    let hr = unsafe { combase::WindowsCreateString(wide.as_ptr(), wide.len() as u32, &mut out) };
    if hr != 0 {
        return Err(format!("cannot create text value (0x{hr:08X})"));
    }
    Ok(out)
}

#[cfg(windows)]
unsafe fn hstring_to_string(value: *mut std::ffi::c_void) -> String {
    unsafe {
        let mut len: u32 = 0;
        let ptr = combase::WindowsGetStringRawBuffer(value, &mut len);
        if ptr.is_null() || len == 0 {
            return String::new();
        }
        String::from_utf16_lossy(std::slice::from_raw_parts(ptr, len as usize))
    }
}

#[cfg(windows)]
unsafe fn vtable_fn<T>(factory: *mut std::ffi::c_void, slot: usize) -> T {
    unsafe {
        let vtable = *(factory as *const *const usize);
        let f = *vtable.add(slot);
        std::mem::transmute_copy(&f)
    }
}

#[cfg(windows)]
fn policy_set(factory: *mut std::ffi::c_void, pid: u32, role: i32, device: *mut std::ffi::c_void) -> i32 {
    unsafe {
        type SetFn = unsafe extern "system" fn(
            *mut std::ffi::c_void,
            u32,
            i32,
            i32,
            *mut std::ffi::c_void,
        ) -> i32;
        let f: SetFn = vtable_fn(factory, SLOT_SET_ENDPOINT);
        // flow 0 = eRender (output)
        f(factory, pid, 0, role, device)
    }
}

#[cfg(windows)]
fn policy_get(factory: *mut std::ffi::c_void, pid: u32, role: i32) -> (i32, String) {
    unsafe {
        type GetFn = unsafe extern "system" fn(
            *mut std::ffi::c_void,
            u32,
            i32,
            i32,
            *mut *mut std::ffi::c_void,
        ) -> i32;
        let f: GetFn = vtable_fn(factory, SLOT_GET_ENDPOINT);
        let mut out: *mut std::ffi::c_void = std::ptr::null_mut();
        let hr = f(factory, pid, 0, role, &mut out);
        let text = if out.is_null() {
            String::new()
        } else {
            let s = hstring_to_string(out);
            let _ = combase::WindowsDeleteString(out);
            s
        };
        (hr, text)
    }
}

/// Runs one policy operation on a worker thread with its own apartment.
#[cfg(windows)]
fn with_policy_factory<R: Send + 'static>(
    op: impl FnOnce(*mut std::ffi::c_void) -> std::result::Result<R, String> + Send + 'static,
) -> std::result::Result<R, String> {
    std::thread::spawn(move || -> std::result::Result<R, String> {
        unsafe {
            let hr = combase::RoInitialize(1); // RO_INIT_MULTITHREADED
            let owned = hr >= 0;
            let result = (|| {
                let name = create_hstring(POLICY_CLASS)?;
                let mut factory: *mut std::ffi::c_void = std::ptr::null_mut();
                for guid in factory_guids() {
                    let hr = combase::RoGetActivationFactory(name, &guid, &mut factory);
                    if hr == 0 && !factory.is_null() {
                        break;
                    }
                    factory = std::ptr::null_mut();
                }
                let _ = combase::WindowsDeleteString(name);
                if factory.is_null() {
                    return Err("Windows audio policy interface is not available on this system".into());
                }
                let r = op(factory);
                // Release the factory (IUnknown slot 2).
                type ReleaseFn = unsafe extern "system" fn(*mut std::ffi::c_void) -> u32;
                let release: ReleaseFn = vtable_fn(factory, 2);
                release(factory);
                r
            })();
            if owned {
                combase::RoUninitialize();
            }
            result
        }
    })
    .join()
    .map_err(|_| "audio routing thread failed".to_string())?
}

const MMDEVAPI_TOKEN: &str = r"\\?\SWD#MMDEVAPI#";
const AUDIO_RENDER_SUFFIX: &str = "#{e6327cad-dcec-4949-ae8a-991e976a79d2}";

/// Converts an MMDevice endpoint id to the stored (`SWD`) form.
fn mm_to_persisted(mm_id: &str) -> String {
    if mm_id.to_lowercase().starts_with(&MMDEVAPI_TOKEN.to_lowercase()) {
        return mm_id.to_string();
    }
    format!("{MMDEVAPI_TOKEN}{mm_id}{AUDIO_RENDER_SUFFIX}")
}

/// Converts a stored endpoint value back to an MMDevice endpoint id.
fn persisted_to_mm(raw: &str) -> Option<String> {
    let mut s = raw.trim();
    if s.is_empty() {
        return None;
    }
    // Windows may return the token with two leading backslashes
    // (`\\\\?\\SWD#MMDEVAPI#`) or one (`\\?\\SWD#MMDEVAPI#`); strip either.
    for token in [r"\\\\?\SWD#MMDEVAPI#", MMDEVAPI_TOKEN] {
        if s.len() >= token.len() && s[..token.len()].eq_ignore_ascii_case(token) {
            s = &s[token.len()..];
            break;
        }
    }
    if let Some(i) = s.rfind("#{") {
        s = &s[..i];
    }
    if s.is_empty() {
        None
    } else {
        Some(s.to_string())
    }
}

/// Stored persisted device values, keyed by PID, for diagnostics.
#[cfg(windows)]
pub fn persisted_output_device_debug(pid: u32) -> (Option<String>, Option<String>) {
    let out = with_policy_factory(move |factory| {
        let mut factory2 = factory;
        let mut read = |role| {
            let f = factory2;
            let (hr, text) = policy_get(f, pid, role);
            (hr, text)
        };
        let (_h1, t1) = read(1);
        let (_h0, t0) = read(0);
        Ok((t1, t0))
    });
    match out {
        Ok((a, b)) => (persisted_to_mm(&a), persisted_to_mm(&b)),
        Err(_) => (None, None),
    }
}

/// The stored preferred output device of one process, if any.
/// Returns an MMDevice endpoint id; `None` means "system default".
pub fn persisted_output_device(pid: u32) -> Option<String> {
    #[cfg(windows)]
    {
        let (m, _c) = persisted_output_device_debug(pid);
        m
    }
    #[cfg(not(windows))]
    {
        let _ = pid;
        None
    }
}

/// Debug string for one policy call: HRESULT and resulting device (if any).
pub fn policy_set_debug(pids: &[u32], device_id: Option<&str>, role: i32) -> Vec<String> {
    #[cfg(windows)]
    {
        let pids: Vec<u32> = pids.to_vec();
        let device: Option<String> = device_id.map(str::to_string);
        let out = with_policy_factory(move |factory| unsafe {
            let mut lines = Vec::new();
            let value = match &device {
                Some(id) => create_hstring(&mm_to_persisted(id))?,
                None => std::ptr::null_mut(),
            };
            for pid in &pids {
                let hr = policy_set(factory, *pid, role, value);
                let lines_push = format!("pid={pid} hr=0x{hr:08X}");
                lines.push(lines_push);
            }
            if !value.is_null() {
                let _ = combase::WindowsDeleteString(value);
            }
            Ok(lines)
        });
        out.unwrap_or_default()
    }
    #[cfg(not(windows))]
    {
        let _ = (pids, device_id, role);
        Vec::new()
    }
}

/// Stores (or clears, with `None`) the preferred output device of processes.
/// Applies to the console, multimedia and communications roles, like the
/// Volume Mixer (EarTrumpet sets console and multimedia; communications
/// is set too so chat-style audio follows the same route).
pub fn set_output_device(pids: &[u32], device_id: Option<&str>) -> std::result::Result<(), String> {
    #[cfg(windows)]
    {
        let pids: Vec<u32> = pids.to_vec();
        let device: Option<String> = device_id.map(str::to_string);
        with_policy_factory(move |factory| unsafe {
            let value = match &device {
                Some(id) => create_hstring(&mm_to_persisted(id))?,
                None => std::ptr::null_mut(),
            };
            let mut first_err: Option<i32> = None;
            let mut any_ok = false;
            for pid in &pids {
                // role 0 = eConsole, 1 = eMultimedia, 2 = eCommunications
                for role in [0i32, 1i32, 2i32] {
                    let hr = policy_set(factory, *pid, role, value);
                    if hr == 0 {
                        any_ok = true;
                    } else if first_err.is_none() {
                        first_err = Some(hr);
                    }
                }
            }
            if !value.is_null() {
                let _ = combase::WindowsDeleteString(value);
            }
            // Processes without an audio session reject the call
            // (0x80070057); the routing still counts when another process
            // with the same name accepted it (browser/player helpers).
            match (any_ok, first_err) {
                (true, _) => Ok(()),
                (false, Some(hr)) => Err(format!(
                    "Windows did not accept the output change (0x{hr:08X})"
                )),
                (false, None) => Ok(()),
            }
        })
    }
    #[cfg(not(windows))]
    {
        let _ = (pids, device_id);
        Err("not supported on this system".into())
    }
}

/// Every running process id that shares the image name of `pid`
/// (a browser or player often uses helper processes for its audio).
pub fn process_pids_with_same_name(pid: u32) -> Vec<u32> {
    #[cfg(windows)]
    {
        let mut out = vec![pid];
        let name = process_name(pid);
        if name.is_empty() {
            return out;
        }
        let mut cmd = std::process::Command::new("C:\\Windows\\System32\\tasklist.exe");
        cmd.args(["/FO", "CSV", "/NH"])
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::null());
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
        }
        if let Ok(output) = cmd.output() {
            let text = String::from_utf8_lossy(&output.stdout);
            for line in text.lines() {
                let mut fields = line.split(',');
                let image = fields.next().unwrap_or("").trim().trim_matches('"');
                let id_text = fields.next().unwrap_or("").trim().trim_matches('"');
                if image.eq_ignore_ascii_case(&name) {
                    if let Ok(other) = id_text.parse::<u32>() {
                        if !out.contains(&other) {
                            out.push(other);
                        }
                    }
                }
            }
        }
        out
    }
    #[cfg(not(windows))]
    {
        vec![pid]
    }
}

#[cfg(test)]
mod tests {
    use super::is_shell_utility;

    #[test]
    fn shell_utilities_are_blocked() {
        for name in ["cmd.exe", "PowerShell.EXE", "pwsh.exe", "WindowsTerminal.exe", "conhost.exe"] {
            assert!(is_shell_utility(name), "{name} should be blocked");
        }
    }

    #[test]
    fn normal_apps_are_not_blocked() {
        for name in ["notepad.exe", "Code.exe", "chrome.exe", ""] {
            assert!(!is_shell_utility(name), "{name} should be offered");
        }
    }
}


#[cfg(test)]
#[cfg(windows)]
mod minimize_lock_tests {
    use super::MinimizeLock;
    use windows::Win32::Foundation::{HINSTANCE, HWND, LPARAM, LRESULT, WPARAM};
    use windows::Win32::UI::WindowsAndMessaging::*;
    use windows::core::PCWSTR;

    unsafe extern "system" fn dummy_proc(
        hwnd: HWND,
        msg: u32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        unsafe { DefWindowProcW(hwnd, msg, wparam, lparam) }
    }

    #[test]
    fn lock_restores_minimized_window_and_style() {
        unsafe {
            let class_name: Vec<u16> =
                "SilentRecorderMinimizeLockTest\0".encode_utf16().collect();
            let wc = WNDCLASSW {
                style: CS_HREDRAW | CS_VREDRAW,
                lpfnWndProc: Some(dummy_proc),
                cbClsExtra: 0,
                cbWndExtra: 0,
                hInstance: HINSTANCE(std::ptr::null_mut()),
                hIcon: std::mem::zeroed(),
                hCursor: std::mem::zeroed(),
                hbrBackground: std::mem::zeroed(),
                lpszMenuName: PCWSTR::null(),
                lpszClassName: PCWSTR(class_name.as_ptr()),
            };
            let _ = RegisterClassW(&wc);
            let title: Vec<u16> = "lock test\0".encode_utf16().collect();
            let hwnd = match CreateWindowExW(
                WINDOW_EX_STYLE(0),
                PCWSTR(class_name.as_ptr()),
                PCWSTR(title.as_ptr()),
                WS_OVERLAPPEDWINDOW,
                100,
                100,
                400,
                300,
                None,
                None,
                None,
                None,
            ) {
                Ok(h) => h,
                Err(e) => panic!("test window creation failed: {e:?}"),
            };
            let _ = ShowWindow(hwnd, SW_SHOW);

            let had_min_box =
                GetWindowLongPtrW(hwnd, GWL_STYLE) & (WS_MINIMIZEBOX.0 as isize) != 0;
            assert!(had_min_box, "test window should start with a minimize box");

            let mut lock =
                MinimizeLock::engage(hwnd.0 as isize).expect("lock should engage");
            let locked_style = GetWindowLongPtrW(hwnd, GWL_STYLE);
            assert_eq!(
                locked_style & (WS_MINIMIZEBOX.0 as isize),
                0,
                "minimize box should be stripped while locked"
            );

            let _ = ShowWindow(hwnd, SW_MINIMIZE);
            // ShowWindowAsync posts to the owning thread's queue, so the
            // test thread must pump messages while the watcher runs.
            // A real target app already has its own message loop.
            let deadline = std::time::Instant::now() + std::time::Duration::from_millis(400);
            while std::time::Instant::now() < deadline {
                let mut msg = MSG::default();
                while unsafe { PeekMessageW(&mut msg, None, 0, 0, PM_REMOVE) }.as_bool() {
                    unsafe {
                        let _ = TranslateMessage(&msg);
                        DispatchMessageW(&msg);
                    }
                }
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
            let stayed_minimized = IsIconic(hwnd).as_bool();

            lock.release();
            let restored = GetWindowLongPtrW(hwnd, GWL_STYLE);
            let _ = DestroyWindow(hwnd);
            assert!(
                !stayed_minimized,
                "window stayed minimized while locked"
            );
            assert_ne!(
                restored & (WS_MINIMIZEBOX.0 as isize),
                0,
                "minimize box should come back on release"
            );
        }
    }
}

#[cfg(test)]
mod routing_tests {
    use super::{mm_to_persisted, persisted_to_mm};

    #[test]
    fn stored_form_round_trip() {
        let mm = "{0.0.0.00000000}.{12345678-1234-1234-1234-123456789abc}";
        let stored = mm_to_persisted(mm);
        assert!(stored.starts_with(r"\\?\SWD#MMDEVAPI#"), "unexpected stored form: {stored}");
        assert!(stored.ends_with("}"));
        assert!(stored.ends_with("{e6327cad-dcec-4949-ae8a-991e976a79d2}"));
        assert_eq!(persisted_to_mm(&stored).as_deref(), Some(mm));
    }

    #[test]
    fn empty_stored_value_means_default() {
        assert_eq!(persisted_to_mm(""), None);
        assert_eq!(persisted_to_mm("   "), None);
    }
}
