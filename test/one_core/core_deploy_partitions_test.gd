extends GdUnitTestSuite
## Reserve and Scout deployment partitions, queue order and per-side zone shapes through the Rust core
## (GF/AoF Core Rules v3.6.1 p.2 Ambush & Scout; GF Advanced Rulebook v3.6.0 p.59-60 Solo AI Deployment).

const ZONE_P1 := Rect2(Vector2(-0.9144, -0.6096), Vector2(1.8288, 0.3048))
const ZONE_P2 := Rect2(Vector2(-0.9144, 0.3048), Vector2(1.8288, 0.3048))


func _unit(pid: int, uid: String, rules: Array = [], extra: Dictionary = {}) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "special_rules": rules, "quality": 4, "defense": 4, "game_system": "gf"}
	u.unit_properties.merge(extra, true)
	var m := ModelInstance.new()
	m.is_alive = true
	m.unit = u
	var node: Node3D = auto_free(Node3D.new())
	add_child(node)
	node.global_position = Vector3(2.0, 0.0, 2.0)
	m.node = node
	u.models.append(m)
	return u


func _solo(units: Array, human_slot: int = 1, ai_slot: int = 2) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for u in units:
		army.game_units[(u as GameUnit).unit_id] = u
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, human_slot, ai_slot)
	return solo


class PartitionCoreProbe extends RefCounted:
	var real_core: Object
	var calls := {}
	var planted_order := {}
	var fail_order := false
	var planted_side_units := {}
	var plant_flags := false

	func _init(real: Object) -> void: real_core = real
	func _hit(m: String) -> void: calls[m] = int(calls.get(m, 0)) + 1
	func transport_capacity(r: Array) -> int: return int(real_core.call("transport_capacity", r))
	func caster_tokens(v: Dictionary, c: int, p: int, e: int) -> Dictionary: return real_core.call("caster_tokens", v, c, p, e) as Dictionary
	func transport_tough(r: Array) -> int: return int(real_core.call("transport_tough", r))
	func transport_unit_spaces(m: PackedInt64Array) -> int: return int(real_core.call("transport_unit_spaces", m))
	func transport_can_embark(q: Dictionary) -> Dictionary: return real_core.call("transport_can_embark", q) as Dictionary
	func deploy_scout(p: Dictionary) -> bool: _hit("deploy_scout"); return true if plant_flags else bool(real_core.call("deploy_scout", p))
	func reserve_claim(p: Dictionary, e: int) -> Dictionary:
		_hit("reserve_claim")
		return {"reserve": true, "alias": "Planted", "counts_as": "Ambush", "infiltrate_alias": false, "rapid": false} if plant_flags else real_core.call("reserve_claim", p, e) as Dictionary
	func deploy_side_units(j: String) -> Dictionary:
		_hit("deploy_side_units")
		return planted_side_units.duplicate(true) if not planted_side_units.is_empty() else real_core.call("deploy_side_units", j) as Dictionary
	func deploy_fill_seeded(c: PackedInt64Array, n: PackedInt64Array, s: int) -> Dictionary: _hit("deploy_fill_seeded"); return real_core.call("deploy_fill_seeded", c, n, s) as Dictionary
	func deploy_order(st: int, j: String) -> Dictionary:
		_hit("deploy_order")
		if fail_order: return {}
		return planted_order.duplicate(true) if not planted_order.is_empty() else real_core.call("deploy_order", st, j) as Dictionary
	func last_error() -> String: return "planted refusal" if fail_order else str(real_core.call("last_error"))
	func simulation_bands(r: Dictionary, b: float) -> Dictionary: return real_core.call("simulation_bands", r, b) as Dictionary
	func rules_unit_rating(v: Dictionary, n: String) -> int: return int(real_core.call("rules_unit_rating", v, n))
	func movement_rule_names(r: PackedStringArray) -> PackedStringArray: return real_core.call("movement_rule_names", r) as PackedStringArray
	func musician_bearer_bonus_in(r: Array, e: bool, w: Dictionary) -> float: return float(real_core.call("musician_bearer_bonus_in", r, e, w))
	func printed_movement(s: String, n: PackedStringArray) -> Dictionary: return real_core.call("printed_movement", s, n) as Dictionary
	func registry_move_bands(n: PackedStringArray, p: Dictionary, e: Array, ta: int, aser: int, ep: int, sa: int, sr: int, t: Dictionary, a: Array) -> Dictionary: return real_core.call("registry_move_bands", n, p, e, ta, aser, ep, sa, sr, t, a) as Dictionary


