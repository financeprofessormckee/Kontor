extends RefCounted

# What the map UI shows, computed from the world with no nodes, so the unit suite can test it
# headless. Everything is seen through one house `m`: its prices and its news of events are as
# old as its letters.

const Market = preload("res://scripts/sim/market.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Campaign = preload("res://scripts/sim/campaign.gd")
const Chronicle = preload("res://scripts/sim/chronicle.gd")

const MONTHS: Array = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
const EVENT_TEXT: Dictionary = {
	"harvest_failure": "Harvest fails in %s",
	"herring_failure": "The herring leave %s",
	"plague": "Plague in %s",
	"pirates": "Pirates off %s",
	"war_closure": "War closes %s",
}

# A price against the port's usual one. VERY_CHEAP is the factor's standing-order trigger.
const USUAL_MIN_WEEKS: int = 8
const VERY_CHEAP: float = 0.80
const CHEAP: float = 0.92
const DEAR: float = 1.08
const VERY_DEAR: float = 1.25
const TREND_WEEKS: int = 4
const TREND_BAND: float = 0.05
const RIVAL_NEWS_LINES: int = 3   # the other houses' latest troubles, in the house panel
const DEPTH_DROP: float = 0.10   # a market "takes" what can be sold before its price falls this far


# Week 0 is early March of START_YEAR.
static func date_of(world, week: int) -> Dictionary:
	var in_year: int = posmod(week, world.WEEKS_PER_YEAR)
	var month: int = 2 + int(in_year * 7 / 30.44)
	var year: int = world.START_YEAR + int(floor(float(week) / world.WEEKS_PER_YEAR)) + (1 if month >= 12 else 0)
	return {"week": in_year + 1, "month": MONTHS[month % 12], "year": year}


static func date_label(world, week: int) -> String:
	var d: Dictionary = date_of(world, week)
	return "%s %d, week %d" % [d["month"], d["year"], d["week"]]


# The act the campaign is in: {"index", "title", "text"}; {} in a world without the chronicle.
static func act_of(world) -> Dictionary:
	var i: int = Chronicle.act_index(world)
	if i < 0:
		return {}
	var act: Dictionary = world.chronicle["acts"][i]
	return {"index": i, "title": act["title"], "text": act["text"]}


# The page shown as an act opens.
static func act_text(world) -> String:
	var act: Dictionary = act_of(world)
	return "[font_size=22][b]%s[/b][/font_size]\n[color=#9fb0c0]%s[/color]\n\n%s" % [act["title"], date_label(world, world.week), act["text"]]


static func season_label(world) -> String:
	if not world.is_winter():
		var left: int = world.WINTER_START_WEEK - world.week % world.WEEKS_PER_YEAR
		return "Sailing season (%d wk left)" % left if world.winter_enabled else "Sailing season"
	return "Winter lay-up (%d wk)" %(world.WEEKS_PER_YEAR - world.week % world.WEEKS_PER_YEAR)


static func city_name(world, city: String) -> String:
	return world.city_info[city]["name"]


static func good_name(world, good: String) -> String:
	return world.good_info[good]["name"]


# The week the house's freshest report from `city` was written (= world.recorded_week if live).
static func news_written(world, m: Dictionary, city: String) -> int:
	return Merchant.news_written(world, m, city)


# Age in weeks of the house's news from `city`; 0 = live.
static func news_age(world, m: Dictionary, city: String) -> int:
	if world.recorded_week < 0:
		return 0
	return world.recorded_week - news_written(world, m, city)


static func age_label(age: int) -> String:
	return "live" if age <= 0 else "%d wk old" % age


# How many weeks of `city`'s price history the house's letters have delivered: it knows
# world.history[city][good][0 .. n-1].
static func known_weeks(world, m: Dictionary, city: String, good: String) -> int:
	return clampi(news_written(world, m, city) + 1, 0, world.history[city][good].size())


# What the house has seen this good fetch here over the last year of its letters; NAN until it
# has USUAL_MIN_WEEKS of them. (Not world.mean_price, which reads weeks no letter has brought.)
static func usual_price(world, m: Dictionary, city: String, good: String) -> float:
	var h: PackedFloat64Array = world.history[city][good]
	var n: int = known_weeks(world, m, city, good)
	if n < USUAL_MIN_WEEKS:
		return NAN
	var first: int = maxi(0, n - world.WEEKS_PER_YEAR)
	var s: float = 0.0
	for i in range(first, n):
		s += h[i]
	return s / float(n - first)


# A word for a price against the port's usual one; "" when there is no record yet.
static func price_verdict(known: float, usual: float) -> String:
	if is_nan(usual) or usual <= 0.0:
		return ""
	var r: float = known / usual
	if r <= VERY_CHEAP:
		return "very cheap"
	if r <= CHEAP:
		return "cheap"
	if r >= VERY_DEAR:
		return "very dear"
	if r >= DEAR:
		return "dear"
	return "usual"


# +1 rising, -1 falling, 0 steady: the known price against the one TREND_WEEKS letters earlier.
static func price_trend(world, m: Dictionary, city: String, good: String) -> int:
	var n: int = known_weeks(world, m, city, good)
	if n <= TREND_WEEKS:
		return 0
	var before: float = world.history[city][good][n - 1 - TREND_WEEKS]
	var r: float = Merchant.known_price(world, m, city, good) / maxf(before, 1e-9)
	return 1 if r >= 1.0 + TREND_BAND else (-1 if r <= 1.0 - TREND_BAND else 0)


# How far this price has typically moved in `horizon` weeks, as a share (0.12 = 12%), from the
# house's own letters; NAN with too few. This is what old news costs.
static func typical_move(world, m: Dictionary, city: String, good: String, horizon: int) -> float:
	var h: PackedFloat64Array = world.history[city][good]
	var n: int = known_weeks(world, m, city, good)
	if horizon <= 0 or n - horizon < USUAL_MIN_WEEKS:
		return NAN
	var s: float = 0.0
	for i in range(horizon, n):
		s += absf(h[i] / maxf(h[i - horizon], 1e-9) - 1.0)
	return s / float(n - horizon)


# What one unit bought at `from` gains if sold at `city`, on the prices the house knows, after
# the toll and before the cargo's own market impact. NAN unless both ports trade the good.
static func unit_gain(world, m: Dictionary, from: String, city: String, good: String) -> float:
	if from == "" or not world.markets[from].has(good) or not world.markets[city].has(good):
		return NAN
	return Merchant.known_price(world, m, city, good) * (1.0 - world.toll_for(m, city)) - Merchant.known_price(world, m, from, good)


# How many units the house reckons can be sold in `city` before the price it knows falls by
# `drop` (buying lifts it about as fast). Stock is read off the known price, as the AI does.
static func market_takes(world, m: Dictionary, city: String, good: String, drop: float = DEPTH_DROP) -> float:
	var mk: Dictionary = world.markets[city][good]
	return Market.stock_for_price(mk, Merchant.known_price(world, m, city, good)) * (pow(1.0 - drop, -1.0 / Market.EPS) - 1.0)


# The load a full purse would carry from `from` to `city` on the prices the house knows: lots
# are added while the next one sells for more than it costs, each moving both prices. `profit`
# is after the toll and the voyage. Cash and the warehouse are left to the order quote.
# {"qty", "profit"}; qty 0 when not even the first lot pays or a port does not trade the good.
static func best_load(world, m: Dictionary, from: String, city: String, good: String) -> Dictionary:
	var out: Dictionary = {"qty": 0.0, "profit": 0.0}
	if from == "" or from == city or not world.markets[from].has(good) or not world.markets[city].has(good):
		return out
	var src: Dictionary = world.markets[from][good]
	var dst: Dictionary = world.markets[city][good]
	var c: float = world.chunk
	var s_src: float = Market.stock_for_price(src, Merchant.known_price(world, m, from, good))
	var s_dst: float = Market.stock_for_price(dst, Merchant.known_price(world, m, city, good))
	var gain: float = 0.0
	while out["qty"] + c <= world.ship_capacity and s_src >= c:
		var buy: float = Market.price_at(src, s_src)
		var sell: float = Market.price_at(dst, s_dst) * (1.0 - world.toll_for(m, city))
		if sell <= buy:
			break
		gain += (sell - buy) * c
		out["qty"] += c
		s_src -= c
		s_dst += c
	if out["qty"] > 0.0:
		out["profit"] = gain - world.voyage_cost_per_week * world.weeks_between[from][city]
	return out


# One row per good traded in `city`, in goods.json order. `gain` is against buying at `from`.
static func price_board(world, m: Dictionary, city: String, from: String = "") -> Array:
	var rows: Array = []
	var age: int = news_age(world, m, city)
	for g in world.goods:
		if not world.markets[city].has(g):
			continue
		var mk: Dictionary = world.markets[city][g]
		var known: float = Merchant.known_price(world, m, city, g)
		var usual: float = usual_price(world, m, city, g)
		rows.append({"good": g, "name": good_name(world, g), "known": known, "age": age,
			"base": float(mk["base"]), "ratio": known / float(mk["base"]),
			"usual": usual, "verdict": price_verdict(known, usual), "trend": price_trend(world, m, city, g),
			"gain": unit_gain(world, m, from, city, g), "load": best_load(world, m, from, city, g),
			"takes": market_takes(world, m, city, g),
			"produces": float(mk["q0"]) > 0.0,
			"warehouse": float(Merchant.warehouse_lot(m, city, g)["qty"])})
	return rows


# For colouring the map by one good: city -> {"known", "ratio", "age", "gain"}; ports with no
# market are absent. `gain` is against buying at `from` (NAN if it is not sold there).
static func price_tint(world, m: Dictionary, good: String, from: String = "") -> Dictionary:
	var out: Dictionary = {}
	for c in world.city_ids:
		if world.markets[c].has(good):
			var known: float = Merchant.known_price(world, m, c, good)
			out[c] = {"known": known, "ratio": known / float(world.markets[c][good]["base"]),
				"age": news_age(world, m, c), "gain": unit_gain(world, m, from, c, good)}
	return out


# The price ledger: one row per port, every good it trades, compared with buying at `from`.
# cells: good -> {"known", "gain", "load", "verdict", "trend", "produces"}.
static func ledger(world, m: Dictionary, from: String) -> Array:
	var rows: Array = []
	for c in world.city_ids:
		var cells: Dictionary = {}
		for r in price_board(world, m, c, from):
			cells[r["good"]] = {"known": r["known"], "gain": r["gain"], "load": r["load"], "verdict": r["verdict"],
				"trend": r["trend"], "produces": r["produces"]}
		rows.append({"city": c, "name": city_name(world, c), "age": news_age(world, m, c),
			"weeks_from": 0 if c == from else int(world.weeks_between[from][c]), "cells": cells})
	return rows


# One row per ship. A cog on levy is neither docked nor bound for a port of the house's choosing.
# `weeks_left` counts End Week presses until it lands (the tick that lands a
# ship is the one that starts with world.week == eta).
static func ship_rows(world, m: Dictionary) -> Array:
	var rows: Array = []
	for i in m["ships"].size():
		var s: Dictionary = m["ships"][i]
		var levied: bool = House.on_levy(s)
		var docked: bool = s["dest"] == "" and not levied
		var row: Dictionary = {"index": i, "docked": docked, "loc": s["loc"], "dest": s["dest"],
			"good": s["cargo_good"], "qty": float(s["cargo_qty"]), "cost_basis": float(s["cost_basis"]),
			"weeks_left": 0 if docked else maxi(1, int(s["levy_until"] if levied else s["eta"]) - world.week + 1)}
		var text: String = "Cog %d: " % (i + 1)
		if levied:
			text += "out of the trade, due home in %d wk" % row["weeks_left"]
		elif docked:
			text += "in %s" % city_name(world, s["loc"])
			if m["strategy"] == "player":
				text += ", " + order_label(world, s)
		else:
			var cargo: String = "empty" if s["cargo_good"] == "" else "%d %s" % [int(s["cargo_qty"]), good_name(world, s["cargo_good"]).to_lower()]
			text += "%s > %s, %s, lands in %d wk" % [city_name(world, s.get("leg_from", s["origin"])),
				city_name(world, s["dest"]), cargo, row["weeks_left"]]
		row["text"] = text
		rows.append(row)
	return rows


static func order_label(world, ship: Dictionary) -> String:
	if ship.get("auto", false):
		return "trading on its own"
	var o: Dictionary = ship.get("order", {})
	if o.is_empty():
		return "awaiting orders"
	if o["good"] == "":
		return "ordered empty to %s" % city_name(world, o["dest"])
	return "ordered: up to %d %s to %s" % [int(o["qty"]), good_name(world, o["good"]).to_lower(), city_name(world, o["dest"])]


# What an order looks like from the counting house today: buying `qty` here at today's prices
# (the house's warehouse first, at what it paid) and selling at the price last heard from `dest`,
# both with the cargo's own market impact. The ship sails next week, so this is an estimate.
static func quote(world, m: Dictionary, here: String, good: String, dest: String, qty: float) -> Dictionary:
	var weeks: int = world.weeks_between[here][dest]
	var voyage: float = world.voyage_cost_per_week * weeks
	# The ship loads in the tick after the order, so news is a week older again on landing.
	var out: Dictionary = {"weeks": weeks, "voyage_cost": voyage, "qty": 0.0, "cost": 0.0, "revenue": 0.0,
		"profit": -voyage, "known": NAN, "age": news_age(world, m, dest), "suggested": 0.0,
		"here_price": NAN, "buy_avg": NAN, "sell_avg": NAN, "per_week": -voyage / float(weeks),
		"age_on_arrival": news_age(world, m, dest) + weeks + 1, "typical_move": NAN}
	if good == "" or not world.markets[here].has(good) or not world.markets[dest].has(good):
		return out
	out["here_price"] = Market.price(world.markets[here][good])
	out["typical_move"] = typical_move(world, m, dest, good, out["age_on_arrival"])
	var src: Dictionary = world.markets[here][good]
	var dst: Dictionary = world.markets[dest][good]
	var c: float = world.chunk
	out["known"] = Merchant.known_price(world, m, dest, good)
	out["suggested"] = Merchant.evaluate(world, m, here, good, dest)["qty"]
	out["qty"] = Merchant.affordable_qty(world, m, here, good, dest, qty)
	var lot: Dictionary = Merchant.warehouse_lot(m, here, good)
	var wh: float = lot["qty"]
	var wh_unit: float = float(lot["cost"]) / maxf(wh, 1e-9)
	var s_src: float = src["stock"]
	var s_dst: float = Market.stock_for_price(dst, out["known"])
	var done: float = 0.0
	while done + c <= float(out["qty"]) + 1e-9:
		if wh >= c:
			out["cost"] += wh_unit * c
			wh -= c
		else:
			out["cost"] += Market.price_at(src, s_src) * c
			s_src -= c
		out["revenue"] += Market.price_at(dst, s_dst) * c * (1.0 - world.toll_for(m, dest))
		s_dst += c
		done += c
	out["profit"] = float(out["revenue"]) - float(out["cost"]) - voyage
	out["per_week"] = float(out["profit"]) / float(weeks)
	if done > 0.0:
		out["buy_avg"] = float(out["cost"]) / done
		out["sell_avg"] = float(out["revenue"]) / done
	return out


# Map position (the 0..1 space of cities.json "pos") of a ship: its port if docked, otherwise
# along the sea route, by the share of the passage done.
static func ship_pos(world, ship: Dictionary) -> Vector2:
	if ship["dest"] == "":
		return city_pos(world, ship["loc"])
	var from: String = ship.get("leg_from", ship["origin"])
	var span: float = maxf(1.0, float(int(ship["eta"]) - int(ship.get("departed", world.week))))
	var done: float = clampf((float(world.week - int(ship.get("departed", world.week))) - 0.5) / span, 0.0, 1.0)
	var path: Array = world.path_between(from, ship["dest"])
	var target: float = done * float(world.sea_days[from][ship["dest"]])
	for i in range(1, path.size()):
		var leg: float = world.sea_days[path[i - 1]][path[i]]
		if target <= leg or i == path.size() - 1:
			return city_pos(world, path[i - 1]).lerp(city_pos(world, path[i]), clampf(target / maxf(leg, 1e-9), 0.0, 1.0))
		target -= leg
	return city_pos(world, from)


static func city_pos(world, city: String) -> Vector2:
	var p: Array = world.city_info[city].get("pos", [0.5, 0.5])
	return Vector2(float(p[0]), float(p[1]))


static func event_text(world, kind: String, city: String) -> String:
	var news: Dictionary = world.chronicle.get("news", {})   # the chronicle's narrative kinds
	return news[kind] if news.has(kind) else EVENT_TEXT[kind] % city_name(world, city)


# Events the house has heard of, newest first: an event shows once a letter written after it
# began has arrived. `active` is whether it is still running (the house knows how such things last).
static func known_events(world, m: Dictionary) -> Array:
	var out: Array = []
	for e in world.events.history:
		if int(e["week"]) <= news_written(world, m, e["city"]):
			out.append({"kind": e["kind"], "city": e["city"], "week": e["week"], "until": e["until"],
				"active": int(e["until"]) > world.week,
				"text": event_text(world, e["kind"], e["city"])})
	out.reverse()
	return out


# city -> {"closed", "pirates"} as far as the house knows.
static func city_marks(world, m: Dictionary) -> Dictionary:
	var marks: Dictionary = {}
	for e in known_events(world, m):
		if not e["active"]:
			continue
		var mark: Dictionary = marks.get(e["city"], {"closed": false, "pirates": false})
		mark["closed"] = mark["closed"] or e["kind"] == "war_closure"
		mark["pirates"] = mark["pirates"] or e["kind"] == "pirates"
		marks[e["city"]] = mark
	return marks


# The house's last `n` completed voyages, newest first, as text lines.
static func voyage_log(world, m: Dictionary, n: int) -> Array:
	var lines: Array = []
	for i in range(world.ledger.size() - 1, -1, -1):
		var v: Dictionary = world.ledger[i]
		if v["merchant"] != m["id"]:
			continue
		lines.append("%s: %s" % [date_label(world, v["week"]), voyage_text(world, v)])
		if lines.size() >= n:
			break
	return lines


# One completed voyage (a world.ledger row) in words.
static func voyage_text(world, v: Dictionary) -> String:
	var line: String = "%s > %s, " % [city_name(world, v["origin"]), city_name(world, v["dest"])]
	if v["good"] == "":
		return line + "empty (%+d)" % roundi(v["profit"])
	if v["lost"]:
		return line + "%d %s LOST at sea (%+d)" % [int(v["qty"]), good_name(world, v["good"]).to_lower(), roundi(v["profit"])]
	return line + "%d %s, profit %+d" % [int(v["qty"]), good_name(world, v["good"]).to_lower(), roundi(v["profit"])]


# --- The year: the player heads the house, so the weeks run until something needs him. ---

# Where the house stands in the year: "spring" (the opening week), "season" or "winter".
static func year_phase(world) -> String:
	if world.is_winter():
		return "winter"
	return "spring" if world.week % world.WEEKS_PER_YEAR == 0 else "season"


# What the button that runs the weeks says in each phase.
static func sail_label(world, m: Dictionary = {}) -> String:
	if m.has("house") and Campaign.status(world, m)["over"]:
		return "How it ended"
	match year_phase(world):
		"winter":
			return "On to spring"
		"spring":
			return "Open the season"
	return "Sail on"


static func _event_key(e: Dictionary) -> String:
	return "%d|%s|%s" % [e["week"], e["kind"], e["city"]]


# Keys of the events the house has heard of. Taken before the weeks run and handed to
# stop_reasons, which reports whatever has been heard since.
static func heard_keys(world, m: Dictionary) -> Array:
	var keys: Array = []
	for e in known_events(world, m):
		keys.append(_event_key(e))
	return keys


# Why the weeks stop and the head of the house is wanted, as lines; [] means sail on. The
# lay-up and the spring opening always stop. In the sailing season so do a ship with neither
# orders nor leave to trade, and news of an event. News that comes in the lay-up waits for
# the spring. A house with the house layer also stops for a letter that wants an answer and
# for what has befallen it since its log held `log_seen` lines (-1: nothing new).
static func stop_reasons(world, m: Dictionary, heard: Array, log_seen: int = -1) -> Array:
	var out: Array = []
	if m.has("house"):
		for letter in Dilemmas.waiting(world, m):
			out.append("A letter: %s." % letter["title"])
		var log: Array = m["house"]["log"]
		for i in range(log.size() if log_seen < 0 else log_seen, log.size()):
			if log[i]["tell"]:
				out.append(log[i]["text"])
	var in_year: int = world.week % world.WEEKS_PER_YEAR
	if world.winter_enabled and in_year == world.WINTER_START_WEEK:
		out.append("The ships are laid up for the winter, and the year's account is drawn up.")
	if in_year == 0:
		out.append("The ice is out. Give any ship its orders by hand, then open the season.")
	if not world.is_winter():
		for i in m["ships"].size():
			var s: Dictionary = m["ships"][i]
			if _awaits_order(s):
				out.append("Cog %d lies in %s awaiting orders." % [i + 1, city_name(world, s["loc"])])
	if world.is_winter() and out.is_empty():
		return out
	for e in known_events(world, m):
		if not heard.has(_event_key(e)):
			out.append("Word arrives: %s." % e["text"])
	return out


static func _awaits_order(ship: Dictionary) -> bool:
	return ship["dest"] == "" and not House.on_levy(ship) and not ship.get("auto", false) and ship.get("order", {}).is_empty()


# Give routine news a regular dispatch during the sailing season. A letter, an idle
# hand-ordered cog, the season turning or a campaign loss still stops the weeks at once.
static func sail_stop_reasons(world, m: Dictionary, heard: Array, log_seen: int, sailed_from: int) -> Array:
	var in_year: int = world.week % world.WEEKS_PER_YEAR
	const POST_INTERVAL: int = 6
	var due: bool = not world.is_winter() and in_year % POST_INTERVAL == 0 and world.week - sailed_from >= POST_INTERVAL
	var required: bool = Campaign.status(world, m)["over"] or in_year == 0 or in_year == world.WINTER_START_WEEK
	required = required or not Dilemmas.waiting(world, m).is_empty()
	if not world.is_winter():
		required = required or m["ships"].any(_awaits_order)
	if not required and not due:
		return []
	var reasons: Array = stop_reasons(world, m, heard, log_seen)
	# A dispatch with no news lets the ships sail on.
	if reasons.is_empty() and required:
		reasons.append("The books are closed.")
	return reasons


# The house's account for the weeks [from_week, to_week): its landed voyages from the voyage
# ledger, and the change in its worth since `opening_profit` (Merchant.profit when the period
# opened). "dealings" is the coin the house layer moved (levies, gifts, fines, shares, a cog);
# "other" is what neither explains, which is the factors' wages.
static func year_reckoning(world, m: Dictionary, from_week: int, to_week: int, opening_profit: float) -> Dictionary:
	var r: Dictionary = {"year": world.START_YEAR + int(floor(float(from_week) / world.WEEKS_PER_YEAR)),
		"voyages": 0, "trade": 0.0, "lost": 0, "lost_cost": 0.0, "best": {}, "worst": {}, "by_good": []}
	var goods: Dictionary = {}
	for v in world.ledger:
		if v["merchant"] != m["id"] or int(v["week"]) < from_week or int(v["week"]) >= to_week:
			continue
		r["voyages"] += 1
		if v["lost"]:
			r["lost"] += 1
			r["lost_cost"] -= float(v["profit"])
		else:
			r["trade"] += float(v["profit"])
			if v["good"] != "":
				goods[v["good"]] = float(goods.get(v["good"], 0.0)) + float(v["profit"])
		if r["best"].is_empty() or float(v["profit"]) > float(r["best"]["profit"]):
			r["best"] = v
		if r["worst"].is_empty() or float(v["profit"]) < float(r["worst"]["profit"]):
			r["worst"] = v
	for g in goods:
		r["by_good"].append({"good": g, "name": good_name(world, g), "profit": goods[g]})
	r["by_good"].sort_custom(func(a, b): return a["profit"] > b["profit"])
	r["result"] = Merchant.profit(m) - opening_profit
	r["dealings"] = float(m["house"]["dealings"]) if m.has("house") else 0.0
	r["other"] = r["result"] - r["trade"] + r["lost_cost"] - r["dealings"]
	r["houses"] = world.merchants.size()
	r["rank"] = worth_rank(world, m)
	r["laurels"] = laurels_text(world, m) if m.has("house") else ""
	if m.has("house"):
		r["ledgers"] = House.ledger_values(m)
		r["spring"] = m["house"].get("spring_ledgers", {"coin": opening_profit})
		r["decisions"] = _account_decisions(world, m, from_week, to_week)
		r["rivals"] = rival_rows(world, m)
	return r


# Where a house stands among them all, by the worth its Coin laurel is judged on; 1 is the richest.
static func worth_rank(world, m: Dictionary) -> int:
	return Campaign.rank(world, m)


static func ordinal(n: int) -> String:
	if n % 100 >= 11 and n % 100 <= 13:
		return "%dth" % n
	return "%d%s" % [n, ["th", "st", "nd", "rd", "th", "th", "th", "th", "th", "th"][n % 10]]


# The account as BBCode for the reckoning panel.
static func reckoning_text(world, r: Dictionary) -> String:
	var t: String = "[font_size=22][b]The account for %d[/b][/font_size]\n\n" % r["year"]
	if r.has("ledgers"):
		t += _ledger_account_text(r)
		t += _decision_text(world, r["decisions"]) + "\n"
	t += "[b]Voyages and expenses[/b]\n[table=2]"
	var rows: Array = ["Voyages landed", "%d" % r["voyages"], "Profit on cargoes", "%+d" % roundi(r["trade"])]
	if r["lost"] > 0:
		rows.append_array(["Cargoes lost at sea", "%d, costing %d" % [r["lost"], roundi(r["lost_cost"])]])
	if not is_zero_approx(r["dealings"]):
		rows.append_array(["Letters and dealings", "%+d" % roundi(r["dealings"])])
	rows.append_array(["Wages and other costs", "%+d" % roundi(r["other"]),
		"[b]The year[/b]", "[b]%+d[/b]" % roundi(r["result"])])
	for cell in rows:
		t += "[cell]%s      [/cell]" % cell
	t += "[/table]\n"
	if r["voyages"] > 0:
		t += "\nBest voyage: %s\nWorst voyage: %s\n" % [voyage_text(world, r["best"]), voyage_text(world, r["worst"])]
	var goods: Array = []
	for g in r["by_good"]:
		goods.append("%s %+d" % [g["name"], roundi(g["profit"])])
	if not goods.is_empty():
		t += "By good: %s\n" % ", ".join(goods)
	t += "\nYour house stands %s of %d by its worth, cogs and all." % [ordinal(r["rank"]), r["houses"]]
	if r["laurels"] != "":
		t += "\n\n" + r["laurels"]
	if r.has("rivals"):
		t += "\n\n" + _rival_table_text(r["rivals"])
	return t


static func _ledger_account_text(r: Dictionary) -> String:
	var t: String = "[table=4]"
	for cell in ["Ledger", "Spring", "Current", "Change"]:
		t += "[cell][b]%s[/b]    [/cell]" % cell
	for key in Dilemmas.LEDGERS:
		var current: float = r["ledgers"][key]
		var spring: Dictionary = r["spring"]
		var cells: Array = [LEDGER_NAMES[key], "—", "%.1f" % current, "—"]
		if spring.has(key):
			cells[1] = "%.1f" % float(spring[key])
			cells[3] = "%+.1f" % (current - float(spring[key]))
		for cell in cells:
			t += "[cell]%s    [/cell]" % cell
	t += "[/table]\n"
	if r["spring"].size() < Dilemmas.LEDGERS.size():
		t += "[color=#9fb0c0]This save has opening figures for Coin. All four comparisons begin next spring.[/color]\n"
	return t + "\n"


static func _account_decisions(world, m: Dictionary, from_week: int, through_week: int) -> Array:
	var h: Dictionary = m["house"]
	var rows: Array = house_book_rows(world, m, from_week, through_week)
	for entry in h.get("council_history", []):
		if int(entry["week"]) >= from_week and int(entry["week"]) <= through_week:
			rows.append(entry)
	for entry in h["log"]:
		if (int(entry["week"]) >= from_week and int(entry["week"]) <= through_week
			and entry.get("kind", "") == "" and entry["text"].begins_with("Winter council: ")):
			rows.append(entry)
	rows.sort_custom(func(a, b): return int(a["week"]) > int(b["week"]))
	return rows


static func _decision_text(world, rows: Array) -> String:
	var t: String = "[b]Letters and council decisions[/b]\n"
	if rows.is_empty():
		return t + "No decisions recorded this year."
	for row in rows:
		var description: String = row.get("text", "%s — %s" % [row.get("title", ""), row.get("choice", "")])
		t += "%s · %s\n" % [date_label(world, row["week"]), description]
		var deltas: Array = []
		var changes: Dictionary = row.get("changes", {})
		for key in Dilemmas.LEDGERS:
			if changes.has(key) and absf(float(changes[key])) >= 0.05:
				deltas.append("%s %+.1f" % [LEDGER_NAMES[key], float(changes[key])])
		if not changes.is_empty():
			var detail: String = "No immediate ledger change" if deltas.is_empty() else " · ".join(deltas)
			t += "[color=#9fb0c0]%s[/color]\n" % detail
	return t


# --- The house: its people, its standing and the other houses (house.gd), in words. ---

static func loyalty_word(loyalty: float) -> String:
	if loyalty >= House.DEVOTED:
		return "devoted"
	if loyalty >= 50.0:
		return "content"
	return "restless" if loyalty >= House.DISLOYAL else "disloyal"


static func standing_word(standing: float) -> String:
	if standing >= 75.0:
		return "honoured"
	if standing >= 45.0:
		return "in good name"
	if standing >= 30.0:
		return "doubted"
	return "in disgrace" if standing >= House.VERHANSUNG_BELOW else "outcast"


static func relation_word(relation: float) -> String:
	if relation >= House.FRIEND:
		return "friend"
	if relation >= 15.0:
		return "warm"
	if relation > -15.0:
		return "cool"
	return "cold" if relation > House.ENEMY else "enemy"


static func house_name(world, id: String) -> String:
	return world.merchant_by_id(id).get("name", id)


# How a rival's temper (rivals.gd) is spoken of.
const TEMPER_TEXT: Dictionary = {"coin": "counts only coin", "house": "looks to its own people first",
	"standing": "lives for its name in the Rat", "rivals": "trades on its friendships",
	"balanced": "weighs every matter"}


# The other houses, richest first: {"id", "name", "home", "cogs", "standing", "temper", "relation",
# "relation_word", "rank"}. "standing" and "temper" are "" for a house without the house layer. A
# ban shows once the house has heard of it, as in rival_news; the rest is the talk of every harbour.
static func rival_rows(world, m: Dictionary) -> Array:
	var rows: Array = []
	for other in world.merchants:
		if other["id"] == m["id"]:
			continue
		var standing: String = ""
		if other.has("house"):
			standing = standing_word(maxf(float(other["house"]["standing"]), House.VERHANSUNG_BELOW))
			if ban_heard(world, m, other):
				standing = "out of the Hanse"
		rows.append({"id": other["id"], "name": house_name(world, other["id"]), "home": city_name(world, other["home"]),
			"cogs": other["ships"].size(), "standing": standing, "temper": TEMPER_TEXT.get(other.get("temper", ""), ""),
			"relation": House.relation(m, other["id"]), "relation_word": relation_word(House.relation(m, other["id"])),
			"rank": worth_rank(world, other)})
	rows.sort_custom(func(a, b): return a["rank"] < b["rank"] or (a["rank"] == b["rank"] and a["id"] < b["id"]))
	return rows


# Whether, by the last word the house has had of it, the other is out of the Hanse.
static func ban_heard(world, m: Dictionary, other: Dictionary) -> bool:
	var out: bool = false
	var written: int = news_written(world, m, other["home"])
	for line in other["house"]["log"]:
		if int(line["week"]) <= written and ["ban", "ban_over"].has(line.get("kind", "")):
			out = line["kind"] == "ban"
	return out


# What the house has heard of the others' troubles, newest first: {"week", "house", "kind", "text"}. Like
# any news it comes by letter, from the other house's home port.
static func rival_news(world, m: Dictionary) -> Array:
	var out: Array = []
	for other in world.merchants:
		if other["id"] == m["id"] or not other.has("house"):
			continue
		var written: int = news_written(world, m, other["home"])
		var counts: Dictionary = {}   # week -> kind -> how many
		for line in other["house"]["log"]:
			if line.get("kind", "") != "" and int(line["week"]) <= written:
				var of_week: Dictionary = counts.get_or_add(int(line["week"]), {})
				of_week[line["kind"]] = int(of_week.get(line["kind"], 0)) + 1
		for week in counts:
			for kind in counts[week]:
				out.append({"week": week, "house": other["id"], "kind": kind, "text": _rival_line(house_name(world, other["id"]), kind, counts[week][kind])})
	out.sort_custom(func(a, b): return a["week"] > b["week"] or (a["week"] == b["week"] and a["text"] < b["text"]))
	return out


static func _rival_line(name: String, kind: String, n: int) -> String:
	match kind:
		"ban":
			return "%s is put out of the Hanse" % name
		"ban_over":
			return "%s is back in the Hanse" % name
		"last_master_left":
			return "The master of its last cog has left %s" % name
		"master_left":
			return "A master has left %s and taken his cog" % name if n == 1 else "%d masters have left %s and taken their cogs" % [n, name]
	return "A factor has left %s" % name if n == 1 else "%d factors have left %s" % [n, name]


# The news box: `n` lines of events and of the other houses' troubles together, as {"week", "text",
# "active"}. What still runs comes first, so a rival's trouble never hides it; then the newest.
static func news_lines(world, m: Dictionary, n: int) -> Array:
	var out: Array = []
	for e in known_events(world, m):
		var when: String = "(began %s)%s" % [date_label(world, e["week"]), "" if e["active"] else ", over"]
		if Chronicle.narrative_kinds(world).has(e["kind"]):   # a thing that happened, not one that runs on
			when = "(%s)" % date_label(world, e["week"])
		out.append({"week": int(e["week"]), "active": e["active"], "text": "%s %s" % [e["text"], when]})
	for r in rival_news(world, m):
		out.append({"week": int(r["week"]), "active": false,
			"text": "%s (%s)" % [r["text"], date_label(world, r["week"])]})
	out.sort_custom(func(a, b):
		if a["active"] != b["active"]:
			return a["active"]
		return a["week"] > b["week"] or (a["week"] == b["week"] and a["text"] < b["text"]))
	return out.slice(0, n)


# The three ledgers beside coin, as one line for the top of the screen.
static func ledgers_line(world, m: Dictionary) -> String:
	var h: Dictionary = m["house"]
	var friends: int = Dilemmas.friends(m)
	var enemies: int = House.enemies(m)
	var t: String = "" if h["office"] == "kaufmann" else "[b]%s[/b]      " % OFFICE_TEXT[h["office"]]
	t += "Household %s (%d)      Standing %s (%d)      Other houses: %d friend%s, %d enem%s" % [
		loyalty_word(House.mean_loyalty(m)), roundi(House.mean_loyalty(m)),
		standing_word(h["standing"]), roundi(h["standing"]),
		friends, "" if friends == 1 else "s", enemies, "y" if enemies == 1 else "ies"]
	if not h["banned"].is_empty():
		t += "      [color=#e0705a]Put out of the Hanse[/color]"
	elif int(h["bans"]) == 1:
		t += "      [color=#e0705a]A second ban ends the house[/color]"
	return t


# --- The campaign: its goal, the laurels as they stand, and how it ended (campaign.gd) ---

const ENDINGS_PATH: String = "res://data/endings.json"
const DIFFICULTIES: Array[String] = ["easy", "standard", "hard"]
const PROMPTS: Dictionary = {
	"guide_captains": ["Your captains trade alone",
		"Your masters buy cargo and choose where to sell it using the news they have. Sail to the next matter that needs your attention, or advance one week to see what happens."],
	"guide_spring": ["The spring bet",
		"Your cogs begin the season in Lübeck. If the news suggests a bargain worth risking, select a docked cog and give it a cargo and destination. An order takes the cog off automatic trade until you return it to its captain."],
	"guide_council": ["The winter council",
		"The cogs are laying up. Read the year's account, then spend your council actions while winter lasts. A feast may keep your people loyal, a gift may win a friend, and a factor brings fresher news from his port."],
	"guide_laurels": ["The four laurels",
		"At the Peace of Stralsund, the richest houses, loyal households, Rat members, and houses with old friends and no enemies can earn laurels. Open the house panel to see where each laurel stands."],
}


static func title_text(message: String = "") -> String:
	var title: String = "[center][font_size=42][b]Kontor[/b][/font_size]\n[color=#f2c14e]Lübeck, 1360[/color][/center]"
	return title if message.is_empty() else title + "\n\n" + message


static func continue_message(issue: String) -> String:
	match issue:
		"missing":
			return "There is no saved house to continue."
		"version":
			return "The saved house uses a version this game cannot open."
		"invalid":
			return "The saved house is missing campaign information."
	return "The saved house could not be read. Its file is still in the slot."


static func setup_text(invalid_seed: bool = false, has_save: bool = false) -> String:
	var t: String = "[font_size=22][b]New house[/b][/font_size]\n\n"
	t += "Easy faces one balanced rival, Standard two, and Hard three."
	if has_save:
		t += "\n\n[color=#f2c14e][b]One save slot.[/b] This house's first autosave at lay-up will replace your existing save. Choose Back to keep playing your saved house.[/color]"
	if invalid_seed:
		t += "\n[color=#e0705a]Enter a whole number from −9223372036854775808 to 9223372036854775807.[/color]"
	return t


static func guide_text() -> String:
	return "[font_size=22][b]How the year runs[/b][/font_size]\n\n" \
		+ "[b]Spring.[/b] The cogs leave Lübeck. Let your captains trade, or give a docked cog an order when you see a promising bargain.\n\n" \
		+ "[b]Trading season.[/b] Sail until a matter needs your attention. Answer letters by weighing Coin, House, Standing, and Rivals.\n\n" \
		+ "[b]Lay-up.[/b] Read the yearly account and hold your winter council before spring. The house saves at lay-up and spring opening.\n\n" \
		+ "[b]The Peace.[/b] In 1370, each of the four ledgers can earn a laurel. Read your past choices in the house book."


static func prompt_text(key: String) -> String:
	var prompt: Array = PROMPTS[key]
	return "[font_size=22][b]%s[/b][/font_size]\n\n%s" % prompt


static func house_book_rows(world, m: Dictionary, from_week: int = 0, through_week: int = -1) -> Array:
	var deck: Dictionary = {}
	var old_notes: Dictionary = {}
	var rows: Array = []
	for answer in m["house"]["answers"]:
		var week: int = int(answer["week"])
		if week < from_week or (through_week >= 0 and week > through_week):
			continue
		var row: Dictionary = answer.duplicate()
		if not row.has_all(["title", "choice"]):
			if deck.is_empty():
				deck = _letter_specs(world)
				for note in m["house"]["log"]:
					if not note["tell"] and note.get("kind", "") == "" and ": " in note["text"]:
						old_notes.get_or_add(int(note["week"]), []).append(note["text"].split(": ", true, 1))
			var spec: Dictionary = deck.get(answer["id"], {})
			var options: Array = spec.get("options", [])
			var index: int = int(answer["option"])
			row["title"] = str(answer["id"])
			row["choice"] = "Option %d" % (index + 1)
			if index >= 0 and index < options.size():
				var names: Dictionary = Dilemmas.letter_names(world, m, spec, answer["ctx"])
				row["title"] = spec["title"].format(names)
				row["choice"] = options[index]["label"].format(names)
				var person_title: PackedStringArray = spec["title"].split("{person}", true, 1)
				for note in old_notes.get(week, []):
					if (note[0] == row["title"] or (person_title.size() == 2
						and note[0].begins_with(person_title[0]) and note[0].ends_with(person_title[1]))):
						row["title"] = note[0]
						row["choice"] = note[1]
						break
		rows.append(row)
	return rows


static func _letter_specs(world) -> Dictionary:
	var by_id: Dictionary = {}
	for spec in Dilemmas.load_deck() if world.deck.is_empty() else world.deck:
		by_id[spec["id"]] = spec
	return by_id


static func house_book_text(world, m: Dictionary) -> String:
	var t: String = "[font_size=22][b]House book[/b][/font_size]\n"
	var rows: Array = house_book_rows(world, m)
	if rows.is_empty():
		return t + "\nNo letters answered yet."
	rows.reverse()
	var last_year: int = -1
	for row in rows:
		var year: int = world.START_YEAR + int(floor(float(row["week"]) / world.WEEKS_PER_YEAR))
		if year != last_year:
			last_year = year
			t += "\n[b]%d[/b]\n" % year
		t += "%s · %s\n[color=#9fb0c0]%s[/color]\n" % [date_label(world, row["week"]), row["title"], row["choice"]]
	return t


static func _book_deeds(world, m: Dictionary, existing: Array) -> Array:
	var deeds: Array = existing.duplicate()
	var deck: Dictionary = _letter_specs(world)
	for answer in m["house"]["answers"]:
		var spec: Dictionary = deck.get(answer["id"], {})
		var options: Array = spec.get("options", [])
		var index: int = int(answer["option"])
		if index >= 0 and index < options.size():
			for effect in options[index]["effects"]:
				var deed: String = ""
				if effect[0] == "exempt":
					deed = "ran_embargo"
				elif effect[0] == "flag" and effect[1] in ["hull_1368", "sealed"]:
					deed = effect[1]
				if not deed.is_empty() and not deeds.has(deed):
					deeds.append(deed)
	return deeds


static func load_endings() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(ENDINGS_PATH))


