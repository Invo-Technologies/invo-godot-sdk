extends Node
## Item sales whose answer gets lost, played through the store's own screens against
## a made-up INVO that charges once per client_request_id. Never a second charge, and
## the player is never locked out.
##   godot --headless res://tests/sale_tests.tscn
## Exit code 0 = all passed.

const EMAIL: String = "Player@Example.com"
const SWORD: Dictionary = {"item_id": "sword", "name": "Sword", "price": "50.00"}
const POTION: Dictionary = {"item_id": "potion", "name": "Potion", "price": "5.00"}
const NOT_FOUND: Dictionary = {"status": 404, "headers": {}, "body": {"message": "Order not found"}}

var _passed: int = 0
var _failed: int = 0

# The made-up INVO.
var _sent: Array[Dictionary] = []   # every purchase that was sent
var _charged: Dictionary = {}       # client_request_id -> price
var _statuses: Dictionary = {}      # client_request_id -> status of its order
var _script: Array = []             # what to do with the next purchases, see _purchase()
var _order_answer: Variant = null   # what order-details answers instead
var _open_sales: Variant = null     # what the game's server answers for /api/open-sales
var _asked: int = 0                 # how often order-details was asked


func _ready() -> void:
	if "find-sale" in OS.get_cmdline_user_args():
		# Started by _test_restart(): another process, so nothing but the file is left.
		var found: InvoPendingSale = InvoPendingSale.find("1001", "sandbox", EMAIL, "sword")
		print("FOUND " + (found.id if found != null and found.unsure else "nothing"))
		get_tree().quit()
		return
	_run_all()


func _run_all() -> void:
	await get_tree().process_frame
	ProjectSettings.set_setting("invonetwork/sandbox_only/game_secret", "made-up-for-tests")
	for test: Callable in [_test_lost_then_bought, _test_reopened, _test_restart, _test_in_flight, _test_sold_unseen, _test_own_screen, _test_price_changed,
			_test_two_refusals, _test_not_enough, _test_refused_first, _test_not_an_answer, _test_statuses,
			_test_no_status, _test_no_code, _test_never_sold, _test_two_items, _test_two_players,
			_test_not_saved, _test_unreadable, _test_what_is_saved, _test_production, _test_second_device,
			_test_unreadable_production, _test_store_without_answer]:
		await _start("sandbox")
		await test.call()
		(_store._wallet as Node).queue_free()
		await get_tree().process_frame
	_clean()
	# A script error ends a test without failing it. Change the number when you add a check.
	_check(_passed + _failed == 159, "every test ran to its end")
	print("\n[tests] %d passed, %d failed" % [_passed, _failed])
	if _failed > 0:
		get_tree().quit(1)
		return
	# Then two players on one device. That scene ends the run.
	get_tree().change_scene_to_file("res://tests/player_tests.tscn")


# ---- The tests

func _test_lost_then_bought() -> void:
	_script = ["lost"]
	await _buy(SWORD)
	_check(_label() == InvoPlayerCopy.CHECKING_PURCHASE and _button_text() == "Try Again", "lost answer: says it is being checked")
	_check(_sent.size() == 1, "a purchase is sent once per tap, never again by itself")
	_button().pressed.emit()
	await _settled()
	_check(_ids().size() == 1 and _charged.size() == 1 and _is_sold(), "try again: the same ID, one charge")
	_check(_files().size() == 1 and _buttons() == ["Done"], "sold: saved until Done, the only button")
	await _done()
	_check(_files().is_empty(), "after Done nothing stays saved")
	await _buy(SWORD)
	_check(_ids().size() == 2 and _charged.size() == 2, "the next purchase has its own ID")


func _test_reopened() -> void:
	_script = ["never"] # it never reached INVO: sending it again would be the first charge
	await _buy(SWORD)
	await _open(SWORD)
	_check(_sent.size() == 1 and _asked == 1, "opening the screen again asks, and sends nothing")
	_check(_label() == InvoPlayerCopy.CHECKING_PURCHASE, "the reopened screen says it is being checked")
	_button().pressed.emit()
	await _settled()
	_check(_sent.size() == 2 and _ids().size() == 1 and _charged.size() == 1, "reopened screen: the same ID, one charge")
	_script = ["lost"]
	await _buy(POTION)
	await _open(POTION)
	_check(_is_sold() and _charged.size() == 2 and _sent.size() == 3,
			"reopened after a lost answer: shown as bought without sending")


