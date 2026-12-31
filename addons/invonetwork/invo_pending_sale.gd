class_name InvoPendingSale
extends RefCounted
## One item sale whose end is not known yet, kept in a small file under user://.
##
## The answer to a purchase can get lost after INVO took the coins. Trying again
## with the same client_request_id never charges twice, a new one would. So the
## sale is saved BEFORE it is sent, and every later try uses the saved one: the
## same ID, quantity and price, also after a restart.
##
##     var sale := InvoPendingSale.find(app, environment, player, item_id)
##     if sale == null:
##         sale = InvoPendingSale.create(app, environment, player, item_id, 1, "250")
##     if sale.unreadable or not sale.start_send():
##         return   # do not send. Unreadable: see take_over() and move_aside()
##     var end := sale.settle(await server.purchase_item(sale.id, ...))
##
## Send only when the player taps Buy, never at start or when a screen opens: if
## the first try never arrived, the next one is the first charge.

enum End {
	OPEN,        ## not known yet: the sale stays saved
	SOLD,        ## the player has paid for it
	UNDONE,      ## it was sold, and then refunded, cancelled or failed
	NOT_ENOUGH,  ## too few coins: nothing was sold
	REFUSED,     ## a clear no: nothing was sold
	NEVER_SOLD,  ## INVO still has no such sale long after the last try
}

## How long after the last try "order not found" means it was never sold. A sale
## that is still running can't be seen yet.
const NEVER_SOLD_AFTER: int = 15 * 60
const UNDONE_STATUSES: Array[String] = ["refunded", "cancelled", "failed"]
## A try without an answer after this many seconds counts as lost.
const SENDING_FOR_AT_MOST: int = 90

static var folder: String = "user://invo_pending_sales"
## Seconds to add to the clock. For tests.
static var clock_shift: int = 0
static var _sending: Dictionary = {}

var id: String = ""
var app: String = ""
var environment: String = ""
## A hash of who the player is, never the email itself.
var player: String = ""
var item: String = ""
var quantity: int = 1
var price: String = ""
## A try has no clear answer (yet), so the coins may be spent. Saved as true before each
## try. Only a clear refusal of the first try makes it false again.
var unsure: bool = false
## When it was last sent, in Unix seconds. 0: never.
var sent_at: int = 0
## How often it was sent. An answer to a question from before the last try is too old.
var tries: int = 0
## The file is there, but can't be read. Do not sell: an open sale may be in it.
var unreadable: bool = false

var _was_unsure: bool = false


static func create(p_app: String, p_environment: String, p_player: String, p_item: String,
		p_quantity: int, p_price: String) -> InvoPendingSale:
	var sale: InvoPendingSale = InvoPendingSale.new()
	sale.id = InvoSandboxServer.new_client_request_id()
	sale.app = p_app
	sale.environment = p_environment
	sale.player = hash_of(p_player)
	sale.item = p_item
	sale.quantity = p_quantity
	sale.price = p_price
	return sale


## The saved sale of this item, or null when there is none. Check `unreadable`.
static func find(p_app: String, p_environment: String, p_player: String, p_item: String) -> InvoPendingSale:
	var sale: InvoPendingSale = create(p_app, p_environment, p_player, p_item, 1, "")
	var path: String = sale.path()
	if not FileAccess.file_exists(path):
		# Windows can stop between removing the old file and renaming the new one.
		# Half a new file was never sent: nothing is sent before it is complete.
		return sale if sale._read(path + ".new") else null
	sale.unreadable = not sale._read(path)
	return sale


## Unix seconds, by this device's clock.
static func now() -> int:
	return int(Time.get_unix_time_from_system()) + clock_shift


## p_player: your game's own player ID, or the email if you have none. An email can change.
static func hash_of(p_player: String) -> String:
	return (p_player.strip_edges().to_lower() if "@" in p_player else p_player).sha256_text()


func path() -> String:
	return folder.path_join(JSON.stringify([app, environment, player, item]).sha256_text() + ".json")


## True while a try of this sale waits for its answer.
func is_sending() -> bool:
	return _sending.has(id) and Time.get_ticks_msec() - int(_sending[id]) < SENDING_FOR_AT_MOST * 1000


