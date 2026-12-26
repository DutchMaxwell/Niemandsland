extends GdUnitTestSuite
## Army books 3.6.1 (epoch 110): the not-moved defensive rules in the table's melee dice code - the path every human charge
## (and every AI charge while the core's charge door is off) resolves in. A human charger dragged from 0" to 8.5" into its
## target at 10"; the target's rules hold while it has not activated and moved this round (`act_moved_round`), at any gap.
## Real: the main scene, the human attack path, the movement ledger. Constructed: one-model gf units (fab_b4_test's pattern).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const TableMelee := preload("res://test/support/table_melee.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)   # pid 1 is the human charger, pid 2 the AI defender
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, x_in: float, z_in: float, attacks: int, rules: Array, faction: String) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [Vector3(x_in * INCH, 0.0, z_in * INCH)])
	var model := u.models[0] as ModelInstance
	model.wounds_max = 30
	model.wounds_current = 30
	var source := OPRApiClient.OPRUnit.new()
	if attacks > 0:
		var weapon := OPRApiClient.OPRWeapon.new()
		weapon.name = "Blade"
		weapon.range_value = 0
		weapon.attacks = attacks
		source.weapons = [weapon]
	u.source_type = "opr"
	u.source_data = source
	u.unit_properties["special_rules"] = rules.duplicate()
	model.properties["special_rules"] = rules.duplicate()
	u.unit_properties["defense"] = 6
	u.unit_properties["game_system"] = "gf"
	u.unit_properties["faction_folder"] = faction
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The charge's battle log: a 20-attack charger dragged from `from_in` into `rules` on the target; `moved` = the target
## activated and moved this round.
func _charge(rules: Array, faction: String, moved: bool, from_in: float) -> String:
	var charger := _unit(1, "Charger", from_in, 0.0, 20, [], faction)
	var target := _unit(2, "Target", 10.0, 0.0, 0, rules, faction)
	if moved:
		target.unit_properties["act_moved_round"] = _main.opr_army_manager.current_round
	var node: Node3D = (charger.models[0] as ModelInstance).node
	node.set_meta("network_id", 7)
	_main.seed_tray_rng(7)
	await E2EBoot.start_activation(_main, charger)   # a player's drag needs an open activation
	node.global_position.x = 8.5 * INCH
	_main.move_trails.ledger.record(1, charger.unit_id, "Charger", 7,
		PackedVector2Array([Vector2(from_in * INCH, 0.0), Vector2(8.5 * INCH, 0.0)]), _main.opr_army_manager.current_round)
	await TableMelee.human_charge(_main, charger, target)
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	await E2EBoot.settle(get_tree())
	return text


func test_a_stealth_alias_holds_on_a_short_charge_while_the_target_has_not_moved() -> void:
	var text := await _charge(["Changebound"], "change_disciples", false, 6.5)
	assert_str(text).contains("Changebound -1")


func test_a_stealth_alias_is_gone_once_the_target_activated_and_moved() -> void:
	var text := await _charge(["Changebound"], "change_disciples", true, 0.0)
	assert_str(text).contains("Charger charges Target")
	assert_str(text).not_contains("Changebound -1")


func test_guarded_holds_on_a_short_charge_while_the_target_has_not_moved() -> void:
	var text := await _charge(["Guarded"], "battle_brothers", false, 6.5)
	assert_str(text).contains("(Guarded): has not activated and moved this round — +1 Defense")


func test_guarded_is_gone_once_the_target_activated_and_moved() -> void:
	var text := await _charge(["Guarded"], "battle_brothers", true, 0.0)
	assert_str(text).contains("Charger charges Target")
	assert_str(text).not_contains("+1 Defense")


func test_warding_holds_on_a_short_charge_while_the_target_has_not_moved() -> void:
	var text := await _charge(["Knightborn"], "knight_brothers", false, 6.5)
	assert_str(text).contains("Knightborn (Warding): Target ignores wounds on 6+ (has not activated and moved this round)")


func test_warding_is_shut_once_the_target_activated_and_moved() -> void:
	var text := await _charge(["Knightborn"], "knight_brothers", true, 0.0)
	assert_str(text).contains("Knightborn (Warding): no 6+ ignore, Target activated and moved this round")


func test_valiant_holds_on_a_short_charge_while_the_target_has_not_moved() -> void:
	var text := await _charge(["Valiant"], "battle_brothers", false, 6.5)
	assert_str(text).contains("Target loses the melee")
	assert_str(text).not_contains("Banner: Target gets no +1")


func test_valiant_is_gone_once_the_target_activated_and_moved() -> void:
	var text := await _charge(["Valiant"], "battle_brothers", true, 0.0)
	assert_str(text).contains("Banner: Target gets no +1 — it activated and moved this round (Valiant holds only while it has not)")
