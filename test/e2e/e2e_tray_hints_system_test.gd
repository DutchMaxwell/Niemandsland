extends GdUnitTestSuite
## The table's hints that cite a rules book follow the system the table plays, whichever way the table got it: picked in the
## table setup, picked at the table, loaded from a save, taken from the first imported list or from the host. Over the real
## scenes/main.tscn: the two tray controls (modifier and 6s) are built once in main's own _ready, before any of those ways
## has run; Start Deployment is rebuilt for an occupied seat.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Probe := preload("res://test/support/tray_hints_probe.gd")
const SETUP_KEY := "niemandsland/pending_table_setup"
const SAVE_PATH := "user://e2e_tray_hints_system.nml"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _setup_backup: Variant
var _next_network_id: int = 9000
var _probe = null


func before_test() -> void:
	_setup_backup = ProjectSettings.get_setting(SETUP_KEY, null)
	_root_before = E2EBoot.root_children(get_tree())


func after_test() -> void:
	ProjectSettings.set_setting(SETUP_KEY, _setup_backup)
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _boot(system: String = "") -> void:
	E2EBoot.arm_harness_mode()
	ProjectSettings.set_setting(SETUP_KEY, {} if system.is_empty() else {"system": system})
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	_probe = Probe.new(_main)
	await _runner.simulate_frames(4)


func _army(abbrev: String) -> OPRApiClient.OPRArmy:
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Hint List"
	army.game_system_abbrev = abbrev
	return army


## The hints the table builds that name a book: the 6s re-roll chip, the modifier stepper and, once an army is seated,
## Start Deployment.
func _hints() -> Array[String]:
	var out: Array[String] = _probe.tray_hints()
	for button: Button in _main.find_children("*", "Button", true, false):
		if button.text == "Start Deployment" and not button.is_queued_for_deletion():
			out.append(button.tooltip_text)
	return out


func _tray_hints() -> Array[String]:
	return _probe.tray_hints()


func _assert_tray_cites(system: String, way: String) -> void:
	var want := OPRApiClient.rules_cite(system)
	for hint: String in _tray_hints():
		assert_bool(hint.contains(want + ")") or hint.contains(want + ":")) \
			.override_failure_message("%s: the hint does not cite %s: %s" % [way, want, hint]).is_true()


