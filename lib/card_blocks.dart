import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'appearance.dart';
import 'ui_strings.dart';

typedef Block = Map<String, dynamic>;

const _tones = {
  'neutral',
  'muted',
  'accent',
  'positive',
  'warning',
  'negative'
};

bool _finite(Object? v) => v is num && v.isFinite && v.abs() <= 1e12;
bool _text(Object? v) => v is String && v.trim().isNotEmpty;
bool _optionalText(Object? v) => v == null || v is String;
bool _tone(Object? v) => v == null || _tones.contains(v);

/// A cached payload may come from a newer server. Use its textual projection
/// when this client cannot display the entire composition.
List<Block>? parseCardBlocks(Object? raw) {
  if (raw is! List || raw.length > 12) return null;
  var remaining = 12;
  bool valid(Object? value, {required bool nested}) {
    if (--remaining < 0 || value is! Block || !_tone(value['tone'])) {
      return false;
    }
    switch (value['type']) {
      case 'text':
        return _text(value['text']) &&
            {null, 'heading', 'body', 'caption'}.contains(value['style']);
      case 'metric':
        return _text(value['label']) &&
            _text(value['value']) &&
            _optionalText(value['detail']);
      case 'group':
        final children = value['blocks'];
        return !nested &&
            {1, 2}.contains(value['columns']) &&
            children is List &&
            children.isNotEmpty &&
            children.length <= 4 &&
            children.every((b) => valid(b, nested: true));
      case 'table':
        final cols = value['columns'], rows = value['rows'];
        return _optionalText(value['title']) &&
            cols is List &&
            cols.isNotEmpty &&
            cols.length <= 4 &&
            cols.every(_text) &&
            rows is List &&
            rows.isNotEmpty &&
            rows.length <= 12 &&
            rows.every((r) =>
                r is List &&
                r.length == cols.length &&
                r.every((cell) => cell is String || _finite(cell)));
      case 'chart':
        final labels = value['labels'], series = value['series'];
        return _text(value['title']) &&
            _optionalText(value['unit']) &&
            {'line', 'bar'}.contains(value['kind']) &&
            labels is List &&
            labels.isNotEmpty &&
            (value['kind'] != 'line' || labels.length >= 2) &&
            labels.length <= 24 &&
            labels.every(_text) &&
            series is List &&
            series.isNotEmpty &&
            series.length <= 3 &&
            series.every((s) =>
                s is Block &&
                _text(s['label']) &&
                _tone(s['tone']) &&
                s['values'] is List &&
                s['values'].length == labels.length &&
                (s['values'] as List).every(_finite));
      case 'diagram':
        final elements = value['elements'];
        return _text(value['title']) &&
            _text(value['description']) &&
            elements is List &&
            elements.isNotEmpty &&
            elements.length <= 24 &&
            elements.every(_validElement);
      default:
        return false;
    }
  }

  return raw.every((b) => valid(b, nested: false)) ? raw.cast<Block>() : null;
}

bool _validElement(Object? v) {
  if (v is! Block || !_tone(v['tone'])) return false;
  bool coord(String key, int limit) =>
      _finite(v[key]) && v[key] >= 0 && v[key] <= limit;
  switch (v['type']) {
    case 'line':
    case 'arrow':
      return coord('x1', 100) &&
          coord('x2', 100) &&
          coord('y1', 60) &&
          coord('y2', 60);
    case 'circle':
      return coord('cx', 100) && coord('cy', 60) && coord('r', 30);
    case 'rect':
      return coord('x', 100) &&
          coord('y', 60) &&
          coord('w', 100) &&
          coord('h', 60);
    case 'label':
      return coord('x', 100) && coord('y', 60) && _text(v['text']);
    default:
      return false;
  }
}

Color _ink(ThemeData t, Object? tone) => switch (tone) {
      'accent' => t.colorScheme.primary,
      'muted' => t.colorScheme.onSurfaceVariant,
      'positive' => StatusTone.success.colors(t.brightness).fg,
      'warning' => StatusTone.warning.colors(t.brightness).fg,
      'negative' => t.colorScheme.error,
      _ => t.colorScheme.onSurface,
    };

