extends RefCounted

# Versioned campaign snapshots. The running world never holds data owned by the snapshot.
const World = preload("res://scripts/sim/world.gd")
const SAVE_VERSION: int = 1
const SLOT: String = "user://kontor_save.json"
const SLOT_PREFIX: String = "{\"snapshot\":"
const CHECKSUM_FIELD: String = ",\n\"sha256\":\""
const WORLD_FIELDS: Array = [
	"chunk", "toll", "voyage_cost_per_week", "ship_capacity", "winter_enabled",
	"fringe_enabled", "fringe_markup", "fringe_freight_per_week", "fringe_rate", "trace_fringe", "fringe_log",
	"letter_delay", "post_in_winter", "factor_wage_per_week", "factor_wage_in_winter",
	"standing_orders_enabled", "standing_order_trigger", "standing_order_reserve", "warehouse_cap",
	"house_layer_enabled", "deck", "pending", "shares", "campaign", "chronicle", "brought_forward",
	"goods", "city_ids", "markets", "history", "merchants", "week", "recorded_week",
	"prod_mult", "cons_mult", "closed", "pirate_risk", "ledger",
	"produced_total", "consumed_total", "lost_total", "initial_goods",
]
const RNG_FIELDS: Array = ["seed_value", "rng_seed", "rng_state", "loss_rng_seed", "loss_rng_state"]


static func dump(world) -> Dictionary:
	var state: Dictionary = {}
	for field in WORLD_FIELDS:
		state[field] = _encode(world.get(field))
	var events = world.events
	return {"version": SAVE_VERSION, "world": state, "events": {
		"seed_value": str(events.seed_value), "random_enabled": events.random_enabled,
		"rng_seed": str(events.rng.seed), "rng_state": str(events.rng.state),
		"loss_rng_seed": str(events.loss_rng.seed), "loss_rng_state": str(events.loss_rng.state),
		"active": _encode(events.active), "history": _encode(events.history),
	}, "order_links": _encode(_order_links(world))}


static func restore(data: Dictionary) -> Object:
	var version = data.get("version")
	if (typeof(version) != TYPE_INT and typeof(version) != TYPE_FLOAT) or version != SAVE_VERSION:
		return null
	if not data.get("world") is Dictionary or not data.get("events") is Dictionary:
		return null
	var events: Dictionary = data["events"]
	for field in RNG_FIELDS:
		if not _is_saved_int(events.get(field)):
			return null
	if not events.get("random_enabled") is bool:
		return null
	var invalid: Array = []
	var state: Dictionary = _decode(data["world"], invalid)
	var active = _decode(events.get("active"), invalid)
	var history = _decode(events.get("history"), invalid)
	var links = _decode(data.get("order_links"), invalid)
	if not invalid.is_empty() or not active is Array or not history is Array or not links is Array:
		return null
	var world = World.new()
	for field in WORLD_FIELDS:
		if typeof(state.get(field)) != typeof(world.get(field)):
			return null
	if not _valid_world_shape(state):
		return null
	for city in state["history"]:
		var series = state["history"][city]
		if not series is Dictionary:
			return null
		for good in series:
			if not series[good] is Array:
				return null
			var prices: PackedFloat64Array = PackedFloat64Array()
			prices.resize(series[good].size())
			for i in prices.size():
				var bytes: PackedByteArray = _float_bytes(series[good][i])
				if bytes.size() != 8:
					return null
				prices[i] = bytes.decode_double(0)
			series[good] = prices
	if not _restore_order_links(state, links):
		return null
	world.setup(int(events["seed_value"]), events["random_enabled"])
	for field in WORLD_FIELDS:
		world.set(field, state[field])
	world.events.rng.seed = int(events["rng_seed"])
	world.events.rng.state = int(events["rng_state"])
	world.events.loss_rng.seed = int(events["loss_rng_seed"])
	world.events.loss_rng.state = int(events["loss_rng_state"])
	world.events.active = active
	world.events.history = history
	return world


