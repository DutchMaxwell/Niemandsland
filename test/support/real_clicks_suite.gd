extends GdUnitTestSuite

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Setup := preload("res://test/support/redeploy_facade.gd")

const INCH := 0.0254
const OPEN_AT := Vector2(960, 520)
const SEATS := [["S1"], ["S2"], ["H1"], ["H2"], ["O1"], ["OG2"]]
const PUSH_FACES := [{"t": "faces", "faces": [6, 6]}, {"t": "faces", "faces": [1, 1]},
	{"t": "faces", "faces": [1]}, {"t": "faces", "faces": [5]}]


class GuestNet extends "res://scripts/network_manager.gd":
	var active := true
	var wire: Array = []
	var my_slot := 2
	var host_role := false
	var peer_id := 2
	func is_multiplayer_active() -> bool:
		return active
	func _validate_rpc_ready(_context: String = "") -> bool:
		return active
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "to": target_peer})
		return true
	func slot_has_human_peer(slot: int) -> bool:
		for p in peer_to_slot:
			if int(peer_to_slot[p]) == slot:
				return true
		return false
	func _is_session_host() -> bool:
		return host_role
	func get_my_peer_id() -> int:
		return peer_id
	func get_my_player_slot() -> int:
		return my_slot
	func push_roster_to_peer(_peer_id: int) -> void:
		pass
	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass
	func disconnect_game() -> void:
		active = false
		is_host = false
		connected_peers.clear()
		peer_to_slot.clear()
		slot_to_peer.clear()


var _t: SkirmishTable
var _guest: GuestNet
var _net_for_slot: Object
var _picked: Array = []


func before_test() -> void:
	_picked.clear()


func after_test() -> void:
	CoreActivation.finish_replace_pick(false)
	CoreActivation.skip_push_pick()
	if _t != null:
		_t.teardown()
	_t = null
	_guest = null
	_net_for_slot = null
	_picked.clear()


func _base_seat(label: String) -> String:
	if label.begins_with("S"):
		return "S"
	if label.begins_with("H"):
		return "H"
	return "O"


func _local(label: String) -> int:
	return int(label.right(1))


func _boot(label: String) -> void:
	if _t != null:
		_t.teardown()
		_t = null
		_guest = null
		_net_for_slot = null
	_t = await SkirmishTable.boot(self, _base_seat(label))
	_t.main.radial_menu_controller.radial_menu.action_selected.connect(
		func(id: String, _c: Dictionary) -> void: _picked.append(id))
	if _base_seat(label) == "O":
		var other_peer := 2 if _local(label) == 1 else 1
		_t.net.peer_to_slot = {1: 1, 2: 2}
		_t.net.slot_to_peer = {1: 1, 2: 2}
		_t.net.human_slots = [1, 2]
		_t.net.connected_peers.assign([other_peer])
		_guest = self.auto_free(GuestNet.new())
		_guest.is_host = _local(label) == 1
		_guest.host_role = _guest.is_host
		_guest.peer_id = 1 if _guest.is_host else 2
		_guest.my_slot = _local(label)
		_guest.peer_to_slot = {1: 1, 2: 2}
		_guest.slot_to_peer = {1: 1, 2: 2}
		_guest.token_to_slot = {"tok-1": 1, "tok-2": 2}
		_guest.connected_peers.assign([other_peer])
		_guest.validated_peers[other_peer] = true
		_guest.army_manager = _t.main.opr_army_manager
		_t.main.network_manager = _guest
		_t.main.radial_menu_controller.network_manager = _guest
		for pair in SkirmishTable.RECEIVE_DOORS:
			if _guest.has_signal(pair[0]) and _t.main.has_method(pair[1]):
				_guest.connect(pair[0], Callable(_t.main, pair[1]))
		_net_for_slot = _guest
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.current_round = 1
	if _base_seat(label) == "S" and _local(label) == 2:
		SoloHarness.start(_t.main, [1], 2)
	if _base_seat(label) == "H" or _base_seat(label) == "O":
		SoloHarness.turn_to(_t.main, _local(label))
	SoloHarness.fast(_t.main)
	SoloHarness.auto_saves(_t.main)
	SoloHarness.lesson_paused(_t.main)


func _reset_case() -> void:
	CoreActivation.finish_replace_pick(false)
	CoreActivation.skip_push_pick()
	_t.reset()
	_t.main.opr_army_manager.rule_state.clear()
	await _t.runner.simulate_frames(2)


func _unit(pid: int, unit_name: String, models: int, x_in: float, z_in: float, sys: String = "gff",
		faction: String = "robot_legions", rules: Array = [], tough: int = 1, quality: int = 4,
		defense: int = 4, weapon: Dictionary = {}) -> GameUnit:
	var w := weapon if not weapon.is_empty() else {"name": "Rifle", "range_in": 24, "attacks": 1, "count": models, "rules": []}
	var u := ParityTable._make_unit(_t.main, {"player": pid, "name": unit_name, "models": models, "x_in": x_in,
		"z_step_in": 1.5, "quality": quality, "defense": defense, "tough": tough, "game_system": sys,
		"faction_folder": faction, "rules": rules}, w)
	for i in u.models.size():
		var mi := u.models[i] as ModelInstance
		mi.model_index = i
		mi.node.global_position = Vector3(x_in * INCH, 0, (z_in + i * 1.5) * INCH)
		mi.node.set_meta("network_id", 900 + 10 * pid + _t.main.opr_army_manager.game_units.size() * 4 + i)
		mi.node.set_meta("model_instance", mi)
		mi.node.set_meta("model_index", i)
	return u


func _nodes(u: GameUnit) -> Array:
	var out: Array = []
	for m in u.models:
		out.append((m as ModelInstance).node)
	return out


func _open_menu(u: GameUnit) -> void:
	_t.main.object_manager.context_menu_requested.emit(OPEN_AT, _nodes(u))
	await _wait_until(func() -> bool: return _menu().is_open(), 2000)
	await _t.runner.simulate_frames(2)


func _open_nodes(nodes: Array) -> void:
	_t.main.object_manager.context_menu_requested.emit(OPEN_AT, nodes)
	await _wait_until(func() -> bool: return _menu().is_open(), 2000)
	await _t.runner.simulate_frames(2)


func _clickable_unit(pid: int, unit_name: String, x_in: float, z_in: float) -> GameUnit:
	var node: Node3D = _t.main.object_manager.spawn_miniature(Vector3(x_in * INCH, 0.0, z_in * INCH), false)
	var u := GameUnit.new()
	u.unit_id = "clicks_p%d_%s" % [pid, unit_name]
	u.unit_properties = {"player_id": pid, "name": unit_name, "quality": 4, "defense": 4,
		"network_id": u.unit_id, "game_system": "gff", "faction_folder": "robot_legions", "special_rules": []}
	var mi := ModelInstance.new()
	mi.is_alive = true
	mi.unit = u
	mi.node = node
	mi.model_index = 0
	u.models.append(mi)
	node.set_meta("game_unit", u)
	node.set_meta("model_instance", mi)
	node.set_meta("model_index", 0)
	node.set_meta("opr_player_id", pid)
	node.set_meta("network_id", 900 + 10 * pid)
	_t.main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _right_click_model(node: Node3D) -> bool:
	var vp := _t.main.get_viewport()
	var cam := vp.get_camera_3d()
	for dy in [0.016, 0.03, 0.01, 0.0]:
		var pt := cam.unproject_position(node.global_position + Vector3(0.0, dy, 0.0))
		if _t.main.object_manager._get_object_at_position(pt) != node:
			continue
		E2EBoot.motion_canvas(vp, pt)
		await _t.runner.simulate_frames(1)
		var at := vp.get_screen_transform() * pt
		for pressed in [true, false]:
			var ev := InputEventMouseButton.new()
			ev.button_index = MOUSE_BUTTON_RIGHT
			ev.pressed = pressed
			ev.position = at
			ev.global_position = at
			vp.push_input(ev)
		await _wait_until(func() -> bool: return _menu().is_open(), 2000)
		await _t.runner.simulate_frames(2)
		return _menu().is_open()
	return false


