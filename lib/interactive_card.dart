import 'package:flutter/material.dart';

import 'card_blocks.dart';
import 'ui_strings.dart';

typedef CardItem = ({String id, String label, bool enabled});

/// Only bundled icons are accepted. Pin text is a snapshot of the same revision.
class CardStrip {
  const CardStrip(this.icon, this.title, this.detail);
  final IconData icon;
  final String title, detail;
  static const icons = {
    'chart': Icons.show_chart_rounded,
    'weather': Icons.wb_sunny_outlined,
    'cart': Icons.shopping_cart_outlined,
    'backpack': Icons.backpack_outlined,
    'checklist': Icons.checklist_rounded,
    'map': Icons.map_outlined,
    'calendar': Icons.calendar_month_outlined,
    'clock': Icons.schedule_outlined,
    'game': Icons.sports_esports_outlined,
    'book': Icons.menu_book_outlined,
    'wallet': Icons.account_balance_wallet_outlined,
    'heart': Icons.favorite_border_rounded,
    'activity': Icons.monitor_heart_outlined,
    'table': Icons.table_chart_outlined,
    'pin': Icons.push_pin,
  };
  static final _pictograms = RegExp(
      r'[\p{Extended_Pictographic}\p{Regional_Indicator}\uFE0F\u200D\u20E3\u{1F3FB}-\u{1F3FF}]',
      unicode: true);

  factory CardStrip.fromCard(Map card) {
    final compact = card['compact'];
    String clean(String s) => s.replaceAll(_pictograms, '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final title = [
      if (compact is Map) compact['title'],
      card['title'], card['text'], card['fallback'], card['id']
    ].whereType<String>().map((s) => clean(s.split('\n').first)).where((s) => s.isNotEmpty).firstOrNull;
    final detail = compact is Map ? compact['detail'] : null;
    return CardStrip(
      (compact is Map ? icons[compact['icon']] : null) ?? Icons.push_pin,
      title ?? '…',
      detail is String ? clean(detail) : '',
    );
  }

  String get caption => detail.isEmpty ? title : '$title · $detail';
}

/// The renderer only interprets the server's public presentation of a state.
class InteractiveCardView {
  const InteractiveCardView._(
      this.id,
      this.revision,
      this.title,
      this.text,
      this.story,
      this.fallback,
      this.grid,
      this.columns,
      this.items,
      this.blocks,
      this.input);
  final String id, title, text, story, fallback;
  final int revision, columns;
  final bool grid;
  final ({String label, int limit})? input;
  final List<CardItem> items;
  final List<Block> blocks;

  static InteractiveCardView? parse(Map raw) {
    final id = raw['id'], revision = raw['revision'], columns = raw['columns'];
    final title = raw['title'], body = raw['text'], layout = raw['layout'];
    final items = raw['items'], fallback = raw['fallback'];
    if (raw['type'] != 'interactive' ||
        raw['version'] is! int ||
        raw['version'] != 1 ||
        id is! String ||
        id.isEmpty ||
        revision is! int ||
        revision < 0 ||
        title is! String ||
        body is! String ||
        (fallback != null && fallback is! String) ||
        (layout != 'grid' && layout != 'list') ||
        columns is! int ||
        columns < 1 ||
        columns > 5 ||
        items is! List ||
        items.length > 25) {
      return null;
    }
    final seen = <String>{};
    final controls = <CardItem>[];
    for (final item in items) {
      if (item is! Map) return null;
      final itemId = item['id'],
          label = item['label'],
          enabled = item['enabled'];
      if (itemId is! String ||
          itemId.isEmpty ||
          !seen.add(itemId) ||
          label is! String ||
          (layout == 'list' && label.trim().isEmpty) ||
          enabled is! bool) {
        return null;
      }
      controls.add((id: itemId, label: label, enabled: enabled));
    }
    final field = raw['input'];
    final input = switch (field) {
      {'label': final String label, 'max_length': final int limit}
          when label.trim().isNotEmpty && limit > 0 && limit <= 160 =>
        (label: label, limit: limit),
      _ => null,
    };
    final blocks =
        raw['intro'] is String ? parseCardBlocks(raw['blocks']) : null;
    final visible =
        blocks != null && blocks.isNotEmpty ? raw['intro'] as String : body;
    // Older servers only supply a combined caption. Never infer narration
    // from line breaks or strip a partial match.
    final prefix = raw['story'];
    final story = prefix is String &&
            prefix.trim().isNotEmpty &&
            (visible == prefix || visible.startsWith('$prefix\n'))
        ? prefix
        : '';
    final caption = story.isEmpty
        ? visible
        : visible == story
            ? ''
            : visible.substring(story.length + 1);
    return InteractiveCardView._(
        id,
        revision,
        title,
        caption,
        story,
        fallback as String? ?? '',
        layout == 'grid',
        columns,
        controls,
        blocks ?? const [],
        input);
  }

  String removeFallback(String message) {
    if (fallback.isEmpty) return message;
    if (message == fallback) return '';
    final suffix = '\n\n$fallback';
    return message.endsWith(suffix)
        ? message.substring(0, message.length - suffix.length)
        : message;
  }
}

