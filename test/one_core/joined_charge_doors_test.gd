extends GdUnitTestSuite
## A joined Hero and his squad charge each with their own distance at the table too (GF / AoF Core Rules v3.6.1 p. 2, Hero;
## `openspec/changes/joined-model-movement`): what the computer and the player's automatic charge may declare, and where the
## models then stand. Real: the main scene, joined game units, the table's capture, the NmlCore extension.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const EPOCH := 248
const FAST := ["Fast"]

var _runner: GdUnitSceneRunner
var _root_before: Array
var _main: Node
var _sc: SoloController
var _epoch: int
var _squad: GameUnit
var _hero: GameUnit
var _foe: GameUnit


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	_sc = _main.solo_controller


func after_test() -> void:
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(player: int, uname: String, at: Array, rules: Array) -> GameUnit:
	var u := Boot.make_unit(_main, player, uname, at.map(func(p: Vector2) -> Vector3: return Vector3(p.x, 0, p.y) * INCH))
	u.unit_properties.merge({"game_system": "aof", "faction_folder": "high_elves", "special_rules": rules})
	var blade := OPRApiClient.OPRWeapon.new()
	blade.name = "Blade"
	blade.attacks = 1
	blade.count = at.size()
	var data := OPRApiClient.OPRUnit.new()
	data.weapons.assign([blade])
	u.source_type = "opr"
	u.source_data = data
	_sc.army_manager.game_units[u.unit_id] = u
	return u


## Two models and their Hero in one rank, one enemy `gap` inches between the bases in front of the Hero (`hero_front`) or of
## the first of the squad.
## `behind`: one file instead, the Hero as its last man.
func _table(squad: Array, hero: Array, hero_front: bool, gap: float, player := 2, book := "high_elves", behind := false) -> void:
	_squad = _unit(player, "Squad", [Vector2(0, 0), Vector2(-1.8, 0) if behind else Vector2(0, 1.5)], squad)
	_hero = _unit(player, "Hero", [Vector2(-3.6, 0) if behind else Vector2(0, 3)], ["Hero"] + hero)
	for u: GameUnit in [_squad, _hero]:
		u.unit_properties["faction_folder"] = book
	EquipmentDistributor.attach_hero_to_unit(_hero, _squad)
	var bases := 2.0 * SoloController.model_base_radius_m(_squad.models[0]) / INCH
	_foe = _unit(3 - player, "Foe", [Vector2(gap + bases, 3.0 if hero_front else 0.0)], [])


func _at(u: GameUnit) -> Array:
	return u.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)


## The furthest any model of `u` stands from `was`, in inches.
func _walked(u: GameUnit, was: Array) -> float:
	var far := 0.0
	for i in was.size():
		far = maxf(far, Vector2(_at(u)[i].x - was[i].x, _at(u)[i].z - was[i].z).length() / INCH)
	return far


## 13 inches: one Fast member is enough, whoever he is. One epoch below the squad's distance decides.
func test_the_member_with_the_distance_makes_the_charge_legal(squad: Array, hero: Array, hero_front: bool, before: bool,
		test_parameters := [[[], FAST, true, false], [FAST, [], false, true], [[], [], false, false]]) -> void:
	_table(squad, hero, hero_front, 13.0)
	for epoch in [EPOCH - 1, EPOCH]:
		AiActRecorder.rules_epoch = epoch
		var reach := 16.0 if FAST in [squad] else 12.0
		var legal: bool = before if epoch < EPOCH else not (squad + hero).is_empty()
		var why := _sc.charge_illegal_why(_squad, _foe, reach)
		assert_bool(why.is_empty()).override_failure_message("%s %s at %d: %s" % [squad, hero, epoch, why]).is_equal(legal)


