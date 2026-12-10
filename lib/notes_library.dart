import 'ui_strings.dart';
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'appearance.dart';
import 'attachment_preview.dart';
import 'chat_api.dart';
import 'notes.dart';

enum _LibraryTab {
  notes('Заметки', 'all'),
  artifacts('Артефакты', 'all'),
  image('Изображения', 'image'),
  file('Файлы', 'file'),
  link('Ссылки', 'link');

  const _LibraryTab(this._label, this.kind);
  final String _label;
  String get label => uiText(_label);
  final String kind;
}

enum _SortOrder { recent, oldest, title }

List<Json> _rows(Json response, String name) =>
    (response[name] as List).cast<Json>();

Set<Object> _ids(Json note, String field) =>
    ((note[field] as List?) ?? const []).whereType<Object>().toSet();

String _title(Json item) =>
    (item['title'] ?? item['name'] ?? item['filename'] ?? '').toString();

String _summary(Json item) =>
    (item['text'] ?? item['snippet'] ?? item['description'] ?? '').toString();

IconData _artifactIcon(Json item) => switch (item['kind']) {
      'image' => Icons.image_outlined,
      'link' => Icons.link,
      _ => Icons.insert_drive_file_outlined,
    };

String _artifactDescription(Json item) {
  if (item['kind'] == 'link') return item['url'] as String? ?? uiText("Ссылка");
  final kind = item['kind'] == 'image' ? uiText("Изображение") : uiText("Файл");
  final size = item['size'] ?? item['size_bytes'];
  return size is num ? uiText("{0} · {1} КБ", [kind, (size / 1024).ceil()]) : kind;
}

String _artifactQuery(String kind, String query, [Object? offset]) =>
    Uri(path: 'artifacts', queryParameters: {
      'kind': kind,
      if (query.isNotEmpty) 'q': query,
      if (offset != null) 'offset': '$offset',
    }).toString();

