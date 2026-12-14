import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'engine_client.dart';

// Fluent design tokens (Windows 11 dark). No page paints its own chrome
// color outside this list; radii follow the system: 4 for controls,
// 8 for cards.
const mica = Color(0xFF202020);
const micaAlt = Color(0xFF282828);
const cardFill = Color(0xFF2B2B2B);
const cardAlt = Color(0xFF323232);
const strokeColor = Color(0xFF3D3D3D);
const textDim = Color(0xFFA3A3A3);
const accent = Color(0xFF4CC2FF);
const accentText = Color(0xFF003E73);
const recordRed = Color(0xFFE81123);
const okColor = Color(0xFF6CCB5F);
const warnColor = Color(0xFFFCE100);
const errorColor = Color(0xFFFF99A4);

void main() => runApp(const SilentRecorderApp());

class SilentRecorderApp extends StatelessWidget {
  const SilentRecorderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ضبط‌کنندهٔ بی‌صدا',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: mica,
        colorScheme: const ColorScheme.dark(
          primary: accent,
          surface: cardFill,
          error: recordRed,
        ),
        // Vazirmatn Soft (Persian-first UI). Segoe UI is only a
        // fallback for glyphs it lacks; Tahoma stays last for safety.
        fontFamily: 'VazirmatnSoft',
        fontFamilyFallback: const ['SegoeUI', 'Tahoma'],
        sliderTheme: const SliderThemeData(
          activeTrackColor: accent,
          inactiveTrackColor: strokeColor,
          thumbColor: Color(0xFFFFFFFF),
          overlayColor: Color(0x294CC2FF),
          trackHeight: 4,
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 9),
        ),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected)
                  ? Colors.white
                  : textDim),
          trackColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected)
                  ? accent
                  : cardAlt),
          trackOutlineColor:
              WidgetStateProperty.all(strokeColor),
        ),
        checkboxTheme: CheckboxThemeData(
          fillColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected)
                  ? accent
                  : Colors.transparent),
          checkColor: WidgetStateProperty.all(accentText),
          side: const BorderSide(color: strokeColor),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4)),
        ),
        progressIndicatorTheme:
            const ProgressIndicatorThemeData(color: accent),
        textTheme: const TextTheme(bodyMedium: TextStyle(fontSize: 14.5)),
      ),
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
  final engine = EngineClient();
  final _routeTimer = Timer.periodic(const Duration(seconds: 2), (_) {});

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
  bool _bannerDismissed = false;

  String? _message;
  bool _messageOk = true;
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  Timer? _statusTimer;
  Timer? _routingTimer;

  @override
  void initState() {
    super.initState();
    _routeTimer.cancel();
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
            _message = 'درایور کابل مجازی نصب شد و کابل شناسایی شد.';
            _messageOk = true;
          } else if (state.kind == 'reboot') {
            _message = 'نصب درایور تمام شد. برای فعال شدن کابل، ویندوز را ری‌استارت کنید.';
            _messageOk = true;
          } else if (state.kind == 'failed') {
            _message = 'نصب درایور ناموفق بود: ${state.error}';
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
          _message = 'تغییر خودکار خروجی نشد: $e';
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
        _message = 'منبعی انتخاب نشده است. اول «کل صفحه» یا یکی از پنجره‌های باز را انتخاب کنید.';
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
                'شروع نشد: صدای این برنامه هنوز روی ${r.device} پخش می‌شود، پس فایل بی‌صدا می‌شد. خروجی برنامه خودکار روی CABLE Input گذاشته شده است؛ اگر برنامه در حال پخش است، چند لحظه صبر کنید یا پخش را دوباره شروع کنید. اگر درست نشد، در Volume Mixer ویندوز خروجی آن را روی CABLE Input بگذارید.';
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
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = 'شروع نشد: $e';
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
        _message = 'ذخیره شد: $path';
        _messageOk = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _recording = false;
        _message = 'توقف ناموفق: $e';
        _messageOk = false;
      });
    }
  }

  Future<void> _installDriver() async {
    try {
      final started = await engine.installDriver();
      if (!mounted) return;
      setState(() {
        _bannerDismissed = true;
        _message = started
            ? 'دانلود درایور کابل مجازی در پس‌زمینه شروع شد.'
            : 'نصب درایور از قبل در حال انجام است.';
        _messageOk = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = 'شروع نصب نشد: $e';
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
              'نصب درایور شروع شد. تمامش کنید، ویندوز را ری‌استارت کنید و بعد «تشخیص دوباره» را بزنید.';
          _messageOk = true;
        });
        return;
      }
      await engine.installDriverManual(path);
      if (!mounted) return;
      setState(() {
        _message =
            'نصب درایور شروع شد. تمامش کنید، ویندوز را ری‌استارت کنید و بعد «تشخیص دوباره» را بزنید.';
        _messageOk = true;
      });
    } on EngineException catch (e) {
      if (e.message == 'NO_PACK') {
        if (!mounted) return;
        setState(() {
          _message =
              'فایل نصب درایور پیدا نشد. فایل VBCABLE_Setup_x64.exe را انتخاب کنید.';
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
  // Fluent layout. One page, no navigation: source pane (right, RTL first),
  // setting cards over Mica, one command bar pinned at the bottom.
  // Shortcuts: Ctrl+Enter toggles recording, F5 refreshes the window list.
  // ---------------------------------------------------------------------------

  ButtonStyle get _primaryStyle => ElevatedButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: accentText,
        elevation: 0,
        minimumSize: const Size(88, 36),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      );

  ButtonStyle get _stopStyle => ElevatedButton.styleFrom(
        backgroundColor: recordRed,
        foregroundColor: Colors.white,
        elevation: 0,
        minimumSize: const Size(88, 36),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      );

  ButtonStyle get _secondaryStyle => OutlinedButton.styleFrom(
        backgroundColor: cardAlt,
        foregroundColor: Colors.white,
        side: const BorderSide(color: strokeColor),
        minimumSize: const Size(64, 36),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        textStyle: const TextStyle(fontSize: 14),
      );

  ButtonStyle get _ghostStyle => TextButton.styleFrom(
        foregroundColor: textDim,
        minimumSize: const Size(48, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        textStyle: const TextStyle(fontSize: 14),
      );

  TextStyle get _captionDim => const TextStyle(fontSize: 12, color: textDim);

  Widget _card({required List<Widget> children}) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardFill,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: strokeColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _cardHeader(IconData icon, String title) {
    return Row(
      children: [
        Icon(icon, size: 20, color: accent),
        const SizedBox(width: 10),
        Text(title,
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w600)),
      ],
    );
  }

  /// Fluent InfoBar: status always carries an icon next to its color.
  Widget _infoBar(IconData icon, Color color, String text,
      {List<Widget> actions = const [], VoidCallback? onClose}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: cardAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.55)),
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
              tooltip: 'بستن',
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
      return const Scaffold(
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
              Text('در حال آماده‌سازی…', style: TextStyle(color: textDim)),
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
                const Icon(Icons.error_outline, color: errorColor, size: 40),
                const SizedBox(height: 16),
                const Text('موتور برنامه شروع نشد',
                    style: TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Text(_engineError!, style: TextStyle(color: textDim, height: 1.5)),
                const SizedBox(height: 12),
                const Text(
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
      textDirection: TextDirection.rtl,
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
                _buildTitleBar(),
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

  Widget _buildTitleBar() {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        color: micaAlt,
        border: Border(bottom: BorderSide(color: strokeColor)),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(4),
            ),
            alignment: Alignment.center,
            child: const Text('SR',
                style: TextStyle(
                    color: accentText,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 12),
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('ضبط‌کنندهٔ بی‌صدا',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              Text('تصویر مستقیم خود پنجره + صدای مجزای برنامه',
                  style: TextStyle(fontSize: 12, color: textDim)),
            ],
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: cardFill,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: strokeColor),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.circle,
                    size: 10, color: _recording ? recordRed : okColor),
                const SizedBox(width: 8),
                Text(_recording ? 'در حال ضبط' : 'آماده',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _recording ? errorColor : okColor)),
              ],
            ),
          ),
        ],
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Semantics(
        selected: picked,
        button: true,
        label: title,
        child: Material(
          color: picked ? cardAlt : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: onTap,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                border: Border(
                  right: BorderSide(
                      color: picked ? accent : Colors.transparent, width: 3),
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: picked ? cardFill : cardAlt,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: strokeColor),
                    ),
                    child: Icon(icon, size: 18, color: accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, height: 1.3)),
                        const SizedBox(height: 2),
                        Text(subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _captionDim),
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
      color: micaAlt,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text('منبع ضبط',
                      style: TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600)),
                ),
                Tooltip(
                  message: 'تازه‌سازی فهرست پنجره‌ها (F5)',
                  child: TextButton.icon(
                    onPressed: _recording ? null : _refreshWindows,
                    style: _secondaryStyle,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('تازه‌سازی'),
                  ),
                ),
              ],
            ),
          ),
          _sourceRow(
            icon: Icons.monitor_outlined,
            title: 'کل صفحه',
            subtitle: 'مانیتور اصلی · فقط صدای کل سیستم یا بی‌صدا',
            picked: _screenMode,
            onTap: _recording ? null : _pickScreen,
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 10, 20, 4),
            child: Text('پنجره‌های باز — برای شروع، یکی را انتخاب کنید',
                style: TextStyle(color: textDim, fontSize: 12)),
          ),
          Expanded(
            child: _windows.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.desktop_windows_outlined,
                            size: 40, color: textDim),
                        const SizedBox(height: 12),
                        const Text('پنجره‌ای پیدا نشد',
                            style: TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 6),
                        Text('برنامه را باز کنید و بعد فهرست را تازه کنید.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: textDim, height: 1.5)),
                        const SizedBox(height: 16),
                        OutlinedButton(
                          onPressed: _recording ? null : _refreshWindows,
                          style: _secondaryStyle,
                          child: const Text('تازه‌سازی فهرست'),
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
        ? 'کل صفحه — مانیتور اصلی'
        : (selected == null ? 'منبعی انتخاب نشده است' : selected.title);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(36, 28, 36, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('ضبط',
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          const SizedBox(height: 12),
          if (!_screenMode && selected == null)
            _infoBar(Icons.warning_amber_outlined, warnColor,
                'منبعی انتخاب نشده است. از پنل سمت راست «کل صفحه» یا یکی از پنجره‌های باز را انتخاب کنید. تا انتخاب نکنید، ضبط شروع نمی‌شود.')
          else
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: cardAlt,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: accent.withValues(alpha: 0.55)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_outline,
                      size: 20, color: accent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('منبع انتخاب‌شده: $sourceLine',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(height: 1.4)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 24),
          _driverPanel(recording),
          _card(children: [
            _cardHeader(Icons.videocam_outlined, 'تصویر'),
            const SizedBox(height: 20),
            _settingRow('کیفیت', _segmentedQuality(recording)),
            const SizedBox(height: 16),
            _sliderRow('نرخ فریم', _fps.roundToDouble(), 15, 60, 1,
                (v) => '${v.toInt()} fps', recording,
                (v) => setState(() => _fps = v.toInt())),
            const SizedBox(height: 16),
            _sliderRow('بیت‌ریت ویدیو', _videoKbps.toDouble(), 500, 30000, 250,
                (v) => '${v.toInt()} kbps', recording,
                (v) => setState(() => _videoKbps = v.toInt())),
            const SizedBox(height: 16),
            Row(
              children: [
                const SizedBox(
                    width: 120,
                    child: Text('نشانگر ماوس',
                        style: TextStyle(fontWeight: FontWeight.w600))),
                Switch(
                  value: _drawMouse,
                  onChanged: recording
                      ? null
                      : (v) => setState(() => _drawMouse = v),
                ),
                const SizedBox(width: 8),
                const Text('در ضبط دیده شود'),
              ],
            ),
          ]),
          const SizedBox(height: 16),
          _card(children: [
            _cardHeader(Icons.volume_up_outlined, 'صدا'),
            const SizedBox(height: 12),
            _audioModes(recording),
            if (_audioMode != AudioMode.none) ...[
              const SizedBox(height: 16),
              _sliderRow('بیت‌ریت صدا', _audioKbps.toDouble(), 64, 320, 32,
                  (v) => '${v.toInt()} kbps', recording,
                  (v) => setState(() => _audioKbps = v.toInt())),
            ],
            const SizedBox(height: 8),
            _audioExplanation(),
          ]),
          const SizedBox(height: 16),
          _card(children: [
            _cardHeader(Icons.folder_outlined, 'خروجی'),
            const SizedBox(height: 16),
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
                  child: const Text('انتخاب پوشه…'),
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
          ]),
          if (_lastFile != null) ...[
            const SizedBox(height: 16),
            SelectableText(_lastFile!, style: _captionDim),
          ],
        ],
      ),
    );
  }

  Widget _settingRow(String label, Widget child) {
    return Row(
      children: [
        SizedBox(
            width: 120,
            child: Text(label,
                style: const TextStyle(fontWeight: FontWeight.w600))),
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
      decoration: BoxDecoration(
        color: cardAlt,
        borderRadius: BorderRadius.circular(4),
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
                  borderRadius: BorderRadius.circular(4),
                  onTap: recording
                      ? null
                      : () => setState(
                          () => _quality = (q.$2, q.$3, q.$4)),
                  child: Container(
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: _quality.$3 == q.$4 ? cardFill : null,
                      border: Border(
                        bottom: BorderSide(
                            color: _quality.$3 == q.$4
                                ? accent
                                : Colors.transparent,
                            width: 2),
                      ),
                    ),
                    child: Text(q.$1,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: _quality.$3 == q.$4
                                ? FontWeight.w600
                                : FontWeight.normal,
                            color: _quality.$3 == q.$4
                                ? Colors.white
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
                style: const TextStyle(fontWeight: FontWeight.w600))),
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
            width: 84,
            child: Text(fmt(value),
                style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()]))),
      ],
    );
  }

  Widget _audioRadio({
    required AudioMode mode,
    required String title,
    required String subtitle,
    required bool available,
    required bool recording,
  }) {
    final picked = _audioMode == mode;
    final color = available ? Colors.white : textDim;
    return Semantics(
      selected: picked,
      enabled: available && !recording,
      label: title,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: (available && !recording) ? () => _setAudioMode(mode) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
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
                  color: picked ? accent : Colors.transparent,
                ),
                child: picked
                    ? const Center(
                        child: Icon(Icons.circle,
                            size: 8, color: accentText))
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
                            fontWeight:
                                picked ? FontWeight.w600 : FontWeight.normal,
                            color: color)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: TextStyle(color: textDim, height: 1.4)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _audioModes(bool recording) {
    return Column(
      children: [
        _audioRadio(
          mode: AudioMode.app,
          title: 'فقط همین برنامه',
          subtitle: 'صدا فقط از برنامهٔ انتخاب‌شده گرفته می‌شود؛ بقیهٔ برنامه‌ها در ضبط نیستند.',
          available: !_screenMode,
          recording: recording,
        ),
        _audioRadio(
          mode: AudioMode.cable,
          title: _cable == null ? 'کابل مجازی (نصب نیست)' : 'کابل مجازی',
          subtitle: _cable == null
              ? 'برای این گزینه درایور VB-CABLE باید نصب باشد.'
              : 'صدای برنامهٔ انتخاب‌شده فقط در فایل ضبط می‌شود و از بلندگو پخش نمی‌شود.',
          available: !_screenMode && _cable != null,
          recording: recording,
        ),
        _audioRadio(
          mode: AudioMode.system,
          title: 'کل سیستم',
          subtitle: 'صدای همهٔ برنامه‌ها ضبط می‌شود.',
          available: true,
          recording: recording,
        ),
        _audioRadio(
          mode: AudioMode.none,
          title: 'بدون صدا',
          subtitle: 'فقط تصویر ضبط می‌شود.',
          available: true,
          recording: recording,
        ),
      ],
    );
  }

  Widget _audioExplanation() {
    if (_screenMode) {
      return _infoBar(Icons.info_outline, accent,
          'در حالت کل صفحه، تصویر مانیتور اصلی ضبط می‌شود و صدا فقط «کل سیستم» یا «بدون صدا» است؛ صدای یک برنامهٔ جدا در این حالت وجود ندارد. برای صدای فقط یک برنامه، پنجره‌اش را انتخاب کنید.');
    }
    if (_audioMode == AudioMode.cable) {
      final r = _routing;
      final cableName = _cable?.name ?? '';
      final lines = <Widget>[
        const Text(
            'حالت کابل. خروجی برنامهٔ انتخاب‌شده خودکار روی کابل مجازی گذاشته می‌شود. فقط همان برنامه بی‌صدا می‌شود؛ بقیهٔ برنامه‌ها روی بلندگو می‌مانند. اگر برنامه در حال پخش باشد، ممکن است صدای فعلی تا شروع پخش بعدی روی بلندگو بماند؛ پخش را متوقف و دوباره شروع کنید. وقتی حالت دیگری را انتخاب کنید یا برنامه را عوض کنید، خروجی قبلی برنامه برمی‌گردد.',
            style: TextStyle(height: 1.5)),
        if (cableName.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('شناسایی شد: $cableName', style: _captionDim),
        ],
        const SizedBox(height: 8),
      ];
      if (r != null && r.kind == 'on_cable') {
        lines.add(_infoBar(Icons.check_circle_outline, okColor,
            'صدای برنامه روی CABLE Input است. مسیر درست است.'));
      } else if (r != null && r.kind == 'elsewhere') {
        lines.add(_infoBar(Icons.warning_amber_outlined, warnColor,
            'صدای برنامه هنوز روی ${r.device} پخش می‌شود. صدایش در ضبط نخواهد بود. خروجی آن باید خودکار روی CABLE Input گذاشته شده باشد؛ اگر برنامه در حال پخش است، دوباره «کابل مجازی» را انتخاب کنید.'));
      } else {
        lines.add(Text(
            'هنوز صدایی از این برنامه نیامده است. چیزی در آن پخش کنید تا مسیر بررسی شود.',
            style: _captionDim));
      }
      return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: lines);
    }
    if (_audioMode == AudioMode.app) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
              'صدا فقط از برنامهٔ انتخاب‌شده گرفته می‌شود. بقیهٔ برنامه‌ها در ضبط نیستند.',
              style: TextStyle(height: 1.5)),
          const SizedBox(height: 8),
          if (_cable != null)
            _infoBar(Icons.info_outline, accent,
                'برای بی‌صدا کردن خود برنامه، «کابل مجازی» را انتخاب کنید. بدون آن، ویندوز صدای برنامه را قطع نمی‌کند.')
          else ...[
            _infoBar(Icons.warning_amber_outlined, warnColor,
                'ویندوز بدون دستگاه صدای مجازی نمی‌تواند یک برنامه را از بلندگو قطع کند. درایور VB-CABLE را نصب کنید تا این گزینه را داشته باشید.'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed: _driver.isBusy ? null : _installDriver,
                  style: _secondaryStyle,
                  child: const Text('دانلود و نصب خودکار درایور'),
                ),
                OutlinedButton(
                  onPressed: _installManual,
                  style: _secondaryStyle,
                  child: const Text('نصب دستی…'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    await _detectCable();
                    if (!mounted) return;
                    setState(() {
                      _message = _cable != null
                          ? 'کابل مجازی پیدا شد.'
                          : 'کابل مجازی هنوز پیدا نشد. بعد از نصب درایور ویندوز را ری‌استارت کنید.';
                      _messageOk = _cable != null;
                    });
                  },
                  style: _secondaryStyle,
                  child: const Text('تشخیص دوباره'),
                ),
                TextButton(
                  onPressed: () =>
                      engine.openUrl('https://vb-audio.com/Cable/'),
                  style: _ghostStyle,
                  child: const Text('صفحهٔ سازنده'),
                ),
              ],
            ),
          ],
        ],
      );
    }
    return const SizedBox.shrink();
  }

  Widget _driverPanel(bool recording) {
    final missing = _cable == null;
    if (_driver.isBusy) {
      String line;
      double? pct;
      switch (_driver.kind) {
        case 'downloading':
          if (_driver.total > 0) {
            pct = (_driver.received / _driver.total * 100).clamp(0, 100);
            line = 'در حال دانلود درایور کابل… ${pct.toStringAsFixed(0)}٪';
          } else {
            line = 'در حال دانلود درایور کابل…';
          }
        case 'extracting':
          line = 'در حال آماده‌سازی فایل‌های درایور…';
          pct = 100;
        case 'launching':
          line = 'در حال باز کردن نصب‌کنندهٔ درایور…';
          pct = 100;
        case 'waiting':
          line =
              'نصب‌کنندهٔ درایور باز است. نصب را تمام کنید. پنجرهٔ برنامه می‌تواند باز بماند.';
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
    if (missing && !_bannerDismissed) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: _infoBar(
          Icons.warning_amber_outlined,
          warnColor,
          'درایور کابل مجازی (VB-CABLE) روی این کامپیوتر نصب نیست. بدون آن نمی‌توان یک برنامه را از بلندگو قطع کرد و صدایش را فقط در ضبط آورد.',
          actions: [
            ElevatedButton(
              onPressed: recording ? null : _installDriver,
              style: _secondaryStyle,
              child: const Text('دانلود و نصب درایور کابل'),
            ),
          ],
          onClose: () => setState(() => _bannerDismissed = true),
        ),
      );
    }
    if (missing && _bannerDismissed) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: _infoBar(
          Icons.warning_amber_outlined,
          warnColor,
          'کابل مجازی نصب نیست.',
          actions: [
            OutlinedButton(
              onPressed: recording ? null : _installDriver,
              style: _secondaryStyle,
              child: const Text('دانلود و نصب درایور کابل'),
            ),
            TextButton(
              onPressed: () => engine.openUrl('https://vb-audio.com/Cable/'),
              style: _ghostStyle,
              child: const Text('صفحهٔ سازنده'),
            ),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildCommandBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      decoration: const BoxDecoration(
        color: micaAlt,
        border: Border(top: BorderSide(color: strokeColor)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_message != null)
            Padding(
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
          Row(
            children: [
              Text(_fmtTime(_elapsed),
                  style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()])),
              if (_recording) ...[
                const SizedBox(width: 16),
                Text('$_frames فریم · ${_fmtSize(_size)}',
                    style: TextStyle(color: textDim, fontSize: 12)),
              ],
              const Spacer(),
              Tooltip(
                message: _recording
                    ? 'توقف ضبط (Ctrl+Enter)'
                    : 'شروع ضبط (Ctrl+Enter)',
                child: ElevatedButton.icon(
                  onPressed: _recording
                      ? _stopRecording
                      : (_screenMode || _selectedHwnd != null)
                          ? _startRecording
                          : null, // disabled until the user picks a source
                  style: _recording ? _stopStyle : _primaryStyle,
                  icon: Icon(_recording ? Icons.stop : Icons.circle,
                      size: 14),
                  label: Text(_recording ? 'توقف ضبط' : 'شروع ضبط'),

                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