## A unit whose model node is a real ObjectManager child, as the spawner builds it, so a serialized
## state carries both halves.
func _spawn_unit(pid: int, unit_name: String, system: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "e2e_p%d_%s" % [pid, unit_name]
	u.unit_properties = {
		"player_id": pid, "name": unit_name, "quality": 4, "defense": 4, "size": 1, "game_system": system,
	}
	var m := ModelInstance.new()
	m.is_alive = true
	m.unit = u
	m.model_index = 0
	var node: Node3D = _main.opr_army_manager.create_model_from_properties(u.unit_properties)
	_main.object_manager.add_child(node)
	node.set_meta("game_unit", u)
	node.set_meta("model_instance", m)
	node.set_meta("model_index", 0)
	node.set_meta("network_id", _next_network_id)
	_next_network_id += 1
	m.node = node
	u.models.append(m)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _state_without_key(system: String) -> Dictionary:
	_spawn_unit(1, "Save %s" % system, system)
	var state: Dictionary = _main.save_manager.serialize_game_state()
	(state["game_state"] as Dictionary).erase("game_system")
	state["_host_version"] = _main.network_manager.get_game_version()
	_main.object_manager.clear_all_objects(false)
	return state


func _assert_hints_cite(system: String, way: String, count: int = 2) -> void:
	var want := OPRApiClient.rules_cite(system)
	var hints := _hints()
	assert_int(hints.size()).override_failure_message("%s: a hint is missing" % way).is_equal(count)
	for hint: String in hints:
		assert_bool(hint.contains(want + ")") or hint.contains(want + ":")) \
			.override_failure_message("%s: the hint does not cite %s: %s" % [way, want, hint]).is_true()


func test_the_hints_cite_the_system_of_the_table_setup() -> void:
	await _boot("aofr")
	_assert_hints_cite("aofr", "table setup")


func test_the_hints_follow_a_pick_at_the_table() -> void:
	await _boot()
	_assert_hints_cite("gf", "nothing picked")
	assert_bool(_main.set_table_system("gff", "test")).is_true()
	_assert_hints_cite("gff", "picked at the table")


func test_the_hints_follow_a_loaded_game() -> void:
	await _boot("aof")
	assert_int(_main.save_manager.save_game(SAVE_PATH)).is_equal(OK)
	assert_bool(_main.set_table_system("aofs", "test")).is_true()
	assert_int(await _main.save_manager.load_game(SAVE_PATH)).is_equal(OK)
	await E2EBoot.settle(get_tree())
	_assert_hints_cite("aof", "loaded game")


## A save without a system key resolves it from its lists: nothing sets the table's system then.
func test_the_hints_follow_the_lists_of_a_save_without_a_system() -> void:
	await _boot()
	_main.opr_army_manager.armies[1] = _army("aof")
	_main.save_manager.load_completed.emit(0)
	await E2EBoot.settle(get_tree())
	_assert_hints_cite("aof", "lists of a loaded game", 3)


func test_the_hints_follow_the_first_imported_list() -> void:
	await _boot()
	await _probe.import_list(_army("aofs"), 1, false)
	await E2EBoot.settle(get_tree())
	_assert_hints_cite("aofs", "first list", 3)


func test_the_hints_follow_the_hosts_table() -> void:
	await _boot("gf")
	_probe.remote_table_settings({"game_system": "aofr"})
	_assert_hints_cite("aofr", "host's table")


## 1. The guest's two tray hints after two consecutive full restores of saves without a system key.
func test_a_guest_follows_two_saves_without_a_system_key() -> void:
	await _boot("gf")
	var aof := _state_without_key("aof")
	var gff := _state_without_key("gff")
	await _probe.sync_game_state(aof)
	await E2EBoot.settle(get_tree())
	await _probe.sync_game_state(gff)
	await E2EBoot.settle(get_tree())
	_assert_tray_cites("gff", "second save without a system key")


## 2. A guest brings the first list to a table without a system: the host's hints name its book.
func _receive_guest_list(system: String) -> void:
	_spawn_unit(2, "Guest List", system)
	var units: Array = _main.save_manager._serialize_game_units()
	var objects: Array = _main.save_manager._serialize_objects()
	_main.object_manager.clear_all_objects(false)
	_probe.receive_army_header(2, "Guest List", units.size())
	_probe.receive_army_unit(units[0], objects, 2)
	await _probe.complete_remote_army(2)
	await E2EBoot.settle(get_tree())


func test_the_host_follows_a_guests_first_list() -> void:
	await _boot()
	assert_str(_main.opr_army_manager.table_system).is_equal("")
	await _receive_guest_list("aofs")
	_assert_tray_cites("aofs", "guest's first list")


## 3. Clear Table of that inferred list: the two tray hints return to the default system.
func test_clear_table_returns_the_hints_to_the_default() -> void:
	await _boot()
	await _receive_guest_list("aofs")
	_assert_tray_cites("aofs", "before Clear Table")
	await _probe.clear_all()
	await E2EBoot.settle(get_tree())
	_assert_tray_cites("gf", "after Clear Table")


## A refresh names the hints of its own table only.
func test_a_refresh_names_only_its_own_table() -> void:
	await _boot()
	var other: Control = auto_free(Control.new())
	add_child(other)
	CitedHints.bind(other, "Other %s", "unchanged")
	var before := other.tooltip_text
	assert_bool(_main.set_table_system("gff", "test")).is_true()
	assert_str(other.tooltip_text).is_equal(before)