func _test_restart() -> void:
	_script = ["lost"]
	await _buy(SWORD)
	var said: Array = []
	OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
			"res://tests/sale_tests.tscn", "--", "find-sale"], said)
	_check(str(said[0]).contains("FOUND " + str(_sent[0]["client_request_id"])), "another process finds the same sale")
	_order_answer = {"network_error": true}
	await _new_wallet()
	await _buy(SWORD)
	_check(_sent.size() == 2 and _ids().size() == 1 and _charged.size() == 1, "after a restart: the same ID, one charge")


func _test_in_flight() -> void:
	_script = ["slow"]
	_store._confirm_item(SWORD)
	_button().pressed.emit()
	_store._confirm_item(SWORD) # closed and opened again before the answer
	_button().pressed.emit()
	_check(_sent.size() == 1, "a second screen does not send a sale that is on its way")
	await get_tree().create_timer(0.6).timeout
	_check(_charged.size() == 1, "the answer counts although its screen was closed")
	_button().pressed.emit()
	await _settled()
	_check(_ids().size() == 1 and _charged.size() == 1, "the second screen still has the ID of the sale it shows")


# Only Done counts as seen. After anything else the next opening says "sold" first, with no Buy.
func _test_sold_unseen() -> void:
	for how: String in ["sheet closed", "wallet closed", "tab changed", "wallet freed", "scene changed", "question"]:
		for late: bool in [false, true]: # before the answer, or while the message is there
			await _start("sandbox")
			var shown: String = "sold unseen (%s%s): " % [how, ", after the message came" if late else ""]
			if how == "question":
				_script = ["lost"]
				await _buy(SWORD)
				_order_answer = "slow"
			else:
				_script = ["slow"]
			_store._confirm_item(SWORD)
			if how != "question":
				_button().pressed.emit()
			await get_tree().create_timer(1.8 if late else 0.1).timeout
			_check(_is_sold() == late, shown + "the message stays")
			_leave(how)
			await get_tree().create_timer(0.8).timeout
			_order_answer = null
			if how in ["wallet freed", "scene changed"]:
				await _new_wallet()
			_store._wallet.open("Store")
			await _open(SWORD)
			_check(_is_sold() and _charged.size() == 1, shown + "the next opening says so, with no Buy")
			await _done()
			_check(_files().is_empty(), shown + "Done ends it")
			await _buy(SWORD)
			_check(_is_sold() and _charged.size() == 2, shown + "after that the player can buy another one")


func _leave(how: String) -> void:
	var wallet: InvoWallet = _store._wallet
	match how:
		"wallet closed":
			wallet.close()
		"tab changed":
			wallet.show_panel("Send")
		"wallet freed":
			wallet.free()
		"scene changed":
			wallet.queue_free()
		_:
			_store._confirm.queue_free()


# A screen of the studio's own that never says anything: sold counts as seen.
func _test_own_screen() -> void:
	var ids: Array[String] = []
	for i: int in 2:
		var sale: InvoPendingSale = InvoPendingSale.find("1001", "sandbox", EMAIL, "sword")
		if sale == null:
			sale = InvoPendingSale.create("1001", "sandbox", EMAIL, "sword", 1, "50.00")
		sale.start_send()
		sale.settle(await Invo.commerce().purchase_item(sale.id, EMAIL, "P", "sword", "Sword", 1, "50.00", "50.00"))
		ids.append(sale.id)
	_check(ids[0] != ids[1] and _charged.size() == 2, "two purchases in a row with nobody listening: two IDs, two charges")
	# With seen = false it waits for mark_seen(), which leaves the player's next sale alone.
	var kept: InvoPendingSale = InvoPendingSale.create("1001", "sandbox", EMAIL, "sword", 1, "50.00")
	kept.start_send()
	var end: InvoPendingSale.End = kept.settle(await Invo.commerce().purchase_item(kept.id, EMAIL, "P", "sword", "Sword", 1, "50.00", "50.00"), false)
	_check(end == InvoPendingSale.End.SOLD and _files().size() == 1, "seen = false: sold, and still saved")
	kept.mark_seen()
	_check(_files().is_empty(), "mark_seen ends it")
	InvoPendingSale.create("1001", "sandbox", EMAIL, "sword", 1, "50.00").start_send()
	kept.mark_seen()
	_check(_files().size() == 1, "a second mark_seen leaves the next sale alone")


