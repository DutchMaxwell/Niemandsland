extends GdUnitTestSuite
## E2E — climbing counts toward the distance moved (#5099).
## Real human drag/move path (scenes/main.tscn, ObjectManager drag, MovementRangeController drawn ring,
## HUD distance_label + on-table _drag_label, MoveTrails/MoveLedger, and CoreActivation/NmlCore check_move)
## across hand-built terrain heights, a Deepworks platform edge (ladder), and a ruin-town ledge.

const DropLanding := preload("res://test/support/drop_landing.gd")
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
var _next_net_id := 800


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
	_next_net_id = 800


func after_test() -> void:
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch_before
	GraphicsSettings.enforce_movement_limit = _enforce_before
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null


func _screen(wx: float, wz: float) -> Vector2:
	return _main.get_viewport().get_camera_3d().unproject_position(Vector3(wx, 0.0, wz))


func _unit(pid: int, uname: String, pos_in: Vector2, rules: Array = [], system := "gf", models := 1) -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": uname, "models": models,
		"x_in": pos_in.x, "game_system": system, "rules": rules}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	for i in u.models.size():
		var m := u.models[i] as ModelInstance
		m.node.global_position = Vector3(pos_in.x * INCH, 0.0, pos_in.y * INCH)
		m.node.add_to_group("miniature")
		m.node.set_meta("network_id", _next_net_id)
		_next_net_id += 1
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