func _menu() -> RadialMenu:
	return _t.main.radial_menu_controller.radial_menu


func _item(id: String) -> RadialMenu.RadialMenuItem:
	for it in _menu()._items:
		if (it as RadialMenu.RadialMenuItem).id == id:
			return it
	return null


func _tier_ids() -> Array:
	var out: Array = []
	var tier = _menu().get("_tier")
	for it in (tier if tier != null else []):
		out.append(str((it as RadialMenu.RadialMenuItem).id))
	return out


func _reach_point(id: String) -> Vector2:
	var m := _menu()
	var k := _tier_ids().find(id)
	if k >= 0:
		return m.get_global_transform_with_canvas() * (m.get("_pills")[k] as Rect2).get_center()
	var n := m._items.size()
	for i in n:
		if (m._items[i] as RadialMenu.RadialMenuItem).id == id:
			var a := -PI / 2.0 + i * TAU / n
			var local := m._center_pos + Vector2(cos(a), sin(a)) * (m.menu_radius + m.center_radius) / 2.0
			return m.get_global_transform_with_canvas() * local
	return Vector2.INF


func _pick(id: String, tier := "more") -> bool:
	var vp := _menu().get_viewport()
	if _tier_ids().has(id):
		E2EBoot.motion_canvas(vp, _reach_point(tier))
		await _t.runner.simulate_frames(1)
	var at := _reach_point(id)
	if at == Vector2.INF:
		return false
	_picked.clear()
	E2EBoot.motion_canvas(vp, at)
	await _t.runner.simulate_frames(1)
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await _t.runner.simulate_frames(3)
	return _picked == [id]


func _card(title: String = "") -> PromptCard:
	for n in get_tree().root.find_children("*", "PromptCard", true, false):
		if n is PromptCard and not n.is_queued_for_deletion() and (n as PromptCard).visible:
			if title == "" or str((n as PromptCard).title) == title:
				return n
	return null


func _wait_card(title: String, ms := 15000) -> PromptCard:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		var c := _card(title)
		if c != null:
			await _t.runner.simulate_frames(2)
			return c
		await get_tree().process_frame
	return null


func _card_buttons(card: PromptCard) -> Array:
	var out: Array = []
	for n in card.find_children("*", "Button", true, false):
		if (n as Button).is_visible_in_tree() and not n.is_queued_for_deletion() and not out.has(n):
			out.append(n)
	return out


func _button(card: PromptCard, text: String) -> Button:
	for b in _card_buttons(card):
		if (b as Button).text == text:
			return b
	return null


func _click_control(c: Control) -> void:
	if c == null:
		return
	var vp := _t.main.get_viewport()
	var at := c.get_global_rect().get_center()
	var w := c.get_window()
	if w != null and w != vp:
		at += Vector2(w.position)
	E2EBoot.motion_canvas(vp, at)
	if w == vp:
		var under := vp.gui_get_hovered_control()
		assert_bool(under == c or (under != null and c.is_ancestor_of(under))).override_failure_message(
			"'%s' is covered at %s by %s" % [c.name, at, under.get_path() if under != null else "nothing"]).is_true()
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await _t.runner.simulate_frames(3)


func _press_card(card: PromptCard, text: String) -> bool:
	var b := _button(card, text)
	if b == null:
		assert_bool(false).override_failure_message("card '%s' has no button '%s' (has %s)" % [card.title, text,
			_card_buttons(card).map(func(x: Button) -> String: return x.text)]).is_true()
		return false
	assert_bool(b.disabled).override_failure_message("button '%s' on '%s' is disabled" % [text, card.title]).is_false()
	await _click_control(b)
	return true


func _check_box(card: PromptCard, text: String) -> CheckBox:
	for n in card.rows.find_children("*", "CheckBox", true, false):
		if (n as CheckBox).is_visible_in_tree() and (n as CheckBox).text == text:
			return n
	return null


func _wait_until(cond: Callable, ms := 15000) -> bool:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _log_has(needle: String) -> bool:
	for e in _t.main.battle_log.entries():
		if str((e as Dictionary)["text"]).contains(needle):
			return true
	return false


func _raw_unit(pid: int, unit_name: String, models: int, x_in: float, z_in: float, sys: String,
		faction: String, rules: Array, tough := 1, quality := 4, defense := 4,
		weapon: Dictionary = {}, game_system_override := "") -> GameUnit:
	var gs := game_system_override if not game_system_override.is_empty() else sys
	return _unit(pid, unit_name, models, x_in, z_in, gs, faction, rules, tough, quality, defense, weapon)


func _start_human_activation(att: GameUnit, out: Dictionary) -> void:
	out["done"] = false
	SoloHarness.instant(_t.main, false)
	(func() -> void:
		await _t.main.core_activation_start(att)
		out["done"] = true).call()


func _activation_has_choice(att: GameUnit, id_prefix: String) -> bool:
	var s: Dictionary = CoreActivation._sessions.get(att.unit_id, {})
	if s.is_empty():
		return false
	for e in (s.get("transcript", []) as Array):
		if str((e as Dictionary).get("id", "")).begins_with(id_prefix):
			return true
	return false


func _test_reckless(label: String, roll: bool) -> void:
	await _boot(label)
	var local := _local(label)
	var other := 3 - local
	var att := _raw_unit(local, "Gunners", 3, 0, 0, "aof", "daemons_of_war",
		["Reckless Piercing", "Caster"], 1, 4, 4,
		{"name": "Rifle", "range_in": 24, "attacks": 2, "count": 3, "rules": []})
	var foe := _raw_unit(other, "Foe", 5, 6, 0, "aof", "daemons_of_war", [], 1, 4, 4)
	foe.is_activated = true
	_raw_unit(local, "Reserve", 3, -12, 0, "aof", "daemons_of_war", [], 1, 4, 4)
	var out := {}
	_start_human_activation(att, out)
	var card: PromptCard = await _wait_card("Gunners — Reckless Piercing")
	assert_object(card).override_failure_message("Reckless Piercing card did not open for %s" % label).is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "Roll") != null).is_true()
	assert_bool(_button(card, "Do not roll") != null).is_true()
	await _press_card(card, "Roll" if roll else "Do not roll")
	assert_bool(await _wait_until(func() -> bool: return bool(out["done"]))).override_failure_message(
		"Activate did not finish after Reckless card for %s" % label).is_true()
	assert_bool(_activation_has_choice(att, "reckless_piercing:%s" % att.unit_id)).override_failure_message(
		"Reckless choice not stored for %s" % label).is_true()
	if roll:
		var t: Array = (CoreActivation._sessions.get(att.unit_id, {}) as Dictionary).get("transcript", [])
		var chosen := t.filter(func(e: Dictionary) -> bool: return str(e.get("id", "")) == "reckless_piercing:%s" % att.unit_id)
		assert_str(str(chosen[0].get("option", ""))).is_equal("roll")
	else:
		var t2: Array = (CoreActivation._sessions.get(att.unit_id, {}) as Dictionary).get("transcript", [])
		var chosen2 := t2.filter(func(e: Dictionary) -> bool: return str(e.get("id", "")) == "reckless_piercing:%s" % att.unit_id)
		assert_str(str(chosen2[0].get("option", ""))).is_equal("skip")


