import 'ui_strings.dart';
import 'package:flutter/material.dart';
import 'chat_api.dart';
import 'first_contact_preferences.dart';

const _modes = [
  ('quiet', 'По запросу', 'Отвечаю, когда ко мне обращаются.'),
  ('balanced', 'Умеренная инициатива', 'Напоминаю и изредка предлагаю идеи.'),
  (
    'active',
    'Активный помощник',
    'Регулярно анализирую доступные данные и предлагаю следующий шаг.'
  ),
];

class FirstContactRoutine extends StatelessWidget {
  const FirstContactRoutine(
      {super.key,
      required this.api,
      required this.draft,
      required this.onDraft,
      this.onSaving,
      this.onSkip,
      required this.onComplete});
  final ChatApi api;
  final Json draft;
  final ValueChanged<Json> onDraft, onComplete;
  final ValueChanged<bool>? onSaving;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) => FirstContactPreferences(
      api: api,
      section: 'routine',
      draft: draft,
      onDraft: onDraft,
      onComplete: onComplete,
      onSaving: onSaving,
      onSkip: onSkip,
      fields: (context, fields, change) => [
            for (final (key, label, caption) in _modes)
              RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  title: Text(uiText(label)),
                  subtitle: Text(uiText(caption)),
                  value: key,
                  groupValue: fields['initiative_mode'],
                  onChanged: (v) {
                    if (v != null) change('initiative_mode', v);
                  }),
            const Divider(height: 32),
            FirstContactField(
                label: uiText("Тихие часы"),
                child: TextFormField(
                    key: const ValueKey('quiet_hours'),
                    initialValue: fields['quiet_hours'],
                    decoration: InputDecoration(
                        errorMaxLines: 3, helperText: uiText("Например, 22:00-08:00.")),
                    validator: (v) =>
                        RegExp(r'^([01]\d|2[0-3]):[0-5]\d-([01]\d|2[0-3]):[0-5]\d$')
                                .hasMatch(v ?? '')
                            ? null
                            : uiText("Введите время в формате ЧЧ:ММ-ЧЧ:ММ."),
                    onChanged: (v) => change('quiet_hours', v))),
            const SizedBox(height: 16),
            FirstContactField(
                label: uiText("Часовой пояс"),
                child: TextFormField(
                    key: const ValueKey('timezone'),
                    initialValue:
                        fields['timezone'] == 'local' ? '' : fields['timezone'],
                    decoration: InputDecoration(
                        hintText: uiText("Местный пояс сервера"),
                        helperMaxLines: 4,
                        helperText: fields['timezone'] == 'local'
                            ? uiText("Сейчас используется местный пояс сервера. Можно указать UTC+03:00 или название зоны.")
                            : uiText("Название зоны или смещение, например UTC+03:00.")),
                    onChanged: (v) => change(
                        'timezone', v.trim().isEmpty ? 'local' : v.trim()))),
          ]);
}
