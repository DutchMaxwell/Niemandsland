extends GdUnitTestSuite
## A shot runs for a while: its dice roll, and in an online room the target's owner rolls the saves on another table. Until it
## has landed, the shooter's own table refuses what would close its activation: Next Round, End, another attack, a new
## movement mode. A melee refuses them the same way. Otherwise the thrown shot was lost, or the unit attacked twice.

const ROUND := 2
const TOUGH := 18   # six hits never bring it to half: no morale test follows, which another table would have to roll

var t: SkirmishTable
var shooter: GameUnit
var foe: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()


func _saves_asked() -> Array:
	return t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_roll")


## The shooter's volley has thrown its hits and waits for the other table's saves.
func _shot_waits(host: bool, targets := 1) -> void:
	t = await SkirmishTable.boot(self, "O")
	t.net.is_host = host
	t.net.peer_to_slot[1] = 1 if host else 2   # the peer that owns the target
	t.net.peer_to_slot[2] = 2
	t.net.human_slots = [2]
	t.main.opr_army_manager.current_round = ROUND
	shooter = t.unit("gff", 1, "Leader", 1, 3, -6, 0, {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []})
	shooter.unit_properties["quality"] = 2
	foe = t.unit("gff", 2, "Enemy", targets, TOUGH, 8, 0)
	t.unit("gff", 1, "Second", 1, 1, -6, 8)
	await t.start(shooter)
	SoloHarness.fire(t.main, shooter, foe)
	for i in 900:
		if not _saves_asked().is_empty():
			break
		await get_tree().process_frame
	assert_int(_saves_asked().size()).override_failure_message("the target's owner is asked for the saves").is_equal(1)


func test_nothing_closes_a_shot_that_waits_for_its_saves(door: String, host: bool, test_parameters := [
		["none", true], ["none", false], ["round", true], ["round", false], ["end", true], ["end", false], ["mode", false], ["shoot", false], ["fight", false]]) -> void:
	await _shot_waits(host)
	match door:   # "none": the shot lands undisturbed
		"round":
			t.main.next_round_btn.pressed.emit()
			await t.runner.simulate_frames(2)
			SoloHarness.action_confirm(t.main).resolve(true)
		"end":
			t.end(shooter)
		"mode":
			SoloHarness.movement_cap(t.main, CoreActivation.CAP_RUSH)
		"shoot":
			SoloHarness.fire(t.main, shooter, foe)
		"fight":
			SoloHarness.human_charge(t.main, shooter, foe)
	await t.runner.simulate_frames(10)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the round moved on under the shot").is_equal(ROUND)
	assert_bool(t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "request_next_round")) \
		.override_failure_message("the host is asked to end the round under the shot").is_false()
	assert_bool(CoreActivation.session_open(shooter.unit_id)).override_failure_message("the shooter's activation was closed").is_true()
	assert_int(_saves_asked().size()).override_failure_message("a second attack was thrown").is_equal(1)
	var ask: Dictionary = _saves_asked()[0].p
	var ones: Array = []
	ones.resize(int(ask.count))
	ones.fill(1)
	SoloHarness.owner_roll_result(t.main, int(ask.req), ones)
	var t0 := Time.get_ticks_msec()
	while not shooter.is_activated and Time.get_ticks_msec() - t0 < 20000:   # the volley's result is shown in real time
		await get_tree().process_frame
	assert_int((foe.models[0] as ModelInstance).wounds_current).override_failure_message("the shot was lost").is_equal(TOUGH - ones.size())
	assert_bool(shooter.is_activated).is_true()
	assert_bool(t.lines.has("unknown handle")).is_false()


