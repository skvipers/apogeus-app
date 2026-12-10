import 'ui_strings.dart';
import 'package:flutter/material.dart';

import 'app_prefs.dart';
import 'chat_api.dart';

String _dateKey(DateTime day) => day.toIso8601String().split('T').first;

String _clock(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

class _CalendarSource {
  _CalendarSource(Json data)
      : id = data['id'] as String,
        name = data['name'] as String,
        color =
            int.tryParse('${data['color']}'.replaceFirst('#', ''), radix: 16);

  final String id;
  final String name;
  final int? color;

  Color accent(BuildContext context) => color == null
      ? Theme.of(context).colorScheme.primary
      : Color(0xff000000 | color!);
}

class _CalendarEvent {
  _CalendarEvent(Json data)
      : calendar = data['calendar_id'] as String,
        title = data['title'] as String,
        start = DateTime.parse(data['start'] as String),
        end = DateTime.tryParse(data['end'] as String? ?? ''),
        allDay = data['all_day'] == true,
        notes = data['notes'] as String? ?? '';

  final String calendar;
  final String title;
  final DateTime start;
  final DateTime? end;
  final bool allDay;
  final String notes;

  bool occursOn(DateTime day) {
    final first = DateUtils.dateOnly(start);
    final until = end;
    if (day.isBefore(first)) return false;
    if (until == null || !until.isAfter(start)) return day == first;
    if (allDay) return !day.isAfter(DateUtils.dateOnly(until));
    return day.isBefore(until);
  }

  String timeOn(DateTime day) {
    if (allDay) return uiText("Весь день");
    final startsToday = DateUtils.isSameDay(day, start);
    final until = end;
    final endsToday = until != null && DateUtils.isSameDay(day, until);
    if (startsToday && endsToday) return '${_clock(start)}–${_clock(until)}';
    if (startsToday) return _clock(start);
    if (endsToday) return uiText("до {0}", [_clock(until)]);
    return uiText("Продолжается");
  }
}

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key, required this.active, this.api});

  final bool active;
  final ChatApi? api;

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  static List<String> get _months => <String>[
    uiText("Январь"),
    uiText("Февраль"),
    uiText("Март"),
    uiText("Апрель"),
    uiText("Май"),
    uiText("Июнь"),
    uiText("Июль"),
    uiText("Август"),
    uiText("Сентябрь"),
    uiText("Октябрь"),
    uiText("Ноябрь"),
    uiText("Декабрь"),
  ];
  static const _weekdays = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];

  late final _api = widget.api ?? ChatApi();
  final _prefs = AppPrefs.current;
  DateTime _selected = DateUtils.dateOnly(DateTime.now());
  late DateTime _month = DateTime(_selected.year, _selected.month);
  Map<String, _CalendarSource> _sources = {};
  List<_CalendarEvent> _events = [];
  int _request = 0;
  bool _loading = false;
  bool _failed = false;
  bool _truncated = false;

  List<DateTime> get _days => [
        for (var index = 0; index < 42; index++)
          DateTime(_month.year, _month.month, 2 - _month.weekday + index),
      ];

  @override
  void initState() {
    super.initState();
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(CalendarScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _load();
  }

  @override
  void dispose() {
    if (widget.api == null) _api.client.close();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    final days = _days;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final response = await _api.get(
        'calendar?from=${_dateKey(days.first)}&to=${_dateKey(days.last)}',
      );
      if (!mounted || request != _request) return;
      final sources = (response['calendars'] as List)
          .cast<Json>()
          .map(_CalendarSource.new)
          .toList();
      final entries = (response['events'] as List)
          .cast<Json>()
          .map(_CalendarEvent.new)
          .toList();
      setState(() {
        _sources = {for (final source in sources) source.id: source};
        _events = entries;
        _truncated = response['truncated'] == true;
      });
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _showMonth(DateTime day) {
    final changed = _month.year != day.year || _month.month != day.month;
    setState(() {
      _selected = day;
      if (changed) {
        _month = DateTime(day.year, day.month);
        _events = [];
        _truncated = false;
      }
    });
    _load();
  }

  List<Widget> _sourceOptions(BuildContext context) => [
        for (final source in _sources.values)
          CheckboxListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            controlAffinity: ListTileControlAffinity.leading,
            value: _prefs.showsCalendar(source.id),
            onChanged: (value) => _prefs.setCalendarVisible(source.id, value!),
            title: Row(
              children: [
                _dot(source.accent(context)),
                const SizedBox(width: 8),
                Expanded(child: Text(source.name)),
              ],
            ),
          ),
      ];

  void _showSources() => showModalBottomSheet<void>(
        context: context,
        builder: (context) => SafeArea(
          child: ListenableBuilder(
            listenable: _prefs,
            builder: (context, _) => ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 12),
              children: _sourceOptions(context),
            ),
          ),
        ),
      );

  Widget _dot(Color color) => DecoratedBox(
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: const SizedBox.square(dimension: 8),
      );

  Widget _dateTile(
    BuildContext context,
    DateTime day,
    List<_CalendarEvent> entries, {
    required bool showTitles,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final selected = DateUtils.isSameDay(day, _selected);
    final today = DateUtils.isSameDay(day, DateTime.now());
    final textColor = selected
        ? cs.onSecondaryContainer
        : day.month == _month.month
            ? cs.onSurface
            : cs.onSurfaceVariant;
    return Expanded(
      child: Semantics(
        selected: selected,
        label:
            uiText("{0} {1}, событий: {2}", [day.day, _months[day.month - 1], entries.length]),
        child: Material(
          color: selected ? cs.secondaryContainer : cs.surfaceContainerLow,
          child: InkWell(
            onTap: () => setState(() => _selected = day),
            child: Container(
              height:
                  MediaQuery.textScalerOf(context).scale(showTitles ? 84 : 46),
              decoration: BoxDecoration(
                border: Border(
                  right: BorderSide(color: cs.outlineVariant),
                  bottom: BorderSide(color: cs.outlineVariant),
                ),
              ),
              padding: const EdgeInsets.all(4),
              child: Column(
                crossAxisAlignment: showTitles
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Text(
                    '${day.day}',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: today ? cs.primary : textColor,
                      decoration: today ? TextDecoration.underline : null,
                    ),
                  ),
                  if (showTitles) ...[
                    for (final event in entries.take(2))
                      Row(
                        children: [
                          _dot(_sources[event.calendar]?.accent(context) ??
                              cs.primary),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              event.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: textColor),
                            ),
                          ),
                        ],
                      ),
                    if (entries.length > 2)
                      Text('+${entries.length - 2}',
                          style: theme.textTheme.bodySmall),
                  ] else if (entries.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final id in entries
                            .map((event) => event.calendar)
                            .toSet()
                            .take(2))
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 1),
                            child: _dot(
                                _sources[id]?.accent(context) ?? cs.primary),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showEvent(_CalendarEvent event) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(event.title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_sources[event.calendar]?.name ?? ''),
                Text(
                    '${_dateKey(event.start)} · ${event.timeOn(DateUtils.dateOnly(event.start))}'),
                if (event.end != null &&
                    !DateUtils.isSameDay(event.start, event.end))
                  Text(
                      uiText("До {0}{1}", [_dateKey(event.end!), event.allDay ? '' : ' · ${_clock(event.end!)}'])),
                if (event.notes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  SelectableText(event.notes),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(uiText("Закрыть")),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _prefs,
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 860;
            final showTitles = constraints.maxWidth >= 580;
            final theme = Theme.of(context);
            final today = DateUtils.dateOnly(DateTime.now());
            final days = _days;
            final visible = _events
                .where((event) => _prefs.showsCalendar(event.calendar))
                .toList();
            final byDay = {
              for (final day in days)
                day: visible.where((event) => event.occursOn(day)).toList(),
            };
            final selectedEntries =
                byDay[_selected] ?? const <_CalendarEvent>[];
            return Row(
              children: [
                if (wide) ...[
                  SizedBox(
                    width: 220,
                    child: ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        Text(uiText("Календари"), style: theme.textTheme.titleMedium),
                        ..._sourceOptions(context),
                      ],
                    ),
                  ),
                  const VerticalDivider(width: 1),
                ],
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.all(showTitles ? 16 : 8),
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 4,
                        children: [
                          IconButton(
                            tooltip: uiText("Предыдущий месяц"),
                            onPressed: () => _showMonth(
                                DateTime(_month.year, _month.month - 1)),
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Text('${_months[_month.month - 1]} ${_month.year}',
                              style: theme.textTheme.titleLarge),
                          IconButton(
                            tooltip: uiText("Следующий месяц"),
                            onPressed: () => _showMonth(
                                DateTime(_month.year, _month.month + 1)),
                            icon: const Icon(Icons.chevron_right),
                          ),
                          TextButton(
                              onPressed: () => _showMonth(today),
                              child: Text(uiText("Сегодня"))),
                          if (!wide)
                            IconButton(
                              tooltip: uiText("Календари"),
                              onPressed: _sources.isEmpty ? null : _showSources,
                              icon: const Icon(Icons.filter_list),
                            ),
                          IconButton(
                            tooltip: uiText("Обновить календарь"),
                            onPressed: _loading ? null : _load,
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      if (_loading) const LinearProgressIndicator(),
                      if (_failed)
                        Text(uiText("Не удалось загрузить календарь."),
                            style: TextStyle(color: theme.colorScheme.error)),
                      if (_truncated)
                        Text(uiText("Показана часть событий за этот период.")),
                      Row(
                        children: [
                          for (final name in _weekdays)
                            Expanded(
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: Text(uiText(name), textAlign: TextAlign.center),
                              ),
                            ),
                        ],
                      ),
                      for (var week = 0; week < 6; week++)
                        Row(
                          children: [
                            for (final day in days.skip(week * 7).take(7))
                              _dateTile(context, day, byDay[day]!,
                                  showTitles: showTitles),
                          ],
                        ),
                      const SizedBox(height: 16),
                      Text(
                          '${uiText(_weekdays[_selected.weekday - 1])}, ${_dateKey(_selected)}',
                          style: theme.textTheme.titleMedium),
                      if (selectedEntries.isEmpty && !_loading && !_failed)
                         Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(uiText("Нет событий в выбранных календарях")),
                        ),
                      for (final event in selectedEntries)
                        ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 4),
                          leading: _dot(
                              _sources[event.calendar]?.accent(context) ??
                                  theme.colorScheme.primary),
                          title: Text(event.title),
                          subtitle: Text(
                              '${event.timeOn(_selected)} · ${_sources[event.calendar]?.name ?? ''}'),
                          onTap: () => _showEvent(event),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
}