class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key, required this.active, this.api});
  final bool active;
  final ChatApi? api;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  late final _api = widget.api ?? ChatApi();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _searchKey = GlobalKey();
  Timer? _debounce;
  _LibraryTab _tab = _LibraryTab.notes;
  _SortOrder _sort = _SortOrder.recent;
  List<Json> _notes = [];
  List<Json> _artifacts = [];
  Object? _nextOffset;
  int _notesRequest = 0, _artifactRequest = 0, _detailRequest = 0;
  bool _loadingNotes = false, _loadingArtifacts = false;
  bool _notesError = false, _artifactError = false;
  bool _detailOpen = false, _detailLoading = false, _detailError = false;
  Json? _selected;
  bool _wide = false;
  Object? _selectedId;
  bool _selectedNote = true;
  bool get _showNotes => _tab == _LibraryTab.notes;
  bool get _loading => _showNotes ? _loadingNotes : _loadingArtifacts;
  bool get _listError => _showNotes ? _notesError : _artifactError;
  Future<List<Json?>>? _linkedArtifacts;
  Future<Map<Object, String>>? _projectNames;

  @override
  void initState() {
    super.initState();
    if (widget.active) _refresh();
  }

  @override
  void didUpdateWidget(NotesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _refresh();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    if (widget.api == null) _api.client.close();
    super.dispose();
  }

  void _refresh() {
    _debounce?.cancel();
    if (_showNotes) {
      _loadNotes();
    } else {
      _loadArtifacts();
    }
  }

  void _switchTab(_LibraryTab tab) {
    if (tab == _tab) return;
    _debounce?.cancel();
    _artifactRequest++;
    _notesRequest++;
    setState(() {
      _tab = tab;
      _clearDetail();
    });
    _refresh();
  }

  void _clearDetail() {
    _detailRequest++;
    _detailOpen = false;
    _detailLoading = false;
    _detailError = false;
    _selectedId = null;
    _selected = null;
    _linkedArtifacts = null;
  }

  void _selectVisibleItem() {
    final items = _items();
    if (items.any(
        (row) => row.data['id'] == _selectedId && row.note == _selectedNote)) {
      return;
    }
    if (_wide && items.isNotEmpty) {
      final first = items.first;
      _showItem(first.data['id'], note: first.note, open: false);
    } else if (_selectedId != null) {
      setState(_clearDetail);
    }
  }

  Future<void> _loadNotes() async {
    final request = ++_notesRequest;
    setState(() {
      _loadingNotes = true;
      _notesError = false;
    });
    try {
      final rows = _rows(await _api.get('notes'), 'notes');
      if (mounted && request == _notesRequest) {
        setState(() => _notes = rows);
        if (_showNotes) _selectVisibleItem();
      }
    } catch (_) {
      if (mounted && request == _notesRequest) {
        setState(() => _notesError = true);
      }
    } finally {
      if (mounted && request == _notesRequest) {
        setState(() => _loadingNotes = false);
      }
    }
  }

  Future<void> _loadArtifacts({bool more = false}) async {
    final request = ++_artifactRequest;
    final offset = more ? _nextOffset : null;
    setState(() {
      _loadingArtifacts = true;
      _artifactError = false;
      if (!more) {
        _artifacts = [];
        _nextOffset = null;
      }
    });
    try {
      final result = await _api
          .get(_artifactQuery(_tab.kind, _search.text.trim(), offset));
      final rows = _rows(result, 'artifacts');
      if (mounted && request == _artifactRequest) {
        setState(() {
          _artifacts = {
            for (final item in [..._artifacts, ...rows]) item['id']: item
          }.values.toList();
          _nextOffset = result['next_offset'];
        });
        _selectVisibleItem();
      }
    } catch (_) {
      if (mounted && request == _artifactRequest) {
        setState(() => _artifactError = true);
      }
    } finally {
      if (mounted && request == _artifactRequest) {
        setState(() => _loadingArtifacts = false);
      }
    }
  }

  void _searchChanged(String _) {
    _debounce?.cancel();
    if (_showNotes) {
      setState(() {});
      _selectVisibleItem();
      return;
    }
    _artifactRequest++;
    setState(() {
      _clearDetail();
      _artifacts = [];
      _nextOffset = null;
      _artifactError = false;
      _loadingArtifacts = true;
    });
    _debounce = Timer(const Duration(milliseconds: 220), _loadArtifacts);
  }

  Future<void> _showItem(Object id,
      {required bool note, bool open = true}) async {
    final request = ++_detailRequest;
    setState(() {
      _selected = null;
      _selectedNote = note;
      _selectedId = id;
      _detailOpen = open;
      _detailLoading = true;
      _detailError = false;
    });
    try {
      final item = await _api.get(note ? 'notes/$id' : 'artifacts/$id');
      if (!mounted || request != _detailRequest) return;
      setState(() {
        _selected = item;
        if (note && _ids(item, 'project_ids').isNotEmpty) {
          _projectNames = _api.get('workspace').then((workspace) => {
            for (final p in _rows(workspace, 'projects')) p['id'] as Object: p['name'] as String,
          }).catchError((_) => <Object, String>{});
        }
        _linkedArtifacts = note
            ? Future.wait(_ids(item, 'artifact_ids').map((id) async {
                try {
                  return await _api.get('artifacts/$id');
                } catch (_) {
                  return null;
                }
              }))
            : null;
      });
    } catch (_) {
      if (mounted && request == _detailRequest) {
        setState(() => _detailError = true);
      }
    } finally {
      if (mounted && request == _detailRequest) {
        setState(() => _detailLoading = false);
      }
    }
  }

  Future<void> _edit([Json? note]) async {
    if (await editNote(context, _api, note) != true || !mounted) return;
    if (!_showNotes) {
      _switchTab(_LibraryTab.notes);
    } else {
      await _loadNotes();
    }
    if (mounted && note != null && _selectedId == note['id'] &&
        _notes.any((n) => n['id'] == note['id'])) {
      _showItem(note['id'], note: true);
    }
  }

  Future<void> _editLinks(Json note) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (context) =>
          _RelationsEditor(api: _api, note: note, notes: _notes),
    );
    if (changed == true && mounted) {
      _loadNotes();
      _showItem(note['id'], note: true);
    }
  }

  void _notify(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _addFile() async {
    try {
      final result = await FilePicker.platform.pickFiles();
      if (result == null || !mounted) return;
      final file = result.files.single;
      if (file.size > 10 * 1024 * 1024) {
        _notify(uiText("Максимальный размер файла — 10 МиБ."));
        return;
      }
      final path = file.path;
      if (path == null) throw StateError('File path unavailable');
      await _api.uploadArtifact(path, file.name);
      if (mounted) {
        _notify(uiText("Материал добавлен."));
        _afterMaterialAdded();
      }
    } catch (_) {
      if (mounted) _notify(uiText("Не удалось загрузить файл."));
    }
  }

  Future<void> _addLink() async {
    final added = await showDialog<bool>(
      context: context,
      builder: (_) => _LinkEditor(api: _api),
    );
    if (added == true && mounted) _afterMaterialAdded();
  }

  void _afterMaterialAdded() {
    if (_showNotes) {
      _switchTab(_LibraryTab.artifacts);
    } else {
      _loadArtifacts();
    }
  }

  Future<void> _openArtifact(Json item) async {
    try {
      if (item['kind'] == 'link') {
        await openDocumentLink(item['url'] as String);
      } else if (_hasPreview(item)) {
        await showAttachmentPreview(
            context, item, () => _api.attachmentBytes(item));
      } else {
        final bytes = await _api.attachmentBytes(item);
        if (mounted) await saveAttachment(item, bytes);
      }
    } catch (_) {
      if (mounted) _notify(uiText("Не удалось открыть материал."));
    }
  }

  bool _hasPreview(Json item) =>
      item['kind'] != 'link' &&
      switch (attachmentView(item)) {
        AttachmentView.image || AttachmentView.markdown => true,
        _ => false,
      };

  List<({Json data, bool note})> _items() {
    final query = _search.text.trim().toLowerCase();
    final items = [
      if (_tab == _LibraryTab.notes)
        for (final note in _notes)
          if (query.isEmpty ||
              '${_title(note)} ${_summary(note)} ${note['tags']}'
                  .toLowerCase()
                  .contains(query))
            (data: note, note: true),
      if (!_showNotes)
        for (final item in _artifacts) (data: item, note: false),
    ];
    int stamp(Json value) {
      final raw = value['updated_at'] ??
          value['created_at'] ??
          value['ts'] ??
          value['date'];
      if (raw is num) {
        return raw > 100000000000 ? raw.toInt() : (raw * 1000).toInt();
      }
      return DateTime.tryParse('$raw')?.millisecondsSinceEpoch ?? 0;
    }

    final positions = {for (final (index, item) in items.indexed) item: index};
    items.sort((a, b) {
      final title =
          _title(a.data).toLowerCase().compareTo(_title(b.data).toLowerCase());
      final aDate = stamp(a.data);
      final bDate = stamp(b.data);
      if (_sort != _SortOrder.title && (aDate == 0) != (bDate == 0)) {
        return aDate == 0 ? 1 : -1;
      }
      final date = bDate.compareTo(aDate);
      final original = positions[a]!.compareTo(positions[b]!);
      return switch (_sort) {
        _SortOrder.title => title,
        _SortOrder.recent => date == 0 ? original : date,
        _SortOrder.oldest => date == 0 ? original : -date,
      };
    });
    return items;
  }

  Widget _toolbar({required bool short}) {
    final theme = Theme.of(context);
    final sort = PopupMenuButton<_SortOrder>(
      tooltip: uiText("Сортировка"),
      initialValue: _sort,
      onSelected: (order) => setState(() => _sort = order),
      icon: const Icon(Icons.sort),
      itemBuilder: (_) =>  [
        PopupMenuItem(value: _SortOrder.recent, child: Text(uiText("Сначала новые"))),
        PopupMenuItem(value: _SortOrder.oldest, child: Text(uiText("Сначала старые"))),
        PopupMenuItem(value: _SortOrder.title, child: Text(uiText("По названию"))),
      ],
    );
    final actions = [
      sort,
      PopupMenuButton<String>(
        tooltip: uiText("Добавить материал"),
        icon: const Icon(Icons.attach_file),
        onSelected: (value) => value == 'file' ? _addFile() : _addLink(),
        itemBuilder: (_) =>  [
          PopupMenuItem(value: 'file', child: Text(uiText("Загрузить файл"))),
          PopupMenuItem(value: 'link', child: Text(uiText("Добавить ссылку"))),
        ],
      ),
      IconButton(
          onPressed: _refresh,
          tooltip: uiText("Обновить"),
          icon: const Icon(Icons.refresh)),
    ];
    final create = FilledButton.icon(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: Text(uiText("Новая заметка")));
    final search = TextField(
      key: _searchKey,
      focusNode: _searchFocus,
      controller: _search,
      onChanged: _searchChanged,
      decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: _showNotes ? uiText("Поиск по заметкам") : uiText("Поиск по материалам")),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final tab in _LibraryTab.values)
              Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: ChoiceChip(
                    showCheckmark: false,
                    label: Text(tab.label),
                    selected: tab == _tab,
                    backgroundColor: Colors.transparent,
                    selectedColor: theme.colorScheme.surfaceContainerHigh,
                    side: BorderSide(
                        color: tab == _tab
                            ? theme.colorScheme.outline
                            : Colors.transparent),
                    onSelected: (_) => _switchTab(tab),
                  )),
          ])),
      const Divider(height: 12),
      LayoutBuilder(builder: (_, constraints) {
        if (constraints.maxWidth >= 640) {
          return Row(children: [
            Expanded(
                child: Row(children: [
              Flexible(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: search)),
              const SizedBox(width: 8),
              ...actions,
            ])),
            const SizedBox(width: 8),
            create,
          ]);
        }
        if (short) {
          return Row(children: [
            Expanded(child: search),
            sort,
            PopupMenuButton<String>(
              tooltip: uiText("Действия"),
              icon: const Icon(Icons.more_horiz),
              onSelected: (action) {
                switch (action) {
                  case 'note':
                    _edit();
                  case 'file':
                    _addFile();
                  case 'link':
                    _addLink();
                  case 'refresh':
                    _refresh();
                }
              },
              itemBuilder: (_) =>  [
                PopupMenuItem(value: 'note', child: Text(uiText("Новая заметка"))),
                PopupMenuItem(value: 'file', child: Text(uiText("Загрузить файл"))),
                PopupMenuItem(value: 'link', child: Text(uiText("Добавить ссылку"))),
                PopupMenuItem(value: 'refresh', child: Text(uiText("Обновить"))),
              ],
            ),
          ]);
        }
        return Column(children: [
          search,
          Row(children: [
            ...actions,
            const Spacer(),
            Flexible(flex: 8, child: create)
          ]),
        ]);
      }),
      if (_loading) const LinearProgressIndicator(),
      if (_listError)
        Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _refresh,
              child: Text(_showNotes
                  ? uiText("Не удалось загрузить заметки. Повторить")
                  : uiText("Не удалось загрузить артефакты. Повторить")),
            )),
    ]);
  }

  Widget _tags(Iterable<dynamic> tags) {
    final theme = Theme.of(context);
    return Wrap(spacing: 4, runSpacing: 4, children: [
      for (final tag in tags)
        DecoratedBox(
            decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(4)),
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: Text('$tag',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall))),
    ]);
  }

  Widget _panel(Widget child) =>
      Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: child);

  Widget _list() {
    final items = _items();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final more = !_showNotes && _nextOffset != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(children: [
            Expanded(
                child: Text(_tab.label, style: theme.textTheme.titleMedium)),
            Text('${items.length}${more ? '+' : ''}',
                style: theme.textTheme.labelMedium
                    ?.copyWith(fontFamily: plexMono)),
          ])),
      const Divider(height: 1),
      if (items.isEmpty && !_loading && !_listError)
         Padding(
            padding: const EdgeInsets.all(16), child: Text(uiText("Ничего не найдено"))),
      Expanded(
          child: ListView.builder(
              key: ValueKey(_tab),
              primary: false,
              padding: const EdgeInsets.all(8),
              itemCount: items.length + (more ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == items.length) {
                  return OutlinedButton(
                      onPressed: _loadingArtifacts
                          ? null
                          : () => _loadArtifacts(more: true),
                      child: Text(uiText("Загрузить ещё")));
                }
                final row = items[index];
                final item = row.data;
                final selected =
                    _selectedId == item['id'] && row.note == _selectedNote;
                return Card(
                  elevation: 0,
                  clipBehavior: Clip.antiAlias,
                  margin: const EdgeInsets.only(bottom: 6),
                  color: selected
                      ? scheme.surfaceContainerHigh
                      : scheme.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                      side: BorderSide(
                          color: selected
                              ? scheme.primary
                              : scheme.outlineVariant)),
                  child: InkWell(
                      onTap: () => _showItem(item['id'], note: row.note),
                      child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                    row.note
                                        ? Icons.description_outlined
                                        : _artifactIcon(item),
                                    size: 20,
                                    color: selected
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant),
                                const SizedBox(width: 12),
                                Expanded(
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                      Text(_title(item),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall),
                                      const SizedBox(height: 4),
                                      Text(
                                          row.note
                                              ? _summary(item)
                                              : _artifactDescription(item),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                  color:
                                                      scheme.onSurfaceVariant)),
                                      if (item['date'] case final String date
                                          when row.note && date.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(date,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                    fontFamily: plexMono,
                                                    color: scheme
                                                        .onSurfaceVariant)),
                                      ],
                                      if (item['tags'] case final List tags
                                          when row.note && tags.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        _tags(tags.take(3)),
                                      ],
                                    ])),
                              ]))),
                );
              })),
    ]);
  }

  Widget _relations(Json note) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_ids(note, 'project_ids').isNotEmpty)
            FutureBuilder<Map<Object, String>>(
              future: _projectNames,
              builder: (_, snapshot) {
                final names = _ids(note, 'project_ids').map((id) => snapshot.data?[id] ?? id.toString());
                return Text(uiText("Проекты: {0}", [names.join(', ')]));
              },
            ),
          Row(
            children: [
              Expanded(
                child: Text(uiText("Связанные артефакты"),
                    style: Theme.of(context).textTheme.titleMedium),
              ),
              Text('${_ids(note, 'artifact_ids').length}',
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(fontFamily: plexMono)),
              IconButton(
                onPressed: () => _editLinks(note),
                icon: const Icon(Icons.add),
                tooltip: uiText("Изменить связи"),
              ),
            ],
          ),
          FutureBuilder<List<Json?>>(
            future: _linkedArtifacts,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const LinearProgressIndicator();
              }
              final artifacts = snapshot.data ?? const <Json?>[];
              return Column(
                children: [
                  if (artifacts.isEmpty)
                     ListTile(dense: true, title: Text(uiText("Нет артефактов"))),
                  for (final artifact in artifacts)
                    if (artifact == null)
                       ListTile(
                          dense: true, title: Text(uiText("Материал недоступен")))
                    else
                      Card(
                        child: ListTile(
                          leading: _ArtifactThumbnail(
                              key: ValueKey(artifact['id']),
                              item: artifact,
                              api: _api),
                          title: Text(_title(artifact),
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(_artifactDescription(artifact),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: const Icon(Icons.open_in_new, size: 16),
                          onTap: () => _openArtifact(artifact),
                        ),
                      ),
                ],
              );
            },
          ),
          const Divider(height: 32),
          Text(uiText("Связанные заметки"),
              style: Theme.of(context).textTheme.titleMedium),
          for (final id in _ids(note, 'related_note_ids'))
            ListTile(
              leading: const Icon(Icons.note_alt_outlined),
              title: Text(_notes
                      .where((item) => item['id'] == id)
                      .map(_title)
                      .firstOrNull ??
                  uiText("Заметка №{0}", [id])),
              trailing: const Icon(Icons.chevron_right, size: 16),
              onTap: () => _showItem(id, note: true),
            ),
          if (_ids(note, 'related_note_ids').isEmpty)
             ListTile(dense: true, title: Text(uiText("Нет связанных заметок"))),
        ],
      );

  Widget _detail({required bool separateRelations}) {
    if (_detailLoading) return const Center(child: CircularProgressIndicator());
    if (_detailError) {
      return Center(
          child: TextButton.icon(
              icon: const Icon(Icons.refresh),
              label: Text(uiText("Не удалось открыть. Повторить")),
              onPressed: () => _showItem(_selectedId!, note: _selectedNote)));
    }
    final item = _selected;
    if (item == null) {
      return Center(
          child: Text(_showNotes ? uiText("Выберите заметку") : uiText("Выберите материал")));
    }
    final style = Theme.of(context).textTheme;
    final heading = Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Icon(_selectedNote
                    ? Icons.description_outlined
                    : _artifactIcon(item))),
            const SizedBox(width: 12),
            Expanded(
                child: Text(_title(item),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: style.headlineSmall)),
            if (_selectedNote)
              IconButton(
                  onPressed: () => _edit(item),
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: uiText("Редактировать заметку")),
          ]),
          if (_selectedNote && item['date'] != null) ...[
            const SizedBox(height: 8),
            Text('${item['date']}',
                style: style.bodySmall?.copyWith(fontFamily: plexMono)),
          ],
          if (item['tags'] case final List tags
              when _selectedNote && tags.isNotEmpty) ...[
            const SizedBox(height: 8),
            _tags(tags),
          ],
          if (!_selectedNote) ...[
            const SizedBox(height: 8),
            Text(_artifactDescription(item),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: style.bodySmall),
          ],
        ]));
    if (!_selectedNote && _hasPreview(item)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        heading,
        const Divider(height: 1),
        Expanded(
            child: AttachmentReader(
                key: ValueKey(item['id']),
                item: item,
                load: () => _api.attachmentBytes(item))),
      ]);
    }
    return ListView(
      key: ValueKey((_selectedNote, item['id'])),
      primary: false,
      children: [
        heading,
        const Divider(height: 1),
        Padding(
            padding: const EdgeInsets.all(20),
            child: _selectedNote
                ? DocumentMarkdown(_summary(item))
                : Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                        onPressed: () => _openArtifact(item),
                        icon: Icon(_artifactIcon(item)),
                        label: Text(item['kind'] == 'link'
                            ? uiText("Открыть ссылку")
                            : uiText("Скачать файл"))))),
        if (_selectedNote && !separateRelations) ...[
          const Divider(height: 1),
          Padding(padding: const EdgeInsets.all(16), child: _relations(item)),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 740;
          if (_wide != wide) {
            _wide = wide;
            if (wide) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _wide && _selectedId == null) {
                  _selectVisibleItem();
                }
              });
            }
          }
          final separateRelations = constraints.maxWidth >= 1110 && _showNotes;
          if (!wide && _detailOpen) {
            return PopScope(
              canPop: !widget.active,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) setState(() => _detailOpen = false);
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextButton.icon(
                    onPressed: () => setState(() => _detailOpen = false),
                    icon: const Icon(Icons.arrow_back),
                    label: Text(uiText("К списку")),
                  ),
                  Expanded(child: _detail(separateRelations: false)),
                ],
              ),
            );
          }
          return CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.keyF, control: true):
                  _searchFocus.requestFocus
            },
            child: Focus(
              autofocus: widget.active,
              child: Padding(
                padding: EdgeInsets.fromLTRB(wide ? 24 : 12, wide ? 20 : 12,
                    wide ? 24 : 12, wide ? 16 : 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _toolbar(short: constraints.maxHeight < 420),
                      const SizedBox(height: 12),
                      Expanded(
                          child: wide
                              ? Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                      Expanded(
                                          flex: separateRelations ? 28 : 32,
                                          child: _panel(_list())),
                                      const SizedBox(width: 12),
                                      Expanded(
                                          flex: separateRelations ? 44 : 68,
                                          child: _panel(_detail(
                                              separateRelations:
                                                  separateRelations))),
                                      if (separateRelations) ...[
                                        const SizedBox(width: 12),
                                        Expanded(
                                            flex: 28,
                                            child: _panel(ListView(
                                                primary: false,
                                                padding:
                                                    const EdgeInsets.all(16),
                                                children: [
                                                  if (_selected != null)
                                                    _relations(_selected!)
                                                ]))),
                                      ],
                                    ])
                              : _panel(_list())),
                    ]),
              ),
            ),
          );
        },
      );
}

