extends RefCounted

# Merchant houses and their AI. The player's house will use the same rules; only the
# decision-maker differs. Strategies:
#   greedy      - best cargo per week on price news that is as old as the travel time home
#   diversified - greedy, but counts its own ships already bound for a port
#   oracle      - greedy with live prices everywhere (the value-of-information benchmark)
#   specialist  - finds one round trip at the start and repeats it forever
#   player      - each ship sails on the order left on it, or as greedy if ship["auto"]

const Market = preload("res://scripts/sim/market.gd")
const House = preload("res://scripts/sim/house.gd")

const IDLE_WEEKS_BEFORE_HOMING: int = 3


static func make(id: String, strategy: String, home: String, ships: int, capital: float) -> Dictionary:
	var fleet: Array = []
	for i in ships:
		fleet.append(new_ship(home))
	# warehouse: city -> good -> {"qty", "cost"}, goods a factor bought on standing orders.
	return {"id": id, "strategy": strategy, "home": home, "capital": capital,
		"start_capital": capital, "ships": fleet, "factors": [], "warehouse": {}, "warehouse_bought": 0.0}


static func new_ship(loc: String) -> Dictionary:
	return {"loc": loc, "dest": "", "eta": 0, "cargo_good": "", "cargo_qty": 0.0,
		"cost_basis": 0.0, "origin": loc, "lost": false, "idle": 0, "route": [], "leg": 0}


# Called for a docked ship each week: choose and launch a voyage, or wait.
static func act(world, m: Dictionary, ship: Dictionary) -> void:
	var here: String = ship["loc"]
	if House.on_levy(ship) or world.is_winter() or world.closed_to(m, here, true):
		return
	if m["strategy"] == "specialist":
		_act_specialist(world, m, ship)
		return
	if m["strategy"] == "player" and not ship.get("auto", false):
		_act_order(world, m, ship)
		return
	var best: Dictionary = best_voyage(world, m, here)
	if not best.is_empty():
		world.depart(m, ship, best["good"], best["dest"], best["qty"], best)
		return
	ship["idle"] = int(ship["idle"]) + 1
	if here != m["home"] and int(ship["idle"]) >= IDLE_WEEKS_BEFORE_HOMING and not world.closed_to(m, m["home"]):
		world.depart(m, ship, "", m["home"], 0.0)


# The player's house: a docked ship sails on the order left on it ({"good", "dest", "qty"}; good ""
# = sail empty), inside the week's normal rotation, so it buys at that week's prices like any
# rival. The order waits while the destination is closed or nothing can be bought.
static func _act_order(world, m: Dictionary, ship: Dictionary) -> void:
	var o: Dictionary = ship.get("order", {})
	if o.is_empty() or world.closed_to(m, o["dest"]):
		return
	if not order_check(world, m, ship, o["good"], o["dest"], o["qty"])["ok"]:
		return
	var qty: float = 0.0
	if o["good"] != "":
		qty = affordable_qty(world, m, ship["loc"], o["good"], o["dest"], o["qty"])
		if qty <= 0.0:
			return
	ship.erase("order")
	world.depart(m, ship, o["good"], o["dest"], qty)


# Whether an order can stand at all. Closures and the lay-up are not checked here: they pass,
# and the order waits for them.
static func order_check(world, _m: Dictionary, ship: Dictionary, good: String, dest: String, qty: float) -> Dictionary:
	var here: String = ship["loc"]
	if House.on_levy(ship):
		return {"ok": false, "reason": "She is away, and takes no orders from you."}
	if ship["dest"] != "":
		return {"ok": false, "reason": "The ship is at sea."}
	if dest == here or not world.city_ids.has(dest):
		return {"ok": false, "reason": "Choose another port."}
	if good == "":
		return {"ok": true, "reason": ""}
	if not world.markets[here].has(good):
		return {"ok": false, "reason": "That is not traded here."}
	if not world.markets[dest].has(good):
		return {"ok": false, "reason": "No one buys that there."}
	if qty < world.chunk or qty > world.ship_capacity + 1e-9 or absf(fmod(qty + 1e-9, world.chunk)) > 1e-6:
		return {"ok": false, "reason": "Load %d to %d, in lots of %d." % [int(world.chunk), int(world.ship_capacity), int(world.chunk)]}
	return {"ok": true, "reason": ""}


# How much of a `limit`-unit order the house can load here now: its own warehouse first (already
# paid for), then the market lot by lot while the cash left after the voyage cost covers it.
# Mirrors the buying in world.depart.
static func affordable_qty(world, m: Dictionary, here: String, good: String, dest: String, limit: float) -> float:
	var src: Dictionary = world.markets[here][good]
	var c: float = world.chunk
	var cash: float = float(m["capital"]) - world.voyage_cost_per_week * world.weeks_between[here][dest]
	var qty: float = minf(limit, float(warehouse_lot(m, here, good)["qty"]))
	var s_src: float = src["stock"]
	while qty + c <= limit + 1e-9 and s_src >= c and cash >= Market.price_at(src, s_src) * c:
		cash -= Market.price_at(src, s_src) * c
		s_src -= c
		qty += c
	return qty if cash >= 0.0 else 0.0


