class_name InvoStorePanel
extends VBoxContainer
## Store tab, as in the Unity kit: "Top up" (FEATURED / PACKS / DAILY DEALS,
## paid in the browser through INVO's hosted checkout) and "Items" (your
## catalog, paid from the in-game balance with a confirm sheet).

var _wallet: InvoWallet
var _balance: Label
var _sub_tabs: Dictionary = {}
var _top_up: VBoxContainer
var _items: GridContainer
var _items_page: VBoxContainer
var _message: Label
var _confirm: PanelContainer
var _run: int = 0 # goes up when another player signs in
var _title: Label # of _confirm
var _final: Label
var _loaded: bool = false


func setup(wallet: InvoWallet) -> void:
	_wallet = wallet
	add_theme_constant_override("separation", InvoUiTheme.UNIT * 2)
	var head: HBoxContainer = InvoUi.hbox()
	head.add_child(InvoUi.label("Store", "InvoTitle"))
	head.add_child(InvoUi.spacer())
	_balance = InvoUi.label("Balance -", "InvoCaption")
	head.add_child(_balance)
	add_child(head)

	var bar: PanelContainer = InvoUi.card("InvoTabBar")
	var row: HBoxContainer = InvoUi.hbox(2)
	bar.add_child(row)
	for id: String in ["Top up", "Items"]:
		var b: Button = InvoUi.button(id, "InvoTab", _show_sub.bind(id))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_sub_tabs[id] = b
		row.add_child(b)
	add_child(bar)

	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var pages: VBoxContainer = InvoUi.vbox(InvoUiTheme.UNIT * 2)
	scroll.add_child(pages)
	add_child(scroll)
	_message = InvoUi.label("", "InvoCaption", true)
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pages.add_child(_message)
	_top_up = InvoUi.vbox(InvoUiTheme.UNIT)
	pages.add_child(_top_up)
	_items_page = InvoUi.vbox(InvoUiTheme.UNIT)
	_items = GridContainer.new()
	_items.columns = 2
	_items_page.add_child(_items)
	pages.add_child(_items_page)

	add_child(InvoUi.note("Paying opens INVO's secure checkout in your browser. " +
			"Your balance updates when the payment clears."))
	Invo.balance_updated.connect(_on_balance)
	Invo.active_player_changed.connect(_on_player_changed)
	_show_sub("Top up")


# The earlier player's sale goes on, and its end is told at their next opening of the item.
func _on_player_changed() -> void:
	_run += 1
	_on_balance({})
	_message.text = ""
	if is_instance_valid(_confirm):
		_confirm.queue_free()


func on_shown() -> void:
	if Invo.client() != null and Invo.client().has_token():
		Invo.fetch_balance()
	if not _loaded:
		_load()


func _on_balance(balance: Dictionary) -> void:
	_balance.text = "Balance %s" % InvoWallet.balance_text(balance)


func _show_sub(id: String) -> void:
	for k: String in _sub_tabs:
		(_sub_tabs[k] as Button).theme_type_variation = "InvoTabSelected" if k == id else "InvoTab"
	_top_up.visible = id == "Top up"
	_items_page.visible = id == "Items"
	if id == "Items":
		_build_items()


# ------------------------------------------------------------------ top up

func _load() -> void:
	_clear(_top_up)
	_message.text = "Loading packs..."
	var server: InvoSandboxServer = Invo.commerce()
	if server == null:
		_message.text = "The store could not be loaded. Please try again."
		return
	var res: InvoResult = await server.get_game_items()
	if not is_instance_valid(self):
		return
	if not res.ok:
		_message.text = InvoPlayerCopy.store(res.error)
		return
	_loaded = true
	var data: Dictionary = res.dict()
	var featured: Variant = data.get("featured")
	var weekly: Array = data.get("weekly", [])
	var daily: Array = data.get("daily", [])
	_message.text = "" if featured != null or not weekly.is_empty() or not daily.is_empty() \
			else "The store is empty right now."
	if featured is Dictionary:
		_top_up.add_child(InvoUi.overline("Featured"))
		_top_up.add_child(_hero_card(featured))
	for section: Array in [["Packs", weekly], ["Daily deals", daily]]:
		if (section[1] as Array).is_empty():
			continue
		_top_up.add_child(InvoUi.overline(str(section[0])))
		var grid: GridContainer = GridContainer.new()
		grid.columns = 2
		for item: Dictionary in section[1]:
			grid.add_child(_pack_card(item))
		_top_up.add_child(grid)


