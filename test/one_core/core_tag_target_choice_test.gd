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
		rules: Array = [], faction := "battle_brothers", melee := false,
		system := "gf") -> GameUnit:
	var u := ParityTable._make_unit(_main, {
		"player": player, "name": name, "models": 1, "x_in": x_in, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": tough, "game_system": system,
		"faction_folder": faction, "rules": rules,
	}, {"name": "Blade" if melee else "Rifle", "range_in": 0 if melee else 24,
		"attacks": 1, "count": 1, "rules": []})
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
	var t := [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": ""}]
	var result := await _drive_pick(tagger, t, rule, check_names, check_over_limit)
	return result.merged({"tagger": tagger, "big": big, "mid": mid, "small": small})


func _drive_pick(tagger: GameUnit, transcript: Array, rule: String, check_names: Array,
		check_over_limit := false) -> Dictionary:
	var h := CoreActivation.capture(_main, true)
	var done := [null]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, tagger, transcript, false)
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
					var auto_btn: Button = null
					for btn in card.find_children("*", "Button", true, false):
						if (btn as Button).text == "Automatic":
							auto_btn = btn as Button
							break
					if auto_btn != null:
						auto_btn.pressed.emit()
					else:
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
		"step": done[0].get("step", "") if done[0] != null else "timeout",
	}


