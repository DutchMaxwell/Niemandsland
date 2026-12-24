extends GdUnitTestSuite
## A right click on a passenger (or a joined Hero riding with it) opens Disembark / Stay aboard.
## Real list import, a real right click through the viewport input and a real pointer press on the
## wheel entry on the real main.tscn. Counter cases pin the gates that must stay closed.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const TG := preload("res://test/support/takedown_game_table.gd")
const ReserveFacade := preload("res://test/support/reserve_facade.gd")
const LIST := "res://test/fixtures/wolf_brothers_3000.json"
const INCH := 0.0254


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
var _picked: Array = []
var _host: GameUnit
var _hero: GameUnit
var _transport: GameUnit
var _foe: GameUnit


func before_test() -> void:
	_picked.clear()


func after_test() -> void:
	CoreActivation.finish_replace_pick(false)
	CoreActivation.skip_push_pick()
	if _t != null:
		_t.teardown()
	_t = null
	_guest = null
	_host = null
	_hero = null
	_transport = null
	_foe = null
	_picked.clear()


func _base_seat(label: String) -> String:
	if label.begins_with("S"):
		return "S"
	if label.begins_with("H"):
		return "H"
	return "O"


func _local(label: String) -> int:
	return int(label.right(1))


func _frames(n := 2) -> void:
	await _t.runner.simulate_frames(n)


func _menu() -> RadialMenu:
	return _t.main.radial_menu_controller.radial_menu


func _on_action(id: String, _context: Dictionary) -> void:
	_picked.append(id)


func _wait_until(cond: Callable, ms := 5000) -> bool:
	var deadline := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < deadline:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func _log_text() -> String:
	return "\n".join(_t.lines)


func _boot(label: String) -> void:
	if _t != null:
		_t.teardown()
		_t = null
		_guest = null
	_picked.clear()
	var seat := _base_seat(label)
	_t = await SkirmishTable.boot(self, seat)
	_t.main.radial_menu_controller.radial_menu.action_selected.connect(_on_action)
	if seat == "O":
		var local := _local(label)
		var other_peer := 2 if local == 1 else 1
		_t.net.peer_to_slot = {1: 1, 2: 2}
		_t.net.slot_to_peer = {1: 1, 2: 2}
		_t.net.human_slots = [1, 2]
		_t.net.connected_peers.assign([other_peer])
		_guest = auto_free(GuestNet.new())
		_guest.is_host = local == 1
		_guest.host_role = _guest.is_host
		_guest.peer_id = 1 if _guest.is_host else 2
		_guest.my_slot = local
		_guest.peer_to_slot = {1: 1, 2: 2}
		_guest.slot_to_peer = {1: 1, 2: 2}
		_guest.connected_peers.assign([other_peer])
		_guest.army_manager = _t.main.opr_army_manager
		_t.main.network_manager = _guest
		_t.main.radial_menu_controller.network_manager = _guest
		for pair in SkirmishTable.RECEIVE_DOORS:
			if _guest.has_signal(pair[0]) and _t.main.has_method(pair[1]):
				_guest.connect(pair[0], Callable(_t.main, pair[1]))
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.current_round = 1
	if seat == "H" or seat == "O":
		SoloHarness.turn_to(_t.main, _local(label))
	SoloHarness.fast(_t.main)
	SoloHarness.auto_saves(_t.main)
	SoloHarness.lesson_paused(_t.main)


func _click_control(c: Control) -> bool:
	if c == null:
		return false
	var vp := _t.main.get_viewport()
	var at := c.get_global_rect().get_center()
	E2EBoot.motion_canvas(vp, at)
	await _frames(1)
	var under := vp.gui_get_hovered_control()
	if not (under == c or (under != null and c.is_ancestor_of(under))):
		return false
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await _frames(4)
	return true


func _dismiss_prompt_cards() -> void:
	for _i in 8:
		var found: PromptCard = null
		for n in get_tree().root.find_children("*", "PromptCard", true, false):
			if n is PromptCard and (n as PromptCard).visible and not n.is_queued_for_deletion():
				found = n as PromptCard
				break
		if found == null:
			return
		if found.ok_button != null:
			await _click_control(found.ok_button)
		else:
			found.resolve(true)
		await _frames(4)


