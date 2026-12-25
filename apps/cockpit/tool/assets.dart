// Run from apps/cockpit after pub get. No network access at runtime.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

void pinned(
  String name,
  String blob,
  String hash, {
  String repo = 'notofonts/noto-cjk',
}) {
  final out = File('assets/$name');
  if (out.existsSync() &&
      sha256.convert(out.readAsBytesSync()).toString() == hash) {
    return;
  }
  final gh = Platform.environment['MULTICA_GH_PATH'] ?? 'gh';
  final result = Process.runSync(gh, [
    'api',
    'repos/$repo/git/blobs/$blob',
    '--jq',
    '.content',
  ]);
  if (result.exitCode != 0) throw StateError('Cannot retrieve $name via gh');
  final bytes = base64Decode(
    (result.stdout as String).replaceAll(RegExp(r'\s'), ''),
  );
  if (sha256.convert(bytes).toString() != hash) {
    throw StateError('Incorrect digest: $name');
  }
  out.writeAsBytesSync(bytes);
}

void main() {
  final html = File('../desktop/web/index.html').readAsStringSync();
  final notice = RegExp(
    r'<pre>(Copyright \(c\) Cloud Imperium Games[\s\S]*?)</pre>',
  ).firstMatch(html)![1]!;
  Directory('assets').createSync();
  final version = RegExp(
    r'^version: (\d+\.\d+\.\d+)\+\d+',
    multiLine: true,
  ).firstMatch(File('pubspec.yaml').readAsStringSync())![1]!;
  File('assets/version.txt').writeAsStringSync(version);
  final license = StringBuffer(
    'CIG StarDeck · tools/sc-icons · 8e7c47f9f8834e31eb4363d9aff0d7fbd1ffc78b\n$notice\n',
  );
  final symbols = RegExp(
    r'<!-- ([^<>]+\.svg) -->\s*<symbol id="sc-([a-z_]+)" (.*?)</symbol>',
  );
  for (final m in symbols.allMatches(html)) {
    license.writeln('${m[2]}: ${m[1]}');
    File('assets/${m[2]}.svg').writeAsStringSync(
      '<svg xmlns="http://www.w3.org/2000/svg" ${m[3]}</svg>',
    );
  }
  if (!File('assets/flight.svg').existsSync()) {
    throw StateError('Missing instruments');
  }
  File('assets/sc-notice.txt').writeAsStringSync(license.toString());
  File('../desktop/src-tauri/sdk-5.0.4/LICENSE')
      .copySync('assets/SDK-LICENSE.txt');
  // Action names, categories and protected ids for the cockpit dock. This is display help
  // only; Games Telemetry Actions always remains the source of the roster.
  final catalog = RegExp(
    r'<script id="catalog" type="application/json">([\s\S]*?)</script>',
  ).firstMatch(html)![1]!;
  final decoded = jsonDecode(catalog);
  if (decoded is! Map<String, dynamic> ||
      decoded['feedback'] is! Map ||
      decoded['labels'] is! Map ||
      decoded['protected'] is! List) {
    throw StateError('Malformed desktop catalog');
  }
  File('assets/catalog.json').writeAsStringSync(
    '${const JsonEncoder.withIndent(' ').convert(decoded)}\n',
  );
  File('../desktop/src-tauri/icons/icon.ico').copySync('assets/icon.ico');
  // Metric-compatible with the prototype's Arial readouts on all targets.
  pinned(
    'Arimo.ttf',
    '428b8cb4539e4910832f64384b53ae73de91e423',
    'e43898b143ec826ac8cb4034816458a7047fbe0836558de2a1f8c6223ae3e0ca',
    repo: 'google/fonts',
  );
  pinned(
    'Arimo-OFL.txt',
    'd610cd5937b2dad697afc36c3853626b034dc62d',
    '11cce536cd2f3864d767003af5dcd739e2e15818cf2279b6175edeadd3960992',
    repo: 'google/fonts',
  );
  pinned(
    'NotoSansCJKsc-Bold.otf',
    'ff4c0450e8a5bf0290fbb6013a72dc61a10e8e56',
    'b5f0d1a190a7f9b43c310a8850630af12553df32c4c050543f9059732d9b4c0a',
  );
  pinned(
    'OFL.txt',
    'd952d62c065f3f35fb83a173496e90b21525aef3',
    '6a73f9541c2de74158c0e7cf6b0a58ef774f5a780bf191f2d7ec9cc53efe2bf2',
  );
}
