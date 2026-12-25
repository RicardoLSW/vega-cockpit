import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../model.dart';
import 'release.dart';

const sizeLimit = 384 * 1024 * 1024;
const installerArgument = '--vega-update';
const trialArgument = '--vega-trial';
const restoreArgument = '--vega-restore';
const _versionFile = 'data/flutter_assets/assets/version.txt';
const _prefix = '.vega-update-';
Directory get runtime => File(Platform.resolvedExecutable).parent;
File _file(Directory root, String name) => File(p.join(root.path, name));

Target edition(Directory root) {
  try {
    if (Abi.current() != Abi.windowsX64) return Target.unknown;
    return switch (_file(root, 'vega-edition.txt').readAsStringSync()) {
      'installed-x64' => Target.installed,
      'portable-x64' => Target.portable,
      _ => Target.unknown,
    };
  } on FileSystemException {
    return Target.unknown;
  }
}

// Only the two private runtime directories and distributable files are
// replaceable. Never move the whole portable directory or Inno's uninstaller.
bool _owned(String name) =>
    const {
      'cockpit.exe',
      'vega-host.exe',
      'SDK-LICENSE.txt',
      '首次使用.txt',
      'data',
      'cockpit-web',
    }.contains(name) ||
    RegExp(r'^[a-zA-Z0-9_.-]+\.dll$').hasMatch(name);

bool validEntry(String name) {
  final parts = name.split('/');
  if (!_owned(parts.first) ||
      (parts.length > 1 && !['data', 'cockpit-web'].contains(parts.first))) {
    return false;
  }
  return parts.every(
    (s) =>
        s.isNotEmpty &&
        !s.endsWith('.') &&
        !s.endsWith(' ') &&
        !RegExp(r'[\\:\x00-\x1f<>"|?*]').hasMatch(s) &&
        !RegExp(
          r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)',
          caseSensitive: false,
        ).hasMatch(s),
  );
}

void _requireSpace(String path, int needed) {
  if (!Platform.isWindows) return;
  final free = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Int32 Function(
          Pointer<Utf16>,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
        ),
        int Function(
          Pointer<Utf16>,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
        )
      >('GetDiskFreeSpaceExW');
  using((arena) {
    final bytes = arena<Uint64>();
    if (free(path.toNativeUtf16(allocator: arena), bytes, nullptr, nullptr) ==
            0 ||
        bytes.value < needed + 64 * 1024 * 1024) {
      throw noAccess;
    }
  });
}

/// Verify again in the independent process. Use the *same bytes* for the
/// signature-bound digest and extraction, never a separately reopened path.
Future<void> unpack(
  Directory stage,
  String version,
  String destination, {
  String pin = releaseKey,
}) async {
  final digest = await verifyManifest(
    _file(stage, 'SHA256SUMS').readAsBytesSync(),
    _file(stage, 'SHA256SUMS.sig').readAsBytesSync(),
    'VEGA-$version-Windows-x64.zip',
    pin,
  );
  final file = _file(stage, 'payload');
  if (file.lengthSync() > sizeLimit) throw untrusted;
  final bytes = file.readAsBytesSync();
  if (sha256.convert(bytes).toString() != digest) throw untrusted;
  final archive = ZipDecoder().decodeBytes(
    bytes,
    verify: true,
    throwOnError: true,
  );
  final out = Directory(p.join(stage.path, destination));
  if (FileSystemEntity.typeSync(out.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw untrusted;
  }
  final entries = <String>{};
  var size = 0;
  for (final item in archive) {
    size += item.size;
    if (!item.isFile ||
        item.isSymbolicLink ||
        size > 1024 * 1024 * 1024 ||
        !entries.add(item.name.toLowerCase()) ||
        (item.name != 'vega-edition.txt' && !validEntry(item.name))) {
      throw untrusted;
    }
  }
  _requireSpace(stage.path, size);
  out.createSync();
  for (final item in archive) {
    if (item.name == 'vega-edition.txt') continue;
    final dest = _file(out, item.name);
    dest.parent.createSync(recursive: true);
    dest.createSync(exclusive: true);
    dest.writeAsBytesSync(item.content);
  }
  for (final name in [
    'cockpit.exe',
    'vega-host.exe',
    'flutter_windows.dll',
    'data/app.so',
    'cockpit-web/index.html',
    _versionFile,
  ]) {
    if (!_file(out, name).existsSync()) throw untrusted;
  }
  if (_file(out, _versionFile).readAsStringSync() != version) throw untrusted;
}

// Keep the isolate closure separate from callbacks that capture HTTP clients,
// native process handles and the host pipe (none of which are sendable).
Future<void> _unpackAsync(Directory stage, String version, String folder) =>
    Isolate.run(() => unpack(stage, version, folder));

enum Boot { updated, restored, repair }

// Never try to move the runtime underneath a process whose exit we cannot prove.
class _StillRunning implements Exception {}

/// Every rename is on the installation volume. Undo only renames which
/// actually succeeded, in reverse order, including a partially applied pair.
Future<Boot> swapRuntime(
  Directory stage,
  Future<bool> Function(bool rollback) boot,
) async {
  final backup = Directory(p.join(stage.path, 'previous'));
  final undo = <void Function()>[];
  void move(FileSystemEntity entity, String path) {
    final original = entity.path;
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw noAccess;
    }
    final moved = entity.renameSync(path);
    undo.add(() => moved.renameSync(original));
  }

  try {
    backup.createSync();
    final next = Directory(p.join(stage.path, 'next'))
        .listSync(followLinks: false);
    if (next.isEmpty) throw untrusted;
    for (final source in next) {
      final name = p.basename(source.path);
      if (!_owned(name) || source is Link) throw untrusted;
      final dest = p.join(stage.parent.path, name);
      final type = FileSystemEntity.typeSync(dest, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        if (type != source.statSync().type) throw noAccess;
        move(
          source is Directory ? Directory(dest) : File(dest),
          p.join(backup.path, name),
        );
      }
      move(source, dest);
    }
    if (await boot(false)) return Boot.updated;
  } on _StillRunning {
    return Boot.repair;
  } on Object {
    // The old build isn't considered restored until it too reports ready.
  }
  try {
    for (final undoMove in undo.reversed) {
      undoMove();
    }
    if (await boot(true)) return Boot.restored;
  } on Object {
    // Keep the original backup on disk when any restore step was uncertain.
  }
  return Boot.repair;
}

