extends GdUnitTestSuite
## A caster gives its own unit a speed spell ("next time the effect would apply": +2" when it advances, +4" when it rushes or
## charges) and moves in the same activation: this move is the next time (GF / GFF / AoF / AoFS army books 3.6.1).
## Real: the main scene, the card's Activate, the table's cast, the real drag, the card's End.

const INCH := 0.0254
const SPELLS := {"gf": ["human_inquisition", "Shock Speed"], "gff": ["human_inquisition", "Shock Speed"],
	"aof": ["shadow_stalkers", "Combat Possession"], "aofs": ["merchant_unions", "Strengthen Legs"]}

var _t: SkirmishTable
var _seer: GameUnit
var _mover: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A caster of player 1 at x -20, an enemy far away. It activates, and casts on itself when `cast`; the die is a six.
## `seat`: "H" one table, "S" solo, "O" online as the host, "G" as the guest. `joined`: it is the Hero of a squad and casts on it.
## `inside`: it starts in a transport and leaves it.
func _ready_seer(sys: String, seat: String, cast: bool, joined := false, inside := false) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_seer = _t.unit(sys, 1, "Seer", 1, 3, -20.0, 0.0, {}, ["Caster(2)"])
	_foe = _t.unit(sys, 2, "Foe", 1, 3, 28.0, 0.0)
	_seer.unit_properties["faction_folder"] = SPELLS[sys][0]
	_seer.casts_current = int(SpellsRegistry.entry_for(sys, SPELLS[sys][0], SPELLS[sys][1])["threshold"])   # none left to boost with
	_mover = _seer
	if joined:
		_mover = _t.unit(sys, 1, "Guard", 2, 1, -20.0, 2.5)
		EquipmentDistributor.attach_hero_to_unit(_seer, _mover)
	if inside:
		var truck := _t.unit(sys, 1, "Truck", 1, 6, -23.0, 0.0, {}, ["Transport(11)"])
		assert_bool(_t.main.opr_army_manager.set_unit_embarked(_seer, truck, true)).is_true()
	assert_bool(await _t.start(_mover)).is_true()
	if inside:
		_t.disembark(_seer)
		assert_object(_t.main.opr_army_manager.transport_of(_seer)).override_failure_message("\n".join(_t.lines)).is_null()
	if cast:
		_six()
		await SoloHarness.cast(_t.main, _mover, SpellsRegistry.entry_for(sys, SPELLS[sys][0], SPELLS[sys][1]), [_mover], _seer)
		assert_int(_seer.casts_current).override_failure_message("\n".join(_t.lines)).is_equal(0)


func _six() -> void:
	_face(6)


