extends RefCounted

# The head-of-house layer (GAME_DESIGN §10). Beside coin (m["capital"]) a house keeps three more
# ledgers in m["house"]: its people, its standing in the league and its relations with the other
# houses. Any merchant can carry one (setup); a merchant without one trades exactly as before,
# which keeps the balance gate's output unchanged. Letters (dilemmas.gd) move the ledgers, and
# the ledgers reach the economy through world.closed_to, world.toll_for, the pirate roll,
# wages, standing orders, news and shares.

const Chronicle = preload("res://scripts/sim/chronicle.gd")

const KONTOR_PORTS: Array = ["bergen", "novgorod", "bruges"]   # where a lord's privileges are at stake
const START_STANDING: float = 50.0
const START_LOYALTY: float = 60.0
const VERHANSUNG_BELOW: float = 15.0   # standing under this puts the house out of the Hanse
const VERHANSUNG_WEEKS: int = 52
const STANDING_AFTER_BAN: float = 30.0
const FRIEND: float = 40.0             # a house this warm shares its letters
const ENEMY: float = -40.0             # a house this cold denounces you
const DISLOYAL: float = 30.0           # under this a factor or captain skims
const DEVOTED: float = 75.0            # over this a captain fights for the cargo
const DESERTS_BELOW: float = 15.0      # under this he leaves at the lay-up
const FACTOR_SKIM: float = 0.2         # a disloyal factor's purchases cost this much more
const CAPTAIN_SKIM: float = 0.15       # a disloyal captain's share of a voyage's profit
const DEVOTED_RISK: float = 0.5        # pirate risk under a devoted captain
const DENOUNCED_FINE: float = 0.5      # of the sale, when an embargo runner is found out
const DENOUNCED_STANDING: float = -15.0
const ENEMY_DENOUNCES: float = 2.0     # how much likelier with an enemy house watching
const UNSHARED_GAIN_LOYALTY: float = -5.0   # a year of gain with no feast
const STANDING_DRIFT: float = 0.1
const RELATION_DRIFT: float = 0.2      # relations drift to 0 by this share a year
const COUNCIL_ACTIONS: int = 2
const COG_PRICE: float = 1500.0
const COG_RESALE: float = 750.0   # what the council's "sell" fetches: under any price a cog can be bought at
const POST_FEE: float = 0.04      # of the house, to send a factor to a port
# The ladder of office (ROADMAP 1.3), lowest first. "actions" at the winter council; "drift_to",
# where standing drifts by STANDING_DRIFT a year; "loyalty" of every man and "envy" of every other
# house, each lay-up. A seat is won by letter (the op "office") and lost by Verhansung.
const OFFICES: Dictionary = {
	"kaufmann": {"actions": COUNCIL_ACTIONS, "drift_to": 50.0, "loyalty": 0.0, "envy": 0.0},
	"ratsherr": {"actions": COUNCIL_ACTIONS + 1, "drift_to": 60.0, "loyalty": -3.0, "envy": 0.0},
	"burgermeister": {"actions": COUNCIL_ACTIONS + 1, "drift_to": 70.0, "loyalty": -5.0, "envy": -4.0},
}
const COG_UPKEEP: float = 150.0   # per cog, paid in the lay-up (ROADMAP Phase 2; band 100 to 250)
const MIN_SCALE: float = 1000.0
# A debt to a friend that is not paid when it falls due (the op "borrow").
const DEBT_DUE_WEEK: int = 38          # of the year: the last week before the lay-up
const DEFAULT_RELATION: float = -25.0
const DEFAULT_STANDING: float = -8.0
const REPAID_RELATION: float = 5.0

# Every effect a letter's option may carry (apply); the unit suite holds the deck to this list.
const OPS: Array = ["coin", "coin_abs", "standing", "loyalty", "relation", "exempt", "safe", "toll_free",
	"toll_extra", "wage", "cut", "loan", "share_in", "share_out", "take_ship", "factor_leaves", "post", "chance",
	"flag", "intel", "coin_ctx", "due", "pardon", "office", "borrow", "relief", "defer_wages", "sell_cog",
	"levy", "end_event"]

const FIRST_NAMES: Array = ["Hinrich", "Tideman", "Godeke", "Arnd", "Bertolt", "Cord", "Detmar",
	"Evert", "Gerd", "Hermen", "Johan", "Ludeke", "Marquard", "Wulf"]
const LAST_NAMES: Array = ["Castorp", "Warendorp", "Pleskow", "Wittenborg", "Darsow", "Brömse",
	"Kerkring", "Segeberg", "Vorrade", "Lange", "Morkerke"]


static func setup(world, m: Dictionary) -> void:
	m["house"] = {"standing": START_STANDING, "relations": {}, "people": [], "next_person": 0,
		"exempt": {}, "banned": {}, "bans": 0, "office": "kaufmann", "safe": {}, "toll_free": {}, "toll_extra": {},
		"loans": [], "buying": [], "deserting": [], "selling": [], "log": [], "answers": [], "seen": {}, "last": {},
		"dealings": 0.0, "open_capital": float(m["capital"]), "feasted": false, "council_left": 0,
		"keel_laid": false, "flags": {}, "intel": {}, "dues": [], "debts": [], "old_friends": [],
		"levies": [], "factor_loans": []}
	sync_people(world, m)
	if m["id"] == "player":
		m["house"]["spring_ledgers"] = ledger_values(m)


static func ledger_values(m: Dictionary) -> Dictionary:
	# Merchant already depends on House for trading rules.
	var merchant: Script = load("res://scripts/sim/merchant.gd")
	return {"coin": merchant.profit(m), "house": mean_loyalty(m),
		"standing": float(m["house"]["standing"]), "rivals": mean_relation(m)}


static func ledger_changes(m: Dictionary, before: Dictionary) -> Dictionary:
	var changes: Dictionary = ledger_values(m)
	for key in changes:
		changes[key] -= before[key]
	return changes


