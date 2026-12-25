extends RefCounted

const World = preload("res://scripts/sim/world.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")
const Events = preload("res://scripts/sim/events.gd")


func _world(seed_value: int, random_events: bool) -> Object:
	var w = World.new()
	w.setup(seed_value, random_events)
	w.add_merchant("a", "greedy", "lubeck", 2, 2000.0)
	w.add_merchant("b", "diversified", "danzig", 2, 2000.0)
	w.add_merchant("c", "specialist", "hamburg", 1, 2000.0)
	w.add_merchant("d", "oracle", "riga", 1, 2000.0)
	return w


func run(t) -> Dictionary:
	t.begin("world")
	var w = _world(1, false)
	t.assert_eq("12 cities loaded", 12, w.city_ids.size())
	t.assert_eq("8 goods loaded", 8, w.goods.size())
	t.assert_eq("Lübeck-Hamburg is one week", 1, w.weeks_between["lubeck"]["hamburg"])
	t.assert_eq("Lübeck-Novgorod via Visby/Reval: 27 days = 4 weeks", 4, w.weeks_between["lubeck"]["novgorod"])
	t.assert_eq("travel times are symmetric", w.weeks_between["bergen"]["riga"], w.weeks_between["riga"]["bergen"])

	# Knowledge lag: a Lübeck house sees Novgorod as it was 4 weeks ago; the oracle sees it live.
	w.run(10)
	var greedy: Dictionary = w.merchants[0]
	var oracle: Dictionary = w.merchants[3]
	var h: PackedFloat64Array = w.history["novgorod"]["cloth"]
	t.assert_close("stale view = price 4 weeks + letter delay back", h[h.size() - 1 - 4 - w.letter_delay],
		Merchant.known_price(w, greedy, "novgorod", "cloth"))
	t.assert_close("oracle view = live price", w.price_seen("novgorod", "cloth", 0), Merchant.known_price(w, oracle, "novgorod", "cloth"))
	t.assert_true("ships are trading", w.ledger.size() > 0)

	# Letters and factors, read by a shipless house so no docked ship gives it a live view.
	var w5 = _world(1, false)
	w5.letter_delay = 2
	w5.post_in_winter = false
	w5.standing_orders_enabled = false   # the factor only reports here; its buying is tested below
	var desk: Dictionary = w5.add_merchant("desk", "greedy", "lubeck", 0, 1000.0)
	w5.run(10)
	var h5: PackedFloat64Array = w5.history["novgorod"]["cloth"]
	t.assert_close("letters add the delay to the sailing (4 + 2 weeks)", h5[h5.size() - 1 - 6],
		Merchant.known_price(w5, desk, "novgorod", "cloth"))
	desk["factors"] = ["reval"]
	t.assert_eq("a factor in Reval cuts the Novgorod lag to Reval's sailing + delay",
		w5.weeks_between["reval"]["novgorod"] + 2, Merchant.news_lag(w5, desk, "novgorod"))
	desk["factors"] = ["novgorod"]
	t.assert_close("a factor sees its own port live", w5.price_seen("novgorod", "cloth", 0),
		Merchant.known_price(w5, desk, "novgorod", "cloth"))
	w5.run(5)
	t.assert_close("a factor's wage is paid weekly", 1000.0 - 5.0 * w5.factor_wage_per_week, desk["capital"])
	desk["factors"] = []
	w5.run(World.WEEKS_PER_YEAR + 1 - 15)   # first week of the second spring is recorded
	t.assert_close("no post in winter: spring news predates the lay-up",
		w5.history["novgorod"]["cloth"][World.WINTER_START_WEEK - 6], Merchant.known_price(w5, desk, "novgorod", "cloth"))

	# Conservation over a long run with random events (piracy losses included).
	var w2 = _world(5, true)
	w2.run(300)
	t.assert_close("goods conserved over 300 weeks", 0.0, w2.conservation_residual(), 1e-6)
	t.assert_true("events occurred", w2.events.history.size() > 0)

	# Common random numbers: what the houses do must not move a seed's event timeline.
	var w6 = _world(5, true)
	w6.add_merchant("e", "greedy", "bergen", 2, 2000.0)
	w6.run(300)
	t.assert_true("an extra house leaves the event timeline unchanged", w6.events.history == w2.events.history)
	t.assert_true("ships are still lost to pirates", w2.lost_total > 0.0)

	# Standing orders: a factor buys into the warehouse on a local glut, and only then.
	var w7 = World.new()
	w7.setup(1, false)
	var house: Dictionary = w7.add_merchant("h", "greedy", "lubeck", 1, 2000.0)
	house["factors"] = ["danzig"]
	w7.run(10)
	t.assert_close("no glut, no purchase", 0.0, Merchant.warehouse_qty(house))
	var grain: Dictionary = w7.markets["danzig"]["grain"]
	grain["stock"] = float(grain["stock"]) * 3.0
	w7.initial_goods = w7.total_goods() - w7.produced_total + w7.consumed_total + w7.lost_total
	var before: float = Merchant.profit(house)
	Merchant.factor_orders(w7, house)
	var lot: Dictionary = Merchant.warehouse_lot(house, "danzig", "grain")
	t.assert_close("a glut fills the warehouse to its cap", w7.warehouse_cap, lot["qty"])
	t.assert_close("buying turns cash into stock at cost", before, Merchant.profit(house))
	t.assert_close("warehouse goods are conserved", 0.0, w7.conservation_residual(), 1e-6)
	house["capital"] = w7.standing_order_reserve
	house["warehouse"] = {}
	Merchant.factor_orders(w7, house)
	t.assert_close("the factor leaves the reserve alone", 0.0, Merchant.warehouse_qty(house))
	# A ship in the port loads the warehouse before it buys in the market.
	house["capital"] = 2000.0
	Merchant.factor_orders(w7, house)
	var ship: Dictionary = house["ships"][0]
	ship["loc"] = "danzig"
	ship["dest"] = ""
	var stock_before: float = grain["stock"]
	var cash_before: float = house["capital"]
	var held: float = Merchant.warehouse_lot(house, "danzig", "grain")["cost"]
	w7.depart(house, ship, "grain", "bergen", w7.warehouse_cap)
	t.assert_close("a full warehouse load leaves the market untouched", stock_before, grain["stock"])
	t.assert_close("and costs only the voyage", cash_before - w7.voyage_cost_per_week * w7.weeks_between["danzig"]["bergen"],
		house["capital"])
	t.assert_close("the cargo carries the warehouse cost", held + w7.voyage_cost_per_week * w7.weeks_between["danzig"]["bergen"],
		ship["cost_basis"])
	t.assert_close("the warehouse is emptied", 0.0, Merchant.warehouse_qty(house))
	var w8 = _world(5, true)
	w8.merchants[0]["factors"] = ["danzig", "novgorod"]
	w8.run(300)
	t.assert_close("goods conserved over 300 weeks with factors buying", 0.0, w8.conservation_residual(), 1e-6)
	t.assert_true("the factors did buy", w8.merchants[0]["warehouse_bought"] > 0.0)

	# Winter: nobody departs during the lay-up.
	var w3 = _world(2, false)
	w3.run(World.WINTER_START_WEEK + 3)   # into winter, past every voyage begun before it
	var departures_in_winter: int = 0
	var at_sea_before: int = _at_sea(w3)
	w3.run(5)
	for m in w3.merchants:
		for s in m["ships"]:
			if s["dest"] != "" and int(s["eta"]) - w3.weeks_between[s["origin"]][s["dest"]] >= World.WINTER_START_WEEK:
				departures_in_winter += 1
	t.assert_eq("no departures in winter", 0, departures_in_winter)
	t.assert_true("fleet at sea does not grow in winter", _at_sea(w3) <= at_sea_before)

	# Port closure: a closed port receives no sales.
	var w4 = _world(3, false)
	w4.events.start(w4, {"kind": "war_closure", "weeks": 30}, "bergen")
	w4.run(30)
	var into_bergen: int = w4.ledger.filter(func(r): return r["key"].contains(">bergen:")).size()
	t.assert_eq("no voyages complete into a closed port", 0, into_bergen)
	return t.end()


func _at_sea(w) -> int:
	var n: int = 0
	for m in w.merchants:
		for s in m["ships"]:
			if s["dest"] != "":
				n += 1
	return n