func test_core_deploy_order_returns_reserved_main_scouts_and_sections() -> void:
	var core := CoreActivation.rules_core()
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	# 0=normal, 1=scout, 2=ambush, 3=ambush+scout (Ambush wins), 4=normal
	var drawn: Dictionary = core.call("deploy_order", rng.state, JSON.stringify([[false, false], [true, false], [false, true], [true, true], [false, false]])) as Dictionary
	assert_bool(drawn.has("reserved")).override_failure_message("NmlCore.deploy_order must return reserved").is_true()
	if not drawn.has("reserved"):
		return
	assert_array(Array(drawn["reserved"])).is_equal([2, 3])
	assert_array(Array(drawn["scouts"])).is_equal([1])
	var main_sorted := Array(drawn["main"])
	main_sorted.sort()
	assert_array(main_sorted).is_equal([0, 4])
	assert_int(Array(drawn["section_of"]).size()).is_equal(5)
	for s in Array(drawn["section_of"]):
		assert_bool(int(s) >= 1 and int(s) <= 3).is_true()
	var empty: Dictionary = core.call("deploy_order", rng.state, "[]") as Dictionary
	assert_bool(empty.has("reserved")).is_true()
	assert_array(Array(empty.get("reserved", []))).is_empty()
	assert_int(int(empty.get("state", 0))).is_equal(rng.state)
	assert_dict(core.call("deploy_order", rng.state, "[[true]]") as Dictionary).is_empty()


func test_deploy_begin_obeys_planted_core_reserve_scout_and_queue_partitions() -> void:
	var real := CoreActivation.rules_core()
	var probe := PartitionCoreProbe.new(real)
	var u0 := _unit(2, "Plain", [])
	var u1 := _unit(2, "AmbushUnit", ["Ambush"])
	var solo := _solo([u0, u1, _unit(2, "ScoutUnit", ["Scout"])])
	probe.planted_order = {"section_of": PackedInt64Array([1, 2, 3]), "main": PackedInt64Array([2]), "scouts": PackedInt64Array([1]), "reserved": PackedInt64Array([0]), "state": 999}
	AiEv.core = probe
	var queued := solo.deploy_begin(ZONE_P2, [Vector2.ZERO], Callable(), Callable(), 17)
	AiEv.core = real
	assert_int(queued).is_equal(2)
	for m: String in ["deploy_side_units", "deploy_fill_seeded", "deploy_scout", "reserve_claim", "deploy_order"]:
		assert_int(int(probe.calls.get(m, 0))).override_failure_message("deploy_begin missed core.%s" % m).is_greater(0)
	assert_array(solo.ambush_reserve.map(func(u: GameUnit) -> String: return u.unit_id)).is_equal(["Plain"])
	assert_bool(SoloController.unit_in_reserve(u0)).is_true()
	assert_bool(SoloController.unit_in_reserve(u1)).is_false()
	assert_array(solo._deploy_alt["queue"]).is_equal([2])
	assert_array(solo._deploy_alt["scout_queue"]).is_equal([1])
	assert_dict(solo._deploy_alt["scout_ids"]).is_equal({1: true})
	assert_dict(solo._deploy_alt["section_of"]).is_equal({0: 1, 1: 2, 2: 3})
	assert_int(solo.deploy_main_total()).is_equal(1)


func test_deploy_begin_fails_closed_without_dirtying_reserves_or_side_shapes() -> void:
	var real := CoreActivation.rules_core()
	var probe := PartitionCoreProbe.new(real)
	probe.fail_order = true
	var p1_amb := _unit(1, "P1Amb", ["Ambush"], {"ambush_reserve": true})
	var p1_line := _unit(1, "P1Line", [])
	var p2_amb := _unit(2, "P2Amb", ["Ambush"])
	var solo := _solo([p1_amb, p1_line, p2_amb, _unit(2, "P2Line", [])], 1, 2)
	var p1_shapes := DeploymentCatalog.zone_shapes("front_line", 1)
	solo.ambush_reserve = [p1_amb]
	solo._deploy_zone_of = {p1_line: ZONE_P1}
	solo._deploy_zone_shapes_of = {p1_line: p1_shapes}
	AiEv.core = probe
	var queued := solo.deploy_begin(ZONE_P2, [Vector2.ZERO], Callable(), Callable(), 7, {}, DeploymentCatalog.zone_shapes("front_line", 2))
	AiEv.core = real
	assert_int(queued).is_equal(0)
	assert_bool(SoloController.unit_in_reserve(p2_amb)).is_false()
	assert_array(solo.ambush_reserve).is_equal([p1_amb])
	assert_dict(solo._deploy_zone_of).is_equal({p1_line: ZONE_P1})
	assert_dict(solo._deploy_zone_shapes_of).is_equal({p1_line: p1_shapes})


