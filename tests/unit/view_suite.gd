extends RefCounted

const World = preload("res://scripts/sim/world.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")
const Market = preload("res://scripts/sim/market.gd")
const Events = preload("res://scripts/sim/events.gd")
const VM = preload("res://scripts/ui/view_model.gd")
const House = preload("res://scripts/sim/house.gd")
const Rivals = preload("res://scripts/sim/rivals.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Save = preload("res://scripts/sim/save.gd")


func run(t) -> Dictionary:
	t.begin("view")
	# A shipless Lübeck house, so no docked ship gives it a live view anywhere.
	var w = World.new()
	w.setup(1, false)
	var desk: Dictionary = w.add_merchant("desk", "greedy", "lubeck", 0, 1000.0)
	w.add_merchant("rival", "greedy", "danzig", 2, 2000.0)
	t.assert_eq("before the first week every price is live", 0, VM.news_age(w, desk, "novgorod"))
	w.run(10)
	t.assert_eq("home prices are live", 0, VM.news_age(w, desk, "lubeck"))
	t.assert_eq("Novgorod news is as old as the letter (4 + 2 weeks)", 4 + w.letter_delay, VM.news_age(w, desk, "novgorod"))
	var h: PackedFloat64Array = w.history["novgorod"]["cloth"]
	var cloth: Dictionary = VM.price_board(w, desk, "novgorod").filter(func(r): return r["good"] == "cloth")[0]
	t.assert_close("the board shows the price of that week", h[h.size() - 1 - cloth["age"]], cloth["known"])
	t.assert_true("Novgorod buys cloth and makes furs", not cloth["produces"]
		and VM.price_board(w, desk, "novgorod").filter(func(r): return r["good"] == "furs")[0]["produces"])
	t.assert_true("the map tint leaves out ports with no market", not VM.price_tint(w, desk, "furs").has("danzig")
		and VM.price_tint(w, desk, "furs").has("novgorod"))
	desk["factors"] = ["novgorod"]
	t.assert_eq("a factor makes its port live", 0, VM.news_age(w, desk, "novgorod"))
	desk["factors"] = []

	# Reading a price: against the port's usual one, and against buying somewhere else.
	t.assert_eq("letters have brought 4 of Novgorod's 10 weeks", 10 - (4 + w.letter_delay), VM.known_weeks(w, desk, "novgorod", "cloth"))
	t.assert_true("no usual price on so few letters", is_nan(VM.usual_price(w, desk, "novgorod", "cloth"))
		and cloth["verdict"] == "")
	t.assert_close("at home the usual price is the mean of all ten weeks",
		w.mean_price("lubeck", "salt", 52), VM.usual_price(w, desk, "lubeck", "salt"))
	w.run(10)
	var known_n: int = VM.known_weeks(w, desk, "novgorod", "cloth")
	var seen: float = 0.0
	for i in known_n:
		seen += w.history["novgorod"]["cloth"][i]
	t.assert_close("abroad it is the mean of the weeks the letters brought, not of all 20",
		seen / known_n, VM.usual_price(w, desk, "novgorod", "cloth"))
	t.assert_true("verdict bands", VM.price_verdict(8.0, 10.0) == "very cheap" and VM.price_verdict(9.0, 10.0) == "cheap"
		and VM.price_verdict(10.2, 10.0) == "usual" and VM.price_verdict(11.0, 10.0) == "dear"
		and VM.price_verdict(13.0, 10.0) == "very dear")
	t.assert_close("a unit gains the known price there, less the toll, less the price here",
		Merchant.known_price(w, desk, "novgorod", "cloth") * (1.0 - w.toll) - Merchant.known_price(w, desk, "lubeck", "cloth"),
		VM.unit_gain(w, desk, "lubeck", "novgorod", "cloth"))
	t.assert_true("no gain to show for a good one of the ports does not trade", is_nan(VM.unit_gain(w, desk, "novgorod", "danzig", "furs")))
	var book: Array = VM.ledger(w, desk, "lubeck")
	var nov: Dictionary = book.filter(func(r): return r["city"] == "novgorod")[0]
	var dan: Dictionary = book.filter(func(r): return r["city"] == "danzig")[0]
	t.assert_true("the ledger has a row per port and leaves out goods a port does not trade",
		book.size() == w.city_ids.size() and nov["cells"].has("furs") and not dan["cells"].has("furs"))
	t.assert_close("its cells carry the same gain", VM.unit_gain(w, desk, "lubeck", "novgorod", "cloth"), nov["cells"]["cloth"]["gain"])
	# Market size: what a port takes, and the best load between two ports.
	var nov_cloth: Dictionary = w.markets["novgorod"]["cloth"]
	var p_known: float = Merchant.known_price(w, desk, "novgorod", "cloth")
	var takes: float = VM.market_takes(w, desk, "novgorod", "cloth")
	t.assert_close("selling what a port takes drops its known price by a tenth", 0.9 * p_known,
		Market.price_at(nov_cloth, Market.stock_for_price(nov_cloth, p_known) + takes), 1e-6)
	var best: Dictionary = {}
	for row in book:
		for g in row["cells"]:
			var load: Dictionary = row["cells"][g]["load"]
			if load["qty"] > 0.0 and (best.is_empty() or load["profit"] > best["profit"]):
				best = {"city": row["city"], "good": g, "qty": load["qty"], "profit": load["profit"], "gain": row["cells"][g]["gain"]}
	t.assert_true("some cargo from Lübeck pays, in whole lots within one hold", not best.is_empty() and best["profit"] > 0.0
		and best["qty"] <= w.ship_capacity and is_zero_approx(fmod(best["qty"], w.chunk)))
	t.assert_true("a load clears less than the first lot's gain on every unit", best["profit"] < best["gain"] * best["qty"])
	t.assert_true("no load where the first lot loses", VM.best_load(w, desk, "novgorod", "lubeck", "cloth")["qty"] == 0.0
		or VM.unit_gain(w, desk, "novgorod", "lubeck", "cloth") > 0.0)
	t.assert_true("a move over 3 weeks is known at home and positive", VM.typical_move(w, desk, "lubeck", "salt", 3) >= 0.0)
	t.assert_true("but not over a horizon longer than the record", is_nan(VM.typical_move(w, desk, "lubeck", "salt", 15)))

	# News of an event travels with the letters.
	w.events.start(w, Events.SPECS[4], "bergen")
	w.tick()
	var bergen_lag: int = Merchant.news_lag(w, desk, "bergen")
	t.assert_true("a fresh distant closure is not yet known", VM.known_events(w, desk).is_empty()
		and not VM.city_marks(w, desk).has("bergen"))
	w.run(bergen_lag - 1)
	t.assert_true("still unknown a week before the letter", VM.known_events(w, desk).is_empty())
	w.run(1)
	t.assert_true("known once the letter is in", VM.city_marks(w, desk).get("bergen", {}).get("closed", false))
	w.run(30)
	t.assert_true("an ended event is remembered but no longer marked", VM.known_events(w, desk).size() == 1
		and not VM.city_marks(w, desk).has("bergen"))

	# Ships on the map.
	var w2 = World.new()
	w2.setup(1, false)
	var m: Dictionary = w2.add_merchant("a", "greedy", "lubeck", 1, 2000.0)
	var ship: Dictionary = m["ships"][0]
	t.assert_true("a docked ship sits on its port", VM.ship_pos(w2, ship).is_equal_approx(VM.city_pos(w2, "lubeck")))
	t.assert_eq("path runs port to port", ["lubeck", "visby", "reval", "novgorod"], w2.path_between("lubeck", "novgorod"))
	w2.depart(m, ship, "", "novgorod", 0.0)
	var row: Dictionary = VM.ship_rows(w2, m)[0]
	t.assert_true("a ship that has just left is still at its origin", VM.ship_pos(w2, ship).is_equal_approx(VM.city_pos(w2, "lubeck")))
	t.assert_eq("a 4-week passage lands in 5 presses when ordered between weeks", 5, row["weeks_left"])
	w2.week += 1
	var a: Vector2 = VM.city_pos(w2, "lubeck")
	var b: Vector2 = VM.city_pos(w2, "visby")
	var p: Vector2 = VM.ship_pos(w2, ship)
	t.assert_close("under way it is on the first leg of its route", a.distance_to(b), a.distance_to(p) + p.distance_to(b), 1e-6)
	t.assert_true("and has left port", a.distance_to(p) > 0.01)
	w2.week += 4
	t.assert_true("in the week it lands it is at the destination", VM.ship_pos(w2, ship).is_equal_approx(VM.city_pos(w2, "novgorod")))

	# The player's house sails on orders.
	var w3 = World.new()
	w3.setup(1, false)
	var p3: Dictionary = w3.add_merchant("player", "player", "lubeck", 2, 2000.0)
	var cog: Dictionary = p3["ships"][0]
	t.assert_true("salt to Scania is a valid order", Merchant.order_check(w3, p3, cog, "salt", "scania", 40.0)["ok"])
	t.assert_true("Hamburg buys no salt", not Merchant.order_check(w3, p3, cog, "salt", "hamburg", 40.0)["ok"])
	t.assert_true("an order is in whole lots", not Merchant.order_check(w3, p3, cog, "salt", "scania", 42.0)["ok"])
	t.assert_true("a hold is 60", not Merchant.order_check(w3, p3, cog, "salt", "scania", 65.0)["ok"])
	var q: Dictionary = VM.quote(w3, p3, "lubeck", "salt", "scania", 40.0)
	t.assert_close("the quote loads the whole order", 40.0, q["qty"])
	t.assert_close("quoted profit = revenue - cost - voyage", q["revenue"] - q["cost"] - q["voyage_cost"], q["profit"])
	t.assert_close("the average buying price times the load is the cost", q["cost"], q["buy_avg"] * q["qty"])
	t.assert_true("buying lifts the price: the average is above the board", q["buy_avg"] > q["here_price"])
	t.assert_eq("news is older on landing by the passage and the week of loading", q["age"] + q["weeks"] + 1, q["age_on_arrival"])
	cog["order"] = {"good": "salt", "dest": "scania", "qty": 40.0}
	w3.tick()
	t.assert_true("the ordered ship sails with its cargo", cog["dest"] == "scania" and cog["cargo_good"] == "salt"
		and is_equal_approx(cog["cargo_qty"], 40.0) and not cog.has("order"))
	t.assert_close("it paid near the quote (prices move in the week the order runs)", q["cost"] + q["voyage_cost"], 2000.0 - float(p3["capital"]), 0.25 * q["cost"])
	t.assert_true("a ship with no order stays in port", p3["ships"][1]["dest"] == "")
	w3.run(8)
	t.assert_true("it landed, sold and now waits for orders", cog["dest"] == "" and cog["loc"] == "scania" and w3.ledger.size() == 1)
	w3.events.start(w3, Events.SPECS[4], "bergen")
	cog["order"] = {"good": "fish", "dest": "bergen", "qty": 20.0}
	p3["ships"][1]["order"] = {"good": "", "dest": "stralsund", "qty": 0.0}
	w3.tick()
	t.assert_true("an order for a closed port waits", cog["dest"] == "" and cog.has("order"))
	t.assert_true("a ship can be ordered away empty", p3["ships"][1]["dest"] == "stralsund" and p3["ships"][1]["cargo_qty"] == 0.0)
	cog.erase("order")
	w3.week = World.WINTER_START_WEEK
	cog["order"] = {"good": "fish", "dest": "lubeck", "qty": 20.0}
	w3.tick()
	t.assert_true("no ship sails in the lay-up; the order waits", cog["dest"] == "" and cog.has("order"))
	t.assert_close("goods are conserved under player orders", 0.0, w3.conservation_residual(), 1e-6)

	var w4 = World.new()
	w4.setup(1, false)
	var poor: Dictionary = w4.add_merchant("player", "player", "bruges", 1, 300.0)
	var q4: Dictionary = VM.quote(w4, poor, "bruges", "cloth", "lubeck", 60.0)
	poor["ships"][0]["order"] = {"good": "cloth", "dest": "lubeck", "qty": 60.0}
	w4.tick()
	t.assert_true("an order is trimmed to what the house can pay for", poor["ships"][0]["cargo_qty"] > 0.0
		and poor["ships"][0]["cargo_qty"] < 60.0 and float(poor["capital"]) >= 0.0)
	t.assert_true("and the quote said so", q4["qty"] > 0.0 and q4["qty"] < 60.0)

	# A captain left to trade is the greedy AI.
	var sig: Array = []
	for strategy in ["greedy", "player"]:
		var w5 = World.new()
		w5.setup(3, true)
		var h5: Dictionary = w5.add_merchant("player", strategy, "lubeck", 2, 2000.0)
		for s in h5["ships"]:
			s["auto"] = true
		w5.add_merchant("rival", "diversified", "danzig", 2, 2000.0)
		w5.run(120)
		sig.append(w5.state_signature())
	t.assert_true("ships on auto trade exactly as a greedy house", sig[0] == sig[1])

	t.assert_true("a factor can be hired once, not at home", Merchant.hire_factor(p3, "bruges")
		and not Merchant.hire_factor(p3, "bruges") and not Merchant.hire_factor(p3, "lubeck"))
	Merchant.dismiss_factor(p3, "bruges")
	t.assert_true("and dismissed", p3["factors"].is_empty())

	# The year: the weeks run until something needs the head of the house.
	var w6 = World.new()
	w6.setup(1, false)
	var p6: Dictionary = w6.add_merchant("player", "player", "lubeck", 2, 2000.0)
	p6["ships"][0]["auto"] = true
	t.assert_eq("week 0 is the spring opening", "spring", VM.year_phase(w6))
	t.assert_eq("when the button opens the season", "Open the season", VM.sail_label(w6))
	var heard6: Array = VM.heard_keys(w6, p6)
	w6.tick()
	t.assert_eq("then comes the sailing season", "season", VM.year_phase(w6))
	var why: Array = VM.stop_reasons(w6, p6, heard6)
	t.assert_true("only the ship without orders or leave to trade stops the weeks",
		why.size() == 1 and why[0].begins_with("Cog 2 lies in"))
	p6["ships"][1]["order"] = {"good": "fish", "dest": "bergen", "qty": 20.0}
	t.assert_true("a ship under orders does not", VM.stop_reasons(w6, p6, heard6).is_empty())
	w6.events.start(w6, Events.SPECS[3], "lubeck")
	w6.tick()
	why = VM.stop_reasons(w6, p6, heard6)
	t.assert_true("news of an event stops them", why.size() == 1 and why[0] == "Word arrives: Pirates off Lübeck.")
	t.assert_true("but only once", VM.stop_reasons(w6, p6, VM.heard_keys(w6, p6)).is_empty())
	w6.run(World.WINTER_START_WEEK - w6.week)
	t.assert_eq("week 39 is the lay-up", "winter", VM.year_phase(w6))
	t.assert_true("which stops the weeks", VM.stop_reasons(w6, p6, VM.heard_keys(w6, p6))[0].begins_with("The ships are laid up"))
	w6.tick()
	t.assert_true("news in the lay-up waits", VM.stop_reasons(w6, p6, heard6).is_empty())
	w6.run(World.WEEKS_PER_YEAR - w6.week)
	why = VM.stop_reasons(w6, p6, heard6)
	t.assert_true("for the spring opening", why[0].begins_with("The ice is out") and why.back().begins_with("Word arrives"))

	var dispatch = World.new()
	dispatch.setup(1, false)
	var player: Dictionary = dispatch.add_merchant("player", "player", "lubeck", 1, 2000.0)
	House.setup(dispatch, player)
	player["ships"][0]["auto"] = true
	dispatch.week = 5
	House.note(dispatch, player, "A note from the quay.", true)
	t.assert_true("routine news waits until the dispatch", VM.sail_stop_reasons(dispatch, player, [], 0, 0).is_empty())
	dispatch.week = 6
	t.assert_eq("dispatch includes the news that was held", ["A note from the quay."], VM.sail_stop_reasons(dispatch, player, [], 0, 0))
	t.assert_true("a dispatch with no news does not stop the ships",
		VM.sail_stop_reasons(dispatch, player, [], player["house"]["log"].size(), 0).is_empty())
	t.assert_true("a recent pause replaces the dispatch", VM.sail_stop_reasons(dispatch, player, [], 0, 5).is_empty())
	player["ships"][0]["auto"] = false
	t.assert_true("a captain awaiting orders still stops immediately",
		not VM.sail_stop_reasons(dispatch, player, [], 0, 5).is_empty())

	# The year's account: the voyages, and what they do not explain.
	var w7 = World.new()
	w7.setup(2, false)
	var p7: Dictionary = w7.add_merchant("player", "greedy", "lubeck", 2, 2000.0)
	w7.add_merchant("rival", "diversified", "danzig", 2, 2000.0)
	Merchant.hire_factor(p7, "bruges")
	w7.run(World.WINTER_START_WEEK)
	var acct: Dictionary = VM.year_reckoning(w7, p7, 0, w7.week, 0.0)
	var own: Array = w7.ledger.filter(func(v): return v["merchant"] == "player")
	t.assert_eq("the account counts the house's landed voyages", own.size(), acct["voyages"])
	t.assert_true("and it made some", acct["voyages"] > 0 and acct["lost"] == 0)
	t.assert_close("the year is the change in the house's worth", Merchant.profit(p7), acct["result"])
	t.assert_close("what the voyages do not explain is the factor's wages",
		-w7.factor_wage_per_week * World.WINTER_START_WEEK, acct["other"], 1e-6)
	t.assert_true("the best voyage beat the worst", float(acct["best"]["profit"]) >= float(acct["worst"]["profit"]))
	t.assert_true("the house is ranked among the houses", acct["houses"] == 2 and acct["rank"] >= 1 and acct["rank"] <= 2)
	t.assert_true("a later year starts empty", VM.year_reckoning(w7, p7, 52, 91, 0.0)["voyages"] == 0)
	t.assert_true("the account is headed by its year", VM.reckoning_text(w7, acct).contains("The account for 1360"))
	t.assert_eq("ordinals", "1st 2nd 3rd 4th 11th 22nd", " ".join([1, 2, 3, 4, 11, 22].map(func(n): return VM.ordinal(n))))

	t.assert_eq("week 0 is March 1360", "Mar 1360, week 1", VM.date_label(w2, 0))
	t.assert_eq("the year turns in January", "Jan 1361, week 45", VM.date_label(w2, 44))
	t.assert_eq("the second spring", "Mar 1361, week 1", VM.date_label(w2, 52))

	# A letter's stakes on its buttons: arrows per ledger, in the ledgers' order.
	var note: Dictionary = {"title": "A letter", "text": "The news."}
	t.assert_true("the first letter carries the key to the arrows", VM.letter_text(note, true).contains(VM.ARROW_KEY))
	t.assert_true("a later letter does not", not VM.letter_text(note).contains(VM.ARROW_KEY))
	var letter: Dictionary = {"options": [
		{"label": "Pay", "stakes": {"standing": -1, "coin": 2}, "effects": [["coin", -0.1]], "locked": ""},
		{"label": "Wager", "stakes": {"house": 1, "coin": -3}, "effects": [["chance", {"p": 0.5}, [], [], "w", "l"]],
			"locked": "needs a friend among the houses"},
		{"label": "Old", "stakes": {"rivals": 1, "coin": -1}, "effects": []}]}
	var shown: Array = VM.letter_options(letter)
	t.assert_eq("one arrow a point, coin first", "Coin ▲▲   Standing ▼", shown[0]["arrows"])
	t.assert_true("a sure thing is not a gamble", not shown[0]["gamble"] and shown[0]["line"] == shown[0]["arrows"])
	t.assert_eq("losses point down", "Coin ▼▼▼   House ▲", shown[1]["arrows"])
	t.assert_eq("a chance is marked a gamble, and a lock says why under it",
		"Coin ▼▼▼   House ▲   (a gamble)\nClosed to you: needs a friend among the houses.", shown[1]["line"])
	t.assert_eq("and the lock gives its reason", "needs a friend among the houses", shown[1]["locked"])
	t.assert_eq("a letter written before locks is open", "", shown[2]["locked"])
	_rivals(t)
	_phase_nine(t)
	_office(t)
	return t.end()


func _phase_nine(t) -> void:
	for difficulty in VM.DIFFICULTIES:
		var cast = World.new()
		cast.setup(1, false)
		Rivals.add_cast(cast, 2, 2000.0, difficulty)
		var balanced: Array = cast.merchants.filter(func(m): return m["temper"] == "balanced")
		t.assert_eq("%s number of balanced rivals" % difficulty, VM.DIFFICULTIES.find(difficulty) + 1, balanced.size())
		t.assert_eq("%s Pleskow and Hoyer keep their intended temper" % difficulty,
			["rivals" if difficulty == "easy" else "balanced", "balanced" if difficulty == "hard" else "coin"],
			[cast.merchants[1]["temper"], cast.merchants[2]["temper"]])

	var w = World.new()
	w.setup(1, false)
	var m: Dictionary = w.add_merchant("player", "player", "lubeck", 2, 2000.0)
	Rivals.add_cast(w, 2, 2000.0)
	House.setup(w, m)
	var h: Dictionary = m["house"]
	var spring: Dictionary = h["spring_ledgers"].duplicate()
	t.assert_eq("creation records all four ledgers", House.ledger_values(m), spring)
	var spec: Dictionary = Dilemmas.load_deck().filter(func(s): return s["options"].any(
		func(o): return o["effects"].any(func(e): return e[0] == "exempt")))[0]
	var option: int = spec["options"].find_custom(func(o): return o["effects"].any(func(e): return e[0] == "exempt"))
	h["answers"].append({"week": 3, "id": spec["id"], "option": option,
		"ctx": {"city": "bruges", "scale": 2000.0}})
	var old_choice: String = VM.house_book_rows(w, m)[0]["choice"]
	t.assert_true("Phase 8 answers render the original choice", not old_choice.contains("Option") and not old_choice.is_empty())
	h["answers"].append({"week": 4, "id": "factor_share", "option": 0, "ctx": {"person": -1, "scale": 2000.0}})
	h["log"].append({"week": 4, "text": "Hermann Warendorp asks a share: Grant Hermann his share.", "tell": false, "kind": ""})
	t.assert_eq("the old house book recovers the name of a departed factor",
		"Hermann Warendorp asks a share", VM.house_book_rows(w, m)[1]["title"])
	t.assert_eq("the book remembers embargo leave after it expired", ["ran_embargo"], VM._book_deeds(w, m, []))
	w.week = w.WINTER_START_WEEK
	House.turn_of_year(w, m)
	t.assert_eq("the lay-up keeps the opening figures", spring, h["spring_ledgers"])
	var before: Dictionary = House.ledger_values(m)
	t.assert_true("the council successfully holds a feast", House.council_do(w, m, "feast"))
	t.assert_eq("a successful council records the measured changes", House.ledger_changes(m, before), h["council_history"][0]["changes"])
	var account: Dictionary = VM.year_reckoning(w, m, 0, w.week, 0.0)
	t.assert_true("the account includes the named legacy letter and same-week council action",
		account["decisions"].size() == 3 and VM.reckoning_text(w, account).contains(old_choice))
	w.week = w.WEEKS_PER_YEAR
	House.turn_of_year(w, m)
	t.assert_eq("a new spring records current ledger values", House.ledger_values(m), h["spring_ledgers"])
	var letter: Dictionary = {"id": spec["id"], "merchant": "player", "week": w.week, "title": "The new letter",
		"names": {}, "ctx": {"scale": 2000.0},
		"options": [{"label": "Send a gift", "result": "The gift is sent.", "effects": [["standing", 2]], "locked": ""}]}
	w.pending.append(letter)
	Dilemmas.answer(w, letter, 0)
	t.assert_close("answer records standing change", 2.0, h["answers"].back()["changes"]["standing"])
	var book: String = VM.house_book_text(w, m)
	t.assert_true("the house book is grouped by year, latest first",
		book.find("[b]1361[/b]") < book.find("[b]1360[/b]") and book.contains("Send a gift"))
	h.erase("spring_ledgers")
	h.erase("council_history")
	h["answers"].pop_back()
	var restored = Save.restore(Save.dump(w))
	var legacy: Dictionary = VM.year_reckoning(restored, restored.merchants[0], 52, 52, 47.0)
	t.assert_eq("Phase 8 account falls back to the saved opening profit", {"coin": 47.0}, legacy["spring"])


# The office in the house panel, and the winter council's two-step actions (ROADMAP Phase 4).
func _office(t) -> void:
	var w = World.new()
	w.setup(1, false)
	w.house_layer_enabled = true
	var m: Dictionary = w.add_merchant("player", "player", "lubeck", 2, 2000.0)
	Rivals.add_cast(w, 2, 2000.0)
	House.setup(w, m)
	var text: String = VM.office_text(w, m)
	t.assert_true("a merchant is told what a seat asks, from the first week", text.contains("Kaufmann") and text.contains("2 actions")
		and text.contains("not before 1362") and text.contains("standing 55") and text.contains("a friend among the houses"), text)
	t.assert_true("and his office is not shouted", not VM.ledgers_line(w, m).contains("Kaufmann"))
	w.week = 3 * World.WEEKS_PER_YEAR
	m["house"]["standing"] = 70.0
	m["house"]["relations"]["rival1"] = 50.0
	t.assert_true("with nothing missing he may stand", VM.office_text(w, m).contains("You may stand for a seat in the Rat"))
	m["house"]["office"] = "burgermeister"
	text = VM.office_text(w, m)
	t.assert_true("the Bürgermeister sees what it costs, and no rung above", text.contains("3 actions") and text.contains("5 the less")
		and text.contains("cools by 4") and not text.contains("stand for"), text)
	t.assert_true("and wears his office on the top line", VM.ledgers_line(w, m).contains("Bürgermeister"))
	t.assert_true("no council rows in the season", VM.council_rows(w, m).is_empty())
	w.week += World.WINTER_START_WEEK
	m["house"]["council_left"] = 3
	m["capital"] = 5000.0
	var rows: Dictionary = {}
	for r in VM.council_rows(w, m):
		rows[r["id"]] = r
	t.assert_eq("every action in the lay-up", ["feast", "lobby", "cog", "court", "factor", "sell"], rows.keys())
	t.assert_true("a sale brings coin", rows["sell"]["text"].contains("brings 750 marks"))
	t.assert_eq("every other house may be courted", Rivals.CAST.size(), rows["court"]["targets"].size())
	t.assert_true("and its row says how it stands", rows["court"]["targets"][1]["text"] == "House Pleskow: friend (+50)")
	t.assert_true("a port says how far it is and what it makes", rows["factor"]["targets"].any(func(x):
		return x["text"].begins_with("Bruges, ") and x["text"].contains("makes cloth")))
	t.assert_true("only actions on someone ask who", rows["feast"]["targets"].is_empty() and rows["factor"]["ask"] != "")


# The other houses in the house panel and the news box (ROADMAP Phase 3).
func _rivals(t) -> void:
	var w = World.new()
	w.setup(1, false)
	w.house_layer_enabled = true
	var m: Dictionary = w.add_merchant("player", "player", "lubeck", 2, 2000.0)
	Rivals.add_cast(w, 2, 2000.0)
	House.setup(w, m)
	w.run(10)
	w.merchants[3]["capital"] = 90000.0
	m["house"]["relations"]["rival2"] = -50.0
	var rows: Array = VM.rival_rows(w, m)
	t.assert_eq("a row for each rival", Rivals.CAST.size(), rows.size())
	t.assert_true("the richest comes first", rows[0]["name"] == "House Hoyer" and rows[0]["rank"] == 1 and rows[0]["cogs"] == 2)
	t.assert_true("with its temper and how it likes the house", rows[0]["temper"] == "counts only coin" and rows[0]["relation_word"] == "enemy")
	t.assert_true("every temper has its words", rows.all(func(r): return r["temper"] != ""))
	# Trouble in Riga reaches Lübeck by letter, and no sooner.
	var darsow: Dictionary = w.merchants[4]
	var began: int = w.week
	House.note(w, darsow, "x", true, "ban")
	darsow["house"]["standing"] = 5.0
	darsow["house"]["banned"] = {"bruges": w.week + 52}
	var row: Callable = func(): return VM.rival_rows(w, m).filter(func(r): return r["id"] == "rival3")[0]["standing"]
	t.assert_eq("a ban does not show before word of it can come", "in disgrace", row.call())
	House.note(w, darsow, "x", true, "master_left")
	House.note(w, darsow, "x", true, "master_left")
	House.note(w, darsow, "x")
	var lag: int = Merchant.news_lag(w, m, "riga")
	var first: int = -1
	for i in lag + 4:
		w.tick()
		if first < 0 and VM.rival_news(w, m).any(func(n): return n["house"] == "rival3"):
			first = w.recorded_week
	t.assert_eq("a rival's trouble is heard when a letter could have come", began + lag, first)
	var texts: Array = VM.rival_news(w, m).map(func(n): return n["text"])
	t.assert_eq("told once each, the masters together", ["2 masters have left House Darsow and taken their cogs",
		"House Darsow is put out of the Hanse"], texts)
	t.assert_eq("and then its row says so", "out of the Hanse", row.call())
	t.assert_true("in the news box and the house panel", VM.news_lines(w, m, 6)[0]["text"].contains("House Darsow")
		and VM.house_text(w, m).contains("House Darsow is put out of the Hanse"))
	House.note(w, darsow, "x", false, "ban_over")
	w.run(lag + 1)
	t.assert_true("word of a pardon ends it", row.call() != "out of the Hanse"
		and VM.rival_news(w, m)[0]["text"] == "House Darsow is back in the Hanse")
