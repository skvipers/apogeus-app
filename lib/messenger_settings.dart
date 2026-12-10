import 'ui_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'chat_api.dart';

class MessengerSettingsPanel extends StatefulWidget {
  const MessengerSettingsPanel({super.key, required this.api});
  final ChatApi api;

  @override
  State<MessengerSettingsPanel> createState() => _MessengerSettingsPanelState();
}

class _MessengerSettingsPanelState extends State<MessengerSettingsPanel> {
  final token = TextEditingController();
  final messageLink = TextEditingController();
  bool discord = false;
  String get channel => discord ? 'discord' : 'telegram';
  String get label => discord ? 'Discord' : 'Telegram';
  Json? status, pairing;
  bool busy = false;
  String? error;
  static const path = 'settings/messengers';

  @override
  void initState() {
    super.initState();
    run(load);
  }

  @override
  void dispose() {
    token.dispose();
    messageLink.dispose();
    super.dispose();
  }

  Future<void> load() async {
    status = await widget.api.get(path);
  }

  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await work();
    } on ApiFailure catch (e) {
      error = switch (e.code) {
        'invalid_bot_token' => discord
            ? uiText("Проверьте Bot Token в Discord Developer Portal.")
            : uiText("Проверьте токен бота в @BotFather."),
        'invalid_dm_link' =>
          uiText("Скопируйте ссылку именно на своё сообщение с кодом в личном чате с ботом."),
        'discord_unavailable' =>
          uiText("Не удалось связаться с Discord. Попробуйте позже."),
        'waiting_for_start' =>
          uiText("Пока нет подтверждения. Нажмите «Старт» в открытом чате и попробуйте ещё раз."),
        'pairing_expired' => uiText("Ссылка устарела. Начните подключение заново."),
        'delivery_account_mismatch' =>
          uiText("Очередь доставки привязана к другому боту или чату. Используйте прежнюю пару."),
        'telegram_unavailable' =>
          uiText("Telegram недоступен. Проверьте сеть и убедитесь, что бот свободен."),
        'channel_already_enabled' ||
        'another_messenger_enabled' =>
          uiText("Обновите статус. Для подключения должен быть свободен канал владельца."),
        _ =>
          uiText("Не удалось изменить или загрузить настройки. Проверьте соединение и версию сервера."),
      };
      if (e.code == 'pairing_expired') pairing = null;
    } catch (_) {
      error =
          uiText("Не удалось завершить действие. Проверьте соединение и повторите.");
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> change(String op) async {
    final result = await widget.api.write('$path/$channel/$op', {
      if (op == 'disable') 'confirmed': true else 'token': token.text.trim(),
      if (op == 'connect' && discord) 'link': messageLink.text.trim(),
      if (op == 'connect') 'code': pairing!['code'],
    });
    if (!mounted) return;
    if (op == 'begin') {
      pairing = result;
    } else {
      token.clear();
      pairing = null;
      status = result;
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = status?[discord ? 'discord_enabled' : 'enabled'] == true;
    final pending = discord
        ? enabled != (status?['active'] == 'discord')
        : status?['pending_restart'] == true;
    final active = status?['active'];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (status?.containsKey('discord_enabled') == true)
        SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Telegram')),
              ButtonSegment(value: true, label: Text('Discord'))
            ],
            selected: {
              discord
            },
            onSelectionChanged: busy
                ? null
                : (values) => setState(() {
                      discord = values.first;
                      token.clear();
                      messageLink.clear();
                      pairing = null;
                      error = null;
                    })),
      ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.send_outlined),
          title: Text(label),
          subtitle: Text(status == null
              ? uiText("Загрузка статуса…")
              : pending
                  ? (enabled
                      ? uiText("Включится после перезапуска службы")
                      : uiText("Отключится после перезапуска службы"))
                  : enabled
                      ? uiText("Канал включён")
                      : uiText("Не подключён")),
          trailing: IconButton(
              tooltip: uiText("Обновить статус"),
              onPressed: busy ? null : () => run(load),
              icon: const Icon(Icons.refresh))),
      if (pending)
         Text(
            uiText("Чтобы применить настройку, перезапустите службу. Под сторожем это можно сделать командой /restart в чате приложения.")),
      if (enabled)
        OutlinedButton(
            onPressed: busy ? null : () => run(() => change('disable')),
            child: Text(uiText("Отключить {0}", [label])))
      else if (status != null &&
          !pending &&
          (active != '' ||
              status?[discord ? 'enabled' : 'discord_enabled'] == true))
        Text(uiText("Сейчас используется другой мессенджер."))
      else if (status != null && !pending && pairing == null) ...[
        TextField(
            controller: token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
                labelText: uiText("Токен бота"),
                helperText: status?[
                            discord ? 'discord_has_token' : 'has_token'] ==
                        true
                    ? uiText("Оставьте пустым, чтобы использовать сохранённый токен.")
                    : discord
                        ? uiText("В Discord Developer Portal откройте приложение → Bot и скопируйте Bot Token.")
                        : uiText("Создайте бота в @BotFather и вставьте его токен."),
                helperMaxLines: 2)),
        const SizedBox(height: 12),
        FilledButton(
            onPressed: busy ? null : () => run(() => change('begin')),
            child: Text(uiText("Продолжить"))),
      ] else if (pairing != null) ...[
        if (discord) ...[
          Text(
              uiText("Добавьте бота {0} на свой сервер Discord, откройте его профиль и отправьте код личным сообщением.", [pairing!["bot"]])),
          TextButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                        final link = Uri.https(
                            'discord.com', '/oauth2/authorize', {
                          'client_id': pairing!['bot_id'],
                          'scope': 'bot',
                          'permissions': '0'
                        });
                        if (!await launchUrl(link,
                            mode: LaunchMode.externalApplication)) {
                          throw StateError('launch failed');
                        }
                      }),
              child: Text(uiText("Добавить бота в Discord"))),
          SelectableText(pairing!['code']),
          TextButton.icon(
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: pairing!['code'])),
              icon: const Icon(Icons.copy),
              label: Text(uiText("Скопировать код"))),
          TextField(
              controller: messageLink,
              decoration: InputDecoration(
                  labelText: uiText("Ссылка на сообщение с кодом"),
                  helperText:
                      uiText("В меню отправленного сообщения выберите «Копировать ссылку на сообщение»."),
                  helperMaxLines: 3)),
        ] else ...[
          Text(
              uiText("Откройте @{0} и нажмите «Старт» со своего аккаунта. Затем вернитесь сюда.", [pairing!["bot"]])),
          TextButton.icon(
              icon: const Icon(Icons.open_in_new),
              label: Text(uiText("Открыть Telegram")),
              onPressed: busy
                  ? null
                  : () => run(() async {
                        final link = Uri.https('t.me', '/${pairing!["bot"]}',
                            {'start': pairing!['code'] as String});
                        if (!await launchUrl(link,
                            mode: LaunchMode.externalApplication)) {
                          throw StateError('launch failed');
                        }
                      })),
        ],
        Wrap(spacing: 8, children: [
          FilledButton(
              onPressed: busy ? null : () => run(() => change('connect')),
              child: Text(uiText("Подключить"))),
          TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                        pairing = null;
                        error = null;
                      }),
              child: Text(uiText("Назад"))),
        ]),
      ],
      if (busy) const LinearProgressIndicator(),
      if (error != null)
        Text(error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ]);
  }
}
