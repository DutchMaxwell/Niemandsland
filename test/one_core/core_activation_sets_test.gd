extends GdUnitTestSuite
## Compare the complete round-over pools with the scalar core query on the same board.
## The two known differences below must stay visible after switching matching sets.
const Boot := preload("res://test/e2e/e2e_boot.gd")
var _army: OPRArmyManager
var _sc: SoloController
var _epoch: int
var _markers: Array
var _models: Node


class BatchProbe extends RefCounted:
	var seen: Array = []
	var reply := {}
	var real := CoreActivation.rules_core()
	var invert_live := false

	func activation_set(ids: PackedStringArray, rows: PackedInt64Array, epoch: int) -> Dictionary:
		seen.append(Array(ids))
		if reply.is_empty() and real.has_method("activation_set"):
			reply = real.activation_set(ids, rows, epoch)
		return reply

	func activation_supplement(_ids, _rows, _human, _pool) -> Dictionary:
		return {"ids": PackedStringArray(), "indices": PackedInt64Array(), "total": 0}

	func live_unit_eligible(activated: bool, alive: int, host_alive: int, held: bool, ride_held: Variant, ai: bool) -> bool:
		var actual: bool = real.live_unit_eligible(activated, alive, host_alive, held, ride_held, ai)
		return not actual if invert_live else actual


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	_markers = SoloController.mission_markers
	SoloController.mission_markers = []
	_army = auto_free(OPRArmyManager.new())
	_army.current_round = 2
	_sc = auto_free(SoloController.new())
	_models = auto_free(Node.new())
	add_child(_models)
	add_child(_sc)
	_sc.setup(_army, null, null, 1, 2)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch
	SoloController.mission_markers = _markers
	for u in _army.game_units.values():
		u.unit_properties.erase("attached_to")
		u.unit_properties.erase("attached_heroes")


func _unit(pid: int, key: String, rules: Array = []) -> GameUnit:
	var u := Boot.make_unit(_models, pid, key, [Vector3(_army.game_units.size() * 0.1, 0, 0)])
	u.unit_properties.merge({"game_system": "gf", "special_rules": rules, "base_size_round": 32})
	_army.game_units[u.unit_id] = u
	return u


func _keys(pid: int, names: Array) -> Array:
	return names.map(func(key): return "e2e_p%d_%s" % [pid, key])


func _compare(epoch: int, table_sets: Array, core_sets: Array) -> Dictionary:
	AiActRecorder.rules_epoch = epoch
	var snapshot := {}
	var h := CoreActivation.capture_sc(_sc, func(plain: Dictionary): snapshot.merge(plain))
	assert_int(h).is_not_equal(0)
	if h == 0:
		return {}
	var core := _sc._core_node_ready()
	assert_array(snapshot.unit_order).is_equal(_army.game_units.keys())
	for pid in [1, 2]:
		var live := _sc.eligible_units_for(pid).map(func(u): return u.unit_id)
		var captured: Array = []
		for key in snapshot.unit_order:
			if core.unit_can_activate(h, key, pid, epoch):
				captured.append(key)
		assert_array(live).is_equal(_keys(pid, table_sets[pid - 1]))
		assert_array(captured).is_equal(_keys(pid, core_sets[pid - 1]))
	core.release(h)
	return snapshot


func test_host_survival_and_dormant_reserves_across_the_lone_hero_boundary() -> void:
	for pid in [1, 2]:
		for key in ["live", "wiped", "held"]:
			var host := _unit(pid, key)
			var hero := _unit(pid, key + "_hero", ["Hero"])
			host.unit_properties["attached_heroes"] = [hero]
			hero.unit_properties["attached_to"] = host
			host.models[0].is_alive = key != "wiped"
			host.unit_properties["ambush_reserve"] = key == "held"
		_unit(pid, "spent").is_activated = true
		_unit(pid, "carrier").is_shaken = true
		SoloController.mission_markers.append({"carry": true, "carried_by": _keys(pid, ["carrier"])[0]})
	_sc.objectives_provider = func(): return [Vector3.ZERO, Vector3.RIGHT]
	var table := ["live", "wiped_hero", "carrier"]
	for epoch in [138, 139]:
		# The table already frees the lone hero at 138. The core first does so at 139.
		var expected := ["live", "carrier"] if epoch == 138 else table
		var board := _compare(epoch, [table, table], [expected, expected])
		for pid in [1, 2]:
			for key in _keys(pid, ["held", "held_hero"]):
				var u: Dictionary = board.units[key]
				assert_array([u.alive, u.dormant, u.dormant_models]).is_equal([0, true, 1])
			var carrier: String = board.markers_meta[pid - 1].carried_by
			assert_bool(board.units[carrier].shaken).is_true()


