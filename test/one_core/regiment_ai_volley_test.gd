extends GdUnitTestSuite
## An imported cavalry regiment advances after a free pivot. Both the original board
## and the one recaptured after a paid start must let the computer roll its volley.
const Boot := preload("res://test/e2e/e2e_boot.gd")
const LIST := "res://test/fixtures/regiment_reavers.json"
const INCH := 0.0254
const WALK := 3.375

var _t: SkirmishTable
var _enforce: bool


func before_test() -> void:
	_enforce = GraphicsSettings.enforce_movement_limit
	_t = await SkirmishTable.boot(self, "H", false)
	_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforce
	_t.teardown()


func _deploy(side: int, centre: Vector3, hit_and_run := false) -> Regiment:
	var am: OPRArmyManager = _t.main.opr_army_manager
	var roster: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LIST))
	if hit_and_run:
		roster.units[0].armyId = "qtuyeoRfXKlNflK0"  # Wood Elves have Hit & Run Shooter.
		roster.units[0].rules.append({"name": "Hit & Run Shooter", "label": "Hit & Run Shooter"})
	var army := am.api_client.build_army_offline(roster)
	army.player_id = side
	am.armies[side] = army
	await am.spawn_army(army)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	var unit: GameUnit = am.unit_to_game_unit[army.units[0]]
	var block: Regiment = am.regiments[unit.unit_id]
	var vp := _t.main.get_viewport()
	var camera := vp.get_camera_3d()
	var start: Vector3 = unit.models[2].node.global_position
	camera.global_position = start + Vector3(0, 3.5, 0.01)
	camera.look_at(start, Vector3.FORWARD)
	await Boot.settle(get_tree())
	var a := camera.unproject_position(Vector3(start.x, 0, start.z))
	var b := camera.unproject_position(centre)
	Boot.motion_canvas(vp, a)
	await get_tree().process_frame
	Boot.click_canvas(vp, a, true)
	await get_tree().process_frame
	var last := a
	for i in range(1, 7):
		var at := a.lerp(b, i / 6.0)
		Boot.motion_canvas(vp, at, at - last)
		last = at
		await get_tree().process_frame
	Boot.click_canvas(vp, b, false)
	await get_tree().create_timer(0.4).timeout
	assert_float((block.tray.global_position * Vector3(1, 0, 1)).distance_to(centre)).override_failure_message(
		"Side %d from %s to %s, wanted %s" % [side, start, block.tray.global_position, centre]).is_less(0.001)
	return block


func test_a_free_pivot_keeps_the_volley(recapture: bool, rush: bool,
		# gdlint: ignore=unused-argument
		test_parameters := [[false, false], [true, false], [false, true]]) -> void:
	await _volley(recapture, rush, false)


func test_equal_turns_before_and_after_a_volley() -> void:
	await _volley(false, false, true)


