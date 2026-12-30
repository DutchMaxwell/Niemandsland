extends GdUnitTestSuite
## The table must get a human choice before it grants deployment rules. No draft may
## reach a synced unit, a battle log or another seat.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gff",
	"faction_folder": "dwarf_guilds", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const RULE := "Infiltrate Aura"


class WireNet extends "res://scripts/network_manager.gd":
	var sent := []
	var tokens := []
	var slot := 1
	var active := true
	func is_multiplayer_active() -> bool:
		return active
	func disconnect_game() -> void:   # the real one needs a node in the tree
		active = false
		table_number.leave_room()
		peer_to_slot.clear()
		seats_away.clear()
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func send_command(_type: String, _payload: Variant = {}, _target_peer: int = 0) -> bool:
		if _type.begins_with("aura_"):
			sent.append([_type, _payload.duplicate(true)])
		if _type == "rpc" and _payload.m in ["sync_unit_marker", "sync_token_define"]:
			tokens.append(_payload.duplicate(true))
		return true
	func get_my_player_slot() -> int:
		return slot


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _epoch_before: int
var _units: Dictionary[String, GameUnit] = {}
var _lines: Array[String] = []
var _panel: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	if _main != null:
		_main.network_manager = _real_net
		_main.radial_menu_controller.network_manager = _real_net
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_units.clear()
	_lines.clear()
	_panel = null
	_main = null
	_runner = null


func _open(seat: String, epoch := 197, second := true, multiple := false) -> void:
	AiActRecorder.rules_epoch = epoch
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL if seat == "manual" else RulesAutomation.Level.AUTOMATIC
	if seat == "solo":
		SoloHarness.start(_main, [2], 1)
	else:
		_main.solo_ai_slots = {}
	if seat in ["online", "guest"]:
		var net: WireNet = auto_free(WireNet.new())
		net.army_manager = _main.opr_army_manager
		_main.network_manager = net
		_main.radial_menu_controller.network_manager = net
		net.is_host = seat == "online"
		net.peer_to_slot = {1: 1, 21: 2}
		net.slot = 2 if seat == "guest" else 1
	for row in [["Bearer", 1, [] if seat == "second_only" else [RULE], 50, 0.0], ["Veteran", 1, [], 60, 4.0], ["Warrior", 1, [], 35, 8.0],
			["Elite", 1, [RULE] if multiple else [], 55, 12.0], ["Captain", 2, [RULE] if second else [], 45, 28.0], ["Foe", 2, [], 90, 30.0]]:
		var unit: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": row[1], "name": row[0],
			"x_in": row[4], "rules": row[2]}, true), RIFLE)
		unit.unit_properties["cost"] = row[3]
		_units[row[0]] = unit
	if multiple:
		_units.Warrior.unit_properties["display_suffix"] = " (2)"
	_main.battle_log.entry_added.connect(func(e: Dictionary) -> void:
		if RULE in str(e.text):
			_lines.append(str(e.text)))
	SoloHarness.roll_off_decided(_main, 1)
	_panel = _main.get_node_or_null("AuraPickPanel")


func _check_draft() -> bool:
	for unit in _units.values():
		assert_bool(unit.unit_properties.has("aura_picks_fixed")).is_false()
		assert_bool(unit.has_special_rule("Infiltrate (aura)")).is_false()
	assert_array(_lines).is_empty()
	assert_object(_panel).is_not_null()
	return _panel != null


func _pick(unit: String) -> void:
	for row in _panel.get_node("%Rows").get_children():
		if row.get_meta("unit_id", "") == _units[unit].unit_id:
			assert_bool(row.disabled).is_false()
			row.pressed.emit()
			return
	fail("No roster row for " + unit)


func _press(button: String) -> void:
	var control: Button = _panel.get_node("%" + button)
	assert_bool(control.is_visible_in_tree()).is_true()
	assert_bool(control.disabled).is_false()
	control.pressed.emit()


