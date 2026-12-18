import 'ui_strings.dart';
import 'package:flutter/material.dart';
import 'omi_avatar.dart';

/// Display-only interpretation. Cached messages keep the original wire text.
typedef ChatSource = ({String text, String author, String? status, bool isAssistant});

const _legacyModules = {
  'инициатива': 'Инициатива',
  'планер': 'Планер',
  'planner': 'Планер',
  'nano brain': 'Nano Brain',
  'nano-brain': 'Nano Brain',
  'nanobrain': 'Nano Brain',
  'нано-мозг': 'Nano Brain',
  'напоминания': 'Напоминания',
  'утренняя сводка': 'Утренняя сводка',
  'проекты': 'Проекты',
  'архитектор': 'Архитектор',
  'календарь': 'Календарь',
  'подписки': 'Подписки',
  'польза бота': 'Польза бота',
  'самоанализ': 'Самоанализ',
  'чужие рекомендации': 'Чужие рекомендации',
  'папки': 'Папки',
  'эксперименты': 'Эксперименты',
  'досуг': 'Досуг',
};

final _tag = RegExp(r'^\[([^\[\]\r\n]{1,64})\][ \t\r\n]+(?=\S)');

RegExpMatch? _legacyTag(String text) {
  final match = _tag.firstMatch(text);
  if (match == null) return null;
  final label = RegExp.escape(match[1]!);
  // A Markdown shortcut reference can look exactly like a standalone tag.
  final definition =
      RegExp('^ {0,3}\\[$label\\]:', caseSensitive: false, multiLine: true);
  return definition.hasMatch(text) ? null : match;
}

String? _label(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

// Older message sources contain only a module ID and a display name.
// Match both so custom names that coincide with UI strings stay verbatim.
const _releaseNames = {
  'appearance': 'Темы приложения', 'atmosphere': 'Атмосфера', 'budget': 'Бюджет',
  'calendar': 'Календарь', 'cinema': 'Кино и сериалы', 'cosyvoice': 'Разведка CosyVoice 3',
  'experiments': 'Эксперименты', 'folders': 'Папки', 'initiative': 'Инициатива',
  'leisure': 'Досуг', 'memaudit': 'Аудит памяти', 'music': 'Музыка',
  'newspaper': 'Газета', 'notes': 'Заметки', 'recs': 'Чужие рекомендации',
  'reminders': 'Напоминания', 'selfreview': 'Самоанализ', 'subs': 'Подписки',
  'system': 'Система', 'textgrade': 'Грейдер текста', 'ttsetup': 'Озвучка',
  'value': 'Польза бота',
};

ChatSource messageSource(Map message, String assistantName) {
  var text = message['text'] as String? ?? '';
  final role = message['role'];
  if (role == 'owner' || role == 'user') {
    return (text: text, author: uiText('Вы'), status: null, isAssistant: false);
  }
  final source = message['source'];
  if (source is Map) {
    final name = _label(message['author_name']) ?? assistantName;
    final label = _label(source['label']) ?? _label(source['module_id']);
    final displayLabel = label != null && label == _releaseNames[source['module_id']]
        ? uiText(label) : label;
    switch (source['kind']) {
      case 'agent':
        return (text: text, author: name, status: null, isAssistant: true);
      case 'initiative':
        return (
          text: text,
          author: name,
          isAssistant: true,
          status: displayLabel == null ? uiText("Инициатива") : uiText("Инициатива · {0}", [displayLabel])
        );
      case 'module':
        final prefix = _legacyTag(text);
        if (prefix != null && prefix[1] == _label(source['label'])) {
          text = text.substring(prefix.end);
        }
        return (
          text: text,
          author: displayLabel ?? uiText('Модуль'),
          isAssistant: false,
          status: label == null ? null : 'Модуль'
        );
      case 'system':
        return (text: text, author: 'Apogeus', status: 'Система', isAssistant: false);
    }
  }
  if (role == 'system') {
    return (text: text, author: 'Apogeus', status: 'Система', isAssistant: false);
  }
  if (role != 'assistant') return (text: text, author: 'Apogeus', status: null, isAssistant: false);

  // record_initiative() also prefixed module reports and system notifications.
  var tag = _legacyTag(text);
  final unsolicited = tag?[1] == 'написал сам';
  if (unsolicited) {
    text = text.substring(tag!.end);
    tag = _legacyTag(text);
  }
  final core = message['origin'] == 'core';
  if ((core || unsolicited) && tag != null) {
    final module = _legacyModules[tag[1]!.toLowerCase()];
    if (module != null) {
      return (text: text.substring(tag.end), author: uiText(module), status: 'Модуль', isAssistant: false);
    }
  }
  return (
    text: text,
    author: core || unsolicited ? 'Apogeus' : assistantName,
    isAssistant: !core && !unsolicited,
    status: null
  );
}

class ChatAuthor extends StatelessWidget {
  const ChatAuthor(this.source, {super.key, this.metadata});
  final ChatSource source;
  final Object? metadata;

  IconData get _badge {
    if (source.status == 'Система') return Icons.settings_outlined;
    // Older cached messages have a display label but no module ID.
    final module = switch (metadata) {
      {'module_id': final String id} => id,
      {'label': final String label} => label,
      null => source.author,
      _ => null,
    };
    return switch (module) {
      'nanobrain' || 'Nano Brain' => Icons.psychology_outlined,
      'initiative' || 'Планер' || 'Инициатива' => Icons.event_note_outlined,
      'reminders' || 'Напоминания' => Icons.notifications_active_outlined,
      'briefing' || 'Утренняя сводка' => Icons.wb_sunny_outlined,
      'projects' || 'Проекты' => Icons.folder_special_outlined,
      'architect' || 'Архитектор' => Icons.architecture_outlined,
      _ => source.isAssistant ? Icons.bolt_outlined : Icons.extension_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (source.isAssistant) const OmiAvatar(height: 22),
        Text(source.author, style: theme.textTheme.labelLarge),
        if (source.status case final status?)
          Tooltip(
            message: uiText(status),
            excludeFromSemantics: true,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(_badge, size: 16, color: theme.colorScheme.onSurfaceVariant,
                  semanticLabel: uiText(status)),
            ),
          ),
      ],
    );
  }
}
