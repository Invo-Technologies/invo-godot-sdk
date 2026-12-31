extends Node
## `Invo` — the INVO Network autoload facade. Added automatically when the
## plugin is enabled; configure it under Project Settings -> Invonetwork
## (or the INVO dock).
##
## Two entries, mirroring the official Unity/Unreal/web SDKs:
##
## - **Client mode** (`Invo.client()`): player-token flows, safe to ship.
##   Your backend mints the token (INVO Python/JS server SDK); wire the
##   endpoint in settings and call login_via_backend(), or push tokens in
##   yourself with set_player_token().
## - **Direct sandbox mode** (`Invo.sandbox()`): the full server API with the
##   game secret, for LOCAL PROTOTYPING against the sandbox only. Refused in
##   the production environment AND in non-debug (release/exported) builds —
##   the secret must never ship in a game build.
##
## Sandbox secret sourcing (first match wins):
##   1. The INVO_SANDBOX_SECRET environment variable  <- recommended: nothing
##      is persisted in project.godot, so nothing can leak into an export.
##   2. Project setting invonetwork/sandbox_only/game_secret (dev convenience).

## A call failed (after retries). Connect for global error UI/logging.
signal request_failed(error: InvoError)
## A player token is set and client-mode calls are ready.
signal logged_in(identity_id: String)
## Convenience re-broadcast after fetch_balance().
signal balance_updated(balance: Dictionary)
## A hosted checkout URL was opened in the system browser.
signal checkout_opened(url: String)
## Another player than before, see set_active_player(). Take everything about the earlier one off
## your own screens, also a first tap when your shop asks for two.
signal active_player_changed

const SETTING_ENVIRONMENT: String = "invonetwork/config/environment"
## Older single Game ID, used when the per-environment one is empty.
const SETTING_GAME_ID: String = "invonetwork/config/game_id"
const SETTING_SANDBOX_GAME_ID: String = "invonetwork/config/sandbox_game_id"
const SETTING_PRODUCTION_GAME_ID: String = "invonetwork/config/production_game_id"
## Game name, icons, currency name and version shown in the wallet UI.
const SETTING_DISPLAY_PREFIX: String = "invonetwork/display/"
const SETTING_TOKEN_ENDPOINT: String = "invonetwork/config/player_token_endpoint"
const SETTING_SANDBOX_SECRET: String = "invonetwork/sandbox_only/game_secret"
## Production: your server, which forwards /api/* to INVO with the game
## secret attached (the Unity SDK's "Game Server URL"). Used by commerce().
const SETTING_GAME_SERVER_URL: String = "invonetwork/config/game_server_url"
## Production: your endpoint that takes {player_email, usd_amount} and returns
## {checkout_url} (hosted checkout for real-money top-ups).
const SETTING_CHECKOUT_ENDPOINT: String = "invonetwork/config/checkout_session_endpoint"
const SECRET_ENV_VAR: String = "INVO_SANDBOX_SECRET"

const BASE_URLS: Dictionary = {
	"sandbox": "https://sandbox.invo.network/sandbox",
	"production": "https://invo.network",
}

var environment: String = "sandbox"
var game_id: String = ""
## The player the wallet UI acts for (see set_active_player()).
var player_email: String = ""
var player_phone: String = ""
var player_name: String = ""

var _logins: int = 0 # how often a player token was set
# A second set_active_player() for the same player, then a token: theirs, or the next player's?
var _called_again: bool = false
var _token_in_doubt: bool = false
var _player_in_doubt: bool = false # the player changed with such a token
var _logins_started: int = 0
var _login_done: int = 0 # the newest of them that is answered
var _provider_login: int = -1 # the value of _logins that login_via_backend()'s token provider belongs to
var _provider_in_doubt: bool = false # the player changed since then
# A sign-in is two calls, set_player_token() and set_active_player(), in either order.
var _token_came_first: bool = false # and set_active_player() was not called since
var _player_came_first: bool = false # and set_player_token() was not called since
var _token_email: String = "" # whose token it is, as far as known
var _token_is_old: bool = false # the player changed, and their own token is not set yet

var _http: InvoHttp
var _client: InvoPlayerClient
var _sandbox: InvoSandboxServer
var _proxy_http: InvoHttp
var _mock_enabled: bool = false


func _ready() -> void:
	_http = InvoHttp.new()
	_http.name = "InvoHttp"
	add_child(_http)
	_http.request_errored.connect(_on_request_errored)
	var env: String = str(ProjectSettings.get_setting(SETTING_ENVIRONMENT, "sandbox"))
	setup(env, configured_game_id(env))


