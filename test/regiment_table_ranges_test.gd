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
	u.unit_properties = {"player_id": 1 if id != "Target" else 2, "name": id, "game_system":"aofr", "quality": 5, "defense": 4,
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


func test_core_owns_the_block_hero_aura() -> void:
	var a := _block("Source", 0.0)
	var h := _block("Hero", -(5.999 * INCH + 0.0125 * (1.0 + sqrt(2.0))), 0.0)
	h.unit_properties.special_rules = ["Hero", "Tough(9)"]
	h.unit_properties.quality = 3
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {a.unit_id: a, h.unit_id: h}
	assert_int(BattleSim.capture(army).units.Source.get("aura_quality", 5)).is_equal(5)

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


func test_recorded_exact_limit_in_both_directions() -> void:
	var main: Node = auto_free(Main.new())
	var a := _block("Source", 0.0, 0.0)
	var b := _block("Target", 0.0, 0.0)
	a.models[0].node.position.z = -1.6307831529616124e-8
	b.models[0].node.position.z = 0.6345999836921692
	for pair in [[a, b], [b, a]]:
		assert_float(CoreActivation.melee_gap_in(pair[0], pair[1])).is_equal(24.0)
		assert_int(Sight.sighted_count(main, pair[0], pair[1], 24, true)).is_equal(1)


func test_attached_hero_uses_the_host_start_turn() -> void:
	var host := _block("Source", 0.0, PI / 2)
	var hero := _block("Hero", 0.0, PI / 2, 50)
	var b := _block("Target", 24.25 * INCH + 0.025, 0.0)
	var tray: Node3D = host.models[0].node.get_parent()
	hero.models[0].node.reparent(tray)
	host.unit_properties.attached_heroes = [hero]
	hero.unit_properties.attached_to = host
	CoreActivation._sessions[host.unit_id] = {"start_trays": [[tray, Vector3.ZERO, 0.0]]}
	var start := {host.get_instance_id(): Vector2(-0.025, 0), hero.get_instance_id(): Vector2.ZERO}
	var gap := CoreActivation.charge_from_in(host, b, 90.0, start)
	CoreActivation._sessions.erase(host.unit_id)
	assert_float(gap).is_equal_approx(24.25, 0.0001)


func _solo(units: Array) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for u in units:
		army.game_units[u.unit_id] = u
		var tray := u.models[0].node.get_parent() as RegimentTray
		var regiment := Regiment.new(u, tray, 1)
		tray.set_meta("regiment", regiment)
		army.regiments[u.unit_id] = regiment
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	return solo


func test_a_high_relay_can_coordinate_and_lend_a_spell() -> void:
	var a := _block("Source", 0.0)
	var relay := _block("Relay", _corner(6))
	relay.models[0].node.position.y = 4 * INCH
	relay.unit_properties.merge({"faction_folder": "high_elves", "special_rules": ["Spell Conduit"]}, true)
	var solo := _solo([a, relay])
	assert_array(solo.coordinate_candidates(a)).contains([relay])
	assert_bool(solo.caster_conduit(a).has("unit")).is_true()
	assert_float(CoreActivation.melee_gap_in(a, relay)).is_equal(INF)
	AiActRecorder.rules_epoch = 272
	assert_array(solo.coordinate_candidates(a)).not_contains([relay])
	assert_bool(solo.caster_conduit(a).has("unit")).is_false()


func test_a_visible_distant_model_cannot_supply_a_hidden_near_spell_target() -> void:
	var a := _block("Source", 0.0, PI/2)
	var b := _block("Target", 11.9 * INCH + 0.025, 0.0)
	var far := _block("Far", 12.1 * INCH + 0.025, 0.0)
	far.models[0].node.position.z = 0.1
	b.models.append(far.models[0])
	_gun(a, 12)
	var wall := _block("Wall", 0.16, 0, 40)
	var solo := _solo([a, b, wall])
	var view: Object = ClassDB.instantiate("NmlSight").with_blockers(
		PackedFloat64Array([0.16, 0, 0, 0.025, 0, 0]), PackedInt64Array([3]), PackedByteArray([0]))
	solo.unit_los_checker = func(_s, _t): return true
	solo.set("range_view", func(_s, _t): return view)
	var ask := {"range_in": 12, "needs_los": true}
	assert_array(solo.spell_candidates(a, ask, 1, 2)).not_contains([b])
	ask.range_in = 14
	assert_array(solo.spell_candidates(a, ask, 1, 2)).contains([b])
	ask.range_in = 12
	ask.needs_los = false
	assert_array(solo.spell_candidates(a, ask, 1, 2)).contains([b])
	assert_str(solo._no_shot_reason(a, 12)).contains("none in line of sight")
	assert_object(solo.best_shoot_target_now(a)).is_null()
	assert_bool(_fires(solo, a, b)).is_false()
	wall.models[0].node.position.z = 0.12
	assert_object(solo.best_shoot_target_now(a)).is_equal(b)
	assert_bool(_fires(solo, a, b)).is_true()


func _join(host: GameUnit, hero: GameUnit) -> void:
	host.unit_properties.attached_heroes = [hero]
	hero.unit_properties.attached_to = host


func _gun(u: GameUnit, reach: int) -> void:
	var opr := OPRApiClient.OPRUnit.new()
	var gun := OPRApiClient.OPRWeapon.new()
	gun.name = "Rifle"
	gun.range_value = reach
	gun.attacks = 2
	gun.count = 1
	opr.weapons.append(gun)
	u.source_type = "opr"
	u.source_data = opr


func _fires(solo: SoloController, u: GameUnit, t: GameUnit) -> bool:
	var h := CoreActivation.capture_sc(solo)
	var core := solo._core_node_ready()
	var result: Dictionary = core.volley_shots(h, u.unit_id, [{"t":"begin"},
		{"t":"intent", "kind":AiDecision.Action.HOLD, "shoot":t.unit_id, "no_step":true}], true)
	core.release(h)
	assert_bool(result.get("exact", false)).override_failure_message(str(result)).is_true()
	return CoreActivation.shoot_answer(result).ok


func test_lending_uses_the_caster() -> void:
	for sign_ in [1.0, -1.0]:
		var host := _block("Host", sign_ * INCH * 0.1, PI/2)
		var hero := _block("Caster", -sign_ * INCH * 0.1, PI/2)
		hero.models[0].node.position.x = 0.025
		_join(host, hero)
		var helper := _block("Helper", 18 * INCH + 0.025, 0)
		for u in [hero, helper]:
			u.unit_properties.special_rules = ["Caster(2)"]
			u.initialize_caster_points()
		var solo := _solo([host, hero, helper])
		var offers := solo._aura_casters(1, host, hero, {}, hero)
		var lends := offers.any(func(row): return row.unit == helper)
		assert_bool(lends).is_equal(sign_ < 0)


func test_target_changes_its_own_cut() -> void:
	var a := _block("Source", 0, PI/2)
	_gun(a, 24)
	var b := _block("Target", 21 * INCH + 0.025, 0)
	b.unit_properties.merge({"faction_folder":"deep_sea_elves", "special_rules":["Ranged Shrouding"]}, true)
	var solo := _solo([a, b])
	solo.unit_los_checker = func(_s,_t): return true
	var intent := {"action":AiDecision.Action.HOLD, "shoot":true, "shoot_range_in":24}
	var result := solo._post_move_fire(intent, a, b, 22.)
	assert_str(solo._no_shot_reason(a, 20)).contains("weapon reach 20")
	var shot := _fires(solo, a, b)
	assert_bool(result.direct).is_equal(shot)
	assert_bool(shot).is_false()


func test_tray_alone_does_not_change_system() -> void:
	var a := _block("Source", 0)
	a.unit_properties.game_system = "gf"
	assert_bool(CoreActivation.block_unit(a)).is_false()
	assert_bool(CoreActivation.block_base(a.models[0]).is_empty()).is_true()


func test_shooter_is_not_the_host() -> void:
	for sign_ in [1.0, -1.0]:
		var host := _block("Host", sign_ * INCH * 0.1, PI/2)
		var hero := _block("Hero", -sign_ * INCH * 0.1, PI/2)
		hero.models[0].node.position.x = 0.025
		_join(host, hero)
		_gun(hero, 12)
		var target := _block("Target", 12 * INCH + 0.025, 0)
		var solo := _solo([host, hero, target])
		var preview := solo.best_shoot_target_now(host) == target
		if sign_ > 0:
			assert_str(solo._no_shot_reason(host, 12)).contains("12.1")
		var shot := _fires(solo, host, target)
		assert_bool(preview).is_equal(shot)
		assert_bool(shot).is_equal(sign_ < 0)


func test_coordinate_measures_from_its_joined_giver() -> void:
	for sign_ in [1.0, -1.0]:
		var host := _block("Host", sign_ * INCH * 0.1, PI/2)
		var hero := _block("Giver", -sign_ * INCH * 0.1, PI/2)
		hero.models[0].node.position.x = 0.025
		hero.unit_properties.merge({"faction_folder": "human_empire", "special_rules": ["Coordinate"]}, true)
		_join(host, hero)
		var receiver := _block("Receiver", SoloController.coordinate_range_of(host) * INCH + 0.025, 0)
		var solo := _solo([host, hero, receiver])
		assert_bool(solo.coordinate_candidates(host).has(receiver)).is_equal(sign_ < 0)


func test_limited_spend_invalidates_the_preview_without_a_move() -> void:
	var a := _block("Shooter", 0, PI/2)
	var b := _block("Target", 6 * INCH + 0.025, 0)
	_gun(a, 12)
	(a.source_data as OPRApiClient.OPRUnit).weapons[0].special_rules.append("Limited")
	var solo := _solo([a, b])
	assert_bool(CoreActivation.preview_fire(solo, a, b, true).fires).is_true()
	a.unit_properties.limited_used = ["Rifle"]
	assert_bool(CoreActivation.preview_fire(solo, a, b, true).fires).is_false()
	assert_bool(_fires(solo, a, b)).is_false()


func test_no_weapon_left_wording() -> void:
	for armed in [false, true]:
		var a := _block("Shooter", 0, PI/2)
		var b := _block("Target", 6 * INCH + 0.025, 0)
		if armed:
			_gun(a, 12)
			(a.source_data as OPRApiClient.OPRUnit).weapons[0].special_rules.append("Limited")
			a.unit_properties.limited_used = ["Rifle"]
		var solo := _solo([a, b])
		assert_str(solo._no_shot_reason(a, 12)).is_equal("no weapon left that can fire")


func test_computer_passes_a_blocked_hero_for_a_clear_enemy() -> void:
	var a := _block("Target", 0, PI / 2, 32)
	_gun(a, 12)
	var host := _block("Tall", 0.43, 0, 50)
	var hero := _block("Small", 0.30, 0, 32)
	_join(host, hero)
	var far := _block("Clear", 0.29, 0, 32)
	far.is_activated = true   # The unactivated chain wins if the small Hero is visible.
	far.models[0].node.position.z = 0.15
	var wall := _block("Screen", 0.15, 0, 40)
	wall.unit_properties.player_id = 2
	var scene: Node = auto_free(Main.new())
	scene.solo_controller = _solo([a, host, hero, far, wall])
	scene.opr_army_manager = scene.solo_controller.army_manager
	scene.terrain_overlay = auto_free(preload("res://scripts/terrain_overlay.gd").new())
	add_child(scene.terrain_overlay)
	var pick: GameUnit = scene._solo_pick_overlay_target(a, 0, 12, {}, true, true)
	assert_bool(pick == far).is_true()
	wall.models[0].node.position.z = -0.2
	pick = scene._solo_pick_overlay_target(a, 0, 12, {}, true, true)
	assert_bool(pick == host).is_true()