# A factor (resident agent) in `city`. False if the house already has a post there.
static func hire_factor(m: Dictionary, city: String) -> bool:
	if city == m["home"] or m["factors"].has(city):
		return false
	m["factors"].append(city)
	return true


static func dismiss_factor(m: Dictionary, city: String) -> void:
	m["factors"].erase(city)


static func best_voyage(world, m: Dictionary, here: String) -> Dictionary:
	var best: Dictionary = {}
	for g in world.markets[here]:
		for dest in world.city_ids:
			if dest == here or world.closed_to(m, dest) or not world.markets[dest].has(g):
				continue
			var v: Dictionary = evaluate(world, m, here, g, dest)
			if v["qty"] > 0.0 and v["profit"] > 0.0 and (best.is_empty() or v["score"] > best["score"]):
				best = v
	return best


# Expected profit of buying `good` here and selling at `dest`, cargo sized at the margin:
# keep adding chunks while the next chunk's expected sale price beats its purchase price.
static func evaluate(world, m: Dictionary, here: String, good: String, dest: String) -> Dictionary:
	var src: Dictionary = world.markets[here][good]
	var dst: Dictionary = world.markets[dest][good]
	var weeks: int = world.weeks_between[here][dest]
	var voyage: float = world.voyage_cost_per_week * weeks
	var s_src: float = src["stock"]
	var known: float = known_price(world, m, dest, good)
	var s_dst: float = Market.stock_for_price(dst, known)
	if m["strategy"] == "diversified":
		s_dst += _own_inbound(m, dest, good)
	var cash: float = float(m["capital"]) - voyage
	var c: float = world.chunk
	var qty: float = 0.0
	var gain: float = 0.0
	# The house's own warehouse here is loaded first: already paid for, so it needs no cash and
	# does not move the local price. It is costed at what was paid, or today's price if lower.
	var lot: Dictionary = warehouse_lot(m, here, good)
	var wh: float = lot["qty"]
	var wh_unit: float = float(lot["cost"]) / maxf(wh, 1e-9)
	var keep: float = 1.0 - world.toll_for(m, dest)
	while qty + c <= world.ship_capacity and (wh >= c or s_src >= c):
		var from_wh: bool = wh >= c
		var buy: float = Market.price_at(src, s_src)
		if from_wh:
			buy = minf(buy, wh_unit)
		var sell: float = Market.price_at(dst, s_dst) * keep
		if sell <= buy or (not from_wh and cash < buy * c):
			break
		gain += (sell - buy) * c
		qty += c
		s_dst += c
		if from_wh:
			wh -= c
		else:
			s_src -= c
			cash -= buy * c
	var profit: float = gain - voyage
	return {"good": good, "dest": dest, "qty": qty, "profit": profit, "score": profit / float(weeks),
		"known_price": known}


static func known_price(world, m: Dictionary, city: String, good: String) -> float:
	if m["strategy"] == "oracle" or _has_ship_docked(m, city):
		return world.price_seen(city, good, 0)
	return world.price_as_of(city, good, world.news_week(news_lag(world, m, city)))


# Weeks a report from `city` takes to reach the house: by letter from the nearest of its home
# and its factors. A post in the city itself sees it live.
static func news_lag(world, m: Dictionary, city: String) -> int:
	var best: int = -1
	var posts: Array = [m["home"]] + m["factors"]
	if m.has("house"):
		posts += House.friend_posts(world, m)   # a friendly house shares its letters
		posts += House.intel_posts(world, m)    # a letter bought live news from a port for a while
	for post in posts:
		var lag: int = 0 if post == city else int(world.weeks_between[post][city]) + world.letter_delay
		if best < 0 or lag < best:
			best = lag
	return best


# The week the house's freshest report from `city` was written (= world.recorded_week if live).
static func news_written(world, m: Dictionary, city: String) -> int:
	if m["strategy"] == "oracle" or _has_ship_docked(m, city):
		return world.recorded_week
	return mini(world.recorded_week, world.news_week(news_lag(world, m, city)))


