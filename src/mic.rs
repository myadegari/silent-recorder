//! Default microphone capture through WASAPI (shared mode).
//!
//! The capture runs on its own thread with its own COM apartment. Raw
//! packets keep the device's own mix format (usually 32-bit float); the
//! bytes go to a named pipe, and ffmpeg resamples and mixes them with the
//! app audio stream.

/// Mix format of the default microphone, described for ffmpeg's raw
/// audio input options.
#[derive(Clone, Copy, Debug)]
pub struct MicFormat {
    pub sample_rate: u32,
    pub channels: u16,
    /// ffmpeg raw sample format name: "f32le", "s16le" or "s32le".
    pub sample_fmt: &'static str,
}

#[cfg(windows)]
mod imp {
    use super::MicFormat;
    use std::ffi::c_void;
    use std::io::Write;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::{Arc, Mutex};
    use std::time::Duration;
    use windows::core::*;
    use windows::Win32::Media::Audio::Endpoints::*;
    use windows::Win32::Media::Audio::*;
    use windows::Win32::System::Com::*;

    fn report(error: &Arc<Mutex<Option<String>>>, msg: String) {
        if let Ok(mut g) = error.lock() {
            if g.is_none() {
                *g = Some(msg);
            }
        }
    }

    /// Opens the default capture endpoint and returns its audio client
    /// together with the mix format pointer (freed by the caller).
    unsafe fn open_client() -> Result<(IAudioClient, *mut WAVEFORMATEX), String> {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let enumerator: IMMDeviceEnumerator =
            CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)
                .map_err(|e| format!("audio device list: {e}"))?;
        let device = enumerator
            .GetDefaultAudioEndpoint(eCapture, eConsole)
            .map_err(|e| format!("no microphone found: {e}"))?;
        let client: IAudioClient = device
            .Activate(CLSCTX_ALL, None)
            .map_err(|e| format!("microphone open failed: {e}"))?;
        let mix = client
            .GetMixFormat()
            .map_err(|e| format!("microphone format: {e}"))?;
        Ok((client, mix))
    }

    /// Reads sample rate, channels and sample format from a mix format.
    /// For WAVE_FORMAT_EXTENSIBLE the real format tag is the first field
    /// of SubFormat (after WAVEFORMATEX's 18 bytes, 2 bytes of samples
    /// and 4 bytes of channel mask).
    unsafe fn format_from(mix: *const WAVEFORMATEX) -> Result<MicFormat, String> {
        let wf = &*mix;
        let tag = wf.wFormatTag;
        let bits = wf.wBitsPerSample;
        let sub = if tag == 0xFFFE {
            *((mix as *const u8).add(24) as *const u16)
        } else {
            tag
        };
        let sample_fmt = match (sub, bits) {
            (3, 32) => "f32le",
            (1, 16) => "s16le",
            (1, 32) => "s32le",
            _ => {
                return Err(format!(
                    "unsupported microphone format (tag {tag}, {bits} bits)"
                ))
            }
        };
        Ok(MicFormat {
            sample_rate: wf.nSamplesPerSec.max(1),
            channels: wf.nChannels.max(1),
            sample_fmt,
        })
    }

    pub fn default_format() -> Result<MicFormat, String> {
        unsafe {
            let (client, mix) = open_client()?;
            let result = format_from(mix);
            CoTaskMemFree(Some(mix as *const c_void));
            drop(client);
            result
        }
    }

    pub fn spawn_capture(
        pipe_file: std::fs::File,
        stop: Arc<AtomicBool>,
        error: Arc<Mutex<Option<String>>>,
    ) -> std::thread::JoinHandle<()> {
        std::thread::spawn(move || unsafe {
            let (client, mix) = match open_client() {
                Ok(v) => v,
                Err(e) => {
                    report(&error, e);
                    return;
                }
            };
            let result = run_capture(&client, mix, pipe_file, &stop);
            CoTaskMemFree(Some(mix as *const c_void));
            let _ = client.Stop();
            if let Err(e) = result {
                report(&error, e);
            }
        })
    }

    unsafe fn run_capture(
        client: &IAudioClient,
        mix: *mut WAVEFORMATEX,
        pipe_file: std::fs::File,
        stop: &Arc<AtomicBool>,
    ) -> Result<(), String> {
        let block = (*mix).nBlockAlign as usize;
        if block == 0 {
            return Err("bad microphone format".into());
        }
        client
            .Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 10_000_000, 0, mix, None)
            .map_err(|e| format!("microphone init failed: {e}"))?;
        let capture: IAudioCaptureClient = client
            .GetService()
            .map_err(|e| format!("microphone capture service: {e}"))?;
        client
            .Start()
            .map_err(|e| format!("microphone start failed: {e}"))?;
        let mut out = std::io::BufWriter::new(pipe_file);
        let silence = vec![0u8; 48_000 * 8];
        while !stop.load(Ordering::Relaxed) {
            let mut packet = 0u32;
            capture
                .GetNextPacketSize(&mut packet)
                .map_err(|e| format!("microphone read failed: {e}"))?;
            if packet == 0 {
                std::thread::sleep(Duration::from_millis(5));
                continue;
            }
            let mut data: *mut c_void = std::ptr::null_mut();
            let mut frames = 0u32;
            let mut flags = 0u32;
            capture
                .GetBuffer(&mut data, &mut frames, &mut flags, None, None)
                .map_err(|e| format!("microphone buffer failed: {e}"))?;
            let bytes = frames as usize * block;
            let silent = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0 || data.is_null();
            let written = if silent {
                let mut left = bytes;
                let mut ok = Ok(());
                while left > 0 {
                    let n = left.min(silence.len());
                    ok = out.write_all(&silence[..n]);
                    if ok.is_err() {
                        break;
                    }
                    left -= n;
                }
                ok
            } else {
                out.write_all(std::slice::from_raw_parts(data as *const u8, bytes))
            };
            let _ = capture.ReleaseBuffer(frames);
            if written.is_err() || out.flush().is_err() {
                break;
            }
        }
        Ok(())
    }
}

#[cfg(windows)]
pub use imp::{default_format, spawn_capture};

/// Mix format of the default microphone.
#[cfg(not(windows))]
pub fn default_format() -> Result<MicFormat, String> {
    Err("microphone capture is only available on Windows".into())
}

/// Captures the default microphone into `pipe_file` until `stop` is set.
#[cfg(not(windows))]
pub fn spawn_capture(
    _pipe_file: std::fs::File,
    _stop: std::sync::Arc<std::sync::atomic::AtomicBool>,
    _error: std::sync::Arc<std::sync::Mutex<Option<String>>>,
) -> std::thread::JoinHandle<()> {
    std::thread::spawn(|| {})
}
