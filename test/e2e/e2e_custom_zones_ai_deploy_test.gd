extends GdUnitTestSuite
## Custom deployment zones on a skirmish table: the zones a player draws in the layout editor are where NACHTMAHR deploys.
## Real: the main scene, the solo seat, a 4 x 4 ft table, the zones drawn through the editor's own buttons (Custom Zones,
## Start Drawing, a click per corner, Confirm), NACHTMAHR winning the roll-off (it deploys first), the AI's placement.
## The zones are the ones of the maintainer's Firefight game (18.12.): player 1 at the near right, player 2 at the far left.
## Red before: the AI deployed in the 12" strip at its table edge, wherever the drawn zone was.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const TRAY := Vector3(5.0, 0.0, 0.0)
## The editor frame of a 4 x 4 ft table: a 72" square grid (24 cells) with the 48" table in its middle (12" to 60").
const P1_ZONE := [Vector2(12, 39), Vector2(18, 39), Vector2(21, 42), Vector2(24, 42), Vector2(33, 42), Vector2(33, 45),
	Vector2(36, 45), Vector2(36, 60), Vector2(12, 60)]
const P2_ZONE := [Vector2(60, 12), Vector2(36, 12), Vector2(36, 27), Vector2(39, 27), Vector2(39, 30), Vector2(48, 30),
	Vector2(51, 30), Vector2(54, 33), Vector2(60, 33)]

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)
	SoloHarness.instant(_main)


func after_test() -> void:
	SoloController.mission_reset("end", {})
	MissionCatalog.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, uname: String, models: int, sys: String) -> GameUnit:
	var spots: Array = []
	for i in models:
		spots.append(TRAY + Vector3(0.05 * i, 0.0, 0.0))
	var u := E2EBoot.make_unit(_main, pid, uname, spots)
	var opr := OPRApiClient.OPRUnit.new()
	opr.cost = 100
	u.source_type = "opr"
	u.source_data = opr
	u.unit_properties["game_system"] = sys
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## Draws both zones in the table's layout editor the way a player does: Custom Zones, Start Drawing, one click per
## corner (the editor's click handler, in its own inch frame), Confirm after each player's zone.
func _draw_zones() -> void:
	var editor: Control = _main.map_layout_editor
	editor._on_deployment_type_selected(2)
	editor._custom_zone_start_btn.pressed.emit()
	for corner: Vector2 in P1_ZONE:
		editor._handle_custom_zone_click(corner)
	editor._custom_zone_confirm_btn.pressed.emit()
	for corner: Vector2 in P2_ZONE:
		editor._handle_custom_zone_click(corner)
	editor._custom_zone_confirm_btn.pressed.emit()
	await _runner.simulate_frames(2)
	assert_bool(editor.custom_zone_editing).override_failure_message("the zones are still being drawn").is_false()


## The drawn zone of `player` on the table, world XZ metres.
func _zone_xz(player: int) -> PackedVector2Array:
	var data: Dictionary = _main.map_layout_editor.get_custom_zone_data()
	var out := PackedVector2Array()
	for v: Vector3 in data["player%d_world" % player]:
		out.append(Vector2(v.x, v.z))
	return out


func test_firefight_ai_deploys_inside_its_drawn_zone(timeout := 180000) -> void:
	await _ai_deploys_inside_its_drawn_zone("gff")


func test_aof_skirmish_ai_deploys_inside_its_drawn_zone(timeout := 180000) -> void:
	await _ai_deploys_inside_its_drawn_zone("aofs")


## `sys` (a 4 x 4 ft skirmish system) on its 4 x 4 ft table: every NACHTMAHR model it deploys stands in its drawn zone.
func _ai_deploys_inside_its_drawn_zone(sys: String) -> void:
	SkirmishTable.set_table_feet(_main, Vector2(4, 4))
	_main.map_layout_editor.set_game_system(sys, "")
	await _runner.simulate_frames(2)
	assert_vector(_main.map_layout_editor.table_size_feet).is_equal(Vector2(4, 4))
	# The editor's table is the 48 x 48 in table: 16 x 16 cells of 3 in, from 12 in to 60 in of its 72 in grid.
	var cells: Rect2i = _main.map_layout_editor._get_valid_cell_range()
	assert_object(cells).override_failure_message("%s: the editor's table is %s cells" % [sys, cells]) \
		.is_equal(Rect2i(4, 4, 16, 16))
	await _draw_zones()
	var ai := [_unit(2, "Grunts", 3, sys), _unit(2, "Veteran", 1, sys)]
	_unit(1, "Pathfinders", 1, sys)
	_main.set(&"_solo_deploy_fsm", {"phase": "side", "winner_is_ai": true, "human_turn": false,
		"human_out": false, "objectives": [], "blocked_normal": Callable(), "blocked_flying": Callable(),
		"seed": 5, "w": 4.0 * 12.0 * INCH, "d": 4.0 * 12.0 * INCH, "human_placed": {}, "outcome": []})
	# The roll-off's own continuation when NACHTMAHR wins (main.gd `_solo_deploy_roll_off`): it keeps the other zone.
	await _main.call(&"_solo_deploy_begin_side", not bool(_main.call(&"_solo_human_zone_is_neg_z")))
	await _runner.simulate_frames(4)
	var zone := _zone_xz(2)
	var placed := 0
	for u: GameUnit in ai:
		for m in u.models:
			var p: Vector3 = (m as ModelInstance).node.global_position
			if p.distance_to(TRAY) < 0.3:
				continue   # still on the tray (not deployed yet)
			placed += 1
			assert_bool(Geometry2D.is_point_in_polygon(Vector2(p.x, p.z), zone)) \
				.override_failure_message("%s: %s stands at (%.1f, %.1f) in, outside its drawn zone" % [
					sys, u.get_name(), p.x / INCH, p.z / INCH]).is_true()
	assert_int(placed).override_failure_message("%s: NACHTMAHR deployed nothing" % sys).is_greater(0)
