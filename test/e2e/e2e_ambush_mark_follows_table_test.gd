extends GdUnitTestSuite
## Online Automatic (agreed room): Ready asks `_set_aside_offtable_ambush`, which marks every human Ambush unit
## still on its tray as a reserve. A guest whose unit was marked may still place that unit on the table before
## pressing Ready. When play begins the mark must follow the table: an Ambush unit standing on the table is
## not in reserve (and the guest is told over the same visibility frame the mark rode), one left on the tray
## stays marked and is asked for in round 2. A mission reserve is not touched.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const RollOff := preload("res://test/support/roll_off_facade.gd")
const Setup := preload("res://test/support/redeploy_facade.gd")
const INCH := 0.0254
const GUEST_PEER := 2

var _t: SkirmishTable
var _redeploy_answer := true
var _redeploy_asked := 0
var _hold_redeploy := false


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## An agreed Automatic online room seen from the host's table (slot 1), with a second, not yet ready seat (slot 2).
func _room() -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.instant(_t.main, false)   # the Ready gate is the human deployment path; batch skips it
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	_t.main.opr_army_manager.current_round = 1
	_t.net.connected_peers.append(GUEST_PEER)
	_t.net.validated_peers[GUEST_PEER] = true
	_t.net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	_t.net.slot_to_peer = {1: 1, 2: GUEST_PEER}
	_t.net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	_t.net.human_slots = [2]
	Import.wire_ready(_t.main, _t.net)


## The same Automatic online room seen from the guest's table (slot 2, peer 2): the host sent the Ready mark
## over the visibility frame, so the guest's copy carries `ambush_reserve` while the unit stands on the table.
func _guest_room() -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.instant(_t.main, false)   # the Ready gate is the human deployment path; batch skips it
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	_t.main.opr_army_manager.current_round = 1
	_t.net.is_host = false
	_t.net.my_slot = 2
	_t.net.my_peer = 2
	_t.net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	_t.net.slot_to_peer = {1: 1, 2: GUEST_PEER}
	_t.net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	_t.net.human_slots = [1]
	Import.wire_ready(_t.main, _t.net)
	_t.net.table_number.take_over(["room", 1])
	_redeploy_answer = true
	_redeploy_asked = 0
	_hold_redeploy = false
	_t.main.child_entered_tree.connect(_answer_redeploy)


## The guest player's answer to the Re-Deployment card ("Redeploy a unit" / "Pass").
func _answer_redeploy(node: Node) -> void:
	if node is PromptCard and (node as PromptCard).title == "Re-Deployment":
		_redeploy_asked += 1
		if not _hold_redeploy:
			node.call_deferred("resolve", _redeploy_answer)


func _count(needle: String) -> int:
	return _log_text().count(needle)


func _on_tray(pid: int, title: String, rules: Array = []) -> GameUnit:
	return _t.unit("gff", pid, title, 1, 3, 60.0, 0.0, {}, rules)


func _on_table(pid: int, title: String, x_in := -6.0) -> GameUnit:
	return _t.unit("gff", pid, title, 1, 3, x_in, 0.0)


## The guest pressed Ready on its own table: its guest -> host report reaches this host.
func _guest_ready() -> void:
	_t.net._on_raw_command(GUEST_PEER, MPCommand.encode("rpc", 1, {"m": "_rpc_report_ready", "a": [true]}))


## A player's real drag of the unit from its tray onto the table at (target_x_in, target_z_in).
func _drag_onto_table(gu: GameUnit, target_x_in := -6.0, target_z_in := 0.0) -> bool:
	var from: Vector3 = (gu.models[0] as ModelInstance).node.global_position
	var dx: float = target_x_in - from.x / INCH
	var dz: float = target_z_in - from.z / INCH
	await _t.walk(gu, dx, dz, ObjectManager.MovementCap.OFF)
	var at: Vector3 = (gu.models[0] as ModelInstance).node.global_position
	return absf(at.x / INCH - target_x_in) < 0.2 and absf(at.z / INCH - target_z_in) < 0.2


## Whether a sync_unit_visible frame for `gu` carrying `reserve` went over the wire since `from`.
func _visibility_frame(gu: GameUnit, reserve: bool, from := 0) -> bool:
	for frame: Dictionary in _t.net.wire.slice(from):
		if str(frame.get("t", "")) != "rpc":
			continue
		var p: Dictionary = frame.get("p", {})
		if str(p.get("m", "")) != "sync_unit_visible":
			continue
		var a: Array = p.get("a", [])
		if a.size() >= 3 and str(a[0]) == gu.unit_id and bool(a[2]) == reserve:
			return true
	return false


