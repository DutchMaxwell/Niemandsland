extends GdUnitTestSuite

## Havocbound Boost — the table never pays the printed "always AP(+1)".
## STANDALONE_SWEEP_F_2026-09-14, row `Havocbound Boost` (CORE-ONLY). The sim's
## epoch-6 named arm (core/nml-core/src/unit.rs:5444-5515) folds the Boost's
## `always` leg unconditionally (core/nml-core/src/combat.rs:402-407) and
## REPLACES the base Havocbound's two conditional legs with it ("always …
## instead of only when …", unit.rs:5452-5456; the entry's `upgrades` coupling
## is checked with has_exact_rule, unit.rs:5499-5510). The table's generic
## conditional-AP pass (main.gd `_solo_conditional_ap_parts`) fires only when
## an entry's params carry a condition/gate — the Boost entry carries NEITHER,
## so a boosted unit shooting under the old 9" bound (or swinging without a
## charge) keeps AP(0) on the table's own dice, and at 12" the trace names the
## WRONG rule (the base's ranged leg, which the printed rule replaced).

const Boot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const CondAp := preload("res://test/support/table_cond_ap.gd")
var _runner: GdUnitSceneRunner
var _main: Node
var _roots: Array


func before_test() -> void:
	Boot.arm_harness_mode()
	_roots = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	Boot.free_stray_root_nodes(get_tree(), _roots)
	_main = null
	_runner = null


