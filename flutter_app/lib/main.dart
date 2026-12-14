import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'engine_client.dart';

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
    // Brand pink, sampled from logo.png (stroke #F20068), lifted a little so
    // icons and labels read on the dark canvas (5.0:1).
    accent: Color(0xFFFF2D6E),
    ok: Color(0xFF30D158),
    warn: Color(0xFFFFD60A),
    error: Color(0xFFFF453A),
    tint: Color(0x0FFFFFFF),
    pillFill: Color(0xFF2E2E31),
    pillText: Color(0xFFFFFFFF),
    disabledFill: Color(0xFF232325),
    sliderTrack: Color(0xFF3A3A3D),
    scrollbar: Color(0x29FFFFFF),
  );

  // Light: parchment canvas, white cards, ink text. The accent is the same
  // brand pink, deepened so white labels on it stay readable (5.2:1).
  static AppPalette light = AppPalette(
    canvas: Color(0xFFF2F2F4),
    plane: Color(0xFFFAFAFB),
    card: Color(0xFFFFFFFF),
    elevated: Color(0xFFEFEFF2),
    well: Color(0xFFE8E8EC),
    hairline: Color(0x1A000000),
    hairlineStrong: Color(0x2E000000),
    ink: Color(0xFF1C1C1E),
    textDim: Color(0xFF6B6B70),
    textFaint: Color(0xFF9B9BA1),
    accent: Color(0xFFD6005A),
    ok: Color(0xFF1B7F3B),
    warn: Color(0xFF8A5A00),
    error: Color(0xFFC22A22),
    tint: Color(0x0D000000),
    pillFill: Color(0xFFFFFFFF),
    pillText: Color(0xFF1C1C1E),
    disabledFill: Color(0xFFEFEFF2),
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
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        overlayColor: WidgetStatePropertyAll(p.tint),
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
    "msg.audioElsewhereB": [" پخش می‌شود، پس فایل بی‌صدا می‌شد. خروجی برنامه خودکار روی CABLE Input گذاشته شده است؛ اگر برنامه در حال پخش است، چند لحظه صبر کنید یا پخش را دوباره شروع کنید. اگر درست نشد، در Volume Mixer ویندوز خروجی آن را روی CABLE Input بگذارید.", ", so the file would be silent. The app output was switched to CABLE Input automatically; if the app is playing, wait a moment or restart playback. If that does not work, set its output to CABLE Input in the Windows Volume Mixer."],
    "msg.startFailed": ["شروع نشد", "Did not start"],
    "msg.saved": ["ذخیره شد", "Saved"],
    "msg.stopFailed": ["توقف ناموفق", "Stop failed"],
    "msg.driverDownloadStarted": ["دانلود درایور کابل مجازی در پس‌زمینه شروع شد.", "Downloading the virtual cable driver in the background."],
    "msg.driverBusy": ["نصب درایور از قبل در حال انجام است.", "The driver install is already running."],
    "msg.installFailed": ["شروع نصب نشد", "Could not start the install"],
    "msg.installStarted": ["نصب درایور شروع شد. تمامش کنید، ویندوز را ری‌استارت کنید و بعد «تشخیص دوباره» را بزنید.", "Driver install started. Finish it, restart Windows, then press \"Detect again\"."],
    "msg.installerMissing": ["فایل نصب درایور پیدا نشد. فایل VBCABLE_Setup_x64.exe را انتخاب کنید.", "Driver setup file not found. Choose VBCABLE_Setup_x64.exe."],
    "common.close": ["بستن", "Close"],
    "loading": ["در حال آماده‌سازی…", "Getting ready…"],
    "engine.failed": ["موتور برنامه شروع نشد", "The engine did not start"],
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
    "card.audio": ["صدا", "Audio"],
    "field.audioBitrate": ["بیت‌ریت صدا", "Audio bitrate"],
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

  AppLang _lang = AppLang.fa;
  bool get _rtl => _lang == AppLang.fa;
  String t(String key) => L10n.t(key, _lang);

  static File get _settingsFile {
    final base = Platform.environment['APPDATA'] ??
        Platform.environment['LOCALAPPDATA'] ??
        Directory.current.path;
    return File('$base\\SilentRecorder\\settings.json');
  }

  Future<void> _loadLang() async {
    var lang = AppLang.fa;
    try {
      final f = _settingsFile;
      if (await f.exists()) {
        final m = RegExp(r'"lang"\s*:\s*"(fa|en)"')
            .firstMatch(await f.readAsString());
        if (m != null) {
          lang = m.group(1) == 'en' ? AppLang.en : AppLang.fa;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _lang = lang);
  }

  Future<void> _setTaskbarRecording(bool on) async {
    try {
      await _windowChannel.invokeMethod<void>('setRecording', on);
    } catch (_) {}
  }

  Future<void> _setLang(AppLang lang) async {
    if (lang == _lang) return;
    setState(() => _lang = lang);
    try {
      final f = _settingsFile;
      await f.parent.create(recursive: true);
      await f.writeAsString('{"lang":"${lang.name}"}');
    } catch (_) {}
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

  (int, int, int) _quality = (1280, 720, 720);
  int _fps = 30;
  int _videoKbps = 6000;
  int _audioKbps = 160;
  AudioMode _audioMode = AudioMode.app;
  bool _drawMouse = true;
  String? _outputDir;

  CableDevice? _cable;
  RoutingInfo? _routing;
  bool _routed = false;

  bool _recording = false;
  int _elapsed = 0;
  int _frames = 0;
  int _size = 0;
  String? _lastFile;

  DriverState _driver = const DriverState(kind: 'idle');

  String? _message;
  bool _messageOk = true;
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  Timer? _statusTimer;
  Timer? _routingTimer;

  @override
  void initState() {
    super.initState();
    _loadLang();
    _boot();
  }

  Future<void> _boot() async {
    try {
      await engine.start();
      engine.events.listen((msg) {
        if (msg['event'] == 'driver') {
          final state =
              DriverState.fromJson((msg['state'] as Map<String, dynamic>?) ?? {});
          if (!mounted) return;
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
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _engineError = '$e';
          _loading = false;
        });
      }
      return;
    }
    await _refreshAll();
    if (mounted) setState(() => _loading = false);
    _startTimers();
  }

  void _startTimers() {
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      if (!_recording) return;
      try {
        final s = await engine.recordingStatus();
        if (!mounted) return;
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
  }

  @override
  void dispose() {
    _setTaskbarRecording(false);
    _statusTimer?.cancel();
    _routingTimer?.cancel();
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
        final r = await engine.routing(pid);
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
    final outputPath = _outputDir == null ? '' : '$_outputDir\\recording.mp4';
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
        'mute_output': false,
        if (outputPath.isNotEmpty) 'output_path': outputPath,
      });
      if (!mounted) return;
      setState(() {
        _recording = true;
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
      if (path == null) {
        await engine.installDriverManual(null);
        if (!mounted) return;
        setState(() {
          _message =
              t('msg.installStarted');
          _messageOk = true;
        });
        return;
      }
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
        disabledForegroundColor: textFaint,
        backgroundColor: accent,
        foregroundColor: Colors.white,
        overlayColor: Colors.white.withValues(alpha: 0.14),
        elevation: 0,
        minimumSize: const Size(88, 36),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      );

  ButtonStyle get _secondaryStyle => OutlinedButton.styleFrom(
        backgroundColor: cardAlt,
        foregroundColor: _palette.ink,
        side: BorderSide(color: strokeColor),
        minimumSize: const Size(64, 36),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 14),
      );

  ButtonStyle get _ghostStyle => TextButton.styleFrom(
        foregroundColor: textDim,
        minimumSize: const Size(48, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 14),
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
  Widget _cardHeader(IconData icon, String title) {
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
          child: Icon(icon, size: 14, color: textDim),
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
  Widget _infoBar(IconData icon, Color color, String text,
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
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(height: 1.5))),
          for (final a in actions) ...[const SizedBox(width: 8), a],
          if (onClose != null)
            IconButton(
              onPressed: onClose,
              icon: const Icon(Icons.close, size: 16),
              color: textDim,
              tooltip: t('common.close'),
              constraints: const BoxConstraints(maxWidth: 32, maxHeight: 32),
              padding: EdgeInsets.zero,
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
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(36),
              child: _card(children: [
                Icon(Icons.error_outline, color: errorColor, size: 40),
                const SizedBox(height: 16),
                Text(t('engine.failed'),
                    style: TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Text(_engineError!, style: TextStyle(color: textDim, height: 1.5)),
                const SizedBox(height: 12),
                Text(
                  'فایل sr-engine.exe باید در همان پوشهٔ برنامه باشد. آن را کنار برنامه بگذارید و برنامه را دوباره باز کنید.',
                  style: TextStyle(color: textDim, height: 1.5),
                ),
              ]),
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
    required IconData icon,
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
                    child: Icon(icon,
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
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                                color: picked ? Colors.white : null)),
                        const SizedBox(height: 2),
                        Text(subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _captionDim.copyWith(
                                color:
                                    picked ? Colors.white70 : textDim)),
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
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(t('source.title'),
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.35)),
                ),
                IconButton(
                  onPressed: _recording ? null : _refreshWindows,
                  icon: Icon(Icons.refresh, size: 18, color: textDim),
                  tooltip: t('source.refreshTooltip'),
                  constraints:
                      const BoxConstraints(maxWidth: 32, maxHeight: 32),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
          _sourceRow(
            icon: Icons.monitor_outlined,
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
                        Icon(Icons.desktop_windows_outlined,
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
                        icon: Icons.apps_outlined,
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

  Widget _buildMainPanel() {
    final recording = _recording;
    final selected =
        _windows.where((w) => w.hwnd == _selectedHwnd).firstOrNull;
    final sourceLine = _screenMode
        ? t('source.screenLine')
        : (selected == null ? t('source.none') : selected.title);

    Widget buildVideoCard() => _card(children: [
          _cardHeader(Icons.videocam_outlined, t('card.video')),
          const SizedBox(height: 10),
          _settingRow(t('field.quality'), _segmentedQuality(recording)),
          const SizedBox(height: 12),
          _sliderRow(t('field.fps'), _fps.roundToDouble(), 15, 60, 1,
              (v) => '${v.toInt()} fps', recording,
              (v) => setState(() => _fps = v.toInt())),
          const SizedBox(height: 12),
          _sliderRow(t('field.videoBitrate'), _videoKbps.toDouble(), 500, 30000, 250,
              (v) => '${v.toInt()} kbps', recording,
              (v) => setState(() => _videoKbps = v.toInt())),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                  width: 120,
                  child: Text(t('field.mouse'),
                      style: TextStyle(fontSize: 14, color: textDim))),
              // Scaled down to sit with the 36px controls instead of the
              // chunky 52x32 Material default.
              SizedBox(
                width: 42,
                height: 24,
                child: FittedBox(
                  fit: BoxFit.fill,
                  child: Switch(
                    value: _drawMouse,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: recording
                        ? null
                        : (v) => setState(() => _drawMouse = v),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(t('mouse.capture')),
            ],
          ),
        ]);

    Widget buildAudioCard({required bool twoTileColumns}) => _card(children: [
          _cardHeader(Icons.volume_up_outlined, t('card.audio')),
          const SizedBox(height: 10),
          _audioModes(recording, twoColumns: twoTileColumns),
          if (_audioMode != AudioMode.none) ...[
            const SizedBox(height: 12),
            _sliderRow(t('field.audioBitrate'), _audioKbps.toDouble(), 64, 320, 32,
                (v) => '${v.toInt()} kbps', recording,
                (v) => setState(() => _audioKbps = v.toInt())),
          ],
          const SizedBox(height: 4),
          _audioExplanation(recording),
        ]);

    Widget buildOutputCard() => _card(children: [
          _cardHeader(Icons.folder_outlined, t('card.output')),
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
                        }
                      },
                style: _secondaryStyle,
                child: Text(t('output.pick')),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _outputDir ?? r'C:\Users\mehyad\Videos\SilentRecorder',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _captionDim,
                ),
              ),
            ],
          ),
        ]);

    // Page header stays at the top. The card block is capped at 1080 and
    // centered in the space that is left, so tall windows stay balanced
    // instead of leaving a large empty area under the cards.
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t('page.title'),
            style: TextStyle(
                fontSize: 26, fontWeight: FontWeight.w600, height: 1.3)),
        const SizedBox(height: 4),
        if (_screenMode || selected != null) ...[
          Text('${t('source.selected')}: $sourceLine',
              style: TextStyle(fontSize: 13, color: textDim, height: 1.45)),
          const SizedBox(height: 16),
        ],
        if (!_screenMode && selected == null)
          _infoBar(Icons.warning_amber_outlined, warnColor,
              t('page.noSource')),
        const SizedBox(height: 8),
        _driverProgress(),
      ],
    );

    final cards = LayoutBuilder(
      builder: (context, c) {
        // Card grid: two columns when there is room, one on narrow
        // windows. Preview + output share a column and audio sits in
        // the other, so each card keeps its natural height (no dead
        // space inside a card) and the bottoms stay close.
        final grid = c.maxWidth >= 860;
        final cardWidth = grid ? (c.maxWidth - 16) / 2 : c.maxWidth;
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
            const SizedBox(width: 16),
            Expanded(child: audioCard),
          ],
        );
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 24, 32, 0),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: header,
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, viewport) {
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(32, 16, 32, 24),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      minHeight: (viewport.maxHeight - 40).clamp(0, 1e6)),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1080),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          cards,
                          if (_lastFile != null) ...[
                            const SizedBox(height: 16),
                            SelectableText(_lastFile!, style: _captionDim),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
  Widget _settingRow(String label, Widget child) {
    return Row(
      children: [
        SizedBox(
            width: 120,
            child: Text(label,
                style: TextStyle(fontSize: 14, color: textDim))),
        Expanded(child: child),
      ],
    );
  }

  Widget _segmentedQuality(bool recording) {
    const options = [
      ('480p', 854, 480, 480),
      ('720p', 1280, 720, 720),
      ('1080p', 1920, 1080, 1080),
    ];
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
                      : () => setState(
                          () => _quality = (q.$2, q.$3, q.$4)),
                  child: Container(
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      color: _quality.$3 == q.$4 ? _palette.pillFill : null,
                    ),
                    child: Text(q.$1,
                        style: TextStyle(
                            fontSize: 13.5,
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
        SizedBox(
            width: 120,
            child: Text(label,
                style: TextStyle(fontSize: 14, color: textDim))),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: ((max - min) / divisionsStep).round(),
            label: fmt(value),
            onChanged: enabled ? null : onChanged,
          ),
        ),
        SizedBox(
            width: 96,
            child: Text(fmt(value),
                style: const TextStyle(
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()]))),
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
                Container(
                  width: 20,
                  height: 20,
                  margin: const EdgeInsets.only(top: 2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: picked ? accent : textDim, width: 1.5),
                    color: Colors.transparent,
                  ),
                  child: picked
                      ? Center(
                          child: Icon(Icons.circle, size: 8, color: accent))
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
      return _infoBar(Icons.info_outline, accent,
          t('audio.screenInfo'));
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
        lines.add(_infoBar(Icons.check_circle_outline, okColor,
            t('audio.onCable')));
      } else if (r != null && r.kind == 'elsewhere') {
        lines.add(_infoBar(Icons.warning_amber_outlined, warnColor,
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
            _infoBar(Icons.info_outline, accent,
                t('audio.appInfo'))
          else ...[
            _infoBar(Icons.warning_amber_outlined, warnColor,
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
            _infoBar(Icons.downloading_outlined, accent, line),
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
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            height: _message == null ? 0 : null,
            child: _message == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _infoBar(
                      _messageOk
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      _messageOk ? okColor : errorColor,
                      _message!,
                      onClose: () => setState(() => _message = null),
                    ),
                  ),
          ),
          Row(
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
                Text('$_frames ${t('frames.unit')} · ${_fmtSize(_size)}',
                    style: TextStyle(
                        color: textDim, fontSize: 12, height: 1.35)),
              ],
              const Spacer(),
              _langSwitch(),
              const SizedBox(width: 16),
              const _ShortcutHint(keys: ['Ctrl', 'Enter']),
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
                  icon: Icon(_recording ? Icons.square : Icons.circle,
                      size: 12),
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

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_StatusDot old) {
    super.didUpdateWidget(old);
    if (old.recording != widget.recording) _sync();
  }

  void _sync() {
    if (widget.recording) {
      _pulse.repeat(reverse: true);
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
    if (!widget.recording) {
      return Icon(Icons.circle, size: widget.size, color: base);
    }
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final t = 0.55 + 0.45 * Curves.easeInOut.transform(_pulse.value);
        return Icon(Icons.circle,
            size: widget.size,
            color: base.withValues(alpha: t.clamp(0.0, 1.0)));
      },
    );
  }
}
/// Inline keyboard shortcut hint, Raycast-style keycaps: small hairline
/// chips with a 5px radius. Always laid out left-to-right so "Ctrl + Enter"
/// reads correctly inside the RTL page.
class _ShortcutHint extends StatelessWidget {
  const _ShortcutHint({required this.keys});

  final List<String> keys;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < keys.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text('+',
                    style: TextStyle(color: palette.textFaint, fontSize: 11)),
              ),
            _Keycap(keys[i]),
          ],
        ],
      ),
    );
  }
}

class _Keycap extends StatelessWidget {
  const _Keycap(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: palette.hairline),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: palette.textDim,
              height: 1.0)),
    );
  }
}

