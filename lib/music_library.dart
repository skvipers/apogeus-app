import 'ui_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'chat_api.dart';
import 'chat_store.dart';

class MusicLibrary extends ChangeNotifier {
  MusicLibrary(this.api, this.control, {this.enqueueTracks});
  final int? Function(List<Json>)? enqueueTracks;
  final Future<bool> Function(Map command) control;
  final receipts = <String, bool>{};
  bool handling = false;
  bool get output => store?.current?['musicOutput'] == true;
  final ChatApi api;
  static final attached = ValueNotifier<MusicLibrary?>(null);
  static MusicLibrary? get current => attached.value;
  ChatStore? store;
  WebSocket? socket;
  Timer? retry;
  int revision = 0;
  bool closed = false;
  (String, List<Object?>)? _status;
  String get status => _status == null ? '' : uiText(_status!.$1, _status!.$2);
  set status(String value) =>
      _status = value.isEmpty ? null : (value, const []);
  void _setStatus(String template, [List<Object?> args = const []]) =>
      _status = (template, args);
  List<Json> get folders => [
        for (final row in store?.current?['musicFolders'] ?? [])
          Map<String, dynamic>.from(row)
      ];

  List<Json> get favorites => [
        for (final row in store?.current?['musicFavorites'] ?? [])
          Map<String, dynamic>.from(row)
      ];
  bool liked(Json song) => favorites
      .any((f) => (f['id'] ?? f['local']) == (song['id'] ?? song['local']));
  void toggleFavorite(Json song) {
    if (store?.active == null) return;
    final songs = favorites;
    if (liked(song)) {
      songs.removeWhere(
          (f) => (f['id'] ?? f['local']) == (song['id'] ?? song['local']));
    } else {
      songs.add(Map.of(song));
    }
    store!.edit((s) => s['musicFavorites'] = songs);
    notifyListeners();
  }

  void attach(ChatStore? next) {
    store = next;
    if (next?.active != null) {
      attached.value = this;
    } else if (current == this) {
      attached.value = null;
    }
    refresh();
  }

  void refresh() {
    final generation = ++revision;
    retry?.cancel();
    socket?.close();
    socket = null;
    _status = null;
    if (!closed) notifyListeners();
    if (!closed && (folders.isNotEmpty || output)) {
      unawaited(_share(generation));
    }
  }

  Future<void> _share(int generation) async {
    WebSocket? ws;
    try {
      final files = <String, ({File file, String root})>{};
      final catalog = <Json>[];
      for (final folder in folders) {
        if (!await Directory(folder['path']).exists()) continue;
        await for (final entry in _folderTracks(folder)) {
          if (revision != generation) return;
          files[entry.key] = (file: entry.file, root: entry.root);
          catalog.add({
            'key': entry.key,
            'size': entry.size,
            'title': entry.track['title'],
            'album': entry.track['album']
          });
          if (catalog.length >= 2000) break;
        }
        if (catalog.length >= 2000) break;
      }
      if (revision != generation) return;
      await api.write('workspace/machines/announce',
          {'hostname': Platform.localHostname, 'os': Platform.operatingSystem});
      if (revision != generation) return;
      ws = await api
          .channelSocket('music/source', {'output': output ? '1' : '0'});
      if (revision != generation) return;
      socket = ws;
      ws.add(jsonEncode(catalog));
      await for (final message in ws) {
        if (revision != generation) break;
        final req = jsonDecode(message as String) as Map;
        if (req['ready'] == true) {
          _setStatus("Доступно треков: {0}", [req['count']]);
          notifyListeners();
          continue;
        }
        if (req['action'] is String && req['receipt'] is String) {
          final receipt = req['receipt'] as String;
          if (!output || handling) {
            ws.add(jsonEncode({'receipt': receipt, 'ok': false}));
            continue;
          }
          handling = true;
          final connection = ws;
          unawaited(() async {
            try {
              final ok = receipts[receipt] ?? await control(req);
              receipts[receipt] = ok;
              if (receipts.length > 80) receipts.remove(receipts.keys.first);
              if (generation == revision) {
                connection.add(jsonEncode({'receipt': receipt, 'ok': ok}));
              }
            } catch (_) {
              if (generation == revision) {
                connection.add(jsonEncode({'receipt': receipt, 'ok': false}));
              }
            } finally {
              handling = false;
            }
          }());
          continue;
        }
        final entry = files[req['key']],
            offset = req['offset'],
            length = req['length'];
        if (entry == null ||
            offset is! int ||
            offset < 0 ||
            length is! int ||
            length <= 0 ||
            length > 256 * 1024) break;
        final actual = await entry.file.resolveSymbolicLinks();
        if (!p.isWithin(entry.root, actual) ||
            !p.equals(actual, entry.file.path)) break;
        final handle = await File(actual).open();
        try {
          await handle.setPosition(offset);
          final bytes = await handle.read(length);
          if (revision != generation || bytes.length != length) break;
          ws.add(bytes);
        } finally {
          await handle.close();
        }
      }
    } catch (_) {
      // A disconnected source is re-announced with the same device identity.
    } finally {
      await ws?.close();
      if (revision == generation && !closed) {
        _setStatus("Папки недоступны. Повтор подключения через 30 с.");
        notifyListeners();
        retry = Timer(const Duration(seconds: 30), refresh);
      }
    }
  }

