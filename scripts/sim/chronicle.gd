extends RefCounted

# The scripted history of the campaign (ROADMAP Phase 6): the Valdemar arc, from the return to Bruges
# in 1360 to the talks at Stralsund, laid over a seed's random events. data/chronicle.json holds the
# "acts" (the pages shown as each opens), the "news" line of each narrative kind, and the "timeline".
# A row's kind is either one events.gd knows (it takes that spec's fields) or a narrative kind, which
# moves nothing and is there to be heard of and to bring its letter. Nothing here draws from the
# event stream, so a seed's random events are the same with the chronicle and without it.

const PATH: String = "res://data/chronicle.json"


# Makes this world a campaign. Call it once, before the first tick.
static func begin(world) -> void:
	world.campaign = true
	world.chronicle = JSON.parse_string(FileAccess.get_file_as_string(PATH))


static func start_week(world, row: Dictionary) -> int:
	return int(row["year"]) * world.WEEKS_PER_YEAR + int(row["week"])


# Starts the rows whose week this is.
static func update(world) -> void:
	for row in world.chronicle["timeline"]:
		if start_week(world, row) != world.week:
			continue
		var spec: Dictionary = row.duplicate()
		spec["weeks"] = maxi(1, int(row["weeks"]) - int(world.brought_forward.get(_key(row["kind"], row["city"]), 0)))
		world.events.start(world, spec, row["city"])


# Ends an event `weeks` sooner: the next of its kind the chronicle still holds for that port, or, if
# none is to come, the one now running there.
static func bring_forward(world, kind: String, city: String, weeks: int) -> void:
	for row in world.chronicle.get("timeline", []):
		if row["kind"] == kind and row["city"] == city and start_week(world, row) >= world.week:
			world.brought_forward[_key(kind, city)] = int(world.brought_forward.get(_key(kind, city), 0)) + weeks
			return
	for table in [world.events.active, world.events.history]:
		for e in table:
			if e["kind"] == kind and e["city"] == city and int(e["until"]) > world.week:
				e["until"] = maxi(world.week, int(e["until"]) - weeks)


static func _key(kind: String, city: String) -> String:
	return "%s|%s" % [kind, city]


# Which act the world is in, from 0; -1 outside a campaign.
static func act_index(world) -> int:
	var now: int = -1
	var acts: Array = world.chronicle.get("acts", [])
	for i in acts.size():
		if world.week >= int(acts[i]["from_year"]) * world.WEEKS_PER_YEAR:
			now = i
	return now


# The kinds that move nothing in the sim: those with a news line of their own.
static func narrative_kinds(world) -> Array:
	return world.chronicle.get("news", {}).keys()
