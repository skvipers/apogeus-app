# Apogeus app agent guide

This repository owns the Flutter client for Windows and Android. UI code lives in `lib/`, widget tests in `test/` and platform-specific code in `windows/` and `android/`. The Owner Channel and its wire contract live in [the server](https://github.com/skvipers/apogeus). Compare both ends when changing an API call.

Use the shared field styling in `lib/appearance.dart` for every input and selector. For dropdowns, use `DropdownButtonFormField` with `InputDecoration` and the active scheme's menu surface. Check label, fill, outline, keyboard focus and the expanded menu in Domestic Computing and Midnight Instrument at every affected entry point, including sign-in and settings. [UI acceptance guide](https://github.com/skvipers/apogeus/blob/main/docs/UI.md)

Preserve approved vector artwork, crop and motion timing when changing an existing visual. Compare the rendered widget with its reference at normal and high pixel density. The [Omi render test](test/omi_render_test.dart) checks the source frames and the pixels drawn by the production avatar. Update its reference only for an intentional artwork change.

Run `flutter analyze` and the affected widget tests. Record which parts of an owner workflow used a simulated API or need a real device in the shared [feature register](https://github.com/skvipers/apogeus/blob/main/docs/FEATURES.md).

For releases, `tools/release.ps1` builds both signed packages from one build number in `pubspec.yaml`. The output feed is `build/release-feed/`. [Signing and build instructions](README.md#building-the-release-feed-on-windows) · [Publishing and in-app rollout](https://github.com/skvipers/apogeus/blob/main/docs/RELEASES.md)
