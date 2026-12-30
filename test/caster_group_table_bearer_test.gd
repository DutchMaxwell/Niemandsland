extends GdUnitTestSuite
## Caster Group table state: the pick is one value `caster_pick: [model_index, locked]` (a durable model index, never
## a live slot). The capture translates it to the core's plain keys `caster_bearer` (live slot) and `caster_committed`,
## the lock rides the cast die only while the activation runs, and the save round-trip keeps the pick and the token
## pool. Below epoch 246 and outside GF/AoF Caster Group the keys stay out.

const NetworkManagerScript := preload("res://scripts/network_manager.gd")
const IN2M := 0.0254
const EPOCH := 246


var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	CoreActivation.end_cast_token()


func _model(u: GameUnit, x_in: float, index: int, alive := true) -> ModelInstance:
	var m := ModelInstance.new()
	m.is_alive = alive
	m.wounds_max = 1
	m.wounds_current = 1
	m.model_index = index
	m.unit = u
	m.properties = {"weapons": [], "equipment": []}
	var n := Node3D.new()
	add_child(n)
	n.global_position = Vector3(x_in * IN2M, 0, 0)
	m.node = n
	return m


func _unit(system := "gf", rules: Array = ["Caster Group"], alive: Array = [true, true, true]) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "A"
	u.unit_properties = {"player_id": 1, "name": "A", "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": system, "faction_folder": "battle_brothers"}
	for i in alive.size():
		u.models.append(_model(u, float(i), i, alive[i]))
	return u


func _state(u: GameUnit) -> Dictionary:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {u.unit_id: u}
	return BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 3)


func _plain(u: GameUnit) -> Dictionary:
	return BattleSim.state_to_plain(_state(u), false)["units"][u.unit_id]


func test_a_table_without_an_eligible_caster_group_asks_the_core_nothing() -> void:
	AiActRecorder.rules_epoch = EPOCH
	for rules in [[], ["Caster Group"]]:
		if not rules.is_empty():
			AiActRecorder.rules_epoch = EPOCH - 1
		var st := _state(_unit("gf", rules))
		var plain: Dictionary = BattleSim.state_to_plain(st, false)
		var core := CountCore.new()
		CoreActivation.fill_casters_in_plain(core, plain, st)
		assert_int(core.captures).override_failure_message(
			"no eligible unit that needs a fill: no capture, no profile, no call (%s, epoch %d)" % [str(rules), AiActRecorder.rules_epoch]).is_equal(0)
		assert_int(core.defaults).is_equal(0)
		assert_int(core.released).is_equal(0)
		assert_bool((plain["units"]["A"] as Dictionary).has("profile")).is_false()
		assert_bool((plain["units"]["A"] as Dictionary).has("caster_bearer")).is_false()


func test_a_unit_that_needs_a_default_still_asks_the_core() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var st := _state(_unit())
	var plain: Dictionary = BattleSim.state_to_plain(st, false)
	var core := CountCore.new()
	CoreActivation.fill_casters_in_plain(core, plain, st)
	assert_int(core.captures).override_failure_message("one capture to ask the default, one with the filled row").is_equal(2)
	assert_int(core.defaults).is_equal(1)
	assert_int(core.released).is_equal(2)
	assert_int(int((plain["units"]["A"] as Dictionary).get("caster_bearer", -9))).is_equal(0)


func test_the_capture_translates_the_durable_model_index_to_the_live_slot() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var u := _unit()
	u.unit_properties["caster_pick"] = [2, false]
	assert_int(int(_plain(u).get("caster_bearer", -9))).is_equal(2)
	(u.models[0] as ModelInstance).is_alive = false
	assert_int(int(_plain(u).get("caster_bearer", -9))).override_failure_message(
		"an earlier model's death moves the living bearer's slot up").is_equal(1)


func test_a_missing_or_dead_pick_leaves_the_caster_bearer_to_the_core() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var u := _unit()
	assert_bool(_plain(u).has("caster_bearer")).override_failure_message("no pick lets the core choose its default").is_false()
	u.unit_properties["caster_pick"] = [2, false]
	(u.models[2] as ModelInstance).is_alive = false
	assert_bool(_plain(u).has("caster_bearer")).override_failure_message(
		"a fallen chosen model lets the core choose its default").is_false()


func test_commitment_rides_the_capture_only_when_set() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var u := _unit()
	u.unit_properties["caster_pick"] = [2, false]
	assert_bool(_plain(u).has("caster_committed")).is_false()
	u.unit_properties["caster_pick"] = [2, true]
	assert_bool(bool(_plain(u).get("caster_committed", false))).is_true()