# The four laurels as things stand, a line each, as BBCode.
static func laurels_text(world, m: Dictionary) -> String:
	var now: Dictionary = Campaign.laurels(world, m)
	var held: int = now.values().filter(func(l): return l["held"]).size()
	var t: String = "[b]The laurels, as things stand: %d of 4.[/b]\n[table=3]" % held
	for k in Dilemmas.LEDGERS:
		for cell in [LEDGER_NAMES[k], "[color=#f2c14e]held[/color]" if now[k]["held"] else "[color=#9fb0c0]not held[/color]", now[k]["reason"]]:
			t += "[cell]%s    [/cell]" % cell
	return t + "[/table]"


# What a new game opens with: who the player is, what he plays for and how he can lose.
static func opening_text(world, m: Dictionary) -> String:
	var act: Dictionary = act_of(world)
	return "[font_size=22][b]%s, March %d[/b][/font_size]\n\n" % [city_name(world, m["home"]), world.START_YEAR] \
		+ ("" if act.is_empty() else "[b]%s[/b]\n%s\n\n" % [act["title"], act["text"]]) \
		+ "Your father is dead, and the house is yours: %d cogs, %d marks and a name that is neither good nor bad. Your captains trade on their own. The letters come to you.\n\n" % [m["ships"].size(), roundi(m["capital"])] \
		+ "In the spring of %d, ten years from now, the cities will make their peace at Stralsund, and your house will be judged by its four ledgers. Each can earn a laurel:\n\n" % (world.START_YEAR + Campaign.PEACE_WEEK / world.WEEKS_PER_YEAR) \
		+ "[b]Coin.[/b] Be one of the %d richest of the %d houses.\n" % [Campaign.COIN_RANK, world.merchants.size()] \
		+ "[b]House.[/b] Keep the loyalty of your people at %d or more, and lose no man by desertion from %d on.\n" % [roundi(Campaign.MIN_LOYALTY), world.START_YEAR + Campaign.LOYAL_FROM_YEAR] \
		+ "[b]Standing.[/b] Sit in the Rat.\n" \
		+ "[b]Rivals.[/b] Have at least %d friend%s among the other houses, made before the last winter, and no enemy.\n\n" % [Campaign.MIN_FRIENDS, "" if Campaign.MIN_FRIENDS == 1 else "s"] \
		+ "Four make yours the greatest house of the Hanse, and three a first house. Two things end it sooner: being put out of the Hanse a second time, and opening a spring in debt."


