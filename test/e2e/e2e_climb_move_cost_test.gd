extends GdUnitTestSuite
## E2E — climbing counts toward the distance moved (#5099).
## Real human drag/move path (scenes/main.tscn, ObjectManager drag, MovementRangeController drawn ring,
## HUD distance_label + on-table _drag_label, MoveTrails/MoveLedger, and CoreActivation/NmlCore check_move)
## across hand-built terrain heights, a Deepworks platform edge (ladder), and a ruin-town ledge.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const LEDGE_STOP_IN := 0.05
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
		"faction_folder": "robot_legions", "rules": []}

var _main: Node
var _root_before: Array
var _enforce_before: bool
var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_main = scene_runner(Boot.MAIN_SCENE).scene()
	await Boot.settle(get_tree(), 6)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main, true)
	_enforce_before = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true


func after_test() -> void:
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch_before
	GraphicsSettings.enforce_movement_limit = _enforce_before
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null


func _screen(wx: float, wz: float) -> Vector2:
	return _main.get_viewport().get_camera_3d().unproject_position(Vector3(wx, 0.0, wz))


func _unit(pid: int, uname: String, pos_in: Vector2, rules: Array = [], system := "gf") -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": uname, "models": 1,
		"x_in": pos_in.x, "game_system": system, "rules": rules}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	for i in u.models.size():
		var m := u.models[i] as ModelInstance
		m.node.global_position = Vector3(pos_in.x * INCH, 0.0, pos_in.y * INCH)
		m.node.add_to_group("miniature")
		m.node.set_meta("network_id", 800 + pid * 20 + i + randi() % 50)
		m.node.set_meta("model_instance", m)
		m.node.set_meta("opr_player_id", pid)
	return u


## Hand-built 2" step (SandboxTerrainProp with a 2" upper floor slab): its open western edge lies at
## exact `edge_x_in` spanning x in [edge_x_in, edge_x_in + 5.4"], z in [-1.25", +1.25"].
func _spawn_2in_step(edge_x_in: float) -> SandboxTerrainProp:
	var prop := SandboxTerrainProp.new()
	prop.configure("step_2in", ObjectManager.SandboxPropKind.RUIN, Vector2(9.0, 6.0), [0.0, 2.0])
	prop.rotation.y = PI
	prop.position = Vector3((edge_x_in + 0.9) * INCH, 0.0, -1.75 * INCH)
	_main.object_manager.add_child(prop)
	return prop


## Maximum outer radius (inches, minus base radius) of the drawn AdvanceRing mesh in direction `dir` (unit XZ).
func _drawn_advance_reach_in(model_node: Node3D, dir: Vector2) -> float:
	var mrc: MovementRangeController = _main.movement_range_controller
	var root: Node3D = mrc._active.get(model_node)
	assert_object(root).is_not_null()
	var ring := root.get_node_or_null("AdvanceRing") as MeshInstance3D
	assert_object(ring).is_not_null()
	var arrays := ring.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var d := dir.normalized()
	var best_proj := -INF
	var base_r := MovementRangeController.base_radius_for_props(mrc._props_of(model_node))
	for v in verts:
		var xz := Vector2(v.x, v.z)
		var r := xz.length()
		if r < 1e-6:
			continue
		if (xz / r).dot(d) >= 0.985:
			best_proj = maxf(best_proj, xz.dot(d))
	return (best_proj - base_r) / INCH


## Drag `node` along a sequence of world-inch waypoints and capture readout/position at each waypoint before drop.
func _drag_steps(node: Node3D, targets_in: Array, mode: int, drop := true) -> Array:
	var om: ObjectManager = _main.object_manager
	om.select_objects([node])
	om.set_movement_cap(mode)
	var start := Vector2(node.global_position.x, node.global_position.z)
	om._start_dragging(_screen(start.x, start.y))
	var snaps: Array = []
	for pt in targets_in:
		var t: Vector2 = pt as Vector2
		om._update_drag(_screen(t.x * INCH, t.y * INCH))
		snaps.append({
			"pos_in": Vector2(node.global_position.x / INCH, node.global_position.z / INCH),
			"y_in": (node.global_position.y - om.drag_lift_height) / INCH,
			"hud": _main.distance_label.text,
			"label": om._drag_label.text if om._drag_label != null else "",
		})
	if drop:
		om._stop_dragging()
		await _drop_landed(node)
	else:
		om._cancel_drag()
	return snaps