func _volley(recapture: bool, rush: bool, hit_and_run: bool) -> void:
	var main := _t.main
	var reg := await _deploy(2, Vector3(0, 0, -0.15), hit_and_run)
	var unit: GameUnit = reg.game_unit
	var tray: RegimentTray = reg.tray
	var angle := deg_to_rad(90 if hit_and_run else 30)
	var direction := tray.facing_dir().rotated(Vector3.UP, angle)
	var enemy := direction.rotated(Vector3.UP, deg_to_rad(7)) if hit_and_run else direction
	var target: GameUnit = (await _deploy(1, Vector3(0, 0, -0.15) + enemy * 14.0 * INCH)).game_unit
	SoloHarness.start(main, [2], 1)
	SoloHarness.instant(main)
	main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	main.opr_army_manager.current_round = 1
	GraphicsSettings.enforce_movement_limit = true
	var sc: SoloController = main.solo_controller
	var core: Object = sc._core_node_ready()
	var h := CoreActivation.capture(main, true)
	var before: Dictionary = core.plain_of(h).units[unit.unit_id]
	var goal := tray.global_position + direction * WALK * INCH
	var cap := CoreActivation.CAP_RUSH if rush else CoreActivation.CAP_ADVANCE
	var r := CoreActivation.ask_move(sc, h, unit, cap, goal, null, 9.0)
	assert_bool(r.has("pose")).override_failure_message(str(r)).is_true()
	if not r.has("pose"):
		core.release(h)
		return
	assert_float(angle_difference(before.facing, r.pose.facing)).is_equal_approx(angle, 0.0001)
	assert_float(float(r.arc_in)).is_equal_approx(WALK, 0.001)
	CoreActivation.land_move(sc, unit, r, 9.0, goal)
	# The landing also has to speak when there is no volley.
	var original: Node = main.network_manager
	var net := SkirmishTable.WireNet.new()
	net.is_host = true
	main.network_manager = net
	var check_turn := func(expected: int) -> void:
		var sent := net.wire.filter(func(f):
			return f.t == "rpc" and f.p.m == "sync_log_event" and str(f.p.a[1]).begins_with("Pivot:")
		)
		assert_int(_t.count("Pivot:")).override_failure_message(str(_t.lines)).is_equal(expected)
		assert_array(sent).has_size(expected)
		for frame in sent:
			assert_array(_t.lines).contains([frame.p.a[1]])
			if hit_and_run:
				assert_str(str(frame.p.a[1])).contains("turns 90 degrees")
	CoreActivation.log_move_notes(main)
	check_turn.call(1)
	if rush:
		main.network_manager = original
		net.free()
		core.release(h)
		return
	unit.unit_properties["moved_round"] = 1   # the AI stamps the move before asking to shoot
	if recapture:
		core.release(h)
		h = CoreActivation.capture(main, true, unit)
		var again: Dictionary = core.plain_of(h).units[unit.unit_id]
		for key in ["facing", "anchor", "positions"]:
			assert_that(again[key]).is_equal(before[key])
	var report := {"action": AiDecision.Action.ADVANCE, "moved": true, "core_paid": recapture}
	var tape := CoreActivation.ai_transcript(main, unit, report, target)
	var placed: Dictionary = tape[2]
	assert_dict(placed.get("pose", {})).is_equal(r.pose)
	assert_int(placed.positions.size()).is_equal(5)
	for i in placed.positions.size():
		assert_float(placed.positions[i].distance_to(r.units[unit.unit_id][i])).is_less(0.00001)
		var path: Array = placed.trails[i]
		assert_int(path.size()).is_equal(2)
		if path.size() < 2:
			continue
		assert_float(path.front().distance_to(path.back()) / INCH).is_equal_approx(WALK, 0.001)
	# The individual check must still reject a route with a false start.
	var broken := tape.duplicate(true)
	broken[2].erase("pose")
	broken[2].trails[0] = [Vector2.ONE, Vector2(placed.positions[0].x, placed.positions[0].z)]
	assert_str(core.step_activation(h, unit.unit_id, broken, true).step).is_equal("refused")
	var roll: Dictionary = core.step_activation(h, unit.unit_id, tape, true)
	assert_str(str(roll.get("kind", ""))).override_failure_message(str(roll)).is_equal("attack")
	if hit_and_run:
		main.seed_tray_rng(1)  # Keep a target alive for the step away.
	var took := await CoreActivation.run_ai(main, unit, report, target, h)
	core.release(h)
	assert_bool(took).is_true()
	assert_bool(sc.decision_log.any(func(row: Dictionary) -> bool: return row.get("roll_kind") == "attack")).is_true()
	if hit_and_run:
		assert_bool(_t.lines.any(func(line: String): return line.contains("steps up to"))).override_failure_message(str(_t.lines)).is_true()
	check_turn.call(2 if hit_and_run else 1)
	main.network_manager = original
	net.free()


func _turn_pair(angle: float) -> Array:
	var reg := await _deploy(2, Vector3(0, 0, -0.15))
	var tray: RegimentTray = reg.tray
	var direction := tray.facing_dir().rotated(Vector3.UP, angle)
	var target: GameUnit = (await _deploy(1, Vector3(0, 0, -0.15) + direction * 14.0 * INCH)).game_unit
	_start_play()
	return [reg, target]


func _start_play() -> void:
	var main := _t.main
	SoloHarness.start(main, [2], 1)
	SoloHarness.instant(main)
	main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	main.opr_army_manager.current_round = 1
	GraphicsSettings.enforce_movement_limit = true


