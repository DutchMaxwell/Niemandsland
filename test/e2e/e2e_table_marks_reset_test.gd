extends GdUnitTestSuite
## E2E — a replaced table leaves none of the old table's session marks behind, while a rejoin to the
## same table keeps them.
##
## THE DEFECT. Pinned rulers (emptied today only by K / Shift+K), battlefield stains (blood and oil)
## and their fires, and the fire-light budget (`_fire_lights_used`) outlived a save load and Clear
## Table: the old table's marks stayed on the new one. None of them is stored in a save, so every
## path that replaces the table can drop them together. A rejoin sends the same table again and must
## keep them; a first join from an own table replaces it and must drop them.
##
## Real: the booted main.tscn, its real save manager, the replaced-table facade (Clear Table, the
## host's loaded table, a rejoin, a first join), the real pinned rulers and battlefield stains.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const SAVE := "user://e2e_table_marks_reset.nml"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _old_preset: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_old_preset = GraphicsSettings.current_preset


func after_test() -> void:
	GraphicsSettings.current_preset = _old_preset
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _pin_a_ruler() -> void:
	_main.pinned_rulers.add_ruler(1, 1, Vector3(0.0, 0.02, 0.0), Vector3(0.3, 0.02, 0.0), 12.0, false)


func _stain_nodes() -> int:
	var n := 0
	for c in _main.battlefield_stains.get_children():
		if c is HazardsLibrary:
			continue
		n += 1
	return n


func _fires() -> Array:
	var out: Array = []
	for c in _main.battlefield_stains.get_children():
		if c is FireProp:
			out.append(c)
	return out


func _fires_with_a_light() -> int:
	var n := 0
	for f in _fires():
		for c in (f as Node).get_children():
			if c is OmniLight3D:
				n += 1
				break
	return n


## One pinned ruler, one blood stain and one burning vehicle (oil + fires); returns the fire count.
func _marks() -> int:
	_pin_a_ruler()
	_main.battlefield_stains.add_stain(Vector3(0.1, 0.0, 0.1), 0.02, false, 3)
	_main.battlefield_stains.add_stain(Vector3(-0.1, 0.0, 0.1), 0.03, true, 7)
	assert_int(_main.pinned_rulers.ruler_count()).override_failure_message("fixture: the ruler was not pinned").is_equal(1)
	assert_int(_stain_nodes()).override_failure_message("fixture: the stains were not placed").is_greater(0)
	var fires := _fires().size()
	assert_int(fires).override_failure_message("fixture: the vehicle left no fire").is_greater(0)
	return fires


func _assert_clean(when: String) -> void:
	assert_int(_main.pinned_rulers.ruler_count()) \
		.override_failure_message("%s kept the old table's pinned ruler(s)" % when).is_equal(0)
	assert_int(_stain_nodes()) \
		.override_failure_message("%s kept %d old stain/fire node(s)" % [when, _stain_nodes()]).is_equal(0)
	assert_array(_fires()).override_failure_message("%s kept the old table's fires" % when).is_empty()


func test_a_load_clears_the_old_tables_marks(timeout := 120000) -> void:
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	_marks()
	# Burn the whole fire-light budget of the LOW tier (4 lights) so the reset is observable.
	GraphicsSettings.current_preset = GraphicsSettings.QualityPreset.LOW
	for i in 6:
		_main.battlefield_stains.add_stain(Vector3(0.2 + 0.01 * i, 0.0, -0.2), 0.03, true, 20 + i)
	assert_int(_fires_with_a_light()).override_failure_message("fixture: no fire received a light").is_equal(4)

	assert_int(await _main.save_manager.load_game(SAVE)).is_equal(OK)
	await E2EBoot.settle(get_tree())
	_assert_clean("a load")

	# The next fire gets a light again: the budget went back with the stains.
	_main.battlefield_stains.add_stain(Vector3(0.0, 0.0, 0.0), 0.03, true, 9)
	assert_int(_fires_with_a_light()) \
		.override_failure_message("the fire-light budget did not return on load").is_greater(0)


func test_clear_table_clears_the_old_tables_marks(timeout := 120000) -> void:
	_marks()
	await ReplacedTable.clear_table(_main)
	await E2EBoot.settle(get_tree())
	_assert_clean("Clear Table")


func test_the_guest_clears_its_marks_when_the_hosts_loaded_table_arrives(timeout := 120000) -> void:
	_marks()
	await ReplacedTable.receive_table(_main, true)   # table_replaced = true: the host's load
	await E2EBoot.settle(get_tree())
	_assert_clean("the host's loaded table arriving")


func test_a_rejoining_guest_keeps_its_marks_on_the_same_table(timeout := 120000) -> void:
	_marks()
	# Burn the whole fire-light budget of the LOW tier (4 lights) so a reset would be observable.
	GraphicsSettings.current_preset = GraphicsSettings.QualityPreset.LOW
	for i in 6:
		_main.battlefield_stains.add_stain(Vector3(0.2 + 0.01 * i, 0.0, -0.2), 0.03, true, 20 + i)
	var stains := _stain_nodes()
	var fires := _fires().size()
	var lit := _fires_with_a_light()
	assert_int(lit).override_failure_message("fixture: no fire received a light").is_equal(4)

	await ReplacedTable.receive_table(_main, false)   # table_replaced absent: the same table again
	await E2EBoot.settle(get_tree())
	assert_int(_main.pinned_rulers.ruler_count()) \
		.override_failure_message("a rejoin dropped the pinned ruler").is_equal(1)
	assert_int(_stain_nodes()).override_failure_message("a rejoin dropped stain/fire nodes").is_equal(stains)
	assert_int(_fires().size()).override_failure_message("a rejoin dropped fires").is_equal(fires)
	assert_int(_fires_with_a_light()).override_failure_message("a rejoin changed the lit fires").is_equal(lit)

	# The light budget is unchanged: with LOW's 4 lights already spent, one more burning vehicle gets none.
	_main.battlefield_stains.add_stain(Vector3(0.0, 0.0, 0.0), 0.03, true, 9)
	assert_int(_fires_with_a_light()) \
		.override_failure_message("a rejoin reset the fire-light budget").is_equal(lit)


func test_a_first_join_from_an_own_table_clears_its_marks(timeout := 120000) -> void:
	_marks()
	await ReplacedTable.join_from_own_table(_main)
	await E2EBoot.settle(get_tree())
	_assert_clean("a first join from an own table")
