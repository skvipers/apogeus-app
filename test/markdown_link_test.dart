import 'package:apogeus_app/attachment_preview.dart';
import 'package:apogeus_app/chat_message_text.dart';
import 'package:apogeus_app/ui_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const launcher = MethodChannel('plugins.flutter.io/url_launcher');
  const url = 'https://example.org/article?q=test&lang=ru#section';
  const link = '[Read article]($url)';
  final calls = <MethodCall>[];
  var launched = true;

  setUp(() {
    calls.clear();
    launched = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(launcher, (call) async {
      calls.add(call);
      return launched;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(launcher, null);
  });

  for (final (name, widget) in <(String, Widget)>[
    ('owner chat', const ChatMessageText(link)),
    ('assistant chat', const ChatMessageText(link, useChatMarkers: true)),
    ('Markdown document', const DocumentMarkdown(link)),
  ]) {
    testWidgets(
        '$name opens a tapped Markdown link with its query and fragment',
        (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: widget)));
      expect(calls, isEmpty);
      await tester.tap(find.text('Read article', findRichText: true));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'launch');
      expect(calls.single.arguments['url'], url);
      expect(calls.single.arguments['useWebView'], false);
    });
  }

  testWidgets('project files stay internal and web links open externally',
      (tester) async {
    final files = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ChatMessageText('[Source](lib/main.dart)\n\n$link',
                openProjectFile: files.add))));
    await tester.tap(find.text('Source', findRichText: true));
    expect(files, ['lib/main.dart']);
    expect(calls, isEmpty);
    await tester.tap(find.text('Read article', findRichText: true));
    await tester.pumpAndSettle();
    expect(calls.single.arguments['url'], url);
    expect(files, ['lib/main.dart']);
  });

  testWidgets('a failed external launch reports the error in the chat',
      (tester) async {
    launched = false;
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ChatMessageText(link))));
    await tester.tap(find.text('Read article', findRichText: true));
    await tester.pumpAndSettle();
    expect(calls.length, 1);
    expect(find.text(uiText('Не удалось открыть ссылку.')), findsOneWidget);
  });

  testWidgets('file URLs are never dispatched to the system or project reader',
      (tester) async {
    final files = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ChatMessageText('[File](file:///C:/test.txt)',
                openProjectFile: files.add))));
    await tester.tap(find.text('File', findRichText: true));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(files, isEmpty);
  });
}
