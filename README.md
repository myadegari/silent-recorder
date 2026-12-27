<div align="center">

# Silent Recorder

**Record a window or the full screen — video and only that app's sound.**

[فارسی](#فارسی) · [English](#english)

![Logo](logo.png)

</div>

---

<div dir="rtl">

## فارسی

ضبط‌کننده‌ی دسکتاپ ویندوز است. یک پنجره یا کل صفحه را ضبط می‌کند و صدای همان برنامه‌ی انتخاب‌شده را جدا می‌گیرد؛ صدای بقیه‌ی برنامه‌ها وارد ضبط نمی‌شود.

### قابلیت‌ها

- ضبط مستقیم پنجره با Windows Graphics Capture؛ پوشیدن یا جابه‌جایی پنجره تصویر را خراب نمی‌کند.
- ضبط کل صفحه (مانیتور اصلی).
- صدای جدا برای هر برنامه با WASAPI؛ فقط صدای برنامه‌ی انتخاب‌شده ضبط می‌شود. در حالت «برنامه + میکروفون»، صدای برنامه با میکروفون پیش‌فرض میکس می‌شود.
- پنج حالت صدا: فقط همین برنامه، برنامه + میکروفون (میکروفون پیش‌فرض)، کابل مجازی، کل سیستم، یا بدون صدا.
- گزینهٔ «بی‌صدا کردن بلندگوها»: صدای خروجی پیش‌فرض هنگام ضبط قطع می‌شود. برای بی‌صدا کردن فقط یک برنامه، حالت «کابل مجازی» با VB-CABLE را انتخاب کنید.
- خروجی MP4 با H.264؛1080p و بالاتر.
- قفل پنجره: جلوگیری از minimize شدن پنجره‌ی هدف هنگام ضبط تا فریم‌ها متوقف نشوند.
- نگهبان maximize: پنجره‌ی هدف هنگام ضبط بزرگ می‌ماند و جای اولش بعد از توقف برمی‌گردد.
- اگر اندازه‌ی پنجره وسط ضبط عوض شود (کشیدن به مانیتور دیگر، resize)، تصویر سالم می‌ماند.
- رابط فارسی و انگلیسی؛ فارسی راست‌چین و انگلیسی چپ‌چین. تم روشن و تیره از ویندوز گرفته می‌شود.

### دانلود و نصب

آخرین نسخه از بخش [Releases](../../releases) دانلود کنید: `SilentRecorder-Setup.exe`.

نصب‌کننده برنامه را در `Program Files` نصب می‌کند. درایور VB-CABLE داخل نصب‌کننده نیست؛ اگر در صفحه‌ی آماده‌به‌نصب گزینه‌اش را تیک بزنید، از سایت رسمی VB-Audio دانلود و نصب می‌شود. بدون این درایور، حالت «کابل مجازی» در دسترس نیست و برای قطع صدای بلندگوها گزینهٔ «بی‌صدا کردن بلندگوها» را روشن کنید.

### نیازمندی‌ها

- Windows 10 (نسخه 1903 به بالا) یا Windows 11، فقط ۶۴ بیتی.
- برای صدای جدای برنامه‌ها: درایور VB-CABLE (اختیاری، از داخل نصب‌کننده قابل نصب).
- `ffmpeg.exe` داخل نسخه‌ی منتشرشده هست؛ لازم نیست جدا نصب کنید.

### ساخت از روی کد

پیش‌نیازها: Rust (پایدار)، Flutter، و Inno Setup 6 برای ساخت نصب‌کننده.

```powershell
# انجین Rust
cargo build --release

# رابط Flutter
cd flutter_app
flutter pub get
flutter build windows --release

# کنار هم گذاشتن خروجی
# خروجی Flutter + target/release/sr-engine.exe + ffmpeg.exe در یک پوشه
```

### ساختار پروژه

| پوشه / فایل | توضیح |
| --- | --- |
| `flutter_app/` | رابط کاربری Flutter (Dart) |
| `src/` | انجین Rust: ضبط WGC، صدای WASAPI، پایپ ویدیو |
| `installer/` | اسکریپت Inno Setup برای ساخت `SilentRecorder-Setup.exe` |
| `DESIGN.md` | سیستم طراحی رابط کاربری |
| `tools/` | ابزارهای کمکی (ساخت آیکن) |

### مجوز

کد این پروژه با مجوز MIT منتشر شده است (فایل `LICENSE` را ببینید). فونت Vazirmatn Soft با مجوز OFL منتشر شده است (`flutter_app/assets/fonts/VazirmatnSoft-OFL.txt` را ببینید). `ffmpeg.exe` تابع مجوز خودش است.

</div>

---

## English

A Windows desktop recorder. Record one window or the whole screen, with clean audio from only the chosen app — no other app's sound leaks in.

### Features

- Direct window capture with Windows Graphics Capture; covering or moving the window does not corrupt the picture.
- Full-screen capture (primary monitor).
- Per-app audio isolation with WASAPI; only the selected app's sound is recorded. In "App + microphone" mode, the app audio is mixed with the default microphone.
- Five audio modes: this app only, app + microphone (default microphone), virtual cable, whole system, or no audio.
- "Mute speakers" cuts the default output while recording. To silence only one app, pick "Virtual cable" with VB-CABLE.
- MP4 output with H.264, up to 1080p and above.
- Window lock: stops the target window from minimizing during recording, so frames keep flowing.
- Maximize guard: the target window stays maximized while recording and returns to its original place and size when you stop.
- If the window size changes mid-recording (drag to another monitor, resize), the picture stays clean.
- Persian and English UI; Persian is right-to-left, English is left-to-right. Light and dark themes follow Windows.

### Download and install

Get the latest build from [Releases](../../releases): `SilentRecorder-Setup.exe`.

The installer puts the app in `Program Files`. The VB-CABLE driver is not bundled; tick its box on the "Ready to Install" page and the installer downloads it from the official VB-Audio site and sets it up. Without the driver, "Virtual cable" mode is not available; turn on "Mute speakers" to cut the speakers while recording.

### Requirements

- Windows 10 (version 1903 or newer) or Windows 11, 64-bit only.
- For isolated app audio: the VB-CABLE driver (optional; installable from the installer).
- `ffmpeg.exe` is bundled in the release; you do not need to install it separately.

### Build from source

You need Rust (stable), Flutter, and Inno Setup 6 to build the installer.

```powershell
# Rust engine
cargo build --release

# Flutter UI
cd flutter_app
flutter pub get
flutter build windows --release

# Assemble the release folder
# Flutter output + target/release/sr-engine.exe + ffmpeg.exe in one folder
```

### Project layout

| Folder / file | What it is |
| --- | --- |
| `flutter_app/` | Flutter UI (Dart) |
| `src/` | Rust engine: WGC capture, WASAPI audio, video pipe |
| `installer/` | Inno Setup script for `SilentRecorder-Setup.exe` |
| `DESIGN.md` | UI design system |
| `tools/` | Helper tools (icon generation) |

### License

The code in this repository is released under the MIT License (see the `LICENSE` file). The Vazirmatn Soft font is under the OFL license (see `flutter_app/assets/fonts/VazirmatnSoft-OFL.txt`). `ffmpeg.exe` follows its own license.
