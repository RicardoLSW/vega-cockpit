// Flutter bundles one native asset per ABI; Windows uses its stdio core.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

Future<void> main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final code = input.config.code;
  final android = code.targetOS == OS.android;
  if (!android && code.targetOS != OS.iOS) return;
  final env = <String, String>{};
  final String target;
  if (android) {
    target = switch (code.targetArchitecture) {
      Architecture.arm64 => 'aarch64-linux-android',
      Architecture.arm => 'armv7-linux-androideabi',
      Architecture.x64 => 'x86_64-linux-android',
      _ => throw UnsupportedError('Unsupported Android ABI'),
    };
    final prefix = 'CARGO_TARGET_${target.toUpperCase().replaceAll('-', '_')}';
    final clang = code.cCompiler?.compiler;
    if (clang == null) throw StateError('Android NDK clang required');
    final triple = target.replaceFirst('armv7-', 'armv7a-');
    env['${prefix}_LINKER'] = clang.toFilePath();
    env['${prefix}_RUSTFLAGS'] =
        '-C link-arg=--target=$triple${code.android.targetNdkApi} '
        '-C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-soname,libvega_direct.so';
  } else {
    target = code.iOS.targetSdk == IOSSdk.iPhoneOS
        ? 'aarch64-apple-ios'
        : code.targetArchitecture == Architecture.arm64
        ? 'aarch64-apple-ios-sim'
        : 'x86_64-apple-ios';
    final version = code.iOS.deploymentVersion;
    env['IPHONEOS_DEPLOYMENT_TARGET'] = '${version.major}.${version.minor}';
  }

  final root = input.packageRoot;
  final work = root.resolve('core/');
  final dest = input.outputDirectoryShared.resolve('cargo/');
  final process = await Process.start(
    'cargo',
    [
      'build',
      '--lib',
      '--release',
      '--locked',
      '--target',
      target,
      '--target-dir',
      dest.toFilePath(),
    ],
    workingDirectory: work.toFilePath(),
    environment: env,
    mode: ProcessStartMode.inheritStdio,
  );
  if (await process.exitCode != 0) {
    throw StateError('Cannot build VEGA for $target');
  }
  final name = android ? 'libvega_direct.so' : 'libvega_direct.dylib';
  final file = input.outputDirectory.resolve(name);
  await File.fromUri(dest.resolve('$target/release/$name'))
      .copy(file.toFilePath());
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'direct.dart',
      file: file,
      linkMode: DynamicLoadingBundled(),
    ),
  );
  final shared = root.resolve('../desktop/src-tauri/');
  output.dependencies.addAll([
    for (final source in ['Cargo.toml', 'Cargo.lock', 'build.rs', 'lib.rs'])
      work.resolve(source),
    for (final source in [
      'schema.rs',
      'src/session.rs',
      'src/telemetry.rs',
      'src/telemetry/deck.rs',
    ])
      shared.resolve(source),
    for (final proto in ['api', 'types'])
      shared.resolve('sdk-5.0.4/sc/game/telemetry/v1/$proto.proto'),
  ]);
});
