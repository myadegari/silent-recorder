import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:reicon_flutter/reicon_flutter.dart';

import 'engine_client.dart';
import 'update_checker.dart';

/// Calls into the Windows runner (taskbar icon state).
const MethodChannel _windowChannel = MethodChannel('silent_recorder/window');

// Design tokens: one system, two appearances (see DESIGN.md). The app
// follows the Windows app theme (ThemeMode.system). Dark is the macOS/HIG
// ladder refined with the Raycast and Linear DESIGN.md systems; light is
// the same ladder inverted for daylight. Depth comes from surfaces and
// hairlines only: no drop shadows, no decorative gradients.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  AppPalette({
    required this.canvas,
    required this.plane,
    required this.card,
    required this.elevated,
    required this.well,
    required this.hairline,
    required this.hairlineStrong,
    required this.ink,
    required this.textDim,
    required this.textFaint,
    required this.accent,
    required this.ok,
    required this.warn,
    required this.error,
    required this.tint,
    required this.pillFill,
    required this.pillText,
    required this.disabledFill,
    required this.disabledText,
    required this.focus,
    required this.focusRing,
    required this.sliderTrack,
    required this.scrollbar,
  });

  final Color canvas;
  final Color plane;
  final Color card;
  final Color elevated;
  final Color well;
  final Color hairline;
  final Color hairlineStrong;
  final Color ink;
  final Color textDim;
  final Color textFaint;
  final Color accent;
  final Color ok;
  final Color warn;
  final Color error;
  final Color tint;
  final Color pillFill;
  final Color pillText;
  final Color disabledFill;
  final Color disabledText;
  final Color focus;
  final Color focusRing;
  final Color sliderTrack;
  final Color scrollbar;

  static AppPalette dark = AppPalette(
    canvas: Color(0xFF161617),
    plane: Color(0xFF1C1C1E),
    card: Color(0xFF232325),
    elevated: Color(0xFF2E2E31),
    well: Color(0xFF111112),
    hairline: Color(0x1AFFFFFF),
    hairlineStrong: Color(0x2EFFFFFF),
    ink: Color(0xFFF5F5F7),
    textDim: Color(0xFFA1A1A6),
    textFaint: Color(0xFF6E6E73),
    // Brand pink from logo.png, deepened for the dark theme: white labels
    // on it read 5.16:1 and icons on the canvas stay above 3:1.
    accent: Color(0xFFD90052),
    ok: Color(0xFF30D158),
    warn: Color(0xFFFFD60A),
    error: Color(0xFFFF453A),
    tint: Color(0x0FFFFFFF),
    pillFill: Color(0xFF38383C),
    pillText: Color(0xFFFFFFFF),
    disabledFill: Color(0xFF232325),
    disabledText: Color(0xFF8A8A8F),
    focus: Color(0x52D90052),
    // Keyboard ring: readable on every dark surface (6.8 on canvas,
    // 4.3 on the picked pill, 5.8 on cards). Accent-filled rows use white.
    focusRing: Color(0xFFFF6B98),
    sliderTrack: Color(0xFF3A3A3D),
    scrollbar: Color(0x29FFFFFF),
  );

  // Light: parchment canvas, white cards, ink text. The accent is the same
  // brand pink, deepened so white labels on it stay readable (5.2:1).
  static AppPalette light = AppPalette(
    canvas: Color(0xFFECECEF),
    plane: Color(0xFFF7F7F9),
    card: Color(0xFFFFFFFF),
    elevated: Color(0xFFEFEFF2),
    well: Color(0xFFE1E1E6),
    hairline: Color(0x1A000000),
    hairlineStrong: Color(0x2E000000),
    ink: Color(0xFF1C1C1E),
    textDim: Color(0xFF6B6B70),
    textFaint: Color(0xFF9B9BA1),
    accent: Color(0xFFD6005A),
    ok: Color(0xFF1B7F3B),
    warn: Color(0xFFB26A00),
    error: Color(0xFFC22A22),
    tint: Color(0x0D000000),
    pillFill: Color(0xFFFFFFFF),
    pillText: Color(0xFF1C1C1E),
    disabledFill: Color(0xFFEFEFF2),
    disabledText: Color(0xFF75757B),
    focus: Color(0x38D6005A),
    focusRing: Color(0xFFD6005A),
    sliderTrack: Color(0xFFD8D8DE),
    scrollbar: Color(0x29000000),
  );

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) =>
      t < 0.5 ? this : (other as AppPalette? ?? this);
}

extension AppPaletteX on BuildContext {
  AppPalette get palette =>
      Theme.of(this).extension<AppPalette>() ?? AppPalette.dark;
}

ThemeData buildTheme(AppPalette p, Brightness brightness) {
  final base = ThemeData(
    brightness: brightness,
    fontFamily: 'VazirmatnSoft',
    fontFamilyFallback: const ['SegoeUI', 'Tahoma'],
  );
  return base.copyWith(
    extensions: <ThemeExtension<dynamic>>[p],
    scaffoldBackgroundColor: p.canvas,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: p.accent,
      onPrimary: Colors.white,
      secondary: p.accent,
      onSecondary: Colors.white,
      error: p.error,
      onError: Colors.white,
      surface: p.card,
      onSurface: p.ink,
    ),
    dividerColor: p.hairline,
    focusColor: p.focus,
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        overlayColor: WidgetStateProperty.resolveWith((st) =>
            st.contains(WidgetState.focused) ? p.focus : p.tint),
        side: WidgetStateProperty.resolveWith((st) => st
                .contains(WidgetState.focused)
            ? BorderSide(color: p.focusRing, width: 2)
            : BorderSide.none),
        shape: const WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(8)))),
      ),
    ),
    textTheme: base.textTheme
        .apply(bodyColor: p.ink, displayColor: p.ink)
        .copyWith(bodyMedium: TextStyle(fontSize: 14, color: p.ink)),
    sliderTheme: SliderThemeData(
      activeTrackColor: p.accent,
      inactiveTrackColor: p.sliderTrack,
      thumbColor: Colors.white,
      overlayColor: p.accent.withValues(alpha: 0.16),
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.accent : p.well),
      trackOutlineColor: WidgetStateProperty.all(p.hairlineStrong),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? p.accent : Colors.transparent),
      checkColor: const WidgetStatePropertyAll(Colors.white),
      side: BorderSide(color: p.hairlineStrong),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(5),
      radius: const Radius.circular(3),
      thumbColor: WidgetStateProperty.all(p.scrollbar),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: p.hairlineStrong),
      ),
      textStyle: TextStyle(fontSize: 12, color: p.ink),
    ),
  );
}


/// Two languages, one layout. Persian is RTL, English is LTR; the choice is
/// saved in %APPDATA%\SilentRecorder\settings.json and survives restarts.
enum AppLang { fa, en }

class L10n {
  const L10n._();