## How many sync_unit_visible frames for `gu` carrying `reserve` went over the wire since `from`.
func _visibility_count(gu: GameUnit, reserve: bool, from := 0) -> int:
	var n := 0
	for frame: Dictionary in _t.net.wire.slice(from):
		if str(frame.get("t", "")) != "rpc":
			continue
		var p: Dictionary = frame.get("p", {})
		if str(p.get("m", "")) != "sync_unit_visible":
			continue
		var a: Array = p.get("a", [])
		if a.size() >= 3 and str(a[0]) == gu.unit_id and bool(a[2]) == reserve:
			n += 1
	return n


func _log_text() -> String:
	var out := ""
	for e in _t.main.battle_log.entries():
		out += str((e as Dictionary).get("text", e)) + "\n"
	return out


func _until(done: Callable, limit_ms := 8000) -> void:
	var deadline := Time.get_ticks_msec() + limit_ms
	while not done.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


## Red case: host presses Ready first, the guest drags its Ambush unit onto the table and presses Ready.
## The battle starts; the placed unit stands free of the mark on both tables and may be activated in round 1,
## while the Ambush unit left on the tray stays marked and is asked for in round 2.
func test_host_ready_then_guest_drags_then_guest_ready_releases_the_placed_unit() -> void:
	await _room()
	_on_table(1, "Guard")
	var placed := _on_tray(2, "Raiders", ["Ambush"])
	var waiting := _on_tray(2, "Lurkers", ["Ambush"])
	var own := _on_tray(1, "Reavers", ["Ambush"])

	await _t.press_start()   # the host presses Ready first
	assert_bool(SoloController.unit_in_reserve(placed)) \
		.override_failure_message("precondition: the host's Ready marks the guest's off-table Ambush unit").is_true()
	assert_bool(SoloController.unit_in_reserve(waiting)).is_true()
	assert_bool(SoloController.unit_in_reserve(own)) \
		.override_failure_message("precondition: the host's Ready marks its own off-table Ambush unit").is_true()
	assert_bool(_visibility_frame(placed, true)) \
		.override_failure_message("the mark did not ride the visibility frame to the guest").is_true()
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_true()

	assert_bool(await _drag_onto_table(placed)) \
		.override_failure_message("precondition: the guest's real drag of the marked unit onto the table must land")
	assert_bool(await _drag_onto_table(own, -3.0, 0.0)) \
		.override_failure_message("precondition: the host's own marked unit can still be dragged onto the table after Ready")

	_guest_ready()
	await _until(func() -> bool: return not _t.main.opr_army_manager.is_deployment_phase())
	await E2EBoot.settle(get_tree(), 2)

	# What stands on the table is no longer in reserve, on the host's table and on the guest's (the frame).
	assert_bool(SoloController.unit_in_reserve(placed)) \
		.override_failure_message("a unit that stands on the table kept the Ambush mark; it is refused round 1 and asked to arrive in round 2") \
		.is_false()
	assert_bool(_visibility_frame(placed, false)) \
		.override_failure_message("the release never went over the wire the mark rode on") \
		.is_true()
	assert_str(_log_text()).contains("Raiders deploys normally — Ambush not used")
	# What stays on the tray is still marked and waits for round 2 as before.
	assert_bool(SoloController.unit_in_reserve(waiting)) \
		.override_failure_message("the Ambush unit left on the tray lost its mark").is_true()
	assert_bool(Reserve.held_of(_t.main, 2).has(waiting)) \
		.override_failure_message("the round-2 arrival pool no longer holds the unit left on the tray").is_true()
	assert_bool(_visibility_frame(waiting, false)) \
		.override_failure_message("the unit left on the tray was released").is_false()

	# Round-1 activation door: the host's own placed unit may be activated; a kept mark refuses it.
	RoundHarness.apply_turn_token(_t.main, 1)
	var handled: bool = await _t.main.core_activation_start(own)
	assert_bool(handled).is_true()
	assert_bool(CoreActivation.session_open(own.unit_id)) \
		.override_failure_message("a placed Ambush unit could not be activated in round 1: %s" % _log_text()) \
		.is_true()
	await E2EBoot.settle(get_tree())


