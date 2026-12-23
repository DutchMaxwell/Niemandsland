extends GdUnitTestSuite
## Deployment transport fill order and embark rules through the Rust core
## (GF Core Rules v3.6.1 p.2 Transport(X), GF Advanced Rulebook v3.6.0 p.15 & p.60).
## Every caller (TransportState, OPRArmyManager, SoloController.deploy_begin) asks
## CoreActivation.rules_core() for capacity, Tough rating, per-model/unit spaces,
## embark legality, candidate order, and seeded fill order.

const ZONE := Rect2(Vector2(-0.9144, -0.6096), Vector2(1.8288, 0.3048))


func _unit(pid: int, uid: String, n_models: int, rules: Array = []) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "special_rules": rules, "quality": 4, "defense": 4, "game_system": "gf"}
	for i in range(n_models):
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		var node: Node3D = auto_free(Node3D.new())
		add_child(node)
		node.global_position = Vector3(2.0 + 0.05 * i, 0.0, 2.0)
		m.node = node
		u.models.append(m)
	return u


func _solo(units: Array) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for u in units:
		var gu := u as GameUnit
		army.game_units[gu.unit_id] = gu
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	return solo


class TransportCoreProbe extends RefCounted:
	var real_core: Object
	var calls: Dictionary = {}
	var plant_answers := false
	var forced_fills: PackedInt64Array = PackedInt64Array()
	var use_forced_fills := false

	func _init(real: Object) -> void:
		real_core = real

	func _hit(method: String) -> void:
		calls[method] = int(calls.get(method, 0)) + 1

	func caster_tokens(view: Dictionary, current: int, per_round: int, rules_epoch: int) -> Dictionary:
		return real_core.call("caster_tokens", view, current, per_round, rules_epoch) as Dictionary

	func transport_capacity(rules: Array) -> int:
		_hit("transport_capacity")
		if plant_answers:
			return 17
		return int(real_core.call("transport_capacity", rules))

	func transport_tough(rules: Array) -> int:
		_hit("transport_tough")
		if plant_answers:
			return 5
		return int(real_core.call("transport_tough", rules))

	func transport_model_spaces(hero: bool, tough: int) -> int:
		_hit("transport_model_spaces")
		if plant_answers:
			return 4
		return int(real_core.call("transport_model_spaces", hero, tough))

	func transport_unit_spaces(models: PackedInt64Array) -> int:
		_hit("transport_unit_spaces")
		if plant_answers:
			return 9
		return int(real_core.call("transport_unit_spaces", models))

	func transport_fits(models: PackedInt64Array, capacity: int, used: int) -> bool:
		_hit("transport_fits")
		if plant_answers:
			return false
		return bool(real_core.call("transport_fits", models, capacity, used))

	func transport_can_embark(query: Dictionary) -> Dictionary:
		_hit("transport_can_embark")
		if plant_answers:
			return {"ok": false, "code": "enemy_transport", "need": 1, "free": 0, "capacity": 17}
		return real_core.call("transport_can_embark", query) as Dictionary

	func deploy_side_units(units_json: String) -> Dictionary:
		_hit("deploy_side_units")
		return real_core.call("deploy_side_units", units_json) as Dictionary

	func deploy_fill_seeded(caps: PackedInt64Array, needs: PackedInt64Array, seed_value: int) -> Dictionary:
		_hit("deploy_fill_seeded")
		var res: Dictionary = real_core.call("deploy_fill_seeded", caps, needs, seed_value) as Dictionary
		if use_forced_fills:
			res["fills"] = forced_fills
		return res

	func deploy_order(state: int, units_json: String) -> Dictionary:
		_hit("deploy_order")
		return real_core.call("deploy_order", state, units_json) as Dictionary

	func deploy_scout(profile: Dictionary) -> bool:
		return bool(real_core.call("deploy_scout", profile))

	func reserve_claim(profile: Dictionary, epoch: int) -> Dictionary:
		return real_core.call("reserve_claim", profile, epoch) as Dictionary

	func last_error() -> String:
		return str(real_core.call("last_error"))

	func simulation_bands(raw: Dictionary, bonus: float) -> Dictionary:
		return real_core.call("simulation_bands", raw, bonus) as Dictionary

	func rules_unit_rating(view: Dictionary, rule_name: String) -> int:
		return int(real_core.call("rules_unit_rating", view, rule_name))

	func movement_rule_names(rules: PackedStringArray) -> PackedStringArray:
		return real_core.call("movement_rule_names", rules) as PackedStringArray

	func musician_bearer_bonus_in(rules: Array, book_empty: bool, row: Dictionary) -> float:
		return float(real_core.call("musician_bearer_bonus_in", rules, book_empty, row))

	func printed_movement(system: String, names: PackedStringArray) -> Dictionary:
		return real_core.call("printed_movement", system, names) as Dictionary

	func registry_move_bands(names: PackedStringArray, printed: Dictionary, entries: Array,
			teleport_act: int, act_serial: int, epoch: int, spell_adv: int, spell_rush: int,
			terrain: Dictionary, applied: Array) -> Dictionary:
		return real_core.call("registry_move_bands", names, printed, entries, teleport_act,
			act_serial, epoch, spell_adv, spell_rush, terrain, applied) as Dictionary