func _push_attack(att: GameUnit, target: GameUnit) -> Dictionary:
	assert_bool(await _t.main.core_activation_start(att)).override_failure_message("no Start").is_true()
	var s: Dictionary = CoreActivation._sessions[att.unit_id]
	var t: Array = (s["transcript"] as Array).duplicate()
	t.append({"t": "intent", "kind": 0, "shoot": target.unit_id})
	t.append_array(PUSH_FACES)
	var out := {"done": null}
	SoloHarness.instant(_t.main, false)
	(func() -> void:
		out["done"] = await CoreActivation.drive(_t.main, int(s["handle"]), att, t, false)).call()
	return out


func _run_push(label: String, take_push: bool) -> void:
	await _boot(label)
	var local := _local(label)
	var other := 3 - local
	var att := _raw_unit(local, "Gunners", 1, -12, 0, "gff", "robot_legions", [], 1, 2, 4,
		{"name": "Rifle", "range_in": 24, "attacks": 2, "count": 1, "rules": []})
	var target := _raw_unit(other, "Target", 3, 0, 0, "gff", "robot_legions", [], 1, 6, 6)
	var out: Dictionary = await _push_attack(att, target)
	var card: PromptCard = await _wait_card("Push?")
	assert_object(card).override_failure_message("Push? card did not open for %s: %s" % [label, _t.lines]).is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "Try to push") != null).is_true()
	assert_bool(_button(card, "No") != null).is_true()
	await _press_card(card, "Try to push" if take_push else "No")
	if take_push:
		assert_bool(await _wait_until(func() -> bool: return not CoreActivation.push_pick.is_empty())).override_failure_message(
			"Try to push opened no push spot for %s: %s" % [label, _t.lines]).is_true()
		assert_bool(bool(CoreActivation.push_pick.get("target", null) == target)).is_true()
		CoreActivation.skip_push_pick()
	else:
		assert_bool(await _wait_until(func() -> bool: return out["done"] != null)).override_failure_message(
			"No did not finish the attack for %s: %s" % [label, _t.lines]).is_true()
		assert_bool(_card("Push?") == null).is_true()