## The Game ID for an environment: sandbox and production are separate INVO
## environments with separate Game IDs. Falls back to the older single setting.
static func configured_game_id(env: String) -> String:
	var setting: String = SETTING_PRODUCTION_GAME_ID if env == "production" 			else SETTING_SANDBOX_GAME_ID
	var gid: String = str(ProjectSettings.get_setting(setting, "")).strip_edges()
	return gid if not gid.is_empty() 			else str(ProjectSettings.get_setting(SETTING_GAME_ID, "")).strip_edges()


## A display setting (game_name, game_icon_url, currency_name,
## currency_icon_url, game_version), or `fallback` when unset.
static func display_setting(key: String, fallback: String = "") -> String:
	var v: String = str(ProjectSettings.get_setting(SETTING_DISPLAY_PREFIX + key, "")).strip_edges()
	return v if not v.is_empty() else fallback


## Configure (or re-configure) the SDK. Called automatically from project
## settings; call manually to override at runtime. The player token and
## token provider survive re-configuration.
func setup(p_environment: String, p_game_id: String = "", base_url_override: String = "") -> void:
	var env: String = p_environment if p_environment in BASE_URLS else "sandbox"
	var base: String = base_url_override if not base_url_override.is_empty() \
			else str(BASE_URLS[env])
	var problem: String = InvoHttp.secure_base_url_problem(base)
	if not problem.is_empty():
		# Reject BEFORE mutating: a failed setup() must leave the previous
		# (working) configuration fully intact.
		push_error("[Invo] %s" % problem)
		return
	environment = env
	game_id = p_game_id
	_http.configure(base)
	var previous_token: String = _client.token() if _client != null else ""
	var previous_provider: Callable = _client.token_provider if _client != null else Callable()
	_client = InvoPlayerClient.new(_http, previous_token)
	_client.token_provider = previous_provider
	_token_is_old = false
	_sandbox = null


## ------------------------------------------------------------------ client

## The player-token client (safe to ship). Set a token first — via
## login_via_backend(), set_player_token(), or (sandbox) login_sandbox().
func client() -> InvoPlayerClient:
	return _client


## Hand the client a player token your backend minted.
func set_player_token(token: String, identity_id: String = "") -> void:
	if _provider_login >= 0 and _provider_in_doubt:
		set_token_provider(Callable()) # it was the earlier player's
	_logins_started += 1
	_store_token(token, identity_id, _logins_started)


func _store_token(token: String, identity_id: String, login: int) -> void:
	_login_done = login
	_client.set_token(token)
	_logins += 1
	_client._login += 1
	if _player_came_first:
		_token_email = player_email.to_lower()
	_token_came_first = not _player_came_first
	_player_came_first = false
	_token_is_old = false
	_token_in_doubt = _called_again
	_called_again = false
	if _player_in_doubt: # what was asked since then may be about the earlier player
		_player_in_doubt = false
		_client._player += 1
		active_player_changed.emit()
	if _client.has_token():
		logged_in.emit(identity_id)


## Async Callable() -> String that re-mints a token when one expires
## (SDK_TOKEN_EXPIRED) — typically an HTTP call to YOUR backend.
func set_token_provider(provider: Callable) -> void:
	_client.token_provider = provider
	_provider_login = -1
	_provider_in_doubt = false


## Fetch a player token from YOUR backend's token endpoint (the
## invonetwork/config/player_token_endpoint setting, or `endpoint_override`).
##
## The endpoint is yours: POSTs `payload` as JSON (send whatever your backend
## needs to identify the session) and expects `{"token": "...",
## "identity_id"?: "..."}` back — on your server, that's one call to
## `mint_player_token` with the INVO Python/JS SDK. On success the client is
## logged in and a token provider is wired for automatic re-mint on expiry.
func login_via_backend(payload: Dictionary = {}, endpoint_override: String = "") -> InvoResult:
	var endpoint: String = endpoint_override if not endpoint_override.is_empty() \
			else str(ProjectSettings.get_setting(SETTING_TOKEN_ENDPOINT, ""))
	if endpoint.strip_edges().is_empty():
		return InvoResult.failure(InvoError.make(
				"No player-token endpoint configured. Set " +
				"invonetwork/config/player_token_endpoint (Project Settings or the " +
				"INVO dock) to an endpoint on YOUR backend that mints player tokens.",
				"NO_TOKEN_ENDPOINT", 0))
	_logins_started += 1
	var login: int = _logins_started
	var res: InvoResult = await _http.post_url(endpoint.strip_edges(), payload, {})
	if not res.ok:
		return res
	if login < _login_done: # a later login was faster
		return InvoPlayerClient._player_changed()
	var token: String = str(res.dict().get("token", ""))
	if token.is_empty():
		return InvoResult.failure(InvoError.make(
				"The token endpoint responded without a `token` field.",
				"INVALID_RESPONSE", 0, res.data))
	_store_token(token, str(res.dict().get("identity_id", "")), login)
	set_token_provider(func() -> String:
		var refresh: InvoResult = await _http.post_url(endpoint.strip_edges(), payload, {})
		return str(refresh.dict().get("token", "")) if refresh.ok else "")
	_provider_login = _logins
	return res