func test_core_exposes_transport_capacity_spaces_and_embark_gate() -> void:
	var core := CoreActivation.rules_core()
	for method: String in ["transport_capacity", "transport_tough", "transport_model_spaces",
			"transport_unit_spaces", "transport_fits", "transport_can_embark"]:
		assert_bool(core.has_method(method)) \
			.override_failure_message("NmlCore missing method: %s" % method).is_true()
	if not core.has_method("transport_capacity"):
		return
	assert_int(int(core.call("transport_capacity", ["Fear", "Transport(11)"]))).is_equal(11)
	assert_int(int(core.call("transport_capacity", [{"name": "Transport(6)"}]))).is_equal(6)
	assert_int(int(core.call("transport_capacity", ["Transported(6)"]))).is_equal(0)
	var typed_rules: Array[String] = ["Fear", "Transport(11)", "Tough(3)"]
	assert_int(int(core.call("transport_capacity", typed_rules))).is_equal(11)
	assert_int(int(core.call("transport_tough", typed_rules))).is_equal(3)
	assert_int(TransportState.capacity_of_rules(typed_rules)).is_equal(11)
	assert_int(TransportState.tough_of_rules(typed_rules)).is_equal(3)
	assert_int(int(core.call("transport_tough", ["Tough(3)", "Fearless"]))).is_equal(3)
	assert_int(int(core.call("transport_tough", ["Toughness(3)"]))).is_equal(0)
	assert_int(int(core.call("transport_model_spaces", false, 0))).is_equal(1)
	assert_int(int(core.call("transport_model_spaces", false, 3))).is_equal(3)
	assert_int(int(core.call("transport_model_spaces", false, 4))).is_equal(-1)
	assert_int(int(core.call("transport_model_spaces", true, 6))).is_equal(1)
	assert_int(int(core.call("transport_model_spaces", true, 7))).is_equal(-1)
	# Book example (GF Advanced v3.6.0 p.15): 10 regular + Tough(3) Hero = 11 spaces.
	var packed := PackedInt64Array()
	for _i in 10:
		packed.append(0)
		packed.append(0)
	packed.append(1)
	packed.append(3)
	assert_int(int(core.call("transport_unit_spaces", packed))).is_equal(11)
	assert_bool(bool(core.call("transport_fits", packed, 11, 0))).is_true()
	assert_bool(bool(core.call("transport_fits", packed, 11, 1))).is_false()
	# Fail closed on odd-length packed model array.
	assert_int(int(core.call("transport_unit_spaces", PackedInt64Array([0])))).is_equal(-1)
	assert_bool(bool(core.call("transport_fits", PackedInt64Array([0]), 11, 0))).is_false()
	var refused: Dictionary = core.call("transport_can_embark", {
		"capacity": 11, "destroyed": false, "same_unit": false, "friendly": true,
		"unit_riding": false, "transport_riding": false, "unit_spaces": 6, "used_spaces": 6
	}) as Dictionary
	assert_bool(bool(refused.get("ok", true))).is_false()
	assert_str(str(refused.get("code", ""))).is_equal("no_space")
	assert_int(int(refused.get("free", -1))).is_equal(5)


