//! Silent Recorder - pure Rust window recorder with per-app audio capture.

mod driver;
mod fa;
mod recorder;
mod win;
mod wgc;

use std::path::PathBuf;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use eframe::egui::{self, Color32, RichText};

const BG: Color32 = Color32::from_rgb(11, 15, 23);
const PANEL: Color32 = Color32::from_rgb(18, 24, 38);
const TEXT: Color32 = Color32::from_rgb(232, 238, 252);
const DIM: Color32 = Color32::from_rgb(143, 163, 196);
const ACCENT: Color32 = Color32::from_rgb(91, 140, 255);
const DANGER: Color32 = Color32::from_rgb(255, 71, 87);
const WARN: Color32 = Color32::from_rgb(255, 184, 107);
const OK: Color32 = Color32::from_rgb(46, 213, 115);

/// Right-to-left row: the first widget sits on the right edge.
/// `Align::Min` keeps the row at its natural height instead of filling the panel.
fn rtl(ui: &mut egui::Ui, add: impl FnOnce(&mut egui::Ui)) {
    ui.with_layout(egui::Layout::right_to_left(egui::Align::Min), |ui| add(ui));
}

/// Right-aligned paragraph for Persian text.
fn rtl_text(ui: &mut egui::Ui, text: impl Into<egui::WidgetText>) {
    ui.with_layout(egui::Layout::right_to_left(egui::Align::TOP), |ui| {
        ui.label(text);
    });
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum AudioMode {
    App,
    Cable,
    System,
    None,
}

impl AudioMode {
    fn key(self) -> &'static str {
        match self {
            Self::App => "app",
            Self::Cable => "cable",
            Self::System => "system",
            Self::None => "none",
        }
    }
}

/// Set by `--shot <path>`: the app saves one frame and closes.
static SHOT_PATH: std::sync::OnceLock<Option<PathBuf>> = std::sync::OnceLock::new();

struct App {
    frames: u32,
    shot_requested: bool,
    windows: Vec<win::WindowInfo>,
    selected: Option<usize>,
    quality: (u32, u32, u32),
    fps: u32,
    video_kbps: u32,
    audio_kbps: u32,
    audio_mode: AudioMode,
    mute_output: bool,
    draw_mouse: bool,
    output_dir: Option<PathBuf>,
    status: String,
    message: Option<(String, bool)>,
    rec: Option<recorder::ActiveRecording>,
    progress: recorder::Progress,
    last_file: Option<String>,
    cable: Option<win::RenderDevice>,
    routing: Option<win::Routing>,
    routing_at: Instant,
    /// True when this app set the target's output to the cable (owned route).
    routed_to_cable: bool,
    /// Output the target had before routing (restored when we unroute).
    previous_output: Option<String>,
    /// Background VB-CABLE download/install job and its last seen state key.
    driver_job: driver::SharedState,
    driver_job_key: String,
    /// The missing-driver banner was dismissed for this run of the app.
    driver_banner_dismissed: bool,
}

impl Default for App {
    fn default() -> Self {
        Self {
            frames: 0,
            shot_requested: false,
            windows: Vec::new(),
            selected: None,
            quality: (1280, 720, 720),
            fps: 30,
            video_kbps: 6000,
            audio_kbps: 160,
            audio_mode: AudioMode::App,
            mute_output: false,
            draw_mouse: true,
            output_dir: None,
            status: "آماده".to_string(),
            message: None,
            rec: None,
            progress: recorder::Progress { elapsed_secs: 0, frames: 0, size_bytes: 0 },
            last_file: None,
            cable: None,
            routing: None,
            routing_at: Instant::now()
                .checked_sub(Duration::from_secs(5))
                .unwrap_or_else(Instant::now),
            routed_to_cable: false,
            previous_output: None,
            driver_job: driver::new_shared(),
            driver_job_key: "idle".into(),
            driver_banner_dismissed: false,
        }
    }
}

impl App {
    fn new(cc: &eframe::CreationContext<'_>) -> Self {
        let mut v = egui::Visuals::dark();
        v.panel_fill = BG;
        v.window_fill = PANEL;
        v.extreme_bg_color = Color32::from_rgb(10, 15, 28);
        v.faint_bg_color = Color32::from_rgb(16, 22, 35);
        v.override_text_color = Some(TEXT);
        v.selection.bg_fill = ACCENT;
        v.widgets.inactive.bg_fill = Color32::from_rgb(20, 28, 44);
        v.widgets.hovered.bg_fill = Color32::from_rgb(30, 42, 66);
        v.widgets.active.bg_fill = Color32::from_rgb(38, 54, 86);
        cc.egui_ctx.set_visuals(v);
        install_fonts(&cc.egui_ctx);

        let mut app = Self::default();
        app.detect_devices();
        if std::env::var("SR_CABLE").is_ok() && app.cable.is_some() {
            app.audio_mode = AudioMode::Cable;
        }
        app.refresh_windows();
        app.sync_cable_routing();
        app
    }

    fn detect_devices(&mut self) {
        self.cable = win::find_cable_device();
        if self.cable.is_none() && self.audio_mode == AudioMode::Cable {
            self.audio_mode = AudioMode::App;
        }
    }