class CardBlockLayout extends StatelessWidget {
  const CardBlockLayout(this.blocks, {super.key});
  final List<Block> blocks;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, b) in blocks.indexed)
          Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
              child: _block(context, b)),
      ]);

  Widget _block(BuildContext context, Block b) {
    final theme = Theme.of(context);
    final styles = theme.textTheme;
    switch (b['type']) {
      case 'text':
        final style = switch (b['style']) {
          'heading' => styles.titleSmall,
          'caption' => styles.bodySmall,
          _ => styles.bodyMedium,
        };
        return Semantics(
            header: b['style'] == 'heading',
            child: Text(b['text'],
                style: style?.copyWith(color: _ink(theme, b['tone']))));
      case 'metric':
        return DecoratedBox(
          decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(8)),
          child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(b['label'], style: styles.labelMedium),
                    Text(b['value'],
                        style: styles.titleLarge
                            ?.copyWith(color: _ink(theme, b['tone']))),
                    if (b['detail'] case final String detail
                        when detail.isNotEmpty)
                      Text(detail, style: styles.bodySmall),
                  ])),
        );
      case 'group':
        final children = (b['blocks'] as List).cast<Block>();
        return LayoutBuilder(builder: (context, box) {
          final two = b['columns'] == 2 &&
              box.maxWidth >=
                  2 * MediaQuery.textScalerOf(context).scale(168) + 10;
          if (!two) return CardBlockLayout(children);
          return Column(children: [
            for (var i = 0; i < children.length; i += 2)
              Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _block(context, children[i])),
                        const SizedBox(width: 10),
                        Expanded(
                            child: i + 1 < children.length
                                ? _block(context, children[i + 1])
                                : const SizedBox()),
                      ])),
          ]);
        });
      case 'table':
        return _DataTableBlock(b);
      case 'chart':
        return _ChartBlock(b);
      default:
        return _Diagram(b);
    }
  }
}

class _DataTableBlock extends StatefulWidget {
  const _DataTableBlock(this.block);
  final Block block;
  @override
  State<_DataTableBlock> createState() => _DataTableBlockState();
}

class _DataTableBlockState extends State<_DataTableBlock> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final b = widget.block;
    final headers = (b['columns'] as List).cast<String>(),
        rows = b['rows'] as List;
    final theme = Theme.of(context);
    TableRow row(List cells, bool header) => TableRow(
          decoration: header
              ? BoxDecoration(color: theme.colorScheme.surfaceContainerHigh)
              : null,
          children: [
            for (final cell in cells)
              Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                  child: Text('$cell',
                      style: header
                          ? theme.textTheme.labelLarge
                          : theme.textTheme.bodyMedium))
          ],
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (b['title'] case final String title when title.isNotEmpty)
        Text(title, style: theme.textTheme.titleSmall),
      LayoutBuilder(builder: (context, box) {
        final minWidth =
            headers.length * MediaQuery.textScalerOf(context).scale(78);
        final table = Table(
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            border: TableBorder(
                horizontalInside:
                    BorderSide(color: theme.colorScheme.outlineVariant)),
            children: [
              row(headers, true),
              for (final cells in rows.take(expanded ? rows.length : 4))
                row(cells, false)
            ]);
        return box.maxWidth >= minWidth
            ? table
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: minWidth, child: table));
      }),
      if (rows.length > 4)
        TextButton(
          onPressed: () => setState(() => expanded = !expanded),
          child: Text(expanded
              ? uiText('Свернуть таблицу')
              : uiText('Все строки ({0})', [rows.length])),
        ),
    ]);
  }
}

class _ChartBlock extends StatefulWidget {
  const _ChartBlock(this.block);
  final Block block;
  @override
  State<_ChartBlock> createState() => _ChartBlockState();
}

String _tick(double n) {
  if (n == 0) return '0';
  if (n.abs() >= 1e5 || n.abs() < .001) return n.toStringAsExponential(1);
  return num.parse(n.toStringAsPrecision(4))
      .toString()
      .replaceFirst(RegExp(r'\.0$'), '');
}

