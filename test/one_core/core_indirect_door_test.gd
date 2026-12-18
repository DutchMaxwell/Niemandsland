extends GdUnitTestSuite
## DOOR-I: whether a shooter may fire without line of sight is the rules core's answer. Its own Indirect weapons:
## `CoreActivation.indirect_waives` over `NmlCore.indirect_waiver` (the statics' Indirect flag, the book entry's
## `ignores_los` and the rules 3.6 needs-Hold stamp the volley's own sight seam reads); a spell's Indirect:
## `CoreActivation.indirect_granted` over `NmlCore.spell_granted_rules` (the shooter's own token, the target's Indirect
## Mark). The AI planner, the previews, the AI volley's shot rows and the tracers ask these; the table's copies are gone.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _n := 0


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A one-model unit of `faction` (GF) carrying `rules`, armed with one weapon per [name, range, weapon rules].
func _armed(pid: int, faction: String, rules: Array, weapons: Array) -> GameUnit:
	_n += 1
	var u := E2EBoot.make_unit(_main, pid, "u%d" % _n, [Vector3(float(_n) * 0.3, 0, 0)])
	(u.models[0] as ModelInstance).model_index = 0
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for wd in weapons:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = str(wd[0])
		w.range_value = int(wd[1])
		w.attacks = 2
		w.count = 1
		for r in (wd[2] as Array):
			w.special_rules.append(str(r))
		ws.append(w)
	var src := OPRApiClient.OPRUnit.new()
	src.weapons = ws
	u.source_type = "opr"
	u.source_data = src
	u.unit_properties["game_system"] = "gf"
	u.unit_properties["faction_folder"] = faction
	u.unit_properties["special_rules"] = rules
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _waives(u: GameUnit, held: bool, chain := false) -> bool:
	return CoreActivation.indirect_waives(u, held, chain)


func test_stationary_advance_and_rush_lose_only_the_indirect_waiver() -> void:
	var mortar := _armed(1, "human_inquisition", [], [["Mortar", 24, ["Indirect", "Limited"]]])
	var epoch := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 156
	var old: bool = SoloHarness.volley_indirect(_main, mortar, null, AiDecision.Action.ADVANCE)
	AiActRecorder.rules_epoch = 157
	var hold: bool = SoloHarness.volley_indirect(_main, mortar, null, AiDecision.Action.HOLD)
	var advance: bool = SoloHarness.volley_indirect(_main, mortar, null, AiDecision.Action.ADVANCE)
	var rush: bool = SoloHarness.volley_indirect(_main, mortar, null, AiDecision.Action.RUSH)
	AiActRecorder.rules_epoch = epoch
	assert_bool(old).is_true()
	assert_bool(hold).is_true()
	assert_bool(advance).is_false()
	assert_bool(rush).is_false()


func test_stationary_advance_loses_indirect_waiver_at_the_live_epoch() -> void:
	var mortar := _armed(1, "human_inquisition", [], [["Mortar", 24, ["Indirect", "Limited"]]])
	assert_bool(SoloHarness.volley_indirect(_main, mortar, null, AiDecision.Action.HOLD)).is_true()
	assert_bool(SoloHarness.volley_indirect(_main, mortar, null, AiDecision.Action.ADVANCE)) \
		.override_failure_message("live epoch (%d) must deny Indirect waiver on stationary Advance" % AiActRecorder.rules_epoch) \
		.is_false()


## The weapon's exact rule name waives the sight test (NML-1112); a rule that only labels a grant, a melee weapon with
## Indirect and a plain rifle do not.
func test_only_a_ranged_indirect_weapon_waives_the_sight_test() -> void:
	var mortar := _armed(1, "robot_legions", [], [["Mortar", 30, ["Indirect"]]])
	var mark := _armed(1, "robot_legions", [], [["Gun", 24, ["Indirect Mark"]]])
	var aura := _armed(1, "robot_legions", [], [["Gun", 24, ["Indirect when Shooting Aura"]]])
	var claw := _armed(1, "robot_legions", [], [["Claw", 0, ["Indirect"]], ["Rifle", 24, ["AP(1)"]]])
	var rifle := _armed(1, "robot_legions", [], [["Rifle", 24, []]])
	assert_bool(_waives(mortar, true)).override_failure_message("an Indirect mortar fires without sight").is_true()
	for u in [mark, aura, claw, rifle]:
		assert_bool(_waives(u, true)).override_failure_message("%s waives no line of sight" % str(
			(u.source_data as OPRApiClient.OPRUnit).weapons.map(func(w: OPRApiClient.OPRWeapon) -> Array: return w.special_rules))).is_false()