    /// Reads the background driver job and reacts when its state changes.
    fn poll_driver_job(&mut self) {
        let state = self.driver_job.lock().unwrap().clone();
        let key = state.key().to_string();
        if key == self.driver_job_key {
            return;
        }
        self.driver_job_key = key;
        match state {
            driver::JobState::Done => {
                self.detect_devices();
                self.message = Some((
                    "درایور کابل مجازی نصب شد و کابل شناسایی شد.".into(),
                    true,
                ));
            }
            driver::JobState::DoneNeedsReboot => {
                self.message = Some((
                    "نصب درایور تمام شد. برای فعال شدن کابل، ویندوز را ری‌استارت کنید."
                        .into(),
                    true,
                ));
            }
            driver::JobState::Failed(e) => {
                self.message = Some((format!("نصب درایور ناموفق بود: {e}"), false));
            }
            _ => {}
        }
    }

    fn driver_busy(&self) -> bool {
        self.driver_job.lock().unwrap().is_busy()
    }

    /// Starts the background download and install of the VB-CABLE driver.
    fn start_driver_install(&mut self) {
        if driver::start_background(self.driver_job.clone()) {
            self.driver_banner_dismissed = true;
            self.message = Some((
                "دانلود درایور کابل مجازی در پس‌زمینه شروع شد.".into(),
                true,
            ));
        }
    }

    /// Routes the selected app's processes to the virtual cable and remembers
    /// their previous output, so the app can be restored later.
    fn route_selected_to_cable(&mut self) -> bool {
        let Some(w) = self.selected_window().cloned() else { return false };
        let Some(cable) = self.cable.clone() else { return false };
        let pids = win::process_pids_with_same_name(w.pid);
        self.previous_output = win::persisted_output_device(w.pid);
        match win::set_output_device(&pids, Some(&cable.id)) {
            Ok(()) => {
                self.routed_to_cable = true;
                true
            }
            Err(e) => {
                self.message = Some((format!("تغییر خودکار خروجی نشد: {e}"), false));
                false
            }
        }
    }

    /// Returns the target app to the output it had before routing.
    fn unroute_selected(&mut self) {
        if !self.routed_to_cable {
            return;
        }
        self.routed_to_cable = false;
        let Some(w) = self.selected_window().cloned() else { return };
        let pids = win::process_pids_with_same_name(w.pid);
        let _ = win::set_output_device(&pids, self.previous_output.as_deref());
        self.previous_output = None;
    }

    /// Keeps the cable mode and the actual audio route in sync: while Cable
    /// mode is on, the target plays only into the cable; leaving the mode
    /// restores its old output.
    fn sync_cable_routing(&mut self) {
        if self.rec.is_some() {
            return;
        }
        if self.audio_mode == AudioMode::Cable && !self.routed_to_cable {
            let _ = self.route_selected_to_cable();
        } else if self.audio_mode != AudioMode::Cable && self.routed_to_cable {
            self.unroute_selected();
        }
    }


    /// Syncs routing after the selected window changed.
    fn picked_cable_target(&mut self) {
        if self.audio_mode == AudioMode::Cable {
            let _ = self.route_selected_to_cable();
        }
        self.routing_at = Instant::now().checked_sub(Duration::from_secs(10)).unwrap_or_else(Instant::now);
    }

    fn refresh_routing(&mut self) {
        self.routing_at = Instant::now();
        let cable = self.cable.clone();
        let pid = self.selected_window().map(|w| w.pid);
        self.routing = match (cable, pid) {
            (Some(cable), Some(pid)) => Some(win::routing_for(pid, &cable.id)),
            _ => None,
        };
    }

    fn refresh_windows(&mut self) {
        self.windows = win::list_windows();
        if self.windows.is_empty() {
            self.selected = None;
        } else if self.selected.map(|i| i >= self.windows.len()).unwrap_or(true) {
            self.selected = Some(0);
        }
    }

    fn selected_window(&self) -> Option<&win::WindowInfo> {
        self.selected.and_then(|i| self.windows.get(i))
    }

