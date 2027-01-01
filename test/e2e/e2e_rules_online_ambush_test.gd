extends GdUnitTestSuite
## Plan 3.4b (lead 12.10., ruling (a)): Ambush online in turn order, host-driven handshake.
##
## At the round start (round >= 2) the HOST drives the reserve step for each side, opener first:
##   * a side with NO reserve is skipped at once (no wire, no wait);
##   * otherwise the host sends `request_ambush_turn` to that side's peer; the owner runs its OWN
##     `_solo_ambush_human_turn` (its tray / beacons / enemies), places ONE reserve unit — the placement
##     travels over the existing unit channel — and answers `ambush_turn_done`;
##   * the host waits with a 120 s bound and, on no answer, prints a labelled auto-skip line.
## Hotseat keeps `_hotseat_ambush_arrivals`; solo keeps `_solo_alternate_ambush_arrivals`.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const GUEST_PEER := 42

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager


func after_test() -> void:
	if _main != null:
		_main.network_manager = _real_net
	if _net != null:
		_net.free()
		_net = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A REAL NetworkManager with only the transport swapped out: the host on slot 1, the guest on slot 2,
## recording every `send_command`.
func _fake_session() -> void:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn 1\n" \
		+ "func _validate_rpc_ready(_context: String = \"\") -> bool:\n\treturn true\n" \
		+ "func _remote_call(method: String, args: Array, _target_peer: int = 0) -> void:\n" \
		+ "\tsent.append({\"m\": method, \"a\": args})\n" \
		+ "func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:\n" \
		+ "\tsent.append({\"cmd\": type, \"a\": [payload, target_peer]})\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	_net = src.new()
	_net.is_host = true
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	_main.network_manager = _net


func _agreed_automatic_room() -> void:
	_main.solo_ai_slots = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	_main._hotseat_turn = null
	SoloHarness.controller(_main)


func _unit(pid: int, unit_name: String) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [Vector3.ZERO])
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## Ambush-turn requests the host sent to `slot`, in order.
func _ambush_requests_for(slot: int) -> int:
	var n := 0
	for e in _net.sent:
		var frame := e as Dictionary
		if str(frame.get("cmd", "")) != "request_ambush_turn":
			continue
		if int((frame["a"][0] as Dictionary).get("slot", -1)) == slot:
			n += 1
	return n


func _logged_containing(needle: String) -> int:
	var n := 0
	for e in _main.battle_log.entries():
		if str((e as Dictionary)["text"]).contains(needle):
			n += 1
	return n


func _end_session() -> void:
	if _main != null:
		_main.network_manager = _real_net
	if _net != null:
		_net.free()
		_net = null


# === the host asks only a side that has a reserve, in turn order ===============================

func test_the_host_asks_only_a_side_with_a_reserve_and_skips_the_empty_one() -> void:
	_fake_session()
	_agreed_automatic_room()
	_main.set("_ambush_turn_timeout_s", 0.3)   # harmless on main (property lands with 3.4b)
	var reservist := _unit(2, "Raiders")
	reservist.unit_properties["ambush_reserve"] = true
	# opener = the host (slot 1, no reserve), then the guest (slot 2, reserve)
	if _main.has_method("_online_ambush_arrivals"):
		await _main._online_ambush_arrivals(2, 1)
	assert_int(_ambush_requests_for(2)) \
		.override_failure_message("3.4b — the host must ask the reserve-holding side for its Ambush turn") \
		.is_equal(1)
	assert_int(_ambush_requests_for(1)) \
		.override_failure_message("3.4b — a side with no reserve is skipped at once (no request)") \
		.is_equal(0)
	assert_int(_logged_containing("no answer — skipped")) \
		.override_failure_message("3.4b — an unanswered Ambush turn is skipped with a labelled line") \
		.is_equal(1)
	_end_session()


