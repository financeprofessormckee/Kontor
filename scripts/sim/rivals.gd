extends RefCounted

# The other houses (ROADMAP §1.4). A rival carries the house layer like the player's house, and a
# temper: one of the rules of answering in dilemmas.gd, by which world.gd has it answer its own
# letters and hold its winter council. It deals only with other rivals (House.others).

const House = preload("res://scripts/sim/house.gd")

# The standard cast. Beating the one-ledger houses is the ordinary game; the balanced ones are
# the difficulty.
const CAST: Array = [
	{"name": "House Warendorp", "home": "lubeck", "trades": "greedy", "temper": "balanced"},
	{"name": "House Pleskow", "home": "danzig", "trades": "diversified", "temper": "balanced"},
	{"name": "House Hoyer", "home": "hamburg", "trades": "greedy", "temper": "coin"},
	{"name": "House Darsow", "home": "riga", "trades": "diversified", "temper": "standing"},
	{"name": "House Castorp", "home": "stralsund", "trades": "greedy", "temper": "rivals"},
	{"name": "House Veckinchusen", "home": "bruges", "trades": "diversified", "temper": "house"},
]


# Adds the cast to the world, each house with `cogs` and `capital`, as rival0, rival1 and so on.
static func add_cast(world, cogs: int, capital: float, difficulty: String = "standard") -> void:
	for i in CAST.size():
		var row: Dictionary = CAST[i]
		var m: Dictionary = world.add_merchant("rival%d" % i, row["trades"], row["home"], cogs, capital)
		m["name"] = row["name"]
		m["temper"] = row["temper"]
		if difficulty == "easy" and i == 1:
			m["temper"] = "rivals"
		elif difficulty == "hard" and i == 2:
			m["temper"] = "balanced"
		House.setup(world, m)
