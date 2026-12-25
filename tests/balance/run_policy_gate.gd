extends SceneTree

# Head-of-house GATE: is the loop of letters solvable by one rule? The trade gate asks that no
# fixed route beat an adaptive house; this one asks that no house which always favours one
# ledger beat a house that balances the four (GAME_DESIGN §10, Kontor/REFERENCE.md).
# Every house here trades the same way (greedy captains) and differs only in how it answers
# letters and holds its winter council (Dilemmas.choose, Dilemmas.council). It faces the living cast
# (rivals.gd): six houses that answer their own letters and grow their own fleets, through the ten
# years of the campaign (chronicle.gd).
# Run: godot --headless --path kontor-prototype --script res://tests/balance/run_policy_gate.gd
#      add `-- --seeds=3` for a quicker, rougher run.

const World = preload("res://scripts/sim/world.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Rivals = preload("res://scripts/sim/rivals.gd")
const Chronicle = preload("res://scripts/sim/chronicle.gd")

const SEEDS: Array = [1, 2, 3, 4, 5, 6]
const WEEKS: int = 520
const YEARS: float = 10.0
const POLICIES: Array = ["coin", "house", "standing", "rivals", "balanced"]
const COGS: int = 2
const CAPITAL: float = 2000.0
const EARLY: Array = [0, 156]     # years 1 to 3 and 8 to 10, for the report on profit per cog
const LATE: Array = [364, 520]

# Guidelines, not exact targets: bands wide enough to survive retuning the deck.
const MAX_SEEDS_AHEAD: float = 0.5        # a one-ledger house may beat the balanced one on at most this share of seeds
const MIN_COIN_PUNISHED: float = 0.5      # share of seeds on which the always-coin house is put out or deserted
const LETTERS_PER_YEAR: Array = [4.0, 12.0]   # around the 6 to 10 target
const MAX_UNCHOSEN_SHARE: float = 0.25    # options no rule ever takes, as a share of all options

var results: Array = []


func _initialize() -> void:
	var seeds: Array = SEEDS
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			seeds = SEEDS.slice(0, int(a.get_slice("=", 1)))
	print("=== Kontor head-of-house gate (%d seeds x %d weeks, %d policies) ===" % [seeds.size(), WEEKS, POLICIES.size()])
	var stats: Dictionary = {}
	var chosen: Dictionary = {}    # "letter|option" -> {policy: times}
	var plain: Array = []
	var conserved: bool = true
	for seed_value in seeds:
		plain.append(_run(seed_value, "")["worth"])
	for policy in POLICIES:
		stats[policy] = []
		for seed_value in seeds:
			var r: Dictionary = _run(seed_value, policy)
			stats[policy].append(r)
			conserved = conserved and absf(r["residual"]) < 1e-6
			for key in r["chosen"]:
				if not chosen.has(key):
					chosen[key] = {}
				chosen[key][policy] = int(chosen[key].get(policy, 0)) + int(r["chosen"][key])

	print("\nThe same Lübeck house over ten years, by how it answers (means over seeds):")
	print("  %-10s %9s %6s %9s %8s %8s %6s %8s %8s" % ["policy", "worth", "cogs", "standing", "loyalty", "rivals", "bans", "deserted", "letters"])
	print("  %-10s %9.0f" % ["no layer", _mean(plain)])
	for policy in POLICIES:
		var rows: Array = stats[policy]
		print("  %-10s %9.0f %6.1f %9.0f %8.0f %8.0f %6.1f %8.1f %8.1f" % [policy, _col(rows, "worth"), _col(rows, "cogs"),
			_col(rows, "standing"), _col(rows, "loyalty"), _col(rows, "relation"), _col(rows, "bans"), _col(rows, "deserted"),
			_col(rows, "letters")])
	for policy in POLICIES:
		print("  %-10s worth per seed %s" % [policy, str(stats[policy].map(func(r): return roundi(r["worth"])))])

	_report(stats, seeds.size())

	# 1. Not solvable by one ledger.
	for policy in POLICIES:
		if policy == "balanced":
			continue
		var ahead: int = 0
		for i in seeds.size():
			ahead += 1 if float(stats[policy][i]["worth"]) > float(stats["balanced"][i]["worth"]) else 0
		_gate("1 always-%s does not beat balanced" % policy, float(ahead) / seeds.size() <= MAX_SEEDS_AHEAD,
			"ahead on %d of %d seeds; mean %.0f vs %.0f" % [ahead, seeds.size(), _col(stats[policy], "worth"), _col(stats["balanced"], "worth")])

	# 2. The house that only counts coin is seen to pay for it.
	var punished: int = 0
	for r in stats["coin"]:
		punished += 1 if int(r["bans"]) > 0 or int(r["deserted"]) > 0 else 0
	_gate("2 always-coin is put out of the Hanse or deserted", float(punished) / seeds.size() >= MIN_COIN_PUNISHED,
		"on %d of %d seeds" % [punished, seeds.size()])

	# 3. Letters come at the pace of the yearly loop.
	var pace: float = _col(stats["balanced"], "letters") / YEARS
	_gate("3 letters a year in [%.0f, %.0f]" % LETTERS_PER_YEAR, pace >= LETTERS_PER_YEAR[0] and pace <= LETTERS_PER_YEAR[1],
		"%.1f a year (balanced)" % pace)

	# 4. No dead options: each should be some rule's answer some of the time.
	var deck: Array = Dilemmas.load_deck()
	var options: int = 0
	var unchosen: Array = []
	var unseen: Array = []
	for spec in deck:
		var seen: bool = false
		for i in spec["options"].size():
			options += 1
			var key: String = "%s|%d" % [spec["id"], i]
			seen = seen or chosen.has(key)
			if not chosen.has(key):
				unchosen.append("%s: %s" % [spec["id"], spec["options"][i]["label"]])
		if not seen:
			unseen.append(spec["id"])
	_gate("4 options no rule ever takes <= %.0f%%" % (MAX_UNCHOSEN_SHARE * 100.0), float(unchosen.size()) / options <= MAX_UNCHOSEN_SHARE,
		"%d of %d" % [unchosen.size(), options])
	for line in unchosen:
		print("        never taken: %s" % line)
	# No house that trades comes near to wanting coin, so the creditors' letter is tried on one made poor.
	var staged: bool = unseen.has("creditors")
	if staged and _creditors_write(seeds[0]):
		unseen.erase("creditors")
	_gate("4 every letter was written at least once", unseen.is_empty(), "never written: %s%s" % [str(unseen),
		"; creditors only to a house stripped of its coin for the test" if staged else ""])
	print("  Phase 7 always-rivals worth: %.1f%% of balanced (policy target 50–80%%)" %
		(100.0 * _col(stats["rivals"], "worth") / _col(stats["balanced"], "worth")))

	# 5. Determinism and conservation with the layer on.
	_gate("5 determinism: same seed and rule, same world", _run(seeds[0], "balanced")["signature"] == stats["balanced"][0]["signature"], "")
	_gate("5 goods conserved under letters", conserved, "")

	var failed: int = results.filter(func(r): return not r).size()
	print("\n=== Policy gate: %d passed, %d failed ===" % [results.size() - failed, failed])
	quit(0 if failed == 0 else 1)


# Whether a house stripped of its coin in its first lay-up hears from its creditors.
static func _creditors_write(seed_value: int) -> bool:
	var w = World.new()
	w.setup(seed_value, true)
	Chronicle.begin(w)
	var m: Dictionary = w.add_merchant("player", "greedy", "lubeck", COGS, CAPITAL)
	Rivals.add_cast(w, COGS, CAPITAL)
	w.house_layer_enabled = true
	House.setup(w, m)
	for i in w.WEEKS_PER_YEAR:
		if w.is_winter():
			m["capital"] = 0.0
		w.tick()
		if Dilemmas.waiting(w, m).any(func(l): return l["id"] == "creditors"):
			return true
		Dilemmas.answer_all(w, m, "balanced")
	return false


# Ten years of one house. `policy` "" is the house with no house layer at all, for reference.
func _run(seed_value: int, policy: String) -> Dictionary:
	var w = World.new()
	w.setup(seed_value, true)
	Chronicle.begin(w)
	var m: Dictionary = w.add_merchant("player", "greedy", "lubeck", COGS, CAPITAL)
	Merchant.hire_factor(m, "bruges")   # a Bruges factor from the start (the no-layer reference too),
	                                    # so the factor letters (poach, factor_share) are exercised.
	Rivals.add_cast(w, COGS, CAPITAL)
	w.house_layer_enabled = true
	if policy == "":
		w.run(WEEKS)
		return {"worth": Merchant.profit(m)}
	House.setup(w, m)
	var chosen: Dictionary = {}
	var cog_weeks: Dictionary = {"own": [0, 0], "all": [0, 0]}   # in EARLY and in LATE
	var seat_year: int = -1    # when the house first sat in the Rat
	var mayor: bool = false
	for i in WEEKS:
		for span in 2:
			var years: Array = [EARLY, LATE][span]
			if i >= years[0] and i < years[1]:
				cog_weeks["own"][span] += m["ships"].size()
				cog_weeks["all"][span] += _afloat(w)
		w.tick()
		Dilemmas.answer_all(w, m, policy)
		Dilemmas.council(w, m, policy)
		if seat_year < 0 and m["house"]["office"] != "kaufmann":
			seat_year = w.START_YEAR + w.week / w.WEEKS_PER_YEAR
		mayor = mayor or m["house"]["office"] == "burgermeister"
	for answer in m["house"]["answers"]:
		var key: String = "%s|%d" % [answer["id"], answer["option"]]
		chosen[key] = int(chosen.get(key, 0)) + 1
	var per_cog: Dictionary = {}
	for who in cog_weeks:
		per_cog[who] = [_per_cog(w, m, who, EARLY, cog_weeks[who][0]), _per_cog(w, m, who, LATE, cog_weeks[who][1])]
	var rivals: Array = w.merchants.slice(1).map(func(r): return {"worth": Merchant.profit(r), "cogs": r["ships"].size(),
		"bans": r["house"]["bans"]})
	var bans: int = 0
	var deserted: int = 0
	for line in m["house"]["log"]:
		bans += 1 if line["text"].begins_with("Verhansung") else 0
		deserted += 1 if line["text"].contains("has left you") or line["text"].contains("has left your service") else 0
	return {"worth": Merchant.profit(m), "cogs": m["ships"].size(), "standing": m["house"]["standing"],
		"loyalty": House.mean_loyalty(m), "relation": House.mean_relation(m), "bans": bans, "deserted": deserted,
		"letters": m["house"]["answers"].size(), "chosen": chosen, "residual": w.conservation_residual(),
		"signature": w.state_signature(), "per_cog": per_cog, "afloat": _afloat(w), "rivals": rivals,
		"seat_year": seat_year, "mayor": mayor, "office": m["house"]["office"]}


func _afloat(w) -> int:
	var n: int = 0
	for m in w.merchants:
		n += m["ships"].size()
	return n


# Voyage profit a cog-year over the weeks of `years`, less the lay-up's upkeep: what one more cog
# earns its house. The cog's own price is left out. `who` is "own" (the house `m`) or "all".
func _per_cog(w, m: Dictionary, who: String, years: Array, cog_weeks: int) -> float:
	var profit: float = 0.0
	for v in w.ledger:
		if int(v["week"]) >= years[0] and int(v["week"]) < years[1] and (who == "all" or v["merchant"] == m["id"]):
			profit += float(v["profit"])
	return profit / maxf(1.0, cog_weeks / float(w.WEEKS_PER_YEAR)) - House.COG_UPKEEP


# Measurements with no threshold: what each one-ledger rule is worth against the balanced one, how
# a cog's earnings fall as the fleets grow, and how the six rivals fare.
func _report(stats: Dictionary, seeds: int) -> void:
	print("\nWorth against balanced (target 50% to 80%, means and per seed):")
	for policy in POLICIES:
		if policy != "balanced":
			print("  %-10s %4.0f%%  %s" % [policy, 100.0 * _col(stats[policy], "worth") / _col(stats["balanced"], "worth"),
				str(range(seeds).map(func(i): return roundi(100.0 * float(stats[policy][i]["worth"]) / float(stats["balanced"][i]["worth"]))))])
	print("Profit per cog-year net of upkeep, years 1-3 and 8-10 (late, per seed), and cogs afloat at the end:")
	for policy in POLICIES:
		var rows: Array = stats[policy]
		for who in ["own", "all"]:
			print("  %-10s %-4s %6.0f %6.0f  %s%s" % [policy, who, _mean(rows.map(func(r): return r["per_cog"][who][0])),
				_mean(rows.map(func(r): return r["per_cog"][who][1])), str(rows.map(func(r): return roundi(r["per_cog"][who][1]))),
				"  %.1f afloat" % _col(rows, "afloat") if who == "all" else ""])
	print("Office: seeds on which the house ever sat in the Rat, sits there at the end, was ever Bürgermeister; and the years of the first seat:")
	for policy in POLICIES:
		var rows: Array = stats[policy]
		print("  %-10s %d, %d, %d of %d  %s" % [policy, rows.filter(func(r): return r["seat_year"] >= 0).size(),
			rows.filter(func(r): return r["office"] != "kaufmann").size(), rows.filter(func(r): return r["mayor"]).size(), seeds,
			str(rows.filter(func(r): return r["seat_year"] >= 0).map(func(r): return r["seat_year"]))])
	print("The rivals beside the balanced house (means over seeds):")
	for i in Rivals.CAST.size():
		var rows: Array = stats["balanced"].map(func(r): return r["rivals"][i])
		print("  %-20s %-9s %8.0f  %4.1f cogs  %4.1f bans" % [Rivals.CAST[i]["name"], Rivals.CAST[i]["temper"],
			_col(rows, "worth"), _col(rows, "cogs"), _col(rows, "bans")])
	print("")


func _gate(label: String, passed: bool, detail: String) -> void:
	results.append(passed)
	print("%s  %s  %s" % ["PASS" if passed else "FAIL", label, detail])


func _mean(values: Array) -> float:
	var s: float = 0.0
	for v in values:
		s += float(v)
	return s / maxf(1.0, float(values.size()))


func _col(rows: Array, key: String) -> float:
	return _mean(rows.map(func(r): return r[key]))