class _ChartBlockState extends State<_ChartBlock> {
  int index = 0;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), b = widget.block;
    final labels = (b['labels'] as List).cast<String>();
    final series = (b['series'] as List).cast<Block>();
    final values = [
      for (final s in series) [for (final num v in s['values']) v.toDouble()]
    ];
    final colors = [
      for (final (i, s) in series.indexed)
        _ink(theme, s['tone'] ?? const ['accent', 'positive', 'warning'][i])
    ];
    final bars = b['kind'] == 'bar';
    final numbers = values.expand((row) => row);
    var low = numbers.reduce(math.min), high = numbers.reduce(math.max);
    if (bars) {
      low = math.min(low, 0);
      high = math.max(high, 0);
    }
    if (low == high) {
      final margin = low == 0 ? 1.0 : math.max(low.abs() * .1, 1e-12);
      if (!bars || low != 0) low -= margin;
      high += margin;
    }
    final selected = index.clamp(0, labels.length - 1);
    void choose(int next) {
      if (next != selected && next >= 0 && next < labels.length) {
        setState(() => index = next);
      }
    }

    final unit = b['unit'] as String? ?? '';
    List<String> detailsAt(int point) => [
          for (final s in series)
            "${s['label']} · ${s['values'][point]}${unit.isEmpty ? '' : ' $unit'}"
        ];
    final details = detailsAt(selected);
    String pointLabel(int point) =>
        [labels[point], ...detailsAt(point)].join(', ');
    final axis = theme.textTheme.labelSmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(b['title'], style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      Row(children: [
        SizedBox(
            height: 116,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_tick(high), style: axis),
                  Text(_tick(low), style: axis)
                ])),
        const SizedBox(width: 6),
        Expanded(
            child: SizedBox(
                height: 116,
                child: LayoutBuilder(
                    builder: (context, box) => Semantics(
                        label: b['title'],
                        value: pointLabel(selected),
                        increasedValue: selected + 1 < labels.length
                            ? pointLabel(selected + 1)
                            : null,
                        decreasedValue:
                            selected > 0 ? pointLabel(selected - 1) : null,
                        onIncrease: selected + 1 < labels.length
                            ? () => choose(selected + 1)
                            : null,
                        onDecrease:
                            selected > 0 ? () => choose(selected - 1) : null,
                        child: GestureDetector(
                          excludeFromSemantics: true,
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (e) => choose((e.localPosition.dx /
                                  box.maxWidth *
                                  labels.length)
                              .floor()
                              .clamp(0, labels.length - 1)),
                          child: CustomPaint(
                              painter: _Plot(
                                  values,
                                  colors,
                                  bars,
                                  selected,
                                  low,
                                  high,
                                  theme.colorScheme.outlineVariant,
                                  theme.colorScheme.onSurfaceVariant)),
                        ))))),
      ]),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Flexible(
            child: Text(labels.first,
                style: axis, maxLines: 1, overflow: TextOverflow.ellipsis)),
        if (labels.length > 1)
          Flexible(
              child: Text(labels.last,
                  style: axis,
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis)),
      ]),
      CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                choose(selected + 1),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                choose(selected - 1),
          },
          child: Row(children: [
            IconButton(
                tooltip: uiText('Предыдущее значение'),
                icon: const Icon(Icons.chevron_left),
                onPressed: selected == 0 ? null : () => choose(selected - 1)),
            Expanded(
                child: Semantics(
                    liveRegion: true,
                    child: Text(labels[selected],
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelLarge))),
            IconButton(
                tooltip: uiText('Следующее значение'),
                icon: const Icon(Icons.chevron_right),
                onPressed: selected + 1 == labels.length
                    ? null
                    : () => choose(selected + 1)),
          ])),
      Wrap(spacing: 12, runSpacing: 4, children: [
        for (final (i, text) in details.indexed)
          Text('${const ['●', '■', '▲'][i]} $text',
              style: theme.textTheme.bodySmall?.copyWith(color: colors[i])),
      ]),
    ]);
  }
}