## Only the Mark on the other enemy survives. The attack spends its own even on a miss.
func _mark_enemy(rule: String, faction: String, melee: bool, spent := false) -> void:
	var bearer := _unit(1, "Bearer", 0.0, 0.0, 1, [rule], faction, melee)
	var attacked := _unit(2, "Attacked", 8.0, 0.0, 3)
	var picked := _unit(2, "Picked", 0.0, -10.0, 1)
	var intent := {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": attacked.unit_id}
	if melee:
		intent = {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": attacked.unit_id}
	var transcript := [{"t": "begin"}, intent, {"t": "faces", "faces": [1]}]
	var saved_choices := CoreActivation._choice_on.duplicate()
	if melee:
		CoreActivation._choice_on["post_melee"] = false  # Use an automatic pull-back after the strike.
	var chosen := "Attacked" if spent else "Picked"
	var result := await _drive_pick(bearer, transcript, rule, [chosen])
	CoreActivation._choice_on = saved_choices
	assert_str(result.step).override_failure_message(str([result, _lines])).is_equal("done")
	var attack := "Bearer strikes with Blade at Attacked" if melee else "Bearer fires Rifle at Attacked"
	assert_bool(_lines.any(func(l: String) -> bool: return l.contains(attack))).is_true()
	assert_bool(result.asked).override_failure_message("%s owner not asked: %s" % [rule, _lines]).is_true()
	if not result.asked:
		return
	assert_int(result.checks).is_equal(2)
	var records := SoloHarness.spell_mods_of(_main, picked)
	assert_int(records.size()).is_equal(0 if spent else 1)
	if records.size() == 1:
		assert_str(records[0].beneficiary).is_equal("attackers")
		match rule:
			"Precision Fighting Mark", "Precision Shooting Mark":
				assert_int(int(records[0].get("hit_mod", 0))).is_equal(1)
				assert_str(records[0].scope).is_equal("melee" if melee else "shooting")
			"Increased Shooting Range Mark":
				assert_str(records[0].grants_rule).is_equal('+6" shooting range')
			"Piercing Shooting Mark":
				assert_str(records[0].grants_rule).is_equal("AP(+1) when shooting")
			_:
				assert_str(records[0].grants_rule).is_equal(rule.trim_suffix(" Mark"))
	assert_array(SoloHarness.spell_mods_of(_main, attacked)).is_empty()
	var placed := _lines.find_custom(func(l: String) -> bool: return l.contains(rule) and l.contains("marks " + chosen))
	assert_int(placed).is_greater_equal(0)
	assert_int(placed).is_less(_lines.find_custom(func(l: String) -> bool: return l.contains(attack)))
	assert_int(_lines.filter(func(l: String) -> bool: return l.contains(rule) and l.contains(" marks ")).size()).is_equal(1)


@warning_ignore("unused_parameter")
func test_piercing_mark_keeps_an_enemy_outside_the_volley(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Piercing Shooting Mark", "dao_union", false)


@warning_ignore("unused_parameter")
func test_fighter_mark_keeps_an_enemy_outside_the_melee(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Unpredictable Fighter Mark", "alien_hives", true)


@warning_ignore("unused_parameter")
func test_owner_places_bane_mark(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Bane Mark", "saurian_starhosts", false)


@warning_ignore("unused_parameter")
func test_owner_places_range_mark(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Increased Shooting Range Mark", "eternal_dynasty", false)


@warning_ignore("unused_parameter")
func test_owner_places_precision_mark(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Precision Fighting Mark", "dark_elf_raiders", true)


@warning_ignore("unused_parameter")
func test_charge_spends_precision_mark_without_landing_a_second_copy(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Precision Fighting Mark", "dark_elf_raiders", true, true)


@warning_ignore("unused_parameter")
func test_owner_places_quick_shot_mark(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Quick Shot Mark", "daemons_of_lust", false)


@warning_ignore("unused_parameter")
func test_owner_places_indirect_mark(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Indirect Mark", "robot_legions", false)


@warning_ignore("unused_parameter")
func test_owner_places_precision_shooting_mark(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Precision Shooting Mark", "soul_snatcher_cults", false)


@warning_ignore("unused_parameter")
func test_owner_places_shred_mark(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Shred Mark", "custodian_brothers", false)


@warning_ignore("unused_parameter")
func test_volley_does_not_restore_its_spent_mark(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Piercing Shooting Mark", "dao_union", false, true)


## The fourth enemy is outside the automatic three. Only the checked unit tests.
@warning_ignore("unused_parameter")
func test_mind_control_owner_checks_the_fourth_enemy_in_firefight(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var psion := _unit(1, "Psion", 0.0, 0.0, 1, ["Mind Control"], "jackals", false, "gff")
	var enemies := ["First", "Second", "Third", "Fourth"]
	for i in enemies.size():
		_unit(2, enemies[i], 10.0, -6.0 + 4.0 * i, 4 - i, [], "jackals", false, "gff")
	var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": ""}]
	_main.seed_tray_rng(1)
	var dice := func(e: Dictionary) -> void:
		if str(e["text"]).begins_with("Mind Control: Psion picks"):
			SoloHarness.instant(_main, true)
	_main.battle_log.entry_added.connect(dice)
	var res := await _drive_pick(psion, t, "Mind Control", ["Fourth"], true)
	_main.battle_log.entry_added.disconnect(dice)
	assert_bool(res["asked"]).override_failure_message(str(_lines)).is_true()
	assert_int(res["checks"]).is_equal(4)
	assert_bool(res["disabled_over"]).is_true()
	assert_str(res["step"]).is_equal("done")
	assert_array(_lines).contains(["Mind Control: Psion picks Fourth (picked by the owner)"])
	var tests := _lines.filter(func(l: String) -> bool: return l.contains("forces a morale test"))
	assert_array(tests).is_equal(["Mind Control: Psion forces a morale test on Fourth — passed"])


## The owner can pass up the toughest enemy. Only the checked unit rolls.
@warning_ignore("unused_parameter")
func test_fatigue_debuff_owner_checks_the_third_enemy(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var bearer := _unit(1, "Bearer", 0.0, 0.0, 1, ["Fatigue Debuff"], "daemons_of_war")
	var enemies := ["First", "Second", "Third"]
	for i in enemies.size():
		_unit(2, enemies[i], 10.0, -6.0 + 4.0 * i, 4 - i, [], "daemons_of_war")
	var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": ""}]
	_main.seed_tray_rng(1)
	var dice := func(e: Dictionary) -> void:
		if str(e["text"]).begins_with("Fatigue Debuff: Bearer picks"):
			SoloHarness.instant(_main, true)
	_main.battle_log.entry_added.connect(dice)
	var res := await _drive_pick(bearer, t, "Fatigue Debuff", ["Third"], true)
	_main.battle_log.entry_added.disconnect(dice)
	assert_bool(res["asked"]).override_failure_message(str(_lines)).is_true()
	assert_int(res["checks"]).is_equal(3)
	assert_bool(res["disabled_over"]).is_true()
	assert_str(res["step"]).is_equal("done")
	assert_array(_lines).contains(["Fatigue Debuff: Bearer picks Third (picked by the owner)"])
	var tests := _lines.filter(func(l: String) -> bool: return l.contains("forces a morale test"))
	assert_array(tests).is_equal(["Fatigue Debuff: Bearer forces a morale test on Third — passed"])


## The Drain question waits: no die is rolled and no token moves while it is open, and the next question comes once. A token
## loss with no cast in the activation is the Drain, not a mismatch.
@warning_ignore("unused_parameter")
func test_drain_question_waits_before_any_die_and_the_next_one_comes_once(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var bearer := _unit(1, "Bearer", 0.0, 0.0, 1, ["Spell Drain", "Piercing Tag(2)"], "human_inquisition")
	var near := _unit(2, "Near", 8.0, 0.0, 3, ["Caster(2)"])
	var far := _unit(2, "Far", 12.0, 5.0, 1, ["Caster(2)"])
	near.set_caster_points(2)
	far.set_caster_points(2)
	_main.seed_tray_rng(3)   # the first die is a 1: the Morale test fails
	var dice := func(e: Dictionary) -> void:   # the cards need the batch off, the seeded die needs it on
		if " → " in str(e["text"]):
			SoloHarness.instant(_main, false)
	_main.battle_log.entry_added.connect(dice)
	var rng := SoloHarness.tray_rng_state(_main)
	var asked: Array = []
	var at_first: Array = []
	var run := func() -> void:
		var h := CoreActivation.capture(_main, true)
		var done := [null]
		var go := func() -> void:
			done[0] = await CoreActivation.drive(_main, h, bearer,
				[{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": ""}], false)
		go.call()
		var seen := {}
		var until := Time.get_ticks_msec() + 20000
		while done[0] == null and Time.get_ticks_msec() < until:
			for c in _main.find_children("*", "PromptCard", false, false):
				var card := c as PromptCard
				if seen.has(card.get_instance_id()) or not card.visible:
					continue
				seen[card.get_instance_id()] = true
				asked.append(str(card.title))
				if asked.size() == 1:
					at_first.assign([SoloHarness.tray_rng_state(_main), near.casts_current, far.casts_current])
				if str(card.title) != "Spell Drain":
					card.resolve("")
					continue
				for b in card.rows.find_children("*", "CheckBox", true, false):
					if (b as CheckBox).text == "Far":
						(b as CheckBox).button_pressed = true
				SoloHarness.instant(_main, true)   # before the answer: the die follows it at once
				card.resolve(true)
			await get_tree().process_frame
		assert_object(done[0]).is_not_null()
	await assert_error(run).is_success()
	_main.battle_log.entry_added.disconnect(dice)
	assert_array(asked).is_equal(["Spell Drain", "Piercing Tag"])
	assert_int(_lines.filter(func(l: String) -> bool: return l.ends_with("— Far loses 2 spell tokens")).size()).is_equal(1)
	assert_array(at_first).is_equal([rng, 2, 2])
	assert_int(_lines.filter(func(l: String) -> bool: return l.begins_with("Spell Drain: Bearer picks Far")).size()).is_equal(1)
	assert_int(near.casts_current).is_equal(2)
	assert_int(far.casts_current).override_failure_message("the seed fails the Morale test: %s" % [_lines]).is_equal(0)


@warning_ignore("unused_parameter")
func test_shooter_marks_an_enemy_outside_the_volley(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Unpredictable Shooter Mark", "goblin_reclaimers", false)


@warning_ignore("unused_parameter")
func test_charger_marks_an_enemy_outside_the_melee(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	await _mark_enemy("Furious Mark", "rebel_guerrillas", true)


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


## The Piercing Target line says who chose: the card's Automatic reaches the core as an answer.
func test_the_piercing_target_line_says_who_chose(checks: Array, said: String, test_parameters := [[[], "(automatic)"],
		[["Small"], "(picked by the owner)"]]) -> void:
	var run := await _run_human_tag(checks, false, "Piercing Target", "custodian_brothers")
	assert_bool(run["asked"]).override_failure_message("no card:\n" + "\n".join(_lines)).is_true()
	var line: Array = _lines.filter(func(l: String) -> bool: return l.begins_with("Piercing Target:"))
	assert_int(line.size()).override_failure_message("\n".join(_lines)).is_equal(1)
	assert_str(str(line[0])).ends_with(said)


## Mend asks which wounded model is healed, inside the step: the card's rows name the wounds left, and the checked one heals.
@warning_ignore("unused_parameter")
func test_human_mend_owner_checks_the_model_to_heal(
		do_skip := not ClassDB.class_exists("NmlCore"),
		skip_reason := "NmlCore extension not loaded") -> void:
	var healer := _unit(1, "Healer", 0.0, 0.0, 1, ["Mend"])
	var near := _unit(1, "Near", 1.5, 1.5, 6, [])   # 5 wounds lost: today's pick
	var far := _unit(1, "Far", 1.5, -1.5, 3, [])   # 1 lost
	_unit(2, "Foe", 14.0, 0.0, 1, [])
	(near.models[0] as ModelInstance).wounds_current = 1
	(far.models[0] as ModelInstance).wounds_current = 2
	var h := CoreActivation.capture(_main, true)
	var done := [null]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, healer, [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": ""}], false)
	go.call()
	var rows: Array = []
	var until := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < until and done[0] == null:
		for c in _main.find_children("*", "PromptCard", false, false):
			var card := c as PromptCard
			if str(card.title) == "Mend" and rows.is_empty():
				for b in card.rows.find_children("*", "CheckBox", true, false):
					rows.append((b as CheckBox).text)
					(b as CheckBox).button_pressed = (b as CheckBox).text.begins_with("Far")
				card.resolve(true)
		await get_tree().process_frame
	assert_array(rows).contains_exactly_in_any_order(["Near (1 of 6 wounds left)", "Far (2 of 3 wounds left)"])
	assert_int((far.models[0] as ModelInstance).wounds_current).override_failure_message("%s" % [_lines]).is_equal(3)
	assert_int((near.models[0] as ModelInstance).wounds_current).is_equal(1)
	assert_bool(_lines.any(func(l: String) -> bool:
		return l.begins_with("Mend: Healer heals") and l.contains("patient Far") and l.ends_with("(picked by the owner)"))).is_true()