  static const Map<String, List<String>> _table = {
    "msg.driverInstalled": ["درایور کابل مجازی نصب شد و کابل شناسایی شد.", "Virtual cable driver installed and the cable was found."],
    "msg.driverReboot": ["نصب درایور تمام شد. برای فعال شدن کابل، ویندوز را ری‌استارت کنید.", "Driver install finished. Restart Windows to activate the cable."],
    "msg.driverFailed": ["نصب درایور ناموفق بود", "Driver install failed"],
    "msg.routeFailed": ["تغییر خودکار خروجی نشد", "Could not switch the app output"],
    "msg.noSource": ["منبعی انتخاب نشده است. اول «کل صفحه» یا یکی از پنجره‌های باز را انتخاب کنید.", "No source selected. Pick \"Entire screen\" or one of the open windows first."],
    "msg.audioElsewhereA": ["شروع نشد: صدای این برنامه هنوز روی ", "Did not start: this app still plays on "],
    "msg.audioElsewhereB": [" پخش می‌شود، پس فایل بی‌صدا می‌شد. خروجی برنامه خودکار به کابل منتقل نشد؛ در Volume Mixer ویندوز خروجی آن را روی CABLE Input بگذارید و دوباره شروع کنید.", ", so the file would be silent. Switching the app output to the cable did not work. Set its output to CABLE Input in the Windows Volume Mixer, then start again."],
    "msg.recordLost": ["ضبط ناخواسته تمام شد", "Recording stopped unexpectedly"],
    "msg.audioFailed": ["صدای برنامه گرفته نشد", "Could not capture the audio"],
    "msg.engineExited": ["موتور برنامه بسته شد. «تلاش دوباره» را بزنید.", "The engine stopped. Press \"Try again\"."],
    "msg.startFailed": ["شروع نشد", "Did not start"],
    "msg.saved": ["ذخیره شد", "Saved"],
    "msg.stopFailed": ["توقف ناموفق", "Stop failed"],
    "msg.driverDownloadStarted": ["دانلود درایور کابل مجازی در پس‌زمینه شروع شد.", "Downloading the virtual cable driver in the background."],
    "msg.driverBusy": ["نصب درایور از قبل در حال انجام است.", "The driver install is already running."],
    "msg.installFailed": ["شروع نصب نشد", "Could not start the install"],
    "msg.installStarted": ["نصب درایور شروع شد. تمامش کنید، ویندوز را ری‌استارت کنید و بعد «تشخیص دوباره» را بزنید.", "Driver install started. Finish it, restart Windows, then press \"Detect again\"."],
    "msg.installerMissing": ["فایل نصب درایور پیدا نشد. فایل VBCABLE_Setup_x64.exe را انتخاب کنید.", "Driver setup file not found. Choose VBCABLE_Setup_x64.exe."],
    "common.close": ["بستن", "Close"],
    "common.cancel": ["لغو", "Cancel"],
    "update.check": ["بررسی آپدیت", "Check for updates"],
    "update.checkTooltip": ["بررسی نسخهٔ تازه‌تر", "Check for a newer version"],
    "update.availableTitle": ["نسخهٔ تازه آماده است", "A new version is ready"],
    "update.available": ["نسخهٔ تازه موجود است", "A new version is available"],
    "update.download": ["دانلود و نصب", "Download and install"],
    "update.later": ["بعداً", "Later"],
    "update.downloading": ["در حال دانلود نسخهٔ تازه…", "Downloading the new version…"],
    "update.installing": ["در حال شروع نصب‌کننده… برنامه بسته می‌شود.", "Starting the installer… the app will close."],
    "update.current": ["برنامه به‌روز است.", "The app is up to date."],
    "update.failed": ["بررسی آپدیت نشد", "Could not check for updates"],
    "update.downloadFailed": ["دانلود آپدیت نشد", "Update download failed"],
    "update.openPage": ["باز کردن صفحهٔ انتشار", "Open the release page"],
    "update.dismiss": ["بستن", "Dismiss"],
    "loading": ["در حال آماده‌سازی…", "Getting ready…"],
    "engine.failed": ["موتور برنامه شروع نشد", "The engine did not start"],
    "engine.hint": ["فایل sr-engine.exe باید در همان پوشهٔ برنامه باشد. آن را کنار برنامه بگذارید و برنامه را دوباره باز کنید.", "sr-engine.exe must sit in the same folder as the app. Put it next to the app and open the app again."],
    "engine.retry": ["تلاش دوباره", "Try again"],
    "source.title": ["منبع ضبط", "Recording source"],
    "source.refreshTooltip": ["تازه‌سازی فهرست پنجره‌ها (F5)", "Refresh the window list (F5)"],
    "source.screen": ["کل صفحه", "Entire screen"],
    "source.screenSub": ["مانیتور اصلی", "Main monitor"],
    "source.openWindows": ["پنجره‌های باز", "Open windows"],
    "source.empty": ["پنجره‌ای پیدا نشد", "No window found"],
    "source.emptyHint": ["برنامه را باز کنید و بعد فهرست را تازه کنید.", "Open an app, then refresh the list."],
    "source.refresh": ["تازه‌سازی فهرست", "Refresh list"],
    "source.screenLine": ["کل صفحه — مانیتور اصلی", "Entire screen — main monitor"],
    "source.none": ["منبعی انتخاب نشده است", "No source selected"],
    "source.selected": ["منبع انتخاب‌شده", "Selected source"],
    "card.video": ["تصویر", "Video"],
    "field.quality": ["کیفیت", "Quality"],
    "field.fps": ["نرخ فریم", "Frame rate"],
    "field.videoBitrate": ["بیت‌ریت ویدیو", "Video bitrate"],
    "field.mouse": ["نشانگر ماوس", "Mouse pointer"],
    "mouse.capture": ["در ضبط دیده شود", "Show in recording"],
    "field.windowLock": ["قفل پنجره", "Window lock"],
    "windowLock.caption": ["از کوچک شدن پنجره جلوگیری شود", "Stops the window from being minimized"],
    "card.audio": ["صدا", "Audio"],
    "field.audioBitrate": ["بیت‌ریت صدا", "Audio bitrate"],
    "field.muteOutput": ["بی‌صدا کردن بلندگوها", "Mute speakers"],
    "muteOutput.caption": ["صدای بلندگوها هنگام ضبط قطع شود", "Mute the speakers while recording"],
    "output.reveal": ["نمایش در پوشه", "Show in folder"],
    "card.output": ["خروجی", "Output"],
    "output.pick": ["انتخاب پوشه…", "Choose folder…"],
    "page.title": ["ضبط", "Record"],
    "page.noSource": ["منبعی انتخاب نشده است. «کل صفحه» یا یکی از پنجره‌های باز را انتخاب کنید. تا انتخاب نکنید، ضبط شروع نمی‌شود.", "No source selected. Pick \"Entire screen\" or one of the open windows. Recording will not start until you do."],
    "audio.app": ["فقط همین برنامه", "This app only"],
    "audio.appSub": ["صدا فقط از برنامهٔ انتخاب‌شده گرفته می‌شود؛ بقیهٔ برنامه‌ها در ضبط نیستند.", "Audio comes only from the selected app; other apps are not in the recording."],
    "audio.cableMissing": ["کابل مجازی (نصب نیست)", "Virtual cable (not installed)"],
    "audio.cable": ["کابل مجازی", "Virtual cable"],
    "audio.cableMissingSub": ["برای این گزینه درایور VB-CABLE باید نصب باشد.", "This option needs the VB-CABLE driver."],
    "audio.cableSub": ["صدای برنامهٔ انتخاب‌شده فقط در فایل ضبط می‌شود و از بلندگو پخش نمی‌شود.", "The selected app is recorded only, and is not played on the speakers."],
    "audio.system": ["کل سیستم", "Whole system"],
    "audio.systemSub": ["صدای همهٔ برنامه‌ها ضبط می‌شود.", "Audio from every app is recorded."],
    "audio.none": ["بدون صدا", "No audio"],
    "audio.noneSub": ["فقط تصویر ضبط می‌شود.", "Only video is recorded."],
    "audio.screenInfo": ["در حالت کل صفحه، تصویر مانیتور اصلی ضبط می‌شود و صدا فقط «کل سیستم» یا «بدون صدا» است؛ صدای یک برنامهٔ جدا در این حالت وجود ندارد. برای صدای فقط یک برنامه، پنجره‌اش را انتخاب کنید.", "In entire-screen mode the main monitor is recorded, and audio can only be \"Whole system\" or \"No audio\"; a single app has no separate audio here. To record one app, pick its window."],
    "audio.cableInfo": ["خروجی برنامهٔ انتخاب‌شده خودکار روی کابل مجازی گذاشته می‌شود؛ فقط همان برنامه بی‌صدا می‌شود و بقیه روی بلندگو می‌مانند. اگر برنامه در حال پخش است، پخش را متوقف و دوباره شروع کنید.", "The selected app output is switched to the virtual cable automatically; only that app is muted and the rest stay on the speakers. If the app is playing, stop and start playback again."],
    "audio.detected": ["شناسایی شد", "Detected"],
    "audio.onCable": ["صدای برنامه روی CABLE Input است. مسیر درست است.", "The app audio is on CABLE Input. The route is correct."],
    "audio.elsewhereA": ["صدای برنامه هنوز روی ", "The app audio still plays on "],
    "audio.elsewhereB": [" پخش می‌شود و در ضبط نخواهد بود. دوباره «کابل مجازی» را انتخاب کنید یا در Volume Mixer خروجی آن را روی CABLE Input بگذارید.", " and will not be in the recording. Pick \"Virtual cable\" again, or set its output to CABLE Input in the Volume Mixer."],
    "audio.noSignal": ["هنوز صدایی از این برنامه نیامده است. چیزی در آن پخش کنید تا مسیر بررسی شود.", "No audio from this app yet. Play something in it so the route can be checked."],
    "audio.appInfo": ["برای بی‌صدا کردن خود برنامه، «کابل مجازی» را انتخاب کنید. بدون آن، ویندوز صدای برنامه را قطع نمی‌کند.", "To mute the app itself, pick \"Virtual cable\". Without it, Windows does not cut the app audio."],
    "audio.noDevice": ["ویندوز بدون دستگاه صدای مجازی نمی‌تواند یک برنامه را از بلندگو قطع کند. درایور VB-CABLE را نصب کنید تا این گزینه را داشته باشید.", "Without a virtual audio device, Windows cannot cut one app from the speakers. Install the VB-CABLE driver to get this option."],
    "driver.autoInstall": ["دانلود و نصب خودکار درایور", "Download and install the driver"],
    "driver.manual": ["نصب دستی…", "Install manually…"],
    "cable.found": ["کابل مجازی پیدا شد.", "Virtual cable found."],
    "cable.notFound": ["کابل مجازی هنوز پیدا نشد. بعد از نصب درایور ویندوز را ری‌استارت کنید.", "Virtual cable not found yet. Restart Windows after the driver install."],
    "cable.detectAgain": ["تشخیص دوباره", "Detect again"],
    "vendor.page": ["صفحهٔ سازنده", "Vendor page"],
    "driver.downloading": ["در حال دانلود درایور کابل…", "Downloading the cable driver…"],
    "driver.extracting": ["در حال آماده‌سازی فایل‌های درایور…", "Preparing the driver files…"],
    "driver.launching": ["در حال باز کردن نصب‌کنندهٔ درایور…", "Opening the driver installer…"],
    "driver.waiting": ["نصب‌کنندهٔ درایور باز است. نصب را تمام کنید. پنجرهٔ برنامه می‌تواند باز بماند.", "The driver installer is open. Finish the install. This window can stay open."],
    "frames.unit": ["فریم", "frames"],
    "record.stop": ["توقف ضبط", "Stop recording"],
    "record.start": ["شروع ضبط", "Start recording"],
    "status.recording": ["در حال ضبط", "Recording"],
    "status.idle": ["آماده", "Idle"],
    "record.stopTip": ["توقف ضبط (Ctrl+Enter)", "Stop recording (Ctrl+Enter)"],
    "record.startTip": ["شروع ضبط (Ctrl+Enter)", "Start recording (Ctrl+Enter)"],
    "lang.tooltip": ["زبان برنامه", "App language"],
  };