## Give the table a fixed order without a shot. The real activation moves and spends.
class March extends SoloController:
	var order: Dictionary

	func _act(unit: GameUnit, _start: Dictionary = {}) -> Dictionary:
		var report := ActIntent.blank_report(unit)
		report.target = order.target
		execute_intent(order, report)
		if order.action == AiDecision.Action.ADVANCE:
			# Keep the in-range shot from changing the effects after the walk.
			report.can_shoot = false
		return report


func _march(order: Dictionary) -> March:
	var main := _t.main
	var unit: GameUnit = order.unit
	var march := March.new()
	main.solo_controller.queue_free()
	main.add_child(march)
	march.setup(main.opr_army_manager, main.network_manager, main.movement_range_controller, 1, 2)
	main.solo_controller = march
	SoloHarness.start(main, [2], 1)
	march.order = order
	RoundSpellHelper.record_utility_spell(main, unit, "Great Musician", {"move_mod": 1})
	RoundSpellHelper.record_utility_spell(main, unit, "Speed Debuff", {"move_mod": -2, "rush_in": -4})
	assert_object(await SoloHarness.activate_one_ai(main)).is_same(unit)
	assert_bool(march.last_report.can_shoot).is_false()
	main.unit_dock.present_unit(null)  # Stop new refreshes while the last card resize settles.
	return march


func test_a_short_loose_walk_spends_speed() -> void:
	var pistol := {"name": "Pistol", "range_in": 12, "attacks": 1, "count": 1, "rules": []}
	var unit := _t.unit("gf", 2, "Scout", 1, 1, 0.0, 0.0, pistol)
	var target := _t.unit("gf", 1, "Guard", 1, 1, 11.67, 0.0)
	_start_play()
	var start: Vector3 = unit.models[0].node.global_position
	var goal: Vector3 = target.models[0].node.global_position
	var gap := MoveIntent.distance_inches(start, goal)
	var order := ActIntent.make(unit, AiDecision.Action.ADVANCE, target, goal, 6.0, false,
			{"enemy_dist_in": gap, "shoot_range_in": pistol.range_in})
	var march := await _march(order)
	assert_int(march.last_report.action).is_equal(AiDecision.Action.ADVANCE)
	assert_bool(march.last_move_paths.is_empty()).is_false()
	var walked := MoveIntent.distance_inches(start, march.unit_centre(unit))
	assert_float(walked).is_equal_approx(0.08, 0.001)
	assert_array(RoundSpellHelper.spell_names_of(_t.main, unit)).is_empty()
	await Boot.settle(get_tree())


func test_a_turn_keeps_the_next_moves_speed(inches: float, legacy: bool,
		# gdlint: ignore=unused-argument
		test_parameters := [[0.0, false], [0.2, false], [0.04, true], [0.04, false]]) -> void:
	var main := _t.main
	var angle := deg_to_rad(1.8)
	var pair := await _turn_pair(angle)
	var reg: Regiment = pair[0]
	var unit: GameUnit = reg.game_unit
	var tray: RegimentTray = reg.tray
	var direction := tray.facing_dir().rotated(Vector3.UP, angle)
	var goal := tray.global_position + direction * inches * INCH
	if legacy:
		_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE - 1)
	var action := AiDecision.Action.HOLD if inches == 0.0 else AiDecision.Action.RUSH
	var order := ActIntent.make(unit, action, pair[1], goal, 12.0, false, {"enemy_dist_in": 14.0})
	var march := await _march(order)
	assert_bool(march.last_move_paths.is_empty()).is_equal(inches == 0.0)
	if legacy or inches > 0.1:
		assert_int(march.last_report.action).is_equal(AiDecision.Action.RUSH)
		assert_array(RoundSpellHelper.spell_names_of(main, unit)).is_empty()
	else:
		assert_int(march.last_report.action).is_equal(AiDecision.Action.HOLD)
		if inches > 0.0:
			assert_float(tray.facing_dir().distance_to(direction)).is_less(0.0001)
		assert_array(RoundSpellHelper.spell_names_of(main, unit)).contains_exactly(
				["Great Musician", "Speed Debuff"])
	await Boot.settle(get_tree())  # Let the unit card finish resizing before teardown.