func _hero_card(item: Dictionary) -> PanelContainer:
	var card: PanelContainer = InvoUi.card("InvoCardSelected")
	var row: HBoxContainer = InvoUi.hbox(InvoUiTheme.UNIT * 2)
	card.add_child(row)
	row.add_child(_image(item, 96))
	var col: VBoxContainer = InvoUi.vbox(2)
	if item["is_discounted"] and item["discount_percentage"] != null:
		col.add_child(InvoUi.label("-%d%%" % int(item["discount_percentage"]), "InvoWarning"))
	col.add_child(InvoUi.label(_name(item), "InvoHeading"))
	col.add_child(InvoUi.label(str(item["display_subtitle"]), "InvoCaption", true))
	var bottom: HBoxContainer = InvoUi.hbox()
	bottom.add_child(_price(item))
	bottom.add_child(InvoUi.spacer())
	bottom.add_child(InvoUi.button("Buy", "InvoPrimaryButton", _buy_pack.bind(item)))
	col.add_child(bottom)
	row.add_child(col)
	return card


func _pack_card(item: Dictionary) -> PanelContainer:
	var card: PanelContainer = InvoUi.card("InvoCard")
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col: VBoxContainer = InvoUi.vbox(2)
	card.add_child(col)
	var img: TextureRect = _image(item, 64)
	img.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.add_child(img)
	for l: Label in [InvoUi.label(_name(item), "InvoBodyStrong"),
			InvoUi.label(str(item["display_subtitle"]), "InvoMuted")]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(l)
	var price: Control = _price(item)
	price.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.add_child(price)
	var buy: Button = InvoUi.button("Buy", "InvoPrimaryButton", _buy_pack.bind(item))
	col.add_child(buy)
	return card


func _buy_pack(item: Dictionary) -> void:
	if Invo.player_email.is_empty():
		_message.text = "Sign in before making a purchase."
		return
	_message.text = ""
	var run: int = _run
	var res: InvoResult = await Invo.open_checkout(Invo.player_email, item["price_usd"])
	if not is_instance_valid(self) or run != _run:
		return
	if not res.ok:
		_message.text = "Real-money purchases need a server endpoint — see README." \
				if res.error.code == "NO_CHECKOUT_ENDPOINT" \
				else ("No connection. Check your network and try again." if InvoPlayerCopy.is_network_error(res.error)
				else "Checkout could not be started. Please try again.")


# ------------------------------------------------------------------ items

func _build_items() -> void:
	_clear(_items)
	var catalog: Array[Dictionary] = _wallet.item_catalog()
	if catalog.is_empty():
		_message.text = "No items are available right now."
		return
	_message.text = ""
	for item: Dictionary in catalog:
		var card: PanelContainer = InvoUi.card("InvoCard")
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var col: VBoxContainer = InvoUi.vbox(2)
		card.add_child(col)
		var img: TextureRect = _image(item, 64)
		img.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		col.add_child(img)
		var n: Label = InvoUi.label(str(item.get("name", "")), "InvoBodyStrong")
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(n)
		var p: Label = InvoUi.label("%s %s" % [InvoUi.amount(item.get("price", 0)), _wallet.currency_name()], "InvoCaption")
		p.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(p)
		col.add_child(InvoUi.button("Buy", "InvoPrimaryButton", _confirm_item.bind(item)))
		_items.add_child(card)


