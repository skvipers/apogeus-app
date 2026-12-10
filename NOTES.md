# Local Notes for Future Work

## Batched and Streamlined Android APK Updates

To hit Google Play Protect checks less often during frequent releases:

1. **Separate release channels in `latest.json` and `tools/release.ps1`:**
   - Track independent build numbers for `windows` and `android`.
   - When running `tools/release.ps1 -WindowsOnly`, preserve the existing `artifacts.android` section in `latest.json` so the APK does not disappear from the releases page.
   - Build Android APKs less frequently, batching accumulated changes.
2. **In-app APK updates without a browser:**
   - Download the APK inside the app with progress reporting (similar to Windows MSIX in `lib/updater.dart`) and launch the system installer directly via `FileProvider` + `REQUEST_INSTALL_PACKAGES`.
3. **Server-Driven UI / WebView:**
   - Move cards (`cards`), module configs (`config:<id>`), and rapidly changing screens to the Apogeus core server side where possible so UI updates do not require rebuilding the APK.
4. **Optional — Code Push (Shorebird):**
   - Dart delta patches without reinstalling the APK or triggering Play Protect, noting the external cloud dependency (self-hosted is Enterprise-only).