func _place_and_embark() -> void:
	E2EBoot.place_unit_at(_host, Vector3(-8.0 * INCH, 0.0, 0.0))
	E2EBoot.place_unit_at(_hero, Vector3(-8.0 * INCH, 0.0, 1.5 * INCH))
	E2EBoot.place_unit_at(_transport, Vector3(-4.8 * INCH, 0.0, 1.5 * INCH))
	if _foe != null:
		E2EBoot.place_unit_at(_foe, Vector3(8.0 * INCH, 0.0, 0.0))
	await _frames(4)
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(_host, _transport, true)) \
		.override_failure_message("fixture: the passenger could not board").is_true()
	await _frames(3)
	assert_object(_t.main.opr_army_manager.transport_of(_host)).is_same(_transport)
	for m in _host.get_alive_models():
		assert_bool(bool((m as ModelInstance).node.get_meta("embarked", false))) \
			.override_failure_message("fixture: a passenger model is not parked as embarked").is_true()
	for m in _hero.get_alive_models():
		assert_bool(bool((m as ModelInstance).node.get_meta("embarked", false))) \
			.override_failure_message("fixture: a joined Hero model is not parked as embarked").is_true()


func _setup(label: String, import_theirs := true) -> void:
	await _boot(label)
	var local := _local(label)
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var mine: Array = await TG.import_list(_t.main, LIST, local)
	assert_array(mine).override_failure_message("the real list did not import for P%d" % local).is_not_empty()
	if import_theirs:
		var theirs: Array = await TG.import_list(_t.main, LIST, 3 - local)
		assert_array(theirs).override_failure_message("the enemy real list did not import").is_not_empty()
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await _frames(4)
	await _dismiss_prompt_cards()
	_find_units_for(label, local, import_theirs)
	await _place_and_embark()


func _find_units_for(label: String, local: int, import_theirs: bool) -> void:
	_host = null
	_hero = null
	_transport = null
	_foe = null
	for u: GameUnit in _t.main.opr_army_manager.get_game_units_for_player(local):
		if u.get_name().begins_with("Wolf Veteran Assault Brothers") and not u.is_attached() \
				and u.get_alive_count() > 0 and _host == null:
			_host = u
		elif u.get_name().begins_with("Wolf Drop Pod") and _transport == null:
			_transport = u
		if u.is_attached() and u.get_name().begins_with("Wolf Elite Pathfinder"):
			var h: Variant = u.get_attached_to()
			if h is GameUnit and (h as GameUnit).get_alive_count() > 0 and (_host == null or h == _host):
				_hero = u
				_host = h as GameUnit
	if _host == null:
		for u: GameUnit in _t.main.opr_army_manager.get_game_units_for_player(local):
			if u.is_attached() and u.get_name().begins_with("Wolf Elite Pathfinder"):
				var h2: Variant = u.get_attached_to()
				if h2 is GameUnit and (h2 as GameUnit).get_alive_count() > 0:
					_hero = u
					_host = h2 as GameUnit
					break
	if import_theirs:
		for u: GameUnit in _t.main.opr_army_manager.get_game_units_for_player(3 - local):
			if not u.is_attached() and u.get_alive_count() > 0:
				_foe = u
				break
	assert_object(_host).override_failure_message("no joined Hero host in the real list for %s" % label).is_not_null()
	assert_object(_hero).override_failure_message("no joined Hero in the real list for %s" % label).is_not_null()
	assert_object(_transport).override_failure_message("no transport in the real list for %s" % label).is_not_null()
	if import_theirs:
		assert_object(_foe).override_failure_message("no enemy unit in the real list for %s" % label).is_not_null()


func _hit_point(node: Node3D) -> Vector2:
	var vp := _t.main.get_viewport()
	var cam := vp.get_camera_3d()
	for dy in [0.016, 0.03, 0.01, 0.0]:
		var pt := cam.unproject_position(node.global_position + Vector3(0.0, dy, 0.0))
		var from := cam.project_ray_origin(pt)
		var dir := cam.project_ray_normal(pt)
		var ray: Dictionary = _t.main.get_world_3d().direct_space_state.intersect_ray(
			PhysicsRayQueryParameters3D.create(from, from + dir * 100.0))
		if ray.get("collider") == node:
			return pt
	return Vector2.INF


