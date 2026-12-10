import 'ui_strings.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'chat_api.dart';
import 'windows_session.dart';

class MediaCollectionCard extends StatefulWidget {
  const MediaCollectionCard({
    super.key,
    required this.items,
    required this.api,
    required this.imageCache,
    required this.onPreviewPoster,
    required this.onQuickReply,
    required this.onMarkWatched,
    required this.onAllWatched,
  });

  final List<dynamic> items;
  final ChatApi api;
  final Map<String, Uint8List> imageCache;
  final void Function(String posterId, String title, String mime)
      onPreviewPoster;
  final void Function(String text) onQuickReply;
  final Future<void> Function(Map<String, dynamic> item) onMarkWatched;
  final void Function(List<String> titles) onAllWatched;

  @override
  State<MediaCollectionCard> createState() => _MediaCollectionCardState();
}

class _MediaCollectionCardState extends State<MediaCollectionCard> {
  final Set<int> _watched = {};
  final Set<int> _saving = {};
  bool _allTriggered = false;

  Future<void> _handleWatched(int index, Map<String, dynamic> item) async {
    if (_watched.contains(index) || _saving.contains(index)) return;
    setState(() => _saving.add(index));
    try {
      await widget.onMarkWatched(item);
      if (!mounted) return;
      setState(() {
        _saving.remove(index);
        _watched.add(index);
      });
      if (!_allTriggered && _watched.length >= widget.items.length) {
        _allTriggered = true;
        final titles = [
          for (final raw in widget.items)
            if (raw is Map && raw['title'] is String) raw['title'] as String
        ];
        widget.onAllWatched(titles);
      }
    } catch (_) {
      if (mounted) setState(() => _saving.remove(index));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final header = widget.items.length == 1 ? uiText("Рекомендация") : uiText("Подборка для тебя");
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant.withOpacity(0.6)),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.local_movies_outlined, size: 18, color: scheme.primary),
            const SizedBox(width: 6),
            Text(
              header,
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ]),
          const SizedBox(height: 10),
          for (var i = 0; i < widget.items.length; i++) ...[
            if (i > 0) Divider(height: 20, color: scheme.outlineVariant),
            Builder(builder: (_) {
              final map = Map<String, dynamic>.from(widget.items[i] as Map);
              return _MediaItemTile(
                item: map,
                api: widget.api,
                imageCache: widget.imageCache,
                watched: _watched.contains(i),
                savingWatched: _saving.contains(i),
                onPreviewPoster: widget.onPreviewPoster,
                onQuickReply: widget.onQuickReply,
                onMarkWatched: () => _handleWatched(i, map),
              );
            }),
          ],
        ],
      ),
    );
  }
}

class _MediaItemTile extends StatefulWidget {
  const _MediaItemTile({
    required this.item,
    required this.api,
    required this.imageCache,
    required this.watched,
    required this.savingWatched,
    required this.onPreviewPoster,
    required this.onQuickReply,
    required this.onMarkWatched,
  });

  final Map<String, dynamic> item;
  final ChatApi api;
  final Map<String, Uint8List> imageCache;
  final bool watched;
  final bool savingWatched;
  final void Function(String posterId, String title, String mime)
      onPreviewPoster;
  final void Function(String text) onQuickReply;
  final VoidCallback onMarkWatched;

  @override
  State<_MediaItemTile> createState() => _MediaItemTileState();
}

class _MediaItemTileState extends State<_MediaItemTile> {
  bool _expanded = false;
  Future<Uint8List>? _posterFuture;

  @override
  void initState() {
    super.initState();
    final id = widget.item['poster_id'];
    if (id is String && id.isNotEmpty) {
      final cached = widget.imageCache[id];
      if (cached != null) {
        _posterFuture = Future.value(cached);
      } else {
        final uri = widget.api.uri('attachments/$id/content');
        _posterFuture = widget.api.client.readBytes(uri).then((bytes) {
          if (widget.imageCache.length > 64) {
            widget.imageCache.remove(widget.imageCache.keys.first);
          }
          widget.imageCache[id] = bytes;
          return bytes;
        });
      }
    }
  }

  Future<void> _openTmdb(int tmdbId, String mediaType) async {
    final kind = mediaType == 'tv' ? 'tv' : 'movie';
    final url = 'https://www.themoviedb.org/$kind/$tmdbId';
    await WindowsSession.openExternalUrl(url);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = (widget.item['title'] as String?)?.trim() ?? '';
    final orig = (widget.item['original_title'] as String?)?.trim() ?? '';
    final year = (widget.item['year'] as String?)?.trim() ?? '';
    final rating = widget.item['rating'];
    final mediaType = (widget.item['media_type'] as String?) ?? 'movie';
    final why = (widget.item['why'] as String?)?.trim() ?? '';
    final overview = (widget.item['overview'] as String?)?.trim() ?? '';
    final posterId = widget.item['poster_id'] as String?;
    final posterMime = (widget.item['poster_mime'] as String?) ?? 'image/jpeg';
    final tmdbId = widget.item['tmdb_id'];

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        if (orig.isNotEmpty && orig.toLowerCase() != title.toLowerCase())
          Text(
            orig,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 4, children: [
          if (year.isNotEmpty) _MetaChip(label: year),
          _MetaChip(label: mediaType == 'tv' ? uiText("Сериал") : uiText("Фильм")),
          if (rating is num && rating > 0)
            _MetaChip(
              label: '★ ${rating.toStringAsFixed(1)}',
              highlight: true,
            ),
        ]),
        if (why.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withOpacity(0.35),
              border: Border(left: BorderSide(color: scheme.primary, width: 3)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(why, style: theme.textTheme.bodySmall),
          ),
        ],
        if (overview.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            overview,
            maxLines: _expanded ? null : 2,
            overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          if (overview.length > 110)
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  _expanded ? uiText("Свернуть") : uiText("Подробнее"),
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: scheme.primary),
                ),
              ),
            ),
        ],
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 4, children: [
          if (tmdbId is int)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: () => _openTmdb(tmdbId, mediaType),
              icon: const Icon(Icons.open_in_new, size: 14),
              label: const Text('TMDB'),
            ),
          TextButton.icon(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: (widget.watched || widget.savingWatched)
                ? null
                : widget.onMarkWatched,
            icon: Icon(
              widget.watched ? Icons.check_circle_outline : Icons.visibility_outlined,
              size: 16,
            ),
            label: Text(widget.watched
                ? uiText("Просмотрено")
                : widget.savingWatched
                    ? uiText("Сохраняю…")
                    : uiText("Уже смотрел")),
          ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () =>
                widget.onQuickReply(
                    uiText('Подбери что-нибудь похожее на «{0}»', [title])),
            child: Text(uiText("Похожее")),
          ),
        ]),
      ],
    );

    if (_posterFuture == null) return details;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FutureBuilder<Uint8List>(
          future: _posterFuture,
          builder: (_, snap) {
            if (snap.hasData) {
              return InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () =>
                    widget.onPreviewPoster(posterId!, title, posterMime),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(
                    snap.data!,
                    width: 96,
                    height: 144,
                    fit: BoxFit.cover,
                  ),
                ),
              );
            }
            return Container(
              width: 96,
              height: 144,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: snap.hasError
                  ? const Icon(Icons.movie_outlined, size: 28)
                  : const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
            );
          },
        ),
        const SizedBox(width: 12),
        Expanded(child: details),
      ],
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.label, this.highlight = false});
  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: highlight
            ? Colors.amber.withOpacity(0.2)
            : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: highlight ? FontWeight.w600 : FontWeight.w500,
            ),
      ),
    );
  }
}
