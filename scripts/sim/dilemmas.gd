extends RefCounted

# Letters: the decisions of the head of a house (GAME_DESIGN §10). The deck is data
# (data/dilemmas.json); a letter is written when its trigger finds the world in the right
# state, waits in world.pending until it is answered, and its option's effects are applied by
# House.apply. Every chance is a keyed roll in events.gd, so letters never move the event
# timeline of a seed.

const House = preload("res://scripts/sim/house.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")

const LEDGERS: Array = ["coin", "house", "standing", "rivals"]
const YEARLY_WINDOW: int = 4   # weeks a yearly letter may still be written after its week
const SINGLE_MINDED: float = 10.0   # the weight a one-ledger house puts on its ledger
const COUNCIL_FOR: Dictionary = {"house": "feast", "standing": "lobby", "rivals": "court"}
const MIN_OPEN: int = 2   # a letter is written only when this many of its options are open
const MAX_SOLD_SHARE: float = 0.5

# The Sendeve's price (ROADMAP Phase 2): a share of the seller's voyage profit over the trailing
# year, at about four-fifths, with a floor (see _sendeve_price).
const SENDEVE_SHARE: float = 0.25
const SENDEVE_PRICE_FRACTION: float = 0.8
const SENDEVE_PRICE_FLOOR: float = 100.0
const SENDEVE_TRAILING_WEEKS: int = 52
# What creditors must be paid to wait: the house's shortfall, rounded up to DEBT_STEP, and no less than DEBT_FLOOR.
const DEBT_STEP: float = 50.0
const DEBT_FLOOR: float = 500.0

# The deck's schema; validate() holds data/dilemmas.json to it.
const LETTER_KEYS: Array = ["id", "source", "trigger", "cast", "title", "text", "options", "amount",
	"cooldown", "once", "per_ban", "when"]
const OPTION_KEYS: Array = ["label", "result", "stakes", "effects", "needs"]
const TRIGGER_KEYS: Dictionary = {"event": ["kind"], "yearly": ["week", "p", "from_year"],
	"standing_below": ["level"], "loss": ["whose"], "state": [], "answered": ["id", "options", "after"],
	"rival_news": ["kind"], "friend_event": []}
const LETTER_REQUIRED: Array = ["id", "source", "trigger", "title", "text", "options"]
const OPTION_REQUIRED: Array = ["label", "result", "stakes", "effects"]
const CASTS: Array = ["rival", "cold_rival", "warm_rival", "rival_two_ships", "factor", "captain", "kontor",
	"empty_post", "sendeve", "creditors", "disloyal", "old_captain", "feuding_captains",
	"local_factor", "city_person", "posted_nephew", "empty_chain_post", "friend_at_port", "rival_port", "news_port", "rival_news_port", "cog_partner",
	"rival_post", "bargain_price"]
const CITY_CASTS: Array = ["factor", "kontor", "empty_post", "disloyal", "rival_port", "news_port", "rival_news_port"]
const PRICE_CASTS: Dictionary = {"sendeve": ["price", "own_price"], "creditors": ["debt"], "bargain_price": ["price"]}
# The conditions a letter's "when" and an option's "needs" may hold (see holds).
const CONDITIONS: Array = ["min_year", "max_year", "office", "min_standing", "max_standing", "min_friends",
	"min_cogs", "flag", "not_flag", "banned", "insolvent", "hard_pressed", "winter", "post_at_letter"]
const OFFICE_NAMES: Dictionary = {"kaufmann": "a merchant", "ratsherr": "a seat in the Rat",
	"burgermeister": "the Bürgermeister's chain"}


static func load_deck() -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string("res://data/dilemmas.json"))


# Each week: at most one new letter for every house that takes letters. Deck order is
# priority: the first letter whose trigger finds its moment is written, and no other that week.
static func update(world) -> void:
	for m in world.merchants:
		if not m.has("house"):
			continue
		for spec in world.deck:
			var ctx: Dictionary = _trigger(world, m, spec)
			if not ctx.is_empty() and _write(world, m, spec, ctx):
				break