func _right_click_node(raw_node: Node) -> bool:
	var node := raw_node as Node3D
	if node == null:
		return false
	var pt := _hit_point(node)
	if pt == Vector2.INF:
		return false
	var vp := _t.main.get_viewport()
	E2EBoot.motion_canvas(vp, pt)
	await _frames(1)
	var at := vp.get_screen_transform() * pt
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_RIGHT
		ev.pressed = pressed
		ev.position = at
		ev.global_position = at
		vp.push_input(ev)
	await _wait_until(func() -> bool: return _menu().is_open(), 2000)
	await _frames(2)
	return _menu().is_open()


func _right_click_unit(unit: GameUnit) -> bool:
	var models := unit.get_alive_models()
	if models.is_empty():
		return false
	return await _right_click_node((models[0] as ModelInstance).node)


func _item(id: String) -> RadialMenu.RadialMenuItem:
	for it in _menu()._items:
		if (it as RadialMenu.RadialMenuItem).id == id:
			return it
	return null


func _menu_ids() -> Array:
	var out: Array = []
	for it in _menu()._items:
		out.append(str((it as RadialMenu.RadialMenuItem).id))
	for it in (_menu().get("_tier") if _menu().get("_tier") != null else []):
		out.append(str((it as RadialMenu.RadialMenuItem).id))
	return out


func _reach_point(id: String) -> Vector2:
	var m := _menu()
	var tier: Variant = m.get("_tier")
	if tier != null:
		var k := 0
		for it in tier:
			if str((it as RadialMenu.RadialMenuItem).id) == id:
				return m.get_global_transform_with_canvas() * (m.get("_pills")[k] as Rect2).get_center()
			k += 1
	var n := m._items.size()
	for i in n:
		if (m._items[i] as RadialMenu.RadialMenuItem).id == id:
			var a := -PI / 2.0 + i * TAU / n
			var local := m._center_pos + Vector2(cos(a), sin(a)) * (m.menu_radius + m.center_radius) / 2.0
			return m.get_global_transform_with_canvas() * local
	return Vector2.INF


func _pick(id: String) -> bool:
	var vp := _menu().get_viewport()
	if _menu_ids().has(id) and _menu().get("_tier") != null:
		E2EBoot.motion_canvas(vp, _reach_point("more"))
		await _frames(1)
	var at := _reach_point(id)
	if at == Vector2.INF:
		return false
	_picked.clear()
	E2EBoot.motion_canvas(vp, at)
	await _frames(1)
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await _frames(5)
	return _picked == [id]


func _press_card(unit: GameUnit, text: String) -> bool:
	_t.main.unit_dock.present_unit(unit)
	var until := Time.get_ticks_msec() + 1500
	while Time.get_ticks_msec() < until:
		for n in _t.main.unit_dock.find_children("*", "Button", true, false):
			var button := n as Button
			if button != null and button.text == text and button.is_visible_in_tree() \
					and not button.disabled and not button.is_queued_for_deletion():
				button.pressed.emit()
				await _frames(6)
				return true
		await get_tree().process_frame
	return false


func _close_menu() -> void:
	if _menu().is_open():
		_menu().close()
		await _frames(2)


func _wire_methods(method: String) -> Array:
	var out: Array = []
	for f in _guest.wire:
		var d := f as Dictionary
		var p: Variant = d.get("p", {})
		if p is Dictionary and str((p as Dictionary).get("m", "")) == method:
			out.append((p as Dictionary).get("a", []))
	return out


