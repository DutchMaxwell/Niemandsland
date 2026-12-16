extends GdUnitTestSuite
## E2E — deployment handoff in TopBar (#4641): after NACHTMAHR places unit(s) and hands the turn
## to the player, one line in the top bar ("NACHTMAHR placed <unit> - your turn") with a short
## highlight pulse replaces the separate floating SoloActionToast announcement, without covering
## the board. Covers single placement, consecutive AI placements (alternating and burst), the
## Scout handoff, refused human clicks, and clearing on deployment completion.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const TOP_STRIP := 56.0
const TRAY := Vector3(5.0, 0.0, 0.0)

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


func _bar() -> TopBar:
	return _main.find_child("TopBar", true, false) as TopBar


func _state_chip() -> PanelContainer:
	return _bar().items()["state"] as PanelContainer


func _state_text() -> String:
	return (_state_chip().get_node("Row/Text") as Label).text


func _toast() -> Label:
	return _main.get_node_or_null("UI/SoloActionToast") as Label


func _pulse_count() -> int:
	var bar := _bar()
	return int(bar.call(&"handoff_pulse_count")) if bar != null and bar.has_method(&"handoff_pulse_count") else 0


func _handoff_text() -> String:
	var bar := _bar()
	return str(bar.call(&"deploy_handoff_text")) if bar != null and bar.has_method(&"deploy_handoff_text") else ""


func _unit(pid: int, uname: String, scout: bool = false, cost: int = 100) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, uname, [TRAY])
	var opr := OPRApiClient.OPRUnit.new()
	opr.cost = cost
	u.source_type = "opr"
	u.source_data = opr
	if scout:
		u.unit_properties["special_rules"] = ["Scout"]
		for m in u.models:
			(m as ModelInstance).properties["special_rules"] = ["Scout"]
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _place_on_table(u: GameUnit, x_in: float, z_in: float) -> void:
	for m in u.models:
		(m as ModelInstance).node.global_position = Vector3(x_in * INCH, 0.0, z_in * INCH)


func _begin_solo_deploy(winner_is_ai: bool, mission_id: String = "") -> void:
	_main.set(&"_solo_mission_id", mission_id)
	_main.set(&"_solo_deploy_fsm", {"phase": "side", "winner_is_ai": winner_is_ai, "human_turn": false,
		"human_out": false, "objectives": [], "blocked_normal": Callable(), "blocked_flying": Callable(),
		"seed": 5, "w": 1.8288, "d": 1.2192, "human_placed": {}, "outcome": []})
	await _main.call(&"_solo_deploy_begin_side", true)
	await _runner.simulate_frames(2)


func _press_deploy_button(prefix: String) -> void:
	var ui := _main.get(&"_solo_deploy_ui") as Node
	assert_object(ui).override_failure_message("deployment UI missing").is_not_null()
	for b in ui.find_children("*", "Button", true, false):
		var btn := b as Button
		if btn != null and btn.visible and btn.text.begins_with(prefix):
			btn.pressed.emit()
			await _runner.simulate_frames(2)
			return
	fail("deployment button starting with '%s' not found" % prefix)


func _last_placed_ai_name() -> String:
	var placed: Array = (_main.solo_controller.get(&"_deploy_alt") as Dictionary).get("placed", [])
	return (placed[-1] as GameUnit).get_name() if not placed.is_empty() else ""


func test_ai_placement_shows_single_top_bar_handoff_with_pulse_and_no_toast(timeout := 120000) -> void:
	var _ai1 := _unit(2, "Warriors")
	var _ai2 := _unit(2, "Destroyers")
	var _hu1 := _unit(1, "Alpha")
	var _hu2 := _unit(1, "Bravo")
	await _begin_solo_deploy(true)

	var first := _last_placed_ai_name()
	assert_bool(first in ["Warriors", "Destroyers"]).override_failure_message("unexpected AI unit: %s" % first).is_true()
	assert_str(_state_text()).is_equal("NACHTMAHR placed %s - your turn" % first)
	assert_str(String(_state_chip().theme_type_variation)).is_equal(String(HouseStyle.CHIP_TURN))
	assert_int(_pulse_count()).is_equal(1)

	# Never covers the board: stays inside the top strip and clear of the FPS readout and tool rail.
	var rect := _state_chip().get_global_rect()
	var strip := Rect2(0.0, 0.0, (_main.get_node("UI/HUD") as Control).size.x, TOP_STRIP)
	assert_bool(strip.encloses(rect)).override_failure_message("state chip %s left top strip %s" % [rect, strip]).is_true()
	assert_bool(rect.intersects((_main.performance_label as Control).get_global_rect())) \
		.override_failure_message("state chip overlaps FPS readout").is_false()

	# Replaces the separate floating announcement for the same handoff.
	var toast := _toast()
	var toast_announces := toast != null and toast.visible and toast.text.contains("NACHTMAHR deploys")
	assert_bool(toast_announces).override_failure_message("separate SoloActionToast still shown: %s" % (toast.text if toast != null else "")).is_false()