func _assert_fixed(bearer: String, names: Array) -> void:
	assert_array(_units[bearer].unit_properties.get("aura_picks_fixed", [])).is_equal([RULE])
	var ids := names.map(func(n: String) -> String: return _units[n].unit_id)
	assert_array(Array(_units[bearer].unit_properties.get("aura_picks", {}).get(RULE, []))).is_equal(ids)
	for n in names:
		assert_bool(bool(SoloController.reserve_claim_of(_units[n])["reserve"])).is_true()


func test_solo_can_pick_one_cheaper_unit_and_ai_keeps_the_core_defaults() -> void:
	_open("solo")
	if not _check_draft():
		return
	_pick("Warrior")
	assert_object(_main.find_child("AuraMark*", true, false)).is_null()
	_assert_tokens([])
	SoloHarness.aura_picks_before_deployment(_main)
	assert_object(_main.get_node("AuraPickPanel")).is_same(_panel)
	_check_draft()
	await _runner.simulate_frames(3)
	var roster_height: float = _panel.get_node("%Panel").size.y
	_press("Confirm")
	await _runner.simulate_frames(3)
	var bounds: Rect2 = _panel.get_node("%Panel").get_global_rect()
	assert_float(bounds.position.y).is_greater(0.0)
	assert_float(bounds.size.y).is_less(roster_height)
	_assert_fixed("Bearer", ["Warrior"])
	_assert_fixed("Captain", ["Foe"])
	_assert_tokens(["Warrior", "Foe"])
	assert_bool(_units.Veteran.has_special_rule("Infiltrate (aura)")).is_false()
	assert_array(_lines).has_size(2)
	_press("Continue")
	SoloHarness.aura_picks_before_deployment(_main)
	assert_array(AuraPicks.at_battle_start(_main.opr_army_manager)).is_empty()
	_assert_fixed("Bearer", ["Warrior"])
	assert_array(_lines).has_size(2)


func _assert_tokens(picked: Array) -> void:
	for key in _units:
		var model := _units[key].models[0] as ModelInstance
		var expected := ["Infiltrate"] if key in picked else []
		assert_array(model.markers).append_failure_message(key).is_equal(expected)
		assert_array(model.node.find_children("DlgMarker_*", "Node3D", true, false)) \
			.append_failure_message(key).has_size(expected.size())


func _confirm_pair() -> void:
	_pick("Veteran")
	_pick("Warrior")
	_press("Confirm")
	_assert_fixed("Bearer", ["Veteran", "Warrior"])
	_press("Continue")


func test_only_confirmed_picks_get_the_rule_token_and_lost_picks_lose_it() -> void:
	_open("hotseat", 197, false)
	_main.opr_army_manager.rule_descriptions["Infiltrate"] = "Example effect"
	_confirm_pair()
	_assert_tokens(["Veteran", "Warrior"])
	var library: TokenLibrary = _main.radial_menu_controller.token_library
	var color := library.get_color("Infiltrate")
	assert_float(color.g).is_greater(color.r)
	assert_str(library.get_effect("Infiltrate")).is_equal("Example effect")
	AuraPicks.at_battle_start(_main.opr_army_manager)
	await get_tree().create_timer(0.6).timeout
	assert_object(_main.find_child("AuraMark*", true, false)).is_null()
	_units.Warrior.unit_properties["ambush_reserve"] = true
	_units.Bearer.models[0].is_alive = false
	await get_tree().create_timer(0.6).timeout
	_assert_tokens(["Warrior"])


func test_a_manually_removed_token_does_not_cancel_the_pick_or_return_on_refresh() -> void:
	_open("hotseat", 197, false)
	var radial: RadialMenuController = _main.radial_menu_controller
	radial.token_library.define("Infiltrate", Color.GREEN, false, "Existing effect")
	_confirm_pair()
	_assert_tokens(["Veteran", "Warrior"])
	assert_str(radial.token_library.get_effect("Infiltrate")).is_equal("Existing effect")
	AuraPicks.at_battle_start(_main.opr_army_manager)
	radial.remove_library_token(_units.Warrior, "Infiltrate")
	await get_tree().create_timer(0.6).timeout
	_assert_tokens(["Veteran"])
	_assert_fixed("Bearer", ["Veteran", "Warrior"])


