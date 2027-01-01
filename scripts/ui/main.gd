extends Control

# The map screen for the player's house. Nodes and layout only: what is shown comes from
# view_model.gd, and what happens comes from scripts/sim/. Run with `-- --seed=N` for another world.

const World = preload("res://scripts/sim/world.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Rivals = preload("res://scripts/sim/rivals.gd")
const Campaign = preload("res://scripts/sim/campaign.gd")
const Chronicle = preload("res://scripts/sim/chronicle.gd")
const Save = preload("res://scripts/sim/save.gd")
const VM = preload("res://scripts/ui/view_model.gd")
const MapView = preload("res://scripts/ui/map_view.gd")
const LedgerView = preload("res://scripts/ui/ledger_view.gd")

# The player's house and the six rivals (rivals.gd) start alike.
const COGS: int = 2
const CAPITAL: float = 2000.0
const HOME: String = "lubeck"
const LOG_LINES: int = 6
const NOTICE_WIDTH: float = 640.0
const HOUSE_WIDTH: float = 960.0    # the house panel holds a table of the other houses
const NOTICE_MARGIN: float = 80.0   # the panel's padding and the gap to the screen's edge
const VERDICT_COLOURS: Dictionary = {"very cheap": MapView.CHEAP, "cheap": MapView.CHEAP,
	"dear": MapView.DEAR, "very dear": MapView.DEAR}

var seed_in_play: int = 1
var save_path: String = Save.SLOT
var launch_args: PackedStringArray = OS.get_cmdline_user_args()
var world = null
var house: Dictionary = {}
var selected_city: String = HOME
var selected_ship: int = -1
# Where cargo would be bought: every price on the map, ledger and board is set against this
# port. It follows the selected ship; a port name clicked in the ledger overrides it.
var from_port: String = HOME

var map: Control
var ledger: Control
var view_button: Button
var date_label: Label
var act_label: Label
var season_label: Label
var money_label: Label
var good_picker: OptionButton
var city_panel: RichTextLabel
var factor_button: Button
var ship_list: ItemList
var voyages_box: RichTextLabel
var news_box: RichTextLabel

# The order form, shown while a docked ship is selected. form_key is the ship and port its
# pickers were last filled for; form_goods and form_dests are the ids behind the picker rows.
var order_box: VBoxContainer
var cargo_pick: OptionButton
var dest_pick: OptionButton
var qty_spin: SpinBox
var quote_label: RichTextLabel
var auto_check: CheckBox
var form_key: String = ""
var form_goods: Array = []
var form_dests: Array = []

# The year. `stopped` is why the weeks last stopped running (VM.stop_reasons), shown under the
# top bar. opening_profit is the house's gain when the trading year opened, for its account.
var sail_button: Button
var stop_box: RichTextLabel
var notice: Control
var notice_text: RichTextLabel
var notice_buttons: VBoxContainer
var board: Control
var seed_field: LineEdit
var difficulty_picker: OptionButton
var title_seed: int = 1
var checkpoint_week: int = -1
var stopped: Array = []
var opening_profit: float = 0.0
# The house layer: its three ledgers under the top bar, and the year's account owed at the lay-up
# once the letters are answered.
var ledgers_label: RichTextLabel
var account_due: bool = false
var act_shown: int = 0   # the last act whose page the player has seen; the opening notice holds the first


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg: ColorRect = ColorRect.new()
	bg.color = Color("0f1b28")
	add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for a in launch_args:
		if a.begins_with("--seed="):
			var value: String = a.trim_prefix("--seed=")
			if _valid_seed(value):
				title_seed = value.to_int()
	_build_notice()
	if launch_args.has("--continue"):
		continue_from_title()
	else:
		show_title()


# The campaign's world at its first week, the player's house first among the merchants. The campaign gate
# plays the same one.
static func new_world(seed_value: int, difficulty: String = "standard") -> Object:
	var w = World.new()
	w.setup(seed_value, true)
	Chronicle.begin(w)
	var m: Dictionary = w.add_merchant("player", "player", HOME, COGS, CAPITAL)
	Rivals.add_cast(w, COGS, CAPITAL, difficulty)
	w.house_layer_enabled = true
	House.setup(w, m)
	# The head of the house does not captain: every ship trades on its own until ordered by hand.
	for s in m["ships"]:
		s["auto"] = true
	return w


func new_game(seed_value: int, difficulty: String = "standard") -> void:
	seed_in_play = seed_value
	world = new_world(seed_value, difficulty)
	house = world.merchants[0]
	_reset_selection()
	account_due = false
	act_shown = 0
	opening_profit = 0.0
	checkpoint_week = -1
	stopped = []


func _continue_game() -> String:
	var data: Dictionary = Save.read_slot(save_path)
	if data.is_empty():
		return "unreadable" if _has_save() else "missing"
	if data.get("version") != Save.SAVE_VERSION:
		return "version"
	var screen = data.get("screen")
	var restored = Save.restore(data)
	var player: Dictionary = {} if restored == null else restored.merchant_by_id("player")
	if (player.is_empty() or not restored.campaign or not player.has("house") or not screen is Dictionary
		or not screen.get("opening_profit") is float or not is_finite(screen["opening_profit"])
		or not screen.get("account_due") is bool or not screen.get("act_shown") is int
		or screen["act_shown"] < 0 or screen["act_shown"] > Chronicle.act_index(restored)):
		return "invalid"
	world = restored
	# Pending letters keep their offered terms. Future post uses the installed deck.
	world.deck = Dilemmas.load_deck()
	house = player
	seed_in_play = world.events.seed_value
	_reset_selection()
	opening_profit = screen["opening_profit"]
	account_due = screen["account_due"]
	act_shown = int(screen["act_shown"])
	checkpoint_week = world.week
	stopped = VM.stop_reasons(world, house, VM.heard_keys(world, house))
	return ""


func _reset_selection() -> void:
	selected_city = HOME
	selected_ship = -1
	from_port = HOME
	form_key = ""


func _open_board() -> void:
	if board == null:
		_build()
		move_child(notice, -1)
	board.show()
	close_notice()
	refresh()


func show_title(message: String = "") -> void:
	if board != null:
		board.hide()
	show_notice(VM.title_text(message), [
		["Continue", continue_from_title, "", not _has_save()],
		["New house", show_setup],
		["How the year runs", show_guide]])


func _has_save() -> bool:
	return FileAccess.file_exists(save_path) or FileAccess.file_exists(save_path + ".previous")


func continue_from_title() -> void:
	var issue: String = _continue_game()
	if issue.is_empty():
		_open_board()
		_show_next()
	else:
		show_title(VM.continue_message(issue))


func show_guide() -> void:
	show_notice(VM.guide_text(), [["Back", show_title]])


func show_setup() -> void:
	show_notice(VM.setup_text(false, _has_save()), [["Start house", _start_house], ["Back", show_title]])
	var form: VBoxContainer = VBoxContainer.new()
	notice_buttons.add_child(form)
	notice_buttons.move_child(form, 0)
	_label(form, "Seed")
	seed_field = LineEdit.new()
	seed_field.text = str(title_seed)
	form.add_child(seed_field)
	_label(form, "Difficulty")
	difficulty_picker = OptionButton.new()
	for label in VM.DIFFICULTIES:
		difficulty_picker.add_item(label.capitalize())
	difficulty_picker.select(1)
	form.add_child(difficulty_picker)
	seed_field.grab_focus()
	seed_field.select_all()


func _valid_seed(value: String) -> bool:
	var digits: String = value.trim_prefix("+").trim_prefix("-")
	digits = digits.lstrip("0")
	if digits.is_empty():
		digits = "0"
	var canonical: String = "-" + digits if value.begins_with("-") and digits != "0" else digits
	return value.is_valid_int() and str(value.to_int()) == canonical


func _start_house() -> void:
	var value: String = seed_field.text.strip_edges()
	if not _valid_seed(value):
		notice_text.text = VM.setup_text(true, _has_save())
		seed_field.grab_focus()
		_fit_notice.call_deferred()
		return
	title_seed = value.to_int()
	new_game(title_seed, VM.DIFFICULTIES[difficulty_picker.selected])
	_open_board()
	show_opening()


func advance(weeks: int) -> void:
	if _over() or _letter_waits():
		return
	var heard: Array = VM.heard_keys(world, house)
	var log_seen: int = house["house"]["log"].size()
	for i in weeks:
		_tick()
		if account_due or not Dilemmas.waiting(world, house).is_empty() or Campaign.status(world, house)["over"]:
			break
	stopped = VM.stop_reasons(world, house, heard, log_seen)
	_weeks_ran()


# Runs the weeks until something needs the head of the house (VM.sail_stop_reasons). At the lay-up
# that is the year's account.
func sail() -> void:
	if _over() or _letter_waits():
		return
	var heard: Array = VM.heard_keys(world, house)
	var log_seen: int = house["house"]["log"].size()
	var sailed_from: int = world.week
	stopped = []
	while stopped.is_empty():
		_tick()
		stopped = VM.sail_stop_reasons(world, house, heard, log_seen, sailed_from)
	_weeks_ran()


func _tick() -> void:
	world.tick()
	var in_year: int = world.week % world.WEEKS_PER_YEAR
	if in_year == 0:
		opening_profit = Merchant.profit(house)
		account_due = false
	elif world.winter_enabled and in_year == world.WINTER_START_WEEK:
		account_due = true
	else:
		return
	var screen: Dictionary = {"opening_profit": opening_profit, "act_shown": act_shown, "account_due": account_due}
	var result: Error = Save.write_slot(save_path, Save.dump(world), screen)
	if result == OK:
		checkpoint_week = world.week
	else:
		push_warning("Could not autosave to %s (%s)." % [save_path, error_string(result)])


func _weeks_ran() -> void:
	if not _form_ship().is_empty():
		from_port = _form_ship()["loc"]
	refresh()
	_show_next()


# A letter must be answered before the weeks run on. True (and the letter is shown) if one waits.
func _letter_waits() -> bool:
	var letters: Array = Dilemmas.waiting(world, house, true)
	if letters.is_empty():
		return false
	show_letter(letters[0])
	return true


func _finished() -> bool:
	return Campaign.status(world, house)["over"]


# Once the campaign is over nothing more can be done in it. True (and the ending is shown) if it is.
func _over() -> bool:
	if not _finished():
		return false
	show_notice(VM.ending_text(world, house), [["House book", show_book.bind(_over)],
		["Look back over the map", close_notice], ["New house", show_title]])
	return true


func show_opening() -> void:
	show_notice(VM.opening_text(world, house), [["Take up the books", _acknowledge_prompt.bind("guide_laurels", _show_next)]])


func _first_year_prompt(key: String, next: Callable) -> bool:
	if not _prompt_due(key):
		return false
	show_notice(VM.prompt_text(key), [["Read on", _acknowledge_prompt.bind(key, next)]])
	return true


func _prompt_due(key: String) -> bool:
	return world.week < world.WEEKS_PER_YEAR and not house["house"]["flags"].has(key)


func _acknowledge_prompt(key: String, next: Callable) -> void:
	house["house"]["flags"][key] = world.week
	if checkpoint_week >= 0:
		var result: Error = Save.acknowledge_prompt(save_path, seed_in_play, checkpoint_week, key, world.week)
		if result != OK:
			push_warning("Could not save the prompt acknowledgment (%s)." % error_string(result))
	next.call()


# What the head of the house is shown next: the campaign's end, a waiting letter, the page of an act that
# has opened, or the account owed at the lay-up.
func _show_next() -> void:
	close_notice()
	if _over():
		return
	if world.week == 0:
		for key in ["guide_captains", "guide_spring", "guide_laurels"]:
			if _first_year_prompt(key, _show_next):
				return
	if _letter_waits():
		return
	if VM.act_of(world)["index"] > act_shown:
		act_shown = VM.act_of(world)["index"]
		show_notice(VM.act_text(world), [["Read on", after_letter]])
		return
	if account_due:
		if _first_year_prompt("guide_council", _show_next):
			return
		account_due = false
		show_account()


# The first letter explains the arrows beside its choices, until one of them is taken.
func show_letter(letter: Dictionary) -> void:
	var with_key: bool = _prompt_due("guide_arrows")
	var buttons: Array = []
	var shown: Array = VM.letter_options(letter)
	for i in shown.size():
		var o: Dictionary = shown[i]
		var answer: Callable = answer_letter.bind(letter, i)
		if with_key:
			answer = _acknowledge_prompt.bind("guide_arrows", answer)
		buttons.append([o["label"], answer, o["line"], o["locked"] != ""])
	show_notice(VM.letter_text(letter, with_key), buttons)


# Answers a letter and shows what came of it.
func answer_letter(letter: Dictionary, index: int) -> void:
	var told: Array = Dilemmas.answer(world, letter, index)
	if told.is_empty():
		show_letter(letter)
		return
	refresh()
	show_notice("[font_size=22][b]%s[/b][/font_size]\n\n%s" % [letter["title"], "\n\n".join(told)], [["Close", after_letter]])


func after_letter() -> void:
	close_notice()
	_show_next()


# The house panel; in the lay-up its buttons are the winter council's actions.
func show_house() -> void:
	var buttons: Array = []
	for row in [] if _finished() else VM.council_rows(world, house):
		buttons.append([row["text"], do_council.bind(row["id"]) if row["targets"].is_empty() else ask_target.bind(row)])
	buttons.append(["Close", close_notice])
	show_notice(VM.house_text(world, house), buttons, HOUSE_WIDTH)


# The second step of a council action done to someone: which house, port or cog (VM.council_rows).
func ask_target(row: Dictionary) -> void:
	var buttons: Array = row["targets"].map(func(target): return [target["text"], do_council.bind(row["id"], target["id"])])
	buttons.append(["Back", show_house])
	show_notice("[font_size=22][b]%s[/b][/font_size]\n\n%s" % [row["text"], row["ask"]], buttons)


func do_council(id: String, target: String = "") -> void:
	if _over():
		return
	House.council_do(world, house, id, target)
	refresh()
	show_house()


# The house's account for the trading year so far.
func show_account() -> void:
	var opened: int = world.week - world.week % world.WEEKS_PER_YEAR
	var account: Dictionary = VM.year_reckoning(world, house, opened, world.week, opening_profit)
	show_notice(VM.reckoning_text(world, account),
		[["Hold the winter council" if world.is_winter() and not _finished() else "The house", show_house],
		["House book", show_book.bind(show_account)], ["Close", close_notice]], HOUSE_WIDTH)


func show_book(back: Callable) -> void:
	show_notice(VM.house_book_text(world, house), [["Back", back]], HOUSE_WIDTH)


# A panel over the screen: BBCode `text` and one button per [label, Callable] entry. An entry
# may add a line shown under its button (a letter's stakes) and, fourth, true to disable it.
func show_notice(text: String, buttons: Array, width: float = NOTICE_WIDTH) -> void:
	notice_text.custom_minimum_size = Vector2(minf(width, maxf(size.x - NOTICE_MARGIN, 0.0)), 0.0)
	notice_text.fit_content = true
	notice_text.text = text
	for b in notice_buttons.get_children():
		notice_buttons.remove_child(b)
		b.queue_free()
	var first_button: Button = null
	for entry in buttons:
		var group: VBoxContainer = VBoxContainer.new()   # a button and its line sit close together
		group.add_theme_constant_override("separation", 2)
		notice_buttons.add_child(group)
		var b: Button = _button(group, entry[0], entry[1])
		b.disabled = entry.size() > 3 and entry[3]
		if first_button == null and not b.disabled:
			first_button = b
		if entry.size() > 2 and entry[2] != "":
			var under: Label = _label(group, entry[2])
			under.add_theme_color_override("font_color", MapView.DIM)
			under.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	notice.visible = true
	if board != null:
		board.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	if first_button != null:
		first_button.grab_focus()
	_fit_notice.call_deferred()


# A text too long for the screen (a great house's people) scrolls, so its buttons stay in reach.
func _fit_notice() -> void:
	var room: float = maxf(0.0, size.y - notice_buttons.get_combined_minimum_size().y - NOTICE_MARGIN)
	if notice_text.get_content_height() > room:
		notice_text.fit_content = false
		notice_text.custom_minimum_size.y = room
		notice_text.scroll_to_line(0)


func close_notice() -> void:
	notice.visible = false
	if board != null:
		board.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED


# Clicking a port shows it and, while the order form is open, makes it the destination.
func select_city(city: String) -> void:
	selected_city = city
	var i: int = form_dests.find(city)
	if order_box.visible and i >= 0:
		dest_pick.select(i)
		_suggest_qty()
	refresh()


func select_ship(index: int) -> void:
	selected_ship = index
	var s: Dictionary = house["ships"][index]
	selected_city = s["loc"] if s["dest"] == "" else s["dest"]
	from_port = selected_city
	refresh()


func set_from(city: String) -> void:
	from_port = city
	refresh()


func toggle_view() -> void:
	ledger.visible = not ledger.visible
	map.visible = not ledger.visible
	view_button.text = "Show map" if ledger.visible else "Show price ledger"


# A ledger cell: look at that port and that good, and offer them as the order if the ledger is
# comparing against the port the selected ship lies in.
func pick_cell(city: String, good: String) -> void:
	good_picker.select(world.goods.find(good))
	var s: Dictionary = _form_ship()
	if not s.is_empty() and s["loc"] == from_port and form_goods.has(good):
		cargo_pick.select(form_goods.find(good))
	select_city(city)


# Leaves an order on a docked ship; it sails when the week ends. Returns Merchant.order_check.
func give_order(index: int, good: String, dest: String, qty: float) -> Dictionary:
	if _finished():
		return {"ok": false, "reason": "The books are closed."}
	var s: Dictionary = house["ships"][index]
	var check: Dictionary = Merchant.order_check(world, house, s, good, dest, qty)
	if check["ok"]:
		s["order"] = {"good": good, "dest": dest, "qty": qty}
		s["auto"] = false
	refresh()
	return check


func clear_order(index: int) -> void:
	if _finished():
		return
	house["ships"][index].erase("order")
	refresh()


func set_auto(index: int, on: bool) -> void:
	if _finished():
		return
	house["ships"][index]["auto"] = on
	refresh()


# A factor is posted at the winter council and can be recalled at any time.
func recall_factor(city: String) -> void:
	if _finished():
		return
	House.recall_factor(world, house, city, world.week >= Campaign.LOYAL_FROM_YEAR * world.WEEKS_PER_YEAR)
	refresh()


func refresh() -> void:
	if selected_ship >= house["ships"].size():   # a cog can leave the house
		selected_ship = -1
	date_label.text = VM.date_label(world, world.week)
	act_label.text = VM.act_of(world)["title"]
	if _finished():
		stopped = []
	season_label.text = "The books are closed" if _finished() else VM.season_label(world)
	money_label.text = "Capital %d    Profit %+d" % [roundi(house["capital"]), roundi(Merchant.profit(house))]
	sail_button.text = VM.sail_label(world, house)
	ledgers_label.text = VM.ledgers_line(world, house)
	stop_box.visible = not stopped.is_empty()
	stop_box.text = "[color=#f2c14e]%s[/color]" % "\n".join(stopped)
	map.world = world
	map.house = house
	map.good = world.goods[good_picker.selected]
	map.selected_city = selected_city
	map.selected_ship = selected_ship
	map.from_port = from_port
	map.queue_redraw()
	ledger.world = world
	ledger.house = house
	ledger.good = map.good
	ledger.from_port = from_port
	ledger.selected_city = selected_city
	ledger.queue_redraw()
	city_panel.text = _city_text(selected_city)
	factor_button.visible = house["factors"].has(selected_city) and not _finished()
	factor_button.text = "Recall your factor from %s" % VM.city_name(world, selected_city)
	ship_list.clear()
	for row in VM.ship_rows(world, house):
		ship_list.add_item(row["text"])
	if selected_ship >= 0:
		ship_list.select(selected_ship)
	_refresh_form()
	voyages_box.text = "[b]Voyages[/b]\n" + "\n".join(VM.voyage_log(world, house, LOG_LINES))
	news_box.text = "[b]News[/b]\n" + "\n".join(_news_lines())


# The selected ship if it is in port and can take an order; otherwise {}.
func _form_ship() -> Dictionary:
	if selected_ship < 0 or house["ships"][selected_ship]["dest"] != "" or House.on_levy(house["ships"][selected_ship]):
		return {}
	return house["ships"][selected_ship]


func _refresh_form() -> void:
	var s: Dictionary = _form_ship()
	order_box.visible = not s.is_empty() and not _finished()
	if not order_box.visible:
		form_key = ""
		return
	var here: String = s["loc"]
	var key: String = "%d|%s" % [selected_ship, here]
	if key != form_key:
		form_key = key
		form_goods = [""]
		cargo_pick.clear()
		cargo_pick.add_item("(sail empty)")
		for g in world.goods:
			if world.markets[here].has(g):
				form_goods.append(g)
				cargo_pick.add_item(VM.good_name(world, g))
		form_dests = []
		dest_pick.clear()
		for c in world.city_ids:
			if c != here:
				form_dests.append(c)
				dest_pick.add_item("%s (%d wk)" % [VM.city_name(world, c), world.weeks_between[here][c]])
		cargo_pick.select(mini(1, form_goods.size() - 1))
		dest_pick.select(0)
		_suggest_qty()
	auto_check.set_pressed_no_signal(s.get("auto", false))
	_refresh_quote()


# Prefill the quantity with what a careful house would load (cargo sized at the margin).
func _suggest_qty() -> void:
	var s: Dictionary = _form_ship()
	if s.is_empty():
		return
	var q: Dictionary = VM.quote(world, house, s["loc"], form_goods[cargo_pick.selected], form_dests[dest_pick.selected], world.ship_capacity)
	if q["suggested"] > 0.0:
		qty_spin.set_value_no_signal(q["suggested"])
	_refresh_quote()


func _refresh_quote() -> void:
	var s: Dictionary = _form_ship()
	if s.is_empty():
		return
	var good: String = form_goods[cargo_pick.selected]
	var dest: String = form_dests[dest_pick.selected]
	var check: Dictionary = Merchant.order_check(world, house, s, good, dest, qty_spin.value)
	var q: Dictionary = VM.quote(world, house, s["loc"], good, dest, qty_spin.value)
	var t: String = ""
	var notes: Array = []
	if not check["ok"]:
		t = check["reason"]
	elif good == "":
		t = "Sail empty: %d wk at sea, costing %d." % [q["weeks"], roundi(q["voyage_cost"])]
	elif q["qty"] <= 0.0:
		t = "You cannot afford a lot of %s and the voyage." % VM.good_name(world, good).to_lower()
	else:
		var there: String = VM.city_name(world, dest)
		var ware: String = VM.good_name(world, good).to_lower()
		t = "[table=4]"
		for cell in ["Buy", "%d %s here" % [int(q["qty"]), ware], "at %.1f each" % q["buy_avg"], "%+d" % -roundi(q["cost"]),
				"Sell", "in %s" % there, "at %.1f each" % q["sell_avg"], "%+d" % roundi(q["revenue"]),
				"Sail", "%d wk" % q["weeks"], "", "%+d" % -roundi(q["voyage_cost"])]:
			t += "[cell]%s    [/cell]" % cell
		t += "[/table]\n[b]Expected profit %+d[/b] (%+d a week)" % [roundi(q["profit"]), roundi(q["per_week"])]
		if q["qty"] < qty_spin.value:
			notes.append("That is all you can load or afford.")
		notes.append("The board says %.1f here and %.1f in %s. Each lot you buy lifts the price here and each lot you sell lowers it there, so you average %.1f and, after the %d%% toll, %.1f." % [
			q["here_price"], q["known"], there, q["buy_avg"], roundi(world.toll * 100.0), q["sell_avg"]])
		var news: String = "%s's price is %s and will be %d wk old when you land." % [there, VM.age_label(q["age"]), q["age_on_arrival"]]
		if not is_nan(q["typical_move"]):
			news += " Its %s has usually moved about %d%% in that time." % [ware, roundi(q["typical_move"] * 100.0)]
		notes.append(news)
		if q["suggested"] <= 0.0:
			notes.append("At these prices not even the first lot pays.")
		elif q["qty"] > q["suggested"]:
			notes.append("A careful house would load %d: past that, the next lot costs more than it sells for." % int(q["suggested"]))
		notes.append("The ship loads when the week ends, at that week's prices.")
	if world.is_winter():
		notes.append("Ships are laid up: an order waits for spring.")
	if not notes.is_empty():
		t += "\n[font_size=13][color=#9fb0c0]%s[/color][/font_size]" % "\n".join(notes)
	quote_label.text = t


# The cargo in the order form is the good the map and ledger show.
func _on_cargo_picked(index: int) -> void:
	if form_goods[index] != "":
		good_picker.select(world.goods.find(form_goods[index]))
	_suggest_qty()
	refresh()


func _on_give_order() -> void:
	if not _form_ship().is_empty():
		give_order(selected_ship, form_goods[cargo_pick.selected], form_dests[dest_pick.selected], qty_spin.value)


func _on_clear_order() -> void:
	if selected_ship >= 0:
		clear_order(selected_ship)


func _on_auto_toggled(on: bool) -> void:
	if selected_ship >= 0:
		set_auto(selected_ship, on)


func _city_text(city: String) -> String:
	var age: int = VM.news_age(world, house, city)
	var t: String = "[font_size=22][b]%s[/b][/font_size]\n" % VM.city_name(world, city)
	if city == house["home"]:
		t += "Your house. "
	elif house["factors"].has(city):
		t += "Your factor lives here. "
	else:
		t += "You keep no factor here: one is posted at the winter council. %d wk sail from %s. " % [world.weeks_between[house["home"]][city], VM.city_name(world, house["home"])]
	if age <= 0:
		t += "These prices are live.\n\n"
	else:
		t += "Your last letter from here was written %s, %d wk ago.\n\n" % [
			VM.date_label(world, world.recorded_week - age), age]
	var from_name: String = VM.city_name(world, from_port)
	var stored: Array = []
	t += "[table=7]"
	for head in ["Good", "Price", "Usual", "", "" if city == from_port else "Gain", "Takes", ""]:
		t += "[cell][color=#9fb0c0]%s  [/color][/cell]" % head
	for r in VM.price_board(world, house, city, from_port):
		var verdict: String = r["verdict"]
		if r["trend"] != 0:
			verdict += (", " if verdict != "" else "") + ("rising" if r["trend"] > 0 else "falling")
		var gain: String = ""
		if city != from_port and not is_nan(r["gain"]):
			gain = "[color=#%s]%+.1f[/color]" % [(MapView.CHEAP if r["gain"] > 0.0 else MapView.DIM).to_html(false), r["gain"]]
		t += "[cell]%s  [/cell][cell]%.1f  [/cell][cell]%s  [/cell][cell][color=#%s]%s[/color]  [/cell][cell]%s  [/cell][cell]%d  [/cell][cell]%s[/cell]" % [
			r["name"], r["known"], "" if is_nan(r["usual"]) else "%.1f" % r["usual"],
			VERDICT_COLOURS.get(r["verdict"], MapView.DIM).to_html(false), verdict, gain,
			roundi(r["takes"]), "makes" if r["produces"] else "buys"]
		if r["warehouse"] > 0.0:
			stored.append("%d %s" % [int(r["warehouse"]), r["name"].to_lower()])
	t += "[/table]\n[font_size=13][color=#9fb0c0]"
	if city != from_port:
		t += "Gain: what one unit bought in %s gains if sold here, after the toll. " % from_name
	t += "Usual: the average of your letters from here over the past year. "
	t += "Takes: units you can sell here before the price falls %d%%; buying lifts it about as fast.[/color][/font_size]" % roundi(VM.DEPTH_DROP * 100.0)
	if not stored.is_empty():
		t += "\nIn your warehouse: %s." % ", ".join(stored)
	return t


func _news_lines() -> Array:
	return VM.news_lines(world, house, LOG_LINES).map(func(n):
		return n["text"] if n["active"] else "[color=#6b7a88]%s[/color]" % n["text"])


func _build() -> void:
	var margin: MarginContainer = MarginContainer.new()
	board = margin
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var root: VBoxContainer = VBoxContainer.new()
	margin.add_child(root)

	var top: HBoxContainer = HBoxContainer.new()
	top.add_theme_constant_override("separation", 18)
	root.add_child(top)
	date_label = _label(top, "")
	season_label = _label(top, "")
	money_label = _label(top, "")
	var gap: Control = Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	_label(top, "Map shows")
	good_picker = OptionButton.new()
	for g in world.goods:
		good_picker.add_item(VM.good_name(world, g))
	good_picker.item_selected.connect(func(_i): refresh())
	top.add_child(good_picker)
	view_button = _button(top, "Show price ledger", toggle_view)
	_button(top, "Year's account", show_account)
	_button(top, "One week", advance.bind(1))
	sail_button = _button(top, "", sail)
	var second: HBoxContainer = HBoxContainer.new()
	second.add_theme_constant_override("separation", 18)
	root.add_child(second)
	act_label = _label(second, "")
	act_label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	ledgers_label = _rich(second)
	ledgers_label.fit_content = true
	ledgers_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(second, "The house", show_house)
	_button(second, "House book", func(): show_book(close_notice))
	stop_box = _rich(root)
	stop_box.fit_content = true

	var mid: HBoxContainer = HBoxContainer.new()
	mid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(mid)
	var left: VBoxContainer = VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.add_child(left)
	map = MapView.new()
	map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map.clip_contents = true
	map.city_clicked.connect(select_city)
	left.add_child(map)
	ledger = LedgerView.new()
	ledger.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ledger.clip_contents = true
	ledger.visible = false
	ledger.cell_clicked.connect(pick_cell)
	ledger.port_clicked.connect(set_from)
	left.add_child(ledger)
	var bottom: HBoxContainer = HBoxContainer.new()
	bottom.custom_minimum_size.y = 170
	left.add_child(bottom)
	voyages_box = _rich(bottom)
	voyages_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	voyages_box.size_flags_stretch_ratio = 1.6
	news_box = _rich(bottom)
	news_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var side_box: VBoxContainer = VBoxContainer.new()
	side_box.custom_minimum_size.x = 515
	mid.add_child(side_box)
	city_panel = _rich(side_box)
	city_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	factor_button = _button(side_box, "", func(): recall_factor(selected_city))
	_label(side_box, "Your ships (select one in port to order it yourself)")
	ship_list = ItemList.new()
	ship_list.custom_minimum_size.y = 70
	ship_list.item_selected.connect(select_ship)
	side_box.add_child(ship_list)

	order_box = VBoxContainer.new()
	side_box.add_child(order_box)
	var pick_row: HBoxContainer = HBoxContainer.new()
	order_box.add_child(pick_row)
	qty_spin = SpinBox.new()
	qty_spin.step = world.chunk
	qty_spin.max_value = world.ship_capacity
	qty_spin.value = world.ship_capacity
	qty_spin.value_changed.connect(func(_v): _refresh_quote())
	pick_row.add_child(qty_spin)
	cargo_pick = OptionButton.new()
	cargo_pick.item_selected.connect(_on_cargo_picked)
	pick_row.add_child(cargo_pick)
	_label(pick_row, "to")
	dest_pick = OptionButton.new()
	dest_pick.item_selected.connect(func(_i): _suggest_qty())
	pick_row.add_child(dest_pick)
	quote_label = _rich(order_box)
	quote_label.custom_minimum_size.y = 230
	var act_row: HBoxContainer = HBoxContainer.new()
	order_box.add_child(act_row)
	_button(act_row, "Give order", _on_give_order)
	_button(act_row, "Clear order", _on_clear_order)
	auto_check = CheckBox.new()
	auto_check.text = "Let the captain trade"
	auto_check.toggled.connect(_on_auto_toggled)
	act_row.add_child(auto_check)


# The notice panel dims the screen and takes the clicks while it is up.
func _build_notice() -> void:
	var shade: ColorRect = ColorRect.new()
	shade.color = Color(0.03, 0.06, 0.1, 0.75)
	shade.visible = false
	add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	notice = shade
	var centre: CenterContainer = CenterContainer.new()
	shade.add_child(centre)
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel: PanelContainer = PanelContainer.new()
	var surface: StyleBoxFlat = StyleBoxFlat.new()
	surface.bg_color = Color("192838")
	surface.border_color = Color("476078")
	surface.set_border_width_all(1)
	surface.set_corner_radius_all(6)
	panel.add_theme_stylebox_override("panel", surface)
	centre.add_child(panel)
	var pad: MarginContainer = MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		pad.add_theme_constant_override("margin_" + side, 18)
	panel.add_child(pad)
	var box: VBoxContainer = VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	pad.add_child(box)
	notice_text = _rich(box)
	notice_text.fit_content = true
	notice_buttons = VBoxContainer.new()
	notice_buttons.add_theme_constant_override("separation", 12)
	box.add_child(notice_buttons)


func _label(parent: Node, text: String) -> Label:
	var l: Label = Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _rich(parent: Node) -> RichTextLabel:
	var r: RichTextLabel = RichTextLabel.new()
	r.bbcode_enabled = true
	parent.add_child(r)
	return r