    fn default_output(&self) -> PathBuf {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);
        let dir = self
            .output_dir
            .clone()
            .or_else(|| std::env::var_os("USERPROFILE").map(|h| PathBuf::from(h).join("Videos").join("SilentRecorder")))
            .unwrap_or_else(|| PathBuf::from("."));
        dir.join(format!("recording-{stamp}.mp4"))
    }

    fn start(&mut self) {
        let Some(w) = self.selected_window().cloned() else {
            self.message = Some(("اول یک پنجره انتخاب کنید.".into(), false));
            return;
        };
        if self.audio_mode == AudioMode::Cable {
            let Some(cable) = self.cable.clone() else {
                self.message = Some(("کابل مجازی نصب نیست.".into(), false));
                return;
            };
            match win::routing_for(w.pid, &cable.id) {
                win::Routing::Elsewhere(name) => {
                    self.routing = Some(win::Routing::Elsewhere(name.clone()));
                    self.message = Some((
                        format!(
                            "شروع نشد: صدای این برنامه هنوز روی {name} پخش می‌شود، پس فایل بی‌صدا می‌شد. \
خروجی برنامه خودکار روی CABLE Input گذاشته شده است؛ اگر برنامه در حال پخش است، چند لحظه صبر کنید یا پخش را دوباره شروع کنید. اگر درست نشد، در Volume Mixer ویندوز خروجی آن را روی CABLE Input بگذارید."
                        ),
                        false,
                    ));
                    return;
                }
                other => self.routing = Some(other),
            }
        }
        // Fresh rectangle: the window may have moved since the list was built.
        let fresh = win::window_for_pid(w.pid).unwrap_or_else(|| w.clone());
        let settings = recorder::Settings {
            source_kind: "window".into(),
            hwnd: fresh.hwnd,
            window_title: fresh.title.clone(),
            window_x: fresh.x,
            window_y: fresh.y,
            window_w: fresh.width,
            window_h: fresh.height,
            pid: w.pid,
            width: self.quality.0,
            height: self.quality.1,
            fps: self.fps,
            video_kbps: self.video_kbps,
            audio_kbps: self.audio_kbps,
            audio_mode: self.audio_mode.key().to_string(),
            audio_device: self.cable.as_ref().map(|d| d.id.clone()).unwrap_or_default(),
            mute_output: self.mute_output,
            draw_mouse: self.draw_mouse,
            output_path: self.default_output().to_string_lossy().into_owned(),
        };
        match recorder::start(&settings) {
            Ok(rec) => {
                self.last_file = Some(rec.output_path.clone());
                self.rec = Some(rec);
                self.progress = recorder::Progress { elapsed_secs: 0, frames: 0, size_bytes: 0 };
                self.status = "در حال ضبط".into();
                self.message = None;
            }
            Err(e) => self.message = Some((format!("شروع نشد: {e}"), false)),
        }
    }

    fn stop(&mut self) {
        if let Some(mut rec) = self.rec.take() {
            match recorder::stop(&mut rec) {
                Ok(path) => {
                    self.status = "آماده".into();
                    self.message = Some((format!("ذخیره شد: {path}"), true));
                }
                Err(e) => self.message = Some((format!("توقف ناموفق: {e}"), false)),
            }
        }
    }

    /// Missing-driver warning, live download progress, or the finished state.
    fn show_driver_panel(&mut self, ui: &mut egui::Ui, recording: bool) {
        let state = self.driver_job.lock().unwrap().clone();
        let missing = self.cable.is_none();
        if missing && !self.driver_banner_dismissed && !state.is_busy() {
            ui.add_space(4.0);
            rtl_text(
                ui,
                RichText::new(fa::visual_wrapped(
                    "درایور کابل مجازی (VB-CABLE) روی این کامپیوتر نصب نیست. \
بدون آن نمی‌توان یک برنامه را از بلندگو قطع کرد و صدایش را فقط در ضبط آورد.",
                    60,
                ))
                .color(WARN),
            );
            ui.add_space(6.0);
            rtl(ui, |ui| {
                if ui
                    .add_enabled(!recording, egui::Button::new(fa::visual("دانلود و نصب درایور کابل")))
                    .clicked()
                {
                    self.start_driver_install();
                }
                if ui.button(fa::visual("بستن")).clicked() {
                    self.driver_banner_dismissed = true;
                }
            });
            ui.add_space(10.0);
            return;
        }
        if state.is_busy() {
            let (line, pct) = match &state {
                driver::JobState::Downloading { received, total } => {
                    if *total > 0 {
                        let p = (*received as f64 / *total as f64 * 100.0).clamp(0.0, 100.0);
                        (format!("در حال دانلود درایور کابل… {p:.0}٪"), Some(p as f32))
                    } else {
                        ("در حال دانلود درایور کابل…".into(), None)
                    }
                }
                driver::JobState::Extracting => ("در حال آماده‌سازی فایل‌های درایور…".into(), Some(100.0)),
                driver::JobState::LaunchingInstaller => {
                    ("در حال باز کردن نصب‌کنندهٔ درایور…".into(), Some(100.0))
                }
                driver::JobState::WaitingInstaller => (
                    "نصب‌کنندهٔ درایور باز است. نصب را تمام کنید. پنجرهٔ برنامه می‌تواند باز بماند.".into(),
                    None,
                ),
                _ => (String::new(), None),
            };
            rtl_text(ui, RichText::new(fa::visual_wrapped(&line, 60)).color(ACCENT));
            if let Some(p) = pct {
                ui.add(egui::ProgressBar::new(p / 100.0).desired_width(360.0));
            }
            ui.add_space(10.0);
            return;
        }
        if missing && self.driver_banner_dismissed {
            ui.add_space(4.0);
            rtl(ui, |ui| {
                ui.label(RichText::new(fa::visual("کابل مجازی نصب نیست.")).color(WARN));
                if ui
                    .add_enabled(!recording, egui::Button::new(fa::visual("دانلود و نصب درایور کابل")))
                    .clicked()
                {
                    self.start_driver_install();
                }
                if ui.button(fa::visual("صفحهٔ سازنده")).clicked() {
                    let _ = win::open_url(driver::DRIVER_PAGE_URL);
                }
            });
            ui.add_space(10.0);
        }
    }

    /// Saves one rendered frame when the app was started with `--shot`.
    fn take_screenshot(&mut self, ctx: &egui::Context) {
        let Some(path) = SHOT_PATH.get().and_then(|p| p.as_ref()) else { return };
        self.frames += 1;
        if !self.shot_requested {
            if self.frames >= 5 {
                self.shot_requested = true;
                ctx.send_viewport_cmd(egui::ViewportCommand::Screenshot(egui::UserData::default()));
            }
            ctx.request_repaint();
            return;
        }
        let image = ctx.input(|i| {
            i.events.iter().find_map(|e| match e {
                egui::Event::Screenshot { image, .. } => Some(image.clone()),
                _ => None,
            })
        });
        let Some(image) = image else {
            ctx.request_repaint();
            return;
        };
        let (w, h) = (image.width() as u32, image.height() as u32);
        let mut out = image::RgbaImage::new(w, h);
        for (i, px) in image.pixels.iter().enumerate() {
            if i as u32 >= w * h {
                break;
            }
            out.put_pixel(i as u32 % w, i as u32 / w, image::Rgba([px.r(), px.g(), px.b(), px.a()]));
        }
        let _ = out.save(path);
        ctx.send_viewport_cmd(egui::ViewportCommand::Close);
    }
}