func test_a_real_right_click_on_a_passenger_opens_disembark_and_puts_the_unit_out() -> void:
	await _setup("H1")
	assert_bool(await _t.start(_host)).override_failure_message("the card offered no Activate").is_true()
	assert_bool(await _right_click_unit(_host)).override_failure_message("a real right click on the passenger opened no menu").is_true()
	assert_object(_item("disembark")).override_failure_message("the wheel offered no Disembark: %s" % [_menu_ids()]).is_not_null()
	assert_object(_item("stay_embarked")).override_failure_message("the wheel offered no Stay aboard: %s" % [_menu_ids()]).is_not_null()
	assert_bool(await _pick("disembark")).override_failure_message("real Disembark press failed").is_true()
	assert_bool(await _wait_until(func() -> bool: return _t.main.opr_army_manager.transport_of(_host) == null)) \
		.override_failure_message("the unit did not leave the transport: %s" % _log_text()).is_true()
	for m in _host.get_alive_models():
		assert_bool(bool((m as ModelInstance).node.get_meta("embarked", false))).is_false()
	for m in _hero.get_alive_models():
		assert_bool(bool((m as ModelInstance).node.get_meta("embarked", false))).is_false()
	assert_int(int(_host.unit_properties.get("disembarked_round", -1))) \
		.override_failure_message("the exit round was not stamped on the unit: %s" % _log_text()).is_equal(1)
	assert_int(int(_hero.unit_properties.get("disembarked_round", -1))) \
		.override_failure_message("the exit round was not stamped on the joined Hero: %s" % _log_text()).is_equal(1)
	assert_str(_log_text()).contains("disembarks from Wolf Drop Pod")
	assert_str(_log_text()).contains("may still shoot this activation")
	assert_bool(_host.is_activated).override_failure_message("disembarking spent the activation").is_false()
	assert_int(RoundHarness.hotseat_side_on_turn(_t.main)).override_failure_message("the turn passed on a disembark").is_equal(1)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l == "P2 to activate").size()).is_equal(0)


func test_a_real_right_click_on_a_passenger_stay_aboard_spends_it_and_passes_the_turn_once() -> void:
	await _setup("H1")
	assert_bool(await _t.start(_host)).is_true()
	assert_bool(await _right_click_unit(_host)).override_failure_message("a real right click on the passenger opened no menu").is_true()
	assert_bool(await _pick("stay_embarked")).override_failure_message("real Stay aboard press failed").is_true()
	assert_bool(await _wait_until(func() -> bool: return _host.is_activated)) \
		.override_failure_message("staying aboard did not spend the activation: %s" % _log_text()).is_true()
	assert_object(_t.main.opr_army_manager.transport_of(_host)).is_same(_transport)
	assert_bool(CoreActivation.session_open(_host.unit_id)).is_false()
	assert_bool(bool((_host.get_alive_models()[0] as ModelInstance).node.get_meta("embarked", false))).is_true()
	assert_int(RoundHarness.hotseat_side_on_turn(_t.main)) \
		.override_failure_message("the turn did not pass to the other side: %s" % _log_text()).is_equal(2)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l == "P2 to activate").size()) \
		.override_failure_message("the turn was handed over more than once: %s" % _log_text()).is_equal(1)
	assert_str(_log_text()).contains("Wolf Veteran Assault Brothers spends its activation to stay aboard")


func test_a_real_right_click_on_a_joined_hero_opens_his_units_disembark_menu() -> void:
	await _setup("H1")
	assert_bool(await _t.start(_host)).is_true()
	assert_bool(await _right_click_unit(_hero)).override_failure_message("a real right click on the joined Hero opened no menu").is_true()
	var ids := _menu_ids()
	assert_int(ids.size()).override_failure_message("the joined Hero's wheel: %s" % [ids]).is_equal(2)
	assert_bool(ids.has("disembark")).override_failure_message("the joined Hero's wheel: %s" % [ids]).is_true()
	assert_bool(ids.has("stay_embarked")).override_failure_message("the joined Hero's wheel: %s" % [ids]).is_true()
	assert_bool(await _pick("disembark")).override_failure_message("real Disembark press failed on the joined Hero's menu").is_true()
	assert_bool(await _wait_until(func() -> bool: return _t.main.opr_army_manager.transport_of(_host) == null)) \
		.override_failure_message("the unit did not leave the transport from the joined Hero's menu: %s" % _log_text()).is_true()
	assert_object(_t.main.opr_army_manager.transport_of(_hero)).is_null()
	assert_bool(_hero.is_attached()).is_true()
	assert_object(_hero.get_attached_to()).is_same(_host)
	for m in _hero.get_alive_models():
		assert_bool(bool((m as ModelInstance).node.get_meta("embarked", false))).is_false()
	assert_str(_log_text()).contains("Wolf Veteran Assault Brothers disembarks from Wolf Drop Pod")
	assert_int(RoundHarness.hotseat_side_on_turn(_t.main)).is_equal(1)


