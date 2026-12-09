extends GdUnitTestSuite
## GEN-20 (lead ruling 28.11.): on a generated board the table takes a mission's fixed markers from the core's one
## placement, which moves every marker off the board's solid cells, keeping the layout point-symmetric. Ruin town
## seed 0 puts a quarter centre (-12, -6) in a house. Red before: the table used the catalog's GDScript copy and laid
## the marker in the house.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.table.setup_table(Vector2(4, 4))


func after_test() -> void:
	var look: Variant = _main.get("_board_look")
	if is_instance_valid(look):
		(look as Node).queue_free()
		await get_tree().process_frame
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The board cells a point touches (inside or on an edge), 48 in board of 3 in cells centred on the table.
func _touched(p: Vector2) -> Array:
	var out := []
	for cz in range(maxi(ceili((p.y + 24.0) / 3.0) - 1, 0), mini(floori((p.y + 24.0) / 3.0), 15) + 1):
		for cx in range(maxi(ceili((p.x + 24.0) / 3.0) - 1, 0), mini(floori((p.x + 24.0) / 3.0), 15) + 1):
			out.append(cz * 16 + cx)
	return out


@warning_ignore('unused_parameter')
func test_fixed_markers_stand_off_the_houses(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var record := GeneratedBoard.resolve("ruined_town", 0)
	assert_int(int(record.get("seed", -1))).is_equal(0)
	assert_bool(_main.apply_generated_board(record)).is_true()
	var solid: Array = AiActRecorder.tiers_of_board(_main.generated_board()).get("solid_cells", [])
	var style := DeploymentCatalog.get_style("front_line", Vector2(48, 48))
	var moved := 0
	for id: String in ["seize_ground", "breakthrough", "king_of_the_hill"]:
		var mission := MissionCatalog.get_mission(id)
		var mk: Dictionary = mission.get("markers", {})
		var plain := Array((ClassDB.instantiate("NmlCore") as Object).call("mission_marker_positions",   # no board: the plain placement
			str(mk.get("placement", "alternate")), float(mk.get("edge_in", 12.0)), JSON.stringify(style), 48.0, 48.0, "{}"))
		var got: Array = _main.call("mission_markers", mission, style) if _main.has_method("mission_markers") else plain
		assert_int(got.size()).is_equal(plain.size())
		for k in got.size():
			var p: Vector2 = got[k]
			moved += int(p != plain[k])
			for cell: int in _touched(p):
				assert_bool(solid.has(cell)).override_failure_message("%s marker %s stands in solid cell %d" % [id, p, cell]).is_false()
			if id != "king_of_the_hill":
				assert_vector(p).is_equal(-(got[got.size() - 1 - k] as Vector2))
	assert_int(moved).override_failure_message("seed 0 moved no marker: the fixture proves nothing").is_greater(0)
