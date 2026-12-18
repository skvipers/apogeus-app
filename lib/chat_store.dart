import 'dart:convert';
import 'dart:io';
import 'chat_api.dart';
import 'session_key.dart';

String? slashCommand(Object? text) {
  if (text is! String) return null;
  final command = text.trim();
  return RegExp(r'^/[^/\s]').hasMatch(command) ? command : null;
}

enum GuideOutcome { heard, skipped }
typedef GuideProgress = ({bool heard, bool skipped});

/// Rows are in descending sequence order, as in the chat timeline.
bool awaitingChatReply(Iterable<dynamic> rows) {
  final answered = <String>{};
  for (final row in rows) {
    final parent = row['reply_to'];
    if (row['role'] == 'assistant' && parent is String &&
        (row['status'] != 'streaming' || (row['text'] as String? ?? '').isNotEmpty)) {
      answered.add(parent);
    }
    if (row['role'] == 'owner' && row['origin'] == 'app') {
      return row['status'] == 'accepted' && !answered.contains(row['id']);
    }
  }
  return false;
}

/// One file per API endpoint. Each session keeps its own history and FIFO.
class ChatStore {
  ChatStore(Directory directory, Uri endpoint)
      : file = File.fromUri(directory.uri.resolve(
            'chat-${base64Url.encode(utf8.encode(endpoint.toString()))}.json')) {
    directory.createSync(recursive: true);
    lock = File('${file.path}.lock').openSync(mode: FileMode.append);
    try {
      lock.lockSync(FileLock.exclusive);
      if (file.existsSync()) {
        root = jsonDecode(file.readAsStringSync()) as Json;
      }
    } catch (_) {
      lock.closeSync();
      rethrow;
    }
  }
  late final RandomAccessFile lock;
  void close() => lock.closeSync();
  final File file;
  Json root = {'active': null, 'sessions': <String, dynamic>{}};
  String? get active => root['active'];
  Json? get current => root['sessions'][active];

