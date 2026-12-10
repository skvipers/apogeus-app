import 'ui_strings.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'app_destination.dart';

enum SendShortcut {
  enter,
  ctrlEnter,
}

enum SplitSide {
  right,
  left,
  alternate,
}

enum KeyAction {
  none,
  send,
  insertNewline,
}

KeyAction resolveSendKeyAction({
  required KeyEvent event,
  required SendShortcut mode,
  required bool ctrlPressed,
  required bool shiftPressed,
  required bool altPressed,
}) {
  if (event is! KeyDownEvent) return KeyAction.none;
  final isEnter = event.logicalKey == LogicalKeyboardKey.enter ||
      event.logicalKey == LogicalKeyboardKey.numpadEnter;
  if (!isEnter || altPressed) return KeyAction.none;
  if (mode == SendShortcut.enter) {
    if (!ctrlPressed && !shiftPressed) return KeyAction.send;
    if (ctrlPressed) return KeyAction.insertNewline;
    return KeyAction.none;
  }
  if (ctrlPressed && !shiftPressed) return KeyAction.send;
  if (!ctrlPressed && !shiftPressed) return KeyAction.insertNewline;
  return KeyAction.none;
}

class AppPrefs extends ChangeNotifier {
  AppPrefs({this.directory});
  final Directory? directory;
  static final current = AppPrefs();
  Map<String, dynamic>? _deviceTheme;
  bool _syncTheme = false;
  Map<String, dynamic>? get deviceTheme => _deviceTheme;
  bool get syncTheme => _syncTheme;

  Future<void> saveAppearance(Map<String, dynamic> theme, bool sync) {
    _deviceTheme = Map.of(theme);
    _syncTheme = sync;
    return _save();
  }

  SendShortcut _sendShortcut = SendShortcut.enter;
  bool _splitLayout = true;
  SplitSide _splitSide = SplitSide.right;
  bool _showSystemNotes = true;
  final _hiddenCalendars = <String>{};
  List<AppDestination> _menuOrder = AppDestination.values.toList();
  Set<AppDestination> _hiddenDestinations = {};
  bool _loaded = false;

  Future<void> setLanguage(String value, [Directory? dir]) async {
    if (!const {'ru', 'en'}.contains(value) || uiLanguage.value == value) {
      return;
    }
    uiLanguage.value = value;
    notifyListeners();
    await _save(dir);
  }

  SendShortcut get sendShortcut => _sendShortcut;
  bool get splitLayout => _splitLayout;
  SplitSide get splitSide => _splitSide;
  bool get showSystemNotes => _showSystemNotes;
  bool showsCalendar(String id) => !_hiddenCalendars.contains(id);
  List<AppDestination> get menuOrder => List.unmodifiable(_menuOrder);
  List<AppDestination> get visibleDestinations =>
      _menuOrder.where(showsDestination).toList();
  bool showsDestination(AppDestination item) =>
      !_hiddenDestinations.contains(item);

  void _loadMenu(Object? order, Object? hidden) {
    _menuOrder = {
      ...AppDestination.parseList(order),
      ...AppDestination.values,
    }.toList();
    _hiddenDestinations =
        AppDestination.parseList(hidden).where((item) => item.canHide).toSet();
  }

  Future<File> _file([Directory? dir]) async {
    final root = dir ?? directory ?? await getApplicationSupportDirectory();
    return File('${root.path}${Platform.pathSeparator}client_prefs.json');
  }

