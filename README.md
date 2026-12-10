# Apogeus App (`apogeus_app`)

*Read this in other languages: [Русский](README.ru.md)*

**Cross-platform Flutter client for Apogeus (Windows & Android).** Connects to a self-hosted Apogeus Owner Channel directly via per-device owner token or through LocuGard.

> **Status: Beta.** Apogeus and its companion app are currently in **Beta** and under active development. **Projects** (`/pm`, `/api/v1/workspace*`) is an **early implementation** that still requires substantial work.

[Download for Windows or Android](https://github.com/skvipers/apogeus-app/releases) · [Set up the Apogeus server](https://github.com/skvipers/apogeus#quick-start)

## Connecting a Device

Select **Direct** on the sign-in screen. Open the gear in the upper-right corner to change the Apogeus server address. The default `http://127.0.0.1:8766` connects to a server on the same computer. On another computer or a phone, use the HTTPS address of the server. To test the address, select **Check server** in settings. Save the settings, paste the token from `secrets/owner-<id>.token`, and select **Connect**. The address is saved across restarts. The token stays in memory until sign-out or process exit.

For **LocuGard**, open the same settings and enter both HTTPS addresses: the Apogeus owner channel and the LocuGard identity service. Save, then pair or sign in. To return to connection settings after signing in, use **Sign out and switch connection**.

On first sign-in, the main chat checks model connectivity and offers **Let's get acquainted** or **Start without setup**. During onboarding, you can choose names and form of address, test the assistant's personality in a live preview, and configure initiative and quiet hours. The `/intro` command resumes an interrupted onboarding flow or reopens it later.

Once readiness checks pass, you can start chatting right away or pick a first task. Projects, notes, and music sources open on demand. In **Settings → Personality**, you can revisit the personality preview, update your routine, or add your birthday and interests. In **Settings → App**, you can generate a theme with AI and open the Operator Manual with the technical passport and first-launch record.

## Stage 3. Local Mock Server

From the project root (Python 3.9+):

```powershell
python -m pip install -r mock/requirements.txt
python mock/server.py --port 8765 --delay 0.3
```

API base URL: `http://127.0.0.1:8765/api/v1`. Open `GET /session` for the fixed owner session. Data is stored in process memory. HTTP and WebSocket on loopback are intended for local development; real authentication and TLS belong to integration.

All write requests require an `Idempotency-Key` header. To test `503` handling, send `X-Mock-Failure: before` (before write) or `after` (after write), then retry without that header using the original key. Assistant reply delay is configured in seconds. Sending `/approve` creates a confirmation card. `POST /mock/telegram` accepts the body of a regular owner message from Telegram. `POST /mock/restart` applies a saved assistant name without resetting test data. The event log retains 128 events to test snapshot recovery.

Verify HTTP and WebSocket behavior:

```powershell
python -m unittest mock.test_server
```

## Chatting with the Mock Server

After starting the mock server, run:

```powershell
flutter run -d windows --dart-define=APOGEUS_MOCK=true
```

For the Android emulator, run:

```powershell
flutter run --dart-define=APOGEUS_API=http://10.0.2.2:8765/api/v1/
```

The base URL must end with `/`. In debug builds, the chat connects on startup; the button next to the status indicator retries connection after a disconnect. Sending `/approve` in chat creates a confirmation card.

## Stage 5. Outbox and Chat Recovery

After the initial connection, chat history and the local outbox remain available offline and across app restarts. Pressing send queues text, a reply, or a message with an already uploaded attachment locally. New attachments upload once connectivity is available. Reactions and confirmation card decisions are persisted before the first send attempt. On a terminal error, the item remains visible in the queue with the failure reason.

The client automatically reconnects using the last saved cursor. The snapshot, history changes, and outbox are stored in the app data directory, scoped by API URL and owner session. Network errors are retried with exponential backoff up to 32 seconds; the server can request a longer pause via `Retry-After`. Confirmations and reactions are automatically retried for up to 24 hours from the first attempt.

Verify client recovery: `flutter test test/chat_reliability_test.dart`. Verify the server network contract: `python -m unittest mock.test_server`. Mock server data lives until the process stops; to test losing an HTTP response after a write, use the `after` failure mode described above.

## Stage 7. Running with Apogeus Core

The channel lives in `bridge` alongside the client. The `python -m bridge` entry point runs the standard Apogeus main loop and the HTTP/WebSocket server in a single process. For an instance with Telegram enabled, the same process serves both channels. Use a separate instance home for integration testing and keep one owning process per home directory.

From the app root in PowerShell (Python 3.11+):

```powershell
python -m pip install -r bridge/requirements.txt
$env:PYTHONPATH = '<path-to-apogeus-core>'
$env:APOGEUS_DEV_TOKEN = (python -c "import secrets; print(secrets.token_urlsafe(32))")
$coreProcess = Start-Process python -ArgumentList '-m','bridge','--home','.preview/stage7','--provider','echo' -PassThru -WindowStyle Hidden
flutter run -d windows --dart-define=APOGEUS_CORE=true --dart-define=APOGEUS_API=http://127.0.0.1:8766/api/v1/
```

To stop the background test process, run `Stop-Process -Id $coreProcess.Id`. To run in the foreground and stop cleanly with `Ctrl+C`, use `python -m bridge --home .preview/stage7 --provider echo`. The client in a separate terminal needs the same `APOGEUS_DEV_TOKEN` environment variable. For the Android emulator in debug builds, pass `http://10.0.2.2:8766/api/v1/` and supply the temporary `APOGEUS_DEV_TOKEN` via a local file with `--dart-define-from-file`. This token grants owner privileges — use it only with a test home directory. In Stage 8, it is replaced by a LocuGard session. The server binds to IPv4 loopback.

Send a message and wait for the `echo` reply, then open **Settings**. Changing the style updates the core `verbosity` setting. Changing the assistant name writes to `config/apogeus.toml` in the instance home and takes effect after restart. Before LocuGard integration, the Devices section shows a single local connection.

`data/state/owner_api.sqlite3` stores instance and conversation IDs, app history, attachments, the queue, the event log, and idempotent request results. On first launch, the channel imports previous owner and assistant messages from core history with `origin` set to `core`. If a crash occurs before processing starts, the message stays queued. If the process is interrupted mid-core call, the message is marked `failed` on restart so an action is not silently executed twice. In-memory confirmation requests held by the core expire on restart.

Run verification from the app root with `PYTHONPATH` set as above:

```powershell
python -m unittest bridge.test_channel mock.test_server
flutter test --no-pub
```

## Stage 10. Installation and Updates

Local release builds take their version from `pubspec.yaml`. Increment the build number for each new update.

On Windows starting with MSIX `0.1.0.4`, **Sign in with Windows Hello** opens owner chat and settings. Configure the Apogeus channel origin (for example `https://<host>:8766`) and LocuGard origin (for example `https://<host>:8443`) before sign-in. This setup requires local core release `v0.8.101-owner.1` or a descendant with `config/owner-channel.json` support; preserve this integration when updating the core.

Each PC has its own per-origin TPM key. On a new PC, prefer in-app pairing (**Connect via browser**), which stores the issued `device_id` scoped to the LocuGard origin in `connection.json`. For CLI enrollment or diagnostics, pass `-Origin https://<locugard-host>:8443` to `tools/locugard-windows.ps1` (for example `tools/locugard-windows.ps1 register -Origin https://<locugard-host>:8443 -EnrollmentId <id> -SecretFile <one-time-code-file>`). The app keeps tokens in process memory and refreshes them while running. **Sign out** closes the session.

When signing in through LocuGard `0.4.1`, the app signs a one-time challenge with the device key and requests a passkey for the same account via the Windows or Android system dialog. Android requires Android 9 or newer with a passkey provider. In `POST /auth/app/login/verify`, the app sends the device signature and the `passkey_assertion` object obtained from `passkey_options` in the server response. Canceling the dialog aborts the verification request.

**Configuring LocuGard for Android**

1. Release sources ship with an empty Digital Asset Links list (`[]`) so the app never blindly trusts arbitrary domains. Android `CredentialManager` requires a compile-time `asset_statements` resource matching the WebAuthn RP domain: pass `APOGEUS_LOCUGARD_ASSET_ORIGIN=https://<rp-host>` (or `-PapogeusLocugardAssetOrigin=https://<rp-host>`) when building the APK for your deployment.
2. Host [assetlinks.json for the release APK](docs/android/assetlinks.json) at `https://<rp-host>/.well-known/assetlinks.json`. The credential provider needs trusted HTTPS access on port 443 returning HTTP 200 with `application/json` and no redirects. Google also requires its verification service to be able to reach the file; for a private domain, verify reachability on the target device. Port 8443 typically serves the LocuGard API.
3. To verify `passkey_assertion` during app login, add the exact value `android:apk-key-hash:0fTb-8UUb_EKtugxqzDSmnBwpUgoBQGoI7XaVI9_fXI` to the server allowlist of origins for this RP and the Apogeus client. It is computed from the public signing certificate of APK `0.1.0.83`. You can verify a release certificate with `apksigner verify --print-certs <apk>`. Stock LocuGard `0.4.1` only accepts HTTPS origins on this path, so Android requires a LocuGard-side change.
4. Keep RP ID, one-time challenge, signature, user verification, and active account passkey checks intact. For browser sign-in, continue requiring an exact HTTPS origin. If the signing certificate changes, update Digital Asset Links and the server allowlist after verifying the new signature.

If the provider's verification service cannot resolve a private hostname, use an agreed RP domain with a publicly reachable Digital Asset Links file. Changing the RP ID requires users to register passkeys for the new domain.

Android documentation covers [Digital Asset Links setup](https://developer.android.com/identity/credential-manager/prerequisites) and [Android app origin verification](https://developer.android.com/identity/passkeys/create-passkeys).

**Windows x64.** On another PC, an administrator imports the public `Apogeus-publisher.cer` into the local machine's **Trusted People** store after verifying the thumbprint with the publisher. The user can then open the MSIX. Subsequent versions install over the previous one as long as the package name and publisher match.

**Android.** Open the APK on the device or run `adb install -r app-release.apk`. Updates require the same `applicationId` and signing key. Release builds enforce system TLS validation (`cleartextTrafficPermitted="false"`, with loopback `127.0.0.1`/`localhost`/`::1` allowed for direct local connections). For a self-hosted deployment with a private CA, install the CA in the OS trust store for browser sign-in and pass `--dart-define=APOGEUS_LOCAL_CA_PEM=...` at build time if the Android app transport needs to trust that specific CA. Verify that the hostname opens with trusted HTTPS on home Wi-Fi, and re-check with VPN enabled; if resolution fails over VPN, check local network access and VPN DNS settings.

### Building the release feed on Windows

Use an NTFS checkout, Flutter on `PATH` (or set `FLUTTER_ROOT` to the SDK), Python 3.11+, Visual Studio with C++ build tools, and the Windows SDK. For the APK, install Android SDK 35. Set `APOGEUS_CORE_ROOT` to a matching Apogeus server checkout so the MSIX can include the desktop executor.

The script reads `windows-thumbprint` from `%LOCALAPPDATA%\ApogeusSigning`. It must identify your code-signing certificate with its private key in `Cert:\CurrentUser\My`. Android signing uses `apogeus.p12` (alias `apogeus`) and `password.dpapi` in the same folder. Save the keystore password with PowerShell’s `ConvertFrom-SecureString` under the Windows profile that will build the release. Keep a secure backup of the keystore and its password.

From the app root, set the path and run the script. This example uses the version already recorded in `pubspec.yaml`.

```powershell
$env:APOGEUS_CORE_ROOT = (Resolve-Path '..\apogeus').Path
.\tools\release.ps1 -NoBump -Notes 'Beta release'
```

The script analyzes the app, runs the Flutter tests, signs the packages, and writes the local feed to `build/release-feed/` with `latest.json`, the MSIX, the public publisher certificate, and the APK. For a new build, omit `-NoBump` to increment the build number in `pubspec.yaml`. Use `-WindowsOnly` to produce a Windows-only manifest. To stage the feed elsewhere, pass `-PublishDir` with a dedicated local directory. The script keeps the five most recent packages per platform there by default (`-Keep`).

Building in the current checkout needs no staging setup. If you have a separate NTFS build copy, pass `-StageDir` with its path. Existing installations can continue using `.dart_tool/stage10-path`. An explicit `-StageDir .` selects the checkout when run from the app root.

For a LocuGard deployment with a private CA, `-LocuGardCaFile .\my-public-ca.cer` adds its public certificate to the feed as `locugard-local-ca.cer`. Add `-EmbedLocuGardCa` to pass the same certificate to the APK as `APOGEUS_LOCAL_CA_PEM` for Android LocuGard connections.

## License

Apogeus App is distributed under the [Apogeus Source-Available & Small Business License](LICENSE). The bundled fonts and libfvad retain their respective licenses. See the [font licenses](assets/fonts/) and the [libfvad license](native/vad/libfvad/LICENSE).
