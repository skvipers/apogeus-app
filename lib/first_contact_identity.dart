import 'ui_strings.dart';
import 'package:flutter/material.dart';
import 'chat_api.dart';
import 'first_contact_preferences.dart';

class FirstContactIdentity extends StatelessWidget {
  const FirstContactIdentity(
      {super.key,
      required this.api,
      required this.draft,
      required this.onDraft,
      this.onSaving,
      this.onSkip,
      this.onPersonality,
      required this.onComplete});
  final ChatApi api;
  final Json draft;
  final ValueChanged<Json> onDraft, onComplete;
  final ValueChanged<bool>? onSaving;
  final VoidCallback? onSkip, onPersonality;

  @override
  Widget build(BuildContext context) => FirstContactPreferences(
      api: api,
      section: 'identity',
      draft: draft,
      onDraft: onDraft,
      onComplete: onComplete,
      onSaving: onSaving,
      onSkip: onSkip,
      fields: (context, fields, change) => [
            const SizedBox(height: 8),
            FirstContactField(
                label: fields['address'] == 'ты'
                    ? uiText("Как к тебе обращаться?")
                    : uiText("Как к вам обращаться?"),
                child: TextFormField(
                    initialValue: fields['owner_name'],
                    maxLength: 80,
                    decoration: InputDecoration(
                        counterText: '', hintText: uiText("Имя или обращение")),
                    onChanged: (v) => change('owner_name', v))),
            const SizedBox(height: 16),
            FirstContactField(
                label: uiText("Форма обращения"),
                child: SegmentedButton<String>(
                  expandedInsets: EdgeInsets.zero,
                  style: SegmentedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6))),
                  segments:  [
                    ButtonSegment(value: 'ты', label: Text(uiText("На ты"))),
                    ButtonSegment(value: 'вы', label: Text(uiText("На вы"))),
                  ],
                  selected: {fields['address']},
                  onSelectionChanged: (values) =>
                      change('address', values.single),
                )),
            const Divider(height: 36),
            FirstContactField(
                label: uiText("Имя помощника"),
                child: TextFormField(
                    initialValue: fields['assistant_name'],
                    maxLength: 80,
                    decoration: const InputDecoration(counterText: ''),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? uiText("Введите имя помощника.")
                        : null,
                    onChanged: (v) => change('assistant_name', v))),
            const SizedBox(height: 6),
            Text(uiText("По умолчанию — Omi. Имя можно изменить позже."),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
            if (onPersonality != null)
              TextButton(
                  onPressed: onPersonality,
                  child: Text(uiText("Настроить характер"))),
          ]);
}
