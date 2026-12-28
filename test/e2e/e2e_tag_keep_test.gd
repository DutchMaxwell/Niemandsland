extends GdUnitTestSuite
## Piercing Tag, Piercing Target, Precision Tag and Precision Target (rules version 199):
## once per game, during this model's activation, before attacking. The owner sees
## Automatic / Keep for later / Tag (even with 1 legal target or no more targets than tokens).
## Esc, close (x) and a lost connection keep the rule unspent so the card opens again next activation.
## Recurring rules (Spotters, Marks, Debuffs) keep Automatic / Pick with Esc = Automatic.
## Real: main scene, list import, NmlCore, CoreActivation.drive, _owner_choice, PromptCard, SaveManager, UndoManager.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const OwnerResend := preload("res://test/support/owner_resend_harness.gd")
const INCH := 0.0254
const SAVE_PATH := "user://e2e_tag_keep_save_test.json"

var _t: SkirmishTable
var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	DirAccess.remove_absolute(SAVE_PATH)
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0


func _henchmen_data(rule := "Piercing Tag", rating := 2, unit_name := "Gunsmith Henchmen", uid := "u_tag") -> Dictionary:
	var r := {"name": rule, "label": "%s(%d)" % [rule, rating] if rating > 0 else rule}
	if rating > 0:
		r["rating"] = rating
	return {
		"id": "tag_keep_import_" + uid,
		"name": "Inquisition",
		"gameSystem": "gf",
		"units": [{
			"id": uid, "selectionId": uid, "name": unit_name, "size": 1, "cost": 0,
			"quality": 4, "defense": 4, "rules": [r], "items": [],
			"loadout": [{
				"name": "Rifle", "type": "ArmyBookWeapon", "count": 1, "range": 24,
				"attacks": 1, "specialRules": [], "label": "Rifle (24\", A1)",
			}],
		}],
	}


func _import_henchmen(player := 1, rule := "Piercing Tag", rating := 2, faction := "human_inquisition",
		unit_name := "Gunsmith Henchmen") -> GameUnit:
	var am: OPRArmyManager = _t.main.opr_army_manager
	var uid := "u_tag_%d_%d" % [player, am.game_units.size()]
	var army: OPRApiClient.OPRArmy = am.api_client.build_army_offline(_henchmen_data(rule, rating, unit_name, uid))
	army.player_id = player
	am.armies[player] = army
	await am.spawn_army(army)
	am.settle_spawn_drop()
	await E2EBoot.settle(get_tree())
	for u: GameUnit in am.get_all_game_units():
		if u.get_name() == unit_name and int(u.unit_properties.get("player_id", 0)) == player:
			u.unit_properties["faction_folder"] = faction
			(u.models[0] as ModelInstance).node.global_position = Vector3((12.0 if player == 2 else 0.0) * INCH, 0.0, 0.0)
			return u
	return null


func _card(title: String = "") -> PromptCard:
	for c in _t.main.get_children():
		if c is PromptCard and not c.is_queued_for_deletion():
			if title.is_empty() or str((c as PromptCard).title) == title:
				return c as PromptCard
	return null


func _action_buttons(card: PromptCard) -> Array:
	var row := card.ok_button.get_parent() as HBoxContainer
	var out: Array = []
	for child in row.get_children():
		if child is Button:
			out.append(child as Button)
	return out


func _card_body_text(card: PromptCard) -> String:
	for lbl in card.find_children("*", "Label", true, false):
		var l := lbl as Label
		if l.text.contains("check "):
			return l.text
	return ""


func _drive_and_click(unit: GameUnit, rule: String, action: String, check_names: Array = [],
		ai := false) -> Dictionary:
	var h := CoreActivation.capture(_t.main, true)
	var done := [null]
	var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": ""}]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_t.main, h, unit, t, ai)
	go.call()
	var info := {"asked": false, "buttons": [], "body": "", "disabled_empty": false}
	var until := Time.get_ticks_msec() + 15000
	while done[0] == null and Time.get_ticks_msec() < until:
		var card := _card(rule)
		if card != null and not info["asked"]:
			info["asked"] = true
			var btns := _action_buttons(card)
			info["buttons"] = btns.map(func(b: Button) -> String: return b.text)
			info["body"] = _card_body_text(card)
			info["disabled_empty"] = card.ok_button.disabled
			await _t.runner.simulate_frames(2)
			match action:
				"keep":
					btns[1].pressed.emit()
				"auto":
					btns[0].pressed.emit()
				"close":
					var close := card.find_child("CloseButton", true, false) as Button
					close.pressed.emit()
				"esc":
					var ev := InputEventKey.new()
					ev.keycode = KEY_ESCAPE
					ev.pressed = true
					_t.main.get_viewport().push_input(ev)
				"tag":
					for b in card.rows.find_children("*", "CheckBox", true, false):
						var cb := b as CheckBox
						if check_names.has(cb.text):
							cb.button_pressed = true
					assert_bool(card.ok_button.disabled).is_false()
					card.ok_button.pressed.emit()
		await get_tree().process_frame
	info["step"] = done[0].get("step", "") if done[0] != null else "timeout"
	return info


