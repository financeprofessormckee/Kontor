extends RefCounted

const World = preload("res://scripts/sim/world.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")
const Events = preload("res://scripts/sim/events.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Rivals = preload("res://scripts/sim/rivals.gd")

const MIN_PER_SOURCE: int = 8


# A Lübeck house with the house layer and two rivals; no random events unless asked.
func _world(seed_value: int, random_events: bool) -> Object:
	var w = World.new()
	w.setup(seed_value, random_events)
	w.house_layer_enabled = true
	var m: Dictionary = w.add_merchant("player", "greedy", "lubeck", 2, 2000.0)
	w.add_merchant("r1", "greedy", "danzig", 2, 2000.0)
	w.add_merchant("r2", "diversified", "bruges", 2, 2000.0)
	House.setup(w, m)
	return w


func _effects_ok(effects: Array) -> bool:
	for e in effects:
		if not House.OPS.has(e[0]):
			return false
		if e[0] == "chance" and not (_effects_ok(e[2]) and _effects_ok(e[3]) and e.size() == 6):
			return false
	return true


func run(t) -> Dictionary:
	t.begin("house")

	# The deck keeps the design rule: every option trades one ledger against another.
	var deck: Array = Dilemmas.load_deck()
	var per_source: Dictionary = {}
	var rule_ok: bool = true
	var ops_ok: bool = true
	var ids: Dictionary = {}
	for spec in deck:
		per_source[spec["source"]] = int(per_source.get(spec["source"], 0)) + 1
		ids[spec["id"]] = true
		rule_ok = rule_ok and spec["options"].size() >= 2
		for o in spec["options"]:
			var up: bool = false
			var down: bool = false
			for k in o["stakes"]:
				rule_ok = rule_ok and Dilemmas.LEDGERS.has(k)
				up = up or float(o["stakes"][k]) > 0.0
				down = down or float(o["stakes"][k]) < 0.0
			rule_ok = rule_ok and up and down
			ops_ok = ops_ok and _effects_ok(o["effects"])
	t.assert_true("the deck loads at least 45 distinct letters", deck.size() >= 45 and ids.size() == deck.size())
	t.assert_true("every option gains on one ledger and loses on another", rule_ok)
	t.assert_true("every effect is one House.apply knows", ops_ok)
	var sources_ok: bool = per_source.size() == 4
	for s in per_source:
		sources_ok = sources_ok and per_source[s] >= MIN_PER_SOURCE
	t.assert_true("each of the four sources writes several letters", sources_ok)
	var deck_errors: Array = Dilemmas.validate(deck)
	t.assert_true("the deck keeps the schema", deck_errors.is_empty(), str(deck_errors))

	# Keyed rolls: the same key gives the same answer and never moves the event stream.
	var a = _world(5, true)
	var b = _world(5, true)
	var same: bool = true
	for i in 40:
		same = same and a.events.roll(0.5, "k%d" % i) == a.events.roll(0.5, "k%d" % i)
		same = same and a.events.pick(7, "k%d" % i) < 7
	t.assert_true("a keyed roll repeats", same)
	a.house_layer_enabled = false
	b.house_layer_enabled = false
	a.run(80)
	b.run(80)
	t.assert_true("and leaves the seed's events alone", a.events.history.size() > 0 and str(a.events.history) == str(b.events.history))

	# The ledgers.
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	t.assert_eq("a house starts with a captain for each cog", 2, h["people"].size())
	t.assert_close("at ordinary standing the toll is the league's", w.toll, w.toll_for(m, "bruges"))
	t.assert_close("a rival pays the same", w.toll, w.toll_for(w.merchants[1], "bruges"))
	House.move_standing(m, 50.0)
	t.assert_close("the best name halves it", 0.5 * w.toll, w.toll_for(m, "bruges"))
	House.move_standing(m, -200.0)
	t.assert_close("standing stops at nothing", 0.0, h["standing"])
	t.assert_close("and the worst name pays half as much again", 1.5 * w.toll, w.toll_for(m, "bruges"))
	h["standing"] = 50.0
	Merchant.hire_factor(m, "bruges")
	House.sync_people(w, m)
	t.assert_true("a hired factor is a person of the house", not House.person_at(m, "factor", "bruges").is_empty())
	t.assert_close("on one ordinary wage", 1.0, House.wage_units(m))
	House.move_loyalty(m, "all", -40.0)
	t.assert_close("a disloyal factor skims", House.FACTOR_SKIM, House.factor_skim(m, "bruges"))
	t.assert_close("and a disloyal captain takes his cut", House.CAPTAIN_SKIM, House.captain_cut(m, 0))
	House.move_loyalty(m, "all", 70.0)
	t.assert_close("loyal men do not", 0.0, House.factor_skim(m, "bruges") + House.captain_cut(m, 0))
	w.pirate_risk["visby"] = 0.2
	t.assert_close("a devoted captain halves the pirates' chance", 0.1, House.voyage_risk(w, m, 0, "lubeck", "visby"))
	h["safe"]["visby"] = 30
	t.assert_close("and a paid-off pirate takes nothing", 0.0, House.voyage_risk(w, m, 0, "lubeck", "visby"))
	t.assert_true("no house is a friend at first", House.friend_posts(w, m).is_empty())
	House.move_relation(w, m, "r2", 45.0)
	t.assert_eq("a friendly house shares its letters", ["bruges"], House.friend_posts(w, m))
	Merchant.dismiss_factor(m, "bruges")
	House.sync_people(w, m)
	t.assert_eq("so its home port is as near as a factor's", 0, Merchant.news_lag(w, m, "bruges"))

	# Effects.
	var before: float = m["capital"]
	var told: Array = House.apply(w, m, [["coin", -0.1], ["standing", 5], ["relation", "all", -10], ["loyalty", "all", -5]],
		{"scale": 2000.0}, "t")
	t.assert_close("a letter's coin is a share of the house", before - 200.0, m["capital"])
	t.assert_close("and is entered as a dealing", -200.0, h["dealings"])
	t.assert_true("plain effects say nothing", told.is_empty() and is_equal_approx(h["standing"], 55.0)
		and is_equal_approx(House.relation(m, "r1"), -10.0) and is_equal_approx(House.relation(m, "r2"), 35.0))
	var chance: Array = [["chance", {"p": 0.5}, [["standing", 1]], [["standing", -1]], "won", "lost"]]
	var first: Array = House.apply(w, m, chance, {"scale": 2000.0}, "same key")
	var s1: float = h["standing"]
	h["standing"] = 55.0
	var second: Array = House.apply(w, m, chance, {"scale": 2000.0}, "same key")
	t.assert_true("a chance tells how it fell, the same way for the same key", first == second and first.size() == 1
		and is_equal_approx(s1, h["standing"]) and not is_equal_approx(s1, 55.0))

	# Loans and shares move coin between houses and make none.
	var r1: Dictionary = w.merchants[1]
	var both: float = float(m["capital"]) + float(r1["capital"])
	House.lend(w, m, "r1", 300.0, 4, 0.1, 0.0)
	t.assert_close("a loan leaves one house for the other", both, float(m["capital"]) + float(r1["capital"]))
	t.assert_eq("and is owed", 1, h["loans"].size())
	w._pay_share(r1, m, 50.0)
	t.assert_close("a share of a voyage passes to the partner", both, float(m["capital"]) + float(r1["capital"]))

	# Closures: the embargo, the runner and Verhansung.
	var e = _world(1, false)
	var em: Dictionary = e.merchants[0]
	var er: Dictionary = e.merchants[1]
	e.run(World.WEEKS_PER_YEAR)   # the letter is not written in the first year
	e.events.start(e, Events.SPECS[4], "scania")
	var weeks: int = 0
	var letters: Array = []
	while letters.is_empty() and weeks < 12:
		e.tick()
		weeks += 1
		letters = Dilemmas.waiting(e, em).filter(func(l): return l["id"] == "embargo")
	t.assert_true("a war the house hears of brings the embargo letter", letters.size() == 1)
	t.assert_true("but only once it has heard", weeks >= 2)
	t.assert_true("the letter names the port", letters[0]["title"].contains("Scania") and not letters[0]["text"].contains("{"))
	t.assert_eq("a house that answers by coin runs it", 1, Dilemmas.choose(e, em, letters[0], "coin"))
	t.assert_eq("one that answers by standing keeps it", 0, Dilemmas.choose(e, em, letters[0], "standing"))
	t.assert_true("before the answer the port is shut to all", e.closed_to(em, "scania") and e.closed_to(er, "scania"))
	var said: Array = Dilemmas.answer(e, letters[0], 1)
	t.assert_true("the answer is told and the letter is gone", said.size() == 1 and not e.pending.has(letters[0]))
	t.assert_true("the runner's cogs may land; the others' may not", not e.closed_to(em, "scania") and e.closed_to(er, "scania"))
	e.run(30)
	t.assert_true("the embargo is not asked twice", Dilemmas.waiting(e, em).filter(func(l): return l["id"] == "embargo").is_empty())
	em["house"]["standing"] = 5.0
	e.tick()
	t.assert_true("a house without a name is put out of the Hanse", e.closed_to(em, "bruges") and e.closed_to(em, "bergen"))
	t.assert_true("its cogs may still leave", not e.closed_to(em, "bruges", true))
	t.assert_true("the others trade on", not e.closed_to(er, "bruges"))
	em["house"]["standing"] = 5.0
	e.run(House.VERHANSUNG_WEEKS + 1)
	t.assert_true("after a year it is let back in, on probation", not e.closed_to(em, "bruges")
		and float(em["house"]["standing"]) >= House.STANDING_AFTER_BAN - 1e-6)

	# The lay-up: the council opens, and the worst served man leaves for a rival.
	var y = _world(2, false)
	var ym: Dictionary = y.merchants[0]
	Merchant.hire_factor(ym, "bruges")
	Merchant.hire_factor(ym, "bergen")
	House.sync_people(y, ym)
	House.person_at(ym, "factor", "bergen")["loyalty"] = 5.0
	t.assert_true("no council in the sailing season", not House.council_options(y, ym)[0]["can"])
	y.run(World.WINTER_START_WEEK + 1)
	t.assert_true("the deserter is gone", not ym["factors"].has("bergen") and House.person_at(ym, "factor", "bergen").is_empty())
	t.assert_true("to a rival, who now keeps the post", y.merchants[1]["factors"].has("bergen") or y.merchants[2]["factors"].has("bergen"))
	t.assert_true("the house gained and shared nothing: its people cool", float(ym["capital"]) > 2000.0
		and House.mean_loyalty(ym) < House.START_LOYALTY)
	t.assert_eq("the winter council has its actions", House.COUNCIL_ACTIONS, ym["house"]["council_left"])
	var loyal: float = House.mean_loyalty(ym)
	var cash: float = ym["capital"]
	t.assert_true("a feast can be held", House.council_do(y, ym, "feast"))
	t.assert_true("it costs coin and warms the household", float(ym["capital"]) < cash and House.mean_loyalty(ym) > loyal)
	t.assert_true("a cog can be commissioned", House.council_do(y, ym, "cog") and ym["ships"].size() == 3
		and not House.person_at(ym, "captain", 2).is_empty())
	t.assert_true("and then the council is over", not House.council_do(y, ym, "lobby"))
	# A master who is served worst of all takes his cog with him, and the others move up.
	var third: String = House.person_at(ym, "captain", 2)["name"]
	House.person_at(ym, "captain", 1)["loyalty"] = 5.0
	y.run(World.WEEKS_PER_YEAR + 6)
	t.assert_true("a deserting master sails off with his cog", ym["ships"].size() == 2
		and ym["house"]["people"].filter(func(p): return p["role"] == "captain").size() == 2)
	t.assert_eq("and the master of the third cog now commands the second", third, House.person_at(ym, "captain", 1)["name"])
	t.assert_close("goods are conserved when a cog is lost", 0.0, y.conservation_residual(), 1e-6)
	House.person_at(ym, "captain", 0)["loyalty"] = 5.0
	House.person_at(ym, "captain", 1)["loyalty"] = 5.0
	y.run(World.WEEKS_PER_YEAR)
	t.assert_eq("the last cog stays with the house", 1, ym["ships"].size())

	# Whole years under each rule of answering: deterministic, and goods are conserved.
	var sigs: Array = []
	var letters_seen: int = 0
	for policy in ["coin", "balanced", "balanced"]:
		var p = _world(3, true)
		var pm: Dictionary = p.merchants[0]
		for i in 160:
			p.tick()
			Dilemmas.answer_all(p, pm, policy)
		sigs.append(p.state_signature())
		letters_seen = pm["house"]["answers"].size()
		t.assert_close("goods are conserved under letters (%s)" % policy, 0.0, p.conservation_residual(), 1e-6)
	t.assert_true("letters come in three years", letters_seen >= 6)
	t.assert_true("the same rule gives the same world", sigs[1] == sigs[2])
	t.assert_true("and another rule another", sigs[0] != sigs[1])
	_engine_v2(t)
	_phase2(t)
	_council_rules(t)
	_bargains(t)
	_living_rivals(t)
	_offices(t)
	_elections(t)
	_council_targets(t)
	_one_cog_a_year(t)
	_phase_seven(t)
	return t.end()


func _phase_seven(t) -> void:
	var specs: Dictionary = {}
	for spec in Dilemmas.load_deck():
		specs[spec["id"]] = spec

	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	w.deck = [specs["office_burden"]]
	h["office"] = "ratsherr"
	var office_week: int = int(w.deck[0]["trigger"]["week"])
	w.week = 2 * World.WEEKS_PER_YEAR + office_week
	Dilemmas.update(w)
	var letter: Dictionary = Dilemmas.waiting(w, m)[0]
	var loyalty: float = House.mean_loyalty(m)
	Dilemmas.answer(w, letter, 1)
	t.assert_true("attending the Rat keeps the chair and costs household loyalty",
		h["office"] == "ratsherr" and House.mean_loyalty(m) < loyalty)
	w.week += World.WEEKS_PER_YEAR
	Dilemmas.update(w)
	Dilemmas.answer(w, Dilemmas.waiting(w, m)[0], 0)
	t.assert_eq("the Rat asks again the next year and an excuse costs the chair", "kaufmann", h["office"])

	w.deck = [specs["nephew_grown"]]
	w.week = 60
	Dilemmas._write(w, m, specs["nephew"], {"city": "bergen", "rival": "r1"})
	Dilemmas.answer(w, Dilemmas.waiting(w, m)[0], 0)
	var nephew: Dictionary = House.person_at(m, "factor", "bergen")
	w.week += 103
	Dilemmas.update(w)
	t.assert_true("the nephew's reply cannot arrive before 104 weeks", Dilemmas.waiting(w, m).is_empty())
	w.week += 1
	Dilemmas.update(w)
	letter = Dilemmas.waiting(w, m)[0]
	t.assert_true("the reply names the original man, post and rival",
		letter["ctx"]["person"] == nephew["id"] and letter["ctx"]["city"] == "bergen" and letter["ctx"]["rival"] == "r1")
	Dilemmas.answer(w, letter, 2)
	h["last"].erase("nephew_grown")
	h["seen"].clear()
	House.factor_leaves(m, nephew, {})
	Merchant.hire_factor(m, "bergen")
	House.sync_people(w, m)
	Dilemmas.update(w)
	t.assert_true("a replacement at the same post is not the nephew", Dilemmas.waiting(w, m).is_empty())

	for has_post in [false, true]:
		var visby = _world(1, false)
		var house: Dictionary = visby.merchants[0]
		visby.deck = [specs["visby"]]
		if has_post:
			Merchant.hire_factor(house, "visby")
			House.sync_people(visby, house)
		visby.week = 4
		visby.recorded_week = 4
		visby.events.history.append({"kind": "visby_sacked", "city": "visby", "week": 0, "until": 40})
		Dilemmas.update(visby)
		letter = Dilemmas.waiting(visby, house)[0]
		var captain: Dictionary = House.person_at(house, "captain", 0)
		Dilemmas.answer(visby, letter, 1 if has_post else 0)
		var factor: Dictionary = House.person_at(house, "factor", "visby")
		t.assert_true("Visby recruits at an empty post or rewards its incumbent",
			not factor.is_empty() and float(factor["loyalty"]) == (76.0 if has_post else 45.0)
			and house["house"]["intel"].has("visby") != has_post and captain["loyalty"] == House.START_LOYALTY)

	var seller: Dictionary = w.merchants[1]
	House.setup(w, seller)
	var third: Dictionary = w.merchants[2]
	House.setup(w, third)
	Merchant.hire_factor(m, "visby")
	House.sync_people(w, m)
	var factor: Dictionary = House.person_at(m, "factor", "visby")
	Dilemmas._write(w, m, specs["factor_closed"], {"city": "visby", "rival": "r1", "person": factor["id"]})
	Dilemmas.answer(w, Dilemmas.waiting(w, m)[0], 2)
	t.assert_true("the loan sends the named factor into the rival's service",
		House.person_at(m, "factor", "visby").is_empty()
		and House.person_at(seller, "factor", "visby").get("name") == factor["name"])
	t.assert_true("the lender cannot fill the post while the factor is on loan",
		not House.open_posts(w, m).has("visby")
		and Dilemmas._beyond_means(w, m, [["post", false]], {"city": "visby"}) != "")
	Merchant.hire_factor(third, "visby")
	House.sync_people(w, third)
	var other_factor: Dictionary = House.person_at(third, "factor", "visby")
	t.assert_true("a competing loan has no place at the reserved post",
		Dilemmas._beyond_means(w, third, [["factor_leaves", "on_loan"]],
			{"city": "visby", "rival": m["id"], "person": other_factor["id"]}) != "")
	House.factor_leaves(third, other_factor, m)
	t.assert_true("a departing rival's factor cannot occupy the reserved post", not m["factors"].has("visby"))
	w.week += World.WEEKS_PER_YEAR
	House.weekly(w, m)
	t.assert_true("after a year the loaned factor and his post return to the lender",
		House.person_at(m, "factor", "visby").get("id") == factor["id"]
		and House.person_at(seller, "factor", "visby").is_empty())

	var captain: Dictionary = House.person_at(m, "captain", 0)
	h["selling"].append(captain["id"])
	t.assert_true("a master whose cog is sold cannot be dismissed or reassigned",
		Dilemmas._beyond_means(w, m, [["factor_leaves", false]], {"person": captain["id"]}) != ""
		and Dilemmas._beyond_means(w, m, [["post", false, "reassign_captain"]],
			{"city": "reval", "person": captain["id"]}) != "")
	h["selling"].clear()
	Dilemmas._write(w, m, specs["old_master"], {"city": "reval", "person": captain["id"]})
	Dilemmas.answer(w, Dilemmas.waiting(w, m)[0], 2)
	t.assert_true("the retired master keeps his identity when he takes a factor post",
		House.person_at(m, "factor", "reval").get("id") == captain["id"]
		and House.person_at(m, "captain", 0).get("id") != captain["id"])

	w.shares = [{"owner": "r2", "target": "r1", "share": 0.25, "until": w.week + 1}]
	var ctx: Dictionary = {"rival": "r1", "price": 150.0, "own_price": 150.0, "until": w.week + 10}
	Dilemmas._write(w, m, specs["sendeve"], ctx.duplicate())
	Dilemmas._write(w, third, specs["sendeve"], ctx.duplicate())
	Dilemmas.answer(w, Dilemmas.waiting(w, m)[0], 0)
	t.assert_eq("two quarter shares may reach exactly half the seller's voyages", 2, w.shares.size())
	letter = Dilemmas.waiting(w, third)[0]
	var silver: float = third["capital"]
	t.assert_true("a competing offer is locked again before taking silver",
		Dilemmas.answer(w, letter, 0).is_empty() and letter["options"][0]["locked"] != ""
		and third["capital"] == silver and w.shares.size() == 2)
	var outgoing: Array = specs["sendeve"]["options"][2]["effects"]
	t.assert_true("a seller cannot offer a share past the same cap",
		Dilemmas._beyond_means(w, seller, outgoing, ctx.merged({"rival": "r2"}, true)) != "")
	w.week += 1
	t.assert_eq("an expired share frees capacity for another", "",
		Dilemmas._beyond_means(w, third, specs["sendeve"]["options"][0]["effects"], ctx))

	var buyer_cash: float = m["capital"]
	var seller_cash: float = seller["capital"]
	Dilemmas._write(w, m, specs["joint_cog"], {"rival": "r1"})
	Dilemmas.answer(w, Dilemmas.waiting(w, m)[0], 0)
	t.assert_true("the joint cog pays its seller and reserves two years of shares",
		w.shares.back()["until"] == w.week + 104 and seller["capital"] == seller_cash + House.COG_PRICE
		and h["keel_laid"])
	seller["ships"].pop_back()
	House.weekly(w, m)
	t.assert_true("a failed joint cog purchase refunds the price and releases its share",
		m["capital"] == buyer_cash and seller["capital"] == seller_cash
		and not h["keel_laid"] and w.shares.size() == 2)


func _option(label: String, stakes: Dictionary, needs: Dictionary = {}) -> Dictionary:
	var o: Dictionary = {"label": label, "result": label, "stakes": stakes, "effects": [["standing", 1]]}
	if not needs.is_empty():
		o["needs"] = needs
	return o


func _letter(id: String, trigger: Dictionary, options: Array, extra: Dictionary = {}) -> Dictionary:
	var spec: Dictionary = {"id": id, "source": "house", "trigger": trigger, "title": id, "text": id, "options": options}
	spec.merge(extra)
	return spec


func _ids(w, m: Dictionary) -> Array:
	return Dilemmas.waiting(w, m).map(func(l): return l["id"])


# Whether an option's effects carry this op (the deck's options carry no nested chance).
func _has_op(effects: Array, op: String) -> bool:
	for e in effects:
		if e[0] == op:
			return true
	return false


# Letter engine v2 (ROADMAP Phase 1): conditions, locked options, the state and answered
# triggers, the new ops, and the deck's schema. Crafted letters only; the deck is untouched.
func _engine_v2(t) -> void:
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	var c: Dictionary = {}

	# Each condition, holding and failing.
	t.assert_true("an empty condition holds", Dilemmas.holds(w, m, c) == "")
	t.assert_true("min_year and max_year", Dilemmas.holds(w, m, {"min_year": 0}) == "" and Dilemmas.holds(w, m, {"min_year": 1}) != ""
		and Dilemmas.holds(w, m, {"max_year": 0}) == "")
	w.week = World.WEEKS_PER_YEAR
	t.assert_true("a year on, they turn", Dilemmas.holds(w, m, {"min_year": 1}) == "" and Dilemmas.holds(w, m, {"max_year": 0}) != "")
	w.week = 0
	t.assert_true("office: a house starts a plain merchant", Dilemmas.holds(w, m, {"office": ["kaufmann"]}) == ""
		and Dilemmas.holds(w, m, {"office": ["ratsherr", "burgermeister"]}) == "needs a seat in the Rat or the Bürgermeister's chain")
	t.assert_true("min_standing and max_standing", Dilemmas.holds(w, m, {"min_standing": 50}) == ""
		and Dilemmas.holds(w, m, {"min_standing": 60}) != "" and Dilemmas.holds(w, m, {"max_standing": 50}) == ""
		and Dilemmas.holds(w, m, {"max_standing": 40}) != "")
	t.assert_eq("min_friends names what is missing", "needs a friend among the houses", Dilemmas.holds(w, m, {"min_friends": 1}))
	House.move_relation(w, m, "r1", 45.0)
	t.assert_true("a friend opens it", Dilemmas.holds(w, m, {"min_friends": 1}) == "" and Dilemmas.holds(w, m, {"min_friends": 2}) != "")
	t.assert_true("min_cogs", Dilemmas.holds(w, m, {"min_cogs": 2}) == "" and Dilemmas.holds(w, m, {"min_cogs": 3}) == "needs 3 cogs")
	t.assert_true("a flag not yet raised", Dilemmas.holds(w, m, {"flag": "ran"}) != "" and Dilemmas.holds(w, m, {"not_flag": "ran"}) == "")
	House.apply(w, m, [["flag", "ran"]], {"scale": 2000.0}, "f")
	t.assert_true("the op raises it", h["flags"].get("ran", -1) == 0 and Dilemmas.holds(w, m, {"flag": "ran"}) == ""
		and Dilemmas.holds(w, m, {"not_flag": "ran"}) != "")
	t.assert_true("banned", Dilemmas.holds(w, m, {"banned": false}) == "" and Dilemmas.holds(w, m, {"banned": true}) != "")
	h["banned"]["bruges"] = 52
	t.assert_true("and under a ban", Dilemmas.holds(w, m, {"banned": true}) == "" and Dilemmas.holds(w, m, {"banned": false}) != "")
	h["banned"].clear()
	var cash: float = m["capital"]
	t.assert_true("insolvent", Dilemmas.holds(w, m, {"insolvent": false}) == "" and Dilemmas.holds(w, m, {"insolvent": true}) != "")
	m["capital"] = -1.0
	t.assert_true("and in debt", Dilemmas.holds(w, m, {"insolvent": true}) == "")
	m["capital"] = cash
	t.assert_true("winter", Dilemmas.holds(w, m, {"winter": false}) == "" and Dilemmas.holds(w, m, {"winter": true}) == "only in the lay-up")
	w.week = World.WINTER_START_WEEK
	t.assert_true("and in the lay-up", Dilemmas.holds(w, m, {"winter": true}) == "")
	w.week = 0

	# A state letter, once, with a locked option that no rule may take.
	var d = _world(1, false)
	var dm: Dictionary = d.merchants[0]
	var once: Dictionary = _letter("t_once", {"on": "state"}, [_option("Coin", {"coin": 1, "house": -1}),
		_option("Standing", {"standing": 1, "coin": -1}),
		_option("Friend", {"rivals": 3, "coin": -1}, {"min_friends": 1})], {"once": true, "when": {"min_cogs": 2}})
	var blocked: Dictionary = _letter("t_when", {"on": "state"}, [_option("A", {"coin": 1, "house": -1}),
		_option("B", {"house": 1, "coin": -1})], {"once": true, "when": {"min_cogs": 5}})
	var one_open: Dictionary = _letter("t_one", {"on": "state"}, [_option("A", {"coin": 1, "house": -1}),
		_option("B", {"house": 1, "coin": -1}, {"min_friends": 1})], {"once": true})
	d.deck = [blocked, one_open, once]
	Dilemmas.update(d)
	t.assert_eq("a letter whose when fails, or with one open option, is passed over", ["t_once"], _ids(d, dm))
	t.assert_true("and leaves no mark", not dm["house"]["last"].has("t_when") and not dm["house"]["last"].has("t_one"))
	var letter: Dictionary = Dilemmas.waiting(d, dm)[0]
	t.assert_eq("a locked option stays in the letter with its reason", "needs a friend among the houses", letter["options"][2]["locked"])
	t.assert_true("open ones carry no reason", letter["options"][0]["locked"] == "" and letter["options"][1]["locked"] == "")
	var unlocked: Dictionary = letter.duplicate(true)
	unlocked["options"][2]["locked"] = ""
	t.assert_true("a rule never takes a locked option, though it would take it open",
		Dilemmas.choose(d, dm, letter, "rivals") != 2 and Dilemmas.choose(d, dm, unlocked, "rivals") == 2)
	Dilemmas.answer(d, letter, 1)
	d.week = 30
	Dilemmas.update(d)
	t.assert_true("a once letter is not written twice", _ids(d, dm).is_empty())

	# Answered: a chain comes back after its weeks, about the same port, once.
	var a = _world(1, false)
	var am: Dictionary = a.merchants[0]
	var root: Dictionary = _letter("t_root", {"on": "state"}, [_option("A", {"coin": 1, "house": -1}),
		_option("B", {"house": 1, "coin": -1})], {"once": true})
	var wrong: Dictionary = _letter("t_wrong", {"on": "answered", "id": "t_root", "options": [0], "after": 3},
		[_option("A", {"coin": 1, "house": -1}), _option("B", {"house": 1, "coin": -1})])
	var chain: Dictionary = _letter("t_chain", {"on": "answered", "id": "t_root", "options": [1], "after": 3},
		[_option("A", {"coin": 1, "house": -1}), _option("B", {"house": 1, "coin": -1})])
	a.deck = [root, wrong, chain]
	Dilemmas.update(a)
	var first_letter: Dictionary = Dilemmas.waiting(a, am)[0]
	first_letter["ctx"]["city"] = "bergen"
	Dilemmas.answer(a, first_letter, 1)
	a.week = 2
	Dilemmas.update(a)
	t.assert_true("not before its weeks", _ids(a, am).is_empty())
	a.week = 3
	Dilemmas.update(a)
	t.assert_eq("then the chain for the answer given, not the other", ["t_chain"], _ids(a, am))
	t.assert_eq("about the same port", "bergen", Dilemmas.waiting(a, am)[0]["ctx"].get("city", ""))
	Dilemmas.answer(a, Dilemmas.waiting(a, am)[0], 0)
	a.week = 10
	Dilemmas.update(a)
	t.assert_true("and only once", _ids(a, am).is_empty())

	# A letter passed over for its locks is not used up: it comes once the house qualifies.
	var r = _world(1, false)
	var rm: Dictionary = r.merchants[0]
	var start: Dictionary = _letter("t_start", {"on": "state"}, [_option("A", {"coin": 1, "house": -1}),
		_option("B", {"house": 1, "coin": -1})], {"once": true})
	var later: Dictionary = _letter("t_later", {"on": "answered", "id": "t_start", "options": [0, 1], "after": 1},
		[_option("A", {"coin": 1, "house": -1}), _option("B", {"rivals": 1, "coin": -1}, {"min_friends": 1}),
		_option("C", {"rivals": 2, "house": -1}, {"min_friends": 1})])
	r.deck = [start, later]
	Dilemmas.update(r)
	Dilemmas.answer(r, Dilemmas.waiting(r, rm)[0], 0)
	r.week = 2
	Dilemmas.update(r)
	t.assert_true("held back while only one option is open", _ids(r, rm).is_empty())
	House.move_relation(r, rm, "r2", 45.0)
	r.week = 3
	Dilemmas.update(r)
	t.assert_eq("and written once a friend opens the rest", ["t_later"], _ids(r, rm))
	var held: Dictionary = Dilemmas.waiting(r, rm)[0]
	held["options"][1]["locked"] = "needs a friend among the houses"
	t.assert_true("answer refuses a locked option and the letter waits", Dilemmas.answer(r, held, 1).is_empty()
		and Dilemmas.waiting(r, rm).size() == 1)

	# The new ops.
	var o = _world(1, false)
	var om: Dictionary = o.merchants[0]
	var lag: int = Merchant.news_lag(o, om, "novgorod")
	House.apply(o, om, [["intel", 4]], {"city": "novgorod", "scale": 2000.0}, "i")
	t.assert_true("intel makes a port's news live", lag > 0 and Merchant.news_lag(o, om, "novgorod") == 0)
	o.week = 4
	t.assert_eq("for its weeks only", lag, Merchant.news_lag(o, om, "novgorod"))
	o.week = 0
	var before: float = om["capital"]
	House.apply(o, om, [["coin_ctx", -0.5]], {"price": 300.0, "scale": 2000.0}, "p")
	t.assert_close("coin_ctx pays a share of the letter's price", before - 150.0, om["capital"])
	before = om["capital"]
	House.apply(o, om, [["due", -0.1, 3]], {"scale": 2000.0}, "d")
	t.assert_close("a due costs nothing yet", before, om["capital"])
	o.week = 2
	House.weekly(o, om)
	t.assert_close("nor before its week", before, om["capital"])
	o.week = 3
	House.weekly(o, om)
	t.assert_close("then it is paid, as a dealing", before - 200.0, om["capital"])
	o.week = 4
	House.weekly(o, om)
	t.assert_true("once", is_equal_approx(before - 200.0, om["capital"]) and om["house"]["dues"].is_empty())

	# The validator rejects what the engine cannot read.
	var good: Dictionary = _letter("v_ok", {"on": "state"}, [_option("A", {"coin": 1, "house": -1}),
		_option("B", {"house": 1, "coin": -1})], {"once": true})
	t.assert_true("a sound crafted letter passes", Dilemmas.validate([good]).is_empty(), str(Dilemmas.validate([good])))
	var bad_key: Dictionary = good.duplicate(true)
	bad_key["colour"] = "red"
	var bad_cond: Dictionary = good.duplicate(true)
	bad_cond["when"] = {"min_ships": 2}
	var no_once: Dictionary = good.duplicate(true)
	no_once.erase("once")
	var bad_op: Dictionary = good.duplicate(true)
	bad_op["options"][0]["effects"] = [["chance", {"p": 0.5}, [["teleport"]], [], "w", "l"]]
	var bad_need: Dictionary = good.duplicate(true)
	bad_need["options"][1]["needs"] = {"friend": 1}
	var lost: Dictionary = _letter("v_lost", {"on": "answered", "id": "nowhere", "options": [0], "after": 2},
		[_option("A", {"coin": 1, "house": -1}), _option("B", {"house": 1, "coin": -1})])
	var past: Dictionary = _letter("v_past", {"on": "answered", "id": "v_ok", "options": [2], "after": 2},
		[_option("A", {"coin": 1, "house": -1}), _option("B", {"house": 1, "coin": -1})])
	var bad_trigger: Dictionary = _letter("v_trig", {"on": "moon"}, good["options"])
	for pair in [["an unknown key", bad_key], ["an unknown condition", bad_cond], ["a state letter with no once or cooldown", no_once],
			["an unknown op inside a chance", bad_op], ["an unknown need", bad_need], ["an unknown trigger", bad_trigger]]:
		t.assert_eq("the validator rejects " + pair[0], 1, Dilemmas.validate([pair[1]]).size())
	t.assert_eq("an answered letter for a letter that does not exist", 1, Dilemmas.validate([lost]).size())
	t.assert_eq("or for an option it does not have", 1, Dilemmas.validate([good, past]).size())
	var no_label: Dictionary = good.duplicate(true)
	no_label["options"][0].erase("label")
	var no_title: Dictionary = good.duplicate(true)
	no_title.erase("title")
	var bad_ledger: Dictionary = good.duplicate(true)
	bad_ledger["options"][0]["stakes"] = {"gold": 1, "house": -1}
	var lonely: Dictionary = good.duplicate(true)
	lonely["options"] = [good["options"][0]]
	var bad_office: Dictionary = good.duplicate(true)
	bad_office["when"] = {"office": "ratsherr"}
	var no_after: Dictionary = past.duplicate(true)
	no_after["trigger"].erase("after")
	no_after["trigger"]["options"] = [0]
	var blind: Dictionary = good.duplicate(true)
	blind["options"][0]["effects"] = [["intel", 4]]
	var priced: Dictionary = good.duplicate(true)
	priced["options"][0]["effects"] = [["coin_ctx", -0.5]]
	var mispriced: Dictionary = good.duplicate(true)
	mispriced["cast"] = ["rival", "sendeve"]
	mispriced["options"][0]["effects"] = [["coin_ctx", 1.0, "no_such_price"]]
	t.assert_eq("the validator rejects coin_ctx on a price no cast sets", 1, Dilemmas.validate([mispriced]).size())
	for pair in [["an option with no label", no_label], ["a letter with no title", no_title], ["stakes on no ledger", bad_ledger],
			["a letter of one option", lonely], ["an office that is not a list", bad_office],
			["intel in a letter about no port", blind], ["coin_ctx with nothing to set the price", priced]]:
		t.assert_eq("the validator rejects " + pair[0], 1, Dilemmas.validate([pair[1]]).size())
	t.assert_eq("and a trigger missing a key it needs", 1, Dilemmas.validate([good, no_after]).size())
	t.assert_eq("and an id used twice", 1, Dilemmas.validate([good, good]).size())
	var at_war: Dictionary = _letter("v_war", {"on": "event", "kind": "war_closure"}, good["options"])
	var sequel: Dictionary = _letter("v_sequel", {"on": "answered", "id": "v_war", "options": [0], "after": 4},
		[_option("Ask", {"coin": -1, "house": 1}), {"label": "Spy", "result": "x", "stakes": {"coin": 1, "standing": -1},
		"effects": [["intel", 4]]}])
	t.assert_true("intel is fine in a chain from a letter about a port", Dilemmas.validate([at_war, sequel]).is_empty(),
		str(Dilemmas.validate([at_war, sequel])))


# Phase 2 ledger repairs (ROADMAP, Phase 2): one keel a winter, cog upkeep in the lay-up, the
# Verhansung count and the pardon that lifts it, the petition's friend plea, and the Sendeve
# priced off the seller's trailing year. The mechanics live in house.gd; the petition letter and
# the Sendeve's price cast are data in dilemmas.json, so those two tests read the deck and fail
# plainly while the entry is still absent.
func _phase2(t) -> void:
	_keel(t)
	_upkeep(t)
	_bans_and_pardon(t)
	_petition(t)
	_creditors(t)
	_creditor_answers(t)
	_handover_at_landing(t)
	_debts(t)
	_due_weeks(t)
	_pardon_keeps_name(t)
	_sendeve_price(t)
	_sendeve_terms(t)


# One keel a winter: a cog laid in the lay-up bars a second that winter, and the keel resets at
# the spring so a fresh one may be laid next winter.
func _keel(t) -> void:
	var w = _world(2, false)
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	w.run(World.WINTER_START_WEEK + 1)   # into the first lay-up
	m["capital"] = 10000.0
	var cog: Dictionary = House.council_options(w, m).filter(func(o): return o["id"] == "cog")[0]
	t.assert_true("a cog may be commissioned in the lay-up", bool(cog["can"]))
	t.assert_true("commissioning a cog lays a keel", House.council_do(w, m, "cog")
		and m["ships"].size() == 3 and bool(h.get("keel_laid", false)))
	cog = House.council_options(w, m).filter(func(o): return o["id"] == "cog")[0]
	t.assert_true("a laid keel bars a second cog that winter", not bool(cog["can"]))
	w.run(World.WEEKS_PER_YEAR)   # over the spring and into the next lay-up
	m["capital"] = 10000.0
	t.assert_true("the keel resets at the spring", not bool(h.get("keel_laid", false)))
	cog = House.council_options(w, m).filter(func(o): return o["id"] == "cog")[0]
	t.assert_true("a fresh keel may be laid the next winter", bool(cog["can"]))


# Cog upkeep: so many marks a cog, paid in the lay-up through House.pay (so it shows under
# dealings), within the design band.
func _upkeep(t) -> void:
	t.assert_true("cog upkeep is a positive sum in its band", House.COG_UPKEEP >= 100.0
		and House.COG_UPKEEP <= 250.0)
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	w.add_ship(m, m["home"])
	w.add_ship(m, m["home"])
	House.sync_people(w, m)
	var cogs: int = m["ships"].size()
	var cap: float = float(m["capital"])
	var deal: float = float(h["dealings"])
	var charge: float = House.COG_UPKEEP * float(cogs)
	House._year_end(w, m)
	t.assert_close("the lay-up charges upkeep once per cog", deal - charge, float(h["dealings"]))
	t.assert_close("and it leaves the house through pay", cap - charge, float(m["capital"]))


# Verhansung is counted in h["bans"]; a pardon lifts it and restores the house's name to 30, so
# a petition may be served once per ban.
func _bans_and_pardon(t) -> void:
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	t.assert_eq("a house begins with no ban on its record", 0, int(h.get("bans", 0)))
	h["standing"] = 5.0   # well under the Verhansung line
	w.tick()   # the house is put out of the Hanse
	t.assert_eq("the first Verhansung is counted", 1, int(h.get("bans", 0)))
	t.assert_true("and every port but home is shut to it", w.closed_to(m, "bruges") and w.closed_to(m, "bergen"))
	House.apply(w, m, [["pardon"]], {"scale": House.scale(m)}, "pet")
	t.assert_true("the pardon is an op the engine knows", House.OPS.has("pardon"))
	t.assert_close("it lifts the ban and sets standing to thirty", House.STANDING_AFTER_BAN, float(h["standing"]))
	t.assert_true("and opens the ports again", m["house"]["banned"].is_empty() and not w.closed_to(m, "bruges"))
	h["standing"] = 5.0   # fall again, now the ban is lifted
	w.tick()
	t.assert_eq("a second expulsion is counted a second time", 2, int(h.get("bans", 0)))


# The petition (office shelf, Phase 2): a state letter while banned and in the lay-up, written
# once a ban, whose friend's plea is locked until the house has a friend among the houses and
# whose pardon lifts the ban and sets the house's name back to thirty.
func _petition(t) -> void:
	var deck: Array = Dilemmas.load_deck()
	var petition: Array = deck.filter(func(s): return s["id"] == "petition")
	t.assert_true("the petition letter is in the deck", not petition.is_empty())
	if petition.is_empty():
		return
	var spec: Dictionary = petition[0]
	t.assert_eq("the petition is a state letter", "state", spec["trigger"]["on"])
	var when: Dictionary = spec.get("when", {})
	t.assert_true("it comes only while the house is out of the Hanse", bool(when.get("banned", false)))
	t.assert_true("and only in the lay-up", bool(when.get("winter", false)))
	t.assert_true("and only once a ban", bool(spec.get("per_ban", false)))

	# One option pleads through a friend, and is locked until the house has one.
	var friend_opt: Array = spec["options"].filter(func(o): return o.get("needs", {}).has("min_friends"))
	t.assert_true("one option pleads through a friend", not friend_opt.is_empty())
	if friend_opt.is_empty():
		return
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	t.assert_true("no house is a friend at first", House.friend_posts(w, m).is_empty())
	t.assert_eq("so the friend's plea is locked", "needs a friend among the houses",
		Dilemmas.holds(w, m, friend_opt[0]["needs"]))
	House.move_relation(w, m, "r1", House.FRIEND + 5.0)
	t.assert_true("and opens once a house is warm enough", Dilemmas.holds(w, m, friend_opt[0]["needs"]) == "")

	# The plea carries the pardon that lifts the ban and sets the name back to thirty.
	var pardon_opt: Array = spec["options"].filter(func(o): return o.get("effects", []).any(func(e): return e[0] == "pardon"))
	t.assert_true("an option carries the pardon", not pardon_opt.is_empty())
	if pardon_opt.is_empty():
		return
	var pardon: Array = pardon_opt[0]["effects"].filter(func(e): return e[0] == "pardon")
	var w2 = _world(1, false)
	var m2: Dictionary = w2.merchants[0]
	var h2: Dictionary = m2["house"]
	h2["standing"] = 5.0
	w2.tick()   # the house is put out of the Hanse
	t.assert_true("and stands out of the Hanse", not h2["banned"].is_empty())
	House.apply(w2, m2, pardon, {}, "pet")
	t.assert_true("the pardon opens every port again", h2["banned"].is_empty())
	t.assert_close("and sets the house's name back to thirty", House.STANDING_AFTER_BAN, float(h2["standing"]))

	# The letter itself, driven through the engine. The friend's plea and an answer that keeps the
	# ban are found by need and by effect, not by place.
	var fidx: int = -1
	for i in spec["options"].size():
		if spec["options"][i].get("needs", {}).has("min_friends"):
			fidx = i
			break
	var sidx: int = -1
	for i in spec["options"].size():
		if i != fidx and not _has_op(spec["options"][i]["effects"], "pardon"):
			sidx = i
			break
	t.assert_true("the friend's plea is found by its need", fidx != -1)
	t.assert_true("and another answer keeps the ban", sidx != -1)

	var w3 = _world(1, false)
	w3.deck = [spec]   # the petition alone, so no other letter can preempt it this week
	var m3: Dictionary = w3.merchants[0]
	var h3: Dictionary = m3["house"]
	w3.week = World.WINTER_START_WEEK
	h3["standing"] = 5.0
	w3.tick()   # out of the Hanse, in the lay-up: the Rat will hear it
	var pet: Array = Dilemmas.waiting(w3, m3).filter(func(l): return l["id"] == "petition")
	t.assert_eq("a friendless house in the lay-up gets the petition once", 1, pet.size())
	var letter: Dictionary = pet[0]
	t.assert_eq("with just the friend's plea locked", 1,
		letter["options"].filter(func(o): return o["locked"] != "").size())
	t.assert_true("so the locked option is the friend's plea", letter["options"][fidx]["locked"] != "")
	t.assert_true("a locked plea is refused and the letter waits",
		Dilemmas.answer(w3, letter, fidx).is_empty()
		and Dilemmas.waiting(w3, m3).filter(func(l): return l["id"] == "petition").size() == 1)

	# Serve it by an open answer that keeps the ban: it does not return while the ban stands.
	t.assert_true("an open answer is served", not Dilemmas.answer(w3, letter, sidx).is_empty())
	Dilemmas.update(w3)
	t.assert_true("served, the petition does not return in the same ban",
		Dilemmas.waiting(w3, m3).filter(func(l): return l["id"] == "petition").is_empty())

	# A pardon lifts the ban; warm a house to friendship before the second fall.
	House.apply(w3, m3, [["pardon"]], {"scale": House.scale(m3)}, "pet")
	t.assert_true("the pardon opens the ports for a second expulsion", h3["banned"].is_empty())
	House.move_relation(w3, m3, "r1", House.FRIEND + 5.0)
	h3["standing"] = 5.0
	w3.tick()   # a second Verhansung, counted a second time, brings the Rat's letter anew
	t.assert_eq("a second expulsion is counted a second time", 2, int(h3.get("bans", 0)))
	pet = Dilemmas.waiting(w3, m3).filter(func(l): return l["id"] == "petition")
	t.assert_eq("the second ban brings a fresh petition", 1, pet.size())
	letter = pet[0]
	t.assert_true("and now the friend's plea stands open", letter["options"][fidx]["locked"] == "")

	# Serve the friend's plea: the ports open, the house's name rises, and the friend cools,
	# each as the plea's own effects provide.
	var fopt: Dictionary = spec["options"][fidx]
	var opens: bool = _has_op(fopt["effects"], "pardon")
	var stands_up: bool = opens
	var rel_down: bool = false
	for e in fopt["effects"]:
		if e[0] == "standing" and float(e[1]) > 0.0:
			stands_up = true
		elif e[0] == "relation" and float(e[2]) < 0.0:
			rel_down = true
	var before_rel: float = House.relation(m3, "r1")
	var before_mean: float = House.mean_relation(m3)
	var before_stand: float = float(h3["standing"])
	t.assert_eq("the warmest house is the one that would speak", "r1", letter["ctx"]["rival"])
	var other_rel: float = House.relation(m3, "r2")
	var purse: float = float(m3["capital"])
	var told: Array = Dilemmas.answer(w3, letter, fidx)
	t.assert_true("the friend's plea is served", not told.is_empty())
	t.assert_close("it costs half the fine", purse - 0.5 * float(spec["amount"]) * float(letter["ctx"]["scale"]), float(m3["capital"]))
	t.assert_close("and only the house that spoke is the colder for it", other_rel, House.relation(m3, "r2"))
	t.assert_true("the plea pardons, and costs the friendship", opens and stands_up and rel_down)
	if opens:
		t.assert_true("the plea reopens the ports", h3["banned"].is_empty() and not w3.closed_to(m3, "bruges"))
	if stands_up:
		t.assert_true("it raises the house's name", float(h3["standing"]) > before_stand)
	if rel_down:
		t.assert_true("and the friend who spoke is the colder for it",
			House.relation(m3, "r1") < before_rel and House.mean_relation(m3) < before_mean)


# A pardon lifts a low name to thirty and never lowers one already mended.
func _pardon_keeps_name(t) -> void:
	var w = _world(1, false)
	var h: Dictionary = w.merchants[0]["house"]
	h["standing"] = 34.0
	House.apply(w, w.merchants[0], [["pardon"]], {}, "pet")
	t.assert_close("a pardon never lowers the house's name", 34.0, float(h["standing"]))


# A Sendeve is not offered before there is a year to price it by, nor to a house out of the
# Hanse, and a share the house cannot pay for is locked.
func _sendeve_terms(t) -> void:
	var spec: Dictionary = Dilemmas.load_deck().filter(func(s): return s["id"] == "sendeve")[0]
	t.assert_true("no Sendeve in the first year, which has no past to price it by", int(spec["trigger"].get("from_year", 0)) >= 1)
	t.assert_true("nor while the house is out of the Hanse", spec.get("when", {}).get("banned", true) == false)
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var ctx: Dictionary = {"rival": "r1", "price": 900.0, "own_price": 900.0, "until": 91}
	m["capital"] = 800.0
	Dilemmas._write(w, m, spec, ctx.duplicate())
	m["capital"] = 1000.0
	Dilemmas._write(w, m, spec, ctx.duplicate())
	var letters: Array = Dilemmas.waiting(w, m).filter(func(l): return l["id"] == "sendeve")
	t.assert_eq("a share beyond the house's means is locked, with the sum", ["needs 900 marks", "", ""],
		letters[0]["options"].map(func(o): return o["locked"]))
	t.assert_eq("and open to a house that can pay", ["", "", ""], letters[1]["options"].map(func(o): return o["locked"]))


# The Sendeve (Phase 2): its price is a cast part, struck off the seller's profit over the
# trailing 52 weeks of the voyage ledger -- not a flat share of the buyer's capital, which is
# what left it at 90 marks for a 1,300 return.
func _sendeve_price(t) -> void:
	var deck: Array = Dilemmas.load_deck()
	var sendeve: Array = deck.filter(func(s): return s["id"] == "sendeve")
	t.assert_true("the Sendeve letter is in the deck", not sendeve.is_empty())
	if sendeve.is_empty():
		return
	var spec: Dictionary = sendeve[0]
	# One rival, so the cast's rival is that seller for certain.
	var w = World.new()
	w.setup(7, false)
	w.house_layer_enabled = true
	var m: Dictionary = w.add_merchant("player", "greedy", "lubeck", 2, 2000.0)
	var seller: Dictionary = w.add_merchant("seller", "greedy", "danzig", 2, 2000.0)
	House.setup(w, m)
	w.week = 100
	for i in range(8):
		w.ledger.append({"week": 48 + i, "merchant": seller["id"], "profit": 100.0})
	var ctx: Dictionary = {}
	Dilemmas._cast(w, m, spec, ctx)
	t.assert_true("the Sendeve strikes a price off the seller's year", ctx.has("price"))
	if not ctx.has("price"):
		return
	var price: float = float(ctx["price"])
	t.assert_true("it is a real, positive sum", not is_inf(price) and not is_nan(price) and price > 0.0)
	for i in range(8):   # a seller whose cogs earned more over the trailing year commands a dearer share
		w.ledger.append({"week": 56 + i, "merchant": seller["id"], "profit": 400.0})
	var dearer: Dictionary = {}
	Dilemmas._cast(w, m, spec, dearer)
	t.assert_true("the price rises with the seller's profit",
		dearer.has("price") and float(dearer["price"]) > price)
	m["capital"] = 9000.0   # it is struck off the seller's year, not the buyer's purse
	var same: Dictionary = {}
	Dilemmas._cast(w, m, spec, same)
	t.assert_true("the price does not move with the buyer's capital",
		same.has("price") and is_equal_approx(float(same["price"]), float(dearer["price"])))
	# The exact formula: a quarter of the seller's profit over the trailing 52 weeks, struck at
	# four-fifths and floored. The seller's year so far is 8 x 100 + 8 x 400 = 4000.
	t.assert_close("the price is the exact floored share of the seller's trailing profit",
		maxf(Dilemmas.SENDEVE_PRICE_FLOOR, Dilemmas.SENDEVE_PRICE_FRACTION * Dilemmas.SENDEVE_SHARE * 4000.0),
		float(dearer["price"]))
	# A seller row older than the year, and a row of a house other than the seller, count for nothing.
	w.ledger.insert(0, {"week": 10, "merchant": seller["id"], "profit": 9999.0})
	w.ledger.append({"week": 70, "merchant": m["id"], "profit": 9999.0})
	var clean: Dictionary = {}
	Dilemmas._cast(w, m, spec, clean)
	t.assert_close("rows older than the year, and another house's rows, leave the price unchanged",
		float(dearer["price"]), float(clean["price"]))
	# Here the house itself is the seller: its own year (9999) sets what its share fetches.
	t.assert_close("a share of the house's own cogs is priced off its own year",
		Dilemmas.SENDEVE_PRICE_FRACTION * Dilemmas.SENDEVE_SHARE * 9999.0, float(clean["own_price"]))
	t.assert_eq("and that price too sits at the floor when the house earned nothing",
		Dilemmas.SENDEVE_PRICE_FLOOR, float(dearer["own_price"]))
	var sale: Array = spec["options"].filter(func(o): return _has_op(o["effects"], "share_out"))
	t.assert_eq("one option sells a share of the house's own cogs", 1, sale.size())
	var purse: float = float(m["capital"])
	clean["until"] = w.week + 10   # the yearly trigger sets this in play
	House.apply(w, m, sale[0]["effects"], clean, "sale")
	t.assert_close("and it pays that price, not the rival's", purse + float(clean["own_price"]), float(m["capital"]))
	w.week = 200   # the whole year now falls outside the trailing window
	var floored: Dictionary = {}
	Dilemmas._cast(w, m, spec, floored)
	t.assert_eq("and the price sits at the floor when the seller earned nothing",
		Dilemmas.SENDEVE_PRICE_FLOOR, float(floored["price"]))


# What a rule does at the winter council, as the labels its house's log keeps.
func _council_of(w, m: Dictionary, policy: String) -> Array:
	var h: Dictionary = m["house"]
	h["council_left"] = House.COUNCIL_ACTIONS
	h["keel_laid"] = false
	var seen: int = h["log"].size()
	Dilemmas.council(w, m, policy)
	var did: Array = []
	for line in h["log"].slice(seen):
		for key in ["feast", "altar", "court", "cog"]:
			if line["text"].begins_with("Winter council") and line["text"].contains(key):
				did.append(key)
	return did


# The council of a house that answers by rule (ROADMAP Phase 3).
func _council_rules(t) -> void:
	var w = _world(2, false)
	var m: Dictionary = w.merchants[0]
	w.run(World.WINTER_START_WEEK + 1)
	m["capital"] = 20000.0
	t.assert_eq("a one-ledger house serves its ledger, then lays a keel", ["feast", "cog"], _council_of(w, m, "house"))
	t.assert_eq("the house that counts only coin lays its keel and keeps its silver", ["cog"], _council_of(w, m, "coin"))
	m["capital"] = 1200.0
	t.assert_eq("with no coin for a keel it serves its own ledger again", ["altar", "altar"], _council_of(w, m, "standing"))
	m["capital"] = 20000.0
	m["house"]["standing"] = 20.0
	House.move_loyalty(m, "all", 100.0)
	House.move_relation(w, m, "all", 100.0)
	t.assert_eq("a balanced house mends its low ledger first", "altar", _council_of(w, m, "balanced")[0])
	m["house"]["standing"] = 90.0
	t.assert_eq("and with every ledger high lays a keel and keeps its silver", ["cog"], _council_of(w, m, "balanced"))


# Another house's side of a bargain: it is paid, it must have the coin, and a cog it sells takes its
# master along.
func _bargains(t) -> void:
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var r: Dictionary = w.merchants[1]
	House.setup(w, r)
	w.add_ship(r, "danzig")
	House.sync_people(w, r)
	var last: String = House.person_at(r, "captain", 2)["name"]
	var purse: float = r["capital"]
	House.apply(w, m, [["coin_ctx", -1.0]], {"rival": "r1", "price": 300.0, "scale": 2000.0}, "b")
	t.assert_close("the price of a share passes to the house that sells it", purse + 300.0, float(r["capital"]))
	House.apply(w, m, [["take_ship", 700]], {"rival": "r1", "scale": 2000.0}, "b")
	t.assert_close("and the price of a cog", purse + 1000.0, float(r["capital"]))
	r["ships"][2]["dest"] = "lubeck"   # only the second lies in port
	House._take_ships(w, m)
	t.assert_true("the cog changes hands", m["ships"].size() == 3 and r["ships"].size() == 2)
	t.assert_eq("its old master leaves the seller's books", 2, r["house"]["people"].size())
	t.assert_eq("and the next one moves up", last, House.person_at(r, "captain", 1)["name"])
	r["capital"] = 100.0
	var ctx: Dictionary = {"rival": "r1", "price": 900.0}
	t.assert_true("a sale the other house cannot pay for is locked", Dilemmas._beyond_means(w, m, [["coin_ctx", 1.0]], ctx) != "")
	r["capital"] = 900.0
	t.assert_eq("and open when it can", "", Dilemmas._beyond_means(w, m, [["coin_ctx", 1.0]], ctx))
	m["capital"] = 600.0
	t.assert_eq("a fixed price beyond the house's own coin is locked too", "needs 700 marks",
		Dilemmas._beyond_means(w, m, [["coin_abs", -700]], {}))
	# A Sendeve is priced by the past year, so a house lately banned neither offers nor is offered one.
	var spec: Dictionary = Dilemmas.load_deck().filter(func(d): return d["id"] == "sendeve")[0]
	w.run(60 - w.week)
	var names: Array = []
	for state in ["banned", "lately back", "a year back"]:
		r["house"]["banned"] = {"bruges": w.week + 5} if state == "banned" else {}
		r["house"]["ban_ended"] = {"banned": -1000, "lately back": w.week - 10, "a year back": w.week - 52}[state]
		names.append(House.sound_year(w, r))
		w.merchants[2]["house"] = r["house"]   # both rivals alike, so the cast cannot choose round it
		names.append(not Dilemmas._cast(w, m, spec, {"until": 91}).is_empty())
	t.assert_eq("no Sendeve with a house banned within the year", [false, false, false, false, true, true], names)


# The living cast (rivals.gd): it answers, holds councils and grows, and leaves the player alone.
func _living_rivals(t) -> void:
	var sigs: Array = []
	for run in 2:
		var w = World.new()
		w.setup(4, true)
		w.house_layer_enabled = true
		var m: Dictionary = w.add_merchant("player", "greedy", "lubeck", 2, 2000.0)
		Rivals.add_cast(w, 2, 2000.0)
		House.setup(w, m)
		var waits: bool = false
		for i in 160:
			w.tick()
			waits = waits or w.pending.any(func(l): return l["merchant"] != "player")
			Dilemmas.answer_all(w, m, "balanced")
		sigs.append(w.state_signature())
		if run == 1:
			continue
		var rivals: Array = w.merchants.slice(1)
		t.assert_true("no rival's letter waits for an answer", not waits)
		t.assert_true("every rival answers letters", rivals.all(func(r): return r["house"]["answers"].size() >= 3))
		t.assert_true("and most have grown their fleets", rivals.filter(func(r): return r["ships"].size() > 2).size() >= 3)
		t.assert_eq("the player, who held no council, has only what he began with", 2, m["ships"].size())
		var touched: bool = false
		for r in rivals:
			var h: Dictionary = r["house"]
			touched = touched or h["relations"].has("player") or h["buying"].any(func(b): return b["from"] == "player") 				or h["loans"].any(func(l): return l["to"] == "player") 				or h["answers"].any(func(a): return a["ctx"].get("rival", "") == "player")
		t.assert_true("no rival deals with the player's house", not touched)
		t.assert_eq("but he deals with them all", Rivals.CAST.size(), House.others(w, m).size())
		var mastered: bool = true
		for r in w.merchants:
			var posts: Array = r["house"]["people"].filter(func(p): return p["role"] == "captain").map(func(p): return int(p["post"]))
			posts.sort()
			mastered = mastered and posts == range(r["ships"].size())
		t.assert_true("every cog has one master in every house", mastered)
		t.assert_close("goods are conserved among living rivals", 0.0, w.conservation_residual(), 1e-6)
	t.assert_true("and the same seed gives the same houses", sigs[0] == sigs[1])
	t.assert_true("every temper is a rule of answering", Rivals.CAST.all(func(row):
		return row["temper"] == "balanced" or Dilemmas.LEDGERS.has(row["temper"])))


# The ladder of office (ROADMAP Phase 4): what each rung gives and costs at the lay-up, and how a
# seat is won and lost.
func _offices(t) -> void:
	var left: Array = []
	var loyalty: Array = []
	var standing: Array = []
	var envy: Array = []
	for office in ["kaufmann", "ratsherr", "burgermeister"]:
		var w = _world(1, false)
		var m: Dictionary = w.merchants[0]
		House.apply(w, m, [["office", office]], {"scale": 2000.0}, "o")
		m["house"]["standing"] = 80.0
		House._year_end(w, m)   # upkeep alone: no gain, so no grudge for a missing feast
		left.append(int(m["house"]["council_left"]))
		loyalty.append(roundi(House.mean_loyalty(m)))
		standing.append(roundi(m["house"]["standing"]))
		envy.append(roundi(House.mean_relation(m)))
	t.assert_eq("a seat in the Rat gives a third council action", [2, 3, 3], left)
	t.assert_eq("and costs loyalty each lay-up", [60, 57, 55], loyalty)
	t.assert_eq("a higher office holds the house's name higher", [77, 78, 79], standing)
	t.assert_eq("and the Bürgermeister is envied", [0, 0, -4], envy)

	var b = _world(1, false)
	var bm: Dictionary = b.merchants[0]
	bm["house"]["office"] = "ratsherr"
	bm["house"]["standing"] = 5.0
	b.tick()
	t.assert_true("Verhansung strips the office, and says so", bm["house"]["office"] == "kaufmann"
		and bm["house"]["log"].any(func(l): return l["tell"] and l["text"].contains("chair in the Rat")))
	House.apply(b, bm, [["pardon"]], {"scale": 2000.0}, "p")
	t.assert_eq("and a pardon does not give it back", "kaufmann", bm["house"]["office"])


# The office shelf: written to the house that qualifies, never to a rival.
func _elections(t) -> void:
	var deck: Array = Dilemmas.load_deck()
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var r: Dictionary = w.merchants[1]
	House.setup(w, r)
	r["temper"] = "balanced"
	w.add_merchant("r3", "greedy", "riga", 2, 2000.0)
	House.setup(w, w.merchants[3])
	w.merchants[3]["temper"] = "coin"
	w.week = 2 * World.WEEKS_PER_YEAR
	w.deck = deck.filter(func(d): return ["rat_seat", "burgermeister"].has(d["id"]))
	for who in [m, r]:
		who["house"]["standing"] = 80.0
		House.move_relation(w, who, "all", 50.0)
	Dilemmas.update(w)
	t.assert_eq("a seat falls vacant for a house of good name with a friend", ["rat_seat"], _ids(w, m))
	t.assert_eq("never for a rival, who holds no office", [], _ids(w, r))
	m["house"]["office"] = "ratsherr"
	w.pending.clear()
	Dilemmas.update(w)
	t.assert_eq("no chain before 1365", [], _ids(w, m))
	w.week = 5 * World.WEEKS_PER_YEAR
	Dilemmas.update(w)
	t.assert_eq("then one for a Ratsherr of high name", ["burgermeister"], _ids(w, m))
	m["house"]["office"] = "burgermeister"
	w.pending.clear()
	w.week += 200
	Dilemmas.update(w)
	t.assert_eq("and nothing above it", [], _ids(w, m))

	# An election may be won or lost, and is won oftener by a better name.
	var stand: Array = w.deck[0]["options"][0]["effects"]
	var won: Array = [0, 0]
	for i in 200:
		for k in 2:
			m["house"]["office"] = "kaufmann"
			m["house"]["standing"] = [60.0, 100.0][k]
			m["house"]["relations"] = {}
			House.apply(w, m, stand, {"scale": 2000.0}, "vote%d" % i)
			won[k] += 1 if m["house"]["office"] == "ratsherr" else 0
	t.assert_true("an election follows the house's name", won[0] > 90 and won[0] < 150 and won[1] > won[0] and won[1] < 200, str(won))

	# The options only an office opens.
	for id in ["pfundzoll", "kontor_embassy"]:
		var spec: Dictionary = deck.filter(func(d): return d["id"] == id)[0]
		var open: Array = []
		for office in ["kaufmann", "ratsherr", "burgermeister"]:
			m["house"]["office"] = office
			w.pending.clear()
			Dilemmas._write(w, m, spec, {"city": "bruges", "until": w.week + 20})
			open.append(Dilemmas.waiting(w, m)[0]["options"].filter(func(o): return o["locked"] == "").size())
		t.assert_eq("%s opens one option to a Ratsherr and another to the Bürgermeister" % id, [3, 4, 5], open)
	var bad: Dictionary = _letter("v_office", {"on": "state"}, [_option("A", {"coin": 1, "house": -1}),
		_option("B", {"house": 1, "coin": -1}, {"office": ["emperor"]})], {"once": true})
	bad["options"][0]["effects"] = [["office", "emperor"]]
	t.assert_eq("the validator rejects an office that does not exist", 2, Dilemmas.validate([bad]).size())


# Council actions done to someone: a house courted, a factor posted, a cog sold.
func _council_targets(t) -> void:
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	w.week = World.WINTER_START_WEEK
	m["capital"] = 10000.0
	h["council_left"] = 10
	House.move_relation(w, m, "r1", -10.0)
	t.assert_true("any house can be courted", House.council_do(w, m, "court", "r2") and is_equal_approx(House.relation(m, "r2"), 20.0))
	t.assert_true("the coldest if none is named", House.council_do(w, m, "court") and is_equal_approx(House.relation(m, "r1"), 10.0))
	t.assert_true("but not one that does not exist", not House.council_do(w, m, "court", "nobody") and int(h["council_left"]) == 8)

	var purse: float = m["capital"]
	t.assert_true("a factor is posted to a chosen port", House.council_do(w, m, "factor", "bergen")
		and m["factors"] == ["bergen"] and not House.person_at(m, "factor", "bergen").is_empty())
	t.assert_close("for a share of the house", purse - roundf(House.POST_FEE * purse), float(m["capital"]))
	t.assert_true("not twice, not at home, and not nowhere", not House.council_do(w, m, "factor", "bergen")
		and not House.council_do(w, m, "factor", "lubeck") and not House.council_do(w, m, "factor"))
	w.closed["riga"] = true
	t.assert_true("nor in a port shut to the house", not House.council_do(w, m, "factor", "riga") and int(h["council_left"]) == 7)

	w.add_ship(m, "lubeck")
	House.sync_people(w, m)
	var second: String = House.person_at(m, "captain", 1)["name"]
	var third: String = House.person_at(m, "captain", 2)["name"]
	h["deserting"] = [int(House.person_at(m, "captain", 2)["id"])]
	t.assert_eq("a cog its master is about to take cannot be sold", ["0", "1"], House.cogs_for_sale(m))
	h["deserting"] = []
	purse = m["capital"]
	t.assert_true("a cog is sold with its master", House.council_do(w, m, "sell", "1") and m["ships"].size() == 2
		and House.person_at(m, "captain", 1)["name"] == third and not h["people"].any(func(p): return p["name"] == second))
	t.assert_close("for half its price", purse + 0.5 * House.COG_PRICE, float(m["capital"]))
	m["ships"][0]["dest"] = "bergen"
	m["capital"] = -500.0
	t.assert_true("a house in debt can still sell one, even at sea", House.council_do(w, m, "sell", "0") and m["ships"].size() == 2)
	t.assert_close("and is paid for it", -500.0 + House.COG_RESALE, float(m["capital"]))
	t.assert_true("but never the last beside it", not House.council_do(w, m, "sell"))
	House.weekly(w, m)
	t.assert_eq("it stays while it is at sea", 2, m["ships"].size())
	m["ships"][0]["dest"] = ""
	House.weekly(w, m)
	t.assert_true("and goes when it lies in port, with its master", m["ships"].size() == 1 and h["selling"].is_empty()
		and House.person_at(m, "captain", 0)["name"] == third)


# One cog a year, laid or bought (rival_loan was a way round the one keel a winter).
func _one_cog_a_year(t) -> void:
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var spec: Dictionary = Dilemmas.load_deck().filter(func(d): return d["id"] == "rival_loan")[0]
	var buy: Array = spec["options"].filter(func(o): return _has_op(o["effects"], "take_ship"))[0]["effects"]
	t.assert_true("a rival's cog costs what the yard asks, and its seller is paid it",
		buy.has(["coin_abs", -House.COG_PRICE]) and buy.has(["take_ship", House.COG_PRICE]))
	m["capital"] = 10000.0
	t.assert_eq("it may be bought", "", Dilemmas._beyond_means(w, m, buy, {"rival": "r1"}))
	House.apply(w, m, buy, {"rival": "r1", "scale": 10000.0}, "b")
	w.merchants[1]["ships"].pop_back()   # the seller comes down to its last cog first
	var theirs: float = float(w.merchants[1]["capital"])
	House.weekly(w, m)
	t.assert_true("a cog that cannot be handed over is paid back, and told", is_equal_approx(float(m["capital"]), 10000.0)
		and is_equal_approx(float(w.merchants[1]["capital"]), theirs - House.COG_PRICE)
		and m["ships"].size() == 2 and m["house"]["log"].back()["tell"])
	t.assert_eq("and another may be bought", "", Dilemmas._beyond_means(w, m, buy, {"rival": "r2"}))
	House.apply(w, m, buy, {"rival": "r2", "scale": 10000.0}, "b")
	t.assert_true("but not a second that year", Dilemmas._beyond_means(w, m, buy, {"rival": "r1"}) != "")
	w.week = World.WINTER_START_WEEK
	m["house"]["council_left"] = 2
	t.assert_true("nor a keel laid that winter", not House.council_do(w, m, "cog"))
	w.week = World.WEEKS_PER_YEAR
	House.turn_of_year(w, m)
	t.assert_eq("and in the spring the year is new", "", Dilemmas._beyond_means(w, m, buy, {"rival": "r1"}))


# The creditors' letter (Phase 5): written in the lay-up to a house that cannot see its cogs through, and to
# the worst placed of all, with one cog and no friend.
func _creditors(t) -> void:
	var w = _world(1, false)
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	var spec: Dictionary = Dilemmas.load_deck().filter(func(s): return s["id"] == "creditors")[0]
	w.deck = [spec]
	House.remove_ship(m, 1)
	m["capital"] = House.COG_UPKEEP - 1.0
	w.week = 30
	Dilemmas.update(w)
	t.assert_true("creditors do not write in the season", Dilemmas.waiting(w, m).is_empty())
	w.week = 42
	t.assert_close("a house with no wages to pay winters on what it has", m["capital"], House.spring_balance(w, m))
	m["capital"] = House.COG_UPKEEP
	Dilemmas.update(w)
	t.assert_true("nor to a house that can keep its cogs", Dilemmas.waiting(w, m).is_empty())
	m["factors"] = ["bruges"]
	House.sync_people(w, m)
	t.assert_close("ten weeks of a factor's wage are still to pay", m["capital"] - 10.0 * w.factor_wage_per_week, House.spring_balance(w, m))
	m["ships"][0]["dest"] = "danzig"
	m["ships"][0]["cost_basis"] = 400.0
	Dilemmas.update(w)
	t.assert_true("a cargo still at sea counts at its cost", Dilemmas.waiting(w, m).is_empty())
	m["ships"][0]["dest"] = ""
	Dilemmas.update(w)
	var letters: Array = Dilemmas.waiting(w, m)
	t.assert_eq("a friendless house with one cog gets the letter", 1, letters.size())
	if letters.size() != 1:
		return
	var letter: Dictionary = letters[0]
	t.assert_eq("with two ways out", ["needs 2 cogs", "needs a friend among the houses", "", ""],
		letter["options"].map(func(o): return o["locked"]))
	t.assert_true("and the sum in words", letter["text"].contains("%d marks" % int(Dilemmas.DEBT_FLOOR)) and not letter["text"].contains("{"))
	var before: float = m["capital"]
	Dilemmas.answer(w, letter, 2)
	t.assert_close("a pledged name pays the sum", before + Dilemmas.DEBT_FLOOR, m["capital"])
	t.assert_close("and costs standing", House.START_STANDING - 15.0, h["standing"])
	m["capital"] = -1000.0
	w.week = 45
	Dilemmas.update(w)
	t.assert_true("they write once a winter", Dilemmas.waiting(w, m).is_empty())
	w.week = 94
	h["debts"] = [{"to": "r1", "owed": 300.0, "due": 96}, {"to": "r1", "owed": 900.0, "due": 104}]
	t.assert_close("a debt due before the spring counts, a later one does not", -1000.0 - 300.0 - 10.0 * w.factor_wage_per_week, House.spring_balance(w, m))
	Dilemmas.update(w)
	letters = Dilemmas.waiting(w, m)
	t.assert_eq("and again the next", 1, letters.size())
	var debt: float = letters[0]["ctx"]["debt"]
	t.assert_true("asking enough to reach spring", House.spring_balance(w, m) + debt >= 0.0 and is_zero_approx(fmod(debt, Dilemmas.DEBT_STEP)))

	# A cog to sell, and a friend to borrow from.
	var w2 = _world(1, false)
	var m2: Dictionary = w2.merchants[0]
	w2.week = 42
	m2["capital"] = 0.0
	m2["house"]["relations"]["r1"] = 50.0
	w2.merchants[1]["capital"] = 100.0
	w2.deck = [spec]
	Dilemmas.update(w2)
	t.assert_eq("a friend without the silver cannot lend it", ["", "r1 cannot find 500 marks", "", ""],
		Dilemmas.waiting(w2, m2)[0]["options"].map(func(o): return o["locked"]))
	Dilemmas.answer(w2, Dilemmas.waiting(w2, m2)[0], 0)
	t.assert_true("a cog sold brings the yard's price and goes", m2["ships"].size() == 1 and is_equal_approx(m2["capital"], House.COG_RESALE))
	t.assert_true("with its master", m2["house"]["people"].size() == 1)
	var unpriced: Dictionary = spec.duplicate(true)
	unpriced["cast"] = ["warm_rival"]
	t.assert_true("the validator asks for the cast that sets the debt", not Dilemmas.validate([unpriced]).is_empty())


func _creditor_answers(t) -> void:
	var spec: Dictionary = Dilemmas.load_deck().filter(func(s): return s["id"] == "creditors")[0]
	for capital in [299.0, 250.0, 0.0, -1200.0]:
		for answer in 4:
			var w = _world(1, false)
			var m: Dictionary = w.merchants[0]
			w.week = World.WINTER_START_WEEK + 1
			w.deck = [spec]
			m["capital"] = capital
			m["house"]["relations"]["r1"] = House.FRIEND
			w.merchants[1]["capital"] = 3000.0
			Dilemmas.update(w)
			var letter: Dictionary = Dilemmas.waiting(w, m)[0]
			var debt: float = letter["ctx"]["debt"]
			Dilemmas.answer(w, letter, answer)
			var h: Dictionary = m["house"]
			match answer:
				0:
					t.assert_true("the yard pays for one cog at shortfall %s" % debt,
						m["ships"].size() == 1 and is_equal_approx(m["capital"], capital + House.COG_RESALE))
				1:
					t.assert_true("the friend pays and books principal and interest at shortfall %s" % debt,
						is_equal_approx(m["capital"], capital + debt)
						and is_equal_approx(w.merchants[1]["capital"], 3000.0 - debt)
						and is_equal_approx(h["debts"][0]["owed"], debt * 1.1))
				2:
					t.assert_true("pledging the name costs standing at shortfall %s" % debt,
						is_equal_approx(m["capital"], capital + debt) and h["standing"] < House.START_STANDING)
				3:
					t.assert_close("wages deferred at shortfall %s" % debt, capital + debt, m["capital"])
					t.assert_close("loyalty cost of deferred wages at shortfall %s" % debt,
						House.START_LOYALTY - (12.0 if capital >= 0.0 else 18.0), House.mean_loyalty(m))


func _handover_at_landing(t) -> void:
	for queue in ["selling", "deserting"]:
		var w = _world(1, false)
		var m: Dictionary = w.merchants[0]
		var ship: Dictionary = m["ships"][0]
		ship["auto"] = true
		var captain: Dictionary = House.person_at(m, "captain", 0)
		w.depart(m, ship, "", "danzig", 0.0)
		w.week = ship["eta"]
		if queue == "selling":
			House.sell_cog(w, m, 0)
		else:
			m["house"][queue].append(captain["id"])
		t.assert_eq("a cog queued for %s remains while at sea" % queue, 2, m["ships"].size())
		w.tick()
		t.assert_true("an automatic cog queued for %s goes at its first landing" % queue,
			m["ships"].size() == 1 and House.person_by_id(m, captain["id"]).is_empty())
		t.assert_close("the handover conserves goods", 0.0, w.conservation_residual())
	var w = _world(1, false)
	var buyer: Dictionary = w.merchants[0]
	var seller: Dictionary = w.merchants[1]
	var order_ctx: Dictionary = {"rival": seller["id"], "scale": 2000.0}
	for ship in seller["ships"]:
		w.depart(seller, ship, "", "bergen", 0.0)
	w.week = seller["ships"][0]["eta"]
	House.apply(w, buyer, [["take_ship", 700]], order_ctx, "handover")
	w.tick()
	var delivered: Dictionary = buyer["ships"].back()
	t.assert_true("a paid cog transfers on landing and does not sail twice in the same week",
		buyer["ships"].size() == 3 and seller["ships"].size() == 1
		and buyer["house"]["buying"].is_empty() and delivered["loc"] == "bergen" and delivered["dest"] == ""
		and not House.person_at(buyer, "captain", 2).is_empty())
	t.assert_close("delivery conserves goods", 0.0, w.conservation_residual())


# When a loan falls due: before the next lay-up, whether it was taken in the winter or as the ice went out.
func _due_weeks(t) -> void:
	for pair in [[42, 90], [51, 90], [52, 90]]:
		var w = _world(1, false)
		w.week = pair[0]
		House.apply(w, w.merchants[0], [["borrow", 0.1]], {"debt": 500.0, "rival": "r1", "scale": 1000.0}, "x")
		t.assert_eq("a loan of week %d is due before the next lay-up" % pair[0], pair[1], w.merchants[0]["house"]["debts"][0]["due"])


# A loan taken (the op "borrow"): repaid with interest when due, or defaulted at a price in both names.
func _debts(t) -> void:
	for able in [true, false]:
		var w = _world(1, false)
		var m: Dictionary = w.merchants[0]
		var friend: Dictionary = w.merchants[1]
		var total: float = float(m["capital"]) + float(friend["capital"])
		House.apply(w, m, [["borrow", 0.1]], {"debt": 500.0, "rival": "r1", "scale": 1000.0}, "x")
		t.assert_true("the friend's silver is what the house receives", is_equal_approx(m["capital"], 2500.0) and is_equal_approx(friend["capital"], 1500.0))
		w.week = House.DEBT_DUE_WEEK - 1
		House.weekly(w, m)
		t.assert_eq("nothing is owed before its day", 1, m["house"]["debts"].size())
		w.week = House.DEBT_DUE_WEEK
		if not able:
			m["capital"] = 549.0
		House.weekly(w, m)
		t.assert_true("and then the debt is closed", m["house"]["debts"].is_empty())
		if able:
			t.assert_true("repaid with a tenth on top", is_equal_approx(m["capital"], 1950.0) and is_equal_approx(float(m["capital"]) + float(friend["capital"]), total))
			t.assert_close("and the friend is the warmer", House.REPAID_RELATION, House.relation(m, "r1"))
		else:
			t.assert_close("a house that cannot pay keeps what it has", 549.0, m["capital"])
			t.assert_true("and loses a friend and some of its name", is_equal_approx(House.relation(m, "r1"), House.DEFAULT_RELATION)
				and is_equal_approx(m["house"]["standing"], House.START_STANDING + House.DEFAULT_STANDING))
