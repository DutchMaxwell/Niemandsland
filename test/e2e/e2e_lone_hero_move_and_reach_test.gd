extends GdUnitTestSuite
## GF / AoF Core Rules v3.6.1 p. 2, Hero: once the squad's models are gone the Hero is the unit. What the table says about a move
## names his rules, and what it says about reach counts only the guns somebody still carries. From rules version 199.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const HandWounds := preload("res://test/support/hand_wounds_facade.gd")
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const PISTOL := {"name": "Pistol", "range_in": 6, "attacks": 1, "count": 1, "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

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


## A squad of one model with its Hero; `dead` is the member taken off the table before anything happens.
func _table(epoch: int, squad_gun: Dictionary, hero_gun: Dictionary, dead: String, rules: Array = []) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(epoch)
	_squad = _t.unit("gf", 1, "Squad", 1, 1, 0.0, 0.0, squad_gun)
	_leader = _t.unit("gf", 1, "Leader", 1, 3, 0.0, 2.0, hero_gun, ["Hero"] + rules)
	for u: GameUnit in [_squad, _leader]:
		u.unit_properties["faction_folder"] = "human_defense_force"
	EquipmentDistributor.attach_hero_to_unit(_leader, _squad)
	_foe = _t.unit("gf", 2, "Foe", 1, 6, 13.0, 0.0)
	if dead != "":
		var gone: GameUnit = _squad if dead == "squad" else _leader
		HandWounds.remove(_t.main, gone.models[0])
		await _t.runner.simulate_frames(5)
		assert_int(gone.get_alive_count()).is_equal(0)
	assert_bool(await _t.start(_squad)).is_true()


## The Hero's own rules on the lines of the unit's move. Below 199 the table reads the squad's record, as before.
@warning_ignore("unused_parameter")
func test_the_move_lines_name_a_lone_heros_rules(epoch: int, named: bool, test_parameters := [[199, true], [198, false]]) -> void:
	await _table(epoch, BLADE, BLADE, "squad", ["Fast", "Flying"])
	await _t.main.solo_begin_auto(_squad, AiDecision.Action.CHARGE)   # the card's Auto charge: a preview click, then the go
	await _t.prepare_pick(_foe)
	for click in 2:
		assert_bool(await SoloHarness.click_target(_t.main, _foe)).is_true()
		await _t.runner.simulate_frames(10)
	await E2EBoot.settle(get_tree())
	var said := "\n".join(_t.lines)
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("move bands widened by Fast"))).override_failure_message(said).is_equal(named)
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.begins_with("Flying: moves through"))).override_failure_message(said).is_equal(named)


## The Foe stands 13" away: inside the fallen member's 24", outside the living one's gun. The line a hover draws counts no model,
## the reach preview is the living gun's, and the click says what is missing.
@warning_ignore("unused_parameter")
func test_the_guns_of_the_fallen_reach_nothing(squad_gun: Dictionary, hero_gun: Dictionary, dead: String, reach: int, refusal: String,
		test_parameters := [
			[RIFLE, PISTOL, "squad", 6, "out of range"],
			[RIFLE, BLADE, "squad", 0, "no ranged weapons"],
			[BLADE, RIFLE, "hero", 0, "no ranged weapons"],
			[PISTOL, RIFLE, "hero", 6, "out of range"]]) -> void:
	await _table(199, squad_gun, hero_gun, dead)
	assert_int(AiArchetype.max_range_inches(_t.main._solo_all_weapons(_squad))).is_equal(reach)
	await _t.aim(_squad, _foe)
	var said := "\n".join(_t.lines)
	assert_str(said).contains("Foe: " + refusal)
	await _t.main.solo_begin_targeting(_squad, false)
	assert_int(_t.main._solo_hover_sighted_count(_squad, _foe)).override_failure_message("the green line counts a gun nobody carries").is_equal(0)
