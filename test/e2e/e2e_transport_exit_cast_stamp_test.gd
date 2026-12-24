extends GdUnitTestSuite
## Leaving a transport is the unit's Advance and stamps `moved_round` and `act_moved_round` for the round. A spell cast
## afterwards must keep both stamps on the table and in the rules core: Melee Shrouding (GF and AoF army books 3.6.1)
## holds only while the unit has not moved this round, so the cut is gone after the exit.

const SPELLS := {"gf": ["battle_brothers", "Lightning Fog"], "aof": ["dark_elves", "Storm Wave"]}
const INCH := 0.0254

var _t: SkirmishTable
var _seer: GameUnit
var _foe: GameUnit
var _spell: Dictionary


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	_seer = null
	_foe = null
	_spell = {}


## `seat`: "H" two people, "S" against the computer, "G" the online guest (the guest's table).
func _board(sys: String, seat: String) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	var tray := Node3D.new()
	_t.main.add_child(tray)
	_t.main.opr_army_manager.army_trays[1] = tray
	var faction: String = SPELLS[sys][0]
	_seer = _t.unit(sys, 1, "Seer", 1, 3, -20.0, 0.0, {}, ["Caster(3)", "Melee Shrouding"])
	_foe = _t.unit(sys, 2, "Foe", 1, 12, -14.0, 0.0)
	_seer.unit_properties["faction_folder"] = faction
	_spell = SpellsRegistry.entry_for(sys, faction, SPELLS[sys][1])
	_seer.casts_current = int(_spell["threshold"])
	var truck := _t.unit(sys, 1, "Truck", 1, 6, -23.0, 0.0, {}, ["Transport(11)"])
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(_seer, truck, true)).is_true()
	assert_bool(await _t.start(_seer)).override_failure_message("\n".join(_t.lines)).is_true()
	_t.disembark(_seer, [Vector3(-19.0, 0.0, 0.0) * INCH])


func _said() -> String:
	return "\n".join(_t.lines)


@warning_ignore("unused_parameter")
func test_a_cast_after_the_exit_keeps_the_moved_stamps(sys: String, seat: String, test_parameters := [
		["gf", "H"], ["gf", "S"], ["gf", "G"], ["aof", "H"], ["aof", "S"], ["aof", "G"]]) -> void:
	await _board(sys, seat)
	assert_int(int(_seer.unit_properties.get("moved_round", -99))).override_failure_message("after the exit:\n" + _said()).is_equal(1)
	assert_int(int(_seer.unit_properties.get("act_moved_round", -99))).override_failure_message("after the exit:\n" + _said()).is_equal(1)
	await SoloHarness.cast(_t.main, _seer, _spell, [_foe])
	assert_int(int(_seer.unit_properties.get("moved_round", -99))).override_failure_message(
		"the cast overwrote the exit's moved_round stamp:\n" + _said()).is_equal(1)
	assert_int(int(_seer.unit_properties.get("act_moved_round", -99))).override_failure_message(
		"the cast overwrote the exit's act_moved_round stamp:\n" + _said()).is_equal(1)


@warning_ignore("unused_parameter")
func test_melee_shrouding_ends_after_the_exit_and_cast(sys: String, seat: String, test_parameters := [
		["gf", "H"], ["gf", "S"], ["gf", "G"], ["aof", "H"], ["aof", "S"], ["aof", "G"]]) -> void:
	await _board(sys, seat)
	await SoloHarness.cast(_t.main, _seer, _spell, [_foe])
	var band: Dictionary = CoreActivation.charge_band_vs(_t.main.solo_controller, _foe, _seer, 12.0)
	assert_array(band.get("shroud", [])).override_failure_message(
		"Melee Shrouding still cuts the charge after the moved unit cast:\n" + _said()).is_empty()
	assert_float(float(band.get("charge_band", 0.0))).override_failure_message(_said()).is_equal_approx(12.0, 0.01)