func test_save_load_and_rejoin_restore_one_token_per_pick(timeout := 180000) -> void:
	_open("hotseat", 197, false)
	_confirm_pair()
	var wire: WireNet = auto_free(WireNet.new())
	wire.is_host = true
	_main.radial_menu_controller.network_manager = wire
	_make_saveable()
	var state: Dictionary = _main.save_manager.serialize_game_state()
	assert_int(await _main.save_manager.restore_state(state)).is_equal(OK)
	await _check_restored_pair()
	assert_array(wire.tokens).is_empty()
	wire.is_host = false
	state = _main.save_manager.serialize_game_state()
	state["_host_version"] = _real_net.get_game_version()
	_real_net.command_received.emit("sync_game_state", {"state": state}, 1)
	await E2EBoot.settle(get_tree())
	while _main.save_manager.is_restore_in_flight():
		await get_tree().process_frame
	await _check_restored_pair()
	assert_array(wire.tokens).is_empty()


# SaveManager walks selectable objects. Give the fixture nodes the same identity as spawned models.
func _make_saveable() -> void:
	var id := 8000
	for unit in _units.values():
		unit.unit_properties.erase("faction_folder")
		var node: Node3D = unit.models[0].node
		node.reparent(_main.object_manager)
		node.add_to_group("selectable")
		node.add_to_group("opr_unit")
		node.set_meta("network_id", id)
		id += 1


func _check_restored_pair() -> void:
	await get_tree().create_timer(0.6).timeout
	for key in _units:
		var restored: GameUnit = _main.opr_army_manager.get_game_unit_by_id(_units[key].unit_id)
		assert_object(restored).is_not_same(_units[key])
		_units[key] = restored
	assert_array(_units.Bearer.unit_properties.get("aura_picks_fixed", [])).is_equal([RULE])
	_assert_tokens(["Veteran", "Warrior"])
	assert_bool(_main.radial_menu_controller.token_library.has("Infiltrate")).is_true()


func test_only_host_sends_token_changes_and_peer_renders_the_same_pair() -> void:
	_open("online", 197, false)
	var host := _main.network_manager as WireNet
	_confirm_pair()
	await get_tree().create_timer(0.6).timeout
	_assert_tokens(["Veteran", "Warrior"])
	assert_array(host.tokens.map(func(msg): return msg.m)).is_equal([
		"sync_token_define", "sync_unit_marker", "sync_unit_marker"])
	var additions := host.tokens.duplicate()
	host.tokens.clear()
	AuraPicks.at_battle_start(_main.opr_army_manager)
	_units.Warrior.unit_properties["ambush_reserve"] = true
	_units.Bearer.models[0].is_alive = false
	await get_tree().create_timer(0.6).timeout
	_assert_tokens(["Warrior"])
	assert_array(host.tokens.map(func(msg): return msg.m)).is_equal(["sync_unit_marker"])
	# Fresh peer units with the same network ids. Deliver both the reveal and the library RPCs.
	_main.radial_menu_controller.token_library.erase("Infiltrate")
	_open("guest", 197, false)
	var guest := _main.network_manager as WireNet
	for command in host.sent:
		_real_net.command_received.emit(command[0], command[1], 1)
	_assert_fixed("Bearer", ["Veteran", "Warrior"])
	for msg in additions:
		_real_net.callv(msg.m, msg.a)
	await get_tree().create_timer(0.6).timeout
	assert_bool(_main.radial_menu_controller.token_library.has("Infiltrate")).is_true()
	_assert_tokens(["Veteran", "Warrior"])
	for msg in host.tokens:
		_real_net.callv(msg.m, msg.a)
	await get_tree().create_timer(0.6).timeout
	_assert_tokens(["Warrior"])
	assert_array(guest.tokens).is_empty()


