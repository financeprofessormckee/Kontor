extends RefCounted

# Seeded shocks. This is the ONLY source of randomness in the sim; everything else is
# deterministic given the seed. Each week it expires old events, maybe starts new ones,
# and rewrites the world's modifier tables from the active set.

const SPECS: Array = [
	{"kind": "harvest_failure", "weekly_p": 1.0 / 60.0, "weeks": 30,
		"cities": ["stralsund", "danzig", "riga", "reval"], "good": "grain", "prod_mult": 0.35},
	{"kind": "herring_failure", "weekly_p": 1.0 / 150.0, "weeks": 26,
		"cities": ["scania"], "good": "fish", "prod_mult": 0.3},
	{"kind": "plague", "weekly_p": 1.0 / 200.0, "weeks": 40,
		"cities": [], "good": "", "prod_mult": 0.7, "cons_mult": 0.6},
	{"kind": "pirates", "weekly_p": 1.0 / 70.0, "weeks": 24,
		"cities": ["visby", "scania", "bergen", "stockholm", "reval"], "risk": 0.2},
	{"kind": "war_closure", "weekly_p": 1.0 / 160.0, "weeks": 20,
		"cities": ["scania", "bergen", "visby", "stockholm", "bruges"]},
]

var rng: RandomNumberGenerator = RandomNumberGenerator.new()
var loss_rng: RandomNumberGenerator = RandomNumberGenerator.new()
var seed_value: int = 0
var random_enabled: bool = true
var active: Array = []   # {"kind", "city", "until", ...spec fields}
var history: Array = []  # every event started: {"week", "kind", "city", "until"}


func setup(world_seed: int, enable_random: bool) -> void:
	seed_value = world_seed
	rng.seed = world_seed
	random_enabled = enable_random


# Scripted events (tests, historical arcs) use the same shape as random ones.
func start(world, spec: Dictionary, city: String) -> void:
	var e: Dictionary = spec.duplicate()
	e["city"] = city
	e["until"] = world.week + int(spec["weeks"])
	active.append(e)
	history.append({"week": world.week, "kind": spec["kind"], "city": city, "until": e["until"]})


func update(world) -> void:
	var w: int = world.week
	active = active.filter(func(e): return int(e["until"]) > w)
	if random_enabled:
		for spec in SPECS:
			if rng.randf() < float(spec["weekly_p"]):
				var pool: Array = spec["cities"] if not spec["cities"].is_empty() else world.city_ids
				start(world, spec, pool[rng.randi_range(0, pool.size() - 1)])
	world.reset_modifiers()
	for e in active:
		var c: String = e["city"]
		match e["kind"]:
			"harvest_failure", "herring_failure":
				world.prod_mult[c][e["good"]] *= float(e["prod_mult"])
			"plague":
				for g in world.prod_mult[c]:
					world.prod_mult[c][g] *= float(e["prod_mult"])
					world.cons_mult[c][g] *= float(e["cons_mult"])
			"pirates":
				world.pirate_risk[c] = maxf(world.pirate_risk[c], float(e["risk"]))
			"war_closure":
				world.closed[c] = true


# A voyage's fate is drawn from its own `key`, not from the event stream. The events of a seed
# are then the same whatever the houses do, so two runs of a seed can be compared as a pair.
func roll_loss(risk: float, key: String) -> bool:
	return roll(risk, key)


# Any other chance in the sim (letters, denunciations, defaults) is a keyed roll too.
func roll(p: float, key: String) -> bool:
	if p <= 0.0:
		return false
	loss_rng.seed = hash("%d|%s" % [seed_value, key])
	return loss_rng.randf() < p


# A keyed choice among `n`: 0 .. n-1.
func pick(n: int, key: String) -> int:
	loss_rng.seed = hash("%d|%s" % [seed_value, key])
	return loss_rng.randi_range(0, n - 1)