## Own Ready, Cancel Ready, deploy the unit, Ready again: the mark set by the first Ready is released.
func test_own_ready_cancel_deploy_ready_releases_the_mark() -> void:
	await _room()
	_on_table(1, "Guard")
	var own := _on_tray(1, "Stalkers", ["Ambush"])
	await _t.press_start()   # Ready on
	assert_bool(SoloController.unit_in_reserve(own)).is_true()
	assert_bool(_t.net.is_local_ready()).is_true()
	await _t.press_start()   # Cancel Ready
	assert_bool(_t.net.is_local_ready()).is_false()
	assert_bool(await _drag_onto_table(own)) \
		.override_failure_message("precondition: the own unit's real drag onto the table must land")
	await _t.press_start()   # Ready again
	assert_bool(SoloController.unit_in_reserve(own)) \
		.override_failure_message("after Ready, Cancel Ready, deploy, Ready the mark stayed on the placed unit") \
		.is_false()
	assert_bool(_visibility_frame(own, false)) \
		.override_failure_message("the release never went over the wire").is_true()
	assert_str(_log_text()).contains("Stalkers deploys normally — Ambush not used")
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_true()   # the guest has not readied


## A mission reserve that stands on the table keeps its reserve mark and writes no release line.
func test_a_mission_reserve_on_the_table_is_not_released() -> void:
	await _room()
	var rescue := _on_table(2, "Rescue Team", -4.0)
	rescue.unit_properties["ambush_reserve"] = true
	rescue.unit_properties["mission_reserve"] = true
	var ordinary := _on_table(2, "Stalkers", 4.0)
	ordinary.unit_properties["ambush_reserve"] = true
	var since := _t.net.wire.size()
	Reserve.set_aside_offtable_ambush(_t.main, true)
	assert_bool(SoloController.unit_in_reserve(ordinary)) \
		.override_failure_message("the release call did not release the ordinary held unit on the table").is_false()
	assert_str(_log_text()).contains("Stalkers deploys normally — Ambush not used")
	assert_bool(SoloController.unit_in_reserve(rescue)) \
		.override_failure_message("a mission reserve was released as if it were Ambush").is_true()
	assert_bool(_visibility_frame(rescue, false, since)) \
		.override_failure_message("a mission reserve's mark left over the wire").is_false()
	assert_str(_log_text()).not_contains("Rescue Team deploys normally")


## A partial squad follows the start gate's own on-table test (the formation centre): one left off the table
## keeps the mark, one whose centre stands on the table is released.
func test_a_partial_squad_follows_the_start_gates_on_table_test() -> void:
	await _room()
	var split := _t.unit("gff", 2, "Outriders", 2, 3, 0.0, 0.0, {}, ["Ambush"])
	for m in split.models:
		(m as ModelInstance).node.global_position = Vector3(50.0, 0.0, 50.0)
	(split.models[0] as ModelInstance).node.global_position = Vector3(0.1, 0.0, 0.0)
	(split.models[1] as ModelInstance).node.global_position = Vector3(3.0, 0.0, 0.0)
	split.unit_properties["ambush_reserve"] = true
	var crowded := _t.unit("gff", 2, "Many", 5, 3, 0.0, 0.0, {}, ["Ambush"])
	for m in crowded.models:
		(m as ModelInstance).node.global_position = Vector3(3.0, 0.0, 0.0)
	for i in 4:
		(crowded.models[i] as ModelInstance).node.global_position = Vector3(-0.2, 0.0, 0.04 * i)
	crowded.unit_properties["ambush_reserve"] = true
	Reserve.set_aside_offtable_ambush(_t.main, true)
	assert_bool(SoloController.unit_in_reserve(split)) \
		.override_failure_message("a partial squad whose formation centre is off the table lost its mark").is_true()
	assert_bool(SoloController.unit_in_reserve(crowded)) \
		.override_failure_message("a partial squad whose formation centre stands on the table kept its mark").is_false()