func test_both_ai_deploy_begin_preserves_other_side_reserves_zones_and_shapes() -> void:
	var p1_line := _unit(1, "P1Line", [])
	var p2_scout := _unit(2, "P2Scout", ["Scout"])
	var p2_both := _unit(2, "P2Both", ["Scout", "Ambush"])
	var solo := _solo([p1_line, _unit(1, "P1Amb", ["Ambush"]), _unit(2, "P2LineA", []), p2_scout, _unit(2, "P2Amb", ["Ambush"]), p2_both, _unit(2, "P2LineB", [])], 2, 1)
	var shapes_p1 := DeploymentCatalog.zone_shapes("front_line", 1)
	var shapes_p2 := DeploymentCatalog.zone_shapes("front_line", 2)
	assert_int(solo.deploy_begin(ZONE_P1, [Vector2.ZERO], Callable(), Callable(), 11, {}, shapes_p1)).is_equal(1)
	assert_object(solo.deploy_next_one()).is_same(p1_line)
	assert_array(solo._deploy_zone_shapes_of.get(p1_line, [])).is_equal(shapes_p1)
	solo.ai_slot = 2
	solo.human_slot = 1
	for seed_value in [5, 19, 77]:
		assert_int(solo.deploy_begin(ZONE_P2, [Vector2.ZERO], Callable(), Callable(), seed_value, {}, shapes_p2)).is_equal(3)
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value
		var want: Dictionary = CoreActivation.rules_core().call("deploy_order", rng.state, JSON.stringify([[false, false], [true, false], [false, true], [true, true], [false, false]])) as Dictionary
		assert_array(solo._deploy_alt["queue"]).is_equal(Array(want["main"]))
		assert_array(solo._deploy_alt["scout_queue"]).is_equal(Array(want["scouts"]))
		assert_array(solo.ambush_reserve.map(func(u: GameUnit) -> String: return u.unit_id)).is_equal(["P1Amb", "P2Amb", "P2Both"])
		assert_bool(SoloController.unit_in_reserve(p2_both)).is_true()
		assert_bool(SoloController.unit_in_reserve(p2_scout)).is_false()
		assert_array(solo._deploy_zone_shapes_of.get(p1_line, [])).is_equal(shapes_p1)


func test_scouts_set_aside_main_stage_and_set_aside_ambush_ask_rules_core() -> void:
	var real := CoreActivation.rules_core()
	var probe := PartitionCoreProbe.new(real)
	probe.plant_flags = true
	probe.planted_side_units = {"fill": PackedInt64Array(), "drops": PackedInt64Array([0, 1, 2]), "scouts_aside": PackedInt64Array([1]), "main": PackedInt64Array([0]), "ambush_aside": PackedInt64Array([2])}
	var units := [_unit(1, "Alpha", []), _unit(1, "Beta", []), _unit(1, "Gamma", [])]
	var solo := _solo(units, 1, 2)
	AiEv.core = probe
	var scout_flag := SoloController.unit_has_scout(units[0])
	var claim := SoloController.reserve_claim_of(units[0])
	var scouts := solo.scouts_set_aside(units)
	var main_units := SoloController.main_stage_units(solo.army_manager, units)
	var ambushed := SoloController.set_aside_ambush(solo.army_manager, units, func(_g: GameUnit) -> bool: return false)
	AiEv.core = real
	assert_bool(scout_flag and bool(claim.get("reserve", false))).is_true()
	assert_array(scouts.map(func(u: GameUnit) -> String: return u.unit_id)).is_equal(["Beta"])
	assert_array(main_units.map(func(u: GameUnit) -> String: return u.unit_id)).is_equal(["Alpha"])
	assert_array(ambushed.map(func(u: GameUnit) -> String: return u.unit_id)).is_equal(["Gamma"])
	assert_bool(SoloController.unit_in_reserve(units[2])).is_true()
	var main_src := FileAccess.get_file_as_string("res://scripts/main.gd")
	var start := main_src.find("func _solo_log_scout_deployment(")
	var body := main_src.substr(start, main_src.find("\nfunc ", start + 1) - start)
	assert_bool(body.contains("scouts_set_aside(")).is_true()
	for needle: String in ["unit_has_scout(", "unit_in_reserve(", "get_alive_count()", "is_attached()"]:
		assert_bool(body.contains(needle)).is_false()