# Standing orders: each factor buys for the house warehouse while its own port is glutted
# (price under `standing_order_trigger` x the trailing-year mean). It acts on the live price,
# which rivals learn only by letter, and all year, so it can stock up during the lay-up.
static func factor_orders(world, m: Dictionary) -> void:
	var c: float = world.chunk
	var housed: bool = m.has("house")
	for port in m["factors"]:
		if world.closed_to(m, port) or (housed and not House.factor_buys(m, port)):
			continue
		var skim: float = House.factor_skim(m, port) if housed else 0.0
		for g in world.markets[port]:
			var mk: Dictionary = world.markets[port][g]
			if float(mk["q0"]) <= 0.0:
				continue
			var limit: float = world.standing_order_trigger * world.mean_price(port, g, world.WEEKS_PER_YEAR)
			var lot: Dictionary = warehouse_lot(m, port, g)
			while float(lot["qty"]) + c <= world.warehouse_cap and float(mk["stock"]) >= c:
				var p: float = Market.price(mk)
				if p >= limit or float(m["capital"]) - p * c < world.standing_order_reserve:
					break
				mk["stock"] = float(mk["stock"]) - c
				if skim > 0.0:
					p *= 1.0 + skim   # a disloyal factor books the goods dearer than he bought them
				m["capital"] = float(m["capital"]) - p * c
				lot["qty"] = float(lot["qty"]) + c
				lot["cost"] = float(lot["cost"]) + p * c
				m["warehouse_bought"] = float(m["warehouse_bought"]) + c
			if float(lot["qty"]) > 0.0:
				if not m["warehouse"].has(port):
					m["warehouse"][port] = {}
				m["warehouse"][port][g] = lot


# The house's stock of `good` in `city`; an empty lot if it holds none.
static func warehouse_lot(m: Dictionary, city: String, good: String) -> Dictionary:
	return m["warehouse"].get(city, {}).get(good, {"qty": 0.0, "cost": 0.0})


# Moves up to `qty` out of the warehouse at its average cost. Returns {"qty", "cost"} taken.
static func take_from_warehouse(m: Dictionary, city: String, good: String, qty: float) -> Dictionary:
	var lot: Dictionary = warehouse_lot(m, city, good)
	var taken: float = minf(qty, float(lot["qty"]))
	if taken <= 0.0:
		return {"qty": 0.0, "cost": 0.0}
	var cost: float = float(lot["cost"]) * taken / float(lot["qty"])
	lot["qty"] = float(lot["qty"]) - taken
	lot["cost"] = float(lot["cost"]) - cost
	if float(lot["qty"]) <= 1e-9:
		m["warehouse"][city].erase(good)
	return {"qty": taken, "cost": cost}


static func warehouse_value(m: Dictionary) -> float:
	var v: float = 0.0
	for city in m["warehouse"]:
		for g in m["warehouse"][city]:
			v += float(m["warehouse"][city][g]["cost"])
	return v


static func warehouse_qty(m: Dictionary) -> float:
	var q: float = 0.0
	for city in m["warehouse"]:
		for g in m["warehouse"][city]:
			q += float(m["warehouse"][city][g]["qty"])
	return q


static func _act_specialist(world, m: Dictionary, ship: Dictionary) -> void:
	var here: String = ship["loc"]
	if ship["route"].is_empty():
		var first: Dictionary = best_voyage(world, m, here)
		if first.is_empty():
			return
		var back: String = _best_return_good(world, m, first["dest"], here)
		ship["route"] = [[here, first["dest"], first["good"]], [first["dest"], here, back]]
		ship["leg"] = 0
	var leg: Array = ship["route"][ship["leg"]]
	if here != leg[0]:   # knocked off the loop (redirected): sail empty back to it
		if not world.closed[leg[0]]:
			world.depart(m, ship, "", leg[0], 0.0)
		return
	if world.closed[leg[1]]:
		return
	var qty: float = 0.0
	if leg[2] != "":
		qty = evaluate(world, m, here, leg[2], leg[1])["qty"]
	world.depart(m, ship, leg[2], leg[1], qty)
	ship["leg"] = 1 - int(ship["leg"])


# Return cargo for a fixed loop: the good with the widest known price ratio dest-over-source.
static func _best_return_good(world, m: Dictionary, from: String, to: String) -> String:
	var best: String = ""
	var best_ratio: float = 1.0
	for g in world.markets[from]:
		if not world.markets[to].has(g):
			continue
		var ratio: float = known_price(world, m, to, g) / known_price(world, m, from, g)
		if ratio > best_ratio:
			best = g
			best_ratio = ratio
	return best


static func _own_inbound(m: Dictionary, dest: String, good: String) -> float:
	var q: float = 0.0
	for s in m["ships"]:
		if s["dest"] == dest and s["cargo_good"] == good:
			q += float(s["cargo_qty"])
	return q


static func _has_ship_docked(m: Dictionary, city: String) -> bool:
	for s in m["ships"]:
		if s["dest"] == "" and s["loc"] == city and not House.on_levy(s):
			return true
	return false


# Capital gain, counting cargo at sea and goods in warehouses at what was paid for them.
static func profit(m: Dictionary) -> float:
	var at_sea: float = 0.0
	for s in m["ships"]:
		if s["dest"] != "" and not s["lost"]:
			at_sea += float(s["cost_basis"])
	return float(m["capital"]) + at_sea + warehouse_value(m) - float(m["start_capital"])
