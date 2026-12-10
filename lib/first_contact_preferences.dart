import 'ui_strings.dart';
import 'package:flutter/material.dart';
import 'chat_api.dart';

typedef PreferenceFields = List<Widget> Function(
  BuildContext context,
  Json fields,
  void Function(String, String) change,
);

class FirstContactPreferences extends StatefulWidget {
  const FirstContactPreferences(
      {super.key,
      required this.api,
      required this.section,
      required this.draft,
      required this.onDraft,
      required this.onComplete,
      this.onSaving,
      this.onSkip,
      required this.fields});
  final ChatApi api;
  final String section;
  final Json draft;
  final ValueChanged<Json> onDraft, onComplete;
  final ValueChanged<bool>? onSaving;
  final VoidCallback? onSkip;
  final PreferenceFields fields;

  @override
  State<FirstContactPreferences> createState() =>
      _FirstContactPreferencesState();
}

class _FirstContactPreferencesState extends State<FirstContactPreferences> {
  Json? expected;
  late Json edits;
  String? error;
  bool busy = true;
  var form = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    edits = Json.from(widget.draft);
    load();
  }

  String get endpoint => 'owner/first-contact/${widget.section}';

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.api.get(endpoint);
      if (mounted) {
        setState(() {
          expected = Json.from(result)..remove('configured');
          form = GlobalKey<FormState>();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = uiText("Не удалось прочитать текущие настройки."));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void change(String key, String value) {
    setState(() => edits[key] = value);
    widget.onDraft(Json.from(edits));
  }

  Future<void> save() async {
    if (busy || !form.currentState!.validate()) return;
    widget.onSaving?.call(true);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.api.write(
          endpoint,
          {
            'expected': expected,
            'fields': {
              for (final k in expected!.keys) k: edits[k] ?? expected![k]
            }
          },
          method: 'PATCH');
      if (mounted) widget.onComplete(result);
    } catch (e) {
      if (!mounted) return;
      if (e is ApiFailure && e.code == 'preferences_changed') {
        await load();
        if (mounted && error == null) {
          setState(() => error =
              uiText("Настройки изменились. Проверьте поля и сохраните ещё раз."));
        }
      } else {
        setState(() => error = e is ApiFailure && e.code == 'timezone_invalid'
            ? uiText("Сервер не распознал часовой пояс. Введите UTC или смещение, например UTC+03:00.")
            : uiText("Не удалось сохранить. Проверьте подключение и повторите."));
      }
    } finally {
      if (mounted) {
        widget.onSaving?.call(false);
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = expected;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (busy)
        const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: LinearProgressIndicator()),
      if (snapshot != null)
        Form(
            key: form,
            child: AbsorbPointer(
                absorbing: busy,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: widget.fields(
                        context, {...snapshot, ...edits}, change)))),
      if (snapshot != null) const SizedBox(height: 16),
      if (error != null) ...[
        Text(error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 12),
      ],
      OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        spacing: 12,
        overflowSpacing: 8,
        children: [
          if (snapshot != null)
            FilledButton(
                onPressed: busy ? null : save,
                child: Text(widget.onSkip == null ? uiText("Сохранить") : uiText("Продолжить")))
          else if (!busy)
            TextButton(onPressed: load, child: Text(uiText("Повторить"))),
          if (widget.onSkip != null)
            TextButton(
                onPressed: widget.onSkip, child: Text(uiText("Пропустить шаг"))),
        ],
      ),
    ]);
  }
}

class FirstContactField extends StatelessWidget {
  const FirstContactField(
      {super.key, required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
              child:
                  Text(label, style: Theme.of(context).textTheme.titleSmall)),
          const SizedBox(height: 6),
          Semantics(label: label, child: child),
        ],
      );
}