class _Plot extends CustomPainter {
  _Plot(this.values, this.colors, this.bars, this.selected, this.low, this.high,
      this.grid, this.mark);
  final List<List<double>> values;
  final List<Color> colors;
  final bool bars;
  final int selected;
  final double low, high;
  final Color grid, mark;
  @override
  void paint(Canvas canvas, Size size) {
    final count = values.first.length, step = size.width / count;
    double x(int i) => (i + .5) * step;
    double y(double n) =>
        5 + (1 - (n - low) / (high - low)) * (size.height - 10);
    final gridPaint = Paint()..color = grid;
    for (final h in [5.0, size.height / 2, size.height - 5]) {
      canvas.drawLine(Offset(0, h), Offset(size.width, h), gridPaint);
    }
    if (low < 0 && high > 0) {
      canvas.drawLine(
          Offset(0, y(0)), Offset(size.width, y(0)), Paint()..color = mark);
    }
    canvas.drawLine(Offset(x(selected), 3),
        Offset(x(selected), size.height - 3), Paint()..color = mark);
    for (final (s, row) in values.indexed) {
      final ink = Paint()..color = colors[s];
      final w = step * .78 / values.length;
      for (final (i, n) in row.indexed) {
        final point = Offset(x(i), y(n));
        if (bars) {
          final left = x(i) - step * .39 + s * w;
          canvas.drawRect(
              Rect.fromLTRB(left, math.min(y(0), point.dy), left + w * .88,
                  math.max(y(0), point.dy)),
              ink);
        } else {
          if (i > 0) {
            canvas.drawLine(
                Offset(x(i - 1), y(row[i - 1])), point, ink..strokeWidth = 2);
          }
          final radius = i == selected ? 4.0 : 2.5;
          switch (s) {
            case 0:
              canvas.drawCircle(point, radius, ink);
            case 1:
              canvas.drawRect(
                  Rect.fromCenter(
                      center: point, width: radius * 2, height: radius * 2),
                  ink);
            default:
              canvas.drawPath(
                  Path()
                    ..moveTo(point.dx, point.dy - radius)
                    ..lineTo(point.dx + radius, point.dy + radius)
                    ..lineTo(point.dx - radius, point.dy + radius)
                    ..close(),
                  ink);
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Plot oldDelegate) => true;
}

class _Diagram extends StatelessWidget {
  const _Diagram(this.b);
  final Block b;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(b['title'], style: theme.textTheme.titleSmall),
      Align(
          alignment: Alignment.center,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: AspectRatio(
                aspectRatio: 100 / 60,
                child: ClipRect(
                    child: CustomPaint(
                        painter: _DiagramPainter(
                            (b['elements'] as List).cast<Block>(),
                            theme,
                            Directionality.of(context))))),
          )),
      Text(b['description'], style: theme.textTheme.bodySmall),
    ]);
  }
}

class _DiagramPainter extends CustomPainter {
  _DiagramPainter(this.elements, this.theme, this.direction);
  final List<Block> elements;
  final ThemeData theme;
  final TextDirection direction;
  @override
  void paint(Canvas c, Size size) {
    final scale = size.width / 100;
    if (scale <= 0) return;
    c.scale(scale);
    for (final e in elements) {
      double v(String k) => (e[k] as num).toDouble();
      final paint = Paint()
        ..color = _ink(theme, e['tone'])
        ..style = PaintingStyle.stroke
        ..strokeWidth = .9
        ..strokeCap = StrokeCap.round;
      switch (e['type']) {
        case 'line':
        case 'arrow':
          final a = Offset(v('x1'), v('y1')), b = Offset(v('x2'), v('y2'));
          c.drawLine(a, b, paint);
          final d = b - a;
          if (e['type'] == 'arrow' && d.distance > 0) {
            final back = d / d.distance * math.min(3.2, d.distance * .4);
            final side = Offset(-back.dy, back.dx) * .55;
            c.drawLine(b, b - back + side, paint);
            c.drawLine(b, b - back - side, paint);
          }
        case 'rect':
          c.drawRect(Rect.fromLTWH(v('x'), v('y'), v('w'), v('h')), paint);
        case 'circle':
          c.drawCircle(Offset(v('cx'), v('cy')), v('r'), paint);
        case 'label':
          final label = TextPainter(
              text: TextSpan(
                  text: e['text'],
                  style: theme.textTheme.labelSmall
                      ?.copyWith(fontSize: 4.8, color: paint.color)),
              textDirection: direction,
              maxLines: 1,
              ellipsis: '…')
            ..layout(maxWidth: 100);
          final pos = Offset(
              (v('x') - label.width / 2).clamp(0, 100 - label.width).toDouble(),
              (v('y') - label.height / 2)
                  .clamp(0, 60 - label.height)
                  .toDouble());
          label.paint(c, pos);
          label.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(_DiagramPainter oldDelegate) =>
      elements != oldDelegate.elements ||
      theme != oldDelegate.theme ||
      direction != oldDelegate.direction;
}
