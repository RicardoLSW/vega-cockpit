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

  if (const bool.fromEnvironment('VEGA_R5_PROOF')) {
    testWidgets('render the cockpit with bundled fonts and synthetic data', (
      tester,
    ) async {
      await tester.runAsync(() async {
        for (final (family, asset) in [
          ('Vega', 'assets/NotoSansCJKsc-Bold.otf'),
          ('Arimo', 'assets/Arimo.ttf'),
          ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
        ]) {
          await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
        }
        await DeckCatalog.load();
      });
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
    });
  }
}