// Observe only the exact process we launched (or the original parent). No
// process-name search, taskkill, elevation, shell, or system restart.
class _ProcessWatch {
  _ProcessWatch(int id) : handle = _open(0x00100000, 0, id);
  final int handle;
  static final _dll = DynamicLibrary.open('kernel32.dll');
  static final _open = _dll
      .lookupFunction<
        IntPtr Function(Uint32, Int32, Uint32),
        int Function(int, int, int)
      >('OpenProcess');
  static final _wait = _dll
      .lookupFunction<Uint32 Function(IntPtr, Uint32), int Function(int, int)>(
        'WaitForSingleObject',
      );
  static final _close = _dll
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  bool get exited => handle != 0 && _wait(handle, 0) == 0;
  void close() {
    if (handle != 0) _close(handle);
  }
}

Future<bool> _until(bool Function() ready, {int seconds = 40}) async {
  final clock = Stopwatch()..start();
  while (!ready()) {
    if (clock.elapsed.inSeconds >= seconds) return false;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return true;
}

Future<Process> _launch(Directory folder, List<String> args) => Process.start(
  _file(folder, 'cockpit.exe').path,
  args,
  workingDirectory: folder.path,
  mode: ProcessStartMode.detached,
);

/// The signed Flutter runtime doubles as an independent updater. It runs in
/// its own directory without starting a second Rust host or opening the vault.
Future<void> handoff(
  Directory stage,
  Release release,
  Target kind,
  LocalHost host,
  String ticket,
  GitHub source,
  Progress progress,
) async {
  final version = release.version;
  await _unpackAsync(stage, version, 'runner');
  source.check();
  final helper = await _launch(Directory(p.join(stage.path, 'runner')), [
    installerArgument,
    '$pid',
  ]);
  final watch = _ProcessWatch(helper.pid);
  var committed = false;
  try {
    final prepared = _file(stage, 'prepared');
    if (watch.handle == 0 ||
        !await _until(
          () => source.cancelled || watch.exited || prepared.existsSync(),
          seconds: 90,
        ) ||
        watch.exited) {
      throw noAccess;
    }
    source.check();
    if (prepared.readAsStringSync() != '$pid:$version' ||
        edition(stage.parent) != kind) {
      throw untrusted;
    }
    // Flush before closing the host. Atomic rename prevents the helper from
    // ever observing a half-written authorization.
    final commit = _file(stage, 'commit.tmp')
      ..writeAsStringSync('$pid', flush: true);
    progress(Phase.installing, version: version);
    await host.request('commit_update', {'ticket': ticket});
    commit.renameSync(_file(stage, 'commit').path);
    committed = true;
    await host.quit();
  } finally {
    if (!committed) {
      _file(stage, 'cancel').createSync();
      await _until(() => watch.exited, seconds: 10);
    }
    watch.close();
  }
}

bool _validStage(String name) =>
    RegExp(r'^\.vega-update-[a-zA-Z0-9_-]{5,64}$').hasMatch(name);

Future<Boot?> install(int parent, String version, Progress progress) async {
  final stage = runtime.parent;
  if (p.basename(runtime.path) != 'runner' ||
      !_validStage(p.basename(stage.path)) ||
      !edition(stage.parent).windows) {
    throw untrusted;
  }
  final owner = _ProcessWatch(parent);
  if (owner.handle == 0) throw untrusted;
  try {
    final previous = _file(stage.parent, _versionFile).readAsStringSync();
    if (Release.parse({
          'tag_name': 'v$version',
          'draft': false,
          'prerelease': false,
        }).compare(previous) <=
        0) {
      throw untrusted;
    }
    await _unpackAsync(stage, version, 'next');
    // Detect conflicts before any user session is interrupted.
    for (final entry in Directory(
      p.join(stage.path, 'next'),
    ).listSync(followLinks: false)) {
      final dest = p.join(stage.parent.path, p.basename(entry.path));
      final type = FileSystemEntity.typeSync(dest, followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          type != entry.statSync().type) {
        throw noAccess;
      }
    }
    if (owner.exited || _file(stage, 'cancel').existsSync()) return null;
    _file(stage, 'prepared.tmp')
      ..writeAsStringSync('$parent:$version', flush: true)
      ..renameSync(_file(stage, 'prepared').path);
    final commit = _file(stage, 'commit');
    if (!await _until(
          () =>
              commit.existsSync() ||
              owner.exited ||
              _file(stage, 'cancel').existsSync(),
        ) ||
        !commit.existsSync() ||
        commit.readAsStringSync() != '$parent') {
      return null;
    }
    progress(Phase.installing, version: version);
    if (!await _until(() => owner.exited, seconds: 20)) return Boot.repair;
    return await swapRuntime(stage, (rollback) async {
      final mode = rollback ? restoreArgument : trialArgument;
      final expected = rollback ? previous : version;
      progress(Phase.restarting, version: expected);
      final child = await _launch(stage.parent, [mode, p.basename(stage.path)]);
      final watch = _ProcessWatch(child.pid);
      try {
        final ready = _file(stage, '$mode.ready');
        if (watch.handle == 0) throw _StillRunning();
        if (await _until(() => watch.exited || ready.existsSync()) &&
            !watch.exited &&
            ready.readAsStringSync() == '${child.pid}:$expected') {
          _file(stage, '$mode.tmp')
            ..writeAsStringSync('${child.pid}:$pid', flush: true)
            ..renameSync(_file(stage, '$mode.ok').path);
          return true;
        }
        // Without an acknowledgement a trial instance closes itself. Wait
        // for its host and UI to release their handles before restoring.
        if (!await _until(() => watch.exited, seconds: 25)) {
          throw _StillRunning();
        }
        return false;
      } on FileSystemException {
        if (!watch.exited) throw _StillRunning();
        return false;
      } finally {
        watch.close();
      }
    });
  } finally {
    owner.close();
  }
}

Future<Boot> acknowledge(List<String> args, String version) async {
  final mode = args.first;
  if (args.length != 2 ||
      !_validStage(args.last) ||
      ![trialArgument, restoreArgument].contains(mode)) {
    throw untrusted;
  }
  final stage = Directory(p.join(runtime.path, args.last));
  if (FileSystemEntity.typeSync(stage.path, followLinks: false) !=
          FileSystemEntityType.directory ||
      !_file(stage, 'commit').existsSync()) {
    throw untrusted;
  }
  _file(stage, '$mode.tmp')
    ..writeAsStringSync('$pid:$version', flush: true)
    ..renameSync(_file(stage, '$mode.ready').path);
  if (!await _until(() => _file(stage, '$mode.ok').existsSync(), seconds: 12)) {
    throw untrusted;
  }
  final ids = _file(stage, '$mode.ok').readAsStringSync().split(':');
  if (ids.length != 2 || ids.first != '$pid') throw untrusted;
  unawaited(_cleanTransfer(stage, int.parse(ids.last)));
  return mode == trialArgument ? Boot.updated : Boot.restored;
}

Future<void> _cleanTransfer(Directory stage, int helper) async {
  final watch = _ProcessWatch(helper);
  try {
    if (watch.handle != 0 && !await _until(() => watch.exited, seconds: 10)) {
      return;
    }
    // Only discard the transfer and the two scratch copies. Keep previous
    // for manual recovery; never recurse into a user-selected directory.
    for (final name in ['payload', 'runner', 'next']) {
      final path = p.join(stage.path, name);
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.file) await File(path).delete();
      if (type == FileSystemEntityType.directory && name != 'payload') {
        await Directory(path).delete(recursive: true);
      }
    }
  } on FileSystemException {
    // A shell or scanner may still hold the files; don't retry on a later boot.
  } finally {
    watch.close();
  }
}

Directory newStage() {
  _requireSpace(runtime.path, 0);
  return runtime.createTempSync(_prefix);
}
