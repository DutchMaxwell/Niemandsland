extends GdUnitTestSuite
## MENU step 31 (spec of step 30): TableRevealGate names the hand-over's stages - Table, Battlemap, Terrain,
## Miniatures - from the table's own signals, feeds them to the menu's loading picture and reveals once.
## Stubs stand in for main, its table, its save manager and the model library. Red on main: no gate.

const GATE := "res://scripts/table_reveal_gate.gd"


class StubTable:
	extends Node
	signal table_resized(size_feet: Vector2)
	signal battlemap_settled(biome_name: String, applied: bool)
	var biome := "urban_ruins"


class StubSaves:
	extends Node
	signal load_completed(object_count: int)
	signal load_failed(error: String)
	signal _restore_unlocked


class StubModels:
	extends RefCounted
	signal caching_started(total: int)
	signal caching_finished


class StubArmies:
	extends RefCounted
	var model_library := StubModels.new()


class StubMain:
	extends Node
	var table := StubTable.new()
	var save_manager := StubSaves.new()
	var opr_army_manager := StubArmies.new()
	var toasts: Array[String] = []
	var setups := 0

	func _show_toast(text: String) -> void:
		toasts.append(text)

	func _prompt_table_size() -> void:
		setups += 1


## The menu's loading picture: counts the fades it is asked for.
class StubOverlay:
	extends Node
	var fades := 0

	func fade_and_free() -> void:
		fades += 1


var _main: StubMain
var _reveals: Array = []
var _stages: Array = []


func before_test() -> void:
	_main = StubMain.new()
	_main.add_child(_main.table)
	_main.add_child(_main.save_manager)
	add_child(_main)
	_reveals.clear()
	_stages.clear()


func after_test() -> void:
	_main.queue_free()


func _start(mode: String) -> Node:
	(
		assert_bool(ResourceLoader.exists(GATE))
		. override_failure_message("no TableRevealGate")
		. is_true()
	)
	if not ResourceLoader.exists(GATE):
		return null
	var gate: Node = load(GATE).start(_main, mode)
	gate.revealed.connect(func(by_cap: bool) -> void: _reveals.append(by_cap))
	gate.stage_changed.connect(func(stage: String, _ratio: float) -> void: _stages.append(stage))
	return gate


func test_a_new_table_waits_for_its_size_and_its_battlemap() -> void:
	var gate := _start("new")
	if gate == null:
		return
	_main.table.battlemap_settled.emit("arid_desert", true)  # another biome's map: not this table's
	_main.table.table_resized.emit(Vector2(6, 4))
	assert_array(_stages).is_equal(["Battlemap", "Battlemap", "Battlemap"])  # Table, Terrain, Miniatures done
	assert_array(_reveals).is_empty()
	_main.table.battlemap_settled.emit("urban_ruins", false)  # none comes: the bundled surface is final
	_main.table.battlemap_settled.emit("urban_ruins", true)
	assert_array(_reveals).is_equal([false])


func test_a_load_waits_for_the_save_and_its_models() -> void:
	var gate := _start("load")
	if gate == null:
		return
	_main.opr_army_manager.model_library.caching_started.emit(12)
	_main.table.battlemap_settled.emit("urban_ruins", true)
	_main.save_manager.load_completed.emit(30)
	(
		assert_array(_reveals)
		. override_failure_message("revealed while the models still cache")
		. is_empty()
	)
	assert_str(str(_stages.back())).is_equal("Miniatures")
	_main.opr_army_manager.model_library.caching_finished.emit()
	assert_array(_reveals).is_equal([false])


func test_a_join_waits_for_the_host_and_names_that_wait() -> void:
	var overlay := LoadingOverlay.new()
	overlay.add_to_group("transition_overlay")
	add_child(overlay)
	await get_tree().process_frame
	var gate := _start("join")
	if gate == null:
		overlay.queue_free()
		return
	assert_str(overlay._stage.text).is_equal("WAITING FOR THE HOST")
	(
		assert_int(overlay._stage_marks.size())
		. override_failure_message("the gate names no stages")
		. is_equal(4)
	)
	assert_int(overlay._stage_marks[0].state).is_equal(1)  # the wait leaves the marks as they are
	_main.save_manager._restore_unlocked.emit()
	assert_str(overlay._stage.text).is_equal("LAYING THE BATTLEMAP")
	(
		assert_array(overlay._stage_marks.map(func(m: Control) -> int: return m.state))
		. is_equal([2, 1, 0, 0])
	)
	overlay.queue_free()