# How the campaign ended, as BBCode: the tier or the loss, then a line for each laurel, the office and the
# deeds men remember. A house that lost has only its end, when it came and what it is remembered for.
static func ending_text(world, m: Dictionary) -> String:
	var texts: Dictionary = load_endings()
	var e: Dictionary = Campaign.ending(world, m)
	var head: Dictionary = texts["peace"][str(e["tier"])] if e["kind"] == "peace" else texts["loss"][e["kind"]]
	var t: String = "[font_size=22][b]%s[/b][/font_size]\n[color=#9fb0c0]%s[/color]\n\n%s\n" % [head["title"], date_label(world, world.week), head["text"]]
	if e["kind"] == "peace":
		t += "\n[table=2]"
		for k in Dilemmas.LEDGERS:
			var won: bool = e["laurels"][k]
			for cell in ["[color=#%s]%s[/color]" % ["f2c14e" if won else "9fb0c0", LEDGER_NAMES[k]], texts["laurels"][k]["won" if won else "lost"]]:
				t += "[cell]%s    [/cell]" % cell
		t += "[/table]\n"
	var deeds: Array = _book_deeds(world, m, e["deeds"])
	var lines: Array = [texts["office"][e["office"]] if e["kind"] == "peace" else ""] + deeds.map(func(d): return texts["deeds"][d])
	lines = lines.filter(func(line): return line != "")
	if not lines.is_empty():
		t += "\n%s\n" % " ".join(lines)
	return t + "\nYour house was %s of %d by worth, with %d cog%s." % [ordinal(worth_rank(world, m)), world.merchants.size(),
		m["ships"].size(), "" if m["ships"].size() == 1 else "s"]


