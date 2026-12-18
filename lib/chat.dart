import 'ui_strings.dart';
import 'dart:async';
import 'dart:math';
import 'package:clock/clock.dart';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'chat_store.dart';
import 'chat_source.dart';
import 'omi_avatar.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'appearance.dart';
import 'attachment_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'chat_message_text.dart';
import 'interactive_card.dart';
import 'permission_ui.dart';
import 'chat_markers.dart';
import 'app_prefs.dart';
import 'chat_api.dart';
import 'voice_call.dart';
import 'setup_wizard.dart';
import 'first_contact_help.dart';
import 'media_cards.dart';
import 'music_player.dart';
import 'atmosphere.dart';
import 'music_library.dart';
import 'notes.dart';
import 'newspaper_card.dart';
import 'updater.dart';
import 'weather_card.dart';
import 'windows_session.dart';
import 'package:url_launcher/url_launcher.dart';

const _setupCommand = (name: 'intro', description: 'открыть знакомство и настроить характер');
const _defaultSlashCommands = <({String name, String description})>[
  (name: 'help', description: 'все команды'),
  _setupCommand,
  (name: 'status', description: 'состояние системы'),
  (name: 'newspaper', description: 'газетная полоса новостей (Apogeus Times)'),
  (name: 'weather', description: 'погода на 4 дня и окна для поездок'),
  (name: 'ride', description: 'пороги окон и транспорт'),
  (name: 'city', description: 'город для прогноза погоды'),
  (name: 'poster', description: 'обложка фильма или сериала'),
  (name: 'watched', description: 'список просмотренного кино'),
  (name: 'calendar', description: 'события и календари'),
  (name: 'budget', description: 'расходы и бюджет'),
  (name: 'initiative', description: 'счётчики и порог инициативы'),
  (name: 'proposals', description: 'бэклог доработок'),
  (name: 'propose', description: 'добавить идею в бэклог'),
  (name: 'improve', description: 'запустить разработку N'),
  (name: 'ship', description: 'выкатить готовую доработку'),
  (name: 'memory', description: 'что я помню о тебе'),
  (name: 'remember', description: 'запомнить факт'),
  (name: 'modules', description: 'модули и их статус'),
  (name: 'agents', description: 'агенты'),
  (name: 'skills', description: 'скиллы'),
  (name: 'style', description: 'ручки стиля и тихие часы'),
  (name: 'stop', description: 'пауза: слушаю только команды'),
  (name: 'start', description: 'снять с паузы'),
  (name: 'restart', description: 'перезапустить сервис'),
];

const _reactionPalette = ['👍', '👎', '❤️', '🔥', '😂', '🤔', '👏', '🎉'];
const _emojiFontFallback = [
  'Segoe UI Emoji',
  'Apple Color Emoji',
  'Noto Color Emoji',
];

enum InlineButtonTone { primary, subtle, danger }

({InlineButtonTone tone, IconData? icon}) classifyInlineButton(
    String label, String data) {
  final parts = data.split(':');
  final head = parts.isNotEmpty ? parts[0] : '';
  final sub = parts.length > 1 ? parts[1] : '';
  final low = label.trim().toLowerCase();

  if (head == 'pdf' && sub == 'yes') {
    return (tone: InlineButtonTone.primary, icon: Icons.picture_as_pdf_outlined);
  }
  if (sub == 'ship' || sub == 'shipok') {
    return (tone: InlineButtonTone.primary, icon: Icons.rocket_launch_outlined);
  }
  if (sub == 'diff') {
    return (tone: InlineButtonTone.subtle, icon: Icons.difference_outlined);
  }
  if (sub == 'improve') {
    return (tone: InlineButtonTone.primary, icon: Icons.auto_fix_high_outlined);
  }
  if (sub == 'drop') {
    return (tone: InlineButtonTone.danger, icon: Icons.delete_outline_rounded);
  }
  if (sub == 'no' || sub == 'cancel' || (head == 'ct' && sub == 'ign')) {
    return (tone: InlineButtonTone.subtle, icon: Icons.close_rounded);
  }
  if (sub == 'yes' || (head == 'ct' && sub == 'add')) {
    return (tone: InlineButtonTone.primary, icon: Icons.check_rounded);
  }
  if (head == 'cmd') {
    return (tone: InlineButtonTone.subtle, icon: Icons.bolt_rounded);
  }
  if (low.startsWith('собрать') ||
      low.startsWith('выкатить') ||
      low.startsWith('запустить') ||
      low.startsWith('подтвердить') ||
      low.startsWith('добавить') ||
      low.startsWith('создать') ||
      low == 'да') {
    return (tone: InlineButtonTone.primary, icon: Icons.check_rounded);
  }
  if (low.startsWith('удалить') || low.startsWith('отклонить')) {
    return (tone: InlineButtonTone.danger, icon: Icons.delete_outline_rounded);
  }
  if (low.startsWith('отмена') || low.startsWith('пропустить') || low == 'нет') {
    return (tone: InlineButtonTone.subtle, icon: Icons.close_rounded);
  }
  return (tone: InlineButtonTone.subtle, icon: null);
}

({String text, List<String> archivedFiles}) stripSentFileMarkers(
    String raw, List<dynamic> attachments) {
  final attached = {
    for (final a in attachments)
      if (a is Map && a['name'] is String) (a['name'] as String).toLowerCase()
  };
  final archived = <String>[];
  final cleaned = raw.replaceAllMapped(
      RegExp(r'(?:^|\n)\[отправлен файл ([^\]\n]+)\](?=\n|$)'), (m) {
    final name = m[1]!.trim();
    if (!attached.contains(name.toLowerCase())) {
      archived.add(name);
    }
    return '';
  }).trim();
  return (text: cleaned, archivedFiles: archived);
}

final _themeNote = RegExp(r'^(Применена|Сохранена) тема «(.+)»\.$');

String _localizedNote(String note) {
  const memoryPrefix = 'запомнил: ';
  if (note.startsWith(memoryPrefix)) {
    return uiText('запомнил: {0}', [note.substring(memoryPrefix.length)]);
  }
  final theme = _themeNote.firstMatch(note);
  if (theme != null) {
    return uiText(
        theme[1] == 'Применена' ? 'Применена тема «{0}».' : 'Сохранена тема «{0}».',
        [theme[2]]);
  }
  return note;
}

bool _isSystemNoteLine(String line) {
  if (line.length < 4 || !line.startsWith('(') || !line.endsWith(')')) {
    return false;
  }
  // Ensure the opening '(' matches the final ')' rather than closing mid-line.
  var depth = 0;
  for (var i = 0; i < line.length; i++) {
    final ch = line.codeUnitAt(i);
    if (ch == 40) {
      depth++;
    } else if (ch == 41) {
      depth--;
      if (depth == 0 && i < line.length - 1) return false;
      if (depth < 0) return false;
    }
  }
  if (depth != 0) return false;
  final inner = line.substring(1, line.length - 1).trim();
  if (inner.isEmpty) return false;
  final startsLower = RegExp(r'^[a-zа-яё]').hasMatch(inner);
  return startsLower || inner.contains(':') || inner.contains('№') || _themeNote.hasMatch(inner);
}

({String text, List<String> notes}) extractSystemNotes(String raw, {Object? systemNotes}) {
  if (systemNotes is List && systemNotes.every((n) => n is String)) {
    final notes = systemNotes.cast<String>();
    if (notes.isEmpty) return (text: raw, notes: const []);
    // The full text also carries these notes for plain-text clients.
    final block = notes.map((n) => '($n)').join('\n');
    final start = raw.lastIndexOf(block);
    final body = start < 0 ? raw : raw.replaceRange(start, start + block.length, '').trimRight();
    return (text: body, notes: notes.map(_localizedNote).toList());
  }
  final lines = raw.split(RegExp(r'\r?\n'));
  var end = lines.length;
  while (end > 0 && lines[end - 1].trim().isEmpty) {
    end--;
  }
  var start = end;
  while (start > 0 && _isSystemNoteLine(lines[start - 1].trim())) {
    start--;
  }
  if (start == end) return (text: raw, notes: const []);
  final bodyLines = lines.sublist(0, start);
  final bodyText = bodyLines.join('\n').trimRight();
  // Avoid stripping if we are inside an unclosed fenced code block.
  if (RegExp(r'^```', multiLine: true).allMatches(bodyText).length.isOdd) {
    return (text: raw, notes: const []);
  }
  final notes = <String>[
    for (var i = start; i < end; i++)
      _localizedNote(lines[i].trim().substring(1, lines[i].trim().length - 1).trim()),
  ];
  return (text: bodyText, notes: notes);
}

bool _isImageName(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.webp') ||
      lower.endsWith('.gif');
}

class _AttachmentImage extends StatefulWidget {
  const _AttachmentImage({
    super.key,
    required this.api,
    required this.attachment,
    required this.cache,
    required this.onTap,
  });
  final ChatApi api;
  final Json attachment;
  final Map<String, Uint8List> cache;
  final VoidCallback onTap;

  @override
  State<_AttachmentImage> createState() => _AttachmentImageState();
}

class _AttachmentImageState extends State<_AttachmentImage> {
  Future<Uint8List>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final id = widget.attachment['id'] as String;
    final cached = widget.cache[id];
    if (cached != null) {
      _future = Future.value(cached);
      return;
    }
    _future = widget.api.attachmentBytes(widget.attachment).then((bytes) {
      if (widget.cache.length > 64) {
        widget.cache.remove(widget.cache.keys.first);
      }
      widget.cache[id] = bytes;
      return bytes;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasData) {
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: widget.onTap,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: 420, maxHeight: 360),
                  child: Image.memory(
                    snap.data!,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
            ),
          );
        }
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton.icon(
              onPressed: () => setState(_load),
              icon: const Icon(Icons.broken_image_outlined, size: 18),
              label: Text(uiText("{0} — повторить", [widget.attachment['name']])),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Container(
            width: 200,
            height: 120,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      },
    );
  }
}

