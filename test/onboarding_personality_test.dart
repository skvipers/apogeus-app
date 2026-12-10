import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/onboarding_personality.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class PreviewApi extends ChatApi {
  final calls = <({String? key, Json data})>[];
  final previews = <Completer<Json>>[];
  final applied = <Json>[];
  bool rejectSave = false, rejectLoad = false;
  Json style = {'address': 'вы', 'humor': 2, 'verbosity': 0};

  @override
  Future<Json> get(String path) async {
    expect(path, 'owner/personality');
    if (rejectLoad) throw ApiFailure(404, 'not_found', null);
    return style;
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    if (path == 'owner/personality') {
      expect(method, 'PATCH');
      if (rejectSave) throw ApiFailure(401, 'unauthorized', null);
      applied.add(data);
      return style = Json.from(data);
    }
    expect(path, 'owner/personality/preview');
    expect(method, 'POST');
    calls.add((key: id, data: data));
    final pending = Completer<Json>();
    previews.add(pending);
    return pending.future;
  }
}

void main() {
  late PreviewApi api;
  late Json draft;
  late int advanced;
  setUp(() {
    api = PreviewApi();
    draft = {};
    advanced = 0;
  });
  tearDown(() => api.client.close());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: OnboardingPersonality(
                    key: UniqueKey(),
                    api: api,
                    assistantName: 'Астра',
                    draft: draft,
                    onDraft: (d) => draft = d,
                    onContinue: () => advanced++)))));
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.pump();
    final button = find.text(label);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
  }

  testWidgets('directness is readable and can be saved on a narrow phone', (tester) async {
    api.style['directness'] = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final boundary = GlobalKey();
    final font = FontLoader('IBM Plex Sans')..addFont(rootBundle.load('assets/fonts/IBMPlexSans-Regular.ttf'));
    await font.load();
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'IBM Plex Sans'),
      home: MediaQuery(data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
        child: RepaintBoundary(key: boundary, child: Scaffold(body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: OnboardingPersonality(api: api, assistantName: 'Omi', draft: draft,
              onDraft: (d) => draft = d, onContinue: () => advanced++)))))));
    await tester.pumpAndSettle();
    expect(find.text('Прямота · Умеренно'), findsOneWidget);
    tester.widget<Slider>(find.byType(Slider).first).onChanged!(2);
    await tester.pumpAndSettle();
    expect(find.text('Прямота · Прямо'), findsOneWidget);
    Future<void> capture(String name) async {
      final dir = Platform.environment['APOGEUS_LAYOUT_PREVIEW'];
      if (dir == null) return;
      final render = boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await render.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    await capture('personality-360');
    await tester.ensureVisible(find.text('Пропустить шаг'));
    await tester.pumpAndSettle();
    await capture('personality-actions-360');
    await tap(tester, 'Применить характер');
    expect(api.applied.single['directness'], 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'changed style drops in-flight replies and uses new knobs without applying them',
      (tester) async {
    await open(tester);
    expect(find.text('Юмор · Изредка пошутить к месту'), findsOneWidget);
    expect(find.text('Подробность · В одно-три предложения'), findsOneWidget);
    await tap(tester, 'Подбодрить');
    await tap(tester, 'Отправить на пробу');
    final initial = api.calls.single;
    await tap(tester, 'На ты');
    final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
    sliders.first.onChanged!(3);
    sliders.last.onChanged!(2);
    await tester.pump();
    await tap(tester, 'Отправить на пробу');
    expect(api.calls.last.key, isNot(initial.key));
    expect(api.calls.last.data['style'],
        {'address': 'ты', 'humor': 3, 'verbosity': 2});
    expect(api.calls.last.data['messages'], initial.data['messages']);
    api.previews.first.complete({'text': 'Ответ со старым стилем'});
    api.previews.last.complete({'text': 'Ответ в новом стиле'});
    await tester.pump();
    expect(find.text('Ответ со старым стилем'), findsNothing);
    expect(find.text('Ответ в новом стиле'), findsOneWidget);
    await tap(tester, 'Объяснить понятие');
    expect(find.text('Ответ в новом стиле'), findsNothing);
    expect(draft['input'], contains('листья'));
    await tap(tester, 'Пропустить шаг');
    expect(advanced, 1);
    expect(api.applied, isEmpty);
  });

  testWidgets(
      'a lost preview response resumes with one idempotency key and PATCH can be retried',
      (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'Сравнить планы');
    await tap(tester, 'Отправить на пробу');
    api.previews.single.completeError(TimeoutException('timeout'));
    await tester.pump();
    expect(find.textContaining('задерживается'), findsOneWidget);
    await open(tester);
    expect(find.text('Сравнить планы'), findsOneWidget);
    expect(api.calls, hasLength(1));
    await tap(tester, 'Отправить на пробу');
    expect(api.calls.last.key, api.calls.first.key);
    api.previews.last
        .completeError(ApiFailure(503, 'personality_model_required', null));
    await tester.pump();
    expect(find.textContaining('нужна языковая модель'), findsOneWidget);
    await tap(tester, 'Отправить на пробу');
    expect(api.calls.last.key, isNot(api.calls.first.key));
    api.previews.last.complete({'text': 'Выберите один приоритет'});
    await tester.pump();
    expect(draft['messages'], hasLength(2));
    api.rejectSave = true;
    await tap(tester, 'Применить характер');
    expect(find.textContaining('Сессия владельца'), findsOneWidget);
    expect(advanced, 0);
    api.rejectSave = false;
    await tap(tester, 'Применить характер');
    expect(api.applied.single, api.style);
    expect(advanced, 1);
  });

  testWidgets(
      'long previews send complete recent turns within the API limits and retain local history',
      (tester) async {
    final past = List.generate(
        16,
        (i) => {
              'role': i.isEven ? 'user' : 'assistant',
              'text': '$i ${'x' * 1900}',
            });
    draft = {'style': api.style, 'messages': past, 'input': 'Ещё вопрос'};
    await open(tester);
    await tap(tester, 'Отправить на пробу');
    final turns = (api.calls.single.data['messages'] as List).cast<Map>();
    expect(turns.length, 7);
    expect(turns.first, past[10]);
    expect(turns.last, {'role': 'user', 'text': 'Ещё вопрос'});
    api.previews.single.complete({'text': 'Ответ'});
    await tester.pump();
    expect(draft['messages'], hasLength(18));
    await tester.enterText(find.byType(TextField), 'x' * 2001);
    await tester.pump();
    expect(find.text('Сократите сообщение до 2000 символов.'), findsOneWidget);
    expect(
        tester
            .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, 'Отправить на пробу'))
            .onPressed,
        isNull);
  });

  testWidgets('older servers allow skipping, failure to load can be retried',
      (tester) async {
    api.rejectLoad = true;
    await open(tester);
    expect(find.textContaining('обновите Apogeus'), findsOneWidget);
    expect(find.text('Пропустить шаг'), findsOneWidget);
    api.rejectLoad = false;
    await tap(tester, 'Повторить загрузку');
    expect(find.text('На вы'), findsOneWidget);
    await tap(tester, 'Пропустить шаг');
    expect(advanced, 1);
    expect(api.calls, isEmpty);
    expect(api.applied, isEmpty);
  });
}