impl Drop for App {
    fn drop(&mut self) {
        // Closing the app must not leave the target app on the cable.
        self.unroute_selected();
    }
}

/// Tahoma carries the joined Persian letter shapes that egui needs.
fn install_fonts(ctx: &egui::Context) {
    let mut fonts = egui::FontDefinitions::default();
    let mut bytes = std::fs::read("C:/Windows/Fonts/tahoma.ttf").ok();
    if bytes.is_none() {
        bytes = std::fs::read("C:/Windows/Fonts/arial.ttf").ok();
    }
    let Some(bytes) = bytes else { return };
    fonts
        .font_data
        .insert("persian".to_owned(), std::sync::Arc::new(egui::FontData::from_owned(bytes)));
    for family in [egui::FontFamily::Proportional, egui::FontFamily::Monospace] {
        fonts.families.entry(family).or_default().insert(0, "persian".to_owned());
    }
    ctx.set_fonts(fonts);
}

fn fmt_time(secs: u64) -> String {
    format!("{:02}:{:02}:{:02}", secs / 3600, (secs % 3600) / 60, secs % 60)
}

fn fmt_size(bytes: u64) -> String {
    let mb = bytes as f64 / 1_048_576.0;
    if mb >= 1024.0 {
        format!("{:.2} GB", mb / 1024.0)
    } else {
        format!("{mb:.1} MB")
    }
}

impl eframe::App for App {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        if self.rec.is_some() {
            if let Some(rec) = &self.rec {
                self.progress = rec.progress();
            }
            ctx.request_repaint_after(Duration::from_millis(250));
        }
        self.take_screenshot(ctx);
        self.poll_driver_job();
        let recording = self.rec.is_some();
        if !recording
            && self.audio_mode == AudioMode::Cable
            && self.cable.is_some()
            && self.routing_at.elapsed() > Duration::from_secs(2)
        {
            self.refresh_routing();
            ctx.request_repaint_after(Duration::from_secs(2));
        }

        egui::TopBottomPanel::top("header").show(ctx, |ui| {
            ui.add_space(10.0);
            rtl(ui, |ui| {
                ui.label(RichText::new("SR").size(20.0).strong().color(ACCENT));
                ui.add_space(6.0);
                ui.label(RichText::new(fa::visual("ضبط‌کنندهٔ بی‌صدا")).size(19.0).strong());
                ui.label(RichText::new(fa::visual("پنجره + صدای مجزای برنامه")).size(12.0).color(DIM));
                let (dot, label) = if recording { (DANGER, "در حال ضبط") } else { (OK, "آماده") };
                ui.label(RichText::new(fa::visual(&format!("● {label}"))).color(dot).strong());
            });
            ui.add_space(10.0);
        });