func _test_price_changed() -> void:
	_script = ["never"]
	await _buy(SWORD)
	var dearer: Dictionary = SWORD.merged({"price": "80.00"}, true)
	await _open(dearer)
	_check(_has_label("50 " + _store._wallet.currency_name()), "an open sale is shown with its own price")
	_button().pressed.emit()
	await _settled()
	_check(_sent[1]["unit_price"] == "50.00" and _sent[1]["total_price"] == "50.00" and _ids().size() == 1, "and goes out at that price")
	await _buy(dearer)
	_check(_sent[2]["unit_price"] == "80.00" and _ids().size() == 2, "the next sale has today's price")


func _test_two_refusals() -> void:
	var no: Dictionary = _answer(400, {"error_code": "PRICE_CHANGED", "message": "m"})
	_script = ["lost", no, no]
	_order_answer = {"network_error": true}
	for i: int in 3:
		await _buy(SWORD)
		_check(_files().size() == 1 and _label() == InvoPlayerCopy.CHECKING_PURCHASE, "lost, then refused: still open, try %d" % (i + 1))
	await _buy(SWORD)
	_check(_ids().size() == 1 and _charged.size() == 1, "lost, then refused twice: one charge")


func _test_not_enough() -> void:
	_script = [_answer(400, {"message": "Insufficient balance for this purchase", "required_amount": "50.00", "current_balance": "1.00"})]
	await _buy(SWORD)
	_check(_files().is_empty() and _label() == "You do not have enough balance for this item.", "not enough coins: over")
	_script = ["never", _answer(400, {"message": "m", "required_amount": "50.00"})]
	await _buy(SWORD)
	_order_answer = {"network_error": true}
	await _buy(SWORD)
	_check(_files().is_empty(), "not enough coins ends an unsure sale too")
	_script = [_answer(429, {"error": "insufficient_balance_blocked", "message": "Insufficient balance", "retry_after": 1})]
	await _buy(SWORD)
	_check(_files().size() == 1, "429 insufficient_balance_blocked: kept")


func _test_refused_first() -> void:
	_script = [_answer(400, {"message": "Player has no balance in this app"})]
	await _buy(SWORD)
	_check(_files().is_empty() and _label() == "That purchase could not be completed.", "a clear refusal of the first try ends the sale")
	for status: int in [401, 403, 429]:
		_script = [_answer(status, {"message": "m", "retry_after": 1})]
		await _buy(SWORD)
		_check(_files().size() == 1 and _label() != InvoPlayerCopy.CHECKING_PURCHASE, "%d on the first try: kept, with the real reason" % status)
	_script = [_answer(409, {"error_code": "PHONE_SHARE_APPROVAL_REQUIRED", "message": "m"})]
	await _buy(SWORD)
	_check(_files().size() == 1 and _label().contains("shared with another account"), "phone share on the first try: the real reason")
	_check(_ids().size() == 2, "a sale refused for now keeps its ID")
	_script = [_answer(400, {"error_code": "INVALID_ITEM", "message": "m"})]
	await _buy(SWORD)
	_check(_files().is_empty(), "every try clearly refused: over")


func _test_not_an_answer() -> void:
	_order_answer = {"network_error": true}
	for body: Variant in [null, "<html>ok</html>", {}, {"status": "success"}, {"status": "success", "order_id": ""}, []]:
		_script = [_answer(200, body)]
		await _buy(SWORD)
		_check(_files().size() == 1 and _label() == InvoPlayerCopy.CHECKING_PURCHASE, "200 without an order: kept %s" % JSON.stringify(body))
	for status: int in [404, 429, 500, 502, 503]:
		_script = [_answer(status, "<html>no</html>")]
		await _buy(SWORD)
		_check(_files().size() == 1, "%d from something in between: kept" % status)
	_check(_ids().size() == 1, "all with the same ID")


func _test_statuses() -> void:
	for status: String in ["completed", "refunded", "cancelled", "failed", "processing", "made-up"]:
		_order_answer = null
		_script = ["lost"]
		await _buy(SWORD)
		var id: String = _sent[-1]["client_request_id"]
		_statuses[id] = status
		_order_answer = {"network_error": true} # so the purchase itself has to answer
		await _buy(SWORD)
		_check(_sent[-1]["client_request_id"] == id, "%s: the same ID" % status)
		match status:
			"completed":
				_check(_is_sold()
						and _label() == "This purchase already went through.", "completed: shown as bought")
			"refunded", "cancelled", "failed":
				_check(_files().is_empty() and _button_text() == "Buy" and _label().contains("new purchase"), "%s: over, and says so" % status)
			_:
				_check(_files().size() == 1 and _label() == InvoPlayerCopy.CHECKING_PURCHASE, "%s: not known, so kept" % status)
				_clean()