## Call right before each try. Saves the sale as unsure first. False: it could not
## be saved, so do NOT send it.
func start_send() -> bool:
	if unreadable or _is_of_another_sale():
		return false
	var before: Array = [unsure, sent_at, tries]
	_was_unsure = unsure
	unsure = true
	sent_at = now()
	tries += 1
	if not _save():
		unsure = before[0]
		sent_at = before[1]
		tries = before[2]
		return false
	_sending[id] = Time.get_ticks_msec()
	return true


## Reads the answer to InvoSandboxServer.purchase_item(). Only a known end removes
## the sale. SALE_OPEN from your server is OPEN too: go on with its sale, see take_over().
## seen = false: a sold sale stays saved until you call mark_seen(), and the next opening of the
## item says "sold" before it offers Buy again. Best for every screen: a player can leave, or
## the game can stop, before anyone has read the result.
func settle(answer: InvoResult, seen: bool = true) -> End:
	_sending.erase(id)
	if answer.ok:
		return _over(End.SOLD, seen) if _has_text(answer.dict(), "order_id") else End.OPEN
	var e: InvoError = answer.error
	var body: Dictionary = e.body if e.body is Dictionary else {}
	if e.status == 409 and e.code == "DUPLICATE_REQUEST":
		return _by_status(body.get("original_status"), seen)
	# INVO looks for the ID again before it says this, so no earlier try was sold.
	if e.status == 400 and body.has("required_amount"):
		return _over(End.NOT_ENOUGH)
	# This sale is kept until the other one is saved.
	if e.code == "SALE_OPEN":
		return End.OPEN
	var never_left: bool = e.status == 0 and e.code in ["INVALID_INPUT", "NOT_CONFIGURED"]
	var has_reason: bool = not e.code.is_empty() or _has_text(body, "message") or _has_text(body, "error")
	var clear_no: bool = e.status >= 400 and e.status < 500 and has_reason and not body.is_empty() \
			and e.status not in [401, 403, 408, 409, 425, 429]
	if never_left or clear_no:
		if not _was_unsure:
			return _over(End.REFUSED)
		return End.OPEN # this try was refused, an earlier one may have been sold
	# This try was not sold, but the player can try again: as sure as before.
	if not body.is_empty() and (e.status in [401, 403, 429] or e.is_phone_share_approval_required()):
		unsure = _was_unsure
		if _is_of_another_sale() or not _save():
			unsure = true
	return End.OPEN


## Reads the answer to InvoSandboxServer.get_item_order_details("", "", id). Asking sells
## nothing, so it is fine when a screen opens. seen: as in settle(). asked_at and tries_then: now() and
## sale.tries from before you asked. A slow answer must not end a sale that was sent again since.
## straight_to_invo: true only in the sandbox mode, where no server of yours answers.
func settle_from_order(answer: InvoResult, asked_at: int, tries_then: int, straight_to_invo: bool = false,
		seen: bool = true) -> End:
	var never_sold: bool = false
	if answer.ok:
		var said: Dictionary = answer.dict().get("raw", {})
		var order: Variant = said.get("order")
		if order is Dictionary:
			return _by_status((order as Dictionary).get("status"), seen)
		match said.get("state"): # from your server
			"sold":
				return _over(End.SOLD, seen)
			"over":
				return _over(End.UNDONE)
			"not_sold":
				never_sold = true
	elif straight_to_invo:
		# INVO sends no code here, so this one time the words decide. Without a Game ID
		# nobody can tell that the key still belongs to the same app.
		var e: InvoError = answer.error
		never_sold = not app.is_empty() and e.status == 404 and e.body is Dictionary \
				and (e.body as Dictionary).get("message") == "Order not found" \
				and asked_at - sent_at >= NEVER_SOLD_AFTER
	# From your server a 404 says nothing: any path it does not know answers that.
	if not never_sold:
		return End.OPEN
	# Not when it was sent again after the question.
	var saved: InvoPendingSale = InvoPendingSale.new()
	if not saved._read(path(), self) or saved.id != id or saved.tries != tries_then \
			or saved.sent_at > asked_at or is_sending():
		return End.OPEN
	return _over(End.NEVER_SOLD)


## Call when the player closes your "bought" message, and only then: not when its screen was
## closed, hidden or freed. Keep that message up until then. Removes only this sale.
func mark_seen() -> void:
	_over(End.SOLD)


