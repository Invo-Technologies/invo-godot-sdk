# Changelog

All notable changes to the INVO Godot SDK. Versioning follows [SemVer](https://semver.org/); the API surface tracks the INVO backend and mirrors the [web (npm)](https://www.npmjs.com/package/@invonetwork/web-sdk) and [Python (PyPI)](https://pypi.org/project/invonetwork/) SDKs (currently v2.4.1 parity).

## [0.6.3] - 2026-12-31

When a second player signed in on the same device, things of the first could reach the second. Update if more than
one player can sign in on a device. Nothing was renamed or removed.

### Fixed
- **The balance of the earlier player was shown to the next.** An answer that was on its way during
  `Invo.set_active_player()` was broadcast through `balance_updated` as the new player's. `fetch_balance()` now drops
  it and asks again. It fails with `SDK_PLAYER_CHANGED` while the new player's own token is not set. The wallet shows "-" until the new balance is known.
- **A phone change of the earlier player gave the next one their phone number and player token** in the SDK.
- A call that INVO refused for an ended player token was repeated with the token of the player who had signed in
  since. It now fails with `SDK_PLAYER_CHANGED`. The same for a pending list that arrives too late.
- A new token, `login_via_backend()` or `login_sandbox()` of the earlier player that arrives late no longer replaces the
  next player's token. Of two logins under way, the one started last counts. After `login_via_backend()`, the next
  player's ended token is no longer renewed with the earlier player's login.
- `open_checkout()` opens no page when another player signed in while it waited.
- The wallet's pages start again for the next player: the confirm screen and "Purchase Complete", the amount, phone
  number and transaction in Send and Transfer, the list in Collect, and a running phone approval. A purchase on its way
  goes on, and its buyer sees the result at the next opening of the item.

### Added
- Signal `Invo.active_player_changed`. Use it in your own screens: take away everything about the earlier player,
  also a first tap when your shop asks for two.

## [0.6.2] - 2026-12-30

A player who left the store before a purchase was answered could pay twice for one item.

### Fixed
- **The store said nothing about a sale that ended as sold while nobody was looking.** The player tapped Buy
  and left, the purchase went through, and the next opening of the item offered Buy again. The sale now
  stays saved until the player presses Done. If the confirm screen, its page, the wallet, the scene or the
  game went away before that, the next opening of the item says that it already went through, and offers
  no Buy. That works after a restart too.
- When the wallet was freed while a purchase was on its way, the store said "We're checking your purchase" for
  up to 90 seconds without asking. It now asks at once.

### Changed
- "Purchase Complete" stays on the screen with one button, Done. It no longer closes by itself.

### Added
- `InvoPendingSale.mark_seen()`, and `seen` in `settle()` and `settle_from_order()`, true when left out. For a
  screen of your own pass false, and call `mark_seen()` when the player closes your message.

## [0.6.1] - 2026-12-30

A player could be charged twice for one item when the answer to the purchase got lost.

### Fixed
- **The store made a new `client_request_id` each time the confirm screen opened.** After a lost answer,
  closing and reopening the screen, or restarting the game, sold the item again. A sale is now saved
  in `user://` before it is sent, and goes on with the same ID, quantity and price until its end is known.
  Several items can be open at once. If the sale can't be saved, nothing is sent.
- **`InvoError.is_duplicate_request()` was true for any 409 with the word "duplicate" in its message**, and
  the store showed those as bought. It now goes by the code `DUPLICATE_REQUEST` only, and the store shows
  an item as bought only when `original_status` is `completed`.
- **`purchase_item()` sent a purchase again by itself**, up to two more times, after a network error, a
  timeout, a 429 or a 5xx. Your game saw only the last answer, so a purchase whose first answer was lost could
  look like a clear no, and a purchase could go through without a tap from the player. It is now sent
  once, in the store and when you call it yourself. After an unclear answer, keep the ID and let the
  player tap Buy again.
- **`initiate_send()` and `initiate_transfer()` are sent once too.** INVO answers a repeat with a 409 that
  has no `transaction_id`, so after a lost first answer the game got an error for a transfer that had started.
- A repeated send or transfer, which INVO answers with a 409 without a code, now says that it may already
  have been started. Before, it said nothing was charged twice.
- The README's purchase example used a fixed request ID, and its webhook example added bought coins again
  and could handle an event twice.

### Added
- `InvoPendingSale`: saves an open item sale and reads how it ended.
- The store takes over the open sale that your server names with `SALE_OPEN`, in the answer to a purchase
  or to `order-details`. If that sale can't be saved, the store keeps its own.
- `get_open_item_sales()`, and `state` in the answer to `get_item_order_details()`: both from your own
  server, see "Production integration" in the README. Recommended: they cover a changed email, a second device
  and a lost file.

## [0.6.0] - 2026-12-18

A player's first send or transfer now works on phones, and two passkey refusals read correctly.

### Added
- **The hosted approval's return address is registered in Android and iOS exports.** On phones the
  approval page opens in the system browser and, when the player is done, returns to
  `invo-sdk-<game_id>://done`. A new export plugin (`InvoReturnScheme`) adds that scheme for every
  configured Game ID: an intent filter on Android (needs Gradle build; the export warns otherwise) and a
  `CFBundleURLTypes` entry on iOS. Before this, the browser stopped on an error page after approving.
- `passkey_enrolment_required` on the initiate result (false when absent). `true` means the sender has no
  passkey yet and the hosted approval page sets one up before approving. Nothing extra to call.
- `InvoError.is_passkey_scope_game()`: 403 `PASSKEY_SCOPE_GAME`, a passkey set up in another app that can
  approve only that app's transactions. Start the hosted approval for the same transaction again.
- `InvoError.is_passkey_required()`: 409 `PASSKEY_REQUIRED`, now only for an app that is not on the SDK or
  that asks for an emailed code before a player's first passkey.
- Both codes keep the server's sentence in `InvoError.message`, and the wallet shows it.

## [0.5.0] — 2026-10-28

The wallet window and editor dock now match the Unity SDK.

### Added
- **INVO wallet window** (`ui/invo_wallet.tscn`, `InvoWallet`): Store (Top up packs through hosted
  checkout; Items from your catalog with a confirm sheet), Send and Transfer (details, review, approve on
  your phone, done), Collect, and Phone, with Unity's copy, dark and light palettes, Inter font, icons,
  1920x1080 reference scaling and SANDBOX mark. `open(panel)`, `close()`, `toggle()`, F8.
- **Phone approval by QR** (`InvoApprovalView`), including the first-time "Set up INVO on this phone?"
  match code, holds and Unity's outcome copy. A pure-GDScript QR encoder (`InvoQr`) draws the code.
- **Wallet API calls** on the player token: `begin_device_approval`, `poll_device_approval`,
  `confirm_device_enrollment`, `settle_device_approval`, `get_pending_actions`. On the game secret:
  `get_game_items`, `get_player_destinations`, `change_player_phone`, `create_phone_change_request`,
  `get_phone_change_request`. All have offline mock routes.
- **`Invo.commerce()`** routes the wallet's secret-side calls like Unity: direct in the sandbox, through
  your **Game Server URL** in production. `Invo.open_checkout()` uses your **checkout session endpoint**
  in production. `Invo.set_active_player()` sets who the wallet acts for.
- **Editor dock laid out like Unity's settings window**: environment picker, Sandbox / Production /
  Game & display tabs, key status, test connection, test player (kept out of exports), test purchase and
  balance, production export check. Separate sandbox and production Game IDs.
- Player-facing error copy (`InvoPlayerCopy`) word for word from Unity; raw response bodies are never shown.
- Tests: `api_tests.gd` (101), `qr_tests.gd` (40), `ui_tests.tscn` (22, the whole window end to end on the
  mock), all in CI.

### Removed
- `InvoWalletPanel` (`ui/invo_wallet_panel.tscn`). The wallet window replaces it;
  `invo_wallet_overlay.tscn` now opens the new window.

## [0.4.0] — 2026-10-27

Open source under MIT, plus the October key changes the other INVO SDKs shipped.

### Changed
- **Licensed under MIT** (was proprietary), so the plugin can ship on the Godot Asset Library.
- Sandbox keys now start with `ivsdk_test_`; older `ivsdk_` keys keep working. The sandbox console is
  `https://console.invo.network/test`.
- CI runs on Godot 4.7.2.

### Added
- **A clear message for a key sent to the wrong environment.** A 401 `KEY_FOR_OTHER_ENVIRONMENT` now
  reads "This key belongs to the other Invo environment…", and `InvoError.is_key_for_other_environment()`
  lets games branch on it.
- **Live keys are flagged in the editor dock.** A key starting with `ivsdk_live_` in the sandbox-secret
  slot shows a warning, and the dock's **Test** button refuses it: production keys belong on your game
  server only.

## [0.3.0] — 2026-07-15

Second audit pass: export-time secret guard, PII redaction, idempotency-key
safety, and validation parity for the claim/confirm calls.

### Security
- **Export guard**: a new `EditorExportPlugin` raises a loud error whenever a
  build is exported while the sandbox game secret is persisted in
  `project.godot`. The release-build lockout already stopped the secret from
  being *used*, but it still *shipped* inside the PCK (extractable by any
  player) — now it can't ship silently.
- **PII redaction extended to paths**: observability signals already dropped
  query strings; the one route that carries a player email in the path
  (`/player-balances/player/by-email/…`) is now redacted too.
- Absolute-URL detection tightened to explicit `http://`/`https://` prefixes.
- The wallet overlay's "no credentials → offline mock" fallback no longer
  treats a whitespace-only secret/endpoint as configured.

### Fixed
- **Idempotency-key collisions**: the wallet panel derived
  `client_request_id` from `Time.get_ticks_msec()`, which restarts at 0 every
  run — two sessions could silently deduplicate each other's sends. New
  `InvoSandboxServer.new_client_request_id()` (128-bit CSPRNG) is used
  instead and exported for integrators.
- A failed `Invo.setup()` (bad base-URL override) no longer half-applies: the
  environment/game-id now only change after the URL passes validation.
- `claim_transfer` / `claim_currency` / `confirm_payment` now validate inputs
  before the wire (required fields, E.164 phone, target currency id) —
  closing the gap in the "method-for-method port including input validation"
  contract.
- The wallet panel no longer crashes on refresh if the SDK failed to
  configure; the dock's connection test no longer touches freed nodes when
  the plugin is disabled mid-request.
- 9 new tests (54 total).

## [0.2.0] — 2026-07-15

Correctness + security audit release.

### Fixed
- **Money validation at large magnitudes**: the ≤2-decimal-places check used a
  relative float comparison, so values like `999999.999` were wrongly accepted;
  now an absolute integer-cents comparison at any magnitude.
- IPv6 loopback (`http://[::1]`) is now correctly recognized as local in the
  base-URL check.
- Token-refresh waiters now learn whether the shared refresh actually
  succeeded, instead of misreading a stale token as success.

### Added
- **`Invo.login_via_backend(payload, endpoint?)`** — the client-mode login
  path: POSTs to YOUR backend's token endpoint
  (`invonetwork/config/player_token_endpoint`), expects `{token, identity_id?}`,
  wires automatic re-mint on expiry. Client mode is now usable end to end
  without custom code.
- `initiate_send`/`initiate_transfer` client-side validation (E.164 phones,
  plain-decimal amount, required ids) — rejected before the wire.
- Client calls without a token fail fast with `NO_PLAYER_TOKEN` instead of a
  confusing backend 401.
- `Invo.disable_mock()`.
- 10 new tests (45 total).

### Security
- **Release-build lockout**: direct (game-secret) mode and the mock transport
  are refused in non-debug builds — a sandbox secret or fake-commerce mock can
  no longer function inside an exported game.
- **`INVO_SANDBOX_SECRET` environment variable** now takes precedence over the
  project setting, so the secret need never be persisted in `project.godot`
  (which ships inside exports).
- Header values are sanitized (control characters stripped) so a hostile
  token string cannot smuggle extra headers.
- `OS.shell_open` is now gated by an https-only allowlist on checkout URLs.
- Observability signals redact query strings (player emails/phones never
  reach logs).
- https enforcement moved into `InvoHttp.configure()` itself — no code path
  can downgrade to plaintext with credentials attached.
- The wallet panel no longer hard-codes a placeholder phone number; it has a
  proper phone field for claim/send.

## [0.1.0] — 2026-07-15

Initial release.

### Added
- **Client mode** (`InvoPlayerClient`, player-token auth — safe to ship): `get_balance`, `get_destinations`, `get_pending_collect`, `recovery_begin/complete`, single-flighted token refresh on `SDK_TOKEN_EXPIRED`.
- **Direct sandbox mode** (`InvoSandboxServer`, game-secret auth — sandbox prototyping only, refused in production): full server-API port of `invonetwork` 2.4.1 — `mint_player_token`, `initiate_send/transfer`, `create_checkout`, `purchase_currency`/`confirm_payment`/`get_order_details`, `purchase_item` + history/order lookups, `get_player_balance`, `get_inbound_pending`, `get_linked_identities`, `verify_sms_send/transfer`, `claim_currency/transfer`, transfer/send/guardian status reads, `get_destinations`, and the unauthenticated phone-share OTP handshake.
- **`Invo` autoload** facade with project settings, environment switching (sandbox/production), `login_sandbox`, `open_checkout` (system browser hand-off), and signals (`logged_in`, `balance_updated`, `checkout_opened`, `request_failed`).
- **Error parity**: `InvoError` with stable-code promotion and the official classifiers (`is_insufficient_balance` gated to 400, `is_phone_share_approval_required` + `phone_share_last4`, Steam transfer-policy 409s + `steam_transferable_max`, `is_passkey_recovery_cooldown` + `retry_after_at`, `is_duplicate_request`, `is_token_expired`, …).
- **Transport parity**: idempotent-only retries (network/timeout, 429 honoring `retry_after` ≤ 20 s, 5xx), exponential backoff with full jitter, no redirect following, https enforcement (loopback exempt), explicit SDK User-Agent, request-id capture.
- **Validation parity**: plain-decimal money (≤ 2 places, $999.99 purchase cap, item-price cap, integer-cents total check), E.164 phones, required-field checks — all rejected before the wire, matching the Python/JS SDKs.
- **Drop-in UI**: `InvoWalletPanel` (balance / add funds / claim / send) and `InvoWalletOverlay` (F8-toggle CanvasLayer; `invo_wallet_toggle` action).
- **Editor integration**: INVO dock (configuration + sandbox connection test), project settings, `Invo` autoload registration.
- **Offline mock transport** (`InvoMock`) for credential-free trials and tests.
- Headless test suite (`tests/run_tests.gd`).

### Security
- The game secret is confined to the sandbox-only direct mode; production construction is refused with guidance to use the server SDKs (npm/PyPI) on your backend.