# "" when every condition holds for the house, else the first that fails, in the words a
# locked option shows ("needs a friend among the houses").
static func holds(world, m: Dictionary, cond: Dictionary, ctx: Dictionary = {}) -> String:
	var h: Dictionary = m["house"]
	for k in cond:
		var v = cond[k]
		match k:
			"post_at_letter":
				if (m["home"] == ctx.get("city") or m["factors"].has(ctx.get("city"))) != bool(v):
					return "your house already has a post here" if not v else "your house has no post here"
			"min_year":
				if _year(world) < int(v):
					return "not before %d" % (world.START_YEAR + int(v))
			"max_year":
				if _year(world) > int(v):
					return "too late: only until %d" % (world.START_YEAR + int(v))
			"office":   # the player's ladder: a rival neither holds office nor stands for it
				if m.has("temper") or not v.has(h["office"]):
					return "needs %s" % " or ".join(v.map(func(o): return OFFICE_NAMES.get(o, o)))
			"min_standing":
				if float(h["standing"]) < float(v):
					return "needs a better name in the Rat (standing %d)" % int(v)
			"max_standing":
				if float(h["standing"]) > float(v):
					return "not for a house of so good a name"
			"min_friends":
				if friends(m) < int(v):
					return "needs a friend among the houses" if int(v) == 1 else "needs %d friends among the houses" % int(v)
			"min_cogs":
				if m["ships"].size() < int(v):
					return "needs %d cogs" % int(v)
			"flag":
				if not h["flags"].has(v):
					return "your house has not come to this yet"
			"not_flag":
				if h["flags"].has(v):
					return "your house has already chosen otherwise"
			"banned":
				if (not h["banned"].is_empty()) != bool(v):
					return "only while the house is out of the Hanse" if v else "not while the house is out of the Hanse"
			"insolvent":
				if (float(m["capital"]) < 0.0) != bool(v):
					return "only while the house is in debt" if v else "not while the house is in debt"
			"hard_pressed":   # in the lay-up, without the coin to see its cogs through it and the next
				if (world.is_winter() and House.shortfall(world, m) > 0.0) != bool(v):
					return "only for a house short of coin in the lay-up" if v else "not while the house is short of coin"
			"winter":
				if world.is_winter() != bool(v):
					return "only in the lay-up" if v else "not in the lay-up"
	return ""


# Houses warm enough to share their letters.
static func friends(m: Dictionary) -> int:
	var n: int = 0
	for id in m["house"]["relations"]:
		if float(m["house"]["relations"][id]) >= House.FRIEND:
			n += 1
	return n


# Writes the letter into world.pending; false (and nothing recorded) if fewer than MIN_OPEN of
# its options are open to the house.
static func _write(world, m: Dictionary, spec: Dictionary, ctx: Dictionary) -> bool:
	var h: Dictionary = m["house"]
	var locks: Array = []
	var open: int = 0
	for o in spec["options"]:
		var reason: String = holds(world, m, o.get("needs", {}), ctx)
		if reason == "":
			reason = _beyond_means(world, m, o["effects"], ctx)
		locks.append(reason)
		open += 1 if reason == "" else 0
	if open < MIN_OPEN:
		return false
	if ctx.has("seen"):
		h["seen"][ctx["seen"]] = true
		ctx.erase("seen")
	h["last"][spec["id"]] = world.week
	if spec.get("per_ban", false):
		if not h.has("per_ban_seen"):
			h["per_ban_seen"] = {}
		h["per_ban_seen"][spec["id"]] = int(h.get("bans", 0))
	ctx["scale"] = House.scale(m)
	var names: Dictionary = letter_names(world, m, spec, ctx)
	var options: Array = []
	for i in spec["options"].size():
		var o: Dictionary = spec["options"][i]
		options.append({"label": o["label"].format(names), "result": o["result"].format(names),
			"effects": o["effects"], "stakes": o["stakes"], "needs": o.get("needs", {}), "locked": locks[i]})
	world.pending.append({"id": spec["id"], "source": spec["source"], "merchant": m["id"], "week": world.week,
		"ctx": ctx, "names": names, "title": spec["title"].format(names), "text": spec["text"].format(names),
		"options": options})
	return true


static func letter_names(world, m: Dictionary, spec: Dictionary, ctx: Dictionary) -> Dictionary:
	var names: Dictionary = {"amount": "%d" % (roundf(float(spec.get("amount", 0.0)) * float(ctx["scale"]) / 10.0) * 10.0),
		"home": world.city_info[m["home"]]["name"]}
	for k in ["price", "own_price", "debt"]:
		if ctx.has(k):
			names[k] = "%d" % roundf(float(ctx[k]))
	if ctx.has("city"):
		names["city"] = world.city_info[ctx["city"]]["name"]
	if ctx.has("rival"):
		var rival: Dictionary = world.merchant_by_id(ctx["rival"])
		names["rival"] = rival.get("name", ctx["rival"])
	if ctx.has("person"):
		names["person"] = House.person_by_id(m, int(ctx["person"])).get("name", "your man")
	return names