## Fetch the player's balance (client mode) and broadcast balance_updated.
## When another player signs in meanwhile, it asks again, for that player.
func fetch_balance() -> InvoResult:
	var res: InvoResult = InvoPlayerClient._player_changed()
	for attempt: int in 3:
		if _token_is_old: # it would be the earlier player's balance
			return res
		var logins: int = _logins
		res = await _client.get_balance()
		if res.ok and logins == _logins:
			balance_updated.emit(res.dict())
			return res
		if res.ok:
			res = InvoPlayerClient._player_changed() # asked with an earlier token
		elif res.error.code != "SDK_PLAYER_CHANGED":
			return res
		if _token_is_old:
			return res
	return res


## Who the wallet UI acts for. Your game knows the signed-in player; set them
## once after login. login_sandbox() sets the email for you.
## When this is another player than before, calls of the earlier one that still wait fail with
## SDK_PLAYER_CHANGED or are not repeated, and active_player_changed is emitted. Set the new
## player's token right before or right after this call: until then fetch_balance() fails.
func set_active_player(email: String, phone: String = "", display_name: String = "") -> void:
	var before: String = player_email.to_lower()
	player_email = email.strip_edges()
	player_phone = phone.strip_edges()
	player_name = display_name.strip_edges()
	var changed: bool = player_email.to_lower() != before
	if not changed and not _token_came_first:
		_called_again = true
		return # a new phone number or name, or a sign-in whose token comes next
	_player_came_first = not _token_came_first
	_player_in_doubt = changed and _token_came_first and _token_in_doubt
	_token_in_doubt = false
	_called_again = not changed
	_token_came_first = false
	if not _player_came_first:
		_token_email = player_email.to_lower()
	if changed:
		_token_is_old = player_email.to_lower() != _token_email and not _mock_enabled
	if not changed:
		return
	if not before.is_empty() and _client != null:
		_client._player += 1
		if _provider_login >= 0 and (_player_came_first or _provider_login != _logins):
			set_token_provider(Callable()) # it would log the earlier player in
		_provider_in_doubt = true
	active_player_changed.emit()


## The full server API for the wallet UI's store, purchase, send, transfer and
## phone calls, routed like the Unity SDK: in the sandbox (debug builds) it is
## the direct sandbox() entry; in production it is the same calls sent to YOUR
## game server (invonetwork/config/game_server_url) with the player's token,
## and your server attaches the production key and forwards /api/* to INVO.
## Returns null (with an error) when neither is available.
func commerce() -> InvoSandboxServer:
	if _mock_enabled or environment == "sandbox":
		return sandbox()
	var base: String = str(ProjectSettings.get_setting(SETTING_GAME_SERVER_URL, "")).strip_edges()
	if base.is_empty():
		push_error("[Invo] Set invonetwork/config/game_server_url: in production the " +
				"wallet's store, send and transfer calls go through your game server.")
		return null
	var problem: String = InvoHttp.secure_base_url_problem(base)
	if not problem.is_empty():
		push_error("[Invo] %s" % problem)
		return null
	if _proxy_http == null:
		_proxy_http = InvoHttp.new()
		_proxy_http.name = "InvoGameServerHttp"
		add_child(_proxy_http)
		_proxy_http.request_errored.connect(_on_request_errored)
	_proxy_http.configure(base.trim_suffix("/"))
	var server: InvoSandboxServer = InvoSandboxServer.new(_proxy_http, "")
	server.set_auth_headers({"Authorization": "Bearer %s" % _client.token()}
			if _client != null and _client.has_token() else {})
	return server


## ---------------------------------------------------------------- sandbox

## The DIRECT sandbox entry (full server API, game secret). Returns null —
## with a loud error — outside the sandbox environment or in a non-debug
## (release/exported) build.
func sandbox() -> InvoSandboxServer:
	if _mock_enabled:
		if _sandbox == null:
			_sandbox = InvoSandboxServer.new(_http, "mock-secret")
		return _sandbox
	if environment != "sandbox":
		push_error(
			"[Invo] Direct mode is sandbox-only. In production your own backend " +
			"holds the game secret (INVO server SDKs on npm/PyPI) — the secret " +
			"must NEVER ship inside a game build.")
		return null
	if not OS.is_debug_build():
		push_error(
			"[Invo] Direct mode is disabled in release builds. A game secret in " +
			"an exported build is exposed to every player — use your backend + " +
			"player tokens (client mode) instead.")
		return null
	if _sandbox == null:
		var secret: String = _resolve_sandbox_secret()
		if secret.is_empty():
			push_error(
				"[Invo] No sandbox game secret configured. Prefer the %s " % SECRET_ENV_VAR +
				"environment variable (never persisted); or set it in Project " +
				"Settings -> Invonetwork -> Sandbox Only (dev only).")
			return null
		_sandbox = InvoSandboxServer.new(_http, secret)
	return _sandbox