# What a letter's sums are reckoned against, so they scale with the house.
static func scale(m: Dictionary) -> float:
	return maxf(MIN_SCALE, float(m["capital"]))


# --- People ---

static func add_person(world, m: Dictionary, role: String, post, loyalty: float = START_LOYALTY,
		able: bool = true, kin: bool = false) -> Dictionary:
	var h: Dictionary = m["house"]
	var n: int = h["next_person"]
	h["next_person"] = n + 1
	var p: Dictionary = {"id": n, "name": "%s %s" % [FIRST_NAMES[n % FIRST_NAMES.size()],
		LAST_NAMES[(n * 4 + 1) % LAST_NAMES.size()]], "role": role, "post": post, "loyalty": loyalty,
		"able": able, "kin": kin, "wage": 1.0, "cut": 0.0, "since": world.week}
	h["people"].append(p)
	return p


# The person holding a post: a ship index for a captain, a city for a factor. {} if none.
static func person_at(m: Dictionary, role: String, post) -> Dictionary:
	for p in m["house"]["people"]:
		if p["role"] == role and p["post"] == post:
			return p
	return {}


static func person_by_id(m: Dictionary, id: int) -> Dictionary:
	for p in m["house"]["people"]:
		if int(p["id"]) == id:
			return p
	return {}


# Every ship has a captain and every factor post a factor; a closed post loses its man.
static func sync_people(world, m: Dictionary) -> void:
	for i in m["ships"].size():
		if person_at(m, "captain", i).is_empty():
			add_person(world, m, "captain", i)
	for city in m["factors"]:
		if person_at(m, "factor", city).is_empty():
			add_person(world, m, "factor", city)
	m["house"]["people"] = m["house"]["people"].filter(func(p):
		return p["role"] == "captain" or m["factors"].has(p["post"]))


static func recall_factor(world, m: Dictionary, city: String, count_service: bool) -> void:
	var factor: Dictionary = person_at(m, "factor", city)
	if count_service and not factor.is_empty():
		var h: Dictionary = m["house"]
		if not h.has("recalled_loyalty"):
			h["recalled_loyalty"] = []
		h["recalled_loyalty"].append(float(factor["loyalty"]))
	var merchant: Script = load("res://scripts/sim/merchant.gd")
	merchant.dismiss_factor(m, city)
	sync_people(world, m)


static func mean_loyalty(m: Dictionary, recalled: Array = []) -> float:
	var people: Array = m["house"]["people"]
	if people.is_empty() and recalled.is_empty():
		return START_LOYALTY
	var s: float = 0.0
	for p in people:
		s += float(p["loyalty"])
	for loyalty in recalled:
		s += float(loyalty)
	return s / float(people.size() + recalled.size())


static func mean_relation(m: Dictionary) -> float:
	var r: Dictionary = m["house"]["relations"]
	if r.is_empty():
		return 0.0
	var s: float = 0.0
	for id in r:
		s += float(r[id])
	return s / float(r.size())


static func relation(m: Dictionary, rival_id: String) -> float:
	return float(m["house"]["relations"].get(rival_id, 0.0))


# The houses this one deals with. A rival (a house with a temper, rivals.gd) deals only with other
# rivals: its letters are answered by rule, and must not take a cog, a share or a loan's interest
# from a house whose head was never asked. The player's house deals with them all.
static func others(world, m: Dictionary) -> Array:
	return world.merchants.filter(func(o): return o["id"] != m["id"] and (not m.has("temper") or o.has("temper")))


# --- Moving the ledgers ---

# `tell` puts the line before the player. `kind` names what other houses would hear of ("ban",
# "ban_over", "master_left", "last_master_left", "factor_left"), so that their news need not be read out of the text.
static func note(world, m: Dictionary, text: String, tell: bool = true, kind: String = "") -> void:
	m["house"]["log"].append({"week": world.week, "text": text, "tell": tell, "kind": kind})


static func move_standing(m: Dictionary, by: float) -> void:
	m["house"]["standing"] = clampf(float(m["house"]["standing"]) + by, 0.0, 100.0)


# `who` is "all" or a person's id.
static func move_loyalty(m: Dictionary, who, by: float) -> void:
	for p in m["house"]["people"]:
		if str(who) == "all" or int(p["id"]) == int(who):
			p["loyalty"] = clampf(float(p["loyalty"]) + by, 0.0, 100.0)


# `who` is "all" or a rival's id.
static func move_relation(world, m: Dictionary, who: String, by: float) -> void:
	var r: Dictionary = m["house"]["relations"]
	for other in others(world, m):
		if who == "all" or other["id"] == who:
			r[other["id"]] = clampf(float(r.get(other["id"], 0.0)) + by, -100.0, 100.0)


# Coin that moves outside the voyages (levies, gifts, fines, shares): the year's account shows it.
static func pay(m: Dictionary, amount: float) -> void:
	m["capital"] = float(m["capital"]) + amount
	m["house"]["dealings"] = float(m["house"]["dealings"]) + amount


# The same for any merchant, with the house layer or without: the other side of a bargain.
static func credit(m: Dictionary, amount: float) -> void:
	if m.has("house"):
		pay(m, amount)
	elif not m.is_empty():
		m["capital"] = float(m["capital"]) + amount


# --- What the ledgers do to the trade ---

static func _until(table: Dictionary, city: String) -> int:
	var v = table.get(city, -1)
	return int(v["until"]) if v is Dictionary else int(v)


# Verhansung: the port is shut to this house.
static func banned(world, m: Dictionary, city: String) -> bool:
	return _until(m["house"]["banned"], city) > world.week


