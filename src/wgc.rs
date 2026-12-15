//! Windows.Graphics.Capture: frames taken directly from the window's own
//! composited output, not from the screen pixels.
//!
//! Because capture follows the window object, minimizing, moving or
//! covering the window does not change what is recorded: the recorded
//! picture keeps the window's own size and content. This is the same
//! mechanism Xbox Game Bar and OBS window capture use.
//!
//! The same session code captures the primary monitor (`CreateForMonitor`)
//! for the "whole screen" source.
//!
//! The capture runs on its own thread with its own COM apartment. Frames
//! are delivered as packed BGRA rows (top-down) through a callback.

#[cfg(windows)]
use std::sync::atomic::{AtomicBool, Ordering};
#[cfg(windows)]
use std::sync::Arc;
#[cfg(windows)]
use std::time::{Duration, Instant};

#[cfg(windows)]
use windows::core::*;
#[cfg(windows)]
use windows::Win32::Foundation::*;
#[cfg(windows)]
use windows::Win32::Graphics::Direct3D::*;
#[cfg(windows)]
use windows::Win32::Graphics::Direct3D11::*;
#[cfg(windows)]
use windows::Win32::Graphics::Dxgi::*;
#[cfg(windows)]
use windows::Win32::Graphics::Dxgi::Common::DXGI_SAMPLE_DESC;
#[cfg(windows)]
use windows::Win32::System::WinRT::Direct3D11::{CreateDirect3D11DeviceFromDXGIDevice, IDirect3DDxgiInterfaceAccess};
#[cfg(windows)]
use windows::Win32::System::WinRT::Graphics::Capture::IGraphicsCaptureItemInterop;
#[cfg(windows)]
use windows::Win32::System::WinRT::{RoInitialize, RoUninitialize, RO_INIT_MULTITHREADED};
#[cfg(windows)]
use windows::Win32::Foundation::HWND;
use windows::Win32::Graphics::Gdi::{MonitorFromPoint, MONITOR_DEFAULTTOPRIMARY};
#[cfg(windows)]
use windows::Graphics::Capture::{Direct3D11CaptureFrame, Direct3D11CaptureFramePool, GraphicsCaptureItem};
#[cfg(windows)]
use windows::Graphics::DirectX::Direct3D11::{IDirect3DDevice, IDirect3DSurface};
#[cfg(windows)]
use windows::Graphics::DirectX::DirectXPixelFormat;


/// One captured frame: packed BGRA, top row first.
#[cfg(windows)]
pub struct CapturedFrame {
    pub width: u32,
    pub height: u32,
    /// RGBA order per pixel is B,G,R,A in memory (BGRA output).
    pub bgra: Vec<u8>,
}

/// Handle to a running capture. Dropping the flag stops the thread.
pub struct CaptureHandle {
    stop: Arc<AtomicBool>,
    thread: Option<std::thread::JoinHandle<()>>,
    pub width: u32,
    pub height: u32,
}