func test_transport_state_and_army_manager_ask_the_rules_core() -> void:
	var real := CoreActivation.rules_core()
	var probe := TransportCoreProbe.new(real)
	probe.plant_answers = true
	var apc := _unit(2, "APC", 1, ["Transport(6)"])
	var squad := _unit(2, "Squad", 2, [])
	var mgr: OPRArmyManager = auto_free(OPRArmyManager.new())
	mgr.game_units = {apc.unit_id: apc, squad.unit_id: squad}

	AiEv.core = probe
	var cap_ts := TransportState.capacity_of_rules(["Transport(6)"])
	var tough_ts := TransportState.tough_of_rules(["Tough(3)"])
	var one_ts := TransportState.spaces_of(false, 0)
	var unit_ts := TransportState.spaces_of_models([{"hero": false, "tough": 0}])
	var fits_ts := TransportState.fits([{"hero": false, "tough": 0}], 11, 0)
	var cap_am := mgr.transport_capacity(apc)
	var spaces_am := mgr.unit_embark_spaces(squad)
	var gate_am := mgr.can_embark(squad, apc)
	AiEv.core = real

	assert_int(cap_ts).override_failure_message("TransportState.capacity_of_rules ignored planted core").is_equal(17)
	assert_int(tough_ts).override_failure_message("TransportState.tough_of_rules ignored planted core").is_equal(5)
	assert_int(one_ts).override_failure_message("TransportState.spaces_of ignored planted core").is_equal(4)
	assert_int(unit_ts).override_failure_message("TransportState.spaces_of_models ignored planted core").is_equal(9)
	assert_bool(fits_ts).override_failure_message("TransportState.fits ignored planted core").is_false()
	assert_int(cap_am).override_failure_message("OPRArmyManager.transport_capacity ignored planted core").is_equal(17)
	assert_int(spaces_am).override_failure_message("OPRArmyManager.unit_embark_spaces ignored planted core").is_equal(9)
	assert_bool(bool(gate_am.get("ok", true))) \
		.override_failure_message("OPRArmyManager.can_embark ignored planted core refusal").is_false()
	assert_str(str(gate_am.get("reason", ""))).contains("belongs to the other player")
	for method: String in ["transport_capacity", "transport_tough", "transport_model_spaces",
			"transport_unit_spaces", "transport_fits", "transport_can_embark"]:
		assert_int(int(probe.calls.get(method, 0))) \
			.override_failure_message("core method %s was never called" % method).is_greater(0)


func test_prefix_collision_rules_match_core_not_old_gdscript_prefix() -> void:
	# Old GDScript used begins_with("Transport") / begins_with("Tough"), misreading prefix-only names.
	var fake_tr := _unit(2, "FakeTr", 1, ["Transported(6)"])
	var fake_tough := _unit(2, "FakeTough", 1, ["Toughness(3)"])
	var mgr: OPRArmyManager = auto_free(OPRArmyManager.new())
	mgr.game_units = {fake_tr.unit_id: fake_tr, fake_tough.unit_id: fake_tough}
	assert_int(TransportState.capacity_of_rules(["Transported(6)"])).is_equal(0)
	assert_int(TransportState.tough_of_rules(["Toughness(3)"])).is_equal(0)
	assert_int(mgr.transport_capacity(fake_tr)).is_equal(0)
	assert_int(mgr.unit_embark_spaces(fake_tough)).is_equal(1)


func test_deploy_begin_uses_rules_core_for_transport_fill_order() -> void:
	var real := CoreActivation.rules_core()
	var probe := TransportCoreProbe.new(real)
	var tr_a := _unit(2, "TrA", 1, ["Transport(6)"])
	var tr_b := _unit(2, "TrB", 1, ["Transport(6)"])
	var squad_a := _unit(2, "SquadA", 2, [])
	var squad_b := _unit(2, "SquadB", 2, [])
	var solo := _solo([tr_a, tr_b, squad_a, squad_b])
	# Plant a deterministic core fill order: TrB (index 1) loads SquadA (index 2), TrA (index 0) loads SquadB (index 3).
	probe.use_forced_fills = true
	probe.forced_fills = PackedInt64Array([1, 2, 0, 3])

	AiEv.core = probe
	solo.deploy_begin(ZONE, [Vector2.ZERO], Callable(), Callable(), 42)
	AiEv.core = real

	for method: String in ["deploy_side_units", "transport_capacity", "transport_tough",
			"transport_unit_spaces", "deploy_fill_seeded", "transport_can_embark"]:
		assert_int(int(probe.calls.get(method, 0))) \
			.override_failure_message("deploy_begin never asked CoreActivation.rules_core().%s" % method).is_greater(0)
	assert_object(solo.army_manager.transport_of(squad_a)) \
		.override_failure_message("deploy_begin must obey core fill pair (TrB <- SquadA)").is_same(tr_b)
	assert_object(solo.army_manager.transport_of(squad_b)) \
		.override_failure_message("deploy_begin must obey core fill pair (TrA <- SquadB)").is_same(tr_a)
	var drop_ids: Array = (solo._deploy_alt["all_units"] as Array).map(func(u: GameUnit) -> String: return u.unit_id)
	assert_array(drop_ids).is_equal(["TrA", "TrB"])