func _test_no_status() -> void:
	_script = ["lost", _answer(409, {"error_code": "DUPLICATE_REQUEST", "message": "m"})]
	await _buy(SWORD)
	_order_answer = {"network_error": true}
	await _open(SWORD)
	_order_answer = null
	_button().pressed.emit()
	await _settled()
	_check(_is_sold(), "409 without a status: the order says how it ended")
	for more: Dictionary in [{}, {"original_status": null}, {"original_status": ""}, {"original_status": 7}]:
		_order_answer = {"network_error": true}
		_script = [_answer(409, {"error_code": "DUPLICATE_REQUEST", "message": "m"}.merged(more))]
		await _buy(POTION)
		_check(_files().size() == 1, "409 without a status and no order: kept %s" % JSON.stringify(more))


func _test_no_code() -> void:
	_order_answer = {"network_error": true}
	for body: Dictionary in [{"message": "Duplicate client_request_id. Purchase already processed or pending."},
			{"error_code": "IDEMPOTENCY_IN_PROGRESS", "message": "Duplicate"}]:
		_script = [_answer(409, body)]
		await _buy(SWORD)
		_check(_files().size() == 1 and _button_text() == "Try Again", "the word duplicate is no sale: %s" % JSON.stringify(body))
	var plain: InvoError = InvoError.from_response(409, {"message": "Duplicate client_request_id for this app."})
	_check(not plain.is_duplicate_request(), "is_duplicate_request goes by the code")
	_check(InvoPlayerCopy.send(plain).contains("may already") and InvoPlayerCopy.transfer(plain).contains("may already"),
			"a repeated send or transfer has no code: says it may have started")


func _test_never_sold() -> void:
	_script = ["never", "never"]
	await _buy(SWORD)
	InvoPendingSale.clock_shift += 14 * 60
	await _buy(SWORD)
	InvoPendingSale.clock_shift += 14 * 60
	await _open(SWORD)
	_check(_files().size() == 1, "not found 14 minutes after the LAST try: kept")
	InvoPendingSale.clock_shift += 60
	_order_answer = _answer(404, {"message": "Cannot GET /api/item-purchases/order-details", "error": "Not Found"})
	await _open(SWORD)
	_check(_files().size() == 1, "404 from something else: kept")
	_order_answer = null
	await _open(SWORD.merged({"price": "80.00"}, true))
	_check(_files().is_empty() and _button_text() == "Buy" and _has_label("80 " + _store._wallet.currency_name()),
			"not found 15 minutes after the last try: a new sale at today's price")
	Invo.setup("sandbox", "")
	Invo._http.transport = _transport
	_script = ["never"]
	await _buy(SWORD)
	InvoPendingSale.clock_shift += 3600
	await _open(SWORD)
	_check(_files().size() == 1, "without a Game ID nobody knows whose 404 it is: kept")


func _test_two_items() -> void:
	_script = ["never", "never"]
	await _buy(SWORD)
	await _buy(POTION)
	_check(_files().size() == 2 and _ids().size() == 2, "two items can be open at once")
	await _buy(SWORD)
	await _buy(POTION)
	_check(_sent[0]["client_request_id"] == _sent[2]["client_request_id"] and _sent[2]["item_id"] == "sword"
			and _sent[1]["client_request_id"] == _sent[3]["client_request_id"] and _sent[3]["item_id"] == "potion",
			"each goes on with its own ID")
	await _done()
	_check(_charged.size() == 2 and _files().is_empty(), "two items, two charges")


func _test_two_players() -> void:
	_script = ["never"]
	await _buy(SWORD)
	_store._confirm_item(SWORD)
	await _settled()
	var open: Button = _button()
	Invo.set_active_player("other@example.com", "", "O")
	open.pressed.emit() # in the frame in which the screen closes
	await get_tree().process_frame
	_check(_sent.size() == 1 and _button_text() == "Buy", "another player signed in: the open screen sends nothing")
	await _buy(SWORD)
	await _done()
	_check(_ids().size() == 2 and _files().size() == 1, "another player has a sale of their own")
	Invo.set_active_player(" player@example.COM ", "", "P")
	await _buy(SWORD)
	_check(_sent[-1]["client_request_id"] == _sent[0]["client_request_id"], "the same email in other letters is the same player")