## Drag `node` along a sequence of world-inch waypoints and capture readout/position at each waypoint before drop. `hand`: who goes along.
func _drag_steps(node: Node3D, targets_in: Array, mode: int, drop := true, hand: Array = []) -> Array:
	var om: ObjectManager = _main.object_manager
	om.select_objects([node] + hand.filter(func(n: Node3D) -> bool: return n != node))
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
		await DropLanding.landed(get_tree(), [node])
	else:
		om._cancel_drag()
	return snaps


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

	# Drawn movement range ends LEDGE_STOP_IN before the step at 4.0" -> 3.95", though the figure can just climb it
	# (4" flat + 2" climb = 6" Advance).
	_main.movement_range_controller.toggle([node])
	var reach_step := _drawn_advance_reach_in(node, Vector2(1.0, 0.0))
	assert_float(reach_step).override_failure_message("4\" lead-in drawn range was %.2f\", expected %.2f\"" % [
		reach_step, 4.0 - LEDGE_STOP_IN]).is_equal_approx(4.0 - LEDGE_STOP_IN, 0.08)

	# Drag straight toward x = 5.5": without the old 0.01" drop slack the core keeps the longest legal beginning just short
	# of the step, 3.996" on the ground floor (the ruin baseplate is ~0.16" thick).
	var before_log: int = _main.battle_log.size()
	var snaps := await _drag_steps(node, [Vector2(5.5, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	var stop_x := (snaps[0]["pos_in"] as Vector2).x
	assert_float(stop_x).override_failure_message("4\" lead-in stopped at %.3f\", expected 3.996\" (%s)" % [
		stop_x, snaps[0]]).is_equal_approx(3.996, 0.01)
	assert_float((snaps[0]["y_in"] as float)).override_failure_message("%s" % [snaps[0]]).is_equal_approx(0.16, 0.05)
	assert_float(node.global_position.x / INCH).override_failure_message("%s" % [snaps]).is_equal_approx(stop_x, 0.01)
	assert_float(node.global_position.y / INCH).is_equal_approx(0.16, 0.05)
	for entry: Dictionary in _main.battle_log.entries().slice(before_log):
		assert_str(str(entry["text"])).override_failure_message("%s" % [entry]).not_contains("allowance is")

	# The door accepts exactly the end the hand kept: 3.996" flat + 2" climb is within the 6" Advance.
	CoreActivation.reset_all(_main)
	node.global_position = Vector3.ZERO
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	assert_bool(_door_ok(u, node, Vector2(0.0, 0.0), Vector2(stop_x, 0.0), 2.0)) \
		.override_failure_message("door refused the kept end %.6f\" + 2\" climb" % stop_x).is_true()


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


## Two figures go together and the ledge lies on the way of one of them. That one pays its climb, so both stop where it has nothing left,
## whichever of the two is held. The ruler shows the climb, the drop takes the place and the ledger holds the same two walks.
func test_the_figure_that_climbs_holds_the_whole_hand(held: String, walked_in: float, test_parameters := [
		["climber", 0.0], ["the other", 0.0], ["climber", 0.8], ["the other", 0.8]]) -> void:
	AiActRecorder.rules_epoch = 164
	_spawn_2in_step(3.0)
	await Boot.settle(get_tree(), 3)
	var u := _unit(1, "Pair", Vector2(0.0, 0.0), [], "gf", 2)
	var climber: Node3D = u.models[0].node
	var other: Node3D = u.models[1].node
	other.global_position = Vector3(0.0, 0.0, -1.8 * INCH)   # beside the ledge, in coherency
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	if walked_in > 0.0:   # the one without a ledge has gone back and forth: it has less left, and still enough
		await _drag_steps(other, [Vector2(-walked_in, -1.8)], ObjectManager.MovementCap.ADVANCE)
		await _drag_steps(other, [Vector2(0.0, -1.8)], ObjectManager.MovementCap.ADVANCE)
	var first := climber if held == "climber" else other
	var from := Vector2(first.global_position.x, first.global_position.z) / INCH
	var snaps := await _drag_steps(first, [from + Vector2(2.0, 0.0), from + Vector2(5.5, 0.0)], ObjectManager.MovementCap.ADVANCE, true, [climber, other])
	for node: Node3D in [climber, other]:
		assert_float(node.global_position.x / INCH).override_failure_message("held by %s, %s stands at %.2f\": %s" % [held,
			"the climber" if node == climber else "the other", node.global_position.x / INCH, snaps]).is_equal_approx(4.0, 0.06)
	assert_float(climber.global_position.y / INCH).is_equal_approx(2.0, 0.05)
	assert_str(str(snaps[1]["label"])).override_failure_message("%s" % [snaps]).contains("incl. 2.0\" climb")
	assert_str(str(snaps[1]["hud"])).override_failure_message("%s" % [snaps]).starts_with('6.0/6.0"')
	assert_str(str(_main.distance_label.text)).override_failure_message("release readout was '%s', held by %s: %s" % [
		_main.distance_label.text, held, snaps]).is_equal('6.0"')


## The ruler and the release judge the same sparse path: an Aircraft drawn through a 0.05" bend (simplified away)
## reaches its 4" end instead of stopping short of the straight-flight check.
func test_aircraft_bent_drag_and_release_agree_on_the_sparse_path() -> void:
	AiActRecorder.rules_epoch = 248
	var u := _unit(1, "Plane", Vector2(0.0, 0.0), ["Aircraft"])
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var before_log: int = _main.battle_log.size()
	await _drag_steps(node, [Vector2(2.0, 0.05), Vector2(4.0, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float(node.global_position.x / INCH).override_failure_message("aircraft end x: %s" % [node.global_position]).is_equal_approx(4.0, 0.08)
	assert_float(node.global_position.z / INCH).override_failure_message("aircraft end z: %s" % [node.global_position]).is_equal_approx(0.0, 0.08)
	for entry: Dictionary in _main.battle_log.entries().slice(before_log):
		assert_str(str(entry["text"])).override_failure_message("%s" % [entry]).not_contains("straight line")


## Walking back along the painted core-priced path refunds the inches (the raw points stay the painted path).
func test_walking_back_refunds_inches_on_the_core_path() -> void:
	AiActRecorder.rules_epoch = 164
	_spawn_2in_step(3.0)
	await Boot.settle(get_tree(), 3)
	var u := _unit(1, "Walker", Vector2(-3.0, 0.0))
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var om: ObjectManager = _main.object_manager
	om.select_objects([node])
	om.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var from := Vector2(node.global_position.x, node.global_position.z)
	var at := func(x_in: float) -> Vector2:
		return _main.get_viewport().get_camera_3d().unproject_position(Vector3(from.x + x_in * INCH, 0.0, from.y))
	om._start_dragging(at.call(0.0))
	om._update_drag(at.call(3.0))
	assert_float((node.global_position.x - from.x) / INCH).override_failure_message("out: %s" % [node.global_position]).is_equal_approx(3.0, 0.08)
	om._update_drag(at.call(1.0))
	assert_float((node.global_position.x - from.x) / INCH).override_failure_message("back: %s" % [node.global_position]).is_equal_approx(1.0, 0.08)
	om._cancel_drag()


## The earlier flown legs are priced by the same walk: 4 + 2 + 1 shows this drag's own inches and what it has left.
func test_aircraft_second_and_third_drags_keep_their_own_price() -> void:
	AiActRecorder.rules_epoch = 248
	var u := _unit(1, "Plane", Vector2(0.0, 0.0), ["Aircraft"])
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var a := await _drag_steps(node, [Vector2(4.0, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float(node.global_position.x / INCH).override_failure_message("first leg: %s" % [a]).is_equal_approx(4.0, 0.06)
	assert_str(str(a[0]["hud"])).override_failure_message("first leg HUD: %s" % [a]).starts_with('4.0/36.0"')
	var b := await _drag_steps(node, [Vector2(6.0, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float(node.global_position.x / INCH).override_failure_message("second leg: %s" % [b]).is_equal_approx(6.0, 0.06)
	assert_str(str(b[0]["hud"])).override_failure_message("second leg HUD: %s" % [b]).starts_with('2.0/32.0"')
	var c := await _drag_steps(node, [Vector2(7.0, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float(node.global_position.x / INCH).override_failure_message("third leg: %s" % [c]).is_equal_approx(7.0, 0.06)
	assert_str(str(c[0]["hud"])).override_failure_message("third leg HUD: %s" % [c]).starts_with('1.0/30.0"')


## A drop inside a gap and the climb out in the same Advance: the ruler shows 0" moved of the 0.75" left,
## not the clipped 0 of 0.5.
func test_gap_split_shows_what_is_left_after_the_refund() -> void:
	AiActRecorder.rules_epoch = 248
	var u := _unit(1, "GapSplitter", Vector2(-4.5, 1.5), [], "gff")
	u.unit_properties["base_size_round"] = 25
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	# The core's T1137-1165 board: a 2" low gap between 2" tiers, 6 x 2 cells of 3".
	var tiers := {"nx": 6, "nz": 2, "cell_in": 3.0, "ladders": [], "stairs": [],
		"level_in": [2.0, 2.0, 0.0, 2.0, 2.0, 2.0, 2.0, 2.0, 0.0, 2.0, 2.0, 2.0]}
	var line := {"cells": [], "sandbox": [], "walls": [], "tiers": tiers,
		"cell_params": {"table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0,
			"grid_size_inches": 3.0, "inches_to_meters": INCH}}
	assert_bool(_main.solo_controller._core_node_ready().set_terrain(line)).is_true()
	var a := await _drag_steps(node, [Vector2(-1.0, 1.5)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float((a[0]["pos_in"] as Vector2).x).override_failure_message("drop in gap: %s" % [a]).is_equal_approx(-1.0, 0.08)
	var b := await _drag_steps(node, [Vector2(0.75, 1.5)], ObjectManager.MovementCap.ADVANCE, false)
	assert_float((b[0]["pos_in"] as Vector2).x).override_failure_message("climb out: %s" % [b]).is_equal_approx(0.75, 0.08)
	assert_str(str(b[0]["hud"])).override_failure_message("ruler after the gap: %s" % [b]).starts_with('0.0/0.8"')
	assert_str(str(b[0]["label"])).override_failure_message("ruler step: %s" % [b]).starts_with('0.0"')


## A 2" GF ruin slab drop is paid once (2" flat + 2" fall = 4"); the next 1" on level ground is 1 of the 2" left.
## The old ledge sum already prices this slab at epoch 164; only core T1722-1742 exercises the ladderless tier fault.
func test_cliff_drop_prior_is_not_charged_again_on_the_next_drag() -> void:
	AiActRecorder.rules_epoch = 164
	_spawn_2in_step(3.0)
	await Boot.settle(get_tree(), 3)
	var u := _unit(1, "Dropper", Vector2(4.0, 0.0))
	var node: Node3D = (u.models[0] as ModelInstance).node
	node.global_position.y = 2.0 * INCH
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var a := await _drag_steps(node, [Vector2(2.0, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float((a[0]["pos_in"] as Vector2).x).override_failure_message("cliff drop: %s" % [a]).is_equal_approx(2.0, 0.06)
	assert_float((a[0]["y_in"] as float)).override_failure_message("cliff drop y: %s" % [a]).is_equal_approx(0.16, 0.05)
	assert_str(str(a[0]["hud"])).override_failure_message("cliff drop HUD: %s" % [a]).starts_with('4.0/6.0"')
	var b := await _drag_steps(node, [Vector2(1.0, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float(node.global_position.x / INCH).override_failure_message("level inch: %s" % [b]).is_equal_approx(1.0, 0.06)
	assert_str(str(b[0]["hud"])).override_failure_message("level inch HUD: %s" % [b]).starts_with('1.0/2.0"')


## Mixed hand in Difficult terrain: the flat walker already spent 2.5" and the forest caps its Rush at 6" in all, while the
## climber pays the 2" climb and still has room (3.5" + 2" = 5.5"); the forest stops the hand at 3.5", both models agree.
func test_mixed_hand_in_difficult_terrain_reaches_three_and_a_half_inches() -> void:
	AiActRecorder.rules_epoch = 164
	_spawn_2in_step(3.0)
	await Boot.settle(get_tree(), 3)
	var u := _unit(1, "Mixed", Vector2(0.0, 0.0), [], "gf", 2)
	var climber: Node3D = u.models[0].node
	var walker: Node3D = u.models[1].node
	walker.global_position = Vector3(0.0, 0.0, -1.8 * INCH)
	var o: Node3D = _main.terrain_overlay
	for x: float in [0.0, 3.0]:
		o.grid_cells[o.world_to_cell(Vector3(x * INCH, 0.0, -1.5 * INCH))] = TerrainRules.TerrainType.FOREST
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	await _drag_steps(walker, [Vector2(-1.25, -1.8)], ObjectManager.MovementCap.RUSH)
	await _drag_steps(walker, [Vector2(0.0, -1.8)], ObjectManager.MovementCap.RUSH)
	var snaps := await _drag_steps(walker, [Vector2(1.5, -1.8), Vector2(5.5, -1.8)], ObjectManager.MovementCap.RUSH, true, [walker, climber])
	for node: Node3D in [walker, climber]:
		assert_float(node.global_position.x / INCH).override_failure_message(
			"the mixed hand stands at %.2f\": %s" % [node.global_position.x / INCH, snaps]).is_equal_approx(3.5, 0.06)
	assert_float(climber.global_position.y / INCH).is_equal_approx(2.0, 0.05)


## The release branch without a head appends its final BEFORE simplifying, like the ruler: the Aircraft's tiny last
## leg keeps the bend out of both, so the released model stands where the ruler accepted it.
func test_aircraft_release_keeps_the_same_simplified_path_as_the_ruler() -> void:
	AiActRecorder.rules_epoch = 248
	var u := _unit(1, "Plane", Vector2(0.0, 0.0), ["Aircraft"])
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	await _drag_steps(node, [Vector2(2.0, 0.0), Vector2(2.15, 0.05)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float(node.global_position.x / INCH).override_failure_message(
		"aircraft end: %s" % [node.global_position]).is_equal_approx(2.15, 0.02)
	assert_float(node.global_position.z / INCH).override_failure_message(
		"aircraft end: %s" % [node.global_position]).is_equal_approx(0.05, 0.02)


## When the core accepts the whole asked line, nothing is cut: the raw three-point line ends at 0.26", not early
## on the longer raw path.
func test_an_accepted_simplified_stroke_reaches_its_end() -> void:
	AiActRecorder.rules_epoch = 248
	var u := _unit(1, "Walker", Vector2(0.0, 0.0))
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	await _drag_steps(node, [Vector2(0.20, 0.075), Vector2(0.26, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float(node.global_position.x / INCH).override_failure_message(
		"stroke end: %s" % [node.global_position]).is_equal_approx(0.26, 0.01)
	assert_float(node.global_position.z / INCH).override_failure_message(
		"stroke end: %s" % [node.global_position]).is_equal_approx(0.0, 0.01)


## A push-out belongs only to the model that was pushed: A is pushed sideways 0.3", B's trail and next price stay straight.
func test_a_pushed_anchor_does_not_bend_the_others_trail_or_price() -> void:
	AiActRecorder.rules_epoch = 164
	var u := _unit(1, "Pair", Vector2(0.0, 0.0), [], "gf", 2)
	var a: Node3D = u.models[0].node
	var b: Node3D = u.models[1].node
	b.global_position = Vector3(-1.8 * INCH, 0.0, 0.0)
	var stand := _unit(1, "Stand", Vector2(3.0, 0.96))
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	await _drag_steps(a, [Vector2(3.0, 0.0)], ObjectManager.MovementCap.ADVANCE, true, [a, b])
	var a_z := a.global_position.z / INCH
	assert_float(absf(a_z)).override_failure_message("A was pushed sideways: %s (stand at %s)" % [a.global_position, stand.models[0].node.global_position]).is_equal_approx(0.3, 0.05)
	assert_float(b.global_position.x / INCH).override_failure_message("B straight x: %s" % [b.global_position]).is_equal_approx(1.2, 0.03)
	assert_float(b.global_position.z / INCH).override_failure_message("B straight z: %s" % [b.global_position]).is_equal_approx(0.0, 0.03)
	var b_id := int(b.get_meta("network_id"))
	var b_entry: Dictionary = {}
	for e: Dictionary in _main.move_trails.ledger.entries:
		if int(e["model"]) == b_id:
			b_entry = e
	assert_bool(b_entry.is_empty()).override_failure_message("no ledger entry for B").is_false()
	assert_float(float(b_entry["inches"])).override_failure_message("B trail inches: %s" % [b_entry]).is_equal_approx(3.0, 0.05)
	for p: Vector2 in b_entry["points"]:
		assert_float(p.y / INCH).override_failure_message("B trail bent: %s" % [b_entry]).is_equal_approx(0.0, 0.05)
	var b_snaps := await _drag_steps(b, [Vector2(2.2, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_str(str(b_snaps[0]["hud"])).override_failure_message("B drag price: %s" % [b_snaps]).starts_with('1.0/3.0"')
	assert_str(_main.distance_label.text).override_failure_message("B release price: %s" % [_main.distance_label.text]).is_equal('1.0"')


## A partial cut keeps the corner and the exact cut tip: the committed core line is not simplified again at
## release, so a 6" Advance around a 2.7 mm last leg reads spent instead of leaving about 0.10" on the next pickup.
func test_a_partially_cut_stroke_keeps_its_corner_and_exact_tip() -> void:
	AiActRecorder.rules_epoch = 248
	var u := _unit(1, "Walker", Vector2(0.0, 0.0))
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	await _drag_steps(node, [Vector2(5.90, 0.0), Vector2(5.90, 1.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float(node.global_position.x / INCH).override_failure_message("cut tip x: %s" % [node.global_position]).is_equal_approx(5.90, 0.02)
	assert_float(node.global_position.z / INCH).override_failure_message("cut tip z: %s" % [node.global_position]).is_equal_approx(0.107, 0.02)
	var nid := int(node.get_meta("network_id"))
	var entry: Dictionary = {}
	for e: Dictionary in _main.move_trails.ledger.entries:
		if int(e["model"]) == nid:
			entry = e
	assert_bool(entry.is_empty()).override_failure_message("no ledger entry for the walker").is_false()
	assert_float(float(entry["inches"])).override_failure_message("cut trail inches: %s" % [entry]).is_equal_approx(6.007, 0.02)
	var pts: PackedVector2Array = entry["points"]
	assert_int(pts.size()).override_failure_message("cut trail points: %s" % [entry]).is_greater_equal(3)
	var snaps := await _drag_steps(node, [Vector2(5.91, 0.107)], ObjectManager.MovementCap.ADVANCE, false)
	assert_str(str(snaps[0]["hud"])).override_failure_message("next price after cut: %s" % [snaps]).starts_with('6.0/6.0"')


## The pushed follower keeps the anchor's exact tip before the push-out, even when the anchor's last motion was
## shorter than the 5 mm sample step: its trail and next pickup read the full 3.30", not a diagonal 3.185".
func test_a_pushed_follower_keeps_the_anchor_tip_before_the_push() -> void:
	AiActRecorder.rules_epoch = 164
	var u := _unit(1, "Pair", Vector2(0.0, 0.0), [], "gf", 2)
	var a: Node3D = u.models[0].node
	var b: Node3D = u.models[1].node
	b.global_position = Vector3(-1.8 * INCH, 0.0, 0.0)
	var stand := _unit(1, "Stand", Vector2(3.0, 0.96))
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	await _drag_steps(b, [Vector2(1.05, 0.0), Vector2(1.20, 0.0)], ObjectManager.MovementCap.ADVANCE, true, [a, b])
	assert_float(absf(a.global_position.z / INCH)).override_failure_message("A was pushed sideways: %s (stand at %s)" % [a.global_position, stand.models[0].node.global_position]).is_equal_approx(0.3, 0.05)
	assert_float(b.global_position.x / INCH).override_failure_message("B straight x: %s" % [b.global_position]).is_equal_approx(1.2, 0.03)
	var a_id := int(a.get_meta("network_id"))
	var a_entry: Dictionary = {}
	for e: Dictionary in _main.move_trails.ledger.entries:
		if int(e["model"]) == a_id:
			a_entry = e
	assert_bool(a_entry.is_empty()).override_failure_message("no ledger entry for A").is_false()
	assert_float(float(a_entry["inches"])).override_failure_message("A trail inches: %s" % [a_entry]).is_equal_approx(3.30, 0.02)
	var snaps := await _drag_steps(a, [Vector2(3.01, -0.3)], ObjectManager.MovementCap.ADVANCE, false)
	assert_str(str(snaps[0]["hud"])).override_failure_message("A next price: %s" % [snaps]).starts_with('3.3/6.0"')


## The pushed anchor itself keeps its own exact tip before the push-out when its last motion was shorter than the
## 5 mm sample step: its trail and next pickup read 3.30", not a diagonal 3.185".
func test_a_pushed_anchor_keeps_its_last_tip_before_the_push() -> void:
	AiActRecorder.rules_epoch = 164
	var u := _unit(1, "Walker", Vector2(0.0, 0.0))
	var a: Node3D = (u.models[0] as ModelInstance).node
	var stand := _unit(1, "Stand", Vector2(3.0, 0.96))
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	await _drag_steps(a, [Vector2(2.85, 0.0), Vector2(3.0, 0.0)], ObjectManager.MovementCap.ADVANCE, true)
	assert_float(absf(a.global_position.z / INCH)).override_failure_message("A was pushed sideways: %s (stand at %s)" % [a.global_position, stand.models[0].node.global_position]).is_equal_approx(0.3, 0.05)
	var a_id := int(a.get_meta("network_id"))
	var a_entry: Dictionary = {}
	for e: Dictionary in _main.move_trails.ledger.entries:
		if int(e["model"]) == a_id:
			a_entry = e
	assert_bool(a_entry.is_empty()).override_failure_message("no ledger entry for A").is_false()
	assert_float(float(a_entry["inches"])).override_failure_message("A trail inches: %s" % [a_entry]).is_equal_approx(3.30, 0.02)
	var snaps := await _drag_steps(a, [Vector2(3.01, -0.3)], ObjectManager.MovementCap.ADVANCE, false)
	assert_str(str(snaps[0]["hud"])).override_failure_message("A next price: %s" % [snaps]).starts_with('3.3/6.0"')


func test_hand_built_slab_door_is_unchanged_below_epoch_164(timeout := 120000) -> void:
	AiActRecorder.rules_epoch = 163
	_spawn_2in_step(3.0)
	await Boot.settle(get_tree(), 3)
	var u := _unit(1, "LegacyClimbers", Vector2(0.0, 0.0))
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	# Below pending epoch 164, the core move door keeps its existing walls-and-ladders ledge set (byte-identical replay).
	assert_bool(_door_ok(u, node, Vector2(0.0, 0.0), Vector2(4.5, 0.0), 2.0)).is_true()