func test_older_epochs_and_skirmish_groups_keep_the_keys_out() -> void:
	var u := _unit()
	u.unit_properties["caster_pick"] = [1, true]
	AiActRecorder.rules_epoch = EPOCH - 1
	assert_bool(_plain(u).has("caster_bearer")).is_false()
	assert_bool(_plain(u).has("caster_committed")).is_false()
	AiActRecorder.rules_epoch = EPOCH
	var skirmish := _unit("gff")
	skirmish.unit_properties["caster_pick"] = [1, true]
	assert_bool(_plain(skirmish).has("caster_bearer")).override_failure_message("skirmish keeps the unit-level Caster(1)").is_false()
	assert_bool(_plain(skirmish).has("caster_committed")).is_false()


func test_save_round_trip_keeps_the_pick_and_pool_before_and_after_the_lock() -> void:
	for locked in [false, true]:
		var u := _unit()
		u.casts_current = 2
		u.unit_properties["caster_pick"] = [2, locked]
		var back := GameUnit.from_dict(JSON.parse_string(JSON.stringify(u.to_dict())))
		var pick: Array = back.unit_properties.get("caster_pick", [])
		assert_int(int(pick[0])).is_equal(2)
		assert_bool(bool(pick[1])).is_equal(locked)
		assert_int(back.caster_group_bearer()).is_equal(2)
		assert_bool(back.caster_group_committed()).is_equal(locked)
		assert_int(back.casts_current).is_equal(2)
	var empty := _unit()
	var back_empty := GameUnit.from_dict(JSON.parse_string(JSON.stringify(empty.to_dict())))
	assert_bool(back_empty.unit_properties.has("caster_pick")).override_failure_message(
		"no pick stores nothing").is_false()
	assert_int(back_empty.caster_group_bearer()).is_equal(-1)


func _cx(fake: FakeMain, caster: GameUnit, durable := -1) -> Dictionary:
	var cx := CoreActivation.cast_context(fake, {"casts": [{"caster": caster, "name": "Bolt",
		"spell": {"effect": {"kind": "buff"}}, "targets": []}]})
	cx["cur"] = {"idx": 0, "seal": 0, "caster": durable}
	CoreActivation._set_board(fake.opr_army_manager, 1)
	return cx


func test_the_first_cast_die_marks_the_group_committed_and_replicates_it() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var caster := _unit()
	caster.unit_properties["caster_pick"] = [2, false]
	var fake := _fake(caster)
	fake._solo_core_ai_h = 0
	var cx := _cx(fake, caster, 2)
	CoreActivation._cast_thrown(fake, cx, {"target": 4}, [4])
	assert_array(caster.caster_group_pick()).override_failure_message(
		"the first cast die locks the Caster Group pick in one value, also without an opening board").is_equal([2, true])
	assert_bool(fake.synced.any(func(k: String) -> bool: return k == "caster_pick")).is_true()


func test_an_empty_throw_or_a_gone_activation_locks_nothing() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var caster := _unit()
	caster.unit_properties["caster_pick"] = [2, false]
	var fake := _fake(caster)
	var cx := _cx(fake, caster, 2)
	CoreActivation._cast_thrown(fake, cx, {"target": 4}, [])
	assert_array(caster.caster_group_pick()).override_failure_message("an empty throw locks nothing").is_equal([2, false])
	CoreActivation.end_cast_token()
	CoreActivation._cast_thrown(fake, cx, {"target": 4}, [4])
	assert_array(caster.caster_group_pick()).override_failure_message(
		"a cast whose activation no longer runs locks nothing").is_equal([2, false])
	assert_bool(fake.synced.is_empty()).is_true()
	assert_int(fake.logs.size()).is_equal(0)


func test_a_previous_cast_context_token_is_stale_after_the_next_one() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var caster := _unit()
	caster.unit_properties["caster_pick"] = [2, false]
	var fake := _fake(caster)
	var old := _cx(fake, caster, 2)
	var next := _cx(fake, caster, 2)
	CoreActivation._cast_thrown(fake, old, {"target": 4}, [4])
	assert_array(caster.caster_group_pick()).override_failure_message(
		"a delayed die from the previous cast context locks nothing").is_equal([2, false])
	assert_bool(fake.synced.is_empty()).is_true()
	CoreActivation._cast_thrown(fake, next, {"target": 4}, [4])
	assert_array(caster.caster_group_pick()).override_failure_message("the current cast context locks").is_equal([2, true])


func test_the_cast_row_maps_the_slot_to_the_durable_model_on_the_board() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var caster := _unit()
	caster.unit_properties["caster_pick"] = [2, false]
	caster.models[1].model_index = 2
	caster.models[2].model_index = 4
	var fake := _fake(caster)
	fake.solo_controller = FakeController.new()
	var cx := _cx(fake, caster, -1)
	CoreActivation._name_cast_caster(cx, {"caster_slot": 1}, 1)
	assert_int(int((cx["cur"] as Dictionary).get("caster", -9))).override_failure_message(
		"slot 1 on the board is card model 3, durable model index 2").is_equal(2)