## Goes on with a sale your server knows: {client_request_id, item_id, item_quantity,
## unit_price}. For SALE_OPEN, which has it in "sale", or after a file that can't be read.
## False: nothing changed, and this sale is still the saved one.
func take_over(known: Dictionary) -> bool:
	var count: Variant = known.get("item_quantity")
	if known.get("item_id") != item or not _has_text(known, "client_request_id") \
			or not _has_text(known, "unit_price") or not (count is float or count is int) or count < 1:
		return false
	if _is_of_another_sale():
		return false
	var before: Array = [id, quantity, price, unsure, sent_at]
	id = known["client_request_id"]
	quantity = int(count)
	price = known["unit_price"]
	unsure = true
	sent_at = now()
	if _save():
		unreadable = false
		return true
	id = before[0]
	quantity = before[1]
	price = before[2]
	unsure = before[3]
	sent_at = before[4]
	return false


## Moves a file that can't be read out of the way. Only once you know this player's
## open sales from your server, or in the sandbox mode without a server.
func move_aside() -> bool:
	return DirAccess.rename_absolute(path(), "%s.unreadable-%d" % [path(), now()]) == OK


func _by_status(status: Variant, seen: bool) -> End:
	if status is String and status == "completed":
		return _over(End.SOLD, seen)
	if status is String and status in UNDONE_STATUSES:
		return _over(End.UNDONE)
	return End.OPEN


func _over(end: End, seen: bool = true) -> End:
	# The saved ID is never charged again, so keeping it is safe.
	if end == End.SOLD and not seen:
		return end
	# A slow answer can come when the file already holds the player's next sale: leave that one.
	# If removing fails, the next tap asks about the same sale. Nothing is charged twice.
	for p: String in [path() + ".new", path()]:
		var saved: InvoPendingSale = InvoPendingSale.new()
		if FileAccess.file_exists(p) and saved._read(p, self) and saved.id == id:
			DirAccess.remove_absolute(p)
	unsure = false
	return end


# The file for this item holds a sale with another ID.
func _is_of_another_sale() -> bool:
	var saved: InvoPendingSale = InvoPendingSale.new()
	return FileAccess.file_exists(path()) and saved._read(path(), self) and saved.id != id


func _save() -> bool:
	# In a browser that keeps nothing, a saved sale would be gone after a reload.
	if not OS.is_userfs_persistent():
		return false
	if not DirAccess.dir_exists_absolute(folder) and DirAccess.make_dir_recursive_absolute(folder) != OK:
		return false
	var fresh: String = path() + ".new"
	var file: FileAccess = FileAccess.open(fresh, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify({"id": id, "app": app, "environment": environment, "player": player,
			"item": item, "quantity": quantity, "price": price, "unsure": unsure, "sent_at": sent_at, "tries": tries}))
	file.close()
	if not _is_saved_in(fresh):
		DirAccess.remove_absolute(fresh)
		return false
	return DirAccess.rename_absolute(fresh, path()) == OK and _is_saved_in(path())


func _is_saved_in(p: String) -> bool:
	var back: InvoPendingSale = InvoPendingSale.new()
	return back._read(p, self) and back.id == id and back.quantity == quantity and back.price == price \
			and back.unsure == unsure and back.sent_at == sent_at and back.tries == tries


# like: whose sale it has to be. A file of another sale counts as unreadable.
func _read(p: String, like: InvoPendingSale = self) -> bool:
	var file: FileAccess = FileAccess.open(p, FileAccess.READ)
	if file == null:
		return false
	var json: JSON = JSON.new()
	if json.parse(file.get_as_text()) != OK or not json.data is Dictionary:
		return false
	var d: Dictionary = json.data
	for key: String in ["id", "price"]:
		if not _has_text(d, key):
			return false
	for pair: Array in [["app", like.app], ["environment", like.environment], ["player", like.player], ["item", like.item]]:
		if not d.get(pair[0]) is String or d[pair[0]] != pair[1]:
			return false
	if not d.get("unsure") is bool or not d.get("sent_at") is float or not d.get("tries") is float or not d.get("quantity") is float or d["quantity"] < 1.0:
		return false
	app = like.app
	environment = like.environment
	player = like.player
	item = like.item
	id = d["id"]
	price = d["price"]
	quantity = int(d["quantity"])
	unsure = d["unsure"]
	sent_at = int(d["sent_at"])
	tries = int(d["tries"])
	return true


static func _has_text(d: Dictionary, key: String) -> bool:
	return d.get(key) is String and not (d[key] as String).strip_edges().is_empty()
