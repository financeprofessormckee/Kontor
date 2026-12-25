extends SceneTree

# Core-loop GATE: is the trade loop worth building? Five checks (see Kontor/REFERENCE.md).
# Heavier than the unit suites and kept out of run_all.gd.
# Run: godot --headless --path kontor-prototype --script res://tests/balance/run_balance_gate.gd
#      add `-- --no-fringe` to measure the world without the competitive fringe.

const World = preload("res://scripts/sim/world.gd")
const Market = preload("res://scripts/sim/market.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")

const SEEDS: Array = [1, 2, 3, 4, 5]
const WEEKS: int = 520            # ten years, 1360-1370
const STEADY_FROM: int = 104      # skip two warm-up years for steady-state measures
const STRATEGIES: Array = ["greedy", "diversified", "oracle", "specialist"]
const RIVALS: Array = [["lubeck", "greedy"], ["danzig", "diversified"], ["hamburg", "greedy"],
	["riga", "diversified"], ["stralsund", "greedy"], ["bruges", "diversified"]]
const CAPITAL: float = 2000.0

# Starting thresholds; tune and record in REFERENCE.md once measured.
const MAX_TOP_ROUTE_SHARE: float = 0.40
const INFO_RATIO_MIN: float = 1.10
const INFO_RATIO_MAX: float = 3.0
const SHOCK_MIN_EXCESS: float = 0.25
const HALF_LIFE_MIN: int = 2
const HALF_LIFE_MAX: int = 20
const MAX_CAPPED_IMPORT_SHARE: float = 0.20
const RENT_SHOCK_WEEKS: Array = [110, 120, 130, 140, 150, 160]
const RENT_WINDOW: int = 26
const FAST_NEWS_DELAY: int = 0
const SLOW_NEWS_DELAY: int = 3
const FACTOR_PORTS: Array = ["novgorod", "bergen", "bruges", "reval"]
const FACTOR_SEEDS: Array = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
const FACTOR_MIN_AHEAD: float = 0.8   # share of seeds on which the best port must beat no factor
const FACTOR_MIN_T: float = 2.0       # and its mean paired gain must exceed this many standard errors

var results: Array = []