# Why an option's bargain cannot be struck, or "". A cog bought is the house's one cog of the year,
# as a keel laid is, so a second is locked. Nor can a price be more than the house that pays it
# holds, this one or the other (other sums are shares of its own coin).
static func _beyond_means(world, m: Dictionary, effects: Array, ctx: Dictionary) -> String:
	var rival: Dictionary = world.merchant_by_id(ctx.get("rival", ""))
	var proposed: Dictionary = {}
	for e in effects:
		if not ["share_in", "share_out"].has(e[0]):
			continue
		var seller: String = m["id"] if e[0] == "share_out" else ctx.get("rival", "")
		proposed[seller] = float(proposed.get(seller, 0.0)) + float(e[1])
	for seller in proposed:
		var sold: float = float(proposed[seller])
		for share in world.shares:
			if share["target"] == seller and int(share["until"]) > world.week:
				sold += float(share["share"])
		if sold > MAX_SOLD_SHARE + 1e-8:
			return "this house cannot sell more than half its voyage profits"
	var risked: int = effects.filter(func(e): return e[0] == "levy" and float(e[2]) > 0.0).size()
	if risked > 0 and House.cogs_for_sale(m).size() < risked:
		return "you have no cog to spare" if risked == 1 else "you have not %d cogs to spare" % risked
	for e in effects:
		if e[0] == "post" and House.post_on_loan(m, ctx.get("city", "")):
			return "the post is held for your factor's return"
		if e[0] == "post" and e.size() > 2 and e[2] == "buy_rival_post" and not rival.get("factors", []).has(ctx["city"]):
			return "the other house has no post here to sell"
		if e[0] == "factor_leaves" and e.size() > 1 and str(e[1]) == "on_loan":
			var person: Dictionary = House.person_by_id(m, ctx.get("person", -1))
			if person.is_empty() or person.get("on_loan", false):
				return "the factor is unavailable for a loan"
			if not rival.has("house") or rival["factors"].has(ctx["city"]) or House.post_on_loan(rival, ctx["city"]):
				return "the other house cannot take a factor at this post"
		if e[0] == "factor_leaves" and m["house"]["selling"].has(ctx.get("person", -1)):
			return "his cog has already been sold"
		if e[0] == "post" and e.size() > 2 and e[2] == "reassign_captain":
			if House.person_by_id(m, ctx.get("person", -1)).get("role") != "captain":
				return "the master is no longer in your service"
			if m["factors"].has(ctx["city"]):
				return "your house already has a post here"
			if m["house"]["selling"].has(ctx.get("person", -1)):
				return "his cog has already been sold"
		if e[0] == "coin_abs" and -float(e[1]) > maxf(0.0, float(m["capital"])):
			return "needs %d marks" % ceili(-float(e[1]))
		if e[0] == "take_ship" and bool(m["house"]["keel_laid"]):
			return "your house has already added its one cog this year"
		if e[0] == "sell_cog" and House.cogs_for_sale(m).is_empty():
			return "you have no cog to spare"
		if e[0] == "borrow" and not rival.is_empty() and float(ctx["debt"]) > float(rival["capital"]):
			return "%s cannot find %d marks" % [rival.get("name", rival["id"]), ceili(float(ctx["debt"]))]
		if e[0] != "coin_ctx":
			continue
		var cost: float = -float(e[1]) * float(ctx.get(e[2] if e.size() > 2 else "price", 0.0))
		if cost > 0.0 and cost > float(m["capital"]):
			return "needs %d marks" % ceili(cost)
		if cost < 0.0 and not rival.is_empty() and -cost > float(rival["capital"]):
			return "%s cannot find %d marks" % [rival.get("name", rival["id"]), ceili(-cost)]
	return ""


# Letters waiting on this house.
static func waiting(world, m: Dictionary, refresh: bool = false) -> Array:
	var letters: Array = world.pending.filter(func(l): return l["merchant"] == m["id"])
	if refresh:
		for letter in letters:
			_refresh_locks(world, m, letter)
	return letters


static func _refresh_locks(world, m: Dictionary, letter: Dictionary) -> void:
	for o in letter["options"]:
		if o["locked"] != "":
			continue
		var reason: String = holds(world, m, o.get("needs", {}), letter["ctx"])
		if reason == "" and _ops_in(o["effects"]).has("take_ship"):
			var seller: Dictionary = world.merchant_by_id(letter["ctx"].get("rival", ""))
			if seller.get("ships", []).size() < 2:
				reason = "the other house has no cog to spare"
		o["locked"] = _beyond_means(world, m, o["effects"], letter["ctx"]) if reason == "" else reason