  static String t(String key, AppLang lang) {
    final row = _table[key];
    if (row == null) return key;
    return lang == AppLang.fa ? row[0] : row[1];
  }
}

void main() => runApp(const SilentRecorderApp());

class SilentRecorderApp extends StatelessWidget {
  const SilentRecorderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Silent Recorder',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(AppPalette.light, Brightness.light),
      darkTheme: buildTheme(AppPalette.dark, Brightness.dark),
      themeMode: ThemeMode.system,
      home: const RecorderPage(),
    );
  }
}

enum AudioMode { app, cable, system, none }

class RecorderPage extends StatefulWidget {
  const RecorderPage({super.key});

  @override
  State<RecorderPage> createState() => _RecorderPageState();
}

class _RecorderPageState extends State<RecorderPage> {
  AppPalette get _palette => context.palette;
  Color get mica => _palette.canvas;
  Color get micaAlt => _palette.plane;
  Color get cardFill => _palette.card;
  Color get cardAlt => _palette.elevated;
  Color get wellFill => _palette.well;
  Color get strokeColor => _palette.hairline;
  Color get strokeStrong => _palette.hairlineStrong;
  Color get textDim => _palette.textDim;
  Color get textFaint => _palette.textFaint;
  Color get accent => _palette.accent;
  Color get okColor => _palette.ok;
  Color get warnColor => _palette.warn;
  Color get errorColor => _palette.error;

  /// Button overlay: accent tint on keyboard focus, given colour on press.
  WidgetStateProperty<Color?> _overlay(Color pressed) =>
      WidgetStateProperty.resolveWith((st) {
        if (st.contains(WidgetState.focused)) return _palette.focus;
        if (st.contains(WidgetState.pressed)) return pressed;
        return null;
      });

  AppLang _lang = AppLang.fa;
  bool get _rtl => _lang == AppLang.fa;
  String t(String key) => L10n.t(key, _lang);

  static File get _settingsFile {
    final base = Platform.environment['APPDATA'] ??
        Platform.environment['LOCALAPPDATA'] ??
        Directory.current.path;
    return File('$base\\SilentRecorder\\settings.json');
  }