func _blast_run(label: String, option_text: String) -> void:
	await _boot(label)
	var local := _local(label)
	var other := 3 - local
	var attacker := _raw_unit(other, "Gunner", 1, 0, 0, "gff", "robot_legions", [], 1, 2, 4,
		{"name": "Mortar", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Blast(3)"]})
	var squad := _raw_unit(local, "Squad", 2, 12, 0, "gff", "robot_legions", [], 1, 4, 4)
	var mates := _raw_unit(local, "Mates", 2, 12, 4, "gff", "robot_legions", [], 1, 4, 4)
	var h := CoreActivation.capture(_t.main, true)
	var transcript := [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": squad.unit_id},
		{"t": "faces", "faces": [6]}]
	var out := {"done": null}
	SoloHarness.instant(_t.main, false)
	(func() -> void:
		out["done"] = await CoreActivation.drive(_t.main, h, attacker, transcript, true)).call()
	var card: PromptCard = await _wait_card("Blast split")
	assert_object(card).override_failure_message("Blast split card did not open for %s: %s" % [label, _t.lines]).is_not_null()
	if card == null:
		return
	var target_button_text := "Mates" if option_text == "mates" else "Automatic"
	var b := _button(card, target_button_text)
	assert_object(b).override_failure_message("Blast split card has no option '%s' (has %s)" % [option_text,
		_card_buttons(card).map(func(x: Button) -> String: return x.text)]).is_not_null()
	if b == null:
		return
	var expected := "Blast(3): 1 hit -> 1 on Squad, 2 on units within reach, 0 lost" if option_text == "mates" \
		else "Blast(3): 1 hit -> 2 on Squad, 1 on units within reach, 0 lost"
	assert_bool(b.disabled).is_false()
	SoloHarness.instant(_t.main, true)
	await _click_control(b)
	assert_bool(await _wait_until(func() -> bool: return _log_has(expected))).override_failure_message(
		"missing '%s' for %s: %s" % [expected, label, _t.lines]).is_true()
	assert_bool(_card("Blast split") == null).is_true()


func _tag_run(label: String, cancel: bool, max_check: bool) -> void:
	await _boot(label)
	var local := _local(label)
	var other := 3 - local
	var tagger := _raw_unit(local, "Tagger", 1, 0, 0, "gf", "jackals", ["Precision Tag(2)"], 1, 4, 4,
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	var big := _raw_unit(other, "Big", 1, 12, -5, "gf", "jackals", [], 3, 4, 4)
	var mid := _raw_unit(other, "Mid", 1, 12, 0, "gf", "jackals", [], 2, 4, 4)
	var small := _raw_unit(other, "Small", 1, 12, 5, "gf", "jackals", [], 1, 4, 4)
	var h := CoreActivation.capture(_t.main, true)
	var out := {"done": null}
	SoloHarness.instant(_t.main, false)
	(func() -> void:
		out["done"] = await CoreActivation.drive(_t.main, h, tagger,
			[{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": ""}], false)).call()
	var card: PromptCard = await _wait_card("Precision Tag")
	assert_object(card).override_failure_message("Precision Tag card did not open for %s: %s" % [label, _t.lines]).is_not_null()
	if card == null:
		return
	var ok := _button(card, "Tag")
	var cancel_b := _button(card, "Automatic")
	assert_object(ok).override_failure_message("tag card has no Tag (has %s)" % [_card_buttons(card).map(func(x: Button) -> String: return x.text)]).is_not_null()
	assert_object(cancel_b).override_failure_message("tag card has no Automatic (has %s)" % [_card_buttons(card).map(func(x: Button) -> String: return x.text)]).is_not_null()
	if ok == null or cancel_b == null:
		return
	assert_bool(ok.disabled).override_failure_message("OK must start disabled").is_true()
	var boxes: Array = card.rows.find_children("*", "CheckBox", true, false)
	assert_int(boxes.size()).is_equal(3)
	if cancel:
		await _press_card(card, "Automatic")
		assert_bool(await _wait_until(func() -> bool: return out["done"] != null)).is_true()
		assert_int(int(big.unit_properties.get("tag_markers", 0))).is_equal(1)
		assert_int(int(mid.unit_properties.get("tag_markers", 0))).is_equal(1)
		assert_int(int(small.unit_properties.get("tag_markers", 0))).is_equal(0)
		return
	var cb_small := _check_box(card, "Small")
	assert_object(cb_small).override_failure_message("no Small checkbox").is_not_null()
	await _click_control(cb_small)
	assert_bool(ok.disabled).override_failure_message("OK still disabled after one box").is_false()
	if max_check:
		var cb_big := _check_box(card, "Big")
		var cb_mid := _check_box(card, "Mid")
		await _click_control(cb_big)
		await _click_control(cb_mid)
		assert_bool(ok.disabled).override_failure_message("OK must be disabled above max").is_true()
		await _click_control(cb_mid)
		await _click_control(cb_big)
		assert_bool(ok.disabled).override_failure_message("OK enabled after returning to one").is_false()
	assert_bool(ok.disabled).is_false()
	await _click_control(ok)
	assert_bool(await _wait_until(func() -> bool: return out["done"] != null)).override_failure_message(
		"tag drive did not finish for %s: %s" % [label, _t.lines]).is_true()
	assert_int(int(small.unit_properties.get("tag_markers", 0))).is_equal(2)
	assert_bool(_log_has("Precision Tag: Tagger places 2 tokens, stacked on Small")).is_true()


func _redeploy_setup(label: String, local: int, other: int) -> Dictionary:
	var carrier := _raw_unit(local, "Carrier", 1, -12, -4, "gff", "battle_brothers", ["Re-Deployment"], 1, 4, 4)
	var friend := _raw_unit(local, "Friend", 1, -12, -1, "gff", "battle_brothers", [], 1, 4, 4)
	var enemy := _raw_unit(other, "Enemy", 1, 12, 4, "gff", "battle_brothers", [], 1, 4, 4)
	return {"carrier": carrier, "friend": friend, "enemy": enemy}


func _redeploy_press(label: String, pass_it: bool) -> void:
	await _boot(label)
	var local := _local(label)
	var other := 3 - local
	if _base_seat(label) == "S":
		SoloHarness.start(_t.main, [other], local)
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	if _base_seat(label) == "H" or _base_seat(label) == "O":
		SoloHarness.turn_to(_t.main, local)
	var units := _redeploy_setup(label, local, other)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	SoloHarness.instant(_t.main, false)
	Setup.press_start(_t.main)
	await _t.runner.simulate_frames(6)
	var card: PromptCard = await _wait_card("Re-Deployment", 8000)
	assert_object(card).override_failure_message("Re-Deployment card did not open for %s: %s" % [label, _t.lines]).is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "Redeploy a unit") != null).is_true()
	assert_bool(_button(card, "Pass") != null).is_true()
	if pass_it:
		await _press_card(card, "Pass")
		assert_bool(await _wait_until(func() -> bool: return _log_has("Re-Deployment: P%d passes" % local))).override_failure_message(
			"Pass logged nothing for %s: %s" % [label, _t.lines]).is_true()
	else:
		await _press_card(card, "Redeploy a unit")
		assert_bool(_card("Re-Deployment") == null).is_true()
		assert_bool(Setup.last_toast(_t.main).contains("drag one unit")).override_failure_message(
			"Redeploy a unit gave no drag toast for %s: '%s'" % [label, Setup.last_toast(_t.main)]).is_true()


func _second_wind_run(label: String) -> void:
	await _boot(label)
	var local := _local(label)
	var other := 3 - local
	var carrier := _raw_unit(local, "Missionary", 2, -8, 0, "gff", "human_inquisition", ["Inquisitorial Agent"], 3, 2, 4)
	carrier.is_activated = true
	carrier.is_fatigued = true
	var waiting := _raw_unit(local, "Waiting", 1, -16, 4, "gff", "human_inquisition", [], 3, 4, 4)
	var foe := _raw_unit(other, "Enemy", 1, 8, 0, "gff", "robot_legions", [], 18, 4, 6)
	foe.is_activated = true
	assert_bool(_t.main.second_wind_offered(carrier)).override_failure_message("second_wind_offered false for %s" % label).is_true()
	await _open_menu(carrier)
	var it := _item("solo_second_wind")
	assert_object(it).override_failure_message("Second Wind wedge absent for %s; ring=%s" % [label,
		_menu()._items.map(func(x: RadialMenu.RadialMenuItem) -> String: return x.id)]).is_not_null()
	if it == null:
		return
	assert_bool(it.enabled).is_true()
	assert_bool(await _pick("solo_second_wind")).override_failure_message("real wedge pick failed for %s" % label).is_true()
	var card: PromptCard = await _wait_card("Second Wind")
	assert_object(card).override_failure_message("Second Wind card did not open for %s: %s" % [label, _t.lines]).is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "Activate again") != null).is_true()
	assert_bool(_button(card, "Cancel") != null).is_true()
	await _press_card(card, "Activate again")
	if _base_seat(label) == "O" and label.begins_with("OG"):
		var sent := false
		for f in _guest.wire:
			if str(f["t"]) == "second_wind_ask":
				sent = true
				break
		assert_bool(sent).override_failure_message("guest sent no second_wind_ask: %s" % [str(_guest.wire)]).is_true()
	else:
		assert_bool(carrier.is_activated).override_failure_message("carrier still spent for %s: %s" % [label, _t.lines]).is_false()
		assert_bool(_log_has("activates a SECOND time this round")).is_true()


func _embarked_menu(label: String, disembark: bool) -> void:
	await _boot(label)
	var local := _local(label)
	var other := 3 - local
	var truck := _raw_unit(local, "Truck", 1, -12, 0, "gff", "battle_brothers", ["Transport(6)"], 3, 4, 4)
	var cargo := _raw_unit(local, "Riders", 2, -12, 3, "gff", "battle_brothers", [], 1, 4, 4)
	var foe := _raw_unit(other, "Enemy", 1, 12, 0, "gff", "robot_legions", [], 1, 4, 4)
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(cargo, truck, true)).override_failure_message(
		"fixture embark failed for %s" % label).is_true()
	var opened: bool = await _t.main.core_activation_start(cargo)
	assert_bool(opened).override_failure_message("cargo activation did not open for %s: %s" % [label, _t.lines]).is_true()
	var node: Node3D = (cargo.models[0] as ModelInstance).node
	assert_bool(bool(node.get_meta("embarked", false))).is_true()
	_t.main.object_manager.context_menu_requested.emit(OPEN_AT, [node])
	await _wait_until(func() -> bool: return _menu().is_open(), 2000)
	await _t.runner.simulate_frames(2)
	var d := _item("disembark")
	var s := _item("stay_embarked")
	assert_object(d).override_failure_message("disembark wedge absent for %s: %s" % [label,
		_menu()._items.map(func(x: RadialMenu.RadialMenuItem) -> String: return x.id)]).is_not_null()
	assert_object(s).override_failure_message("stay_embarked wedge absent for %s").is_not_null()
	if d == null or s == null:
		return
	assert_bool(d.enabled).is_true()
	assert_bool(s.enabled).is_true()
	var target_id := "disembark" if disembark else "stay_embarked"
	assert_bool(await _pick(target_id)).override_failure_message("real wedge pick %s failed for %s" % [target_id, label]).is_true()
	if disembark:
		assert_bool(await _wait_until(func() -> bool: return _t.main.opr_army_manager.transport_of(cargo) == null)).override_failure_message(
			"disembark did not remove cargo from truck for %s: %s" % [label, _t.lines]).is_true()
		assert_bool(_log_has("disembarks from Truck")).is_true()
		assert_bool(node.get_meta("embarked", false) if node.has_meta("embarked") else false).is_false()
	else:
		assert_bool(await _wait_until(func() -> bool: return _log_has("stay aboard") or _log_has("stays aboard"))).override_failure_message(
			"stay_embarked logged nothing for %s: %s" % [label, _t.lines]).is_true()
		assert_bool(_t.main.opr_army_manager.transport_of(cargo) == truck).is_true()


func _place_rest_setup(label: String) -> Array:
	await _boot(label)
	var local := _local(label)
	var other := 3 - local
	var gunner := _raw_unit(other, "Gunner", 1, 0, 0, "gff", "robot_legions", [], 1, 2, 4,
		{"name": "Rifle", "range_in": 24, "attacks": 2, "count": 1, "rules": []})
	var squad := _raw_unit(local, "Squad", 4, 12, 0, "gff", "robot_legions", [], 1, 6, 6)
	return [gunner, squad]


func _place_rest_run(label: String, place_for_me: bool) -> void:
	var pair := await _place_rest_setup(label)
	var gunner: GameUnit = pair[0]
	var squad: GameUnit = pair[1]
	var local := _local(label)
	var other := 3 - local
	if _base_seat(label) == "O":
		_t.main.object_manager.host_free_move = true
		if _net_for_slot != null:
			_net_for_slot.set("my_slot", other)
		SoloHarness.turn_to(_t.main, other)
	assert_bool(await _t.main.core_activation_start(gunner)).override_failure_message("no Start for Place rest %s: %s" % [label, _t.lines]).is_true()
	var s: Dictionary = CoreActivation._sessions[gunner.unit_id]
	var t: Array = (s["transcript"] as Array).duplicate()
	t.append({"t": "intent", "kind": 0, "shoot": squad.unit_id})
	t.append_array(PUSH_FACES)
	var out := {"done": null}
	SoloHarness.instant(_t.main, false)
	(func() -> void:
		out["done"] = await CoreActivation.drive(_t.main, int(s["handle"]), gunner, t, false)).call()
	var push_card: PromptCard = await _wait_card("Push?", 15000)
	assert_object(push_card).override_failure_message("Push? did not open before Place rest for %s: %s" % [label, _t.lines]).is_not_null()
	if push_card == null:
		return
	await _press_card(push_card, "Try to push")
	assert_bool(await _wait_until(func() -> bool: return not CoreActivation.push_pick.is_empty())).override_failure_message(
		"no push spot for %s: %s" % [label, _t.lines]).is_true()
	if _base_seat(label) == "O" and _net_for_slot != null:
		_net_for_slot.set("my_slot", local)
		SoloHarness.turn_to(_t.main, local)
	var m: ModelInstance = squad.get_alive_models()[0]
	var refused_before: int = _t.lines.size()
	var moved: bool = await _t.drop(m, m.node.global_position + Vector3(1.9 * INCH, 0, 0), 1.9)
	assert_bool(moved).override_failure_message("push spot drop refused for %s: %s" % [label, _t.lines.slice(refused_before)]).is_true()
	var card: PromptCard = await _wait_card("Place the rest", 15000)
	assert_object(card).override_failure_message("Place the rest card did not open for %s: %s" % [label, _t.lines]).is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "I place") != null).is_true()
	assert_bool(_button(card, "Place for me") != null).is_true()
	await _press_card(card, "Place for me" if place_for_me else "I place")
	if place_for_me:
		assert_bool(await _wait_until(func() -> bool: return out["done"] != null)).override_failure_message(
			"Place for me did not finish for %s: %s" % [label, _t.lines]).is_true()
		assert_bool(_log_has("placed within 1 in of it")).is_true()
	else:
		assert_bool(await _wait_until(func() -> bool: return not CoreActivation.replace_pick.is_empty())).override_failure_message(
			"I place opened no placement ring for %s: %s" % [label, _t.lines]).is_true()
		assert_bool(_log_has("drag Squad's other models within 1 in")).is_true()
		CoreActivation.finish_replace_pick(false)


