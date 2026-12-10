import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'app_prefs.dart';
import 'chat_api.dart';

const plexSans = 'IBM Plex Sans';
const plexMono = 'IBM Plex Mono';
const plexMonoFallback = ['Noto Sans Mono'];

enum StatusTone {
  success, warning;

  ({Color bg, Color fg}) colors(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return (
      bg: dark ? const Color(0xff292a27) : const Color(0xffeee3cf),
      fg: switch (this) {
        success => dark ? const Color(0xff78c6a3) : const Color(0xff416447),
        warning => dark ? const Color(0xffe6a275) : const Color(0xff9b491c),
      },
    );
  }
}

class Appearance extends ValueNotifier<Map<String, dynamic>> {
  Appearance({AppPrefs? preferences})
      : _prefs = preferences ?? AppPrefs.current, super(_builtins['Domestic']!);
  static final current = Appearance();
  static const _builtins = <String, Json>{
    '': {},
    'Domestic': {'name': 'Domestic', 'mode': 'light'},
    'Midnight': {'name': 'Midnight', 'mode': 'dark'},
  };
  final AppPrefs _prefs;
  Map<String, Json?> _catalog = {..._builtins};
  Map<String, Json?> get catalog => Map.unmodifiable(_catalog);
  bool get syncEnabled => _prefs.syncTheme;
  bool _loading = false;
  bool _selecting = false;
  int _revision = 0;

  Future<void> restore() async {
    await _prefs.load();
    final theme = _prefs.deviceTheme;
    if (theme != null &&
        [theme['name'], theme['font'], theme['mode']].every((v) => v == null || v is String) &&
        [theme['dark'], theme['light']].every((v) => v == null || v is Map) &&
        [theme['radius'], theme['density']].every((v) => v == null || v is num)) {
      value = theme;
      _catalog[theme['name'] as String? ?? ''] = theme;
    }
  }

  Future<void> setSyncEnabled(ChatApi api, bool enabled) async {
    if (enabled == syncEnabled) return;
    _revision++;
    final saving = _prefs.saveAppearance(value, enabled);
    notifyListeners();
    await saving;
    if (enabled && syncEnabled) await sync(api);
  }

  Future<void> _apply(Json theme) async {
    if (jsonEncode(value) == jsonEncode(theme) && _prefs.deviceTheme != null) return;
    value = theme;
    await _prefs.saveAppearance(theme, syncEnabled);
  }

  Future<void> sync(ChatApi api) async {
    if (!syncEnabled || _loading || _selecting) return;
    final revision = _revision;
    _loading = true;
    try {
      final next = await api.get('appearance');
      if (syncEnabled && _revision == revision && api.sessionCurrent) await _apply(next);
    } catch (_) {
      // Retain the current appearance while offline or using an older server.
    } finally {
      _loading = false;
    }
  }

  Future<List<String>> themes(ChatApi api) async {
    final revision = _revision;
    try {
      final result = await api.get('appearance/themes');
      if (revision == _revision && api.sessionCurrent) {
        final active = Json.from(result['active'] as Map);
        final specs = result['themes'] as Map? ?? {};
        _catalog = {
          ..._builtins,
          if (value['name'] case final String name) name: value,
          if (active['name'] case final String name) name: active,
          for (final name in (result['names'] as List).whereType<String>())
            if (specs[name] case final Map spec) name: Json.from(spec)
            else if (syncEnabled && !_builtins.containsKey(name) && name != active['name']) name: null,
        };
        if (syncEnabled && !_selecting) await _apply(active);
      }
    } catch (_) {
      if (syncEnabled) rethrow;
    }
    return _catalog.keys.where((s) => s.isNotEmpty).toList();
  }

  Future<List<String>> select(ChatApi api, String name, {Json? preview}) async {
    final revision = ++_revision;
    _selecting = true;
    try {
      if (!syncEnabled) {
        final selected = preview ?? _catalog[name];
        if (selected == null) throw StateError('theme_not_found');
        _catalog[name] = selected;
        await _apply(selected);
        return _catalog.keys.where((s) => s.isNotEmpty).toList();
      }
      final result = await api.write('appearance/themes', {'name': name},
          method: 'PUT');
      if (syncEnabled && revision == _revision && api.sessionCurrent) {
        await _apply(Json.from(result['active'] as Map));
      }
      return List<String>.from(result['names'] as List);
    } finally {
      _selecting = false;
    }
  }