func _resolve_sandbox_secret() -> String:
	var from_env: String = OS.get_environment(SECRET_ENV_VAR).strip_edges()
	if not from_env.is_empty():
		return from_env
	return str(ProjectSettings.get_setting(SETTING_SANDBOX_SECRET, "")).strip_edges()


## Sandbox convenience: mint a player token for an existing sandbox player and
## switch the client to it. (In production this mint happens on YOUR backend.)
func login_sandbox(p_email: String, p_phone: String = "", p_name: String = "") -> InvoResult:
	var server: InvoSandboxServer = sandbox()
	if server == null:
		return InvoResult.failure(InvoError.make(
				"Direct sandbox mode unavailable.", "SANDBOX_ONLY", 0))
	_logins_started += 1
	var login: int = _logins_started
	var res: InvoResult = await server.mint_player_token(p_email, p_phone)
	if res.ok and login < _login_done: # a later login was faster
		return InvoPlayerClient._player_changed()
	if res.ok:
		_store_token(str(res.dict().get("token", "")), str(res.dict().get("identity_id", "")), login)
		set_active_player(p_email, p_phone, p_name)
	return res


## Sandbox convenience: create a hosted checkout and open it in the system
## browser. Crediting lands via webhook to YOUR backend; poll get_order_details
## or re-fetch the balance after the player returns.
##
## In production the session comes from YOUR checkout endpoint
## (invonetwork/config/checkout_session_endpoint), which receives
## {player_email, usd_amount} and returns {checkout_url}, as in the Unity SDK.
## When another player signs in meanwhile, no page is opened: SDK_PLAYER_CHANGED.
func open_checkout(p_email: String, usd_amount: Variant) -> InvoResult:
	var player: String = player_email.to_lower()
	var res: InvoResult
	if environment == "production" and not _mock_enabled:
		var endpoint: String = str(ProjectSettings.get_setting(SETTING_CHECKOUT_ENDPOINT, "")).strip_edges()
		if endpoint.is_empty():
			return InvoResult.failure(InvoError.make(
					"Real-money purchases need a server endpoint: set " +
					"invonetwork/config/checkout_session_endpoint.", "NO_CHECKOUT_ENDPOINT", 0))
		res = await _http.post_url(endpoint, {"player_email": p_email, "usd_amount": usd_amount},
				{"Authorization": "Bearer %s" % _client.token()} if _client.has_token() else {})
	else:
		var server: InvoSandboxServer = sandbox()
		if server == null:
			return InvoResult.failure(InvoError.make(
					"Direct sandbox mode unavailable.", "SANDBOX_ONLY", 0))
		res = await server.create_checkout(p_email, usd_amount)
	if player != player_email.to_lower():
		return InvoPlayerClient._player_changed()
	if res.ok:
		var url: String = str(res.dict().get("checkout_url", ""))
		# Scheme allowlist: only ever hand https URLs to the OS. A tampered
		# response must not be able to launch file:// or custom-scheme handlers.
		if not url.begins_with("https://"):
			return InvoResult.failure(InvoError.make(
					"Refusing to open a non-https checkout URL.", "UNSAFE_URL", 0, res.data))
		if not _mock_enabled:
			OS.shell_open(url)
		checkout_opened.emit(url)
	return res


## ------------------------------------------------------------------- mock

## Route every request through the offline mock transport (no network, no
## credentials) — for tests and for trying the UI before you have a sandbox
## account. Debug builds only; a release build refuses (a shipped mock would
## fake commerce results).
func enable_mock() -> void:
	if not OS.is_debug_build():
		push_error("[Invo] The mock transport is for development only and is " +
				"disabled in release builds.")
		return
	_mock_enabled = true
	_http.transport = InvoMock.transport
	if _client != null and not _client.has_token():
		_client.set_token("mock-player-token")


## Return to real transport (still requires configuration/credentials).
func disable_mock() -> void:
	_mock_enabled = false
	_http.transport = Callable()
	_sandbox = null


func is_mock_enabled() -> bool:
	return _mock_enabled


func _on_request_errored(_method: String, _url: String, error: InvoError,
		will_retry: bool) -> void:
	if not will_retry:
		request_failed.emit(error)