func _open_game_menu() -> void:
	var scroll: ScrollContainer = _t.main.left_panel_scroll
	if scroll.visible:
		return
	await _click_control(_t.main.hamburger_button)
	await _wait_until(func() -> bool: return scroll.visible, 2000)
	await _t.runner.simulate_frames(2)


func _game_menu_button(text: String) -> Button:
	var scroll: ScrollContainer = _t.main.left_panel_scroll
	for n in scroll.find_children("*", "Button", true, false):
		var b := n as Button
		if b != null and not b.is_queued_for_deletion() and not (b is OptionButton) and b.text == text:
			return b
	return null


func _click_in_menu(c: Control) -> void:
	var scroll: ScrollContainer = _t.main.left_panel_scroll
	if c != null and scroll.is_ancestor_of(c):
		scroll.ensure_control_visible(c)
		await _t.runner.simulate_frames(2)
	await _click_control(c)


func _tray_for(pid: int) -> Node3D:
	return _t.main.opr_army_manager._create_army_tray(pid, "Test Army P%d" % pid, Color(0.75, 0.35, 0.2))


func _park_dead(u: GameUnit, pid: int, indices: Array) -> void:
	for i in indices:
		var m := u.models[i] as ModelInstance
		m.is_alive = false
		m.wounds_current = 0
		_t.main.opr_army_manager.set_loose_model_dead(m.node, pid, true, u.unit_id)


func _log_since_text(start: int) -> String:
	var text := ""
	var entries: Array = _t.main.battle_log.entries()
	for i in range(start, entries.size()):
		text += str((entries[i] as Dictionary)["text"]) + "\n"
	return text


func _rules_start_run(yes: bool) -> void:
	await _boot("O1")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_guest.wire.clear()
	SoloHarness.ask_rules_start_question(_t.main)
	var card: PromptCard = await _wait_card("Play with rules automation?")
	assert_object(card).override_failure_message("rules start question did not open").is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "Yes") != null).is_true()
	assert_bool(_button(card, "Not now") != null).is_true()
	await _press_card(card, "Yes" if yes else "Not now")
	assert_bool(await _wait_until(func() -> bool: return _card("Play with rules automation?") == null)).is_true()
	if yes:
		assert_bool(await _wait_until(func() -> bool:
			return _guest.wire.any(func(c: Dictionary) -> bool: return str(c["t"]) == "rules_state"))).override_failure_message(
				"Yes sent no rules_state: %s" % [str(_guest.wire)]).is_true()
		var state: Dictionary = _guest.wire.filter(func(c: Dictionary) -> bool: return str(c["t"]) == "rules_state").back()["p"]
		assert_int(int(state["level"])).is_equal(RulesAutomation.Level.MANUAL)
		assert_array(state["wants"]).is_equal([1])
	else:
		assert_bool(_guest.wire.any(func(c: Dictionary) -> bool: return str(c["t"]) == "rules_state")).override_failure_message(
			"Not now sent a room state: %s" % [str(_guest.wire)]).is_false()
		assert_bool(int(_t.main.opr_army_manager.rules_automation) == RulesAutomation.Level.MANUAL).is_true()


func _rules_proposal_run(label: String, accept: bool) -> void:
	await _boot(label)
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_guest.wire.clear()
	var local := _local(label)
	var other := 3 - local
	if local == 1:
		_guest.command_received.emit("rules_wish", {"on": true}, other)
	else:
		_guest.command_received.emit("rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [1], "line": ""}, 1)
	var card: PromptCard = await _wait_card("Turn on automatic rules?")
	assert_object(card).override_failure_message("rules proposal card did not open for %s" % label).is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "Agree") != null).is_true()
	assert_bool(_button(card, "Not now") != null).is_true()
	var start: int = _t.main.battle_log.entries().size()
	await _press_card(card, "Agree" if accept else "Not now")
	assert_bool(await _wait_until(func() -> bool: return _card("Turn on automatic rules?") == null)).is_true()
	if local == 1:
		var state: Dictionary = _guest.wire.filter(func(c: Dictionary) -> bool: return str(c["t"]) == "rules_state").back()["p"]
		if accept:
			assert_int(int(state["level"])).is_equal(RulesAutomation.Level.AUTOMATIC)
			assert_array(state["wants"]).is_equal([1, 2])
			assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(RulesAutomation.Level.AUTOMATIC)
			assert_str(str(state["line"])).contains("agreed by P1 and P2")
		else:
			assert_int(int(state["level"])).is_equal(RulesAutomation.Level.MANUAL)
			assert_array(state["wants"]).is_empty()
			assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(RulesAutomation.Level.MANUAL)
			assert_str(str(state["line"])).contains("did not agree")
	else:
		var wish: Dictionary = _guest.wire.filter(func(c: Dictionary) -> bool: return str(c["t"]) == "rules_wish").back()
		assert_bool(bool(wish["p"]["on"])).is_equal(accept)
		if accept:
			_guest.command_received.emit("rules_state", {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2],
				"line": "Rules automation: Automatic (agreed by P1 and P2)", "line_number": 1}, 1)
			await _t.runner.simulate_frames(2)
			assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(RulesAutomation.Level.AUTOMATIC)
			assert_str(_log_since_text(start)).contains("agreed by P1 and P2")
		else:
			assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(RulesAutomation.Level.MANUAL)
			_guest.command_received.emit("rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [],
				"line": "P2 did not agree — rules stay manual", "line_number": 1}, 1)
			await _t.runner.simulate_frames(2)
			assert_str(_log_since_text(start)).contains("did not agree")


