extends GdUnitTestSuite
## Rules 3.6 wave, row MOR-06: Steadfast/Battleborn recovery, Evasive/Melee Evasion, the two
## Shrouding primitives and Grounded Evasion read "most models" instead of "all models" (ruling
## D-MOST) from the wave's epoch on. A squad whose models carry the rule keeps it when a joined hero
## without it makes up the minority; below the wave's epoch the old all-models read stays. The core's
## twin is core/nml-core/src/tests/unit/v36_mor_06.rs.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_epoch_before = AiActRecorder.rules_epoch
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	RulesRegistry.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## `models` models carrying `rules`, registered so the save plumbing finds them.
func _unit(pid: int, unit_name: String, faction: String, rules: Array, models: int,
		at: Vector3 = Vector3(0.2, 0.0, 0.2)) -> GameUnit:
	var positions: Array = []
	for i in range(models):
		positions.append(at + Vector3(0.03 * i, 0.0, 0.0))
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	_main.opr_army_manager.game_units[u.unit_id] = u
	for i in range(u.models.size()):
		(u.models[i] as ModelInstance).model_index = i
	u.unit_properties["special_rules"] = rules
	u.unit_properties["game_system"] = "gf"
	u.unit_properties["faction_folder"] = faction
	return u


## One joined hero carrying `rules`.
func _join_hero(host: GameUnit, rules: Array) -> GameUnit:
	var h := _unit(int(host.unit_properties.get("player_id", 1)), "Hero", str(host.unit_properties["faction_folder"]),
		rules, 1, Vector3(0.4, 0.0, 0.2))
	h.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [h]
	return h


## A squad of `models` carriers of `rules` with one joined hero that carries none of them.
func _squad_with_plain_hero(rules: Array, models: int, faction: String = "") -> GameUnit:
	var squad := _unit(1, "Squad", faction, rules, models)
	_join_hero(squad, ["Hero"])
	return squad


## The core's 12" charge band against `target` from an enemy charger (`CoreActivation.charge_band_vs`).
func _charge_band(target: GameUnit) -> float:
	var charger := _unit(2, "Charger", "battle_brothers", [], 1, Vector3(-0.4, 0.0, 0.2))
	return float(CoreActivation.charge_band_vs(_main.solo_controller, charger, target, 12.0)["charge_band"])


func _set_epoch(epoch: int) -> void:
	AiActRecorder.rules_epoch = epoch


# === the EV twin ==============================================================================

func test_ev_evasive_squad_keeps_it_with_a_plain_joined_hero_at_epoch_73() -> void:
	_set_epoch(AiActRecorder.EPOCH_73_V36)
	var ctx := AiEv.ctx_for(_squad_with_plain_hero(["Evasive"], 5, "battle_brothers"))
	assert_bool(bool(ctx["evasive"])) \
		.override_failure_message("five of six models carry Evasive: most models, the squad keeps it").is_true()


func test_ev_evasive_squad_loses_it_with_a_plain_joined_hero_at_epoch_72() -> void:
	_set_epoch(AiActRecorder.EPOCH_72_PLAYTEST_RULES)
	var ctx := AiEv.ctx_for(_squad_with_plain_hero(["Evasive"], 5, "battle_brothers"))
	assert_bool(bool(ctx["evasive"])) \
		.override_failure_message("the old reading: one plain hero strips the whole squad").is_false()


func test_ev_melee_evasion_squad_keeps_it_with_a_plain_joined_hero_at_epoch_73() -> void:
	_set_epoch(AiActRecorder.EPOCH_73_V36)
	var ctx := AiEv.ctx_for(_squad_with_plain_hero(["Melee Evasion"], 5, "dark_elf_raiders"))
	assert_bool(bool(ctx["melee_evasion"])) \
		.override_failure_message("five of six models carry Melee Evasion: most models, the squad keeps it").is_true()


func test_ev_melee_evasion_squad_loses_it_with_a_plain_joined_hero_at_epoch_72() -> void:
	_set_epoch(AiActRecorder.EPOCH_72_PLAYTEST_RULES)
	var ctx := AiEv.ctx_for(_squad_with_plain_hero(["Melee Evasion"], 5, "dark_elf_raiders"))
	assert_bool(bool(ctx["melee_evasion"])) \
		.override_failure_message("the old reading: one plain hero strips the whole squad").is_false()


func test_ev_ranged_shrouding_squad_keeps_it_with_a_plain_joined_hero_at_epoch_73() -> void:
	_set_epoch(AiActRecorder.EPOCH_73_V36)
	var ctx := AiEv.ctx_for(_squad_with_plain_hero(["Ranged Shrouding"], 5, "custodian_brothers"))
	assert_bool(bool(ctx["ranged_shrouding"])) \
		.override_failure_message("five of six models carry Ranged Shrouding: most models, the squad keeps it").is_true()


