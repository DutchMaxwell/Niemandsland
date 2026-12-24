extends GdUnitTestSuite
## Army books 3.6.1 (epoch 110): the closest-target melee legs in the table's melee dice code - the path every human charge
## (and every AI charge while the core's charge door is off) resolves in. A human charger dragged from 0" to 8.5", its
## target at 10"; with a second enemy 4" off its start (inside the charge band) the target is not the closest valid one.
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


## The charge's battle log. `other` = a second enemy 4" off the charger's start.
func _charge(rules: Array, faction: String, other: bool) -> String:
	var charger := _unit(1, "Charger", 0.0, 0.0, 20, rules, faction)
	var target := _unit(2, "Target", 10.0, 0.0, 0, [], faction)
	if other:
		_unit(2, "Other", 3.0, 3.0, 0, [], faction)
	var node: Node3D = (charger.models[0] as ModelInstance).node
	node.set_meta("network_id", 7)
	_main.seed_tray_rng(7)
	await E2EBoot.start_activation(_main, charger)   # a player's drag needs an open activation
	node.global_position.x = 8.5 * INCH
	_main.move_trails.ledger.record(1, charger.unit_id, "Charger", 7,
		PackedVector2Array([Vector2.ZERO, Vector2(8.5 * INCH, 0.0)]), _main.opr_army_manager.current_round)
	await TableMelee.human_charge(_main, charger, target)
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	await E2EBoot.settle(get_tree())
	return text


func test_a_surge_alias_pays_on_a_charge_at_the_closest_valid_target() -> void:
	var text := await _charge(["Brutal"], "orc_marauders", false)
	assert_str(text).contains("Brutal: charged the closest enemy")


func test_a_surge_alias_stays_silent_when_a_nearer_enemy_was_in_reach() -> void:
	var text := await _charge(["Brutal"], "orc_marauders", true)
	assert_str(text).not_contains("Brutal: charged")
	assert_str(text).contains("Charger charges Target")


func test_a_shred_alias_pays_on_a_charge_at_the_closest_valid_target() -> void:
	var text := await _charge(["Warbound"], "war_disciples", false)
	assert_str(text).contains("Warbound: ")


func test_a_shred_alias_stays_silent_when_a_nearer_enemy_was_in_reach() -> void:
	var text := await _charge(["Warbound"], "war_disciples", true)
	assert_str(text).contains("Charger charges Target")
	assert_str(text).not_contains("Warbound: ")


func test_a_versatile_warrior_picks_on_a_charge_at_the_closest_valid_target() -> void:
	var text := await _charge(["Versatile Warrior"], "battle_brothers", false)
	assert_str(text).contains("Charger picks")


func test_a_versatile_warrior_does_not_pick_when_a_nearer_enemy_was_in_reach() -> void:
	var text := await _charge(["Versatile Warrior"], "battle_brothers", true)
	assert_str(text).contains("Charger charges Target")
	assert_str(text).not_contains("Charger picks")