## Solo against the computer with a list-imported Gunsmith Henchmen unit:
## 1 target shows "check the enemy to stack 2:" and exact button order [Automatic, Keep for later, Tag];
## Keep for later, Esc and x leave it unspent; next activation tags and spends; third activation asks nothing;
## AI bearer places automatically without opening a card.
func test_solo_import_one_target_keep_esc_close_then_tag_and_ai_auto() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(199)
	SoloHarness.instant(_t.main, false)
	var tagger := await _import_henchmen(1, "Piercing Tag", 2, "human_inquisition")
	assert_object(tagger).is_not_null()
	var foe := _t.unit("gf", 2, "Battle Brothers", 1, 3, 12.0, 0.0)

	# 1) One legal target: real click on "Keep for later" keeps it unspent.
	var r1 := await _drive_and_click(tagger, "Piercing Tag", "keep")
	assert_bool(bool(r1["asked"])).is_true()
	assert_array(r1["buttons"]).is_equal(["Automatic", "Keep for later", "Tag"])
	assert_bool(bool(r1["disabled_empty"])).is_true()
	assert_str(str(r1["body"])).is_equal("Gunsmith Henchmen's Piercing Tag: check the enemy to stack 2:")
	assert_bool(bool(tagger.unit_properties.get("piercing_tag_used", false))).is_false()
	assert_int(int(foe.unit_properties.get("piercing_tag_markers", 0))).is_equal(0)

	# 2) Esc also keeps it unspent.
	_t.main.opr_army_manager.current_round = 2
	var r2 := await _drive_and_click(tagger, "Piercing Tag", "esc")
	assert_bool(bool(r2["asked"])).is_true()
	assert_bool(bool(tagger.unit_properties.get("piercing_tag_used", false))).is_false()
	assert_int(int(foe.unit_properties.get("piercing_tag_markers", 0))).is_equal(0)

	# 3) Close (x) button also keeps it unspent.
	_t.main.opr_army_manager.current_round = 3
	var r3 := await _drive_and_click(tagger, "Piercing Tag", "close")
	assert_bool(bool(r3["asked"])).is_true()
	assert_bool(bool(tagger.unit_properties.get("piercing_tag_used", false))).is_false()

	# 4) Next activation: add a 2nd enemy (2 targets == 2 tokens) -> sentence shows stack or spread; click Tag -> spent.
	var foe2 := _t.unit("gf", 2, "Assault Brothers", 1, 2, 12.0, 4.0)
	_t.main.opr_army_manager.current_round = 4
	var r4 := await _drive_and_click(tagger, "Piercing Tag", "tag", ["Assault Brothers"])
	assert_bool(bool(r4["asked"])).is_true()
	assert_str(str(r4["body"])).is_equal("Gunsmith Henchmen's Piercing Tag: check 1 enemy to stack 2, or up to 2 for 1 each:")
	assert_bool(bool(tagger.unit_properties.get("piercing_tag_used", false))).is_true()
	assert_int(int(foe2.unit_properties.get("piercing_tag_markers", 0))).is_equal(2)
	assert_int(int(foe.unit_properties.get("piercing_tag_markers", 0))).is_equal(0)

	# 5) Already spent: card never opens again.
	var r5 := await _drive_and_click(tagger, "Piercing Tag", "keep")
	assert_bool(bool(r5["asked"])).is_false()

	# 6) AI bearer keeps its automatic use without opening any card.
	var ai_tagger := await _import_henchmen(2, "Piercing Tag", 2, "human_inquisition", "Ai Henchmen")
	assert_object(ai_tagger).is_not_null()
	(ai_tagger.models[0] as ModelInstance).node.global_position = Vector3(12.0 * INCH, 0.0, -4.0 * INCH)
	var r_ai := await _drive_and_click(ai_tagger, "Piercing Tag", "keep", [], true)
	assert_bool(bool(r_ai["asked"])).is_false()
	assert_bool(bool(ai_tagger.unit_properties.get("piercing_tag_used", false))).is_true()
	assert_int(int(tagger.unit_properties.get("piercing_tag_markers", 0))).is_equal(2)


