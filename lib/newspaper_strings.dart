import 'ui_strings.dart';

final _slotRe = RegExp(r'\{(\d+)\}');
final _isoDateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:$|[T\s])');
final _ruDateRe = RegExp(
  r'^(?:(?:понедельник|вторник|среда|четверг|пятница|суббота|воскресенье|пн|вт|ср|чт|пт|сб|вс)\.?,?\s+)?'
  r'(\d{1,2})\s+([а-яё]+)\s+(\d{4})(?:\s*(?:г\.?|года))?$',
  caseSensitive: false,
);
final _enMonthDayYearRe = RegExp(
  r'^(?:(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)\.?,?\s+)?'
  r'([a-z]+)\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})$',
  caseSensitive: false,
);
final _enDayMonthYearRe = RegExp(
  r'^(?:(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)\.?,?\s+)?'
  r'(\d{1,2})(?:st|nd|rd|th)?\s+([a-z]+)\.?,?\s+(\d{4})$',
  caseSensitive: false,
);

bool get newspaperIsEnglish => uiLanguage.value == 'en';

const _enStrings = <String, String>{
  'Показать в цвете': 'Show in color',
  'Ч/Б фильтр': 'B&W filter',
  'Закрыть': 'Close',
  'Фото: {0}': 'Photo: {0}',
  'Читать оригинал': 'Read original',
  'ГЛАВНАЯ ТЕМА': 'TOP STORY',
  'ВЫП. №{0}': 'ISSUE {0}',
  'СПЕЦВЫПУСК': 'SPECIAL EDITION',
  'Все главные новости дня': "All the day's top news",
  'Личный выпуск новостей': 'Personal news digest',
  'ЛИЧНОЕ ИЗДАНИЕ': 'PERSONAL EDITION',
  'СВЕЖИЙ ВЫПУСК': 'LATEST ISSUE',
  'ФОТО: Ч/Б': 'PHOTO: B&W',
  'ФОТО: ЦВЕТ': 'PHOTO: COLOR',
  'Читать →': 'Read →',
  'Оригинал ↗': 'Original ↗',
  'КОРОТКО': 'IN BRIEF',
  '{0}  ·  СТР. 1  ·  №{1}': '{0}  ·  P. 1  ·  NO. {1}',
  '{0}  ·  СТР. 1  ·  ВЫПУСК': '{0}  ·  P. 1  ·  ISSUE',
};

const _weekdaysRu = <String>[
  'Понедельник',
  'Вторник',
  'Среда',
  'Четверг',
  'Пятница',
  'Суббота',
  'Воскресенье',
];

