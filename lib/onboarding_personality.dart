import 'ui_strings.dart';
import 'dart:async';
import 'package:flutter/material.dart';

import 'chat_api.dart';

const _humor = [
  'Без шуток',
  'Поддержать шутку собеседника',
  'Изредка пошутить к месту',
  'Свободно шутить и дружески поддразнивать',
];
const _verbosity = [
  'В одно-три предложения',
  'Кратко, с пояснением для сложных тем',
  'Подробно, с примерами и структурой',
];
const _examples = {
  'Разобрать задачу':
      'Мне завтра выступать, а слайды ещё пустые. С чего начать?',
  'Объяснить понятие': 'Объясни, почему осенью листья меняют цвет.',
  'Подбодрить': 'Я третий раз откладываю прогулку. Как всё-таки выйти из дома?',
};

class OnboardingPersonality extends StatefulWidget {
  const OnboardingPersonality(
      {super.key,
      required this.api,
      required this.assistantName,
      required this.draft,
      required this.onDraft,
      this.initialAddress,
      this.onApplied,
      required this.onContinue});
  final ChatApi api;
  final String assistantName;
  final Json draft;
  final ValueChanged<Json> onDraft;
  final String? initialAddress;
  final ValueChanged<Json>? onApplied;
  final VoidCallback onContinue;

  @override
  State<OnboardingPersonality> createState() => _OnboardingPersonalityState();
}

class _OnboardingPersonalityState extends State<OnboardingPersonality> {
  final input = TextEditingController();
  Json? style;
  List<Json> messages = [];
  String? requestKey, error;
  bool loading = false, sending = false, saving = false;
  int revision = 0;

  Json? parseStyle(dynamic data) {
    if (data is! Map) return null;
    final address = data['address'],
        humor = data['humor'],
        verbosity = data['verbosity'];
    if (!const ['ты', 'вы'].contains(address) ||
        humor is! int ||
        humor < 0 ||
        humor >= _humor.length ||
        verbosity is! int ||
        verbosity < 0 ||
        verbosity >= _verbosity.length) return null;
    final directness = data['directness'];
    if (directness != null && (directness is! int || directness < 0 || directness > 2)) return null;
    return {'address': address, 'humor': humor, 'verbosity': verbosity,
      if (directness != null) 'directness': directness};
  }