# note: what to tell the player about the purchase before this one.
# hops: how many sales of the server were taken over in a row, without a tap.
func _confirm_item(item: Dictionary, note: String = "", hops: int = 0) -> void:
	if Invo.player_email.is_empty():
		_message.text = "Sign in before making a purchase."
		return
	# A purchase of this item without a clear end goes on: the same ID, quantity and price.
	var sale: InvoPendingSale = _find_sale(item)
	if sale != null and sale.unreadable:
		push_warning("[Invo] Can't read the open sale in %s." % sale.path())
		var run: int = _run
		var rebuilt: bool = await _rebuild(sale)
		if run != _run:
			return
		if not rebuilt:
			_message.text = InvoPlayerCopy.PURCHASE_NOT_READABLE
			return
		_message.text = ""
		sale = _find_sale(item)
	var is_open: bool = sale != null
	if sale == null:
		sale = InvoPendingSale.create(Invo.game_id, _environment(), Invo.player_email,
				str(item.get("item_id", "")), 1, str(item.get("price", 0)))
	if is_instance_valid(_confirm):
		_confirm.queue_free()
	_confirm = InvoUi.card("InvoCardRaised")
	var col: VBoxContainer = InvoUi.vbox(InvoUiTheme.UNIT)
	_confirm.add_child(col)
	_title = InvoUi.label("Confirm purchase", "InvoHeading")
	col.add_child(_title)
	for pair: Array in [["Item", str(item.get("name", ""))],
			["Quantity", str(sale.quantity)],
			["Price", "%s %s" % [InvoUi.amount(_total(sale)), _wallet.currency_name()]],
			["Player", Invo.player_name if not Invo.player_name.is_empty() else Invo.player_email],
			["Game", _wallet.game_name()]]:
		var r: HBoxContainer = InvoUi.hbox()
		r.add_child(InvoUi.label(str(pair[0]), "InvoMuted"))
		r.add_child(InvoUi.spacer())
		r.add_child(InvoUi.label(str(pair[1]), "InvoBodyStrong"))
		col.add_child(r)
	col.add_child(InvoUi.label("Paid from your in-game balance.", "InvoCaption"))
	_final = InvoUi.label("This can't be undone.", "InvoCaption")
	col.add_child(_final)
	var warn: Label = InvoUi.label(note, "InvoDanger", true)
	col.add_child(warn)
	var buttons: HBoxContainer = InvoUi.hbox()
	var sheet: PanelContainer = _confirm
	var cancel: Button = InvoUi.button("Cancel", "InvoSecondaryButton", func() -> void: sheet.queue_free())
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(cancel)
	var buy: Button = InvoUi.button("Buy", "InvoPrimaryButton")
	buy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(buy)
	col.add_child(buttons)
	buy.pressed.connect(_purchase.bind(item, sale, buy, warn))
	add_child(_confirm)
	move_child(_confirm, get_child_count() - 2)
	if is_open and sale.unsure:
		# Only ask how it ended. Sending it again needs the player's tap.
		warn.text = InvoPlayerCopy.CHECKING_PURCHASE
		buy.disabled = true
		buy.text = "Checking..."
		await _ask_and_show(item, sale, buy, warn, hops)