## The same mark in the solo guided deployment: NACHTMAHR has nothing left, the player drags a held
## Ambush unit into the zone and closes the phase with the real Done button. The unit stands on the
## table, so it is not in reserve and deploys normally.
func test_solo_guided_done_releases_a_held_ambush_unit_placed_on_the_table() -> void:
	var pair := await _solo_guided_with_held_ambush()
	var held: GameUnit = pair[0]
	var facade = pair[1]
	assert_bool(await _drag_onto_table(held)) \
		.override_failure_message("precondition: the real drag of the held Ambush unit onto the table must land") \
		.is_true()
	assert_bool(SoloController.unit_in_reserve(held)) \
		.override_failure_message("precondition: the guided deployment marks the held Ambush unit") \
		.is_true()
	facade.press_strip()   # "✓ Done — close the phase"
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()) \
		.override_failure_message("Done did not close the guided deployment") \
		.is_false()
	assert_bool(SoloController.unit_in_reserve(held)) \
		.override_failure_message("a placed Ambush unit kept the mark after Done; round 1 refuses it and round 2 asks for its arrival") \
		.is_false()
	assert_str(_log_text()).contains("Stalkers deploys normally — Ambush not used")


## The Start button during the guided deployment is the same close: the mark follows the table.
func test_solo_guided_start_button_releases_a_held_ambush_unit_placed_on_the_table() -> void:
	var pair := await _solo_guided_with_held_ambush()
	var held: GameUnit = pair[0]
	var facade = pair[1]
	assert_bool(await _drag_onto_table(held)) \
		.override_failure_message("precondition: the real drag of the held Ambush unit onto the table must land") \
		.is_true()
	assert_bool(SoloController.unit_in_reserve(held)) \
		.override_failure_message("precondition: the guided deployment marks the held Ambush unit") \
		.is_true()
	facade.press_start_game()   # the Start button during guided deployment
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()) \
		.override_failure_message("Start did not close the guided deployment") \
		.is_false()
	assert_bool(SoloController.unit_in_reserve(held)) \
		.override_failure_message("a placed Ambush unit kept the mark after Start; round 1 refuses it and round 2 asks for its arrival") \
		.is_false()
	assert_str(_log_text()).contains("Stalkers deploys normally — Ambush not used")


## Switching Rules automation off and on during play is not a start: a held squad placed on the table keeps
## its mark, writes no release line and is still offered in the next round (hot-seat).
func test_switching_automation_off_and_on_during_play_keeps_a_placed_held_squad_hotseat() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.main.opr_army_manager.current_round = 2
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	var held := _t.unit("gff", 1, "Stalkers", 1, 3, 0.0, 0.0, {}, ["Ambush"])
	held.unit_properties["ambush_reserve"] = true
	_t.lines.clear()
	assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.MANUAL, "Player 1")).is_true()
	assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.AUTOMATIC, "Player 1")).is_true()
	assert_bool(SoloController.unit_in_reserve(held)) \
		.override_failure_message("turning automation off and on released the held squad") \
		.is_true()
	assert_str(_log_text()).not_contains("Stalkers deploys normally")
	assert_bool(Reserve.held_of(_t.main, 1).has(held)) \
		.override_failure_message("the held squad is no longer offered in the next round") \
		.is_true()
	assert_bool(SoloController.may_arrive_this_round(held, 2)).is_true()
	_t.main.opr_army_manager.current_round = 3
	assert_bool(Reserve.ready_in_round(_t.main, 3, 1, "hotseat").has(held)) \
		.override_failure_message("the waiting squad is not in P1's round-3 arrival choice") \
		.is_true()


## The same during play online: the held guest squad keeps its mark, no release frame or line is sent,
## and the next round still offers it.
func test_switching_automation_off_and_on_during_play_keeps_a_placed_held_squad_online() -> void:
	await _room()
	_t.main.opr_army_manager.current_round = 2
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	var held := _t.unit("gff", 2, "Stalkers", 1, 3, 0.0, 0.0, {}, ["Ambush"])
	held.unit_properties["ambush_reserve"] = true
	_t.lines.clear()
	var since := _t.net.wire.size()
	assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.MANUAL, "P1")).is_true()
	assert_bool(_t.main.set_rules_automation(RulesAutomation.Level.AUTOMATIC, "P1")).is_true()
	var states := _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f.get("t", "")) == "rules_state")
	assert_int(states.size()).override_failure_message("the Automatic switch sent no room state to the guest").is_greater(0)
	_t.net.command_received.emit("rules_wish", {"on": true}, GUEST_PEER)
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.rules_automation)).is_equal(RulesAutomation.Level.AUTOMATIC)
	assert_bool(SoloController.unit_in_reserve(held)) \
		.override_failure_message("turning automation off and on online released the held guest squad") \
		.is_true()
	assert_str(_log_text()).not_contains("Stalkers deploys normally")
	assert_bool(_visibility_frame(held, false, since)) \
		.override_failure_message("a release frame went to the guest on an automation switch") \
		.is_false()
	assert_bool(Reserve.held_of(_t.main, 2).has(held)) \
		.override_failure_message("the held guest squad is no longer offered in the next round") \
		.is_true()
	assert_bool(SoloController.may_arrive_this_round(held, 2)).is_true()
	_t.main.opr_army_manager.current_round = 3
	assert_bool(Reserve.ready_in_round(_t.main, 3, 2, "online").has(held)) \
		.override_failure_message("the waiting guest squad is not in P2's round-3 arrival choice") \
		.is_true()


