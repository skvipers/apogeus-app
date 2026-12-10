import 'ui_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'attachment_preview.dart';
import 'chat_api.dart';

class NoteChatCard extends StatelessWidget {
  const NoteChatCard({super.key, required this.data, required this.api});
  final Json data;
  final ChatApi api;

  Future<void> open(BuildContext context) async {
    try {
      final note = await api.get('notes/${data['id']}');
      if (context.mounted) await editNote(context, api, note);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
           SnackBar(content: Text(uiText("Не удалось открыть заметку."))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          leading: const Icon(Icons.note_alt_outlined),
          title: Text(data['title'] as String),
          subtitle: Text(data['text'] as String,
              maxLines: 5, overflow: TextOverflow.ellipsis),
          trailing: IconButton(
            tooltip: uiText("Открыть заметку"),
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => open(context),
          ),
        ),
      );
}

Future<bool?> editNote(BuildContext context, ChatApi api,
        [Json? note, String? projectId, String? decisionId]) =>
    Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) =>
            _NoteEditor(api: api, note: note, projectId: projectId, decisionId: decisionId),
      ),
    );

class _NoteEditor extends StatefulWidget {
  const _NoteEditor({required this.api, this.note, this.projectId, this.decisionId});
  final String? projectId;
  final String? decisionId;
  final ChatApi api;
  final Json? note;

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final title =
      TextEditingController(text: widget.note?['title'] as String?);
  late final text =
      TextEditingController(text: widget.note?['text'] as String?);
  late final tags =
      TextEditingController(text: (widget.note?['tags'] as List?)?.join(', '));
  final bodyFocus = FocusNode();
  final undo = UndoHistoryController();
  static const bodyLimit = 20000;
  bool saving = false;
  bool preview = false;
  bool confirming = false;
  String? error;

  bool get dirty =>
      title.text != (widget.note?['title'] ?? '') ||
      text.text != (widget.note?['text'] ?? '') ||
      tags.text != ((widget.note?['tags'] as List?)?.join(', ') ?? '');