        egui::SidePanel::right("windows")
            .resizable(true)
            .default_width(330.0)
            .show(ctx, |ui| {
                ui.add_space(10.0);
                rtl(ui, |ui| {
                    ui.label(RichText::new(fa::visual("پنجره‌های باز")).size(11.0).color(DIM).strong());
                    if ui.add_enabled(!recording, egui::Button::new(fa::visual("تازه‌سازی"))).clicked() {
                        self.refresh_windows();
                    }
                });
                ui.add_space(6.0);
                egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
                    if self.windows.is_empty() {
                        rtl_text(
                            ui,
                            RichText::new(fa::visual_wrapped("پنجره‌ای پیدا نشد. برنامه را باز کنید و تازه‌سازی را بزنید.", 28))
                                .color(DIM),
                        );
                    }
                    let mut clicked: Option<usize> = None;
                    for (i, w) in self.windows.iter().enumerate() {
                        let picked = self.selected == Some(i);
                        let text = fa::visual(&format!("{}\n{}", w.title, w.subtitle()));
                        let resp = ui.add_enabled(
                            !recording,
                            egui::Button::new(RichText::new(text).size(13.0))
                                .fill(if picked { Color32::from_rgb(28, 42, 70) } else { PANEL })
                                .min_size(egui::vec2(ui.available_width(), 46.0)),
                        );
                        if resp.clicked() {
                            clicked = Some(i);
                        }
                        ui.add_space(4.0);
                    }
                    if let Some(i) = clicked {
                        // A new target must not inherit the old target's route.
                        self.unroute_selected();
                        self.selected = Some(i);
                        self.picked_cable_target();
                    }
                });
            });

        egui::CentralPanel::default().show(ctx, |ui| {
            ui.add_space(12.0);

            rtl(ui, |ui| {
                ui.label(RichText::new(fa::visual("کیفیت")).color(DIM));
                for (label, w, h, p) in
                    [("480p", 854, 480, 480), ("720p", 1280, 720, 720), ("1080p", 1920, 1080, 1080)]
                {
                    let picked = self.quality.2 == p;
                    let btn = egui::Button::new(RichText::new(label).strong())
                        .fill(if picked { ACCENT } else { Color32::from_rgb(20, 28, 44) });
                    if ui.add_enabled(!recording, btn).clicked() {
                        self.quality = (w, h, p);
                    }
                }
            });
            ui.add_space(10.0);

            rtl(ui, |ui| {
                ui.label(RichText::new(fa::visual("نرخ فریم")).color(DIM));
                ui.add_enabled(!recording, egui::Slider::new(&mut self.fps, 15..=60).suffix(" fps"));
            });
            ui.add_space(6.0);

            rtl(ui, |ui| {
                ui.label(RichText::new(fa::visual("بیت‌ریت ویدیو")).color(DIM));
                ui.add_enabled(
                    !recording,
                    egui::Slider::new(&mut self.video_kbps, 500..=30000)
                        .step_by(250.0)
                        .suffix(" kbps"),
                );
            });
            ui.add_space(6.0);

            rtl(ui, |ui| {
                ui.label(RichText::new(fa::visual("صدا")).color(DIM));
                let has_cable = self.cable.is_some();
        // Cable mode owns the target's output; leaving it restores the old one.
        let previous_mode = self.audio_mode;
        ui.add_enabled_ui(!recording, |ui| {
            ui.selectable_value(&mut self.audio_mode, AudioMode::None, fa::visual("بدون صدا"));
            ui.selectable_value(&mut self.audio_mode, AudioMode::System, fa::visual("کل سیستم"));
            if has_cable {
                ui.selectable_value(&mut self.audio_mode, AudioMode::Cable, fa::visual("کابل مجازی"));
            } else {
                ui.add_enabled(
                    false,
                    egui::SelectableLabel::new(false, fa::visual("کابل مجازی (نصب نیست)")),
                );
            }
            ui.selectable_value(&mut self.audio_mode, AudioMode::App, fa::visual("فقط همین برنامه"));
        });
        if self.audio_mode != previous_mode {
            self.sync_cable_routing();
            self.routing_at = Instant::now().checked_sub(Duration::from_secs(10)).unwrap_or_else(Instant::now);
        }
            });
            ui.add_space(6.0);

            rtl(ui, |ui| {
                ui.label(RichText::new(fa::visual("بیت‌ریت صدا")).color(DIM));
                ui.add_enabled(
                    !recording,
                    egui::Slider::new(&mut self.audio_kbps, 64..=320).step_by(32.0).suffix(" kbps"),
                );
            });
            ui.add_space(6.0);

            rtl(ui, |ui| {
                ui.label(RichText::new(fa::visual("نشانگر ماوس")).color(DIM));
                ui.add_enabled(
                    !recording,
                    egui::Checkbox::new(&mut self.draw_mouse, fa::visual("در ضبط دیده شود")),
                );
            });
            ui.add_space(6.0);

            rtl(ui, |ui| {
                ui.label(RichText::new(fa::visual("خروجی")).color(DIM));
                if ui.add_enabled(!recording, egui::Button::new(fa::visual("انتخاب…"))).clicked() {
                    if let Some(d) = rfd::FileDialog::new().pick_folder() {
                        self.output_dir = Some(d);
                    }
                }
                let dir = self
                    .output_dir
                    .clone()
                    .or_else(|| {
                        std::env::var_os("USERPROFILE")
                            .map(|h| PathBuf::from(h).join("Videos").join("SilentRecorder"))
                    })
                    .unwrap_or_else(|| PathBuf::from("."));
                ui.label(RichText::new(dir.display().to_string()).color(DIM).small());
            });

            ui.add_space(16.0);
            ui.separator();
            ui.add_space(12.0);
            self.show_driver_panel(ui, recording);

            rtl_text(
                ui,
                RichText::new(fa::visual("صدای برنامهٔ هدف")).size(11.0).color(DIM).strong(),
            );
            ui.add_space(6.0);

            if self.audio_mode == AudioMode::Cable {
                rtl_text(
                    ui,
                    RichText::new(fa::visual_wrapped(
                        "حالت کابل. با انتخاب این حالت، خروجی برنامهٔ انتخاب‌شده خودکار روی کابل مجازی گذاشته می‌شود. \
فقط همان برنامه بی‌صدا می‌شود؛ بقیهٔ برنامه‌ها روی بلندگو می‌مانند. \
اگر برنامه در حال پخش باشد، ممکن است صدای فعلی تا شروع پخش بعدی روی بلندگو بماند؛ پخش را متوقف و دوباره شروع کنید. \
وقتی حالت دیگری را انتخاب کنید یا برنامه را عوض کنید، خروجی قبلی برنامه برمی‌گردد.",
                        60,
                    ))
                    .color(TEXT),
                );
                if let Some(cable) = &self.cable {
                    ui.add_space(4.0);
                    rtl_text(
                        ui,
                        RichText::new(fa::visual_wrapped(&format!("شناسایی شد: {}", cable.name), 60))
                            .color(DIM)
                            .small(),
                    );
                }
                ui.add_space(4.0);
                match &self.routing {
                    Some(win::Routing::OnCable) => rtl_text(
                        ui,
                        RichText::new(fa::visual_wrapped("بررسی: صدای برنامه روی CABLE Input است. درست است.", 60))
                            .color(OK)
                            .small(),
                    ),
                    Some(win::Routing::Elsewhere(name)) => rtl_text(
                        ui,
                        RichText::new(fa::visual_wrapped(&format!(
                            "هشدار: صدای برنامه هنوز روی {name} پخش می‌شود. صدایش در ضبط نخواهد بود. \
خروجی آن باید خودکار روی CABLE Input گذاشته شده باشد؛ اگر برنامه در حال پخش است، دوباره «کابل مجازی» را انتخاب کنید."
                        ), 60))
                        .color(WARN)
                        .small(),
                    ),
                    _ => rtl_text(
                        ui,
                        RichText::new(fa::visual_wrapped(
                            "بررسی: هنوز صدایی از این برنامه نیامده. چیزی در آن پخش کنید تا مسیر بررسی شود.",
                            60,
                        ))
                        .color(DIM)
                        .small(),
                    ),
                }
            } else {
                rtl_text(
                    ui,
                    RichText::new(fa::visual_wrapped(
                        "صدا فقط از برنامهٔ انتخاب‌شده گرفته می‌شود. بقیهٔ برنامه‌ها در ضبط نیستند.",
                        60,
                    ))
                    .color(TEXT),
                );
                ui.add_space(4.0);
                if self.cable.is_some() {
                    rtl_text(
                        ui,
                        RichText::new(fa::visual_wrapped(
                            "برای بی‌صدا کردن خود برنامه، بالا «کابل مجازی» را انتخاب کنید. بدون آن، ویندوز صدا را \
قطع نمی‌کند. کلید «قطع کل خروجی» گزینهٔ جداست.",
                            60,
                        ))
                        .color(WARN)
                        .small(),
                    );
                } else {
                    rtl_text(
                        ui,
                        RichText::new(fa::visual_wrapped(
                            "ویندوز بدون دستگاه صدای مجازی نمی‌تواند یک برنامه را از بلندگو قطع کند. \
درایور VB-CABLE را نصب کنید تا این گزینه را داشته باشید.",
                            60,
                        ))
                        .color(WARN)
                        .small(),
                    );
                    ui.add_space(6.0);
                    rtl(ui, |ui| {
                        if ui
                            .add_enabled(!self.driver_busy(), egui::Button::new(fa::visual("دانلود و نصب خودکار درایور")))
                            .clicked()
                        {
                            self.start_driver_install();
                        }
                        if ui.button(fa::visual("نصب دستی…")).clicked() {
                            let picked = win::find_driver_pack().or_else(|| {
                                rfd::FileDialog::new()
                                    .set_title("VBCABLE_Setup_x64.exe")
                                    .add_filter("VB-CABLE setup", &["exe"])
                                    .pick_file()
                            });
                            let Some(setup) = picked else { return };
                            match win::install_driver_package(&setup.to_string_lossy()) {
                                Ok(()) => {
                                    self.message = Some((
                                        "نصب درایور شروع شد. تمامش کنید، ویندوز را ری‌استارت کنید و بعد «تشخیص دوباره» را بزنید."
                                            .into(),
                                        true,
                                    ));
                                }
                                Err(e) => self.message = Some((e, false)),
                            }
                        }
                        if ui.button(fa::visual("تشخیص دوباره")).clicked() {
                            self.detect_devices();
                            if self.cable.is_some() {
                                self.message = Some(("کابل مجازی پیدا شد.".into(), true));
                            } else {
                                self.message = Some((
                                    "کابل مجازی هنوز پیدا نشد. بعد از نصب درایور ویندوز را ری‌استارت کنید."
                                        .into(),
                                    false,
                                ));
                            }
                        }
                        if ui.button(fa::visual("صفحهٔ سازنده")).clicked() {
                            if let Err(e) = win::open_url("https://vb-audio.com/Cable/") {
                                self.message = Some((e, false));
                            }
                        }
                    });
                }
            }

            ui.add_space(8.0);
            rtl(ui, |ui| {
                ui.add_enabled(
                    !recording && self.audio_mode != AudioMode::None && self.audio_mode != AudioMode::Cable,
                    egui::Checkbox::new(
                        &mut self.mute_output,
                        fa::visual("قطع کل خروجی سیستم هنگام ضبط (صدا در فایل می‌ماند)"),
                    ),
                );
            });

            ui.add_space(18.0);
            rtl(ui, |ui| {
                let label = if recording { "■  توقف ضبط" } else { "●  شروع ضبط" };
                let color = if recording { Color32::from_rgb(122, 43, 54) } else { DANGER };
                let btn = egui::Button::new(
                    RichText::new(fa::visual(label)).size(16.0).strong().color(Color32::WHITE),
                )
                .fill(color)
                .min_size(egui::vec2(200.0, 46.0));
                if ui.add(btn).clicked() {
                    if recording {
                        self.stop();
                    } else {
                        self.start();
                    }
                }
                ui.label(
                    RichText::new(fmt_time(self.progress.elapsed_secs))
                        .size(24.0)
                        .monospace()
                        .strong(),
                );
                if recording {
                    ui.label(
                        RichText::new(format!(
                            "{} frames  ·  {}",
                            self.progress.frames,
                            fmt_size(self.progress.size_bytes)
                        ))
                        .color(DIM),
                    );
                }
            });

            if let Some((msg, ok)) = &self.message {
                ui.add_space(10.0);
                rtl_text(
                    ui,
                    RichText::new(fa::visual_wrapped(msg, 60)).color(if *ok { OK } else { DANGER }),
                );
            }
            if let Some(file) = &self.last_file {
                ui.add_space(6.0);
                rtl_text(ui, RichText::new(file).color(DIM).small());
            }

            ui.add_space(12.0);
            ui.separator();
            ui.add_space(6.0);
            rtl_text(
                ui,
                RichText::new("H.264 · MP4 · AAC · WGC · egui").color(DIM).small(),
            );
        });
    }
}