## Hotseat: both sides roll on this table, and the round button works while the dice are in the tray.
func test_the_round_waits_for_a_shot_on_one_table() -> void:
	t = await SkirmishTable.boot(self, "H")
	SoloHarness.instant(t.main, false)
	t.main.opr_army_manager.current_round = ROUND
	shooter = t.unit("gff", 1, "Leader", 1, 3, -6, 0, {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []})
	foe = t.unit("gff", 2, "Enemy", 1, TOUGH, 8, 0)
	await t.start(shooter)
	SoloHarness.fire(t.main, shooter, foe)
	await t.runner.simulate_frames(4)
	assert_bool(shooter.is_activated).override_failure_message("the shot is still in the air").is_false()
	t.main.next_round_btn.pressed.emit()
	await t.runner.simulate_frames(2)
	SoloHarness.action_confirm(t.main).resolve(true)
	await t.runner.simulate_frames(4)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the round moved on under the shot").is_equal(ROUND)
	var t0 := Time.get_ticks_msec()
	while not shooter.is_activated and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	assert_bool(shooter.is_activated).override_failure_message("the shot never landed").is_true()
	assert_bool(t.lines.has("unknown handle")).is_false()


## The owner takes figures of the target off the table while the saves are out, then puts the wounds on the first one. If that one is
## gone, its wounds go with it: it does not come back, one line says so, and the other keeps its own. The shooter's activation ends.
func test_a_target_taken_off_under_the_shot(gone: Array, test_parameters := [[[0]], [[1]], [[0, 1]]]) -> void:
	await _shot_waits(false, 2)
	for i: int in gone:
		t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": "sync_model_wounds", "a": [foe.unit_id, i, 0, false]}, t.net.table_number.wire()))
	await t.runner.simulate_frames(3)
	assert_int(foe.get_alive_count()).override_failure_message("fixture: the figures are still there").is_equal(2 - gone.size())
	var hits := int(_saves_asked()[0].p.count)
	var asked: Array = []   # the saves, then what the owner is asked for the figures that are left: all ones
	var t0 := Time.get_ticks_msec()
	while not shooter.is_activated and Time.get_ticks_msec() - t0 < 20000:
		if asked.size() < _saves_asked().size():
			var ask: Dictionary = _saves_asked()[asked.size()].p
			asked.append([ask.get("kind"), ask.get("ask", {}).get("choice", {}).get("id")])
			SoloHarness.owner_roll_result(t.main, int(ask.req), range(int(ask.count)).map(func(_i: int) -> int: return 1))
		await get_tree().process_frame
	assert_bool(shooter.is_activated).override_failure_message("the activation hangs, asked %s: %s" % [asked, t.lines]).is_true()
	for i: int in gone:
		assert_bool((foe.models[i] as ModelInstance).is_alive).override_failure_message("figure %d came back" % i).is_false()
	assert_int(t.count("Enemy: a model left the table under the dice")).override_failure_message("%s" % [t.lines]).is_equal(1 if 0 in gone else 0)
	for m: ModelInstance in foe.get_alive_models():
		assert_int(m.wounds_current).override_failure_message("asked %s: %s" % [asked, t.lines]).is_equal(TOUGH if 0 in gone else TOUGH - hits)


## An attack that was cut off goes on after its wounds came through and the record of them did not: the core tells again of a model's
## wounds and then of its death. It fell by those, so it does not come back in between and nobody says that it was taken off.
func test_a_death_told_again_is_no_model_taken_off() -> void:
	await _shot_waits(true, 2)
	var start := CoreActivation._start_models(t.main)
	var fallen := foe.models[0] as ModelInstance
	var at: Vector3 = fallen.node.global_position
	fallen.apply_damage(TOUGH)
	var told := func(left: int) -> Dictionary: return {"unit": foe.unit_id, "loss_line": false,
			"models": [{"slot": 0, "at": at, "wounds_left": left, "dead": left == 0}]}
	await CoreActivation.land_step(t.main, shooter, [told.call(1), told.call(0)], start, {})
	assert_bool(fallen.is_alive).override_failure_message("it came back: %s" % [t.lines]).is_false()
	assert_int(t.count("Enemy: a model left the table under the dice")).override_failure_message("%s" % [t.lines]).is_equal(0)
	assert_int(foe.get_alive_count()).is_equal(1)