## The drop lowers the model onto its floor with a tween (`ObjectManager._stop_dragging`, 0.2 s): wait for that tween
## itself. A fixed 0.25 s timer read the model mid-descent whenever one slow frame let the timer fire before the tween
## stepped (seen on CI: 3.13" and 3.18" for a 3.0" floor; `--fixed-fps 7` reproduces it every run).
func _drop_landed(node: Node3D) -> void:
	var tw: Tween = node.get_meta("drop_tween") if node.has_meta("drop_tween") else null
	if tw != null and tw.is_valid() and tw.is_running():
		await tw.finished
	await get_tree().process_frame


## Find a level-0 -> level-1 (3" rise) ladder on `layout` that has flat level-0 ground behind `low` for
## lead-in testing too (`need_lead_4`: true requires the cell behind `low` to also be level 0 and non-solid).
## Returns {"edge_in": Vector2, "dir": Vector2, "low_in": Vector2, "high_in": Vector2} or {}.
func _find_ladder(layout: Dictionary, need_lead_4 := false) -> Dictionary:
	var nx := int(layout["nx"])
	var nz := int(layout["nz"])
	var cell := float(layout["cell_in"])
	var cells: Array = layout["cells"]
	for c in layout["connectors"]:
		var lo := int(c["low"])
		var hi := int(c["high"])
		if int(cells[lo]["level"]) != 0 or int(cells[hi]["level"]) != 1:
			continue
		var lx := lo % nx
		var lz := lo / nx
		var hx := hi % nx
		var hz := hi / nx
		var dx := hx - lx
		var dz := hz - lz
		if abs(dx) + abs(dz) != 1:
			continue
		if str(cells[lo].get("lot_kind", "")) in ["Roofed", "Tower"] or str(cells[hi].get("lot_kind", "")) in ["Roofed", "Tower"]:
			continue
		if need_lead_4:
			var bx := lx - dx
			var bz := lz - dz
			if bx < 0 or bx >= nx or bz < 0 or bz >= nz:
				continue
			var back := cells[bz * nx + bx] as Dictionary
			if int(back["level"]) != 0 or str(back.get("lot_kind", "")) in ["Roofed", "Tower"]:
				continue
		var centre := func(x: int, z: int) -> Vector2:
			return Vector2((float(x) + 0.5 - float(nx) * 0.5) * cell, (float(z) + 0.5 - float(nz) * 0.5) * cell)
		var lo_c: Vector2 = centre.call(lx, lz)
		var hi_c: Vector2 = centre.call(hx, hz)
		var dir := Vector2(float(dx), float(dz))
		var edge := (lo_c + hi_c) * 0.5
		return {"edge_in": edge, "dir": dir, "low_in": lo_c, "high_in": hi_c}
	return {}


## Direct check of the core end-of-move door for a straight move from `from_in` to `to_in` (Advance 6").
func _door_ok(unit: GameUnit, node: Node3D, from_in: Vector2, to_in: Vector2, y_in: float) -> bool:
	var saved := node.global_position
	node.global_position = Vector3(to_in.x * INCH, y_in * INCH, to_in.y * INCH)
	var nid := int(node.get_meta("network_id"))
	var path := PackedVector2Array([from_in * INCH, to_in * INCH])
	var r := CoreActivation.place(_main, unit, ObjectManager.MovementCap.ADVANCE, {nid: path})
	node.global_position = saved
	return bool(r.get("ok", false))