/// Headless path used to verify the engine from the command line:
/// `silent-recorder --test-record <pid> <secs> <out.mp4> [window title]`
fn run_headless(args: &[String]) -> i32 {
    let pid: u32 = args.get(2).and_then(|v| v.parse().ok()).unwrap_or(0);
    let secs: u64 = args.get(3).and_then(|v| v.parse().ok()).unwrap_or(5);
    let out = args.get(4).cloned().unwrap_or_else(|| "test.mp4".into());
    let title = args.get(5).cloned().unwrap_or_default();
    let background = std::env::var("SR_BACKGROUND").is_ok();
    let cable = std::env::var("SR_AUDIO").map(|v| v == "cable").unwrap_or(false);
    let audio_device = if cable {
        win::find_cable_device().map(|d| d.id).unwrap_or_default()
    } else {
        String::new()
    };

    // An empty title means screen mode: the primary monitor is captured
    // directly with WGC and no window (hence no hwnd) is needed.
    let (sw, sh) = win::screen_size();
    let (wx, wy, ww, wh) = match (pid != 0)
        .then(|| win::window_for_pid(pid))
        .flatten()
    {
        Some(w) if !title.is_empty() => (w.x, w.y, w.width, w.height),
        _ => (0, 0, sw, sh),
    };
    let settings = recorder::Settings {
        source_kind: if title.is_empty() { "screen".into() } else { "window".into() },
        hwnd: if title.is_empty() {
            0
        } else {
            match (pid != 0).then(|| win::window_for_pid(pid)).flatten().map(|w| w.hwnd) {
                Some(h) => h,
                None => 0,
            }
        },
        window_title: title.clone(),
        window_x: wx,
        window_y: wy,
        window_w: ww,
        window_h: wh,
        pid,
        width: 1280,
        height: 720,
        fps: 30,
        video_kbps: 6000,
        audio_kbps: 160,
        audio_mode: if cable {
            "cable".into()
        } else if pid == 0 || title.is_empty() {
            // Screen mode has no single-program audio.
            "system".into()
        } else {
            "app".into()
        },
        audio_device,
        mute_output: std::env::var("SR_MUTE").is_ok(),
        draw_mouse: true,
        output_path: out.clone(),
    };
    let mut rec = match recorder::start(&settings) {
        Ok(r) => r,
        Err(e) => {
            eprintln!("START_ERROR {e}");
            return 2;
        }
    };
    std::thread::sleep(Duration::from_secs(secs));
    match recorder::stop(&mut rec) {
        Ok(path) => {
            if background {
                println!("SAVED {path}");
            }
            0
        }
        Err(e) => {
            eprintln!("STOP_ERROR {e}");
            3
        }
    }
}

