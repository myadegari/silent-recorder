import 'dart:async';
import 'dart:convert';
import 'dart:io';

class EngineException implements Exception {
  final String message;
  EngineException(this.message);

  @override
  String toString() => message;
}

class WindowInfo {
  final int hwnd;
  final String title;
  final int pid;
  final String processName;
  final int x;
  final int y;
  final int width;
  final int height;
  final String subtitle;

  const WindowInfo({
    required this.hwnd,
    required this.title,
    required this.pid,
    required this.processName,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.subtitle,
  });

  factory WindowInfo.fromJson(Map<String, dynamic> j) => WindowInfo(
        hwnd: (j['hwnd'] as num?)?.toInt() ?? 0,
        title: j['title'] as String? ?? '',
        pid: (j['pid'] as num?)?.toInt() ?? 0,
        processName: j['process_name'] as String? ?? '',
        x: (j['x'] as num?)?.toInt() ?? 0,
        y: (j['y'] as num?)?.toInt() ?? 0,
        width: (j['width'] as num?)?.toInt() ?? 0,
        height: (j['height'] as num?)?.toInt() ?? 0,
        subtitle: j['subtitle'] as String? ?? '',
      );
}

class CableDevice {
  final String id;
  final String name;
  const CableDevice({required this.id, required this.name});

  factory CableDevice.fromJson(Map<String, dynamic> j) => CableDevice(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
      );
}

class RoutingInfo {
  final String kind; // on_cable | elsewhere | no_audio
  final String device;
  const RoutingInfo({required this.kind, this.device = ''});

  factory RoutingInfo.fromJson(Map<String, dynamic> j) => RoutingInfo(
        kind: j['kind'] as String? ?? 'no_audio',
        device: j['device'] as String? ?? '',
      );
}

class DriverState {
  final String kind; // idle downloading extracting launching waiting done reboot failed
  final int received;
  final int total;
  final String error;

  const DriverState({
    required this.kind,
    this.received = 0,
    this.total = 0,
    this.error = '',
  });

  bool get isBusy =>
      kind == 'downloading' ||
      kind == 'extracting' ||
      kind == 'launching' ||
      kind == 'waiting';

  factory DriverState.fromJson(Map<String, dynamic> j) => DriverState(
        kind: j['kind'] as String? ?? 'idle',
        received: (j['received'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt() ?? 0,
        error: j['error'] as String? ?? '',
      );
}

class RecordingStatus {
  final bool recording;
  final int elapsedSecs;
  final int frames;
  final int sizeBytes;
  final String path;

  /// Set when the engine reports that a running recording stopped on its
  /// own (ffmpeg ended, or the audio path failed).
  final String error;

  /// First audio capture error while the video keeps running.
  final String audioError;

  const RecordingStatus({
    required this.recording,
    this.elapsedSecs = 0,
    this.frames = 0,
    this.sizeBytes = 0,
    this.path = '',
    this.error = '',
    this.audioError = '',
  });

  factory RecordingStatus.fromJson(Map<String, dynamic> j) => RecordingStatus(
        recording: j['recording'] as bool? ?? false,
        elapsedSecs: (j['elapsed_secs'] as num?)?.toInt() ?? 0,
        frames: (j['frames'] as num?)?.toInt() ?? 0,
        sizeBytes: (j['size_bytes'] as num?)?.toInt() ?? 0,
        path: j['path'] as String? ?? '',
        error: j['error'] as String? ?? '',
        audioError: j['audio_error'] as String? ?? '',
      );
}

/// Talks to sr-engine.exe over stdin/stdout, one JSON object per line.
class EngineClient {
  Process? _proc;
  int _nextId = 1;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  final _events = StreamController<Map<String, dynamic>>.broadcast();
  final List<String> _stderrTail = [];

  Stream<Map<String, dynamic>> get events => _events.stream;

  /// Last error output from the engine, for error messages.
  String get lastStderr => _stderrTail.join('\n');

  static String _enginePath() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    return '$exeDir\\sr-engine.exe';
  }

  /// Starts the engine if it is not running. A failed start leaves the
  /// client ready for another try (the retry button in the UI).
  Future<void> start() async {
    if (_proc != null) return;
    final path = _enginePath();
    if (!File(path).existsSync()) {
      throw EngineException(
          'sr-engine.exe is missing. Expected it here: $path\n'
          'Keep sr-engine.exe in the same folder as the app, then start the app again.');
    }
    final ffmpeg = _ffmpegPath(path);
    if (ffmpeg == null) {
      throw EngineException(
          'ffmpeg.exe is missing. Expected it next to the app or in its binaries folder.\n'
          'Reinstall Silent Recorder, or put ffmpeg.exe back and start the app again.');
    }
    final proc = await Process.start(path, const [],
        mode: ProcessStartMode.normal);
    _proc = proc;
    _stderrTail.clear();
    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onDone: () => _onExit(proc));
    proc.stderr.transform(utf8.decoder).listen((chunk) {
      for (final line in const LineSplitter().convert(chunk)) {
        if (line.trim().isEmpty) continue;
        _stderrTail.add(line);
        if (_stderrTail.length > 20) _stderrTail.removeAt(0);
      }
    });
    try {
      await call('ping');
    } catch (e) {
      // Do not leave a dead or half-started process marked as running.
      if (identical(_proc, proc)) _proc = null;
      try {
        proc.kill();
      } catch (_) {}
      rethrow;
    }
  }

