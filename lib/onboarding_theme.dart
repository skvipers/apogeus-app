import 'ui_strings.dart';
import 'package:flutter/material.dart';

import 'appearance.dart';
import 'chat_api.dart';

class OnboardingTheme extends StatefulWidget {
  const OnboardingTheme({super.key, required this.api, required this.onSaved});
  final ChatApi api;
  final VoidCallback onSaved;

  @override
  State<OnboardingTheme> createState() => _OnboardingThemeState();
}

class _OnboardingThemeState extends State<OnboardingTheme> {
  final wish = TextEditingController();
  Map<String, Json?>? themes;
  String selected = '';
  String? generationKey;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    wish.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) {
        setState(() => error = switch (e) {
              ApiFailure(code: 'invalid_theme') =>
                uiText("ИИ прислал неподходящую палитру. Уточните пожелание и попробуйте ещё раз."),
              ApiFailure(code: 'theme_model_unavailable') =>
                uiText("Основной агент не ответил. Проверьте подключение и повторите запрос."),
              ApiFailure(code: 'theme_not_found') =>
                uiText("Тема больше не установлена. Обновите список."),
              ApiFailure(code: 'generation_in_progress') =>
                uiText("Запрос уже принят. Повторите проверку позже, чтобы получить тему."),
              ApiFailure(status: 404) =>
                uiText("Обновите Apogeus на сервере, чтобы создавать темы в приложении."),
              _ =>
                uiText("Не удалось получить ответ от Apogeus. Проверьте подключение и повторите."),
            });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() => run(() async {
        final result = await widget.api.get('appearance/themes');
        final installed = <String, Json?>{'': {}};
        final specs = result['themes'] as Map? ?? {};
        for (final name in (result['names'] as List).whereType<String>()) {
          installed[name] = specs[name] is Map ? Json.from(specs[name]) : null;
        }
        if (!mounted) return;
        setState(() {
          themes = installed;
          final active = result['active']?['name'] as String? ?? '';
          selected = installed.containsKey(active) ? active : '';
        });
      });

  Future<void> generate() => run(() async {
        final Json result;
        try {
          result = await widget.api.write(
              'appearance/themes/generate', {'wish': wish.text.trim()},
              id: generationKey ??= widget.api.key());
        } on ApiFailure catch (e) {
          if (e.code != 'generation_in_progress') generationKey = null;
          rethrow;
        }
        generationKey = null;
        final draft = Json.from(result['theme']);
        if (!mounted) return;
        setState(() {
          selected = draft['name'] as String;
          themes![selected] = draft;
        });
      });

  Future<void> apply() => run(() async {
        await Appearance.current.select(widget.api, selected);
        if (mounted) widget.onSaved();
      });

  @override
  Widget build(BuildContext context) {
    final spec = themes?[selected] ?? {};
    final brightness = switch (spec['mode']) {
      'dark' => Brightness.dark,
      'light' => Brightness.light,
      _ => MediaQuery.platformBrightnessOf(context),
    };
    final preview = Appearance.current.build(brightness, preview: spec);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (themes != null) ...[
        DropdownButtonFormField<String>(
          decoration: InputDecoration(labelText: uiText("Установленные темы")),
          value: selected,
          isExpanded: true,
          items: [
            for (final name in themes!.keys)
              DropdownMenuItem(
                  value: name,
                  child: Text(name.isEmpty ? uiText("Стандартная") : name,
                      overflow: TextOverflow.ellipsis))
          ],
          onChanged: busy ? null : (value) => setState(() => selected = value!),
        ),
        const SizedBox(height: 8),
        Text(uiText("Пример диалога")),
        if (themes![selected] == null)
          Text(uiText("Для предпросмотра этой темы обновите Apogeus на сервере."))
        else
          Theme(
              data: preview,
              child: ColoredBox(
                color: preview.colorScheme.surface,
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(children: [
                      Align(
                          alignment: Alignment.centerRight,
                          child: Card(
                            color: preview.colorScheme.primaryContainer,
                            child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(uiText("Покажи план на сегодня."),
                                    style: preview.textTheme.bodyMedium
                                        ?.copyWith(
                                            color: preview.colorScheme
                                                .onPrimaryContainer))),
                          )),
                      Align(
                          alignment: Alignment.centerLeft,
                          child: Card(
                            child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                    uiText("На сегодня запланирована встреча в 11:00."),
                                    style: preview.textTheme.bodyMedium)),
                          )),
                    ])),
              )),
        const SizedBox(height: 12),
        TextField(
          controller: wish,
          maxLength: 500,
          enabled: !busy,
          onChanged: (_) => setState(() => generationKey = null),
          decoration: InputDecoration(
              labelText: uiText("Пожелание к оформлению"),
              hintText: uiText("Например, тёмная тема с мятным акцентом")),
        ),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(
              onPressed: busy || wish.text.trim().isEmpty ? null : generate,
              child: Text(uiText("Создать тему с ИИ"))),
          FilledButton(
              onPressed: busy ? null : apply,
              child: Text(uiText("Применить тему"))),
        ]),
      ],
      if (busy) const LinearProgressIndicator(),
      if (error != null) ...[
        Text(error!,
            semanticsLabel: error,
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
        Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
                onPressed: busy ? null : load,
                child: Text(uiText("Обновить список")))),
      ],
    ]);
  }
}
