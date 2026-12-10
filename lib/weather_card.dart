import 'ui_strings.dart';
import 'package:flutter/material.dart';

class WeatherForecastCard extends StatefulWidget {
  const WeatherForecastCard({
    super.key,
    required this.data,
  });

  final Map<String, dynamic> data;

  @override
  State<WeatherForecastCard> createState() => _WeatherForecastCardState();
}

class _WeatherForecastCardState extends State<WeatherForecastCard> {
  int selectedDay = 0;

  IconData _weatherIcon(String? kind) => switch (kind) {
        'sun' => Icons.wb_sunny_outlined,
        'rain' => Icons.umbrella_outlined,
        'snow' => Icons.ac_unit,
        'wind' => Icons.air,
        _ => Icons.cloud_outlined,
      };

  Color _iconColor(String? kind, ColorScheme cs) => switch (kind) {
        'sun' => Colors.amber.shade600,
        'rain' => Colors.lightBlue.shade400,
        'snow' => Colors.indigo.shade300,
        'wind' => Colors.teal.shade400,
        _ => cs.onSurfaceVariant,
      };

  String _tempStr(dynamic v) {
    if (v is! num) return '—';
    final n = v.round();
    return '${n < 0 ? '−' : ''}${n.abs()}°';
  }

  String _dayLabel(Map day) {
    final label = day['label'] as String? ?? '';
    if (uiLanguage.value != 'en') return label;
    if (day['label_en'] is String) return day['label_en'] as String;
    // Archived forecasts carry the original relative day and ISO date.
    if (label == 'сегодня') return 'today';
    if (label == 'завтра') return 'tomorrow';
    final date = DateTime.tryParse(day['date'] as String? ?? '');
    if (date == null) return label;
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return '${weekdays[date.weekday - 1]} ${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}';
  }

  String _headline(List<Map<String, dynamic>> days) {
    final headline = (widget.data['headline'] as String?)?.trim() ?? '';
    if (uiLanguage.value != 'en') return headline;
    if (widget.data['headline_en'] is String) {
      return widget.data['headline_en'] as String;
    }
    if (headline.startsWith('Окон нет:')) {
      return 'No ride windows (${days.length}d)';
    }
    final match = RegExp(r'^(.+) (\d{2}–\d{2}) — катаем$').firstMatch(headline);
    if (match != null) {
      for (final day in days) {
        if (day['label'] == match[1]!.toLowerCase()) {
          return 'Ride ${_dayLabel(day)} ${match[2]}';
        }
      }
    }
    return headline;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: uiLanguage,
        builder: (context, _, __) => _forecast(context),
      );