bool resolveRichOnLeft(SplitSide side, int richIndex) => switch (side) {
      SplitSide.left => true,
      SplitSide.right => false,
      SplitSide.alternate => richIndex.isOdd,
    };

DateTime? messageLocalTime(Json m) {
  final raw = m['created_at'];
  if (raw is! String || raw.isEmpty) return null;
  return DateTime.tryParse(raw)?.toLocal();
}

DateTime? messageDay(Json m) {
  final dt = messageLocalTime(m);
  return dt == null ? null : DateTime(dt.year, dt.month, dt.day);
}

String formatChatDay(DateTime day, DateTime now) {
  final months = [
    uiText("января"),
    uiText("февраля"),
    uiText("марта"),
    uiText("апреля"),
    uiText("мая"),
    uiText("июня"),
    uiText("июля"),
    uiText("августа"),
    uiText("сентября"),
    uiText("октября"),
    uiText("ноября"),
    uiText("декабря"),
  ];
  final today = DateTime(now.year, now.month, now.day);
  if (day == today) return uiText('Сегодня');
  if (day == today.subtract(const Duration(days: 1))) return uiText('Вчера');
  final label = '${day.day} ${months[day.month - 1]}';
  return day.year == today.year ? label : '$label ${day.year}';
}

String? formatMessageTime(Json m) {
  final dt = messageLocalTime(m);
  if (dt == null) return null;
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

class ChatScreen extends StatefulWidget {
  const ChatScreen(
      {super.key, required this.draft, this.api, this.storageDirectory, this.active = true});
  final bool active;
  final ChatApi? api;
  final Directory? storageDirectory;
  final TextEditingController draft;
  @override
  State<ChatScreen> createState() => _ChatState();
}

class _ChatState extends State<ChatScreen> {
  bool voiceOpen = false;
  int voiceInput = -1;

  @override
  void didUpdateWidget(ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) voiceOpen = false;
  }
  late final api = widget.api ?? ChatApi();
  late final musicLibrary = MusicLibrary(api, _controlMusic,
      enqueueTracks: (tracks) => music.enqueueFolder('local:music-library', const [], tracks));
  late final music = MusicSession(api)..onGuideConnected = _resumeGuide;
  final _musicScroll = ScrollController();
  String? _setupConversation;
  int _setupRequest = 0;
  int _setupAfterSeq = 0;
  final _musicCardKey = GlobalKey(), _musicViewport = GlobalKey();
  final _musicParents = <String>{};
  final _liveSpotifyReplies = <String>{};
  String? _shownMusic;
  bool _miniPlayer = false;
  Future<bool> _controlMusic(Map command) async {
    final id = command['card'];
    if (id is! String || !mounted || accessDenied) return false;
    final row = messages[id];
    if (row is! Map || row['role'] != 'assistant') return false;
    if (command['action'] == 'start') {
      for (final c in row['cards'] as List? ?? const []) {
        if (c is! Map || c['type'] != 'music_player') continue;
        final tracks = musicTracks(c['tracks']);
        final index = command['index'];
        if (index is! int || index < 0 || index >= tracks.length) return false;
        music.start(id, tracks, index);
        final generation = music.generation;
        await music.pending;
        if (!mounted || generation != music.generation || !music.playing) {
          return false;
        }
        final position = command['position'];
        if (position is int && position > 0) {
          music.seek(position.clamp(0, music.length.inMilliseconds).toDouble());
        }
        return true;
      }
    }
    if (music.card != id || music.voice == null) return false;
    switch (command['action']) {
      case 'pause':
        if (music.playing) music.pause();
      case 'resume':
        if (!music.playing) music.pause();
      case 'previous':
        music.step(-1);
      case 'next':
        music.step(1);
      case 'stop':
        music.stop();
      default:
        return false;
    }
    return true;
  }

  final _pinContexts = <String, BuildContext>{};
  Set<String> _hiddenPins = {};
  String? _selectedPin;
  VoidCallback? _updateDialog;
  Json get _pins => accessDenied ? const {} : state['pins'] as Json? ?? const {};

  void _musicLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final view = _musicViewport.currentContext?.findRenderObject() as RenderBox?;
      if (view == null || !view.hasSize) return;
      final y = view.localToGlobal(Offset.zero).dy;
      bool outside(BuildContext? ctx) {
        if (ctx == null || !ctx.mounted) return true;
        final box = ctx.findRenderObject() as RenderBox?;
        if (box == null || !box.attached || !box.hasSize) return true;
        final top = box.localToGlobal(Offset.zero).dy;
        return top + box.size.height <= y || top >= y + view.size.height;
      }

      final mini = music.card != null && outside(_musicCardKey.currentContext);
      _pinContexts.removeWhere((k, ctx) => !ctx.mounted || !_pins.containsKey(k));
      final hidden = _pins.keys.where((k) => outside(_pinContexts[k])).toSet();
      if (_miniPlayer != mini || !setEquals(_hiddenPins, hidden)) {
        setState(() {
          _miniPlayer = mini;
          _hiddenPins = hidden;
        });
      }
    });
  }

  bool get _cardOnline =>
      online && !accessDenied && api.sessionCurrent && state['session']?['role'] == 'owner';

  void _togglePin(String key, String mid, Map raw) {
    store!.edit((s) {
      final pins = s['pins'] ??= <String, dynamic>{};
      if (pins.remove(key) == null) {
        pins[key] = <String, dynamic>{'message': mid, 'card': raw};
      }
    });
    setState(() => _selectedPin = key);
  }

  Widget _cardControls(String mid, Map raw, InteractiveCardView view, String key,
      {bool compact = false}) {
    final pinned = _pins.containsKey(key);
    final busy = _pendingCards.contains((store?.active, mid, view.id));
    final stamp = raw['updated_at'];
    var label = uiText('Обновить данные');
    if (stamp is int && stamp > 0 && stamp < 8640000000000) {
      final date = DateTime.fromMillisecondsSinceEpoch(stamp * 1000);
      final locale = MaterialLocalizations.of(context);
      label +=
          '\n${uiText("Обновлено")} ${locale.formatShortDate(date)} ${TimeOfDay.fromDateTime(date).format(context)}';
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (raw['refreshable'] == true)
        IconButton(
            tooltip: label,
            icon: busy
                ? const SizedBox.square(
                    dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
            onPressed:
                !_cardOnline || busy ? null : () => _chooseCardItem(mid, view, '', refresh: true)),
      IconButton(
          tooltip: uiText(pinned ? 'Снять закрепление' : 'Закрепить карточку'),
          icon: Icon(
              compact
                  ? Icons.close
                  : pinned
                      ? Icons.push_pin
                      : Icons.push_pin_outlined,
              color: pinned && !compact ? Theme.of(context).colorScheme.primary : null),
          onPressed: () => _togglePin(key, mid, raw)),
    ]);
  }

  Widget _cardPanel(String mid, Map raw, InteractiveCardView view, {bool dialog = false}) {
    final key = jsonEncode([store?.active, mid, view.id]);
    // Keep the same element when pinning so a partially typed answer survives.
    return Builder(builder: (ctx) {
      if (!dialog && _pins.containsKey(key)) _pinContexts[key] = ctx;
      return InteractiveChatCard(
          view: view,
          connected: _cardOnline,
          trailing: dialog || accessDenied ? null : _cardControls(mid, raw, view, key),
          pending: _pendingCards.contains((store?.active, mid, view.id)),
          onChoose: (itemId) => _chooseCardItem(mid, view, itemId),
          onSubmit: (value) => _chooseCardItem(mid, view, value, input: true));
    });
  }

  Future<void> _openPin(String key) async {
    final account = store?.active;
    await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
              _updateDialog = () {
                if (ctx.mounted) update(() {});
              };
              final pin = mounted && store?.active == account ? _pins[key] : null;
              final view = pin == null ? null : InteractiveCardView.parse(pin['card']);
              return Dialog(
                  child: SizedBox(
                      width: 560,
                      child: SingleChildScrollView(
                          padding: const EdgeInsets.all(16),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Align(
                                alignment: Alignment.centerRight,
                                child: CloseButton(onPressed: () => Navigator.pop(ctx))),
                            if (view != null)
                              _cardPanel(pin['message'], pin['card'], view, dialog: true),
                          ]))));
            }));
    _updateDialog = null;
  }

  Widget _pinBar() {
    final keys = _pins.keys.where(_hiddenPins.contains).toList();
    if (keys.isEmpty) return const SizedBox.shrink();
    final key = keys.contains(_selectedPin) ? _selectedPin! : keys.last;
    final pin = _pins[key];
    final raw = pin['card'];
    final view = InteractiveCardView.parse(raw);
    if (view == null) return const SizedBox.shrink();
    final choices = {for (final k in keys) k: CardStrip.fromCard(_pins[k]['card'])};
    final strip = choices[key]!;
    final scheme = Theme.of(context).colorScheme;
    return Material(
        color: scheme.surfaceContainerHigh,
        child: SizedBox(
            key: const ValueKey('pinned-card-strip'),
            height: MusicPanel.compactHeight,
            child: Row(children: [
              if (keys.length > 1)
                PopupMenuButton<String>(
                    tooltip: uiText('Закреплённые карточки'),
                    icon: Badge.count(count: keys.length, child: Icon(strip.icon, color: scheme.primary)),
                    initialValue: key,
                    onSelected: (k) => setState(() => _selectedPin = k),
                    itemBuilder: (_) => [
                          for (final k in keys)
                            PopupMenuItem(
                                value: k,
                                child: Row(children: [
                                  Icon(choices[k]!.icon, size: 20, color: scheme.primary),
                                  const SizedBox(width: 10),
                                  Flexible(child: Text(choices[k]!.caption,
                                      maxLines: 2, overflow: TextOverflow.ellipsis)),
                                ]))
                        ])
              else
                Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Icon(strip.icon, color: scheme.primary)),
              Expanded(
                  child: TextButton(
                      onPressed: () => _openPin(key),
                      child: Tooltip(
                        message: strip.caption,
                        child: Text.rich(TextSpan(children: [
                          TextSpan(text: strip.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                          if (strip.detail.isNotEmpty)
                            TextSpan(text: ' · ${strip.detail}', style: TextStyle(color: scheme.onSurface)),
                        ]), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ))),
              _cardControls(pin['message'], raw, view, key, compact: true),
            ])));
  }

  void _musicChanged() {
    if (_shownMusic == music.card || !mounted) return;
    setState(() => _shownMusic = music.card);
    _musicLayout();
  }

  void _playReply(dynamic row) {
    if (row is! Map ||
        row['role'] != 'assistant' ||
        !_musicParents.contains(row['reply_to'])) return;
    for (final card in row['cards'] as List? ?? const []) {
      if (card is Map &&
          card['type'] == 'music_player' &&
          card['tracks'] is List) {
        final tracks = musicTracks(card['tracks']);
        if (card['guide'] is List) {
          if (_liveSpotifyReplies.remove(row['id']) && _musicParents.remove(row['reply_to'])) {
            _runGuide(row['id'], card);
          }
          return;
        }
        if (tracks.isEmpty && card['spotify_query'] is String &&
            card['spotify_client_id'] is String && _liveSpotifyReplies.remove(row['id']) &&
            _musicParents.remove(row['reply_to'])) {
          unawaited(music.playSpotifyQuery(row['id'], card['spotify_client_id'], card['spotify_query']));
          return;
        }
        if (tracks.isNotEmpty && _musicParents.remove(row['reply_to'])) {
          music.start(row['id'], tracks, 0);
        }
        return;
      }
    }
  }

  ChatStore? store;
  int _guideRun = 0;
  void _resumeGuide(String id) {
    if (!mounted) return;
    for (final card in (messages[id]?['cards'] as List? ?? []).whereType<Map>()) {
      if (card['guide'] is List) {
        _runGuide(id, card);
        return;
      }
    }
  }

  void _runGuide(String id, Map card) {
    final owner = store?.active;
    final steps = card['guide'];
    if (owner == null || steps is! List) return;
    final run = ++_guideRun;
    void record(int index, GuideOutcome outcome) {
      if (!mounted || run != _guideRun || store?.active != owner ||
          index < 0 || index >= steps.length || steps[index] is! Map) return;
      if (store!.recordGuideOutcome(id, index, steps[index], outcome)) {
        setState(() {});
      }
    }

    unawaited(music.startGuide(id, musicTracks(card['tracks']), steps,
        card['spotify_client_id'] ?? '', (index, _) => record(index, GuideOutcome.heard),
        onSkipped: (index) => record(index, GuideOutcome.skipped)));
  }
  Json get state => store?.current ?? {};
  Json get messages => state['messages'] ?? {};
  Json get actions => state['actions'] ?? {};
  Json get queue => state['queue'] ?? {};
  String? get before => state['before'];
  String get name => state['name'] ?? 'Apogeus';
  final attachments = <Json>[];
  final _imageCache = <String, Uint8List>{};
  final _expandedNotes = <String>{};
  final _busyButtons = <String>{};
  final _pendingCards = <(String?, String, String)>{};
  late final FocusNode _draftFocus = FocusNode(onKeyEvent: _handleDraftKey);
  WebSocket? socket;
  Timer? reconnect, retry;
  int failures = 0, sendFailures = 0;
  bool draining = false, accessDenied = false;
  String status = 'Подключение…';
  String? reply;
  static const _audioChannel = MethodChannel('apogeus/audio');
  bool online = false,
      connecting = false,
      busy = false,
      loading = false,
      recording = false,
      transcribing = false,
      _slashDismissed = false;
  int _slashIndex = 0;
  TextEditingValue? _historyDraft;
  List<String> _history = const [];
  int _historyIndex = -1;
  String? _recalledText;
  int get limit => state['session']?['max_upload_bytes'] ?? 0;
  List<dynamic> get types => state['session']?['accepted_mime_types'] ?? [];
  bool get voiceEnabled => state['session']?['voice_enabled'] == true;
  List<({String name, String description})> get _slashCommands {
    final raw = state['session']?['commands'];
    if (raw is List && raw.isNotEmpty) {
      final parsed = <({String name, String description})>[];
      for (final item in raw) {
        if (item is Map && item['name'] is String) {
          parsed.add((
            name: (item['name'] as String).trim(),
            description: (item['description'] as String? ?? '').trim(),
          ));
        }
      }
      if (parsed.isNotEmpty) {
        if (!parsed.any((command) => command.name == 'intro')) parsed.add(_setupCommand);
        return parsed;
      }
    }
    return _defaultSlashCommands;
  }

  List<({String name, String description})> _matchingSlashCommands() {
    if (_slashDismissed || _historyDraft != null) return const [];
    final text = widget.draft.text;
    if (!text.startsWith('/') || text.contains(RegExp(r'\s'))) {
      return const [];
    }
    final q = text.substring(1).toLowerCase();
    final cmds = _slashCommands;
    if (q.isEmpty) return cmds.take(8).toList();
    final prefix = cmds.where((c) => c.name.toLowerCase().startsWith(q));
    final contains = cmds.where((c) =>
        !c.name.toLowerCase().startsWith(q) &&
        (c.name.toLowerCase().contains(q) ||
            c.description.toLowerCase().contains(q) ||
            uiText(c.description).toLowerCase().contains(q)));
    return [...prefix, ...contains].take(8).toList();
  }

  void _applySlashCommand(String name) {
    final next = '/$name ';
    widget.draft.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _draftFocus.requestFocus();
    setState(() {
      _slashIndex = 0;
      _slashDismissed = false;
    });
  }

  void _onDraftChanged() {
    if (!mounted) return;
    if (_historyDraft != null && widget.draft.text != _recalledText) {
      _historyDraft = null;
      _historyIndex = -1;
    }
    if (_slashDismissed && !widget.draft.text.startsWith('/')) {
      _slashDismissed = false;
    }
    if (widget.draft.text.startsWith('/') || _slashIndex != 0) {
      setState(() => _slashIndex = 0);
    }
  }

  bool _browseCommands({required bool older}) {
    final controller = widget.draft;
    if (_historyDraft == null) {
      final draft = controller.value;
      if (!older ||
          draft.text.contains('\n') ||
          !draft.selection.isCollapsed ||
          (draft.composing.isValid && !draft.composing.isCollapsed)) {
        return false;
      }
      final recent = messages.values
          .where((m) => m['role'] == 'owner')
          .toList()
        ..sort((a, b) => (b['seq'] as int).compareTo(a['seq'] as int));
      _history = {
        for (final op in queue.values.toList().reversed)
          if (slashCommand(op['body']?['text']) case final command?
              when op['path'] == 'messages')
            command,
        for (final m in recent)
          if (slashCommand(m['text']) case final command?) command,
        ...((state['command_history'] as List?) ?? const []).whereType<String>(),
      }.take(50).toList();
      if (_history.isEmpty) return false;
      _historyDraft = draft;
    }
    if (!older && _historyIndex == 0) {
      final draft = _historyDraft!;
      _historyDraft = null;
      _historyIndex = -1;
      controller.value = draft;
    } else {
      _historyIndex =
          (_historyIndex + (older ? 1 : -1)).clamp(0, _history.length - 1);
      final text = _history[_historyIndex];
      _recalledText = text;
      controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    return true;
  }
  Duration backoff(int attempt) => Duration(seconds: 1 << min(attempt, 5));
  @override
  void initState() {
    super.initState();
    music.addListener(_musicChanged);
    _musicScroll.addListener(_musicLayout);
    AppPrefs.current.load(widget.storageDirectory);
    AppPrefs.current.addListener(_onPrefs);
    AppUpdater.current.addListener(_onPrefs);
    widget.draft.addListener(_onDraftChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && Platform.isWindows) {
        _draftFocus.requestFocus();
      }
    });
    if (kDebugMode || WindowsSession.current.ready) {
      connect();
    } else {
      status = 'Нет подключения';
    }
  }

  void _startFromSetup(String requestKey, String text) {
    store!.enqueue(requestKey, 'messages', {
      'text': text, 'attachment_ids': <String>[], 'reply_to': null,
    }, 'POST', []);
    setState(() {});
    drain();
  }

  void _onPrefs() {
    if (mounted) setState(() {});
  }

  KeyEventResult _handleDraftKey(FocusNode node, KeyEvent event) {
    final matches = _matchingSlashCommands();
    if (matches.isNotEmpty &&
        (event is KeyDownEvent || event is KeyRepeatEvent)) {
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        setState(() => _slashIndex = (_slashIndex + 1) % matches.length);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        setState(() =>
            _slashIndex = (_slashIndex - 1 + matches.length) % matches.length);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        setState(() => _slashDismissed = true);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.tab) {
        final pick = matches[_slashIndex.clamp(0, matches.length - 1)];
        _applySlashCommand(pick.name);
        return KeyEventResult.handled;
      }
    }
    final kb = HardwareKeyboard.instance;
    if (!busy &&
        (event is KeyDownEvent || event is KeyRepeatEvent) &&
        !kb.isControlPressed &&
        !kb.isShiftPressed &&
        !kb.isAltPressed &&
        !kb.isMetaPressed &&
        (event.logicalKey == LogicalKeyboardKey.arrowUp ||
            event.logicalKey == LogicalKeyboardKey.arrowDown) &&
        _browseCommands(older: event.logicalKey == LogicalKeyboardKey.arrowUp)) {
      return KeyEventResult.handled;
    }
    return handleChatSendKey(event, widget.draft, () {
      if (matches.isNotEmpty &&
          widget.draft.text.trim() != '/${matches[_slashIndex.clamp(0, matches.length - 1)].name}') {
        final pick = matches[_slashIndex.clamp(0, matches.length - 1)];
        _applySlashCommand(pick.name);
        return;
      }
      if (store?.active != null && !busy) {
        send();
      }
    });
  }

  @override
  void dispose() {
    if (recording) {
      unawaited(_audioChannel.invokeMethod('cancel').catchError((_) {}));
    }
    AppPrefs.current.removeListener(_onPrefs);
    AppUpdater.current.removeListener(_onPrefs);
    widget.draft.removeListener(_onDraftChanged);
    music.removeListener(_musicChanged);
    music.dispose();
    musicLibrary.dispose();
    _musicScroll.dispose();
    _draftFocus.dispose();
    reconnect?.cancel();
    retry?.cancel();
    socket?.close();
    store?.close();
    api.client.close();
    super.dispose();
  }

  void notice(Object error) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> connect() async {
    if (connecting) return;
    setState(() {
      connecting = true;
      status = 'Подключение…';
    });
    reconnect?.cancel();
    try {
      if (store == null) {
        final dir =
            widget.storageDirectory ?? await getApplicationSupportDirectory();
        if (!mounted) return;
        store = ChatStore(dir, api.base);
        setState(() {});
      }
      final session = await api.get('session');
      if (!mounted) return;
      final old = store!.active;
      store!.select(session);
      musicLibrary.attach(store);
      if (old != null && old != store!.active) {
        Atmosphere.of(context)?.stopSnow();
        _guideRun++;
        _liveSpotifyReplies.clear();
        music.resetAccount();
        _musicParents.clear();
        retry?.cancel();
        reply = null;
        attachments.clear();
        widget.draft.clear();
      }
      if (state['cursor'] == null) {
        final snap = await api.get('snapshot');
        if (!mounted) return;
        store!.snapshot(snap);
      }
      final ws = await api.events(state['cursor']);
      if (!mounted) {
        await ws.close();
        return;
      }
      socket = ws;
      ws.pingInterval = const Duration(seconds: 20);
      setState(() {
        online = true;
        status = 'Подключено';
      });
      unawaited(AppUpdater.current.check(api.base));
      drain();
      var needsSnapshot = false;
      await for (final raw in ws) {
        if (!mounted) break;
        if (needsSnapshot || accessDenied) continue;
        final event = jsonDecode(raw);
        if (event['type'] == 'resync_required') {
          store!.edit((s) => s['cursor'] = null);
          needsSnapshot = true;
          online = false;
          unawaited(ws.close());
          continue;
        }
        final row = event['data'];
        if (event['live'] == true && row is Map &&
            (event['type'] == 'message.created' || event['type'] == 'message.updated') &&
            messages[row['id']]?['status'] != 'complete') {
          if (row['status'] == 'complete' && row['id'] is String &&
              (row['cards'] as List? ?? []).whereType<Map>().any((card) => card['spotify_query'] is String || card['guide'] is List)) {
            _liveSpotifyReplies.add(row['id']);
            if (_liveSpotifyReplies.length > 100) _liveSpotifyReplies.remove(_liveSpotifyReplies.first);
          }
          Atmosphere.of(context)?.receive(row, trackRemaining: () async {
            // Let this event's music card start before reading its decoded length.
            await Future<void>.value();
            final generation = music.generation;
            await music.pending;
            if (!mounted || music.generation != generation || !music.playing) return null;
            return music.length - music.position;
          });
        }
        store!.event(event);
        if(event["type"]=="message.created" || event["type"]=="message.updated") _playReply(event["data"]);
        failures = 0;
        setState(() {});
      }
    } catch (e) {
      if (mounted && e is ApiFailure && (e.status == 401 || e.status == 403)) {
        denyAccess();
      }
      if (e is FileSystemException) notice(e);
    } finally {
      online = false;
      await socket?.close();
      socket = null;
      if (mounted) {
        setState(() {
          connecting = false;
          status = accessDenied ? 'Доступ закрыт' : 'Нет связи';
        });
        if (!accessDenied) reconnect = Timer(backoff(failures++), connect);
      }
    }
  }

  void denyAccess() {
    voiceOpen = false;
    Atmosphere.of(context)?.stopSnow();
    _guideRun++;
    _liveSpotifyReplies.clear();
    music.resetAccount();
    _musicParents.clear();
    musicLibrary.attach(null);
    accessDenied = true;
    store?.change((r) => r['active'] = null);
    reply = null;
    attachments.clear();
    widget.draft.clear();
    socket?.close();
  }

  Future<void> drain() async {
    if (draining || !online || accessDenied || retry?.isActive == true) return;
    draining = true;
    try {
      while (mounted && online && !accessDenied) {
        final ready = queue.entries.where((e) => e.value['error'] == null);
        if (ready.isEmpty) break;
        final item = ready.first, op = item.value;
        final owner = store!.active;
        final until = DateTime.tryParse(op['retryAt'] ?? '');
        if (until != null && until.isAfter(clock.now())) {
          retry = Timer(until.difference(clock.now()), drain);
          break;
        }
        if (op['firstAttempt'] == null) {
          store!.edit((s) => s['queue'][item.key]['firstAttempt'] =
              clock.now().toUtc().toIso8601String());
        } else if (op['path'] != 'messages' &&
            clock.now().difference(DateTime.parse(op['firstAttempt'])) >=
                const Duration(days: 1)) {
          store!.edit((s) {
            s['queue'][item.key]['error'] = uiText("Срок повтора истёк");
            s['cursor'] = null;
          });
          await socket?.close();
          break;
        }
        try {
          final result = await api.write(op['path'], op['body'],
              method: op['method'], id: item.key);
          if (!mounted || owner != store!.active) break;
          store!.edit((s) {
            if (op['path'] == 'messages') {
              ChatStore.accept(s, result, replace: false);
              _musicParents.add(result["id"]);
              if (_musicParents.length > 100) _musicParents.remove(_musicParents.first);
              for (final row in messages.values.where((r) => r['reply_to'] == result['id'])) {
                _playReply(row);
              }
            }
            if (op['path'].startsWith('actions/') &&
                s['actions'][result['id']]?['state'] == 'pending') {
              s['actions'][result['id']] = result;
            }
            s['queue'].remove(item.key);
          });
          sendFailures = 0;
        } catch (e) {
          if (!mounted || owner != store!.active) break;
          if (e is ApiFailure && (e.status == 401 || e.status == 403)) {
            denyAccess();
            break;
          }
          if (e is ApiFailure && !e.transient) {
            if (queue.containsKey(item.key)) {
              store!.edit((s) => s['queue'][item.key]['error'] = e.code);
            }
            if (op['path'] != 'messages') {
              store!.edit((s) => s['cursor'] = null);
              await socket?.close();
              break;
            }
            continue;
          }
          final wait = backoff(sendFailures++),
              server = e is ApiFailure ? e.retryAfter : null;
          final delay = server != null && server > wait ? server : wait;
          if (!queue.containsKey(item.key)) continue;
          store!.edit((s) => s['queue'][item.key]['retryAt'] =
              clock.now().toUtc().add(delay).toIso8601String());
          retry = Timer(delay, drain);
          break;
        }
      }
    } catch (e) {
      notice(e);
    } finally {
      draining = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> earlier() async {
    setState(() => loading = true);
    try {
      final owner = store!.active, connection = socket;
      final page =
          await api.get('messages?before=${Uri.encodeQueryComponent(before!)}');
      if (mounted && owner == store!.active && connection == socket) {
        store!.edit((s) {
          for (final m in page['messages']) {
            ChatStore.accept(s, m, replace: false);
          }
          s['before'] = page['next_before'];
        });
      }
    } catch (e) {
      notice(e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> attach() async {
    final owner = store?.active;
    setState(() => busy = true);
    try {
      final selected = await FilePicker.platform.pickFiles();
      if (selected == null) return;
      final f = selected.files.single;
      const mime = {
        'txt': 'text/plain',
        'png': 'image/png',
        'jpg': 'image/jpeg',
        'jpeg': 'image/jpeg',
        'pdf': 'application/pdf'
      };
      final type = mime[f.extension?.toLowerCase()];
      if (!types.contains(type) || f.size > limit) {
        throw Exception(uiText("Недопустимый формат или размер файла"));
      }
      final a =
          await api.upload(f.name, await File(f.path!).readAsBytes(), type!);
      if (mounted && owner == store?.active) setState(() => attachments.add(a));
    } catch (e) {
      notice(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> toggleDictation() async {
    if (!Platform.isWindows) return;
    if (!recording) {
      try {
        await _audioChannel.invokeMethod('start');
        if (mounted) setState(() => recording = true);
      } catch (e) {
        notice(uiText("Не удалось включить микрофон: {0}", [uiError(e)]));
      }
      return;
    }
    final tmp = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}apogeus_mic_${DateTime.now().millisecondsSinceEpoch}.wav');
    setState(() {
      recording = false;
      transcribing = true;
    });
    try {
      await _audioChannel.invokeMethod('stop', {'path': tmp.path});
      if (!await tmp.exists()) {
        throw StateError(uiText("Запись не сохранена"));
      }
      final bytes = await tmp.readAsBytes();
      if (bytes.length <= 44) {
        throw StateError(uiText("Запись пустая"));
      }
      final heard = await api.transcribeVoice(bytes);
      if (mounted && heard.isNotEmpty) {
        final cur = widget.draft.text;
        final sep = cur.isNotEmpty && !cur.endsWith(' ') && !cur.endsWith('\n')
            ? ' '
            : '';
        final next = '$cur$sep$heard';
        widget.draft.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        );
        _draftFocus.requestFocus();
      } else if (mounted) {
        notice(uiText("Речь не распознана"));
      }
    } catch (e) {
      notice(uiText("Ошибка распознавания: {0}", [e]));
    } finally {
      if (await tmp.exists()) {
        await tmp.delete().catchError((_) => tmp);
      }
      if (mounted) setState(() => transcribing = false);
    }
  }

  Future<void> send() async {
    if (widget.draft.text.trim().toLowerCase() == '/intro') {
      if (accessDenied || state['session']?['role'] != 'owner' || state['cursor'] == null) {
        notice(uiText("Для знакомства откройте основной чат владельца."));
        return;
      }
      if (attachments.isNotEmpty) {
        notice(uiText("Перед открытием знакомства отправьте или уберите вложения."));
        return;
      }
      setState(() {
        widget.draft.clear();
        reply = null;
        _setupRequest++;
        _setupAfterSeq = messages.values.fold<int>(0, (seq, row) => max(seq, row['seq'] as int));
      });
      if (_musicScroll.hasClients) _musicScroll.jumpTo(0);
      return;
    }
    final body = {
      'text': widget.draft.text,
      'attachment_ids': attachments.map((a) => a['id']).toList(),
      'reply_to': reply
    };
    if (widget.draft.text.trim().isEmpty && attachments.isEmpty) return;
    try {
      store!.enqueue(api.key(), 'messages', body, 'POST', attachments);
      setState(() {
        widget.draft.clear();
        reply = null;
        attachments.clear();
      });
      drain();
    } catch (e) {
      notice(e);
    }
  }

  bool queued(String path) =>
      queue.values.any((op) => op['path'] == path && op['error'] == null);
  void mutate(String path, Json body, {String method = 'POST'}) {
    if (queued(path)) return;
    try {
      store!.enqueue(api.key(), path, body, method, []);
      setState(() {});
      drain();
    } catch (e) {
      notice(e);
    }
  }

  Future<void> preview(Json item) async {
    try {
      if (attachmentView(item) == AttachmentView.download) {
        final bytes = await api.attachmentBytes(item);
        if (mounted) await saveAttachment(item, bytes);
      } else {
        await showAttachmentPreview(context, item, () {
          final cached = _imageCache[item['id']];
          return cached != null ? Future.value(cached) : api.attachmentBytes(item);
        });
      }
    } catch (e) {
      if (mounted) notice(e);
    }
  }

  Widget dateDivider(DateTime day) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            formatChatDay(day, clock.now()),
            style: Theme.of(context)
                .textTheme
                .labelMedium
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }

  void _quickReply(String text) {
    widget.draft.text = text;
    if (store?.active != null && !busy) {
      send();
    }
  }

  bool _hasRichContent(Json m) {
    final cards = (m['cards'] as List?) ?? const [];
    final atts = (m['attachments'] as List?) ?? const [];
    return cards.isNotEmpty || atts.isNotEmpty;
  }

  bool get _isMobilePlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> _chooseCardItem(String messageId, InteractiveCardView card, String itemId, {bool input = false, bool refresh = false}) async {
    final account = store?.active;
    final busyKey = (account, messageId, card.id);
    if (!_cardOnline || account == null || !_pendingCards.add(busyKey)) return;
    setState(() {});
    final path = 'messages/${Uri.encodeComponent(messageId)}';
    final id = sha256.convert(utf8.encode(jsonEncode(
        ['card-action', account, messageId, card.id, card.revision, if (refresh) api.key(), if (input) 'input', itemId]))).toString();
    bool current() => mounted && store?.active == account && !accessDenied && api.sessionCurrent;
    void accept(Json reply, {bool acknowledged = false}) {
      if (!current()) return;
      final row = reply['message'];
      if (row is! Map || row['id'] != messageId || row['role'] != 'assistant' || row['cards'] is! List) {
        throw const FormatException('invalid_card_response');
      }
      final next = (row['cards'] as List).whereType<Map>()
          .where((c) => c['id'] == card.id && c['type'] == 'interactive').firstOrNull;
      final revision = next?['revision'];
      if (revision is! int || (acknowledged && revision <= card.revision)) {
        throw const FormatException('invalid_card_revision');
      }
      final cached = ((messages[messageId]?['cards'] as List?) ?? const []).whereType<Map>()
          .where((c) => c['id'] == card.id && c['type'] == 'interactive').firstOrNull;
      if (cached?['revision'] is int && cached!['revision'] >= revision) return;
      store!.edit((s) => ChatStore.accept(s, Json.from(row)));
    }
    try {
      final reply = await api.write('$path/card-action', {
        'card_id': card.id, 'revision': card.revision, if (refresh) 'refresh': true else if (input) 'value': itemId else 'item_id': itemId,
      }, id: id);
      if (refresh && reply['confirmation'] is String && current()) {
        notice(uiText('Подтвердите обновление в чате.'));
        if (_musicScroll.hasClients) _musicScroll.jumpTo(0);
        return;
      }
      accept(reply, acknowledged: true);
    } catch (e) {
      if (!current()) return;
      if (e is ApiFailure && (e.status == 401 || e.status == 403)) {
        denyAccess();
        return;
      }
      // Another device may already have advanced the card, or the acknowledgement was lost.
      try {
        accept(await api.get(path));
      } catch (readError) {
        if (current() && readError is ApiFailure && (readError.status == 401 || readError.status == 403)) {
          denyAccess();
          return;
        }
      }
      if (current()) {
        final latest = ((messages[messageId]?['cards'] as List?) ?? const []).whereType<Map>()
            .where((c) => c['type'] == 'interactive' && c['id'] == card.id).firstOrNull;
        if (e is ApiFailure && e.code == 'card_input_invalid') {
          notice(uiText('Проверьте ответ в поле карточки.'));
        } else if (refresh) {
          notice(uiText('Не удалось обновить карточку. Повторите действие.'));
        } else if (e is ApiFailure && (e.code == 'card_stale' || e.code == 'card_move_invalid')) {
          notice(uiText('Ход устарел. Проверьте текущее состояние карточки.'));
        } else if (e is ApiFailure && e.code == 'card_busy') {
          notice(uiText('Действие с карточкой уже выполняется.'));
        } else if (latest?['revision'] == card.revision) {
          notice(uiText('Не удалось обновить карточку. Повторите действие.'));
        }
      }
    } finally {
      _pendingCards.remove(busyKey);
      if (mounted) setState(() {});
    }
  }

  Future<void> _pressMessageButton(String msgId, String data) async {
    final busyKey = '$msgId:$data';
    if (!online || _busyButtons.any((k) => k.startsWith('$msgId:'))) return;
    setState(() => _busyButtons.add(busyKey));
    try {
      final url = Uri.tryParse(data);
      if (url != null && (url.scheme == 'https' || url.scheme == 'http') && url.host.isNotEmpty) {
        if (!await launchUrl(url, mode: LaunchMode.externalApplication) && mounted) {
          notice(uiText("Не удалось открыть ссылку"));
        }
        return;
      }
      final res = await api.write(
        'messages/$msgId/button',
        {'data': data},
        id: api.key(),
      );
      if (!mounted) return;
      final updated = res['message'];
      if (updated is Map) {
        setState(() {
          messages[msgId] = Json.from(updated);
        });
      }
      final toast = (res['toast'] as String?)?.trim() ?? '';
      if (toast.isNotEmpty) {
        notice(toast);
      }
    } catch (e) {
      if (mounted) {
        notice(uiText("Не удалось выполнить действие: {0}", [e]));
      }
    } finally {
      if (mounted) {
        setState(() => _busyButtons.remove(busyKey));
      }
    }
  }

  Widget? _messageButtons(Json m) {
    final msgId = '${m['id'] ?? ''}';
    final rawRows = m['buttons'];
    final rows = <List<({String label, String data})>>[];
    if (rawRows is List) {
      for (final row in rawRows) {
        if (row is! List) continue;
        final items = <({String label, String data})>[];
        for (final item in row) {
          if (item is Map && item['label'] is String && (item['data'] ?? item['url']) is String) {
            final label = (item['label'] as String).trim();
            final data = ((item['data'] ?? item['url']) as String).trim();
            if (label.isNotEmpty && data.isNotEmpty) {
              items.add((label: label, data: data));
            }
          }
        }
        if (items.isNotEmpty) rows.add(items);
      }
    }
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (rows.isEmpty) {
      final clicked = (m['clicked_button'] as String?)?.trim() ?? '';
      if (clicked.isEmpty) return null;
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline,
                size: 14, color: scheme.onSurfaceVariant),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                uiText("Выполнено: {0}", [clicked]),
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final anyBusyOnMsg = _busyButtons.any((k) => k.startsWith('$msgId:'));
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(
            height: 1,
            thickness: 1,
            color: scheme.outlineVariant.withOpacity(0.35),
          ),
          const SizedBox(height: 10),
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final btn in rows[r])
                  Builder(builder: (_) {
                    final style = classifyInlineButton(btn.label, btn.data);
                    final isThisBusy =
                        _busyButtons.contains('$msgId:${btn.data}');
                    final enabled = online && !anyBusyOnMsg;
                    final (Color bg, Color fg, Color border) =
                        switch (style.tone) {
                      InlineButtonTone.primary => (
                          scheme.primaryContainer
                              .withOpacity(dark ? 0.65 : 0.85),
                          scheme.onPrimaryContainer,
                          scheme.primary.withOpacity(0.3),
                        ),
                      InlineButtonTone.danger => (
                          scheme.errorContainer.withOpacity(dark ? 0.45 : 0.65),
                          scheme.onErrorContainer,
                          scheme.error.withOpacity(0.3),
                        ),
                      InlineButtonTone.subtle => (
                          scheme.surfaceContainerHighest
                              .withOpacity(dark ? 0.55 : 0.72),
                          scheme.onSurface,
                          scheme.outlineVariant.withOpacity(0.65),
                        ),
                    };
                    return Opacity(
                      opacity: enabled || isThisBusy ? 1.0 : 0.55,
                      child: Material(
                        color: bg,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: border),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: enabled
                              ? () => _pressMessageButton(msgId, btn.data)
                              : null,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 36),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 7),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (isThisBusy) ...[
                                    SizedBox(
                                      width: 13,
                                      height: 13,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: fg,
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                  ] else if (style.icon != null) ...[
                                    Icon(style.icon, size: 15, color: fg),
                                    const SizedBox(width: 6),
                                  ],
                                  Flexible(
                                    child: Text(
                                      btn.label,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: fg,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _toggleReaction(Json m, String emoji) {
    final id = m['id'] as String;
    final current = m['reaction'] as String?;
    final disabled = !online || queued('messages/$id/reaction');
    if (disabled) return;
    final next = emoji == current ? null : emoji;
    mutate('messages/$id/reaction', {'emoji': next}, method: 'PUT');
  }

  Widget? _reactionPill(Json m) {
    final current = m['reaction'] as String?;
    if (current == null || current.isEmpty) return null;
    final id = m['id'] as String;
    final disabled = !online || queued('messages/$id/reaction');
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: ActionChip(
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        backgroundColor: scheme.secondaryContainer,
        side: BorderSide.none,
        label: Text(
          current,
          style: const TextStyle(
            fontSize: 15,
            fontFamilyFallback: _emojiFontFallback,
          ),
        ),
        tooltip: uiText("Убрать реакцию"),
        onPressed: disabled
            ? null
            : () => mutate('messages/$id/reaction', {'emoji': null},
                method: 'PUT'),
      ),
    );
  }

  Future<void> _showMessageActionsSheet(Json m, String copyText) async {
    final id = m['id'] as String;
    final current = m['reaction'] as String?;
    final canReact = online && !queued('messages/$id/reaction');
    final scheme = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final emoji in _reactionPalette)
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: canReact
                              ? () {
                                  Navigator.pop(c);
                                  _toggleReaction(m, emoji);
                                }
                              : null,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 6),
                            decoration: emoji == current
                                ? BoxDecoration(
                                    color: scheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(999),
                                  )
                                : null,
                            child: Text(
                              emoji,
                              style: const TextStyle(
                                fontSize: 22,
                                fontFamilyFallback: _emojiFontFallback,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.reply),
                title: Text(uiText("Ответить")),
                enabled: !busy,
                onTap: () {
                  Navigator.pop(c);
                  setState(() => reply = id);
                  _draftFocus.requestFocus();
                },
              ),
              if (copyText.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.copy_outlined),
                  title: Text(uiText("Копировать текст")),
                  onTap: () {
                    Navigator.pop(c);
                    Clipboard.setData(ClipboardData(text: copyText));
                    notice(uiText("Скопировано"));
                  },
                ),
              if (current != null && current.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.remove_circle_outline),
                  title: Text(uiText("Убрать реакцию")),
                  enabled: canReact,
                  onTap: () {
                    Navigator.pop(c);
                    _toggleReaction(m, current);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showMessageActionsMenu(
      Json m, String copyText, Offset globalPos) async {
    final id = m['id'] as String;
    final current = m['reaction'] as String?;
    final canReact = online && !queued('messages/$id/reaction');
    final scheme = Theme.of(context).colorScheme;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPos.dx, globalPos.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem<String>(
          enabled: false,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Wrap(
            spacing: 2,
            children: [
              for (final emoji in _reactionPalette)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: canReact
                      ? () => Navigator.pop(context, 'react:$emoji')
                      : null,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: emoji == current
                        ? BoxDecoration(
                            color: scheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          )
                        : null,
                    child: Text(
                      emoji,
                      style: const TextStyle(
                        fontSize: 20,
                        fontFamilyFallback: _emojiFontFallback,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const PopupMenuDivider(height: 6),
        PopupMenuItem<String>(
          value: 'reply',
          enabled: !busy,
          child:  Row(
            children: [
              const Icon(Icons.reply, size: 18),
              const SizedBox(width: 10),
              Text(uiText("Ответить")),
            ],
          ),
        ),
        if (copyText.isNotEmpty)
           PopupMenuItem<String>(
            value: 'copy',
            child: Row(
              children: [
                const Icon(Icons.copy_outlined, size: 18),
                const SizedBox(width: 10),
                Text(uiText("Копировать текст")),
              ],
            ),
          ),
      ],
    );
    if (selected == null || !mounted) return;
    if (selected == 'reply') {
      setState(() => reply = id);
      _draftFocus.requestFocus();
    } else if (selected == 'copy') {
      Clipboard.setData(ClipboardData(text: copyText));
      notice(uiText("Скопировано"));
    } else if (selected.startsWith('react:')) {
      _toggleReaction(m, selected.substring(6));
    }
  }

  Widget _systemNotesTab(String msgId, List<String> notes) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final expanded = _expandedNotes.contains(msgId);
    final borderSide =
        BorderSide(color: scheme.outlineVariant.withOpacity(0.7));
    final bg = dark
        ? scheme.surfaceContainerHighest.withOpacity(0.45)
        : scheme.surfaceContainerHigh.withOpacity(0.7);
    final extraCount = notes.length - 1;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: ClipRRect(
        borderRadius:
            const BorderRadius.vertical(bottom: Radius.circular(10)),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: bg,
            borderRadius:
                const BorderRadius.vertical(bottom: Radius.circular(10)),
            border: Border(
              left: BorderSide(color: scheme.primary, width: 3),
              right: borderSide,
              bottom: borderSide,
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => setState(() {
                if (expanded) {
                  _expandedNotes.remove(msgId);
                } else {
                  _expandedNotes.add(msgId);
                }
              }),
              child: AnimatedSize(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: expanded
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < notes.length; i++)
                          Padding(
                            padding: EdgeInsets.only(
                                bottom: i == notes.length - 1 ? 0 : 4),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (i == 0 && !hasLeadingChatMarker(notes[i]))
                                  Padding(
                                    padding: const EdgeInsets.only(
                                        top: 2, right: 6),
                                    child: Icon(
                                      Icons.auto_awesome_outlined,
                                      size: 13,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  )
                                else if (!hasLeadingChatMarker(notes[i]))
                                  const SizedBox(width: 19),
                                Expanded(
                                  child: SystemNoteText(
                                    notes[i],
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                if (i == 0) ...[
                                  const SizedBox(width: 6),
                                  Icon(
                                    Icons.expand_less,
                                    size: 16,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    )
                  : Row(
                      children: [
                        if (!hasLeadingChatMarker(notes.last)) ...[
                          Icon(
                            Icons.auto_awesome_outlined,
                            size: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: SystemNoteText(
                            notes.last,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (extraCount > 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '+$extraCount',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 4),
                        Icon(
                          Icons.expand_more,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }

  Iterable<Widget> _guideTranscript(String id, List steps) sync* {
    for (final (index, step) in steps.indexed) {
      if (step is! Map) continue;
      final progress = store?.guideProgress(id, index, step);
      if (progress == null) continue;
      if (progress.skipped) {
        yield Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: ListenableBuilder(
            listenable: uiLanguage,
            builder: (context, _) => Text(
                uiText("Пропущен трек «{0}»", [step['query']]),
                style: Theme.of(context).textTheme.bodySmall),
          ),
        );
      }
      final comment = step['comment'];
      if (progress.heard && comment is String && comment.isNotEmpty) {
        yield Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(comment));
      }
    }
  }

  String _replyPreview(String id) {
    final parent = messages[id];
    if (parent is! Map) return uiText("Предыдущее сообщение");
    final source = messageSource(parent, name);
    final byline = [source.author, if (source.status != null) source.status].join(' · ');
    final body = parent['role'] == 'assistant'
        ? extractSystemNotes(source.text, systemNotes: parent['system_notes']).text
        : source.text;
    return body.isEmpty ? byline : '$byline — $body';
  }

  Widget message(Json m, {int richIndex = 0}) {
    final owner = m['role'] == 'owner';
    final source = messageSource(m, name);
    final rawAttachments = (m['attachments'] as List?) ?? const [];
    final rawCards = (m['cards'] as List?) ?? const [];
    final hasMediaCard =
        rawCards.any((c) => c is Map && c['type'] == 'media_collection');
    final hasWeatherCard =
        rawCards.any((c) => c is Map && c['type'] == 'weather_forecast');
    final hasNewspaperCard =
        rawCards.any((c) => c is Map && c['type'] == 'newspaper');
    final visibleAttachments = rawAttachments.where((a) {
      if (a is! Map) return false;
      final n = (a['name'] as String? ?? '').toLowerCase();
      if (hasMediaCard && n == 'poster_card.png') return false;
      if (hasWeatherCard && (n == 'weather.png' || n == 'weather.svg')) return false;
      if (hasNewspaperCard && (n == 'newspaper.png' || n == 'newspaper.svg')) return false;
      return true;
    }).toList();
    final cardPayloads = rawCards.whereType<Map>().where((card) =>
        m['role'] == 'assistant' && card['type'] == 'interactive').toList();
    final interactive = <InteractiveCardView>[
      for (final raw in cardPayloads)
        if (InteractiveCardView.parse(raw) case final view?)
          if (cardPayloads.where((c) => c['id'] == view.id).length == 1) view,
    ];
    var prose = source.text;
    for (final view in interactive.reversed) {
      prose = view.removeFallback(prose);
    }
    final stripped = stripSentFileMarkers(prose, rawAttachments);
    final extracted = m['role'] == 'assistant'
        ? extractSystemNotes(stripped.text, systemNotes: m['system_notes'])
        : (text: stripped.text, notes: const <String>[]);
    final unsupported = cardPayloads.length > interactive.length;
    var displayText = unsupported ? prose : extracted.text;
    final approvals = messageApprovals(m, actions);
    if (approvals.length == 1 && isPermissionFallback(displayText, approvals.single)) {
      displayText = '';
    }
    if (displayText.isEmpty && cardPayloads.isNotEmpty && interactive.isEmpty) {
      displayText = cardPayloads.map((c) => c['fallback'] is String ? c['fallback'] :
          [c['title'], c['text']].whereType<String>().join('\n')).join('\n');
    }
    final text = cardPayloads.isEmpty ? extracted.text : source.text;
    final systemNotes = extracted.notes;
    final archivedFiles = stripped.archivedFiles;
    final time = formatMessageTime(m);
    // Assistant rows also carry reply_to for streaming and delivery tracking.
    final parent = owner ? m['reply_to'] : null;
    final quote = parent is String && messages.containsKey(parent)
        ? _replyPreview(parent)
        : m['reply_preview'] as String? ?? (parent is String ? uiText("Предыдущее сообщение") : null);
    final scheme = Theme.of(context).colorScheme;

    final player = rawCards.whereType<Map>().where((card) => card['type'] == 'music_player').firstOrNull;
    final records = rawCards.whereType<Map>().where((card) =>
        !owner && firstContactTypes.contains(card['type']) && card['title'] is String);
    final richWidgets = <Widget>[
      for (final view in interactive)
        Padding(
          key: ValueKey((store?.active, m['id'], view.id)),
          padding: const EdgeInsets.only(top: 6),
          child: _cardPanel(m['id'], cardPayloads.firstWhere((c) => c['id'] == view.id), view),
        ),
      for (final record in records) FirstContactRecord(card: record, api: api),
      for (final card in rawCards.whereType<Map>())
        if (!owner && card['type'] == 'greeting_postcard' && card['text'] is String)
          GreetingPostcard(key: ValueKey('postcard-${m["id"]}'), text: card['text'], theme: PostcardTheme.fromWire(card['theme'])),
      if (!owner && player != null)
        MusicPanel(
          key: music.card == m['id'] ? _musicCardKey : ValueKey(m['id']),
          session: music,
          id: m['id'],
          spotifyGuide: player['guide'] is List && (player['tracks'] as List?)?.isEmpty == true,
          spotifyClientId: player['spotify_client_id'] is String ? player['spotify_client_id'] : '',
          tracks: musicTracks(player['tracks']),
        ),
      if (!owner && player?['guide'] is List)
        ListenableBuilder(
          listenable: uiLanguage,
          builder: (_, __) => ExpansionTile(
            title: Text(uiText("Композиции")),
            children: [
              TextButton.icon(icon: const Icon(Icons.replay), label: Text(uiText("Начать экскурсию сначала")),
                onPressed: () => _runGuide(m['id'], player!)),
              for (final (i, step) in (player!['guide'] as List).whereType<Map>().indexed)
                if (step['query'] is String)
                  ListTile(leading: Text('${i + 1}'), title: Text(step['query'])),
            ],
          ),
        ),
      for (final c in rawCards)
        if (c is Map && c['type'] == 'note')
          NoteChatCard(data: Map<String, dynamic>.from(c), api: api),
      for (final c in rawCards)
        if (c is Map && c['type'] == 'newspaper')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: NewspaperCard(data: Map<String, dynamic>.from(c)),
          )
        else if (c is Map && c['type'] == 'weather_forecast')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: WeatherForecastCard(data: Map<String, dynamic>.from(c)),
          )
        else if (c is Map &&
            c['type'] == 'media_collection' &&
            c['items'] is List &&
            (c['items'] as List).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: MediaCollectionCard(
              items: c['items'] as List,
              api: api,
              imageCache: _imageCache,
              onPreviewPoster: (id, title, mime) => preview({
                'id': id,
                'name': title,
                'mime_type': mime,
              }),
              onQuickReply: _quickReply,
              onMarkWatched: (item) async {
                try {
                  await api.markWatched(item);
                } catch (e) {
                  notice(uiText("Не удалось отметить просмотренным: {0}", [e]));
                  rethrow;
                }
              },
              onAllWatched: (titles) => _quickReply(
                uiText('Всё из этой подборки уже видел — предложи другие варианты'),
              ),
            ),
          ),
      for (final a in visibleAttachments)
        if (attachmentView(a) == AttachmentView.image)
          _AttachmentImage(
            key: ValueKey(a['id']),
            api: api,
            attachment: a,
            cache: _imageCache,
            onTap: () => preview(a),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton.icon(
              onPressed: () => preview(a),
              icon: const Icon(Icons.insert_drive_file_outlined, size: 18),
              label: Text(a['name']),
            ),
          ),
    ];

    final textWidgets = <Widget>[
      if (quote != null && quote.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(top: 4, bottom: 8),
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withOpacity(0.55),
            border: Border(left: BorderSide(color: scheme.primary, width: 3)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(children: [
            Icon(Icons.subdirectory_arrow_right,
                size: 14, color: scheme.onSurfaceVariant),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                quote,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ]),
        ),
      if (displayText.isNotEmpty && !records.any((r) =>
          displayText == r['text'] || displayText == r['title'] || displayText == "${r['title']}\n${r['text']}"))
        if (unsupported) SelectableText(displayText)
        else ChatMessageText(displayText, useChatMarkers: m['role'] == 'assistant' || m['role'] == 'system'),
      for (final view in interactive)
        if (view.story.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(view.story),
          ),
      if (!owner && player?['guide'] is List)
        ..._guideTranscript(m['id'], player!['guide']),
    ];

    final useSplit = !owner &&
        AppPrefs.current.splitLayout &&
        MediaQuery.sizeOf(context).width >= 960 &&
        richWidgets.isNotEmpty &&
        textWidgets.isNotEmpty;
    final richOnLeft =
        resolveRichOnLeft(AppPrefs.current.splitSide, richIndex);

    final msgId = '${m['id'] ?? ''}';
    final reactionChip = _reactionPill(m);
    final inlineButtons = owner ? null : _messageButtons(m);
    final ownerStatus = owner ? switch (m['status']) {
      'accepted' => uiText("Принято"),
      'failed' => uiText("Ошибка"),
      'complete' => uiText("Готово"),
      _ => null,
    } : null;
    final card = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _isMobilePlatform
          ? () => _showMessageActionsSheet(m, text)
          : null,
      onSecondaryTapUp: (details) =>
          _showMessageActionsMenu(m, text, details.globalPosition),
      child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(child: ChatAuthor(source, metadata: m['source'])),
                      if (ownerStatus != null) ...[
                        Text(
                          ownerStatus,
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                        if (time != null)
                          Text(
                            ' · ',
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                      ],
                      if (time != null)
                        Text(time,
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontFamily: plexMono)),
                    ]),
                    if (!owner && m['status'] == 'streaming')
                      Text(uiText("Ответ формируется…")),
                    if (!owner && m['status'] == 'failed')
                      Text(uiText("Ответ прерван")),
                    if (useSplit) ...[
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: richOnLeft
                            ? [
                                Expanded(
                                  flex: 9,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: richWidgets,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  flex: 11,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: textWidgets,
                                  ),
                                ),
                              ]
                            : [
                                Expanded(
                                  flex: 11,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: textWidgets,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  flex: 9,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: richWidgets,
                                  ),
                                ),
                              ],
                      ),
                    ] else ...[
                      if (textWidgets.isNotEmpty) const SizedBox(height: 4),
                      ...textWidgets,
                      ...richWidgets,
                    ],
                    for (final name in archivedFiles)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(
                            _isImageName(name)
                                ? Icons.image_outlined
                                : Icons.attach_file,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _isImageName(name)
                                  ? uiText("Изображение из архива: {0}", [name])
                                  : uiText("Файл из архива: {0}", [name]),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ]),
                      ),
                    for (final a in approvals)
                      PermissionPrompt(
                        key: ValueKey(a['id']),
                        action: a,
                        onDecision: online && !accessDenied && !queued('actions/${a['id']}/decision')
                            ? (choice) => mutate('actions/${a['id']}/decision', {'choice': choice})
                            : null,
                      ),
                    if (inlineButtons != null) inlineButtons,
                    if (m['assistant_reaction'] case final String emoji)
                      Tooltip(message: uiText("Реакция: {0}", [name]), child: Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(emoji, style: const TextStyle(fontFamilyFallback: _emojiFontFallback)))),
                    if (reactionChip != null) reactionChip,
                  ]))),
    );
    final showNotes =
        AppPrefs.current.showSystemNotes && systemNotes.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          card,
          if (showNotes) _systemNotesTab(msgId, systemNotes),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (music.card != null || _pins.isNotEmpty || _hiddenPins.isNotEmpty) _musicLayout();
    if (_updateDialog != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _updateDialog?.call());
    }
    final rows = messages.values.toList()
      ..sort((a, b) => (b['seq'] as int).compareTo(a['seq']));
    final richIndexes = <String, int>{};
    var richCounter = 0;
    for (final m in rows.reversed) {
      if (m['role'] != 'owner' && _hasRichContent(m)) {
        richIndexes[m['id'] as String] = richCounter++;
      }
    }
    final local = queue.entries
        .where((e) => e.value['path'] == 'messages' || e.value['error'] != null)
        .toList()
        .reversed
        .toList();
    final waiting = online && !accessDenied &&
        (local.any((e) => e.value['path'] == 'messages' && e.value['error'] == null && e.value['retryAt'] == null) ||
            awaitingChatReply(rows));
    final setupSession = state['session'];
    final showSetup = !accessDenied && state['cursor'] != null &&
        setupSession is Map && setupSession['role'] == 'owner';
    if (showSetup && _setupConversation != store?.active) {
      _setupConversation = store?.active;
      _setupRequest = 0;
      _setupAfterSeq = rows.isEmpty ? 0 : rows.first['seq'] as int;
    }
    if (showSetup) {
      for (final row in rows) {
        final seq = row['seq'] as int;
        if (seq <= _setupAfterSeq) break;
        final cards = row['cards'];
        if (cards is List && cards.whereType<Map>().any((card) => firstContactTypes.contains(card['type']))) {
          _setupAfterSeq = seq;
          break;
        }
      }
    }
    // Keep new messages below the introduction in this reversed timeline.
    final setupIndex = showSetup ? local.length + rows.takeWhile((row) =>
        (row['seq'] as int) > _setupAfterSeq).length : -1;
    final sidePad = MediaQuery.sizeOf(context).width >= 600 ? 24.0 : 12.0;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final sendStyle = theme.filledButtonTheme.style;
    return Column(children: [
      ListTile(
          contentPadding: EdgeInsets.symmetric(horizontal: sidePad),
          leading: Stack(clipBehavior: Clip.none, children: [
            ListenableBuilder(
              listenable: music,
              builder: (_, __) => OmiLiveAvatar(height: 36, active: widget.active,
                  typing: waiting, playing: music.playing),
            ),
            Positioned(right: 0, bottom: 0, child: DecoratedBox(
              decoration: BoxDecoration(color: cs.surface, shape: BoxShape.circle),
              child: Icon(online ? Icons.circle : Icons.circle_outlined,
                  size: 10, color: online ? cs.primary : cs.onSurfaceVariant),
            )),
          ]),
          title: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium),
          subtitle: Text(waiting ? uiText("Готовит ответ…") : uiText(status), style: theme.textTheme.bodySmall),
          trailing: !connecting && (kDebugMode || WindowsSession.current.ready)
              ? IconButton(
                  tooltip: uiText("Подключиться"),
                  onPressed: () {
                    accessDenied = false;
                    connect();
                  },
                  icon: const Icon(Icons.refresh))
              : null),
      if (AppUpdater.current.available case final upd?
          when !AppUpdater.current.dismissed)
        MaterialBanner(
          content: Text(AppUpdater.current.error != null
              ? AppUpdater.current.error!
              : upd.notes.isNotEmpty
                  ? uiText("Доступна версия {0}: {1}", [upd.label, upd.notes])
                  : uiText("Доступна версия {0}", [upd.label])),
          actions: [
            TextButton(
              onPressed: AppUpdater.current.downloading
                  ? null
                  : () => AppUpdater.current.launchUpdate(),
              child: Text(AppUpdater.current.downloading
                  ? (AppUpdater.current.downloadProgress != null
                      ? uiText("Скачивание {0}%…", [(AppUpdater.current.downloadProgress! * 100).round()])
                      : uiText("Скачивание…"))
                  : uiText("Обновить")),
            ),
            TextButton(
              onPressed: AppUpdater.current.downloading
                  ? null
                  : AppUpdater.current.dismiss,
              child: Text(uiText("Позже")),
            ),
          ],
        ),
      const SnowHeader(),
      if (_miniPlayer && music.card != null)
        MusicPanel(session: music, id: music.card!, tracks: music.queue, compact: true),
      _pinBar(),
      Expanded(
          key:_musicViewport,
          child: !showSetup && rows.isEmpty && local.isEmpty
              ? Center(
                  child: Text(online
                      ? uiText("Напишите первое сообщение")
                      : uiText("История пока недоступна")))
              : ListView.builder(
                  controller:_musicScroll,
                  reverse: true,
                  padding: EdgeInsets.symmetric(
                    horizontal: sidePad,
                    vertical: 8,
                  ),
                  findChildIndexCallback: (key) => showSetup &&
                      key == ValueKey('setup-${store?.active}-$_setupRequest') ? setupIndex : null,
                  itemCount:
                      local.length + rows.length + (showSetup ? 1 : 0) + (before == null ? 0 : 1),
                  itemBuilder: (_, i) {
                    if (i == setupIndex) {
                      return SetupWizard(
                        key: ValueKey('setup-${store?.active}-$_setupRequest'),
                        openRequested: _setupRequest > 0,
                        api: api,
                        session: {...Json.from(setupSession), 'assistant_name': name},
                        hasConversation: before != null || rows.any((m) => m['role'] == 'owner'),
                        directory: widget.storageDirectory,
                        onStart: _startFromSetup,
                        onCompose: _draftFocus.requestFocus,
                      );
                    }
                    if (showSetup && i > setupIndex) {
                      i--;
                    }
                    if (i < local.length) {
                      final item = local[i],
                          op = item.value,
                          error = op['error'];
                      final body = op['body'];
                      return ListTile(
                          title: Text(body['text'] ?? op['path']),
                          subtitle: Text([
                            if (body['reply_to'] case final String id) _replyPreview(id),
                            for (final a in op['attachments']) a['name'],
                            error == null ? uiText("В очереди") : uiText("Ошибка: {0}", [error])
                          ].join(' · ')),
                          trailing: error == null
                              ? null
                              : IconButton(
                                  tooltip: uiText("Убрать из очереди"),
                                  icon: const Icon(Icons.close),
                                  onPressed: () => setState(() => store!.edit(
                                      (s) => s['queue'].remove(item.key)))));
                    }
                    i -= local.length;
                    if (i == rows.length) {
                      return TextButton(
                          onPressed: online && !loading ? earlier : null,
                          child: Text(uiText("Предыдущие сообщения")));
                    }
                    final row = rows[i];
                    final day = messageDay(row);
                    final prevDay =
                        i + 1 < rows.length ? messageDay(rows[i + 1]) : null;
                    final showDate =
                        day != null && (i == rows.length - 1 || day != prevDay);
                    final card = message(row,
                        richIndex: richIndexes[row['id']] ?? 0);
                    return showDate
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [dateDivider(day), card],
                          )
                        : card;
                  })),
      if (reply != null)
        ListTile(
            contentPadding: EdgeInsets.symmetric(horizontal: sidePad),
            title:
                Text(uiText("Ответ: {0}", [_replyPreview(reply!)]), maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
                onPressed: busy ? null : () => setState(() => reply = null),
                icon: const Icon(Icons.close))),
      if (attachments.isNotEmpty)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: sidePad),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              for (final a in attachments)
                InputChip(
                    label: Text(a['name']),
                    onDeleted: busy
                        ? null
                        : () => setState(() => attachments.remove(a)))
            ]),
          ),
        ),
      if (_matchingSlashCommands() case final slashMatches
          when slashMatches.isNotEmpty)
        Container(
          margin: EdgeInsets.fromLTRB(sidePad, 4, sidePad, 4),
          constraints: const BoxConstraints(maxHeight: 240),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: ListView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemCount: slashMatches.length,
            itemBuilder: (context, idx) {
              final cmd = slashMatches[idx];
              final selected =
                  idx == _slashIndex.clamp(0, slashMatches.length - 1);
              final cs = Theme.of(context).colorScheme;
              return InkWell(
                onTap: () => _applySlashCommand(cmd.name),
                child: Container(
                  color: selected
                      ? cs.secondaryContainer.withOpacity(0.65)
                      : Colors.transparent,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  child: Row(
                    children: [
                      Text(
                        '/${cmd.name}',
                        style: TextStyle(
                          fontFamily: plexMono,
                          fontWeight: FontWeight.w600,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          uiText(cmd.description),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      if (voiceOpen)
        Padding(
          padding: EdgeInsets.fromLTRB(sidePad, 4, sidePad, 8),
          child: VoiceCall(api: api, name: name, input: voiceInput,
            hasReply: (id) => messages.values.any((m) => m['role'] == 'assistant' && m['reply_to'] == id),
            onInput: (id) => voiceInput = id,
            onEnd: () => setState(() => voiceOpen = false)),
        )
      else Padding(
        padding: EdgeInsets.fromLTRB(
          sidePad,
          4,
          sidePad,
          8,
        ),
        child: Material(
          color: cs.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: cs.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(children: [
              IconButton(
                  tooltip: uiText("Прикрепить файл"),
                  onPressed: online && !busy ? attach : null,
                  icon: const Icon(Icons.attach_file)),
              if (state['session']?['live_voice_enabled'] == true &&
                  (Platform.isWindows || Platform.isAndroid))
                IconButton(
                  tooltip: uiText("Голосовой разговор"),
                  onPressed: online && !busy && !recording && !transcribing
                      ? () {
                          if (music.playing) music.pause();
                          _draftFocus.unfocus();
                          setState(() => voiceOpen = true);
                        }
                      : null,
                  icon: const Icon(Icons.phone_in_talk_outlined),
                ),
              if (voiceEnabled && Platform.isWindows)
                transcribing
                    ? const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : IconButton(
                        tooltip: recording
                            ? uiText("Остановить и распознать")
                            : uiText("Надиктовать сообщение"),
                        onPressed: online && !busy && !voiceOpen ? toggleDictation : null,
                        icon: Icon(
                          recording ? Icons.stop_circle : Icons.mic_none,
                          color: recording
                              ? Theme.of(context).colorScheme.error
                              : null,
                        ),
                      ),
              Expanded(
                  child: ChatDraftField(controller: widget.draft, focusNode: _draftFocus, readOnly: busy)),
              const SizedBox(width: 4),
              IconButton.filled(
                  tooltip: uiText("Отправить"),
                  onPressed: store?.active != null && !busy ? send : null,
                  style: ButtonStyle(
                    shape: sendStyle?.shape,
                    backgroundColor: sendStyle?.backgroundColor,
                    foregroundColor: sendStyle?.foregroundColor,
                  ),
                  icon: const Icon(Icons.send))
            ]),
          ),
        ),
      )
    ]);
  }
}
