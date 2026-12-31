extends Node
## Two players on one device: A plays, and B signs in while the wallet stays open. Nothing of A
## is shown to B, and nothing A started is done in B's name. INVO is made up.
##   godot --headless res://tests/player_tests.tscn
## Exit code 0 = all passed.

const POTION: Dictionary = {"item_id": "potion", "name": "Potion", "price": "5.00"}

var _passed: int = 0
var _failed: int = 0
var _asked: Array[String] = []       # "path who"
var _slow: Dictionary = {}           # "path who" -> seconds
var _say: Dictionary = {}            # "path who" -> answers, one after the other. The last one stays
var _wallet: InvoWallet
var _balances: Array[String] = []    # what balance_updated said while B was here


func _ready() -> void:
	ProjectSettings.set_setting("invonetwork/config/game_server_url", "https://game.example")
	ProjectSettings.set_setting("invonetwork/config/player_token_endpoint", "https://game.example/token")
	ProjectSettings.set_setting("invonetwork/config/checkout_session_endpoint", "https://game.example/checkout")
	Invo.balance_updated.connect(func(b: Dictionary) -> void:
		if Invo.player_email.begins_with("b"):
			_balances.append(InvoWallet.balance_text(b)))
	for test: Callable in [_test_balance, _test_token, _test_login, _test_login_order, _test_login_ended, _test_same_player, _test_purchase, _test_checkout, _test_collect, _test_send, _test_phone]:
		# The player's email first or their token first: games do both.
		for token_first: bool in [false, true]:
			await _start()
			await test.call(func() -> void: _sign_in("b", token_first))
	_wallet.queue_free()
	_check(_passed + _failed == 60, "every test ran to its end")
	print("\n[tests] %d passed, %d failed" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)


func _test_balance(b_signs_in: Callable) -> void:
	await _until(func() -> bool: return _balance() == "Balance 900 Gems")
	_slow["balance a"] = 0.4
	_slow["balance b"] = 0.1
	Invo.fetch_balance()
	b_signs_in.call()
	_check(_balance() == "Balance -" and _wallet.last_balance.is_empty(), "A's balance is gone at once")
	await _wait(0.8)
	_check(_balance() == "Balance 5 Gems", "B sees their own balance")
	_check(not "900 Gems" in _balances, "A's late balance is not broadcast as B's")
	Invo.set_active_player("a@example.com")
	var early: InvoResult = await Invo.fetch_balance() # A's own token is not set yet
	Invo.set_active_player("b@example.com")
	var again: InvoResult = await Invo.fetch_balance()
	_check(not early.ok and early.error.code == "SDK_PLAYER_CHANGED" and again.ok,
			"no balance with the other player's token, and B's is still good after it")


func _test_token(b_signs_in: Callable) -> void:
	# As in most games: it asks for the player who is signed in when it answers.
	Invo.set_token_provider(func() -> String:
		await _wait(0.2)
		return "token-%s2" % Invo.player_email[0])
	var client: InvoPlayerClient = Invo.client()
	var expired: Dictionary = _answer(401, {"error": "expired", "code": "SDK_TOKEN_EXPIRED"})
	_say["approve a"] = [expired]
	_say["pending a"] = [_answer(200, {"pending": []})]
	_slow["pending a"] = 0.3
	var got: Array[InvoResult] = []
	var settle: Callable = func() -> void: got.append(await client.settle_device_approval("T1", "send", "code"))
	var pending: Callable = func() -> void: got.append(await client.get_pending_actions())
	settle.call()
	pending.call()
	await _wait(0.05)
	b_signs_in.call()
	await _until(func() -> bool: return got.size() == 2)
	_check(not "approve b" in _asked, "a refused call of A is not repeated with B's token")
	_check(client.token() == "token-b", "a new token asked for by A does not replace B's")
	_check(got.size() == 2 and got.all(func(r: InvoResult) -> bool: return not r.ok and r.error.code == "SDK_PLAYER_CHANGED"),
			"both calls of A fail with SDK_PLAYER_CHANGED")


func _test_login(_b_signs_in: Callable) -> void:
	_slow["token a"] = 0.4
	var got: Array[InvoResult] = []
	var login: Callable = func() -> void: got.append(await Invo.login_via_backend({"session": "a"}))
	login.call()
	await Invo.login_via_backend({"session": "b"})
	Invo.set_active_player("b@example.com", "+12025550102", "B")
	await _until(func() -> bool: return not got.is_empty())
	_check(Invo.client().token() == "token-b", "a slow login of A does not replace B's")
	_check(not got.is_empty() and not got[0].ok, "and says that it failed")


func _test_login_order(_b_signs_in: Callable) -> void:
	_slow["token a"] = 0.1
	_slow["token b"] = 0.3
	var got: Array[InvoResult] = []
	for who: String in ["a", "b"]:
		var login: Callable = func() -> void: got.append(await Invo.login_via_backend({"session": who}))
		login.call()
	await _until(func() -> bool: return got.size() == 2)
	_check(Invo.client().token() == "token-b" and got.all(func(r: InvoResult) -> bool: return r.ok),
			"the last login counts, also when the one before it is answered first")