/// `silent-recorder --test-driver` downloads and unpacks the driver pack.
fn run_test_driver() -> i32 {
    match driver::download_sync() {
        Ok(p) => {
            println!("DRIVER_READY {}", p.display());
            0
        }
        Err(e) => {
            eprintln!("DRIVER_ERROR {e}");
            4
        }
    }
}

/// `silent-recorder --test-tone <secs>` plays a tone into the virtual cable,
/// so the cable capture path can be checked without a second app.
fn run_test_tone(args: &[String]) -> i32 {
    let secs: f32 = args.get(2).and_then(|v| v.parse().ok()).unwrap_or(5.0);
    let Some(cable) = win::find_cable_device() else {
        eprintln!("NO_CABLE");
        return 2;
    };
    println!("CABLE {}", cable.name);
    match win::play_tone_to_device(&cable.id, secs) {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("TONE_ERROR {e}");
            3
        }
    }
}

/// `silent-recorder --test-route <pid>` prints where one app's audio goes.
fn run_test_route(args: &[String]) -> i32 {
    let pid: u32 = args.get(2).and_then(|v| v.parse().ok()).unwrap_or(0);
    let Some(cable) = win::find_cable_device() else {
        eprintln!("NO_CABLE");
        return 2;
    };
    match win::routing_for(pid, &cable.id) {
        win::Routing::OnCable => println!("ON_CABLE"),
        win::Routing::Elsewhere(name) => println!("ELSEWHERE {name}"),
        win::Routing::NoAudio => println!("NO_AUDIO"),
    }
    0
}

