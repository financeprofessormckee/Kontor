extends RefCounted

const Save = preload("res://scripts/sim/save.gd")
const World = preload("res://scripts/sim/world.gd")
const Main = preload("res://scripts/ui/main.gd")
const House = preload("res://scripts/sim/house.gd")
const Dilemmas = preload("res://scripts/sim/dilemmas.gd")
const Merchant = preload("res://scripts/sim/merchant.gd")


func run(t) -> Dictionary:
	t.begin("save")
	_replay(t)
	_joint_cog(t)
	_rival_loan(t)
	_factor_loan(t)
	_slot(t)
	return t.end()


func _round_trip(world) -> Object:
	return Save.restore(JSON.parse_string(JSON.stringify(Save.dump(world), "", false, true)))


func _replay(t) -> void:
	var original = Main.new_world(874783508763871348)
	var player: Dictionary = original.merchant_by_id("player")
	original.trace_fringe = true
	for i in 129:
		_play_week(original, player)
	player["house"]["standing"] = 5.0
	original.events.start(original, {"kind": "pirates", "weeks": 24, "risk": 0.2}, "visby")
	original.tick()
	player["capital"] = 9000.0
	var rival_id: String = original.merchants[1]["id"]
	if Dilemmas.waiting(original, player).is_empty():
		Dilemmas._write(original, player, _spec("rival_loan"), {"rival": rival_id})
	# Numeric keys and large, signed integers must survive even inside a dictionary.
	player["house"]["flags"][65] = -7835087638713483280
	player["house"]["flags"]["65"] = true
	var restored = _round_trip(original)
	t.assert_true("restores a versioned campaign from JSON", restored != null)
	if restored == null:
		return
	var resumed: Dictionary = restored.merchant_by_id("player")
	t.assert_true("matches all serialized fields and their iteration order on load",
		JSON.stringify(Save.dump(original), "", false, true) == JSON.stringify(Save.dump(restored), "", false, true))
	t.assert_true("rebuilds travel and lookup tables",
		restored.weeks_between == original.weeks_between and restored.sea_days == original.sea_days
		and restored.next_hop == original.next_hop and restored.city_info == original.city_info
		and restored.good_info == original.good_info)
	t.assert_true("resumes at week 130 with unread letters, an active ban and pirates",
		restored.week == 130 and not Dilemmas.waiting(restored, resumed).is_empty()
		and House.banned(restored, resumed, "visby") and restored.pirate_risk["visby"] >= 0.2)
	t.assert_true("retains packed prices, integer keys and exact signed RNG values",
		restored.history["lubeck"]["grain"] is PackedFloat64Array
		and resumed["house"]["flags"][65] is int and resumed["house"]["flags"][65] == -7835087638713483280
		and resumed["house"]["flags"]["65"] == true
		and restored.events.rng.state == original.events.rng.state
		and restored.events.loss_rng.state == original.events.loss_rng.state
		and restored.events.rng.seed == original.events.rng.seed
		and restored.events.loss_rng.seed == original.events.loss_rng.seed)
	var malformed: Dictionary = Save.dump(original)
	malformed["world"]["merchants"][0] = null
	t.assert_true("rejects a current-version save with a damaged merchant", Save.restore(malformed) == null)
	for i in 130:
		_play_week(original, player)
		_play_week(restored, resumed)
	t.assert_true("both continuations match financially through week 260",
		original.week == 260 and restored.week == 260 and original.state_signature() == restored.state_signature())
	t.assert_true("both continuations keep the same events and answers through week 260",
		original.events.history == restored.events.history
		and player["house"]["answers"] == resumed["house"]["answers"])
	t.assert_close("continuous world conserves goods", 0.0, original.conservation_residual())
	t.assert_close("resumed world conserves goods", 0.0, restored.conservation_residual())


func _play_week(world, player: Dictionary) -> void:
	Dilemmas.answer_all(world, player, "balanced")
	Dilemmas.council(world, player, "balanced")
	world.tick()


func _spec(id: String) -> Dictionary:
	for spec in Dilemmas.load_deck():
		if spec["id"] == id:
			return spec
	return {}


func _trade_world() -> Object:
	var world = World.new()
	world.setup(-4, false)
	world.house_layer_enabled = true
	for id in ["player", "seller"]:
		var home: String = "lubeck" if id == "player" else "danzig"
		House.setup(world, world.add_merchant(id, "player", home, 2, 9000.0))
	return world