func test_deploy_begin_preserves_361_capacities_joined_hero_spaces_and_fill_order() -> void:
	var core := CoreActivation.rules_core()
	var both_filled_seen := false
	var ogres_first_seen := false
	for seed_value in range(1, 21):
		var apc := _unit(2, "APC_%d" % seed_value, 1, ["Transport(11)", "Tough(6)"])
		var squad := _unit(2, "Squad_%d" % seed_value, 10, [])
		var hero := _unit(2, "HeroT3_%d" % seed_value, 1, ["Hero", "Tough(3)"])
		squad.unit_properties["attached_heroes"] = [hero]
		hero.unit_properties["attached_to"] = squad
		var ogres := _unit(2, "Ogres_%d" % seed_value, 2, ["Tough(3)"])
		var brute := _unit(2, "BruteT4_%d" % seed_value, 1, ["Tough(4)"])
		var van := _unit(2, "Van_%d" % seed_value, 1, ["Transport(6)"])
		var hero7 := _unit(2, "HeroT7_%d" % seed_value, 1, ["Hero", "Tough(7)"])
		var fallen := _unit(2, "Fallen_%d" % seed_value, 1, [])
		(fallen.models[0] as ModelInstance).is_alive = false
		var solo := _solo([apc, squad, hero, ogres, brute, van, hero7, fallen])
		solo.deploy_begin(ZONE, [Vector2.ZERO], Callable(), Callable(), seed_value)

		assert_object(solo.army_manager.transport_of(brute)) \
			.override_failure_message("seed %d: Tough(4) non-Hero must never embark" % seed_value).is_null()
		assert_object(solo.army_manager.transport_of(hero7)) \
			.override_failure_message("seed %d: Tough(7) Hero must never embark" % seed_value).is_null()
		assert_object(solo.army_manager.transport_of(fallen)) \
			.override_failure_message("seed %d: destroyed unit must never embark" % seed_value).is_null()
		assert_int(solo.army_manager.transport_used_spaces(apc)).is_less_equal(11)
		assert_int(solo.army_manager.transport_used_spaces(van)).is_less_equal(6)

		# Compare against the core's own fill on the same candidates and seed.
		var caps := PackedInt64Array([11, 0, 0, 0, 6, 0])
		var needs := PackedInt64Array([-1, 11, 6, -1, 1, -1])
		var cands := [apc, squad, ogres, brute, van, hero7]
		var want_fills: PackedInt64Array = (core.call("deploy_fill_seeded", caps, needs, seed_value) as Dictionary).get("fills", PackedInt64Array())
		var expected_tr := {}
		for k in range(0, want_fills.size() - 1, 2):
			expected_tr[(cands[want_fills[k + 1]] as GameUnit).unit_id] = cands[want_fills[k]]
		for c in [squad, ogres, brute, hero7]:
			var gu := c as GameUnit
			assert_object(solo.army_manager.transport_of(gu)) \
				.override_failure_message("seed %d: %s transport mismatch" % [seed_value, gu.unit_id]) \
				.is_same(expected_tr.get(gu.unit_id, null))

		if solo.army_manager.transport_of(squad) == apc and solo.army_manager.transport_of(ogres) == van:
			both_filled_seen = true
			assert_int(solo.army_manager.transport_used_spaces(apc)).is_equal(11)
			assert_int(solo.army_manager.transport_used_spaces(van)).is_equal(6)
		elif solo.army_manager.transport_of(ogres) == apc and solo.army_manager.transport_of(squad) == null:
			ogres_first_seen = true

		var drop_ids: Array = (solo._deploy_alt["all_units"] as Array).map(func(u: GameUnit) -> String: return u.unit_id)
		assert_bool(drop_ids.has(hero.unit_id)).is_false()
		assert_bool(drop_ids.has(fallen.unit_id)).is_false()
		for embarked_id in expected_tr.keys():
			assert_bool(drop_ids.has(embarked_id)).is_false()
	assert_bool(both_filled_seen and ogres_first_seen) \
		.override_failure_message("20 seeds must exercise both fill orders").is_true()