func _face(face: int) -> void:
	for s in range(1, 1000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if rng.randi_range(1, 6) == face:
			_t.main.seed_tray_rng(s)
			return


## How far the drag of `inches` under `cap` took the unit's first model.
func _moved(inches: float, cap: int) -> float:
	var node: Node3D = (_mover.models[0] as ModelInstance).node
	var from := node.global_position
	await _t.walk(_mover, inches, 0.0, cap)
	return node.global_position.distance_to(from) / INCH


@warning_ignore("unused_parameter")
func test_the_move_after_the_speed_spell(sys: String, seat: String, cap: int, inches: float, cast: bool, test_parameters := [
		["gff", "H", CoreActivation.CAP_ADVANCE, 7.5, false], ["gff", "H", CoreActivation.CAP_ADVANCE, 7.5, true],
		["gff", "H", CoreActivation.CAP_RUSH, 15.5, false], ["gff", "H", CoreActivation.CAP_RUSH, 15.5, true],
		["gff", "H", CoreActivation.CAP_RUSH, 16.5, true], ["gff", "S", CoreActivation.CAP_RUSH, 15.5, true],
		["gff", "O", CoreActivation.CAP_ADVANCE, 7.5, true], ["gff", "G", CoreActivation.CAP_ADVANCE, 7.5, true],
		["gf", "H", CoreActivation.CAP_ADVANCE, 7.5, true], ["aof", "H", CoreActivation.CAP_ADVANCE, 7.5, true],
		["aofs", "H", CoreActivation.CAP_ADVANCE, 7.5, true]]) -> void:
	await _ready_seer(sys, seat, cast)
	var moved := await _moved(inches, cap)
	var log := "\n".join(_t.lines)
	if not cast or inches > 16.0:
		assert_float(moved).override_failure_message(log).is_less(0.5)
		return
	assert_float(moved).override_failure_message(log).is_equal_approx(inches, 0.2)
	await _t.end(_seer)
	log = "\n".join(_t.lines)
	assert_int(_t.count("\"%s\" on Seer is consumed (applies once)" % SPELLS[sys][1])).override_failure_message(log).is_equal(1)
	assert_float((_seer.models[0] as ModelInstance).node.global_position.x / INCH).is_equal_approx(-20.0 + inches, 0.2)


func _speed_records() -> int:
	return (_t.main._solo_spell_mods.get(_mover.get_instance_id(), []) as Array).filter(
		func(r: Dictionary) -> bool: return str(r["spell"]) == SPELLS[str(_mover.unit_properties["game_system"])][1]).size()


## Cast after the move, before attacking: this move is over, so the spell waits. The End keeps it, one line says so, and the
## unit's activation of the next round moves with it and spends it.
@warning_ignore("unused_parameter")
func test_a_speed_spell_after_the_move_waits_for_the_next_one(sys: String, seat: String, test_parameters := [
		["gf", "H"], ["gff", "H"], ["aof", "H"], ["aofs", "H"], ["gff", "S"], ["gff", "O"], ["gff", "G"]]) -> void:
	await _ready_seer(sys, seat, false)
	assert_float(await _moved(5.0, CoreActivation.CAP_ADVANCE)).is_equal_approx(5.0, 0.2)
	await _cast_and_wait(sys, seat)


## Leaving a transport is the unit's Advance, so a speed spell cast after it waits as well, though nobody walked since.
@warning_ignore("unused_parameter")
func test_a_speed_spell_after_leaving_a_transport_waits_too(sys: String, seat: String, test_parameters := [
		["gf", "H"], ["aof", "H"], ["gff", "S"], ["gff", "O"], ["gff", "G"]]) -> void:
	await _ready_seer(sys, seat, false, false, true)
	await _cast_and_wait(sys, seat)


func _cast_and_wait(sys: String, seat: String) -> void:
	_six()
	await SoloHarness.cast(_t.main, _seer, SpellsRegistry.entry_for(sys, SPELLS[sys][0], SPELLS[sys][1]), [_seer])
	assert_int(_speed_records()).override_failure_message("\n".join(_t.lines)).is_equal(1)
	await _t.end(_seer)
	var log := "\n".join(_t.lines)
	assert_int(_t.count("%s on Seer: cast after the move, it counts for the next one" % SPELLS[sys][1])).override_failure_message(log).is_equal(1)
	var consumed := "\"%s\" on Seer is consumed (applies once)" % SPELLS[sys][1]
	assert_int(_t.count(consumed)).override_failure_message(log).is_equal(0)
	assert_int(_speed_records()).override_failure_message(log).is_equal(1)
	if seat != "H":
		return
	assert_bool(await _t.start(_foe)).is_true()   # the other side has its turn, so player 1 opens the next round
	await _t.end(_foe)
	await _t.main._do_next_round(1)
	assert_bool(await _t.start(_seer)).is_true()
	assert_float(await _moved(7.5, CoreActivation.CAP_ADVANCE)).override_failure_message("\n".join(_t.lines)).is_equal_approx(7.5, 0.2)
	await _t.end(_seer)
	assert_int(_t.count(consumed)).override_failure_message("\n".join(_t.lines)).is_equal(1)
	assert_int(_speed_records()).is_equal(0)


## A Hero casts on the squad it has joined: the squad moves with the bonus.
func test_a_joined_hero_speeds_its_squad() -> void:
	await _ready_seer("aof", "H", true, true)
	assert_float(await _moved(7.5, CoreActivation.CAP_ADVANCE)).override_failure_message("\n".join(_t.lines)).is_equal_approx(7.5, 0.2)


## A squad and its joined Hero, both casters with `tokens` (0: enough for one speed spell), and an enemy `foe_x` inches along the row.
func _two_casters(sys: String, foe_x := 28.0, tokens := 0) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_seer = _t.unit(sys, 1, "Seer", 1, 3, -20.0, 0.0, {}, ["Caster(2)"])
	_mover = _t.unit(sys, 1, "Guard", 2, 1, -20.0, 2.5, {}, ["Caster(2)"])
	_foe = _t.unit(sys, 2, "Foe", 1, 3, foe_x, 0.0)
	EquipmentDistributor.attach_hero_to_unit(_seer, _mover)
	for u: GameUnit in [_seer, _mover]:
		u.unit_properties["faction_folder"] = SPELLS[sys][0]
		u.casts_current = tokens if tokens > 0 else int(SpellsRegistry.entry_for(sys, SPELLS[sys][0], SPELLS[sys][1])["threshold"])
	assert_bool(await _t.start(_mover)).is_true()


## `caster` casts `spell` at `target`, the die shows `face`; nobody boosts.
func _cast_by(caster: GameUnit, face: int, spell: String, target: GameUnit) -> void:
	var sys := str(_mover.unit_properties["game_system"])
	var done := [false]
	var run := func() -> void:
		_face(face)
		await SoloHarness.cast(_t.main, _mover, SpellsRegistry.entry_for(sys, SPELLS[sys][0], spell), [target], caster)
		done[0] = true
	run.call()
	while not done[0]:
		for n in _t.main.get_children():
			if n is InterferenceDialog and not n.is_queued_for_deletion():
				for c in n.get_children():
					if c is PromptCard:
						(c as PromptCard).resolve(0)
		await _t.main.get_tree().process_frame


## The squad and its Hero cast the SAME speed spell, one before the move and one after it: the move uses the first, the second
## waits for the next move, and no line calls it a second of the same. A second cast that fails leaves nothing to wait.
@warning_ignore("unused_parameter")
func test_the_same_speed_spell_before_and_after_the_move(sys: String, face: int, test_parameters := [
		["gf", 6], ["aof", 6], ["gf", 1]]) -> void:
	await _two_casters(sys)
	var spell: String = SPELLS[sys][1]
	await _cast_by(_seer, 6, spell, _mover)
	assert_float(await _moved(7.5, CoreActivation.CAP_ADVANCE)).override_failure_message("\n".join(_t.lines)).is_equal_approx(7.5, 0.2)
	await _cast_by(_mover, face, spell, _mover)
	await _t.end(_mover)
	var log := "\n".join(_t.lines)
	var lands := int(face == 6)
	assert_array([_seer.casts_current, _mover.casts_current]).override_failure_message(log).is_equal([0, 0])
	var consumed := "\"%s\" on Guard is consumed (applies once)" % spell
	assert_int(_t.count("%s on Guard: cast after the move, it counts for the next one" % spell)).override_failure_message(log).is_equal(lands)
	assert_int(_t.count("\"%s\" on Guard is already active" % spell)).override_failure_message(log).is_equal(0)
	assert_int(_t.count(consumed)).override_failure_message(log).is_equal(1)
	assert_int(_speed_records()).override_failure_message(log).is_equal(lands)
	if lands == 0:
		return
	assert_bool(await _t.start(_foe)).is_true()
	await _t.end(_foe)
	await _t.main._do_next_round(1)
	assert_bool(await _t.start(_mover)).is_true()
	assert_float(await _moved(7.5, CoreActivation.CAP_ADVANCE)).override_failure_message("\n".join(_t.lines)).is_equal_approx(7.5, 0.2)
	await _t.end(_mover)
	assert_int(_t.count(consumed)).override_failure_message("\n".join(_t.lines)).is_equal(2)
	assert_int(_speed_records()).is_equal(0)


## A second of the same spell that finds the first still unused does not stack, and says so: both before the move, both after it.
@warning_ignore("unused_parameter")
func test_a_second_of_the_same_speed_spell_does_not_stack(after_move: bool, test_parameters := [[false], [true]]) -> void:
	await _two_casters("gf")
	if after_move:
		assert_float(await _moved(5.0, CoreActivation.CAP_ADVANCE)).is_equal_approx(5.0, 0.2)
	await _cast_by(_seer, 6, "Shock Speed", _mover)
	await _cast_by(_mover, 6, "Shock Speed", _mover)
	if not after_move:
		assert_float(await _moved(7.5, CoreActivation.CAP_ADVANCE)).override_failure_message("\n".join(_t.lines)).is_equal_approx(7.5, 0.2)
	await _t.end(_mover)
	var log := "\n".join(_t.lines)
	assert_int(_t.count("\"Shock Speed\" on Guard is already active")).override_failure_message(log).is_equal(1)
	assert_int(_t.count("\"Shock Speed\" on Guard is consumed (applies once)")).override_failure_message(log).is_equal(0 if after_move else 1)
	assert_int(_speed_records()).override_failure_message(log).is_equal(1 if after_move else 0)


## A mark on an enemy, cast twice around the move, is no speed spell: it keeps its sentence and its one record.
func test_a_mark_cast_twice_keeps_its_sentence() -> void:
	await _two_casters("gf", -6.0, 2)
	await _cast_by(_seer, 6, "Calculated Foresight", _foe)
	assert_float(await _moved(2.0, CoreActivation.CAP_ADVANCE)).is_equal_approx(2.0, 0.2)
	await _cast_by(_mover, 6, "Calculated Foresight", _foe)
	await _t.end(_mover)
	var log := "\n".join(_t.lines)
	assert_int(_t.count("\"Calculated Foresight\" on Foe is already active")).override_failure_message(log).is_equal(1)
	assert_int((_t.main._solo_spell_mods.get(_foe.get_instance_id(), []) as Array).size()).override_failure_message(log).is_equal(1)
