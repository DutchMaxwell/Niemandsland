extends GdUnitTestSuite
## Human Mind Control push choice: when a human bearer's Mind Control fails an enemy's morale test,
## the owner drags one of the target's models up to 6 in (reusing CoreActivation.pick_push_spot),
## or presses Esc to leave it put. Over-6 in drags are refused and re-asked without rerolling; AI
## bearers are never probed and keep the core's automatic push.
## Real: main scene, NmlCore, CoreActivation.drive, _owner_choice, pick_push_spot, drop door.
const INCH := 0.0254
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _lines: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	CoreActivation.skip_push_pick()
	_main.battle_log.entry_added.disconnect(_tap)
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


func _unit(player: int, name: String, x_in: float, models: int, rules: Array) -> GameUnit:
	var u := ParityTable._make_unit(_main, {
		"player": player, "name": name, "models": models, "x_in": 0.0, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf",
		"faction_folder": "jackals", "rules": rules,
	}, {})
	for k in u.models.size():
		(u.models[k] as ModelInstance).node.global_position = Vector3(x_in * INCH, 0, k * 1.5 * INCH)
		(u.models[k] as ModelInstance).node.set_meta("network_id", 800 + player * 10 + k)
		(u.models[k] as ModelInstance).node.set_meta("model_instance", u.models[k])
	return u


func _run_human_mc(drags: Array, tag := "") -> Array:
	var psion := _unit(1, "Psion" + tag, 0.0, 1, ["Mind Control"])
	var squad := _unit(2, "Squad" + tag, 12.0, 2, [])
	var h := CoreActivation.capture(_main)
	var t := [{"t": "begin"}, {"t": "intent", "kind": 0}, {"t": "faces", "faces": [1]}]
	var done := [null]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, psion, t, false)
	go.call()
	var left := drags.duplicate()
	var until := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < until:
		if done[0] != null:
			break
		if not CoreActivation.push_pick.is_empty() and not left.is_empty():
			var d: Variant = left.pop_front()
			if str(d) == "esc":
				CoreActivation.skip_push_pick()
			else:
				var n: Node3D = (squad.get_alive_models()[0] as ModelInstance).node
				var from := n.global_position
				n.global_position = from + Vector3(0, 0, float(d) * INCH)
				await SoloHarness.drop(_main, [{
					"node": n, "inches": absf(float(d)), "from_raw": from,
					"path": PackedVector2Array([
						Vector2(from.x, from.z),
						Vector2(n.global_position.x, n.global_position.z),
					]),
				}])
		await get_tree().process_frame
	assert_object(done[0]).override_failure_message(
		"drive did not end (push_pick waiting?): %s" % [_lines]
	).is_not_null()
	CoreActivation.skip_push_pick()
	return [done[0] if done[0] != null else {}, squad]


@warning_ignore("unused_parameter")
func test_human_mind_control_drag_moves_whole_unit_in_chosen_direction(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var r := await _run_human_mc([4.0], "A")
	var squad: GameUnit = r[1]
	assert_str(str((r[0] as Dictionary).get("step", ""))).is_equal("done")
	var m0: Vector3 = (squad.models[0] as ModelInstance).node.global_position
	var m1: Vector3 = (squad.models[1] as ModelInstance).node.global_position
	assert_float(m0.x / INCH).is_equal_approx(12.0, 0.02)
	assert_float(m0.z / INCH).is_equal_approx(4.0, 0.02)
	assert_float(m1.z / INCH).is_equal_approx(5.5, 0.02)
	assert_bool(squad.is_shaken).is_true()
	assert_int(int(squad.unit_properties.get("mind_control_moved_round", -1))).is_equal(1)


@warning_ignore("unused_parameter")
func test_over_6_in_drag_is_refused_and_asked_again_without_rerolling(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var r := await _run_human_mc([7.0, 3.0], "B")
	var squad: GameUnit = r[1]
	assert_str(str((r[0] as Dictionary).get("step", ""))).is_equal("done")
	assert_bool(_lines.any(func(l: String) -> bool: return "over the 6" in l)) \
		.override_failure_message("refusal logged: %s" % [_lines]).is_true()
	var m0: Vector3 = (squad.models[0] as ModelInstance).node.global_position
	assert_float(m0.z / INCH).is_equal_approx(3.0, 0.02)


@warning_ignore("unused_parameter")
func test_esc_skips_the_mind_control_move_while_shaken_stands(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var r := await _run_human_mc(["esc"], "C")
	var squad: GameUnit = r[1]
	assert_str(str((r[0] as Dictionary).get("step", ""))).is_equal("done")
	var m0: Vector3 = (squad.models[0] as ModelInstance).node.global_position
	assert_float(m0.x / INCH).is_equal_approx(12.0, 0.02)
	assert_float(m0.z / INCH).is_equal_approx(0.0, 0.02)
	assert_bool(squad.is_shaken).is_true()
	assert_int(int(squad.unit_properties.get("mind_control_moved_round", -1))).is_equal(-1)


@warning_ignore("unused_parameter")
func test_ai_mind_control_is_not_probed_and_keeps_automatic_push(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var ai_psion := _unit(2, "AiPsion", 0.0, 1, ["Mind Control"])
	var human_sq := _unit(1, "HumanSq", 12.0, 2, [])
	var t := [{"t": "begin"}, {"t": "intent", "kind": 0}, {"t": "faces", "faces": [1]}]
	var probes := CoreActivation.pending_choices(_main, ai_psion, t)
	assert_bool(probes.any(func(id: String) -> bool: return id.begins_with("mind_control:"))) \
		.override_failure_message("AI bearer must not probe mind_control: %s" % [probes]).is_false()
	var h := CoreActivation.capture(_main)
	var splits := CoreActivation.stamp_splits
	var r: Dictionary = await CoreActivation.drive(_main, h, ai_psion, t, true)
	assert_str(str(r.get("step", ""))).is_equal("done")
	var m0: Vector3 = (human_sq.models[0] as ModelInstance).node.global_position
	assert_float(m0.x / INCH).is_equal_approx(18.0, 0.05)
	# Only the core writes this stamp: landing it on the table is not a core/table split.
	assert_int(int(human_sq.unit_properties.get("mind_control_moved_round", -1))).is_equal(1)
	assert_int(CoreActivation.stamp_splits - splits).is_equal(0)