# Answers a letter with option `index`. Returns what happened, as lines.
static func answer(world, letter: Dictionary, index: int) -> Array:
	if not world.pending.has(letter):
		return []
	var m: Dictionary = world.merchant_by_id(letter["merchant"])
	_refresh_locks(world, m, letter)
	var o: Dictionary = letter["options"][index]
	if o.get("locked", "") != "":   # a locked option cannot be taken; the letter still waits
		return []
	world.pending.erase(letter)
	var names: Dictionary = letter["names"]
	var told: Array = [o["result"]]
	var before: Dictionary = House.ledger_values(m) if m["id"] == "player" else {}
	letter["ctx"]["letter"] = letter["id"]
	for line in House.apply(world, m, o["effects"], letter["ctx"], "%s|%d|%s" % [letter["id"], letter["week"], m["id"]]):
		told.append(line.format(names))
	if _ops_in(o["effects"]).has("post") and letter["ctx"].has("city"):
		letter["ctx"]["person"] = House.person_at(m, "factor", letter["ctx"]["city"]).get("id", -1)
	var record: Dictionary = {"week": world.week, "id": letter["id"], "option": index, "ctx": letter["ctx"]}
	if not before.is_empty():
		record["title"] = letter["title"]
		record["choice"] = o["label"]
		record["changes"] = House.ledger_changes(m, before)
	m["house"]["answers"].append(record)
	House.note(world, m, "%s: %s" % [letter["title"], o["label"]], false)
	return told


# Answers every letter waiting on the house by `policy` (see choose): a house no one plays.
static func answer_all(world, m: Dictionary, policy: String) -> void:
	for letter in waiting(world, m, true):
		answer(world, letter, choose(world, m, letter, policy))


# How much each ledger matters to a house that answers by rule. "balanced": every ledger
# counts, and one that has run low counts for more. "coin", "house", "standing" or "rivals":
# that ledger outweighs all the others together, which only break its ties.
static func weights(m: Dictionary, policy: String) -> Dictionary:
	var w: Dictionary = {"coin": 1.0,
		"house": clampf(1.5 - House.mean_loyalty(m) / 100.0, 0.25, 1.5),
		"standing": clampf(1.5 - float(m["house"]["standing"]) / 100.0, 0.25, 1.5),
		"rivals": clampf(1.5 - (House.mean_relation(m) + 100.0) / 200.0, 0.25, 1.5)}
	if w.has(policy):
		w[policy] = float(w[policy]) + SINGLE_MINDED
	return w


# The option a house that answers by rule would take (the first open one, among equals).
static func choose(_world, m: Dictionary, letter: Dictionary, policy: String) -> int:
	var w: Dictionary = weights(m, policy)
	var best: int = -1
	var best_score: float = -INF
	for i in letter["options"].size():
		if letter["options"][i].get("locked", "") != "":
			continue
		var score: float = 0.0
		for k in letter["options"][i]["stakes"]:
			score += float(w.get(k, 0.0)) * float(letter["options"][i]["stakes"][k])
		if score > best_score + 1e-9:
			best = i
			best_score = score
	return best


static func _year(world) -> int:
	return int(floor(float(world.week) / world.WEEKS_PER_YEAR))


# A per-ban letter (the petition) is written at most once per Verhansung. house.gd counts bans in
# h["bans"]; this remembers the ban the letter was last written in (h["per_ban_seen"]).
static func _used_this_ban(h: Dictionary, id: String) -> bool:
	var seen: Dictionary = h.get("per_ban_seen", {})
	return seen.has(id) and int(seen[id]) == int(h.get("bans", 0))


# The winter council of a house that answers by rule. A balanced house serves the ledger it
# weighs most, or the next when that action cannot be had, down to coin: what weighs less than coin
# is not worth silver to it, so with its keel laid it keeps the rest (measured both ways, HISTORY
# Phase 3). A one-ledger house serves its own ledger first and buys cogs after, or whichever of the
# two can be had; it never serves another ledger, so the house that counts only coin keeps its
# silver once its keel is laid.
static func council(world, m: Dictionary, policy: String) -> void:
	var first: bool = true
	while world.is_winter() and int(m["house"]["council_left"]) > 0:
		var done: bool = false
		for action in _council_order(m, policy, first):
			if House.council_do(world, m, action):
				done = true
				break
		if not done:
			break
		first = false


# The council actions a house that answers by rule would take now, the most wanted first.
static func _council_order(m: Dictionary, policy: String, first: bool) -> Array:
	if policy != "balanced":
		var own: String = COUNCIL_FOR.get(policy, "cog")
		return [own, "cog"] if first else ["cog", own]
	var w: Dictionary = weights(m, policy)
	var left: Array = LEDGERS.duplicate()
	var order: Array = []
	while not left.is_empty():
		var top: String = left[0]
		for k in left:
			if float(w[k]) > float(w[top]) + 1e-9:
				top = k
		left.erase(top)
		order.append(COUNCIL_FOR.get(top, "cog"))
		if top == "coin":
			break
	return order


# --- Triggers: {} unless the letter should be written now; else its context ---