# A letter as BBCode; its options are the panel's buttons.
# The first letter also carries the key to the arrows under its choices.
static func letter_text(letter: Dictionary, with_key: bool = false) -> String:
	var text: String = "[font_size=22][b]%s[/b][/font_size]\n\n%s" % [letter["title"], letter["text"]]
	return text + "\n\n[i]%s[/i]" % ARROW_KEY if with_key else text


const ARROW_KEY: String = "The arrows under each choice show which ledgers it helps and which it costs. More arrows mark a larger stake. A gamble can turn out differently."
const LEDGER_NAMES: Dictionary = {"coin": "Coin", "house": "House", "standing": "Standing", "rivals": "Rivals"}


# What each of a letter's buttons shows under its label: the stakes as arrows per ledger (one
# per point, in the ledgers' order), whether the outcome is left to chance, and why a locked
# option cannot be taken ("" if it can).
static func letter_options(letter: Dictionary) -> Array:
	var out: Array = []
	for o in letter["options"]:
		var parts: Array = []
		for k in Dilemmas.LEDGERS:
			var n: int = int(o["stakes"].get(k, 0))
			if n != 0:
				parts.append("%s %s" % [LEDGER_NAMES[k], ("▲" if n > 0 else "▼").repeat(absi(n))])
		var gamble: bool = o["effects"].any(func(e): return e[0] == "chance" or (e[0] == "levy" and float(e[2]) > 0.0))
		var line: String = "   ".join(parts)
		if gamble:
			line += "   (a gamble)"
		if o.get("locked", "") != "":
			line += "\nClosed to you: %s." % o["locked"]
		out.append({"label": o["label"], "arrows": "   ".join(parts), "gamble": gamble,
			"locked": o.get("locked", ""), "line": line})
	return out