## Guest Re-Deployment misses no legal choice: the host's Ready marked the guest's Ambush squad on its tray;
## the guest places it, presses Ready, chooses "Redeploy a unit", moves that marked squad and presses Ready
## again. The on-table squad is a Re-Deployment candidate even though the guest's copy still carries the
## host's mark (the host releases it at the start), so the move is counted, logged once and sent to the host.
func test_guest_redeployment_counts_the_marked_on_table_squad(timeout := 120000) -> void:
	await _guest_room()
	_on_table(1, "Guard", -6.0)
	_t.unit("gff", 2, "Captain", 1, 3, 6.0, 0.0, {}, ["Re-Deployment"])
	var marked := _on_tray(2, "Raiders", ["Ambush"])
	marked.unit_properties["ambush_reserve"] = true   # the host pressed Ready while the squad stood on its tray
	assert_bool(await _drag_onto_table(marked, -3.0, 0.0)) \
		.override_failure_message("precondition: the guest's real drag of the marked squad onto the table must land") \
		.is_true()
	assert_bool(SoloController.unit_in_reserve(marked)) \
		.override_failure_message("precondition: the guest's copy still carries the host's Ambush mark") \
		.is_true()

	await _t.press_start()   # the guest's first Ready: the Re-Deployment card asks
	assert_int(_redeploy_asked).override_failure_message("the guest is offered Re-Deployment") \
		.is_greater(0)
	E2EBoot.place_unit_at(marked, Vector3(-3.0 * INCH, 0.0, 1.0 * INCH))   # moves just that squad
	_redeploy_answer = false   # pass any remaining turn of the side
	await _t.press_start()   # the guest's second Ready: the move is judged
	await E2EBoot.settle(get_tree(), 2)

	assert_int(_count("Re-Deployment: P2 removes Raiders and deploys it again")) \
		.override_failure_message("the guest's move of the marked on-table squad was not counted as Re-Deployment: %s" % _log_text()) \
		.is_equal(1)
	assert_bool(_t.net.wire.any(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "redeploy_step" \
			and int((f.get("p", {}) as Dictionary).get("pid", 0)) == 2 \
			and str((f.get("p", {}) as Dictionary).get("unit", "")) == marked.unit_id)) \
		.override_failure_message("the counted move never went to the host") \
		.is_true()


## An Ambush unit still on its tray under the same host mark is not offered for Re-Deployment: the side may
## choose to redeploy, then drag it onto the table before the second Ready, and still no move is counted.
func test_guest_redeployment_does_not_offer_a_marked_ambush_unit_still_on_the_tray(timeout := 120000) -> void:
	await _guest_room()
	_on_table(1, "Guard", -6.0)
	_t.unit("gff", 2, "Captain", 1, 3, 6.0, 0.0, {}, ["Re-Deployment"])
	var on_tray := _on_tray(2, "Lurker", ["Ambush"])
	on_tray.unit_properties["ambush_reserve"] = true   # the host's Ready marked it while it still stood on the tray
	assert_bool(SoloController.unit_in_reserve(on_tray)).is_true()

	await _t.press_start()   # the guest chooses "Redeploy a unit"
	assert_int(_redeploy_asked).override_failure_message("the guest is offered Re-Deployment") \
		.is_greater(0)
	assert_bool(await _drag_onto_table(on_tray, -3.0, 0.0)) \
		.override_failure_message("precondition: the marked unit's drag onto the table lands") \
		.is_true()
	_redeploy_answer = false   # pass any remaining turn of the side
	await _t.press_start()
	await E2EBoot.settle(get_tree(), 2)

	assert_int(_count("Re-Deployment: P2 removes Lurker")) \
		.override_failure_message("an Ambush unit still on the tray was offered for Re-Deployment: %s" % _log_text()) \
		.is_equal(0)
	assert_int(_count("Re-Deployment: P2 passes")).is_equal(1)