func _new_board_run(label: String, accept: bool) -> void:
	await _boot(label)
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var board := {"id": "tiefwerk", "theme": "deepworks", "seed": 42, "version": 1, "digest": "cbcd64fada596527"}
	assert_bool(_t.main.apply_generated_board(board)).override_failure_message("seed 42's board is laid").is_true()
	var rec := GeneratedBoard.resolve("tiefwerk", 913825)
	rec["layout"] = str(_t.main.generated_board().get("layout", ""))
	_guest.wire.clear()
	var other := 3 - _local(label)
	_guest.connected_peers.assign([other])
	_guest.validated_peers[other] = true
	if _guest.is_host:
		_guest.command_received.emit("propose_new_board", {"board": rec}, other)
	else:
		_guest.command_received.emit("ask_new_board", {"id": 1, "board": rec, "by": other}, other)
	var card: PromptCard = await _wait_card("Lay a new board?")
	assert_object(card).override_failure_message("Lay a new board? card did not open for %s" % label).is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "Agree") != null).is_true()
	assert_bool(_button(card, "Not now") != null).is_true()
	var start: int = _t.main.battle_log.entries().size()
	await _press_card(card, "Agree" if accept else "Not now")
	assert_bool(await _wait_until(func() -> bool: return _card("Lay a new board?") == null)).is_true()
	var answers: Array = _guest.wire.filter(func(c: Dictionary) -> bool: return str(c["t"]) == ("settle_new_board" if _guest.is_host else "answer_new_board"))
	assert_int(answers.size()).override_failure_message("%s: one answer: %s" % [label, str(_guest.wire)]).is_equal(1)
	assert_bool(str(answers[0]["p"]["why"]).is_empty()).is_equal(accept)
	if not _guest.is_host:
		_guest.command_received.emit("settle_new_board", {"why": answers[0]["p"]["why"], "board": rec, "by": other}, other)
	if accept:
		assert_str(GeneratedBoard.code(_t.main.generated_board())).override_failure_message("Agree did not lay the proposed board for %s" % label).is_equal(GeneratedBoard.code(rec))
	else:
		assert_str(GeneratedBoard.code(_t.main.generated_board())).override_failure_message("Not now changed the board for %s" % label).is_equal("TW-1-42")
		assert_str(_log_since_text(start)).override_failure_message("Not now logged no board-stays line for %s: %s" % [label, _log_since_text(start)]).contains("board stays")


func _cancel_ready_run(label: String) -> void:
	await _boot(label)
	var local := _local(label)
	if _base_seat(label) == "O" and local == 1:
		_guest.connected_peers.clear()
		_guest.connected_peers.append(2)
		_guest.validated_peers[2] = true
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	SoloHarness.instant(_t.main, false)
	_guest.wire.clear()
	await _open_game_menu()
	var btn := _game_menu_button("Ready")
	assert_object(btn).override_failure_message("Ready button absent for %s" % label).is_not_null()
	if btn == null:
		return
	assert_bool(btn.visible).is_true()
	assert_bool(btn.disabled).is_false()
	await _click_in_menu(btn)
	assert_bool(await _wait_until(func() -> bool: return str(btn.text) == "Cancel Ready")).override_failure_message(
		"Ready did not become Cancel Ready for %s: '%s'" % [label, btn.text]).is_true()
	assert_bool(_guest.is_local_ready()).override_failure_message("Ready did not set local ready for %s" % label).is_true()
	assert_bool(await _wait_until(func() -> bool: return _card("") == null)).is_true()
	await _click_in_menu(btn)
	assert_bool(await _wait_until(func() -> bool: return str(btn.text) == "Ready")).override_failure_message(
		"Cancel Ready did not restore Ready for %s: '%s'" % [label, btn.text]).is_true()
	assert_bool(_guest.is_local_ready()).override_failure_message("Cancel Ready kept local ready for %s" % label).is_false()


func _revive_dead_case(local: int) -> void:
	_tray_for(local)
	var u := _raw_unit(local, "ReviveSquad", 2, 0, 0, "gff", "robot_legions", [], 1, 4, 4)
	_park_dead(u, local, [0])
	var dead_node: Node3D = (u.models[0] as ModelInstance).node
	await _open_nodes([dead_node])
	var rd := _item("revive_dead")
	assert_object(rd).override_failure_message("revive_dead absent on a parked model").is_not_null()
	if rd != null:
		assert_bool(rd.enabled).is_true()
	assert_object(_item("revive_unit_dead")).override_failure_message("revive_unit_dead offered with only one dead model").is_null()
	assert_object(_item("revive_selected")).override_failure_message("revive_selected offered with one selected dead").is_null()
	var start: int = _t.main.battle_log.entries().size()
	assert_bool(await _pick("revive_dead")).override_failure_message("real revive_dead wedge pick failed").is_true()
	assert_bool(await _wait_until(func() -> bool: return (u.models[0] as ModelInstance).is_alive)).override_failure_message(
		"revive_dead did not revive the model: %s" % _log_since_text(start)).is_true()
	assert_bool(bool(dead_node.get_meta("deleted", false))).override_failure_message("revived model stayed marked deleted").is_false()
	var text := _log_since_text(start)
	assert_bool(text.contains("revives a model of ReviveSquad") or text.contains("ReviveSquad returns to the battle")).override_failure_message("revive_dead logged nothing: %s" % text).is_true()


func _revive_unit_dead_case(local: int) -> void:
	_tray_for(local)
	var u := _raw_unit(local, "Pair", 2, 2, 0, "gff", "robot_legions", [], 1, 4, 4)
	_park_dead(u, local, [0, 1])
	await _open_nodes([(u.models[0] as ModelInstance).node])
	var it := _item("revive_unit_dead")
	assert_object(it).override_failure_message("revive_unit_dead absent with two dead models").is_not_null()
	if it != null:
		assert_bool(it.enabled).is_true()
		assert_str(it.label).override_failure_message("revive_unit_dead label: %s" % it.label).contains("(2)")
	assert_object(_item("revive_selected")).override_failure_message("revive_selected offered with one selected dead").is_null()
	var start: int = _t.main.battle_log.entries().size()
	assert_bool(await _pick("revive_unit_dead")).override_failure_message("real revive_unit_dead wedge pick failed").is_true()
	assert_bool(await _wait_until(func() -> bool:
		return (u.models[0] as ModelInstance).is_alive and (u.models[1] as ModelInstance).is_alive)).override_failure_message(
			"revive_unit_dead did not revive all dead models: %s" % _log_since_text(start)).is_true()
	var text := _log_since_text(start)
	assert_bool(text.contains("revives Pair") or text.contains("Pair returns to the battle")).override_failure_message("revive_unit_dead logged nothing: %s" % text).is_true()


