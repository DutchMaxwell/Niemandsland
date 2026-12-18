extends GdUnitTestSuite
## E2E: the solid pieces of a generated board block movement and deployment (maintainer desktop test of 2026-12-18:
## on a Tiefwerk board a unit was moved through tanks, and three player units ended deployment on ground they may
## not stand on). GF Core Rules v3.6.1, Terrain: a unit may not move through or stand in impassable terrain; the
## board generator marks a Deepworks tank cluster and a crane foot as solid (`boardgen::landmarks::solid_cells`: "the
## cells no walker may enter"), and an intact house or tower of a ruined town alike.
## Real: scenes/main.tscn, the generated board of the maintainer's seed, ObjectManager's drag with its drop, the
## CoreActivation door, and the guided deployment's ✓ for the human side.

const DropLanding := preload("res://test/support/drop_landing.gd")
const Boot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const INCH := 0.0254
## The maintainer's board seed (Tiefwerk; its generator-version-2 digest b8a92b35492e218e, the board he played).
const TIEFWERK_SEED := 972487912
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
		"faction_folder": "robot_legions", "rules": []}

var _main: Node
var _deploy: RollOffFacade
var _root_before: Array
var _enforce_before: bool


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_main = scene_runner(Boot.MAIN_SCENE).scene()
	await Boot.settle(get_tree(), 6)
	_deploy = RollOffFacade.new(_main)
	SoloHarness.table_size(_main, Vector2(4, 4))   # the game's own table-size path: the overlay takes the size too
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
	GraphicsSettings.enforce_movement_limit = _enforce_before
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null


func _screen(wx: float, wz: float) -> Vector2:
	return _main.get_viewport().get_camera_3d().unproject_position(Vector3(wx, 0.0, wz))


func _unit(pid: int, uname: String, pos_in: Vector2) -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": uname, "models": 1, "x_in": pos_in.x}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	var m := u.models[0] as ModelInstance
	m.node.global_position = Vector3(pos_in.x * INCH, 0.0, pos_in.y * INCH)
	m.node.add_to_group("miniature")
	m.node.set_meta("network_id", 700 + pid * 20)
	m.node.set_meta("model_instance", m)
	m.node.set_meta("opr_player_id", pid)
	return u


## A straight crossing of one solid cell block of `layout`: level-0 open cells on both sides along x or z.
## {"from_in", "to_in", "near_in" (the block's near edge along dir), "dir", "kind"} or {}.
func _crossing(layout: Dictionary, solid: Dictionary) -> Dictionary:
	var nx := int(layout["nx"])
	var nz := int(layout["nz"])
	var cell := float(layout["cell_in"])
	var cells: Array = layout["cells"]
	var open := func(x: int, z: int) -> bool:
		if x < 0 or z < 0 or x >= nx or z >= nz or solid.has(z * nx + x):
			return false
		var c := cells[z * nx + x] as Dictionary
		return int(c["level"]) == 0 and str(c["lot_kind"]) not in ["Hazard", "Roofed", "Tower"]
	var centre := func(x: int, z: int) -> Vector2:
		return Vector2((float(x) + 0.5 - float(nx) * 0.5) * cell, (float(z) + 0.5 - float(nz) * 0.5) * cell)
	for i in solid.keys():
		var x := int(i) % nx
		var z := int(i) / nx
		for d: Vector2i in [Vector2i(1, 0), Vector2i(0, 1)]:
			if solid.has((z - d.y) * nx + (x - d.x)):
				continue   # start at the block's near side
			var far := Vector2i(x, z)
			while solid.has((far.y + d.y) * nx + far.x + d.x):
				far += d
			var a := Vector2i(x, z) - d
			var b := far + d
			if open.call(a.x, a.y) and open.call(b.x, b.y) and (far - Vector2i(x, z)).length() < 3.0:
				var from: Vector2 = centre.call(a.x, a.y)
				var dir := Vector2(d)
				return {"from_in": from, "to_in": centre.call(b.x, b.y), "dir": dir, "near_in": cell * 0.5, "kind": solid[i]}
	return {}


func _solid_of(layout: Dictionary) -> Dictionary:
	var out := {}
	for lm in layout["landmarks"]:
		if not bool(lm.get("solid", false)):
			continue
		for dz in int(lm["h"]):
			for dx in int(lm["w"]):
				out[(int(lm["z"]) + dz) * int(layout["nx"]) + int(lm["x"]) + dx] = str(lm["kind"])
	for i in (layout["cells"] as Array).size():
		if str(layout["cells"][i]["lot_kind"]) in ["Roofed", "Tower"]:
			out[i] = str(layout["cells"][i]["lot_kind"])
	return out


func _board(theme: String, seed_value: int) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var layout: Dictionary = core.boardgen_layout_themed(seed_value, theme)
	SoloHarness.generated_board(_main, seed_value, theme)
	await Boot.settle(get_tree(), 3)
	var params: Dictionary = AiActRecorder.terrain_line_of(_main.terrain_overlay)["cell_params"]
	assert_array(params["table_size_feet"]).override_failure_message("the core's board frame: %s" % [params]).is_equal([4.0, 4.0])
	return layout


