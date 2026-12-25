import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

const project = 'https://github.com/RicardoLSW/vega-cockpit';
const releasesPage = '$project/releases';
const _redirects = {301, 302, 303, 307, 308};
// Pin the reviewed, raw Ed25519 public key in the bootstrap build. Never
// accept a key from Latest, the archive, user preferences or the network.
const releaseKey = String.fromEnvironment('VEGA_UPDATE_PUBLIC_KEY');

enum Target {
  installed('Windows · 安装版'),
  portable('Windows · 便携版'),
  unknown('Windows · 未识别'),
  android('Android'),
  ios('iOS · 自建');

  const Target(this.label);
  final String label;
  bool get windows => this == installed || this == portable;
  bool get automatic => windows || this == android;
}

enum Phase {
  checking,
  downloading,
  verifying,
  installing,
  restarting,
  system,
  success,
  restored,
  repair,
}

typedef Progress = void Function(
  Phase phase, {
  String? version,
  int received,
  int? total,
});

class UpdateFailure implements Exception {
  const UpdateFailure(this.title, this.detail, {this.wait = 0});
  final String title, detail;
  final int wait;
}

const untrusted = UpdateFailure('更新包校验失败', '无法验证发布签名或文件完整性。已阻止安装，请勿运行来源不明的文件。');
const missing = UpdateFailure('暂无适用更新包', '缺少当前平台的正式包或独立签名。本机版本未变，请稍后检查。');
const invalid = UpdateFailure('无法识别发布版本', '没有取得有效的正式版信息，不会安装。');
const noAccess = UpdateFailure('无法写入更新目录', '请检查目录权限和可用空间，不要强制覆盖。');
const interrupted = UpdateFailure('下载中断', '未开始安装，当前版本和连接不受影响。请检查网络后重试。');
const offline = UpdateFailure('无法连接 GitHub', '暂时无法判断是否有更新，请检查网络后重试。');

List<int> _parts(String value) {
  if (!RegExp(r'^(0|[1-9]\d{0,8})(\.(0|[1-9]\d{0,8})){2}$').hasMatch(value)) {
    throw invalid;
  }
  return value.split('.').map(int.parse).toList();
}

class Release {
  Release._(this.version, this.notes, this.date, this.assets);
  final String version, date;
  final List<String> notes;
  final Set<String> assets;
  String get zip => 'VEGA-$version-Windows-x64.zip';
  String get apk => 'VEGA-$version-Android.apk';

  factory Release.parse(Object? data) {
    if (data is! Map || data['draft'] != false || data['prerelease'] != false) {
      throw invalid;
    }
    final tag = data['tag_name'];
    if (tag is! String || !tag.startsWith('v')) throw invalid;
    final version = tag.substring(1);
    _parts(version);
    final notes = <String>[];
    for (final line in const LineSplitter().convert(
      data['body'] is String ? data['body'] : '',
    )) {
      if (line.startsWith('#') && notes.isNotEmpty) break;
      if (line.startsWith('- ') && line.length <= 512) {
        notes.add(line.substring(2));
      }
      if (notes.length == 50) break;
    }
    final published = data['published_at'];
    final date = published is String ? DateTime.tryParse(published) : null;
    final assets = <String>{};
    if (data['assets'] case final List list) {
      for (final item in list.whereType<Map>()) {
        if (item['name'] case final String name) {
          if (!assets.add(name)) throw invalid;
        }
      }
    }
    return Release._(
      version,
      notes,
      date?.toIso8601String().substring(0, 10) ?? '',
      assets,
    );
  }

  int compare(String current) {
    final a = _parts(version), b = _parts(current);
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i].compareTo(b[i]);
    }
    return 0;
  }
}

/// The detached signature authenticates the original bytes, including the
/// versioned filenames. A checksum from the same release alone is not trust.
Future<String> verifyManifest(
  List<int> sums,
  List<int> signature,
  String name,
  String pin,
) async {
  try {
    final key = base64Decode(pin);
    if (key.length != 32 ||
        signature.length != 64 ||
        sums.length > 8192 ||
        !await Ed25519().verify(
          sums,
          signature: Signature(
            signature,
            publicKey: SimplePublicKey(key, type: KeyPairType.ed25519),
          ),
        )) {
      throw untrusted;
    }
    final entries = <String, String>{};
    for (final line in const LineSplitter().convert(ascii.decode(sums))) {
      final match = RegExp(r'^([a-f0-9]{64})  ([A-Za-z0-9.\-]+)$')
          .firstMatch(line);
      if (match == null || entries.containsKey(match[2])) throw untrusted;
      entries[match[2]!] = match[1]!;
    }
    return entries[name] ?? (throw untrusted);
  } on Object {
    throw untrusted;
  }
}

class GitHub {
  GitHub(this.client);
  final http.Client client;
  bool cancelled = false;
  void close() {
    cancelled = true;
    client.close();
  }

  void check() {
    if (cancelled) throw interrupted;
  }

  // GitHub selects the latest non-draft, non-prerelease. Read only the
  // redirect; never follow it or infer a version from HTML or an asset URL.
  Future<Release> latest() async {
    final response = await _request(
      Uri.parse('$releasesPage/latest'),
      release: true,
    );
    await response.stream.listen(null).cancel();
    check();
    if (!_redirects.contains(response.statusCode)) throw invalid;
    final location = response.headers['location'] ?? '';
    final prefix = location.startsWith('/')
        ? '${Uri.parse(releasesPage).path}/tag/v'
        : '$releasesPage/tag/v';
    if (!location.startsWith(prefix)) throw untrusted;
    final version = location.substring(prefix.length);
    _parts(version);
    return Release._(version, const [], '', const {});
  }