## Recurring rules (Marks/Debuffs/Spotters) keep [Automatic, Pick] with Esc = Automatic.
## Manual automation level asks nothing.
func test_recurring_rules_keep_automatic_and_manual_level_asks_nothing() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(199)
	SoloHarness.instant(_t.main, false)
	var picker := _t.unit("gf", 1, "Picker", 1, 1, 0.0, 0.0, {}, ["Speed Debuff"])
	picker.unit_properties["faction_folder"] = "dwarf_guilds"
	_t.unit("gf", 2, "Big", 1, 3, 12.0, -3.0)
	_t.unit("gf", 2, "Small", 1, 1, 12.0, 3.0)
	var r := await _drive_and_click(picker, "Speed Debuff", "esc")
	assert_bool(bool(r["asked"])).is_true()
	assert_array(r["buttons"]).is_equal(["Automatic", "Pick"])
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.begins_with("Speed Debuff:") and l.ends_with("(automatic)"))).is_true()

	# Manual automation level: unit activation does not run core questions.
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var tagger := await _import_henchmen(1, "Piercing Tag", 2, "human_inquisition")
	assert_bool(await _t.start(tagger)).is_false()
	assert_object(_card()).is_null()


## Hotseat (two people at one table): player 1 keeps in round 1, player 2 keeps in round 1,
## both use in round 2; joined Hero and lone Hero after host falls keep then spend.
func test_hotseat_and_joined_then_lone_hero_keep_and_spend() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(199)
	SoloHarness.instant(_t.main, false)
	var host := _t.unit("gf", 1, "Squad", 1, 1, 0.0, 0.0)
	host.unit_properties["faction_folder"] = "human_inquisition"
	var hero := _t.unit("gf", 1, "Inquisitor", 1, 3, 0.0, 1.0, {}, ["Hero", "Piercing Tag(2)"])
	hero.unit_properties["faction_folder"] = "human_inquisition"
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	var p2 := _t.unit("gf", 2, "Targeter", 1, 3, 12.0, 0.0, {}, ["Precision Target(1)"])
	p2.unit_properties["faction_folder"] = "blessed_sisters"

	# Round 1: joined Hero keeps; Player 2 keeps.
	var rh1 := await _drive_and_click(host, "Piercing Tag", "keep")
	assert_bool(bool(rh1["asked"])).is_true()
	assert_bool(bool(hero.unit_properties.get("piercing_tag_used", false))).is_false()
	var rp2 := await _drive_and_click(p2, "Precision Target", "keep")
	assert_bool(bool(rp2["asked"])).is_true()
	assert_bool(bool(p2.unit_properties.get("precision_target_used", false))).is_false()

	# Host model falls -> Hero left alone activates in round 2 and tags Player 2.
	_t.main.opr_army_manager.current_round = 2
	(host.models[0] as ModelInstance).is_alive = false
	(host.models[0] as ModelInstance).wounds_current = 0
	var rh2 := await _drive_and_click(host, "Piercing Tag", "tag", ["Targeter"])
	assert_bool(bool(rh2["asked"])).is_true()
	assert_array(rh2["buttons"]).is_equal(["Automatic", "Keep for later", "Tag"])
	assert_str(str(rh2["body"])).is_equal("Inquisitor's Piercing Tag: check the enemy to stack 2:")
	assert_bool(bool(hero.unit_properties.get("piercing_tag_used", false))).is_true()
	assert_int(int(p2.unit_properties.get("piercing_tag_markers", 0))).is_equal(2)

	# Player 2 clicks Automatic in round 2 -> spends Precision Target.
	var rp2_auto := await _drive_and_click(p2, "Precision Target", "auto")
	assert_bool(bool(rp2_auto["asked"])).is_true()
	assert_bool(bool(p2.unit_properties.get("precision_target_used", false))).is_true()


