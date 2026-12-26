extends GdUnitTestSuite
## The log line "move bands widened by ..." of a player's move names the rule whose free inches the unit rolled when its activation
## started, and no other rule of that family. A rule cast after the start gives this move nothing, so the line leaves it out.
## Before the start of an activation the range rings show the best roll, so the line names the rules the unit has, as before.
## Real: the main scene, the card's Activate and End, the table's cast and drag. GF and AoF.

const ADVANCE := CoreActivation.CAP_ADVANCE
const LINE := "Seer: move bands widened by "

var _t: SkirmishTable
var _seer: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _table(seat: String, sys: String, book: String, rules: Array) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_seer = _t.unit(sys, 1, "Seer", 1, 9, -10.0, 0.0, {}, ["Caster(3)"] + rules)
	_foe = _t.unit(sys, 2, "Foe", 1, 9, 10.0, 0.0)
	_seer.unit_properties["faction_folder"] = book
	_seer.casts_current = 0


func _said() -> String:
	return "\n".join(_t.lines)


## The names after the line's head, one entry per line.
func _named() -> Array:
	return _t.lines.filter(func(l: String) -> bool: return l.begins_with(LINE)).map(func(l: String) -> String: return l.trim_prefix(LINE))


func _start(gu: GameUnit) -> void:
	assert_bool(await _t.start(gu)).override_failure_message(_said()).is_true()


func _cast(sys: String, book: String, spell: String) -> void:
	for s in range(1, 1000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if rng.randi_range(1, 6) == 6:
			_t.main.seed_tray_rng(s)
			break
	await SoloHarness.cast(_t.main, _seer, SpellsRegistry.entry_for(sys, book, spell), [_seer])


## The spell comes after the start: this move has the printed rule's roll only, the next activation rolls the lent one.
@warning_ignore("unused_parameter")
func test_the_line_names_the_rule_that_rolled(seat: String, sys: String, book: String, spell: String, printed: String, lent: String,
		test_parameters := [
		["H", "gf", "elven_jesters", "Shadow Dance", "Rapid Blink", "Enhanced Rapid Blink"],
		["H", "aof", "deep_sea_elves", "Power Wave", "Wave-Step", "Enhanced Wave-Step"],
		["S", "gf", "elven_jesters", "Shadow Dance", "Rapid Blink", "Enhanced Rapid Blink"],
		["O", "gf", "elven_jesters", "Shadow Dance", "Rapid Blink", "Enhanced Rapid Blink"]]) -> void:
	await _table(seat, sys, book, [printed])
	_seer.casts_current = int(SpellsRegistry.entry_for(sys, book, spell)["threshold"])
	await _start(_seer)
	await _cast(sys, book, spell)
	assert_int(_t.count("\"%s\" token placed on Seer" % spell)).override_failure_message("the spell landed:\n" + _said()).is_equal(1)
	await _t.walk(_seer, 0.0, 5.0, ADVANCE)
	assert_array(_named()).override_failure_message("cast too late for this move:\n" + _said()).is_equal([printed])
	await _t.end(_seer)
	if seat != "H":
		return
	await _start(_foe)
	await _t.end(_foe)
	await _t.main._do_next_round(1)
	await _start(_seer)
	assert_int(_t.count("%s: Seer rolled" % lent)).override_failure_message(_said()).is_equal(1)
	await _t.walk(_seer, 0.0, 5.0, ADVANCE)
	assert_array(_named()).override_failure_message("only the rule that rolled:\n" + _said()).is_equal([printed, lent])
	await _t.end(_seer)


## Without the family a spell that comes after the start leaves the line away: nothing widened this move.
func test_a_late_rule_alone_writes_no_line() -> void:
	await _table("H", "gf", "elven_jesters", [])
	_seer.casts_current = int(SpellsRegistry.entry_for("gf", "elven_jesters", "Shadow Dance")["threshold"])
	await _start(_seer)
	await _cast("gf", "elven_jesters", "Shadow Dance")
	await _t.walk(_seer, 0.0, 5.0, ADVANCE)
	assert_int(_t.count("Seer moves 5\"")).override_failure_message(_said()).is_equal(1)
	assert_array(_named()).override_failure_message(_said()).is_empty()
	await _t.end(_seer)


## A roll kept by an older save has no name in it: the line names the rules the unit has.
func test_a_roll_without_a_name_keeps_the_units_rules() -> void:
	await _table("H", "gff", "wolf_brothers", ["Wolfborn"])
	await _start(_seer)
	var roll: Dictionary = (_seer.unit_properties["bounding_roll"] as Dictionary).duplicate()
	roll.erase("rule")
	_seer.unit_properties["bounding_roll"] = roll
	await _t.walk(_seer, 0.0, 5.0, ADVANCE)
	assert_array(_named()).override_failure_message(_said()).is_equal(["Wolfborn"])
	await _t.end(_seer)
