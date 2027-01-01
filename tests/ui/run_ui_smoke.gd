extends SceneTree

# Headless smoke test of the map screen: build it, give orders by hand, then sail two years the
# way the player does (the weeks run until something stops them), answering every letter,
# holding the winter council and visiting every port and ship. Then the campaign's ends: a second ban, a
# new house, and that house played by rule to the Peace.
# A script error fails the run (Godot prints it and the counts below do not appear).
# Run: godot --headless --path kontor-prototype --script res://tests/ui/run_ui_smoke.gd

const VM = preload("res://scripts/ui/view_model.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Campaign = preload("res://scripts/sim/campaign.gd")
const Save = preload("res://scripts/sim/save.gd")

const WEEKS: int = 110
const POKE_WEEKS: int = 20

var answered: int = 0
var keys_seen: int = 0
var key_ok: bool = true


# Answers every waiting letter through the screen, taking the options in turn.
func _answer(main: Control) -> void:
	while not Dilemmas.waiting(main.world, main.house).is_empty():
		var letter: Dictionary = Dilemmas.waiting(main.world, main.house, true)[0]
		main.show_letter(letter)
		var index: int = answered % letter["options"].size()
		if letter["options"][index]["locked"] != "":
			index = Dilemmas.choose(main.world, main.house, letter, "balanced")
		_take(main, index)
		_press(main, "Close")
		answered += 1
	_read_prompts(main)


# Takes an option of the letter on the screen. The key to the arrows must be there until the first answer of
# the first year, and never after it.
func _take(main: Control, index: int) -> void:
	var due: bool = main.world.week < main.world.WEEKS_PER_YEAR and not main.house["house"]["flags"].has("guide_arrows")
	if main.notice_text.text.contains(VM.ARROW_KEY) != due:
		push_error("The key to the arrows is %s." % ("missing" if due else "shown twice"))
		key_ok = false
	main.notice_buttons.get_child(index).get_child(0).pressed.emit()
	key_ok = key_ok and (not due or main.house["house"]["flags"].has("guide_arrows"))
	keys_seen += int(due)


func _press(main: Control, label: String) -> bool:
	for group in main.notice_buttons.get_children():
		var button = group.get_child(0)
		if button is Button and button.text == label and not button.disabled:
			button.pressed.emit()
			return true
	return false


func _read_prompts(main: Control) -> void:
	while main.notice.visible and VM.PROMPTS.values().any(func(p): return main.notice_text.text.contains(p[0])):
		if not _press(main, "Read on"):
			break


func _start(main: Control) -> bool:
	if not _press(main, "New house") or not _press(main, "Start house") or main.world == null:
		return false
	var ok: bool = main.notice_text.text.contains("four ledgers") and _press(main, "Take up the books")
	_read_prompts(main)
	return ok and not main.notice.visible


func _initialize() -> void:
	var directory: DirAccess = DirAccess.create_temp("kontor-ui-smoke")
	if directory == null:
		print("ui smoke: could not create an isolated save directory -> FAIL")
		quit(1)
		return
	var slot: String = directory.get_current_dir().path_join("save.json")
	var main: Control = _open_game(slot, [])
	await process_frame   # _ready runs once the tree has started
	var ok: bool = main.world == null and main.notice_text.text.contains("Kontor") and not _press(main, "Continue")
	ok = _press(main, "How the year runs") and main.notice_text.text.contains("Trading season") and _press(main, "Back") and ok
	ok = _start(main) and ok
	var w = main.world
	var ships: Array = main.house["ships"]
	ok = ok and ships[0].get("auto", false) and ships[1].get("auto", false)
	main.show_guide()
	ok = ok and main.sail_button.get_focus_mode_with_override() == Control.FOCUS_NONE
	ok = ok and main.notice.is_ancestor_of(root.gui_get_focus_owner())
	main.close_notice()
	ok = ok and main.sail_button.get_focus_mode_with_override() == Control.FOCUS_ALL
	# An order by hand takes the ship from its captain; a bad order leaves it with him.
	ok = ok and main.give_order(0, "salt", "scania", 40.0)["ok"] and not main.give_order(1, "salt", "hamburg", 40.0)["ok"]
	ok = ok and not ships[0].get("auto", false) and ships[1].get("auto", false)
	main.set_auto(1, false)
	main.advance(1)
	_answer(main)
	ok = ok and ships[0]["dest"] == "scania" and ships[1]["dest"] == ""
	# Sailing on stops at once for the ship with no orders, and again when the other lands.
	main.sail()
	ok = ok and w.week == 2 and not main.stopped.is_empty() and main.stop_box.visible
	_answer(main)
	main.set_auto(1, true)
	while ships[0]["dest"] != "":
		main.sail()
		_answer(main)
	ok = ok and ships[0]["loc"] == "scania" and not ships[0].get("auto", false)
	main.set_auto(0, true)
	ok = ok and not main.factor_button.visible   # a factor is posted only at the winter council
	for i in POKE_WEEKS:
		main.advance(1)
		_answer(main)
		main.select_city(w.city_ids[i % w.city_ids.size()])
		main.select_ship(i % ships.size())
		main.toggle_view()
		main.set_from(w.city_ids[(i * 5) % w.city_ids.size()])
		main.pick_cell(w.city_ids[(i * 7) % w.city_ids.size()], w.goods[i % w.goods.size()])
	var stops: int = 0
	var accounts: int = 0
	var springs: int = 0
	var councils: int = 0
	var posted: int = 0
	var saves_ok: bool = not FileAccess.file_exists(slot)
	while w.week < WEEKS:
		var previous_save: String = FileAccess.get_file_as_string(slot) if FileAccess.file_exists(slot) else ""
		# Take the first lay-up through the One week button. Sail reaches the springs.
		if w.week < w.WINTER_START_WEEK:
			main.advance(1)
		else:
			main.sail()
		stops += 1
		ok = ok and (w.week < w.WINTER_START_WEEK or not main.stopped.is_empty())
		var in_year: int = w.week % w.WEEKS_PER_YEAR
		if in_year == w.WINTER_START_WEEK or in_year == 0:
			var saved: Dictionary = Save.read_slot(slot)
			var restored = Save.restore(saved)
			saves_ok = saves_ok and restored != null and restored.week == w.week
			if w.week <= w.WEEKS_PER_YEAR:
				saves_ok = _resume_slot(main, slot, in_year == w.WINTER_START_WEEK) and saves_ok
		else:
			var current_save: String = FileAccess.get_file_as_string(slot) if FileAccess.file_exists(slot) else ""
			saves_ok = saves_ok and previous_save == current_save
		if not Dilemmas.waiting(w, main.house).is_empty():
			var week_before: int = w.week
			main.sail()   # a letter must be answered first: this shows it and runs no week
			ok = ok and w.week == week_before and main.notice.visible
		_answer(main)
		if w.week % w.WEEKS_PER_YEAR == w.WINTER_START_WEEK:
			accounts += 1
			ok = ok and main.notice.visible and main.notice_text.text.contains("The account for")
			main.show_house()
			ok = ok and main.notice_text.text.contains("Winter council")
			main.do_council("feast")
			councils += 1 if int(main.house["house"]["council_left"]) == 1 else 0
			# The second action posts a factor, chosen from the list of ports; he is recalled for nothing.
			var rows: Array = VM.council_rows(w, main.house).filter(func(r): return r["id"] == "factor")
			if not rows.is_empty():   # a house put out of the Hanse has no port to post one to
				var port: String = rows[0]["targets"][0]["id"]
				main.ask_target(rows[0])
				main.notice_buttons.get_child(0).get_child(0).pressed.emit()   # the first port's own button
				main.select_city(port)
				ok = ok and main.house["factors"].has(port) and main.factor_button.visible
				main.recall_factor(port)
				ok = ok and not main.house["factors"].has(port) and not main.factor_button.visible
				posted += 1
			main.close_notice()
		if w.week % w.WEEKS_PER_YEAR == 0:
			springs += 1
		main.show_account()
		main.show_house()
		main.close_notice()
	var year_ok: bool = accounts == 2 and springs >= 2 and councils == 2 and posted >= 1 and answered >= 4
	print("ui smoke: %d weeks, %d stops, %d letters, %d accounts, %d councils, %d voyages logged, residual %.9f -> %s" % [
		w.week, stops, answered, accounts, councils, w.ledger.size(), w.conservation_residual(),
		"PASS" if ok and year_ok and absf(w.conservation_residual()) < 1e-6 else "FAIL (flow %s, year %s)" % [ok, year_ok]])
	ok = ok and year_ok and absf(w.conservation_residual()) < 1e-6
	var ends_ok: bool = _ends(main)
	print("ui smoke: the campaign's ends -> %s" % ("PASS" if ends_ok else "FAIL"))
	var campaign_ok: bool = _campaign(slot)
	print("ui smoke: title through Continue and the Peace -> %s" % ("PASS" if campaign_ok else "FAIL"))
	saves_ok = _fallbacks(slot) and saves_ok
	print("ui smoke: seasonal autosaves and startup continuation -> %s" % ("PASS" if saves_ok else "FAIL"))
	DirAccess.remove_absolute(slot)
	key_ok = key_ok and keys_seen > 0
	print("ui smoke: the key to the arrows, on %d first letters -> %s" % [keys_seen, "PASS" if key_ok else "FAIL"])
	quit(0 if ok and ends_ok and saves_ok and campaign_ok and key_ok else 1)


func _open_game(slot: String, args: PackedStringArray) -> Control:
	var main: Control = load("res://scenes/main.tscn").instantiate()
	main.save_path = slot
	main.launch_args = args
	root.add_child(main)
	return main


func _resume_slot(main: Control, slot: String, lay_up: bool) -> bool:
	var resumed: Control = _open_game(slot, ["--seed=91", "--continue"])
	var ok: bool = resumed.world.week == main.world.week and resumed.seed_in_play == main.seed_in_play
	ok = ok and resumed.world.state_signature() == main.world.state_signature()
	ok = ok and is_same(resumed.house, resumed.world.merchant_by_id("player"))
	ok = ok and resumed.selected_ship == -1 and resumed.opening_profit == main.opening_profit
	if lay_up:
		ok = ok and resumed.notice.visible
		var previous_answers: int = answered
		_answer(resumed)
		answered = previous_answers
		ok = ok and resumed.notice_text.text.contains("The account for")
	resumed.queue_free()
	return ok


func _fallbacks(slot: String) -> bool:
	var fresh: Control = _open_game(slot, ["--seed=91"])
	var ok: bool = _press(fresh, "New house") and fresh.seed_field.text == "91"
	var occupied: bool = FileAccess.file_exists(slot)
	ok = ok and fresh.notice_text.text.contains("One save slot") == occupied
	fresh.seed_field.text = "9223372036854775808"
	_press(fresh, "Start house")
	ok = ok and fresh.world == null and fresh.notice_text.text.contains("Enter a whole number")
	ok = ok and fresh.notice_text.text.contains("One save slot") == occupied
	fresh.seed_field.text = "-91"
	ok = _press(fresh, "Start house") and fresh.seed_in_play == -91 and ok
	for contents in ["", "{", JSON.stringify({"version": Save.SAVE_VERSION + 1})]:
		if contents.is_empty():
			DirAccess.remove_absolute(slot)
		else:
			var file: FileAccess = FileAccess.open(slot, FileAccess.WRITE)
			if file == null:
				return false
			file.store_string(contents)
			file.close()
		var resumed: Control = _open_game(slot, ["--seed=91", "--continue"])
		ok = ok and resumed.world == null
		ok = ok and resumed.notice.visible and resumed.notice_text.text.contains(
			VM.continue_message("missing" if contents.is_empty() else "unreadable"))
		ok = ok and (not FileAccess.file_exists(slot) if contents.is_empty() else FileAccess.get_file_as_string(slot) == contents)
		resumed.queue_free()
	var legacy_ok: bool = _legacy_slot(fresh, slot)
	fresh.queue_free()
	return ok and legacy_ok


func _legacy_slot(fresh: Control, slot: String) -> bool:
	var w = fresh.world
	w.week = w.WINTER_START_WEEK
	fresh.house["house"].erase("spring_ledgers")
	fresh.house["house"]["flags"].clear()
	w.deck = Dilemmas.load_deck()
	var old_creditors: Dictionary = w.deck.filter(func(spec): return spec["id"] == "creditors").front()
	old_creditors["options"][3]["effects"] = [["relief"], ["loyalty", "all", -12]]
	if not Dilemmas._write(w, fresh.house, old_creditors, {"debt": 500.0, "rival": "rival0"}):
		return false
	var screen: Dictionary = {"opening_profit": 40.0, "account_due": true, "act_shown": 0}
	var data: Dictionary = Save.dump(w)
	if Save.write_slot(slot, data, screen) != OK:
		return false
	var original: String = FileAccess.get_file_as_string(slot)
	var setup: Control = _open_game(slot, [])
	var warned: bool = _press(setup, "New house") and setup.notice_text.text.contains("One save slot")
	if not warned or not _press(setup, "Back") or FileAccess.get_file_as_string(slot) != original:
		return false
	setup.queue_free()
	var prior: Control = _open_game(slot, ["--continue"])
	_read_prompts(prior)
	var ok: bool = prior.world != null
	if ok:
		var pending: Dictionary = Dilemmas.waiting(prior.world, prior.house).front()
		var installed: Dictionary = prior.world.deck.filter(func(spec): return spec["id"] == "creditors").front()
		ok = pending["options"][3]["effects"] == [["relief"], ["loyalty", "all", -12]]
		ok = ok and installed["options"][3]["effects"] == [["defer_wages"]]
		_answer(prior)
		ok = ok and prior.notice_text.text.contains("opening figures for Coin")
	prior.queue_free()
	data["version"] = Save.SAVE_VERSION + 1
	if Save.write_slot(slot, data, screen) != OK:
		return false
	var incompatible: Control = _open_game(slot, ["--continue"])
	ok = ok and incompatible.world == null and incompatible.notice_text.text.contains(VM.continue_message("version"))
	incompatible.queue_free()
	return ok


# A second ban ends the campaign on the screen, and after it nothing can be changed; a new house starts afresh; and
# played by rule it comes to the Peace.
func _ends(main: Control) -> bool:
	var w = main.world
	main.house["house"]["bans"] = Campaign.BANS_TO_LOSE
	var week: int = w.week
	main.sail()
	var ok: bool = w.week == week and main.notice.visible and main.notice_text.text.contains("Put out for good")
	main.advance(1)
	ok = ok and w.week == week
	w.week = 2 * w.WEEKS_PER_YEAR + w.WINTER_START_WEEK   # a lay-up, with a council that could be held and a factor to recall
	main.house["house"]["council_left"] = 2
	main.house["capital"] = 9000.0
	main.house["factors"].append("visby")
	main.do_council("feast")
	main.recall_factor("visby")
	var auto: bool = main.house["ships"][0].get("auto", false)
	main.set_auto(0, not auto)
	main.close_notice()
	main.select_city("visby")
	ok = ok and main.house["capital"] == 9000.0 and main.house["house"]["council_left"] == 2 and main.house["factors"].has("visby")
	ok = ok and main.house["ships"][0].get("auto", false) == auto and not main.give_order(0, "salt", "scania", 5.0)["ok"]
	ok = ok and not main.factor_button.visible and not main.order_box.visible and not main.stop_box.visible
	main.sail()
	main.select_ship(0)
	ok = _press(main, "New house") and _start(main) and ok
	ok = ok and main.world != w and main.world.week == 0 and main.selected_ship == -1 and main.house["house"]["bans"] == 0
	w = main.world
	w.week = w.WEEKS_PER_YEAR
	main.house["capital"] = -900.0
	main.sail()
	return ok and w.week == w.WEEKS_PER_YEAR and main.notice_text.text.contains("Wound up")


func _campaign(slot: String) -> bool:
	DirAccess.remove_absolute(slot)
	var main: Control = _open_game(slot, [])
	var ok: bool = _start(main)
	var resumed: bool = false
	var saw_second_act: bool = false
	var steps: int = 0
	while not Campaign.status(main.world, main.house)["over"] and steps <= Campaign.PEACE_WEEK:
		main.sail()
		_read_prompts(main)
		while not Campaign.status(main.world, main.house)["over"] and not Dilemmas.waiting(main.world, main.house).is_empty():
			var letter: Dictionary = Dilemmas.waiting(main.world, main.house, true)[0]
			main.show_letter(letter)
			_take(main, Dilemmas.choose(main.world, main.house, letter, "balanced"))
			_press(main, "Close")
			_read_prompts(main)
		saw_second_act = saw_second_act or main.notice_text.text.contains("The uneasy peace")
		_press(main, "Read on")
		if main.world.week == main.world.WINTER_START_WEEK and not resumed:
			var old_main: Control = main
			var saved = Save.restore(Save.read_slot(slot))
			main = _open_game(slot, [])
			ok = _press(main, "Continue") and ok
			ok = ok and saved.state_signature() == main.world.state_signature()
			for key in VM.PROMPTS.keys() + ["guide_arrows"]:
				ok = ok and main.house["house"]["flags"].has(key)
			_answer(main)
			ok = ok and main.notice_text.text.contains("The account for")
			old_main.queue_free()
			resumed = true
		Dilemmas.council(main.world, main.house, "balanced")
		steps += 1
	ok = ok and resumed and saw_second_act and Campaign.status(main.world, main.house)["kind"] == "peace"
	ok = _press(main, "House book") and main.notice_text.text.contains("[b]1369[/b]") and _press(main, "Back") and ok
	ok = _press(main, "Look back over the map") and not main.notice.visible and ok
	main.queue_free()
	return ok