func _test_not_saved() -> void:
	# A file where the folder should be: nothing can be written.
	var good: String = InvoPendingSale.folder
	InvoPendingSale.folder = "user://not_a_folder"
	FileAccess.open("user://not_a_folder", FileAccess.WRITE).close()
	await _buy(SWORD)
	_check(_sent.is_empty() and _label() == InvoPlayerCopy.PURCHASE_NOT_SAVED, "the sale can't be saved: nothing is sent")
	DirAccess.remove_absolute("user://not_a_folder")
	InvoPendingSale.folder = good
	_button().pressed.emit()
	await _settled()
	_check(_charged.size() == 1, "it can be saved again: sold")


func _test_unreadable() -> void:
	_script = ["never"]
	await _buy(SWORD)
	_break_file()
	var sale: InvoPendingSale = InvoPendingSale.find("1001", "sandbox", EMAIL, "sword")
	_check(sale != null and sale.unreadable and not sale.start_send(), "a file that can't be read is not 'no open sale'")
	await _buy(SWORD)
	await _done()
	_check(_charged.size() == 1 and _files(".json").is_empty() and _files().size() == 1,
			"sandbox mode without a server: moved aside, and goes on")
	# Windows can stop between removing the old file and naming the new one.
	_script = ["never"]
	await _buy(POTION)
	var path: String = InvoPendingSale.find("1001", "sandbox", EMAIL, "potion").path()
	DirAccess.rename_absolute(path, path + ".new")
	await _buy(POTION)
	_check(_sent[-1]["client_request_id"] == _sent[-2]["client_request_id"], "stopped while saving: the complete new file counts")


func _test_what_is_saved() -> void:
	Invo.set_player_token("secret-player-token")
	_script = ["lost"]
	await _buy(SWORD)
	var file: String = _files()[0]
	var text: String = FileAccess.get_file_as_string(InvoPendingSale.folder.path_join(file))
	for never: String in ["example.com", "made-up-for-tests", "secret-player-token"]:
		_check(not text.to_lower().contains(never) and not file.contains(never), "not in the file or its name: %s" % never)


func _test_production() -> void:
	await _start("production")
	_script = ["never"]
	await _buy(SWORD)
	InvoPendingSale.clock_shift += 24 * 3600
	await _open(SWORD)
	_check(_files().size() == 1, "through a server a raw 404 says nothing, however old the sale is")
	for state: String in ["unsure", "made-up"]:
		_order_answer = _answer(200, {"state": state})
		await _open(SWORD)
		_check(_files().size() == 1, "the server says %s: kept" % state)
	_order_answer = _answer(200, {"state": "not_sold"})
	await _open(SWORD)
	_check(_files().is_empty() and _sent.size() == 1 and _button_text() == "Buy", "the server says not_sold: over, nothing sent")
	for pair: Array in [["sold", "Done"], ["over", "Buy"]]:
		_script = ["lost"]
		await _buy(SWORD)
		_order_answer = _answer(200, {"state": pair[0], "order_id": "o"})
		await _open(SWORD)
		_check(_files().size() == (1 if pair[0] == "sold" else 0) and _button_text() == pair[1], "the server says %s" % pair[0])