func test_limit_remove_clear_and_skip_leave_both_slots_empty() -> void:
	_open("hotseat", 197, false)
	if not _check_draft():
		return
	_pick("Elite")
	_pick("Warrior")
	for row in _panel.get_node("%Rows").get_children():
		assert_bool(row.disabled).is_equal(row.get_meta("unit_id") == _units.Veteran.unit_id)
	_press("Slot1")
	_pick("Veteran")
	_press("Clear")
	assert_str(_panel.get_node("%Confirm").text).is_equal("Skip picks")
	_press("Confirm")
	_assert_fixed("Bearer", [])
	assert_array(AuraPicks.at_battle_start(_main.opr_army_manager)).is_empty()
	_assert_fixed("Bearer", [])
	assert_array(_lines).has_size(1)
	assert_str(_lines[0]).contains("no other unit")


func test_hot_seat_uses_a_private_handover() -> void:
	_open("hotseat")
	if not _check_draft():
		return
	_pick("Elite")
	_press("Confirm")
	assert_bool(_panel.get_node("%Rows").is_visible_in_tree()).is_false()
	_check_draft()
	_press("Handover")
	_pick("Foe")
	_check_draft()
	_press("Confirm")
	_assert_fixed("Bearer", ["Elite"])
	_assert_fixed("Captain", ["Foe"])
	assert_array(_lines).has_size(2)


func test_next_round_stays_disabled_until_the_online_reveal_closes() -> void:
	_open("online")
	if not _check_draft():
		return
	var bar := _main.get_node("UI/HUD/TopBar") as TopBar
	var next: Button = bar.items()["next"]
	bar.refresh()
	assert_bool(next.disabled).is_true()
	RollOffFacade.new(_main).press_start_game()
	var toast := _main.get_node_or_null("UI/SoloActionToast") as Label
	assert_str(toast.text if toast != null else "").contains("aura picks")
	_press("Confirm")
	bar.refresh()
	assert_bool(next.disabled).is_true()
	_real_net.command_received.emit("aura_ready", {}, 21)
	_real_net.command_received.emit("aura_picks", {"picks": [[_units.Foe.unit_id]]}, 21)
	bar.refresh()
	assert_bool(next.disabled).is_true()
	_press("Continue")
	bar.refresh()
	assert_bool(next.disabled).is_equal(_main.next_round_btn.disabled)


func test_online_reveals_only_after_both_lock_and_validates_the_other_player() -> void:
	_open("online")
	if not _check_draft():
		return
	var net := _main.network_manager as WireNet
	_pick("Veteran")
	_press("Confirm")
	_check_draft()
	assert_array(net.sent).is_equal([["aura_ready", {}]])
	assert_array(net.tokens).is_empty()
	_real_net.command_received.emit("aura_ready", {}, 33)
	assert_array(net.sent).has_size(1)
	_real_net.command_received.emit("aura_ready", {}, 21)
	assert_array(net.sent.back()).is_equal(["aura_picks", {"picks": [[_units.Veteran.unit_id]]}])
	_real_net.command_received.emit("aura_picks", {"picks": [[_units.Warrior.unit_id]]}, 21)
	_check_draft()
	_real_net.command_received.emit("aura_picks", {"picks": [[_units.Foe.unit_id]]}, 21)
	_assert_fixed("Bearer", ["Veteran"])
	_assert_fixed("Captain", ["Foe"])
	_assert_tokens(["Veteran", "Foe"])
	_real_net.command_received.emit("aura_picks", {"picks": [[]]}, 21)
	_assert_fixed("Captain", ["Foe"])
	assert_array(_lines).has_size(2)


