# INVO Network — Godot Plugin

[![CI](https://github.com/Invo-Technologies/invo-godot-sdk/actions/workflows/ci.yml/badge.svg)](https://github.com/Invo-Technologies/invo-godot-sdk/actions/workflows/ci.yml)

First-party-style **Godot 4.x** plugin for [INVO Network](https://docs.invo.network/) — cross-game virtual currency: real-money currency purchase (hosted checkout), item purchase, player-to-player **sends & transfers**, balances, pending-collect, and claim codes. The Godot counterpart of INVO's Unity, Unreal, [web (npm)](https://www.npmjs.com/package/@invonetwork/web-sdk) and [Python (PyPI)](https://pypi.org/project/invonetwork/) SDKs, ported from the v2.4.1 API surface.

## Install

**From the Asset Library:** in the Godot editor open the **AssetLib** tab, search for **INVO Network**, then download and install it (keep only `addons/invonetwork/` checked).

**Manually:**

1. Copy `addons/invonetwork/` into your project.
2. Enable **INVO Network** in *Project Settings → Plugins*. This registers the `Invo` autoload and the INVO dock.
3. Configure in the **INVO dock** (or *Project Settings → Invonetwork*): environment (`sandbox`/`production`), your game ID, and either your backend's player-token endpoint (production) or your sandbox game secret (prototyping). Sandbox keys come from [console.invo.network/test](https://console.invo.network/test) and start with `ivsdk_test_` (older `ivsdk_` keys still work). Production keys (`ivsdk_live_`) belong on your game server only, never in the game.

## The two modes — and the one security rule

**The game secret must never ship inside a game build.** It authorizes every server flow, so it lives on *your* backend (use INVO's [Python](https://pypi.org/project/invonetwork/) or [JS](https://www.npmjs.com/package/@invonetwork/web-sdk) server SDK there).

| Mode | Auth | Use |
|---|---|---|
| **Client** — `Invo.client()` | short-lived player token | Ships in your game. Balance, destinations, pending-collect. Your backend mints the token (`mint_player_token`); point `player_token_endpoint` at it and call `Invo.login_via_backend()`. |
| **Direct sandbox** — `Invo.sandbox()` | game secret | Local prototyping against the sandbox ONLY. Refused in the production environment **and in non-debug (exported) builds**. |

For the sandbox secret, prefer the **`INVO_SANDBOX_SECRET` environment variable** — it takes precedence over the project setting and never touches `project.godot` (which ships inside exported builds).

```gdscript
# Production pattern — client mode end to end:
var login := await Invo.login_via_backend({"session": my_session_id})
# your endpoint returns {"token": "...", "identity_id": "..."} by calling
# mint_player_token server-side; re-mint on expiry is wired automatically.
```

## Quick start (sandbox)

```gdscript
# Sign a sandbox player in (mints a player token via the sandbox secret):
var login := await Invo.login_sandbox("player@example.com")

# Read their balance (client mode, player token):
var balance := await Invo.client().get_balance()
if balance.ok:
    print(balance.dict()["balances"])

# Real money in — hosted checkout in the system browser:
await Invo.open_checkout("player@example.com", "4.99")

# Spend game currency on an item (direct sandbox mode):
# The sale is saved before it is sent. If the answer gets lost, the next tap finds the
# same sale, with the same request ID, and the player is not charged twice.
var sale := InvoPendingSale.find(Invo.game_id, Invo.environment, "player@example.com", "sword_01")
if sale == null:
    sale = InvoPendingSale.create(Invo.game_id, Invo.environment, "player@example.com", "sword_01", 1, "10.00")
if sale.unreadable or not sale.start_send():
    return   # not sent
var answer := await Invo.sandbox().purchase_item(sale.id,
    "player@example.com", "PlayerName", "sword_01", "Iron Sword",
    sale.quantity, sale.price, sale.price)   # sent once: each tap is one try
match sale.settle(answer):
    InvoPendingSale.End.SOLD: print("bought")
    InvoPendingSale.End.NOT_ENOUGH: print("not enough gold")
    InvoPendingSale.End.OPEN: print("We're checking your purchase. You won't be charged twice.")
```

### When the answer to an item purchase gets lost

INVO can have taken the coins although your game got no answer. The same `client_request_id` never charges twice, a new one does. The wallet's store and `InvoPendingSale` follow these rules, and code of your own should too:

- One request ID for one sale, saved (in `user://`) before the call, with its quantity and price. If it can't be saved, nothing is sent.
- Send only when the player taps Buy, never at start or when a screen opens. Opening the screen only asks how the sale ended.
- The player can leave before the answer comes, or before reading it. So pass `seen = false` to `settle()`: a sold sale then stays saved. Keep your "bought" message up until the player closes it, and call `sale.mark_seen()` then, and only then. Until that call the next opening of the item has to say "sold" before it offers Buy. After "sold", keep Buy off until the item is opened again.
- A `409` is not "bought". Only `DUPLICATE_REQUEST` with `original_status` `completed` is; `refunded`, `cancelled` and `failed` are over; anything else keeps the sale open. `is_duplicate_request()` now goes by the code only.
- Never hand out the item for any of this. Your server does that on the `item.purchased` webhook, once per `order_id`.
- The wallet's store knows the player only by email, and finds a saved sale by that. If a player's email changes while a sale is open, the store no longer finds it and could sell the item again. In your own code pass your game's own player ID to `InvoPendingSale` instead of the email, because it never changes.
- In a web build Godot copies `user://` into the browser's storage a moment after the file is written, and doesn't tell when that is done. A tab closed in that moment can forget the sale. If the browser keeps nothing at all, nothing is sent. The record on your server covers both.

This is for item purchases. INVO answers a repeated send or transfer with a `409` that has no code, and the wallet's Send and Transfer keep their request ID only while the window is open. In code of your own save that ID before `initiate_send()` and `initiate_transfer()` too, and use the same one after a lost answer.

Every call returns an `InvoResult` (`ok` / `data` / `error: InvoError`). `InvoError` carries the backend's stable `code`, HTTP `status`, raw `body`, `request_id`, and the same classifiers as the official SDKs (`is_insufficient_balance()`, `is_phone_share_approval_required()`, `is_steam_value_non_transferable()`, `is_token_expired()`, …).

## Drop-in UI: the INVO wallet window

The same wallet as the Unity SDK, with the same screens, copy, dark and light themes, Inter font and approval flow:

- **Store**: *Top up* (FEATURED, PACKS, DAILY DEALS from your INVO game items, paid in the browser through INVO's hosted checkout) and *Items* (your catalog, paid from the in-game balance with a confirm sheet).
- **Send**: to another player's phone, in this game or another (recent recipients, searchable game picker), then review, approve on your phone by QR, done.
- **Transfer**: move the player's own balance to another game, with the same four steps.
- **Collect**: what's waiting for the player, approved on their phone.
- **Phone**: the number that approves sends; secured accounts confirm a change from an email link.

```gdscript
var wallet: InvoWallet = preload("res://addons/invonetwork/ui/invo_wallet.tscn").instantiate()
add_child(wallet)
Invo.set_active_player(player.email, player.phone, player.name)   # once, after your login
wallet.set_item_catalog([{"item_id": "sword_01", "name": "Ember Sword", "price": 250}])
wallet.open("Store")            # or "Send", "Transfer", "Collect", "Phone"; F8 toggles
```

When another player signs in, call `Invo.set_active_player()` again and set their player token right before or right after it. The wallet then starts again, and `Invo.active_player_changed` tells your own screens to forget the earlier player too.

`light_theme = true` switches palettes; `InvoUiTheme.build(your_palette)` re-skins it. `invo_wallet_overlay.tscn` is the same window for adding as an autoload. With no credentials configured, debug builds use an **offline mock** so every flow works immediately, and in the sandbox a SANDBOX mark and a test sign-in form appear (never in release builds).

## Phone approvals and the return to your game

Every send, transfer and collect is approved with the player's passkey on INVO's approval page. On
desktop and consoles the wallet shows it as a QR code. On phones it opens in the system browser, and when
the player is done the page returns to `invo-sdk-<game_id>://done` (your own Game ID). That address
carries nothing: it only brings your game back to the front, and the wallet's poll reads the result.

**Your export must claim that scheme**, or the browser stops on an error page. The plugin does this for
you for every Game ID set in Project Settings:

- **Android**: enable **Use Gradle Build** in the Android export preset. The plugin then adds the intent
  filter to the main activity, and the export warns if Gradle build is off. With a manifest of your own,
  add this inside the main `<activity>`:

  ```xml
  <intent-filter>
      <action android:name="android.intent.action.VIEW" />
      <category android:name="android.intent.category.DEFAULT" />
      <category android:name="android.intent.category.BROWSABLE" />
      <data android:scheme="invo-sdk-YOUR_GAME_ID" />
  </intent-filter>
  ```
- **iOS**: the plugin adds a `CFBundleURLTypes` entry with the scheme to Info.plist. If your preset's
  additional plist content already defines `CFBundleURLTypes`, add `invo-sdk-YOUR_GAME_ID` to that entry's
  `CFBundleURLSchemes` instead, since a plist cannot hold the key twice.

**A player with no passkey yet** does not need a separate step. Initiate succeeds with
`passkey_enrolment_required: true` on the result, and the approval page sets up a passkey and approves
in the same visit. Two refusals to know:

- 409 `PASSKEY_REQUIRED` (`err.is_passkey_required()`): only for an app that is not on the INVO SDK, or
  one that asks for an emailed code before a player's first passkey. Nothing was held. The player sets up
  a passkey, then you initiate again.
- 403 `PASSKEY_SCOPE_GAME` (`err.is_passkey_scope_game()`): a first passkey that only another app
  confirmed approves that app's transactions only. Nothing moved. Start the approval for the same
  transaction again; the page sets up a passkey for your game.

## Production integration

In production the game holds only a player token. Phone approvals (begin, poll, settle), balance, destinations and the Collect list use that token directly. Everything that needs the game secret (the store list, item purchases, starting a send or transfer, phone changes) goes through **your game server**, exactly like the Unity SDK:

- **Game Server URL** (`invonetwork/config/game_server_url`): the wallet sends INVO's own `/api/...` paths there with `Authorization: Bearer <player token>`. Your server checks the player, attaches your production key (`X-Game-Secret-Key`; for `/api/v1/game-items/list` also `game_secret` in the body), sets item prices from your own catalog (INVO charges the price it is sent), and forwards to `https://invo.network`.
- **Lost answers** (from 0.6.1): the store also asks that server two things. Please add them. The store knows only the player's email and keeps the open sale on the device. Without these answers it can't find out by itself that a sale never happened, and after a changed email, on a second device or with a lost file, another tap on Buy can charge a second time.
  - `GET /api/item-purchases/order-details?client_request_id=...` answers `{"state": "sold" | "over" | "unsure" | "not_sold"}`. Say `not_sold` only when INVO answers 404 "Order not found" for that ID with the same app's key, and your own last try is at least 15 minutes old by your own clock. INVO's answer passed on unchanged works too, but a 404 never ends a sale.
  - `GET /api/open-sales` answers `{"sales": [{"client_request_id", "item_id", "item_quantity", "unit_price"}]}` for the player of the session: the sales without a clear end. INVO has no such route.
  - When you refuse a purchase because the player has an open sale of that item, answer 400 with `error_code` `SALE_OPEN` and that sale in `sale`. The store then drops its own sale and goes on with that one. So answer `SALE_OPEN` only for a request ID that INVO can't have sold, save that you refused it before you answer, and give the same ID the same answer every time, here and for `order-details`.
  - Charge a request ID you know at the price you recorded for it, not at today's.
- **Checkout session endpoint** (`invonetwork/config/checkout_session_endpoint`): takes `{player_email, usd_amount}` and returns `{checkout_url}` for real-money top-ups.

Your backend also needs these endpoints (sketch, Python server SDK; the JS SDK is equivalent):

```python
from invonetwork import InvoServer, verify_webhook
server = InvoServer(game_secret=os.environ["INVO_GAME_SECRET"], base_url="https://invo.network")

@app.post("/invo/token")                     # <- invonetwork/config/player_token_endpoint
def mint_token():
    player = authenticate_session(request)   # YOUR session auth — never mint blind
    minted = server.mint_player_token(player_email=player.email)
    return {"token": minted.token, "identity_id": minted.identity_id}

@app.post("/invo/webhook")
def webhook():
    event = verify_webhook(request.data, request.headers.get("X-Invo-Signature"), os.environ["INVO_WEBHOOK_SECRET"])
    with database.transaction():             # YOUR database: both lines are saved, or neither
        if first_time(event.idempotency_key) and event.event_type == "item.purchased":
            give_item(event.data)            # once per order_id
    return "", 200                           # purchase.completed: INVO has already added the coins
```

Point `invonetwork/config/player_token_endpoint` at `/invo/token`, call `Invo.login_via_backend()`, and client mode is live — token re-mint on expiry is wired automatically.

## Not included (and why)

- **Webhook verification**: webhooks terminate on your backend; verify them and give items there (see above). A game client can't hold the HMAC secret.
- **Passkey (WebAuthn) ceremonies** — a browser capability. Approve/claim ceremonies hand off to INVO's hosted pages / your web companion.
- **Production checkout/purchase/send/claim calls straight to INVO**: they need the game secret, which never ships in a build, so the wallet sends them to your game server instead (above).
- **Steam in-client purchase rail** — dedicated endpoints, not yet ported (`purchase_currency` rejects `rail="steam"` with guidance). On the roadmap.

## Transport semantics (ported from the official SDKs)

- Retries only for **idempotent** calls: network errors/timeouts, 429 (honoring `retry_after` ≤ 20 s), 5xx; exponential backoff with full jitter, 2 retries.
- `purchase_item()`, `initiate_send()` and `initiate_transfer()` are sent once and never repeated by themselves, although they carry a request ID: only the player's tap may send a purchase, and a repeated send or transfer gets a `409` without its `transaction_id`.
- Non-idempotent POSTs (claims, SMS-PIN verifies, checkout creation) are **never** auto-retried.
- Redirects are never followed (credentials would re-send); https is enforced (loopback exempt).
- Money values validated as plain decimals (≤ 2 places, > 0, purchase caps); phones must be E.164.

## Tests

```bash
godot --headless --script res://tests/run_tests.gd   # core
godot --headless --script res://tests/api_tests.gd   # wallet API calls
godot --headless --script res://tests/qr_tests.gd    # QR encoder
godot --headless res://tests/ui_tests.tscn           # wallet window, end to end on the mock, then sale_tests
godot --headless res://tests/sale_tests.tscn         # item sales whose answer is lost, then player_tests
godot --headless res://tests/player_tests.tscn       # two players on one device
```

## Status / roadmap

- [x] Full server-API port (sandbox direct mode), player-token client mode, retry/error parity, mock transport, wallet UI, editor dock
- [x] CI (headless test suite on every push) and tagged releases
- [ ] End-to-end verification against the live sandbox (all tests currently run against the mock transport)
- [ ] Verified minimum Godot version (CI currently proves 4.7 only)
- [ ] Sample backend companion (token mint + webhook, Python/JS)
- [ ] Steam in-client purchase rail
- [ ] C# bindings
- [x] Wallet window matching the Unity SDK (Store, Send, Transfer, Collect, Phone; QR phone approval)
- [ ] Asset Library listing (submitted with 0.5.0)

## License

MIT. See [LICENSE](LICENSE). Copyright (c) 2026 INVO Tech Inc. The bundled Inter font is under the SIL Open Font License (`addons/invonetwork/ui/art/Inter-OFL.txt`).
