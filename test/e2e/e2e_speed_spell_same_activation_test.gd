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


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A caster of player 1 at x -20, an enemy far away. It activates, and casts on itself when `cast`; the die is a six.
## `seat`: "H" one table, "S" solo, "O" online as the host, "G" as the guest. `joined`: it is the Hero of a squad and casts on it.
func _ready_seer(sys: String, seat: String, cast: bool, joined := false) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_seer = _t.unit(sys, 1, "Seer", 1, 3, -20.0, 0.0, {}, ["Caster(2)"])
	_t.unit(sys, 2, "Foe", 1, 3, 28.0, 0.0)
	_seer.unit_properties["faction_folder"] = SPELLS[sys][0]
	_seer.casts_current = int(SpellsRegistry.entry_for(sys, SPELLS[sys][0], SPELLS[sys][1])["threshold"])   # none left to boost with
	_mover = _seer
	if joined:
		_mover = _t.unit(sys, 1, "Guard", 2, 1, -20.0, 2.5)
		EquipmentDistributor.attach_hero_to_unit(_seer, _mover)
	assert_bool(await _t.start(_mover)).is_true()
	if cast:
		_six()
		await SoloHarness.cast(_t.main, _mover, SpellsRegistry.entry_for(sys, SPELLS[sys][0], SPELLS[sys][1]), [_mover], _seer)
		assert_int(_seer.casts_current).override_failure_message("\n".join(_t.lines)).is_equal(0)


func _six() -> void:
	for s in range(1, 1000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if rng.randi_range(1, 6) == 6:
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


## A Hero casts on the squad it has joined: the squad moves with the bonus.
func test_a_joined_hero_speeds_its_squad() -> void:
	await _ready_seer("aof", "H", true, true)
	assert_float(await _moved(7.5, CoreActivation.CAP_ADVANCE)).override_failure_message("\n".join(_t.lines)).is_equal_approx(7.5, 0.2)