func _revive_selected_case(local: int) -> void:
	_tray_for(local)
	var a := _raw_unit(local, "Alpha", 2, 4, 0, "gff", "robot_legions", [], 1, 4, 4)
	var b := _raw_unit(local, "Bravo", 2, 8, 0, "gff", "robot_legions", [], 1, 4, 4)
	_park_dead(a, local, [0])
	_park_dead(b, local, [0])
	var an: Node3D = (a.models[0] as ModelInstance).node
	var bn: Node3D = (b.models[0] as ModelInstance).node
	await _open_nodes([an, bn])
	var it := _item("revive_selected")
	assert_object(it).override_failure_message("revive_selected absent with two selected dead models").is_not_null()
	if it != null:
		assert_bool(it.enabled).is_true()
		assert_str(it.label).override_failure_message("revive_selected label: %s" % it.label).contains("(2)")
	assert_object(_item("revive_unit_dead")).override_failure_message("revive_unit_dead offered for a one-dead unit").is_null()
	var start: int = _t.main.battle_log.entries().size()
	assert_bool(await _pick("revive_selected")).override_failure_message("real revive_selected wedge pick failed").is_true()
	assert_bool(await _wait_until(func() -> bool:
		return (a.models[0] as ModelInstance).is_alive and (b.models[0] as ModelInstance).is_alive)).override_failure_message(
			"revive_selected did not revive both selected dead: %s" % _log_since_text(start)).is_true()
	var text := _log_since_text(start)
	assert_bool(text.contains("revives a model of Alpha") or text.contains("Alpha returns to the battle")).override_failure_message("revive_selected logged Alpha: %s" % text).is_true()
	assert_bool(text.contains("revives a model of Bravo") or text.contains("Bravo returns to the battle")).override_failure_message("revive_selected logged Bravo: %s" % text).is_true()


func _revive_fallen_case(local: int) -> void:
	var u := _raw_unit(local, "Spears", 4, 10, 0, "aofr", "daemons_of_war", [], 1, 4, 4)
	u.unit_properties["game_system"] = "aofr"
	u.unit_properties["regiment_mode"] = true
	var footprints: Array = []
	for m in u.models:
		(m as ModelInstance).wounds_max = 1
		(m as ModelInstance).wounds_current = 1
		footprints.append(Vector2(0.025, 0.025))
	var tray := RegimentTray.new()
	_t.main.add_child(tray)
	tray.form(_nodes(u), footprints, 2)
	var regiment := Regiment.new(u, tray, 2)
	tray.set_meta("regiment", regiment)
	_t.main.opr_army_manager.regiments[u.unit_id] = regiment
	var live_node: Node3D = (u.models[0] as ModelInstance).node
	await _open_nodes([live_node])
	assert_object(_item("revive_fallen")).override_failure_message("revive_fallen offered at full strength").is_null()
	_menu().close()
	await _t.runner.simulate_frames(2)
	_t.main.opr_army_manager.apply_regiment_wounds(regiment, 2)
	assert_int(regiment.wounds_taken).override_failure_message("fixture: regiment took no wounds").is_equal(2)
	assert_int(u.get_alive_count()).override_failure_message("fixture: regiment lost no models").is_equal(2)
	var alive_node: Node3D = (u.get_alive_models()[0] as ModelInstance).node
	await _open_nodes([alive_node])
	var it := _item("revive_fallen")
	assert_object(it).override_failure_message("revive_fallen absent after casualties").is_not_null()
	if it == null:
		return
	assert_bool(it.enabled).is_true()
	var start: int = _t.main.battle_log.entries().size()
	assert_bool(await _pick("revive_fallen")).override_failure_message("real revive_fallen wedge pick failed").is_true()
	assert_int(regiment.wounds_taken).override_failure_message("revive_fallen did not reset the pooled wounds").is_equal(0)
	assert_int(u.get_alive_count()).override_failure_message("revive_fallen did not bring the fallen back").is_equal(4)
	var text := _log_since_text(start)
	assert_bool(text.contains("revives Spears") or text.contains("Spears heals 2 wounds")).override_failure_message("revive_fallen logged nothing: %s" % text).is_true()


func _return_unit_run(label: String) -> void:
	await _boot(label)
	var local := _local(label)
	var tray := _tray_for(local)
	var u := _raw_unit(local, "Lost", 2, 0, 0, "gff", "robot_legions", [], 1, 4, 4)
	await _open_nodes([tray])
	var noop := _item("noop")
	assert_object(noop).override_failure_message("empty tray offered no disabled note for %s" % label).is_not_null()
	if noop != null:
		assert_bool(noop.enabled).override_failure_message("empty tray's noop must be disabled").is_false()
	assert_object(_item("return_unit_%s" % u.unit_id)).override_failure_message("return entry offered with no dead unit").is_null()
	_menu().close()
	await _t.runner.simulate_frames(2)
	_park_dead(u, local, [0, 1])
	await _open_nodes([tray])
	var id := "return_unit_%s" % u.unit_id
	var it := _item(id)
	assert_object(it).override_failure_message("return entry absent for a destroyed unit for %s: %s" % [label,
		_menu()._items.map(func(x: RadialMenu.RadialMenuItem) -> String: return x.id)]).is_not_null()
	if it == null:
		return
	assert_bool(it.enabled).is_true()
	var start: int = _t.main.battle_log.entries().size()
	assert_bool(await _pick(id)).override_failure_message("real %s wedge pick failed for %s" % [id, label]).is_true()
	assert_bool(await _wait_until(func() -> bool:
		return (u.models[0] as ModelInstance).is_alive and (u.models[1] as ModelInstance).is_alive)).override_failure_message(
			"return_unit did not revive both models for %s: %s" % [label, _log_since_text(start)]).is_true()
	var text := _log_since_text(start)
	assert_bool(text.contains("revives Lost") or text.contains("Lost returns to the battle")).override_failure_message("return_unit logged nothing for %s: %s" % [label, text]).is_true()


## Objective owner radial entries. A guest pick asserts the command and its clicked spot, then applies the host's answer;
## test_a_guest_capture_resolves_the_clicked_marker_after_a_marker_is_removed covers the two-instance way.
func _objective_owner_run(label: String) -> void:
	await _boot(label)
	_raw_unit(1, "P1 Unit", 1, -10, 0, "gff", "robot_legions", [], 1, 4, 4)
	_raw_unit(2, "P2 Unit", 1, 10, 0, "gff", "robot_legions", [], 1, 4, 4)
	_t.main.map_layout_editor.point_symmetry_enabled = false
	_t.main.map_layout_editor._toggle_objective_at_position(Vector2(30.0, 24.0))
	assert_int(_t.main.terrain_overlay.get_objectives().size()).override_failure_message("fixture: no objective marker for %s" % label).is_equal(1)
	var spot: Vector3 = _t.main.terrain_overlay.get_objectives()[0]
	var token: Node3D = _t.main.terrain_overlay.objective_meshes[0]
	await _open_nodes([token])
	for id in ["set_owner_0", "set_owner_1", "set_owner_2"]:
		var it := _item(id)
		assert_object(it).override_failure_message("%s absent on the objective menu for %s: %s" % [id, label,
			_menu()._items.map(func(x: RadialMenu.RadialMenuItem) -> String: return x.id)]).is_not_null()
		if it != null:
			assert_bool(it.enabled).is_true()
	if _item("set_owner_2") == null:
		return
	await _capture_objective_owner(label, "set_owner_2", 2, spot)
	assert_int(_t.main.terrain_overlay.get_objective_owner(0)).override_failure_message("set_owner_2 did not change the owner for %s" % label).is_equal(2)
	await _open_nodes([token])
	await _capture_objective_owner(label, "set_owner_0", 0, spot)
	assert_int(_t.main.terrain_overlay.get_objective_owner(0)).override_failure_message("set_owner_0 did not clear the owner for %s" % label).is_equal(0)


