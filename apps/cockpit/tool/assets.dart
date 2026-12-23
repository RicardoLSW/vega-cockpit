// Run from apps/cockpit after pub get. No network access at runtime.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

void pinned(String name, String blob, String hash) {
  final out = File('assets/$name');
  if (out.existsSync() &&
      sha256.convert(out.readAsBytesSync()).toString() == hash) {
    return;
  }
  final gh = Platform.environment['MULTICA_GH_PATH'] ?? 'gh';
  final result = Process.runSync(gh, [
    'api',
    'repos/notofonts/noto-cjk/git/blobs/$blob',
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
  File('../desktop/src-tauri/icons/icon.ico').copySync('assets/icon.ico');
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
