import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:apogeus_app/omi_avatar.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('the packaged vector sequences match the supplied artwork', () async {
    const originals = {
      'idle': (
        24,
        '4849c4ca7943bee582fbe37a539cd6a2ca6045bbb115e43e95ac27103603e987'
      ),
      'idle_blink': (
        32,
        '6e1bcb1d315e303d9703d4c87903f7fa7a63dfe017dead4f4f3d649d8706afe8'
      ),
      'idle_look': (
        32,
        '93302d899635ee251c8d6710c0b9e9f3eac7622606533dd9beb78a1ab0e7baaa'
      ),
      'typing': (
        12,
        'a32ecb12250c3879c37820bf8822fdb2de90772da0f6e51d784cc01df531cbad'
      ),
      'music': (
        24,
        'b09d79ab310b2677672665d3e646d360a2868a507ba6a02fec343a36d2153090'
      ),
    };
    for (final entry in originals.entries) {
      final bytes = BytesBuilder();
      for (var i = 1; i <= entry.value.$1; i++) {
        final n = i.toString().padLeft(2, '0');
        final svg =
            await rootBundle.loadString('assets/omi/omi_${entry.key}_$n.svg');
        bytes.add(utf8.encode(svg.replaceAll('\r\n', '\n')));
      }
      expect(sha256.convert(bytes.takeBytes()).toString(), entry.value.$2,
          reason: entry.key);
    }
  });

  for (final (clip, height, dpr) in [
    ('idle', 36.0, 1.0),
    ('music', 36.0, 3.0),
    ('typing', 108.0, 3.0)
  ]) {
    testWidgets(
        '$clip matches the cropped original SVG at ${height}px, ${dpr}x',
        (tester) async {
      final boundary = GlobalKey();
      final source = 'assets/omi/omi_${clip}_01.svg';
      final reference = await vg.loadPicture(SvgAssetLoader(source), null);
      addTearDown(reference.picture.dispose);
      await tester.pumpWidget(MediaQuery(
          data: MediaQueryData(disableAnimations: true, devicePixelRatio: dpr),
          child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                  key: boundary,
                  child: OmiLiveAvatar(
                      height: height,
                      typing: clip == 'typing',
                      playing: clip == 'music')))));
      // Wait for a hypothetical raster replacement to decode too: compare actual artwork.
      for (final element in find.byType(Image).evaluate()) {
        await tester.runAsync(() => precacheImage((element.widget as Image).image, element));
      }
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final layer = boundary.currentContext!.findRenderObject()
            as RenderRepaintBoundary;
        final actual = await layer.toImage(pixelRatio: dpr);
        final recording = ui.PictureRecorder();
        final scale = dpr * height / 150;
        final canvas = ui.Canvas(recording)
          ..scale(scale)
          ..translate(-80, 0);
        canvas.drawPicture(reference.picture);
        final picture = recording.endRecording();
        final expected = await picture.toImage(actual.width, actual.height);
        final a = (await actual.toByteData())!.buffer.asUint8List();
        final b = (await expected.toByteData())!.buffer.asUint8List();
        var ink = 0, actualInk = 0, mismatches = 0;
        for (var i = 0; i < a.length; i += 4) {
          if (b[i + 3] != 0) ink++;
          if (a[i + 3] != 0) actualInk++;
          if ((a[i] - b[i]).abs() > 12 ||
              (a[i + 1] - b[i + 1]).abs() > 12 ||
              (a[i + 2] - b[i + 2]).abs() > 12 ||
              (a[i + 3] - b[i + 3]).abs() > 12) mismatches++;
        }
        picture.dispose();
        actual.dispose();
        expected.dispose();
        expect(ink, greaterThan(a.length / 30),
            reason: 'The reference must contain the avatar.');
        expect(actualInk, greaterThan(a.length / 30), reason: 'The avatar must finish painting.');
        expect(mismatches / ink, lessThan(.012),
            reason: 'The rendered edges, face and crop must match the source.');
      });
    });
  }
}