  Future<void> load([Directory? dir]) async {
    if (_loaded && dir == null) return;
    try {
      final f = await _file(dir);
      if (await f.exists()) {
        final raw = jsonDecode(await f.readAsString());
        if (raw is Map) {
          _syncTheme = raw['sync_theme'] == true;
          if (raw['device_theme'] case final Map theme) {
            _deviceTheme = Map<String, dynamic>.from(theme);
          }
          uiLanguage.value = raw['language'] == 'en' ? 'en' : 'ru';
          _sendShortcut = raw['send_shortcut'] == 'ctrl_enter'
              ? SendShortcut.ctrlEnter
              : SendShortcut.enter;
          if (raw['split_layout'] is bool) {
            _splitLayout = raw['split_layout'] as bool;
          }
          _splitSide = switch (raw['split_side']) {
            'left' => SplitSide.left,
            'alternate' => SplitSide.alternate,
            _ => SplitSide.right,
          };
          if (raw['show_system_notes'] is bool) {
            _showSystemNotes = raw['show_system_notes'] as bool;
          }
          if (raw['hidden_calendars'] case final List calendars) {
            _hiddenCalendars
              ..clear()
              ..addAll(calendars.whereType<String>());
          }
          _loadMenu(raw['menu_order'], raw['hidden_destinations']);
        }
      }
    } catch (_) {
      // Keep default preferences if storage is unavailable.
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _pendingSave = Future<void>.value();

  Future<void> _save([Directory? dir]) =>
      _pendingSave = _pendingSave.then((_) => _writePrefs(dir));

  Future<void> _writePrefs(Directory? dir) async {
    try {
      final f = await _file(dir);
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode({
        'sync_theme': syncTheme,
        if (deviceTheme != null) 'device_theme': deviceTheme,
        'language': uiLanguage.value,
        'send_shortcut':
            _sendShortcut == SendShortcut.ctrlEnter ? 'ctrl_enter' : 'enter',
        'split_layout': _splitLayout,
        'split_side': switch (_splitSide) {
          SplitSide.left => 'left',
          SplitSide.alternate => 'alternate',
          SplitSide.right => 'right',
        },
        'show_system_notes': _showSystemNotes,
        'hidden_calendars': _hiddenCalendars.toList(),
        'menu_order': _menuOrder.map((item) => item.name).toList(),
        'hidden_destinations':
            _hiddenDestinations.map((item) => item.name).toList(),
      }));
    } catch (_) {
      // Preferences remain active in memory for this session.
    }
  }

  Future<void> setCalendarVisible(String id, bool visible) async {
    if (visible) {
      _hiddenCalendars.remove(id);
    } else {
      _hiddenCalendars.add(id);
    }
    notifyListeners();
    await _save();
  }

  Future<void> moveDestination(AppDestination item, int offset,
      [Directory? dir]) async {
    final from = _menuOrder.indexOf(item);
    final to = from + offset;
    if (to < 0 || to >= _menuOrder.length || from == to) return;
    _menuOrder.removeAt(from);
    _menuOrder.insert(to, item);
    notifyListeners();
    await _save(dir);
  }

  Future<void> setDestinationVisible(AppDestination item, bool visible,
      [Directory? dir]) async {
    if (visible) {
      if (!_hiddenDestinations.remove(item)) return;
    } else {
      if (!item.canHide || !_hiddenDestinations.add(item)) return;
    }
    notifyListeners();
    await _save(dir);
  }

  Future<void> resetMenu([Directory? dir]) async {
    _loadMenu(null, null);
    notifyListeners();
    await _save(dir);
  }

  Future<void> setSendShortcut(SendShortcut value, [Directory? dir]) async {
    if (_sendShortcut == value && _loaded) return;
    _sendShortcut = value;
    _loaded = true;
    notifyListeners();
    await _save(dir);
  }

  Future<void> setSplitLayout(bool value, [Directory? dir]) async {
    if (_splitLayout == value && _loaded) return;
    _splitLayout = value;
    _loaded = true;
    notifyListeners();
    await _save(dir);
  }

  Future<void> setSplitSide(SplitSide value, [Directory? dir]) async {
    if (_splitSide == value && _loaded) return;
    _splitSide = value;
    _loaded = true;
    notifyListeners();
    await _save(dir);
  }

  Future<void> setShowSystemNotes(bool value, [Directory? dir]) async {
    if (_showSystemNotes == value && _loaded) return;
    _showSystemNotes = value;
    _loaded = true;
    notifyListeners();
    await _save(dir);
  }
}

class LanguagePicker extends StatelessWidget {
  const LanguagePicker({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: uiLanguage,
        builder: (context, language, _) => DropdownButtonFormField<String>(
          decoration: InputDecoration(
            labelText: uiText('Язык интерфейса'),
            prefixIcon: const Icon(Icons.language),
          ),
          isExpanded: true,
          dropdownColor: Theme.of(context).colorScheme.surfaceContainerHigh,
          value: language,
          items: const [
            DropdownMenuItem(value: 'ru', child: Text('Русский')),
            DropdownMenuItem(value: 'en', child: Text('English')),
          ],
          onChanged: (value) {
            if (value != null) AppPrefs.current.setLanguage(value);
          },
        ),
      );
}
