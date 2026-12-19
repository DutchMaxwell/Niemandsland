extends GdUnitTestSuite
## E2E — acceptance 0.3.16: the two deployment-entry refusals that gave no useful way forward.
##
## 1. First Steps "Deploy and start" on a fresh solo table must open the guided deployment (roll-off),
##    not press Start Game into the deployment gate.
## 2. The guided deployment's "Done — close the phase" with a unit still on the tray must show the
##    refusal on screen, name the unit and point at the tray (not the top-left menu).
##
## Real: scenes/main.tscn with its real _ready(), the real First Steps card button, the real guided
## deployment strip button, the real toast, the real battle log and the real deployment gate.
## Constructed: the GameUnits and their model nodes, parked on the real table rect / real tray.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")

## Well inside the real 6x4 ft table rect (±0.914 x ±0.610 m).
const ON_TABLE := Vector3(0.2, 0.0, -0.2)
const ON_TABLE_2 := Vector3(-0.2, 0.0, 0.2)
## Where OPRArmyManager parks an army tray: strictly outside the table rect.
const ON_TRAY := Vector3(3.0, 0.0, 0.0)

var _runner: GdUnitSceneRunner
var _main: Node
var _roll: RollOffFacade
var _root_before: Array


func before_test() -> void:
	CoreActivation.offer_override = 1
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	_roll = RollOffFacade.new(_main)
	await _runner.simulate_frames(4)


func after_test() -> void:
	PendingOpponent.who = "local"
	PendingOpponent.label = ""
	PendingOpponent.file = ""
	PendingOpponent.slot = 2
	CoreActivation.offer_override = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_roll = null


func _register(pid: int, unit_name: String, at: Vector3, models: int = 2) -> GameUnit:
	var positions: Array = []
	for i in range(models):
		positions.append(at + Vector3(0.03 * i, 0.0, 0.0))
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _arrival() -> Control:
	var cards := _main.find_children("*", "ArrivalCard", true, false)
	return null if cards.is_empty() else cards[0] as Control


func _log_since(start: int) -> String:
	var out := ""
	for e in _main.battle_log.entries().slice(start):
		out += str((e as Dictionary)["text"]) + "\n"
	return out


func test_first_steps_deploy_and_start_opens_guided_deployment(timeout := 120000) -> void:
	PendingOpponent.who = "solo"
	PendingOpponent.label = "NACHTMAHR · Alien Hives · 3000"
	PendingOpponent.slot = 2
	SoloHarness.start(_main, [2])
	var script: GDScript = load("res://scripts/hud/table_arrival.gd")
	assert_object(script).is_not_null()
	if script == null:
		return
	script.call("start", _main, "new")
	await _runner.simulate_frames(10, 100)   # the card stands after the HUD has arrived
	var card := _arrival()
	assert_object(card).override_failure_message("no First Steps card on a fresh solo table").is_not_null()
	if card == null:
		return
	var line := card.find_child("Line3", true, false) as Button
	assert_object(line).override_failure_message("no Deploy and start line").is_not_null()
	if line == null:
		return
	line.pressed.emit()

	assert_str(_roll.solo_phase()) \
		.override_failure_message("First Steps 'Deploy and start' did not start the guided deployment") \
		.is_equal("rolloff")
	assert_bool(_roll.strip_button() != null and _roll.strip_button().is_visible_in_tree()) \
		.override_failure_message("the deployment strip did not appear").is_true()
	assert_str(_roll.strip_text()).contains("Deployment roll-off")
	assert_str(_log_since(0)).not_contains("Start refused")
	await E2EBoot.settle(get_tree())


func test_guided_done_with_a_tray_unit_names_it_and_points_to_the_tray(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	_register(1, "Walker", ON_TABLE)
	_register(1, "Vergessene", ON_TRAY)
	_register(2, "Pathfinders", ON_TABLE_2)
	_roll.set_solo_fsm({"phase": "main", "winner_is_ai": false})
	_roll.show_human_turn()
	assert_str(_roll.strip_button().text).is_equal("✓ Done — close the phase")
	var log_before: int = _main.battle_log.entries().size()

	_roll.press_strip()

	assert_bool(_main.opr_army_manager.is_deployment_phase()) \
		.override_failure_message("Done closed deployment with a unit still on the tray").is_true()
	assert_bool(_roll.strip_button().is_visible_in_tree()) \
		.override_failure_message("the deployment panel vanished after the refusal").is_true()
	var toast := _roll.toast_text()
	assert_str(toast).override_failure_message("the refusal was not visible on screen (toast empty)") \
		.contains("Vergessene")
	assert_str(toast).override_failure_message("the toast did not point to the tray: %s" % toast) \
		.contains("tray")
	assert_str(toast).override_failure_message("the toast still points to the top-left menu: %s" % toast) \
		.not_contains("top-left menu")
	var lines := _log_since(log_before)
	assert_str(lines).contains("Start refused").contains("Vergessene")
	assert_int(lines.count("Start refused")) \
		.override_failure_message("one Done click must write the refusal once: %s" % lines) \
		.is_equal(1)
	assert_str(lines).override_failure_message("the battle log still points to the top-left menu: %s" % lines) \
		.not_contains("top-left menu")
	await E2EBoot.settle(get_tree())

func test_a_repeated_done_click_does_not_repeat_the_same_refusal_line(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	_register(1, "Walker", ON_TABLE)
	_register(1, "Vergessene", ON_TRAY)
	_register(2, "Pathfinders", ON_TABLE_2)
	_roll.set_solo_fsm({"phase": "main", "winner_is_ai": false})
	_roll.show_human_turn()
	assert_str(_roll.strip_button().text).is_equal("✓ Done — close the phase")
	var log_before: int = _main.battle_log.entries().size()

	_roll.press_strip()
	_roll.press_strip()

	var lines := _log_since(log_before)
	assert_int(lines.count("Start refused")) \
		.override_failure_message("the same refusal line was written twice in a row: %s" % lines) \
		.is_equal(1)
	assert_bool(_main.opr_army_manager.is_deployment_phase()).is_true()
	assert_str(_roll.toast_text()).contains("Vergessene")
	await E2EBoot.settle(get_tree())