  @override
  void dispose() {
    title.dispose();
    text.dispose();
    tags.dispose();
    bodyFocus.dispose();
    undo.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving || confirming) return;
    if (title.text.trim().isEmpty || text.text.trim().isEmpty) {
      setState(() => error = uiText("Введите заголовок и текст."));
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    final note = widget.note;
    try {
      await widget.api.write(
          note == null ? 'notes' : 'notes/${note['id']}',
          {
            'title': title.text,
            'text': text.text,
            'tags': tags.text,
            if (note == null && widget.projectId != null)
              'project_ids': [widget.projectId],
            if (note == null && widget.decisionId != null)
              'decision_ids': [widget.decisionId],
            if (note != null) 'revision': note['revision'],
          },
          method: note == null ? 'POST' : 'PATCH');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = e is ApiFailure && e.code == 'revision_conflict'
            ? uiText("Заметка изменилась. Скопируйте свои правки и откройте её заново.")
            : uiText("Не удалось сохранить заметку.");
      });
    }
  }

  Future<void> delete() async {
    final note = widget.note;
    if (note == null || saving || confirming) return;
    confirming = true;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(uiText("Удалить «{0}»?", [note['title']])),
        content: Text(uiText("Заметка будет удалена из библиотеки и всех связанных проектов без возможности восстановления. Вложения останутся в библиотеке.")),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(uiText("Отмена"))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(uiText("Удалить"))),
        ],
      ),
    );
    confirming = false;
    if (!mounted || accepted != true) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final pending = await widget.api.write('notes/${note['id']}/delete', {'revision': note['revision']});
      final action = await widget.api.write('actions/${pending['action_id']}/decision', {'choice': 'once'});
      if (!mounted) return;
      if (action['state'] == 'approved') {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context, true);
        messenger.showSnackBar(SnackBar(content: Text(uiText("Заметка «{0}» удалена.", [note['title']]))));
      } else {
        setState(() {
          error = uiText("Удаление не выполнено. Откройте заметку заново и проверьте её.");
          saving = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = e is ApiFailure && e.code == 'revision_conflict'
            ? uiText("Заметка изменилась. Откройте её заново перед удалением.")
            : uiText("Не удалось подтвердить удаление. Проверьте заметку в библиотеке.");
      });
    }
  }

  Future<void> close() async {
    if (saving || confirming) return;
    if (dirty) {
      confirming = true;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(uiText("Закрыть без сохранения?")),
          content: Text(uiText("Изменения в заметке будут потеряны.")),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(uiText("Продолжить редактирование")),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(uiText("Закрыть без сохранения")),
            ),
          ],
        ),
      );
      confirming = false;
      if (discard != true) return;
    }
    if (mounted) Navigator.pop(context);
  }

  TextSelection get selection => text.selection.isValid
      ? text.selection
      : TextSelection.collapsed(offset: text.text.length);

  void _replace(int start, int end, String replacement, TextSelection next) {
    if (saving) return;
    final value = text.text.replaceRange(start, end, replacement);
    if (value.characters.length > bodyLimit) {
      setState(() => error = uiText("В заметке может быть до 20 000 символов."));
      return;
    }
    bodyFocus.requestFocus();
    text.value = TextEditingValue(text: value, selection: next);
  }

  void _wrap(String open, String close, [String? placeholder]) {
    placeholder ??= uiText('текст');
    final range = selection;
    final selected =
        range.isCollapsed ? placeholder : range.textInside(text.text);
    final inner = range.start + open.length;
    _replace(
        range.start,
        range.end,
        '$open$selected$close',
        TextSelection(
            baseOffset: inner, extentOffset: inner + selected.length));
  }

  void _prefixLines(String prefix) {
    final range = selection;
    final source = text.text;
    final start = source.substring(0, range.start).lastIndexOf('\n') + 1;
    final lines = source.substring(start, range.end).split('\n');
    final replacement = lines.asMap().entries.map((line) {
      if (line.key > 0 && line.value.isEmpty) return '';
      final marker = prefix == '1. ' ? '${line.key + 1}. ' : prefix;
      return '$marker${line.value}';
    }).join('\n');
    _replace(start, range.end, replacement,
        TextSelection.collapsed(offset: start + replacement.length));
  }

  void _link() {
    final range = selection;
    final label = range.isCollapsed ? uiText('ссылка') : range.textInside(text.text);
    final urlStart = range.start + label.length + 3;
    const url = 'https://';
    _replace(
        range.start,
        range.end,
        '[$label]($url)',
        TextSelection(
            baseOffset: urlStart, extentOffset: urlStart + url.length));
  }

  Widget _toolbar({required bool wide}) {
    final controls = <Widget>[
      IconButton(
          tooltip: uiText("Заголовок в тексте"),
          icon: const Icon(Icons.title),
          onPressed: saving ? null : () => _prefixLines('## ')),
      IconButton(
          tooltip: uiText("Полужирный"),
          icon: const Icon(Icons.format_bold),
          onPressed: saving ? null : () => _wrap('**', '**')),
      IconButton(
          tooltip: uiText("Курсив"),
          icon: const Icon(Icons.format_italic),
          onPressed: saving ? null : () => _wrap('*', '*')),
      IconButton(
          tooltip: uiText("Список"),
          icon: const Icon(Icons.format_list_bulleted),
          onPressed: saving ? null : () => _prefixLines('- ')),
      IconButton(
          tooltip: uiText("Нумерованный список"),
          icon: const Icon(Icons.format_list_numbered),
          onPressed: saving ? null : () => _prefixLines('1. ')),
      IconButton(
          tooltip: uiText("Цитата"),
          icon: const Icon(Icons.format_quote),
          onPressed: saving ? null : () => _prefixLines('> ')),
      IconButton(
          tooltip: uiText("Код"),
          icon: const Icon(Icons.code),
          onPressed: saving
              ? null
              : () {
                  if (selection.textInside(text.text).contains('\n')) {
                    _wrap('\n```\n', '\n```\n', uiText('код'));
                  } else {
                    _wrap('`', '`', uiText('код'));
                  }
                }),
      IconButton(
          tooltip: uiText("Вставить ссылку"),
          icon: const Icon(Icons.link),
          onPressed: saving ? null : _link),
      ValueListenableBuilder<UndoHistoryValue>(
        valueListenable: undo,
        builder: (context, history, _) =>
            Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
              tooltip: uiText("Отменить правку"),
              icon: const Icon(Icons.undo),
              onPressed: saving || !history.canUndo ? null : undo.undo),
          IconButton(
              tooltip: uiText("Повторить правку"),
              icon: const Icon(Icons.redo),
              onPressed: saving || !history.canRedo ? null : undo.redo),
        ]),
      ),
    ];
    return wide
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal, child: Row(children: controls))
        : Wrap(children: controls);
  }

  Widget _workspace(ThemeData theme, {required bool wide}) {
    final editor = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _toolbar(wide: wide),
        Expanded(
          child: TextField(
            controller: text,
            focusNode: bodyFocus,
            undoController: undo,
            readOnly: saving,
            expands: true,
            minLines: null,
            maxLines: null,
            maxLength: bodyLimit,
            textAlignVertical: TextAlignVertical.top,
            keyboardType: TextInputType.multiline,
            style: theme.textTheme.bodyLarge?.copyWith(height: 1.55),
            decoration: InputDecoration(
              hintText: uiText("Текст заметки"),
              counterText: '',
              contentPadding: const EdgeInsets.all(16),
            ),
          ),
        ),
      ],
    );
    final reader = Card(
      margin: EdgeInsets.only(top: wide ? 48 : 0),
      clipBehavior: Clip.antiAlias,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: text,
        builder: (context, value, _) => SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: value.text.trim().isEmpty
              ?  Text(uiText("Здесь появится предпросмотр заметки."))
              : DocumentMarkdown(value.text),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.all(wide ? 24 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: title,
            enabled: !saving,
            maxLength: 120,
            textInputAction: TextInputAction.next,
            style: theme.textTheme.titleLarge,
            decoration:
                 InputDecoration(labelText: uiText("Заголовок"), counterText: ''),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: tags,
            enabled: !saving,
            maxLength: 300,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
                labelText: uiText("Теги через запятую"), counterText: ''),
          ),
          const SizedBox(height: 8),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(error!,
                    style: TextStyle(color: theme.colorScheme.error)),
              ),
            ),
          Expanded(
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: editor),
                      const SizedBox(width: 12),
                      Expanded(child: reader)
                    ],
                  )
                : IndexedStack(
                    index: preview ? 1 : 0,
                    sizing: StackFit.expand,
                    children: [
                      ExcludeFocus(excluding: preview, child: editor),
                      reader
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): save,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: AppBar(
              leading: IconButton(
                  tooltip: uiText("Закрыть"),
                  icon: const Icon(Icons.close),
                  onPressed: saving ? null : close),
              title: Text(
                  widget.note == null ? uiText("Новая заметка") : uiText("Редактирование")),
              actions: [
                if (widget.note != null)
                  IconButton(
                    tooltip: uiText("Удалить заметку"),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: saving ? null : delete,
                  ),
                if (!wide)
                  IconButton(
                    tooltip: preview ? uiText("Редактировать текст") : uiText("Предпросмотр"),
                    icon: Icon(preview
                        ? Icons.edit_outlined
                        : Icons.visibility_outlined),
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      setState(() => preview = !preview);
                    },
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: FilledButton(
                      onPressed: saving ? null : save,
                      child: Text(uiText("Сохранить"))),
                ),
              ],
              bottom: saving
                  ? const PreferredSize(
                      preferredSize: Size.fromHeight(2),
                      child: LinearProgressIndicator(minHeight: 2))
                  : null,
            ),
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    child: SizedBox(
                      height: constraints.maxHeight < 320
                          ? 320
                          : constraints.maxHeight,
                      child: _workspace(theme, wide: wide),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showProjectNotes(BuildContext context, ChatApi api, Json project,
        {String? decision}) =>
    showDialog<void>(
      context: context,
      builder: (_) =>
          _ProjectNotes(api: api, project: project, decision: decision),
    );

class _ProjectNotes extends StatefulWidget {
  const _ProjectNotes(
      {required this.api, required this.project, this.decision});
  final ChatApi api;
  final Json project;
  final String? decision;
  @override
  State<_ProjectNotes> createState() => _ProjectNotesState();
}

class _ProjectNotesState extends State<_ProjectNotes> {
  late Future<Json> notes = widget.api.get('notes');
  bool picking = false, saving = false;
  String? error;
  String get pid => widget.project['id'] as String;

  void refresh() => setState(() {
        notes = widget.api.get('notes');
        picking = false;
        error = null;
      });

  Future<void> change(Json note, bool link) async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    final projects = {...?note['project_ids'] as List?};
    final decisions = {...?note['decision_ids'] as List?};
    if (link) {
      projects.add(pid);
      if (widget.decision != null) decisions.add(widget.decision);
    } else if (widget.decision != null) {
      decisions.remove(widget.decision);
    } else {
      projects.remove(pid);
    }
    try {
      await widget.api.write(
          'notes/${note['id']}',
          {
            'revision': note['revision'],
            'project_ids': projects.toList(),
            if (widget.decision != null) 'decision_ids': decisions.toList(),
          },
          method: 'PATCH');
      if (mounted) refresh();
    } catch (e) {
      if (mounted) {
        refresh();
        setState(() => error = e is ApiFailure && e.code == 'revision_conflict'
            ? uiText("Заметка изменилась. Выберите её ещё раз.")
            : uiText("Не удалось сохранить связь."));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(picking ? uiText("Привязать существующую") : uiText("Связанные заметки")),
        content: SizedBox(
            width: 480,
            child: FutureBuilder<Json>(
              future: notes,
              builder: (context, snap) {
                if (snap.hasError) {
                  return TextButton(
                      onPressed: refresh,
                      child: Text(uiText("Повторить загрузку")));
                }
                if (!snap.hasData) return const LinearProgressIndicator();
                final rows =
                    (snap.data!['notes'] as List).cast<Json>().where((n) {
                  final linked =
                      (n['project_ids'] as List? ?? []).contains(pid) &&
                          (widget.decision == null ||
                              (n['decision_ids'] as List? ?? [])
                                  .contains(widget.decision));
                  return picking != linked;
                }).toList();
                return ListView(shrinkWrap: true, children: [
                  if (error != null) Text(error!),
                  if (rows.isEmpty)
                    Text(picking
                        ? uiText("Нет доступных заметок.")
                        : uiText("Связанных заметок пока нет.")),
                  for (final n in rows)
                    ListTile(
                      title: Text(n['title'] as String),
                      onTap: saving
                          ? null
                          : () async {
                              if (picking) {
                                await change(n, true);
                                return;
                              }
                              if (await editNote(context, widget.api, n) ==
                                      true &&
                                  mounted) refresh();
                            },
                      trailing: picking
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.link_off),
                              tooltip: uiText("Отвязать"),
                              onPressed:
                                  saving ? null : () => change(n, false)),
                    ),
                ]);
              },
            )),
        actions: [
          if (!picking)
            TextButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (await editNote(context, widget.api, null, pid, widget.decision) ==
                                true &&
                            mounted) refresh();
                      },
                child: Text(uiText("Создать заметку"))),
          TextButton(
              onPressed:
                  saving ? null : () => setState(() => picking = !picking),
              child: Text(picking ? uiText("Назад") : uiText("Привязать существующую"))),
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(uiText("Закрыть"))),
        ],
      );
}
