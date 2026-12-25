extends RefCounted

# The scripted history (chronicle.gd): its timeline over a seed's random events, the letters it
# brings, cogs on levy, a war cut short, and the acts on the screen.

const World = preload("res://scripts/sim/world.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Rivals = preload("res://scripts/sim/rivals.gd")
const Chronicle = preload("res://scripts/sim/chronicle.gd")
const Campaign = preload("res://scripts/sim/campaign.gd")
const Events = preload("res://scripts/sim/events.gd")
const Main = preload("res://scripts/ui/main.gd")
const VM = preload("res://scripts/ui/view_model.gd")

const FIRST_YEAR: Array = ["captain_cargo", "sendeve", "grain_plea", "pirate_toll", "crew_ransom", "nephew"]


# A Lübeck house and one other, with no letters and no random events, to try single rules on.
func _world(cogs: int = 3) -> Object:
	var w = World.new()
	w.setup(1, false)
	var m: Dictionary = w.add_merchant("player", "player", "lubeck", cogs, 5000.0)
	w.add_merchant("r1", "greedy", "danzig", 2, 2000.0)
	House.setup(w, m)
	return w


func _chronicle_letters(w) -> Array:
	var kinds: Array = Chronicle.narrative_kinds(w)
	return Dilemmas.load_deck().filter(func(s): return kinds.has(s["trigger"].get("kind", "")))


func run(t) -> Dictionary:
	t.begin("chronicle")
	_timeline(t)
	_cut_short(t)
	_levies(t)
	_letters(t)
	_casting(t)
	_validator(t)
	_whole_campaign(t)
	_acts(t)
	return t.end()


func _timeline(t) -> void:
	# A world with no merchants has the events and nothing else.
	var plain = World.new()
	plain.setup(4, true)
	var told = World.new()
	told.setup(4, true)
	Chronicle.begin(told)
	t.assert_true("only a campaign has a chronicle", not plain.campaign and told.campaign and Chronicle.act_index(plain) == -1)
	plain.run(Campaign.PEACE_WEEK)
	told.run(Campaign.PEACE_WEEK)
	var rows: Array = told.chronicle["timeline"]
	var due: Array = rows.map(func(r): return "%d|%s|%s|%d" % [Chronicle.start_week(told, r), r["kind"], r["city"],
		Chronicle.start_week(told, r) + int(r["weeks"])])
	var random: Array = []
	var scripted: Array = []
	for e in told.events.history:
		var key: String = "%d|%s|%s|%d" % [e["week"], e["kind"], e["city"], e["until"]]
		if due.has(key) and not scripted.has(key):
			scripted.append(key)
		else:
			random.append(str(e))
	t.assert_eq("every row starts in its week and runs its time", due, scripted)
	t.assert_true("the seed's random events are the same with the chronicle and without",
		random.size() > 5 and random == plain.events.history.map(func(e): return str(e)))
	var kinds: Array = Events.SPECS.map(func(s): return s["kind"]) + Chronicle.narrative_kinds(told)
	t.assert_true("every row is a kind the game knows, at a port of the map",
		rows.all(func(r): return kinds.has(r["kind"]) and told.city_ids.has(r["city"])))

	var w = World.new()
	w.setup(1, false)
	Chronicle.begin(w)
	w.run(52 + 25)
	t.assert_true("the war shuts Visby and Scania", w.closed["visby"] and w.closed["scania"] and not w.closed["bergen"])
	w.run(66)
	t.assert_true("and the truce opens them", not w.closed["visby"] and not w.closed["scania"])
	w.run(6 * 52 + 15 - w.week)
	t.assert_close("the seizures make the Sound as unsafe as pirates would", 0.2, w.pirate_risk["scania"])


# A war cut short before it begins, and one already running.
func _cut_short(t) -> void:
	var w = World.new()
	w.setup(1, false)
	Chronicle.begin(w)
	w.run(7 * 52 + 40)
	Chronicle.bring_forward(w, "war_closure", "scania", 14)
	t.assert_true("nothing running is touched by it", not w.closed["scania"] and w.closed["novgorod"])
	w.run(9 * 52 + 22 - w.week)
	t.assert_true("to the week, Scania is shut", w.closed["scania"])
	w.run(1)
	t.assert_true("and opens as the castles fall, fourteen weeks early", not w.closed["scania"])

	var v = World.new()
	v.setup(1, false)
	Chronicle.begin(v)
	v.run(9 * 52)
	var before: int = v.events.history.filter(func(e): return e["kind"] == "war_closure" and e["city"] == "bergen")[0]["until"]
	Chronicle.bring_forward(v, "war_closure", "bergen", 10)
	var now: Dictionary = v.events.history.filter(func(e): return e["kind"] == "war_closure" and e["city"] == "bergen")[0]
	t.assert_eq("a running war ends sooner, and the house's news says so", before - 10, int(now["until"]))
	v.run(before - 10 - v.week)
	t.assert_true("it lasts until then", v.closed["bergen"])
	v.run(1)
	t.assert_true("and no longer", not v.closed["bergen"])


func _levies(t) -> void:
	var w = _world(3)
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	var goods: float = w.conservation_residual()
	m["ships"][0]["dest"] = "danzig"   # at sea, so it cannot be the one that goes
	m["ships"][0]["eta"] = 3
	m["ships"][1]["order"] = {"good": "", "dest": "danzig", "qty": 0.0}
	House.apply(w, m, [["levy", 10, 0.0]], {"scale": 5000.0}, "l")
	for s in m["ships"]:
		if s["dest"] == "":
			House.claim_levy(w, m, s)
	var ship: Dictionary = m["ships"][1]
	t.assert_true("the first cog lying in port goes, and its orders lapse", House.on_levy(ship) and not House.on_levy(m["ships"][0])
		and not House.on_levy(m["ships"][2]) and not ship.has("order") and h["levies"].is_empty())
	t.assert_true("it takes no orders", not Merchant.order_check(w, m, ship, "", "danzig", 0.0)["ok"])
	t.assert_true("it cannot be sold", not House.cogs_for_sale(m).has("1") and House.cogs_for_sale(m).has("2"))
	m["ships"][2]["loc"] = "bergen"
	ship["loc"] = "danzig"
	t.assert_true("and it brings no news of the port it left", Merchant.news_written(w, m, "danzig") < Merchant.news_written(w, m, "bergen"))
	t.assert_true("on screen it is away", VM.ship_rows(w, m)[1]["text"].contains("out of the trade") and not VM.ship_rows(w, m)[1]["docked"])
	t.assert_true("and asks for no orders", not VM.stop_reasons(w, m, []).any(func(line): return line.begins_with("Cog 2 lies")))
	ship["auto"] = true
	w.week = 9
	House.weekly(w, m)
	Merchant.act(w, m, ship)
	t.assert_true("its captain does not trade", ship["dest"] == "" and House.on_levy(ship))
	w.week = 10
	House.weekly(w, m)
	t.assert_true("when its time is out it lies at home", not House.on_levy(ship) and ship["loc"] == "lubeck" and m["ships"].size() == 3)

	# A cog lost with the fleet: its captain goes, the others move up, and the last one always comes home.
	var l = _world(3)
	var lm: Dictionary = l.merchants[0]
	var third: String = House.person_at(lm, "captain", 2)["name"]
	House.apply(l, lm, [["levy", 4, 1.0]], {"scale": 5000.0}, "l")
	House.claim_levy(l, lm, lm["ships"][0])
	l.week = 4
	House.weekly(l, lm)
	t.assert_true("a cog can be lost, and its master with it", lm["ships"].size() == 2
		and lm["house"]["people"].size() == 2 and House.person_at(lm, "captain", 1)["name"] == third)
	t.assert_true("which the house is told", lm["house"]["log"].back()["tell"])
	var o = _world(1)
	var om: Dictionary = o.merchants[0]
	House.apply(o, om, [["levy", 4, 1.0]], {"scale": 5000.0}, "l")
	House.claim_levy(o, om, om["ships"][0])
	o.week = 4
	House.weekly(o, om)
	t.assert_true("but never the last", om["ships"].size() == 1 and not House.on_levy(om["ships"][0]))
	t.assert_close("no goods are made or lost by it", goods, w.conservation_residual())

	# A master who means to leave waits until his cog is back.
	var d = _world(3)
	var dm: Dictionary = d.merchants[0]
	House.apply(d, dm, [["levy", 4, 0.0]], {"scale": 5000.0}, "l")
	House.claim_levy(d, dm, dm["ships"][0])
	dm["house"]["deserting"].append(int(House.person_at(dm, "captain", 0)["id"]))
	d.week = 2
	House.weekly(d, dm)
	t.assert_eq("a cog on levy changes hands for no one", 3, dm["ships"].size())
	d.week = 4
	House.weekly(d, dm)
	t.assert_eq("until it is back", 2, dm["ships"].size())

	# In a running world, where captains land and sail again in one week, the cog goes in the season it is asked for.
	var r = Main.new_world(1)
	var rm: Dictionary = r.merchants[0]
	r.run(10)
	House.apply(r, rm, [["levy", 10, 0.0]], {"scale": 2000.0}, "l")
	var asked: int = r.week
	while not rm["ships"].any(func(s): return House.on_levy(s)) and r.week < asked + 52:
		r.tick()
	t.assert_true("a trading cog is taken within weeks, not at the lay-up", r.week - asked <= 6, "after %d" % (r.week - asked))
	var away: int = 0
	while rm["ships"].any(func(s): return House.on_levy(s)):
		r.tick()
		away += 1
	t.assert_true("and loses its ten weeks of trade", away == 10 and not r.is_winter(), "%d" % away)

	# One of two cogs promised: the other is the last, and not for sale.
	var two = _world(2)
	House.apply(two, two.merchants[0], [["levy", 4, 0.0]], {"scale": 5000.0}, "l")
	t.assert_true("with one of two cogs promised, neither is for sale", House.cogs_for_sale(two.merchants[0]).is_empty())

	# Which options a levy locks.
	var few = _world(1)
	t.assert_true("a house with one cog cannot risk it", Dilemmas._beyond_means(few, few.merchants[0], [["levy", 4, 0.1]], {}) != "")
	t.assert_eq("but may wait for one that will come back", "", Dilemmas._beyond_means(few, few.merchants[0], [["levy", 4, 0.0]], {}))

	# Two closures of one port can overlap.
	var x = _world(2)
	var xm: Dictionary = x.merchants[0]
	House.apply(x, xm, [["exempt", 0.3]], {"scale": 1.0, "city": "scania", "until": 80}, "x")
	House.apply(x, xm, [["exempt", 0.3]], {"scale": 1.0, "city": "scania", "until": 20}, "x")
	x.week = 60
	t.assert_true("leave to land lasts as long as the longer of two closures", House.exempt(x, xm, "scania"))

	# A house caught running an embargo pays once, and its leave is over.
	var c = _world(2)
	var cm: Dictionary = c.merchants[0]
	c.closed["scania"] = true
	House.apply(c, cm, [["exempt", 1.0]], {"scale": 1.0, "city": "scania", "until": 80}, "x")
	t.assert_true("a runner may land", not c.closed_to(cm, "scania"))
	House.on_run_landing(c, cm, "scania", 0, 100.0)
	var name_left: float = cm["house"]["standing"]
	t.assert_close("until it is seen", House.START_STANDING + House.DENOUNCED_STANDING, name_left)
	t.assert_true("then the port is shut to it, though a cog inside may leave", c.closed_to(cm, "scania") and not c.closed_to(cm, "scania", true))
	House.on_run_landing(c, cm, "scania", 1, 100.0)
	t.assert_close("and it is not denounced twice", name_left, cm["house"]["standing"])
	House.apply(c, cm, [["exempt", 0.0]], {"scale": 1.0, "city": "scania", "until": 30}, "x")
	t.assert_true("leave in another war is for that war only", not c.closed_to(cm, "scania") and int(cm["house"]["exempt"]["scania"]["until"]) == 30)


func _letters(t) -> void:
	var w = World.new()
	w.setup(1, false)
	Chronicle.begin(w)
	var letters: Array = _chronicle_letters(w)
	t.assert_eq("the chronicle's shelf", 13, letters.size())
	t.assert_true("each is written once", letters.all(func(s): return s.get("once", false)))
	var heard: Array = letters.map(func(s): return s["trigger"]["kind"])
	t.assert_true("every narrative event brings one", Chronicle.narrative_kinds(w).all(func(k): return heard.has(k)))
	# No option of a chronicle letter that any house can take is worse than another on every ledger.
	var worse: Array = []
	for s in letters:
		for a in s["options"]:
			for b in s["options"]:
				if a != b and not b.has("needs") and Dilemmas.LEDGERS.all(func(k): return int(b["stakes"].get(k, 0)) >= int(a["stakes"].get(k, 0))):
					worse.append("%s: %s" % [s["id"], a["label"]])
	t.assert_true("no option is worse than another on every ledger", worse.is_empty(), str(worse))
	var early: Array = []
	for s in Dilemmas.load_deck():
		var from: int = int(s.get("when", {}).get("min_year", s["trigger"].get("from_year", 0)))
		if not letters.has(s) and s["trigger"]["on"] != "state" and from == 0:
			early.append(s["id"])
	early.sort()
	var asked: Array = FIRST_YEAR.filter(func(id): return id != "sendeve")   # priced by a past year, so from 1361
	asked.sort()
	t.assert_eq("the first year draws on a few letters only", asked, early)
	var lend: Dictionary = letters.filter(func(s): return s["id"] == "fleet_1368")[0]
	var shown: Array = VM.letter_options({"options": lend["options"].map(func(o): return o.merged({"locked": ""}))})
	t.assert_true("a cog that may not come home is marked a gamble, and silver is not", shown[0]["gamble"] and not shown[2]["gamble"])


# Letters that must not be written to a house they would be untrue of.
func _casting(t) -> void:
	var spec: Dictionary = Dilemmas.load_deck().filter(func(s): return s["id"] == "bruges_reopens")[0]
	var homes: Array = []
	for s in range(1, 31):
		var w = World.new()
		w.setup(s, false)
		var m: Dictionary = w.add_merchant("player", "player", "lubeck", 2, 2000.0)
		Rivals.add_cast(w, 2, 2000.0)
		House.setup(w, m)
		homes.append(w.merchant_by_id(Dilemmas._cast(w, m, spec, {"city": "bruges"})["rival"])["home"])
	t.assert_true("no house is said to send a man to its own town", not homes.has("bruges") and homes.has("danzig"))
	var e = _world(2)
	var em: Dictionary = e.merchants[0]
	e.run(60)
	e.events.start(e, {"kind": "war_closure", "weeks": 20}, "scania")
	e.run(8)
	t.assert_true("a closure is a matter for a letter", not Dilemmas._unseen_event(e, em, "war_closure", "embargo").is_empty())
	em["house"]["exempt"]["scania"] = {"until": 200, "p": 0.1}
	t.assert_true("but not to a house with leave to land until it ends", Dilemmas._unseen_event(e, em, "war_closure", "embargo").is_empty())


func _validator(t) -> void:
	var plain: Dictionary = {"label": "A", "result": "a", "stakes": {"coin": 1, "house": -1}, "effects": [["standing", 1]]}
	var spec: Dictionary = {"id": "x", "source": "house", "trigger": {"on": "state"}, "once": true, "title": "x", "text": "x",
		"options": [plain, plain.duplicate(true)], "when": {"flag": "sworn"}}
	t.assert_eq("the validator rejects a flag nobody raises", 1, Dilemmas.validate([spec]).size())
	var raises: Dictionary = spec.duplicate(true)
	raises["id"] = "y"
	raises.erase("when")
	raises["options"][0]["effects"] = [["chance", {"p": 0.5}, [["flag", "sworn"]], [], "w", "l"]]
	t.assert_eq("and takes one raised by another letter, even by chance", [], Dilemmas.validate([spec, raises]))
	var mover: Dictionary = raises.duplicate(true)
	mover["options"][1]["effects"] = [["end_event", "war_closure", "scania", 4]]
	t.assert_eq("only a Bürgermeister may end a war", 1, Dilemmas.validate([mover]).size())
	mover["options"][1]["needs"] = {"office": ["burgermeister"]}
	t.assert_eq("and he may", [], Dilemmas.validate([mover]))


# The game's own world, played by rule to the Peace.
func _whole_campaign(t) -> void:
	var w = Main.new_world(2)
	var m: Dictionary = w.merchants[0]
	var sound: bool = true
	while not Campaign.status(w, m)["over"]:
		w.tick()
		Dilemmas.answer_all(w, m, "balanced")
		Dilemmas.council(w, m, "balanced")
		if w.week >= 8 * 52:   # the war years take most of the map's fish
			for c in w.city_ids:
				for g in w.markets[c]:
					var stock: float = w.markets[c][g]["stock"]
					sound = sound and is_finite(stock) and stock >= 0.0
	t.assert_eq("the campaign comes to the Peace", "peace", Campaign.status(w, m)["kind"])
	t.assert_true("stocks stay finite through the war", sound)
	t.assert_close("goods are conserved through it", 0.0, w.conservation_residual(), 1e-6)
	var wrong: Array = []
	for s in _chronicle_letters(w):
		var n: int = m["house"]["answers"].filter(func(a): return a["id"] == s["id"]).size()
		var sure: bool = not ["flag", "min_standing", "office"].any(func(k): return s.get("when", {}).has(k))
		if n > 1 or (sure and n != 1):
			wrong.append("%s %d" % [s["id"], n])
	t.assert_true("every chronicle letter that depends on nothing else comes once", wrong.is_empty(), str(wrong))


func _acts(t) -> void:
	var w = Main.new_world(1)
	var m: Dictionary = w.merchants[0]
	t.assert_true("the opening notice holds the first act", VM.act_of(w)["index"] == 0 and VM.opening_text(w, m).contains("The inheritance"))
	w.week = 3 * 52 - 1
	t.assert_eq("the first act lasts through 1362", 0, VM.act_of(w)["index"])
	w.week = 3 * 52
	t.assert_true("the second opens in 1363", VM.act_of(w)["index"] == 1 and VM.act_text(w).contains("The uneasy peace"))
	w.week = 7 * 52
	t.assert_true("and the third in 1367", VM.act_of(w)["index"] == 2 and VM.act_text(w).contains("The Confederation"))
	w.week = 0
	w.run(12)
	var lines: Array = VM.news_lines(w, m, 20).map(func(n): return n["text"])
	var told: Array = lines.filter(func(line): return line.begins_with("The quarrel with Flanders is settled"))
	t.assert_true("the news tells what happened, in its own words", told.size() == 1 and not told[0].contains("began"), str(lines))