static func write_slot(path: String, data: Dictionary, screen: Dictionary = {}) -> Error:
	var temporary: String = "%s.%d.%d.tmp" % [path, OS.get_process_id(), Time.get_ticks_usec()]
	var file: FileAccess = FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	var snapshot: Dictionary = data.duplicate()
	snapshot["screen"] = _encode(screen)
	var payload: String = JSON.stringify(snapshot, "", false, true)
	# Hash the written text so damage anywhere in the state is detected before restore.
	var contents: String = SLOT_PREFIX + payload + CHECKSUM_FIELD + payload.sha256_text() + "\"}\n"
	var written: bool = file.store_string(contents)
	file.flush()
	var result: Error = file.get_error()
	file.close()
	if result == OK and (not written or FileAccess.get_file_as_string(temporary) != contents):
		result = ERR_FILE_CANT_WRITE
	if result == OK:
		result = _replace_slot(temporary, path)
	if result != OK:
		DirAccess.remove_absolute(temporary)
	return result


static func _replace_slot(temporary: String, path: String) -> Error:
	# Godot's Windows rename removes the destination before moving the source.
	# Keep the old slot recoverable until the new slot is in place.
	var previous: String = path + ".previous"
	if FileAccess.file_exists(path):
		var moved: Error = DirAccess.rename_absolute(path, previous)
		if moved != OK:
			return moved
	var result: Error = DirAccess.rename_absolute(temporary, path)
	if result == OK:
		if FileAccess.file_exists(previous):
			DirAccess.remove_absolute(previous)
	elif not FileAccess.file_exists(path) and FileAccess.file_exists(previous):
		DirAccess.rename_absolute(previous, path)
	return result


