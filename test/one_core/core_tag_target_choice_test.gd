extends GdUnitTestSuite
## one-core-beats 6.1: a human bearer of Precision Tag, Precision Target or Piercing Tag picks
## target(s) through the core's `tag_target:<bearer>` choice (one PromptCard with CheckBox rows):
## Precision Tag and Piercing Tag stack X on one checked unit or spread 1 each over 2..X;
## Precision Target puts one flat token on each of 1..X checked units; Cancel ("Automatic") keeps
## the core's automatic pick; AI bearers are never probed.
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


func _unit(player: int, name: String, x_in: float, z_in: float, tough: int,
		rules: Array = [], faction := "battle_brothers") -> GameUnit:
	var u := ParityTable._make_unit(_main, {
		"player": player, "name": name, "models": 1, "x_in": x_in, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": tough, "game_system": "gf",
		"faction_folder": faction, "rules": rules,
	}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	(u.models[0] as ModelInstance).node.global_position.z = z_in * INCH
	return u


## Drive a `<rule>(2)` activation against three enemies (Big T3, Mid T2, Small T1).
## `check_names`: enemy names to tick before clicking OK; empty array clicks Cancel ("Automatic").
func _run_human_tag(check_names: Array, check_over_limit := false,
		rule := "Precision Tag", faction := "jackals") -> Dictionary:
	var tagger := _unit(1, "Tagger", 0.0, 0.0, 1, ["%s(2)" % rule], faction)
	var big := _unit(2, "Big", 12.0, -5.0, 3)
	var mid := _unit(2, "Mid", 12.0, 0.0, 2)
	var small := _unit(2, "Small", 12.0, 5.0, 1)
	var h := CoreActivation.capture(_main, true)
	var done := [null]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, tagger,
			[{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": ""}], false)
	go.call()
	var asked := false
	var checks_found := 0
	var disabled_empty := false
	var disabled_over := false
	var until := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < until:
		if done[0] != null:
			break
		for c in _main.find_children("*", "PromptCard", false, false):
			var card := c as PromptCard
			if str(card.title) == rule and not asked:
				asked = true
				var boxes := card.rows.find_children("*", "CheckBox", true, false)
				checks_found = boxes.size()
				disabled_empty = card.ok_button != null and card.ok_button.disabled
				if check_over_limit and boxes.size() >= 3:
					for b in boxes:
						(b as CheckBox).button_pressed = true
					disabled_over = card.ok_button != null and card.ok_button.disabled
					for b in boxes:
						(b as CheckBox).button_pressed = false
				if check_names.is_empty():
					card.resolve("")
				else:
					for b in boxes:
						var cb := b as CheckBox
						if check_names.has(cb.text):
							cb.button_pressed = true
					card.resolve(true)
		await get_tree().process_frame
	return {
		"asked": asked, "checks": checks_found,
		"disabled_empty": disabled_empty, "disabled_over": disabled_over,
		"tagger": tagger, "big": big, "mid": mid, "small": small,
	}


@warning_ignore("unused_parameter")
func test_human_owner_stacks_precision_tag_tokens_on_one_checked_unit(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag(["Small"])
	assert_bool(bool(res["asked"])).override_failure_message("owner asked: %s" % [_lines]).is_true()
	assert_int(int(res["checks"])).is_equal(3)
	assert_bool(bool(res["disabled_empty"])).is_true()
	assert_int(int((res["small"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(2)
	assert_int(int((res["big"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(0)
	assert_int(int((res["mid"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(0)
	assert_bool(bool((res["tagger"] as GameUnit).unit_properties.get("precision_tag_used", false))) \
		.is_true()
	assert_bool(_lines.any(func(l: String) -> bool:
		return l.begins_with("Precision Tag: Tagger places 2 tokens, stacked on Small"))).is_true()


@warning_ignore("unused_parameter")
func test_human_owner_spreads_precision_tag_tokens_across_two_checked_units(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag(["Big", "Small"], true)
	assert_bool(bool(res["asked"])).override_failure_message("owner asked: %s" % [_lines]).is_true()
	assert_bool(bool(res["disabled_over"])).is_true()
	assert_int(int((res["big"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(1)
	assert_int(int((res["mid"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(0)
	assert_int(int((res["small"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(1)
	assert_bool(_lines.any(func(l: String) -> bool:
		return l.begins_with("Precision Tag: Tagger places 1 token each, spread over 2 units"))) \
		.is_true()


@warning_ignore("unused_parameter")
func test_automatic_keeps_the_core_auto_pick(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag([])
	assert_bool(bool(res["asked"])).override_failure_message("owner asked: %s" % [_lines]).is_true()
	assert_int(int((res["big"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(1)
	assert_int(int((res["mid"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(1)
	assert_int(int((res["small"] as GameUnit).unit_properties.get("tag_markers", 0))).is_equal(0)


@warning_ignore("unused_parameter")
func test_ai_precision_tag_bearer_is_never_probed_and_keeps_auto_pick(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var ai_tagger := _unit(2, "AiTagger", 0.0, 0.0, 1, ["Precision Tag(2)"], "jackals")
	var big := _unit(1, "Big", 12.0, -5.0, 3)
	var mid := _unit(1, "Mid", 12.0, 0.0, 2)
	var small := _unit(1, "Small", 12.0, 5.0, 1)
	var t := [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": ""}]
	var ids := CoreActivation.pending_choices(_main, ai_tagger, t)
	assert_bool(ids.any(func(i: String) -> bool: return i.begins_with("tag_target:"))).is_false()
	var h := CoreActivation.capture(_main, true)
	await CoreActivation.drive(_main, h, ai_tagger, t, true)
	assert_int(int(big.unit_properties.get("tag_markers", 0))).is_equal(1)
	assert_int(int(mid.unit_properties.get("tag_markers", 0))).is_equal(1)
	assert_int(int(small.unit_properties.get("tag_markers", 0))).is_equal(0)


@warning_ignore("unused_parameter")
func test_human_owner_picks_precision_target_units_with_one_flat_token_each(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag(["Small"], false, "Precision Target", "blessed_sisters")
	assert_bool(bool(res["asked"])).override_failure_message("owner asked: %s" % [_lines]).is_true()
	assert_int(int(res["checks"])).is_equal(3)
	assert_bool(bool(res["disabled_empty"])).is_true()
	var small_mods: Array = SoloHarness.spell_mods_of(_main, res["small"] as GameUnit)
	assert_int(small_mods.size()).override_failure_message("one token on Small: %s" % [small_mods]).is_equal(1)
	assert_int(int((small_mods[0] as Dictionary).get("hit_mod", 0))).is_equal(1)
	assert_int(SoloHarness.spell_mods_of(_main, res["big"] as GameUnit).size()).is_equal(0)
	assert_int(SoloHarness.spell_mods_of(_main, res["mid"] as GameUnit).size()).is_equal(0)
	assert_bool(bool((res["tagger"] as GameUnit).unit_properties.get("precision_target_used", false))) 		.is_true()
	assert_bool(_lines.any(func(l: String) -> bool:
		return l.begins_with("Precision Target: Tagger places 1 token on each of Small"))).is_true()


@warning_ignore("unused_parameter")
func test_human_owner_spreads_precision_target_over_two_checked_units(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag(["Big", "Small"], true, "Precision Target", "blessed_sisters")
	assert_bool(bool(res["asked"])).override_failure_message("owner asked: %s" % [_lines]).is_true()
	assert_bool(bool(res["disabled_over"])).is_true()
	for key in ["big", "small"]:
		var mods: Array = SoloHarness.spell_mods_of(_main, res[key] as GameUnit)
		assert_int(mods.size()).override_failure_message("%s one token: %s" % [key, mods]).is_equal(1)
		assert_int(int((mods[0] as Dictionary).get("hit_mod", 0))).is_equal(1)
	assert_int(SoloHarness.spell_mods_of(_main, res["mid"] as GameUnit).size()).is_equal(0)
	assert_bool(_lines.any(func(l: String) -> bool:
		return l.begins_with("Precision Target: Tagger places 1 token on each of Big, Small"))).is_true()


@warning_ignore("unused_parameter")
func test_automatic_keeps_the_core_auto_pick_for_precision_target(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag([], false, "Precision Target", "blessed_sisters")
	assert_bool(bool(res["asked"])).override_failure_message("owner asked: %s" % [_lines]).is_true()
	assert_int(SoloHarness.spell_mods_of(_main, res["big"] as GameUnit).size()).is_equal(1)
	assert_int(SoloHarness.spell_mods_of(_main, res["mid"] as GameUnit).size()).is_equal(1)
	assert_int(SoloHarness.spell_mods_of(_main, res["small"] as GameUnit).size()).is_equal(0)


@warning_ignore("unused_parameter")
func test_human_owner_stacks_piercing_tag_tokens_on_one_checked_unit(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag(["Small"], false, "Piercing Tag", "alien_hives")
	assert_bool(bool(res["asked"])).override_failure_message("owner asked: %s" % [_lines]).is_true()
	assert_int(int(res["checks"])).is_equal(3)
	assert_bool(bool(res["disabled_empty"])).is_true()
	assert_int(int((res["small"] as GameUnit).unit_properties.get("piercing_tag_markers", 0))).is_equal(2)
	assert_int(int((res["big"] as GameUnit).unit_properties.get("piercing_tag_markers", 0))).is_equal(0)
	assert_int(int((res["mid"] as GameUnit).unit_properties.get("piercing_tag_markers", 0))).is_equal(0)
	assert_bool(bool((res["tagger"] as GameUnit).unit_properties.get("piercing_tag_used", false))) 		.is_true()
	assert_bool(_lines.any(func(l: String) -> bool:
		return l.begins_with("Piercing Tag: Tagger places 2 tokens, stacked on Small"))).is_true()


@warning_ignore("unused_parameter")
func test_human_owner_spreads_piercing_tag_tokens_across_two_checked_units(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag(["Big", "Small"], true, "Piercing Tag", "alien_hives")
	assert_bool(bool(res["asked"])).override_failure_message("owner asked: %s" % [_lines]).is_true()
	assert_bool(bool(res["disabled_over"])).is_true()
	assert_int(int((res["big"] as GameUnit).unit_properties.get("piercing_tag_markers", 0))).is_equal(1)
	assert_int(int((res["mid"] as GameUnit).unit_properties.get("piercing_tag_markers", 0))).is_equal(0)
	assert_int(int((res["small"] as GameUnit).unit_properties.get("piercing_tag_markers", 0))).is_equal(1)
	assert_bool(_lines.any(func(l: String) -> bool:
		return l.begins_with("Piercing Tag: Tagger places 1 token each, spread over 2 units"))).is_true()


@warning_ignore("unused_parameter")
func test_automatic_keeps_the_core_auto_pick_for_piercing_tag(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var res := await _run_human_tag([], false, "Piercing Tag", "alien_hives")
	assert_bool(bool(res["asked"])).override_failure_message("owner asked: %s" % [_lines]).is_true()
	assert_int(int((res["big"] as GameUnit).unit_properties.get("piercing_tag_markers", 0))).is_equal(1)
	assert_int(int((res["mid"] as GameUnit).unit_properties.get("piercing_tag_markers", 0))).is_equal(1)
	assert_int(int((res["small"] as GameUnit).unit_properties.get("piercing_tag_markers", 0))).is_equal(0)


@warning_ignore("unused_parameter")
func test_ai_precision_target_bearer_is_never_probed_and_keeps_auto_pick(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var ai_tagger := _unit(2, "AiTagger", 0.0, 0.0, 1, ["Precision Target(2)"], "blessed_sisters")
	var big := _unit(1, "Big", 12.0, -5.0, 3)
	var mid := _unit(1, "Mid", 12.0, 0.0, 2)
	var small := _unit(1, "Small", 12.0, 5.0, 1)
	var t := [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": ""}]
	var ids := CoreActivation.pending_choices(_main, ai_tagger, t)
	assert_bool(ids.any(func(i: String) -> bool: return i.begins_with("tag_target:"))).is_false()
	var h := CoreActivation.capture(_main, true)
	await CoreActivation.drive(_main, h, ai_tagger, t, true)
	assert_int(SoloHarness.spell_mods_of(_main, big).size()).is_equal(1)
	assert_int(SoloHarness.spell_mods_of(_main, mid).size()).is_equal(1)
	assert_int(SoloHarness.spell_mods_of(_main, small).size()).is_equal(0)
	assert_bool(bool(ai_tagger.unit_properties.get("precision_target_used", false))).is_true()


@warning_ignore("unused_parameter")
func test_ai_piercing_tag_bearer_is_never_probed_and_keeps_auto_pick(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var ai_tagger := _unit(2, "AiTagger", 0.0, 0.0, 1, ["Piercing Tag(2)"], "alien_hives")
	var big := _unit(1, "Big", 12.0, -5.0, 3)
	var mid := _unit(1, "Mid", 12.0, 0.0, 2)
	var small := _unit(1, "Small", 12.0, 5.0, 1)
	var t := [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": ""}]
	var ids := CoreActivation.pending_choices(_main, ai_tagger, t)
	assert_bool(ids.any(func(i: String) -> bool: return i.begins_with("tag_target:"))).is_false()
	var h := CoreActivation.capture(_main, true)
	await CoreActivation.drive(_main, h, ai_tagger, t, true)
	assert_int(int(big.unit_properties.get("piercing_tag_markers", 0))).is_equal(1)
	assert_int(int(mid.unit_properties.get("piercing_tag_markers", 0))).is_equal(1)
	assert_int(int(small.unit_properties.get("piercing_tag_markers", 0))).is_equal(0)
	assert_bool(bool(ai_tagger.unit_properties.get("piercing_tag_used", false))).is_true()
