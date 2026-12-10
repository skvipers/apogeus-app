import 'ui_strings.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'chat_api.dart';
import 'chat_message_text.dart';

class ProjectFiles extends StatefulWidget {
  const ProjectFiles(this.api, this.thread,
      {super.key, this.diff = false, this.initialFile});
  final ChatApi api;
  final String thread;
  final bool diff;
  final String? initialFile;
  @override
  State<ProjectFiles> createState() => _ProjectFilesState();
}

class _ProjectFilesState extends State<ProjectFiles> {
  late bool diff = widget.diff;
  List<String> dirs = [];
  List<Json> entries = [];
  String? file, content, error;
  String filter = '';
  bool loading = false, raw = false;
  int request = 0;
  @override
  void initState() {
    super.initState();
    final parts = widget.initialFile
        ?.split('/')
        .where((p) => p.isNotEmpty && p != '.')
        .toList();
    if (parts != null && parts.isNotEmpty) {
      file = parts.removeLast();
      dirs = parts;
    }
    load();
  }

  Future<void> load() async {
    final current = ++request;
    setState(() {
      loading = true;
      error = null;
      content = null;
      entries = [];
    });
    final body = {
      'op': diff
          ? 'diff'
          : file == null
              ? 'list'
              : 'read',
      'relative': diff ? '' : [...dirs, if (file != null) file!].join('/')
    };
    try {
      final deadline = DateTime.now().add(const Duration(minutes: 2));
      while (mounted && request == current) {
        final res = await widget.api
            .write('workspace/threads/${widget.thread}/inspect', body);
        if (!mounted || request != current) return;
        if (res['ticket'] == null) {
          if (res['failed'] == true) throw StateError('${res['text']}');
          setState(() {
            entries = (res['entries'] as List? ?? [])
                .whereType<Map>()
                .map(Json.from)
                .toList();
            content = res['text'] as String?;
          });
          return;
        }
        if (DateTime.now().isAfter(deadline)) {
          throw StateError(uiText("Машина не ответила."));
        }
        body['ticket'] = res['ticket'] as String;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    } catch (e) {
      if (mounted && request == current) setState(() => error = '$e');
    } finally {
      if (mounted && request == current) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
        child: SizedBox(
            width: 780,
            height: 640,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(children: [
                Row(children: [
                  ChoiceChip(
                      label: Text(uiText("Файлы")),
                      selected: !diff,
                      onSelected: (_) {
                        diff = false;
                        load();
                      }),
                  const SizedBox(width: 8),
                  ChoiceChip(
                      label: Text(uiText("Изменения")),
                      selected: diff,
                      onSelected: (_) {
                        diff = true;
                        load();
                      }),
                  const Spacer(),
                  IconButton(onPressed: load, icon: const Icon(Icons.refresh)),
                  CloseButton(onPressed: () => Navigator.pop(context)),
                ]),
                if (!diff)
                  Row(children: [
                    IconButton(
                        onPressed: dirs.isEmpty && file == null
                            ? null
                            : () {
                                if (file != null) {
                                  file = null;
                                } else {
                                  dirs.removeLast();
                                }
                                filter = '';
                                load();
                              },
                        icon: const Icon(Icons.arrow_upward)),
                    Expanded(
                        child: Text(
                            [...dirs, if (file != null) file!].join('/'),
                            overflow: TextOverflow.ellipsis)),
                    if (file?.toLowerCase().endsWith('.md') == true)
                      IconButton(
                          tooltip: uiText("Исходник / просмотр"),
                          onPressed: () => setState(() => raw = !raw),
                          icon: const Icon(Icons.code)),
                  ]),
                if (!diff && file == null)
                  TextField(
                      key: ValueKey(dirs.join('/')),
                      decoration:
                           InputDecoration(hintText: uiText("Найти в папке")),
                      onChanged: (v) => setState(() => filter = v)),
                if (loading) const LinearProgressIndicator(),
                if (error != null) Text(error!),
                Expanded(
                    child: content == null
                        ? ListView(children: [
                            for (final entry in entries.where((e) => e['name']
                                .toString()
                                .toLowerCase()
                                .contains(filter.toLowerCase())))
                              ListTile(
                                  leading: Icon(entry['dir'] == true
                                      ? Icons.folder_outlined
                                      : Icons.description_outlined),
                                  title: Text(entry['name'] as String),
                                  onTap: () {
                                    final name = entry['name'] as String;
                                    if (entry['dir'] == true) {
                                      dirs.add(name);
                                    } else {
                                      file = name;
                                    }
                                    filter = '';
                                    raw = false;
                                    load();
                                  }),
                          ])
                        : SingleChildScrollView(
                            child: !diff &&
                                    !raw &&
                                    file!.toLowerCase().endsWith('.md')
                                ? ChatMessageText(content!)
                                : SelectableText(
                                    content!.isEmpty && diff
                                        ? uiText("Нет изменений")
                                        : (diff
                                            ? content!
                                            : content!
                                                .split('\n')
                                                .asMap()
                                                .entries
                                                .map((e) =>
                                                    '${e.key + 1}  ${e.value}')
                                                .join('\n')),
                                    style: const TextStyle(
                                        fontFamily: 'monospace')))),
              ]),
            )),
      );
}
