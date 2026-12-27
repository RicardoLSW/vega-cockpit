import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../model.dart';
import '../remote.dart';
import '../skyline.dart';
import 'release.dart';
import 'sheet.dart';
import 'windows.dart';

const _android = MethodChannel('vega/update');
Target get target => Platform.isWindows
    ? edition(runtime)
    : Platform.isAndroid
    ? Target.android
    : Target.ios;

// Shared across dialogs, never persisted. Installing a newer version always
// requires a fresh Latest redirect and a matching asset list.
class _LatestCache {
  _LatestCache(this.now);
  final DateTime Function() now;
  Release? value;
  DateTime? checkedAt;

  Release? get fresh {
    if (checkedAt == null) return null;
    final age = now().difference(checkedAt!);
    return age.isNegative || age >= const Duration(minutes: 1) ? null : value;
  }

  void save(Release release) {
    value = release;
    checkedAt = now();
  }
}

class UpdateJob extends ChangeNotifier {
  UpdateJob(this.session, this.current)
    : platform = target,
      _pin = releaseKey,
      _windowsRoot = runtime,
      _unmetered = null,
      _cache = _shared;
  @visibleForTesting
  UpdateJob.forTest(
    this.session,
    this.current,
    this.platform,
    this._pin, {
    DateTime Function() now = DateTime.now,
    Directory? windowsRoot,
    this._unmetered,
  }) : _cache = _LatestCache(now),
       _windowsRoot = windowsRoot ?? runtime;
  final Directory _windowsRoot;
  final Stream<bool>? _unmetered;
  static final _shared = _LatestCache(DateTime.now);
  final _LatestCache _cache;
  final Target platform;
  final String _pin;
  final Session session;
  final String current;
  GitHub? _active;
  Release? _checked;
  static bool _busy = false;
  void cancel() => _active?.close();

  static const _preference = 'startupUpdates';
  static const _network = EventChannel('vega/update-network');
  bool get hasReleaseKey => _pin.isNotEmpty;
  bool startupEnabled = true, startupBusy = false, savingPreference = false;
  bool _stopped = false, _disposed = false, _started = false;
  String? startupNote;
  Release? _ready;
  Release? get ready => _ready;
  String? _readyDigest;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void stopStartup() {
    if (!startupBusy) return;
    _stopped = true;
    startupNote ??= '本次自动下载已取消，可手动检查更新。';
    cancel();
  }

  @override
  void dispose() {
    _disposed = true;
    stopStartup();
    super.dispose();
  }

