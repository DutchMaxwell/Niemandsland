extends GdUnitTestSuite
## Import a list excerpt, let the army tray drop, then drag the block with the mouse.
## Only the core packets are replayed. The model identities come from this import.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const LIST := "res://test/fixtures/regiment_saurians.json"

var _runner: GdUnitSceneRunner
var _root_before: Array
var _main: Node
var _am: OPRArmyManager
var _unit: GameUnit
var _reg: Regiment
var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree())
	_am = _main.opr_army_manager


func _deploy(early_pick := false, joined := false, hero_mm := 0) -> void:
	var path := "res://test/fixtures/regiment_geckos.json" if joined else LIST
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	if hero_mm > 0:
		data.units[0].bases.square = str(hero_mm)
	var army := _am.api_client.build_army_offline(data)
	army.player_id = 1
	_am.armies[1] = army
	if early_pick:
		_am.spawn_progress.connect(_pick_during_drop.bind(army.units[0]), CONNECT_ONE_SHOT)
	await _am.spawn_army(army)
	_unit = _am.unit_to_game_unit[army.units[1 if joined else 0]]
	_reg = _am.regiments[_unit.unit_id]
	await _drag(_unit.models[2].node, Vector3.ZERO)
	SoloHarness.start(_main, [1, 2], 2)
	_am.game_phase = OPRArmyManager.GamePhase.PLAYING
	_am.current_round = 4
	SoloHarness.instant(_main)


func _pick_during_drop(_count: int, _total: int, unit) -> void:
	# The army becomes visible one frame after the last unit is built.
	await get_tree().process_frame
	await get_tree().process_frame
	var gu: GameUnit = _am.unit_to_game_unit[unit]
	assert_bool(_am.regiments.has(gu.unit_id)).is_false()
	var first := _capture(gu)
	await CoreActivation.land_step(_main, null, [_loss(gu, first, [0])], first, {})


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch
	CoreActivation.reset_all(_main)
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _drag(member: Node3D, goal := Vector3.INF) -> void:
	var vp := _main.get_viewport()
	var cam := vp.get_camera_3d()
	var start := member.global_position
	var middle := start if goal == Vector3.INF else start.lerp(goal, 0.5)
	if goal == Vector3.INF:
		goal = start.move_toward(Vector3.ZERO, 0.35)
	cam.global_position = middle + Vector3(0, maxf(1.5, start.distance_to(goal) * 2.0), 0.01)
	cam.look_at(middle, Vector3.FORWARD)
	await Boot.settle(get_tree())
	var a := cam.unproject_position(start)
	var b := cam.unproject_position(goal)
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
	assert_float(member.global_position.distance_to(start)).is_greater(0.01)


func _capture(gu: GameUnit) -> Array:
	return gu.get_alive_models().map(func(m: ModelInstance) -> Dictionary:
		return {"model": m, "at": m.node.global_position})


func _loss(gu: GameUnit, start: Array, slots: Array, said := true) -> Dictionary:
	var models := []
	for i in slots:
		models.append({"at": start[i].at, "slot": i, "dead": true, "wounds_left": 0})
	return {"unit": gu.unit_id, "models": models, "loss_line": said}


func _indices() -> Array:
	return _unit.get_alive_models().map(func(m: ModelInstance) -> int: return _unit.models.find(m))


func test_first_loss_before_forming_keeps_the_starting_files(timeout := 60000) -> void:
	await _check_first_loss(true)


func test_first_loss_after_forming_keeps_the_starting_files(timeout := 60000) -> void:
	await _check_first_loss(false)


func _check_first_loss(early: bool) -> void:
	await _deploy(early)
	if not early:
		var start := _capture(_unit)
		await CoreActivation.land_step(_main, null, [_loss(_unit, start, [0])], start, {})
	var tray := _reg.tray as RegimentTray
	assert_int(_reg.wounds_taken).is_equal(1)
	assert_int(_reg.frontage).is_equal(5)
	assert_int(tray.frontage).is_equal(5)
	assert_int(tray.start_models).is_equal(10)
	assert_int(tray._start_models).is_equal(10)
	assert_array(_indices()).is_equal(range(1, 10))
	# A picked file can leave a gap. The next warrior must still lead the first rank.
	var first: Vector3 = _unit.models[1].node.position
	var depth := float(_unit.unit_properties.get("base_depth_mm", 25)) * 0.001
	assert_float(first.z).is_equal_approx(depth * 0.5, 0.00001)
	for m in _unit.get_alive_models():
		var at: Vector3 = m.node.position
		assert_bool(at.z > first.z + 0.00001 or (is_equal_approx(at.z, first.z) and at.x < first.x)).is_false()