func _initialize() -> void:
	print("=== Kontor core-loop gate (%d seeds x %d weeks, fringe %s, args %s) ===" % [SEEDS.size(), WEEKS,
		"OFF" if "--no-fringe" in OS.get_cmdline_user_args() else "on", str(OS.get_cmdline_user_args())])
	var profit: Dictionary = {}
	var top_shares: Array = []
	var capped: Array = []
	var capped_all: Array = []
	var sane: bool = true
	var route_totals: Dictionary = {}
	for s in STRATEGIES:
		profit[s] = []
		for seed_value in SEEDS:
			var w = _make_world(seed_value, s, true, RIVALS.size())
			w.run(WEEKS)
			profit[s].append(Merchant.profit(w.merchants[0]))
			if s == "greedy":
				top_shares.append(_top_route_share(w, route_totals))
				capped.append(_capped_import_share(w, true))
				capped_all.append(_capped_import_share(w, false))
				sane = sane and _stocks_sane(w)
				print("  seed %d: %d events, %d voyages, %.0f goods lost to pirates" % [seed_value,
					w.events.history.size(), w.ledger.size(), w.lost_total])
	print("\nPlayer-house 10-year profit by strategy (vs. the same 6-house rival field):")
	for s in STRATEGIES:
		print("  %-12s mean %9.0f   per seed %s" % [s, _mean(profit[s]), _fmt(profit[s])])
	print("\nTop routes by steady-state profit (all houses, greedy-player runs):")
	_print_top_routes(route_totals, 6)

	# 1. Not solvable by one route
	var top_share: float = _mean(top_shares)
	_gate("1 not solvable: specialist < diversified", _mean(profit["specialist"]) < _mean(profit["diversified"]),
		"specialist %.0f vs diversified %.0f" % [_mean(profit["specialist"]), _mean(profit["diversified"])])
	_gate("1 not solvable: top route share <= %.2f" % MAX_TOP_ROUTE_SHARE, top_share <= MAX_TOP_ROUTE_SHARE,
		"mean top-route share %.3f" % top_share)

	# 2. Shocks create windows that rivals close
	var full: Dictionary = _shock_run(RIVALS.size())
	_gate("2 shock opens a window (excess >= %.2f)" % SHOCK_MIN_EXCESS, full["excess"] >= SHOCK_MIN_EXCESS,
		"pre %.2f peak %.2f excess %.2f" % [full["pre"], full["peak"], full["excess"]])
	_gate("2 window half-life in [%d, %d] weeks" % [HALF_LIFE_MIN, HALF_LIFE_MAX],
		full["half_life"] >= HALF_LIFE_MIN and full["half_life"] <= HALF_LIFE_MAX,
		"half-life %d weeks with rivals" % full["half_life"])
	# Window length is bounded by news lag + sailing time, not house count (HISTORY finding 4),
	# so test what competition should do: split the shock rent among more houses.
	var rent6: float = _shock_rent_per_house(RIVALS.size())
	var rent2: float = _shock_rent_per_house(2)
	_gate("2 competition dissipates the rent (per-house shock rent, 6 vs 2 rival houses)",
		rent2 > 0.0 and rent6 < rent2,
		"6 rivals: %.0f; 2 rivals: %.0f per house, mean of %d shock weeks" % [rent6, rent2, RENT_SHOCK_WEEKS.size()])

	# News speed, not house count, bounds the window (finding 4): slower letters, longer window.
	var fast: float = _shock_area(FAST_NEWS_DELAY)
	var slow: float = _shock_area(SLOW_NEWS_DELAY)
	_gate("2 faster news closes the window faster (26-week excess price, delay %d vs %d)" % [FAST_NEWS_DELAY, SLOW_NEWS_DELAY],
		fast < slow, "integrated excess %.2f vs %.2f, mean of %d shock weeks" % [fast, slow, RENT_SHOCK_WEEKS.size()])

	# 3. Information has value, but not unlimited value
	var ratio: float = _mean(profit["oracle"]) / maxf(_mean(profit["greedy"]), 1.0)
	_gate("3 info value: oracle/greedy in [%.2f, %.2f]" % [INFO_RATIO_MIN, INFO_RATIO_MAX],
		ratio >= INFO_RATIO_MIN and ratio <= INFO_RATIO_MAX, "ratio %.3f" % ratio)
	# Factors, paired by seed against the same house with none (the event timeline of a seed
	# does not depend on what the houses do, so the pairs share a world).
	var base: Array = []
	for seed_value in FACTOR_SEEDS:
		var at: int = SEEDS.find(seed_value)
		if at >= 0:
			base.append(profit["greedy"][at])
		else:
			var wb = _make_world(seed_value, "greedy", true, RIVALS.size())
			wb.run(WEEKS)
			base.append(Merchant.profit(wb.merchants[0]))
	var best_port: String = ""
	var best: Dictionary = {"mean": -INF, "se": 0.0, "ahead": 0.0}
	var worst_gain: float = INF
	var gains: PackedStringArray = PackedStringArray()
	for port in FACTOR_PORTS:
		var diffs: Array = []
		for i in FACTOR_SEEDS.size():
			var wf = _make_world(FACTOR_SEEDS[i], "greedy", true, RIVALS.size(), -1, [port])
			wf.run(WEEKS)
			diffs.append(Merchant.profit(wf.merchants[0]) - float(base[i]))
		var gain: float = _mean(diffs)
		var ahead: float = float(diffs.filter(func(d): return d > 0.0).size()) / float(diffs.size())
		gains.append("%s %+.0f (se %.0f, ahead %.0f%%)" % [port, gain, _se(diffs), 100.0 * ahead])
		worst_gain = minf(worst_gain, gain)
		if gain > float(best["mean"]):
			best = {"mean": gain, "se": _se(diffs), "ahead": ahead}
			best_port = port
	_gate("3 a well-placed factor pays its wages (best of %s: ahead on >= %.0f%% of %d seeds, gain > %.0f se)" % [
		", ".join(FACTOR_PORTS), 100.0 * FACTOR_MIN_AHEAD, FACTOR_SEEDS.size(), FACTOR_MIN_T],
		float(best["ahead"]) >= FACTOR_MIN_AHEAD and float(best["mean"]) > FACTOR_MIN_T * float(best["se"]),
		"paired net gain over plain greedy: %s; best %s" % [", ".join(gains), best_port])
	_gate("3 factor placement matters: a badly placed one loses", worst_gain < 0.0, "worst mean gain %+.0f" % worst_gain)

	# 4. No collapse
	_gate("4 no collapse: stocks finite and non-negative", sane, "")
	_gate("4 importers supplied in sailing season: capped share <= %.2f" % MAX_CAPPED_IMPORT_SHARE,
		_mean(capped) <= MAX_CAPPED_IMPORT_SHARE,
		"sailing season %.3f (all year incl. winter lay-up %.3f)" % [_mean(capped), _mean(capped_all)])

	# 5. Determinism
	var a = _make_world(3, "diversified", true, RIVALS.size())
	var b = _make_world(3, "diversified", true, RIVALS.size())
	a.run(WEEKS)
	b.run(WEEKS)
	_gate("5 determinism: same seed, same world", a.state_signature() == b.state_signature(), "")

	var failed: int = results.filter(func(r): return not r).size()
	print("\n=== Gate: %d passed, %d failed ===" % [results.size() - failed, failed])
	quit(0 if failed == 0 else 1)