func test_hand_built_2in_step_after_3in_flat_leaves_1in_in_readout_range_and_door(timeout := 120000) -> void:
	# Pending epoch 164 enables hand-built sandbox slab ledges in the core move door as well.
	AiActRecorder.rules_epoch = 164
	_spawn_2in_step(3.0)
	await Boot.settle(get_tree(), 3)
	assert_float(_main.terrain_overlay.surface_y_at(Vector2(3.5 * INCH, 0.0)) / INCH).is_equal_approx(2.0, 0.05)
	assert_float(_main.terrain_overlay.surface_y_at(Vector2(2.5 * INCH, 0.0)) / INCH).is_equal_approx(0.0, 0.05)

	var u := _unit(1, "Climbers", Vector2(0.0, 0.0))
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()

	# 1. Drawn movement range pulls in to 4.0" toward the 2" step at x = 3" (3" flat + 2" climb + 1" remaining),
	# while staying 6.0" in open directions.
	_main.movement_range_controller.toggle([node])
	var reach_step := _drawn_advance_reach_in(node, Vector2(1.0, 0.0))
	var reach_open := _drawn_advance_reach_in(node, Vector2(-1.0, 0.0))
	assert_float(reach_step).override_failure_message("drawn range toward 2\" step at 3\" was %.2f\", expected 4.00\"" % reach_step) \
		.is_equal_approx(4.0, 0.08)
	assert_float(reach_open).override_failure_message("drawn range into open ground was %.2f\", expected 6.00\"" % reach_open) \
		.is_equal_approx(6.0, 0.08)

	# 2. Drag across the 2" step: at x = 3.5" HUD reads 5.5/6.0" (0.5" left); dragging to 5.5" trims to 4.0" (6.0/6.0").
	var snaps := await _drag_steps(node, [Vector2(3.5, 0.0), Vector2(5.5, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float((snaps[0]["pos_in"] as Vector2).x).is_equal_approx(3.5, 0.05)
	assert_str(str(snaps[0]["hud"])).override_failure_message("mid-climb HUD readout was '%s', expected '5.5/6.0\"'" % snaps[0]["hud"]) \
		.starts_with('5.5/6.0"')
	assert_str(str(snaps[0]["label"])).override_failure_message("mid-climb drag label was '%s'" % snaps[0]["label"]) \
		.starts_with('5.5"')
	assert_float((snaps[1]["pos_in"] as Vector2).x).override_failure_message("drag past 2\" step landed at %.2f\", expected 4.00\" (%s)" % [
		(snaps[1]["pos_in"] as Vector2).x, snaps[1]]).is_equal_approx(4.0, 0.05)
	assert_str(str(snaps[1]["hud"])).override_failure_message("capped HUD readout was '%s'" % snaps[1]["hud"]) \
		.starts_with('6.0/6.0"')
	# Drop landed cleanly on the 2" step at x = 4.0" and the end-of-move door accepted it.
	assert_float(node.global_position.x / INCH).is_equal_approx(4.0, 0.05)
	assert_float(node.global_position.y / INCH).is_equal_approx(2.0, 0.05)

	# 3. End-of-move door agrees: 4.0" (6.0" priced) is legal; 4.5" (6.5" priced) is refused.
	CoreActivation.reset_all(_main)
	node.global_position = Vector3(0.0, 0.0, 0.0)
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	assert_bool(_door_ok(u, node, Vector2(0.0, 0.0), Vector2(4.0, 0.0), 2.0)) \
		.override_failure_message("door refused legal 3\" flat + 2\" climb + 1\" move").is_true()
	assert_bool(_door_ok(u, node, Vector2(0.0, 0.0), Vector2(4.5, 0.0), 2.0)) \
		.override_failure_message("door accepted illegal 4.5\" flat + 2\" climb = 6.5\" on 6\" Advance").is_false()


func test_hand_built_4in_lead_in_stops_ledge_stop_in_short_of_step(timeout := 120000) -> void:
	AiActRecorder.rules_epoch = 164
	_spawn_2in_step(4.0)
	await Boot.settle(get_tree(), 3)

	var u := _unit(1, "ShortClimbers", Vector2(0.0, 0.0))
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()

	# Drawn movement range stops LEDGE_STOP_IN short of the step at 4.0" -> 3.95".
	_main.movement_range_controller.toggle([node])
	var reach_step := _drawn_advance_reach_in(node, Vector2(1.0, 0.0))
	assert_float(reach_step).override_failure_message("4\" lead-in drawn range was %.2f\", expected %.2f\"" % [
		reach_step, 4.0 - LEDGE_STOP_IN]).is_equal_approx(4.0 - LEDGE_STOP_IN, 0.08)

	# Drag straight toward x = 5.5" stops LEDGE_STOP_IN short of the 4.0" step (3.95") on the ground.
	var snaps := await _drag_steps(node, [Vector2(5.5, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	var stop_x := (snaps[0]["pos_in"] as Vector2).x
	assert_float(stop_x).override_failure_message("4\" lead-in stopped at %.3f\", expected %.2f\" (%s)" % [
		stop_x, 4.0 - LEDGE_STOP_IN, snaps[0]]).is_equal_approx(4.0 - LEDGE_STOP_IN, 0.05)
	# Stays on ground floor (ruin baseplate is ~0.16" thick), never climbs onto the 2" upper slab.
	assert_float(node.global_position.y / INCH).is_less(0.25)


func _assert_boardgen_climb(theme: String, seed_val: int) -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var layout: Dictionary = core.boardgen_layout_themed(seed_val, theme)
	var lad := _find_ladder(layout, true)
	assert_dict(lad).override_failure_message("no clean level 0->1 ladder on %s seed %d" % [theme, seed_val]).is_not_empty()
	SoloHarness.generated_board(_main, seed_val, theme)
	await Boot.settle(get_tree(), 3)

	var edge: Vector2 = lad["edge_in"]
	var dir: Vector2 = lad["dir"]
	# 2.0" flat lead-in + 3.0" ladder climb = 5.0" spent -> exactly 1.0" remains (stops 1.0" past edge = 3.0" total flat).
	var start_in := edge - dir * 2.0
	var mid_in := edge + dir * 0.5
	var past_in := edge + dir * 2.5
	var expect_in := edge + dir * 1.0

	var u := _unit(1, "BoardClimber_%s" % theme, start_in)
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()

	# Drawn movement range along `dir` reaches 3.0" (2.0" to ladder + 1.0" remaining after 3" climb).
	_main.movement_range_controller.toggle([node])
	var reach := _drawn_advance_reach_in(node, dir)
	assert_float(reach).override_failure_message("%s drawn range toward 3\" ladder at 2\" was %.2f\", expected 3.00\"" % [theme, reach]) \
		.is_equal_approx(3.0, 0.1)

	# Drag across the ladder: mid-point at +0.5" reads 5.5/6.0"; past trims to +1.0" (6.0/6.0").
	var snaps := await _drag_steps(node, [mid_in, past_in], ObjectManager.MovementCap.ADVANCE, true)
	assert_str(str(snaps[0]["hud"])).override_failure_message("%s mid-climb HUD was '%s', expected '5.5/6.0\"'" % [theme, snaps[0]["hud"]]) \
		.starts_with('5.5/6.0"')
	var dist_past := ((snaps[1]["pos_in"] as Vector2) - edge).dot(dir)
	assert_float(dist_past).override_failure_message("%s drag past 3\" ladder reached %.2f\" past edge, expected 1.00\" (%s)" % [
		theme, dist_past, snaps[1]]).is_equal_approx(1.0, 0.06)
	assert_str(str(snaps[1]["hud"])).starts_with('6.0/6.0"')
	assert_float(node.global_position.y / INCH).is_equal_approx(3.0, 0.05)

	# Door agrees at live epoch (145): +1.0" past edge (6.0" priced) ok; +1.5" past edge (6.5" priced) refused.
	CoreActivation.reset_all(_main)
	node.global_position = Vector3(start_in.x * INCH, 0.0, start_in.y * INCH)
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	assert_bool(_door_ok(u, node, start_in, expect_in, 3.0)) \
		.override_failure_message("%s door refused legal 2\" + 3\" climb + 1\" move" % theme).is_true()
	assert_bool(_door_ok(u, node, start_in, edge + dir * 1.5, 3.0)) \
		.override_failure_message("%s door accepted illegal 3.5\" flat + 3\" climb = 6.5\"" % theme).is_false()

	# 4.0" flat lead-in to the 3.0" ladder cannot pay 4 + 3 = 7 > 6: stops LEDGE_STOP_IN short of the ladder.
	CoreActivation.reset_all(_main)
	var far_start := edge - dir * 4.0
	node.global_position = Vector3(far_start.x * INCH, 0.0, far_start.y * INCH)
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var short_snaps := await _drag_steps(node, [edge + dir * 1.0], ObjectManager.MovementCap.ADVANCE, true)
	var lead_dist := ((short_snaps[0]["pos_in"] as Vector2) - far_start).dot(dir)
	assert_float(lead_dist).override_failure_message("%s 4\" lead-in stopped at %.3f\", expected %.2f\" (%s)" % [
		theme, lead_dist, 4.0 - LEDGE_STOP_IN, short_snaps[0]]).is_equal_approx(4.0 - LEDGE_STOP_IN, 0.06)
	# Stays on ground floor (ruin baseplate is ~0.16" thick), never climbs onto the 2" upper slab.
	assert_float(node.global_position.y / INCH).is_less(0.25)


func test_deepworks_platform_edge_counts_climb_in_readout_range_and_door(timeout := 120000) -> void:
	await _assert_boardgen_climb("deepworks", 7)


func test_ruin_town_ledge_counts_climb_in_readout_range_and_door(timeout := 120000) -> void:
	await _assert_boardgen_climb("ruintown", 7)


func test_two_pickup_and_free_play_count_climb_and_flying_ignores_it(timeout := 120000) -> void:
	_spawn_2in_step(3.0)
	await Boot.settle(get_tree(), 3)

	# AI-seat unit dragged by hand runs in free-play mode (no open core session): pickup 1 climbs 2" after 3.2" flat
	# (5.2" total spent) -> ledger must record 5.2", pickup 2 only gets 0.8" remaining (stops at x = 4.0"),
	# and toggling MovementRangeController on top shows 0.8" remaining.
	var fp := _unit(2, "FreeClimber", Vector2(0.0, 0.0))
	var fnode: Node3D = (fp.models[0] as ModelInstance).node
	var p1 := await _drag_steps(fnode, [Vector2(3.2, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_str(str(p1[0]["hud"])).override_failure_message("free-play pickup 1 HUD was '%s', expected '5.2/6.0\"'" % p1[0]["hud"]) \
		.starts_with('5.2/6.0"')
	var spent: float = _main.move_trails.ledger.travel_inches(2, fp.unit_id, int(fnode.get_meta("network_id")))
	assert_float(spent).override_failure_message("ledger recorded %.2f\" after 3.2\" flat + 2\" climb, expected 5.20\"" % spent) \
		.is_equal_approx(5.2, 0.06)
	_main.movement_range_controller.toggle([fnode])
	var rem_reach := _drawn_advance_reach_in(fnode, Vector2(1.0, 0.0))
	assert_float(rem_reach).override_failure_message("post-climb drawn range was %.2f\", expected 0.80\"" % rem_reach) \
		.is_equal_approx(0.8, 0.08)
	var p2 := await _drag_steps(fnode, [Vector2(6.0, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float((p2[0]["pos_in"] as Vector2).x).override_failure_message("free-play pickup 2 landed at %.2f\", expected 4.00\" (%s)" % [
		(p2[0]["pos_in"] as Vector2).x, p2[0]]).is_equal_approx(4.0, 0.06)
	assert_str(str(p2[0]["hud"])).starts_with('6.0/6.0"')

	# Control: a Flying unit ignores climb cost (moves full 6.0" flat, drawn range stays 6.0").
	var fl := _unit(1, "Flyer", Vector2(0.0, 0.0), ["Flying"])
	var fl_node: Node3D = (fl.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, fl)).is_true()
	_main.movement_range_controller.toggle([fl_node])
	assert_float(_drawn_advance_reach_in(fl_node, Vector2(1.0, 0.0))).is_equal_approx(6.0, 0.08)
	var fl_snaps := await _drag_steps(fl_node, [Vector2(6.0, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float((fl_snaps[0]["pos_in"] as Vector2).x).is_equal_approx(6.0, 0.06)
	assert_str(str(fl_snaps[0]["hud"])).starts_with('6.0/6.0"')


func test_hand_built_slab_door_is_unchanged_below_epoch_164(timeout := 120000) -> void:
	AiActRecorder.rules_epoch = 163
	_spawn_2in_step(3.0)
	await Boot.settle(get_tree(), 3)
	var u := _unit(1, "LegacyClimbers", Vector2(0.0, 0.0))
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	# Below pending epoch 164, the core move door keeps its existing walls-and-ladders ledge set (byte-identical replay).
	assert_bool(_door_ok(u, node, Vector2(0.0, 0.0), Vector2(4.5, 0.0), 2.0)).is_true()

