# Apogeus — Development Stage Cheatsheet

## Conventions

**Reasoning level** — recommended reasoning level when scoping a task for a model:

- **Low** — local, reversible work: scaffolding, styles, simple components, resource renames, small fixes following an existing design.
- **Medium** — standard feature work under an agreed contract: screens, API client, forms, mock server, packaging, targeted scenario tests.
- **High** — architecture, security, migrations, compatibility, queues, synchronization, process integration, and end-to-end acceptance.

If a task spans multiple levels, use **high** for design, then split implementation into separate **medium** or **low** tasks.

**Interaction with Apogeus core:**

- **None** — can proceed autonomously in the app repository.
- **Contract** — interface or behavior must be agreed up front, but simultaneous core edits are not yet required.
- **Integration** — requires core changes or verification and coordination with parallel work.

## Stage 0. Naming Contract for the App

The **product** is called Apogeus. This is the name of the Windows window, Android app, and installer. The **assistant name** shown in the chat header, greeting, and settings comes from the instance configuration. The core defaults to `Omi` (in Latin script). The client displays the received string as-is, preserving the owner's chosen spelling.

**Core behavior as of November 23, 2026.** The name source is `contacts.assistant_name` in `config/apogeus.toml` inside the instance home directory. The core reads this setting on startup, uses it when introducing itself to contacts, and includes it in the system prompt (see `README.md`, `apogeus/config.py`, and `apogeus/personality.py` in the Apogeus core repository).

**Requirements for the API.** The core issues two stable, opaque identifiers to the client: `instance_id` identifies the Apogeus instance, and `assistant_id` identifies the assistant within it. The client binds assistant data to this pair. Identifiers persist across restarts, updates, and renames. For Stage 1 these are contract requirements; issuance and storage are defined in the core.

**Renaming.** The owner changes the display name via Settings. During integration, verify against an existing conversation: once applied, the chat and new introductions use the new name, the prompt includes the new name, both identifiers remain unchanged, and history, memory, and permissions remain intact. Previously saved messages keep their original text. Stage 1 specifies when the change takes effect and how the client learns about it given startup config loading.

## Main Sequence

| Stage | Deliverable | Reasoning | Apogeus |
|---|---|---|---|
| **0. Naming and boundaries** | Product — Apogeus, default assistant — `Omi`; stable `instance_id` / `assistant_id`; display-name rename rules | High | **Contract** |
| **1. UX and API v1** | [Screens and contract for the client and mock server](API-V1.md), including events, confirmations, and shared Telegram history | High | **Contract** |
| **2. Flutter skeleton** | Navigation, theme, responsive layout, API/auth/secure-storage interfaces | Low → Medium | None |
| **3. Mock server** | Development implementation of API v1: replies, delays, errors, reconnect, confirmations | Medium | None |
| **4. Chat UI** | Markdown/code, files, images, replies and reactions, history, statuses, confirmation cards | Medium | None |
| **5. Client reliability** | Outbox, idempotency, message ordering, event recovery, duplicate-free retries | High | **Contract** |
| **6. Owner settings** | Assistant name, style, memory, module and system status, device screens | Medium | **Contract** |
| **7. Real Apogeus API** | In-process Apogeus channel, shared memory and history, neutral `Reply`, queue and event bridge | High | **Integration** |
| **8. LocuGard** | Device enrollment, keys, sessions, rotation, revocation, TLS, integration with `Permissions` | High | **Integration** |
| **9. Streaming replies** | `message.delta` from provider with fallback to complete replies | High | **Integration** |
| **10. Windows and Android** | Signed MSIX/APK, installation, updates, LAN/VPN, CA trust on Android | Medium | None until final smoke test |
| **11. End-to-end stabilization** | Real Apogeus + LocuGard, security/compatibility/reconnect/no-duplicate tests | High | **Integration** |
| **12. Projects** | Dedicated design and implementation after core acceptance | High | **Integration, later** |

## Parallel Track: Apogeus Renaming and Architecture

This track can run concurrently with client stages 2–6.

| Task | Scope | Reasoning |
|---|---|---|
| **B0. Name map** | Where `Aethon`/`AETHON` appear; which names are user-facing, internal, filesystem, or compatibility-bound; what becomes Apogeus vs `Omi` | High |
| **B1. Product name** | User-facing resources, app and package names; legacy identifiers kept where needed for compatibility and migration | Medium |
| **B2. Configurable assistant name** | Defaults to `Omi`; flows into personality, system prompt, greetings, and contact introductions; existing user setting preserved | High |
| **B3. Channel independence** | Decouple general replies and events from Telegram; introduce neutral messages, actions, attachments, and outbox for the app | High |
| **B4. Server API** | Calls through a single core instance, conversation serialization, idempotency, cursored events, access restricted to permitted operations | High |
| **B5. Migration and rollback** | Preserve memory, history, permissions, and config; avoid rewriting data solely for a rename | High |
| **B6. Verification** | Existing tests plus new tests for naming, API, migration, retries, and rollback | Medium → High |

**Rule:** Do not combine a global rename and an architectural refactor into one oversized commit. Start with the name map, then land small, independent changes. The client must not depend on Apogeus Python module names or internal paths — only on the API contract.

## Parallel Synchronization Gates

### G0 — Before Starting the Client Skeleton

Align on:

- Apogeus as the system name;
- `Omi` as the default assistant name;
- `assistant_name` as a mutable display name;
- stable identifiers independent of the display name.

Global code renaming **does not block** starting the client.

### G1 — Before Real Integration

Must be ready:

- API v1 and event schemas;
- neutral reply and action format;
- shared history and Telegram rules;
- mechanism for passing the assistant name;
- migration plan for existing configurations.

Up to this gate, work proceeds autonomously without Apogeus compatibility workflows. From real integration onward, core coordination, testing, and deployment rules apply.

### G2 — Before LocuGard Integration

Align on `account_id`, `device_id`, `role`, login freshness, and permission re-verification rules. LocuGard does not replace `Permissions` for high-risk actions.

### G3 — Before Release

- No mock auth or mock core in release builds.
- Existing memory and settings survive migration.
- Retrying a request does not duplicate an action.
- A revoked device loses access.
- Windows and Android pass real end-to-end scenarios against Apogeus.

## What Can Proceed in Parallel Without Waiting for Apogeus

- Flutter skeleton and design system.
- Chat and settings screens against the contract.
- Mock server and client tests.
- Client outbox, reconnect, and error handling.
- MSIX/APK packaging and CI builds.
- Narrow and wide layout verification.

## What Cannot Be Considered Done Without Apogeus

- Shared memory and history.
- Real initiative messages and action confirmations.
- Applying settings to personality and modules.
- Real provider streaming.
- Assistant name migration and legacy installation compatibility.
- End-to-end security and release readiness.

## Choosing Reasoning Levels in Practice

- **High first:** design the contract, threat model, migration, or synchronization algorithm.
- **Medium next:** implement the approved design in focused tasks with tests.
- **Low last:** copy, styling, simple renames, and local polish.
- **Always high, regardless of diff size:** auth, secrets, dangerous action confirmations, data migrations, action queues, rollback, and shared API changes.

For parallel development, assign each contributor one stage and one file set. Change contracts only through explicit synchronization — never silently alongside UI work or mechanical renames.