class _ArtifactThumbnail extends StatefulWidget {
  const _ArtifactThumbnail({super.key, required this.item, required this.api});
  final Json item;
  final ChatApi api;
  @override
  State<_ArtifactThumbnail> createState() => _ArtifactThumbnailState();
}

class _ArtifactThumbnailState extends State<_ArtifactThumbnail> {
  late final Future<Uint8List>? _image = _load();

  Future<Uint8List>? _load() {
    final size = widget.item['size'] ?? widget.item['size_bytes'];
    // Keep large originals on demand until the API offers thumbnails.
    if (widget.item['kind'] != 'image' || size is! num || size > 512 * 1024) {
      return null;
    }
    return widget.api.attachmentBytes(widget.item);
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(_artifactIcon(widget.item));
    return SizedBox(
        width: 44,
        height: 40,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainer,
              child: _image == null
                  ? fallback
                  : FutureBuilder<Uint8List>(
                      future: _image,
                      builder: (_, snapshot) => snapshot.hasData
                          ? Image.memory(snapshot.requireData,
                              fit: BoxFit.cover,
                              cacheWidth: 96,
                              errorBuilder: (_, __, ___) => fallback)
                          : fallback)),
        ));
  }
}

class _LinkEditor extends StatefulWidget {
  const _LinkEditor({required this.api});
  final ChatApi api;