  Future<void> loadPreference() async {
    if (!platform.automatic || !hasReleaseKey) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      startupEnabled = prefs.getBool(_preference) ?? true;
    } on Object {
      startupEnabled = false;
      startupNote = '未能读取自动下载设置，已跳过本次检查。';
    }
  }

  Future<void> setStartupEnabled(bool enabled) async {
    if (savingPreference) return;
    savingPreference = true;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(_preference, enabled)) throw noAccess;
      startupEnabled = enabled;
      if (!enabled) stopStartup();
      startupNote = null;
    } on Object {
      startupNote = '未能保存自动下载设置，请重试。';
    } finally {
      savingPreference = false;
      _notify();
    }
  }

  /// Run once on a normal launch. No update ticket or installer in this path.
  Future<void> onStartup() async {
    if (_started || _disposed || !platform.automatic || !hasReleaseKey) return;
    _started = true;
    startupBusy = true;
    _notify();
    StreamSubscription<bool>? network;
    try {
      await loadPreference();
      if (!startupEnabled || _stopped) return;
      if (platform == Target.android) {
        final initial = Completer<bool>();
        void changed(bool allowed) {
          if (!initial.isCompleted) initial.complete(allowed);
          if (!allowed) {
            startupNote = '自动下载需要非计费网络，可稍后手动检查。';
            stopStartup();
          }
        }

        final events =
            _unmetered ?? _network.receiveBroadcastStream().cast<bool>();
        network = events.listen(changed, onError: (Object _) => changed(false));
        final allowed = await initial.future.timeout(
          const Duration(seconds: 3),
          onTimeout: () => false,
        );
        if (!allowed || _stopped) {
          startupNote ??= '未确认非计费网络，本次自动下载已跳过。';
          return;
        }
      }
      await _run(
        true,
        (phase, {version, received = 0, total}) {},
        prefetch: true,
      );
    } on Object catch (error) {
      if (!_stopped) {
        startupNote =
            '自动下载未完成 · ${error is UpdateFailure ? error.title : offline.title}';
      }
    } finally {
      startupBusy = false;
      _notify();
      await network?.cancel();
    }
  }

  Future<Release> run(bool update, Progress progress) =>
      _run(update, progress, prefetch: false);

  Future<Release> _run(
    bool update,
    Progress progress, {
    required bool prefetch,
  }) async {
    if (_busy) throw const UpdateFailure('已有更新任务', '请等待当前操作结束。');
    if (!prefetch) startupNote = null;
    final prepared = _readyDigest;
    _ready = null;
    _readyDigest = null;
    _busy = true;
    final source = _active = GitHub(http.Client());
    Directory? stage;
    RandomAccessFile? lock;
    var downloading = false, transferred = false;
    final host = session.host;
    String? ticket;
    try {
      if (update && !prefetch && platform.windows) {
        if (host == null) {
          throw const UpdateFailure('已暂停安装', '本机主机未就绪，请重启 VEGA 后重试。');
        }
        ticket = await host.request('update_ticket') as String;
      }
      source.check();
      final cached = _cache.fresh;
      if (cached != null && (!update || cached.compare(current) <= 0)) {
        _checked = cached;
        return cached;
      }
      _cache.value = null;
      final tag = await source.latest();
      source.check();
      // A withdrawn or superseded version needs a new, explicit decision.
      final changed = _checked != null && _checked!.version != tag.version;
      _checked = tag;
      if (tag.compare(current) <= 0) {
        _cache.save(tag);
        return tag;
      }
      final install = update && !changed && platform.automatic;
      if (install && _pin.isEmpty) {
        throw const UpdateFailure('未配置信任公钥', '此构建只能检查版本。安装已阻止，请使用已固定发布公钥的构建。');
      }
      final release = await source.details(tag);
      source.check();
      if (!install) {
        _cache.save(release);
        return release;
      }
      final name = platform.windows ? release.zip : release.apk;
      final manifest = await source.manifest(release, name, _pin);
      source.check();
      if (prepared != null && manifest.digest != prepared) throw untrusted;
      final Directory root;
      if (platform.windows) {
        root = _windowsRoot;
        lock = await File(p.join(root.path, '.vega-update.lock'))
            .open(mode: FileMode.append);
        await lock.lock(FileLock.exclusive);
      } else {
        final path = await _android.invokeMethod<String>('directory');
        if (path == null) throw noAccess;
        root = Directory(path);
      }
      source.check();
      // One inert cache entry, never a source of trust. A later confirmation
      // rechecks Latest, the detached signature and the exact bytes on disk.
      final cache = File(p.join(root.path, '.vega-update.cache'));
      final type = await FileSystemEntity.type(cache.path, followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.file) {
        throw noAccess;
      }
      if (prefetch &&
          type == FileSystemEntityType.file &&
          await _matches(cache, manifest.digest)) {
        source.check();
        _readyDigest = manifest.digest;
        return _ready = release;
      }
      stage = platform.windows && !prefetch
          ? newStage()
          : await root.createTemp(
              platform.windows ? '.vega-prefetch-' : 'apk-',
            );
      final file = File(
        p.join(stage.path, platform.windows ? 'payload' : 'update.apk'),
      );
      if (prepared != null) {
        if (type != FileSystemEntityType.file) throw interrupted;
        await cache.rename(file.path);
      } else {
        downloading = true;
        await _download(source, release, name, file, progress);
      }
      source.check();
      progress(Phase.verifying, version: release.version);
      if (prefetch) {
        if (!await _matches(file, manifest.digest)) throw untrusted;
        source.check();
        await file.rename(cache.path);
        source.check();
        _readyDigest = manifest.digest;
        return _ready = release;
      }
      if (platform.windows) {
        await File(p.join(stage.path, 'SHA256SUMS'))
            .writeAsBytes(manifest.sums);
        await File(p.join(stage.path, 'SHA256SUMS.sig'))
            .writeAsBytes(manifest.signature);
        source.check();
        await handoff(
          stage,
          release,
          platform,
          host!,
          ticket!,
          source,
          progress,
        );
      } else {
        if (!await _matches(file, manifest.digest)) {
          throw untrusted;
        }
        source.check();
        progress(Phase.system, version: release.version);
        final result = await _android.invokeMethod<bool>('install', {
          'path': file.path,
          'version': release.version,
        });
        if (result != true) {
          throw const UpdateFailure('已取消安装', '本机版本未变。需要时可重新发起更新。');
        }
      }
      transferred = true;
      return release;
    } on LinkError catch (e) {
      throw UpdateFailure('已暂停安装', e.reason);
    } on PlatformException catch (e) {
      if (e.code == 'untrusted') throw untrusted;
      throw const UpdateFailure('未能打开系统安装', '请检查 Android 安装权限，允许后重新发起更新。');
    } on FileSystemException {
      throw noAccess;
    } on UpdateFailure {
      rethrow;
    } on Object {
      throw downloading ? interrupted : offline;
    } finally {
      source.close();
      _active = null;
      if (!transferred && ticket != null) {
        try {
          await host!.request('cancel_update', {'ticket': ticket});
        } on LinkError {
          // A closed pipe cannot submit the ticket either.
        }
      }
      try {
        if (stage != null &&
            !transferred &&
            !File(p.join(stage.path, 'commit')).existsSync()) {
          await stage.delete(recursive: true);
        }
      } on FileSystemException {
        /* Windows may still hold the cancelled helper. */
      } finally {
        _busy = false;
        await lock?.close();
      }
    }
  }
}