func _order_warnings() -> Array:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool:
		return str(e.text).contains("Alternate one unit each"))


func test_two_placements_in_one_handoff_warn_once_and_stand(timeout := 120000) -> void:
	_unit(2, "Battle Tank")
	_unit(2, "Warriors")
	var walker := _unit(1, "Tripod Walker")
	var heavy := _unit(1, "Heavy Annihilator")
	await _begin_solo_deploy(false)
	_place_on_table(walker, 2.0, -17.0)
	_place_on_table(heavy, -8.0, -17.0)
	await _press_deploy_button("✓ Unit placed")
	assert_int(_main.solo_controller.deploy_pending()).is_equal(1)
	assert_int(_order_warnings().size()).is_equal(1)
	assert_bool(_main.get_node("UI").get_children().any(func(c: Node) -> bool:
		return c is Label and c.is_visible_in_tree() and c.text.contains("You placed 2 units"))).is_true()
	await _press_deploy_button("✓ Unit placed")
	assert_str(_toast().text).contains("Nothing new on the table")
	assert_int(_main.solo_controller.deploy_pending()).is_equal(1)
	assert_int(_order_warnings().size()).is_equal(1)


func test_consecutive_alternating_and_burst_ai_placements_update_and_pulse(timeout := 120000) -> void:
	# Part 1: Alternating placements — second AI placement replaces the line and pulses again.
	var _ai1 := _unit(2, "Warriors")
	var _ai2 := _unit(2, "Destroyers")
	var hu1 := _unit(1, "Alpha")
	var hu2 := _unit(1, "Bravo")
	await _begin_solo_deploy(true)
	var first := _last_placed_ai_name()
	assert_str(_state_text()).is_equal("NACHTMAHR placed %s - your turn" % first)
	assert_int(_pulse_count()).is_equal(1)

	# Refused human click (nothing placed yet) keeps the current handoff without false re-pulse.
	await _press_deploy_button("✓")
	assert_str(_state_text()).is_equal("NACHTMAHR placed %s - your turn" % first)
	assert_int(_pulse_count()).is_equal(1)

	# Valid human placement hands to AI -> AI places its second unit -> top bar updates and pulses again.
	_place_on_table(hu1, -10.0, 18.0)
	await _press_deploy_button("✓")
	assert_array(_order_warnings()).is_empty()
	var second := _last_placed_ai_name()
	assert_str(second).is_not_equal(first)
	assert_str(_state_text()).is_equal("NACHTMAHR placed %s - your turn" % second)
	assert_int(_pulse_count()).is_equal(2)
	var toast := _toast()
	assert_bool(toast != null and toast.visible and toast.text.contains("NACHTMAHR deploys")).is_false()

	# Human closes main phase with no AI units left -> deployment finishes cleanly and handoff clears.
	_place_on_table(hu2, 10.0, 18.0)
	await _press_deploy_button("✓ Done")
	assert_int(_main.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_str(_handoff_text()).is_empty()


func test_consecutive_uninterrupted_ai_placements_in_phase_combine_into_one_handoff(timeout := 120000) -> void:
	MissionCatalog._catalog()["handoff_phase_fixture"] = {"name": "Phase Fixture", "family": "attack_defend",
		"rounds": 6, "scoring": "end", "deployment": "front_line", "roles": true,
		"deploy_phases": [["defender", "half", "centre_disc_12"], ["attacker", "all", "edge_band_12"],
			["defender", "rest", "anywhere"]],
		"markers": {"count": 1, "placement": "table_centre"}}
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	var _ai1 := _unit(2, "Guard", false, 200)
	var _ai2 := _unit(2, "Tank", false, 180)
	var _ai3 := _unit(2, "Walkers", false, 120)
	var _ai4 := _unit(2, "Drones", false, 100)
	var hu1 := _unit(1, "Alpha", false, 100)
	var _hu2 := _unit(1, "Bravo", false, 100)
	await _begin_solo_deploy(true, "handoff_phase_fixture")

	# Defender AI placed 2 units consecutively (Guard, Tank) before handing to the human attacker.
	assert_str(_state_text()).is_equal("NACHTMAHR placed Guard, Tank - your turn")
	assert_str(String(_state_chip().theme_type_variation)).is_equal(String(HouseStyle.CHIP_TURN))
	assert_int(_pulse_count()).is_equal(1)
	var toast := _toast()
	assert_bool(toast != null and toast.visible and toast.text.contains("NACHTMAHR deploys")).is_false()

	# Human places first of two owed units -> still human's deployment turn with no new AI drop -> stale handoff clears!
	_place_on_table(hu1, 0.0, -20.0)
	await _press_deploy_button("✓")
	assert_int(_main.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_str(_handoff_text()).is_empty()
	assert_str(_state_text()).is_equal("DEPLOYMENT")
	assert_int(_pulse_count()).is_equal(1)


func test_scout_handoff_after_ai_drains_main_and_after_ai_scout(timeout := 120000) -> void:
	# Main phase: AI has 2 main units + 1 Scout; Human has 1 main unit + 2 Scouts.
	# Human won roll-off (places first in main and in Scout).
	var _ai_m1 := _unit(2, "Warriors")
	var _ai_m2 := _unit(2, "Immortals")
	var _ai_s1 := _unit(2, "Stalkers", true)
	var hu_m1 := _unit(1, "Alpha")
	var hu_s1 := _unit(1, "Pathfinders", true)
	var hu_s2 := _unit(1, "Rangers", true)
	await _begin_solo_deploy(false)
	assert_str(_state_text()).is_equal("DEPLOYMENT")
	assert_int(_pulse_count()).is_equal(0)

	# Human places Alpha -> AI places Warriors -> top bar shows Warriors handoff.
	_place_on_table(hu_m1, -10.0, 18.0)
	await _press_deploy_button("✓")
	assert_str(_state_text()).is_equal("NACHTMAHR placed Warriors - your turn")
	assert_int(_pulse_count()).is_equal(1)

	# Human declares no main units left -> AI drains Immortals alone -> transitions to Scout phase (human's turn).
	await _press_deploy_button("No units left")
	assert_str(str((_main.get(&"_solo_deploy_fsm") as Dictionary).get("phase", ""))).is_equal("scout")
	assert_str(_state_text()).is_equal("NACHTMAHR placed Immortals - your turn")
	assert_str(String(_state_chip().theme_type_variation)).is_equal(String(HouseStyle.CHIP_TURN))
	assert_int(_pulse_count()).is_equal(2)

	# Human places Scout Pathfinders -> AI places Scout Stalkers -> Scout handoff updates top bar and pulses.
	_place_on_table(hu_s1, 0.0, 8.0)
	await _press_deploy_button("✓")
	assert_str(_state_text()).is_equal("NACHTMAHR placed Stalkers - your turn")
	assert_int(_pulse_count()).is_equal(3)
	var toast := _toast()
	assert_bool(toast != null and toast.visible and toast.text.contains("NACHTMAHR deploys")).is_false()

	# Human places final Scout Rangers -> AI has 0 scouts left -> deployment ends cleanly and handoff clears.
	_place_on_table(hu_s2, 6.0, 8.0)
	await _press_deploy_button("✓")
	assert_int(_main.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_str(_handoff_text()).is_empty()
	assert_str(_state_text()).is_equal("YOUR TURN")


func test_consecutive_main_to_scout_ai_placements_and_human_only_turn_clearing(timeout := 120000) -> void:
	# AI won roll-off with 3 main units + 1 Scout: AI places main 1, human places Alpha -> AI places main 2 ->
	# human clicks "No units left" -> AI drains main 3 AND immediately places Scout Stalkers consecutively before human's Scout turn.
	var _ai_m1 := _unit(2, "Warriors")
	var _ai_m2 := _unit(2, "Immortals")
	var _ai_m3 := _unit(2, "Lychguard")
	var _ai_s1 := _unit(2, "Stalkers", true)
	var hu_m1 := _unit(1, "Alpha")
	var hu_s1 := _unit(1, "Pathfinders", true)
	var _hu_s2 := _unit(1, "Rangers", true)
	await _begin_solo_deploy(true)
	var first := _last_placed_ai_name()
	assert_str(_state_text()).is_equal("NACHTMAHR placed %s - your turn" % first)
	assert_int(_pulse_count()).is_equal(1)

	_place_on_table(hu_m1, -10.0, 18.0)
	await _press_deploy_button("✓")
	var second := _last_placed_ai_name()
	assert_str(_state_text()).is_equal("NACHTMAHR placed %s - your turn" % second)
	assert_int(_pulse_count()).is_equal(2)

	# Human declares no more main units while AI still has 1 main unit + 1 Scout -> AI places main 3 AND Scout Stalkers consecutively!
	await _press_deploy_button("No units left")
	var placed: Array = (_main.solo_controller.get(&"_deploy_alt") as Dictionary).get("placed", [])
	var third_main: String = (placed[2] as GameUnit).get_name()
	assert_str(_state_text()).is_equal("NACHTMAHR placed %s, Stalkers - your turn" % third_main)
	assert_int(_pulse_count()).is_equal(3)

	# Human places both Scouts and closes the Scout phase -> deployment finishes and handoff clears cleanly.
	_place_on_table(hu_s1, 0.0, 8.0)
	_place_on_table(_hu_s2, 6.0, 8.0)
	await _press_deploy_button("✓ Done")
	assert_int(_main.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_str(_handoff_text()).is_empty()