  Stream<({File file, String root, String key, int size, Json track})>
      _folderTracks(Json folder) async* {
    final root = await Directory(folder['path']).resolveSymbolicLinks();
    await for (final file
        in Directory(root).list(recursive: true, followLinks: false)) {
      if (file is! File ||
          !const {'.mp3', '.flac', '.ogg', '.wav'}
              .contains(p.extension(file.path).toLowerCase())) continue;
      final path = await file.resolveSymbolicLinks();
      if (!p.isWithin(root, path)) continue;
      final size = await file.length();
      if (size == 0 || size > 64 * 1024 * 1024) continue;
      yield (
        file: file,
        root: root,
        key: '${folder['id']}/${p.relative(path, from: root)}',
        size: size,
        track: <String, dynamic>{
          'local': path,
          'title': p.basenameWithoutExtension(path),
          'album': p.basename(p.dirname(path))
        }
      );
    }
  }

  /// The device chooses a directory locally. Only the media catalog is shared.
  Future<String?> pickFolder() async {
    final account = store?.active;
    if (account == null || closed) return null;
    final raw = Platform.isWindows
        ? await const MethodChannel('apogeus/files').invokeMethod<String>(
            'pickDirectory', {'dialogTitle': uiText("Музыкальная папка")})
        : await FilePicker.platform.getDirectoryPath();
    if (raw == null || store?.active != account || closed) return null;
    final dir = Directory(raw);
    if (!await dir.exists()) {
      throw FileSystemException(uiText("Папка недоступна"), raw);
    }
    // Verify that the app can list the selected directory before saving it.
    await dir.list(followLinks: false).isEmpty;
    final path = await dir.resolveSymbolicLinks();
    if (store?.active != account || closed) return null;
    if (!folders.any((f) => p.equals(f['path'], path))) {
      store!.edit((s) => s['musicFolders'] = [
            ...folders,
            {'id': api.key(), 'path': path}
          ]);
      refresh();
    }
    return path;
  }

  Future<void> settings(BuildContext context,
      {int? Function(List<Json>)? enqueue}) async {
    final account = store?.active;
    if (account == null) return;
    String? adding, feedback;
    List<Object?> args = [];
    final addToQueue = enqueue ?? enqueueTracks;
    Future<void> addFolder(
        BuildContext ctx, StateSetter update, Json folder) async {
      if (addToQueue == null || adding != null) return;
      update(() {
        adding = folder['id'];
        feedback = null;
      });
      try {
        final songs =
            await _folderTracks(folder).take(2000).map((e) => e.track).toList();
        if (!ctx.mounted ||
            closed ||
            account != store?.active ||
            !folders.any((f) => f['id'] == folder['id'])) return;
        songs.sort(
            (a, b) => (a['local'] as String).compareTo(b['local'] as String));
        final count = addToQueue(songs);
        feedback = switch (count) {
          null => "Для локальной очереди выберите «Моя музыка»",
          0 when songs.isEmpty => "В папке нет доступных треков",
          0 => "Треки уже в очереди",
          _ => "Добавлено в очередь: {0}",
        };
        args = [count];
      } on FileSystemException {
        feedback = "Не удалось прочитать папку";
        args = [];
      } finally {
        if (ctx.mounted) update(() => adding = null);
      }
    }

    await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => ListenableBuilder(
                listenable: Listenable.merge([this, uiLanguage]),
                builder: (_, __) => AlertDialog(
                        title:
                            Text(uiText("Музыкальные папки этого устройства")),
                        content: SizedBox(
                            width: 440,
                            child: SingleChildScrollView(
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                  SwitchListTile(
                                      title: Text(uiText(
                                          "Разрешить воспроизведение на этом устройстве")),
                                      value: output,
                                      onChanged: (value) {
                                        if (store?.active == account) {
                                          store!.edit(
                                              (s) => s['musicOutput'] = value);
                                          refresh();
                                        }
                                      }),
                                  Text(uiText(
                                      "Выбранные папки доступны вашему плееру на других устройствах, пока это приложение подключено.")),
                                  for (final folder in folders)
                                    ListTile(
                                        title: Text(p.basename(folder['path'])),
                                        subtitle: Text(folder['path']),
                                        trailing: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (addToQueue != null)
                                                IconButton(
                                                    tooltip: uiText(
                                                        "Добавить папку в очередь"),
                                                    icon: const Icon(
                                                        Icons.playlist_add),
                                                    onPressed: adding == null
                                                        ? () => addFolder(
                                                            ctx, update, folder)
                                                        : null),
                                              IconButton(
                                                  tooltip:
                                                      uiText("Отключить папку"),
                                                  icon: const Icon(Icons
                                                      .remove_circle_outline),
                                                  onPressed: () {
                                                    if (account !=
                                                        store?.active) return;
                                                    store!.edit((s) => s[
                                                            'musicFolders'] =
                                                        folders
                                                            .where((f) =>
                                                                f['id'] !=
                                                                folder['id'])
                                                            .toList());
                                                    refresh();
                                                  })
                                            ])),
                                  if (feedback != null)
                                    Semantics(
                                        liveRegion: true,
                                        child: Text(uiText(feedback!, args))),
                                  if (status.isNotEmpty) Text(status)
                                ]))),
                        actions: [
                          TextButton(
                              onPressed: refresh,
                              child: Text(uiText("Обновить"))),
                          TextButton(
                              onPressed: () async {
                                try {
                                  if (account == store?.active) {
                                    await pickFolder();
                                  }
                                } catch (_) {
                                  if (!closed) {
                                    _setStatus("Не удалось прочитать папку");
                                    notifyListeners();
                                  }
                                }
                              },
                              child: Text(uiText("Подключить папку"))),
                          TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: Text(uiText("Готово")))
                        ]))));
  }

  @override
  void dispose() {
    closed = true;
    revision++;
    retry?.cancel();
    socket?.close();
    if (current == this) attached.value = null;
    super.dispose();
  }
}