Future<bool> _matches(File file, String digest) async {
  final size = await file.length();
  return size > 0 &&
      size <= sizeLimit &&
      (await sha256.bind(file.openRead()).first).toString() == digest;
}

Future<void> _download(
  GitHub source,
  Release release,
  String name,
  File file,
  Progress progress,
) async {
  source.check();
  progress(Phase.downloading, version: release.version);
  final watch = Stopwatch()..start();
  final sink = file.openWrite();
  try {
    await sink.addStream(
      source.read(
        source.asset(release, name),
        sizeLimit,
        progress: (received, total) {
          if (watch.elapsedMilliseconds >= 100 || received == total) {
            progress(
              Phase.downloading,
              version: release.version,
              received: received,
              total: total,
            );
            watch.reset();
          }
        },
      ),
    );
  } finally {
    await sink.close();
  }
}

bool isTrial(List<String> args) =>
    Platform.isWindows &&
    args.isNotEmpty &&
    [trialArgument, restoreArgument].contains(args.first);

Future<Phase?> afterBoot(List<String> args, Session session) async {
  if (Platform.isAndroid) {
    final installed = await _android.invokeMethod<String>('installed');
    if (installed != null &&
        installed == await rootBundle.loadString('assets/version.txt')) {
      return Phase.success;
    }
  }
  if (!isTrial(args)) return null;
  try {
    final version = await rootBundle.loadString('assets/version.txt');
    if (session.hostBuild != version) throw untrusted;
    await WidgetsBinding.instance.endOfFrame;
    final result = await acknowledge(args, version);
    return result == Boot.updated ? Phase.success : Phase.restored;
  } on Object {
    await session.host?.quit();
    exit(1);
  }
}

bool startHelper(List<String> args) {
  if (!Platform.isWindows || args.firstOrNull != installerArgument) {
    return false;
  }
  runApp(
    MaterialApp(
      theme: cockpitTheme(),
      debugShowCheckedModeBanner: false,
      home: _Helper(int.tryParse(args.last) ?? 0),
    ),
  );
  return true;
}

class _Helper extends StatefulWidget {
  const _Helper(this.parent);
  final int parent;
  @override
  State<_Helper> createState() => _HelperState();
}

class _HelperState extends State<_Helper> {
  Phase phase = Phase.verifying;
  String current = '';
  @override
  void initState() {
    super.initState();
    unawaited(_install());
  }

  Future<void> _install() async {
    try {
      await windowManager.ensureInitialized();
      await windowManager.setPreventClose(true);
      // Until the commit the owner still presents the active Cancel button.
      await windowManager.hide();
      current = await rootBundle.loadString('assets/version.txt');
      setState(() {});
      final result = await install(widget.parent, current, (
        step, {
        version,
        received = 0,
        total,
      }) {
        if (step == Phase.installing) unawaited(windowManager.show());
        setState(() {
          phase = step;
          current = version ?? current;
        });
      });
      if (result != Boot.repair) exit(0);
    } on Object {
      if (phase == Phase.verifying) exit(1);
    }
    await windowManager.setPreventClose(false);
    setState(() => phase = Phase.repair);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: UpdateSheet(
      current: current,
      target: edition(runtime.parent),
      initial: phase,
      key: ValueKey(phase),
      cancel: () {},
      run: (_, _) => throw UnsupportedError('helper'),
      close: () => exit(1),
    ),
  );
}