## The guest was lost after both had confirmed, and before their picks came. Their table stands again with a new window: the
## host says once more that it is ready, and the exchange goes through as if it had just begun.
func test_the_exchange_begins_again_when_the_guest_is_back(locked: bool, test_parameters := [[true], [false]]) -> void:
	_open("online")
	if not _check_draft():
		return
	var net := _main.network_manager as WireNet
	net.table_number.open_room()
	_pick("Veteran")
	if locked:
		_press("Confirm")
	_real_net.command_received.emit("aura_ready", {}, 21)
	net.sent.clear()
	_real_net.command_received.emit("table_stands", {"attempt": net.table_number.sent_to([21])}, 21)
	assert_array(net.sent).is_equal([["aura_ready", {}]] if locked else [])
	if not locked:
		_press("Confirm")
		assert_array(net.sent).override_failure_message("picks for a window that has not confirmed").is_equal([["aura_ready", {}]])
	_real_net.command_received.emit("aura_ready", {}, 21)
	assert_array(net.sent.back()).is_equal(["aura_picks", {"picks": [[_units.Veteran.unit_id]]}])
	_real_net.command_received.emit("aura_picks", {"picks": [[_units.Foe.unit_id]]}, 21)
	_assert_fixed("Bearer", ["Veteran"])
	_assert_fixed("Captain", ["Foe"])


## A guest who is lost is waited for until their time or the room is over. Then the rules core picks for that seat, and the log says so. The
## host's own picks stay the host's, also when they come later.
func test_the_core_picks_for_a_guest_who_is_gone_for_good(locked: bool, room_over: bool,
		test_parameters := [[true, false], [false, false], [true, true]]) -> void:
	_open("online")
	if not _check_draft():
		return
	var net := _main.network_manager as WireNet
	net.table_number.open_room()
	_pick("Veteran")
	if locked:
		_press("Confirm")
	net.ready_state_changed.emit(false, 0, 2)   # they are there and take their time
	await _runner.simulate_frames(3)
	net.peer_to_slot.erase(21)
	net.seats_away[2] = Time.get_ticks_msec()
	net.ready_state_changed.emit(false, 0, 1)   # lost, and may still come back
	_check_draft()
	if room_over:
		ReplacedTable.lose_the_link(_main, "leaves")
	else:
		net.seat_is_settled(2)
	if not locked:
		_check_draft()
		_press("Confirm")
	_assert_fixed("Bearer", ["Veteran"])
	_assert_fixed("Captain", ["Foe"])
	var said: Array = _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("the rules core picks"))
	assert_int(said.size()).is_equal(1)
	_press("Continue")


## While the host is away the guest's window takes nothing and says why; what still comes in belongs to the table before.
func test_the_guests_window_waits_for_the_host() -> void:
	_open("guest")
	if not _check_draft():
		return
	var net := _main.network_manager as WireNet
	net.table_number.take_over(["room", 1])
	ReplacedTable.set_host_away(_main, true)
	assert_str(_main.only_to_look_at()).override_failure_message("fixture: the host is not away").is_not_empty()
	_pick("Foe")
	_press("Confirm")
	assert_array(net.sent).is_empty()
	assert_bool(_panel._locked).is_false()
	assert_array(_panel._current().picks).is_empty()
	assert_str(_panel.get_node("%Instructions").text).is_equal(_main.only_to_look_at())
	_real_net.command_received.emit("aura_ready", {}, 1)
	assert_bool(_panel._peer_locked).is_false()
	ReplacedTable.set_host_away(_main, false)
	_pick("Foe")
	_press("Confirm")
	assert_array(net.sent).is_equal([["aura_ready", {}]])


## The room is over for a guest whose window is open: what stands is a copy, and nothing is picked in it, for nobody. Whoever
## opens its save as host is asked then.
func test_the_guests_window_goes_with_the_room(locked: bool, test_parameters := [[true], [false]]) -> void:
	_open("guest")
	if not _check_draft():
		return
	(_main.network_manager as WireNet).table_number.take_over(["room", 1])
	_pick("Foe")
	if locked:
		_press("Confirm")
	_real_net.left_as_guest.emit()   # the network says so while the session still ends
	ReplacedTable.lose_the_link(_main, "leaves")
	await _runner.simulate_frames(3)
	assert_object(_main.get_node_or_null("AuraPickPanel")).override_failure_message("the window covers the copy").is_null()
	SoloHarness.aura_picks_before_deployment(_main)   # what a press on a figure asks for
	assert_object(_main.get_node_or_null("AuraPickPanel")).override_failure_message("the copy asks for picks").is_null()
	for key: String in ["Bearer", "Captain"]:
		assert_array(_units[key].unit_properties.get("aura_picks_fixed", [])).override_failure_message("%s has picked in the copy" % key).is_empty()
	assert_array(_main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("the rules core picks"))).is_empty()