## A spell picked the first warrior before the deployment animation finished.
## The two weapons resolve together, after pile-in. The original defence left
## one Stomp wound and two Royal Scythe kills, the second run left two of each.
func test_mixed_melee_after_early_pick(timeout := 60000) -> void:
	await _mixed_melee(3)


func test_mixed_melee_with_a_second_failed_save(timeout := 60000) -> void:
	await _mixed_melee(4)


func _mixed_melee(losses: int) -> void:
	await _deploy(true)
	assert_array(_indices()).is_equal(range(1, 10))
	assert_int(_reg.wounds_taken).is_equal(1)
	var start := _capture(_unit)
	var spots := [Vector3(-0.028796, 0, -0.03116), Vector3(-0.021902, 0, 0.000575),
		Vector3(0.008613, 0, 0.016838), Vector3(0.038376, 0, 0.006067),
		Vector3(-0.076872, 0, 0.019066), Vector3(-0.049833, 0, 0.035831),
		Vector3(-0.051807, 0, -0.003698), Vector3(-0.015909, 0, 0.036655),
		Vector3(0.03075, 0, 0.039122)]
	var steps := [{"unit": _unit.unit_id, "moved_to": spots, "models": []}]
	var done := {}
	await CoreActivation.land_step(_main, null, steps, start, done)
	assert_bool(_unit.is_fatigued).is_false()
	var left := 9 - losses
	steps.append(_loss(_unit, start, range(left, 9)))
	await CoreActivation.land_step(_main, null, steps, start, done)
	await CoreActivation.land_step(_main, null, steps, start, done)
	assert_array(_indices()).is_equal(range(1, left + 1))
	assert_int(_reg.wounds_taken).is_equal(1 + losses)
	var delta := [{"unit": _unit.unit_id, "alive": left, "unknown": true,
		"shaken": false, "fatigued": true, "positions": spots.slice(0, left)}]
	CoreActivation._charge_landing = true
	CoreActivation.land_delta(_main, delta, start, done)
	CoreActivation.land_delta(_main, delta, start, done)
	CoreActivation._charge_landing = false
	assert_bool(done.has("unknown")).is_false()
	assert_bool(_unit.is_fatigued).is_true()
	for i in left:
		assert_float(start[i].model.node.global_position.distance_to(spots[i])).is_less(0.00001)
	var next := _capture(_unit)
	await CoreActivation.land_step(_main, null, [_loss(_unit, next, [left - 1])], next, {})
	assert_array(_indices()).is_equal(range(1, left))


func test_missing_casualty_still_blocks_the_final_move(timeout := 60000) -> void:
	await _deploy()
	var start := _capture(_unit)
	var done := {}
	var delta := [{"unit": _unit.unit_id, "alive": 9, "unknown": true,
		"shaken": false, "fatigued": true, "positions": []}]
	await assert_error(func() -> void: CoreActivation.land_delta(_main, delta, start, done)) \
		.is_push_error("CoreActivation.land_delta: %s moved and lost models the steps did not land" % _unit.get_name())
	assert_bool(done.has("unknown")).is_true()
	assert_bool(_unit.is_fatigued).is_false()
	assert_int(_reg.wounds_taken).is_zero()


func test_casualties_do_not_move_surviving_slots(timeout := 60000) -> void:
	await _deploy()
	var start := _capture(_unit)
	var spots := start.map(func(e: Dictionary) -> Vector3: return e.at + Vector3(0.1, 0, 0))
	var steps := [{"unit": _unit.unit_id, "moved_to": spots, "models": []}]
	var done := {}
	await CoreActivation.land_step(_main, null, steps, start, done)
	var placed := _capture(_unit)
	for slots in [[], [9], [2], [6, 7, 8]]:
		steps.append(_loss(_unit, start, slots))
		await CoreActivation.land_step(_main, null, steps, start, done)
		for e in placed:
			if e.model.is_alive:
				assert_float(e.model.node.global_position.distance_to(e.at)).is_less(0.00001)
	assert_array(_indices()).is_equal([0, 1, 3, 4, 5])
	var next := _capture(_unit)
	await CoreActivation.land_step(_main, null, [_loss(_unit, next, [4])], next, {})
	assert_array(_indices()).is_equal([0, 1, 3, 4])
	for e in placed:
		if e.model.is_alive:
			assert_float(e.model.node.global_position.distance_to(e.at)).is_less(0.00001)