const OFFICE_TEXT: Dictionary = {"kaufmann": "Kaufmann", "ratsherr": "Ratsherr", "burgermeister": "Bürgermeister"}
const ELECTIONS: Dictionary = {"kaufmann": "rat_seat", "ratsherr": "burgermeister"}   # the letter to the next rung


# The house's office as BBCode: what it gives and costs, and what the next one still asks.
static func office_text(world, m: Dictionary) -> String:
	var office: String = m["house"]["office"]
	var o: Dictionary = House.OFFICES[office]
	var t: String = "[b]Office: %s.[/b] %d actions at the winter council, and your name settles towards %d over the years." % [
		OFFICE_TEXT[office], o["actions"], roundi(o["drift_to"])]
	if float(o["loyalty"]) != 0.0:
		t += " Each lay-up every man in your service thinks %d the less of a master who is always at the Rathaus%s." % [
			roundi(-float(o["loyalty"])), "" if float(o["envy"]) == 0.0 else ", and every other house cools by %d" % roundi(-float(o["envy"]))]
	if not ELECTIONS.has(office):
		return t
	var missing: Array = []
	for spec in world.deck if not world.deck.is_empty() else Dilemmas.load_deck():   # read in the first week
		if spec["id"] == ELECTIONS[office]:
			for k in spec["when"]:
				var reason: String = Dilemmas.holds(world, m, {k: spec["when"][k]})
				if reason != "":
					missing.append(reason)
	var next: String = "a seat in the Rat" if office == "kaufmann" else "the Bürgermeister's chain"
	return t + (" You may stand for %s when the next falls vacant." % next if missing.is_empty()
		else " You cannot yet stand for %s: %s." % [next, "; ".join(missing)])


