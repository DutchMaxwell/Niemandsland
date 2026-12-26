extends GdUnitTestSuite
## GF / AoF Core Rules v3.6.1 p. 2, Hero: once the squad's models are gone the Hero is the unit, and a spell's record then
## lies on him while the table still names the squad: Quick Shot and the computer's check for a spell that is already on the
## target must read both. From rules version 199; a standing squad is read as before.

const HandWounds := preload("res://test/support/hand_wounds_facade.gd")
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 6, "count": 1, "rules": []}
const GUN := {"name": "Carbine", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const BOTS := {"kind": "debuff", "grants_rule": "Indirect", "duration": "once", "beneficiary": "attackers"}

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


## A squad of `player` with its Hero (the squad's only model off the table when `fallen`) and one enemy model `gap_in` away.
func _table(epoch: int, fallen: bool, player: int, gap_in: float) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(epoch)
	_squad = _t.unit("gf", player, "Squad", 1, 1, 0.0, 0.0, {"name": "Stick", "range_in": 0, "attacks": 1, "count": 1, "rules": []})
	_leader = _t.unit("gf", player, "Leader", 1, 6, 0.0, 1.5, GUN, ["Hero"])
	for u: GameUnit in [_squad, _leader]:
		u.unit_properties["faction_folder"] = "human_defense_force"
	EquipmentDistributor.attach_hero_to_unit(_leader, _squad)
	_foe = _t.unit("gf", 3 - player, "Foe", 1, 3, gap_in, 1.5, BLADE)
	if fallen:
		HandWounds.remove(_t.main, _squad.models[0])
		await _t.runner.simulate_frames(5)
		assert_int(_squad.get_alive_count()).is_equal(0)
	seed(7)
	_t.main.seed_tray_rng(3)


func _has(part: String) -> bool:
	return _t.lines.any(func(l: String) -> bool: return l.contains(part))


## A Quick Shot record on the lone Hero: his own, and the attackers' mark on him.
@warning_ignore("unused_parameter")
func test_quick_shot_reads_the_record_on_a_lone_hero(side: String, fallen: bool, epoch: int, allowed: bool,
		test_parameters := [["own", true, 199, true], ["mark", true, 199, true], ["own", false, 199, false],
		["mark", false, 199, false], ["mark", true, 198, false]]) -> void:
	await _table(epoch, fallen, 1, 20.0)
	var shooter := _squad if side == "own" else _foe
	var target: GameUnit = null if side == "own" else _squad
	assert_bool(CoreActivation.quick_shot(shooter, target)).is_false()
	SoloHarness.record_spell_mod(_t.main, _leader, "Test", {"grants_rule": "Quick Shot", "duration": "once",
		"beneficiary": "" if side == "own" else "attackers", "no_live_grant": true})
	assert_bool(CoreActivation.quick_shot(shooter, target)).is_equal(allowed)


## The computer does not cast a spell again that the lone Hero already carries. One token and 16 inches leave it one spell.
## (Below 199 it does not pick a lone Hero as a spell target at all.)
@warning_ignore("unused_parameter")
func test_the_computer_does_not_repeat_a_spell_on_a_lone_hero(fallen: bool, epoch: int, on: String, casts: bool,
		test_parameters := [[true, 199, "hero", false], [true, 199, "nobody", true], [false, 199, "squad", false]]) -> void:
	await _table(epoch, fallen, 1, 40.0)
	var seer := _t.unit("gf", 2, "Seer", 1, 3, 16.0, 1.5, GUN, ["Caster(3)"])
	seer.unit_properties["faction_folder"] = "robot_legions"
	seer.casts_current = 1
	_foe.is_activated = true
	if on != "nobody":
		SoloHarness.record_spell_mod(_t.main, _leader if on == "hero" else _squad, "Triangulation Bots", BOTS)
	assert_object(await SoloHarness.activate_one_ai(_t.main)).is_same(seer)
	assert_bool(_has("Triangulation Bots: cast roll")).override_failure_message("\n".join(_t.lines)).is_equal(casts)