## After the guest's Re-Deployment the host's start releases the mark exactly once (one visibility frame,
## one log line) and the squad already on the table is not offered again as a round-1 arriving reserve.
func test_host_start_after_guest_redeployment_releases_the_mark_once(timeout := 120000) -> void:
	await _room()
	_on_table(1, "Guard", -6.0)
	_t.unit("gff", 2, "Captain", 1, 3, 6.0, 0.0, {}, ["Re-Deployment"])
	var marked := _on_tray(2, "Raiders", ["Ambush"])
	await _t.press_start()   # the host's first Ready marks the guest's off-table Ambush squad
	assert_bool(SoloController.unit_in_reserve(marked)) \
		.override_failure_message("precondition: the host's Ready marked the guest's Ambush squad") \
		.is_true()
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_true()

	assert_bool(await _drag_onto_table(marked, -3.0, 0.0)) \
		.override_failure_message("precondition: the guest's drag of the marked squad onto the table lands") \
		.is_true()
	assert_bool(SoloController.unit_in_reserve(marked)).is_true()
	var moved_to: Vector3 = (marked.models[0] as ModelInstance).node.global_position

	# The guest's Re-Deployment answer reaches the host: one unit moved, then the side's remaining turn passes.
	Setup.remote_answer(_t.main, {"pid": 2, "unit": marked.unit_id}, GUEST_PEER)
	Setup.remote_answer(_t.main, {"pid": 2, "unit": ""}, GUEST_PEER)
	assert_int(_count("Re-Deployment: P2 removes Raiders and deploys it again")).is_equal(1)

	var since := _t.net.wire.size()
	await _t.press_start()   # the host's Ready: the gate releases the mark on the placed squad
	_guest_ready()           # both ready: battle start runs its own release pass
	await _until(func() -> bool: return not _t.main.opr_army_manager.is_deployment_phase())
	await E2EBoot.settle(get_tree(), 2)

	assert_int(_count("Raiders deploys normally — Ambush not used")) \
		.override_failure_message("the battle start did not release the mark exactly once: %s" % _log_text()) \
		.is_equal(1)
	assert_int(_visibility_count(marked, false, since)) \
		.override_failure_message("the release visibility frame did not go over the wire exactly once") \
		.is_equal(1)
	assert_bool(SoloController.unit_in_reserve(marked)).is_false()
	assert_bool(Reserve.held_of(_t.main, 2).has(marked)) \
		.override_failure_message("the placed squad was offered again as a round-1 arriving reserve") \
		.is_false()
	assert_bool(Reserve.in_arrival_pool(_t.main, marked)).is_false()
	assert_float(((marked.models[0] as ModelInstance).node.global_position - moved_to).length()) \
		.override_failure_message("the placed squad was placed a second time as an arriving reserve") \
		.is_less(0.001)


## Keep each model's present spot as its import spot, so a real Sort Table returns the unit there.
func _home_at_import(gu: GameUnit) -> void:
	for m in gu.models:
		var mi := m as ModelInstance
		mi.import_position = mi.node.global_position


## The host's real Sort Table message arrives at this guest table; the glides land at home.
func _host_sorts() -> void:
	_t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": "sync_sort_table", "a": [0, true, 0]}, _t.net.table_number.stamp()))
	await _t.runner.simulate_frames(4)
	_t.main.object_manager.end_glides()


func _open_redeploy_cards() -> int:
	return _t.main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and (c as PromptCard).title == "Re-Deployment" \
			and (c as PromptCard).visible and not c.is_queued_for_deletion()).size()


func _redeploy_steps(from := 0, pid := 0, unit: Variant = null) -> int:
	var n := 0
	for frame: Dictionary in _t.net.wire.slice(from):
		if str(frame.get("t", "")) != "redeploy_step":
			continue
		var p: Dictionary = frame.get("p", {})
		if pid > 0 and int(p.get("pid", 0)) != pid:
			continue
		if unit != null and str(p.get("unit", "")) != str(unit):
			continue
		n += 1
	return n