impl CaptureHandle {
    pub fn stop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

impl Drop for CaptureHandle {
    fn drop(&mut self) {
        self.stop();
    }
}

/// What WGC should capture.
#[cfg(windows)]
enum CaptureTarget {
    /// HWND cast to a raw pointer integer so the enum is Send; only the
    /// capture thread dereferences it.
    Window(isize),
    PrimaryMonitor,
}

/// Starts capture of one window by HWND. Returns the handle once the
/// first frame size is known (size comes from the capture item).
#[cfg(windows)]
pub fn start_capture<F>(
    hwnd_raw: isize,
    draw_cursor: bool,
    fps: u32,
    on_frame: F,
) -> std::result::Result<CaptureHandle, String>
where
    F: FnMut(CapturedFrame) + Send + 'static,
{
    start_with_target(
        CaptureTarget::Window(hwnd_raw),
        draw_cursor,
        fps,
        on_frame,
    )
}

/// Starts capture of the primary monitor (the "whole screen" source).
/// An explicit Flutter message (no fresh frame) is not used: the OS
/// captures the whole desktop, so nothing here depends on a window.
#[cfg(windows)]
pub fn start_monitor_capture<F>(
    draw_cursor: bool,
    fps: u32,
    on_frame: F,
) -> std::result::Result<CaptureHandle, String>
where
    F: FnMut(CapturedFrame) + Send + 'static,
{
    start_with_target(CaptureTarget::PrimaryMonitor, draw_cursor, fps, on_frame)
}

#[cfg(windows)]
fn start_with_target<F>(
    target: CaptureTarget,
    draw_cursor: bool,
    fps: u32,
    on_frame: F,
) -> std::result::Result<CaptureHandle, String>
where
    F: FnMut(CapturedFrame) + Send + 'static,
{
    let stop = Arc::new(AtomicBool::new(false));
    let (ready_tx, ready_rx) = std::sync::mpsc::sync_channel::<std::result::Result<(u32, u32), String>>(1);
    let stop_thread = stop.clone();

    let thread = std::thread::spawn(move || {
        let _ = capture_loop(target, draw_cursor, fps, stop_thread, ready_tx, on_frame);
    });

    match ready_rx.recv_timeout(Duration::from_secs(10)) {
        Ok(Ok((w, h))) => Ok(CaptureHandle {
            stop,
            thread: Some(thread),
            width: w,
            height: h,
        }),
        Ok(Err(e)) => Err(e),
        Err(_) => Err("capture did not start in time".into()),
    }
}

#[cfg(not(windows))]
pub fn start_capture<F>(_hwnd: isize, _draw_cursor: bool, _fps: u32, _on_frame: F) -> std::result::Result<CaptureHandle, String>
where
    F: FnMut(CapturedFrame) + Send + 'static,
{
    Err("window capture is only available on Windows".into())
}

#[cfg(not(windows))]
pub fn start_monitor_capture<F>(_draw_cursor: bool, _fps: u32, _on_frame: F) -> std::result::Result<CaptureHandle, String>
where
    F: FnMut(CapturedFrame) + Send + 'static,
{
    Err("screen capture is only available on Windows".into())
}

#[cfg(windows)]
fn capture_loop<F>(
    target: CaptureTarget,
    draw_cursor: bool,
    fps: u32,
    stop: Arc<AtomicBool>,
    ready: std::sync::mpsc::SyncSender<std::result::Result<(u32, u32), String>>,
    mut on_frame: F,
) -> std::result::Result<(), String>
where
    F: FnMut(CapturedFrame) + Send + 'static,
{
    unsafe {
        RoInitialize(RO_INIT_MULTITHREADED)
            .map_err(|e| format!("RoInitialize failed: {e}"))?;

        let result = run_capture(target, draw_cursor, fps, &stop, &ready, &mut on_frame);
        let _ = RoUninitialize();
        result
    }
}

#[cfg(windows)]
unsafe fn run_capture<F>(
    target: CaptureTarget,
    draw_cursor: bool,
    fps: u32,
    stop: &AtomicBool,
    ready: &std::sync::mpsc::SyncSender<std::result::Result<(u32, u32), String>>,
    on_frame: &mut F,
) -> std::result::Result<(), String>
where
    F: FnMut(CapturedFrame) + Send + 'static,
{
    unsafe {
        // 1. D3D11 device with BGRA support (required by WGC).
        let mut d3d_device: Option<ID3D11Device> = None;
        let mut d3d_context: Option<ID3D11DeviceContext> = None;
        D3D11CreateDevice(
            None,
            D3D_DRIVER_TYPE_HARDWARE,
            HMODULE(std::ptr::null_mut()),
            D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            Some(&[D3D_FEATURE_LEVEL_11_0]),
            D3D11_SDK_VERSION,
            Some(&mut d3d_device),
            None,
            Some(&mut d3d_context),
        )
        .map_err(|e| format!("D3D11CreateDevice failed: {e}"))?;
        let d3d_device = d3d_device.ok_or("D3D11CreateDevice returned no device")?;
        let d3d_context = d3d_context.ok_or("D3D11CreateDevice returned no context")?;

        let dxgi_device: IDXGIDevice = d3d_device
            .cast()
            .map_err(|e| format!("ID3D11Device to IDXGIDevice failed: {e}"))?;
        let inspectable = CreateDirect3D11DeviceFromDXGIDevice(&dxgi_device)
            .map_err(|e| format!("CreateDirect3D11DeviceFromDXGIDevice failed: {e}"))?;
        let direct3d_device: IDirect3DDevice = inspectable
            .cast()
            .map_err(|e| format!("to IDirect3DDevice failed: {e}"))?;

        // 2. Capture item for this exact window (or the primary monitor).
        let factory = factory::<GraphicsCaptureItem, IGraphicsCaptureItemInterop>()
            .map_err(|e| format!("capture item factory failed: {e}"))?;
        let item: GraphicsCaptureItem = match target {
            CaptureTarget::Window(hwnd_raw) => factory
                .CreateForWindow(HWND(hwnd_raw as *mut _))
                .map_err(|e| format!("CreateForWindow failed: {e}"))?,
            CaptureTarget::PrimaryMonitor => {
                let monitor = MonitorFromPoint(
                    POINT { x: 0, y: 0 },
                    MONITOR_DEFAULTTOPRIMARY,
                );
                factory
                    .CreateForMonitor(monitor)
                    .map_err(|e| format!("CreateForMonitor failed: {e}"))?
            }
        };
        let size: windows::Graphics::SizeInt32 = item.Size().map_err(|e| format!("capture size failed: {e}"))?;
        if size.Width <= 0 || size.Height <= 0 {
            return Err("the capture source has no picture".into());
        }
        let (cap_w, cap_h) = (size.Width as u32, size.Height as u32);
        let _ = ready.send(Ok((cap_w, cap_h)));

        // 3. Free-threaded pool: FrameArrived is not needed, we poll.
        let pool = Direct3D11CaptureFramePool::CreateFreeThreaded(
            &direct3d_device,
            DirectXPixelFormat::B8G8R8A8UIntNormalized,
            2,
            size,
        )
        .map_err(|e| format!("frame pool failed: {e}"))?;
        let session = pool
            .CreateCaptureSession(&item)
            .map_err(|e| format!("capture session failed: {e}"))?;
        let _ = session.SetIsBorderRequired(false);
        let _ = session.SetIsCursorCaptureEnabled(draw_cursor);
        session
            .StartCapture()
            .map_err(|e| format!("StartCapture failed: {e}"))?;

        // 4. Poll frames until stopped. New frames are forwarded as they
        //    arrive; when the window is static the last frame is re-sent at
        //    the target rate so the output keeps a steady timeline.
        //
        // Resize handling: the pool texture keeps the capture-start size
        // until it is recreated, while the frame's ContentSize reports the
        // real, current window size (measured: texture stays
        // 1920x1032 while ContentSize becomes 684x434 after a shrink).
        // Reading only the texture would copy the stale large surface:
        // the fresh picture at top-left and garbage or stretched pixels
        // beyond it. Two defences, both needed:
        //  a. Crop each frame to its ContentSize before handing it on, so
        //     the downstream fixed-size fit sees the true size and the
        //     valid picture only.
        //  b. Recreate the pool at a new ContentSize once it has settled
        //     (300 ms), so the texture size matches again and the ride
        //     back to the full size is exact. The frame pulled in the
        //     same pass as the recreate is dropped (see below).
        // Growing past the pool size also reports the smaller ContentSize
        // until the recreate, because WGC cannot write beyond the pool
        // surface; the crop keeps that clipped picture clean (no mosaic),
        // and the recreate then restores the full window.
        let interval = Duration::from_secs_f64(1.0 / f64::from(fps.max(1)));
        let mut last: Option<CapturedFrame> = None;
        let mut last_sent = Instant::now();
        let mut deadline = Instant::now() + Duration::from_secs(10);
        let mut pool_size = (cap_w, cap_h);
        let mut pending_size: Option<(u32, u32)> = None;
        let mut pending_since: Option<Instant> = None;
        while !stop.load(Ordering::Relaxed) {
            match pool.TryGetNextFrame() {
                Ok(frame) => {
                    deadline = Instant::now() + Duration::from_secs(10);
                    let content_size = frame.ContentSize().ok().and_then(|s| {
                        if s.Width > 0 && s.Height > 0 {
                            Some((s.Width as u32, s.Height as u32))
                        } else {
                            None
                        }
                    });
                    // Recreate the pool once a new ContentSize has
                    // settled (300 ms without flipping). Recreation swaps
                    // the pool surfaces under the frame just pulled, so
                    // that frame is dropped and the next frames arrive
                    // at the new size. Every frame is still cropped to
                    // ContentSize below, so recreation is a recovery to
                    // the full new size, not the safety net.
                    match content_size {
                        Some(sz) if sz != pool_size => {
                            if pending_size != Some(sz) {
                                pending_size = Some(sz);
                                pending_since = Some(Instant::now());
                            }
                        }
                        Some(_) => {
                            pending_size = None;
                            pending_since = None;
                        }
                        None => {}
                    }
                    let mut recreated = false;
                    if let Some(sz) = pending_size {
                        if pending_since.map(|t| t.elapsed() >= Duration::from_millis(300)).unwrap_or(false) {
                            let new_size = windows::Graphics::SizeInt32 {
                                Width: sz.0 as i32,
                                Height: sz.1 as i32,
                            };
                            if pool.Recreate(&direct3d_device, DirectXPixelFormat::B8G8R8A8UIntNormalized, 2, new_size).is_ok() {
                                pool_size = sz;
                                recreated = true;
                            }
                            pending_size = None;
                            pending_since = None;
                            // The re-sent last frame may carry the cropped
                            // old size; drop it so no stale size rides on.
                            last = None;
                        }
                    }
                    // A frame pulled in the same pass as a pool recreate
                    // may reference a swapped surface; drop it. The
                    // re-sent `last` is cleared too, so no stale size
                    // rides on. Next frames arrive at the new size.
                    if recreated {
                        continue;
                    }
                    if let Ok(captured) = read_frame(&frame, &d3d_device, &d3d_context, content_size) {
                        last = Some(CapturedFrame {
                            width: captured.width,
                            height: captured.height,
                            bgra: captured.bgra.clone(),
                        });
                        last_sent = Instant::now();
                        on_frame(captured);
                    }
                }
                Err(_) => {
                    if Instant::now() > deadline {
                        break;
                    }
                    if let Some(f) = &last {
                        if last_sent.elapsed() >= interval {
                            on_frame(CapturedFrame {
                                width: f.width,
                                height: f.height,
                                bgra: f.bgra.clone(),
                            });
                            last_sent = Instant::now();
                        }
                    }
                    std::thread::sleep(Duration::from_millis(2));
                }
            }
        }
        let _ = session.Close();
        let _ = pool.Close();
        let _ = last;
        Ok(())
    }
}

/// Copies one D3D11 frame into packed BGRA rows.
///
/// `content_size` is the frame's `ContentSize()`: the real size of the
/// captured picture. The pool texture can be larger than it (the pool
/// keeps its capture-start size across a shrink) or, after a grow,
/// the texture is still the old size while the picture wants more.
/// Only pixels inside `ContentSize` are valid; the rest of the surface
/// is stale pool memory. So the copy is clamped to
/// `min(texture, content)` and the returned frame reports that clamped
/// size. Without a content size the whole texture is copied.
#[cfg(windows)]
unsafe fn read_frame(
    frame: &Direct3D11CaptureFrame,
    device: &ID3D11Device,
    context: &ID3D11DeviceContext,
    content_size: Option<(u32, u32)>,
) -> std::result::Result<CapturedFrame, String> {
    unsafe {
        let surface: IDirect3DSurface = frame
            .Surface()
            .map_err(|e| format!("frame surface failed: {e}"))?;
        let access: IDirect3DDxgiInterfaceAccess = surface
                .cast()
                .map_err(|e| format!("to DXGI interface access failed: {e}"))?;
        let texture: ID3D11Texture2D = access
            .GetInterface()
            .map_err(|e| format!("GetInterface(ID3D11Texture2D) failed: {e}"))?;

        let mut desc = D3D11_TEXTURE2D_DESC::default();
        texture.GetDesc(&mut desc);
        let tex_w = desc.Width;
        let tex_h = desc.Height;
        if tex_w == 0 || tex_h == 0 {
            return Err("empty frame".into());
        }
        let (width, height) = match content_size {
            Some((cw, ch)) => (tex_w.min(cw), tex_h.min(ch)),
            None => (tex_w, tex_h),
        };

        let mut staging_desc = desc;
        staging_desc.Usage = D3D11_USAGE_STAGING;
        staging_desc.BindFlags = 0;
        staging_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ.0 as u32;
        staging_desc.MiscFlags = 0;
        staging_desc.ArraySize = 1;
        staging_desc.MipLevels = 1;
        staging_desc.SampleDesc = DXGI_SAMPLE_DESC { Count: 1, Quality: 0 };

        let mut staging: Option<ID3D11Texture2D> = None;
        device
            .CreateTexture2D(&staging_desc, None, Some(&mut staging))
            .map_err(|e| format!("staging texture failed: {e}"))?;
        let staging = staging.ok_or("no staging texture")?;
        context.CopyResource(&staging, &texture);

        let mut mapped = D3D11_MAPPED_SUBRESOURCE::default();
        context
            .Map(&staging, 0, D3D11_MAP_READ, 0, Some(&mut mapped))
            .map_err(|e| format!("Map failed: {e}"))?;
        let stride = mapped.RowPitch as usize;
        let row_bytes = width as usize * 4;
        let mut bgra = vec![0u8; row_bytes * height as usize];
        let src = mapped.pData as *const u8;
        for row in 0..height as usize {
            std::ptr::copy_nonoverlapping(
                src.add(row * stride),
                bgra.as_mut_ptr().add(row * row_bytes),
                row_bytes,
            );
        }
        context.Unmap(&staging, 0);
        Ok(CapturedFrame {
            width,
            height,
            bgra,
        })
    }
}

/// Named pipe server side. ffmpeg connects as the client and reads raw
/// BGRA frames. One instance per recording.
#[cfg(windows)]
pub struct PipeServer {
    handle: windows::Win32::Foundation::HANDLE,
}

#[cfg(windows)]
impl PipeServer {
    pub fn create(pipe_name: &str) -> std::result::Result<Self, String> {
        use windows::core::PCWSTR;
        use windows::Win32::System::Pipes::{CreateNamedPipeW, PIPE_READMODE_BYTE, PIPE_TYPE_BYTE, PIPE_WAIT};
        use windows::Win32::Storage::FileSystem::PIPE_ACCESS_OUTBOUND;
        let wide: Vec<u16> = pipe_name.encode_utf16().chain(std::iter::once(0)).collect();
        let handle = unsafe {
            CreateNamedPipeW(
                PCWSTR(wide.as_ptr()),
                PIPE_ACCESS_OUTBOUND,
                PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
                1,
                16 * 1024 * 1024,
                0,
                0,
                None,
            )
        };
        if handle.is_invalid() || handle.0.is_null() {
            return Err(format!("cannot create video pipe {pipe_name}"));
        }
        Ok(Self { handle })
    }

    /// Waits for ffmpeg to connect (call from the writer thread).
    pub fn wait_connected(&self) -> std::result::Result<(), String> {
        use windows::Win32::System::Pipes::ConnectNamedPipe;
        unsafe {
            ConnectNamedPipe(self.handle, None)
                .map_err(|e| format!("pipe connect failed: {e}"))
        }
    }

    pub fn handle(&self) -> windows::Win32::Foundation::HANDLE {
        self.handle
    }
}

#[cfg(windows)]
impl Drop for PipeServer {
    fn drop(&mut self) {
        use windows::Win32::Foundation::CloseHandle;
        unsafe {
            let _ = CloseHandle(self.handle);
        }
    }
}