func test_a_cast_after_the_designated_bearer_fell_locks_the_survivor_durable_model() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var caster := _unit("gf", ["Caster Group"], [false, true, true])
	caster.unit_properties["caster_pick"] = [0, false]
	var fake := _fake(caster)
	fake.solo_controller = FakeController.new()
	var cx := _cx(fake, caster, -1)
	CoreActivation._name_cast_caster(cx, {"caster_slot": 0}, 1)
	assert_int(int((cx["cur"] as Dictionary).get("caster", -9))).override_failure_message(
		"the surviving slot 0 is durable model 1 after model 0 fell").is_equal(1)
	CoreActivation._cast_thrown(fake, cx, {"target": 4}, [4])
	assert_array(caster.caster_group_pick()).override_failure_message(
		"the cast locks the survivor after the designated bearer fell").is_equal([1, true])
	assert_bool(fake.synced.any(func(k: String) -> bool: return k == "caster_pick")).is_true()


func test_a_peeked_cast_is_stale_when_another_unit_casts_with_a_reversed_ranking() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var a := _unit()
	var b := _unit()
	b.unit_id = "B"
	a.unit_properties["caster_pick"] = [1, false]
	b.unit_properties["caster_pick"] = [2, false]
	var fake := _fake(a)
	fake.opr_army_manager.game_units[b.unit_id] = b
	var peeked := _cx(fake, a, 1)
	var played := _cx(fake, b, 2)
	CoreActivation._cast_thrown(fake, peeked, {"target": 4}, [4])
	assert_array(a.caster_group_pick()).override_failure_message(
		"the peeked cast's delayed die locks nothing").is_equal([1, false])
	assert_bool(fake.synced.is_empty()).is_true()
	CoreActivation._cast_thrown(fake, played, {"target": 4}, [4])
	assert_array(b.caster_group_pick()).override_failure_message(
		"the played cast locks its own reversed-ranking caster").is_equal([2, true])
	assert_array(a.caster_group_pick()).override_failure_message(
		"the peeked unit's temporary note is gone").is_equal([1, false])


func test_a_cast_without_the_cores_caster_warns_and_stays_unlocked() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var caster := _unit()
	caster.unit_properties["caster_pick"] = [2, false]
	var fake := _fake(caster)
	var cx := _cx(fake, caster, -1)
	CoreActivation._cast_thrown(fake, cx, {"target": 4}, [4], true)
	assert_array(caster.caster_group_pick()).override_failure_message("the first call locks nothing").is_equal([2, false])
	assert_bool(fake.synced.is_empty()).override_failure_message("the first call sends nothing").is_true()
	assert_int(fake.logs.size()).override_failure_message("the first call is silent: %s" % [fake.logs]).is_equal(0)
	CoreActivation._cast_thrown(fake, cx, {"target": 4}, [4])
	assert_array(caster.caster_group_pick()).override_failure_message("no caster named: the lock stays open").is_equal([2, false])
	assert_bool(fake.synced.is_empty()).is_true()
	assert_int(fake.logs.size()).override_failure_message("the warning is a battle-log line: %s" % [fake.logs]).is_equal(1)
	if fake.logs.size() == 1:
		assert_str(str(fake.logs[0])).contains("core named no caster")


func test_the_caster_pick_is_one_syncable_unit_property() -> void:
	var nm: Node = auto_free(NetworkManagerScript.new())
	assert_bool(nm.is_syncable_unit_property("caster_pick")).is_true()
	assert_bool(nm.is_syncable_unit_property("caster_bearer")).is_false()
	assert_bool(nm.is_syncable_unit_property("caster_committed")).is_false()


func _fake(unit: GameUnit) -> FakeMain:
	var fake := FakeMain.new()
	fake.opr_army_manager = auto_free(OPRArmyManager.new())
	fake.opr_army_manager.game_units = {unit.unit_id: unit}
	return fake


class CountCore:
	var captures := 0
	var defaults := 0
	var released := 0

	func capture_plain(_plain: Dictionary) -> int:
		captures += 1
		return 1

	func caster_group_default(_h: int, _uid: String) -> int:
		defaults += 1
		return 0

	func release(_h: int) -> void:
		released += 1


class FakeController:
	func move_act_seq() -> int:
		return 3


class FakeMain:
	var synced: Array = []
	var logs: Array = []
	var _solo_core_ai_h := 1
	var _solo_act_flags: Dictionary = {}
	var opr_army_manager: OPRArmyManager = null
	var solo_controller: FakeController = null

	func _solo_is_ai_unit(_u: GameUnit) -> bool:
		return true

	func _solo_unit_flags() -> Dictionary:
		return {}

	func _log_rule_event(_category: int, text: String, _ai := false, _detail := "") -> void:
		logs.append(text)

	func _sync_unit_property(gu: GameUnit, key: String, value: Variant) -> void:
		synced.append(key)
		gu.unit_properties[key] = value

	func _vfx_emit(_data: Dictionary) -> void:
		pass
