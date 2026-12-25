extends SceneTree

# Opens the map screen in a real window, plays some weeks and saves a screenshot, for checking
# the layout by eye. Not headless (the headless renderer draws nothing).
# Run: godot --path kontor-prototype --script res://tests/ui/run_ui_capture.gd -- --out=C:/tmp/kontor.png --weeks=20
# Add --view=ledger for the price ledger instead of the map, --view=letter for the first letter,
# or --view=account / --view=council for the year's account or the winter council at the lay-up
# (of the first year, or with --year=8 of the ninth, with the councils before it held by rule).
# --view=title is the opening panel, --view=opening the first notice after starting a house,
# --view=ending the Peace (--rule=coin for a house that loses), and
# --view=creditors the letter to a house short of coin. --view=act with --year=3 or 7 is the page of an act.
# --view=letter --id=visby sails by rule to the week a named letter comes; --view=levy shows a cog on levy.

const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Campaign = preload("res://scripts/sim/campaign.gd")
const VM = preload("res://scripts/ui/view_model.gd")

func _initialize() -> void:
	var out: String = "user://kontor_capture.png"
	var weeks: int = 20
	var year: int = 0
	var id: String = ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.get_slice("=", 1)
		elif a.begins_with("--weeks="):
			weeks = int(a.get_slice("=", 1))
		elif a.begins_with("--year="):
			year = int(a.get_slice("=", 1))
		elif a.begins_with("--id="):
			id = a.get_slice("=", 1)
	var main: Control = load("res://scenes/main.tscn").instantiate()
	var directory: DirAccess = DirAccess.create_temp("kontor-ui-capture")
	if directory == null:
		push_error("Could not create an isolated directory for capture saves.")
		quit(1)
		return
	main.save_path = directory.get_current_dir().path_join("capture.json")
	main.launch_args = PackedStringArray(Array(OS.get_cmdline_user_args()).filter(func(a): return a.begins_with("--seed=")))
	root.add_child(main)
	await process_frame   # _ready runs once the tree has started
	var view: String = ""
	var rule: String = "balanced"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--view="):
			view = a.get_slice("=", 1)
		elif a.begins_with("--rule="):
			rule = a.get_slice("=", 1)
	if view == "title":
		await _save(out)
		return
	main.show_setup()
	main.notice_buttons.get_child(1).get_child(0).pressed.emit()
	if view == "opening":
		await _save(out)
		return
	main.notice_buttons.get_child(0).get_child(0).pressed.emit()
	_read_prompts(main)
	main.set_auto(0, true)
	main.advance(weeks)
	main.select_ship(1)
	main.select_city("bergen")
	if OS.get_cmdline_user_args().has("--view=ledger"):
		main.toggle_view()
		main.close_notice()
	if view == "act":
		while main.world.week < year * main.world.WEEKS_PER_YEAR:
			_by_rule(main, rule)
		main.refresh()
		main.show_notice(VM.act_text(main.world), [["Read on", main.after_letter]])
	elif view == "letter" and id != "":
		while not main.world.pending.any(func(l): return l["id"] == id and l["merchant"] == main.house["id"]) and main.world.week < Campaign.PEACE_WEEK:
			_by_rule(main, rule)
		if not Dilemmas.waiting(main.world, main.house).any(func(letter): return letter["id"] == id):
			push_error("The playthrough did not receive letter %s." % id)
			quit(1)
			return
		main.refresh()
		main.act_shown = 2
		var letter: Dictionary = Dilemmas.waiting(main.world, main.house, true).filter(func(l): return l["id"] == id).front()
		main.show_letter(letter)
	elif view == "levy":
		main.house["house"]["levies"].append({"weeks": 14, "p": 0.0})
		while not main.house["ships"].any(func(s): return s.has("levy_until")):
			_by_rule(main, rule)
		main.select_ship(0)
		main.close_notice()
	elif view == "letter":   # sail on to the first letter
		while Dilemmas.waiting(main.world, main.house).is_empty():
			main.sail()
		_read_prompts(main)
	elif view == "account" or view == "council":   # sail on to the lay-up, answering letters
		while main.world.week < year * main.world.WEEKS_PER_YEAR + main.world.WINTER_START_WEEK:
			if main.world.is_winter():
				Dilemmas.council(main.world, main.house, "balanced")
			main.sail()
			_read_prompts(main)
			while not Dilemmas.waiting(main.world, main.house).is_empty():
				var letter: Dictionary = Dilemmas.waiting(main.world, main.house, true)[0]
				main.answer_letter(letter, Dilemmas.choose(main.world, main.house, letter, rule))
				main.after_letter()
				_read_prompts(main)
		if view == "council":
			main.show_house()
		else:
			main.show_account()
	elif view == "ending":
		while not Campaign.status(main.world, main.house)["over"]:
			Dilemmas.answer_all(main.world, main.house, rule)
			Dilemmas.council(main.world, main.house, rule)
			main.world.tick()
		main.refresh()
		main.sail()
	elif view == "creditors":
		Dilemmas.answer_all(main.world, main.house, rule)
		while main.world.week < 42:
			main.world.tick()
			Dilemmas.answer_all(main.world, main.house, rule)
		main.house["capital"] = -300.0
		while not Dilemmas.waiting(main.world, main.house).any(func(l): return l["id"] == "creditors"):
			main.house["capital"] = -300.0
			Dilemmas.answer_all(main.world, main.house, rule)
			main.world.tick()
		main.refresh()
		main.sail()
		_read_prompts(main)
	await _save(out)


# One week of the house played by rule, off the screen. A letter it brings is answered the next time.
func _by_rule(main: Control, rule: String) -> void:
	Dilemmas.answer_all(main.world, main.house, rule)
	Dilemmas.council(main.world, main.house, rule)
	main.world.tick()


func _read_prompts(main: Control) -> void:
	while main.notice.visible and VM.PROMPTS.values().any(func(p): return main.notice_text.text.contains(p[0])):
		main.notice_buttons.get_child(0).get_child(0).pressed.emit()


func _save(out: String) -> void:
	for i in 5:
		await process_frame
	await RenderingServer.frame_post_draw
	var result: Error = root.get_texture().get_image().save_png(out)
	if result == OK:
		print("saved ", out)
	else:
		push_error("Could not save capture to %s (%s)." % [out, error_string(result)])
	quit(0 if result == OK else 1)
