extends GdUnitTestSuite
## AoF Regiments 3.6.1, Measuring Distances. Stay 0.001" inside a printed limit for float32 scene positions.

const Sight := preload("res://test/support/sight_facade.gd")
const Main := preload("res://scripts/main.gd")
const INCH := 0.0254
var old_epoch: int


func before_test() -> void:
	old_epoch = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 273


func after_test() -> void:
	AiActRecorder.rules_epoch = old_epoch


func _block(id: String, x: float, yaw := PI / 4, depth := 25) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = id
	u.unit_properties = {"player_id": 1 if id != "Target" else 2, "name": id, "quality": 5, "defense": 4,
		"special_rules": [], "base_size_round": depth, "base_width_mm": 25, "base_depth_mm": depth}
	var tray: RegimentTray = auto_free(RegimentTray.new())
	add_child(tray)
	tray.position.x = x
	tray.rotation.y = yaw
	var m := ModelInstance.new()
	m.unit = u
	m.is_alive = true
	m.node = Node3D.new()
	tray.add_child(m.node)
	m.node.set_meta("network_id", u.get_instance_id())
	u.models.append(m)
	return u


func _corner(inches: float) -> float:
	return 0.025 * sqrt(2.0) + (inches - 0.001) * INCH


func test_turned_corner_and_old_reader() -> void:
	var a := _block("Source", 0.0)
	var b := _block("Target", _corner(24))
	for epoch in [272, 273]:
		AiActRecorder.rules_epoch = epoch
		var expected := 24.4067 if epoch == 272 else 23.999
		assert_float(CoreActivation.charge_from_in(a, b, 90.0)).is_equal_approx(expected, 0.0001)
		assert_float(CoreActivation.nearest_pair(a, b).gap).is_equal_approx(expected, 0.0001)
		assert_float(CoreActivation.own_base_gap_in(a, b)).is_equal_approx(expected, 0.0001)


func test_short_edge_refuses_a_false_hit_and_tracks_preview_turn() -> void:
	var main: Node = auto_free(Main.new())
	var a := _block("Source", 0.0, 0.0, 50)
	var b := _block("Target", 24.25 * INCH + 0.025, 0.0)
	assert_int(Sight.sighted_count(main, a, b, 24, true)).is_equal(0)
	assert_float(CoreActivation.melee_gap_in(a, b)).is_equal_approx(24.25, 0.0001)
	var tray := (a.models[0] as ModelInstance).node.get_parent() as RegimentTray
	tray.rotation.y = PI / 2
	assert_int(Sight.sighted_count(main, a, b, 24, true)).is_equal(1)


func test_only_the_reachable_pair_supplies_the_tracer() -> void:
	var main: Node = auto_free(Main.new())
	var a := _block("Source", 0.0)
	var b := _block("Target", _corner(24))
	var pairs := []
	assert_int(Sight.sighted_count(main, a, b, 24, true, pairs)).is_equal(1)
	assert_array(pairs).is_equal([[Vector3.ZERO, b.models[0].node.global_position]])
	AiActRecorder.rules_epoch = 272
	assert_int(Sight.sighted_count(main, a, b, 24, true)).is_equal(0)


func test_strike_has_both_reaches() -> void:
	var a := _block("Source", 0.0)
	var b := _block("Target", _corner(3))
	assert_int(CoreActivation.strikers(a, b)).is_equal(1)
	b.models[0].node.position.y = 4 * INCH
	assert_int(CoreActivation.strikers(a, b)).is_equal(0)
	assert_bool(is_inf(CoreActivation.melee_gap_in(a, b))).is_true()


func test_cast_and_height() -> void:
	var a := _block("Source", 0.0)
	var b := _block("Target", _corner(12))
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {a.unit_id: a, b.unit_id: b}
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	assert_array(solo.spell_candidates(a, {"range_in": 12}, 1, 2)).contains([b])
	b.models[0].node.position.y = 4 * INCH
	assert_array(solo.spell_candidates(a, {"range_in": 12}, 1, 2)).contains([b])


func test_snapshot_uses_the_hero_edge() -> void:
	var a := _block("Source", 0.0)
	var h := _block("Hero", -(5.999 * INCH + 0.0125 * (1.0 + sqrt(2.0))), 0.0)
	h.unit_properties.special_rules = ["Hero", "Tough(9)"]
	h.unit_properties.quality = 3
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {a.unit_id: a, h.unit_id: h}
	assert_int(BattleSim.capture(army).units.Source.get("aura_quality", 5)).is_equal(3)

	AiActRecorder.rules_epoch = 272
	assert_int(BattleSim.capture(army).units.Source.get("aura_quality", 5)).is_equal(5)


func test_saved_pose_survives_drag_and_turn() -> void:
	var a := _block("Source", 0.08, PI / 2, 50)
	var b := _block("Target", 24.25 * INCH + 0.025, 0.0)
	var start := {a.get_instance_id(): Vector2.ZERO, "facing": 0.0}
	assert_float(CoreActivation.charge_from_in(a, b, 90.0, start)).is_equal_approx(24.25, 0.0001)
	assert_float(CoreActivation.charge_from_in(a, b, 90.0)).is_less(21.0)


func test_loose_oval_keeps_its_short_axis_against_a_block() -> void:
	var a := _block("Source", 0.0, 0.0)
	var b := _block("Target", 24.25 * INCH + 0.025, 0.0, 50)
	b.unit_properties.base_is_oval = true
	var loose: Node3D = auto_free(Node3D.new())
	add_child(loose)
	b.models[0].node.reparent(loose)
	assert_float(CoreActivation.melee_gap_in(a, b)).is_equal_approx(24.25, 0.0001)
	b.models[0].node.rotation.y = PI / 2
	assert_float(CoreActivation.melee_gap_in(a, b)).is_equal_approx(23.757875, 0.0001)
