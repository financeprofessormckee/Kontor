extends SceneTree

# Diagnostics for HISTORY findings 4 and 5. Measures only; asserts nothing.
#   F5: is the Visby<->Stockholm cloth shuttle real arbitrage or a recycled glut?
#   F4: why do 6 rival houses close the Bergen-grain shock window no faster than 2?
# Run: godot --headless --path kontor-prototype --script res://tests/diag/run_diag.gd

const World = preload("res://scripts/sim/world.gd")
const Market = preload("res://scripts/sim/market.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")
const Main = preload("res://scripts/ui/main.gd")
const VM = preload("res://scripts/ui/view_model.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Campaign = preload("res://scripts/sim/campaign.gd")
const Chronicle = preload("res://scripts/sim/chronicle.gd")

const SEEDS: Array = [1, 2, 3, 4, 5]
const F6_SEEDS: Array = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
const WEEKS: int = 520
const STEADY_FROM: int = 104
const RIVALS: Array = [["lubeck", "greedy"], ["danzig", "diversified"], ["hamburg", "greedy"],
	["riga", "diversified"], ["stralsund", "greedy"], ["bruges", "diversified"]]
const CAPITAL: float = 2000.0
const PAIR: Array = ["visby", "stockholm"]
const GRAIN_SOURCES: Array = ["danzig", "stralsund", "riga", "reval"]
const OFFICE_POST: Array = ["rat_seat", "burgermeister", "rat_vote", "rat_suit", "office_burden", "petition", "creditors"]
const SHELVES: Array = ["ordinary", "chronicle", "office", "chain"]


func _initialize() -> void:
	if "--pacing" in OS.get_cmdline_user_args():
		quit(_pacing())
		return
	if "--pressure" in OS.get_cmdline_user_args():
		_pressure()
		quit(0)
		return
	if "--f6" in OS.get_cmdline_user_args():   # the factor table alone (~2 min)
		_f6()
		quit(0)
		return
	_f5()
	_f4()
	_f6()
	quit(0)


# Match Main.sail(): remember what the player has read each time they set sail, then
# count the next pause once even if it opens the account and delivers several letters.
func _pacing() -> int:
	var kinds: Array = Chronicle.narrative_kinds(Main.new_world(1))
	var shelves: Dictionary = {}
	for spec in Dilemmas.load_deck():
		var trigger: Dictionary = spec["trigger"]
		var id: String = spec["id"]
		var shelf: String = "ordinary"
		if OFFICE_POST.has(id):
			shelf = "office"
		elif trigger["on"] == "answered":
			shelf = "chain"
		elif kinds.has(trigger.get("kind", "")):
			shelf = "chronicle"
		shelves[id] = shelf
	var outside: int = 0
	var complete: int = 0
	for difficulty in VM.DIFFICULTIES:
		print("\n%s  seed year  weeks stops ordinary chronicle office chain cogs result" % difficulty)
		var counts: Array = []
		var letter_counts: Array = []
		for seed_value in F6_SEEDS:
			var campaign: Dictionary = _paced_campaign(seed_value, difficulty, shelves)
			print("  seed %d first Rat seat: %s" % [seed_value, campaign["seat"]])
			for row in campaign["years"]:
				var letters: Dictionary = row["letters"]
				var full: bool = row["weeks"] == World.WEEKS_PER_YEAR
				var result: String = "partial"
				if full:
					counts.append(row["stops"])
					letter_counts.append(letters.values().reduce(func(total, n): return total + n, 0))
					complete += 1
					result = "PASS" if row["stops"] >= 8 and row["stops"] <= 14 else "FAIL"
					outside += int(result == "FAIL")
				print("  %4d %4d  %5d %5d %8d %9d %6d %5d %4s %s" % [
					seed_value, row["year"], row["weeks"], row["stops"], letters["ordinary"],
					letters["chronicle"], letters["office"], letters["chain"], row["cogs"], result])
		print("%s complete-year means: %.2f stops, %.2f letters" % [difficulty, _mean(counts), _mean(letter_counts)])
	print("Pacing: %d of %d complete years outside 8–14 stops." % [outside, complete])
	return int(outside > 0)


func _paced_campaign(seed_value: int, difficulty: String, shelves: Dictionary) -> Dictionary:
	var w = Main.new_world(seed_value, difficulty)
	var m: Dictionary = w.merchants[0]
	var h: Dictionary = m["house"]
	var years: Array = []
	var seat: String = "none"
	var heard: Array = VM.heard_keys(w, m)
	var log_seen: int = h["log"].size()
	var sailed_from: int = w.week
	var year_start: int = 0
	var stops: int = 0
	var fleet: String = "-"
	var letters: Dictionary = {}
	for shelf in SHELVES:
		letters[shelf] = 0
	while not Campaign.status(w, m)["over"]:
		w.tick()
		var ended: bool = Campaign.status(w, m)["over"]
		var paused: bool = not VM.sail_stop_reasons(w, m, heard, log_seen, sailed_from).is_empty()
		if paused:
			stops += 1
			if not ended:
				for letter in Dilemmas.waiting(w, m, true):
					letters[shelves[letter["id"]]] += 1
				Dilemmas.answer_all(w, m, "balanced")
				ended = Campaign.status(w, m)["over"]
		if not ended:
			Dilemmas.council(w, m, "balanced")
		if paused:
			heard = VM.heard_keys(w, m)
			log_seen = h["log"].size()
			sailed_from = w.week
		if seat == "none" and h["office"] != "kaufmann":
			seat = str(w.START_YEAR + w.week / w.WEEKS_PER_YEAR)
		if w.week % w.WEEKS_PER_YEAR == w.WINTER_START_WEEK:
			fleet = str(m["ships"].size())
		if ended or w.week % w.WEEKS_PER_YEAR == 0:
			years.append({"year": World.START_YEAR + year_start / World.WEEKS_PER_YEAR, "weeks": w.week - year_start,
				"stops": stops, "letters": letters.duplicate(), "cogs": fleet})
			year_start = w.week
			stops = 0
			fleet = "-"
			for shelf in SHELVES:
				letters[shelf] = 0
	return {"seat": seat, "years": years}


func _pressure() -> void:
	var deck: Array = Dilemmas.load_deck()
	var staged: Dictionary = {"pfundzoll": [3], "kontor_embassy": [4], "rat_suit": [2], "rat_vote": [0, 1, 2]}
	for spec in deck:
		if not staged.has(spec["id"]):
			continue
		for index in staged[spec["id"]]:
			var w = Main.new_world(1)
			var m: Dictionary = w.merchants[0]
			var h: Dictionary = m["house"]
			w.week = 6 * w.WEEKS_PER_YEAR + 18
			var ctx: Dictionary = {"scale": House.scale(m), "city": "bruges", "rival": "rival0", "key": "office-review"}
			for office in ["kaufmann", "ratsherr", "burgermeister"]:
				h["office"] = office
				var lock: String = Dilemmas.holds(w, m, spec.get("when", {}), ctx)
				if lock == "":
					lock = Dilemmas.holds(w, m, spec["options"][index].get("needs", {}), ctx)
				print("%s %d %s: %s" % [spec["id"], index, office, "eligible" if lock.is_empty() else lock])
			ctx = Dilemmas._cast(w, m, spec, ctx)
			Dilemmas._write(w, m, spec, ctx)
			var letter: Dictionary = Dilemmas.waiting(w, m, true)[0]
			var before: Dictionary = House.ledger_values(m)
			var ruling: Array = Dilemmas.answer(w, letter, index)
			print("  %s: %s; %s" % [letter["options"][index]["label"], House.ledger_changes(m, before), ruling])
	for seed_value in F6_SEEDS:
		if _bold_house(seed_value):
			break


# Buy cogs, spend on factors, and send the fleet to the farthest open port empty.
# This uses the same legal orders and choices as the board and council.
func _bold_house(seed_value: int) -> bool:
	var w = Main.new_world(seed_value)
	var m: Dictionary = w.merchants[0]
	var orders: Array = []
	var decisions: Array = []
	while not Campaign.status(w, m)["over"]:
		w.tick()
		for letter in Dilemmas.waiting(w, m, true):
			var open: Array = range(letter["options"].size()).filter(func(i): return letter["options"][i]["locked"] == "")
			if open.is_empty():
				continue
			var chosen: int = Dilemmas.choose(w, m, letter, "standing")
			if letter["id"] == "creditors" and open.has(0):
				chosen = 0
			var answer: String = letter["options"][chosen]["label"]
			if letter["id"] == "creditors":
				print("  seed %d week %d creditors ask %.0f at scale %.0f" % [
					seed_value, w.week, letter["ctx"]["debt"], letter["ctx"]["scale"]])
			if not Dilemmas.answer(w, letter, chosen).is_empty():
				decisions.append("%d %s" % [w.week, answer])
		if Campaign.status(w, m)["over"]:
			break
		if w.is_winter():
			if House.council_do(w, m, "cog"):
				decisions.append("%d lay a keel" % w.week)
			for port in House.open_posts(w, m):
				if House.council_do(w, m, "factor", port):
					decisions.append("%d post a factor at %s" % [w.week, port])
					break
		else:
			for ship in m["ships"]:
				if ship["dest"] != "" or House.on_levy(ship):
					continue
				var here: String = ship["loc"]
				var ports: Array = w.city_ids.filter(func(port): return port != here and not w.closed_to(m, port))
				ports.sort_custom(func(a, b): return w.weeks_between[here][a] > w.weeks_between[here][b])
				if not ports.is_empty() and Merchant.order_check(w, m, ship, "", ports[0], 0.0)["ok"]:
					ship["auto"] = false
					ship["order"] = {"good": "", "dest": ports[0], "qty": 0.0}
					orders.append("%d %s>%s" % [w.week, here, ports[0]])
	var result: String = Campaign.status(w, m)["kind"]
	print("Bold seed %d: %s, week %d, balance %.2f" % [seed_value, result, w.week, m["capital"]])
	if result == "ruined":
		print("  Orders: %s" % str(orders))
		print("  Choices: %s" % str(decisions))
	return result == "ruined"


# ---------------------------------------------------------------- F6: where a factor pays

# Net 10-year gain of a greedy Lübeck house from one factor in each port, wages included,
# against the same house with none. Random events on, full rival field.
# Gains are paired by seed; `t` is the mean over its standard error. `events split` is the
# first week at which a factor run's event timeline leaves the baseline's (-1 = never), which
# is what makes the pairing valid.
func _f6() -> void:
	print("=== F6: one factor per port, greedy Lübeck house (%d seeds x %d weeks, args %s) ===" % [
		F6_SEEDS.size(), WEEKS, str(OS.get_cmdline_user_args())])
	var base: Array = []
	var base_events: Array = []
	for seed_value in F6_SEEDS:
		var w = _make_world(seed_value, true, RIVALS.size())
		w.run(WEEKS)
		base.append(Merchant.profit(w.merchants[0]))
		base_events.append(w.events.history)
	print("  no factor: mean profit %.0f   per seed %s" % [_mean(base),
		", ".join(base.map(func(p): return "%.0f" % p))])
	for port in ["hamburg", "stralsund", "danzig", "riga", "reval", "novgorod", "visby", "stockholm",
			"scania", "bergen", "bruges"]:
		var gains: Array = []
		var split: int = -1
		var bought: Array = []
		var left: Array = []
		for i in F6_SEEDS.size():
			var w = _make_world(F6_SEEDS[i], true, RIVALS.size())
			w.merchants[0]["factors"] = [port]
			w.run(WEEKS)
			gains.append(Merchant.profit(w.merchants[0]) - float(base[i]))
			bought.append(w.merchants[0]["warehouse_bought"])
			left.append(Merchant.warehouse_qty(w.merchants[0]))
			var at: int = _first_split(base_events[i], w.events.history)
			if at >= 0 and (split < 0 or at < split):
				split = at
		var wins: int = gains.filter(func(g): return g > 0.0).size()
		var se: float = _se(gains)
		print("  %-10s gain %+7.0f  se %6.0f  t %+5.2f  ahead %2d/%d  events split %3d  warehouse bought %5.0f left %3.0f  per seed %s" % [port,
			_mean(gains), se, _mean(gains) / maxf(se, 1e-9), wins, gains.size(), split, _mean(bought), _mean(left),
			", ".join(gains.map(func(g): return "%+.0f" % g))])


# First week at which two event histories differ, or -1 if they are the same.
func _first_split(a: Array, b: Array) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return mini(int(a[i]["week"]), int(b[i]["week"]))
	if a.size() != b.size():
		var longer: Array = a if a.size() > b.size() else b
		return int(longer[mini(a.size(), b.size())]["week"])
	return -1


func _mean(xs: Array) -> float:
	var s: float = 0.0
	for x in xs:
		s += float(x)
	return s / maxf(float(xs.size()), 1.0)


# Standard error of the mean.
func _se(xs: Array) -> float:
	if xs.size() < 2:
		return 0.0
	var mu: float = _mean(xs)
	var ss: float = 0.0
	for x in xs:
		ss += (float(x) - mu) * (float(x) - mu)
	return sqrt(ss / float(xs.size() - 1) / float(xs.size()))


func _make_world(seed_value: int, random_events: bool, n_rivals: int, pair_scale: float = 1.0):
	var w = World.new()
	w.trace_fringe = true
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--wage="):
			w.factor_wage_per_week = float(a.get_slice("=", 1))
		elif a.begins_with("--wage-winter="):
			w.factor_wage_in_winter = a.get_slice("=", 1) == "1"
		elif a.begins_with("--standing-orders="):
			w.standing_orders_enabled = a.get_slice("=", 1) == "1"
		elif a.begins_with("--trigger="):
			w.standing_order_trigger = float(a.get_slice("=", 1))
	w.setup(seed_value, random_events)
	if pair_scale != 1.0:
		for c in PAIR:
			var mk: Dictionary = w.markets[c]["cloth"]
			mk["c0"] = float(mk["c0"]) * pair_scale
			mk["target"] = float(mk["target"]) * pair_scale
			mk["stock"] = Market.autarky_stock(mk)
		w.initial_goods = w.total_goods()
	w.add_merchant("player", "greedy", "lubeck", 2, CAPITAL)
	for i in n_rivals:
		w.add_merchant("rival%d" % i, RIVALS[i][1], RIVALS[i][0], 2, CAPITAL)
	return w


# ---------------------------------------------------------------- F5: cloth ping-pong

func _leg_kind(r: Dictionary) -> String:
	var o_in: bool = r["origin"] in PAIR
	var d_in: bool = r["dest"] in PAIR
	if o_in and d_in:
		return "shuttle"
	if d_in:
		return "inflow"
	if o_in:
		return "outflow"
	return ""


func _f5() -> void:
	print("=== F5: Visby<->Stockholm cloth (5 seeds x %d weeks, steady state from week %d) ===" % [WEEKS, STEADY_FROM])
	for scale in [1.0, 3.0]:
		var agg: Dictionary = {}
		for k in ["inflow", "shuttle", "outflow"]:
			agg[k] = {"n": 0, "units": 0.0, "profit": 0.0, "exp": 0.0, "known": 0.0, "arr": 0.0, "nk": 0}
		var pos_total: float = 0.0
		var pos_shuttle: float = 0.0
		var net_total: float = 0.0
		var recycled_units: float = 0.0
		var fringe: Dictionary = {"into": 0.0, "within": 0.0, "out": 0.0}
		for seed_value in SEEDS:
			var w = _make_world(seed_value, true, RIVALS.size(), scale)
			w.run(WEEKS)
			var last_inflow: Dictionary = {}   # merchant -> last week it landed cloth in the pair
			for r in w.ledger:
				if int(r["week"]) < STEADY_FROM:
					if r["good"] == "cloth" and _leg_kind(r) == "inflow":
						last_inflow[r["merchant"]] = int(r["week"])
					continue
				var p: float = float(r["profit"])
				net_total += p
				if p > 0.0:
					pos_total += p
				if r["good"] != "cloth":
					continue
				var kind: String = _leg_kind(r)
				if kind == "":
					continue
				if kind == "inflow":
					last_inflow[r["merchant"]] = int(r["week"])
				var a: Dictionary = agg[kind]
				a["n"] += 1
				a["units"] += float(r["qty"])
				a["profit"] += p
				if kind == "shuttle":
					if p > 0.0:
						pos_shuttle += p
					var dep: int = int(r["week"]) - int(w.weeks_between[r["origin"]][r["dest"]])
					if last_inflow.has(r["merchant"]) and dep - int(last_inflow[r["merchant"]]) <= 8:
						recycled_units += float(r["qty"])
				if not is_nan(float(r["expected_profit"])):
					a["exp"] += float(r["expected_profit"])
					a["known"] += float(r["known_price"])
					a["arr"] += float(r["arrival_price"])
					a["nk"] += 1
			for f in w.fringe_log:
				if f["good"] != "cloth" or int(f["week"]) < STEADY_FROM:
					continue
				var si: bool = f["src"] in PAIR
				var di: bool = f["dst"] in PAIR
				if si and di:
					fringe["within"] += float(f["qty"])
				elif di:
					fringe["into"] += float(f["qty"])
				elif si:
					fringe["out"] += float(f["qty"])
		print("\n-- pair cloth demand x%.0f --" % scale)
		print("  all-house net profit %.0f; shuttle share of positive profit %.3f" % [net_total, pos_shuttle / maxf(pos_total, 1.0)])
		print("  %-8s %6s %8s %10s %9s %10s %10s %10s" % ["leg", "voyages", "units", "profit", "per-voy", "expected", "known p", "arrival p"])
		for k in ["inflow", "shuttle", "outflow"]:
			var a: Dictionary = agg[k]
			var nk: float = maxf(float(a["nk"]), 1.0)
			print("  %-8s %6d %8.0f %10.0f %9.0f %10.0f %10.1f %10.1f" % [k, a["n"], a["units"], a["profit"],
				a["profit"] / maxf(float(a["n"]), 1.0), a["exp"] / nk, a["known"] / nk, a["arr"] / nk])
		print("  shuttle units moved by a house that landed cloth in the pair <= 8 wk earlier: %.0f of %.0f" % [recycled_units, agg["shuttle"]["units"]])
		print("  fringe cloth: into pair %.0f, within pair %.0f, out of pair %.0f" % [fringe["into"], fringe["within"], fringe["out"]])
	_f5_trace()


# One sailing season of seed 1: weekly cloth price in both ports, and house cloth landings.
func _f5_trace() -> void:
	var w = _make_world(1, true, RIVALS.size())
	w.run(260)
	var landings: Dictionary = {}
	for r in w.ledger:
		if r["good"] == "cloth" and r["dest"] in PAIR and int(r["week"]) >= 208:
			var k: int = int(r["week"])
			landings[k] = landings.get(k, "") + " %s:%s>%s %.0f@%.0f(knew %.0f)" % [r["merchant"],
				r["origin"].substr(0, 3), r["dest"].substr(0, 3), r["qty"], r["arrival_price"], r["known_price"]]
	print("\n-- seed 1, year 5 sailing season: cloth price visby / stockholm, house landings --")
	for i in range(208, 208 + World.WINTER_START_WEEK):
		print("  wk %3d  %6.1f %6.1f %s" % [i, w.history["visby"]["cloth"][i], w.history["stockholm"]["cloth"][i], landings.get(i, "")])


# ---------------------------------------------------------------- F4: Bergen-grain shock

func _shock(seed_value: int, random_events: bool, shock_week: int, n_rivals: int) -> Dictionary:
	var w = _make_world(seed_value, random_events, n_rivals)
	w.run(shock_week)
	var h: PackedFloat64Array = w.history["bergen"]["grain"]
	var pre: float = 0.0
	for i in 10:
		pre += h[h.size() - 1 - i] / 10.0
	var src0: Dictionary = {}
	for s in GRAIN_SOURCES:
		src0[s] = Market.price(w.markets[s]["grain"])
	w.markets["bergen"]["grain"]["stock"] = 0.0
	w.run(52)
	h = w.history["bergen"]["grain"]
	var peak: float = 0.0
	var peak_i: int = shock_week
	for i in range(shock_week, h.size()):
		if h[i] > peak:
			peak = h[i]
			peak_i = i
	var half_life: int = 52
	for i in range(peak_i, h.size()):
		if h[i] - pre <= 0.5 * (peak - pre):
			half_life = i - shock_week
			break
	var area: float = 0.0   # integrated excess price over 26 weeks, in weeks of 100% excess
	for i in range(shock_week, mini(shock_week + 26, h.size())):
		area += maxf(0.0, h[i] - pre) / pre
	return {"w": w, "pre": pre, "peak": peak, "half_life": half_life, "area": area, "src0": src0}


func _f4() -> void:
	print("\n=== F4: Bergen-grain shock, 2 vs 6 rival houses ===")
	print("\n-- noise: events off, shock week varied (gate uses week 120) --")
	print("  %-5s %12s %12s %14s %14s" % ["week", "hl 6r", "hl 2r", "area26 6r", "area26 2r"])
	var d_hl: Array = []
	var d_area: Array = []
	for sw in [110, 115, 120, 125, 130, 135, 140, 150, 160]:
		var a: Dictionary = _shock(1, false, sw, 6)
		var b: Dictionary = _shock(1, false, sw, 2)
		d_hl.append(a["half_life"] - b["half_life"])
		d_area.append(a["area"] - b["area"])
		print("  %-5d %12d %12d %14.2f %14.2f" % [sw, a["half_life"], b["half_life"], a["area"], b["area"]])
	print("  6r-2r half-life diffs %s; area diffs %s" % [str(d_hl), ", ".join(d_area.map(func(x): return "%.2f" % x))])
	print("\n-- noise: events on, seeds 1-5, shock week 120 --")
	for s in SEEDS:
		var a: Dictionary = _shock(s, true, 120, 6)
		var b: Dictionary = _shock(s, true, 120, 2)
		print("  seed %d  hl %2d vs %2d   area %.2f vs %.2f" % [s, a["half_life"], b["half_life"], a["area"], b["area"]])

	for n in [6, 2]:
		var r: Dictionary = _shock(1, false, 120, n)
		var w = r["w"]
		print("\n-- decomposition, %d rivals, shock week 120 (pre %.1f, peak %.1f) --" % [n, r["pre"], r["peak"]])
		var house_in: Dictionary = {}
		var house_desc: Dictionary = {}
		var departs: Dictionary = {}
		for row in w.ledger:
			if row["dest"] != "bergen" or row["good"] != "grain" or int(row["week"]) < 120:
				continue
			var k: int = int(row["week"])
			house_in[k] = house_in.get(k, 0.0) + float(row["qty"])
			house_desc[k] = house_desc.get(k, "") + " %s<%s %.0f@%.1f(knew %.1f, P %.0f)" % [row["merchant"],
				row["origin"].substr(0, 3), row["qty"], row["arrival_price"], row["known_price"], row["profit"]]
			var dep: int = k - int(w.weeks_between[row["origin"]]["bergen"])
			departs[dep] = departs.get(dep, 0) + 1
		var fringe_in: Dictionary = {}
		for f in w.fringe_log:
			if f["dst"] == "bergen" and f["good"] == "grain" and int(f["week"]) >= 120:
				fringe_in[int(f["week"])] = fringe_in.get(int(f["week"]), 0.0) + float(f["qty"])
		print("  %-4s %7s %7s %7s %5s  house landings" % ["wk", "price", "fringe", "house", "deps"])
		var tot_f: float = 0.0
		var tot_h: float = 0.0
		for i in range(120, 136):
			tot_f += fringe_in.get(i, 0.0)
			tot_h += house_in.get(i, 0.0)
			print("  %-4d %7.1f %7.1f %7.0f %5d %s" % [i, w.history["bergen"]["grain"][i], fringe_in.get(i, 0.0),
				house_in.get(i, 0.0), departs.get(i, 0), house_desc.get(i, "")])
		print("  weeks 120-135 grain into Bergen: fringe %.0f, houses %.0f" % [tot_f, tot_h])
		var line: String = "  source grain price at shock -> +4 -> +8:"
		for s in GRAIN_SOURCES:
			var hh: PackedFloat64Array = w.history[s]["grain"]
			line += "  %s %.1f/%.1f/%.1f" % [s, r["src0"][s], hh[124], hh[128]]
		print(line)