## Rules 3.6 (SHO-01a / SHO-03): a plain Indirect unit keeps the waiver only when it Holds; Quick Throw lifts the Hold
## need, so a moved bearer keeps it.
func test_a_moved_bearer_keeps_the_waiver_only_with_quick_throw() -> void:
	var plain := _armed(1, "human_inquisition", [], [["Mortar", 24, ["Indirect"]]])
	var thrower := _armed(1, "human_inquisition", ["Quick Throw"], [["Mortar", 24, ["Indirect"]]])
	assert_bool(_waives(plain, true)).override_failure_message("a held Indirect unit waives sight").is_true()
	assert_bool(_waives(plain, false)).override_failure_message("a moved Indirect unit needs a Hold under 3.6").is_false()
	assert_bool(_waives(thrower, false)).override_failure_message("Quick Throw: a moved bearer keeps the waiver").is_true()


## A joined hero's Indirect weapon counts for the chain's previews (`chain`), not for the host alone (the AI planner
## reads the host's own weapons).
func test_a_joined_heros_mortar_counts_only_with_the_chain() -> void:
	var host := _armed(1, "robot_legions", [], [["Rifle", 24, []]])
	var hero := _armed(1, "robot_legions", ["Hero"], [["Mortar", 30, ["Indirect"]]])
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	assert_bool(_waives(host, true, true)).override_failure_message("the held chain fires the hero's mortar blind").is_true()
	assert_bool(_waives(host, true, false)).override_failure_message("the host's own rifle needs sight").is_false()


func _rec(grants: String, beneficiary: String, scope: String) -> Dictionary:
	return {"spell": "Test Spell", "hit_mod": 0, "def_mod": 0, "casting_mod": 0, "morale_mod": 0, "range_in": 0,
		"advance_in": 0, "rush_in": 0, "grants_rule": grants, "scope": scope, "beneficiary": beneficiary, "duration": "once"}


## GH #325 / wave 6: the shooter's own token ("Indirect" or "Indirect when Shooting", not melee-scoped, not an
## attackers-side record on itself) and the target's Indirect Mark (attackers-side) grant Indirect.
func test_a_spell_grants_indirect_from_the_shooters_token_or_the_targets_mark() -> void:
	var shooter := _armed(1, "robot_legions", [], [["Rifle", 24, []]])
	var foe := _armed(2, "robot_legions", [], [["Rifle", 24, []]])
	for g in ["Indirect", "Indirect when Shooting"]:
		shooter.unit_properties["spell_records"] = [_rec(g, "", "shooting")]
		assert_bool(CoreActivation.indirect_granted(shooter, null)).override_failure_message("own token %s" % g).is_true()
	# a melee- or charging-scoped grant does not apply to a shot (the core's `mods::table_matches`)
	for r in [_rec("Indirect", "", "melee"), _rec("Indirect", "", "charging"), _rec("Indirect", "attackers", "shooting")]:
		shooter.unit_properties["spell_records"] = [r]
		assert_bool(CoreActivation.indirect_granted(shooter, null)).override_failure_message("no own grant: %s" % str(r)).is_false()
	shooter.unit_properties.erase("spell_records")
	SoloHarness.record_spell_mod(_main, foe, "Indirect Mark", {"grants_rule": "Indirect when Shooting",
		"beneficiary": "attackers", "duration": "once", "scope": "shooting", "no_live_grant": true})
	assert_bool(CoreActivation.indirect_granted(null, foe)).override_failure_message("the Mark on the target").is_true()
	assert_bool(CoreActivation.indirect_granted(shooter, foe)).override_failure_message("the Mark, shooter given").is_true()
	assert_bool(CoreActivation.indirect_granted(foe, null)).override_failure_message("the Mark is not its bearer's").is_false()
	foe.unit_properties["spell_records"] = [_rec("Indirect", "attackers", "charging")]
	assert_bool(CoreActivation.indirect_granted(null, foe)).override_failure_message("a charging grant is no shot's").is_false()


## The previews read the door: the drag lines' waiver (`_solo_volley_indirect`) and the hover count follow the core.
func test_the_previews_read_the_door() -> void:
	var plain := _armed(1, "human_inquisition", [], [["Mortar", 24, ["Indirect"]]])
	var foe := _armed(2, "robot_legions", [], [["Rifle", 24, []]])
	plain.unit_properties["moved_round"] = 2
	plain.unit_properties["act_moved_round"] = 2
	var held := SoloHarness.unit_held(_main, plain)
	assert_bool(SoloHarness.volley_indirect(_main, plain, foe)).is_equal(_waives(plain, held, true))
	SoloHarness.record_spell_mod(_main, foe, "Indirect Mark", {"grants_rule": "Indirect",
		"beneficiary": "attackers", "duration": "once", "scope": "shooting", "no_live_grant": true})
	assert_bool(SoloHarness.volley_indirect(_main, plain, foe)).override_failure_message("the target's Mark waives it").is_true()