func _purchase(item: Dictionary, sale: InvoPendingSale, buy: Button, warn: Label) -> void:
	if buy.disabled:
		return
	var server: InvoSandboxServer = Invo.commerce()
	if server == null:
		warn.text = "This build is not connected to its game server."
		return
	# Something else may have started a purchase since this sheet opened, or
	# another player signed in. Show that one first, and send nothing.
	var saved: InvoPendingSale = _find_sale(item)
	if sale.player != InvoPendingSale.hash_of(Invo.player_email) \
			or (saved != null and (saved.unreadable or saved.id != sale.id)):
		_confirm_item(item)
		return
	if sale.is_sending():
		warn.text = InvoPlayerCopy.CHECKING_PURCHASE
		return
	if saved != null:
		sale.unsure = saved.unsure # as an earlier sheet left it
		sale.tries = saved.tries
	if not sale.start_send():
		warn.text = InvoPlayerCopy.PURCHASE_NOT_SAVED
		return
	buy.disabled = true
	buy.text = "Processing..."
	warn.text = ""
	# Of this moment: another player can sign in during the waits below.
	var run: int = _run
	var email: String = Invo.player_email
	var player_name: String = Invo.player_name if not Invo.player_name.is_empty() else email
	var phone: String = Invo.player_phone
	if OS.has_feature("web"):
		# Godot starts to copy user:// into the browser's storage on the next frame.
		# It does not tell when that is done, so only the start can be waited for.
		await get_tree().process_frame
		await get_tree().process_frame
	var res: InvoResult = await server.purchase_item(sale.id, email, player_name,
			sale.item, str(item.get("name", "")), sale.quantity, sale.price, _total(sale),
			phone, str(item.get("description", "")), str(item.get("category", "")))
	# Also when the sheet was closed meanwhile: the end is known now.
	var end: InvoPendingSale.End = sale.settle(res, false) # sold: stays saved until the player presses Done
	if end == InvoPendingSale.End.SOLD:
		_wallet.notify_wallet_changed()
	# Your server has another open sale of this item, such as from the player's other
	# device, and knows that this one was never sold. Go on with that one, at the player's
	# tap, also when an earlier try of this one had no answer.
	var taken: bool = _take_over(sale, res)
	if not is_instance_valid(buy) or run != _run:
		return
	if taken:
		_confirm_item(item)
		return
	if end == InvoPendingSale.End.OPEN and res.error != null and res.error.is_duplicate_request():
		# It is over, but this answer does not say how, such as after a change of email.
		warn.text = InvoPlayerCopy.CHECKING_PURCHASE
		await _ask_and_show(item, sale, buy, warn)
		return
	if end != InvoPendingSale.End.OPEN:
		await _show_end(end, item, sale, buy, warn, res)
		return
	warn.text = InvoPlayerCopy.CHECKING_PURCHASE if sale.unsure else InvoPlayerCopy.purchase(res.error)
	if res.error != null and InvoPlayerCopy.is_rate_limited(res.error):
		var seconds: int = clampi(int(ceil(res.error.retry_after_seconds())) if res.error.retry_after_seconds() >= 0.0 else 10, 1, 120)
		while seconds > 0 and is_instance_valid(buy):
			buy.text = "Try again in %ds" % seconds
			await get_tree().create_timer(1.0).timeout
			seconds -= 1
		if not is_instance_valid(buy):
			return
	buy.text = "Try Again"
	buy.disabled = false


# Asks INVO how the sale ended, and shows it. Sends no purchase.
func _ask_and_show(item: Dictionary, sale: InvoPendingSale, buy: Button, warn: Label, hops: int = 0) -> void:
	var run: int = _run
	var end: InvoPendingSale.End = InvoPendingSale.End.OPEN
	var server: InvoSandboxServer = Invo.commerce()
	# Also while a try still runs: its screen may be gone, and the answer with it.
	if server != null:
		var asked_at: int = InvoPendingSale.now()
		var tries: int = sale.tries
		var answer: InvoResult = await server.get_item_order_details("", "", sale.id)
		end = sale.settle_from_order(answer, asked_at, tries, _no_server(), false)
		if hops < 3 and _take_over(sale, answer):
			if is_instance_valid(buy) and run == _run:
				_confirm_item(item, "", hops + 1)
			return
	if end == InvoPendingSale.End.SOLD:
		_wallet.notify_wallet_changed()
	if not is_instance_valid(buy) or run != _run:
		return
	if end != InvoPendingSale.End.OPEN:
		await _show_end(end, item, sale, buy, warn)
		return
	buy.text = "Try Again"
	buy.disabled = false


# SALE_OPEN: the server names the sale to go on with. False: nothing changed.
func _take_over(sale: InvoPendingSale, answer: InvoResult) -> bool:
	if answer.ok or answer.error.code != "SALE_OPEN" or not answer.error.body is Dictionary:
		return false
	var other: Variant = (answer.error.body as Dictionary).get("sale")
	return other is Dictionary and sale.take_over(other)


func _show_end(end: InvoPendingSale.End, item: Dictionary, sale: InvoPendingSale, buy: Button,
		warn: Label, res: InvoResult = null) -> void:
	match end:
		InvoPendingSale.End.SOLD:
			# It stays until the player presses Done, and only that ends the saved sale. Gone in
			# any other way, nobody may have read it: the item's next opening says it again,
			# because a player who saw no result taps Buy again and would pay twice.
			warn.text = "" if res != null and res.ok else "This purchase already went through."
			_title.text = "Purchase Complete"
			_final.hide()
			var buttons: Node = buy.get_parent()
			for old: Node in buttons.get_children():
				(old as Button).disabled = true
				(old as Button).hide()
			var sheet: PanelContainer = _confirm
			var done: Button = InvoUi.button("Done", "InvoPrimaryButton", func() -> void:
				sale.mark_seen()
				sheet.queue_free())
			done.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			buttons.add_child(done)
		InvoPendingSale.End.UNDONE:
			_wallet.notify_wallet_changed()
			_confirm_item(item, "Your earlier purchase was cancelled or refunded. Buying now is a new purchase.")
		InvoPendingSale.End.NEVER_SOLD:
			_confirm_item(item, "Your earlier purchase did not go through. Nothing was charged.")
		_: # not enough coins, or a clear no: this sale is over
			var why: String = InvoPlayerCopy.purchase(res.error)
			if sale.price != str(item.get("price", 0)):
				_confirm_item(item, why)
				return
			sale.id = InvoSandboxServer.new_client_request_id()
			warn.text = why
			buy.text = "Try Again"
			buy.disabled = false