func test_dangerous_terrain_counts_dead_models_once(timeout := 60000) -> void:
	await _deploy()
	var old_net: Node = _main.network_manager
	var net := LogPeer.new()
	_main.network_manager = net
	var lines := []
	_main.battle_log.entry_added.connect(func(e: Dictionary) -> void: lines.append(e.text))
	assert_bool(SkirmishTable.next_dice(_main, [1, 1, 0, 0, 0, 0, 0, 0, 0, 0])).is_true()
	var r := await CoreActivation.run_dangerous(_main, _unit, 10)
	assert_str(str(r.get("step"))).is_equal("done")
	assert_int(_reg.wounds_taken).is_equal(2)
	assert_int(_unit.get_alive_count()).is_equal(8)
	var losses := lines.filter(func(s: String) -> bool: return s.contains(" loses "))
	assert_array(losses).override_failure_message(str(lines)).is_equal(["Saurian Warriors loses 2 models (8/10)"])
	var start := _capture(_unit)
	var done := {}
	var step := [_loss(_unit, start, [7], false)]
	await CoreActivation.land_step(_main, null, step, start, done)
	await CoreActivation.land_step(_main, null, step, start, done)
	assert_int(lines.count("Saurian Warriors loses a model (7/10)")).is_equal(1)
	await CoreActivation.land_step(_main, null, [_loss(_unit, _capture(_unit), [6])], _capture(_unit), {})
	assert_int(lines.filter(func(s: String) -> bool: return s.contains(" loses ")).size()).is_equal(2)

	_main.network_manager = old_net
	assert_array(net.lines).is_equal(losses + ["Saurian Warriors loses a model (7/10)"])
	net.free()


class LogPeer:
	extends "res://scripts/network_manager.gd"
	var lines := []
	var poses := 0

	func is_multiplayer_active() -> bool:
		return true

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func _remote_call(method: String, args: Array, _target_peer: int = 0) -> void:
		if method == "sync_regiment_pose":
			poses += 1
			sync_regiment_pose.callv(args)
		if method == "sync_log_event" and str(args[1]).contains(" loses "):
			sync_log_event.callv(args)

	func _init() -> void:
		remote_log_event_received.connect(func(_cat, line, _ai, _detail): lines.append(line))


func _hurt_hero(hero: GameUnit, at: Vector3, left: int) -> Dictionary:
	return {"unit": hero.unit_id, "loss_line": false,
		"models": [{"at": at, "slot": 0, "wounds_left": left, "dead": left == 0}]}


func test_partial_wound_is_not_a_casualty_and_a_dead_hero_is_named(timeout := 60000) -> void:
	await _deploy(false, true)
	var hero: GameUnit = _unit.get_attached_heroes()[0]
	var start := _capture(hero)
	var lines := []
	_main.battle_log.entry_added.connect(func(e: Dictionary) -> void: lines.append(e.text))
	var steps := [_hurt_hero(hero, start[0].at, 2)]
	var done := {}
	await CoreActivation.land_step(_main, null, steps, start, done)
	assert_int(hero.models[0].wounds_current).is_equal(2)
	assert_bool(lines.any(func(s: String) -> bool: return s.contains("loses") or s.contains("destroyed"))).is_false()
	steps.append(_hurt_hero(hero, start[0].at, 0))
	await CoreActivation.land_step(_main, null, steps, start, done)
	await CoreActivation.land_step(_main, null, steps, start, done)
	assert_int(lines.count("Gecko Champion destroyed")).override_failure_message(str(lines)).is_equal(1)