func test_a_real_right_click_on_a_joined_hero_stay_aboard_spends_his_unit() -> void:
	await _setup("H1")
	assert_bool(await _t.start(_host)).is_true()
	assert_bool(await _right_click_unit(_hero)).override_failure_message("a real right click on the joined Hero opened no menu").is_true()
	assert_bool(await _pick("stay_embarked")).override_failure_message("real Stay aboard press failed on the joined Hero's menu").is_true()
	assert_bool(await _wait_until(func() -> bool: return _host.is_activated)) \
		.override_failure_message("the joined Hero's Stay aboard did not spend the unit: %s" % _log_text()).is_true()
	assert_object(_t.main.opr_army_manager.transport_of(_host)).is_same(_transport)
	assert_int(RoundHarness.hotseat_side_on_turn(_t.main)) \
		.override_failure_message("the turn did not pass to the other side: %s" % _log_text()).is_equal(2)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l == "P2 to activate").size()).is_equal(1)
	assert_str(_log_text()).contains("Wolf Veteran Assault Brothers spends its activation to stay aboard")


func test_only_passengers_left_stay_aboard_ends_the_wait() -> void:
	await _setup("S1", false)
	for u: GameUnit in _t.main.opr_army_manager.get_game_units_for_player(1):
		if u != _host and u != _transport and not u.is_attached():
			u.is_activated = true
	assert_bool(await _press_card(_transport, "Activate")).override_failure_message("the transport's card offered no Activate").is_true()
	assert_bool(await _press_card(_transport, "End activation")).override_failure_message("the transport's card offered no End activation").is_true()
	assert_bool(await _wait_until(func() -> bool: return _log_text().contains("Only embarked passengers are left this round"))) \
		.override_failure_message("the table did not wait for the embarked passenger: %s" % _log_text()).is_true()
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("the round closed over the passenger").is_equal(1)
	assert_bool(await _t.start(_host)).override_failure_message("the waiting passenger's card offered no Activate").is_true()
	assert_bool(await _right_click_unit(_host)).override_failure_message("a real right click on the passenger opened no menu").is_true()
	assert_bool(await _pick("stay_embarked")).override_failure_message("real Stay aboard press failed").is_true()
	assert_bool(await _wait_until(func() -> bool: return _t.main.opr_army_manager.current_round == 2)) \
		.override_failure_message("Stay aboard did not end the wait and close the round: %s" % _log_text()).is_true()
	assert_str(_log_text()).contains("Wolf Veteran Assault Brothers spends its activation to stay aboard")


func test_a_real_right_click_on_a_passenger_as_an_online_guest_acts_on_the_unit() -> void:
	await _setup("OG2")
	assert_bool(await _t.start(_host)).override_failure_message("the guest's card offered no Activate").is_true()
	assert_bool(await _right_click_unit(_host)).override_failure_message("a real right click on the guest's passenger opened no menu").is_true()
	assert_object(_item("disembark")).override_failure_message("the guest's wheel offered no Disembark: %s" % [_menu_ids()]).is_not_null()
	assert_object(_item("stay_embarked")).override_failure_message("the guest's wheel offered no Stay aboard: %s" % [_menu_ids()]).is_not_null()
	assert_bool(await _pick("disembark")).override_failure_message("real Disembark press failed on the guest table").is_true()
	assert_bool(await _wait_until(func() -> bool: return _t.main.opr_army_manager.transport_of(_host) == null)) \
		.override_failure_message("the guest's unit did not leave the transport: %s" % _log_text()).is_true()
	var frames := _wire_methods("sync_unit_embark")
	assert_int(frames.size()).override_failure_message("the guest sent no sync_unit_embark frame: %s" % [_guest.wire]).is_greater_equal(1)
	if not frames.is_empty():
		assert_str(str((frames[-1] as Array)[0])).is_equal(_host.unit_id)
		assert_bool(bool((frames[-1] as Array)[2])).is_false()
	assert_str(_log_text()).contains("Wolf Veteran Assault Brothers disembarks from Wolf Drop Pod")