  Widget _forecast(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final city = (widget.data['city'] as String?)?.trim() ?? '';
    final hasWindows = widget.data['has_windows'] == true;
    final vehicles = ((widget.data['vehicles'] as List?) ?? const [])
        .map((e) => '$e'.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final days = ((widget.data['days'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (days.isEmpty) return const SizedBox.shrink();
    final headline = _headline(days);
    final idx = selectedDay.clamp(0, days.length - 1);
    final active = days[idx];
    final gust = active['gust_max'];
    final gusts = gust is num
        ? (uiLanguage.value == 'en'
            ? ' (gusts ${gust.round()} m/s)'
            : ' (порывы ${gust.round()})')
        : '';
    final activeWindows =
        ((active['windows'] as List?) ?? const []).whereType<Map>().toList();
    final activeHourly =
        ((active['hourly'] as List?) ?? const []).whereType<Map>().toList();

    final verdictBg = hasWindows
        ? Colors.green.withOpacity(dark ? 0.18 : 0.14)
        : cs.errorContainer.withOpacity(0.55);
    final verdictFg = hasWindows
        ? (dark ? Colors.green.shade300 : Colors.green.shade900)
        : cs.onErrorContainer;

    return Container(
      constraints: const BoxConstraints(maxWidth: 560),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withOpacity(0.6)),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.location_on_outlined,
                  size: 16, color: cs.onSurfaceVariant),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  city.isNotEmpty ? city : uiText("Прогноз погоды"),
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (headline.isNotEmpty)
                Flexible(
                    child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: verdictBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    headline,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: verdictFg,
                    ),
                  ),
                )),
            ],
          ),
          if (vehicles.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              uiText("Транспорт: {0}", [vehicles.join(', ')]),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, constraints) {
            const gap = 6.0;
            final minWidth = MediaQuery.textScalerOf(context).scale(74);
            final fits = ((constraints.maxWidth + gap) / (minWidth + gap))
                .floor()
                .clamp(1, days.length);
            final rows = (days.length / fits).ceil();
            final columns = (days.length / rows).ceil();
            final width =
                (constraints.maxWidth - (columns - 1) * gap) / columns;
            return Wrap(spacing: gap, runSpacing: gap, children: [
              for (var i = 0; i < days.length; i++)
                SizedBox(
                  width: width,
                  child: _dayTile(context, days[i], i == idx, () {
                    setState(() => selectedDay = i);
                  }),
                ),
            ]);
          }),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withOpacity(0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${_dayLabel(active)}: ${_tempStr(active['tmin'])}…${_tempStr(active['tmax'])}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    if (active['feels_max'] is num &&
                        active['tmax'] is num &&
                        ((active['tmax'] as num) -
                                (active['feels_max'] as num)) >=
                            2)
                      Text(
                        uiText(
                            "ощущается {0}", [_tempStr(active['feels_max'])]),
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    if (active['wind_max'] is num)
                      Text(
                        uiText("ветер {0} м/с{1}",
                            [(active['wind_max'] as num).round(), gusts]),
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    Text(
                      uiText("осадки {0}% ({1} мм)", [
                        active['precip_prob'] ?? 0,
                        active['precip_mm'] ?? 0
                      ]),
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                if (activeWindows.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final w in activeWindows)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.green.withOpacity(dark ? 0.2 : 0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            uiText("Окно {0}–{1} · ~{2}", [
                              w['from'].toString().padLeft(2, '0'),
                              w['to'].toString().padLeft(2, '0'),
                              _tempStr(w['temp'])
                            ]),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: dark
                                  ? Colors.green.shade300
                                  : Colors.green.shade900,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (activeHourly.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final h in activeHourly)
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 6),
                            decoration: BoxDecoration(
                              color: cs.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: cs.outlineVariant.withOpacity(0.5)),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  '${(h['hour'] ?? 0).toString().padLeft(2, '0')}:00',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _tempStr(h['temp']),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '${h['precip_prob'] ?? 0}%',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: (h['precip_prob'] as num? ?? 0) >= 40
                                        ? Colors.lightBlue.shade400
                                        : cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dayTile(
    BuildContext context,
    Map<String, dynamic> d,
    bool selected,
    VoidCallback onTap,
  ) {
    final cs = Theme.of(context).colorScheme;
    final kind = d['kind'] as String?;
    final hasWin = (d['windows'] as List?)?.isNotEmpty == true;
    return Material(
      color: selected ? cs.secondaryContainer.withOpacity(0.7) : cs.surface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? cs.primary : cs.outlineVariant.withOpacity(0.5),
            ),
          ),
          child: Column(
            children: [
              Text(
                _dayLabel(d),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              const SizedBox(height: 4),
              Icon(_weatherIcon(kind), size: 22, color: _iconColor(kind, cs)),
              const SizedBox(height: 4),
              Text(
                '${_tempStr(d['tmax'])} / ${_tempStr(d['tmin'])}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (hasWin)
                    Container(
                      width: 6,
                      height: 6,
                      margin: const EdgeInsets.only(right: 4),
                      decoration: const BoxDecoration(
                        color: Colors.green,
                        shape: BoxShape.circle,
                      ),
                    ),
                  Text(
                    '${d['precip_prob'] ?? 0}%',
                    style: TextStyle(
                      fontSize: 11,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