## The guest's table is built anew, before anybody's picks are known: the old window goes with its units, a new one stands.
func test_a_rebuilt_table_has_a_new_window(level_first: bool, test_parameters := [[true], [false]]) -> void:
	_open("guest")
	if not _check_draft():
		return
	_make_saveable()
	_main.opr_army_manager.model_library = null   # nothing is downloaded for the units' faction
	for unit: GameUnit in _units.values():
		unit.unit_properties["faction_folder"] = SIDE.faction_folder   # the rules core finds the aura in this book only
	_real_net.command_received.emit(DeploymentRollOff.CMD_RESULT, {"p1": 5, "p2": 3, "ties": [], "winner": 1}, 1)
	assert_dict(_main.roll_off_result()).override_failure_message("fixture: the roll-off is not decided").is_not_empty()
	_pick("Foe")
	_press("Confirm")
	var net := _main.network_manager as WireNet
	net.is_host = true
	var state: Dictionary = _main.save_manager.serialize_game_state()
	net.is_host = false
	state["_host_version"] = _real_net.get_game_version()
	state["roll_off"] = _main.roll_off_result()
	state["game_phase"] = OPRArmyManager.GamePhase.DEPLOYMENT
	net.sent.clear()
	_real_net.command_received.emit("sync_game_state", {"state": state}, 1)
	if level_first:
		_real_net.command_received.emit("restore_rules_automation", {}, 1)
	await E2EBoot.settle(get_tree())
	while _main.save_manager.is_restore_in_flight():
		await get_tree().process_frame
	await _runner.simulate_frames(5)
	if not level_first:
		_real_net.command_received.emit("restore_rules_automation", {}, 1)
	var before := _panel
	_panel = _main.get_node_or_null("AuraPickPanel")
	assert_object(_panel).override_failure_message("no window at the rebuilt table").is_not_null()
	assert_bool(is_instance_valid(before) and before == _panel).override_failure_message("the old window is still open").is_false()
	if _panel == null:
		return
	assert_bool(_panel._locked).is_false()
	for key in _units:
		_units[key] = _main.opr_army_manager.get_game_unit_by_id(_units[key].unit_id)
	_real_net.command_received.emit("aura_ready", {}, 1)
	_pick("Foe")
	_press("Confirm")
	assert_array(net.sent).is_equal([["aura_ready", {}], ["aura_picks", {"picks": [[_units.Foe.unit_id]]}]])
	_real_net.command_received.emit("aura_picks", {"picks": [[_units.Veteran.unit_id]]}, 1)
	_assert_fixed("Bearer", ["Veteran"])
	_assert_fixed("Captain", ["Foe"])


func test_the_second_player_gets_a_handover_even_if_the_first_has_no_choices() -> void:
	_open("second_only")
	if not _check_draft():
		return
	assert_bool(_panel.get_node("%Rows").is_visible_in_tree()).is_false()
	_press("Handover")
	_pick("Foe")
	_press("Confirm")
	_assert_fixed("Captain", ["Foe"])
	assert_array(_lines).has_size(1)


func test_guest_without_picks_waits_for_the_host() -> void:
	_open("guest", 197, false)
	if not _check_draft():
		return
	assert_bool(_panel.get_node("%Rows").is_visible_in_tree()).is_false()
	_real_net.command_received.emit("aura_ready", {}, 1)
	_real_net.command_received.emit("aura_picks", {"picks": [[_units.Veteran.unit_id]]}, 1)
	_assert_fixed("Bearer", ["Veteran"])
	assert_array(_lines).has_size(1)


func _sources() -> String:
	var text := ""
	for label in _main.unit_dock.find_children("*", "Label", true, false):
		if "From " in label.text and "Infiltrate" in label.text:
			text += label.text
	return text