func test_counter_left_click_and_drag_on_a_passenger_do_nothing() -> void:
	await _setup("H1")
	var node: Node3D = (_host.get_alive_models()[0] as ModelInstance).node
	var before := node.global_position
	var pt := _hit_point(node)
	assert_bool(pt != Vector2.INF).override_failure_message("fixture: the passenger model is not under the pointer").is_true()
	var vp := _t.main.get_viewport()
	_t.main.object_manager._deselect_all()
	E2EBoot.motion_canvas(vp, pt)
	await _frames(1)
	E2EBoot.click_canvas(vp, pt, true)
	E2EBoot.click_canvas(vp, pt, false)
	await _frames(4)
	assert_array(_t.main.object_manager.get_selected_objects()).override_failure_message("a left click selected the embarked passenger").is_empty()
	assert_bool(_menu().is_open()).is_false()
	assert_bool(node.global_position.is_equal_approx(before)).is_true()
	E2EBoot.motion_canvas(vp, pt)
	await _frames(1)
	E2EBoot.click_canvas(vp, pt, true)
	await _frames(1)
	var drag_to := pt + Vector2(60.0, 20.0)
	E2EBoot.motion_canvas(vp, drag_to, drag_to - pt)
	await _frames(1)
	E2EBoot.click_canvas(vp, drag_to, false)
	await _frames(4)
	assert_bool(node.global_position.is_equal_approx(before)) \
		.override_failure_message("a drag moved the embarked passenger: %s -> %s" % [before, node.global_position]).is_true()
	assert_array(_t.main.object_manager.get_selected_objects()).override_failure_message("a drag selected the embarked passenger").is_empty()


func test_counter_a_dead_model_still_opens_revive() -> void:
	await _setup("H1")
	var models := _foe.get_alive_models()
	assert_bool(not models.is_empty()).is_true()
	var dead: ModelInstance = models[0]
	dead.is_alive = false
	dead.wounds_current = 0
	_t.main.opr_army_manager.set_loose_model_dead(dead.node, 2, true, _foe.unit_id)
	await _frames(3)
	assert_bool(await _right_click_node(dead.node)).override_failure_message("a real right click on a dead model opened no menu").is_true()
	var revive := _item("revive_dead")
	assert_object(revive).override_failure_message("a dead model's menu offered no revive_dead: %s" % [_menu_ids()]).is_not_null()
	if revive != null:
		assert_bool(revive.enabled).is_true()


func test_counter_a_placement_prompt_still_blocks_the_passenger_menu() -> void:
	await _setup("H1")
	var reserve: GameUnit = null
	for u: GameUnit in _t.main.opr_army_manager.get_game_units_for_player(1):
		if u != _host and u != _transport and not u.is_attached():
			reserve = u
			break
	assert_object(reserve).override_failure_message("fixture: no second unit for the reserve prompt").is_not_null()
	if reserve == null:
		return
	_t.main.opr_army_manager.current_round = 2
	reserve.unit_properties["ambush_reserve"] = true
	ReserveFacade.open_human_ambush_prompt(_t.main, 2, [reserve])
	await _frames(4)
	assert_bool(ReserveFacade.prompt_open(_t.main)).override_failure_message("fixture: the placement prompt did not open").is_true()
	assert_str(ReserveFacade.prompt_text(_t.main)).contains("place ONE reserve unit")
	var host_node: Node3D = (_host.get_alive_models()[0] as ModelInstance).node
	assert_bool(_t.main.object_manager.is_object_locked(host_node)).is_true()
	assert_bool(await _right_click_unit(_host)).override_failure_message("a placement prompt did not block the passenger's menu").is_false()
	ReserveFacade.keep_waiting(_t.main)
	await _frames(4)


func test_counter_a_passenger_locked_for_another_reason_stays_locked() -> void:
	await _setup("H1")
	var node: Node3D = (_host.get_alive_models()[0] as ModelInstance).node
	node.set_meta("locked", true)
	assert_bool(await _right_click_unit(_host)).override_failure_message("a locked passenger opened the wheel").is_false()