static func read_slot(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		path += ".previous"
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var contents: String = file.get_as_text()
	var checksum_start: int = contents.rfind(CHECKSUM_FIELD)
	if not contents.begins_with(SLOT_PREFIX) or checksum_start <= SLOT_PREFIX.length():
		return {}
	var payload: String = contents.substr(SLOT_PREFIX.length(), checksum_start - SLOT_PREFIX.length())
	if contents.substr(checksum_start + CHECKSUM_FIELD.length()) != payload.sha256_text() + "\"}\n":
		return {}
	var parser: JSON = JSON.new()
	if parser.parse(payload) != OK or not parser.data is Dictionary:
		return {}
	var snapshot: Dictionary = parser.data
	var invalid: Array = []
	snapshot["screen"] = _decode(snapshot.get("screen"), invalid)
	return snapshot if invalid.is_empty() else {}


# Record a tutorial acknowledgment on the current checkpoint without saving
# any of the campaign progress made since that checkpoint.
static func acknowledge_prompt(path: String, seed: int, checkpoint_week: int, key: String, week: int) -> Error:
	var data: Dictionary = read_slot(path)
	var state: Dictionary = data.get("world", {})
	var events: Dictionary = data.get("events", {})
	if events.get("seed_value") != str(seed) or state.get("week") != _encode(checkpoint_week):
		return ERR_INVALID_DATA
	var merchants = state.get("merchants")
	if merchants is Array:
		for merchant in merchants:
			if merchant is Dictionary and merchant.get("id") == "player":
				var house = merchant.get("house")
				if house is Dictionary and house.get("flags") is Dictionary:
					house["flags"][key] = _encode(week)
					return write_slot(path, data, data["screen"])
	return ERR_INVALID_DATA


# JSON parsing can round both integers and doubles. Keep the bits of each double,
# including the NaN used for missing voyage quotes, and store signed ints as text.
static func _encode(value: Variant) -> Variant:
	match typeof(value):
		TYPE_INT:
			return {"@int": str(value)}
		TYPE_FLOAT:
			return {"@float": _float_bits(value)}
		TYPE_ARRAY:
			return value.map(_encode)
		TYPE_PACKED_FLOAT64_ARRAY:
			var prices: Array = []
			for price in value:
				prices.append(_float_bits(price))
			return prices
		TYPE_DICTIONARY:
			if (value.has("@int") or value.has("@float") or value.has("@dict")
				or value.keys().any(func(key): return not key is String)):
				var entries: Array = []
				for key in value:
					entries.append([_encode(key), _encode(value[key])])
				return {"@dict": entries}
			var fields: Dictionary = {}
			for key in value:
				fields[key] = _encode(value[key])
			return fields
	return value


static func _decode(value: Variant, invalid: Array) -> Variant:
	if value is Array:
		return value.map(func(item): return _decode(item, invalid))
	if not value is Dictionary:
		if value is float and not is_finite(value):
			invalid.append(true)
		return value
	var fields: Dictionary = {}
	if value.has("@int"):
		if value.size() == 1 and _is_saved_int(value["@int"]):
			return int(value["@int"])
		invalid.append(true)
	elif value.has("@float"):
		var bytes: PackedByteArray = _float_bytes(value["@float"])
		if value.size() == 1 and bytes.size() == 8:
			return bytes.decode_double(0)
		invalid.append(true)
	elif value.has("@dict"):
		if value.size() != 1 or not value["@dict"] is Array:
			invalid.append(true)
			return fields
		for entry in value["@dict"]:
			if not entry is Array or entry.size() != 2:
				invalid.append(true)
				continue
			fields[_decode(entry[0], invalid)] = _decode(entry[1], invalid)
	else:
		for key in value:
			fields[key] = _decode(value[key], invalid)
	return fields


static func _is_saved_int(value: Variant) -> bool:
	return value is String and value.is_valid_int() and str(int(value)) == value


static func _float_bits(value: float) -> String:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(8)
	bytes.encode_double(0, value)
	return bytes.hex_encode()


static func _float_bytes(value: Variant) -> PackedByteArray:
	if value is String and value.length() == 16:
		var bytes: PackedByteArray = value.hex_decode()
		if bytes.hex_encode() == value:
			return bytes
	return PackedByteArray()


static func _valid_world_shape(state: Dictionary) -> bool:
	if state["week"] < 0:
		return false
	if state["city_ids"].is_empty() or state["goods"].is_empty():
		return false
	for merchant in state["merchants"]:
		if (not merchant is Dictionary or not merchant.get("id") is String
			or not merchant.get("ships") is Array or not merchant.get("factors") is Array):
			return false
		if merchant.has("house"):
			var house = merchant["house"]
			if not house is Dictionary:
				return false
			var recalled = house.get("recalled_loyalty", [])
			if not recalled is Array or recalled.any(func(value):
				return (not value is float and not value is int) or not is_finite(value) or value < 0 or value > 100):
				return false
	for letter in state["pending"]:
		if (not letter is Dictionary or not letter.get("merchant") is String
			or not letter.get("options") is Array or not letter.get("ctx") is Dictionary):
			return false
	if state["campaign"]:
		var chronicle: Dictionary = state["chronicle"]
		if not chronicle.get("timeline") is Array or not chronicle.get("acts") is Array or chronicle["acts"].is_empty():
			return false
		for act in chronicle["acts"]:
			if not act is Dictionary or not act.has_all(["from_year", "title", "text"]):
				return false
	return true


# A cog order and its target must share the same dictionary after restore.
# An expired share can still belong to the order, with no entry in world.shares.
static func _order_links(world) -> Array:
	var links: Array = []
	for merchant_index in world.merchants.size():
		var house: Dictionary = world.merchants[merchant_index].get("house", {})
		var orders: Array = house.get("buying", [])
		var answers: Array = house.get("answers", [])
		for order_index in orders.size():
			var order: Dictionary = orders[order_index]
			if order.has("share_agreement"):
				for i in world.shares.size():
					if is_same(world.shares[i], order["share_agreement"]):
						links.append([merchant_index, order_index, "share_agreement", i])
						break
			if order.has("answer_ctx"):
				for i in answers.size():
					if is_same(answers[i]["ctx"], order["answer_ctx"]):
						links.append([merchant_index, order_index, "answer_ctx", i])
						break
	return links


static func _restore_order_links(state: Dictionary, links: Array) -> bool:
	var merchants: Array = state["merchants"]
	for link in links:
		if not link is Array or link.size() != 4 or not _valid_index(merchants, link[0]):
			return false
		var merchant = merchants[link[0]]
		if not merchant is Dictionary or not merchant.get("house") is Dictionary:
			return false
		var house: Dictionary = merchant["house"]
		if not _valid_index(house.get("buying"), link[1]):
			return false
		var order = house["buying"][link[1]]
		if not order is Dictionary or not order.has(link[2]):
			return false
		match link[2]:
			"share_agreement":
				if not _valid_index(state["shares"], link[3]) or not state["shares"][link[3]] is Dictionary:
					return false
				order["share_agreement"] = state["shares"][link[3]]
			"answer_ctx":
				if not _valid_index(house.get("answers"), link[3]):
					return false
				var answer = house["answers"][link[3]]
				if not answer is Dictionary or not answer.get("ctx") is Dictionary:
					return false
				order["answer_ctx"] = answer["ctx"]
			_:
				return false
	return true


static func _valid_index(values: Variant, index: Variant) -> bool:
	return values is Array and index is int and index >= 0 and index < values.size()