func _test_login_ended(b_signs_in: Callable) -> void:
	await Invo.login_via_backend({"session": "a"})
	b_signs_in.call()
	_asked.clear()
	_say["pending b"] = [_answer(401, {"error": "expired", "code": "SDK_TOKEN_EXPIRED"})]
	await Invo.client().get_pending_actions()
	_check(Invo.client().token() == "token-b" and not "token a" in _asked, "B's ended token is not renewed with A's login")


func _test_same_player(b_signs_in: Callable) -> void:
	Invo.set_active_player("a@example.com", "+12025550109", "A") # only a new phone number
	b_signs_in.call()
	var res: InvoResult = await Invo.fetch_balance()
	_check(res.ok and _balances.has("5 Gems") and not _balances.has("900 Gems"), "B's token is taken for B's")
	await _start()
	_slow["pending a"] = 0.2
	var got: Array[InvoResult] = []
	var ask: Callable = func() -> void: got.append(await Invo.client().get_pending_actions())
	ask.call()
	Invo.set_player_token("token-b") # a list asked with an earlier token is asked for once more
	await _until(func() -> bool: return not got.is_empty())
	_check(got.size() == 1 and got[0].ok and "pending b" in _asked, "a list is asked for again with the new token")


func _test_purchase(b_signs_in: Callable) -> void:
	var store: InvoStorePanel = _wallet._pages["Store"]
	store._confirm_item(POTION)
	_slow["purchase-item a"] = 0.3
	_button(store._confirm, "Buy").pressed.emit()
	b_signs_in.call()
	await _wait(0.7)
	_check(_asked.count("purchase-item a") == 1 and not "purchase-item b" in _asked, "A's purchase is sent once, as A's")
	_check(not is_instance_valid(store._confirm) and not _text(store).contains("Purchase Complete"), "B is not told about it")
	_sign_in("a", false)
	store._confirm_item(POTION)
	await _until(func() -> bool: return _text(store).contains("Purchase Complete"))
	_check(_text(store).contains("Purchase Complete"), "A hears it on return")


func _test_checkout(b_signs_in: Callable) -> void:
	var pages: Array[String] = []
	var opened: Callable = func(url: String) -> void: pages.append(url)
	Invo.checkout_opened.connect(opened)
	var store: InvoStorePanel = _wallet._pages["Store"]
	_slow["checkout a"] = 0.3
	_say["checkout a"] = [_answer(200, {"checkout_url": "http://refused.example"})] # never opens a page here
	store._buy_pack({"price_usd": "10.00"})
	b_signs_in.call()
	await _wait(0.6)
	Invo.checkout_opened.disconnect(opened)
	_check(pages.is_empty() and store._message.text.is_empty(), "the checkout of A opens nothing and says nothing to B")
	_slow["checkout b"] = 0.2
	_say["checkout b"] = _say["checkout a"]
	var got: Array[InvoResult] = []
	var ask: Callable = func() -> void: got.append(await Invo.open_checkout("b@example.com", "10.00"))
	ask.call()
	_sign_in("a", false)
	await _until(func() -> bool: return not got.is_empty())
	_check(not got.is_empty() and not got[0].ok and got[0].error.code == "SDK_PLAYER_CHANGED", "open_checkout opens no page for another player")


func _test_collect(b_signs_in: Callable) -> void:
	_sign_in("a", false) # once more, as after a restart of the game's server
	var collect: InvoCollectPanel = _wallet._pages["Collect"]
	_wallet.show_panel("Collect")
	await _until(func() -> bool: return _button(collect, "Collect") != null)
	_slow["pending b"] = 0.3
	b_signs_in.call()
	await get_tree().process_frame
	_check(_button(collect, "Collect") == null, "A's list is gone at once")
	await _wait(0.6)
	_check(_button(collect, "Collect") == null and "pending b" in _asked, "B gets their own list")
	_sign_in("a", false)
	await _until(func() -> bool: return _button(collect, "Collect") != null)
	_button(collect, "Collect").pressed.emit()
	await _until(func() -> bool: return "begin a" in _asked)
	b_signs_in.call()
	_check(collect._list_page.visible and collect._approval._device_code.is_empty(), "the approval of A ends")
	await _wait(2.5)
	_check(not _asked.any(func(what: String) -> bool: return what.begins_with("poll")), "and is not asked about any more")


func _test_send(b_signs_in: Callable) -> void:
	for id: String in ["Send", "Transfer"]:
		if Invo.player_email.begins_with("b"):
			await _start()
		var move: InvoMovePanel = _wallet._pages[id]
		var path: String = "initiate-" + id.to_lower()
		_wallet.show_panel(id)
		await _until(func() -> bool: return not move._game.is_empty())
		if move._phone != null:
			move._phone.text = "+12025550133"
		move._amount.text = "77"
		await move._on_continue()
		_check(move._steps[1].visible, id + ": A sees the review")
		b_signs_in.call()
		await get_tree().process_frame
		_check(move._steps[0].visible and move._amount.text.is_empty() and move._txn.is_empty() and move._request_id.is_empty()
				and (move._phone == null or move._phone.text.is_empty()), id + ": B starts from the beginning")
		_sign_in("a", false)
		await _until(func() -> bool: return not move._game.is_empty())
		_slow[path + " a"] = 0.3
		if move._phone != null:
			move._phone.text = "+12025550133"
		move._amount.text = "77"
		move._on_continue()
		b_signs_in.call()
		await _wait(0.6)
		_check(move._steps[0].visible and not move._continue.disabled and move._txn.is_empty(), id + ": a late answer for A shows B nothing")