## Online as host and as guest: host keeps; guest closes the card (Keep for later) -> host keeps;
## guest disconnects (vacant peer) -> host logs kept for later and spends nothing.
func test_online_host_keep_guest_close_and_guest_disconnect() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.need_epoch(199)
	SoloHarness.instant(_t.main, false)
	var host_u := await _import_henchmen(1, "Piercing Tag", 2, "human_inquisition")
	var guest_u := _t.unit("gf", 2, "GuestTagger", 1, 3, 12.0, 0.0, {}, ["Precision Tag(2)"])
	guest_u.unit_properties["faction_folder"] = "jackals"

	# 1) Online host keeps its own tag card.
	var rh := await _drive_and_click(host_u, "Piercing Tag", "keep")
	assert_bool(bool(rh["asked"])).is_true()
	assert_bool(bool(host_u.unit_properties.get("piercing_tag_used", false))).is_false()

	# 2) Online guest disconnects (seat 2 has no peer): host asks guest's tagger -> keeps without spending.
	_t.net.peer_to_slot.clear()
	var h := CoreActivation.capture(_t.main, true)
	var res: Dictionary = await CoreActivation.drive(_t.main, h, guest_u,
		[{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": ""}], false)
	assert_str(str(res.get("step", ""))).is_equal("done")
	assert_bool(bool(guest_u.unit_properties.get("precision_tag_used", false))).is_false()
	assert_int(int(host_u.unit_properties.get("tag_markers", 0))).is_equal(0)
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("Precision Tag is kept for later"))).is_true()

	# 3) Online guest is connected and closes the card (Keep for later) -> guest sends "keep" -> host keeps unspent
	# without logging a false "no answer from" line.
	var no_ans_before := _t.lines.filter(func(l: String) -> bool: return l.contains("no answer from")).size()
	assert_int(no_ans_before).is_equal(1)
	_t.net.peer_to_slot[42] = 2
	_t.net.human_slots = [2]
	_t.net.wire.clear()
	var h2 := CoreActivation.capture(_t.main, true)
	var done := [null]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_t.main, h2, guest_u,
			[{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": ""}], false)
	go.call()
	var replied := false
	var until := Time.get_ticks_msec() + 10000
	while done[0] == null and Time.get_ticks_msec() < until:
		for f in _t.net.wire:
			if str(f["t"]) == "request_roll" and not replied:
				replied = true
				var p: Dictionary = f["p"]
				var ask: Dictionary = (p.get("ask", {}) as Dictionary).get("choice", {})
				assert_bool(bool((ask.get("ctx", {}) as Dictionary).get("keep", false))).is_true()
				# Verify real guest-side card close produces "keep":
				var gcard_done := [""]
				var ggo := func() -> void:
					gcard_done[0] = await _t.main._solo_ask_tag_target(guest_u, ask["options"], ask["ctx"])
				ggo.call()
				var gt0 := Time.get_ticks_msec()
				while _card("Precision Tag") == null and Time.get_ticks_msec() - gt0 < 5000:
					await get_tree().process_frame
				var gc := _card("Precision Tag")
				assert_object(gc).is_not_null()
				(gc.find_child("CloseButton", true, false) as Button).pressed.emit()
				while gcard_done[0].is_empty() and Time.get_ticks_msec() - gt0 < 5000:
					await get_tree().process_frame
				var guest_ans: String = gcard_done[0]
				assert_str(guest_ans).is_equal("keep")
				_t.main._on_network_command("roll_result", OwnerResend.answer_frame(_t.main, int(p["req"]), [guest_ans]), 42)
		await get_tree().process_frame
	assert_bool(replied).is_true()
	assert_str(str(done[0].get("step", ""))).is_equal("done")
	assert_bool(bool(guest_u.unit_properties.get("precision_tag_used", false))).is_false()
	assert_int(int(host_u.unit_properties.get("tag_markers", 0))).is_equal(0)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("no answer from")).size()) \
		.override_failure_message("guest answered keep; must not log a second 'no answer from': %s" % [_t.lines]) \
		.is_equal(no_ans_before)

	# 4) Computer unit in an online room whose tag_target question is explicitly probed on drive():
	# must take "auto" (place markers & spend), NEVER "keep".
	_t.net.human_slots = []
	_t.net.peer_to_slot.clear()
	_t.main.solo_ai_slots = {2: true}
	var ai_u := _t.unit("gf", 2, "AiOnlineTagger", 1, 3, 12.0, 4.0, {}, ["Piercing Tag(2)"])
	ai_u.unit_properties["faction_folder"] = "human_inquisition"
	var h3 := CoreActivation.capture(_t.main, true)
	var r_ai: Dictionary = await CoreActivation.drive(_t.main, h3, ai_u, [
		{"t": "begin"},
		{"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": ""},
		{"t": "choice", "id": "tag_target:%s" % ai_u.unit_id, "option": ""},
	], false)
	assert_str(str(r_ai.get("step", ""))).is_equal("done")
	assert_bool(bool(ai_u.unit_properties.get("piercing_tag_used", false))).is_true()
	assert_int(int(host_u.unit_properties.get("piercing_tag_markers", 0))).is_equal(2)


## Save & Load, Undo, and Next Round while the tag card is open.
func test_save_load_undo_and_next_round_while_card_is_open() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(199)
	SoloHarness.instant(_t.main, false)
	var tagger := await _import_henchmen(1, "Piercing Tag", 2, "human_inquisition")
	var foe := _t.unit("gf", 2, "Battle Brothers", 1, 3, 12.0, 0.0)
	for u: GameUnit in [tagger, foe]:
		for m: ModelInstance in u.models:
			if m.node.get_parent() != _t.main.object_manager:
				m.node.reparent(_t.main.object_manager)
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")

	# 1) Next Round while the card is open -> card closes, activation cut short, tag NOT spent.
	var h_open := CoreActivation.capture(_t.main, true)
	var cut := [null]
	var go := func() -> void:
		cut[0] = await CoreActivation.drive(_t.main, h_open, tagger,
			[{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": ""}], false)
	go.call()
	var t0 := Time.get_ticks_msec()
	while _card("Piercing Tag") == null and Time.get_ticks_msec() - t0 < 8000:
		await get_tree().process_frame
	assert_object(_card("Piercing Tag")).is_not_null()
	await _t.main._do_next_round()
	while cut[0] == null and Time.get_ticks_msec() - t0 < 12000:
		await get_tree().process_frame
	assert_object(cut[0]).is_not_null()
	assert_str(str(cut[0].get("step", ""))).is_equal("cancelled")
	assert_bool(bool(tagger.unit_properties.get("piercing_tag_used", false))).is_false()
	assert_int(int(foe.unit_properties.get("piercing_tag_markers", 0))).is_equal(0)

	# 2) After Keep: undo of the activation AND Next Round both leave the card opening again.
	var before_keep: Dictionary = _t.main.save_manager.serialize_game_state()
	var r_keep := await _drive_and_click(tagger, "Piercing Tag", "keep")
	assert_bool(bool(r_keep["asked"])).is_true()
	assert_bool(bool(tagger.unit_properties.get("piercing_tag_used", false))).is_false()
	assert_int(await _t.main.save_manager.restore_state(before_keep)).is_equal(OK)
	var after_keep_undo: GameUnit = _t.main.opr_army_manager.get_game_unit_by_id(tagger.unit_id)
	var r_after_undo := await _drive_and_click(after_keep_undo, "Piercing Tag", "keep")
	assert_bool(bool(r_after_undo["asked"])).is_true()
	await _t.main._do_next_round()
	var r_next_round := await _drive_and_click(after_keep_undo, "Piercing Tag", "keep")
	assert_bool(bool(r_next_round["asked"])).is_true()

	# 3) Save & Load after keeping: unspent tag survives save/load and opens again.
	assert_int(_t.main.save_manager.save_game(SAVE_PATH)).is_equal(OK)
	assert_int(await _t.main.save_manager.load_game(SAVE_PATH)).is_equal(OK)
	var loaded_tagger: GameUnit = _t.main.opr_army_manager.get_game_unit_by_id(tagger.unit_id)
	var loaded_foe: GameUnit = _t.main.opr_army_manager.get_game_unit_by_id(foe.unit_id)
	assert_object(loaded_tagger).is_not_null()
	assert_bool(bool(loaded_tagger.unit_properties.get("piercing_tag_used", false))).is_false()
	# Snapshot before spending (Undo), spend, then Undo restores unspent flag and clears markers.
	var before_spend: Dictionary = _t.main.save_manager.serialize_game_state()
	var r_tag := await _drive_and_click(loaded_tagger, "Piercing Tag", "tag", ["Battle Brothers"])
	assert_bool(bool(r_tag["asked"])).is_true()
	assert_bool(bool(loaded_tagger.unit_properties.get("piercing_tag_used", false))).is_true()
	assert_int(int(loaded_foe.unit_properties.get("piercing_tag_markers", 0))).is_equal(2)
	assert_int(await _t.main.save_manager.restore_state(before_spend)).is_equal(OK)
	var undone_tagger: GameUnit = _t.main.opr_army_manager.get_game_unit_by_id(tagger.unit_id)
	var undone_foe: GameUnit = _t.main.opr_army_manager.get_game_unit_by_id(foe.unit_id)
	assert_bool(bool(undone_tagger.unit_properties.get("piercing_tag_used", false))).is_false()
	assert_int(int(undone_foe.unit_properties.get("piercing_tag_markers", 0))).is_equal(0)
	var r_again := await _drive_and_click(undone_tagger, "Piercing Tag", "keep")
	assert_bool(bool(r_again["asked"])).is_true()
