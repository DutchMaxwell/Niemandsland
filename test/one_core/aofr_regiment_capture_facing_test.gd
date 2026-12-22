extends GdUnitTestSuite
## AoF: Regiments (task 1.4): the table captures a regiment's tray yaw, front-edge anchor,
## frontage and starting size into the plain state; loose units stay unchanged.

const BASE_M := 0.025


func _unit(pid: int, positions: Array, uid: String, game_system: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4,
		"special_rules": [], "game_system": game_system, "size": positions.size()}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		var n := Node3D.new()
		add_child(n)
		n.global_position = p
		m.node = n
		u.models.append(m)
	return u


func _army(units: Array) -> OPRArmyManager:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var gu := {}
	for u in units:
		gu[(u as GameUnit).unit_id] = u
	army.game_units = gu
	return army


func _make_regiment(army: OPRArmyManager, uid: String, yaw: float, pos: Vector3, pid: int = 1,
		count: int = 10) -> Regiment:
	var positions: Array = []
	for i in count:
		positions.append(pos)
	var gu := _unit(pid, positions, uid, "aofr")
	gu.unit_properties.merge({"regiment_mode": true, "base_is_square": true,
		"base_width_mm": 25, "base_depth_mm": 25, "base_size_round": 25}, true)
	army.game_units[gu.unit_id] = gu

	var tray := RegimentTray.new()
	add_child(tray)
	var nodes: Array = []
	var footprints: Array = []
	for m in gu.models:
		nodes.append((m as ModelInstance).node)
		footprints.append(Vector2(BASE_M, BASE_M))
	tray.form(nodes, footprints, 5)
	tray.global_position = pos
	tray.rotation.y = yaw
	var reg := Regiment.new(gu, tray, 5)
	tray.set_meta("regiment", reg)
	army.regiments[gu.unit_id] = reg
	return reg


func test_a_pivoted_regiment_plain_state_carries_its_tray_pose() -> void:
	var army := _army([])
	var yaw := deg_to_rad(40.0)
	var pos := Vector3(1.0, 0.0, 2.5)
	var reg := _make_regiment(army, "Block", yaw, pos)
	var loose := _unit(1, [Vector3(-1.0, 0.0, -1.0)], "Loose", "gf")
	army.game_units[loose.unit_id] = loose

	var state := BattleSim.capture(army)
	var unit_state: Dictionary = state["units"]["Block"]
	assert_float(float(unit_state.get("facing", -9.0))).is_equal_approx(yaw, 0.0001)
	assert_int(int(unit_state.get("frontage", -1))).is_equal(5)
	assert_int(int(unit_state.get("start_models", -1))).is_equal(10)
	var front := Vector3(sin(yaw), 0.0, cos(yaw))
	var expected: Vector3 = pos + front * (2.0 * BASE_M * 0.5)
	assert_float((unit_state.get("anchor", Vector3.ZERO) as Vector3).distance_to(expected)) \
		.override_failure_message("the anchor is the centre of the starting block's front edge: %s" % [unit_state.get("anchor")]) \
		.is_less(0.000001)

	var plain := BattleSim.state_to_plain(state, false)
	var pu: Dictionary = plain["units"]["Block"]
	assert_float(float(pu.get("facing", -9.0))) \
		.override_failure_message("plain state must carry the tray yaw").is_equal_approx(yaw, 0.0001)
	assert_int(int(pu.get("frontage", -1))).is_equal(5)
	assert_int(int(pu.get("start_models", -1))).is_equal(10)
	var anchor: Array = pu.get("anchor", []) as Array
	assert_int(anchor.size()).is_equal(3)
	assert_float(float(anchor[0])).is_equal_approx(expected.x, 0.0001)
	assert_float(float(anchor[1])).is_equal_approx(expected.y, 0.0001)
	assert_float(float(anchor[2])).is_equal_approx(expected.z, 0.0001)

	var loose_plain: Dictionary = plain["units"]["Loose"]
	for key in ["facing", "anchor", "frontage", "start_models"]:
		assert_bool(loose_plain.has(key)).override_failure_message("non-aofr plain state gained %s" % key).is_false()


