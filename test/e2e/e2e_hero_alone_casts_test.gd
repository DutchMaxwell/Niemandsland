extends GdUnitTestSuite
## A joined Hero whose unit has no own model left is the unit (GF / AoF Core Rules v3.6.1 p. 2, Hero): it casts its own spells
## with its own tokens, its unit is a legal friendly target of them, and an enemy may cast at it.
## Real: the main scene, the card's Activate, the target list of the spell card, the table's cast, a whole computer turn.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
## The book, a spell of price 1 at an enemy, one at a friendly unit.
const BOOKS := {"gf": ["human_inquisition", "Expel Threat", "Shock Speed"], "aof": ["high_elves", "Arcane Blast", "Path to Glory"]}

var _t: SkirmishTable
var _guard: GameUnit
var _seer: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## `side`'s Guard (two models) with the joined Seer, a Caster(3), 8 inches from the enemy Foe. `alone` = the Guard's own models are gone.
func _table(sys: String, seat: String, side: int, alone: bool) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_foe = _t.unit(sys, 3 - side, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_guard = _t.unit(sys, side, "Guard", 2, 1, 0.0, 1.5, BLADE)
	_seer = _t.unit(sys, side, "Seer", 1, 3, 0.0, 0.0, BLADE, ["Hero", "Caster(3)"])
	for u: GameUnit in [_foe, _guard, _seer]:
		u.unit_properties["faction_folder"] = BOOKS[sys][0]
	_seer.casts_current = 3 if seat == "S" else 1   # the price of a player's spell: no token is left that asks for a boost
	EquipmentDistributor.attach_hero_to_unit(_seer, _guard)
	if alone:
		for m: ModelInstance in _guard.models:
			m.is_alive = false


func _spell(sys: String, k: int) -> Dictionary:
	return SpellsRegistry.entry_for(sys, BOOKS[sys][0], BOOKS[sys][k]).duplicate(true)


func _log() -> String:
	return "\n".join(_t.lines)


@warning_ignore("unused_parameter")
func test_a_player_casts_with_the_hero(sys: String, alone: bool,
		test_parameters := [["gf", false], ["gf", true], ["aof", false], ["aof", true]]) -> void:
	await _table(sys, "H", 1, alone)
	assert_bool(await _t.start(_guard)).is_true()
	assert_object(RadialMenu._caster_member_of(_guard)).is_same(_seer)
	assert_array(_t.main.solo_controller.spell_candidates(_guard, _spell(sys, 1), 1, 2)).contains([_foe])
	await SoloHarness.cast(_t.main, _guard, _spell(sys, 1), [_foe], _seer)
	assert_int(_seer.casts_current).override_failure_message(_log()).is_equal(0)
	assert_str(_log()).contains("Seer (with Guard) casts %s at Foe" % BOOKS[sys][1])


## The unit itself is a legal target of its Hero's friendly spell, and the effect stands on the Hero.
@warning_ignore("unused_parameter")
func test_a_friendly_spell_reaches_the_hero(sys: String, alone: bool,
		test_parameters := [["gf", false], ["gf", true], ["aof", false], ["aof", true]]) -> void:
	await _table(sys, "H", 1, alone)
	assert_bool(await _t.start(_guard)).is_true()
	var cands: Array = _t.main.solo_controller.spell_candidates(_guard, _spell(sys, 2), 1, 2)
	assert_array(cands.map(func(u: GameUnit) -> String: return u.get_name())).is_equal(["Guard"])
	await SoloHarness.cast(_t.main, _guard, _spell(sys, 2), [_guard], _seer)
	assert_int(_seer.casts_current).override_failure_message(_log()).is_equal(0)
	assert_str(_log()).not_contains("fizzles")


## An enemy caster may aim at the unit whose Hero stands alone, and the cast finds it.
@warning_ignore("unused_parameter")
func test_an_enemy_casts_at_the_hero(alone: bool, test_parameters := [[false], [true]]) -> void:
	await _table("gf", "H", 2, alone)
	var witch := _t.unit("gf", 1, "Witch", 1, 3, 4.0, 0.0, BLADE, ["Caster(3)"])
	witch.unit_properties["faction_folder"] = BOOKS["gf"][0]
	witch.casts_current = 1
	_seer.casts_current = 0   # no token is left that asks its player to disturb the spell
	assert_bool(await _t.start(witch)).is_true()
	var cands: Array = _t.main.solo_controller.spell_candidates(witch, _spell("gf", 1), 1, 2)
	assert_array(cands.map(func(u: GameUnit) -> String: return u.get_name())).is_equal(["Guard"])
	await SoloHarness.cast(_t.main, witch, _spell("gf", 1), [_guard], witch)
	assert_str(_log()).contains("Witch casts Expel Threat at %s" % ("Seer" if alone else "Guard")).not_contains("fizzles")


## A whole computer turn: the plan, the payment, the core's cast. Alone, the Hero is picked as a unit of its own.
@warning_ignore("unused_parameter")
func test_the_computer_casts_with_the_hero(sys: String, alone: bool,
		test_parameters := [["gf", false], ["gf", true], ["aof", false], ["aof", true]]) -> void:
	await _table(sys, "S", 2, alone)
	_foe.is_activated = true
	_t.main.seed_tray_rng(1)
	SoloHarness.fast(_t.main)
	assert_object(await SoloHarness.activate_one_ai(_t.main)).is_same(_seer if alone else _guard)
	var casts: Array = (_t.main.solo_controller.last_report as Dictionary).get("casts", [])
	assert_array(casts).override_failure_message(_log()).is_not_empty()
	assert_int(_seer.casts_current).override_failure_message(_log()).is_less(3)
	assert_str(_log()).contains("Seer casts" if alone else "Seer (with Guard) casts")