func test_last_rank_falls_after_moving_and_leaves_a_wounded_hero(timeout := 60000) -> void:
	await _deploy(false, true)
	var hero: GameUnit = _unit.get_attached_heroes()[0]
	var host := _capture(_unit)
	var start := host + _capture(hero)
	var offset := Vector3(0, 0, 0.0762)
	var spots := host.map(func(e: Dictionary) -> Vector3: return e.at + offset)
	var target: Vector3 = start.back().at + offset
	var steps := [{"unit": _unit.unit_id, "moved_to": spots, "models": []},
		{"unit": hero.unit_id, "moved_to": [target], "models": []},
		_loss(_unit, host, range(host.size()), false), _hurt_hero(hero, target, 2)]
	var done := {}
	await CoreActivation.land_step(_main, _unit, steps, start, done)
	_check_hero(hero, target)
	var delta := [{"unit": _unit.unit_id, "alive": 0, "unknown": true,
		"shaken": false, "fatigued": false, "positions": []},
		{"unit": hero.unit_id, "alive": 1, "unknown": false,
		"shaken": false, "fatigued": false, "positions": [target]}]
	CoreActivation.land_delta(_main, delta, start, done)
	_check_hero(hero, target)


func _check_hero(hero: GameUnit, target: Vector3) -> void:
	assert_int(_unit.get_alive_count()).is_zero()
	assert_int(_reg.wounds_taken).is_equal(10)
	assert_int(hero.get_alive_count()).is_equal(1)
	assert_int(hero.models[0].wounds_current).is_equal(2)
	assert_bool(_am.regiments.has(hero.unit_id)).is_false()
	assert_bool(hero.models[0].node.has_meta(RegimentTray.MEMBER_META)).is_false()
	assert_object(hero.models[0].node.get_parent()).is_equal(_main.object_manager)
	assert_float(hero.models[0].node.global_position.distance_to(target)).is_less(0.00001)


func test_turn_then_land_with_front_hero(timeout := 90000) -> void:
	await _paired_landing(25, true)


func test_turn_then_land_with_side_hero(timeout := 90000) -> void:
	await _paired_landing(60, true)


func test_push_without_pose_with_front_hero(timeout := 90000) -> void:
	await _paired_landing(25, false)


func test_push_without_pose_with_side_hero(timeout := 90000) -> void:
	await _paired_landing(60, false)


## Replay the core's host then Hero packets. Only the turning host has a pose.
## Check both tables before the final delta can hide a misplaced tray.
func _paired_landing(hero_mm: int, turn: bool) -> void:
	AiActRecorder.rules_epoch = 214
	await _deploy(false, true, hero_mm)
	var hero: GameUnit = _unit.get_attached_heroes()[0]
	_am.apply_regiment_wounds(_reg, 4)
	assert_int(_unit.get_alive_models().size()).is_equal(6)
	var tray := _reg.tray as RegimentTray
	var rider: Node3D = hero.models[0].node
	assert_object(rider.get_parent()).is_same(tray)
	assert_int(tray.frontage).is_equal(5)
	assert_bool(absf(rider.position.x) > 0.0625).is_equal(hero_mm == 60)
	var pose := tray.core_pose()
	var centre := tray.global_position
	var shift := Vector3(0.03, 0, 0.04)
	var yaw := PI * 0.5 if turn else 0.0
	pose.unit = _unit.unit_id
	pose.anchor = centre + shift + (pose.anchor - centre).rotated(Vector3.UP, yaw)
	pose.facing += yaw
	var steps := []
	for gu: GameUnit in [_unit, hero]:
		var positions := []
		for model: ModelInstance in gu.get_alive_models():
			positions.append(centre + shift + (model.node.global_position - centre).rotated(Vector3.UP, yaw))
		var packet := {"unit": gu.unit_id, "moved_to": positions, "models": []}
		if turn and gu == _unit:
			packet.pose = pose
		steps.append(packet)
	var peer := await _load_copy(_main.save_manager.serialize_game_state())
	var initial := tray.core_pose()
	initial.unit = _unit.unit_id
	_check_pose(peer, initial)
	assert_object(peer.game_units[hero.unit_id].models[0].node.get_parent()).is_same(peer.regiments[_unit.unit_id].tray)
	var net := LogPeer.new()
	auto_free(net)
	net.army_manager = peer
	var sc: SoloController = _main.solo_controller
	var old_net := sc.network_manager
	sc.network_manager = net
	await CoreActivation.land_step(_main, _unit, steps, _capture(_unit) + _capture(hero), {})
	sc.network_manager = old_net
	for army: OPRArmyManager in [_am, peer]:
		var actual: Dictionary = army.regiments[_unit.unit_id].tray.core_pose()
		_check_pose(army, pose)
		assert_int(actual.frontage).is_equal(pose.frontage)
		assert_int(actual.start_models).is_equal(pose.start_models)
		for packet in steps:
			var alive: Array = army.game_units[packet.unit].get_alive_models()
			assert_int(alive.size()).is_equal(packet.moved_to.size())
			for i in alive.size():
				assert_vector(alive[i].node.global_position).is_equal_approx(packet.moved_to[i], Vector3.ONE * 0.00001)