## RG-01b: the anchor is never derived from the surviving models; a back-row casualty re-ranks the
## tray around its centre and leaves the front-edge anchor where it was.
func test_a_back_row_casualty_does_not_move_the_anchor() -> void:
	var army := _army([])
	var yaw := 0.7
	var pos := Vector3(0.5, 0.0, -2.0)
	var reg := _make_regiment(army, "Block", yaw, pos)
	var before: Dictionary = BattleSim.capture(army)["units"]["Block"]
	var gu: GameUnit = reg.game_unit
	gu.models[9].is_alive = false
	gu.models[8].is_alive = false
	var members := RegimentTray.collect_members(gu)
	reg.tray.reform(members.nodes, members.footprints)
	var after: Dictionary = BattleSim.capture(army)["units"]["Block"]
	assert_int(int(after.get("start_models", -1))).is_equal(10)
	assert_float((after.get("anchor", Vector3.ZERO) as Vector3).distance_to(before["anchor"] as Vector3)) \
		.override_failure_message("a casualty moved the front-edge anchor: %s -> %s" % [before["anchor"], after.get("anchor")]) \
		.is_less(0.000001)


## The deploy queries (spot, settle, re-deployment) name the regiment by its tray yaw; loose units keep
## their first model's yaw.
func test_a_deploy_query_uses_the_tray_yaw_and_loose_units_keep_the_model_yaw() -> void:
	var army := _army([])
	var reg := _make_regiment(army, "Block", 0.9, Vector3.ZERO)
	var sc: SoloController = auto_free(SoloController.new())
	sc.army_manager = army
	var gu: GameUnit = reg.game_unit
	assert_float(sc._deploy_facing_rad(gu, gu.models[0].node)).is_equal_approx(0.9, 0.0001)
	reg.tray.rotation.y = PI
	var half_turn := sc._deploy_facing_rad(gu, gu.models[0].node)
	assert_int(posmod(roundi(rad_to_deg(half_turn) * 1000.0), 360000)) \
		.override_failure_message("PI and -PI are the same facing: %s" % half_turn).is_equal(180000)

	var loose := _unit(1, [Vector3(2.0, 0.0, 0.0)], "Loose", "gf")
	army.game_units[loose.unit_id] = loose
	loose.models[0].node.rotation.y = 0.4
	assert_float(sc._deploy_facing_rad(loose, loose.models[0].node)).is_equal_approx(0.4, 0.0001)


## The live finish door sends the tray yaw: a pivoted oval regiment overlaps a fixed base at its
## tray yaw (PI/2) but not at the model's local yaw (0), so a lost facing fails the core's verdict.
func test_deploy_finish_query_carries_the_tray_yaw() -> void:
	var army := _army([])
	var reg := _make_regiment(army, "Block", PI / 2.0, Vector3.ZERO, 2, 1)
	var gu: GameUnit = reg.game_unit
	gu.unit_properties.merge({"base_is_oval": true, "base_is_square": false,
		"base_width_mm": 60, "base_depth_mm": 35}, true)
	var human := _unit(1, [Vector3(0.0, 0.0, 0.045)], "Human", "gf")
	human.unit_properties.merge({"base_size_round": 32, "base_is_oval": false}, true)
	army.game_units[human.unit_id] = human
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(army, null, null, 1, 2)
	assert_float((gu.models[0] as ModelInstance).node.rotation.y) \
		.override_failure_message("fixture: the model's local yaw is the fallback").is_equal_approx(0.0, 0.0001)
	var offenders: Array = sc.deploy_finish(true)
	var reasons := PackedStringArray()
	for entry in offenders:
		if (entry as Dictionary)["unit"] == gu:
			reasons = (entry as Dictionary)["reasons"]
	assert_bool(reasons.has("overlaps another unit")) \
		.override_failure_message("deploy_finish lost the tray yaw: %s" % [offenders]).is_true()
