import 'ui_strings.dart';
import 'package:flutter/material.dart';

import 'chat_api.dart';
import 'notes.dart';
import 'onboarding_modules.dart';
import 'projects.dart';

const _tasks = [
  (id: 'project', name: 'Подключить проект', icon: Icons.folder_open_outlined),
  (id: 'plan', name: 'Спланировать день', icon: Icons.event_note_outlined),
  (id: 'note', name: 'Создать заметку', icon: Icons.edit_note_outlined),
  (id: 'music', name: 'Настроить музыку', icon: Icons.library_music_outlined),
];

class FirstContactTasks extends StatefulWidget {
  const FirstContactTasks(
      {super.key,
      required this.api,
      required this.capabilities,
      required this.onSelect,
      required this.onStart,
      required this.onCompose,
      required this.onDone});

  final ChatApi api;
  final Json capabilities;
  final Future<void> Function(String) onSelect;
  final void Function(String, String) onStart;
  final VoidCallback onCompose, onDone;

  @override
  State<FirstContactTasks> createState() => _FirstContactTasksState();
}

class _FirstContactTasksState extends State<FirstContactTasks> {
  bool busy = false;
  String? error;

  Future<void> open(String action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.onSelect(action);
      if (!mounted) return;
      switch (action) {
        case 'project':
          if (!await connectFirstProject(context, widget.api)) return;
        case 'note':
          if (await editNote(context, widget.api) != true) return;
        case 'music':
          final settings = await widget.api.get('settings');
          final music = (settings['modules'] as List)
              .whereType<Map>()
              .where((m) =>
                  m['id'] == 'music' &&
                  m['enabled'] == true &&
                  m['loaded'] == true)
              .firstOrNull;
          if (music == null) {
            throw StateError(uiText("Модуль музыки сейчас недоступен."));
          }
          if (!mounted) return;
          final done = await showDialog<bool>(
              context: context,
              builder: (ctx) => ListenableBuilder(
                    listenable: uiLanguage,
                    builder: (ctx, _) => AlertDialog(
                      title: Text(uiText("Источник музыки")),
                      content: SingleChildScrollView(
                          child: MusicFoldersSetup(
                              api: widget.api,
                              module: Json.from(music),
                              next: () => Navigator.pop(ctx, true))),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: Text(uiText("Назад")))
                      ],
                    ),
                  ));
          if (done != true) return;
        case 'plan':
          widget.onStart(widget.api.key(),
              uiText('Помоги спланировать сегодняшний день. С чего начнём?'));
        case 'chat':
          widget.onCompose();
      }
      if (mounted) widget.onDone();
    } catch (e) {
      if (mounted) {
        setState(() => error = e is StateError
            ? e.message.toString()
            : uiText("Не удалось открыть задачу. Проверьте подключение и выберите её ещё раз."));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(uiText("Можем сделать что-нибудь полезное. Или просто поговорить.")),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final task in _tasks)
            if (widget.capabilities[task.id] == true)
              OutlinedButton.icon(
                  onPressed: busy ? null : () => open(task.id),
                  icon: Icon(task.icon),
                  label: Text(uiText(task.name))),
          TextButton(
              onPressed: busy ? null : () => open('chat'),
              child: Text(uiText("Просто поговорить"))),
        ]),
        if (busy || error != null) const SizedBox(height: 12),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Text(error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ]);
}