  /// Loads every saved setting: language, output folder, video/audio
  /// choices and the switches. Missing or bad values keep the defaults.
  Future<void> _loadSettings() async {
    var lang = AppLang.fa;
    var lockWindow = true;
    try {
      final f = _settingsFile;
      if (await f.exists()) {
        final data = jsonDecode(await f.readAsString());
        if (data is Map<String, dynamic>) {
          final l = data['lang'];
          if (l == 'en') lang = AppLang.en;
          if (l == 'fa') lang = AppLang.fa;
          final w = data['windowLock'];
          if (w is bool) lockWindow = w;
          final dir = data['outputDir'];
          if (dir is String && dir.trim().isNotEmpty) _outputDir = dir;
          final q = data['quality'];
          if (q is int && q >= 0 && q < _qualityOptions.length) {
            final o = _qualityOptions[q];
            _quality = (o.$2, o.$3, o.$4);
          }
          final fps = data['fps'];
          if (fps is int && fps >= 15 && fps <= 60) _fps = fps;
          final vk = data['videoKbps'];
          if (vk is int && vk >= 500 && vk <= 30000) _videoKbps = vk;
          final ak = data['audioKbps'];
          if (ak is int && ak >= 64 && ak <= 320) _audioKbps = ak;
          final am = data['audioMode'];
          if (am is String) {
            for (final m in AudioMode.values) {
              if (m.name == am) _audioMode = m;
            }
          }
          final dm = data['drawMouse'];
          if (dm is bool) _drawMouse = dm;
          final mo = data['muteOutput'];
          if (mo is bool) _muteOutput = mo;
        }
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _lang = lang;
        _lockWindow = lockWindow;
      });
    }
  }

  Future<void> _saveSettings() async {
    try {
      final f = _settingsFile;
      await f.parent.create(recursive: true);
      final quality =
          _qualityOptions.indexWhere((o) => o.$4 == _quality.$3);
      await f.writeAsString(jsonEncode({
        'lang': _lang.name,
        'windowLock': _lockWindow,
        if (_outputDir != null) 'outputDir': _outputDir,
        'quality': quality < 0 ? 1 : quality,
        'fps': _fps,
        'videoKbps': _videoKbps,
        'audioKbps': _audioKbps,
        'audioMode': _audioMode.name,
        'drawMouse': _drawMouse,
        'muteOutput': _muteOutput,
      }));
    } catch (_) {}
  }

  Future<void> _setTaskbarRecording(bool on) async {
    try {
      await _windowChannel.invokeMethod<void>('setRecording', on);
    } catch (_) {}
  }

  Future<void> _setLang(AppLang lang) async {
    if (lang == _lang) return;
    setState(() => _lang = lang);
    await _saveSettings();
  }

  final engine = EngineClient();

  List<WindowInfo> _windows = [];
  int? _selectedHwnd;

  /// Pid of the picked window (for audio/routing). Selection itself
  /// is by hwnd: several windows can share one pid, and a restarted
  /// app gets a new pid, so the handle is the stable identity.
  int? get _selectedPid {
    final h = _selectedHwnd;
    if (h == null) return null;
    for (final w in _windows) {
      if (w.hwnd == h) return w.pid;
    }
    return null;
  }
  bool _screenMode = false;
  bool _loading = true;
  String? _engineError;

  static const _qualityOptions = [
    ('480p', 854, 480, 480),
    ('720p', 1280, 720, 720),
    ('1080p', 1920, 1080, 1080),
  ];
  (int, int, int) _quality = (1280, 720, 720);
  int _fps = 30;
  int _videoKbps = 6000;
  int _audioKbps = 160;
  AudioMode _audioMode = AudioMode.app;
  bool _drawMouse = true;
  bool _lockWindow = true;
  bool _muteOutput = false;
  String? _outputDir;

  /// Default output folder shown before the user picks one. Matches the
  /// engine fallback: %USERPROFILE%\Videos\SilentRecorder.
  static String get _defaultOutputDir {
    final base = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    return '$base\\Videos\\SilentRecorder';
  }

  CableDevice? _cable;
  RoutingInfo? _routing;
  bool _routed = false;

  bool _recording = false;
  int _elapsed = 0;
  int _frames = 0;
  int _size = 0;
  String? _lastFile;

  DriverState _driver = const DriverState(kind: 'idle');

  // Update check: null until the first check finishes. The banner
  // only appears when a newer release exists; the manual button in
  // the command bar reports "up to date" / failure as a message.
  UpdateInfo? _update;
  bool _updateDismissed = false;
  bool _updateChecking = false;
  double _updateProgress = -1;

  String? _message;
  bool _messageOk = true;
  String _audioErrorShown = '';
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  Timer? _statusTimer;
  Timer? _routingTimer;
  Timer? _windowTimer;
  Future<void>? _settingsReady;

  @override
  void initState() {
    super.initState();
    _settingsReady = _loadSettings();
    _boot();
  }

  void _retryBoot() {
    setState(() {
      _engineError = null;
      _loading = true;
    });
    _boot();
  }

  Future<void> _boot() async {
    try {
      await engine.start();
      _eventSub?.cancel();
      _eventSub = engine.events.listen(_onEngineEvent);
    } catch (e) {
      if (mounted) {
        setState(() {
          _engineError = '$e';
          _loading = false;
        });
      }
      return;
    }
    await _settingsReady;
    await _refreshAll();
    if (!mounted) return;
    setState(() => _loading = false);
    _startTimers();
    // Quiet background check; failures stay silent here.
    _checkUpdate(manual: false);
  }

  void _onEngineEvent(Map<String, dynamic> msg) {
    if (!mounted) return;
    if (msg['event'] == 'driver') {
      final state =
          DriverState.fromJson((msg['state'] as Map<String, dynamic>?) ?? {});
      setState(() => _driver = state);
      if (state.kind == 'done') {
        _message = t('msg.driverInstalled');
        _messageOk = true;
        _detectCable();
      } else if (state.kind == 'reboot') {
        _message = t('msg.driverReboot');
        _messageOk = true;
      } else if (state.kind == 'failed') {
        _message = '${t('msg.driverFailed')}: ${state.error}';
        _messageOk = false;
      }
    } else if (msg['event'] == 'engine_exit') {
      // The engine closed while the app was open: stop the local state
      // and show the error screen with its retry button.
      final details = engine.lastStderr.trim();
      _statusTimer?.cancel();
      _routingTimer?.cancel();
      _windowTimer?.cancel();
      _setTaskbarRecording(false);
      setState(() {
        _recording = false;
        _engineError =
            details.isEmpty ? t('msg.engineExited') : '${t('msg.engineExited')}\n$details';
        _loading = false;
      });
    }
  }

  Future<void> _checkUpdate({required bool manual}) async {
    if (_updateChecking) return;
    setState(() => _updateChecking = true);
    try {
      final info = await checkForUpdate();
      if (!mounted) return;
      setState(() {
        _updateChecking = false;
        if (info != null) {
          _update = info;
          _updateDismissed = false;
        } else if (manual) {
          _message = t('update.current');
          _messageOk = true;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _updateChecking = false);
      if (manual) {
        setState(() {
          _message = '${t('update.failed')}: $e';
          _messageOk = false;
        });
      }
    }
  }

  Future<void> _downloadAndInstallUpdate() async {
    final info = _update;
    if (info == null || _recording) return;
    if (info.downloadUrl.isEmpty) {
      await openReleasePage(info);
      return;
    }
    setState(() => _updateProgress = 0);
    try {
      final file = await downloadUpdate(info, onProgress: (p) {
        if (!mounted) return;
        setState(() => _updateProgress = p);
      });
      if (!mounted) return;
      setState(() {
        _updateProgress = -2;
        _message = t('update.installing');
        _messageOk = true;
      });
      // The installer replaces the app files, so close this process
      // after starting it. Windows shows its own admin prompt.
      await launchInstaller(file);
      engine.shutdown();
      exit(0);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _updateProgress = -1;
        _message = '${t('update.downloadFailed')}: $e';
        _messageOk = false;
      });
    }
  }

  void _startTimers() {
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      if (!_recording) return;
      try {
        final s = await engine.recordingStatus();
        if (!mounted) return;
        if (_recording && !s.recording) {
          // ffmpeg or the audio path stopped the recording on its own.
          setState(() {
            _recording = false;
            _lastFile = s.path.isNotEmpty ? s.path : _lastFile;
            _message = s.error.isEmpty
                ? t('msg.recordLost')
                : '${t('msg.recordLost')}: ${s.error}';
            _messageOk = false;
          });
          _setTaskbarRecording(false);
          return;
        }
        if (s.audioError.isNotEmpty && _audioErrorShown != s.audioError) {
          _audioErrorShown = s.audioError;
          setState(() {
            _message = '${t('msg.audioFailed')}: ${s.audioError}';
            _messageOk = false;
          });
        }
        setState(() {
          _elapsed = s.elapsedSecs;
          _frames = s.frames;
          _size = s.sizeBytes;
        });
      } catch (_) {}
    });
    _routingTimer?.cancel();
    _routingTimer =
        Timer.periodic(const Duration(seconds: 2), (_) => _refreshRouting());
    // Keep the window list current: a closed window leaves the list and
    // clears the pick, and a newly opened window shows up without F5.
    _windowTimer?.cancel();
    _windowTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!_recording && _engineError == null) _refreshWindows();
    });
  }

  @override
  void dispose() {
    _setTaskbarRecording(false);
    _statusTimer?.cancel();
    _routingTimer?.cancel();
    _windowTimer?.cancel();
    _eventSub?.cancel();
    engine.shutdown();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    await _refreshWindows();
    await _detectCable();
    await _refreshRouting();
  }

  Future<void> _refreshWindows() async {
    try {
      final list = await engine.listWindows();
      if (!mounted) return;
      setState(() {
        _windows = list;
        // No silent default: only keep the pick if that window is still
        // there. The user chooses a window (or screen) explicitly.
        if (_selectedHwnd != null &&
            !list.any((w) => w.hwnd == _selectedHwnd)) {
          _selectedHwnd = null;
        }
      });
    } catch (_) {}
  }

  Future<void> _detectCable() async {
    try {
      final cable = await engine.detectCable();
      if (!mounted) return;
      setState(() {
        _cable = cable;
        if (_cable == null && _audioMode == AudioMode.cable) {
          _audioMode = AudioMode.app;
        }
      });
    } catch (_) {}
  }

  Future<void> _refreshRouting() async {
    if (_recording || _audioMode != AudioMode.cable || _cable == null) return;
    final pid = _selectedPid;
    if (pid == null) return;
    try {
      final r = await engine.routing(pid);
      if (!mounted) return;
      setState(() => _routing = r);
    } catch (_) {}
  }

  Future<void> _pickWindow(WindowInfo w) async {
    if (_recording) return;
    final wasRouted = _routed;
    if (wasRouted) await _unroute(silent: true);
    setState(() {
      _selectedHwnd = w.hwnd;
      _screenMode = false;
      _routing = null;
    });
    if (_audioMode == AudioMode.cable) {
      await _routeToCable(w.pid);
    }
    await _refreshRouting();
  }

  Future<void> _pickScreen() async {
    if (_recording) return;
    if (_routed) await _unroute(silent: true);
    setState(() {
      _screenMode = true;
      _routing = null;
      // Screen has no single program: only whole-system or no audio can
      // be honest here, so app/cable are not offered in this mode.
      if (_audioMode == AudioMode.app || _audioMode == AudioMode.cable) {
        _audioMode = AudioMode.system;
      }
    });
  }

  Future<void> _routeToCable(int pid) async {
    try {
      await engine.routeToCable(pid);
      setState(() => _routed = true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _message = '${t('msg.routeFailed')}: $e';
          _messageOk = false;
        });
      }
    }
  }

  Future<void> _unroute({bool silent = false}) async {
    try {
      await engine.unroute();
    } catch (_) {}
    if (mounted) setState(() => _routed = false);
  }

  Future<void> _setAudioMode(AudioMode mode) async {
    if (_recording) return;
    final old = _audioMode;
    if (mode == old) return;
    setState(() => _audioMode = mode);
    await _saveSettings();
    if (mode == AudioMode.cable) {
      final pid = _selectedPid;
      if (pid != null) await _routeToCable(pid);
    } else if (_routed) {
      await _unroute();
    }
    await _refreshRouting();
  }

  Future<void> _startRecording() async {
    final pid = _screenMode ? 0 : _selectedPid;
    if (!_screenMode && pid == null) {
      setState(() {
        _message = t('msg.noSource');
        _messageOk = false;
      });
      return;
    }
    if (!_screenMode && _audioMode == AudioMode.cable && _cable != null && pid != null) {
      try {
        var r = await engine.routing(pid);
        if (r.kind == 'elsewhere') {
          // The app plays on another device (restarted, or output changed):
          // switch it to the cable now. The engine also does this, as a
          // second guard.
          await engine.routeToCable(pid);
          if (mounted) setState(() => _routed = true);
          r = await engine.routing(pid);
        }
        if (!mounted) return;
        setState(() => _routing = r);
        if (r.kind == 'elsewhere') {
          setState(() {
            _message =
                '${t('msg.audioElsewhereA')}${r.device}${t('msg.audioElsewhereB')}';
            _messageOk = false;
          });
          return;
        }
      } catch (_) {}
    }
    final modeKey = switch (_audioMode) {
      AudioMode.app => 'app',
      AudioMode.cable => 'cable',
      AudioMode.system => 'system',
      AudioMode.none => 'none',
    };
    // One fresh file per recording: never overwrite an earlier one.
    var outputPath = '';
    if (_outputDir != null) {
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final stamp = '${now.year}${two(now.month)}${two(now.day)}'
          '-${two(now.hour)}${two(now.minute)}${two(now.second)}';
      var candidate = '$_outputDir\\recording-$stamp.mp4';
      var n = 1;
      while (File(candidate).existsSync()) {
        candidate = '$_outputDir\\recording-$stamp-$n.mp4';
        n++;
      }
      outputPath = candidate;
    }
    try {
      final path = await engine.startRecording({
        'source_kind': _screenMode ? 'screen' : 'window',
        'hwnd': _screenMode ? 0 : (_selectedHwnd ?? 0),
        'pid': pid ?? 0,
        'audio_mode': modeKey,
        'width': _quality.$1,
        'height': _quality.$2,
        'fps': _fps,
        'video_kbps': _videoKbps,
        'audio_kbps': _audioKbps,
        'draw_mouse': _drawMouse,
        'lock_window': !_screenMode && _lockWindow,
        'mute_output': _muteOutput,
        if (outputPath.isNotEmpty) 'output_path': outputPath,
      });
      if (!mounted) return;
      setState(() {
        _recording = true;
        _audioErrorShown = '';
        _lastFile = path;
        _elapsed = 0;
        _frames = 0;
        _size = 0;
        _message = null;
      });
      _setTaskbarRecording(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = '${t('msg.startFailed')}: $e';
        _messageOk = false;
      });
    }
  }

  Future<void> _stopRecording() async {
    try {
      final path = await engine.stopRecording();
      if (!mounted) return;
      setState(() {
        _recording = false;
        _lastFile = path;
        _message = '${t('msg.saved')}: $path';
        _messageOk = true;
      });
      _setTaskbarRecording(false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _recording = false;
        _message = '${t('msg.stopFailed')}: $e';
        _messageOk = false;
      });
    }
  }

  Future<void> _installDriver() async {
    try {
      final started = await engine.installDriver();
      if (!mounted) return;
      setState(() {
        _message = started
            ? t('msg.driverDownloadStarted')
            : t('msg.driverBusy');
        _messageOk = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = '${t('msg.installFailed')}: $e';
        _messageOk = false;
      });
    }
  }

  Future<void> _installManual() async {
    String? path;
    try {
      path = await engine.pickSetupFile();
      // Cancel in the file picker means cancel the whole action.
      if (path == null) return;
      await engine.installDriverManual(path);
      if (!mounted) return;
      setState(() {
        _message =
            t('msg.installStarted');
        _messageOk = true;
      });
    } on EngineException catch (e) {
      if (e.message == 'NO_PACK') {
        if (!mounted) return;
        setState(() {
          _message =
              t('msg.installerMissing');
          _messageOk = false;
        });
      } else if (mounted) {
        setState(() {
          _message = '$e';
          _messageOk = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = '$e';
        _messageOk = false;
      });
    }
  }

  String _fmtTime(int secs) {
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    final s = secs % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(h)}:${two(m)}:${two(s)}';
  }

  String _fmtSize(int bytes) {
    final mb = bytes / 1048576;
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  // ---------------------------------------------------------------------------
  // macOS-style layout. One page, no navigation: source pane (right, RTL first),
  // setting cards, one command bar pinned at the bottom.
  // Shortcuts: Ctrl+Enter toggles recording, F5 refreshes the window list.
  // ---------------------------------------------------------------------------

  ButtonStyle get _primaryStyle => ElevatedButton.styleFrom(
        disabledBackgroundColor: _palette.disabledFill,
        disabledForegroundColor: _palette.disabledText,
        backgroundColor: accent,
        foregroundColor: Colors.white,
        elevation: 0,
        minimumSize: const Size(88, 36),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ).copyWith(
        overlayColor: _overlay(Colors.white.withValues(alpha: 0.16)),
        // White ring: #FF6B98 would fade into the accent fill.
        side: WidgetStateProperty.resolveWith((st) => st
                .contains(WidgetState.focused)
            ? const BorderSide(color: Colors.white, width: 2)
            : BorderSide.none),
      );

  ButtonStyle get _secondaryStyle => OutlinedButton.styleFrom(
        backgroundColor: cardAlt,
        foregroundColor: _palette.ink,
        side: BorderSide(color: strokeColor),
        minimumSize: const Size(64, 36),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 14),
      ).copyWith(
        overlayColor: _overlay(_palette.ink.withValues(alpha: 0.08)),
        side: WidgetStateProperty.resolveWith((st) => st
                .contains(WidgetState.focused)
            ? BorderSide(color: _palette.focusRing, width: 2)
            : BorderSide(color: strokeColor)),
      );

  ButtonStyle get _ghostStyle => TextButton.styleFrom(
        foregroundColor: textDim,
        minimumSize: const Size(48, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 14),
      ).copyWith(
        overlayColor: _overlay(_palette.ink.withValues(alpha: 0.08)),
        side: WidgetStateProperty.resolveWith((st) => st
                .contains(WidgetState.focused)
            ? BorderSide(color: _palette.focusRing, width: 2)
            : BorderSide.none),
      );
  TextStyle get _captionDim =>
      TextStyle(fontSize: 12, color: textDim, height: 1.35);

  Widget _card({required List<Widget> children}) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: strokeColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  // Card heading: a quiet icon tile (Raycast app-tile idea) plus the
  // section name. Muted so the content stays the loudest layer.
  Widget _cardHeader(String icon, String title) {
    return Row(
      children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: _palette.tint,
            borderRadius: BorderRadius.circular(6),
          ),
          alignment: Alignment.center,
          child: _Reicon(icon, size: 14, color: textDim),
        ),
        const SizedBox(width: 8),
        Text(title,
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w600, height: 1.3)),
      ],
    );
  }
  /// Status strip: translucent tint of the state color, colored icon
  /// and border, normal text. Exactly one bar per region at a time.
  /// Quiet inline guidance: no tint, no border. Used for help text that is
  /// always there, so the accent stays for selection and the primary action.
  Widget _note(String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: _Reicon(Reicon.outline.infoCircle,
              size: 15, color: textFaint),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text,
              style: TextStyle(fontSize: 13, color: textDim, height: 1.5)),
        ),
      ],
    );
  }

  Widget _infoBar(String icon, Color color, String text,
      {List<Widget> actions = const [], VoidCallback? onClose}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Reicon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(height: 1.5))),
          for (final a in actions) ...[const SizedBox(width: 8), a],
          if (onClose != null)
            // 36px hit target around the unchanged 32px button.
            SizedBox(
              width: 36,
              height: 36,
              child: IconButton(
                onPressed: onClose,
                icon: _Reicon(Reicon.outline.x, size: 16, color: textDim),
                color: textDim,
                tooltip: t('common.close'),
                constraints:
                    const BoxConstraints(maxWidth: 32, maxHeight: 32),
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.padded),
              ),
            ),
        ],
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                  width: 32,
                  height: 32,
                  child: CircularProgressIndicator(
                      color: accent, strokeWidth: 3)),
              SizedBox(height: 16),
              Text(t('loading'), style: TextStyle(color: textDim)),
            ],
          ),
        ),
      );
    }
    if (_engineError != null) {
      return Scaffold(
        body: Center(
          // Scrolls on short windows and lets the card keep its natural
          // height instead of stretching to the window.
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: _card(children: [
                _Reicon(Reicon.outline.alertCircle,
                    size: 40, color: errorColor),
                const SizedBox(height: 16),
                Text(t('engine.failed'),
                    style: TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Text(_engineError!, style: TextStyle(color: textDim, height: 1.5)),
                const SizedBox(height: 12),
                Text(t('engine.hint'),
                    style: TextStyle(color: textDim, height: 1.5)),
                const SizedBox(height: 20),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ElevatedButton(
                    onPressed: _retryBoot,
                    style: _primaryStyle,
                    child: Text(t('engine.retry')),
                  ),
                ),
              ]),
              ),
            ),
          ),
        ),
      );
    }
    return Directionality(
      textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true):
              () => _recording ? _stopRecording() : _startRecording(),
          const SingleActivator(LogicalKeyboardKey.f5): () {
            if (!_recording) _refreshWindows();
          },
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            // Mica stand-in: a calm near-solid surface. Windows does not
            // expose a real Mica material to Flutter, so the page keeps
            // one flat dark fill and cards sit on it (never gradients).
            backgroundColor: mica,
            body: Column(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, c) {
                      final paneWidth = c.maxWidth < 1000 ? 272.0 : 320.0;
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                              width: paneWidth, child: _buildSourcePane()),
                          Expanded(child: _buildMainPanel()),
                        ],
                      );
                    },
                  ),
                ),
                _buildCommandBar(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sourceRow({
    required String icon,
    required String title,
    required String subtitle,
    required bool picked,
    required VoidCallback? onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Semantics(
        selected: picked,
        button: true,
        label: title,
        child: _FocusOutline(
          radius: 12,
          onAccent: picked,
          child: Material(
          color: picked ? accent : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            hoverColor: picked ? null : _palette.tint,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: picked ? Colors.white24 : Colors.transparent,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: _Reicon(icon,
                        size: 16, color: picked ? Colors.white : textDim),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 14,
                                height: 1.3,
                                fontWeight: picked
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                                color: picked ? Colors.white : null)),
                        const SizedBox(height: 2),
                        Text(subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _captionDim.copyWith(
                                color:
                                    picked ? Colors.white : textDim)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          ),
        ),
      ),
    );
  }
  Widget _buildSourcePane() {
    return Container(
      decoration: BoxDecoration(
        color: micaAlt,
        border: BorderDirectional(end: BorderSide(color: strokeColor)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(t('source.title'),
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.35)),
                ),
                // 40px hit target; the button itself stays 32px.
                SizedBox(
                  width: 40,
                  height: 40,
                  child: IconButton(
                    onPressed: _recording ? null : _refreshWindows,
                    icon: _Reicon(Reicon.outline.refresh,
                        size: 18, color: textDim),
                    tooltip: t('source.refreshTooltip'),
                    constraints:
                        const BoxConstraints(maxWidth: 32, maxHeight: 32),
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.padded),
                  ),
                ),
              ],
            ),
          ),
          _sourceRow(
            icon: Reicon.outline.monitor,
            title: t('source.screen'),
            subtitle: t('source.screenSub'),
            picked: _screenMode,
            onTap: _recording ? null : _pickScreen,
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(t('source.openWindows'),
                style: TextStyle(
                    color: textDim,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    height: 1.35)),
          ),
          Expanded(
            child: _windows.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _Reicon(Reicon.outline.desktop,
                            size: 40, color: textDim),
                        const SizedBox(height: 12),
                        Text(t('source.empty'),
                            style: TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 6),
                        Text(t('source.emptyHint'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: textDim, height: 1.5)),
                        const SizedBox(height: 16),
                        OutlinedButton(
                          onPressed: _recording ? null : _refreshWindows,
                          style: _secondaryStyle,
                          child: Text(t('source.refresh')),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 12),
                    itemCount: _windows.length,
                    itemBuilder: (context, i) {
                      final w = _windows[i];
                      return _sourceRow(
                        icon: Reicon.outline.grid,
                        title: w.title,
                        subtitle: w.subtitle,
                        picked: !_screenMode && w.hwnd == _selectedHwnd,
                        onTap: _recording ? null : () => _pickWindow(w),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildUpdateBanner() {
    final info = _update;
    if (info == null || _updateDismissed || _recording) {
      return const SizedBox.shrink();
    }
    final downloading = _updateProgress >= 0;
    final installing = _updateProgress == -2;
    final busy = downloading || installing;
    final canDownload = info.downloadUrl.isNotEmpty;
    final pct = _updateProgress > 1 ? 1.0 : _updateProgress;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _infoBar(
        Reicon.outline.download,
        accent,
        '${t('update.availableTitle')} — ${info.version}'
        '${info.sizeBytes > 0 ? ' (${_fmtSize(info.sizeBytes)})' : ''}',
        actions: [
          if (!busy)
            ElevatedButton(
              onPressed: _downloadAndInstallUpdate,
              style: _primaryStyle,
              child: Text(canDownload
                  ? t('update.download')
                  : t('update.openPage')),
            ),
          if (!busy)
            TextButton(
              onPressed: () => setState(() => _updateDismissed = true),
              style: _ghostStyle,
              child: Text(t('update.later')),
            ),
          if (busy)
            SizedBox(
              width: 140,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(installing ? t('update.installing') : t('update.downloading'),
                      style: _captionDim),
                  if (!installing) ...[
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: pct >= 0 && pct <= 1 ? pct : null,
                      color: accent,
                    ),
                  ],
                ],
              ),
            ),
        ],
        onClose: busy
            ? null
            : () => setState(() => _updateDismissed = true),
      ),
    );
  }

  Widget _buildMainPanel() {
    final recording = _recording;
    final selected =
        _windows.where((w) => w.hwnd == _selectedHwnd).firstOrNull;
    final sourceLine = _screenMode
        ? t('source.screenLine')
        : (selected == null ? t('source.none') : selected.title);

    Widget buildVideoCard() => _card(children: [
          _cardHeader(Reicon.outline.video, t('card.video')),
          const SizedBox(height: 10),
          _settingRow(t('field.quality'), _segmentedQuality(recording)),
          const SizedBox(height: 12),
          _sliderRow(t('field.fps'), _fps.roundToDouble(), 15, 60, 1,
              (v) => '${v.toInt()} fps', recording, (v) {
            setState(() => _fps = v.toInt());
            _saveSettings();
          }),
          const SizedBox(height: 12),
          _sliderRow(t('field.videoBitrate'), _videoKbps.toDouble(), 500, 30000, 250,
              (v) => '${v.toInt()} kbps', recording, (v) {
            setState(() => _videoKbps = v.toInt());
            _saveSettings();
          }),
          // 4 + 8px of the taller hit box keeps the switch and label at the
          // same height as before, while the tap area grows to 40px.
          const SizedBox(height: 4),
          Row(
            children: [
              // The visible label is hidden from semantics; the switch
              // carries the field name, so it is read once and only once.
              ExcludeSemantics(
                child: SizedBox(
                    width: 120,
                    child: Text(t('field.mouse'),
                        style: TextStyle(fontSize: 14, color: textDim))),
              ),
              // Scaled down to sit with the 36px controls instead of the
              // chunky 52x32 Material default.
              MergeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 42x40 hit area around a 36x20 shadcn-style switch.
                    SizedBox(
                      width: 42,
                      height: 40,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTap: recording
                            ? null
                            : () {
                                setState(() => _drawMouse = !_drawMouse);
                                _saveSettings();
                              },
                        child: Center(
                          child: _FocusOutline(
                            radius: 10,
                            child: Semantics(
                              label: t('field.mouse'),
                              child: _Switch(
                                value: _drawMouse,
                                onChanged: recording
                                    ? null
                                    : (v) {
                                        setState(() => _drawMouse = v);
                                        _saveSettings();
                                      },
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(t('mouse.capture')),
                  ],
                ),
              ),
            ],
          ),
          if (!_screenMode) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                ExcludeSemantics(
                  child: SizedBox(
                      width: 120,
                      child: Text(t('field.windowLock'),
                          style: TextStyle(fontSize: 14, color: textDim))),
                ),
                MergeSemantics(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 42,
                        height: 40,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          excludeFromSemantics: true,
                          onTap: recording
                              ? null
                              : () {
                                  setState(() => _lockWindow = !_lockWindow);
                                  _saveSettings();
                                },
                          child: Center(
                            child: _FocusOutline(
                              radius: 10,
                              child: Semantics(
                                label: t('field.windowLock'),
                                child: _Switch(
                                  value: _lockWindow,
                                  onChanged: recording
                                      ? null
                                      : (v) {
                                          setState(() => _lockWindow = v);
                                          _saveSettings();
                                        },
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(t('windowLock.caption')
                          ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ]);

    Widget buildAudioCard({required bool twoTileColumns}) => _card(children: [
          _cardHeader(Reicon.outline.volumeUp, t('card.audio')),
          const SizedBox(height: 10),
          _audioModes(recording, twoColumns: twoTileColumns),
          if (_audioMode != AudioMode.none) ...[
            const SizedBox(height: 12),
            _sliderRow(t('field.audioBitrate'), _audioKbps.toDouble(), 64, 320, 32,
                (v) => '${v.toInt()} kbps', recording, (v) {
              setState(() => _audioKbps = v.toInt());
              _saveSettings();
            }),
            const SizedBox(height: 4),
            Row(
              children: [
                ExcludeSemantics(
                  child: SizedBox(
                      width: 120,
                      child: Text(t('field.muteOutput'),
                          style: TextStyle(fontSize: 14, color: textDim))),
                ),
                MergeSemantics(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 42,
                        height: 40,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          excludeFromSemantics: true,
                          onTap: recording
                              ? null
                              : () {
                                  setState(() => _muteOutput = !_muteOutput);
                                  _saveSettings();
                                },
                          child: Center(
                            child: _FocusOutline(
                              radius: 10,
                              child: Semantics(
                                label: t('field.muteOutput'),
                                child: _Switch(
                                  value: _muteOutput,
                                  onChanged: recording
                                      ? null
                                      : (v) {
                                          setState(() => _muteOutput = v);
                                          _saveSettings();
                                        },
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(t('muteOutput.caption')),
                    ],
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 4),
          _audioExplanation(recording),
        ]);

    Widget buildOutputCard() => _card(children: [
          _cardHeader(Reicon.outline.folder, t('card.output')),
          const SizedBox(height: 10),
          Row(
            children: [
              OutlinedButton(
                onPressed: recording
                    ? null
                    : () async {
                        final picked = await engine.pickFolder();
                        if (picked != null && mounted) {
                          setState(() => _outputDir = picked);
                          await _saveSettings();
                        }
                      },
                style: _secondaryStyle,
                child: Text(t('output.pick')),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _outputDir ?? _defaultOutputDir,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _captionDim,
                ),
              ),
            ],
          ),
        ]);

    // Content column: capped at 1080 and centered as one block (header +
    // cards), so tall windows look balanced and the title never floats alone.
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t('page.title'),
            style: TextStyle(
                fontSize: 26, fontWeight: FontWeight.w600, height: 1.3)),
        const SizedBox(height: 6),
        if (_screenMode || selected != null)
          Text('${t('source.selected')}: $sourceLine',
              style: TextStyle(fontSize: 13, color: textDim, height: 1.45)),
        if (!_screenMode && selected == null)
          _infoBar(Reicon.outline.alertTriangle, warnColor,
              t('page.noSource')),
        if (_driver.isBusy) ...[
          const SizedBox(height: 8),
          _driverProgress(),
        ],
      ],
    );

    final cards = LayoutBuilder(
      builder: (context, c) {
        // Card grid: two columns when there is room, one on narrow
        // windows. Video + output share a column and audio sits in the
        // other, so each card keeps its natural height.
        final grid = c.maxWidth >= 860;
        final cardWidth = grid ? (c.maxWidth - 20) / 2 : c.maxWidth;
        final twoTileColumns = (cardWidth - 40) >= 360;
        final videoCard = buildVideoCard();
        final audioCard = buildAudioCard(twoTileColumns: twoTileColumns);
        final outputCard = buildOutputCard();
        if (!grid) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              videoCard,
              const SizedBox(height: 16),
              audioCard,
              const SizedBox(height: 16),
              outputCard,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  videoCard,
                  const SizedBox(height: 16),
                  outputCard,
                ],
              ),
            ),
            const SizedBox(width: 20),
            Expanded(child: audioCard),
          ],
        );
      },
    );

    return LayoutBuilder(builder: (context, viewport) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 20, 32, 20),
        child: ConstrainedBox(
          constraints:
              BoxConstraints(minHeight: (viewport.maxHeight - 48).clamp(0, 1e6)),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  const SizedBox(height: 20),
                  cards,
                  if (_lastFile != null) ...[
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                            child: SelectableText(_lastFile!,
                                style: _captionDim)),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () => engine.showInFolder(_lastFile!),
                          style: _ghostStyle,
                          child: Text(t('output.reveal')),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
  Widget _settingRow(String label, Widget child) {
    return Row(
      children: [
        ExcludeSemantics(
          child: SizedBox(
              width: 120,
              child: Text(label,
                  style: TextStyle(fontSize: 14, color: textDim))),
        ),
        // The visible label is the accessible name of the control group.
        Expanded(
          child: Semantics(
            label: label,
            container: true,
            explicitChildNodes: true,
            child: child,
          ),
        ),
      ],
    );
  }

  Widget _segmentedQuality(bool recording) {
    const options = _qualityOptions;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: wellFill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: strokeColor),
      ),
      child: Row(
        children: [
          for (final q in options)
            Expanded(
              child: Semantics(
                selected: _quality.$3 == q.$4,
                button: true,
                label: q.$1,
                child: InkWell(
                  hoverColor: _quality.$3 == q.$4
                      ? null
                      : _palette.tint,
                  borderRadius: BorderRadius.circular(7),
                  onTap: recording
                      ? null
                      : () {
                          setState(() => _quality = (q.$2, q.$3, q.$4));
                          _saveSettings();
                        },
                  child: _FocusOutline(
                    radius: 7,
                    child: Container(
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        color: _quality.$3 == q.$4 ? _palette.pillFill : null,
                        border: Border.all(
                            color: _quality.$3 == q.$4
                                ? _palette.hairlineStrong
                                : Colors.transparent),
                      ),
                      child: Text(q.$1,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: _quality.$3 == q.$4
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                              color: _quality.$3 == q.$4
                                  ? _palette.pillText
                                  : textDim)),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
  Widget _sliderRow(
    String label,
    double value,
    double min,
    double max,
    double divisionsStep,
    String Function(double) fmt,
    bool enabled,
    void Function(double) onChanged,
  ) {
    return Row(
      children: [
        // Visual text is hidden from semantics: the slider itself carries
        // the field name as its label and the value as formatted text.
        ExcludeSemantics(
          child: SizedBox(
              width: 120,
              child: Text(label,
                  style: TextStyle(fontSize: 14, color: textDim))),
        ),
        Expanded(
          child: Semantics(
            label: label,
            child: _FocusOutline(
              radius: 16,
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                divisions: ((max - min) / divisionsStep).round(),
                label: fmt(value),
                semanticFormatterCallback: fmt,
                onChanged: enabled ? null : onChanged,
              ),
            ),
          ),
        ),
        ExcludeSemantics(
          child: SizedBox(
              width: 72,
              child: Text(fmt(value),
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      fontFeatures: [FontFeature.tabularFigures()]))),
        ),
      ],
    );
  }

  /// One audio mode as a selectable tile: the picked tile lifts (elevated
  /// fill + stronger hairline), the dot stays as the state cue.
  Widget _audioRadio({
    required AudioMode mode,
    required String title,
    required String subtitle,
    required bool available,
    required bool recording,
  }) {
    final picked = _audioMode == mode;
    final enabled = available && !recording;
    return Semantics(
      selected: picked,
      enabled: enabled,
      label: title,
      child: _FocusOutline(
        radius: 10,
        child: Material(
        color: picked ? _palette.pillFill : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          hoverColor: picked ? null : _palette.tint,
          onTap: enabled ? () => _setAudioMode(mode) : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: picked ? strokeStrong : Colors.transparent),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // shadcn radio: 16px ring, 1.5px border, 8px dot.
                Container(
                  width: 16,
                  height: 16,
                  margin: const EdgeInsets.only(top: 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: picked ? accent : textDim, width: 1.5),
                  ),
                  child: picked
                      ? Center(
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                                shape: BoxShape.circle, color: accent),
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: TextStyle(
                              fontSize: 14,
                              height: 1.35,
                              fontWeight: picked
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                              color: available ? null : textDim)),
                      const SizedBox(height: 2),
                      Text(subtitle,
                          style: TextStyle(
                              color: textDim, fontSize: 13, height: 1.45)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        ),
      ),
    );
  }
  Widget _audioModes(bool recording, {required bool twoColumns}) {
    final tiles = <Widget>[
      _audioRadio(
        mode: AudioMode.app,
        title: t('audio.app'),
        subtitle: t('audio.appSub'),
        available: !_screenMode,
        recording: recording,
      ),
      _audioRadio(
        mode: AudioMode.cable,
        title: _cable == null ? t('audio.cableMissing') : t('audio.cable'),
        subtitle: _cable == null
            ? t('audio.cableMissingSub')
            : t('audio.cableSub'),
        available: !_screenMode && _cable != null,
        recording: recording,
      ),
      _audioRadio(
        mode: AudioMode.system,
        title: t('audio.system'),
        subtitle: t('audio.systemSub'),
        available: true,
        recording: recording,
      ),
      _audioRadio(
        mode: AudioMode.none,
        title: t('audio.none'),
        subtitle: t('audio.noneSub'),
        available: true,
        recording: recording,
      ),
    ];
    if (!twoColumns) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            tiles[i],
            if (i != tiles.length - 1) const SizedBox(height: 8),
          ],
        ],
      );
    }
    // Pair each two tiles in an equal-height row (2x2 grid).
    Widget pair(Widget a, Widget b) => IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: a),
              const SizedBox(width: 8),
              Expanded(child: b),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        pair(tiles[0], tiles[1]),
        const SizedBox(height: 8),
        pair(tiles[2], tiles[3]),
      ],
    );
  }
  Widget _audioExplanation(bool recording) {
    if (_screenMode) {
      return _note(t('audio.screenInfo'));
    }
    if (_audioMode == AudioMode.cable) {
      final r = _routing;
      final cableName = _cable?.name ?? '';
      final lines = <Widget>[
        Text(
            t('audio.cableInfo'),
            style: TextStyle(height: 1.55)),
        if (cableName.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('${t('audio.detected')}: $cableName', style: _captionDim),
        ],
        const SizedBox(height: 8),
      ];
      if (r != null && r.kind == 'on_cable') {
        lines.add(_infoBar(Reicon.outline.checkCircle, okColor,
            t('audio.onCable')));
      } else if (r != null && r.kind == 'elsewhere') {
        lines.add(_infoBar(Reicon.outline.alertTriangle, warnColor,
            '${t('audio.elsewhereA')}${r.device}${t('audio.elsewhereB')}'));
      } else {
        lines.add(Text(
            t('audio.noSignal'),
            style: _captionDim));
      }
      return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: lines);
    }
    if (_audioMode == AudioMode.app) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_cable != null)
            _note(t('audio.appInfo'))
          else ...[
            _infoBar(Reicon.outline.alertTriangle, warnColor,
                t('audio.noDevice')),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed:
                      recording || _driver.isBusy ? null : _installDriver,
                  style: _secondaryStyle,
                  child: Text(t('driver.autoInstall')),
                ),
                OutlinedButton(
                  onPressed: recording ? null : _installManual,
                  style: _secondaryStyle,
                  child: Text(t('driver.manual')),
                ),
                OutlinedButton(
                  onPressed: recording
                      ? null
                      : () async {
                    await _detectCable();
                    if (!mounted) return;
                    setState(() {
                      _message = _cable != null
                          ? t('cable.found')
                          : t('cable.notFound');
                      _messageOk = _cable != null;
                    });
                  },
                  style: _secondaryStyle,
                  child: Text(t('cable.detectAgain')),
                ),
                TextButton(
                  onPressed: () =>
                      engine.openUrl('https://vb-audio.com/Cable/'),
                  style: _ghostStyle,
                  child: Text(t('vendor.page')),
                ),
              ],
            ),
          ],
        ],
      );
    }
    return const SizedBox.shrink();
  }

  /// Download/install progress for the cable driver. The "not installed"
  /// notice lives in the audio card, where the choice actually needs it.
  Widget _driverProgress() {
    if (_driver.isBusy) {
      String line;
      double? pct;
      switch (_driver.kind) {
        case 'downloading':
          if (_driver.total > 0) {
            pct = (_driver.received / _driver.total * 100).clamp(0, 100);
            line = '${t('driver.downloading')} ${pct.toStringAsFixed(0)}%';
          } else {
            line = t('driver.downloading');
          }
        case 'extracting':
          line = t('driver.extracting');
          pct = 100;
        case 'launching':
          line = t('driver.launching');
          pct = 100;
        case 'waiting':
          line =
              t('driver.waiting');
        default:
          line = '';
      }
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _infoBar(Reicon.outline.download, accent, line),
            if (pct != null) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: pct / 100),
            ],
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _langSwitch() {
    Widget item(AppLang lang, String label) {
      final on = _lang == lang;
      return Semantics(
        selected: on,
        button: true,
        label: label,
        child: _FocusOutline(
          radius: 6,
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => _setLang(lang),
            child: Container(
              height: 26,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: on ? _palette.pillFill : null,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(label,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                      color: on ? _palette.pillText : textDim)),
            ),
          ),
        ),
      );
    }

    return Tooltip(
      message: t('lang.tooltip'),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: wellFill,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: strokeColor),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          item(AppLang.fa, 'فارسی'),
          const SizedBox(width: 2),
          item(AppLang.en, 'English'),
        ]),
      ),
    );
  }

  Widget _buildCommandBar() {
    final quietMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      decoration: BoxDecoration(
        color: micaAlt,
        border: Border(top: BorderSide(color: strokeColor)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedContainer(
            duration: quietMotion
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            height: _message == null ? 0 : null,
            child: _message == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: _infoBar(
                        _messageOk
                            ? Reicon.outline.checkCircle
                            : Reicon.outline.alertCircle,
                        _messageOk ? okColor : errorColor,
                        _message!,
                        onClose: () => setState(() => _message = null),
                      ),
                    ),
                  ),
          ),
          _buildUpdateBanner(),
          Row(
            children: [
              // Live status for screen readers. The label changes only when
              // recording starts or stops, never with the timer.
              Semantics(
                liveRegion: true,
                container: true,
                label: _recording ? t('status.recording') : t('status.idle'),
                child: ExcludeSemantics(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_recording) ...[
                        const _StatusDot(recording: true, size: 12),
                        const SizedBox(width: 10),
                      ],
                      Text(_fmtTime(_elapsed),
                          style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w600,
                              height: 1.3,
                              fontFeatures: [FontFeature.tabularFigures()])),
                      if (_recording) ...[
                        const SizedBox(width: 16),
                        Text(
                            '$_frames ${t('frames.unit')} · ${_fmtSize(_size)}',
                            style: TextStyle(
                                color: textDim, fontSize: 12, height: 1.35)),
                      ],
                    ],
                  ),
                ),
              ),
              const Spacer(),
              Tooltip(
                message: t('update.checkTooltip'),
                child: IconButton(
                  onPressed: _updateChecking || _recording
                      ? null
                      : () => _checkUpdate(manual: true),
                  icon: _updateChecking
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              color: accent, strokeWidth: 2))
                      : _Reicon(Reicon.outline.refresh,
                          size: 17, color: textDim),
                  tooltip: t('update.check'),
                  style: _ghostStyle,
                ),
              ),
              const SizedBox(width: 8),
              _langSwitch(),

              const SizedBox(width: 16),
              Tooltip(
                message: _recording
                    ? t('record.stopTip')
                    : t('record.startTip'),
                child: ElevatedButton.icon(
                  onPressed: _recording
                      ? _stopRecording
                      : (_screenMode || _selectedHwnd != null)
                          ? _startRecording
                          : null, // disabled until the user picks a source
                  style: _primaryStyle,
                  icon: _recording
                      ? _Reicon(Reicon.outline.stop,
                          size: 12, color: Colors.white)
                      : Container(
                          width: 10,
                          height: 10,
                          decoration: const BoxDecoration(
                              shape: BoxShape.circle, color: Colors.white),
                        ),
                  label: Text(_recording ? t('record.stop') : t('record.start')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One Reicon icon (24x24 grid), tinted to the given colour. The SVG is
/// built from the package's raw path data, so no asset files are needed.
class _Reicon extends StatelessWidget {
  const _Reicon(this.path, {this.size = 18, this.color});

  final String path;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint =
        color ?? DefaultTextStyle.of(context).style.color ?? context.palette.ink;
    final hex =
        '#${(tint.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    final svg = reiconSvg(path, size: size.round())
        .replaceAll('currentColor', hex);
    return SvgPicture.string(svg, width: size, height: size);
  }
}

/// shadcn-style switch: a 36x20 track with a 16px thumb that slides 150ms.
/// No ripple and no Material overlay; the focus ring comes from the caller.
class _Switch extends StatelessWidget {
  const _Switch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enabled = onChanged != null;
    final quiet = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final duration = quiet ? Duration.zero : const Duration(milliseconds: 150);
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeOut,
          width: 36,
          height: 20,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value ? palette.accent : palette.sliderTrack,
            borderRadius: BorderRadius.circular(10),
          ),
          child: AnimatedAlign(
            duration: duration,
            curve: Curves.easeOut,
            alignment: value
                ? AlignmentDirectional.centerEnd
                : AlignmentDirectional.centerStart,
            child: Container(
              width: 16,
              height: 16,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keyboard focus ring: a 2px outline drawn above the child whenever the
/// control (or a control inside it) holds focus. Pointer presses keep their
/// hover and press fill; keyboard users get a clear ring on every surface,
/// including accent-filled rows where a tint would vanish. `onAccent` swaps
/// the ring to white because the pink ring fades into the accent fill.
class _FocusOutline extends StatefulWidget {
  const _FocusOutline({
    required this.child,
    this.radius = 12,
    this.onAccent = false,
  });

  final Widget child;
  final double radius;
  final bool onAccent;

  @override
  State<_FocusOutline> createState() => _FocusOutlineState();
}

class _FocusOutlineState extends State<_FocusOutline> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final ring =
        widget.onAccent ? Colors.white : context.palette.focusRing;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (f) {
        if (f != _focused) setState(() => _focused = f);
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          border: Border.all(
            color: _focused ? ring : Colors.transparent,
            width: 2,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

/// Small state dot: steady green when idle, gently pulsing brand pink while
/// recording (decorative; the state is also spelled out in text).
class _StatusDot extends StatefulWidget {
  const _StatusDot({required this.recording, this.size = 10});

  final bool recording;
  final double size;

  @override
  State<_StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<_StatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  bool _quiet = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final quiet =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (quiet != _quiet) {
      _quiet = quiet;
      _sync();
    }
  }

  @override
  void didUpdateWidget(_StatusDot old) {
    super.didUpdateWidget(old);
    if (old.recording != widget.recording) _sync();
  }

  /// Runs the pulse only while recording AND motion is allowed. Under
  /// reduced motion the ticker stops, so no frames are scheduled at all.
  void _sync() {
    if (widget.recording && !_quiet) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final base = widget.recording ? palette.accent : palette.ok;
    Widget dot(double opacity) => Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: base.withValues(alpha: opacity),
          ),
        );
    if (!widget.recording || _quiet) return dot(1);
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final t = 0.55 + 0.45 * Curves.easeInOut.transform(_pulse.value);
        return dot(t.clamp(0.0, 1.0));
      },
    );
  }
}