static func _trigger(world, m: Dictionary, spec: Dictionary) -> Dictionary:
	var h: Dictionary = m["house"]
	var t: Dictionary = spec["trigger"]
	var last: int = int(h["last"].get(spec["id"], -100000))
	if world.week - last < int(spec.get("cooldown", 0)):
		return {}
	if spec.get("once", false) and h["last"].has(spec["id"]):
		return {}
	if spec.get("per_ban", false) and _used_this_ban(h, spec["id"]):
		return {}
	if spec.has("when") and holds(world, m, spec["when"]) != "":
		return {}
	var ctx: Dictionary = {}
	match t["on"]:
		"state":       # the house is as "when" describes (once, or after a cooldown)
			ctx = {"ok": true}
		"answered":    # a while after the house gave one of these answers to an earlier letter
			ctx = _unseen_answer(world, m, t, spec["id"])
		"event":       # the house hears of an event of this kind
			ctx = _unseen_event(world, m, t["kind"], spec["id"])
		"friend_event":
			ctx = _unseen_event(world, m, "", spec["id"])
		"rival_news":
			ctx = _unseen_rival_news(world, m, t["kind"], spec["id"])
		"yearly":      # a week of the year, in the years a keyed roll allows
			var year: int = _year(world)
			var in_year: int = world.week % world.WEEKS_PER_YEAR
			if in_year < int(t["week"]) or in_year >= int(t["week"]) + YEARLY_WINDOW or last >= year * world.WEEKS_PER_YEAR:
				return {}
			if year < int(t.get("from_year", 0)) or not world.events.roll(float(t["p"]), "letter|%s|%d|%s" % [spec["id"], year, m["id"]]):
				return {}
			ctx = {"until": year * world.WEEKS_PER_YEAR + world.WINTER_START_WEEK}
		"standing_below":
			if float(h["standing"]) >= float(t["level"]) or not h["banned"].is_empty():
				return {}
			ctx = {"ok": true}
		"loss":        # a cargo lost to pirates this week: the house's own, or a rival's
			ctx = _unseen_loss(world, m, t["whose"] == "own", spec["id"])
	if ctx.is_empty():
		return {}
	# An event, loss or answer is marked seen once its letter is written, or when no one can
	# be cast for it; a letter passed over for its locks may still come the next week.
	var seen: String = ctx.get("seen", "")
	ctx = _cast(world, m, spec, ctx)
	if ctx.is_empty() and seen != "":
		h["seen"][seen] = true
	return ctx


static func _unseen_event(world, m: Dictionary, kind: String, id: String) -> Dictionary:
	for e in world.events.history:
		if (kind != "" and e["kind"] != kind) or int(e["until"]) <= world.week:
			continue
		var key: String = "%s|%d|%s" % [id, e["week"], e["city"]]
		if m["house"]["seen"].has(key) or int(e["week"]) > Merchant.news_written(world, m, e["city"]):
			continue
		# A house with leave to land until this closure ends has nothing to decide about it.
		if id == "embargo" and House.exempt(world, m, e["city"]) and House._until(m["house"]["exempt"], e["city"]) >= int(e["until"]):
			continue
		return {"city": e["city"], "until": int(e["until"]), "seen": key}
	return {}


static func _unseen_rival_news(world, m: Dictionary, kind: String, id: String) -> Dictionary:
	for rival in House.others(world, m):
		var log: Array = rival.get("house", {}).get("log", [])
		var written: int = -1
		for i in range(log.size() - 1, -1, -1):
			var entry: Dictionary = log[i]
			if int(entry["week"]) < world.week - world.WEEKS_PER_YEAR:
				break
			if entry["kind"] != kind:
				continue
			if written < 0:
				written = Merchant.news_written(world, m, rival["home"])
			if int(entry["week"]) > written:
				continue
			var key: String = "%s|%s|%d" % [id, rival["id"], i]
			if not m["house"]["seen"].has(key):
				return {"city": rival["home"], "rival": rival["id"], "seen": key}
	return {}


# The earliest answer to letter t["id"] among t["options"], at least t["after"] weeks old, that
# has not yet brought this letter. The context carries who and where the first letter was about.
static func _unseen_answer(world, m: Dictionary, t: Dictionary, id: String) -> Dictionary:
	var answers: Array = m["house"]["answers"]
	for i in answers.size():
		var a: Dictionary = answers[i]
		if a["id"] != t["id"] or not t["options"].any(func(o): return int(o) == int(a["option"])):
			continue
		if world.week - int(a["week"]) < int(t["after"]):
			continue
		if id == "cog_remembered" and not a.get("ctx", {}).get("cog_delivered", false):
			continue
		var key: String = "%s|answer|%d" % [id, i]
		if m["house"]["seen"].has(key):
			continue
		var ctx: Dictionary = {"answered": int(a["week"]), "seen": key}
		for k in ["city", "rival", "person", "until"]:
			if a.get("ctx", {}).has(k):
				ctx[k] = a["ctx"][k]
		return ctx
	return {}


