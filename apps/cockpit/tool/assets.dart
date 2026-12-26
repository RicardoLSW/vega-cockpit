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
  // Half-em Latin and symbols, full-em CJK. Both available offline.
  pinned(
    'Inconsolata.ttf',
    '94747bd08d6314fa643f0bfbdf2ab70fd02f7aec',
    '23ded25b447074d00659392bf9b1123d89df55cb07b0ad9bfef3366d199b5fcb',
    repo: 'google/fonts',
  );
  pinned(
    'Inconsolata-OFL.txt',
    '65f04cae46c0b8c7b0cd143adc6d09952497d28d',
    '29bd0cfd0fb2a45f9b057c834a057724bae1f63b525a8ac83d3e7525706d9f80',
    repo: 'google/fonts',
  );
  pinned(
    'NotoSansMonoCJKsc-Bold.otf',
    'e62938aec8a5bb2bbbae7282dd6d564ab92eef90',
    'a452fedfc0619e43e080b7b861ce34cbd3ec4fbcea495bf8c402a5a02a5dcbdc',
  );
  pinned(
    'OFL.txt',
    'd952d62c065f3f35fb83a173496e90b21525aef3',
    '6a73f9541c2de74158c0e7cf6b0a58ef774f5a780bf191f2d7ec9cc53efe2bf2',
  );
}