## Guest room with the host's Guard, the guest's Captain (Re-Deployment) and marked Raiders both on the table;
## the guest's units return to their trays on a sort. Returns [Captain, Raiders].
func _guest_redeploy_pair() -> Array:
	await _guest_room()
	var guard := _on_table(1, "Guard", -6.0)
	_home_at_import(guard)
	var captain := _t.unit("gff", 2, "Captain", 1, 3, 60.0, 0.0, {}, ["Re-Deployment"])
	_home_at_import(captain)
	var raiders := _on_tray(2, "Raiders", ["Ambush"])
	_home_at_import(raiders)
	raiders.unit_properties["ambush_reserve"] = true
	assert_bool(await _drag_onto_table(captain, 6.0, 0.0)) \
		.override_failure_message("precondition: the guest places Captain").is_true()
	assert_bool(await _drag_onto_table(raiders, -3.0, 0.0)) \
		.override_failure_message("precondition: the guest places the marked Raiders").is_true()
	return [captain, raiders]


## Reader-2 finding 1: the guest accepted Re-Deployment, the host sorted, and Captain and Raiders were placed
## anew over 1 cm from their pre-sort spots. No stale comparison refuses two moves: the card comes again and
## one unit may be moved.
func test_a_sort_after_an_accepted_redeployment_asks_again_and_counts_one_new_move(timeout := 120000) -> void:
	var pair: Array = await _guest_redeploy_pair()
	var captain: GameUnit = pair[0]
	var raiders: GameUnit = pair[1]
	await _t.press_start()   # the guest chooses "Redeploy a unit"
	assert_int(_redeploy_asked).override_failure_message("the guest is offered Re-Deployment").is_equal(1)

	await _host_sorts()
	assert_bool(await _drag_onto_table(captain, 7.0, 0.0)) \
		.override_failure_message("precondition: Captain is placed anew after the sort").is_true()
	assert_bool(await _drag_onto_table(raiders, -1.5, 0.0)) \
		.override_failure_message("precondition: Raiders are placed anew after the sort").is_true()
	var since := _t.net.wire.size()
	await _t.press_start()   # Ready: the old comparison saw two moves and refused

	assert_int(_redeploy_asked).override_failure_message("the card did not come again after the sort: %s" % Setup.last_toast(_t.main)).is_equal(2)
	assert_int(_redeploy_steps(since)).override_failure_message("a fresh placement from the tray sent a Re-Deployment answer").is_equal(0)
	assert_int(_count("Re-Deployment: P2 removes")).override_failure_message("a fresh placement was counted as a move: %s" % _log_text()).is_equal(0)
	assert_bool(Setup.last_toast(_t.main).contains("move ONE unit")) \
		.override_failure_message("the guest was refused after the sort: %s" % Setup.last_toast(_t.main)).is_false()

	E2EBoot.place_unit_at(captain, Vector3(7.0 * INCH, 0.0, 1.0 * INCH))   # one unit may be moved
	await _t.press_start()
	assert_int(_count("Re-Deployment: P2 removes Captain and deploys it again")) \
		.override_failure_message("one unit could not be moved after the card came again: %s" % _log_text()).is_equal(1)
	assert_int(_redeploy_steps(0, 2, captain.unit_id)).override_failure_message("the counted move never went to the host").is_equal(1)


## Reader-2 finding 2: the host sorts while the guest's Re-Deployment card is open. The card closes without a
## Pass; nothing is sent, the turn stays open at both tables and Ready asks the same side again.
func test_a_sort_while_the_redeployment_card_is_open_sends_no_pass(timeout := 120000) -> void:
	var pair: Array = await _guest_redeploy_pair()
	var captain: GameUnit = pair[0]
	var raiders: GameUnit = pair[1]
	_hold_redeploy = true
	await _t.press_start()   # the card stays open, unanswered
	assert_int(_open_redeploy_cards()).override_failure_message("fixture: the Re-Deployment card is open").is_equal(1)
	assert_int(_redeploy_asked).is_equal(1)

	var since := _t.net.wire.size()
	await _host_sorts()
	assert_int(_open_redeploy_cards()).override_failure_message("the sort did not close the open card").is_equal(0)
	assert_int(_count("Re-Deployment: P2 passes")).override_failure_message("the sort closed the card as a Pass: %s" % _log_text()).is_equal(0)
	assert_int(_redeploy_steps(since, 2, "")).override_failure_message("a Pass went to the host for a card the sort closed").is_equal(0)

	assert_bool(await _drag_onto_table(captain, 7.0, 0.0)) \
		.override_failure_message("precondition: Captain is placed anew after the sort").is_true()
	assert_bool(await _drag_onto_table(raiders, -1.5, 0.0)) \
		.override_failure_message("precondition: Raiders are placed anew after the sort").is_true()
	_hold_redeploy = false
	_redeploy_answer = true
	await _t.press_start()
	assert_int(_redeploy_asked).override_failure_message("the turn was lost on the sort; the side was not asked again: %s" % Setup.last_toast(_t.main)).is_equal(2)
	assert_int(_redeploy_steps(since, 2, "")).override_failure_message("a Pass went over the wire").is_equal(0)


