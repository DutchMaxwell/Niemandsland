extends GdUnitTestSuite
## E2E: NACHTMAHR's deployment in a zone too small for its army. The rules core always sets a unit up (when no free
## spot is left, where it overlaps the fewest placed models), and the settle pass may leave some units where they
## break a deployment rule. The placement stays as it is; what this suite asks is that the player is TOLD: every AI
## unit set up without a free spot, and every AI unit still breaking a rule after the settle pass, is named in the
## battle log with the reason. RED on main: the turn logs "NACHTMAHR deploys X" and nothing else, and the settle
## warning skips AI units.
## Real: scenes/main.tscn, the real SoloController and its deployment queue, the real AI deployment turn
## (_solo_deploy_ai_turn), NmlCore.deploy_place / deploy_settle, the real battle log. Constructed: the units
## (E2EBoot.make_unit, 32 mm bases) and the narrow zone.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")

## A 20 x 8 cm strip at the AI's table edge: room for a handful of 32 mm bases, not for 40.
const NARROW_ZONE := Rect2(Vector2(-0.1, -0.6), Vector2(0.2, 0.08))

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
	_main.solo_ai_slots = {2: true}


func after_test() -> void:
	CoreActivation.offer_override = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _register(pid: int, unit_name: String, at: Vector3, models: int) -> GameUnit:
	var positions: Array = []
	for i in range(models):
		positions.append(at + Vector3(0.04 * i, 0.0, 0.0))
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _log_text() -> String:
	var out := ""
	for e in _main.battle_log.entries():
		out += str((e as Dictionary)["text"]) + "\n"
	return out


func test_an_ai_unit_without_a_free_spot_is_named_in_the_battle_log(timeout := 120000) -> void:
	var solo: SoloController = SoloHarness.start(_main)
	var ai: Array = []
	for k in 4:
		ai.append(_register(2, "Horde%d" % k, Vector3(3.0, 0.0, -0.3 + 0.2 * k), 10))
	solo.deploy_begin(NARROW_ZONE, [Vector2(0.0, -0.56)], Callable(), Callable(), 7)
	_roll.set_solo_fsm({"phase": "main"})
	var turns := 0
	while solo.deploy_pending() > 0 and turns < 8:
		turns += 1
		_main._solo_deploy_ai_turn(false)
	assert_int(solo.deploy_pending()).override_failure_message("the AI queue did not empty").is_equal(0)
	var no_room := 0
	for d in solo.decision_log:
		if str((d as Dictionary).get("chosen", "")) == "fewest overlapping bases":
			no_room += 1
	assert_int(no_room).override_failure_message("the narrow zone never ran out of room: the test measures nothing") \
		.is_greater(0)
	var log := _log_text()
	var named := 0
	for u in ai:
		if log.contains("no free spot for %s" % (u as GameUnit).get_name()):
			named += 1
	assert_int(named).override_failure_message("%d AI unit(s) were set up with no free spot, %d named in the battle log:\n%s" % [
		no_room, named, log]).is_equal(no_room)
	var illegal: Array = solo.deploy_finish(true)
	assert_int(illegal.size()).override_failure_message("no AI unit is left breaking a rule: the settle half measures nothing") \
		.is_greater(0)
	for entry in illegal:
		var unit_name := (entry["unit"] as GameUnit).get_name()
		assert_str(log).override_failure_message("%s still breaks a deployment rule (%s) and the battle log does not say so:\n%s" % [
			unit_name, ", ".join(entry["reasons"]), log]).contains("NACHTMAHR's %s " % unit_name)