static func _unseen_loss(world, m: Dictionary, own: bool, id: String) -> Dictionary:
	for i in range(world.ledger.size() - 1, -1, -1):
		var v: Dictionary = world.ledger[i]
		if int(v["week"]) < world.week - 1:
			break
		if not v["lost"] or (v["merchant"] == m["id"]) != own:
			continue
		if not own and not House.others(world, m).any(func(o): return o["id"] == v["merchant"]):
			continue
		var key: String = "%s|%d" % [id, i]
		if m["house"]["seen"].has(key):
			continue
		return {"city": v["dest"], "rival": v["merchant"], "seen": key} if not own else {"city": v["dest"], "seen": key}
	return {}


# Fills in who the letter is about (spec["cast"]): a rival, a person of the house, a port. {} if
# the house has no one to fill a part, and then the letter is not written.
static func _cast(world, m: Dictionary, spec: Dictionary, ctx: Dictionary) -> Dictionary:
	var key: String = "cast|%s|%d|%s" % [spec["id"], _year(world), m["id"]]
	for part in spec.get("cast", []):
		match part:
			"rival":          # any other house
				var rivals: Array = House.others(world, m)
				if spec["trigger"]["on"] == "event":   # news of a port is no news to the house that lives there
					rivals = rivals.filter(func(o): return o["home"] != ctx["city"])
				if spec["cast"].has("sendeve"):   # priced by the past year, so it must have been an ordinary one
					if not House.sound_year(world, m):
						return {}
					rivals = rivals.filter(func(o): return House.sound_year(world, o))
				if rivals.is_empty():
					return {}
				ctx["rival"] = rivals[world.events.pick(rivals.size(), key + "r")]["id"]
			"cold_rival":     # the house that likes this one least
				var cold: Dictionary = House.coldest_rival(world, m)
				if cold.is_empty():
					return {}
				ctx["rival"] = cold["id"]
			"warm_rival":     # the house that likes this one best
				var warm: Dictionary = House.warmest_rival(world, m)
				if warm.is_empty():
					return {}
				ctx["rival"] = warm["id"]
			"rival_two_ships":   # the rival already in the letter must have a cog to spare
				if world.merchant_by_id(ctx.get("rival", "")).get("ships", []).size() < 2:
					return {}
			"factor":         # an able factor on an ordinary wage, a year in his post
				var hired_by: int = world.week - 40
				var factors: Array = m["house"]["people"].filter(func(p): return p["role"] == "factor" and p["able"] and is_equal_approx(float(p["wage"]), 1.0) and int(p["since"]) <= hired_by)
				if factors.is_empty():
					return {}
				var f: Dictionary = factors[world.events.pick(factors.size(), key + "f")]
				ctx["person"] = f["id"]
				ctx["city"] = f["post"]
			"captain":        # a captain without the right to his own cargo
				var captains: Array = m["house"]["people"].filter(func(p): return p["role"] == "captain" and float(p["cut"]) <= 0.0)
				if captains.is_empty():
					return {}
				ctx["person"] = captains[world.events.pick(captains.size(), key + "c")]["id"]
			"kontor":         # one of the great Kontor ports
				ctx["city"] = House.KONTOR_PORTS[world.events.pick(House.KONTOR_PORTS.size(), key + "k")]
			"empty_post":     # a port where the house keeps no factor, the Kontore first
				var can_post: Callable = func(c): return c != m["home"] and not m["factors"].has(c) and not House.post_on_loan(m, c)
				var free: Array = House.KONTOR_PORTS.filter(can_post)
				if free.is_empty():
					free = world.city_ids.filter(can_post)
				if free.is_empty():
					return {}
				ctx["city"] = free[world.events.pick(free.size(), key + "p")]
			"sendeve":       # what a share in the rival's cogs costs, and what one in the house's own fetches
				if world.merchant_by_id(ctx.get("rival", "")).is_empty():
					return {}
				ctx["price"] = _sendeve_price(world, ctx["rival"])
				ctx["own_price"] = _sendeve_price(world, m["id"])
			"creditors":     # the sum that would see the house through
				ctx["debt"] = maxf(DEBT_FLOOR, ceilf(House.shortfall(world, m) / DEBT_STEP) * DEBT_STEP)
			"disloyal", "old_captain", "feuding_captains":
				var people: Array = m["house"]["people"].filter(func(p):
					if p["role"] == "captain" and m["house"]["selling"].has(p["id"]):
						return false
					if part == "disloyal":
						return float(p["loyalty"]) < House.DISLOYAL
					return p["role"] == "captain" and (part != "old_captain" or world.week - int(p["since"]) >= 260))
				if people.is_empty():
					return {}
				people.sort_custom(func(a, b): return int(a["since"]) < int(b["since"]))
				var person: Dictionary = people[world.events.pick(people.size(), key + "man")] if part == "disloyal" else people[0]
				ctx["person"] = person["id"]
				if part == "disloyal":
					ctx["city"] = person["post"] if person["role"] == "factor" else m["home"]
				if part == "feuding_captains":
					if people.size() < 2:
						return {}
					ctx["other_person"] = people[1]["id"]
			"local_factor", "posted_nephew":
				var factor: Dictionary = House.person_at(m, "factor", ctx["city"])
				if factor.is_empty() or (part == "posted_nephew" and factor["id"] != ctx.get("person")):
					return {}
				ctx["person"] = factor["id"]
			"city_person":
				ctx["person"] = House.person_at(m, "factor", ctx["city"]).get("id", -1)
			"empty_chain_post":
				if m["factors"].has(ctx["city"]) or ctx["city"] == m["home"] or House.post_on_loan(m, ctx["city"]) or world.closed_to(m, ctx["city"]):
					return {}
			"friend_at_port":
				var friends_here: Array = House.others(world, m).filter(func(o):
					return o["home"] == ctx["city"] and House.relation(m, o["id"]) >= House.FRIEND)
				if friends_here.is_empty():
					return {}
				ctx["rival"] = friends_here[0]["id"]
			"rival_port":
				ctx["city"] = world.merchant_by_id(ctx["rival"])["home"]
			"news_port", "rival_news_port":
				var ports: Array = world.city_ids.filter(func(city): return Merchant.news_lag(world, m, city) > 0)
				if part == "rival_news_port":
					var sources: Array = House.others(world, m).filter(func(o): return ports.has(o["home"]))
					if sources.is_empty():
						return {}
					var source: Dictionary = sources[world.events.pick(sources.size(), key + "source")]
					ctx["rival"] = source["id"]
					ctx["city"] = source["home"]
				else:
					if ports.is_empty():
						return {}
					ctx["city"] = ports[world.events.pick(ports.size(), key + "port")]
			"cog_partner":
				var sellers: Array = House.others(world, m).filter(func(o): return o["ships"].size() >= 2)
				if sellers.is_empty():
					return {}
				ctx["rival"] = sellers[world.events.pick(sellers.size(), key + "seller")]["id"]
			"rival_post":
				var rival: Dictionary = world.merchant_by_id(ctx["rival"])
				var posts: Array = rival["factors"].filter(func(city): return city != m["home"] and not m["factors"].has(city))
				if not posts.is_empty():
					ctx["city"] = posts[0]
			"bargain_price":
				ctx["price"] = roundf(0.05 * House.scale(m))
	return ctx


