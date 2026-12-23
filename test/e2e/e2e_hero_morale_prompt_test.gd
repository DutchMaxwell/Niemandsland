extends GdUnitTestSuite
## D14: a human picks once per joined unit whether its hero takes morale tests.

const Boot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _roots: Array
var _prompts_seen := 0


func before_test() -> void:
	Boot.arm_harness_mode()
	_roots = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main, false)
	_prompts_seen = 0


func after_test() -> void:
	Boot.free_stray_root_nodes(get_tree(), _roots)
	_main = null
	_runner = null


func _joined_human(count := 1) -> GameUnit:
	var positions := []
	for i in count:
		positions.append(Vector3.LEFT * 0.0254 * i)
	var host := Boot.make_unit(_main, 1, "Squad", positions)
	host.unit_properties["quality"] = 5
	var hero := Boot.make_unit(_main, 1, "Captain", [Vector3(0.0254, 0, 0)])
	hero.unit_properties["quality"] = 3
	hero.unit_properties["special_rules"] = ["Hero"]
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	host.is_shaken = true  # no die UI: the first morale test auto-fails
	return host


func _schedule_answer(accept: bool) -> void:
	var main := _main
	get_tree().create_timer(0.2).timeout.connect(func() -> void:
		if not is_instance_valid(main):
			return
		for child in main.get_children():
			if child is PromptCard and child.visible and child.title == "Hero morale":
				_prompts_seen += 1
				if accept:
					child.ok_button.pressed.emit()
				else:
					child.cancel_button.pressed.emit())


func test_decline_is_remembered_and_uses_host_quality() -> void:
	var host := _joined_human()
	_schedule_answer(false)
	await MoraleHarness.morale_test(_main, host, "You")
	assert_int(_prompts_seen).is_equal(1)
	assert_bool(bool(host.unit_properties.get("hero_tests_morale", true))).is_false()
	host.is_shaken = false
	assert_int(MoraleHarness.morale_target(_main, host)).is_equal(5)
	host.is_shaken = true
	_schedule_answer(true)  # a reopened prompt would be counted
	await MoraleHarness.morale_test(_main, host, "You")
	await get_tree().create_timer(0.3).timeout
	assert_int(_prompts_seen).is_equal(1)
	await Boot.settle(get_tree())


func test_accept_is_remembered_and_uses_hero_quality() -> void:
	var host := _joined_human()
	_schedule_answer(true)
	await MoraleHarness.morale_test(_main, host, "You")
	assert_int(_prompts_seen).is_equal(1)
	assert_bool(bool(host.unit_properties.get("hero_tests_morale", false))).is_true()
	host.is_shaken = false
	assert_int(MoraleHarness.morale_target(_main, host)).is_equal(3)
	await Boot.settle(get_tree())


func test_guest_decline_sets_the_peers_morale_target_in_automatic_play() -> void:
	await _guest_declines(false)


func test_guest_decline_sets_the_peers_morale_target_in_coop() -> void:
	await _guest_declines(true)


func _guest_declines(coop: bool) -> void:
	var net: SkirmishTable.WireNet = auto_free(SkirmishTable.WireNet.new())
	net.army_manager = _main.opr_army_manager
	var original: Node = _main.network_manager
	_main.network_manager = net
	net.is_host = false
	if not coop:
		_main.solo_ai_slots = {}
		_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var host := _joined_human(5)
	_main.opr_army_manager.game_units[host.unit_id] = host
	host.is_shaken = false
	for i in [2, 3, 4]:
		(host.models[i] as ModelInstance).is_alive = false
	_schedule_answer(false)
	await CoreActivation.run_wound_morale(_main, host, 6, 6)
	assert_int(_prompts_seen).is_equal(1)
	assert_bool(bool(host.unit_properties.get("hero_tests_morale", true))).is_false()
	assert_array(net.replay_on_host(host, ["hero_tests_morale"])).is_equal(["hero_tests_morale"])
	assert_bool(bool(host.unit_properties.get("hero_tests_morale", true))).is_false()
	host.is_shaken = false
	assert_int(MoraleHarness.morale_target(_main, host)).is_equal(5)
	_main.network_manager = original
	await Boot.settle(get_tree())