  // Commit a complete checkpoint before exposing the new state to the UI.
  void change(void Function(Json root) edit) {
    final next = jsonDecode(jsonEncode(root)) as Json;
    edit(next);
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(next), flush: true);
    tmp.renameSync(file.path);
    root = next;
  }

  void select(Json session) {
    final id = chatSessionKey(session);
    change((r) {
      r['active'] = id;
      final s = r['sessions'][id] ??= {
        'cursor': null,
        'messages': {},
        'actions': {},
        'queue': {},
        'name': session['assistant_name']
      };
      s['session'] = session;
    });
  }

  void edit(void Function(Json s) update) =>
      change((r) => update(r['sessions'][active]));

  GuideProgress guideProgress(String messageId, int index, Map step) {
    final saved = current?['musicGuides']?[messageId];
    // Older clients saved the last revealed index of their sequential guide.
    if (saved is int) return (heard: index <= saved, skipped: false);
    final entry = saved is Map ? saved['$index'] : null;
    if (entry is! Map || entry['query'] != step['query']) {
      return (heard: false, skipped: false);
    }
    return (
      heard: entry.containsKey('comment') && entry['comment'] == step['comment'],
      skipped: entry['skipped'] == true,
    );
  }

  bool recordGuideOutcome(
      String messageId, int index, Map playedStep, GuideOutcome outcome) {
    final cards = current?['messages']?[messageId]?['cards'];
    if (cards is! List) return false;
    final card = cards.whereType<Map>().where((c) => c['type'] == 'music_player').firstOrNull;
    final steps = card?['guide'];
    if (steps is! List || index < 0 || index >= steps.length) return false;
    final step = steps[index];
    if (step is! Map || step['query'] != playedStep['query'] ||
        step['comment'] != playedStep['comment']) return false;
    final previous = guideProgress(messageId, index, step);
    final next = (heard: previous.heard || outcome == GuideOutcome.heard,
                  skipped: outcome == GuideOutcome.skipped);
    if (previous == next) return false;

    edit((s) {
      final guides = s['musicGuides'] ??= <String, dynamic>{};
      final saved = guides[messageId];
      final entries = saved is Map ? saved : <String, dynamic>{};
      if (saved is int) {
        for (var i = 0; i <= saved && i < steps.length; i++) {
          final old = steps[i];
          if (old is Map) {
            entries['$i'] = {'query': old['query'], 'comment': old['comment']};
          }
        }
      }
      entries['$index'] = {
        'query': step['query'],
        if (next.heard) 'comment': step['comment'],
        if (next.skipped) 'skipped': true,
      };
      guides[messageId] = entries;
    });
    return true;
  }

  static void accept(Json s, Json message, {bool replace = true}) {
    final messages = s['messages'] as Json;
    final previous = messages[message['id']];
    // An HTTP acknowledgement and WebSocket replay can arrive in either order.
    // A card revision is monotonic for the lifetime of its parent message.
    if (previous is Map && previous['cards'] is List) {
      for (final old in (previous['cards'] as List).whereType<Map>()) {
        if (old['type'] != 'interactive' || old['revision'] is! int) continue;
        final next = (message['cards'] as List?)?.whereType<Map>().where(
          (c) => c['type'] == 'interactive' && c['id'] == old['id']).firstOrNull;
        if (next == null || next['revision'] is! int || next['revision'] < old['revision']) return;
      }
    }
    if (replace || !messages.containsKey(message['id'])) {
      messages[message['id']] = message;
      if (message['role'] == 'assistant') {
        for (final pin in (s['pins'] as Json?)?.values.whereType<Json>() ?? const <Json>[]) {
          if (pin['message'] != message['id']) continue;
          final old = pin['card'];
          for (final card in (message['cards'] as List? ?? const []).whereType<Map>()) {
            if (card['type'] == 'interactive' && card['id'] == old['id'] &&
                card['revision'] is int && card['revision'] >= old['revision']) {
              pin['card'] = card;
            }
          }
        }
      }
    }
    final key = message['client_key'];
    if (message['role'] == 'owner' && key != null) s['queue'].remove(key);
  }

  void snapshot(Json snap) => edit((s) {
        s['cursor'] = snap['cursor'];
        s['before'] = snap['next_before'];
        s['name'] = snap['settings']['effective_assistant_name'];
        s['messages'] = <String, dynamic>{};
        s['actions'] = <String, dynamic>{for (final a in snap['actions']) a['id']: a};
        for (final m in snap['messages']) {
          accept(s, m);
        }
      });

  void event(Json e) => edit((s) {
        if (e['cursor'] == s['cursor']) return;
        final data = e['data'];
        switch (e['type']) {
          case 'message.created':
          case 'message.updated':
            accept(s, data);
            break;
          case 'message.delta':
            final partial = s['messages'][data['id']];
            if (partial != null && partial['status'] == 'streaming') {
              partial['text'] = (partial['text'] as String) + (data['delta'] as String);
            }
            break;
          case 'action.updated':
            s['actions'][data['id']] = data;
            break;
          case 'modules.updated':
            if (s['session'] is Map) s['session']['commands'] = data['commands'];
            break;
          case 'settings.updated':
            s['name'] = data['effective_assistant_name'];
            break;
        }
        s['cursor'] = e['cursor'];
      });
  void enqueue(String key, String path, Json body, String method,
          List<Json> attachments) =>
      edit((s) {
        s['queue'][key] = {
          'path': path,
          'method': method,
          'body': body,
          'attachments': attachments,
          'firstAttempt': null
        };
        if (slashCommand(body['text']) case final command?
            when path == 'messages') {
          final history = (s['command_history'] as List?) ?? const [];
          s['command_history'] = [
            command,
            ...history.where((entry) => entry != command).take(49),
          ];
        }
      });
}