func _make_world(seed_value: int, player_strategy: String, random_events: bool, n_rivals: int,
		letter_delay: int = -1, player_factors: Array = []):
	var w = World.new()
	var args: PackedStringArray = OS.get_cmdline_user_args()
	w.fringe_enabled = not ("--no-fringe" in args)
	for a in args:
		if a.begins_with("--fringe-rate="):
			w.fringe_rate = float(a.get_slice("=", 1))
		elif a.begins_with("--letter-delay="):
			w.letter_delay = int(a.get_slice("=", 1))
		elif a.begins_with("--winter-post="):
			w.post_in_winter = a.get_slice("=", 1) == "1"
		elif a.begins_with("--standing-orders="):
			w.standing_orders_enabled = a.get_slice("=", 1) == "1"
		elif a.begins_with("--wage="):
			w.factor_wage_per_week = float(a.get_slice("=", 1))
	if letter_delay >= 0:
		w.letter_delay = letter_delay
	w.setup(seed_value, random_events)
	w.add_merchant("player", player_strategy, "lubeck", 2, CAPITAL)["factors"] = player_factors.duplicate()
	for i in n_rivals:
		w.add_merchant("rival%d" % i, RIVALS[i][1], RIVALS[i][0], 2, CAPITAL)
	return w


# Wipe Bergen's grain in early summer of year 3 and time how fast trade refills it.
func _shock_run(n_rivals: int, shock_week: int = 2 * 52 + 16, apply_shock: bool = true,
		letter_delay: int = -1) -> Dictionary:
	var w = _make_world(1, "greedy", false, n_rivals, letter_delay)
	w.run(shock_week)
	var mk: Dictionary = w.markets["bergen"]["grain"]
	var h: PackedFloat64Array = w.history["bergen"]["grain"]
	var pre: float = 0.0
	for i in 10:
		pre += h[h.size() - 1 - i] / 10.0
	if apply_shock:
		mk["stock"] = 0.0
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
	var rent: float = 0.0
	for r in w.ledger:
		if r["dest"] == "bergen" and r["good"] == "grain" and int(r["week"]) >= shock_week 				and int(r["week"]) < shock_week + RENT_WINDOW:
			rent += float(r["profit"])
	var area: float = 0.0
	for i in range(shock_week, shock_week + RENT_WINDOW):
		area += (h[i] - pre) / pre
	return {"pre": pre, "peak": peak, "excess": (peak - pre) / pre, "half_life": half_life, "rent": rent,
		"area": area}


# Integrated 26-week excess Bergen grain price after the wipe, full rival field, mean over shock weeks.
func _shock_area(letter_delay: int) -> float:
	var total: float = 0.0
	for sw in RENT_SHOCK_WEEKS:
		total += _shock_run(RIVALS.size(), sw, true, letter_delay)["area"]
	return total / float(RENT_SHOCK_WEEKS.size())


# House profit on grain landed in Bergen after the shock, net of the same window unshocked,
# split over every house in the field (player + rivals) and averaged over shock weeks.
func _shock_rent_per_house(n_rivals: int) -> float:
	var total: float = 0.0
	for sw in RENT_SHOCK_WEEKS:
		total += _shock_run(n_rivals, sw, true)["rent"] - _shock_run(n_rivals, sw, false)["rent"]
	return total / float(RENT_SHOCK_WEEKS.size() * (n_rivals + 1))


func _top_route_share(w, totals: Dictionary) -> float:
	var by_route: Dictionary = {}
	var total: float = 0.0
	for r in w.ledger:
		if int(r["week"]) >= STEADY_FROM and float(r["profit"]) > 0.0:
			by_route[r["key"]] = by_route.get(r["key"], 0.0) + float(r["profit"])
			totals[r["key"]] = totals.get(r["key"], 0.0) + float(r["profit"])
			total += float(r["profit"])
	var top: float = 0.0
	for k in by_route:
		top = maxf(top, by_route[k])
	return top / maxf(total, 1.0)


# Share of pure-import market-weeks (no local production) at the price cap, final two years.
# sailing_only skips the winter lay-up, when scarcity in import towns is intended.
func _capped_import_share(w, sailing_only: bool) -> float:
	var at_cap: int = 0
	var n: int = 0
	for c in w.city_ids:
		for g in w.markets[c]:
			var mk: Dictionary = w.markets[c][g]
			if float(mk["q0"]) > 0.0:
				continue
			var h: PackedFloat64Array = w.history[c][g]
			for i in range(h.size() - 104, h.size()):
				if sailing_only and i % World.WEEKS_PER_YEAR >= World.WINTER_START_WEEK:
					continue
				n += 1
				if h[i] >= 0.99 * float(mk["base"]) * Market.P_MAX:
					at_cap += 1
	return float(at_cap) / maxf(float(n), 1.0)


func _stocks_sane(w) -> bool:
	for c in w.city_ids:
		for g in w.markets[c]:
			var s: float = w.markets[c][g]["stock"]
			if is_nan(s) or is_inf(s) or s < 0.0:
				return false
	return true


func _print_top_routes(totals: Dictionary, n: int) -> void:
	var keys: Array = totals.keys()
	keys.sort_custom(func(a, b): return totals[a] > totals[b])
	var sum: float = 0.0
	for k in keys:
		sum += totals[k]
	for i in mini(n, keys.size()):
		print("  %-28s %5.1f%%" % [keys[i], 100.0 * totals[keys[i]] / sum])


func _gate(label: String, ok: bool, detail: String) -> void:
	results.append(ok)
	print("%s  %s  %s" % ["PASS" if ok else "FAIL", label, detail])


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


func _fmt(xs: Array) -> String:
	return ", ".join(xs.map(func(x): return "%.0f" % x))