# Whether the house has traded the past year inside the Hanse, so that the year says what its
# cogs earn. A house without the layer always has.
static func sound_year(world, m: Dictionary) -> bool:
	if not m.has("house"):
		return true
	return m["house"]["banned"].is_empty() and world.week - int(m["house"].get("ban_ended", -100000)) >= world.WEEKS_PER_YEAR


# An embargo the house runs, or a safe-conduct it bought: a closed port is open to it.
# Once a landing is denounced that leave is over, though a cog caught inside may still slip out.
static func exempt(world, m: Dictionary, city: String, leaving: bool = false) -> bool:
	var run = m["house"]["exempt"].get(city, {})
	return _until(m["house"]["exempt"], city) > world.week and (leaving or not (run is Dictionary and run.get("seen", false)))


# The league's privileges follow standing: half the toll at 100, half again as much at 0. A
# lord's private word can lift the toll in his harbour, or his grudge double it.
static func toll_mult(world, m: Dictionary, city: String) -> float:
	var h: Dictionary = m["house"]
	if _until(h["toll_free"], city) > world.week:
		return 0.0
	var mult: float = clampf(1.5 - float(h["standing"]) / 100.0, 0.5, 1.5)
	return mult * 2.0 if _until(h["toll_extra"], city) > world.week else mult


# Pirate risk for one voyage: none off a port whose pirates the house has paid or convoyed
# against, and less under a devoted captain.
static func voyage_risk(world, m: Dictionary, ship_index: int, from: String, dest: String) -> float:
	var h: Dictionary = m["house"]
	var risk: float = 0.0
	for city in [from, dest]:
		if _until(h["safe"], city) <= world.week:
			risk = maxf(risk, float(world.pirate_risk[city]))
	var captain: Dictionary = person_at(m, "captain", ship_index)
	if not captain.is_empty() and float(captain["loyalty"]) >= DEVOTED:
		risk *= DEVOTED_RISK
	return risk


# The share of a voyage's profit its captain keeps: his Führung if granted, more if disloyal.
static func captain_cut(m: Dictionary, ship_index: int) -> float:
	var captain: Dictionary = person_at(m, "captain", ship_index)
	if captain.is_empty():
		return 0.0
	return float(captain["cut"]) + (CAPTAIN_SKIM if float(captain["loyalty"]) < DISLOYAL else 0.0)


# Factor wages in units of the ordinary wage.
static func wage_units(m: Dictionary) -> float:
	var units: float = 0.0
	for city in m["factors"]:
		var p: Dictionary = person_at(m, "factor", city)
		units += 1.0 if p.is_empty() else float(p["wage"])
	return units


# A green factor reports but does not buy on standing orders.
static func factor_buys(m: Dictionary, city: String) -> bool:
	var p: Dictionary = person_at(m, "factor", city)
	return p.is_empty() or p["able"]


static func factor_skim(m: Dictionary, city: String) -> float:
	var p: Dictionary = person_at(m, "factor", city)
	return FACTOR_SKIM if not p.is_empty() and float(p["loyalty"]) < DISLOYAL else 0.0


# Home ports of the houses warm enough to share their letters.
static func friend_posts(world, m: Dictionary) -> Array:
	var posts: Array = []
	for other in others(world, m):
		if relation(m, other["id"]) >= FRIEND:
			posts.append(other["home"])
	return posts


# Ports where a letter has bought the house live news for a while (the op "intel").
static func intel_posts(world, m: Dictionary) -> Array:
	var posts: Array = []
	for city in m["house"]["intel"]:
		if int(m["house"]["intel"][city]) > world.week:
			posts.append(city)
	return posts


static func enemies(m: Dictionary) -> int:
	var n: int = 0
	for id in m["house"]["relations"]:
		if float(m["house"]["relations"][id]) <= ENEMY:
			n += 1
	return n


static func has_enemy(m: Dictionary) -> bool:
	return enemies(m) > 0


# A cargo landed in a port the league has closed. Each landing may be seen and denounced.
static func on_run_landing(world, m: Dictionary, city: String, ship_index: int, revenue: float) -> void:
	var run = m["house"]["exempt"].get(city, {})
	if not (run is Dictionary) or run.is_empty() or run.get("seen", false) or revenue <= 0.0:
		return
	var p: float = float(run["p"]) * (ENEMY_DENOUNCES if has_enemy(m) else 1.0)
	if world.events.roll(p, "denounce|%d|%s|%d|%s" % [world.week, m["id"], ship_index, city]):
		pay(m, -DENOUNCED_FINE * revenue)
		move_standing(m, DENOUNCED_STANDING)
		run["seen"] = true
		note(world, m, "Your cog was seen landing in %s against the embargo. The Rat fines you %d marks, your name suffers, and your cogs may land there no more while the war lasts." % [
			world.city_info[city]["name"], roundi(DENOUNCED_FINE * revenue)], true, "embargo_run")


# --- The weeks and the year ---

static func weekly(world, m: Dictionary) -> void:
	var h: Dictionary = m["house"]
	_return_factors(world, m)
	sync_people(world, m)
	_end_levies(world, m)
	_lose_ships(world, m)
	_take_ships(world, m)
	_settle_loans(world, m)
	_settle_debts(world, m)
	_settle_dues(world, m)
	for city in h["banned"].keys():
		if int(h["banned"][city]) <= world.week:
			h["banned"].erase(city)
			if h["banned"].is_empty():
				h["standing"] = maxf(float(h["standing"]), STANDING_AFTER_BAN)
				note(world, m, "Your year outside the Hanse is over. The ports open to your cogs again.", true, "ban_over")
				h["ban_ended"] = world.week
	if float(h["standing"]) < VERHANSUNG_BELOW and h["banned"].is_empty():
		for city in world.city_ids:
			if city != m["home"]:
				h["banned"][city] = world.week + VERHANSUNG_WEEKS
		h["bans"] = int(h["bans"]) + 1
		note(world, m, "Verhansung. The Hansetag puts your house out of the league for a year: every port but your own is shut to your cogs%s." % (
			"" if h["office"] == "kaufmann" else ", and your chair in the Rat is given to another"), true, "ban")
		h["office"] = "kaufmann"


