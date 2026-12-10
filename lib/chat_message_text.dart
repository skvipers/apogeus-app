import 'ui_strings.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'appearance.dart';
import 'app_prefs.dart';
import 'chat_markers.dart';

KeyEventResult handleChatSendKey(
    KeyEvent event, TextEditingController ctrl, VoidCallback onSend) {
  final kb = HardwareKeyboard.instance;
  final action = resolveSendKeyAction(
    event: event,
    mode: AppPrefs.current.sendShortcut,
    ctrlPressed: kb.isControlPressed,
    shiftPressed: kb.isShiftPressed,
    altPressed: kb.isAltPressed,
  );
  if (action == KeyAction.send) {
    onSend();
    return KeyEventResult.handled;
  }
  if (action == KeyAction.insertNewline) {
    final sel = ctrl.selection;
    final text = ctrl.text;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    ctrl.value = TextEditingValue(
      text: text.replaceRange(start, end, '\n'),
      selection: TextSelection.collapsed(offset: start + 1),
    );
    return KeyEventResult.handled;
  }
  return KeyEventResult.ignored;
}

class ChatMessageText extends StatelessWidget {
  const ChatMessageText(this.text, {super.key, this.openProjectFile, this.useChatMarkers = false});
  final bool useChatMarkers;
  final ValueChanged<String>? openProjectFile;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (text.isNotEmpty)
        SelectionArea(
          contextMenuBuilder:
              (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
                  ? (context, state) =>
                      AdaptiveTextSelectionToolbar.selectableRegion(
                        selectableRegionState: state,
                      )
                  : (_, __) => const SizedBox.shrink(),
          child: MarkdownBody(
              key: ValueKey(useChatMarkers),
              inlineSyntaxes: useChatMarkers ? [ChatMarkerSyntax()] : null,
              builders: {if (useChatMarkers) chatMarkerTag: ChatMarkerBuilder()},
              paddingBuilders: {if (useChatMarkers) 'blockquote': LiteralQuoteMarkers()},
              data: text,
              onTapLink: openProjectFile == null ? null : (_, href, __) {
                final uri = Uri.tryParse(href ?? '');
                if (uri != null && !uri.hasScheme && !uri.hasAuthority && uri.path.isNotEmpty) {
                  openProjectFile!(uri.path);
                }
              },
              styleSheet:
                  MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
                code: TextStyle(
                    fontFamily: plexMono,
                    fontFamilyFallback: plexMonoFallback,
                    fontSize: 12,
                    height: 16 / 12,
                    backgroundColor: scheme.surfaceContainerHigh),
              ),
              selectable: false,
              softLineBreak: true,
              imageBuilder: (uri, title, alt) {
                if (uri.scheme == 'https' || uri.scheme == 'http') {
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: ConstrainedBox(
                        constraints:
                            const BoxConstraints(maxWidth: 420, maxHeight: 360),
                        child: Image.network(
                          uri.toString(),
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) =>
                              Text(alt ?? uiText("Изображение")),
                        ),
                      ),
                    ),
                  );
                }
                return Text(alt ?? uiText("Изображение"));
              }),
        ),
      if (text.contains('```'))
        for (final block
            in RegExp(r'```[^\n]*\n([\s\S]*?)```').allMatches(text))
          TextButton(
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: block[1] ?? '')),
              child: Text(uiText("Копировать код"))),
    ]);
  }
}

class ChatDraftField extends StatelessWidget {
  const ChatDraftField(
      {super.key,
      required this.controller,
      required this.focusNode,
      required this.readOnly});
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final mobile = platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    return TextField(
      controller: controller,
      focusNode: focusNode,
      readOnly: readOnly,
      minLines: 1,
      maxLines: 4,
      keyboardType: TextInputType.multiline,
      decoration: mobile
          ?  InputDecoration(hintText: uiText("Сообщение"), hintMaxLines: 1, isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8))
          : InputDecoration(
          labelText: uiText("Сообщение"),
          hintMaxLines: 1,
          hintText: AppPrefs.current.sendShortcut == SendShortcut.enter
              ? uiText("Enter — отправить · Ctrl+Enter — перенос")
              : uiText("Ctrl+Enter — отправить · Enter — перенос")));
  }
}