## Nobody lends his reach. The Fast Hero in front could touch an enemy 15.5 inches away, but the squad cannot stay with him; the
## Fast Hero at the end of the file is more than his 16 inches away, though the plain man in front is only 13. Neither the
## table's check nor the player's automatic charge nor a charge the computer has picked goes through.
func test_nobody_lends_his_reach(behind: bool, gap: float, test_parameters := [[false, 15.5], [true, 13.0]]) -> void:
	AiActRecorder.rules_epoch = EPOCH
	_table([], FAST, not behind, gap, 2, "high_elves", behind)
	assert_str(_sc.charge_illegal_why(_squad, _foe, 12.0)).is_not_empty()
	assert_str(str(_sc.player_intent(_squad, AiDecision.Action.CHARGE, _foe).get("refused", ""))).is_not_empty()
	assert_int(int(_picked_charge().get("action", -1))).is_not_equal(AiDecision.Action.CHARGE)


## The grades that play by the decision tree, without the search: it sees the charge the Fast Hero can make, and neither of the
## two that nobody can.
func test_the_decision_tree_sees_the_same_charges(behind: bool, gap: float, charges: bool,
		test_parameters := [[false, 13.0, true], [false, 15.5, false], [true, 13.0, false]]) -> void:
	AiActRecorder.rules_epoch = EPOCH
	_table([], FAST, not behind, gap, 2, "high_elves", behind)
	_sc.set_difficulty(2, SoloDifficulty.for_grade("finsternis", 7))
	var report := _sc._act(_squad)
	assert_bool(int(report.get("action", -1)) == AiDecision.Action.CHARGE).override_failure_message(str(report)).is_equal(charges)


## The computer's activation of the squad with a charge its search has picked.
func _picked_charge() -> Dictionary:
	_sc._planner_intent = {"unit": _squad, "round": 1, "target": _foe, "action": {"kind": AiDecision.Action.CHARGE},
		"expectation": {"before": 0.4, "after": 0.5}, "why": "picked charge"}
	return _sc._act(_squad)


## The computer carries out a charge its search has picked: the table declares it, the unit reaches the enemy, and nobody walks
## further than his own distance. The pick is handed in, because which move is best stays the search's free choice.
func test_the_computer_charges_with_the_faster_member(squad: Array, hero: Array, hero_front: bool, limit: Array,
		test_parameters := [[[], FAST, true, [12.0, 16.0]], [FAST, [], false, [16.0, 12.0]]]) -> void:
	AiActRecorder.rules_epoch = EPOCH
	_table(squad, hero, hero_front, 13.0)
	var was := [_at(_squad), _at(_hero)]
	var report := _picked_charge()
	assert_int(int(report.get("action", -1))).override_failure_message(str(report)).is_equal(AiDecision.Action.CHARGE)
	var said := (report["rule_notes"] as Array).filter(func(n: Dictionary) -> bool: return str(n["text"]).ends_with("move bands widened by Fast"))
	assert_int(said.size()).override_failure_message(str(report["rule_notes"])).is_equal(1)
	assert_float(CoreActivation.melee_gap_in(_squad, _foe)).is_less_equal(SoloController.MELEE_ENGAGE_IN)
	for i in 2:
		assert_float(_walked([_squad, _hero][i], was[i])).override_failure_message("member %d" % i).is_less_equal(limit[i] + 0.1)


## So does the player's automatic charge.
func test_the_players_automatic_charge(squad: Array, hero: Array, hero_front: bool, limit: Array,
		test_parameters := [[[], FAST, true, [12.0, 16.0]], [FAST, [], false, [16.0, 12.0]]]) -> void:
	AiActRecorder.rules_epoch = EPOCH
	_table(squad, hero, hero_front, 13.0, 1)
	var was := [_at(_squad), _at(_hero)]
	var intent := _sc.player_intent(_squad, AiDecision.Action.CHARGE, _foe)
	assert_str(str(intent.get("refused", ""))).is_empty()
	_sc.execute_intent(intent, ActIntent.blank_report(_squad))
	assert_float(CoreActivation.melee_gap_in(_squad, _foe)).is_less_equal(SoloController.MELEE_ENGAGE_IN)
	for i in 2:
		assert_float(_walked([_squad, _hero][i], was[i])).override_failure_message("member %d" % i).is_less_equal(limit[i] + 0.1)


