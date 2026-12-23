extends GdUnitTestSuite
## "If most models in this unit have this rule, place one token on it" (Fortified Growth, GF / AoF Daemons of Plague 3.6.1), at the
## round start of the real table: the joined Hero is one of the unit's living models, and half of them is not most.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Growth := preload("res://test/support/growth_harness.gd")
const INCH := 0.0254
const RULE := "Fortified Growth"
const KEY := "growth_fortified_growth"

var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	_main = runner.scene()
	await runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null


func _unit(system: String, name: String, models: int, x_in: float, rules: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, 2, name, range(models).map(func(i: int) -> Vector3: return Vector3(x_in, 0, i * 1.5) * INCH))
	u.unit_properties.merge({"game_system": system, "faction_folder": "daemons_of_plague", "special_rules": rules}, true)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## `left` living models of the unit and its Hero, who has the rule or not: whose token the next round start places.
func test_the_round_token_needs_most_living_models(system: String, left: int, unit_has: bool, hero_has: bool, want: Array,
		test_parameters := [
			["gf", 3, true, false, [1, 0]], ["aof", 2, true, false, [1, 0]],
			["gf", 1, true, false, [0, 0]], ["aof", 1, true, false, [0, 0]],
			["gf", 3, false, true, [0, 0]], ["gf", 1, true, true, [1, 1]]]) -> void:
	var host := _unit(system, "Riders", left, 0.0, [RULE] if unit_has else [])
	var hero := _unit(system, "Champion", 1, 2.0, ["Hero"] + ([RULE] if hero_has else []))
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	Growth.sweep_round(_main)
	assert_array([int(host.unit_properties.get(KEY, 0)), int(hero.unit_properties.get(KEY, 0))]).is_equal(want)