# Called as a week ends: the spring opens the year's books, and the lay-up closes them.
static func turn_of_year(world, m: Dictionary) -> void:
	var h: Dictionary = m["house"]
	var in_year: int = world.week % world.WEEKS_PER_YEAR
	if in_year == 0:
		h["dealings"] = 0.0
		h["open_capital"] = float(m["capital"])
		h["feasted"] = false
		h["council_left"] = 0
		h["keel_laid"] = false
		if m["id"] == "player":
			h["spring_ledgers"] = ledger_values(m)
	elif world.winter_enabled and in_year == world.WINTER_START_WEEK:
		_year_end(world, m)


# The lay-up: people who saw the house gain and got nothing grow restless, the worst of them
# leave, and old favours and grudges fade.
static func _year_end(world, m: Dictionary) -> void:
	var h: Dictionary = m["house"]
	var office: Dictionary = OFFICES[h["office"]]
	h["council_left"] = int(office["actions"])
	pay(m, -COG_UPKEEP * float(m["ships"].size()))
	note(world, m, "Lay-up upkeep: %d marks for your %s." % [roundi(COG_UPKEEP * m["ships"].size()),
		"one cog" if m["ships"].size() == 1 else "%d cogs" % m["ships"].size()], false)
	if float(m["capital"]) > float(h["open_capital"]) and not h["feasted"]:
		move_loyalty(m, "all", UNSHARED_GAIN_LOYALTY)
	move_loyalty(m, "all", float(office["loyalty"]))   # the master has been at the Rathaus
	for p in h["people"].duplicate():
		if float(p["loyalty"]) >= DESERTS_BELOW or h["deserting"].has(int(p["id"])):
			continue
		if p["role"] == "factor":
			var rival: Dictionary = coldest_rival(world, m)
			note(world, m, "%s, your factor in %s, has left you%s." % [p["name"], world.city_info[p["post"]]["name"],
				"" if rival.is_empty() else " for another house, and takes what he knows with him"], true, "factor_left")
			factor_leaves(m, p, rival)
		elif m["ships"].size() - h["deserting"].size() > 1:
			note(world, m, "%s, master of your cog %d, has left your service, and the cog has gone with him." % [p["name"], int(p["post"]) + 1], true, "master_left")
			h["deserting"].append(int(p["id"]))
		else:
			note(world, m, "%s, master of your last cog, has left your service. A green man takes the helm." % p["name"], true, "last_master_left")
			h["people"].erase(p)
			add_person(world, m, "captain", p["post"], START_LOYALTY - 10.0)
	h["standing"] = float(h["standing"]) + (float(office["drift_to"]) - float(h["standing"])) * STANDING_DRIFT
	for id in h["relations"]:
		h["relations"][id] = float(h["relations"][id]) * (1.0 - RELATION_DRIFT)
	if float(office["envy"]) != 0.0:
		move_relation(world, m, "all", float(office["envy"]))
	h["old_friends"] = h["relations"].keys().filter(func(id): return relation(m, id) >= FRIEND)   # read by campaign.gd only


