extends GdUnitTestSuite
## GF / AoF Core Rules v3.6.1 p. 2, Hero: once the squad's models are gone the Hero is the unit. A "once" speed spell on the Hero's
## own record is used up by the unit's move, as it is when the Hero is a unit of his own. From rules version 199.

const SHOCK := {"modifier": {"advance_in": 2, "rush_in": 4}, "duration": "once"}

const HandWounds := preload("res://test/support/hand_wounds_facade.gd")

var _t: SkirmishTable
var _squad: GameUnit
var _leader: GameUnit
var _foe: GameUnit
var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # teardown skips it where the scene is already gone


## A squad with its Hero who carries the spell; `fallen`: the squad's only model is taken off the table first.
func _started(epoch: int, fallen: bool) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(epoch)
	_squad = _t.unit("gf", 1, "Squad", 1, 1, 0.0, 0.0)
	_leader = _t.unit("gf", 1, "Leader", 1, 3, 0.0, 2.0, {}, ["Hero", "Caster(2)"])
	for u: GameUnit in [_squad, _leader]:
		u.unit_properties["faction_folder"] = "human_defense_force"
	_leader.casts_current = 0
	EquipmentDistributor.attach_hero_to_unit(_leader, _squad)
	_foe = _t.unit("gf", 2, "Foe", 1, 6, 8.0, 0.0)
	if fallen:
		HandWounds.remove(_t.main, _squad.models[0])
		await _t.runner.simulate_frames(5)
		assert_int(_squad.get_alive_count()).is_equal(0)
	_t.main._solo_record_spell_mod(_leader, "Shock Speed", SHOCK)
	assert_bool(await _t.start(_squad)).is_true()


func _walk() -> void:
	await _t.walk(_squad, -2.0, 0.0, CoreActivation.CAP_ADVANCE, _squad.get_alive_models() + _leader.models)


func _spells() -> Array:
	return _t.main._solo_spell_mods.get(_leader.get_instance_id(), []).map(func(r: Dictionary) -> String: return str(r.get("spell", "")))


func _spent_lines() -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains("\"Shock Speed\"") and l.contains("consumed (applies once)")).size()


## `used`: the record is gone and the log says so once; else it stays, unnamed.
func _assert_spell(used: bool) -> void:
	var said := "\n".join(_t.lines)
	assert_array(_spells()).override_failure_message(said).is_equal([] if used else ["Shock Speed"])
	assert_int(_spent_lines()).override_failure_message(said).is_equal(1 if used else 0)


@warning_ignore("unused_parameter")
func test_a_lone_heros_move_uses_up_his_speed_spell(how: String, epoch: int, fallen: bool, used: bool, test_parameters := [
		["move", 199, true, true], ["move", 198, true, false], ["move", 199, false, false],
		["charge", 199, true, true], ["charge", 198, true, false], ["charge", 199, false, false]]) -> void:
	await _started(epoch, fallen)
	if how == "move":
		await _walk()
		await _t.end(_squad)
	else:
		await SoloHarness.human_charge(_t.main, _squad, _foe, true)
	await _t.runner.simulate_frames(10)
	_assert_spell(used)


## The unit moves, then its Hero casts: the move used the spell, whichever door ends the activation.
func test_a_cast_after_the_move_still_leaves_it_used_once() -> void:
	await _started(199, true)
	await _walk()
	var spell: Dictionary = SpellsRegistry.entry_for("gf", "human_defense_force", "Expel Threat")
	_leader.casts_current = int(spell["threshold"])
	await SoloHarness.cast(_t.main, _squad, spell, [_foe], _leader)
	await _t.end(_squad)
	await _t.runner.simulate_frames(10)
	_assert_spell(true)


func test_a_move_taken_back_keeps_the_spell() -> void:
	await _started(199, true)
	await _walk()
	_t.main.undo_manager.undo()
	await _t.runner.simulate_frames(5)
	_assert_spell(false)