  @override
  State<_LinkEditor> createState() => _LinkEditorState();
}

class _LinkEditorState extends State<_LinkEditor> {
  final _title = TextEditingController();
  final _url = TextEditingController();
  bool _saving = false;
  String? _error, _key;
  ({String title, String url})? _lastRequest;

  @override
  void dispose() {
    _title.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final request = (title: _title.text.trim(), url: _url.text.trim());
    final uri = Uri.tryParse(request.url);
    if (request.title.isEmpty ||
        uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      setState(() => _error = uiText("Введите название и адрес HTTP или HTTPS."));
      return;
    }
    if (_lastRequest != request) {
      _lastRequest = request;
      _key = widget.api.key();
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.write(
          'artifacts/links',
          {
            'title': request.title,
            'url': request.url,
          },
          id: _key);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = uiText("Не удалось сохранить ссылку.");
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(uiText("Добавить ссылку")),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _title,
                enabled: !_saving,
                decoration: InputDecoration(labelText: uiText("Название")),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _url,
                enabled: !_saving,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: uiText("Адрес")),
              ),
              if (_error != null) Text(_error!),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: Text(uiText("Отмена")),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(uiText("Добавить")),
          ),
        ],
      );
}

class _RelationsEditor extends StatefulWidget {
  const _RelationsEditor(
      {required this.api, required this.note, required this.notes});
  final ChatApi api;
  final Json note;
  final List<Json> notes;