func _test_second_device() -> void:
	await _start("production")
	_charged["first-device"] = "40.00"
	_script = [_answer(400, {"error_code": "SALE_OPEN", "message": "m", "sale": {"client_request_id": "first-device",
			"item_id": "sword", "item_quantity": 1, "unit_price": "40.00"}})]
	_order_answer = _answer(200, {"state": "unsure"})
	await _buy(SWORD)
	_check(_sent.size() == 1 and _has_label("40 " + _store._wallet.currency_name()), "the open sale of another device is shown, not sent")
	_button().pressed.emit()
	await _settled()
	_check(_sent[1]["client_request_id"] == "first-device" and _charged.size() == 1 and _is_sold(),
			"a tap finishes it: one charge")
	# The first SALE_OPEN gets lost. The server knows this ID was never sold, so its sale is taken over.
	_script = ["never", _answer(400, {"error_code": "SALE_OPEN", "message": "m", "sale": {"client_request_id": "x",
			"item_id": "sword", "item_quantity": 1, "unit_price": "40.00"}})]
	await _buy(SWORD)
	await _buy(SWORD)
	var taken: InvoPendingSale = InvoPendingSale.find("1001", "production", EMAIL, "sword")
	_check(taken != null and taken.id == "x" and taken.unsure and _sent.size() == 4, "the server's sale replaces an unsure one that was never sold")
	# The same answer to the question, when the screen opens.
	_order_answer = _answer(400, {"error_code": "SALE_OPEN", "message": "m", "sale": {"client_request_id": "y",
			"item_id": "sword", "item_quantity": 2, "unit_price": "41.00"}})
	await _open(SWORD)
	taken = InvoPendingSale.find("1001", "production", EMAIL, "sword")
	_check(taken.id == "y" and taken.quantity == 2 and _sent.size() == 4 and _has_label("82 " + _store._wallet.currency_name()),
			"SALE_OPEN from order-details: that sale is shown, nothing sent")
	_order_answer = _answer(200, {"state": "unsure"})
	# An answer that names no sale replaces nothing.
	_script = [_answer(400, {"error_code": "SALE_OPEN", "message": "m"})]
	await _buy(SWORD)
	taken = InvoPendingSale.find("1001", "production", EMAIL, "sword")
	_check(taken != null and taken.id == "y", "SALE_OPEN without a sale: the own sale stays")


func _test_unreadable_production() -> void:
	await _start("production")
	_script = ["lost"]
	await _buy(SWORD)
	var id: String = _sent[0]["client_request_id"]
	for answer: Dictionary in [NOT_FOUND, _answer(200, {}), {"network_error": true}]:
		_break_file("production")
		_open_sales = answer
		await _open(SWORD)
		_check(_button() == null and _store._message.text == InvoPlayerCopy.PURCHASE_NOT_READABLE, "unreadable, and the server can't tell: not sold")
	_open_sales = _answer(200, {"sales": [{"client_request_id": "p", "item_id": "potion", "item_quantity": 1, "unit_price": "5.00"},
			{"client_request_id": id, "item_id": "sword", "item_quantity": 1, "unit_price": "50.00"}]})
	_order_answer = _answer(200, {"state": "unsure"})
	await _buy(SWORD)
	_check(_sent[-1]["client_request_id"] == id and _charged.size() == 1, "rebuilt from the server: the same ID, one charge")
	_script = ["never"]
	await _buy(SWORD)
	_break_file("production")
	_open_sales = _answer(200, {"sales": []})
	await _buy(SWORD)
	_check(_charged.size() == 2, "the server has no open sale: the shop opens again")


