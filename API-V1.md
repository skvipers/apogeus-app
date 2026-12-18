# Apogeus · Stage 1. Owner Interface and API v1

Working contract between the Flutter client, the mock server, and the local core channel. Stage 7 is implemented in the [adapter](bridge/server.py). Before LocuGard integration, a temporary owner token on loopback is used for verification: [Running with Apogeus Core](README.md#stage-7-running-with-apogeus-core). The core currently returns `Reply(text, files, buttons)`, handles guests separately, and determines the allowed confirmation choices itself. The adapter translates these replies into messages, attachments, and cards (see `apogeus/assistant.py` for replies/confirmations and `apogeus/app.py` for guest handling in the Apogeus core repository).

## Screens and Transitions

| Screen | Narrow window / phone | Wide Windows window |
|---|---|---|
| Connection | Instance address → LocuGard sign-in → chat. If the address is unreachable, the address and retry button remain visible | Same form centered in the window |
| Chat | Assistant name and connection status at top, history in the center, input field with attachments at the bottom. Message menu offers reply and reaction. Settings open from the header | Left navigation "Chat / Settings", right conversation pane. Resizing preserves the draft and reading position |
| Confirmation | Card in history shows action description, risk, expiration, and allowed buttons. After a decision, the outcome replaces the buttons | Same card inline in the conversation |
| Settings | Section list → dedicated screen → back. Personality: name and style. Memory, modules, system, and devices: status view | Sections on the left, selected form on the right. "Save" shows apply state; a conflict offers to reload the form |

An empty chat lets you write the first message immediately. A reply displays a quote of the original message, code blocks support copying, images open from thumbnails, and files open by name. When network connectivity is lost, history remains readable and new messages show a local "Queued" indicator. Revoking access closes the conversation and returns to the connection screen. Projects are added after core acceptance.

## Project Folders

The binding dialog lists machines from `GET workspace`. Selection and writes use `machine_id`. To add a folder, the client sends `POST workspace/projects` with `project_id`, `machine_id`, `path`, `action: "bind"`, `append: true`, and `expected_path: ""`. An empty expected value protects the primary folder when connected to an older server version. If the machine is unavailable, the server returns HTTP `409` with code `machine_offline`.

In a project snapshot, `bindings[machine_id].path` holds the primary folder, and the optional `additional_paths` field holds additional folders. For editing and removal, the client passes the original path in `expected_path`. When creating a chat, `folder_path` selects a bound folder on the specified machine; the primary folder is used by default.

## Transport and Data Scope

All paths below are relative to `/api/v1`. HTTP uses UTF-8 JSON except for file transfers. Timestamps are UTC in RFC 3339; IDs are opaque strings. HTTP and WebSocket run over TLS with an owner session context. Binding the session to the transport is defined by LocuGard integration in Stage 8. The mock server returns a fixed test session. The server derives the owner and device from the session and checks permissions for every resource.

| Method and path | Request and success response |
|---|---|
| `GET /session` | `200` `{account_id,device_id,role,instance_id,assistant_id,assistant_name,conversation_id,max_upload_bytes,accepted_mime_types}`. All fields are strings except the numeric size limit and MIME type array. In v1, `role` is `owner` |
| `GET /snapshot` | `200` `{cursor,messages,next_before,settings,actions}`. Latest 50 messages in ascending `seq` order, all pending actions, and settings in a single snapshot |
| `GET /messages?before=…` | `200` `{messages,next_before}`. Up to 50 earlier messages in the same order. Page cursor is exclusive; `null` marks the beginning of history |
| `POST /attachments` | `multipart/form-data`, single field `file`. `201` with an `Attachment` object. Retrying with the same key returns the same object |
| `GET /attachments/{id}/content` | `200`, raw bytes with the content type and filename from `Attachment`. Authorized by the same session as history |
| `POST /messages` | `{text,attachment_ids,reply_to}` → `201` with a `Message` object. Requires text or at least one previously uploaded attachment. `reply_to` is an ID in the current conversation or `null` |
| `PUT /messages/{id}/reaction` | `{emoji}` → `200` with the updated `Message`. Single owner reaction; `null` clears it |
| `GET /settings` | `200` with a `Settings` object |
| `PATCH /settings` | `{revision,assistant_name?,style?}` → `200` with `Settings`. Only changed fields are sent. The server checks `revision` before writing |
| `GET /owner/personality` | Current personality parameters `{address,humor,verbosity}`. `address` accepts wire values `"ты"` or `"вы"`, `humor` is `0` to `3`, `verbosity` is `0` to `2` |
| `PATCH /owner/personality` | Applies all three parameters together and returns the saved values |
| `GET /owner/first-contact` | Owner onboarding progress, current step, five readiness checks, available first tasks, documents, and saved first-launch record |
| `POST /owner/first-contact/step` | Accepts `{step,status}` and returns the current onboarding state. Selecting a first task or entering free chat creates the first-launch record. Re-running onboarding preserves the original record |
| `GET /owner/first-contact/identity` | Current `owner_name` (preferred name), `assistant_name`, `address` (`"ты"`/`"вы"`), and `configured` flag |
| `GET /owner/first-contact/routine` | Current `initiative_mode` (`quiet`/`balanced`/`active`), `quiet_hours` (`HH:MM-HH:MM`), `timezone` (`local`, IANA, or `UTC±HH:MM`), and `configured` flag |
| `PATCH /owner/first-contact/identity`, `PATCH /owner/first-contact/routine` | `{expected,fields}` contains all three settings of the step in both maps. Saves atomically and returns the updated `GET` payload. Returns `409` on concurrent edits. Skipping a step does not modify preferences |
| `POST /owner/personality/preview` | `{style,messages:[{role,text}]}` → `{text}`. The main chat model answers the last user message using trial settings. Messages alternate between `user` and `assistant`, starting and ending with `user`. Up to 15 turns, up to 2,000 characters each and 12,000 total. Retrying the same request reuses the original `Idempotency-Key` |
| `POST /actions/{id}/decision` | `{choice}` → `200` with `Action`. Allowed values come from the card |
| `GET /devices` | `200` `{devices:[{device_id,label,current}]}`. Displays the owner's devices; `current` is a boolean |
| `WS /events?after=…` | Events after the specified cursor, followed by live events with no gap between replay and subscription |

### Objects

- **Message** — `{id,conversation_id,seq,role,origin,text,attachments,reply_to,reaction,action_ids,status,created_at,client_key}`. `seq` is a monotonically increasing integer defining position in the conversation. `role` is `owner`, `assistant`, or `system`. `origin` identifies the source channel (for example `app`, `telegram`, or `core`). `text` contains Markdown, `attachments` is an array of `Attachment`, and `action_ids` is an array of IDs. `reply_to`, `reaction`, and `client_key` may be `null`. For app sends, `client_key` equals the request's idempotency key so the client can match the record with a local draft. `status` is `accepted`, `streaming`, `complete`, or `failed`. For an accepted owner message, `accepted` means it is persisted in history; the assistant reply arrives as a separate message.
- The optional `source` field on a message indicates its provenance. `kind` values are `agent` for an agent reply, `initiative` for a confirmed initiative, `module` for a module message, and `system` for a system event. Module and initiative sources may include `label` and `module_id`. In older records, `origin=core` appears for both system notifications and module broadcasts.
- **Attachment** — `{id,name,mime_type,size_bytes}`. Before sending, the server verifies owner access, size, and allowed MIME type. The client transmits only IDs; local paths stay on the device.
- **Action** — `{id,message_id,description,risk,choices,expires_at,state}`. `risk` is `low`, `medium`, or `high`. `choices` is a subset of `once`, `always`, `cancel` determined by the core permission check. `state` is `pending`, `approved`, `cancelled`, `expired`, or `failed`. `approved` means the decision was accepted; the execution result arrives as a separate core message.
- **Settings** — `{revision,assistant_name,effective_assistant_name,apply_state,style,available_styles,memory_summary,modules,system_status}`. `revision` is an integer, name and style are strings, and `available_styles` is an array of allowed strings. `memory_summary` and `system_status` are display strings; `modules` is an array of `{id,label,enabled}`. `assistant_name` is the saved name, while `effective_assistant_name` is the active personality and chat header name. While the core reads this setting at startup, renaming yields `pending_restart`; once applied, `applied`. In the API these states are encoded as strings. When both names match and the style is applied, the form displays "Saved".

The core generates and persists `instance_id` for the instance and `assistant_id` for the assistant once. The mock server uses a fixed pair. After a rename, the client receives the active name from the snapshot or a `settings.updated` event. Saved IDs, message links, and the text of earlier messages remain valid.

### Model-authored interactive cards

The owner channel includes the current public state of a model-authored card in the assistant message's `cards` array. The server keeps the transition graph. Both a checklist and a game use the same presentation:

```json
{"type":"interactive","version":1,"id":"packing","revision":0,"layout":"list","columns":1,"title":"Packing list","text":"","items":[{"id":"tea","label":"☐ Tea","enabled":true}],"fallback":"Packing list\n☐ Tea"}
```

The client renders plain text and native buttons in a list or a grid of up to five columns. Grid cells have accessible row and column labels. Only enabled items in a connected owner session accept input. The original message's text includes the fallback at the end; clients supporting the card remove that exact suffix from the displayed prose. An unsupported version remains readable as text.

An item sends `POST /api/v1/messages/<id>/card-action` with `card_id`, `revision` and `item_id`. Retries for the same selection use the same idempotency key. A move returns the updated original row in `message`. The open chat also receives `message.updated`. A stale selection or an uncertain result can be reconciled via owner-only `GET /api/v1/messages/<id>`, which returns the same envelope. Read-only history preserves the last received state while offline. [Renderer and chat tests](test/interactive_card_test.dart)

Optional `compact` carries a built-in icon name, a short title and the rendered detail string for a local pin. Store this alongside the card revision. Newer clients place a matching `story` prefix in the narration column. Cards with `refreshable: true` accept `refresh: true` in place of `item_id`. Use a new idempotency key for each deliberate refresh. The response contains the original updated message or a pending `confirmation` ID. After approval, follow `message.updated`.

Owner sessions can read `GET /api/v1/permissions` and revoke a saved choice with `POST /api/v1/permissions/<id>/revoke` and an empty JSON object. A saved public GET permission covers the endpoint and query names. Values may change.

## Synchronization, Retries, and Errors

On sign-in, the client fetches `session`, then `snapshot`, stores the snapshot together with `cursor`, and subscribes with `after=cursor`. `cursor` is a string separate from message `seq`. The server builds the snapshot and cursor at a single log boundary; object updates and event writes are committed atomically. Example event:

```json
{"cursor":"42","type":"action.updated","data":{"id":"a1","message_id":"m8","description":"Send report to contact","risk":"high","choices":[],"expires_at":"2026-11-24T10:00:00Z","state":"approved"}}
```

The event flag `live` is `true` when the record was produced after subscription started. Only a live frame with a completed reply may trigger the snow effect; when the flag is absent, the client renders the message normally.

The `cards` array may contain a player, snow effect, and greeting card at the same time. An `atmosphere_snow` card includes a string `event_id`, `source` (`request`, `context`, or `calendar`), and launch deadline `expires_at` in Unix seconds. `duration` sets the display duration in seconds: `null` for `request` keeps snow on until manually toggled off, while `"track"` sets the timer to the remaining playback time (90 seconds if unknown). Older cards without `duration` use the previous default. Duplicate `event_id` values are skipped. A `greeting_postcard` card stores the greeting in `text` and uses `theme` (`neutral`, `birthday`, or `new_year`, defaulting to `neutral` when missing or unknown). Tapping triggers confetti, including in history.

`message.created` and `message.updated` carry a full `Message`, `action.updated` carries a full `Action` on creation and state transitions, and `settings.updated` carries a full `Settings`. The client replaces the object by ID and persists the cursor after applying it. After a disconnect, it resumes from the last saved cursor. If the cursor is stale, the server sends the control frame `{"type":"resync_required"}` and closes the connection; the client reloads `snapshot`, clears its page cache, and preserves the local outbox.

For streaming replies, `message.created` creates an assistant message with status `streaming`. Each `message.delta` carries `data: {"id": "<message_id>", "delta": "<chunk>"}`. The client appends chunks in event order, persisting text and cursor atomically. Snapshots include already-published text. The final `message.updated` with the same ID replaces the draft completely, including attachments, cards, and status `complete` or `failed`. The final text may differ from the streamed draft after core post-processing. If the process terminates unexpectedly, an unfinished message is marked `failed` on startup.

The app channel streams text chunks from Codex replies. Tool output and internal directives are handled by the core. Providers without streaming support deliver the completed reply in a single event. In the mock server, a regular app message streams, while `/approve` exercises a completed reply with a card.

Every write (`POST`, `PUT`, `PATCH`) includes an `Idempotency-Key` header. The client generates the key before the first attempt and stores it with the request payload. The server atomically binds the key to the owner, method, path, payload, and original result. Retrying a completed operation returns the original success even if the revision has since changed. Sending different data under the same key returns `409` `key_conflict`. A concurrent duplicate receives either the same result or `409` `in_progress` with `Retry-After`. A sent message's key is retained for the lifetime of the message. Automatic retries for other writes are capped at 24 hours from the first attempt, and the server retains results for at least that long; after 24 hours, the client reloads state and prompts for a fresh action. On accepting a message, the core queues processing once and serializes turns within a conversation.

HTTP errors have the shape `{"error":{"code":"revision_conflict","message":"Settings have already been modified"}}`. Status codes: `401` expired session, `403` insufficient permissions or revoked device, `404` resource unavailable, `409` revision conflict, key conflict, or decision already recorded, `410` card expired, `413` file too large, `415` unsupported media type, `422` invalid value. After a decision conflict, the client refreshes the snapshot. Network errors, `429`, and `5xx` are retryable with the original key while honoring `Retry-After`. The server closes the WebSocket subscription when a device is revoked.

## Telegram and Shared History

In v1, the owner has one shared conversation with the assistant. Owner private messages in Telegram and their replies appear in the app once. App history records `origin`, and each reply is delivered to the originating channel. Writing to shared history does not by itself forward messages to Telegram. Guest conversations are isolated. For an initiative message, the core creates a single record with `origin=core`; Telegram delivery is governed by core notification settings.

A confirmation card shares the same `action_id` across both channels. The first valid decision atomically resolves the pending state; a simultaneous click in the other channel sees the outcome of the first operation. Before executing, the core re-verifies the owner, expiration, state, and permissions. Only display choices offered by the server. Eligible public GET requests can offer scoped approval. Telegram `callback_data` is translated inside the adapter.

## Mock and Pre-Integration Acceptance

1. On both phone and wide desktop layouts, open an empty chat, send an image with a caption, reply to a message, and add/remove a reaction. After reconnecting, ordering and references match.
2. Drop the connection after the server persists a message but before the HTTP response arrives. Retrying with the original key and receiving the WS event leaves a single message and a single core execution. A stale cursor recovers via snapshot.
3. Rename the assistant to "Luna". Before apply, the form shows pending restart; after apply, the header and `session` show "Luna". Both IDs and history remain unchanged. A concurrent save with an old revision receives `409`.
4. Simulate a Telegram message, competing decisions on one card, and a guest message. History shows one owner/assistant pair, the action is accepted once, and guest text does not appear.
5. Before G1, verify against the real core: ID persistence, log recovery after restart, passing the effective name into the prompt, and shared confirmation handling across both channels. Before G2, align session protocol and device revocation with LocuGard.