  ThemeMode get mode => switch (value['mode']) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  ThemeData build(Brightness brightness, {Map<String, dynamic>? preview}) {
    final value = preview ?? this.value;
    final colors = value[brightness.name] as Map? ?? {};
    Color? color(String key) {
      final hex = colors[key];
      if (hex is! String || !RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(hex)) {
        return null;
      }
      return Color(0xff000000 | int.parse(hex.substring(1), radix: 16));
    }

    Color contrasting(Color bg) =>
        bg.computeLuminance() > 0.179 ? Colors.black : Colors.white;
    final dark = brightness == Brightness.dark;
    final data = dark ? const Color(0xff81c5e8) : const Color(0xff285e78);
    final seed = color('seed') ?? data;
    final designPalette = seed == data;
    final accent = color('accent');
    final background = color('background') ??
        (designPalette ? Color(dark ? 0xff10151c : 0xffe5deca) : null);
    final surface = color('card') ??
        (designPalette ? Color(dark ? 0xff19232e : 0xfff1ecdf) : null);
    final controls =
        designPalette ? Color(dark ? 0xff60788a : 0xff817660) : null;
    final primary = accent ?? (designPalette ? data : null);
    final generated =
        ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
    final cs = generated.copyWith(
      primary: primary,
      onPrimary: primary == null ? null : contrasting(primary),
      surface: background,
      onSurface: color('text') ??
          (designPalette
              ? Color(dark ? 0xffe0e5e9 : 0xff30312d)
              : background == null
                  ? null
                  : contrasting(background)),
      onSurfaceVariant:
          designPalette ? Color(dark ? 0xffa5b5c2 : 0xff5e5b4e) : null,
      surfaceContainerLow: surface,
      surfaceContainer:
          designPalette ? Color(dark ? 0xff151d26 : 0xffd9d2bf) : null,
      surfaceContainerHigh:
          designPalette ? Color(dark ? 0xff23313d : 0xfff9f4e7) : null,
      secondaryContainer:
          designPalette ? Color(dark ? 0xff23313d : 0xfff9f4e7) : null,
      onSecondaryContainer:
          designPalette ? Color(dark ? 0xffe0e5e9 : 0xff30312d) : null,
      outline: controls,
      outlineVariant:
          designPalette ? Color(dark ? 0xff304251 : 0xffc7beaa) : null,
      error: designPalette ? Color(dark ? 0xfff29a98 : 0xffa43131) : null,
    );
    final action = accent != null && accent != data
        ? accent
        : designPalette
            ? const Color(0xffff7615)
            : cs.primary;
    final onAction = designPalette && action == const Color(0xffff7615)
        ? const Color(0xff26170e)
        : contrasting(action);
    final density =
        (value['density'] as num? ?? 0).toDouble().clamp(-3.0, 3.0).toDouble();
    final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
            (value['radius'] as num? ?? 6).toDouble().clamp(0, 32).toDouble()));
    final border = OutlineInputBorder(
      borderRadius: shape.borderRadius.resolve(TextDirection.ltr),
      borderSide: BorderSide(color: cs.outline),
    );
    final theme = ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      visualDensity: value.containsKey('density')
          ? VisualDensity(horizontal: density, vertical: density)
          : null,
      fontFamily: switch (value['font']) {
        'mono' => plexMono,
        'serif' => Platform.isWindows ? 'Georgia' : 'serif',
        _ => plexSans,
      },
      fontFamilyFallback:
          value['font'] == 'mono' ? plexMonoFallback : const ['Noto Sans'],
      iconTheme: IconThemeData(size: 20, color: cs.onSurfaceVariant),
      dividerTheme: DividerThemeData(thickness: 1, color: cs.outlineVariant),
      appBarTheme: AppBarTheme(
        backgroundColor: cs.surfaceContainerLow,
        scrolledUnderElevation: 0,
        elevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cs.surface,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: cs.primary, width: 2),
        ),
      ),
      cardTheme: CardTheme(
          elevation: 0,
          color: cs.surfaceContainerLow,
          shape: shape.copyWith(side: BorderSide(color: cs.outlineVariant))),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: shape,
          minimumSize: const Size(64, 40),
        ).copyWith(
          backgroundColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.disabled) ? null : action),
          foregroundColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.disabled) ? null : onAction),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: shape,
          minimumSize: const Size(64, 40),
        ),
      ),
      dialogTheme: DialogTheme(shape: shape),
    );
    TextStyle type(TextStyle? base, double size, double line,
        [FontWeight weight = FontWeight.w400]) {
      return (base ?? const TextStyle()).copyWith(
        fontSize: size,
        height: line / size,
        fontWeight: weight,
        letterSpacing: 0,
      );
    }

    final t = theme.textTheme;
    const semibold = FontWeight.w600;
    return theme.copyWith(
      textTheme: t.copyWith(
        headlineLarge: type(t.headlineLarge, 32, 40, semibold),
        headlineMedium: type(t.headlineMedium, 24, 32, semibold),
        headlineSmall: type(t.headlineSmall, 24, 32, semibold),
        titleLarge: type(t.titleLarge, 24, 32, semibold),
        titleMedium: type(t.titleMedium, 16, 24, semibold),
        titleSmall: type(t.titleSmall, 14, 20, semibold),
        bodyLarge: type(t.bodyLarge, 14, 20),
        bodyMedium: type(t.bodyMedium, 14, 20),
        bodySmall: type(t.bodySmall, 12, 16),
        labelLarge: type(t.labelLarge, 14, 20, semibold),
        labelMedium: type(t.labelMedium, 12, 16),
        labelSmall: type(t.labelSmall, 12, 16),
      ),
    );
  }
}