func test_a_computers_rush_that_only_turns_holds_and_may_shoot() -> void:
	var angle := deg_to_rad(1.8)
	var pair := await _turn_pair(angle)
	var reg: Regiment = pair[0]
	var unit: GameUnit = reg.game_unit
	var tray: RegimentTray = reg.tray
	var target: GameUnit = pair[1]
	var sc: SoloController = _t.main.solo_controller
	var centre := tray.global_position
	var direction := tray.facing_dir().rotated(Vector3.UP, angle)
	var goal := centre + direction * 0.04 * INCH
	# Only the outer file's starting spot is dangerous. The base leaves that sample as the tray turns.
	var corner: Vector3 = unit.models[0].node.global_position
	sc.terrain_type_at = func(at: Vector3) -> int:
		return TerrainRules.TerrainType.DANGEROUS if at.distance_to(corner) < 0.00001 else TerrainRules.TerrainType.NONE
	var hold := sc._dangerous_standing_counts(unit)
	assert_int(hold.dice).is_greater(0)
	var intent := ActIntent.make(unit, AiDecision.Action.RUSH, target, goal, 12.0, false,
		{"shoot_range_in": 24.0, "enemy_dist_in": 14.0})
	var report := ActIntent.blank_report(unit)
	report.action = intent.action
	report.target = target
	sc.execute_intent(intent, report)
	assert_str(AiDecision.action_name(report.action)).is_equal("holds")
	assert_bool(report.moved).is_false()
	assert_bool(report.can_shoot).is_true()
	assert_int(report.dangerous_models).is_equal(0)
	assert_int(report.dangerous_dice).is_equal(0)
	sc.last_report = report
	sc._record_standing_dangerous(unit)
	assert_int(report.dangerous_models).is_equal(hold.models)
	assert_int(report.dangerous_dice).is_equal(hold.dice)
	await SoloHarness.glide(_t.main, sc.last_move_paths)
	assert_float(tray.facing_dir().distance_to(direction)).is_less(0.0001)
	assert_float((tray.global_position - centre).length()).is_less(0.00001)
	var tape := CoreActivation.ai_transcript(_t.main, unit, report, target)
	assert_int(tape.back().kind).is_equal(AiDecision.Action.HOLD)
	for key in ["moved_round", "act_moved_round"]:
		assert_int(int(unit.unit_properties.get(key, -1))).is_equal(-1)


## Game 43009 R2 (and single block without a Hero): an AI block that only pivots in place (0" step)
## has held. Even when outer bases travel > 0.1" during the turn, `unit_move` reports `only_turned`,
## `land_move` marks `group_stands = true`, and the glide must NOT stamp `moved_round`.
func test_a_turn_in_place_does_not_stamp_moved_round() -> void:
	var main := _t.main
	var pair := await _turn_pair(deg_to_rad(45))
	var reg: Regiment = pair[0]
	var unit: GameUnit = reg.game_unit
	var tray: RegimentTray = reg.tray
	var target: GameUnit = pair[1]
	var direction := tray.facing_dir().rotated(Vector3.UP, deg_to_rad(45))
	var sc: SoloController = main.solo_controller
	var core: Object = sc._core_node_ready()
	var h := CoreActivation.capture(main, true)
	var goal := tray.global_position + direction * 0.01
	var r := CoreActivation.ask_move(sc, h, unit, CoreActivation.CAP_ADVANCE, goal, null, 0.0)
	assert_bool(bool(r.get("ok", false))).override_failure_message(str(r)).is_true()
	assert_bool(bool(r.get("only_turned", false))).override_failure_message(
		"pure turn in place must report only_turned=true: %s" % str(r)).is_true()
	CoreActivation.land_move(sc, unit, r, 0.0, goal)
	await SoloHarness.glide(main, sc.last_move_paths)
	assert_int(int(unit.unit_properties.get("moved_round", -1))).override_failure_message(
		"pure turn in place must NOT stamp moved_round on table").is_equal(-1)
	var report := {"action": AiDecision.Action.ADVANCE, "moved": true, "core_paid": false}
	var took := await CoreActivation.run_ai(main, unit, report, target, h)
	core.release(h)
	assert_bool(took).is_true()
	assert_int(int(unit.unit_properties.get("moved_round", -1))).is_equal(-1)