  // Only a newer release needs notes or an asset inventory. The tag alone
  // cannot authorize any download; asset() requires a verified listing.
  Future<Release> details(Release tag) async {
    final url = Uri.https(
      'api.github.com',
      '/repos/RicardoLSW/vega-cockpit/releases/tags/v${tag.version}',
    );
    try {
      final bytes = await _bytes(url, 1024 * 1024);
      final release = Release.parse(jsonDecode(utf8.decode(bytes)));
      if (release.version != tag.version) throw invalid;
      return release;
    } on FormatException {
      throw invalid;
    }
  }

  Uri asset(Release release, String name) {
    if (!release.assets.contains(name)) throw missing;
    return Uri.parse('$project/releases/download/v${release.version}/$name');
  }

  Future<List<int>> _bytes(Uri url, int max) async {
    final data = <int>[];
    await for (final bytes in read(
      url,
      max,
    ).timeout(const Duration(seconds: 15))) {
      data.addAll(bytes);
    }
    return data;
  }

  Future<({List<int> sums, List<int> signature, String digest})> manifest(
    Release release,
    String name,
    String pin,
  ) async {
    asset(release, name);
    final sig = asset(release, 'SHA256SUMS.sig');
    final sums = await _bytes(asset(release, 'SHA256SUMS'), 8192);
    final signature = await _bytes(sig, 64);
    final digest = await verifyManifest(sums, signature, name, pin);
    return (sums: sums, signature: signature, digest: digest);
  }

  Future<http.StreamedResponse> _request(
    Uri url, {
    required bool release,
  }) async {
    check();
    final request = http.Request('GET', url)..followRedirects = false;
    request.headers['User-Agent'] = 'VEGA-Update';
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 12));
    final code = response.statusCode;
    if (code == 200 || _redirects.contains(code)) return response;
    final headers = response.headers;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final retry = _retrySeconds(headers['retry-after'], now);
    final exhausted = headers['x-ratelimit-remaining'] == '0';
    if (code == 403 && retry == null && !exhausted) {
      if (!await _rateLimitMessage(url, response)) {
        throw const UpdateFailure('GitHub 拒绝访问', '请检查网络或代理设置，或手动查看官方发布页。');
      }
    } else {
      await response.stream.listen(null).cancel();
    }
    check();
    if (code == 403 || code == 429) {
      final reset = int.tryParse(headers['x-ratelimit-reset'] ?? '');
      final wait =
          retry ??
          ((exhausted || code == 429) && reset != null && reset > now
              ? reset - now
              : 60);
      throw UpdateFailure(
        '检查过于频繁',
        'GitHub 已限制请求次数，请稍后重试。',
        wait: wait.clamp(1, 86400),
      );
    }
    if (code == 404) {
      throw release
          ? const UpdateFailure('未找到正式版', '尚未取得正式发布记录，请稍后检查。')
          : missing;
    }
    throw release ? offline : interrupted;
  }

  // Secondary limits can arrive with primary quota left and no Retry-After.
  // Inspect only a small API error, never display or log the response body.
  Future<bool> _rateLimitMessage(
    Uri url,
    http.StreamedResponse response,
  ) async {
    const limit = 4096;
    if (url.host != 'api.github.com' || (response.contentLength ?? 0) > limit) {
      await response.stream.listen(null).cancel();
      return false;
    }
    final data = <int>[];
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 2),
      )) {
        if (data.length + chunk.length > limit) return false;
        data.addAll(chunk);
      }
      if (jsonDecode(utf8.decode(data)) case {
        'message': final String message,
      }) {
        return message.startsWith('You have exceeded a secondary rate limit') ||
            message.startsWith('API rate limit exceeded');
      }
    } on FormatException {
      return false;
    }
    return false;
  }

  int? _retrySeconds(String? value, int now) {
    if (value == null) return null;
    final seconds = int.tryParse(value);
    if (seconds != null) return seconds >= 0 ? seconds : null;
    try {
      return HttpDate.parse(value).millisecondsSinceEpoch ~/ 1000 - now;
    } on Exception {
      return null;
    }
  }

  Stream<List<int>> read(
    Uri url,
    int limit, {
    void Function(int, int?)? progress,
  }) async* {
    final api = url.host == 'api.github.com';
    for (var hops = 0; hops < 3; hops++) {
      final response = await _request(url, release: api);
      if (_redirects.contains(response.statusCode)) {
        await response.stream.listen(null).cancel();
        final next = Uri.tryParse(response.headers['location'] ?? '');
        if (api ||
            next == null ||
            next.scheme != 'https' ||
            next.port != 443 ||
            next.userInfo.isNotEmpty ||
            next.host != 'release-assets.githubusercontent.com') {
          throw untrusted;
        }
        url = next;
        continue;
      }
      final total = response.contentLength;
      if (total != null && (total <= 0 || total > limit)) throw untrusted;
      var received = 0;
      await for (final bytes in response.stream.timeout(
        const Duration(seconds: 20),
      )) {
        check();
        received += bytes.length;
        if (received > limit || total != null && received > total) {
          throw untrusted;
        }
        progress?.call(received, total);
        yield bytes;
      }
      if (received == 0 || total != null && total != received) {
        throw interrupted;
      }
      return;
    }
    throw untrusted;
  }
}