## The question is about the board as it stands. An enemy who has moved since the last question, with nothing else changed, is
## looked at where he is now: for the member who gets there, and for the inches of Versatile Reach.
func test_the_question_is_about_the_board_as_it_stands(squad: Array, book: String, far: float, near: float,
		test_parameters := [[[], "high_elves", 15.5, 11.0], [FAST, "high_elves", 18.5, 15.0],
			[["Versatile Reach"], "sky_city_dwarves", 17.0, 13.5]]) -> void:
	AiActRecorder.rules_epoch = EPOCH
	_table(squad, [], false, far, 1, book)
	for step: Array in [[0.0, false], [near - far, true], [far - near, false]]:
		_foe.models[0].node.global_position.x += float(step[0]) * INCH
		var why := str(_sc.player_intent(_squad, AiDecision.Action.CHARGE, _foe).get("refused", ""))
		assert_bool(why.is_empty()).override_failure_message("%s, %s: %s" % [squad, step, why]).is_equal(step[1])


## Charge range follows each drop, but moving by hand has already spent the automatic move.
func test_a_second_pick_up_is_asked_from_where_it_ended() -> void:
	AiActRecorder.rules_epoch = EPOCH
	_table([], [], false, 17.0, 1)
	var hand := SkirmishTable.over(self, _main, _runner)
	assert_bool(await hand.start(_squad)).is_true()
	for step: Array in [[1.0, false], [4.5, true]]:
		var from := CoreActivation.melee_gap_in(_squad, _foe)
		await hand.walk(_squad, step[0], 0.0, CoreActivation.CAP_CHARGE, _squad.models + _hero.models)
		assert_float(from - CoreActivation.melee_gap_in(_squad, _foe)).is_equal_approx(step[0], 0.1)
		var why := _sc.charge_illegal_why(_squad, _foe, 12.0)
		assert_bool(why.is_empty()).override_failure_message("%s: %s" % [step, why]).is_equal(step[1])
		var intent := _sc.player_intent(_squad, AiDecision.Action.CHARGE, _foe)
		assert_str(str(intent.get("refused", ""))).is_equal("already moved this activation")


## Versatile Reach on the Hero alone: his two inches reach the enemy, the squad keeps its own twelve.
func test_versatile_reach_of_the_hero_alone() -> void:
	AiActRecorder.rules_epoch = EPOCH
	_table([], ["Versatile Reach"], true, 13.5, 1, "sky_city_dwarves")
	assert_object(_sc.suggest_target(_squad, AiDecision.Action.CHARGE)).is_equal(_foe)
	var was := _at(_squad)
	var intent := _sc.player_intent(_squad, AiDecision.Action.CHARGE, _foe)
	assert_str(str(intent.get("refused", ""))).is_empty()
	assert_float(float(intent["versatile_in"])).is_equal(2.0)
	_sc.execute_intent(intent, ActIntent.blank_report(_squad))
	assert_float(CoreActivation.melee_gap_in(_squad, _foe)).is_less_equal(SoloController.MELEE_ENGAGE_IN)
	assert_float(_walked(_squad, was)).is_less_equal(12.1)


## Even the smallest Wolfborn roll takes the Hero to the enemy in front of him. At the back of the file he cannot
## make it, and the squad cannot use his roll.
@warning_ignore("unused_parameter")
func test_charge_suggestion_uses_only_the_bearers_roll(behind: bool, test_parameters := [[false], [true]]) -> void:
	AiActRecorder.rules_epoch = 249
	_table([], ["Wolfborn"], not behind, 12.75, 1, "wolf_brothers", behind)
	for u: GameUnit in [_squad, _hero, _foe]:
		u.unit_properties["game_system"] = "gf"
	assert_object(_sc.suggest_target(_squad, AiDecision.Action.CHARGE)).is_null()
	assert_bool(await _main.core_activation_start(_squad)).is_true()
	assert_float(CoreActivation.rolled_inches(_hero)).is_between(1.0, 3.0)
	assert_bool(_sc.suggest_target(_squad, AiDecision.Action.CHARGE) == _foe).is_equal(not behind)