  @override
  void initState() {
    super.initState();
    final draft = widget.draft;
    style = parseStyle(draft['style']);
    input.text = draft['input'] as String? ?? '';
    requestKey = draft['request_key'] as String?;
    if (style == null) {
      load();
    } else {
      final saved = draft['messages'];
      if (saved is List && saved.length.isEven) {
        for (final (index, row) in saved.indexed) {
          if (row is! Map ||
              row['role'] != (index.isEven ? 'user' : 'assistant') ||
              row['text'] is! String ||
              (row['text'] as String).trim().isEmpty) {
            messages.clear();
            requestKey = null;
            break;
          }
          messages.add({'role': row['role'], 'text': row['text']});
        }
      }
    }
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void checkpoint() => widget.onDraft({
        'style': style,
        'messages': messages,
        'input': input.text,
        if (requestKey != null) 'request_key': requestKey,
      });

  String remedy(Object failure) => switch (failure) {
        ApiFailure(code: 'personality_model_required') =>
          uiText("Для пробы нужна языковая модель. Выберите её для основного чата в настройках моделей."),
        ApiFailure(code: 'personality_model_unavailable') =>
          uiText("Основная модель недоступна. Проверьте её подключение и повторите пробу."),
        ApiFailure(code: 'preview_in_progress' || 'in_progress') =>
          uiText("Модель ещё готовит ответ. Повторите пробу через несколько секунд."),
        ApiFailure(code: 'personality_messages_invalid') =>
          uiText("Сервер отклонил пробный диалог. Начните новый пример или сократите сообщение."),
        ApiFailure(code: 'personality_style_invalid') =>
          uiText("Сервер отклонил настройки характера. Проверьте выбранные значения."),
        ApiFailure(status: 404) =>
          uiText("Для настройки характера обновите Apogeus на сервере."),
        ApiFailure(status: 401 || 403) =>
          uiText("Сессия владельца недоступна. Войдите в приложение снова."),
        TimeoutException() => uiText("Ответ задерживается. Повторите попытку."),
        _ =>
          uiText("Не удалось получить ответ от Apogeus. Проверьте подключение и повторите попытку."),
      };

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final current = parseStyle(await widget.api.get('owner/personality'));
      if (current == null) throw const FormatException('style');
      if (const ['ты', 'вы'].contains(widget.initialAddress)) {
        current['address'] = widget.initialAddress;
      }
      if (mounted) setState(() => style = current);
    } catch (e) {
      if (mounted) setState(() => error = remedy(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void setKnob(String key, Object value) {
    if (style![key] == value) return;
    setState(() {
      style = {...style!, key: value};
      if (input.text.isEmpty && messages.isNotEmpty) {
        input.text = messages.first['text'];
      }
      messages = [];
      revision++;
      sending = false;
      error = requestKey = null;
    });
    checkpoint();
  }

  void editInput() {
    setState(() {
      requestKey = null;
      error = null;
    });
    checkpoint();
  }

  void newExample(String prompt) {
    messages = [];
    input.value = TextEditingValue(
        text: prompt,
        selection: TextSelection.collapsed(offset: prompt.length));
    editInput();
  }

  Future<void> preview() async {
    final prompt = input.text.trim();
    if (sending || saving || prompt.isEmpty || prompt.runes.length > 2000) {
      return;
    }
    final question = {'role': 'user', 'text': prompt};
    final request = [
      ...messages.skip(messages.length > 14 ? messages.length - 14 : 0),
      question
    ];
    var length = request.fold<int>(
        0, (n, row) => n + (row['text'] as String).runes.length);
    while (length > 12000) {
      length -= (request[0]['text'] as String).runes.length +
          (request[1]['text'] as String).runes.length;
      request.removeRange(0, 2);
    }
    final token = ++revision;
    setState(() {
      sending = true;
      error = null;
      requestKey ??= widget.api.key();
    });
    checkpoint();
    try {
      final response = await widget.api.write(
          'owner/personality/preview', {'style': style, 'messages': request},
          id: requestKey);
      if (!mounted || token != revision) return;
      final text = response['text'];
      if (text is! String || text.trim().isEmpty || text.runes.length > 2000) {
        throw const FormatException('preview');
      }
      setState(() {
        messages = [
          ...messages,
          question,
          {'role': 'assistant', 'text': text}
        ];
        input.clear();
        requestKey = null;
      });
      checkpoint();
    } catch (e) {
      if (mounted && token == revision) {
        setState(() {
          // A lost response can be replayed with the original idempotency key.
          if (e is FormatException ||
              (e is ApiFailure &&
                  e.code != 'preview_in_progress' &&
                  (!e.transient ||
                      const {
                        'personality_model_required',
                        'personality_model_unavailable'
                      }.contains(e.code)))) {
            requestKey = null;
          }
          error = remedy(e);
        });
        checkpoint();
      }
    } finally {
      if (mounted && token == revision) setState(() => sending = false);
    }
  }

  Future<void> apply() async {
    if (saving || sending) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.api.write('owner/personality', style!, method: 'PATCH');
      if (mounted) {
        widget.onApplied?.call(style!);
        widget.onContinue();
      }
    } catch (e) {
      if (mounted) setState(() => error = remedy(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget slider(String key, String title, List<String> options) {
    final value = style![key] as int;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${uiText(title)} · ${uiText(options[value])}'),
      Semantics(
          label: uiText(title),
          child: Slider(
            value: value.toDouble(),
            max: (options.length - 1).toDouble(),
            divisions: options.length - 1,
            semanticFormatterCallback: (v) => uiText(options[v.round()]),
            onChanged: saving ? null : (v) => setKnob(key, v.round()),
          )),
    ]);
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (style != null) ...[
            Text(uiText("Форма обращения"),
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Align(
                alignment: Alignment.centerLeft,
                child: SegmentedButton<String>(
                  expandedInsets: EdgeInsets.zero,
                  style: SegmentedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6))),
                  segments:  [
                    ButtonSegment(value: 'ты', label: Text(uiText("На ты"))),
                    ButtonSegment(value: 'вы', label: Text(uiText("На вы")))
                  ],
                  selected: {style!['address']},
                  onSelectionChanged:
                      saving ? null : (v) => setKnob('address', v.single),
                )),
            const SizedBox(height: 12),
            if (style!.containsKey('directness'))
              slider('directness', 'Прямота', const ['Мягко', 'Умеренно', 'Прямо']),
            slider('humor', 'Юмор', _humor),
            slider('verbosity', 'Подробность', _verbosity),
            const SizedBox(height: 12),
            Text(uiText("Пробный диалог"),
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
             Text(
                uiText("Задайте свой вопрос или выберите пример. Новый пример и смена стиля начинают диалог сначала.")),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final example in _examples.entries)
                ActionChip(
                    label: Text(uiText(example.key)),
                    onPressed: sending || saving
                        ? null
                        : () => newExample(uiText(example.value))),
              if (messages.isNotEmpty)
                TextButton(
                    onPressed: sending || saving ? null : () => newExample(''),
                    child: Text(uiText("Начать заново"))),
            ]),
            const SizedBox(height: 16),
            for (final row in messages)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            row['role'] == 'user' ? uiText("Вы") : widget.assistantName,
                            style: Theme.of(context).textTheme.labelMedium),
                        SelectableText(row['text']),
                      ])),
            if (messages.isNotEmpty) const SizedBox(height: 12),
            TextField(
                controller: input,
                enabled: !saving && !sending,
                minLines: 1,
                maxLines: 4,
                decoration: InputDecoration(
                    labelText: messages.isEmpty
                        ? uiText("Вопрос для пробы")
                        : uiText("Продолжить диалог"),
                    errorText: input.text.trim().runes.length > 2000
                        ? uiText("Сократите сообщение до 2000 символов.")
                        : null),
                onChanged: (_) => editInput()),
            const SizedBox(height: 12),
            Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                    onPressed: sending ||
                            saving ||
                            input.text.trim().isEmpty ||
                            input.text.trim().runes.length > 2000
                        ? null
                        : preview,
                    child: Text(uiText("Отправить на пробу")))),
          ],
          if (sending || saving || loading)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator()),
          if (error != null)
            Text(error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (style != null)
            const Divider(height: 32)
          else if (error != null)
            const SizedBox(height: 12),
          OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: 12,
              overflowSpacing: 8,
              children: [
                if (style != null)
                  FilledButton(
                      onPressed: saving || sending ? null : apply,
                      child: Text(uiText("Применить характер")))
                else if (!loading)
                  OutlinedButton(
                      onPressed: load, child: Text(uiText("Повторить загрузку"))),
                TextButton(
                    onPressed: saving ? null : widget.onContinue,
                    child: Text(uiText("Пропустить шаг"))),
              ]),
        ],
      );
}
