import 'ui_strings.dart';
import 'package:flutter/material.dart';

import 'chat_api.dart';

class OnboardingProfile extends StatefulWidget {
  const OnboardingProfile(
      {super.key, required this.api, required this.onSaved, this.showName = true});
  final ChatApi api;
  final bool showName;
  final void Function(String firstAction, String name) onSaved;

  @override
  State<OnboardingProfile> createState() => _OnboardingProfileState();
}

class _OnboardingProfileState extends State<OnboardingProfile> {
  final name = TextEditingController();
  final birthday = TextEditingController();
  final about = TextEditingController();
  Json? initial;
  bool busy = true;
  bool conflict = false;
  String? error;
  String? dateError;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final values = await widget.api.get('owner/profile');
      if (!mounted) return;
      name.text = values['name'] as String? ?? '';
      birthday.text = values['birthday'] as String? ?? '';
      about.text = values['about'] as String? ?? '';
      initial = values;
      dateError = null;
      conflict = false;
    } catch (_) {
      error =
          uiText("Не удалось прочитать профиль. Проверьте подключение к вашему серверу.");
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String? normalizedBirthday(String raw) {
    if (raw.trim().isEmpty) return '';
    final match =
        RegExp(r'^(\d{1,2})\.(\d{1,2})(?:\.(\d{4}))?$').firstMatch(raw.trim());
    if (match == null) return null;
    final day = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final year = int.parse(match[3] ?? '2000');
    final parsed = DateTime.utc(year, month, day);
    if (year < 1 || parsed.month != month || parsed.day != day) return null;
    return [
      day.toString().padLeft(2, '0'),
      month.toString().padLeft(2, '0'),
      if (match[3] != null) match[3]
    ].join('.');
  }

  Future<void> save() async {
    final date = normalizedBirthday(birthday.text);
    setState(() => dateError = date == null
        ? uiText("Введите существующую дату: ДД.ММ или ДД.ММ.ГГГГ.")
        : null);
    if (date == null) return;
    final values = {
      if (widget.showName) 'name': name.text.trim(),
      'birthday': date,
      'about': about.text.trim()
    };
    final changes = Map.of(values)
      ..removeWhere((key, value) => value == (initial?[key] ?? ''));
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (changes.isNotEmpty) {
        await widget.api.write(
            'owner/profile', {'fields': changes, 'expected': initial},
            method: 'PATCH');
      }
      if (mounted) {
        widget.onSaved(
            about.text.trim().isEmpty
                ? ''
                : uiText("Предложи небольшой шаг на сегодня с учётом моих интересов. С чего начать?"),
            name.text.trim());
      }
    } catch (e) {
      conflict = e is ApiFailure && e.status == 409;
      error = conflict
          ? uiText("Профиль изменился на другом устройстве. Загрузите актуальные данные перед правкой.")
          : uiText("Профиль не сохранён. Проверьте подключение и повторите.");
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    name.dispose();
    birthday.dispose();
    about.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.showName) ...[
            Text(uiText("Как к вам обращаться?"),
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
          ],
          Text(uiText("Заполните только то, что хотите сохранить в памяти помощника.")),
          if (busy) const LinearProgressIndicator(),
          if (initial != null) ...[
            const SizedBox(height: 12),
            if (widget.showName) TextField(
                controller: name,
                enabled: !busy,
                maxLength: 80,
                decoration: InputDecoration(
                    labelText: uiText("Имя или обращение"), counterText: '')),
            const SizedBox(height: 10),
            TextField(
                controller: birthday,
                enabled: !busy,
                maxLength: 10,
                decoration: InputDecoration(
                    labelText: uiText("День рождения"),
                    hintText: uiText("ДД.ММ · год по желанию"),
                    counterText: '',
                    errorText: dateError)),
            const SizedBox(height: 10),
            TextField(
                controller: about,
                enabled: !busy,
                maxLength: 500,
                minLines: 1,
                maxLines: 4,
                decoration: InputDecoration(
                    labelText: uiText("Чем вы сейчас увлечены?"),
                    hintText: uiText("Например, учусь играть на гитаре"))),
          ],
          if (error != null)
            Text(error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (!busy)
            if (initial == null || conflict)
              OutlinedButton(
                  onPressed: load, child: Text(uiText("Загрузить профиль")))
            else
              FilledButton(onPressed: save, child: Text(widget.showName ? uiText("Продолжить") : uiText("Сохранить"))),
        ],
      );
}