const _weekdaysEn = <String>[
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const _monthsRuGen = <String>[
  '',
  'января',
  'февраля',
  'марта',
  'апреля',
  'мая',
  'июня',
  'июля',
  'августа',
  'сентября',
  'октября',
  'ноября',
  'декабря',
];

const _monthsEn = <String>[
  '',
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const _ruMonthMap = <String, int>{
  'января': 1,
  'январь': 1,
  'февраля': 2,
  'февраль': 2,
  'марта': 3,
  'март': 3,
  'апреля': 4,
  'апрель': 4,
  'мая': 5,
  'май': 5,
  'июня': 6,
  'июнь': 6,
  'июля': 7,
  'июль': 7,
  'августа': 8,
  'август': 8,
  'сентября': 9,
  'сентябрь': 9,
  'октября': 10,
  'октябрь': 10,
  'ноября': 11,
  'ноябрь': 11,
  'декабря': 12,
  'декабрь': 12,
};

const _enMonthMap = <String, int>{
  'january': 1,
  'jan': 1,
  'february': 2,
  'feb': 2,
  'march': 3,
  'mar': 3,
  'april': 4,
  'apr': 4,
  'may': 5,
  'june': 6,
  'jun': 6,
  'july': 7,
  'jul': 7,
  'august': 8,
  'aug': 8,
  'september': 9,
  'sep': 9,
  'sept': 9,
  'october': 10,
  'oct': 10,
  'november': 11,
  'nov': 11,
  'december': 12,
  'dec': 12,
};

const _categoryKeys = <String, ({String ru, String en})>{
  'top_story': (ru: 'ГЛАВНАЯ ТЕМА', en: 'TOP STORY'),
  'editorial': (ru: 'РЕДАКЦИЯ', en: 'EDITORIAL'),
  'guide': (ru: 'СПРАВКА', en: 'GUIDE'),
  'tip': (ru: 'СОВЕТ', en: 'TIP'),
  'brief': (ru: 'КОРОТКО', en: 'IN BRIEF'),
  'special': (ru: 'СПЕЦВЫПУСК', en: 'SPECIAL EDITION'),
  'world': (ru: 'МИР', en: 'WORLD'),
  'tech': (ru: 'ТЕХНОЛОГИИ', en: 'TECH'),
  'science': (ru: 'НАУКА', en: 'SCIENCE'),
  'business': (ru: 'ЭКОНОМИКА', en: 'BUSINESS'),
  'culture': (ru: 'КУЛЬТУРА', en: 'CULTURE'),
  'sports': (ru: 'СПОРТ', en: 'SPORTS'),
  'local': (ru: 'МЕСТНЫЕ НОВОСТИ', en: 'LOCAL'),
};

const _sourceKeys = <String, ({String ru, String en})>{
  'editorial': (ru: 'Редакция', en: 'Editorial'),
  'guide': (ru: 'Справка', en: 'Guide'),
  'tip': (ru: 'Совет', en: 'Tip'),
};

typedef _DemoArticleEntry = ({
  String ruHeadline,
  String ruSummary,
  String ruSource,
  String enHeadline,
  String enSummary,
  String enSource,
});

const _demoTemplates = <String, _DemoArticleEntry>{
  'demo_intro': (
    ruHeadline: 'Apogeus научился верстать личную газету',
    ruSummary:
        'Свежие новости и подборки теперь складываются в классическую полосу '
        'с заголовочной шапкой, колонками и чёрно-белым фильтром для фотографий.',
    ruSource: 'Редакция',
    enHeadline: 'Apogeus can now lay out a personal newspaper',
    enSummary:
        'Fresh news and digests are now arranged into a classic broadsheet '
        'with a masthead, columns, and a black-and-white photo filter.',
    enSource: 'Editorial',
  ),
  'demo_settings': (
    ruHeadline: 'Название газеты и фильтр настраиваются',
    ruSummary:
        'В Настройках → Модули → Газета или через /newspaper title и /newspaper bw '
        'можно сменить шапку и переключить ч/б режим.',
    ruSource: 'Справка',
    enHeadline: 'Newspaper title and filter are customizable',
    enSummary:
        'In Settings → Modules → Newspaper, or via /newspaper title and /newspaper bw, '
        'you can change the masthead and toggle B&W mode.',
    enSource: 'Guide',
  ),
  'demo_howto': (
    ruHeadline: 'Как собрать настоящий выпуск',
    ruSummary:
        'Просто попроси в чате: «Собери газету по главным новостям дня» — '
        'ассистент сам подготовит материалы и оформит номер.',
    ruSource: 'Совет',
    enHeadline: 'How to build a real issue',
    enSummary:
        'Just ask in chat: “Put together a newspaper with today\'s top news” — '
        'the assistant will gather stories and typeset the edition.',
    enSource: 'Tip',
  ),
};

/// Narrowly scoped localization helper for newspaper chrome strings.
/// Uses `uiLanguage` and falls back to `uiText` for unknown keys.
String newspaperText(String source, [List<Object?> args = const []]) {
  if (!newspaperIsEnglish) {
    if (args.isEmpty) return source;
    return source.replaceAllMapped(
      _slotRe,
      (match) => '${args[int.parse(match[1]!)]}',
    );
  }
  final template = _enStrings[source];
  if (template == null) return uiText(source, args);
  if (args.isEmpty) return template;
  return template.replaceAllMapped(
    _slotRe,
    (match) => '${args[int.parse(match[1]!)]}',
  );
}

String? _normalizeIssueNum(dynamic issueNum) {
  if (issueNum == null) return null;
  if (issueNum is int) return '$issueNum';
  if (issueNum is num) return '${issueNum.toInt()}';
  final s = '$issueNum'.trim().replaceFirst(RegExp(r'^[№#]\s*'), '');
  return s.isEmpty ? null : s;
}

String newspaperIssueLabel(dynamic issueNum) {
  final normalized = _normalizeIssueNum(issueNum);
  if (normalized != null) {
    return newspaperText('ВЫП. №{0}', [normalized]);
  }
  return newspaperText('СПЕЦВЫПУСК');
}

String newspaperFooterText(String masthead, dynamic issueNum) {
  final upperTitle = masthead.toUpperCase();
  final normalized = _normalizeIssueNum(issueNum);
  if (normalized != null) {
    return newspaperText('{0}  ·  СТР. 1  ·  №{1}', [upperTitle, normalized]);
  }
  return newspaperText('{0}  ·  СТР. 1  ·  ВЫПУСК', [upperTitle]);
}

/// Resolves the masthead left-ear subtitle.
/// Localizes system defaults (both structured `subtitle_key` and historic cards)
/// while keeping user-supplied custom subtitles verbatim.
String newspaperSubtitle(Map<String, dynamic> data) {
  final key = (data['subtitle_key'] as String?)?.trim() ?? '';
  if (key == 'personal_digest') {
    return newspaperText('Личный выпуск новостей');
  }
  if (key == 'top_news') {
    return newspaperText('Все главные новости дня');
  }

  final raw = (data['subtitle'] as String?)?.trim() ?? '';
  if (raw.isEmpty) {
    return newspaperText('Все главные новости дня');
  }

  final lower = raw.toLowerCase();
  if (lower == 'личный выпуск новостей' ||
      lower == 'personal news digest' ||
      lower == 'personal news edition') {
    return newspaperText('Личный выпуск новостей');
  }
  if (lower == 'все главные новости дня' ||
      lower == "all the day's top news" ||
      lower == 'all main news of the day') {
    return newspaperText('Все главные новости дня');
  }
  return raw;
}

DateTime? _validDate(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final dt = DateTime(year, month, day);
  if (dt.year != year || dt.month != month || dt.day != day) return null;
  return dt;
}

DateTime? _parseIsoDate(dynamic raw) {
  if (raw is! String) return null;
  final s = raw.trim();
  if (s.isEmpty) return null;
  final m = _isoDateRe.firstMatch(s);
  if (m == null) return null;
  return _validDate(
    int.parse(m.group(1)!),
    int.parse(m.group(2)!),
    int.parse(m.group(3)!),
  );
}

DateTime? _parseLocalizedDate(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;

  final ru = _ruDateRe.firstMatch(s);
  if (ru != null) {
    final day = int.parse(ru.group(1)!);
    final month = _ruMonthMap[ru.group(2)!.toLowerCase()];
    final year = int.parse(ru.group(3)!);
    if (month != null) return _validDate(year, month, day);
  }

  final enMdy = _enMonthDayYearRe.firstMatch(s);
  if (enMdy != null) {
    final month = _enMonthMap[enMdy.group(1)!.toLowerCase()];
    final day = int.parse(enMdy.group(2)!);
    final year = int.parse(enMdy.group(3)!);
    if (month != null) return _validDate(year, month, day);
  }

  final enDmy = _enDayMonthYearRe.firstMatch(s);
  if (enDmy != null) {
    final day = int.parse(enDmy.group(1)!);
    final month = _enMonthMap[enDmy.group(2)!.toLowerCase()];
    final year = int.parse(enDmy.group(3)!);
    if (month != null) return _validDate(year, month, day);
  }

  return null;
}

String _formatDateHeader(DateTime dt) {
  if (newspaperIsEnglish) {
    return '${_weekdaysEn[dt.weekday - 1]}, ${_monthsEn[dt.month]} ${dt.day}, ${dt.year}'
        .toUpperCase();
  }
  return '${_weekdaysRu[dt.weekday - 1]}, ${dt.day} ${_monthsRuGen[dt.month]} ${dt.year}'
      .toUpperCase();
}

/// Resolves the masthead date bar text in the active UI language.
/// Prefers `date_iso`, falls back to parsing historic RU/EN `date_label`,
/// and preserves unrecognized custom date labels verbatim.
String newspaperDateHeader(Map<String, dynamic> data) {
  final isoDate = _parseIsoDate(data['date_iso']);
  if (isoDate != null) {
    return _formatDateHeader(isoDate);
  }

  final rawLabel = (data['date_label'] as String?)?.trim() ?? '';
  if (rawLabel.isEmpty) {
    return newspaperText('СВЕЖИЙ ВЫПУСК');
  }

  final lower = rawLabel.toLowerCase();
  if (lower == 'свежий выпуск' ||
      lower == 'latest issue' ||
      lower == 'latest release') {
    return newspaperText('СВЕЖИЙ ВЫПУСК');
  }

  final parsed = _parseLocalizedDate(rawLabel);
  if (parsed != null) {
    return _formatDateHeader(parsed);
  }

  return rawLabel.toUpperCase();
}

_DemoArticleEntry? _matchDemoArticle(Map<String, dynamic> article) {
  final templateId = (article['template_id'] as String?)?.trim() ?? '';
  if (templateId.isNotEmpty) {
    final byId = _demoTemplates[templateId];
    if (byId != null) return byId;
  }

  final headline = (article['headline'] as String?)?.trim() ?? '';
  final summary = (article['summary'] as String?)?.trim() ?? '';
  if (headline.isEmpty || summary.isEmpty) return null;

  for (final entry in _demoTemplates.values) {
    if ((headline == entry.ruHeadline && summary == entry.ruSummary) ||
        (headline == entry.enHeadline && summary == entry.enSummary)) {
      return entry;
    }
  }
  return null;
}

/// Resolves article headline, summary, and source.
/// Built-in system demo articles are localized; actual user/news articles
/// and source names are preserved verbatim.
({String headline, String summary, String source}) newspaperResolveArticle(
  Map<String, dynamic> article,
) {
  final demo = _matchDemoArticle(article);
  if (demo != null) {
    return newspaperIsEnglish
        ? (
            headline: demo.enHeadline,
            summary: demo.enSummary,
            source: demo.enSource,
          )
        : (
            headline: demo.ruHeadline,
            summary: demo.ruSummary,
            source: demo.ruSource,
          );
  }

  final headline = (article['headline'] as String?)?.trim() ?? '';
  final summary = (article['summary'] as String?)?.trim() ?? '';
  final sourceKey = (article['source_key'] as String?)?.trim().toLowerCase() ?? '';
  final localizedSource = _sourceKeys[sourceKey];
  final source = localizedSource != null
      ? (newspaperIsEnglish ? localizedSource.en : localizedSource.ru)
      : ((article['source'] as String?)?.trim() ?? '');
  return (headline: headline, summary: summary, source: source);
}

/// Resolves the uppercase kicker for an article.
/// Supports structured `category_key`, system default kicker labels,
/// and preserves custom user categories and news source names verbatim.
String newspaperKicker(
  Map<String, dynamic> article, {
  required bool isLead,
}) {
  final categoryKey =
      (article['category_key'] as String?)?.trim().toLowerCase() ?? '';
  final keyed = _categoryKeys[categoryKey];
  if (keyed != null) {
    return newspaperIsEnglish ? keyed.en : keyed.ru;
  }

  final cat = (article['category'] as String?)?.trim() ?? '';
  if (cat.isNotEmpty) {
    final lowerCat = cat.toLowerCase();
    if (lowerCat == 'главная тема' || lowerCat == 'top story') {
      return newspaperText('ГЛАВНАЯ ТЕМА');
    }
    return cat.toUpperCase();
  }

  final src = newspaperResolveArticle(article).source;
  if (src.isNotEmpty) return src.toUpperCase();
  return isLead ? newspaperText('ГЛАВНАЯ ТЕМА') : '';
}

String newspaperPhotoCaption(String source) {
  final trimmed = source.trim();
  if (trimmed.isEmpty) return '';
  return newspaperText('Фото: {0}', [trimmed]);
}