func test_multiple_auras_review_and_independent_source_loss_on_the_card() -> void:
	_open("hotseat", 197, false, true)
	if not _check_draft():
		return
	assert_str(CommandPicks.refusal(_main, _units.Bearer, RULE)).is_not_empty()
	_pick("Warrior")
	_press("Confirm")
	_pick("Warrior")
	_press("Confirm")
	_press("Back")
	_press("Confirm")
	_check_draft()
	_press("Confirm")
	_assert_fixed("Bearer", ["Warrior"])
	_assert_fixed("Elite", ["Warrior"])
	assert_array(_lines).has_size(2)
	for line in _lines:
		assert_str(line).contains("Warrior (2)")
	_press("Continue")
	var army: OPRArmyManager = _main.opr_army_manager
	AuraPicks.at_battle_start(army)
	_main.unit_dock.present_unit(_units.Warrior)
	await get_tree().create_timer(0.6).timeout
	assert_str(_sources()).contains("From Bearer").contains("From Elite").contains("Lost if the bearer is killed")
	_assert_tokens(["Warrior"])
	_units.Bearer.models[0].is_alive = false
	await get_tree().create_timer(0.6).timeout
	assert_str(_sources()).not_contains("From Bearer").contains("From Elite")
	_assert_tokens(["Warrior"])
	_units.Warrior.unit_properties["ambush_reserve"] = true
	await get_tree().create_timer(0.6).timeout
	assert_str(_sources()).contains("From Elite").not_contains("Lost if")
	_units.Elite.models[0].is_alive = false
	AuraPicks.settle()
	_units.Warrior.unit_properties["ambush_reserve"] = false
	await get_tree().create_timer(0.6).timeout
	assert_str(_sources()).contains("From Elite").not_contains("Lost if")