/// `silent-recorder --test-route-set <pid>` routes one app to the cable,
/// prints the stored device, then restores the previous output.
fn run_test_route_set(args: &[String]) -> i32 {
    let pid: u32 = args.get(2).and_then(|v| v.parse().ok()).unwrap_or(0);
    let Some(cable) = win::find_cable_device() else {
        eprintln!("NO_CABLE");
        return 2;
    };
    let previous = win::persisted_output_device(pid);
    println!("BEFORE {}", previous.as_deref().unwrap_or("<default>"));
    let pids = win::process_pids_with_same_name(pid);
    if let Err(e) = win::set_output_device(&pids, Some(&cable.id)) {
        eprintln!("SET_ERROR {e}");
        return 5;
    }
    let after = win::persisted_output_device(pid);
    let ok = after.as_deref() == Some(cable.id.as_str());
    println!("AFTER {}", after.as_deref().unwrap_or("<default>"));
    println!("CABLE {}", cable.id);
    let restored = win::set_output_device(&pids, previous.as_deref());
    match restored {
        Ok(()) => println!("RESTORED"),
        Err(e) => eprintln!("RESTORE_ERROR {e}"),
    }
    if ok { 0 } else { 6 }
}

/// `silent-recorder --test-tone-default <secs>` plays a tone on the normal
/// output, to test the routing warning.
fn run_test_tone_default(args: &[String]) -> i32 {
    let secs: f32 = args.get(2).and_then(|v| v.parse().ok()).unwrap_or(5.0);
    let Some(device) = win::default_render_device() else {
        eprintln!("NO_DEFAULT_DEVICE");
        return 2;
    };
    println!("DEFAULT {}", device.name);
    match win::play_tone_to_device(&device.id, secs) {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("TONE_ERROR {e}");
            3
        }
    }
}

/// `silent-recorder --beep-default <secs>` plays a tone through the
/// default-output path (GetDefaultAudioEndpoint, no explicit device).
/// Used to prove that persisted per-app routing redirects real playback.
/// `silent-recorder --test-route-hold <pid> <name-substr> <secs>` stores a
/// persisted output for one process, waits, then restores the previous one.
fn run_test_route_hold(args: &[String]) -> i32 {
    let pid: u32 = args.get(2).and_then(|v| v.parse().ok()).unwrap_or(0);
    let needle = args.get(3).cloned().unwrap_or_default().to_lowercase();
    let secs: u64 = args.get(4).and_then(|v| v.parse().ok()).unwrap_or(10);
    let Some(device) = win::list_render_devices()
        .into_iter()
        .find(|d| d.name.to_lowercase().contains(&needle))
    else {
        eprintln!("NO_DEVICE");
        return 2;
    };
    let previous = win::persisted_output_device(pid);
    if let Err(e) = win::set_output_device(&[pid], Some(&device.id)) {
        eprintln!("SET_ERROR {e}");
        return 5;
    }
    println!("HOLD_SET {}", device.name);
    use std::io::Write;
    let _ = std::io::stdout().flush();
    std::thread::sleep(std::time::Duration::from_secs(secs));
    match win::set_output_device(&[pid], previous.as_deref()) {
        Ok(()) => println!("HOLD_RESTORED"),
        Err(e) => eprintln!("RESTORE_ERROR {e}"),
    }
    0
}

fn run_beep_default(args: &[String]) -> i32 {
    let secs: f32 = args.get(2).and_then(|v| v.parse().ok()).unwrap_or(5.0);
    match win::play_tone_to_default(secs) {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("BEEP_ERROR {e}");
            3
        }
    }
}

fn main() -> eframe::Result<()> {
    let args: Vec<String> = std::env::args().collect();
    if args.get(1).map(|s| s == "--test-record").unwrap_or(false) {
        let code = run_headless(&args);
        std::process::exit(code);
    }
    if args.get(1).map(|s| s == "--test-tone").unwrap_or(false) {
        let code = run_test_tone(&args);
        std::process::exit(code);
    }
    if args.get(1).map(|s| s == "--test-tone-default").unwrap_or(false) {
        let code = run_test_tone_default(&args);
        std::process::exit(code);
    }
    if args.get(1).map(|s| s == "--test-route").unwrap_or(false) {
        let code = run_test_route(&args);
        std::process::exit(code);
    }
    if args.get(1).map(String::as_str) == Some("--test-route-hold") { std::process::exit(run_test_route_hold(&args)); }
    if args.get(1).map(|s| s == "--beep-default").unwrap_or(false) {
        let code = run_beep_default(&args);
        std::process::exit(code);
    }
    if args.get(1).map(|s| s == "--test-route-set").unwrap_or(false) {
        let code = run_test_route_set(&args);
        std::process::exit(code);
    }
    if args.get(1).map(|s| s == "--test-driver").unwrap_or(false) {
        let code = run_test_driver();
        std::process::exit(code);
    }
    if args.get(1).map(|s| s == "--install-driver").unwrap_or(false) {
        std::process::exit(driver::run_cli_install());
    }
    let shot = if args.get(1).map(|s| s == "--shot").unwrap_or(false) {
        args.get(2).map(PathBuf::from)
    } else {
        None
    };
    let _ = SHOT_PATH.set(shot);

    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size([1040.0, 760.0])
            .with_min_inner_size([900.0, 640.0])
            .with_title("ضبط‌کنندهٔ بی‌صدا"),
        ..Default::default()
    };
    eframe::run_native(
        "Silent Recorder",
        options,
        Box::new(|cc| Ok(Box::new(App::new(cc)))),
    )
}
