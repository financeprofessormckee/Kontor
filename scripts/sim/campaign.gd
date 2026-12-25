extends RefCounted

# The campaign's spine (ROADMAP §1.2): four laurels, one per ledger, judged at the Peace of
# Stralsund, and two ways to lose before it. Everything here reads the world and changes nothing.
# The laurels' thresholds are tuned in tests/balance/run_campaign_gate.gd, and only there.

const Merchant = preload("res://scripts/sim/merchant.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")

const PEACE_WEEK: int = 520            # the spring opening of 1370
const BANS_TO_LOSE: int = 2
const COIN_RANK: int = 3               # Coin: among the richest so many houses by worth
const MIN_LOYALTY: float = 55.0        # House: the mean loyalty of its people, and
const LOYAL_FROM_YEAR: int = 8         # no man deserted since the start of this year (0 is 1360)
const MIN_FRIENDS: int = 1             # Rivals: at least so many old friends, and no enemy
const DESERTIONS: Array = ["master_left", "last_master_left", "factor_left"]   # kinds in the house's log


# What a house has gained since the start, its cogs counted at what the yard would give for them, less
# what it has borrowed.
static func worth(m: Dictionary) -> float:
	var w: float = Merchant.profit(m) + House.COG_RESALE * float(m["ships"].size())
	if m.has("house"):
		for debt in m["house"]["debts"]:
			w -= float(debt["owed"])
	return w


# Where a house stands among them all by worth; 1 is the richest.
static func rank(world, m: Dictionary) -> int:
	var place: int = 1
	var own: float = worth(m)
	for other in world.merchants:
		if worth(other) > own:
			place += 1
	return place


# How many men have left the house's service of their own will since the year the House laurel counts from.
static func deserted(world, m: Dictionary) -> int:
	return m["house"]["log"].filter(func(line):
		return DESERTIONS.has(line.get("kind", "")) and int(line["week"]) >= LOYAL_FROM_YEAR * world.WEEKS_PER_YEAR).size()


# Houses that were friends when the last lay-up began and still are: a friendship bought with the last
# winter's gifts is not one the Peace can be trusted to.
static func old_friends(m: Dictionary) -> int:
	return m["house"]["old_friends"].filter(func(id): return House.relation(m, id) >= House.FRIEND).size()


# ledger -> {"held", "reason"}: the four laurels as things stand.
static func laurels(world, m: Dictionary) -> Dictionary:
	var h: Dictionary = m["house"]
	var place: int = rank(world, m)
	var loyalty: float = House.mean_loyalty(m, h.get("recalled_loyalty", []))
	var gone: int = deserted(world, m)
	var from: int = world.START_YEAR + LOYAL_FROM_YEAR
	var service: String = "no desertion from %d on" % from
	if gone > 0:
		service = "%s deserted since %d" % ["a man has" if gone == 1 else "%d men have" % gone, from]
	elif world.week >= LOYAL_FROM_YEAR * world.WEEKS_PER_YEAR:
		service = "no man has deserted since %d" % from
	var friends: int = old_friends(m)
	var enemies: int = House.enemies(m)
	var seated: bool = h["office"] != "kaufmann"
	return {
		"coin": {"held": place <= COIN_RANK,
			"reason": "number %d of %d houses by worth; the first %d hold it" % [place, world.merchants.size(), COIN_RANK]},
		"house": {"held": loyalty >= MIN_LOYALTY and gone == 0,
			"reason": "%s %d, and %d is asked; %s" % [
				"loyalty in service and at recall" if h.has("recalled_loyalty") else "loyalty",
				floori(loyalty), roundi(MIN_LOYALTY), service]},
		"standing": {"held": seated and h["banned"].is_empty(),
			"reason": "put out of the Hanse" if not h["banned"].is_empty() else ("you sit in the Rat" if seated else "a seat in the Rat is asked")},
		"rivals": {"held": friends >= MIN_FRIENDS and enemies == 0,
			"reason": "%d friend%s from before the last lay-up, and %d asked; %s" % [friends, "" if friends == 1 else "s", MIN_FRIENDS,
				"no enemy" if enemies == 0 else ("1 enemy, and none allowed" if enemies == 1 else "%d enemies, and none allowed" % enemies)]},
	}


# {"over", "kind"}: "expelled" (a second Verhansung, at once), "ruined" (in debt at a spring opening) or
# "peace" (the campaign is played out). The last two wait until the house's letters are answered, so that
# creditors who write in the last week of winter can still be met.
static func status(world, m: Dictionary) -> Dictionary:
	if int(m["house"]["bans"]) >= BANS_TO_LOSE:
		return {"over": true, "kind": "expelled"}
	if Dilemmas.waiting(world, m).is_empty():
		if world.week % world.WEEKS_PER_YEAR == 0 and float(m["capital"]) < 0.0:
			return {"over": true, "kind": "ruined"}
		if world.week >= PEACE_WEEK:
			return {"over": true, "kind": "peace"}
	return {"over": false, "kind": ""}


# How the campaign ended, as keys into data/endings.json: {"kind", "laurels" (ledger -> held), "tier" (how
# many are held; 0 for a house that lost), "office", "deeds"}.
static func ending(world, m: Dictionary) -> Dictionary:
	var h: Dictionary = m["house"]
	var kind: String = status(world, m)["kind"]
	var held: Dictionary = {}
	var won: int = 0
	var now: Dictionary = laurels(world, m)
	for k in now:
		held[k] = kind == "peace" and now[k]["held"]
		won += 1 if held[k] else 0
	var deeds: Array = []
	if not h["exempt"].is_empty():
		deeds.append("ran_embargo")
	for flag in ["hull_1368", "sealed"]:   # raised by the chronicle's letters (ROADMAP Phase 6)
		if h["flags"].has(flag):
			deeds.append(flag)
	return {"kind": kind, "laurels": held, "tier": won, "office": h["office"], "deeds": deeds}
