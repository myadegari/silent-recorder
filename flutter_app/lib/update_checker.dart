import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Checks GitHub Releases for a newer build, downloads the setup file
/// with the user's OK, and starts the installer.
///
/// The app version comes from the installed build (`appVersion below,
/// kept in step with Cargo.toml and installer/silent-recorder.iss`).
/// Releases are tagged `v<version>` and carry `SilentRecorder-Setup.exe`
/// as an asset, published by `.github/workflows/release.yml`.

/// Current app version. Bump together with Cargo.toml and the
/// installer script version.
const String appVersion = '0.2.2';

const String _repo = 'myadegari/silent-recorder';
const String _assetName = 'SilentRecorder-Setup.exe';

/// One newer release found on GitHub.
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.downloadUrl,
    required this.pageUrl,
    required this.sizeBytes,
    this.sha256 = '',
  });

  /// Version without the leading `v`, for example `0.3.0`.
  final String version;
  final String downloadUrl;
  final String pageUrl;
  final int sizeBytes;

  /// SHA256 of the setup file as published by GitHub, or empty when the
  /// release does not report one.
  final String sha256;
}

/// SHA256 of one file, as lowercase hex. Uses the digest GitHub reports for
/// each release asset, so a truncated or replaced download is rejected.
String sha256Hex(List<int> data) {
  const k = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];
  int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xFFFFFFFF;

  final bitLenLow = (data.length << 3) & 0xFFFFFFFF;
  final bitLenHigh = data.length >> 29;
  final padLen = (56 - (data.length + 1) % 64 + 64) % 64;
  final msg = Uint8List(data.length + 1 + padLen + 8);
  msg.setRange(0, data.length, data);
  msg[data.length] = 0x80;
  final lenPos = msg.length - 8;
  for (var i = 0; i < 4; i++) {
    msg[lenPos + i] = (bitLenHigh >> (24 - i * 8)) & 0xFF;
    msg[lenPos + 4 + i] = (bitLenLow >> (24 - i * 8)) & 0xFF;
  }

  var h0 = 0x6a09e667;
  var h1 = 0xbb67ae85;
  var h2 = 0x3c6ef372;
  var h3 = 0xa54ff53a;
  var h4 = 0x510e527f;
  var h5 = 0x9b05688c;
  var h6 = 0x1f83d9ab;
  var h7 = 0x5be0cd19;
  final w = Uint32List(64);
  for (var off = 0; off < msg.length; off += 64) {
    for (var i = 0; i < 16; i++) {
      final j = off + i * 4;
      w[i] = (msg[j] << 24) | (msg[j + 1] << 16) | (msg[j + 2] << 8) | msg[j + 3];
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
    }
    var a = h0, b = h1, c = h2, d = h3;
    var e = h4, f = h5, g = h6, h = h7;
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xFFFFFFFF) & g);
      final temp1 = (h + s1 + ch + k[i] + w[i]) & 0xFFFFFFFF;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xFFFFFFFF;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xFFFFFFFF;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xFFFFFFFF;
    }
    h0 = (h0 + a) & 0xFFFFFFFF;
    h1 = (h1 + b) & 0xFFFFFFFF;
    h2 = (h2 + c) & 0xFFFFFFFF;
    h3 = (h3 + d) & 0xFFFFFFFF;
    h4 = (h4 + e) & 0xFFFFFFFF;
    h5 = (h5 + f) & 0xFFFFFFFF;
    h6 = (h6 + g) & 0xFFFFFFFF;
    h7 = (h7 + h) & 0xFFFFFFFF;
  }
  return [h0, h1, h2, h3, h4, h5, h6, h7]
      .map((x) => x.toRadixString(16).padLeft(8, '0'))
      .join();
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
        final digest = (asset['digest'] as String? ?? '').trim().toLowerCase();
        return UpdateInfo(
          version: tag.removePrefix('v'),
          downloadUrl: asset['browser_download_url'] as String,
          pageUrl: json['html_url'] as String? ?? '',
          sizeBytes: (asset['size'] as num?)?.toInt() ?? 0,
          sha256: digest.startsWith('sha256:')
              ? digest.substring('sha256:'.length).trim()
              : '',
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
    if (info.sha256.isNotEmpty) {
      final actual = sha256Hex(await file.readAsBytes());
      if (actual != info.sha256) {
        await file.delete().catchError((_) => file);
        throw const HttpException('download hash mismatch');
      }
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