func _test_store_without_answer() -> void:
	# A slow answer about one sale leaves the file of the player's next sale alone.
	var sold: InvoResult = InvoResult.success({"raw": {"state": "sold"}})
	var old: InvoPendingSale = InvoPendingSale.create("1", "sandbox", "two", "potion", 1, "5.00")
	old.start_send()
	old.settle(InvoResult.failure(InvoError.make("lost", "", 0)))
	var same: InvoPendingSale = InvoPendingSale.find("1", "sandbox", "two", "potion")
	_check(same.settle_from_order(sold, InvoPendingSale.now(), same.tries) == InvoPendingSale.End.SOLD, "the second screen learns it is sold")
	var next: InvoPendingSale = InvoPendingSale.create("1", "sandbox", "two", "potion", 1, "5.00")
	next.start_send()
	next.settle(InvoResult.failure(InvoError.make("lost", "", 0)))
	old.settle_from_order(sold, InvoPendingSale.now(), old.tries)
	_check(_saved_id("two") == next.id, "the old answer leaves the next sale's file alone")
	old.settle(InvoResult.failure(InvoError.from_response(400, {"message": "m", "required_amount": "5"}, "")))
	old.settle(InvoResult.failure(InvoError.from_response(401, {"message": "m"}, "")))
	_check(not old.start_send() and not old.take_over({"client_request_id": "x", "item_id": "potion", "item_quantity": 1, "unit_price": "5.00"})
			and _saved_id("two") == next.id, "nothing else of the old sale changes it either")
	# The server's sale can't be saved: the own sale stays.
	DirAccess.make_dir_absolute(next.path() + ".new")
	_check(next.settle(InvoResult.failure(InvoError.from_response(400, {"error_code": "SALE_OPEN", "message": "m"}, ""))) == InvoPendingSale.End.OPEN
			and not next.take_over({"client_request_id": "x", "item_id": "potion", "item_quantity": 1, "unit_price": "5.00"})
			and _saved_id("two") == next.id and next.unsure, "can't save the other sale: the own one stays")
	DirAccess.remove_absolute(next.path() + ".new")
	next.settle_from_order(sold, InvoPendingSale.now(), next.tries)
	# A slow "not sold" about the time before the last try says nothing about that try,
	# also within one second.
	var late: InvoPendingSale = InvoPendingSale.create("1", "sandbox", "late", "potion", 1, "5.00")
	var not_sold: InvoResult = InvoResult.success({"raw": {"state": "not_sold"}})
	late.start_send()
	late.settle(InvoResult.failure(InvoError.make("lost", "", 0)))
	var asked_at: int = InvoPendingSale.now()
	var tries: int = late.tries
	late.start_send()
	late.settle(InvoResult.failure(InvoError.make("lost", "", 0)))
	late.sent_at = asked_at
	late._save()
	_check(late.settle_from_order(not_sold, asked_at, tries) == InvoPendingSale.End.OPEN
			and InvoPendingSale.find("1", "sandbox", "late", "potion") != null, "an answer from before the last try is ignored")
	_check(late.settle_from_order(not_sold, asked_at, late.tries) == InvoPendingSale.End.NEVER_SOLD, "a fresh one counts")
	_check(InvoPendingSale.hash_of(" P@Example.com ") == InvoPendingSale.hash_of("p@example.com")
			and InvoPendingSale.hash_of("AbC") != InvoPendingSale.hash_of("abc"), "an email in any case is one player, two IDs are two")
	# The plugin's own mock behaves the same.
	InvoMock.reset()
	Invo.enable_mock()
	var server: InvoSandboxServer = Invo.sandbox()
	var first: InvoResult = await server.purchase_item("m1", "p@example.com", "P", "s", "S", 1, "5.00", "5.00")
	var again: InvoResult = await server.purchase_item("m1", "p@example.com", "P", "s", "S", 1, "5.00", "5.00")
	var order: InvoResult = await server.get_item_order_details("", "", "m1")
	_check(first.ok and again.error.is_duplicate_request() and order.dict()["order"]["status"] == "completed"
			and InvoMock.purchases == 1, "the mock charges once per ID")
	Invo.disable_mock()


# ---- The made-up INVO, and the game's server in front of it

func _transport(method: String, url: String, headers: Dictionary, body: Variant) -> Dictionary:
	var path: String = url.split("?", true, 1)[0]
	if path.ends_with("/api/open-sales"):
		return _open_sales if _open_sales != null else NOT_FOUND
	if path.ends_with("/item-purchases/order-details"):
		_asked += 1
		if _order_answer is Dictionary:
			return _order_answer
		if _order_answer == "slow":
			await get_tree().create_timer(0.4).timeout
		var id: String = url.get_slice("client_request_id=", 1).uri_decode()
		return _answer(200, {"order": {"order_id": "ORD", "status": _statuses.get(id, "completed")}}) if _charged.has(id) else NOT_FOUND
	if path.ends_with("/purchase-item"):
		return await _purchase(body)
	return InvoMock.transport(method, url, headers, body)


# "never": it does not arrive. "lost": sold, and the answer gets lost. "slow": sold,
# half a second later. A Dictionary: that answer, and nothing sold.
func _purchase(body: Dictionary) -> Dictionary:
	_sent.append(body)
	var what: Variant = _script.pop_front() if not _script.is_empty() else "sell"
	if what is Dictionary:
		return what
	if what == "never":
		return {"network_error": true, "message": "cut off"}
	if what == "slow":
		await get_tree().create_timer(0.4).timeout
	var id: String = body["client_request_id"]
	if _charged.has(id):
		return _answer(409, {"message": "Duplicate client_request_id. Purchase already processed or pending.",
				"error_code": "DUPLICATE_REQUEST", "original_status": _statuses.get(id, "completed")})
	_charged[id] = body["total_price"]
	if what == "lost":
		return {"network_error": true, "timeout": true}
	return _answer(200, {"status": "success", "transaction_id": "T", "order_id": "ORD", "new_balance": "1.00"})


static func _answer(status: int, body: Variant) -> Dictionary:
	return {"status": status, "headers": {}, "body": body}


# ---- Help

var _store: InvoStorePanel


