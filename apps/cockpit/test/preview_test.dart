// VM-only captures: the Chrome test server doesn't serve tool/ or dart:io.
@TestOn('vm')
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:cockpit/deck.dart';
import 'package:cockpit/panel.dart';
import 'package:cockpit/skyline.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../tool/preview.dart' show Demo;

void main() {
  Future<void> press(WidgetTester tester, Finder button) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (family, asset) in [
      ('VegaMono', 'assets/Inconsolata.ttf'),
      ('VegaMonoCJK', 'assets/NotoSansMonoCJKsc-Bold.otf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
    }
  });

  test('theme and instruments share a fixed Latin/CJK grid', () {
    final theme = cockpitTheme().textTheme;
    for (final style in [type(20), theme.bodyMedium!, theme.labelLarge!]) {
      expect(style.fontFamily, 'VegaMono');
      double width(String text) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: style.copyWith(fontSize: 20, letterSpacing: 0),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final result = painter.width;
        painter.dispose();
        return result;
      }

      final cell = width('1');
      for (final glyph in 'iW0:.é°³·×–—…›↑→↓−◆✓'.split('')) {
        expect(width(glyph), closeTo(cell, .01), reason: glyph);
      }
      for (final glyph in ['飞', '，', '▶']) {
        expect(width(glyph), closeTo(cell * 2, .01), reason: glyph);
      }
    }
  });

  if (const bool.fromEnvironment('VEGA_R5_PROOF')) {
    testWidgets('render the cockpit with bundled fonts and synthetic data', (
      tester,
    ) async {
      await tester.runAsync(DeckCatalog.load);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            theme: cockpitTheme(),
            debugShowCheckedModeBanner: false,
            home: const Demo(),
          ),
        ),
      );
      final panel = tester.widget<Panel>(find.byType(Panel));
      final model = panel.model..setMotion(false);
      final ctx = tester.element(find.byType(Panel));
      await tester.runAsync(() async {
        for (final name in ['art/horizon.webp', 'art/planet.webp']) {
          await precacheImage(AssetImage(name), ctx);
        }
      });
      Future<void> shot(String name) async {
        await tester.pumpAndSettle();
        final layer =
            boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await layer.toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final dir = await Directory('build/deck-screens')
              .create(recursive: true);
          await File('${dir.path}/$name.png')
              .writeAsBytes(data!.buffer.asUint8List());
        });
        expect(tester.takeException(), isNull);
      }

      await shot('cockpit');
      final flight = model.frame.state;
      const objective = '在新巴贝奇星际航空港的货运中心提取 12 SCU 医疗物资，运至轨道站，并在货运升降机确认交付。';
      model.receive({
        'status': 'connected',
        'state': {
          ...flight,
          'contract': {
            ...flight['contract'] as Map,
            'title': '紧急补给：从新巴贝奇向轨道站运送医疗物资与救援设备',
            'current_objective': {'text': objective},
          },
        },
        'deck': {
          'state': 'ready',
          'epoch': 0,
          'ticket': 'preview',
          'actions': model.actions,
        },
      });
      await tester.pumpAndSettle();
      await press(tester, find.byTooltip('切换到通用方案'));
      for (final (device, size) in [
        ('desktop', const Size(1440, 900)),
        ('tablet', const Size(800, 1280)),
        ('phone', const Size(390, 844)),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        if (device == 'phone') {
          await Scrollable.ensureVisible(
            tester.element(find.byKey(const Key('flight-systems'))),
            alignment: .12,
          );
        }
        await shot('$device-mission');
        expect(
          find.bySemanticsLabel('氢燃料 · 76%').hitTestable(),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('量子 · 未供电').hitTestable(), findsOneWidget);
        expect(find.text(objective).hitTestable(), findsOneWidget);
        expect(find.text(' 本地截止').hitTestable(), findsOneWidget);
        if (device != 'phone') {
          expect(find.text('未报告威胁').hitTestable(), findsOneWidget);
          final bottom = tester.getCenter(find.text('48,650 UEC')).dy;
          if (device == 'desktop') {
            final start = tester.getTopLeft(find.text('生命')).dx;
            for (final name in ['心率', '体温', '环境辐射率', '犯罪等级', '余额']) {
              final field = find.textContaining(name, findRichText: true);
              expect(
                tester.getTopLeft(field).dx,
                closeTo(start, 1),
                reason: name,
              );
            }
            expect(
              bottom,
              closeTo(
                tester.getCenter(find.byKey(const Key('flight-systems'))).dy,
                3,
              ),
            );
          } else {
            expect(
              tester.getCenter(find.text('未报告威胁')).dy - bottom,
              inInclusiveRange(15, 50),
            );
          }
        }
      }
      await press(tester, find.byTooltip('自定义操控台'));
      await shot('common-editor');
      await press(tester, find.text('取消'));
      await press(tester, find.byKey(const Key('deck-next')));
      await shot('phone-hold');
      // Four full-width CJK characters should still get at least 12px each
      // after scaling next to the independent hold control.
      final scan = find.text('扫描脉冲');
      final scanWidth =
          tester.getTopRight(scan).dx - tester.getTopLeft(scan).dx;
      expect(scanWidth, greaterThanOrEqualTo(48));
      await press(tester, find.byTooltip('切换到本船方案'));
      await press(tester, find.text('飞行'));
      for (final (device, size) in [
        ('desktop', const Size(1440, 900)),
        ('tablet', const Size(800, 1280)),
        ('phone', const Size(390, 844)),
      ]) {
        tester.view.physicalSize = size;
        for (final station in ['combat', 'engineering', 'perf']) {
          model.select(station);
          await shot('$device-$station');
        }
      }
      tester.view.physicalSize = const Size(1440, 900);
      model.select(null);
      await tester.pumpAndSettle();
      await press(tester, find.byTooltip('自定义操控台'));
      await shot('choices');
      await press(tester, find.text('取消'));
      await press(tester, find.text('跃迁'));
      await shot('travel');
      await press(tester, find.text('飞行'));
      tester.view.physicalSize = const Size(800, 1280);
      await shot('tablet');
      tester.view.physicalSize = const Size(390, 844);
      await shot('phone');
      await press(tester, find.byTooltip('自定义操控台'));
      await shot('choices-phone');
      await press(tester, find.text('取消'));
      final state = model.frame.state;
      for (final status in [
        'ready',
        'loading',
        'failed',
        'empty',
        'readonly',
      ]) {
        model.receive({
          'status': 'connected',
          'state': {
            ...state,
            'debug': {'shard_name': 'DEMO-' * 14},
            'power': {
              'weapons': false,
              'engines': true,
              'life_support': true,
              'shield_generators': true,
              'shield_emitters': false,
            },
          },
          'deck': {
            'state': status,
            'ticket': 'preview',
            'epoch': 1,
            'actions': model.actions,
          },
        });
        await tester.pumpAndSettle();
        if (status == 'ready') {
          final strip = find.byKey(const Key('flight-systems'));
          for (final size in const [Size(320, 568), Size(390, 844)]) {
            tester.view.physicalSize = size;
            await tester.pumpAndSettle();
            await Scrollable.ensureVisible(
              tester.element(strip),
              alignment: .25,
            );
            await shot('systems-${size.width.toInt()}');
            expect(
              find.bySemanticsLabel('武器 · 未供电').hitTestable(),
              findsOneWidget,
            );
            expect(
              find.bySemanticsLabel('雷达 · 未知').hitTestable(),
              findsOneWidget,
            );
          }
          final shield = find.bySemanticsLabel('护盾 · 部分供电');
          expect(
            tester.getSemantics(shield).hint,
            contains('发生器：已供电 · 发射器：未供电'),
          );
          await press(tester, shield);
          await shot('systems-detail');
          await Scrollable.ensureVisible(tester.element(find.text('247°')));
          await tester.pumpAndSettle();
          model.sendAction = (_) async => {'status': 1};
          await press(
            tester,
            find.byKey(const Key('deck-card-v_toggle_landing_system')),
          );
          await shot('receipt');
        } else {
          await shot(status);
        }
      }
      await press(tester, find.text('飞行'));
      tester.view.physicalSize = const Size(1920, 1080);
      for (final station in ['flight', 'combat', 'engineering', 'perf']) {
        model.select(station);
        await shot('wide-$station');
      }
      model.select('flight');
      for (var i = 0; i < 30; i++) {
        model.receive({
          'status': 'connected',
          'state': {
            ...state,
            'time': (state['time'] as int) + i * 1000,
            'heart': 80 + (i * 5 % 13),
            'pilot': false,
            'seated': false,
            'movement': 1,
          },
        });
      }
      for (final (device, size) in [
        ('wide', const Size(1920, 1080)),
        ('desktop', const Size(1440, 900)),
        ('tablet', const Size(800, 1280)),
        ('phone', const Size(390, 844)),
      ]) {
        tester.view.physicalSize = size;
        await shot('$device-on-foot');
        expect(find.text(' 本地截止').hitTestable(), findsOneWidget);
        expect(find.text('前往星际航空港货运区').hitTestable(), findsOneWidget);
        expect(find.text('82 BPM'), findsOneWidget);
        expect(find.byKey(const Key('flight-systems')), findsNothing);
        if (device == 'desktop') {
          expect(
            tester.getTopLeft(find.text('个人状态')).dy,
            closeTo(tester.getTopLeft(find.text('追踪任务')).dy, 2),
          );
          expect(
            tester.getCenter(find.text('48,650 UEC')).dy,
            greaterThan(730),
          );
        }
        if (device != 'phone') {
          expect(find.text('样本表').hitTestable(), findsOneWidget);
          expect(find.text('禁火区').hitTestable(), findsOneWidget);
          final atmosphere = tester.getTopRight(find.text('大气可呼吸')).dx;
          expect(
            atmosphere,
            closeTo(tester.getTopRight(find.text('0.89 atm')).dx, 2),
          );
        }
      }
      final walking = model.frame.state;
      tester.view.physicalSize = const Size(320, 568);
      model.receive({
        'status': 'connected',
        'state': {
          ...walking,
          'movement': 2,
          'health': 8,
          'oxygen': 16,
          'breathable': false,
          'down': true,
          'aid': 'downed',
          'path': [],
          'jurisdiction': null,
          'safe': null,
        },
      });
      await shot('narrow-on-foot-alert');
      expect(find.text('角色倒地 · 等待救援').hitTestable(), findsOneWidget);
      expect(find.text('! 大气不可呼吸').hitTestable(), findsOneWidget);
      model.receive({'status': 'connected', 'state': walking});
      tester.view.physicalSize = const Size(390, 844);
      model.select('engineering');
      await shot('pinned');
      model.receive({'status': 'connecting', 'linkDetail': 'waiting_frame'});
      await shot('waiting');
      model.receive({'status': 'disconnected', 'linkDetail': 'permission'});
      await shot('permission');
    });
  }
}
