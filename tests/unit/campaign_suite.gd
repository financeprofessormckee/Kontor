extends RefCounted

# The campaign's spine (campaign.gd): the laurels on both sides of their thresholds, the ways the
# campaign ends, and the texts it ends with.

const World = preload("res://scripts/sim/world.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Rivals = preload("res://scripts/sim/rivals.gd")
const Campaign = preload("res://scripts/sim/campaign.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")
const VM = preload("res://scripts/ui/view_model.gd")
const Save = preload("res://scripts/sim/save.gd")


func _world() -> Object:
	var w = World.new()
	w.setup(1, false)
	w.house_layer_enabled = true
	var m: Dictionary = w.add_merchant("player", "player", "lubeck", 2, 2000.0)
	Rivals.add_cast(w, 2, 2000.0)
	House.setup(w, m)
	return w


func _held(w, ledger: String) -> bool:
	return Campaign.laurels(w, w.merchants[0])[ledger]["held"]


# A house that holds all four laurels at the Peace.
func _great(w) -> void:
	var m: Dictionary = w.merchants[0]
	m["capital"] = 90000.0
	House.move_loyalty(m, "all", 100.0)
	m["house"]["office"] = "ratsherr"
	for i in Campaign.MIN_FRIENDS:
		m["house"]["relations"]["rival%d" % i] = House.FRIEND
		m["house"]["old_friends"].append("rival%d" % i)
	w.week = Campaign.PEACE_WEEK


func run(t) -> Dictionary:
	t.begin("campaign")
	_laurels(t)
	_recalled_factors(t)
	_status(t)
	_endings(t)
	return t.end()


func _recalled_factors(t) -> void:
	var w = _world()
	var m: Dictionary = w.merchants[0]
	w.week = Campaign.LOYAL_FROM_YEAR * World.WEEKS_PER_YEAR - 1
	var old = Save.restore(JSON.parse_string(JSON.stringify(Save.dump(w))))
	t.assert_true("a seasonal save without recall records still loads", old != null)
	if old == null:
		return
	m = old.merchants[0]
	Merchant.hire_factor(m, "bruges")
	House.sync_people(old, m)
	House.recall_factor(old, m, "bruges", false)
	t.assert_true("an early recall does not count", not m["house"].has("recalled_loyalty"))
	old.week += 1
	Merchant.hire_factor(m, "bruges")
	Merchant.hire_factor(m, "bergen")
	House.sync_people(old, m)
	House.person_at(m, "factor", "bruges")["loyalty"] = 30.0
	House.person_at(m, "factor", "bergen")["loyalty"] = 35.0
	t.assert_true("the fall in loyalty costs the House laurel", not _held(old, "house"))
	House.recall_factor(old, m, "bruges", true)
	House.recall_factor(old, m, "bruges", true)
	t.assert_true("recalling one factor cannot restore the laurel", not _held(old, "house"))
	House.recall_factor(old, m, "bergen", true)
	t.assert_true("the live ledger improves but the laurel still counts both men",
		House.mean_loyalty(m) >= Campaign.MIN_LOYALTY and not _held(old, "house"))
	var resumed = Save.restore(JSON.parse_string(JSON.stringify(Save.dump(old))))
	t.assert_true("the laurel counts the same men after continuing a save", resumed != null
		and resumed.merchants[0]["house"]["recalled_loyalty"] == [30.0, 35.0] and not _held(resumed, "house"))


func _laurels(t) -> void:
	var w = _world()
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	var before: String = w.state_signature() + str(h)

	# Coin: by worth, which counts the cogs.
	t.assert_close("a house's worth is its gain and its cogs at the yard's price", Merchant.profit(m) + 2.0 * House.COG_RESALE, Campaign.worth(m))
	h["debts"].append({"to": "rival0", "owed": 550.0, "due": 90})
	t.assert_close("less what it owes", Merchant.profit(m) + 2.0 * House.COG_RESALE - 550.0, Campaign.worth(m))
	h["debts"].clear()
	for i in Campaign.COIN_RANK - 1:
		w.merchants[i + 1]["capital"] = 50000.0
	t.assert_eq("equal houses share the better place", Campaign.COIN_RANK, Campaign.rank(w, m))
	t.assert_true("the last of the richest holds the Coin laurel", _held(w, "coin"))
	var last: Dictionary = w.merchants[Campaign.COIN_RANK]
	w.add_ship(last, last["home"])
	t.assert_true("one more cog in another house takes it", not _held(w, "coin"))

	# House: loyalty, and no desertion late in the campaign.
	House.move_loyalty(m, "all", Campaign.MIN_LOYALTY - House.START_LOYALTY)
	t.assert_true("loyalty at the line holds the House laurel", _held(w, "house"))
	House.move_loyalty(m, "all", -1.0)
	t.assert_true("and just under it does not", not _held(w, "house"))
	House.move_loyalty(m, "all", 30.0)
	w.week = Campaign.LOYAL_FROM_YEAR * w.WEEKS_PER_YEAR - 1
	House.note(w, m, "x", true, "master_left")
	House.note(w, m, "x", true, "ban")
	t.assert_true("a man lost before the year it counts from is forgiven", _held(w, "house"))
	for kind in Campaign.DESERTIONS:
		w.week = Campaign.LOYAL_FROM_YEAR * w.WEEKS_PER_YEAR
		House.note(w, m, "x", true, kind)
		t.assert_true("one lost after it is not (%s)" % kind, not _held(w, "house"))
		h["log"].pop_back()

	# The last cog's master, who leaves his cog behind, counts as a man lost.
	var w2 = _world()
	var lone: Dictionary = w2.merchants[0]
	House.remove_ship(lone, 1)
	House.move_loyalty(lone, "all", -100.0)
	w2.week = 9 * w2.WEEKS_PER_YEAR + w2.WINTER_START_WEEK
	House._year_end(w2, lone)
	t.assert_eq("the master of the last cog counts when he goes", 1, Campaign.deserted(w2, lone))

	# Standing: a seat, inside the Hanse.
	t.assert_true("a Kaufmann has no Standing laurel", not _held(w, "standing"))
	h["office"] = "ratsherr"
	t.assert_true("a Ratsherr has", _held(w, "standing"))
	h["office"] = "burgermeister"
	t.assert_true("and a Bürgermeister", _held(w, "standing"))
	h["banned"]["bruges"] = w.week + 10
	t.assert_true("but not outside the Hanse", not _held(w, "standing"))
	h["banned"].clear()

	# Rivals: friends, and no enemy.
	for i in Campaign.MIN_FRIENDS:
		t.assert_true("%d friends are too few" % i, not _held(w, "rivals"))
		h["relations"]["rival%d" % i] = House.FRIEND
	t.assert_true("friends made this winter do not count", not _held(w, "rivals"))
	for i in Campaign.MIN_FRIENDS:
		h["relations"]["rival%d" % i] = House.FRIEND / (1.0 - House.RELATION_DRIFT) + 0.1
	h["office"] = "ratsherr"   # a Bürgermeister is envied
	House._year_end(w, m)
	t.assert_true("those who were friends as the lay-up began do", _held(w, "rivals"))
	h["relations"]["rival0"] = House.FRIEND - 1.0
	t.assert_true("while they stay friends", not _held(w, "rivals"))
	h["relations"]["rival0"] = House.FRIEND
	h["relations"]["rival5"] = House.ENEMY
	t.assert_true("one enemy takes it", not _held(w, "rivals"))

	# Reading changes nothing.
	var w3 = _world()
	Campaign.laurels(w3, w3.merchants[0])
	Campaign.status(w3, w3.merchants[0])
	Campaign.ending(w3, w3.merchants[0])
	t.assert_eq("judging a house changes nothing in the world", before, w3.state_signature() + str(w3.merchants[0]["house"]))


func _status(t) -> void:
	var w = _world()
	var m: Dictionary = w.merchants[0]
	var kind: Callable = func(): return Campaign.status(w, m)["kind"]
	t.assert_true("a new campaign is not over", not Campaign.status(w, m)["over"])
	w.week = 60
	m["capital"] = -1.0
	t.assert_eq("debt in the season does not end it", "", kind.call())
	w.week = 104
	t.assert_eq("debt at a spring opening does", "ruined", kind.call())
	var letter: Dictionary = {"merchant": "player"}
	w.pending.append(letter)
	t.assert_eq("unless a letter still waits that may mend it", "", kind.call())
	w.pending.clear()
	m["capital"] = 0.0
	t.assert_eq("an empty chest is not a debt", "", kind.call())
	w.week = Campaign.PEACE_WEEK - 1
	t.assert_eq("the last week is still to play", "", kind.call())
	w.week = Campaign.PEACE_WEEK
	t.assert_eq("and then comes the Peace", "peace", kind.call())
	w.pending.append(letter)
	t.assert_eq("once the last letters are answered", "", kind.call())
	w.pending.clear()
	m["capital"] = -1.0
	t.assert_eq("a house in debt at the Peace is wound up", "ruined", kind.call())
	m["house"]["bans"] = 1
	w.week = 30
	t.assert_eq("one ban is a crisis", "", kind.call())
	m["house"]["bans"] = Campaign.BANS_TO_LOSE
	w.pending.append(letter)
	t.assert_eq("the second is the end, whatever waits", "expelled", kind.call())


func _endings(t) -> void:
	var texts: Dictionary = VM.load_endings()
	var sound: bool = true
	for i in 5:
		sound = sound and texts["peace"][str(i)]["title"] != "" and texts["peace"][str(i)]["text"] != ""
	for kind in ["expelled", "ruined"]:
		sound = sound and texts["loss"][kind]["title"] != "" and texts["loss"][kind]["text"] != ""
	for k in Dilemmas.LEDGERS:
		sound = sound and texts["laurels"][k]["won"] != "" and texts["laurels"][k]["lost"] != ""
	for office in House.OFFICES:
		sound = sound and texts["office"].has(office)
	t.assert_true("every ending, laurel and office has its text", sound)

	var w = _world()
	var m: Dictionary = w.merchants[0]
	_great(w)
	var e: Dictionary = Campaign.ending(w, m)
	t.assert_true("a great house holds all four", e["tier"] == 4 and e["kind"] == "peace" and e["deeds"].is_empty())
	t.assert_true("and carries the seal", VM.ending_text(w, m).contains("The seal at Stralsund") and VM.ending_text(w, m).contains("Ratsherr of Lübeck"))
	m["house"]["office"] = "kaufmann"
	t.assert_eq("three without a seat", 3, Campaign.ending(w, m)["tier"])
	m["house"]["relations"] = {}
	t.assert_eq("two without friends", 2, Campaign.ending(w, m)["tier"])
	House.move_loyalty(m, "all", -100.0)
	t.assert_eq("one without loyalty", 1, Campaign.ending(w, m)["tier"])
	m["capital"] = 0.0
	t.assert_true("and none without coin", Campaign.ending(w, m)["tier"] == 0 and VM.ending_text(w, m).contains("The house endured"))
	m["house"]["exempt"]["scania"] = {"until": 5, "p": 0.3}
	m["house"]["flags"]["hull_1368"] = 400
	m["house"]["flags"]["sealed"] = 500
	t.assert_eq("the great letters are remembered", ["ran_embargo", "hull_1368", "sealed"], Campaign.ending(w, m)["deeds"])
	t.assert_true("in words", Campaign.ending(w, m)["deeds"].all(func(d): return VM.ending_text(w, m).contains(texts["deeds"][d])))
	_great(w)
	m["house"]["bans"] = Campaign.BANS_TO_LOSE
	e = Campaign.ending(w, m)
	t.assert_true("a house put out holds no laurel, however rich", e["tier"] == 0 and e["laurels"].values().all(func(x): return not x))
	t.assert_true("and its end says so", VM.ending_text(w, m).contains("Put out for good") and not VM.ending_text(w, m).contains("Few houses"))
	t.assert_true("nor any word of the office it lost", not VM.ending_text(w, m).contains("Ratsherr"))
	t.assert_true("and the weeks have nothing left to run", VM.sail_label(w, m) == "How it ended")

	# What the screen says of the goal before the end.
	var w2 = _world()
	var p: Dictionary = w2.merchants[0]
	var opening: String = VM.opening_text(w2, p)
	t.assert_true("the opening states the goal and the two losses", opening.contains("1370") and opening.contains("a second time") and opening.contains("in debt"))
	t.assert_true("the house panel shows the laurels", VM.house_text(w2, p).contains("The laurels, as things stand"))
	t.assert_true("and so does the year's account", VM.reckoning_text(w2, VM.year_reckoning(w2, p, 0, w2.week, 0.0)).contains("The laurels, as things stand"))
	t.assert_true("no warning before a first ban", not VM.ledgers_line(w2, p).contains("second ban"))
	p["house"]["bans"] = 1
	t.assert_true("after it, the screen says what a second means", VM.ledgers_line(w2, p).contains("A second ban ends the house")
		and VM.house_text(w2, p).contains("Yours has been out once"))