func _assert_drag_stops(theme: String, seed_value: int) -> void:
	var layout := await _board(theme, seed_value)
	var cross := _crossing(layout, _solid_of(layout))
	assert_dict(cross).override_failure_message("no straight crossing of a solid piece on %s seed %d" % [theme, seed_value]) \
		.is_not_empty()
	var from: Vector2 = cross["from_in"]
	var dir: Vector2 = cross["dir"]
	var u := _unit(1, "Walker", from)
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var om: ObjectManager = _main.object_manager
	om.select_objects([node])
	om.set_movement_cap(ObjectManager.MovementCap.RUSH)
	om._start_dragging(_screen(from.x * INCH, from.y * INCH))
	var to: Vector2 = cross["to_in"]
	for k in range(1, 9):
		var p := from.lerp(to, float(k) / 8.0)
		om._update_drag(_screen(p.x * INCH, p.y * INCH))
	om._stop_dragging()
	await DropLanding.landed(get_tree(), [node])
	var went := (Vector2(node.global_position.x, node.global_position.z) / INCH - from).dot(dir)
	assert_float(went).override_failure_message("%s seed %d: a Rush dragged through the %s went %.2f\" past its start; the piece begins %.2f\" in (%s -> %s)" % [
		theme, seed_value, cross["kind"], went, cross["near_in"], from, to]).is_less(float(cross["near_in"]))


## The maintainer's Tiefwerk board: a drag across a tank cluster or a crane foot stops before it (or snaps back).
func test_a_drag_through_a_tiefwerk_solid_piece_is_stopped(timeout := 120000) -> void:
	await _assert_drag_stops("deepworks", TIEFWERK_SEED)


## The ruined town, checked the same way: an intact house or tower blocks the drag.
func test_a_drag_through_a_ruin_town_house_is_stopped(timeout := 120000) -> void:
	await _assert_drag_stops("ruintown", 7)


## Guided deployment: the human's ✓ does not take a unit standing in a tank (it says why and keeps the turn).
func test_a_deploy_on_a_tiefwerk_tank_is_refused_at_the_tick(timeout := 120000) -> void:
	var layout := await _board("deepworks", TIEFWERK_SEED)
	var solid := _solid_of(layout)
	var tank := -1
	for i in solid.keys():
		if str(solid[i]) == "TankCluster":
			tank = int(i)
			break
	assert_int(tank).override_failure_message("no tank on the board").is_not_equal(-1)
	var nx := int(layout["nx"])
	var at := Vector2((float(tank % nx) + 0.5 - float(nx) * 0.5) * 3.0, (float(tank / nx) + 0.5 - float(nx) * 0.5) * 3.0)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var u := _unit(1, "Squatter", at)
	_deploy.set_solo_fsm({"phase": "main", "human_turn": true, "human_placed": {}})
	await _deploy.human_done_one()
	assert_bool(bool((_deploy.solo_fsm().get("human_placed", {}) as Dictionary).has(u.unit_id))) \
		.override_failure_message("the ✓ took a unit standing in a tank at %s" % at).is_false()
	assert_str(_deploy.toast_text()).override_failure_message("no toast names the unit: '%s'" % _deploy.toast_text()).contains("Squatter")


## Guided deployment: a drop that would leave a model inside a solid piece goes back to where the drag began, with a
## battle-log line naming the unit (the ✓ would refuse the same placement).
func test_a_deploy_drop_into_a_tiefwerk_piece_goes_back(timeout := 120000) -> void:
	var layout := await _board("deepworks", TIEFWERK_SEED)
	var cross := _crossing(layout, _solid_of(layout))
	assert_bool(cross.is_empty()).override_failure_message("no straight crossing of a solid piece").is_false()
	var from: Vector2 = cross["from_in"]
	var into: Vector2 = from + (cross["dir"] as Vector2) * (float(cross["near_in"]) + 1.5)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_deploy.set_solo_fsm({"phase": "main", "human_turn": true, "human_placed": {}})
	var u := _unit(1, "Dropper", from)
	var node: Node3D = (u.models[0] as ModelInstance).node
	var log_n: int = _main.battle_log.entries().size()
	var om: ObjectManager = _main.object_manager
	om.select_objects([node])
	om._start_dragging(_screen(from.x * INCH, from.y * INCH))
	for k in range(1, 9):
		var p := from.lerp(into, float(k) / 8.0)
		om._update_drag(_screen(p.x * INCH, p.y * INCH))
	om._stop_dragging()
	await DropLanding.landed(get_tree(), [node])
	var now := Vector2(node.global_position.x, node.global_position.z) / INCH
	assert_float(now.distance_to(from)).override_failure_message("the drop into the %s at %s stood at %s, not back at %s" % [
		cross["kind"], into, now, from]).is_less(0.1)
	var lines: Array = _main.battle_log.entries().slice(log_n).map(func(e: Variant) -> String: return str(e))
	assert_bool(lines.any(func(t: String) -> bool: return t.contains("Dropper") and t.contains("impassable"))) \
		.override_failure_message("no battle-log line names the refused drop: %s" % [lines]).is_true()