func test_the_cap_reveals_once_and_a_late_signal_changes_nothing() -> void:
	var gate := _start("new")
	if gate == null:
		return
	gate._reveal(true)  # what the CAP_S timer does
	_main.table.table_resized.emit(Vector2(6, 4))
	_main.table.battlemap_settled.emit("urban_ruins", true)
	assert_array(_reveals).is_equal([true])
	assert_float(load(GATE).CAP_S).is_equal(20.0)


## MENU step 32 (lead, 26.11.): a join whose host never answers opens at the cap with one line of notice.
func test_a_join_past_the_cap_opens_with_one_line_of_notice() -> void:
	var gate := _start("join")
	if gate == null:
		return
	gate._reveal(true)
	assert_array(_main.toasts).is_equal([gate.HOST_LATE])


## Step 65.1: only a new table takes the setup's layout; a load leaves a pending one alone (red before: the
## gate knew no layout - this case stays green, its partner is e2e_setup_layout_handover_test).
func test_a_load_applies_no_pending_layout() -> void:
	ProjectSettings.set_setting("niemandsland/pending_table_layout", {"theme": "ruined_borderland"})
	var gate := _start("load")
	if gate == null:
		return
	_main.save_manager.load_completed.emit(30)
	var left: Variant = ProjectSettings.get_setting("niemandsland/pending_table_layout", null)
	ProjectSettings.set_setting("niemandsland/pending_table_layout", null)
	assert_dict(left).is_equal({"theme": "ruined_borderland"})


## A refused load (a save of other rules, an unsupported or damaged file) opened the bare default table with only a
## toast under the hidden HUD. RED on main: the refusal counted as the table standing, and no setup opened.
func test_a_refused_load_opens_the_setup_not_a_bare_table() -> void:
	var gate := _start("load")
	if gate == null:
		return
	var load_cap: Variant = gate.get("_cap")
	_main.table.battlemap_settled.emit("urban_ruins", true)
	_main.save_manager.load_failed.emit("This save carries no rules version")
	(
		assert_array(_reveals)
		. override_failure_message("a refused load revealed a bare table")
		. is_empty()
	)
	assert_int(_main.setups).override_failure_message("the setup did not open").is_equal(1)
	(
		assert_bool(gate.has_method("_on_cap"))
		. override_failure_message("the gate has no numbered cap: nothing disarms the load's cap")
		. is_true()
	)
	if gate.has_method("_on_cap"):
		gate._on_cap(load_cap)  # what the load's CAP_S timer does while the setup stands
	(
		assert_array(_reveals)
		. override_failure_message("the load's cap revealed the table under the setup")
		. is_empty()
	)
	_main.table.table_resized.emit(Vector2(6, 4))  # the setup applied its size
	assert_array(_reveals).is_equal([false])


## The setup's Cancel after a refused load goes back to the menu: main and its gate leave without a reveal. The
## menu's loading picture is a root child that survives the scene change; RED before: nothing dismissed it, and the
## menu stood behind an opaque picture that swallowed every click.
func test_a_gate_leaving_unrevealed_takes_the_loading_picture_with_it() -> void:
	var overlay := StubOverlay.new()
	overlay.add_to_group("transition_overlay")
	add_child(overlay)
	var gate := _start("load")
	if gate == null:
		overlay.queue_free()
		return
	_main.save_manager.load_failed.emit("This save carries no rules version")
	remove_child(_main)  # the setup's Cancel: change_scene_to_file takes main and its gate out of the tree
	assert_array(_reveals).is_empty()
	(
		assert_int(overlay.fades)
		. override_failure_message("the loading picture outlived the gate")
		. is_equal(1)
	)
	overlay.queue_free()
	add_child(_main)  # back in, so after_test frees it with its children