  /// ffmpeg.exe next to the engine or in its binaries folder.
  static String? _ffmpegPath(String enginePath) {
    final dir = File(enginePath).parent.path;
    for (final candidate in ['$dir\\binaries\\ffmpeg.exe', '$dir\\ffmpeg.exe']) {
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  void _onExit(Process proc) {
    if (!identical(_proc, proc)) return;
    _proc = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(EngineException('engine exited'));
    }
    _pending.clear();
    if (!_events.isClosed) _events.add({'event': 'engine_exit'});
  }

  void _onLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(trimmed) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (msg.containsKey('event')) {
      if (!_events.isClosed) _events.add(msg);
      return;
    }
    final id = (msg['id'] as num?)?.toInt();
    if (id == null) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    if (msg['ok'] == true) {
      completer.complete((msg['result'] as Map<String, dynamic>?) ?? {});
    } else {
      completer.completeError(
          EngineException(msg['error']?.toString() ?? 'engine error'));
    }
  }

  /// Sends one command. [timeout] defaults to 30 seconds; long commands
  /// such as a folder picker pass a long timeout or null (no limit).
  Future<Map<String, dynamic>> call(String cmd,
      [Map<String, dynamic> args = const {}, Duration? timeout]) async {
    final proc = _proc;
    if (proc == null) throw EngineException('engine is not running');
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    final req = <String, dynamic>{'id': id, 'cmd': cmd, ...args};
    proc.stdin.write('${jsonEncode(req)}\n');
    await proc.stdin.flush();
    final future = completer.future;
    if (timeout == null) return future;
    return future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw EngineException('timeout waiting for engine: $cmd');
      },
    );
  }

  Future<void> shutdown() async {
    final proc = _proc;
    _proc = null;
    if (proc == null) return;
    try {
      proc.stdin.close();
    } catch (_) {}
    try {
      await proc.exitCode.timeout(const Duration(seconds: 2));
    } catch (_) {
      proc.kill();
    }
  }

  // ---- typed helpers -------------------------------------------------------

  Future<List<WindowInfo>> listWindows() async {
    final r = await call('list_windows');
    final list = (r['windows'] as List?) ?? const [];
    return list
        .map((e) => WindowInfo.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<CableDevice?> detectCable() async {
    final r = await call('detect_cable');
    final cable = r['cable'];
    if (cable == null) return null;
    return CableDevice.fromJson(cable as Map<String, dynamic>);
  }

  Future<RoutingInfo> routing(int pid) async {
    final r = await call('routing', {'pid': pid});
    return RoutingInfo.fromJson(r);
  }

  Future<void> routeToCable(int pid) async =>
      call('route_to_cable', {'pid': pid});

  Future<void> unroute() async => call('unroute');

  Future<String> startRecording(Map<String, dynamic> settings) async {
    // ffmpeg start and capture warm-up can take a few seconds.
    final r = await call('start_recording', settings, const Duration(minutes: 2));
    return r['path'] as String? ?? '';
  }

  Future<String> stopRecording() async {
    // Stopping waits for ffmpeg to finalize the MP4 (up to 10 seconds).
    final r = await call('stop_recording', const {}, const Duration(minutes: 1));
    return r['path'] as String? ?? '';
  }

  Future<RecordingStatus> recordingStatus() async {
    final r = await call('recording_status');
    return RecordingStatus.fromJson(r);
  }

  Future<bool> installDriver() async {
    final r = await call('install_driver');
    return r['started'] as bool? ?? false;
  }

  Future<void> installDriverManual(String? path) async {
    await call('install_driver_manual', {'path': path ?? ''});
  }

  Future<void> openUrl(String url) async => call('open_url', {'url': url});

  Future<void> showInFolder(String path) async =>
      call('show_in_folder', {'path': path});

  /// Folder picker: the engine is blocked until the user closes the dialog,
  /// so there is no timeout here.
  Future<String?> pickFolder() async {
    final r = await call('pick_folder', const {}, null);
    return r['path'] as String?;
  }

  /// File picker for the driver setup: no timeout, like [pickFolder].
  Future<String?> pickSetupFile() async {
    final r = await call('pick_setup_file', const {}, null);
    return r['path'] as String?;
  }
}
