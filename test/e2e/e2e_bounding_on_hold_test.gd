extends GdUnitTestSuite
## The inches Wolfborn rolls when its unit is activated count on a Hold too (PENDING_EPOCH_BOUNDING_ON_HOLD): at the real table,
## with a unit from the real offline import and a real drag. Below 250 the same drag is a Rush.

const LIST := "res://test/fixtures/wolf_brothers_3000.json"
const EPOCH := 250

var _t: SkirmishTable
var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	AiActRecorder.rules_epoch = _epoch   # the older-game row must not leave its version to the next suite
	_t = null


## A started table: the list's Wolf Support Brothers (6 models, Heavy Flamers) 10" from a foe, activated (`shaken` first).
func _started(epoch: int, shaken := false) -> Array:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(epoch)
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LIST))
	data["units"] = (data["units"] as Array).filter(func(u: Dictionary) -> bool: return u["name"] == "Wolf Support Brothers")
	var am: OPRArmyManager = _t.main.opr_army_manager
	var army: OPRApiClient.OPRArmy = am.api_client.build_army_offline(data)
	army.player_id = 1
	army.faction_folder = "wolf_brothers"
	am.armies[1] = army
	await am.spawn_army(army)
	am.settle_spawn_drop()
	var wolves: GameUnit = am.get_game_units_for_player(1)[0]
	for i in wolves.models.size():
		(wolves.models[i] as ModelInstance).node.global_position = Vector3(-5.0, 0.0, 1.5 * i - 4.0) * SkirmishTable.INCH
	var foe := _t.unit("gf", 2, "Foe", 6, 3, 5.0, 0.0)
	wolves.is_shaken = shaken
	await _t.start(wolves)
	assert_bool(CoreActivation.rolled_inches(wolves) > 0.0).override_failure_message("\n".join(_t.lines)).is_equal(not shaken)
	return [wolves, foe]


func _held_lines() -> Array:
	return _t.lines.filter(func(l: String) -> bool: return l.begins_with("Wolfborn: ") and l.ends_with("and still holds"))


## A real drag of 0.8" (inside any roll) under Rush: from 250 the unit holds, so it may shoot.
func test_a_rush_inside_the_roll_holds_and_shoots(epoch: int, holds: bool, test_parameters := [[EPOCH, true], [EPOCH - 1, false]]) -> void:
	var units := await _started(epoch)
	var wolves: GameUnit = units[0]
	await _t.walk(wolves, -0.8, 0.0, CoreActivation.CAP_RUSH)
	assert_int(CoreActivation.human_shot_mode(_t.main, wolves)).is_equal(AiDecision.Action.HOLD if holds else AiDecision.Action.RUSH)
	await _t.aim(wolves, units[1])
	var said := "\n".join(_t.lines) + "\ntoast: " + _t.toast_text()
	assert_int(_held_lines().size()).override_failure_message(said).is_equal(1 if holds else 0)
	assert_bool(_t.lines.any(func(l: String) -> bool: return "fires" in l)).override_failure_message(said).is_equal(holds)


## A Charge picked and not used is a Rush before the table asks for the shot mode, as in the shot itself.
func test_a_step_inside_the_roll_with_charge_picked_is_a_hold() -> void:
	var units := await _started(EPOCH)
	var wolves: GameUnit = units[0]
	await _t.walk(wolves, -0.8, 0.0, CoreActivation.CAP_CHARGE)
	assert_int(CoreActivation.human_shot_mode(_t.main, wolves)).override_failure_message("\n".join(_t.lines)).is_equal(AiDecision.Action.HOLD)


## A drag past the roll is the declared move as before.
func test_a_drag_past_the_roll_is_an_advance() -> void:
	var units := await _started(EPOCH)
	var wolves: GameUnit = units[0]
	await _t.walk(wolves, -(CoreActivation.rolled_inches(wolves) + 1.0), 0.0, CoreActivation.CAP_ADVANCE)
	assert_int(CoreActivation.human_shot_mode(_t.main, wolves)).is_equal(AiDecision.Action.ADVANCE)
	await _t.end(wolves)
	assert_array(_held_lines()).is_empty()


## Out and home again walks further than the roll: it is the Rush that was declared, and a Rush does not shoot. Below 250
## the two ends speak, as that game was recorded.
func test_a_rush_out_and_back_past_the_roll_does_not_shoot(epoch: int, shoots: bool, test_parameters := [[EPOCH, false], [EPOCH - 1, true]]) -> void:
	var units := await _started(epoch)
	var wolves: GameUnit = units[0]
	var leg := CoreActivation.rolled_inches(wolves) * 0.75
	await _t.walk(wolves, -leg, 0.0, CoreActivation.CAP_RUSH)
	await _t.walk(wolves, leg, 0.0, CoreActivation.CAP_RUSH)
	await _t.aim(wolves, units[1])
	var said := "\n".join(_t.lines) + "\ntoast: " + _t.toast_text()
	assert_bool(_t.lines.any(func(l: String) -> bool: return "fires" in l)).override_failure_message(said).is_equal(shoots)
	assert_array(_held_lines()).is_empty()


## Ending without a shot says it once and keeps the unit counted as moved.
func test_ending_after_the_step_says_it_once() -> void:
	var units := await _started(EPOCH)
	var wolves: GameUnit = units[0]
	await _t.walk(wolves, -0.8, 0.0, CoreActivation.CAP_ADVANCE)
	await _t.end(wolves)
	var said := "\n".join(_t.lines)
	assert_int(_held_lines().size()).override_failure_message(said).is_equal(1)
	assert_int(int(wolves.unit_properties.get("moved_round", -1))).override_failure_message(said).is_equal(1)
	assert_float((wolves.models[0] as ModelInstance).node.global_position.x / SkirmishTable.INCH).is_equal_approx(-5.8, 0.1)


func test_a_shaken_unit_rolls_nothing() -> void:
	await _started(EPOCH, true)
	assert_array(_t.lines.filter(func(l: String) -> bool: return l.begins_with("Wolfborn: "))).is_empty()