class InteractiveChatCard extends StatelessWidget {
  const InteractiveChatCard(
      {super.key,
      required this.view,
      required this.connected,
      required this.pending,
      required this.onChoose,
      this.trailing,
      this.onSubmit});
  final Widget? trailing;
  final InteractiveCardView view;
  final bool connected, pending;
  final ValueChanged<String> onChoose;
  final ValueChanged<String>? onSubmit;

  Widget control(BuildContext context, int index, {bool square = false}) {
    final item = view.items[index];
    final label =
        item.label.trim().isEmpty ? uiText('Пустая клетка') : item.label;
    final semanticLabel = view.grid
        ? uiText('Строка {0}, столбец {1}. {2}',
            [index ~/ view.columns + 1, index % view.columns + 1, label])
        : label;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final choose =
        connected && !pending && item.enabled ? () => onChoose(item.id) : null;
    final child = Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: Text(item.label,
          textAlign: view.grid ? TextAlign.center : TextAlign.start),
    );
    if (square) {
      return AspectRatio(
        aspectRatio: 1,
        child: TextButton(
          key: ValueKey(item.id),
          onPressed: choose,
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            shape: const RoundedRectangleBorder(),
            foregroundColor: scheme.primary,
            disabledForegroundColor: scheme.onSurface,
            textStyle: theme.textTheme.headlineMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          child: child,
        ),
      );
    }
    // An occupied square is still part of the readable board.
    return OutlinedButton(
      key: ValueKey(item.id),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: view.grid
            ? const EdgeInsets.symmetric(horizontal: 4, vertical: 6)
            : null,
        alignment:
            view.grid ? Alignment.center : AlignmentDirectional.centerStart,
        disabledForegroundColor: scheme.onSurfaceVariant,
      ),
      onPressed: choose,
      child: child,
    );
  }

  Widget grid(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final columns = view.columns;
        // A board of symbols needs square touch targets. Grids of longer
        // choices keep room for their labels to wrap.
        final square = view.items
            .every((item) => item.label.trim().characters.length <= 1);
        final rows = <TableRow>[
          for (int first = 0; first < view.items.length; first += columns)
            TableRow(children: [
              for (int i = first; i < first + columns; i++)
                i >= view.items.length
                    ? const SizedBox.shrink()
                    : square
                        ? control(context, i, square: true)
                        : Padding(
                            padding: const EdgeInsets.all(2),
                            child: control(context, i),
                          ),
            ]),
        ];
        final scheme = Theme.of(context).colorScheme;
        final table = Table(
            border: square
                ? TableBorder.symmetric(
                    inside: BorderSide(color: scheme.outline))
                : null,
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: rows);
        final board = square
            ? Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: columns * 76.0),
                  child: Material(
                    color: scheme.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      side: BorderSide(color: scheme.outline),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: table,
                  ),
                ),
              )
            : table;
        final minWidth = columns * (square ? 48.0 : 52.0);
        return constraints.maxWidth < minWidth
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: minWidth, child: board))
            : board;
      });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: uiLanguage,
        builder: (context, _) =>
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (view.title.isNotEmpty || trailing != null)
            Row(children: [
              Expanded(child: Semantics(
                header: true,
                child: Text(view.title,
                    style: Theme.of(context).textTheme.titleMedium))),
              if (trailing != null) trailing!,
            ]),
          if (view.text.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 4), child: Text(view.text)),
          if (view.blocks.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: CardBlockLayout(view.blocks,
                    key: ValueKey((view.id, view.revision)))),
          if (view.items.isNotEmpty) ...[
            const SizedBox(height: 8),
            if (view.grid)
              grid(context)
            else
              for (var i = 0; i < view.items.length; i++)
                Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: control(context, i)),
          ],
          if (view.input case final input?)
            _CardInput(
              key: ValueKey((view.id, view.revision)),
              label: input.label,
              limit: input.limit,
              onSubmit: connected && !pending ? onSubmit : null,
            ),
          if (pending)
            LinearProgressIndicator(
                semanticsLabel: uiText('Обновление карточки'))
          else if (!connected &&
              (view.input != null || view.items.any((item) => item.enabled)))
            Text(uiText(
                'Действия карточки доступны при подключении к серверу.')),
        ]),
      );
}

class _CardInput extends StatefulWidget {
  const _CardInput(
      {super.key,
      required this.label,
      required this.limit,
      required this.onSubmit});
  final String label;
  final int limit;
  final ValueChanged<String>? onSubmit;

  @override
  State<_CardInput> createState() => _CardInputState();
}

class _CardInputState extends State<_CardInput> {
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void submit() {
    final text = controller.text.trim();
    if (text.isNotEmpty) widget.onSubmit?.call(text);
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (_, draft, __) => TextField(
            controller: controller,
            enabled: widget.onSubmit != null,
            textInputAction: TextInputAction.done,
            maxLength: widget.limit,
            decoration: InputDecoration(
                labelText: widget.label,
                counterText: '',
                suffixIcon: IconButton(
                    tooltip: uiText('Отправить ответ'),
                    icon: const Icon(Icons.send_outlined),
                    onPressed:
                        widget.onSubmit != null && draft.text.trim().isNotEmpty
                            ? submit
                            : null)),
            onSubmitted: (_) => submit(),
          ),
        ),
      );
}