func _unit(rules: Array, system: String, faction: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "boost_%d" % rules.size()
	u.unit_properties = {"player_id": 2, "name": "Fixture", "quality": 4, "defense": 2,
		"special_rules": rules, "game_system": system, "faction_folder": faction}
	var model := ModelInstance.new()
	model.is_alive = true
	u.models.append(model)
	return u


# The Boost entries are faction-scoped in the mechanics maps (gf/havoc_brothers,
# aof|aofs|aofr: havoc_dwarves + havoc_warriors) — the same contexts the
# Piercing Warrior sibling suite (e2e_piercing_warrior_test.gd) exercises.
## Army books 3.6.1: the base's one part, its log words naming the condition (rules-must-log).
const CLOSEST_PART := {"name": "Havocbound", "bonus": 1, "why": "the closest enemy"}
const CONTEXTS := [["gf", "havoc_brothers"], ["aof", "havoc_dwarves"], ["aof", "havoc_warriors"]]


func test_boost_pays_always_ap_and_replaces_the_base_legs() -> void:
	for context in CONTEXTS:
		var unit := _unit(["Havocbound", "Enhanced Havocbound"], context[0], context[1])
		var foe := _unit([], context[0], context[1])
		# Shooting at 12": AP +1 — and the trace must name the BOOST (the base's
		# ranged leg was replaced by the printed "always … instead of only when …").
		assert_array(_main._solo_conditional_ap_parts({"rules": []}, unit, foe, false, 12.0, false)) \
			.is_equal([{"name": "Enhanced Havocbound", "bonus": 1}])
		# Shooting at 6": under the base's 9" bound — only the always leg pays.
		assert_array(_main._solo_conditional_ap_parts({"rules": []}, unit, foe, false, 6.0, false)) \
			.is_equal([{"name": "Enhanced Havocbound", "bonus": 1}])
		# Swinging WITHOUT a charge: the base's on_charge leg stays shut, the always leg pays.
		assert_array(_main._solo_conditional_ap_parts({"rules": []}, unit, foe, false, -1.0, true)) \
			.is_equal([{"name": "Enhanced Havocbound", "bonus": 1}])


func test_boost_without_the_base_and_the_base_alone_stay_as_printed() -> void:
	# Army books 3.6.1 (epoch 110): the base pays against the closest valid target - a shot at any distance, or a charge.
	# No other enemy stands on this board, so the fixture foe IS the closest; a swing without a charge never pays.
	for context in CONTEXTS:
		var foe := _unit([], context[0], context[1])
		# The printed coupling ("If this model has Havocbound"): a Boost without the
		# base pays nothing — the same refusal as the sim's has_exact_rule.
		var orphan := _unit(["Enhanced Havocbound"], context[0], context[1])
		assert_array(CondAp.parts(_main, {"rules": []}, orphan, foe, false, 12.0, false)).is_empty()
		var base := _unit(["Havocbound"], context[0], context[1])
		assert_array(CondAp.parts(_main, {"rules": []}, base, foe, false, 6.0, false)) \
			.is_equal([CLOSEST_PART])
		assert_array(CondAp.parts(_main, {"rules": []}, base, foe, false, 12.0, false)) \
			.is_equal([CLOSEST_PART])
		assert_array(CondAp.parts(_main, {"rules": []}, base, foe, true, -1.0, true)) \
			.is_equal([CLOSEST_PART])
		assert_array(CondAp.parts(_main, {"rules": []}, base, foe, false, -1.0, true)).is_empty()


func test_a_nearer_valid_enemy_takes_the_closest_target_away() -> void:
	# Army books 3.6.1 (epoch 110): a shooter at 0", the target at 20", a second enemy at 10" in sight and in range.
	var shooter := ParityTable._make_unit(_main, {"player": 2, "name": "Havoc", "models": 1, "x_in": 0.0, "z_step_in": 1.0,
		"tough": 1, "quality": 4, "defense": 4, "game_system": "gf", "faction_folder": "havoc_brothers", "rules": ["Havocbound"]}, {})
	var far := ParityTable._make_unit(_main, {"player": 1, "name": "Far", "models": 1, "x_in": 20.0, "z_step_in": 1.0,
		"tough": 1, "quality": 4, "defense": 4, "game_system": "gf", "faction_folder": "havoc_brothers", "rules": []}, {})
	var near := ParityTable._make_unit(_main, {"player": 1, "name": "Near", "models": 1, "x_in": 10.0, "z_step_in": 1.0,
		"tough": 1, "quality": 4, "defense": 4, "game_system": "gf", "faction_folder": "havoc_brothers", "rules": []}, {})
	var rifle := {"range": 24, "rules": []}
	assert_array(CondAp.parts(_main, rifle, shooter, near, false, 10.0, false)) \
		.is_equal([CLOSEST_PART])
	assert_array(CondAp.parts(_main, rifle, shooter, far, false, 20.0, false)).is_empty()
	# Out of range of this weapon, the nearer enemy is no valid target: the far one is the closest valid one again.
	assert_array(CondAp.parts(_main, {"range": 6, "rules": []}, shooter, far, false, 20.0, false)) \
		.is_equal([CLOSEST_PART])
	RosterSweep.free_units(_main, [shooter, far, near])


func test_a_charge_is_judged_on_the_board_before_the_move() -> void:
	# Army books 3.6.1 (epoch 110): the charger was dragged from 0" to 8.5", next to its target at 10". From where it stood, a
	# second enemy (4" off, inside the charge band) was nearer: the target was not the closest valid one, so no AP - although
	# from where the charger stands now the target is the nearer.
	var spec := {"player": 1, "name": "Havoc", "models": 1, "x_in": 8.5, "z_step_in": 1.0, "tough": 1, "quality": 4,
		"defense": 4, "game_system": "gf", "faction_folder": "havoc_brothers", "rules": ["Havocbound"]}
	var charger := ParityTable._make_unit(_main, spec, {})
	var target := ParityTable._make_unit(_main, spec.merged({"player": 2, "name": "Target", "x_in": 10.0, "rules": []}, true), {})
	var other := ParityTable._make_unit(_main, spec.merged({"player": 2, "name": "Other", "x_in": 3.0, "rules": []}, true), {})
	(other.models[0] as ModelInstance).node.global_position.z = 3.0 * ParityTable.INCH
	var blade := {"range": 0, "rules": []}
	assert_array(CondAp.parts(_main, blade, charger, target, true, -1.0, true)) \
		.override_failure_message("no move recorded: judged where it stands").is_equal([CLOSEST_PART])
	(charger.models[0] as ModelInstance).node.set_meta("network_id", 7)
	_main.move_trails.ledger.record(1, charger.unit_id, "Havoc", 7,
		PackedVector2Array([Vector2.ZERO, Vector2(8.5 * ParityTable.INCH, 0.0)]), _main.opr_army_manager.current_round)
	assert_array(CondAp.parts(_main, blade, charger, target, true, -1.0, true)) \
		.override_failure_message("judged from where the charge began").is_empty()
	RosterSweep.free_units(_main, [charger, target, other])


func test_boost_names_the_rule_in_the_ap_trace() -> void:
	# Rules-must-log: the save step's AP trace names the rule (main.gd:6500-6506).
	var unit := _unit(["Havocbound", "Enhanced Havocbound"], "aof", "havoc_dwarves")
	var foe := _unit([], "aof", "havoc_dwarves")
	var start: int = _main.battle_log.entries().size()
	await _main._solo_resolve_saves(unit, foe, "Rifle", [], 1, 4,
		{"range": 24, "ap": 0, "rules": []}, false, false, true, false, 6.0)
	var named := 0
	for entry in _main.battle_log.entries().slice(start):
		if str(entry["text"]).contains("Enhanced Havocbound: AP(+1)"):
			named += 1
	assert_int(named).is_equal(1)