# The winter council's actions that can be held now: {"id", "text", "ask", "targets"}. An action
# done to someone or something lists its targets as [{"id", "text"}] under the question `ask`.
static func council_rows(world, m: Dictionary) -> Array:
	var rows: Array = []
	for o in House.council_options(world, m):
		if not o["can"]:
			continue
		var cost: int = int(o["cost"])
		var targets: Array = o["targets"].map(func(id): return {"id": id, "text": _council_target(world, m, o["id"], id)})
		rows.append({"id": o["id"], "text": "%s (%s)" % [o["label"], "%d marks" % cost if cost >= 0 else "brings %d marks" % -cost],
			"ask": COUNCIL_ASK.get(o["id"], ""), "targets": targets})
	return rows


const COUNCIL_ASK: Dictionary = {"court": "Which house will you court? Gifts warm it by 20.",
	"factor": "To which port? A factor makes its news live, and buys what the port makes when it is cheap there. He costs his wage every week, and is recalled from the port's panel.",
	"sell": "Which cog? Its master leaves your service with it. One still at sea lands its cargo for you first."}


static func _council_target(world, m: Dictionary, action: String, id: String) -> String:
	if action == "court":
		return "%s: %s (%+d)" % [house_name(world, id), relation_word(House.relation(m, id)), roundi(House.relation(m, id))]
	if action == "sell":
		var master: Dictionary = House.person_at(m, "captain", int(id))
		var s: Dictionary = m["ships"][int(id)]
		return "Cog %d, %s, under %s (%s)" % [int(id) + 1, "in %s" % city_name(world, s["loc"]) if s["dest"] == ""
			else "bound for %s" % city_name(world, s["dest"]), master.get("name", "no one"),
			loyalty_word(float(master.get("loyalty", 0.0)))]
	var makes: Array = world.goods.filter(func(g): return world.markets[id].has(g) and float(world.markets[id][g]["q0"]) > 0.0)
	return "%s, %d wk sail%s" % [city_name(world, id), world.weeks_between[m["home"]][id],
		"" if makes.is_empty() else ", makes %s" % ", ".join(makes.map(func(g): return good_name(world, g).to_lower()))]