func test_ev_ranged_shrouding_squad_loses_it_with_a_plain_joined_hero_at_epoch_72() -> void:
	_set_epoch(AiActRecorder.EPOCH_72_PLAYTEST_RULES)
	var ctx := AiEv.ctx_for(_squad_with_plain_hero(["Ranged Shrouding"], 5, "custodian_brothers"))
	assert_bool(bool(ctx["ranged_shrouding"])) \
		.override_failure_message("the old reading: one plain hero strips the whole squad").is_false()


# === the table's path =========================================================================

class RecoveryProbe:
	var real := AiEv.core

	func rules_primitive_rows(printed, grants, primitive, lookup) -> Array:
		return real.rules_primitive_rows(printed, grants, primitive, lookup)

	func ev_rule_on_most(_view: Dictionary, _rule: String) -> bool:
		return false

	func round_start_recovery(_view: Dictionary, _epoch: int) -> Dictionary:
		return {"rule": "Honor Code", "target": 5}


func _recovery(squad: GameUnit) -> Dictionary:
	var offer: Variant = _main._solo_round_start_recovery_rule(squad)
	assert_bool(offer is Dictionary).override_failure_message("Expected rule and target, got '%s'" % offer).is_true()
	return offer if offer is Dictionary else {}


func test_the_scene_takes_both_recovery_fields_from_the_core() -> void:
	_set_epoch(73)
	var squad := _unit(1, "Squad", "titan_lords", ["Honor Code"], 1)
	var real := AiEv.core
	AiEv.core = RecoveryProbe.new()
	var answer := _recovery(squad)
	AiEv.core = real
	assert_dict(answer).is_equal({"rule": "Honor Code", "target": 5})


func test_table_steadfast_recovery_keeps_with_a_plain_joined_hero_at_epoch_73() -> void:
	_set_epoch(AiActRecorder.EPOCH_73_V36)
	var squad := _squad_with_plain_hero(["Steadfast"], 5, "change_disciples")
	assert_dict(_recovery(squad)).is_equal({"rule": "Steadfast", "target": 4})


func test_table_steadfast_recovery_needs_every_model_at_epoch_72() -> void:
	_set_epoch(AiActRecorder.EPOCH_72_PLAYTEST_RULES)
	var squad := _squad_with_plain_hero(["Steadfast"], 5, "change_disciples")
	assert_dict(_recovery(squad)).is_equal({})


func test_round_recovery_requires_a_majority_and_a_live_steadfast_entry() -> void:
	_set_epoch(73)
	assert_dict(_recovery(_squad_with_plain_hero(["Battleborn"], 1, "battle_brothers"))).is_equal({})
	assert_dict(_recovery(_unit(1, "Dormant", "alien_hives", ["Steadfast"], 2))).is_equal({})
	var both := _unit(2, "Both", "change_disciples", ["Steadfast", "Battleborn"], 2)
	assert_dict(_recovery(both)).is_equal({"rule": "Battleborn", "target": 4})


func test_round_recovery_uses_the_printed_alias_threshold() -> void:
	_set_epoch(73)
	var squad := _unit(1, "Knights", "chivalrous_kingdoms", ["Enhanced Vale Oath", "Vale Oath"], 2)
	squad.unit_properties["game_system"] = "aof"
	_join_hero(squad, ["Hero"])
	assert_dict(_recovery(squad)).is_equal({"rule": "Enhanced Vale Oath", "target": 3})


func test_table_melee_shrouding_keeps_with_a_plain_joined_hero_at_epoch_73() -> void:
	_set_epoch(AiActRecorder.EPOCH_73_V36)
	var squad := _squad_with_plain_hero(["Melee Shrouding"], 5, "battle_brothers")
	assert_float(_charge_band(squad)) \
		.override_failure_message("five of six models carry Melee Shrouding: the charge penalty stays").is_equal(10.0)


func test_table_melee_shrouding_needs_every_model_at_epoch_72() -> void:
	_set_epoch(AiActRecorder.EPOCH_72_PLAYTEST_RULES)
	var squad := _squad_with_plain_hero(["Melee Shrouding"], 5, "battle_brothers")
	assert_float(_charge_band(squad)) \
		.override_failure_message("the old reading: one plain hero strips the charge penalty").is_equal(12.0)


func test_recorder_melee_shrouding_keeps_with_a_plain_joined_hero_at_epoch_73() -> void:
	_set_epoch(AiActRecorder.EPOCH_73_V36)
	var squad := _squad_with_plain_hero(["Melee Shrouding"], 5, "battle_brothers")
	assert_int(AiActRecorder._melee_shroud_params(squad).size()) \
		.override_failure_message("five of six models carry Melee Shrouding: the replay read keeps it").is_equal(2)