func _capture_objective_owner(label: String, pick_id: String, owner_id: int, spot: Vector3) -> void:
	if _guest != null and not _guest.is_host:
		var mark := _guest.wire.size()
		assert_bool(await _pick(pick_id)).override_failure_message("real %s pick failed for %s" % [pick_id, label]).is_true()
		var sent: Array = _guest.wire.slice(mark).filter(func(c: Dictionary) -> bool: return str(c.get("t", "")) == "objective_capture")
		assert_int(sent.size()).override_failure_message("%s sent no objective_capture for %s: %s" % [pick_id, label, str(_guest.wire.slice(mark))]).is_equal(1)
		if sent.is_empty():
			return
		var payload: Dictionary = sent[0].get("p", {})
		assert_int(int(sent[0].get("to", 0))).override_failure_message("the guest capture did not go to the host for %s" % label).is_equal(1)
		assert_array(payload.get("spot", [])).override_failure_message("the guest capture did not name the clicked spot for %s" % label).is_equal([spot.x, spot.y, spot.z])
		assert_int(int(payload.get("owner", -1))).override_failure_message("the guest capture sent the wrong owner for %s" % label).is_equal(owner_id)
		_guest.remote_objective_owner_updated.emit(0, owner_id)
		await _t.runner.simulate_frames(2)
		return
	assert_bool(await _pick(pick_id)).override_failure_message("real %s pick failed for %s" % [pick_id, label]).is_true()


func _delete_terrain_and_generic(seat: String) -> void:
	await _boot(seat)
	var local := _local(seat)
	var terrain := Node3D.new()
	terrain.name = "TerrainPiece"
	terrain.add_to_group("terrain")
	terrain.set_meta("network_id", 5000 + local)
	_t.main.add_child(terrain)
	await _open_nodes([terrain])
	var dt := _item("delete_terrain")
	assert_object(dt).override_failure_message("delete_terrain absent on a terrain node for %s" % seat).is_not_null()
	if dt != null:
		assert_bool(dt.enabled).is_true()
	assert_object(_item("delete")).override_failure_message("generic delete offered on a terrain node").is_null()
	assert_bool(await _pick("delete_terrain")).override_failure_message("real delete_terrain pick failed for %s" % seat).is_true()
	assert_bool(terrain.visible).override_failure_message("delete_terrain did not hide the terrain for %s" % seat).is_false()
	var obj := Node3D.new()
	obj.name = "PlainProp"
	obj.set_meta("network_id", 6000 + local)
	_t.main.add_child(obj)
	await _open_nodes([obj])
	var dg := _item("delete")
	assert_object(dg).override_failure_message("generic delete absent on a plain object for %s" % seat).is_not_null()
	if dg != null:
		assert_bool(dg.enabled).is_true()
	assert_object(_item("delete_terrain")).override_failure_message("delete_terrain offered on a plain object").is_null()
	assert_bool(await _pick("delete")).override_failure_message("real generic delete pick failed for %s" % seat).is_true()
	assert_bool(obj.visible).override_failure_message("generic delete did not hide the object for %s" % seat).is_false()


func _sort_table_run(label: String) -> void:
	await _boot(label)
	var u := _raw_unit(_local(label), "Sorter", 1, 4, 0, "gff", "robot_legions", [], 1, 4, 4)
	var m := u.models[0] as ModelInstance
	m.import_position = Vector3(2.0, 0.0, 2.0)
	u.is_activated = true
	u.is_fatigued = true
	u.is_shaken = true
	await _open_game_menu()
	var sort_btn := _game_menu_button("Sort Table")
	assert_object(sort_btn).override_failure_message("Sort Table menu entry absent for %s" % label).is_not_null()
	if sort_btn == null:
		return
	assert_bool(sort_btn.visible).is_true()
	assert_bool(sort_btn.disabled).is_false()
	await _click_in_menu(sort_btn)
	var card: PromptCard = await _wait_card("Sort Table")
	assert_object(card).override_failure_message("Sort Table confirm did not open for %s" % label).is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "Sort Table") != null).is_true()
	assert_bool(_button(card, "Cancel") != null).is_true()
	await _press_card(card, "Cancel")
	assert_bool(await _wait_until(func() -> bool: return _card("Sort Table") == null)).is_true()
	assert_bool(u.is_activated).override_failure_message("Cancel ran the sort for %s" % label).is_true()
	await _click_in_menu(sort_btn)
	card = await _wait_card("Sort Table")
	assert_object(card).override_failure_message("Sort Table confirm did not open a second time for %s" % label).is_not_null()
	if card == null:
		return
	await _press_card(card, "Sort Table")
	if _guest != null and not _guest.is_host:   # a guest's table is sorted by the host's word alone
		var asked: Array = _guest.wire.filter(func(c: Dictionary) -> bool: return c["t"] == "rpc" and c["p"]["m"] == "sync_sort_table")
		assert_array(asked.map(func(c: Dictionary) -> int: return c["to"])).is_equal([1])
		assert_bool(u.is_activated).override_failure_message("the guest has sorted its own table").is_true()
		_guest.remote_sort_table_received.emit(_guest.get_my_peer_id(), true, 1)
	assert_bool(await _wait_until(func() -> bool:
		return not u.is_activated and not u.is_fatigued and not u.is_shaken)).override_failure_message(
			"Sort Table OK did not reset the unit status for %s" % label).is_true()
	assert_bool(await _wait_until(func() -> bool: return _card("Sort Table") == null)).is_true()


func _solo_saves_run(label: String) -> void:
	await _boot(label)
	_t.main.opr_army_manager.armies = {1: null, 2: null}
	SoloHarness.refresh_panel(_t.main)
	await _t.runner.simulate_frames(2)
	await _open_game_menu()
	var cb: CheckButton = null
	for n in _t.main.solo_panel_box.find_children("*", "CheckButton", true, false):
		var c := n as CheckButton
		if c != null and not c.is_queued_for_deletion() and c.text == "Roll my saves without the prompt":
			cb = c
			break
	assert_object(cb).override_failure_message("solo saves CheckButton absent for %s" % label).is_not_null()
	if cb == null:
		return
	assert_bool(cb.visible).override_failure_message("solo saves CheckButton not visible for %s" % label).is_true()
	assert_bool(cb.disabled).override_failure_message("solo saves CheckButton disabled for %s" % label).is_false()
	var before := cb.button_pressed
	await _click_in_menu(cb)
	assert_bool(cb.button_pressed).override_failure_message("solo saves CheckButton did not toggle for %s" % label).is_equal(not before)
	await _click_in_menu(cb)
	assert_bool(cb.button_pressed).override_failure_message("solo saves CheckButton did not toggle back for %s" % label).is_equal(before)