## An answer given before the sort still stands: the side has one turn left, and the unit it already deployed
## again is refused a second time.
func test_an_answer_given_before_a_sort_still_stands(timeout := 120000) -> void:
	var pair: Array = await _guest_redeploy_pair()
	var captain: GameUnit = pair[0]
	var raiders: GameUnit = pair[1]
	await _t.press_start()   # the guest chooses "Redeploy a unit"
	assert_int(_redeploy_asked).is_equal(1)
	E2EBoot.place_unit_at(captain, Vector3(6.0 * INCH, 0.0, 1.0 * INCH))
	_hold_redeploy = true
	await _t.press_start()   # Captain's answer is given; the remaining card waits open
	assert_int(_count("Re-Deployment: P2 removes Captain and deploys it again")).is_equal(1)
	assert_int(_redeploy_steps(0, 2, captain.unit_id)).is_equal(1)
	assert_int(_open_redeploy_cards()).is_equal(1)

	await _host_sorts()
	assert_int(_count("Re-Deployment: P2 passes")).override_failure_message("the sort closed the remaining card as a Pass").is_equal(0)
	assert_bool(await _drag_onto_table(captain, 7.0, 0.0)) \
		.override_failure_message("precondition: Captain is placed anew after the sort").is_true()
	assert_bool(await _drag_onto_table(raiders, -1.5, 0.0)) \
		.override_failure_message("precondition: Raiders are placed anew after the sort").is_true()
	_hold_redeploy = false
	_redeploy_answer = true
	await _t.press_start()   # one turn remains: the card asks again
	assert_int(_redeploy_asked).override_failure_message("the answer given before the sort was lost; the side was not asked for its remaining turn").is_equal(3)

	E2EBoot.place_unit_at(captain, Vector3(7.0 * INCH, 0.0, 1.0 * INCH))   # Captain was already deployed again
	await _t.press_start()
	assert_int(_count("Re-Deployment: P2 removes Captain and deploys it again")) \
		.override_failure_message("a unit already deployed again was counted a second time: %s" % _log_text()).is_equal(1)
	assert_int(_redeploy_steps(0, 2, captain.unit_id)) \
		.override_failure_message("a second answer for Captain went to the host").is_equal(1)
	assert_bool(Setup.last_toast(_t.main).contains("move ONE unit")) \
		.override_failure_message("the unit already deployed again was not refused: %s" % Setup.last_toast(_t.main)).is_true()


## A solo guided deployment with no NACHTMAHR units left and one held Ambush unit on the player's tray,
## waiting at the real Done/Start strip. Returns [held unit, RollOff facade].
func _solo_guided_with_held_ambush() -> Array:
	_t = await SkirmishTable.boot(self, "S")
	SoloHarness.instant(_t.main, false)   # the Done/Start gate is the human deployment path
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var held := _on_tray(1, "Stalkers", ["Ambush"])
	var facade := RollOff.new(_t.main)
	facade.set_solo_fsm({"phase": "side", "winner_is_ai": false, "human_turn": false,
		"human_out": false, "objectives": [], "blocked_normal": Callable(), "blocked_flying": Callable(),
		"seed": 5, "w": 1.8288, "d": 1.2192, "human_placed": {}, "outcome": []})
	await facade.begin_side(false)
	assert_bool(SoloController.unit_in_reserve(held)) \
		.override_failure_message("precondition: the guided deployment side pick holds the Ambush unit") \
		.is_true()
	assert_str(facade.strip_button().text).is_equal("✓ Done — close the phase")
	return [held, facade]