# The price of a Sendeve in this house's cogs, from its voyages over the trailing year.
static func _sendeve_price(world, seller_id: String) -> float:
	var profit: float = 0.0
	for i in range(world.ledger.size() - 1, -1, -1):
		var v: Dictionary = world.ledger[i]
		if int(v["week"]) < world.week - SENDEVE_TRAILING_WEEKS:
			break
		if v["merchant"] == seller_id:
			profit += float(v["profit"])
	return maxf(SENDEVE_PRICE_FLOOR, SENDEVE_PRICE_FRACTION * SENDEVE_SHARE * profit)


# --- The deck's schema ---

# Every way `deck` breaks the schema, as lines; [] when it is sound.
static func validate(deck: Array) -> Array:
	var errors: Array = []
	var by_id: Dictionary = {}
	var raised: Array = []   # the flags some option raises; nothing else does
	for spec in deck:
		for o in spec.get("options", []):
			raised.append_array(_flags_in(o.get("effects", [])))
		var id: String = spec.get("id", "?")
		if by_id.has(id):
			errors.append("%s: the id is used twice" % id)
		by_id[id] = spec
	for spec in deck:
		var id: String = spec.get("id", "?")
		for k in LETTER_REQUIRED:
			if not spec.has(k):
				errors.append("%s: missing %s" % [id, k])
		for k in spec:
			if not LETTER_KEYS.has(k):
				errors.append("%s: unknown key %s" % [id, k])
		var t: Dictionary = spec.get("trigger", {})
		var on: String = t.get("on", "")
		if not TRIGGER_KEYS.has(on):
			errors.append("%s: unknown trigger %s" % [id, on])
		else:
			for k in t:
				if k != "on" and not TRIGGER_KEYS[on].has(k):
					errors.append("%s: trigger %s takes no %s" % [id, on, k])
			for k in TRIGGER_KEYS[on]:
				if not t.has(k) and k != "from_year":
					errors.append("%s: trigger %s needs %s" % [id, on, k])
		if on == "state" and not spec.get("once", false) and not spec.get("per_ban", false) and int(spec.get("cooldown", 0)) <= 0:
			errors.append("%s: a state letter needs once, per_ban or a cooldown" % id)
		if on == "answered" and t.has("id"):
			if not by_id.has(t["id"]):
				errors.append("%s: answers a letter that does not exist (%s)" % [id, t["id"]])
			else:
				for o in t.get("options", []):
					if int(o) < 0 or int(o) >= by_id[t["id"]].get("options", []).size():
						errors.append("%s: %s has no option %d" % [id, t["id"], int(o)])
		for part in spec.get("cast", []):
			if not CASTS.has(part):
				errors.append("%s: unknown cast %s" % [id, part])
		errors.append_array(_cond_errors(id, spec.get("when", {}), raised))
		if spec.get("options", []).size() < MIN_OPEN:
			errors.append("%s: a letter needs at least %d options" % [id, MIN_OPEN])
		for o in spec.get("options", []):
			for k in OPTION_REQUIRED:
				if not o.has(k):
					errors.append("%s: an option is missing %s" % [id, k])
			for k in o:
				if not OPTION_KEYS.has(k):
					errors.append("%s: unknown option key %s" % [id, k])
			for k in o.get("stakes", {}):
				if not LEDGERS.has(k):
					errors.append("%s: stakes on an unknown ledger %s" % [id, k])
			errors.append_array(_cond_errors(id, o.get("needs", {}), raised))
			errors.append_array(_effect_errors(id, o.get("effects", [])))
			var ops: Array = _ops_in(o.get("effects", []))
			if ops.has("end_event") and o.get("needs", {}).get("office", []) != ["burgermeister"]:
				errors.append("%s: only a Bürgermeister's option may move the world (end_event)" % id)
			if ops.has("intel") and not _gives_city(spec, by_id):
				errors.append("%s: intel needs a letter about a port (an event, a loss or a port in the cast)" % id)
			for k in _prices_in(o.get("effects", [])):
				if not spec.get("cast", []).any(func(p): return PRICE_CASTS.get(p, []).has(k)):
					errors.append("%s: an effect needs a cast part that sets %s" % [id, k])
	return errors