## A third player joins without agreeing: the room falls to Manual with an aura card still open on both tables.
## The cards close, and an Automatic room opens them anew so both players can confirm.
## Constructed: both tables are this one, the host first and then the guest's table.
func test_a_third_player_closes_the_open_card_on_host_and_guest_tables() -> void:
	_open("online")
	if not _check_draft():
		return
	var net := _main.network_manager as WireNet
	_main._roll_off_wire().result = {"p1": 6, "p2": 1, "ties": [], "winner": 1}
	net.connected_peers = [21, 22]
	net.validated_peers = {21: true, 22: true}
	net.peer_to_slot = {1: 1, 21: 2, 22: 3}
	net.slot_to_peer = {1: 1, 2: 21, 3: 22}
	net.token_to_slot = {"tok-1": 1, "tok-2": 2, "tok-3": 3}
	_main._rules_room.open_room("tok-1", true)
	_main._rules_room.yes["tok-2"] = true
	_main._settle_rules_room("Rules automation: Manual (P3 joined)")
	assert_int(_main.opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	assert_object(_main.get_node_or_null("AuraPickPanel")).override_failure_message("the host keeps its card open in a manual room").is_null()
	_main._rules_room.yes["tok-3"] = true
	_main._settle_rules_room()
	assert_int(_main.opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.AUTOMATIC)
	var reopened := _main.get_node_or_null("AuraPickPanel")
	assert_object(reopened).override_failure_message("an automatic room does not open the host card anew").is_not_null()
	assert_object(reopened).is_not_same(_panel)
	_panel = reopened
	_pick("Veteran")
	_press("Confirm")
	assert_array(net.sent.back()).is_equal(["aura_ready", {}])
	net.is_host = false
	net.slot = 2
	_main._on_rules_state({"level": RulesAutomation.Level.MANUAL, "wants": [1, 2],
		"line": "Rules automation: Manual (P3 joined)", "line_number": 1})
	assert_object(_main.get_node_or_null("AuraPickPanel")).override_failure_message("the host card survives the manual state").is_null()
	_main._on_rules_state({"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2, 3], "line": "", "line_number": 1})
	var guest_card := _main.get_node_or_null("AuraPickPanel")
	assert_object(guest_card).override_failure_message("the guest card does not open").is_not_null()
	_main._on_rules_state({"level": RulesAutomation.Level.MANUAL, "wants": [1, 2],
		"line": "Rules automation: Manual (P3 joined)", "line_number": 2})
	assert_object(_main.get_node_or_null("AuraPickPanel")).override_failure_message("the guest keeps its card open in a manual room").is_null()
	_main._on_rules_state({"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2, 3], "line": "", "line_number": 2})
	guest_card = _main.get_node_or_null("AuraPickPanel")
	assert_object(guest_card).override_failure_message("an automatic room does not open the guest card anew").is_not_null()
	_panel = guest_card
	net.sent.clear()
	_pick("Foe")
	_press("Confirm")
	assert_array(net.sent.back()).is_equal(["aura_ready", {}])


func test_a_manual_room_keeps_battle_start_picks() -> void:
	_open("manual")
	assert_object(_panel).is_null()
	assert_array(_lines).is_empty()
	assert_bool(_units.Bearer.unit_properties.has("aura_picks_fixed")).is_false()


func test_no_prompt_before_the_epoch() -> void:
	_open("online", 196)
	assert_object(_panel).is_null()
	assert_array(_lines).is_empty()
	assert_bool(_units.Bearer.unit_properties.has("aura_picks_fixed")).is_false()


## Both tables must have the same default choices for an AI seat. Two tables built from the same shared data
## (the synced unit ids and unit_properties, the second built in the opposite order, as a guest rebuilds a transfer) reach
## the same picks, grants and line. Veteran and Elite cost the same: the core breaks the tie by unit key, not by order.
func test_two_online_tables_from_the_same_shared_data_pick_alike() -> void:
	AiActRecorder.rules_epoch = 197
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.solo_ai_slots = {}
	var net: WireNet = auto_free(WireNet.new())
	net.army_manager = _main.opr_army_manager
	_main.network_manager = net
	var rows := [["Bearer", 1, ["Infiltrate Aura"], 50, 0.0], ["Veteran", 1, [], 60, 4.0], ["Warrior", 1, [], 35, 8.0],
		["Elite", 1, [], 60, 12.0], ["Scout", 1, [], 55, 16.0], ["Foe", 2, [], 90, 30.0]]
	var shared := []   # [unit_id, unit_properties] as the wire carries them, before any pick
	for row in rows:
		var u: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": row[1], "name": row[0], "x_in": row[4],
			"rules": row[2]}, true), RIFLE)
		u.unit_properties["cost"] = row[3]
		shared.append([u.unit_id, u.unit_properties.duplicate(true)])
	var tables := []
	for order in [shared, shared.duplicate()]:
		if not tables.is_empty():
			order.reverse()
			for entry in shared:   # the second table: fresh units with the shared identity and properties
				_main.opr_army_manager.game_units.erase(entry[0])
			for entry in order:
				var row: Array = rows.filter(func(r: Array) -> bool: return r[0] == entry[1]["name"])[0]
				var u: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": row[1], "name": row[0], "x_in": row[4],
					"rules": row[2]}, true), RIFLE)
				_main.opr_army_manager.game_units.erase(u.unit_id)
				u.unit_id = entry[0]
				u.unit_properties = (entry[1] as Dictionary).duplicate(true)
				_main.opr_army_manager.game_units[u.unit_id] = u
		var lines := AuraPicks.before_deployment(_main.opr_army_manager)
		var state := {"lines": lines.filter(func(l: String) -> bool: return l.begins_with("Infiltrate:"))}
		for entry in shared:
			var u: GameUnit = _main.opr_army_manager.game_units[entry[0]]
			state[entry[1]["name"]] = [u.unit_properties.get("special_rules", []).has("Infiltrate (aura)"),
				u.unit_properties.get("aura_picks", {})]
		tables.append(state)
	assert_dict(tables[1]).override_failure_message("the two tables picked differently\n%s\n%s" % tables).is_equal(tables[0])
	assert_array(tables[0]["lines"]).has_size(1)
	assert_bool(bool(tables[0]["Veteran"][0]) and bool(tables[0]["Elite"][0]) and not bool(tables[0]["Scout"][0])) \
		.override_failure_message("the two dearest (tied) are not the picks: %s" % tables[0]).is_true()