## The defender turns to face a stationary charger. Capture the reliable packet
## before the final delta or the next attack can conceal a missed pivot.
func test_defender_turn_survives_replay_save_and_next_shot(timeout := 90000) -> void:
	var geckos: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://test/fixtures/regiment_geckos.json"))
	geckos.units.pop_front()  # only the blowpipe regiment
	var guard := await _drop_block(geckos, 1, Vector3(-0.15, 0, 0))
	var attacker := await _drop_block(JSON.parse_string(FileAccess.get_file_as_string(LIST)), 2, Vector3(0.15, 0, 0))
	SoloHarness.start(_main, [2], 1)
	_am.game_phase = OPRArmyManager.GamePhase.PLAYING
	_am.current_round = 2
	SoloHarness.instant(_main)
	var sc: SoloController = _main.solo_controller
	var reg: Regiment = _am.regiments[guard.unit_id]
	var tray := reg.tray as RegimentTray
	var centre := tray.global_position
	var facing: Vector3 = (attacker.models[2].node.global_position - centre).normalized()
	facing.y = 0.0
	facing = facing.normalized()
	var yaw := atan2(facing.x, facing.z)
	var pose := {"unit": guard.unit_id, "anchor": centre + facing * tray.front_edge_offset(guard), "facing": yaw}
	var start := _capture(guard) + _capture(attacker)
	var positions := guard.models.map(func(m: ModelInstance) -> Vector3:
		return centre + m.node.position.rotated(Vector3.UP, yaw))
	var peer := await _load_copy(_main.save_manager.serialize_game_state())
	var net := LogPeer.new()
	auto_free(net)
	net.army_manager = peer
	var old_net := sc.network_manager
	sc.network_manager = net
	var steps := [{"unit": guard.unit_id, "moved_to": positions, "models": [], "pose": pose}]
	var done := {}
	await CoreActivation.land_step(_main, attacker, steps, start, done)
	await CoreActivation.land_step(_main, attacker, steps, start, done)
	_check_pose(_am, pose)
	_check_pose(peer, pose)
	CoreActivation.land_delta(_main, [{"unit": guard.unit_id, "alive": guard.models.size(),
		"unknown": false, "shaken": false, "positions": positions, "pose": pose}], start, done)
	sc.network_manager = old_net
	assert_int(net.poses).is_equal(1)
	for e in start:
		if e.model.unit == attacker:
			assert_vector(e.model.node.global_position).is_equal_approx(e.at, Vector3.ONE * 0.00001)
	var expected := _digest(_am)
	assert_str(_digest(peer)).is_equal(expected)
	for original in [guard, attacker]:
		var restored: GameUnit = peer.game_units[original.unit_id]
		assert_str(restored.source_data.selection_id).is_equal(original.source_data.selection_id)
		for i in original.models.size():
			var at: Vector3 = original.models[i].node.global_position
			assert_vector(restored.models[i].node.global_position).is_equal_approx(at, Vector3.ONE * 0.00001)
	var path := "user://_test_regiment_pivot.nml"
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	assert_int(await _main.save_manager.load_game(path)).is_equal(OK)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	guard = _am.game_units[guard.unit_id]
	attacker = _am.game_units[attacker.unit_id]
	_check_pose(_am, pose)
	assert_str(_digest(_am)).is_equal(expected)
	SoloHarness.start(_main, [2], 1)
	_am.game_phase = OPRArmyManager.GamePhase.PLAYING
	_am.current_round = 2
	SoloHarness.instant(_main)
	assert_bool(await _main.core_activation_start(guard)).is_true()
	assert_bool(CoreActivation.shoot_verdict(_main, guard, attacker).ok).is_true()
	assert_bool(await CoreActivation.human_shoot(_main, guard, attacker, Callable(), true)).is_true()


func _drop_block(data: Dictionary, player: int, centre: Vector3) -> GameUnit:
	var army := _am.api_client.build_army_offline(data)
	army.player_id = player
	_am.armies[player] = army
	await _am.spawn_army(army)
	var unit: GameUnit = _am.unit_to_game_unit[army.units[0]]
	var member: Node3D = unit.models[2].node
	var tray: Node3D = _am.regiments[unit.unit_id].tray
	var at := centre + member.global_position - tray.global_position
	await _drag(member, at)
	return unit