func test_cargo_stays_live_in_the_snapshot_even_when_its_ride_is_held() -> void:
	for pid in [1, 2]:
		for key in ["ride", "held"]:
			var ride := _unit(pid, key, ["Transport(6)"])
			var cargo := _unit(pid, key + "_cargo")
			assert_bool(_army.set_unit_embarked(cargo, ride, true)).is_true()
			ride.is_shaken = true
			ride.unit_properties["ambush_reserve"] = key == "held"
	# Only the AI can activate cargo to disembark, and only from a deployed ride.
	# The scalar query has no embarkation link. It admits all four passengers.
	var captured := ["ride", "ride_cargo", "held_cargo"]
	for epoch in [138, 139]:
		var board := _compare(epoch, [["ride"], ["ride", "ride_cargo"]], [captured, captured])
		for pid in [1, 2]:
			var ids := _keys(pid, ["held", "held_cargo"])
			assert_array([board.units[ids[0]].alive, board.units[ids[1]].alive]).is_equal([0, 1])


func _pool(pid: int, probe: BatchProbe) -> Array:
	AiEv.core = probe
	var pool := _sc.eligible_units_for(pid)
	AiEv.core = probe.real
	return pool


func test_each_matching_owner_uses_one_ordered_answer_including_an_empty_one() -> void:
	for pid in [1, 2]:
		var first := _unit(pid, "z")
		_unit(pid, "middle")
		var last := _unit(pid, "a")
		var probe := BatchProbe.new()
		probe.reply = {"ok": true, "ids": PackedStringArray([last.unit_id, first.unit_id]), "reasons": {}}
		assert_array(_pool(pid, probe)).is_equal([last, first])
		assert_array(probe.seen).is_equal([_keys(pid, ["z", "middle", "a"])])
		probe.reply.ids = PackedStringArray()
		assert_array(_pool(pid, probe)).is_empty()


func test_matching_sets_follow_the_captured_predicate_on_both_sides_of_139() -> void:
	for pid in [1, 2]:
		var host := _unit(pid, "z")
		var hero := _unit(pid, "hero", ["Hero"])
		hero.unit_properties["attached_to"] = host
		host.unit_properties["attached_heroes"] = [hero]
		_unit(pid, "spent").is_activated = true
		_unit(pid, "a").is_shaken = true
	var both := [["z", "a"], ["z", "a"]]
	for epoch in [138, 139]:
		_compare(epoch, both, both)
		for pid in [1, 2]:
			var probe := BatchProbe.new()
			_pool(pid, probe)
			assert_array(Array(probe.reply.get("ids", []))).is_equal(_keys(pid, both[pid - 1]))


func test_batch_reports_every_reason_and_keeps_the_legacy_lone_hero_on_the_table_path() -> void:
	var host := _unit(2, "host")
	var hero := _unit(2, "hero", ["Hero"])
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	var spent := _unit(2, "spent")
	spent.is_activated = true
	var carrier := _unit(2, "carrier")
	carrier.is_shaken = true
	AiActRecorder.rules_epoch = 139
	var probe := BatchProbe.new()
	assert_array(_pool(2, probe)).is_equal([host, carrier])
	assert_dict(probe.reply.get("reasons", {})).is_equal({host.unit_id: "eligible", hero.unit_id: "attached",
		spent.unit_id: "activated", carrier.unit_id: "eligible"})
	host.models[0].is_alive = false
	probe = BatchProbe.new()
	assert_array(_pool(2, probe)).is_equal([hero, carrier])
	assert_str(probe.reply.get("reasons", {}).get(host.unit_id, "")).is_equal("destroyed")
	AiActRecorder.rules_epoch = 138
	probe = BatchProbe.new()
	assert_array(_pool(2, probe)).is_equal([hero, carrier])
	assert_str(probe.reply.get("reason", "")).is_equal("legacy_host")