# Whether every letter of this kind is about a port (ctx["city"]), which "intel" needs.
static func _gives_city(spec: Dictionary, by_id: Dictionary, depth: int = 0) -> bool:
	var t: Dictionary = spec.get("trigger", {})
	if ["event", "loss", "friend_event", "rival_news"].has(t.get("on", "")) or spec.get("cast", []).any(func(p): return CITY_CASTS.has(p)):
		return true
	return t.get("on", "") == "answered" and depth < 8 and by_id.has(t.get("id", "")) \
		and _gives_city(by_id[t["id"]], by_id, depth + 1)


static func _ops_in(effects: Array) -> Array:
	var ops: Array = []
	for e in effects:
		ops.append(e[0])
		if e[0] == "chance" and e.size() >= 4:
			ops.append_array(_ops_in(e[2]))
			ops.append_array(_ops_in(e[3]))
	return ops


static func _flags_in(effects: Array) -> Array:
	var flags: Array = []
	for e in effects:
		if e[0] == "flag":
			flags.append(e[1])
		elif e[0] == "chance" and e.size() >= 4:
			flags.append_array(_flags_in(e[2]))
			flags.append_array(_flags_in(e[3]))
	return flags


# The sums these effects read from ctx.
static func _prices_in(effects: Array) -> Array:
	var keys: Array = []
	for e in effects:
		if e[0] == "coin_ctx":
			keys.append(e[2] if e.size() > 2 else "price")
		elif e[0] in ["relief", "borrow", "defer_wages"]:
			keys.append("debt")
		elif e[0] == "chance" and e.size() >= 4:
			keys.append_array(_prices_in(e[2]))
			keys.append_array(_prices_in(e[3]))
	return keys


static func _cond_errors(id: String, cond: Dictionary, raised: Array) -> Array:
	var errors: Array = []
	for k in cond:
		if not CONDITIONS.has(k):
			errors.append("%s: unknown condition %s" % [id, k])
		elif (k == "flag" or k == "not_flag") and not raised.has(cond[k]):
			errors.append("%s: no option raises the flag %s" % [id, cond[k]])
		elif k == "office" and not cond[k] is Array:
			errors.append("%s: office takes a list" % id)
		elif k == "office":
			for o in cond[k]:
				if not House.OFFICES.has(o):
					errors.append("%s: unknown office %s" % [id, o])
		elif k == "post_at_letter" and not cond[k] is bool:
			errors.append("%s: post_at_letter takes true or false" % id)
	return errors


static func _effect_errors(id: String, effects: Array) -> Array:
	var errors: Array = []
	for e in effects:
		if not House.OPS.has(e[0]):
			errors.append("%s: unknown op %s" % [id, e[0]])
		elif e[0] == "office" and not House.OFFICES.has(e[1]):
			errors.append("%s: unknown office %s" % [id, e[1]])
		elif e[0] == "chance":
			errors.append_array(_effect_errors(id, e[2]))
			errors.append_array(_effect_errors(id, e[3]))
	return errors
