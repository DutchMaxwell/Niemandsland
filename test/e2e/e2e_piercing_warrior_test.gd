extends GdUnitTestSuite

const Boot := preload("res://test/e2e/e2e_boot.gd")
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
	u.unit_id = "rule_%d" % rules.size()
	u.unit_properties = {"player_id": 2, "name": "Fixture", "quality": 4, "defense": 2,
		"special_rules": rules, "game_system": system, "faction_folder": faction}
	var model := ModelInstance.new()
	model.is_alive = true
	u.models.append(model)
	return u


const CONTEXTS := [["gf", "havoc_brothers"], ["aof", "havoc_dwarves"], ["aof", "havoc_warriors"]]


func test_existing_charge_ap_ev_uses_the_attacker_charge_flag() -> void:
	var p := {"range": 0, "attacks": 12, "ap": 0, "rules": [],
		"cond_ap": [{"ap_bonus": 1, "condition": "on_charge"}]}
	for charging in [false, true]:
		var expected := {"range": 0, "attacks": 12, "ap": 1 if charging else 0, "rules": []}
		var target := {"defense": 4, "charging": not charging}
		assert_float(AiEv.profile_ev(p, {"quality": 4}, target, 0.0, charging)) \
			.is_equal_approx(AiEv.profile_ev(expected, {"quality": 4}, target, 0.0, charging), 0.0001)