func test_a_refused_pool_and_individual_checks_both_use_the_live_core_answer() -> void:
	var ride := _unit(2, "ride", ["Transport(6)"])
	var cargo := _unit(2, "cargo")
	assert_bool(_army.set_unit_embarked(cargo, ride, true)).is_true()
	var probe := BatchProbe.new()
	probe.invert_live = true
	assert_array(_pool(2, probe)).is_empty()
	ride.unit_properties["ambush_reserve"] = true
	AiEv.core = probe
	var allowed := _sc.is_eligible(cargo)
	AiEv.core = probe.real
	assert_bool(allowed).is_true()
	assert_bool(_sc.is_eligible(cargo)).is_false()
	assert_bool(_sc.is_eligible(null)).is_false()


func test_one_unrepresented_passenger_or_reserve_keeps_the_entire_owner_on_the_scalar_path() -> void:
	for pid in [1, 2]:
		var first := _unit(pid, "first")
		var ride := _unit(pid, "ride", ["Transport(6)"])
		var probe := BatchProbe.new()
		probe.reply = {"ok": true, "ids": PackedStringArray(), "reasons": {}}
		ride.unit_properties["ambush_reserve"] = true
		assert_array(_pool(pid, probe)).is_equal([first])
		var cargo := _unit(pid, "cargo")
		assert_bool(_army.set_unit_embarked(cargo, ride, true)).is_true()
		assert_array(_pool(pid, probe)).is_equal([first])
		ride.unit_properties["ambush_reserve"] = false
		assert_array(_pool(pid, probe)).is_equal([first, ride] if pid == 1 else [first, ride, cargo])
		assert_array(probe.seen).is_empty()


func test_independent_passengers_wait_in_army_order_outside_the_automatic_pool() -> void:
	var ride := _unit(1, "ride", ["Transport(6)"])
	var z := _unit(1, "z")
	var a := _unit(1, "a")
	var hero := _unit(1, "hero", ["Hero"])
	# Deliberate mismatch: even a hero with a separate embarkation link owes no second turn.
	for passenger in [a, z, hero]:
		assert_bool(_army.set_unit_embarked(passenger, ride, true)).is_true()
	hero.unit_properties["attached_to"] = a
	a.unit_properties["attached_heroes"] = [hero]
	ride.is_activated = true
	var pool := CoreActivation.activation_pool(_army, _army.get_game_units_for_player(1))
	assert_str(pool.reason).is_equal("reserve_or_cargo")
	assert_array(_sc.eligible_units_for(1)).is_empty()
	assert_array(_sc.human_cargo_pending()).is_equal([z, a])
	assert_int(_sc.units_left_for(1)).is_equal(2)
	z.is_activated = true
	assert_array(_sc.human_cargo_pending()).is_equal([a])
	assert_int(_sc.units_left_for(1)).is_equal(1)

	var probe := BatchProbe.new()
	AiEv.core = probe
	var pending := _sc.human_cargo_pending()
	var count := _sc.units_left_for(1)
	AiEv.core = probe.real
	assert_array(pending).is_empty()
	assert_int(count).is_equal(0)

	ride.unit_properties["ambush_reserve"] = true
	assert_int(_sc.units_left_for(1)).is_equal(0)
	ride.unit_properties["ambush_reserve"] = false
	a.activate(2)
	assert_int(_sc.units_left_for(1)).is_equal(0)


func test_a_second_players_passengers_still_owe_their_activation() -> void:
	var ride := _unit(3, "ride", ["Transport(6)"])
	assert_bool(_army.set_unit_embarked(_unit(3, "aboard"), ride, true)).is_true()
	ride.is_activated = true
	assert_int(_sc.ai_slot).is_equal(2)
	assert_int(_sc.units_left_for(3)).is_equal(1)


func test_passenger_ids_and_seat_total_share_one_ordered_answer() -> void:
	var core := CoreActivation.rules_core()
	var ids := PackedStringArray(["z", "ride", "a"])
	var rows := PackedInt64Array([0, 1, 0, 0, 0, 1, 0, -1, 0, 2, 0, 0])
	var answer: Dictionary = core.activation_supplement(ids, rows, true, 1)
	assert_array(Array(answer.ids)).is_equal(["z", "a"])
	assert_array(Array(answer.indices)).is_equal([0, 2])
	assert_int(answer.total).is_equal(3)
	assert_int(core.activation_supplement(ids, rows, false, 3).total).is_equal(3)
	assert_bool(core.activation_supplement(ids, rows.slice(1), true, 1).ok).is_false()