func _guest_done() -> void:
	_main._on_network_command("ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(_main)}, GUEST_PEER)


func _held(pid: int, title: String) -> GameUnit:
	var unit := _unit(pid, title)
	unit.unit_properties["ambush_reserve"] = true
	unit.unit_properties["special_rules"] = ["Ambush"]
	_off_table(unit)
	return unit


func _no_go_meshes() -> int:
	return _main.terrain_overlay.placement_layer_meshes(&"ambush_no_go").size()


func _wait_for_host_prompt() -> void:
	var deadline := Time.get_ticks_msec() + 2000
	while not Reserve.prompt_open(_main) and Time.get_ticks_msec() < deadline:
		await _runner.simulate_frames(2)
	assert_bool(Reserve.prompt_open(_main)).is_true()


func test_online_reoffers_only_after_each_owners_placement() -> void:
	_fake_session()
	_agreed_automatic_room()
	_net.remote_unit_visibility_updated.connect(Callable(_main, "_on_remote_unit_visibility_updated"))
	var host := [_held(1, "HostFirst"), _held(1, "HostSecond")]
	var guest := [_held(2, "GuestFirst"), _held(2, "GuestSecond")]
	Reserve.online_ambush_arrivals(_main, 2, 1)
	for i in range(2):
		await _wait_for_host_prompt()
		if not Reserve.prompt_open(_main):
			_end_session()
			return
		assert_int(_ambush_requests_for(2)).is_equal(i)
		assert_str(Reserve.prompt_text(_main)).contains(host[i].get_name()).not_contains("Guest")
		if i == 1:   # deploy-zone-overlays: the guest's first unit stands on the table, so the host's prompt rings it
			assert_int(_no_go_meshes()).override_failure_message("the host's own prompt draws its no-go area").is_greater(0)
		E2EBoot.place_unit_at(host[i], Vector3(-0.3, 0, i * 0.1))
		Reserve.unit_placed(_main)
		await _runner.simulate_frames(4)
		assert_bool(Reserve.prompt_open(_main)).is_false()
		assert_int(_no_go_meshes()).override_failure_message("the guest's turn draws nothing on the host's table").is_equal(0)
		assert_int(_ambush_requests_for(2)).is_equal(i + 1)
		E2EBoot.place_unit_at(guest[i], Vector3(0.3, 0, i * 0.1))
		_net.sync_unit_property(guest[i].unit_id, "ambush_arrived_round", 2)
		_net.sync_unit_visible(guest[i].unit_id, true, false)
		_guest_done()
	await get_tree().create_timer(0.25).timeout
	for u in host + guest:
		assert_bool(SoloController.unit_in_reserve(u)).is_false()
	assert_bool(Reserve.prompt_open(_main)).is_false()
	assert_int(_ambush_requests_for(2)).is_equal(2)
	assert_int(_logged_containing("no answer")).is_equal(0)
	_end_session()


func test_guest_answer_alone_or_a_missing_peer_cannot_repeat_an_offer() -> void:
	_fake_session()
	_agreed_automatic_room()
	var held := _held(2, "Guest")
	Reserve.online_ambush_arrivals(_main, 2, 2)
	_guest_done()
	await get_tree().create_timer(0.25).timeout
	assert_int(_ambush_requests_for(2)).is_equal(1)
	_net.peer_to_slot.erase(GUEST_PEER)
	await Reserve.online_ambush_arrivals(_main, 2, 2)
	assert_int(_ambush_requests_for(2)).is_equal(1)
	assert_bool(SoloController.unit_in_reserve(held)).is_true()
	_end_session()


## The owner's answer clears the host's wait.
func test_a_done_message_marks_the_side_answered() -> void:
	_fake_session()
	_agreed_automatic_room()
	_held(2, "Guest")
	Reserve.online_ambush_arrivals(_main, 2, 2)
	assert_bool(Reserve.awaiting_answer(_main)).is_true()
	_guest_done()
	var waiters = _main.get("_ambush_turn_waiters")
	assert_bool(waiters != null and bool((waiters as Dictionary).get(2, false))) \
		.override_failure_message("3.4b — ambush_turn_done from the owner must clear the host's wait") \
		.is_true()
	_end_session()


# === D7 fix-3: online Ambush units are set aside, and Rapid Ambush is asked for in round 1 ======
# Maintainer ruling 12.10. (plan 3.4b option a): Ambush online in turn order via the host-driven handshake. GF v3.6
# p.13: an Ambush unit "may be set aside before deployment" and arrives "at the start of any round after the first";
# army books 3.6, Rapid Ambush: "may be deployed at the start of any round, including the first".

func _off_table(u: GameUnit) -> void:
	for m in u.models:
		if (m as ModelInstance).node != null:
			(m as ModelInstance).node.global_position = Vector3(50.0, 0.0, 50.0)


func _visibility_frames_for(u: GameUnit) -> Array:
	return _net.sent.filter(func(e: Dictionary) -> bool:
		return str(e.get("m", "")) == "sync_unit_visible" and str((e["a"] as Array)[0]) == u.unit_id)


func test_the_host_sets_an_off_table_ambush_unit_aside_and_the_guest_learns_the_flag() -> void:
	_fake_session()
	_agreed_automatic_room()
	_main.opr_army_manager.current_round = 1
	var guest_unit := _unit(2, "Raiders")
	guest_unit.unit_properties["special_rules"] = ["Ambush"]
	_off_table(guest_unit)
	var host_unit := _unit(1, "Stalkers")
	host_unit.unit_properties["special_rules"] = ["Ambush"]
	_off_table(host_unit)
	Reserve.set_aside_offtable_ambush(_main)
	for u in [guest_unit, host_unit]:
		assert_bool(SoloController.unit_in_reserve(u)) \
			.override_failure_message("online: the host sets %s aside (ruling 12.10.)" % u.get_name()).is_true()
		var frames := _visibility_frames_for(u)
		assert_int(frames.size()).override_failure_message("one visibility frame carries the flag").is_equal(1)
		assert_bool(not frames.is_empty() and bool((frames[0]["a"] as Array)[2])) \
			.override_failure_message("the frame says: in reserve").is_true()
	_end_session()


func test_rapid_ambush_is_asked_for_in_round_one_and_plain_ambush_waits() -> void:
	_fake_session()
	_agreed_automatic_room()
	_main.set("_ambush_turn_timeout_s", 0.2)
	_main.opr_army_manager.current_round = 1
	var plain := _unit(1, "Stalkers")
	plain.unit_properties["special_rules"] = ["Ambush"]
	plain.unit_properties["ambush_reserve"] = true
	var rapid := _unit(2, "Raiders")
	rapid.unit_properties["special_rules"] = ["Rapid Ambush"]
	rapid.unit_properties["ambush_reserve"] = true
	await Reserve.online_ambush_arrivals(_main, 1, 1)
	assert_int(_ambush_requests_for(2)) \
		.override_failure_message("Rapid Ambush: the host asks for it in round 1, 'including the first'").is_equal(1)
	assert_int(_ambush_requests_for(1)) \
		.override_failure_message("plain Ambush waits for round 2 ('any round after the first')").is_equal(0)
	_end_session()