# A file that can't be read may hold an open sale. Your server knows them too. In the
# sandbox mode there is no server to ask, and no real money.
func _rebuild(sale: InvoPendingSale) -> bool:
	if _no_server():
		return sale.move_aside()
	var server: InvoSandboxServer = Invo.commerce()
	var answer: InvoResult = await server.get_open_item_sales() if server != null else null
	if answer == null or not answer.ok or not answer.dict().get("sales") is Array:
		return false
	var now: InvoPendingSale = InvoPendingSale.find(Invo.game_id, _environment(), Invo.player_email, sale.item)
	if now == null or not now.unreadable:
		return true # done by another screen meanwhile
	for known: Variant in answer.dict()["sales"]:
		if known is Dictionary and (known as Dictionary).get("item_id") == sale.item:
			return sale.take_over(known) # writes over the file
	return sale.move_aside()


# The sandbox mode talks straight to INVO. Otherwise commerce() goes to your server.
static func _no_server() -> bool:
	return Invo.is_mock_enabled() or Invo.environment == "sandbox"


func _find_sale(item: Dictionary) -> InvoPendingSale:
	return InvoPendingSale.find(Invo.game_id, _environment(), Invo.player_email, str(item.get("item_id", "")))


static func _environment() -> String:
	return "mock" if Invo.is_mock_enabled() else Invo.environment


static func _total(sale: InvoPendingSale) -> String:
	return sale.price if sale.quantity == 1 else "%.2f" % (InvoValidate.money_value(sale.price) * sale.quantity)


# ------------------------------------------------------------------ bits

static func _name(item: Dictionary) -> String:
	var n: String = str(item.get("display_name", ""))
	return n if not n.is_empty() else str(item.get("item_name", ""))


func _price(item: Dictionary) -> Control:
	var rt: RichTextLabel = RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.autowrap_mode = TextServer.AUTOWRAP_OFF
	rt.scroll_active = false
	rt.add_theme_font_override("bold_font", InvoUiTheme.font(true))
	rt.add_theme_font_size_override("normal_font_size", InvoUiTheme.SIZE_CAPTION)
	rt.add_theme_font_size_override("bold_font_size", InvoUiTheme.SIZE_BODY)
	var muted: Color = get_theme_color("font_color", "InvoMuted")
	rt.add_theme_color_override("default_color", get_theme_color("font_color", "InvoBodyStrong"))
	var text: String = "[b]%s[/b]" % InvoUi.usd(item["price_usd"])
	if item["is_discounted"]:
		text += "  [color=#%s][s]%s[/s][/color]" % [muted.to_html(false), InvoUi.usd(item["original_price_usd"])]
	rt.text = text
	return rt


func _image(item: Dictionary, px: int) -> TextureRect:
	var tr: TextureRect = TextureRect.new()
	tr.custom_minimum_size = Vector2(px, px)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.texture = item.get("texture") as Texture2D
	var has_own: bool = tr.texture != null
	var url: String = str(item.get("image_url", item.get("icon_url", "")))
	if tr.texture == null:
		tr.texture = load("res://addons/invonetwork/ui/art/pack.png") as Texture2D
	if not has_own and not url.is_empty():
		tr.ready.connect(func() -> void: InvoUi.load_remote_image(tr, url), CONNECT_ONE_SHOT)
	return tr


static func _clear(node: Node) -> void:
	for c: Node in node.get_children():
		c.queue_free()
