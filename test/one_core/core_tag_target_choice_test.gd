extends GdUnitTestSuite
## one-core-beats 6.1: a human Precision Tag bearer's owner picks the tagged enemy unit through the core's
## `tag_target:<bearer>` choice (`PromptCard` titled "Precision Tag"); "Automatic" keeps the core's toughest-enemy
## pick, and an AI bearer is never probed and keeps the automatic pick.
## Real: the main scene, NmlCore, CoreActivation.drive, _owner_choice, PromptCard.
const INCH := 0.0254
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _lines: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


func _unit(player: int, name: String, x_in: float, z_in: float, tough: int, rules: Array = [], faction := "battle_brothers") -> GameUnit:
	var u := ParityTable._make_unit(_main, {
		"player": player, "name": name, "models": 1, "x_in": x_in, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": tough, "game_system": "gf",
		"faction_folder": faction, "rules": rules,
	}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	(u.models[0] as ModelInstance).node.global_position.z = z_in * INCH
	return u


func _run_human_tag(pick_small: bool) -> Dictionary:
	var tagger := _unit(1, "Tagger", 0.0, 0.0, 1, ["Precision Tag"], "jackals")
	var big := _unit(2, "Big", 12.0, -4.0, 3)
	var small := _unit(2, "Small", 12.0, 4.0, 1)
	var h := CoreActivation.capture(_main, true)
	var done := [null]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, tagger,
			[{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": ""}], false)
	go.call()
	var asked := false
	var until := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < until:
		if done[0] != null:
			break
		for c in _main.find_children("*", "PromptCard", false, false):
			if str((c as PromptCard).title) == "Precision Tag" and not asked:
				asked = true
				(c as PromptCard).resolve(small.unit_id if pick_small else "")
		await get_tree().process_frame
	return {"asked": asked, "tagger": tagger, "big": big, "small": small}


@warning_ignore('unused_parameter')
func test_human_owner_picks_the_precision_tag_target_via_prompt_card(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag(true)
	assert_bool(bool(res["asked"])).override_failure_message("owner was asked: %s" % [_lines]).is_true()
	assert_int(int((res["small"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(1)
	assert_int(int((res["big"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(0)
	assert_bool(bool((res["tagger"] as GameUnit).unit_properties.get("precision_tag_used", false))).is_true()
	assert_bool(_lines.any(func(l: String) -> bool: return l.begins_with("Precision Tag: Tagger places 1 token, stacked on Small"))).is_true()


@warning_ignore('unused_parameter')
func test_automatic_keeps_the_toughest_enemy_pick(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag(false)
	assert_bool(bool(res["asked"])).override_failure_message("owner was asked: %s" % [_lines]).is_true()
	assert_int(int((res["big"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(1)
	assert_int(int((res["small"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(0)


@warning_ignore('unused_parameter')
func test_ai_precision_tag_bearer_is_never_probed_and_keeps_auto_pick(do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var ai_tagger := _unit(2, "AiTagger", 0.0, 0.0, 1, ["Precision Tag"], "jackals")
	var big := _unit(1, "Big", 12.0, -4.0, 3)
	var small := _unit(1, "Small", 12.0, 4.0, 1)
	var t := [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": ""}]
	var ids := CoreActivation.pending_choices(_main, ai_tagger, t)
	assert_bool(ids.any(func(i: String) -> bool: return i.begins_with("tag_target:"))).is_false()
	var h := CoreActivation.capture(_main, true)
	await CoreActivation.drive(_main, h, ai_tagger, t, true)
	assert_int(int(big.unit_properties.get("tag_markers", 0))).is_equal(1)
	assert_int(int(small.unit_properties.get("tag_markers", 0))).is_equal(0)
