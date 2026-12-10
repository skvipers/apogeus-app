import 'dart:async';
import 'dart:io';

import 'package:apogeus_app/app_prefs.dart';
import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ThemeServer extends ChatApi {
  @override
  bool get sessionCurrent => true;
  final mint = <String, dynamic>{
    'name': 'Mint',
    'mode': 'dark',
    'dark': {'seed': '#317764'}
  };
  Json active = {'name': 'Midnight', 'mode': 'dark'};
  int reads = 0, writes = 0;
  Completer<Json>? delayed;

  @override
  Future<Json> get(String path) async {
    reads++;
    if (path == 'appearance') return delayed?.future ?? Future.value(active);
    expect(path, 'appearance/themes');
    return {
      'active': active,
      'themes': {'Mint': mint},
      'names': ['Mint']
    };
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    expect((path, method), ('appearance/themes', 'PUT'));
    writes++;
    active =
        data['name'] == 'Mint' ? mint : {'name': 'Domestic', 'mode': 'light'};
    return {
      'active': active,
      'names': ['Domestic', 'Mint']
    };
  }
}

void main() {
  test('each device restores its palette before login and syncs only by choice',
      () async {
    final dir = await Directory.systemTemp.createTemp('apogeus-theme-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _ThemeServer();
    addTearDown(api.client.close);
    Future<Appearance> open(String device) async {
      final appearance = Appearance(
          preferences: AppPrefs(directory: Directory('${dir.path}/$device')));
      await appearance.restore();
      return appearance;
    }

    final phone = await open('phone'), laptop = await open('laptop');
    expect(phone.syncEnabled, isFalse);
    expect(phone.mode, ThemeMode.light);
    await phone.sync(api);
    expect(api.reads, 0);
    await phone.themes(api);
    expect(phone.value['name'], 'Domestic');
    await phone.select(api, 'Mint');
    await laptop.select(api, 'Midnight');
    expect(api.writes, 0);
    final reopened = await open('phone');
    expect(reopened.value, api.mint);
    expect(reopened.mode, ThemeMode.dark);
    expect((await open('laptop')).value['name'], 'Midnight');

    await reopened.setSyncEnabled(api, true);
    expect(reopened.value['name'], 'Midnight');
    expect((await open('phone')).syncEnabled, isTrue);
    await reopened.select(api, 'Domestic');
    expect((api.writes, api.active['name']), (1, 'Domestic'));
    expect((await open('phone')).mode, ThemeMode.light);
    await laptop.sync(api);
    expect(laptop.value['name'], 'Midnight');

    api.delayed = Completer<Json>();
    final pending = reopened.sync(api);
    await reopened.setSyncEnabled(api, false);
    await reopened.select(api, 'Midnight');
    api.delayed!.complete(api.mint);
    await pending;
    final local = await open('phone');
    expect(local.syncEnabled, isFalse);
    expect(local.value['name'], 'Midnight');
    expect(api.writes, 1);
  });
}
