import 'package:apogeus_app/chat_markers.dart';
import 'package:apogeus_app/chat_message_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Only structural emoji in assistant Markdown become icons',
      (tester) async {
    const message = '⏰ Проверка календаря — четверг\n'
        'Встретимся ⏰ утром\n\n'
        '## 📅 Календарь\n\n'
        '- ✅ Готово\n'
        '- **💡 Совет**\n\n'
        '⚠️ Важно\n'
        '📂 Материалы\n\n'
        '> ⏰ Цитата\n\n'
        '`⏰ Код`\n\n'
        '```\n⏰ Пример\n```\n\n'
        '💡';
    for (final enabled in [true, false]) {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ChatMessageText(message, useChatMarkers: enabled))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(SvgPicture), findsNWidgets(enabled ? 6 : 0));
      final visibleText = tester
          .widgetList<RichText>(find.byType(RichText))
          .map((widget) => widget.text.toPlainText())
          .join('\n');
      for (final literal in [
        'Встретимся ⏰ утром',
        '⏰ Цитата',
        '⏰ Код',
        '⏰ Пример'
      ]) {
        expect(visibleText, contains(literal));
      }
    }
  });

  testWidgets('System notes respect theme and preserve inline emoji',
      (tester) async {
    for (final dark in [false, true]) {
      await tester.pumpWidget(MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: const Column(children: [
          SystemNoteText('⚠️ Ошибка: таймаут', style: TextStyle()),
          SystemNoteText('Получено ⚠️ предупреждение', style: TextStyle()),
        ]),
      ));
      await tester.pumpAndSettle();
      final icon = tester.widget<SvgPicture>(find.byType(SvgPicture));
      expect((icon.bytesLoader as SvgAssetLoader).assetName,
          'assets/chat_icons/${dark ? 'midnight' : 'domestic'}/warning.svg');
    }
  });
}