  @override
  State<_RelationsEditor> createState() => _RelationsEditorState();
}

class _RelationsEditorState extends State<_RelationsEditor> {
  late final _originalArtifacts = _ids(widget.note, 'artifact_ids');
  late final _originalNotes = _ids(widget.note, 'related_note_ids');
  late final _artifactIds = _originalArtifacts.toSet();
  late final _noteIds = _originalNotes.toSet();
  late final _originalProjects = _ids(widget.note, 'project_ids');
  late final _projectIds = _originalProjects.toSet();
  late final _projects = widget.api.get('workspace');
  final _search = TextEditingController();
  final _artifacts = <Object, Json>{};
  Object? _next;
  int _request = 0;
  bool _loading = false, _saving = false, _loadError = false;
  String? _saveError;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    final request = ++_request;
    final query = _search.text.trim();
    final offset = more ? _next : null;
    setState(() {
      _loading = true;
      _loadError = false;
    });
    try {
      final result = await widget.api.get(_artifactQuery('all', query, offset));
      if (!mounted || request != _request) return;
      final artifacts = _rows(result, 'artifacts');
      setState(() {
        if (!more) _artifacts.clear();
        for (final item in artifacts) {
          _artifacts[item['id'] as Object] = item;
        }
        _next = result['next_offset'];
      });
    } catch (_) {
      if (mounted && request == _request) setState(() => _loadError = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _filter(String _) {
    _debounce?.cancel();
    _request++;
    setState(() {
      _artifacts.clear();
      _next = null;
      _loadError = false;
      _loading = true;
    });
    _debounce = Timer(const Duration(milliseconds: 220), _load);
  }

  Future<void> _save() async {
    final artifactsChanged = !setEquals(_artifactIds, _originalArtifacts);
    final notesChanged = !setEquals(_noteIds, _originalNotes);
    final projectsChanged = !setEquals(_projectIds, _originalProjects);
    if (!artifactsChanged && !notesChanged && !projectsChanged) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await widget.api.write(
          'notes/${widget.note['id']}',
          {
            'title': widget.note['title'],
            'text': widget.note['text'],
            'tags': (widget.note['tags'] as List?)?.join(', ') ?? '',
            'revision': widget.note['revision'],
            if (artifactsChanged) 'artifact_ids': _artifactIds.toList(),
            if (projectsChanged) 'project_ids': _projectIds.toList(),
            if (notesChanged) 'related_note_ids': _noteIds.toList(),
          },
          method: 'PATCH');
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = error is ApiFailure && error.code == 'revision_conflict'
              ? uiText("Заметка изменилась. Откройте её заново.")
              : uiText("Не удалось сохранить связи.");
        });
      }
    }
  }

  Widget _choice(Object id, String label, Set<Object> ids) => CheckboxListTile(
        dense: true,
        title: Text(label),
        value: ids.contains(id),
        onChanged: _saving
            ? null
            : (value) => setState(() {
                  if (value == true) {
                    ids.add(id);
                  } else {
                    ids.remove(id);
                  }
                }),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(uiText("Связи заметки")),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(uiText("Проекты"), style: Theme.of(context).textTheme.titleMedium),
                FutureBuilder<Json>(
                  future: _projects,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) return Text(uiText("Не удалось загрузить проекты."));
                    if (!snapshot.hasData) return const LinearProgressIndicator();
                    final projects = (snapshot.data!['projects'] as List? ?? []).whereType<Map>();
                    return Column(children: [
                      for (final p in projects)
                        _choice(p['id'] as Object, p['name'] as String, _projectIds),
                    ]);
                  },
                ),
                Text(uiText("Артефакты"),
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                TextField(
                  controller: _search,
                  onChanged: _filter,
                  enabled: !_saving,
                  decoration: InputDecoration(hintText: uiText("Найти артефакт")),
                ),
                for (final item in _artifacts.values)
                  _choice(item['id'] as Object, _title(item), _artifactIds),
                for (final id
                    in _artifactIds.where((id) => !_artifacts.containsKey(id)))
                  _choice(id, uiText("Артефакт №{0}", [id]), _artifactIds),
                if (_loading) const LinearProgressIndicator(),
                if (_loadError)
                  TextButton(
                    onPressed: () => _load(more: _next != null),
                    child: Text(uiText("Повторить загрузку артефактов")),
                  )
                else if (_next != null)
                  TextButton(
                    onPressed: _loading ? null : () => _load(more: true),
                    child: Text(uiText("Загрузить ещё")),
                  ),
                const Divider(height: 20),
                Text(uiText("Заметки"), style: Theme.of(context).textTheme.titleMedium),
                for (final item in widget.notes)
                  if (item['id'] != widget.note['id'])
                    _choice(item['id'] as Object, _title(item), _noteIds),
                for (final id in _noteIds.where(
                    (id) => !widget.notes.any((note) => note['id'] == id)))
                  _choice(id, uiText("Заметка №{0}", [id]), _noteIds),
                if (_saveError != null) Text(_saveError!),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: Text(uiText("Отмена")),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(uiText("Сохранить связи")),
          ),
        ],
      );
}