# The house panel: who serves it, how it stands, and what the winter council may do.
static func house_text(world, m: Dictionary) -> String:
	var h: Dictionary = m["house"]
	var t: String = "[font_size=22][b]Your house[/b][/font_size]\n\n"
	if world.is_winter() and not Campaign.status(world, m)["over"]:   # first, since a great house's people run off the panel
		t += "[b]Winter council.[/b] Actions left: %d.%s\n\n" % [int(h["council_left"]),
			" Your house has already added its one cog this year." if h["keel_laid"] else ""]
	t += laurels_text(world, m) + "\n\n[table=4]"
	for p in h["people"]:
		var post: String = "master of cog %d" % (int(p["post"]) + 1) if p["role"] == "captain" else "factor in %s" % city_name(world, p["post"])
		var terms: Array = []
		if p["kin"]:
			terms.append("kin")
		if not p["able"]:
			terms.append("reports only")
		if p["role"] == "factor" and not is_equal_approx(float(p["wage"]), 1.0):
			terms.append("wage x%.1f" % float(p["wage"]))
		if float(p["cut"]) > 0.0:
			terms.append("keeps %d%% of each voyage" % roundi(float(p["cut"]) * 100.0))
		for cell in [p["name"], post, "%s (%d)" % [loyalty_word(p["loyalty"]), roundi(p["loyalty"])], ", ".join(terms)]:
			t += "[cell]%s    [/cell]" % cell
	t += "[/table]\n[font_size=13][color=#9fb0c0]A restless man is one bad year from disloyal. A disloyal one skims. Under %d he leaves at the lay-up: a factor for a rival house, a master with his cog. A devoted captain halves the pirates' chance.[/color][/font_size]\n\n" % roundi(House.DESERTS_BELOW)
	t += "[b]Standing: %s (%d).[/b] Your toll is %.1f%% of each sale; the league's is %.1f%%. Under %d the Hansetag puts a house out for a year, and every port but its own is shut to it. %s\n\n" % [
		standing_word(h["standing"]), roundi(h["standing"]), world.toll_for(m, m["home"]) * 100.0, world.toll * 100.0,
		roundi(House.VERHANSUNG_BELOW), ["A second time would finish your house.", "Yours has been out once: a second time finishes it.", "Yours has been put out twice, and is finished."][mini(int(h["bans"]), 2)]]
	t += office_text(world, m) + "\n\n"
	t += "Yours is %s of %d. A friend shares its letters. An enemy watches for your faults.\n" % [
		ordinal(worth_rank(world, m)), world.merchants.size()]
	t += _rival_table_text(rival_rows(world, m)) + "\n"
	var news: Array = rival_news(world, m)
	for n in news.slice(0, RIVAL_NEWS_LINES):
		t += "[color=#9fb0c0]%s (%s).[/color]\n" % [n["text"], date_label(world, n["week"])]
	if not world.is_winter():
		t += "\n[color=#9fb0c0]The winter council meets in the lay-up.[/color]"
	return t


static func _rival_table_text(rows: Array) -> String:
	var t: String = "[b]The other houses[/b]\n[table=5]"
	for r in rows:
		for cell in ["%s. %s of %s" % [r["rank"], r["name"], r["home"]], "%d cog%s" % [r["cogs"], "" if r["cogs"] == 1 else "s"],
			r["standing"], r["temper"], "%s (%+d)" % [r["relation_word"], roundi(r["relation"])]]:
			t += "[cell]%s    [/cell]" % cell
	return t + "[/table]"
