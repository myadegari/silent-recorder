import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Checks GitHub Releases for a newer build, downloads the setup file
/// with the user's OK, and starts the installer.
///
/// The app version comes from the installed build (`appVersion below,
/// kept in step with Cargo.toml and installer/silent-recorder.iss`).
/// Releases are tagged `v<version>` and carry `SilentRecorder-Setup.exe`
/// as an asset, published by `.github/workflows/release.yml`.

/// Current app version. Bump together with Cargo.toml and the
/// installer script version.
const String appVersion = '0.2.1';

const String _repo = 'myadegari/silent-recorder';
const String _assetName = 'SilentRecorder-Setup.exe';

/// One newer release found on GitHub.
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.downloadUrl,
    required this.pageUrl,
    required this.sizeBytes,
  });

  /// Version without the leading `v`, for example `0.3.0`.
  final String version;
  final String downloadUrl;
  final String pageUrl;
  final int sizeBytes;
}

/// `1` when [a] is newer than [b], `-1` when older, `0` when equal.
/// Parts are compared as numbers; missing parts count as zero, so
/// `0.2` equals `0.2.0`.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .trim()
      .removePrefix('v')
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final pa = parts(a);
  final pb = parts(b);
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < n; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x > y ? 1 : -1;
  }
  return 0;
}

extension on String {
  String removePrefix(String prefix) =>
      startsWith(prefix) ? substring(prefix.length) : this;
}

/// Looks up the latest release. Returns null when this build is already
/// current (or newer). Throws when the lookup fails, so the caller can
/// tell "no update" apart from "could not check".
Future<UpdateInfo?> checkForUpdate() async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(
        Uri.parse('https://api.github.com/repos/$_repo/releases/latest'))
      .timeout(const Duration(seconds: 15));
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    req.headers.set(HttpHeaders.userAgentHeader, 'SilentRecorder/$appVersion');
    final res = await req.close().timeout(const Duration(seconds: 15));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) {
      throw HttpException('GitHub answered ${res.statusCode}');
    }
    final json = jsonDecode(body) as Map<String, dynamic>;
    final tag = (json['tag_name'] as String?)?.trim() ?? '';
    if (tag.isEmpty || compareVersions(tag, appVersion) <= 0) return null;
    final assets = (json['assets'] as List?) ?? const [];
    for (final a in assets) {
      final asset = a as Map<String, dynamic>;
      if (asset['name'] == _assetName) {
        return UpdateInfo(
          version: tag.removePrefix('v'),
          downloadUrl: asset['browser_download_url'] as String,
          pageUrl: json['html_url'] as String? ?? '',
          sizeBytes: (asset['size'] as num?)?.toInt() ?? 0,
        );
      }
    }
    // Newer release without the setup asset: still an update, but the
    // caller can only send the user to the release page.
    return UpdateInfo(
      version: tag.removePrefix('v'),
      downloadUrl: '',
      pageUrl: json['html_url'] as String? ?? '',
      sizeBytes: 0,
    );
  } finally {
    client.close(force: true);
  }
}

/// Downloads the setup file to the temp folder and reports progress
/// (0..1, or -1 when the total size is unknown). Throws on failure;
/// a partial file is deleted first.
Future<File> downloadUpdate(
  UpdateInfo info, {
  required void Function(double progress) onProgress,
}) async {
  if (info.downloadUrl.isEmpty) {
    throw const HttpException('no download link');
  }
  final uri = Uri.parse(info.downloadUrl);
  final dir = Directory(
      '${Platform.environment['TEMP'] ?? Directory.systemTemp.path}\\SilentRecorderUpdate');
  await dir.create(recursive: true);
  final file = File('${dir.path}\\$_assetName');
  if (await file.exists()) await file.delete();

  final client = HttpClient();
  try {
    final res = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 30))
        .then((r) => r.close())
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw HttpException('download answered ${res.statusCode}');
    }
    final total = res.contentLength;
    var received = 0;
    final sink = file.openWrite();
    try {
      await for (final chunk in res) {
        sink.add(chunk);
        received += chunk.length;
        onProgress(total > 0 ? received / total : -1);
      }
    } catch (_) {
      await sink.close();
      if (await file.exists()) await file.delete().catchError((_) => file);
      rethrow;
    }
    await sink.close();
    if (info.sizeBytes > 0 && received != info.sizeBytes) {
      await file.delete().catchError((_) => file);
      throw const HttpException('download size mismatch');
    }
    return file;
  } finally {
    client.close(force: true);
  }
}

/// Opens the release page in the default browser.
Future<void> openReleasePage(UpdateInfo info) async {
  if (info.pageUrl.isEmpty) return;
  await Process.start('rundll32', ['url.dll,FileProtocolHandler', info.pageUrl],
      mode: ProcessStartMode.detached);
}

/// Starts the downloaded installer. Windows shows its own admin prompt;
/// the app then closes so the installer can replace its files.
Future<void> launchInstaller(File setup) async {
  await Process.start(setup.path, const [],
      mode: ProcessStartMode.detached,
      workingDirectory: setup.parent.path);
}