func _joint_cog(t) -> void:
	var world = _trade_world()
	var buyer: Dictionary = world.merchants[0]
	Dilemmas._write(world, buyer, _spec("joint_cog"), {"rival": "seller"})
	Dilemmas.answer(world, world.pending[0], 0)
	world._pay_share(buyer, world.merchants[1], 12.0)
	world.shares[0]["pending_earnings"] = 12.0
	for outcome in ["delivery", "cancellation", "expired share"]:
		var restored = _round_trip(world)
		t.assert_true("loads the pending joint cog for " + outcome, restored != null)
		if restored == null:
			continue
		var player: Dictionary = restored.merchants[0]
		var seller: Dictionary = restored.merchants[1]
		var agreement: Dictionary = restored.shares[0]
		var order: Dictionary = player["house"]["buying"][0]
		t.assert_true("joint-cog order shares its agreement after load for " + outcome,
			is_same(order["share_agreement"], agreement))
		if outcome == "delivery":
			House._take_ships(restored, player)
			t.assert_true("delivery releases the live agreement's pending earnings",
				restored.shares.size() == 1 and not agreement.has("pending_earnings")
				and player["ships"].size() == 3 and player["house"]["buying"].is_empty())
			continue
		if outcome == "expired share":
			restored.shares.clear()
			restored = _round_trip(restored)
			player = restored.merchants[0]
			seller = restored.merchants[1]
		seller["ships"].pop_back()
		House._take_ships(restored, player)
		t.assert_true("cancellation refunds the price and accumulated earnings for " + outcome,
			player["capital"] == 9000.0 and seller["capital"] == 9000.0
			and restored.shares.is_empty() and player["house"]["buying"].is_empty())


func _rival_loan(t) -> void:
	var world = _trade_world()
	var buyer: Dictionary = world.merchants[0]
	Dilemmas._write(world, buyer, _spec("rival_loan"), {"rival": "seller"})
	Dilemmas.answer(world, world.pending[0], 2)
	var restored = _round_trip(world)
	t.assert_true("loads the pending rival-loan cog", restored != null)
	if restored == null:
		return
	buyer = restored.merchants[0]
	House._take_ships(restored, buyer)
	t.assert_true("rival-loan delivery marks the recorded answer",
		buyer["house"]["answers"][0]["ctx"].get("cog_delivered", false) and buyer["ships"].size() == 3)


func _factor_loan(t) -> void:
	var world = _trade_world()
	var lender: Dictionary = world.merchants[0]
	Merchant.hire_factor(lender, "visby")
	House.sync_people(world, lender)
	var factor: Dictionary = House.person_at(lender, "factor", "visby")
	House._lend_factor(world, lender, factor, world.merchants[1])
	var restored = _round_trip(world)
	t.assert_true("loads a factor loan with random events disabled", restored != null and not restored.events.random_enabled)
	if restored == null:
		return
	lender = restored.merchants[0]
	var borrower: Dictionary = restored.merchants[1]
	var loan: Dictionary = lender["house"]["factor_loans"][0]
	t.assert_true("the post stays reserved before return",
		House.post_on_loan(lender, "visby") and not House.person_by_id(borrower, loan["borrower_id"]).is_empty())
	restored.week = loan["until"]
	House.weekly(restored, lender)
	t.assert_true("the same factor returns to the lender after loading",
		House.person_at(lender, "factor", "visby").get("id") == factor["id"]
		and House.person_at(borrower, "factor", "visby").is_empty()
		and lender["house"]["factor_loans"].is_empty())


func _slot(t) -> void:
	var directory: DirAccess = DirAccess.create_temp("kontor-save-test")
	t.assert_true("creates an isolated test directory", directory != null)
	if directory == null:
		return
	var slot: String = directory.get_current_dir().path_join("save.json")
	t.assert_true("missing save reads as empty", Save.read_slot(slot).is_empty())
	var bad: FileAccess = FileAccess.open(slot, FileAccess.WRITE)
	if bad == null:
		t.assert_true("test slot opens for writing", false)
		return
	bad.store_string("{")
	bad.close()
	t.assert_true("malformed JSON reads as empty", Save.read_slot(slot).is_empty())
	t.assert_eq("write replaces the previous file", OK, Save.write_slot(slot, {"version": Save.SAVE_VERSION + 1}))
	t.assert_true("unsupported version is rejected", Save.restore(Save.read_slot(slot)) == null)
	t.assert_eq("creates a valid slot for recovery", OK, Save.write_slot(slot, Save.dump(_trade_world())))
	var previous: String = FileAccess.get_file_as_string(slot)
	var tampered: FileAccess = FileAccess.open(slot, FileAccess.WRITE)
	t.assert_true("opens the test slot to simulate damage", tampered != null)
	if tampered == null:
		return
	tampered.store_string(previous.replace('"pending":[]', '"pending":[null]'))
	tampered.close()
	t.assert_true("detects damage inside syntactically valid JSON", Save.read_slot(slot).is_empty())
	t.assert_eq("rewrites the valid slot", OK, Save.write_slot(slot, Save.dump(_trade_world())))
	previous = FileAccess.get_file_as_string(slot)
	t.assert_true("failure after moving the old file restores its exact contents",
		Save._replace_slot(slot + ".missing", slot) != OK and FileAccess.get_file_as_string(slot) == previous)
	t.assert_eq("stages an interrupted write", OK, DirAccess.rename_absolute(slot, slot + ".previous"))
	t.assert_true("the previous slot loads after an interrupted write",
		Save.restore(Save.read_slot(slot)) != null)
	t.assert_eq("a successful retry replaces the recovered slot", OK, Save.write_slot(slot, Save.dump(_trade_world())))
	t.assert_true("successful replacement cleans up the recovery file", not FileAccess.file_exists(slot + ".previous"))