func _load_copy(state: Dictionary) -> OPRArmyManager:
	var copy := OPRArmyManager.new()
	var save := SaveManager.new()
	var objects := ObjectManager.new()
	for n in [copy, save, objects]:
		add_child(n)
		auto_free(n)
	copy.object_manager = objects
	save.army_manager = copy
	save.object_manager = objects
	save._deserialize_game_units(state.game_units)
	await save._deserialize_objects(state.objects)
	save._restore_hero_attachments_after_load()
	save._restore_regiments_after_load()
	return copy


func _digest(army: OPRArmyManager) -> String:
	var sc := SoloController.new()
	sc.army_manager = army
	var digest := sc.state_digest()
	sc.free()
	return digest


func _check_pose(army: OPRArmyManager, expected: Dictionary) -> void:
	var tray: RegimentTray = army.regiments[expected.unit].tray
	var actual := tray.core_pose()
	assert_float(absf(angle_difference(actual.facing, expected.facing))).is_less(0.0001)
	assert_vector(actual.anchor).is_equal_approx(expected.anchor, Vector3.ONE * 0.00001)


func test_final_delta_turns_stationary_block_with_unchanged_positions(timeout := 60000) -> void:
	await _deploy()
	var start := _capture(_unit)
	var tray := _reg.tray as RegimentTray
	var pose := {"unit": _unit.unit_id, "facing": tray.global_rotation.y + PI,
		"anchor": tray.global_position - tray.facing_dir() * tray.front_edge_offset(_unit)}
	var places := start.map(func(e): return e.at)
	CoreActivation.land_delta(_main, [{"unit": _unit.unit_id, "alive": 10, "unknown": false,
		"shaken": false, "positions": places, "pose": pose}], start, {})
	_check_pose(_am, pose)


func test_harassing_turn_after_a_shot_on_both_tables(timeout := 90000) -> void:
	AiActRecorder.rules_epoch = 214
	await _drop_block(JSON.parse_string(FileAccess.get_file_as_string(LIST)), 1, Vector3(0.15, 0, 0.12))
	var data := FileAccess.get_file_as_string("res://test/fixtures/regiment_dark_shooters.json")
	var shooter := await _drop_block(JSON.parse_string(data), 2, Vector3(-0.15, 0, -0.05))
	SoloHarness.start(_main, [2], 1)
	_am.game_phase = OPRArmyManager.GamePhase.PLAYING
	_am.current_round = 2
	SoloHarness.instant(_main)
	var sc: SoloController = _main.solo_controller
	var core: Object = sc._core_node_ready()
	var h := CoreActivation.capture_sc(sc)
	var result: Dictionary = core.hit_and_run(h, shooter.unit_id, true, true)
	core.release(h)
	assert_bool(result.get("moved", false)).is_true()
	if not result.get("moved", false):
		return
	var ps: Array = result.units[shooter.unit_id]
	var tray: RegimentTray = _am.regiments[shooter.unit_id].tray
	var rank: Vector3 = shooter.models[4].node.global_position - shooter.models[0].node.global_position
	var yaw := rank.signed_angle_to(ps[4] - ps[0], Vector3.UP)
	assert_float(absf(yaw)).is_greater(0.01)
	var expected := tray.core_pose()
	expected.unit = shooter.unit_id
	expected.facing += yaw
	var centre: Vector3 = ps[2]
	centre.y = tray.global_position.y
	expected.anchor = centre + tray.facing_dir().rotated(Vector3.UP, yaw) * tray.front_edge_offset(shooter)
	assert_bool(result.has("pose")).is_true()
	var peer := await _load_copy(_main.save_manager.serialize_game_state())
	var net := LogPeer.new()
	auto_free(net)
	net.army_manager = peer
	var old_net := sc.network_manager
	sc.network_manager = net
	var moved := CoreActivation.hit_and_run(sc, shooter, true, true)
	sc.network_manager = old_net
	assert_bool(moved).is_true()
	for army: OPRArmyManager in [_am, peer]:
		_check_pose(army, expected)
		var alive: Array = army.game_units[shooter.unit_id].get_alive_models()
		for i in ps.size():
			assert_vector(alive[i].node.global_position).is_equal_approx(ps[i], Vector3.ONE * 0.00001)
