extends SceneTree

# Campaign GATE: are the four laurels (campaign.gd) a goal worth playing for? It plays the game's own
# world (main.new_world) to the Peace under each rule of answering letters and one that does not try:
# "passive" takes the first open option and holds no council. A house that loses stops there, and
# holds no laurel. Standard retains the original pooled checks. Easy and Hard each have a victory
# target and require the simulation invariants. Their other rows are reported for comparison.
# Run: godot --headless --path kontor-prototype --script res://tests/balance/run_campaign_gate.gd
#      add `-- --seeds=2` for a quicker run, `-- --first=19 --seeds=6` for seeds 19 to 24,
#      or `-- --difficulty=easy` / `-- --difficulty=hard` for the other casts.

const Main = preload("res://scripts/ui/main.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Campaign = preload("res://scripts/sim/campaign.gd")
const Chronicle = preload("res://scripts/sim/chronicle.gd")
const PolicyGate = preload("res://tests/balance/run_policy_gate.gd")

const SEEDS: int = 12
const RULES: Array = ["coin", "house", "standing", "rivals", "balanced", "passive"]
const ONE_LEDGER: Array = ["coin", "house", "standing", "rivals"]
const OFFICE_LETTERS: Array = ["rat_seat", "burgermeister", "office_burden", "rat_vote", "rat_suit"]

const VICTORY: int = 3                  # laurels for a first house of the Hanse
const MIN_BALANCED_WINS: float = 0.5    # share of seeds on which balanced earns them
const MAX_ONE_LEDGER_WINS: float = 0.25
const PASSIVE_LAURELS: int = 2          # a house that does not try holds at most these
const MIN_PASSIVE_HELD_DOWN: float = 0.75
const MIN_COIN_LOSSES: float = 1.0 / 3.0
const LAUREL_SHARE: Array = [0.30, 0.95]   # of seeds on which balanced holds each: none free, none impossible

var results: Array = []
var comparison: bool = false


func _initialize() -> void:
	var count: int = SEEDS
	var first: int = 1
	var difficulty: String = "standard"
	var creditor_samples: bool = "--creditor-samples" in OS.get_cmdline_user_args()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			count = int(a.get_slice("=", 1))
		elif a.begins_with("--first="):
			first = int(a.get_slice("=", 1))
		elif a.begins_with("--difficulty="):
			difficulty = a.get_slice("=", 1)
	if difficulty not in ["easy", "standard", "hard"] or count < 1:
		push_error("Expected --difficulty=easy|standard|hard and a positive seed count.")
		quit(2)
		return
	comparison = difficulty != "standard"
	if comparison:
		print("Campaign cast: %s" % difficulty)
	var seeds: Array = range(first, first + count)
	print("=== Kontor campaign gate (seeds %d to %d, %d rules, to the Peace) ===" % [first, first + count - 1, RULES.size()])
	print("\nAt the end of each campaign. Laurels: C coin, H house, S standing, R rivals. Friends: from before the last lay-up.")
	print("  %-9s %4s  %-8s %4s  %-7s %4s %7s %8s %8s %-13s %7s %7s %4s %7s" % ["rule", "seed", "end", "week", "laurels",
		"rank", "worth", "loyalty", "deserted", "office", "friends", "enemies", "bans", "letters"])
	var runs: Dictionary = {}
	var conserved: bool = true
	var sound: bool = true
	for rule in RULES:
		runs[rule] = []
		for s in seeds:
			var r: Dictionary = _run(s, rule, difficulty)
			runs[rule].append(r)
			conserved = conserved and absf(r["residual"]) < 1e-6
			sound = sound and r["sound"]
			print("  %-9s %4d  %-8s %4d  %-7s %4d %7d %8.1f %8d %-13s %7d %7d %4d %7d" % [rule, s, r["kind"], r["week"], _letters_of(r["laurels"]),
				r["rank"], roundi(r["worth"]), r["loyalty"], r["deserted"], r["office"], r["friends"], r["enemies"], r["bans"], r["letters"]])
			if creditor_samples and not r["creditor_shares"].is_empty():
				print("  creditors %s seed %d: %s debt/scale" % [rule, s, r["creditor_shares"]])

	print("\nLaurels held at the Peace (seeds of %d), and mean:" % count)
	for rule in RULES:
		print("  %-9s coin %d  house %d  standing %d  rivals %d   mean %.1f   lost %d" % [rule, _holding(runs[rule], "coin"), _holding(runs[rule], "house"),
			_holding(runs[rule], "standing"), _holding(runs[rule], "rivals"),
			runs[rule].reduce(func(sum, r): return sum + r["tier"], 0) / float(count), _lost(runs[rule])])
	print("")

	var wins: Callable = func(rule): return runs[rule].filter(func(r): return r["tier"] >= VICTORY).size()
	var victory_share: float = {"easy": 2.0 / 3.0, "standard": MIN_BALANCED_WINS, "hard": 1.0 / 3.0}[difficulty]
	var victory_target: String = {"easy": "two thirds of", "standard": "half", "hard": "a third of"}[difficulty]
	_gate("1 balanced holds %d laurels on at least %s the seeds" % [VICTORY, victory_target],
		wins.call("balanced") >= victory_share * count, "%d of %d" % [wins.call("balanced"), count], true)
	for rule in ONE_LEDGER:
		_gate("2 always-%s holds %d on at most a quarter" % [rule, VICTORY], wins.call(rule) <= MAX_ONE_LEDGER_WINS * count,
			"%d of %d" % [wins.call(rule), count])
	var down: int = runs["passive"].filter(func(r): return r["tier"] <= PASSIVE_LAURELS).size()
	_gate("3 passive holds at most %d on at least three quarters" % PASSIVE_LAURELS, down >= MIN_PASSIVE_HELD_DOWN * count, "%d of %d" % [down, count])
	_gate("4 balanced never loses", _lost(runs["balanced"]) == 0, "%d of %d" % [_lost(runs["balanced"]), count])
	_gate("4 always-coin loses on at least a third", _lost(runs["coin"]) >= MIN_COIN_LOSSES * count, "%d of %d" % [_lost(runs["coin"]), count])
	for k in Dilemmas.LEDGERS:
		var share: float = _holding(runs["balanced"], k) / float(count)
		_gate("5 balanced holds the %s laurel on 30%% to 95%% of seeds" % k, share >= LAUREL_SHARE[0] and share <= LAUREL_SHARE[1],
			"%d of %d" % [_holding(runs["balanced"], k), count])
	_gate("6 determinism: same seed and rule, same world",
		_run(seeds[0], "balanced", difficulty)["signature"] == runs["balanced"][0]["signature"], "", true)
	_gate("6 goods conserved", conserved, "", true)
	_gate("6 stocks finite and not negative, every week", sound, "", true)
	_chronicle_rows(runs)
	_phase_seven_rows(runs, first)

	var failed: int = results.filter(func(r): return not r).size()
	print("\n=== Campaign gate: %d passed, %d failed ===" % [results.size() - failed, failed])
	quit(0 if failed == 0 else 1)


func _phase_seven_rows(runs: Dictionary, first: int) -> void:
	var balanced: Array = runs["balanced"]
	var count: int = balanced.size()
	var passive_standing: int = _holding(runs["passive"], "standing")
	var rivals_coin: int = _holding(runs["rivals"], "coin")
	var balanced_coin: int = _holding(balanced, "coin")
	var balanced_worth: float = balanced.reduce(func(sum, r): return sum + r["worth"], 0.0)
	var rivals_worth: float = runs["rivals"].reduce(func(sum, r): return sum + r["worth"], 0.0)
	var worth_ratio: float = 100.0 * rivals_worth / balanced_worth
	_gate("Phase 7 passive Standing", passive_standing * 2 <= count, "%d of %d" % [passive_standing, count])
	_gate("Phase 7 always-rivals Coin", rivals_coin <= balanced_coin, "%d of %d" % [rivals_coin, count])
	print("  Phase 7 balanced Coin: %d of %d" % [balanced_coin, count])
	_gate("Phase 7 always-rivals worth below balanced", rivals_worth < balanced_worth, "%.1f%% of balanced" % worth_ratio)
	# The fresh seed run measures the office and friendship targets. Deck coverage and
	# option use are measured over the full twelve-seed pool.
	if first != 1 or count != SEEDS:
		return
	var ordinary: Array = []
	var unseen: Array = []
	var unchosen: Array = []
	var options: int = 0
	var picked: Dictionary = {}
	for rule in RULES:
		for r in runs[rule]:
			picked.merge(r["picked"])
	for spec in Dilemmas.load_deck():
		var id: String = spec["id"]
		if not spec.get("once", false) and not spec.get("per_ban", false) and not OFFICE_LETTERS.has(id):
			ordinary.append(id)
		var seen: bool = false
		for i in spec["options"].size():
			options += 1
			if picked.has("%s|%d" % [id, i]):
				seen = true
			else:
				unchosen.append("%s|%d" % [id, i])
		if not seen:
			unseen.append(id)
	var staged: bool = unseen.has("creditors") and PolicyGate._creditors_write(first)
	if staged:
		unseen.erase("creditors")
	var pace: float = balanced.reduce(func(sum, r): return sum + 52.0 * r["letters"] / r["week"], 0.0) / count
	var varied: int = balanced.filter(func(r): return ordinary.all(func(id): return r["written"].get(id, 0) <= 3)).size()
	_gate("Phase 7 balanced letters a year in [6, 9]", pace >= 6.0 and pace <= 9.0, "%.2f" % pace)
	_gate("Phase 7 ordinary letters repeat at most three times on most balanced seeds", varied * 2 > count,
		"%d of %d" % [varied, count])
	_gate("Phase 7 every letter is written", unseen.is_empty(),
		"never written: %s%s" % [str(unseen), "; creditors staged with the house stripped of coin" if staged else ""])
	_gate("Phase 7 unchosen options at most 15%", float(unchosen.size()) / options <= 0.15,
		"%d of %d: %s" % [unchosen.size(), options, str(unchosen)])


# The chronicle's letters, in the campaigns that came to the Peace: never twice, and exactly once unless the
# letter waits on the house's name or office or on an earlier answer. Such a letter must still reach some house.
func _chronicle_rows(runs: Dictionary) -> void:
	var kinds: Array = Chronicle.narrative_kinds(Main.new_world(1))
	var wrong: Array = []
	var never: Array = []
	for spec in Dilemmas.load_deck():
		if not kinds.has(spec["trigger"].get("kind", "")):
			continue
		var sure: bool = not ["flag", "min_standing", "office"].any(func(k): return spec.get("when", {}).has(k))
		var total: int = 0
		for rule in runs:
			for r in runs[rule]:
				var n: int = int(r["written"].get(spec["id"], 0))
				total += n
				if r["kind"] == "peace" and (n > 1 or (sure and n != 1)):
					wrong.append("%s (%s) %d" % [spec["id"], rule, n])
		if total == 0:
			never.append(spec["id"])
	_gate("7 each chronicle letter comes once in a campaign", wrong.is_empty(), str(wrong))
	_gate("7 each chronicle letter reaches some house", never.is_empty(), str(never))


# One campaign, played until it is over.
func _run(seed_value: int, rule: String, difficulty: String) -> Dictionary:
	var w = Main.new_world(seed_value, difficulty)
	var m: Dictionary = w.merchants[0]
	var sound: bool = true
	while not Campaign.status(w, m)["over"]:
		w.tick()
		for c in w.city_ids:
			for g in w.markets[c]:
				sound = sound and is_finite(w.markets[c][g]["stock"]) and w.markets[c][g]["stock"] >= 0.0
		for letter in Dilemmas.waiting(w, m, true):
			Dilemmas.answer(w, letter, _first_open(letter) if rule == "passive" else Dilemmas.choose(w, m, letter, rule))
		if rule != "passive":
			Dilemmas.council(w, m, rule)
	var e: Dictionary = Campaign.ending(w, m)
	var written: Dictionary = {}
	var picked: Dictionary = {}
	var creditor_shares: Array = []
	for a in m["house"]["answers"]:
		written[a["id"]] = int(written.get(a["id"], 0)) + 1
		picked["%s|%d" % [a["id"], a["option"]]] = true
		if a["id"] == "creditors":
			creditor_shares.append(float(a["ctx"]["debt"]) / float(a["ctx"]["scale"]))
	return {"kind": e["kind"], "week": w.week, "laurels": e["laurels"], "tier": e["tier"], "rank": Campaign.rank(w, m), "worth": Campaign.worth(m),
		"loyalty": House.mean_loyalty(m), "deserted": Campaign.deserted(w, m), "office": m["house"]["office"], "friends": Campaign.old_friends(m),
		"enemies": House.enemies(m), "bans": m["house"]["bans"], "letters": m["house"]["answers"].size(),
		"residual": w.conservation_residual(), "sound": sound, "written": written, "picked": picked,
		"creditor_shares": creditor_shares, "signature": w.state_signature()}


func _first_open(letter: Dictionary) -> int:
	for i in letter["options"].size():
		if letter["options"][i]["locked"] == "":
			return i
	return -1


func _letters_of(laurels: Dictionary) -> String:
	var t: String = ""
	for k in Dilemmas.LEDGERS:
		t += k[0].to_upper() if laurels[k] else "."
	return t


func _holding(rows: Array, ledger: String) -> int:
	return rows.filter(func(r): return r["laurels"][ledger]).size()


func _lost(rows: Array) -> int:
	return rows.filter(func(r): return r["kind"] != "peace").size()


func _gate(label: String, passed: bool, detail: String, all_casts: bool = false) -> void:
	var required: bool = not comparison or all_casts
	if required:
		results.append(passed)
	var verdict: String = "PASS" if passed else "FAIL"
	print("%s  %s  %s" % [verdict if required else "INFO " + verdict, label, detail])