func _test_phone(b_signs_in: Callable) -> void:
	var phone: InvoPhonePanel = _wallet._pages["Phone"]
	_wallet.show_panel("Phone")
	_slow["phone a"] = 0.3
	_say["phone a"] = [_answer(200, {"status": "updated", "identity_rekeyed": true, "player_token": "token-a3", "identity_id": "i"})]
	phone._new_phone.text = "+12025550199"
	phone._on_update()
	b_signs_in.call()
	await _wait(0.6)
	_check(Invo.player_phone == "+12025550102" and Invo.client().token() == "token-b", "A's new number and token do not become B's")
	_check(phone._form.visible and not phone._update.disabled and not _text(phone).contains("0199"), "B sees the empty form")


# ---- The made-up INVO

func _transport(_method: String, url: String, headers: Dictionary, body: Variant) -> Dictionary:
	var path: String = url.split("?", true, 1)[0]
	var token: String = str(headers.get("Authorization", ""))
	var who: String = "b" if token.contains("token-b") else "a"
	if path.ends_with("/token"):
		who = body["session"]
	var what: String = "%s %s" % [path.get_file(), who]
	_asked.append(what)
	if _slow.has(what):
		await _wait(_slow[what])
	if _say.has(what):
		return _say[what].pop_front() if _say[what].size() > 1 else _say[what][0]
	match path.get_file():
		"token":
			return _answer(200, {"token": "token-" + who})
		"balance":
			return _answer(200, {"balances": [{"available_balance": "900.00" if who == "a" else "5.00", "currency_name": "Gems"}]})
		"pending":
			return _answer(200, {"pending": [] if who == "b" else [{"transfer_id": "T1", "kind": "receiving_confirm", "flow": "send", "amount": "77.00", "currency": "Gems"}]})
		"purchase-item":
			return _answer(200, {"status": "success", "order_id": "ORD", "new_balance": "1.00"})
		"order-details":
			return _answer(200, {"state": "sold", "order": {"order_id": "ORD", "status": "completed"}})
		"poll":
			return _answer(400, {"error": "authorization_pending"})
	return await InvoMock.transport(_method, url, headers, body)


static func _answer(status: int, body: Dictionary) -> Dictionary:
	return {"status": status, "headers": {}, "body": body}


# ---- Helpers

func _start() -> void:
	if is_instance_valid(_wallet):
		_wallet.queue_free()
	await _wait(0.5) # what is still on its way
	if DirAccess.dir_exists_absolute(InvoPendingSale.folder):
		for f: String in DirAccess.get_files_at(InvoPendingSale.folder):
			DirAccess.remove_absolute(InvoPendingSale.folder.path_join(f))
	_slow.clear()
	_say.clear()
	Invo.disable_mock()
	Invo.setup("production", "1001")
	Invo._http.transport = _transport
	Invo.set_token_provider(Callable())
	_sign_in("a", false)
	Invo.commerce()
	Invo._proxy_http.transport = _transport
	_wallet = (load("res://addons/invonetwork/ui/invo_wallet.tscn") as PackedScene).instantiate()
	add_child(_wallet)
	await get_tree().process_frame
	_wallet.open("Store")
	await _wait(0.1)
	_asked.clear()
	_balances.clear()


func _sign_in(who: String, token_first: bool) -> void:
	if token_first:
		Invo.set_player_token("token-" + who)
	Invo.set_active_player(who + "@example.com", "+1202555010" + ("1" if who == "a" else "2"), who.to_upper())
	if not token_first:
		Invo.set_player_token("token-" + who)


func _balance() -> String:
	return (_wallet._pages["Store"] as InvoStorePanel)._balance.text


func _button(node: Node, text: String) -> Button:
	for b: Node in node.find_children("*", "Button", true, false):
		if (b as Button).text == text and not b.is_queued_for_deletion():
			return b
	return null


func _text(node: Node) -> String:
	var out: String = ""
	for l: Node in node.find_children("*", "Label", true, false):
		out += (l as Label).text + "\n"
	for l: Node in node.find_children("*", "LineEdit", true, false):
		out += (l as LineEdit).text + "\n"
	return out


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _until(condition: Callable) -> void:
	var end: int = Time.get_ticks_msec() + 5000
	while not condition.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _check(condition: bool, test_name: String) -> void:
	if condition:
		_passed += 1
		print("  ok   ", test_name)
	else:
		_failed += 1
		print("  FAIL ", test_name)
