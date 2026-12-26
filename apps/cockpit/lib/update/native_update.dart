import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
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

class UpdateJob {
  UpdateJob(this.session, this.current)
    : platform = target,
      _pin = releaseKey,
      _cache = _shared;
  @visibleForTesting
  UpdateJob.forTest(
    this.session,
    this.current,
    this.platform,
    this._pin, {
    DateTime Function() now = DateTime.now,
  }) : _cache = _LatestCache(now);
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

  Future<Release> run(bool update, Progress progress) async {
    if (_busy) throw const UpdateFailure('已有更新任务', '请等待当前操作结束。');
    _busy = true;
    final source = _active = GitHub(http.Client());
    Directory? stage;
    RandomAccessFile? lock;
    var downloading = false, transferred = false;
    final host = session.host;
    String? ticket;
    try {
      if (update && platform.windows) {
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
      if (platform.windows) {
        lock = await File(p.join(runtime.path, '.vega-update.lock'))
            .open(mode: FileMode.append);
        await lock.lock(FileLock.exclusive);
        stage = newStage();
      } else {
        final path = await _android.invokeMethod<String>('directory');
        if (path == null) throw noAccess;
        stage = await Directory(path).createTemp('apk-');
      }
      source.check();
      downloading = true;
      progress(Phase.downloading, version: release.version);
      final file = File(
        p.join(stage.path, platform.windows ? 'payload' : 'update.apk'),
      );
      final sink = file.openWrite();
      try {
        final watch = Stopwatch()..start();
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
      source.check();
      progress(Phase.verifying, version: release.version);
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
        if ((await sha256.bind(file.openRead()).first).toString() !=
            manifest.digest) {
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