# The house that likes this one least (the first, among equals); {} if it is alone.
static func coldest_rival(world, m: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	for other in others(world, m):
		if best.is_empty() or relation(m, other["id"]) < relation(m, best["id"]):
			best = other
	return best


# The house that likes this one best (the first, among equals); {} if it is alone.
static func warmest_rival(world, m: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	for other in others(world, m):
		if best.is_empty() or relation(m, other["id"]) > relation(m, best["id"]):
			best = other
	return best


# A factor quits his post; if a rival takes him on, that house gains a post in his port.
static func factor_leaves(m: Dictionary, p: Dictionary, rival: Dictionary) -> void:
	m["factors"].erase(p["post"])
	m["house"]["people"].erase(p)
	if (not rival.is_empty() and p["post"] != rival["home"] and not rival["factors"].has(p["post"])
		and not post_on_loan(rival, p["post"])):
		rival["factors"].append(p["post"])


# The factor keeps his identity and place in the lender's household while in another house's service.
static func _lend_factor(world, m: Dictionary, person: Dictionary, rival: Dictionary) -> void:
	var city: String = person["post"]
	factor_leaves(m, person, {})
	rival["factors"].append(city)
	var borrower: Dictionary = add_person(world, rival, "factor", city, person["loyalty"], person["able"], person["kin"])
	borrower.merge({"name": person["name"], "wage": person["wage"], "on_loan": true}, true)
	m["house"]["factor_loans"].append({"person": person, "rival": rival["id"], "borrower_id": borrower["id"],
		"until": world.week + world.WEEKS_PER_YEAR})


static func _return_factors(world, m: Dictionary) -> void:
	var loans: Array = m["house"]["factor_loans"]
	for loan in loans.duplicate():
		if world.week < int(loan["until"]):
			continue
		loans.erase(loan)
		var rival: Dictionary = world.merchant_by_id(loan["rival"])
		if rival.is_empty():
			continue
		var borrower: Dictionary = person_by_id(rival, loan["borrower_id"])
		if borrower.is_empty():
			note(world, m, "%s left the other house before the term was over." % loan["person"]["name"], false)
			continue
		var city: String = borrower["post"]
		factor_leaves(rival, borrower, {})
		if not m["factors"].has(city):
			var person: Dictionary = loan["person"]
			person["loyalty"] = borrower["loyalty"]
			m["factors"].append(city)
			m["house"]["people"].append(person)
			note(world, m, "%s is back at your post in %s." % [person["name"], world.city_info[city]["name"]], false)
		else:
			note(world, m, "%s has come home, but their old post is filled." % loan["person"]["name"], false)


# A cog leaves the house, and its captain with it; the captains of the cogs after it move up one.
static func remove_ship(m: Dictionary, index: int) -> void:
	m["ships"].remove_at(index)
	if not m.has("house"):
		return
	var h: Dictionary = m["house"]
	var captain: Dictionary = person_at(m, "captain", index)
	if not captain.is_empty():
		h["people"].erase(captain)
		h["deserting"].erase(int(captain["id"]))
		h["selling"].erase(int(captain["id"]))
	for p in h["people"]:
		if p["role"] == "captain" and int(p["post"]) > index:
			p["post"] = int(p["post"]) - 1


# A deserting master sails off with his cog, and a cog sold at the council is handed over with its
# master, the next time it lies in port, empty.
static func _lose_ships(_world, m: Dictionary) -> void:
	var h: Dictionary = m["house"]
	for id in h["deserting"] + h["selling"]:
		var p: Dictionary = person_by_id(m, id)
		if p.is_empty() or m["ships"].size() < 2:
			h["deserting"].erase(id)
			h["selling"].erase(id)
			continue
		_hand_over_cog(m, int(p["post"]))


static func _hand_over_cog(m: Dictionary, index: int) -> bool:
	var ship: Dictionary = m["ships"][index]
	if ship["dest"] != "" or float(ship["cargo_qty"]) > 0.0 or on_levy(ship):
		return false
	remove_ship(m, index)
	return true


static func hand_over_on_landing(m: Dictionary, index: int) -> bool:
	var h: Dictionary = m["house"]
	if m["ships"].size() < 2 or (h["selling"].is_empty() and h["deserting"].is_empty()):
		return false
	var master: int = int(person_at(m, "captain", index).get("id", -1))
	return (h["selling"].has(master) or h["deserting"].has(master)) and _hand_over_cog(m, index)


# A cog bought from a rival changes hands the next time it lies in port, empty. If the rival has
# come down to its last cog by then, the price comes back, and the year's one cog with it.
static func _take_ships(world, m: Dictionary) -> void:
	var h: Dictionary = m["house"]
	for order in h["buying"].duplicate():
		var rival: Dictionary = world.merchant_by_id(order["from"])
		if rival.is_empty() or rival["ships"].size() < 2:
			h["buying"].erase(order)
			pay(m, float(order["price"]))
			credit(rival, -float(order["price"]))
			if order.has("share_agreement"):
				var agreement: Dictionary = order["share_agreement"]
				pay(m, float(agreement["pending_earnings"]))
				credit(rival, -float(agreement["pending_earnings"]))
				world.shares.erase(agreement)
			if int(order["week"]) / world.WEEKS_PER_YEAR == world.week / world.WEEKS_PER_YEAR:
				h["keel_laid"] = false
			note(world, m, "%s is down to its last cog and cannot hand over the one you bought. Your %d marks are sent back." % [
				rival.get("name", order["from"]), roundi(order["price"])])
			continue
		for i in range(rival["ships"].size() - 1, -1, -1):
			if _deliver_cog(world, rival, i, m, order):
				break
	sync_people(world, m)


static func deliver_on_landing(world, seller: Dictionary, index: int, buyers: Array) -> bool:
	if buyers.is_empty() or seller["ships"].size() < 2:
		return false
	var sale: Array = buyers[0]
	if not _deliver_cog(world, seller, index, sale[0], sale[1]):
		return false
	buyers.pop_front()
	return true


static func _deliver_cog(world, seller: Dictionary, index: int, buyer: Dictionary, order: Dictionary) -> bool:
	var ship: Dictionary = seller["ships"][index]
	if ship["dest"] != "" or float(ship["cargo_qty"]) > 0.0 or on_levy(ship):
		return false
	var city: String = ship["loc"]
	remove_ship(seller, index)
	world.add_ship(buyer, city)
	sync_people(world, buyer)
	if order.has("answer_ctx"):
		order["answer_ctx"]["cog_delivered"] = true
	if order.has("share_agreement"):
		order["share_agreement"].erase("pending_earnings")
	buyer["house"]["buying"].erase(order)
	note(world, buyer, "The cog you bought lies in %s under your flag." % world.city_info[city]["name"], false)
	return true


# --- Cogs called away by the league (the op "levy") ---

# A cog on levy lies in no port: it neither trades, nor brings news, nor changes hands.
static func on_levy(ship: Dictionary) -> bool:
	return ship.has("levy_until")


# A cog promised is the next to lie in port that is not leaving the house. world.tick asks this of every
# docked ship before its captain may sail again: a cog that trades on its own lands and leaves in one week.
static func claim_levy(world, m: Dictionary, ship: Dictionary) -> void:
	var h: Dictionary = m["house"]
	if h["levies"].is_empty() or on_levy(ship):
		return
	var i: int = m["ships"].find(ship)
	var master: int = int(person_at(m, "captain", i).get("id", -1))
	if h["deserting"].has(master) or h["selling"].has(master):
		return
	var levy: Dictionary = h["levies"].pop_front()
	ship["levy_until"] = world.week + int(levy["weeks"])
	ship["levy_risk"] = float(levy["p"])
	ship.erase("order")
	note(world, m, "Your cog %d is taken out of the trade for %d weeks." % [i + 1, int(levy["weeks"])], false)


# A cog comes home from its levy, or does not; but the house never loses its last one so.
static func _end_levies(world, m: Dictionary) -> void:
	for i in range(m["ships"].size() - 1, -1, -1):
		var ship: Dictionary = m["ships"][i]
		if not on_levy(ship) or int(ship["levy_until"]) > world.week:
			continue
		var master: Dictionary = person_at(m, "captain", i)
		var lost: bool = m["ships"].size() > 1 and world.events.roll(float(ship["levy_risk"]),
			"levy|%d|%s|%d" % [world.week, m["id"], int(master.get("id", -1))])
		ship.erase("levy_until")
		ship.erase("levy_risk")
		if lost:
			note(world, m, "The cog you lent the fleet does not come home. %s is lost with her." % master.get("name", "Her master"))
			remove_ship(m, i)
		else:
			ship["loc"] = m["home"]
			note(world, m, "Your cog %d is back in %s, and free to trade." % [i + 1, world.city_info[m["home"]]["name"]], false)


static func lend(world, m: Dictionary, rival_id: String, amount: float, weeks: int, interest: float, default_p: float) -> void:
	var rival: Dictionary = world.merchant_by_id(rival_id)
	if rival.is_empty():
		return
	pay(m, -amount)
	rival["capital"] = float(rival["capital"]) + amount
	m["house"]["loans"].append({"to": rival_id, "amount": amount, "due": world.week + weeks,
		"interest": interest, "default_p": default_p})


# What the house itself owes a friend. A debt it cannot meet is struck off, at a price in both names.
static func _settle_debts(world, m: Dictionary) -> void:
	var h: Dictionary = m["house"]
	for debt in h["debts"].duplicate():
		if int(debt["due"]) > world.week:
			continue
		h["debts"].erase(debt)
		var friend: Dictionary = world.merchant_by_id(debt["to"])
		var name: String = friend.get("name", debt["to"])
		if float(m["capital"]) < float(debt["owed"]):
			move_relation(world, m, debt["to"], DEFAULT_RELATION)
			move_standing(m, DEFAULT_STANDING)
			note(world, m, "You cannot repay the %d marks you owe %s. They will not forget it, and the Rat hears of it." % [roundi(debt["owed"]), name])
		else:
			pay(m, -float(debt["owed"]))
			credit(friend, float(debt["owed"]))
			move_relation(world, m, debt["to"], REPAID_RELATION)
			note(world, m, "You repay %s %d marks, the loan and its interest." % [name, roundi(debt["owed"])])


# What the house will hold when the ice goes out, if nothing more is earned or spent in the lay-up:
# its coin and the cargoes still at sea (at cost), less the wages and debts to come before spring.
static func spring_balance(world, m: Dictionary) -> float:
	var h: Dictionary = m["house"]
	var left: int = world.WEEKS_PER_YEAR - world.week % world.WEEKS_PER_YEAR
	var b: float = float(m["capital"])
	for s in m["ships"]:
		if s["dest"] != "":
			b += float(s["cost_basis"])
	if world.factor_wage_in_winter:
		b -= world.factor_wage_per_week * wage_units(m) * float(left)
	for debt in h["debts"]:
		if int(debt["due"]) < world.week + left:
			b -= float(debt["owed"])
	for d in h["dues"]:
		if int(d["week"]) < world.week + left:
			b += float(d["amount"])
	return b


# How far the house falls short of wintering: its spring balance against the next upkeep of its cogs.
# Over nothing in the lay-up, its creditors write (the condition "hard_pressed").
static func shortfall(world, m: Dictionary) -> float:
	return COG_UPKEEP * float(m["ships"].size()) - spring_balance(world, m)


# Sums a letter set to fall due later (the op "due"): paid to the house if positive, by it if not.
static func _settle_dues(world, m: Dictionary) -> void:
	var h: Dictionary = m["house"]
	for d in h["dues"].duplicate():
		if int(d["week"]) > world.week:
			continue
		h["dues"].erase(d)
		pay(m, float(d["amount"]))
		if float(d["amount"]) >= 0.0:
			note(world, m, "%d marks owed to the house are paid in." % roundi(d["amount"]))
		else:
			note(world, m, "%d marks fall due, and the house pays them." % roundi(-float(d["amount"])))


static func _settle_loans(world, m: Dictionary) -> void:
	var h: Dictionary = m["house"]
	for loan in h["loans"].duplicate():
		if int(loan["due"]) > world.week:
			continue
		h["loans"].erase(loan)
		var rival: Dictionary = world.merchant_by_id(loan["to"])
		var owed: float = float(loan["amount"]) * (1.0 + float(loan["interest"]))
		var name: String = rival.get("name", loan["to"])
		if rival.is_empty() or float(rival["capital"]) < owed or world.events.roll(float(loan["default_p"]),
				"default|%d|%s|%s" % [int(loan["due"]), m["id"], loan["to"]]):
			move_relation(world, m, loan["to"], -15.0)
			note(world, m, "%s cannot repay your loan of %d marks. It is lost." % [name, roundi(loan["amount"])])
		else:
			rival["capital"] = float(rival["capital"]) - owed
			pay(m, owed)
			move_relation(world, m, loan["to"], 5.0)
			note(world, m, "%s repays your loan with interest: %d marks." % [name, roundi(owed)])


# --- The winter council: a few scarce actions in the lay-up ---

# [{"id", "label", "cost", "can", "targets"}]. `can` is false outside the lay-up, with no action
# left, no coin for it or no one to do it to. `targets` are the ids council_do takes ([] if the
# action needs none): houses to court, ports for a factor, cogs to sell (their index, as text). A
# cost under nothing is paid to the house.
static func council_options(world, m: Dictionary) -> Array:
	var h: Dictionary = m["house"]
	var s: float = scale(m)
	var out: Array = [
		{"id": "feast", "label": "Feast the household and share out the year", "cost": roundf(0.01 * s * h["people"].size())},
		{"id": "lobby", "label": "Endow an altar and dine the Rat", "cost": roundf(0.06 * s)},
		{"id": "cog", "label": "Commission a cog", "cost": COG_PRICE},
		{"id": "court", "label": "Court another house with gifts", "cost": roundf(0.03 * s),
			"targets": others(world, m).map(func(o): return o["id"])},
		{"id": "factor", "label": "Post a factor", "cost": roundf(POST_FEE * s), "targets": open_posts(world, m)},
		{"id": "sell", "label": "Sell a cog", "cost": -COG_RESALE, "targets": cogs_for_sale(m)},
	]
	for o in out:
		o["can"] = world.is_winter() and int(h["council_left"]) > 0 and (float(o["cost"]) <= 0.0 or float(m["capital"]) >= float(o["cost"])) \
			and not (o["id"] == "cog" and bool(h["keel_laid"])) and not (o.has("targets") and o["targets"].is_empty())
		o["targets"] = o.get("targets", [])
	return out


# Ports where the house could post a factor: not its own, not already kept, not shut to it.
static func open_posts(world, m: Dictionary) -> Array:
	return world.city_ids.filter(func(c):
		return (c != m["home"] and not m["factors"].has(c)
			and not post_on_loan(m, c) and not world.closed_to(m, c)))


static func post_on_loan(m: Dictionary, city: String) -> bool:
	return m.get("house", {}).get("factor_loans", []).any(func(loan): return loan["person"]["post"] == city)


# The cogs a house could sell, as text: not one already sold or promised to the league, nor one whose
# master is about to sail off with it, and never the last. One still at sea is handed over when it lies in port (_lose_ships).
static func cogs_for_sale(m: Dictionary) -> Array:
	var going: Array = m["house"]["deserting"] + m["house"]["selling"]
	if m["ships"].size() - going.size() - m["house"]["levies"].size() < 2:
		return []
	return range(m["ships"].size()).filter(func(i):
		return not on_levy(m["ships"][i]) and not going.has(int(person_at(m, "captain", i).get("id", -1)))).map(func(i): return str(i))


# Sells one of cogs_for_sale: the price is paid at once, and the cog goes when it lies in port, empty.
static func sell_cog(world, m: Dictionary, index: int) -> void:
	pay(m, COG_RESALE)
	m["house"]["selling"].append(int(person_at(m, "captain", index)["id"]))
	_lose_ships(world, m)


# Holds one council action; false if it cannot be held. `target` is one of the option's targets.
# Left out, the coldest house is courted and the newest cog sold, but a factor needs his port.
static func council_do(world, m: Dictionary, id: String, target: String = "") -> bool:
	var h: Dictionary = m["house"]
	for o in council_options(world, m):
		if o["id"] != id or not o["can"]:
			continue
		if target == "" and id == "court":
			target = coldest_rival(world, m)["id"]
		elif target == "" and id == "sell":
			target = o["targets"].back()
		if not o["targets"].is_empty() and not o["targets"].has(target):
			return false
		var before: Dictionary = ledger_values(m) if m["id"] == "player" else {}
		h["council_left"] = int(h["council_left"]) - 1
		if id != "sell":   # sell_cog pays its own price in
			pay(m, -float(o["cost"]))
		var did: String = ""
		match id:
			"feast":
				move_loyalty(m, "all", 12.0)
				h["feasted"] = true
				did = "a feast for the household"
			"lobby":
				move_standing(m, 8.0)
				did = "an altar endowed and the Rat dined"
			"cog":
				world.add_ship(m, m["home"])
				h["keel_laid"] = true
				sync_people(world, m)
				did = "a cog commissioned"
			"court":
				move_relation(world, m, target, 20.0)
				did = "gifts to court %s" % world.merchant_by_id(target).get("name", target)
			"factor":
				m["factors"].append(target)
				sync_people(world, m)
				did = "a factor posted to %s" % world.city_info[target]["name"]
			"sell":
				sell_cog(world, m, int(target))
				did = "cog %d sold, and its master gone with it" % (int(target) + 1)
		var description: String = "Winter council: %s (%s%d marks)." % [
			did, "+" if float(o["cost"]) < 0.0 else "", absi(int(o["cost"]))]
		note(world, m, description, false, "council" if not before.is_empty() else "")
		if not before.is_empty():
			h.get_or_add("council_history", []).append({"week": world.week, "text": description,
				"changes": ledger_changes(m, before)})
		return true
	return false


# --- Letters' effects ---

# Applies a letter option's effects (data/dilemmas.json) and returns the lines to tell the
# player. `ctx` is the letter's context: {"scale", "city", "until", "rival", "person"} as the
# letter needs them. `key` seeds its chance rolls.
static func apply(world, m: Dictionary, effects: Array, ctx: Dictionary, key: String) -> Array:
	var told: Array = []
	var h: Dictionary = m["house"]
	var city: String = ctx.get("city", "")
	var rival_id: String = ctx.get("rival", "")
	var person: Dictionary = person_by_id(m, int(ctx.get("person", -1)))
	var purchase: Dictionary = {}
	for e in effects:
		match e[0]:
			"coin":
				pay(m, float(e[1]) * float(ctx["scale"]))
			"coin_abs":
				pay(m, float(e[1]))
			"standing":
				move_standing(m, float(e[1]))
			"loyalty":
				if e[1] == "all":
					move_loyalty(m, "all", float(e[2]))
				elif e[1] == "other" and ctx.has("other_person"):
					move_loyalty(m, ctx["other_person"], float(e[2]))
				elif not person.is_empty():
					move_loyalty(m, person["id"], float(e[2]))
			"relation":
				move_relation(world, m, "all" if e[1] == "all" else rival_id, float(e[2]))
			"exempt":
				# Two closures of one port can overlap: leave to land outlasts both, unless the first is forfeit.
				var old = h["exempt"].get(city, {})
				var left: int = -1 if old is Dictionary and old.get("seen", false) else _until(h["exempt"], city)
				h["exempt"][city] = {"until": maxi(left, int(ctx["until"])), "p": float(e[1])}
			"safe":
				h["safe"][city] = int(ctx["until"])
			"toll_free":
				h["toll_free"][city] = world.week + int(e[1])
			"toll_extra":
				h["toll_extra"][city] = world.week + int(e[1])
			"wage":
				if not person.is_empty():
					person["wage"] = float(person["wage"]) * float(e[1])
			"cut":
				if not person.is_empty():
					person["cut"] = float(e[1])
			"loan":
				lend(world, m, rival_id, float(e[1]) * float(ctx["scale"]), int(e[2]), float(e[3]), float(e[4]))
			"share_in":
				world.shares.append({"owner": m["id"], "target": rival_id, "share": float(e[1]), "until": int(ctx["until"])})
			"share_out":
				var until: int = world.week + int(e[2]) if e.size() > 2 else int(ctx["until"])
				var agreement: Dictionary = {"owner": rival_id, "target": m["id"], "share": float(e[1]), "until": until}
				if not purchase.is_empty():
					agreement["pending_earnings"] = 0.0
					purchase["share_agreement"] = agreement
				world.shares.append(agreement)
			"take_ship":   # e[1] is what the other house is paid for it (the buyer's side is a coin op)
				purchase = {"from": rival_id, "price": float(e[1]) if e.size() > 1 else 0.0, "week": world.week}
				if ctx.get("letter") == "rival_loan":
					purchase["answer_ctx"] = ctx
				h["buying"].append(purchase)
				h["keel_laid"] = true   # a house adds one cog a year, laid or bought
				if e.size() > 1:
					credit(world.merchant_by_id(rival_id), float(e[1]))
			"factor_leaves":
				if not person.is_empty():
					if person["role"] == "captain":
						h["people"].erase(person)
						h["deserting"].erase(person["id"])
						add_person(world, m, "captain", person["post"])
					elif e.size() > 1 and str(e[1]) == "on_loan":
						_lend_factor(world, m, person, world.merchant_by_id(rival_id))
					else:
						factor_leaves(m, person, world.merchant_by_id(rival_id) if e.size() == 1 else {})
			"post":
				if e.size() > 2 and e[2] == "train":
					if not person.is_empty():
						person["able"] = true
				elif not m["factors"].has(city) and city != m["home"] and not post_on_loan(m, city):
					m["factors"].append(city)
					if e.size() > 2 and e[2] == "reassign_captain":
						var berth: int = int(person["post"])
						h["deserting"].erase(person["id"])
						person.merge({"role": "factor", "post": city, "cut": 0.0, "since": world.week}, true)
						add_person(world, m, "captain", berth)
						continue
					if e.size() > 2 and e[2] == "buy_rival_post":
						var rival: Dictionary = world.merchant_by_id(rival_id)
						var factor: Dictionary = person_at(rival, "factor", city)
						rival["factors"].erase(city)
						rival["house"]["people"].erase(factor)
					var able: bool = not e[1] or (e.size() > 2 and e[2] == "apprentice")
					add_person(world, m, "factor", city, 90.0 if e[1] else 45.0, able, e[1])
			"flag":
				h["flags"][e[1]] = world.week
			"intel":
				if city != "":
					h["intel"][city] = world.week + int(e[1])
			"coin_ctx":    # a share of a price the cast set; e[2] names it when it is not "price".
				var sum: float = float(e[1]) * float(ctx[e[2] if e.size() > 2 else "price"])
				pay(m, sum)   # it passes to or from the house the letter is about
				credit(world.merchant_by_id(rival_id), -sum)
			"due":
				h["dues"].append({"week": world.week + int(e[2]), "amount": float(e[1]) * float(ctx["scale"])})
			"relief":      # the sum that carries the house to spring (ctx["debt"], the cast "creditors")
				pay(m, float(ctx["debt"]))
			"defer_wages":
				pay(m, float(ctx["debt"]))
				# The ordinary 500-mark demand against the 1,000-mark scale costs twelve.
				var share: float = float(ctx["debt"]) / float(ctx["scale"])
				move_loyalty(m, "all", -clampf(24.0 * share, 6.0, 18.0))
			"borrow":      # the same sum from the house the letter is about, at e[1] interest, due before the next lay-up
				pay(m, float(ctx["debt"]))
				credit(world.merchant_by_id(rival_id), -float(ctx["debt"]))
				var in_year: int = world.week % world.WEEKS_PER_YEAR
				h["debts"].append({"to": rival_id, "owed": float(ctx["debt"]) * (1.0 + float(e[1])),
					"due": world.week - in_year + DEBT_DUE_WEEK + (0 if in_year < DEBT_DUE_WEEK else world.WEEKS_PER_YEAR)})
			"sell_cog":    # the newest that can go
				if not cogs_for_sale(m).is_empty():
					sell_cog(world, m, int(cogs_for_sale(m).back()))
			"levy":        # the next idle cog serves the league for e[1] weeks, and is lost with probability e[2]
				h["levies"].append({"weeks": int(e[1]), "p": float(e[2])})
			"end_event":   # the event of kind e[1] at port e[2] ends e[3] weeks sooner, for every house
				Chronicle.bring_forward(world, e[1], e[2], int(e[3]))
			"office":
				h["office"] = e[1]
				note(world, m, "Your house loses its chair in the Rat." if e[1] == "kaufmann" else "Your house is raised in the Rat.", false)
			"pardon":
				if not h["banned"].is_empty():
					note(world, m, "The ban on your house is lifted.", false, "ban_over")
					h["ban_ended"] = world.week
				for port in h["banned"].keys():
					h["banned"].erase(port)
				h["standing"] = maxf(float(h["standing"]), STANDING_AFTER_BAN)
			"chance":
				var odds: Dictionary = e[1]
				var p: float = float(odds.get("p", 0.0)) + float(odds.get("standing", 0.0)) * float(h["standing"]) \
					+ float(odds.get("relations", 0.0)) * mean_relation(m)
				var won: bool = world.events.roll(clampf(p, 0.0, 1.0), "chance|%s|%d" % [key, told.size()])
				told.append(e[4] if won else e[5])
				told.append_array(apply(world, m, e[2] if won else e[3], ctx, key + ("+" if won else "-")))
	return told
