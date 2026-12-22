extends GdUnitTestSuite
## Regression tests for No Retreat self-wound landings (forced morale and shooting morale)
## and Vengeance marker landings (`CoreActivation.CORE_POOLS`).
## Real: the main scene, NmlCore, SoloController, CoreActivation.drive / land_step / land_delta.
## Constructed: bare OPR units built with ParityTable._make_unit.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.solo_ai_slots = {}


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _start_ai() -> void:
	SoloHarness.start(_main, [2])
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)


func _clear(units: Array) -> void:
	for u in units:
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		for m in (u as GameUnit).models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()


func _core_wounds(handle: int, uid: String) -> int:
	var cu: Dictionary = _main.solo_controller._core_node_ready().plain_of(handle)["units"][uid]
	var total := 0
	for w in (cu.get("wounds", []) as Array):
		total += int(w)
	return total


## Case 1a: Mind Control forces a morale test on a No Retreat unit; when the test fails,
## No Retreat deals self-wounds in the core and the table must land the exact same wounds.
## RED on main: the core applies the self-wounds in `control_morale_passed` without emitting
## a Landing, so the table stays at 9/9 while the core drops below 9 (`LANDING-GAP`).
func test_mind_control_no_retreat_self_wounds_land_on_the_table() -> void:
	_start_ai()
	var triggered := 0
	var mismatches: Array[String] = []
	for s in 12:
		var att := ParityTable._make_unit(_main, {
			"player": 2, "name": "Psion", "models": 1, "x_in": 0.0, "z_step_in": 1.2,
			"quality": 4, "defense": 4, "tough": 3, "game_system": "gff",
			"faction_folder": "jackals", "rules": ["Mind Control"],
		}, {})
		var foe := ParityTable._make_unit(_main, {
			"player": 1, "name": "Weapon Team", "models": 1, "x_in": 10.0, "z_step_in": 1.2,
			"quality": 6, "defense": 5, "tough": 9, "game_system": "gff",
			"faction_folder": "human_defense_force", "rules": ["No Retreat"],
		}, {})
		_main.seed_tray_rng(s)
		var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD}]
		var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att, t, true, Callable(), true)
		var h := int(r["handle"])
		var core_w := _core_wounds(h, foe.unit_id)
		_main.solo_controller._core_node_ready().release(h)
		var table_w: int = (foe.models[0] as ModelInstance).wounds_current if foe.get_alive_count() > 0 else 0
		if core_w < 9:
			triggered += 1
			if table_w != core_w:
				mismatches.append("seed %d: table %d wounds != core %d wounds" % [s, table_w, core_w])
		_clear([att, foe])
	assert_int(triggered).override_failure_message("no seed dealt No Retreat self-wounds").is_greater(0)
	assert_array(mismatches).override_failure_message("\n".join(mismatches)).is_empty()


## Case 1b: Shooting drops a Tough(9) No Retreat unit to half strength or less (5 -> 4),
## triggering a shooting morale test; No Retreat self-wounds must land on the table too.
## RED on main: shooting wounds land (5 -> 4), but `tray_morale` after shooting emits no
## Landing, so the table stays at 4 while the core drops further (`LANDING-GAP`).
func test_shooting_morale_no_retreat_self_wounds_land_on_the_table() -> void:
	_start_ai()
	var triggered := 0
	var mismatches: Array[String] = []
	for s in 16:
		var att := ParityTable._make_unit(_main, {
			"player": 2, "name": "Bowman", "models": 1, "x_in": 0.0, "z_step_in": 1.2,
			"quality": 2, "defense": 5, "tough": 1, "game_system": "aofs",
			"faction_folder": "mummified_undead", "rules": [],
		}, {"name": "Bow", "range_in": 24, "attacks": 2, "count": 1, "rules": ["AP(2)"]})
		var foe := ParityTable._make_unit(_main, {
			"player": 1, "name": "Abbess", "models": 1, "x_in": 12.0, "z_step_in": 1.2,
			"quality": 6, "defense": 6, "tough": 9, "game_system": "aofs",
			"faction_folder": "kingdom_of_angels", "rules": ["No Retreat"],
		}, {})
		(foe.models[0] as ModelInstance).wounds_current = 5
		_main.seed_tray_rng(s)
		var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
		var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att, t, true, Callable(), true)
		var h := int(r["handle"])
		var core_w := _core_wounds(h, foe.unit_id)
		_main.solo_controller._core_node_ready().release(h)
		var table_w: int = (foe.models[0] as ModelInstance).wounds_current if foe.get_alive_count() > 0 else 0
		# With 2 attacks, shooting can deal at most 2 wounds (5 -> 3); any drop below 3 proves No Retreat fired,
		# and table must match core on every seed regardless.
		if core_w < 3:
			triggered += 1
		if table_w != core_w:
			mismatches.append("seed %d: table %d wounds != core %d wounds" % [s, table_w, core_w])
		_clear([att, foe])
	assert_int(triggered).override_failure_message("no seed triggered No Retreat self-wounds after shooting").is_greater(0)
	assert_array(mismatches).override_failure_message("\n".join(mismatches)).is_empty()


## Case 2: Destroying a Vengeance unit grants Vengeance markers on the destroyer in the core
## and lands them on the table cleanly with no `land_delta` split error (the core is the sole
## writer since `_solo_vengeance_on_destroyed` was removed).
## RED on main: `CoreActivation._land_pools` pushes `CoreActivation.land_delta: ...vengeance_markers differs (table 0, core 1)`.
func test_vengeance_markers_land_on_the_table_without_a_split_error() -> void:
	_start_ai()
	var att := ParityTable._make_unit(_main, {
		"player": 2, "name": "Watch Master", "models": 1, "x_in": 0.0, "z_step_in": 1.2,
		"quality": 2, "defense": 3, "tough": 3, "game_system": "gff",
		"faction_folder": "watch_brothers", "rules": [],
	}, {"name": "Heavy Gun", "range_in": 24, "attacks": 12, "count": 1, "rules": ["AP(4)"]})
	var foe := ParityTable._make_unit(_main, {
		"player": 1, "name": "Warrior", "models": 1, "x_in": 10.0, "z_step_in": 1.2,
		"quality": 4, "defense": 6, "tough": 1, "game_system": "gff",
		"faction_folder": "eternal_dynasty", "rules": ["Vengeance"],
	}, {})
	_main.opr_army_manager._create_army_tray(1, "P1", Color.BLUE)
	_main.seed_tray_rng(7)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
	var box := {}
	await assert_error(func() -> void:
		box["res"] = await CoreActivation.drive(_main, CoreActivation.capture(_main), att, t, true)
	).is_success()
	var res: Dictionary = box.get("res", {})
	assert_str(str(res.get("step", ""))).is_equal("done")
	var row := {}
	for e in res.get("delta", []):
		if str((e as Dictionary).get("unit", "")) == att.unit_id:
			row = e
	assert_int(foe.get_alive_count()).override_failure_message("fixture: Vengeance unit must be destroyed").is_equal(0)
	var core_vm := int((row.get("pools", {}) as Dictionary).get("vengeance_markers", 0))
	var table_vm := int(att.unit_properties.get("vengeance_markers", 0))
	assert_int(core_vm).override_failure_message("core granted 1 Vengeance marker").is_equal(1)
	assert_int(table_vm).override_failure_message("table landed the same Vengeance marker").is_equal(core_vm)
	_clear([att, foe])
