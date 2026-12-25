extends RefCounted

# The headless trade world: markets, sea routes, merchants and their ships, one tick per week.
# Week 0 is early March 1360; ships are laid up over winter (WINTER_START_WEEK..51).

const Market = preload("res://scripts/sim/market.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")
const Events = preload("res://scripts/sim/events.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Chronicle = preload("res://scripts/sim/chronicle.gd")

const WEEKS_PER_YEAR: int = 52
const WINTER_START_WEEK: int = 39   # ~December; no departures until the year rolls over
const START_YEAR: int = 1360

# Shipping parameters (vars so scenarios can vary them).
var chunk: float = 5.0
var toll: float = 0.02
var voyage_cost_per_week: float = 15.0
var ship_capacity: float = 60.0
var winter_enabled: bool = true

# Competitive fringe: the many small Hanseatic traders who are not modelled as houses.
# Each week they ship a fraction of the gap between a market and its cheapest landed source,
# but only when the gap beats their higher costs, so houses earn inside the band and on shocks.
var fringe_enabled: bool = true
var fringe_markup: float = 1.3          # landed cost = source price x markup + freight
var fringe_freight_per_week: float = 1.0
var fringe_rate: float = 0.15           # share of the gap closed per week
var trace_fringe: bool = false          # diagnostics: log every fringe shipment to fringe_log
var fringe_log: Array = []              # {"week", "src", "dst", "good", "qty"}

# News travels by letter. A report from a port is as old as the sailing to the reader plus
# letter_delay (a letter waits for a ship). Without post_in_winter no letter moves during the
# lay-up, so in spring houses decide on prices from before it.
var letter_delay: int = 2
var post_in_winter: bool = false
var factor_wage_per_week: float = 10.0  # each factor (resident agent) a house keeps
var factor_wage_in_winter: bool = true  # false = factors are paid for the sailing season only

# Standing orders: a factor buys into the house warehouse when its port is glutted.
var standing_orders_enabled: bool = true
var standing_order_trigger: float = 0.8    # buy under this share of the trailing-year mean price
var standing_order_reserve: float = 300.0  # capital a factor leaves for the ships
var warehouse_cap: float = 60.0            # per port and good: one ship load

# The head-of-house layer (house.gd, dilemmas.gd). Off, no letter is written and no house
# ledger moves; a merchant takes part once House.setup has given it m["house"].
var house_layer_enabled: bool = false
var deck: Array = []       # the letters that can be written (data/dilemmas.json)
var pending: Array = []    # letters written and not yet answered
var shares: Array = []     # Sendeve: {"owner", "target", "share", "until"} of a house's voyage profits

# The scripted history (chronicle.gd). Chronicle.begin sets both; without it only random events come.
var campaign: bool = false
var chronicle: Dictionary = {}         # data/chronicle.json
var brought_forward: Dictionary = {}   # "kind|city" -> weeks by which a row still to come is cut short

var goods: Array = []
var city_ids: Array = []
var markets: Dictionary = {}        # city -> good -> market
var weeks_between: Dictionary = {}  # city -> city -> int
var sea_days: Dictionary = {}       # city -> city -> days along the shortest sea path
var next_hop: Dictionary = {}       # city -> city -> first port on that path
var city_info: Dictionary = {}      # city -> its cities.json row (name, map position); display only
var good_info: Dictionary = {}      # good -> its goods.json row
var history: Dictionary = {}        # city -> good -> PackedFloat64Array (price at end of each week's market step)
var merchants: Array = []
var events = Events.new()
var week: int = 0
var recorded_week: int = -1        # last week whose prices are in history (= week inside tick())

var prod_mult: Dictionary = {}
var cons_mult: Dictionary = {}
var closed: Dictionary = {}
var pirate_risk: Dictionary = {}

# One row per completed voyage: {"week", "merchant", "key", "profit", "lost"} plus diagnostics
# {"origin", "dest", "good", "qty", "cost", "revenue", "expected_profit", "known_price", "arrival_price"}.
var ledger: Array = []
var produced_total: float = 0.0
var consumed_total: float = 0.0
var lost_total: float = 0.0
var initial_goods: float = 0.0


func setup(seed_value: int, random_events: bool) -> void:
	var goods_data: Array = _load_json("res://data/goods.json")
	var base: Dictionary = {}
	for g in goods_data:
		goods.append(g["id"])
		good_info[g["id"]] = g
		base[g["id"]] = float(g["base"])
	for c in _load_json("res://data/cities.json"):
		var id: String = c["id"]
		city_ids.append(id)
		city_info[id] = c
		markets[id] = {}
		history[id] = {}
		for g in goods:
			var q0: float = float(c["produce"].get(g, 0.0))
			var c0: float = float(c["consume"].get(g, q0 * Market.LOCAL_USE))
			if q0 > 0.0 or c0 > 0.0:
				markets[id][g] = Market.make(base[g], q0, c0)
				history[id][g] = PackedFloat64Array()
	_build_travel_times(_load_json("res://data/routes.json"))
	events.setup(seed_value, random_events)
	reset_modifiers()
	initial_goods = total_goods()


func add_merchant(id: String, strategy: String, home: String, ships: int, capital: float) -> Dictionary:
	var m: Dictionary = Merchant.make(id, strategy, home, ships, capital)
	merchants.append(m)
	return m


func reset_modifiers() -> void:
	for c in city_ids:
		prod_mult[c] = {}
		cons_mult[c] = {}
		for g in markets[c]:
			prod_mult[c][g] = 1.0
			cons_mult[c][g] = 1.0
		closed[c] = false
		pirate_risk[c] = 0.0


func is_winter() -> bool:
	return winter_enabled and week % WEEKS_PER_YEAR >= WINTER_START_WEEK


func tick() -> void:
	if house_layer_enabled:
		_house_step()
	if campaign:
		Chronicle.update(self)
	events.update(self)
	for c in city_ids:
		for g in markets[c]:
			var flow: Dictionary = Market.step(markets[c][g], prod_mult[c][g], cons_mult[c][g])
			produced_total += flow["produced"]
			consumed_total += flow["consumed"]
	if fringe_enabled and not is_winter():
		_fringe_trade()
	for c in city_ids:
		for g in markets[c]:
			history[c][g].append(Market.price(markets[c][g]))
	recorded_week = week
	if factor_wage_in_winter or not is_winter():
		for m in merchants:
			m["capital"] = float(m["capital"]) - factor_wage_per_week * (House.wage_units(m) if m.has("house") else float(m["factors"].size()))
	if standing_orders_enabled:
		for m in merchants:
			Merchant.factor_orders(self, m)
	# Rotate who moves first each week so no house gets a permanent first-mover edge.
	var n: int = merchants.size()
	var fleets: Array = []
	var sales: Dictionary = {}
	if house_layer_enabled:
		for m in merchants:
			var h: Dictionary = m.get("house", {})
			fleets.append(m["ships"].duplicate())
			for order in h.get("buying", []):
				if not sales.has(order["from"]):
					sales[order["from"]] = []
				sales[order["from"]].append([m, order])
	for i in n:
		var merchant_index: int = (week + i) % n
		var m: Dictionary = merchants[merchant_index]
		var layered: bool = m.has("house")
		var buyers: Array = sales.get(m["id"], [])
		var ships: Array = fleets[merchant_index] if house_layer_enabled else m["ships"]
		for ship in ships:
			if ship["dest"] != "" and int(ship["eta"]) <= week:
				_arrive(m, ship)
				if ship["dest"] == "" and (not buyers.is_empty() or (layered
					and (not m["house"]["selling"].is_empty() or not m["house"]["deserting"].is_empty()))):
					var index: int = m["ships"].find_custom(func(hull): return is_same(hull, ship))
					if (layered and House.hand_over_on_landing(m, index)) or House.deliver_on_landing(self, m, index, buyers):
						continue
			if ship["dest"] == "":
				if layered:
					House.claim_levy(self, m, ship)
				Merchant.act(self, m, ship)
	week += 1
	if house_layer_enabled:
		for m in merchants:
			if m.has("house"):
				House.turn_of_year(self, m)


# The house layer's week: ledgers first (loans, bans, the lay-up), then any new letter. The rivals
# (rivals.gd) answer theirs at once by their temper, and hold their councils in the lay-up.
func _house_step() -> void:
	if deck.is_empty():
		deck = Dilemmas.load_deck()
	shares = shares.filter(func(s): return int(s["until"]) > week)
	for m in merchants:
		if m.has("house"):
			House.weekly(self, m)
	Dilemmas.update(self)
	for m in merchants:
		if m.has("temper"):
			Dilemmas.answer_all(self, m, m["temper"])
			Dilemmas.council(self, m, m["temper"])


# Whether `city` is shut to this house: closed by war, unless the house runs the embargo or
# holds a safe-conduct, or shut to it alone by Verhansung. A ship inside may leave a port
# that is only banned to it.
func closed_to(m: Dictionary, city: String, leaving: bool = false) -> bool:
	if m.has("house"):
		if not leaving and House.banned(self, m, city):
			return true
		if House.exempt(self, m, city, leaving):
			return false
	return closed[city]


# The toll this house pays on a sale in `city`.
func toll_for(m: Dictionary, city: String) -> float:
	return toll * House.toll_mult(self, m, city) if m.has("house") else toll


func merchant_by_id(id: String) -> Dictionary:
	for m in merchants:
		if m["id"] == id:
			return m
	return {}


func add_ship(m: Dictionary, loc: String) -> Dictionary:
	var ship: Dictionary = Merchant.new_ship(loc)
	ship["auto"] = true
	m["ships"].append(ship)
	return ship


func run(weeks: int) -> void:
	for i in weeks:
		tick()


# Price of a good in a city as it stood `lag` weeks ago (lag 0 = live).
func price_seen(city: String, good: String, lag: int) -> float:
	var h: PackedFloat64Array = history[city][good]
	if lag <= 0 or h.is_empty():
		return Market.price(markets[city][good])
	return h[maxi(0, h.size() - 1 - lag)]


# Price at a given week index (the week it was written); the current week or later = live.
func price_as_of(city: String, good: String, written: int) -> float:
	var h: PackedFloat64Array = history[city][good]
	if written >= recorded_week or h.is_empty():
		return Market.price(markets[city][good])
	return h[clampi(written, 0, h.size() - 1)]


# Mean recorded price over the last `weeks` weeks (fewer early on).
func mean_price(city: String, good: String, weeks: int) -> float:
	var h: PackedFloat64Array = history[city][good]
	var n: int = mini(weeks, h.size())
	if n == 0:
		return Market.price(markets[city][good])
	var s: float = 0.0
	for i in range(h.size() - n, h.size()):
		s += h[i]
	return s / float(n)


# Week in which the freshest letter now arriving was written, for a `lag`-week post. Without
# post_in_winter a letter whose passage touches the lay-up waits for the next spring.
func news_week(lag: int) -> int:
	var o: int = recorded_week - lag
	if lag <= 0 or post_in_winter or not winter_enabled:
		return o
	var moved: bool = true
	while moved:
		moved = false
		for i in range(o, o + lag):
			if posmod(i, WEEKS_PER_YEAR) >= WINTER_START_WEEK:
				o = int(floor(float(i) / WEEKS_PER_YEAR)) * WEEKS_PER_YEAR + WINTER_START_WEEK - lag
				moved = true
				break
	return o


# `plan` is the merchant's evaluate() result, kept on the ship for the voyage ledger only.
func depart(m: Dictionary, ship: Dictionary, good: String, dest: String, qty: float, plan: Dictionary = {}) -> void:
	var from: String = ship["loc"]
	var weeks: int = weeks_between[from][dest]
	var cost: float = voyage_cost_per_week * weeks
	var from_warehouse: float = 0.0   # cost of goods loaded from the house's own warehouse
	if good != "" and qty > 0.0:
		var mk: Dictionary = markets[from][good]
		var own: Dictionary = Merchant.take_from_warehouse(m, from, good, qty)
		from_warehouse = own["cost"]
		var bought: float = own["qty"]
		while bought + chunk <= qty + 1e-9 and float(mk["stock"]) >= chunk:
			cost += Market.price(mk) * chunk
			mk["stock"] = float(mk["stock"]) - chunk
			bought += chunk
		qty = bought
	m["capital"] = float(m["capital"]) - cost
	ship["cargo_good"] = good if qty > 0.0 else ""
	ship["cargo_qty"] = qty
	ship["cost_basis"] = cost + from_warehouse
	ship["expected_profit"] = float(plan.get("profit", NAN))
	ship["known_price"] = float(plan.get("known_price", NAN))
	ship["origin"] = from
	ship["leg_from"] = from       # leg_from and departed are for the map only
	ship["departed"] = week
	ship["dest"] = dest
	ship["eta"] = week + weeks
	var risk: float = maxf(pirate_risk[from], pirate_risk[dest])
	if m.has("house"):
		risk = House.voyage_risk(self, m, m["ships"].find(ship), from, dest)
	ship["lost"] = qty > 0.0 and events.roll_loss(risk,
		"%d|%s|%d|%s|%s" % [week, m["id"], m["ships"].find(ship), from, dest])
	ship["idle"] = 0


func _arrive(m: Dictionary, ship: Dictionary) -> void:
	var dest: String = ship["dest"]
	if closed_to(m, dest):
		var alt: String = _nearest_open(m, dest)
		if alt != "":
			var extra: int = weeks_between[dest][alt]
			m["capital"] = float(m["capital"]) - voyage_cost_per_week * extra
			ship["cost_basis"] = float(ship["cost_basis"]) + voyage_cost_per_week * extra
			ship["leg_from"] = dest
			ship["departed"] = week
			ship["dest"] = alt
			ship["eta"] = week + extra
			return
	ship["loc"] = dest
	ship["dest"] = ""
	var good: String = ship["cargo_good"]
	var qty: float = ship["cargo_qty"]
	var revenue: float = 0.0
	var arrival_price: float = NAN
	if good != "" and markets[dest].has(good):
		arrival_price = Market.price(markets[dest][good])
	if ship["lost"]:
		lost_total += qty
	elif good != "" and markets[dest].has(good):
		var mk: Dictionary = markets[dest][good]
		var keep: float = 1.0 - toll_for(m, dest)
		var sold: float = 0.0
		while sold < qty - 1e-9:
			var lot: float = minf(chunk, qty - sold)
			revenue += Market.price(mk) * lot * keep
			mk["stock"] = float(mk["stock"]) + lot
			sold += lot
	elif good != "":
		lost_total += qty   # no market for it here; dumped (merchants never plan this)
	m["capital"] = float(m["capital"]) + revenue
	var profit: float = revenue - float(ship["cost_basis"])
	if m.has("house"):
		var index: int = m["ships"].find(ship)
		var cut: float = House.captain_cut(m, index) * maxf(profit, 0.0)
		m["capital"] = float(m["capital"]) - cut
		profit -= cut
		if closed[dest]:
			House.on_run_landing(self, m, dest, index, revenue)
	for s in shares:
		if s["target"] == m["id"]:
			var amount: float = float(s["share"]) * profit
			_pay_share(m, merchant_by_id(s["owner"]), amount)
			if s.has("pending_earnings"):
				s["pending_earnings"] += amount
	var key: String = "%s>%s:%s" % [ship["origin"], dest, good if good != "" else "empty"]
	ledger.append({"week": week, "merchant": m["id"], "key": key,
		"profit": profit, "lost": ship["lost"],
		"origin": ship["origin"], "dest": dest, "good": good, "qty": qty, "cost": ship["cost_basis"],
		"revenue": revenue, "expected_profit": ship.get("expected_profit", NAN),
		"known_price": ship.get("known_price", NAN), "arrival_price": arrival_price})
	ship["cargo_good"] = ""
	ship["cargo_qty"] = 0.0
	ship["cost_basis"] = 0.0
	ship["lost"] = false


# Moves goods directly between stocks (no transit), so conservation is unaffected.
func _fringe_trade() -> void:
	for g in goods:
		for d in city_ids:
			if closed[d] or not markets[d].has(g):
				continue
			var dst: Dictionary = markets[d][g]
			var src_id: String = ""
			var landed: float = Market.price(dst)
			for s in city_ids:
				if s == d or closed[s] or not markets[s].has(g):
					continue
				var cost: float = Market.price(markets[s][g]) * fringe_markup + fringe_freight_per_week * weeks_between[s][d]
				if cost < landed:
					landed = cost
					src_id = s
			if src_id == "":
				continue
			var src: Dictionary = markets[src_id][g]
			var gap: float = Market.stock_for_price(dst, landed) - float(dst["stock"])
			var q: float = minf(fringe_rate * gap, 0.25 * float(src["stock"]))
			if q > 0.0:
				src["stock"] = float(src["stock"]) - q
				dst["stock"] = float(dst["stock"]) + q
				if trace_fringe:
					fringe_log.append({"week": week, "src": src_id, "dst": d, "good": g, "qty": q})


# A Sendeve share of one voyage's gain or loss passes from the house that sailed to its partner.
func _pay_share(m: Dictionary, owner: Dictionary, amount: float) -> void:
	if owner.is_empty():
		return
	for pair in [[m, -amount], [owner, amount]]:
		House.credit(pair[0], pair[1])


func _nearest_open(m: Dictionary, from: String) -> String:
	var best: String = ""
	for c in city_ids:
		if c != from and not closed_to(m, c) and (best == "" or weeks_between[from][c] < weeks_between[from][best]):
			best = c
	return best


func _build_travel_times(routes: Array) -> void:
	var days: Dictionary = {}
	for a in city_ids:
		days[a] = {}
		next_hop[a] = {}
		for b in city_ids:
			days[a][b] = 0.0 if a == b else INF
	for r in routes:
		days[r[0]][r[1]] = float(r[2])
		days[r[1]][r[0]] = float(r[2])
		next_hop[r[0]][r[1]] = r[1]
		next_hop[r[1]][r[0]] = r[0]
	for k in city_ids:
		for a in city_ids:
			for b in city_ids:
				if days[a][k] + days[k][b] < days[a][b]:
					days[a][b] = days[a][k] + days[k][b]
					next_hop[a][b] = next_hop[a][k]
	sea_days = days
	for a in city_ids:
		weeks_between[a] = {}
		for b in city_ids:
			weeks_between[a][b] = 0 if a == b else maxi(1, ceili(days[a][b] / 7.0))


# Ports along the shortest sea path, both ends included.
func path_between(a: String, b: String) -> Array:
	var path: Array = [a]
	while a != b:
		a = next_hop[a][b]
		path.append(a)
	return path


func total_goods() -> float:
	var total: float = 0.0
	for c in city_ids:
		for g in markets[c]:
			total += float(markets[c][g]["stock"])
	for m in merchants:
		for ship in m["ships"]:
			total += float(ship["cargo_qty"])
		total += Merchant.warehouse_qty(m)
	return total


# Goods are neither created nor destroyed outside production, consumption and losses.
func conservation_residual() -> float:
	return total_goods() - (initial_goods + produced_total - consumed_total - lost_total)


func state_signature() -> String:
	var parts: PackedStringArray = PackedStringArray()
	for c in city_ids:
		for g in markets[c]:
			parts.append("%.9f" % float(markets[c][g]["stock"]))
	for m in merchants:
		parts.append("%.9f" % float(m["capital"]))
		parts.append("%.9f" % Merchant.warehouse_qty(m))
	return ",".join(parts)


func _load_json(path: String) -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string(path))
