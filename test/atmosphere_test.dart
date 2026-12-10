import 'package:apogeus_app/atmosphere.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('track timer follows the remaining playback time',
      (tester) async {
    final key = GlobalKey<AtmosphereState>();
    await tester.pumpWidget(MaterialApp(
        home: Atmosphere(key: key, child: const Scaffold(body: SnowHeader()))));
    key.currentState!.receive({
      'role': 'assistant',
      'status': 'complete',
      'cards': [
        {
          'type': 'atmosphere_snow',
          'source': 'request',
          'event_id': 'music',
          'duration': 'track',
          'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 90,
        }
      ],
    }, trackRemaining: () async => const Duration(seconds: 240));
    await tester.pump();
    await tester.pump(const Duration(seconds: 239));
    expect(find.text('Выключить снег'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Выключить снег'), findsNothing);
  });

  for (final width in [360.0, 1280.0]) {
    testWidgets('reduced motion and snow timeout at width $width',
        (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final key = GlobalKey<AtmosphereState>();
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: Atmosphere(key: key, child: child!),
        ),
        home: const Scaffold(
            body: Column(children: [
          SnowHeader(),
          GreetingPostcard(text: 'Поздравляю!')
        ])),
      ));
      key.currentState!.receive({
        'role': 'assistant',
        'status': 'complete',
        'cards': [
          {
            'type': 'atmosphere_snow',
            'event_id': 'timer',
            'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 5,
          }
        ],
      });
      await tester.pump();
      expect(find.text('Выключить снег'), findsOneWidget);
      await tester.tap(find.text('Распахнуть'));
      await tester.pumpAndSettle();
      expect(find.text('Поздравляю!'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('Выключить снег'), findsNothing);
    });
  }

  testWidgets(
      'manual stop survives repeat delivery and old greeting opens on tap',
      (tester) async {
    final key = GlobalKey<AtmosphereState>();
    await tester.pumpWidget(MaterialApp(
        home: Atmosphere(
            key: key,
            child: const Scaffold(
              body: Column(children: [
                SnowHeader(),
                GreetingPostcard(text: 'С праздником!')
              ]),
            ))));
    final message = {
      'role': 'assistant',
      'status': 'complete',
      'cards': [
        {
          'type': 'atmosphere_snow',
          'event_id': 'occurrence',
          'source': 'request',
          'duration': null,
          'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 90,
        }
      ]
    };
    key.currentState!.receive(message);
    await tester.pump();
    await tester.pump(const Duration(minutes: 3));
    expect(find.text('Выключить снег'), findsOneWidget);
    await tester.tap(find.text('Распахнуть'));
    await tester.pump();
    expect(find.text('С праздником!'), findsOneWidget);
    await tester.tap(find.text('Выключить снег'));
    key.currentState!.receive(message);
    await tester.pumpAndSettle();
    expect(find.text('Выключить снег'), findsNothing);
    await tester.tap(find.text('Ещё конфетти'));
    await tester.pumpAndSettle();
    expect(find.text('С праздником!'), findsOneWidget);
  });
}
