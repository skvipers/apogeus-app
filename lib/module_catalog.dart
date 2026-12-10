import 'package:flutter/material.dart';

import 'chat_api.dart';
import 'ui_strings.dart';

String moduleCatalogError(Object error) {
  if (error is! ApiFailure) return uiError(error);
  final message = switch (error.code) {
    'sources_changed' ||
    'source_removed' ||
    'catalog_changed' =>
      'Каталог изменился. Обновите список.',
    'invalid_value' => 'Проверьте HTTPS-адреса источников.',
    'invalid_module_package' =>
      'Пакет не прошёл проверку загрузки или целостности.',
    'catalog_unavailable' => 'Не удалось прочитать каталог источника.',
    'module_busy' => 'У модуля есть активная задача. Дождитесь её завершения.',
    'module_activation_failed' =>
      'Не удалось загрузить модуль. Проверьте код и конфликты команд.',
    'module_protected' ||
    'module_source_conflict' =>
      'Эта версия модуля защищена от замены.',
    _ => null,
  };
  return message == null ? uiError(error) : uiText(message);
}

class ModuleCatalog extends StatefulWidget {
  const ModuleCatalog(
      {super.key,
      required this.api,
      required this.installed,
      required this.onInstalled});
  final ChatApi api;
  final List<Json> installed;
  final ValueChanged<List<Json>> onInstalled;

  @override
  State<ModuleCatalog> createState() => _ModuleCatalogState();
}

class _ModuleCatalogState extends State<ModuleCatalog> {
  final sources = TextEditingController();
  late List<Json> installed = widget.installed;
  Json? catalog;
  bool busy = true;
  bool editing = false;
  String? error;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    sources.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = moduleCatalogError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() => run(() async {
        final view = await widget.api.get('modules/catalog');
        if (mounted) setState(() => catalog = view);
      });

  Future<void> saveSources() => run(() async {
        final selected = sources.text
            .split('\n')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        await widget.api.write('modules/catalog/sources',
            {'sources': selected, 'previous': catalog!['sources']},
            method: 'PUT');
        if (!mounted) return;
        setState(() => editing = false);
        final view = await widget.api.get('modules/catalog');
        if (mounted) setState(() => catalog = view);
      });

  Future<void> install(Json row) => run(() async {
        final onInstalled = widget.onInstalled;
        final response = await widget.api.write('modules/catalog/install', {
          for (final key in ['source', 'id', 'sha256']) key: row[key]
        });
        final modules = (response['modules'] as List)
            .map((m) => Json.from(m as Map))
            .toList();
        onInstalled(modules);
        if (mounted) setState(() => installed = modules);
      });

  Widget entry(Json row) {
    final local = installed.where((m) => m['id'] == row['id']).firstOrNull;
    final receipt = local?['catalog_package'];
    final otherSource = receipt is Map &&
        receipt['source'] != null &&
        receipt['source'] != row['source'];
    final same =
        receipt is Map && receipt['sha256'] == row['sha256'] && !otherSource;
    final protected = local?['tier'] == 'system' || local?['tier'] == 'custom';
    final label = protected
        ? 'Локальная версия'
        : otherSource
            ? 'Другой источник'
            : same
                ? 'Установлено'
                : local == null
                    ? 'Установить и включить'
                    : 'Обновить модуль';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${row['id']} · ${row['version']}',
            style: Theme.of(context).textTheme.titleSmall),
        SelectableText(row['source'] as String),
        OutlinedButton(
            onPressed: busy || same || protected || otherSource
                ? null
                : () => install(row),
            child: Text(uiText(label))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = catalog;
    return AlertDialog(
      title: Text(uiText('Каталог модулей')),
      content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                if (busy) const LinearProgressIndicator(),
                if (error != null)
                  Text(error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                if (view != null && editing)
                  TextField(
                      controller: sources,
                      enabled: !busy,
                      minLines: 3,
                      maxLines: 8,
                      autocorrect: false,
                      decoration: InputDecoration(
                          labelText: uiText('Источники каталога'),
                          helperText: uiText(
                              'По одному HTTPS-адресу на строку: репозиторий GitHub или JSON-каталог.'),
                          helperMaxLines: 4)),
                if (view != null && !editing) ...[
                  Text(uiText(
                      'Модули запускают код на сервере. Устанавливайте их только из доверенных источников.')),
                  for (final source in view['unavailable'] as List)
                    Text(uiText('Источник недоступен: {0}', [source])),
                  if ((view['entries'] as List).isEmpty)
                    Text(uiText('Нет модулей для скачивания')),
                  for (final row in view['entries'] as List)
                    entry(Json.from(row as Map)),
                ],
              ]))),
      actions: [
        if (!editing)
          TextButton(
              onPressed: busy ? null : refresh,
              child: Text(uiText('Обновить список'))),
        if (view != null && !editing)
          TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                        sources.text = (view['sources'] as List).join('\n');
                        editing = true;
                      }),
              child: Text(uiText('Источники каталога'))),
        if (editing)
          FilledButton(
              onPressed: busy ? null : saveSources,
              child: Text(uiText('Сохранить'))),
        TextButton(
            onPressed: () {
              if (editing) {
                setState(() => editing = false);
              } else {
                Navigator.pop(context);
              }
            },
            child: Text(uiText(editing ? 'Отмена' : 'Закрыть'))),
      ],
    );
  }
}