func _start(environment: String) -> void:
	_clean()
	_sent.clear()
	_charged.clear()
	_statuses.clear()
	_script = []
	_order_answer = null
	_open_sales = null
	_asked = 0
	Invo.disable_mock()
	ProjectSettings.set_setting("invonetwork/config/game_server_url", "https://game.example")
	Invo.setup(environment, "1001")
	Invo._http.transport = _transport
	Invo._http.retry_base_delay = 0.01
	Invo.set_player_token("t")
	Invo.set_active_player(EMAIL, "", "Player")
	if environment == "production":
		Invo.commerce()
		Invo._proxy_http.transport = _transport
	await _new_wallet()


func _new_wallet() -> void:
	if is_instance_valid(_store):
		(_store._wallet as Node).queue_free()
		await get_tree().process_frame
	var wallet: InvoWallet = (load("res://addons/invonetwork/ui/invo_wallet.tscn") as PackedScene).instantiate()
	add_child(wallet)
	await get_tree().process_frame
	_store = wallet._pages["Store"]
	wallet.open("Store") # as for a player: what nobody sees counts as not seen


# Closes the confirm screen and opens it again.
func _open(item: Dictionary) -> void:
	if is_instance_valid(_store._confirm):
		_store._confirm.queue_free()
		await get_tree().process_frame
	_store._confirm_item(item)
	await _settled()


# A player who reads "Purchase Complete" presses Done before buying more.
func _buy(item: Dictionary) -> void:
	await _done()
	await _open(item)
	if _button() == null or _is_sold():
		return
	_button().pressed.emit()
	await _settled()


# Until the screen waits for the player again.
func _settled() -> void:
	for i: int in 300:
		await get_tree().process_frame
		if _button() == null or not _button().disabled:
			return
		await get_tree().create_timer(0.02).timeout


func _is_sold() -> bool:
	return _button_text() == "Done" and _has_label("Purchase Complete")


func _done() -> void:
	if _is_sold():
		_button().pressed.emit()
		await get_tree().process_frame


func _buttons() -> Array:
	return _store._confirm.find_children("*", "Button", true, false).filter(func(b: Node) -> bool: return (b as Button).visible) \
			.map(func(b: Node) -> String: return (b as Button).text)


func _button() -> Button:
	if not is_instance_valid(_store._confirm) or _store._confirm.is_queued_for_deletion():
		return null
	for b: Node in _store._confirm.find_children("*", "Button", true, false):
		if (b as Button).visible and (b as Button).theme_type_variation == "InvoPrimaryButton":
			return b
	return null


func _button_text() -> String:
	return _button().text if _button() != null else ""


func _label() -> String:
	for l: Node in _store._confirm.find_children("*", "Label", true, false):
		if (l as Label).theme_type_variation == "InvoDanger":
			return (l as Label).text
	return ""


func _has_label(text: String) -> bool:
	return _store._confirm.find_children("*", "Label", true, false).any(func(l: Node) -> bool: return (l as Label).text == text)


func _ids() -> Dictionary:
	var ids: Dictionary = {}
	for body: Dictionary in _sent:
		ids[body["client_request_id"]] = true
	return ids


func _saved_id(player: String) -> String:
	var sale: InvoPendingSale = InvoPendingSale.find("1", "sandbox", player, "potion")
	return sale.id if sale != null else ""


func _files(ending: String = "") -> Array[String]:
	var out: Array[String] = []
	if DirAccess.dir_exists_absolute(InvoPendingSale.folder):
		for f: String in DirAccess.get_files_at(InvoPendingSale.folder):
			if f.ends_with(ending):
				out.append(f)
	return out


func _break_file(environment: String = "sandbox") -> void:
	var sale: InvoPendingSale = InvoPendingSale.create("1001", environment, EMAIL, "sword", 1, "1")
	DirAccess.make_dir_recursive_absolute(InvoPendingSale.folder)
	var file: FileAccess = FileAccess.open(sale.path(), FileAccess.WRITE)
	file.store_string("{\"id\": \"half")
	file.close()


func _clean() -> void:
	InvoPendingSale._sending.clear()
	for f: String in _files():
		DirAccess.remove_absolute(InvoPendingSale.folder.path_join(f))


func _check(condition: bool, test_name: String) -> void:
	if condition:
		_passed += 1
		print("  ok   ", test_name)
	else:
		_failed += 1
		print("  FAIL ", test_name)
