extends GdUnitTestSuite
## RULES_AUTOMATION_PLAN step 0.1a — the owner-roll seam ("jeder selbst", maintainer 04.09.): a roll
## that belongs to a unit is rolled on its OWNER's tray. main._owner_roll(unit, count, target,
## roll_kind, purpose, ask) has three branches, pinned here over the real main.tscn:
##   1. local owner (solo / our own slot / an AI unit)  -> the local tray, nothing on the wire;
##   2. another human's unit                           -> `request_roll` to that peer, the faces come
##                                                        back as `roll_result`, waiting + rolled lines;
##   3. vacant seat, or no answer within the timeout   -> a visible auto-roll "(owner absent — auto-rolled)".
## The network side is a test double of NetworkManager (a real session would need a relay): it reports
## an active session with this client on slot 1 and records every send_command instead of sending it.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const OwnerResendHarness := preload("res://test/support/owner_resend_harness.gd")
const LeaveSessionHarness := preload("res://test/support/leave_session_harness.gd")
const GUEST_PEER := 42

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: Node
var _rejoin: RefCounted
var _seam_result: Array = []
var _seam_done := false


func before_test() -> void:
	# A named host, as on a machine with a saved player name: opening a room registers it on every such machine.
	ProjectSettings.set_setting("niemandsland/player_name", "Ada")
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	_rejoin = OwnerResendHarness.new(_main)
	await _runner.simulate_frames(4)
	SoloHarness.instant(_main)   # instant tray faces (the headless sweep path), same faces contract
	_real_net = _main.network_manager
	_seam_done = false   # one suite object serves all cases
	_seam_result = []


func after_test() -> void:
	ProjectSettings.set_setting("niemandsland/player_name", "")
	if _main != null:
		_main.network_manager = _real_net
	if _net != null:
		_net.free()
		_net = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _fake_session(peer_to_slot: Dictionary, names: Dictionary) -> void:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\nvar active: bool = true\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn active\n" \
		+ "var my_slot: int = 1\n" \
		+ "func get_my_player_slot() -> int:\n\treturn my_slot\n" \
		+ "func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:\n" \
		+ "\tsent.append([type, payload, target_peer])\n\treturn true\n" \
		+ "var told: Array = []\n" \
		+ "func broadcast_log_event(_category: int, text: String, _ai: bool = false, _detail: String = \"\") -> void:\n" \
		+ "\ttold.append(text)\n" \
		+ "func push_roster_to_peer(_peer_id: int) -> void:\n\tpass\n" \
		+ "func seed_host_identity() -> void:\n\tpass\n" \
		+ "func push_slot_table_to_peer(_peer_id: int) -> void:\n\tpass\n" \
		+ "func push_busy_state_to_peer(_peer_id: int) -> void:\n\tpass\n" \
		+ "func sync_rulers_to_peer(_peer_id: int) -> void:\n\tpass\n" \
		# The real two ask the scene tree's `multiplayer`, which an off-tree double does not have (null).
		+ "func set_host_name(player_name: String) -> void:\n\tplayer_names[1] = player_name\n" \
		+ "func broadcast_player_name(_player_name: String) -> void:\n\tpass\n"
	assert_int(src.reload()).is_equal(OK)
	_net = src.new()
	_net.peer_to_slot = peer_to_slot
	_net.player_names = names
	_main.network_manager = _net


## The roll requests on the double's wire (every tray roll ALSO mirrors itself to the peers through
## send_command, so the raw count is not the request count).
func _requests() -> Array:
	var out: Array = []
	for s in _net.sent:
		if str((s as Array)[0]) == "request_roll":
			out.append(s)
	return out


## The owner's answers on the double's wire (#1882 part 2: a replay must not roll again).
func _results() -> Array:
	var out: Array = []
	for s in _net.sent:
		if str((s as Array)[0]) == "roll_result":
			out.append(s)
	return out


## Visible cards whose title mentions `needle` (the save prompt names the defending seat).
func _cards(needle: String) -> Array:
	var out: Array = []
	for node in _main.find_children("*", "PromptCard", true, false):
		if (node as PromptCard).visible and str((node as PromptCard).title).to_lower().contains(needle):
			out.append(node)
	return out


## The tray's visible purpose line (community #170) — it stays up while the dice lie there.
func _purpose_shown() -> String:
	return str(_main.roll_purpose_label.text) if _main.roll_purpose_label != null else ""


func _end_session() -> void:
	_main.network_manager = _real_net
	_net.free()
	_net = null


func _unit(pid: int, unit_name: String) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [Vector3.ZERO])
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _run_seam(u: GameUnit) -> void:
	_seam_result = await _main._owner_roll(u, 2, 4, "morale", "Morale test: Raiders (4+)", {"what": "morale test"})
	_seam_done = true


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


func _seam_exists() -> bool:
	return _main.has_method("_owner_roll")


func test_a_local_owner_rolls_on_the_local_tray(timeout := 120000) -> void:
	assert_bool(_seam_exists()).override_failure_message("0.1a — main has no _owner_roll seam").is_true()
	if not _seam_exists():
		return
	var faces: Array = await _main._owner_roll(_unit(1, "Rifles"), 3, 4, "morale", "Morale test: Rifles (4+)")
	assert_int(faces.size()).override_failure_message("solo: the local tray rolls the 3 dice").is_equal(3)


func test_another_humans_unit_is_rolled_by_its_owner(timeout := 120000) -> void:
	assert_bool(_seam_exists()).override_failure_message("0.1a — main has no _owner_roll seam").is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	var raiders := _unit(2, "Raiders")
	_run_seam(raiders)   # suspends on the reply wait
	await _runner.simulate_frames(2)
	assert_int(_requests().size()).override_failure_message("exactly one request to the owner").is_equal(1)
	var sent: Array = _requests()[0]
	assert_str(str(sent[0])).is_equal("request_roll")
	assert_int(int(sent[2])).override_failure_message("addressed to the owner's peer").is_equal(GUEST_PEER)
	var rq: Dictionary = sent[1]
	assert_str(str(rq["unit"])).is_equal(raiders.unit_id)
	assert_str(str(rq["kind"])).is_equal("morale")
	assert_int(int(rq["count"])).is_equal(2)
	assert_int(int(rq["target"])).is_equal(4)
	assert_bool(_seam_done).override_failure_message("the resolver must WAIT for the owner's faces").is_false()
	_main._on_network_command("roll_result", {"req": int(rq["req"]), "rs": str(rq.get("rs", "")), "occ": OwnerRequests.ActivationJournal.occurrence_of(rq), "faces": [6, 1]}, GUEST_PEER)
	for _i in 20:
		if _seam_done:
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(_seam_done).is_true()
	assert_array(_seam_result).override_failure_message("the owner's faces, not a local roll").is_equal([6, 1])
	assert_str(_log_text()).contains("Waiting for Guest — morale test")
	assert_str(_log_text()).contains("Guest rolled their morale test")
	_end_session()


## An answer ends the wait only when it comes from the seat that was asked and names this question: this table's session, its
## number, its occurrence. A third player's answer, one to an earlier table of the asker and one to another occurrence do
## nothing, and the owner's own answer still counts after them.
func test_an_answer_counts_only_from_who_was_asked(timeout := 120000) -> void:
	assert_bool((_main.get_script() as Script).get_rpc_config().has("_rpc_roll_result")) \
		.override_failure_message("another program can end the wait past the check").is_false()
	_fake_session({1: 1, GUEST_PEER: 2, OTHER_PEER: 3}, {GUEST_PEER: "Guest"})
	_run_seam(_unit(2, "Raiders"))
	await _runner.simulate_frames(2)
	var rq: Dictionary = (_requests()[0] as Array)[1]
	var right := {"req": int(rq["req"]), "rs": str(rq["rs"]), "occ": "", "faces": [6, 1]}
	for wrong: Array in [["another player", {}, OTHER_PEER], ["another table", {"rs": "older"}, GUEST_PEER],
			["another occurrence", {"occ": "feat:protection:dangerous:b#2"}, GUEST_PEER], ["no seat", {}, 99]]:
		_rejoin.route("roll_result", {"faces": [1, 1]}.merged(wrong[1]).merged(right), wrong[2])
		await get_tree().create_timer(0.25).timeout
		assert_bool(_seam_done).override_failure_message("the answer of %s ended the wait" % wrong[0]).is_false()
	_rejoin.route("roll_result", right, GUEST_PEER)
	for _i in 20:
		if _seam_done:
			break
		await get_tree().create_timer(0.1).timeout
	assert_array(_seam_result).is_equal([6, 1])
	_end_session()


## What the owner's table sends back names the question as it was asked, the first time and when it is asked again.
func test_the_answer_carries_the_question_it_belongs_to(timeout := 120000) -> void:
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	SoloHarness.instant(_main, false)   # with the card, as a player sees it
	var rq := _choice_request(77, "game", _unit(1, "Ghost"), "feat:protection:dangerous:b#2")
	_rejoin.owner_receives(rq, GUEST_PEER)
	for _i in 6:
		if not _cards("protection feat").is_empty():
			break
		await get_tree().process_frame
	(_cards("protection feat")[0] as PromptCard).resolve(true)
	for _i in 30:
		if not _results().is_empty():
			break
		await get_tree().create_timer(0.1).timeout
	_rejoin.owner_receives(rq, GUEST_PEER)
	assert_array(_results().map(func(r: Array) -> Dictionary: return r[1])).is_equal([
		{"req": 77, "rs": "game", "occ": "feat:protection:dangerous:b#2", "faces": ["use"]},
		{"req": 77, "rs": "game", "occ": "feat:protection:dangerous:b#2", "faces": ["use"]}])
	_end_session()


func test_a_vacant_seat_is_auto_rolled_visibly(timeout := 120000) -> void:
	assert_bool(_seam_exists()).override_failure_message("0.1a — main has no _owner_roll seam").is_true()
	if not _seam_exists():
		return
	# Slot 2 is a human seat (not designated for NACHTMAHR) with nobody on it: no peer to ask.
	_fake_session({1: 1}, {})
	_main.solo_ai_slots = {}
	var faces: Array = await _main._owner_roll(_unit(2, "Raiders"), 2, 4, "morale", "Morale test: Raiders (4+)",
		{"what": "morale test"})
	assert_int(faces.size()).is_equal(2)
	assert_int(_requests().size()).override_failure_message("nobody to ask — no request on the wire").is_equal(0)
	assert_str(_purpose_shown()).contains("(owner absent — auto-rolled)")
	assert_str(_log_text()).contains("Waiting for player 2 — morale test")
	_end_session()


func test_an_owner_who_never_answers_is_auto_rolled_after_the_timeout(timeout := 120000) -> void:
	assert_bool(_seam_exists()).override_failure_message("0.1a — main has no _owner_roll seam").is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	_main._owner_roll_timeout_s = 0.3   # the 120 s bound, shortened for the test
	var faces: Array = await _main._owner_roll(_unit(2, "Raiders"), 2, 4, "morale", "Morale test: Raiders (4+)",
		{"what": "morale test"})
	assert_int(faces.size()).is_equal(2)
	assert_int(_requests().size()).override_failure_message("the owner WAS asked first").is_equal(1)
	assert_str(_purpose_shown()).contains("(owner absent — auto-rolled)")
	assert_str(_log_text()).not_contains("Guest rolled their morale test")
	_end_session()


## #1867: a pending owner request must end as soon as the owner's link is gone, instead of
## waiting out the 120 s bound in silence (maintainer test 5: the prompt stayed, no roll came).
var _req_result: Dictionary = {}
var _req_done := false


func _run_request(peer: int) -> void:
	_req_result = await _main._owner_request(peer, {"unit": "u1", "kind": "morale", "count": 1,
		"target": 4, "purpose": "morale test"})
	_req_done = true


func _started_request(peer: int) -> int:
	_main._owner_roll_timeout_s = 3.0   # the 120 s bound, shortened; the release must beat it
	_req_result = {}
	_req_done = false
	_run_request(peer)
	for _i in 4:
		await get_tree().process_frame
	var reqs: Array = _main._solo_remote_save_waiters.keys()
	assert_int(reqs.size()).override_failure_message("the request is pending").is_equal(1)
	return int(reqs[0])


func _wait_for_request(seconds: float = 0.5) -> void:
	for _i in int(seconds / 0.1):
		if _req_done:
			return
		await get_tree().create_timer(0.1).timeout


## Never leave the request coroutine running after the scene is gone (RED runs wait it out).
func _drain() -> void:
	await _wait_for_request(3.2)


func test_a_pending_request_ends_when_the_owner_leaves(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	var req := await _started_request(GUEST_PEER)
	_end_session()   # real net: _on_player_left needs a tree-bound MultiplayerAPI
	_main._on_player_left(GUEST_PEER)
	await _wait_for_request(0.5)
	assert_bool(_req_done).override_failure_message("released without waiting for the 3 s timeout").is_true()
	assert_bool(bool((_req_result).get("done", true))).is_false()
	assert_bool(_main._solo_remote_save_waiters.has(req)).is_false()
	_main._rpc_roll_result(req, [6])   # a late result for a released request is ignored
	await get_tree().process_frame
	assert_bool(_main._solo_remote_save_waiters.has(req)).is_false()
	assert_bool(bool((_req_result).get("done", true))).is_false()
	await _drain()


func test_a_failed_reconnect_releases_every_pending_request(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	var req := await _started_request(GUEST_PEER)
	_end_session()
	_main._on_relay_reconnect_failed("timed out")
	await _wait_for_request(0.5)
	assert_bool(_req_done).override_failure_message("released on a failed rejoin").is_true()
	assert_bool(_main._solo_remote_save_waiters.has(req)).is_false()
	assert_bool(bool((_req_result).get("done", true))).is_false()
	await _drain()


## #1882: every reused-id rejoin is reported as peer_disconnected + peer_connected in the SAME frame
## (relay_multiplayer_peer.gd _emit_peer_connected). A pending owner request must survive that flush
## and still take the returning owner's real answer; only a peer that stays away is a leave.
var _flush_result: Dictionary = {}
var _flush_done := false


func _run_flush_request(peer: int) -> void:
	_flush_result = await _main._owner_request(peer, {"unit": "u1", "kind": "morale", "count": 1,
		"target": 4, "purpose": "morale test"})
	_flush_done = true


func test_a_rejoin_flush_keeps_the_pending_request_and_takes_the_answer(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	_main._owner_roll_timeout_s = 5.0
	_run_flush_request(GUEST_PEER)
	for _i in 4:
		await get_tree().process_frame
	var reqs: Array = _main._solo_remote_save_waiters.keys()
	assert_int(reqs.size()).override_failure_message("the request is pending").is_equal(1)
	var req := int(reqs[0])
	# The flush: the relay re-adds the SAME id in the same frame (network_manager.connected_peers),
	# only the disconnect half reaches _on_player_left. The real manager is needed (its own
	# handlers walk the tree); no session runs, so setting the list is inert.
	_end_session()
	_main.network_manager.connected_peers = Array([GUEST_PEER], TYPE_INT, "", null)
	_main._on_player_left(GUEST_PEER)
	for _i in 5:
		await get_tree().process_frame
	assert_bool(_flush_done).override_failure_message(
		"a rejoin flush released the request (the returning owner never got to answer)").is_false()
	assert_bool(_main._solo_remote_save_waiters.has(req)).override_failure_message(
		"the waiter is gone").is_true()
	_main.network_manager.connected_peers.clear()
	_main._rpc_roll_result(req, [6, 3, 1])
	for _i in 20:
		if _flush_done:
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(_flush_done).is_true()
	assert_array(_flush_result.get("faces", [])).override_failure_message(
		"the returning owner's real faces").is_equal([6, 3, 1])
	assert_bool(bool(_flush_result.get("done", false))).is_true()


## #1882, second half: the next owner roll can land between the flush and the re-handshake, when the
## returning peer is connected but has no slot yet (_solo_peer_for_slot -> 0). A SEATED player must
## not be auto-rolled in that window; the roll waits for the slot, then asks the owner.
var _window_faces: Array = []
var _window_done := false


func _run_window_roll(unit: GameUnit) -> void:
	_window_faces = await _main._owner_roll(unit, 2, 4, "morale", "Morale test: Raiders (4+)",
		{"what": "morale test"})
	_window_done = true


func test_a_roll_in_the_rejoin_window_waits_for_the_returning_owner(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	# The guest is back (connected) but not re-slotted yet: exactly the re-handshake window.
	_fake_session({1: 1}, {GUEST_PEER: "Guest"})
	_main._owner_roll_timeout_s = 5.0
	_net.connected_peers = Array([GUEST_PEER], TYPE_INT, "", null)
	var raiders := _unit(2, "Raiders")
	_run_window_roll(raiders)
	for _i in 8:
		await get_tree().process_frame
	assert_bool(_window_done).override_failure_message(
		"the seated owner was auto-rolled during the re-handshake").is_false()
	assert_str(_purpose_shown()).not_contains("(owner absent — auto-rolled)")
	assert_int(_requests().size()).override_failure_message("nobody asked yet").is_equal(0)
	# The re-handshake lands: slot 2 is bound again -> the request goes to the owner.
	_net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	for _i in 30:
		if _requests().size() > 0:
			break
		await get_tree().create_timer(0.1).timeout
	assert_int(_requests().size()).override_failure_message("the returning owner was asked").is_equal(1)
	if _requests().is_empty():
		_end_session()
		return
	var rq: Dictionary = _requests()[0][1]
	_main._on_network_command("roll_result", {"req": int(rq["req"]), "rs": str(rq.get("rs", "")), "occ": OwnerRequests.ActivationJournal.occurrence_of(rq), "faces": [5, 2]}, GUEST_PEER)
	for _i in 30:
		if _window_done:
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(_window_done).is_true()
	assert_array(_window_faces).override_failure_message("the owner's faces").is_equal([5, 2])
	_end_session()


## #1882 part 2: the relay drops an answer whose target socket is gone (the host's own outage).
## After the rejoin the host re-sends the SAME request id; the owner must replay the stored faces
## at once — no second card, no new roll.
func _save_request(req: int, unit: GameUnit) -> Dictionary:
	return {"req": req, "unit": unit.unit_id, "kind": "defense", "count": 2, "target": 4,
		"purpose": "Defense save", "ask": {"weapon": "Rifles", "striker": "Raiders",
		"defense": 4, "ap": 0}}


func test_a_replayed_request_replays_the_stored_answer(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Host"})
	SoloHarness.auto_saves(_main)
	var unit := _unit(1, "Rifles")
	var rq := _save_request(77, unit)
	_main._rpc_request_roll(rq, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	var first := _results()
	assert_int(first.size()).override_failure_message("the first answer is on the wire").is_equal(1)
	if first.is_empty():
		_end_session()
		return
	var faces: Array = (first[0] as Array)[1].get("faces", [])
	var dice_before: int = _main._dice_log_vbox.get_child_count()
	_main._rpc_request_roll(rq, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	var again := _results()
	assert_int(again.size()).override_failure_message(
		"the re-sent request must be answered from the stored result").is_equal(2)
	if again.size() > 1:
		assert_array((again[1] as Array)[1].get("faces", [])).override_failure_message(
			"the SAME faces, not a new roll").is_equal(faces)
	assert_int(_main._dice_log_vbox.get_child_count()).override_failure_message(
		"a replay must not roll again").is_equal(dice_before)
	_end_session()


## #1882 part 2 fix round: the bare request id is NOT unique across host sessions - a restarted
## host starts counting at 1 again. The owner keys its cache by the resolver's session token too, so
## an old session's dice are never replayed into a new game.
func test_a_new_host_session_with_a_reused_id_rolls_fresh(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Host"})
	SoloHarness.auto_saves(_main)
	var unit := _unit(1, "Rifles")
	var old_rq := _save_request(77, unit)
	old_rq["rs"] = "a"
	_main._rpc_request_roll(old_rq, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	var first := _results()
	assert_int(first.size()).override_failure_message("the first session's answer").is_equal(1)
	var dice_before: int = _main._dice_log_vbox.get_child_count()
	var new_rq := _save_request(77, unit)
	new_rq["rs"] = "b"
	_main._rpc_request_roll(new_rq, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_results().size()).override_failure_message(
		"a new host session's request must be answered").is_equal(2)
	assert_int(_main._dice_log_vbox.get_child_count()).override_failure_message(
		"a new session must ROLL again, not replay the old session's dice").is_greater(dice_before)
	_end_session()


## A duplicate that arrives WHILE the first card is still open must not open a second card.
func test_a_duplicate_request_keeps_one_open_card(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Host"})
	SoloHarness.auto_saves(_main, false)
	var rq := _save_request(88, _unit(1, "Rifles"))
	_main._rpc_request_roll(rq, GUEST_PEER)
	for _i in 4:
		await get_tree().process_frame
	assert_int(_cards("incoming fire").size()).override_failure_message(
		"the first card is open").is_equal(1)
	_main._rpc_request_roll(rq, GUEST_PEER)
	for _i in 4:
		await get_tree().process_frame
	assert_int(_cards("incoming fire").size()).override_failure_message(
		"a duplicate opened a second card").is_equal(1)
	var card: PromptCard = _cards("incoming fire")[0]
	card.resolve(true)
	for _i in 30:
		if not _results().is_empty():
			break
		await get_tree().create_timer(0.1).timeout
	assert_int(_results().size()).override_failure_message(
		"the first request still answers exactly once").is_equal(1)
	_end_session()


## #1887 part (1): after the host's rejoin the foe's peer is back but not re-slotted yet
## (connected, no seat in peer_to_slot). The interference question must wait through that window
## instead of declaring the SEATED guest's seat empty - same wait `_owner_roll` has had since #1882.
var _interf_result := -1
var _interf_done := false


## The core's interference choice, asked of its owner: the count of tokens the owner spends ("0"/"1"/"2").
func _run_interference(witch: GameUnit) -> void:
	_interf_result = int(await _main._owner_choice(witch, "interference:0:caster:2", ["0", "1", "2"], "Test Hex"))
	_interf_done = true


## Geometry for the caster auras: a solo controller plus a Caster(1) on the foe slot within reach.
func _seed_interference_foe() -> GameUnit:
	SoloHarness.start(_main, [3])
	var foe_caster := E2EBoot.make_unit(_main, 2, "Foe Witch", [Vector3(0.05, 0.0, 0.0)])
	foe_caster.unit_properties["special_rules"] = ["Caster(1)"]
	foe_caster.initialize_caster_points()
	_main.opr_army_manager.game_units[foe_caster.unit_id] = foe_caster
	return foe_caster


func test_control_an_empty_seat_still_logs_empty(timeout := 120000) -> void:
	_fake_session({1: 1}, {})
	var witch := _seed_interference_foe()
	var spent: int = int(await _main._owner_choice(witch, "interference:0:caster:2", ["0", "1", "2"], "Test Hex"))
	assert_int(spent).override_failure_message("an empty seat spends nothing").is_equal(0)
	assert_str(_log_text()).override_failure_message(
		"nobody is reconnecting - the seat is empty at once").contains("seat is empty")
	assert_int(_requests().size()).override_failure_message("no request to a vacant seat").is_equal(0)
	_end_session()


func test_interference_waits_for_a_returning_owner(timeout := 120000) -> void:
	# The guest is back (connected) but not re-slotted yet: exactly the re-handshake window.
	_fake_session({1: 1}, {GUEST_PEER: "Guest"})
	_main._owner_roll_timeout_s = 5.0
	_net.connected_peers = Array([GUEST_PEER], TYPE_INT, "", null)
	var witch := _seed_interference_foe()
	_run_interference(witch)
	for _i in 8:
		await get_tree().process_frame
	assert_bool(_interf_done).override_failure_message(
		"the seated guest was called an empty seat during the re-handshake").is_false()
	assert_str(_log_text()).override_failure_message(
		"a returning owner is not an empty seat").not_contains("seat is empty")
	assert_int(_requests().size()).override_failure_message("nobody asked yet").is_equal(0)
	# The re-handshake lands: slot 2 is bound again -> the question goes to the owner.
	_net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	for _i in 40:
		if _requests().size() > 0:
			break
		await get_tree().create_timer(0.1).timeout
	assert_int(_requests().size()).override_failure_message("the returning owner was asked").is_equal(1)
	if _requests().is_empty():
		_end_session()
		return
	var sent: Array = _requests()[0]
	assert_int(int(sent[2])).override_failure_message("addressed to the owner's peer").is_equal(GUEST_PEER)
	var rq: Dictionary = sent[1]
	assert_str(str(rq["kind"])).is_equal("choice")
	assert_str(str((rq["ask"] as Dictionary)["choice"]["id"])).starts_with("interference:")
	_main._on_network_command("roll_result", {"req": int(rq["req"]), "rs": str(rq.get("rs", "")), "occ": OwnerRequests.ActivationJournal.occurrence_of(rq), "faces": ["1"]}, GUEST_PEER)
	for _i in 40:
		if _interf_done:
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(_interf_done).is_true()
	assert_int(_interf_result).override_failure_message("the owner's one token").is_equal(1)
	assert_str(_log_text()).override_failure_message(
		"a returning owner is not an empty seat").not_contains("seat is empty")
	_end_session()


## #1882 part 2: a pending owner request is sent again when its owner rejoins. `resend()` had no
## test — a bare `return` at its top kept every suite green. These cases drive the real rejoin path
## (main._on_peer_version_validated, the host's peer-joined handler) with a request still pending
## and the owner returning on the SAME slot under a NEW peer id. The drop is the host's view of the
## outage: the old socket is gone, but no leave event reached the host, so the request is still
## pending (exactly the window resend() exists for).
const REJOIN_PEER := 77
const OTHER_PEER := 55


func _fire_request(peer: int) -> void:
	_rejoin.fire_request(peer)


## Start one real pending owner request and return its request id (0 if it never landed).
func _start_pending(peer: int) -> int:
	var before: Array = _rejoin.pending_ids()
	_fire_request(peer)
	for _i in 20:
		await get_tree().process_frame
		for req in _rejoin.pending_ids():
			if not before.has(req):
				return int(req)
	return 0


## The host's view of a rejoin: the old socket is gone (no leave event reached the host, so the
## request stays pending) and the returning peer takes `slot` under the new peer id.
func _rejoin_into_slot(new_peer: int, slot: int) -> void:
	var table: Dictionary = (_net.peer_to_slot as Dictionary).duplicate()
	for peer in table:
		if int(table[peer]) == slot:
			table.erase(peer)
	table[new_peer] = slot
	_net.peer_to_slot = table
	_net.connected_peers = Array([new_peer], TYPE_INT, "", null)
	_rejoin.peer_joined(new_peer)
	for _i in 6:
		await get_tree().process_frame


## A lost host link must end the question the guest's table is waiting for at once, not after the 120 s bound.
func test_a_host_link_loss_releases_the_open_owner_request_at_once(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	var req := await _started_request(1)
	LeaveSessionHarness.link_lost(_main)
	await _wait_for_request(0.5)
	assert_bool(_req_done).override_failure_message(
		"the host link loss left the question waiting for its timeout").is_true()
	assert_bool(bool(_req_result.get("done", true))).is_false()
	assert_bool(_rejoin.is_pending(req)).is_false()
	await _drain()
	_end_session()


## A guest who ends their session for good ends the open question on this table at once.
func test_a_guest_session_end_ends_its_open_request(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	var req := await _started_request(GUEST_PEER)
	_rejoin.route("session_ended", {}, GUEST_PEER)
	await _wait_for_request(0.5)
	assert_bool(_req_done).override_failure_message(
		"the departed owner's question waited for its timeout").is_true()
	assert_bool(bool(_req_result.get("done", true))).is_false()
	assert_bool(_rejoin.is_pending(req)).is_false()
	await _drain()
	_end_session()


## The request ids on the wire addressed to one peer.
func _request_ids_to(peer: int) -> Array:
	var out: Array = []
	for s in _requests():
		if int((s as Array)[2]) == peer:
			out.append(int(((s as Array)[1] as Dictionary).get("req", 0)))
	return out


## Let every pending request finish before the scene goes (no coroutine outlives the test).
func _settle_requests(seconds: float = 1.5) -> void:
	for _i in int(seconds / 0.1):
		if _rejoin.pending_ids().is_empty():
			return
		await get_tree().create_timer(0.1).timeout


func test_a_rejoining_owner_gets_the_pending_request_again(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	_rejoin.set_timeout(5.0)
	var req := await _start_pending(GUEST_PEER)
	var asked_once := _requests().size()
	await _rejoin_into_slot(REJOIN_PEER, 2)
	var after := _requests().duplicate()
	_rejoin.answer(req, [4], GUEST_PEER)
	await _settle_requests()
	assert_int(req).override_failure_message("the request is pending").is_greater(0)
	assert_int(asked_once).override_failure_message("the owner was asked once first").is_equal(1)
	assert_int(after.size()).override_failure_message(
		"the pending request is re-sent once after the rejoin").is_equal(2)
	if after.size() >= 2:
		var resent: Array = after[after.size() - 1]
		assert_str(str(resent[0])).is_equal("request_roll")
		assert_int(int(resent[2])).override_failure_message(
			"re-sent to the returning peer id").is_equal(REJOIN_PEER)
		assert_int(int((resent[1] as Dictionary).get("req", 0))).override_failure_message(
			"the SAME request id, so the owner replays its stored answer").is_equal(req)
	assert_str(_log_text()).contains("Roll request sent again after the rejoin")
	_end_session()


func test_a_rejoin_resends_only_the_returning_owners_request(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2, OTHER_PEER: 3},
		{GUEST_PEER: "Guest", OTHER_PEER: "Other"})
	_rejoin.set_timeout(5.0)
	var own_req := await _start_pending(GUEST_PEER)
	var other_req := await _start_pending(OTHER_PEER)
	var asked := _requests().size()
	await _rejoin_into_slot(REJOIN_PEER, 2)
	var to_returning := _request_ids_to(REJOIN_PEER)
	var to_other := _request_ids_to(OTHER_PEER)
	var total := _requests().size()
	_rejoin.answer(own_req, [4], REJOIN_PEER)
	_rejoin.answer(other_req, [5], OTHER_PEER)
	await _settle_requests()
	assert_int(own_req).is_greater(0)
	assert_int(other_req).is_greater(0)
	assert_int(asked).override_failure_message("both owners were asked once").is_equal(2)
	assert_array(to_returning).override_failure_message(
		"exactly the returning owner's pending request is re-sent").is_equal([own_req])
	assert_array(to_other).override_failure_message(
		"a request for a different owner is not re-sent").is_equal([other_req])
	assert_int(total).override_failure_message("one re-send only").is_equal(3)
	_end_session()


func test_an_answered_request_is_not_resent_on_a_rejoin(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	_rejoin.set_timeout(5.0)
	var answered := await _start_pending(GUEST_PEER)
	_rejoin.answer(answered, [6], GUEST_PEER)
	for _i in 20:
		if not _rejoin.is_pending(answered):
			break
		await get_tree().create_timer(0.1).timeout
	var still_pending: bool = _rejoin.is_pending(answered)
	var still_open := await _start_pending(GUEST_PEER)
	await _rejoin_into_slot(REJOIN_PEER, 2)
	var resent := _request_ids_to(REJOIN_PEER)
	_rejoin.answer(still_open, [3], REJOIN_PEER)
	await _settle_requests()
	assert_int(answered).is_greater(0)
	assert_bool(still_pending).override_failure_message(
		"an answered request is no longer pending").is_false()
	assert_int(still_open).is_greater(0)
	assert_array(resent).override_failure_message(
		"only the still-open request is re-sent; an answered one never is").is_equal([still_open])
	assert_bool(resent.has(answered)).override_failure_message(
		"an answered request must not come back").is_false()
	_end_session()


## The `request_cancelled` commands on the double's wire (#1886).
func _cancellations() -> Array:
	var out: Array = []
	for s in _net.sent:
		if str((s as Array)[0]) == "request_cancelled":
			out.append(s)
	return out


## #1886: releasing a pending owner request on a real leave tells the owner `request_cancelled`
## with the exact request id and session token (and never duplicates it on a second release).
func test_releasing_a_pending_request_sends_request_cancelled(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	_rejoin.set_timeout(5.0)
	var req := await _start_pending(GUEST_PEER)
	var asked := _requests()
	assert_int(req).is_greater(0)
	assert_int(asked.size()).is_equal(1)
	var rs := str(((asked[0] as Array)[1] as Dictionary).get("rs", ""))
	_rejoin.release(GUEST_PEER)
	_rejoin.release(GUEST_PEER)   # idempotent: a second release must not send twice
	await _settle_requests()
	var cancels := _cancellations()
	assert_int(cancels.size()).override_failure_message(
		"releasing a pending request must send request_cancelled once").is_equal(1)
	if not cancels.is_empty():
		var c: Array = cancels[0]
		assert_int(int(c[2])).override_failure_message("addressed to the released owner").is_equal(GUEST_PEER)
		assert_int(int((c[1] as Dictionary).get("req", 0))).is_equal(req)
		assert_str(str((c[1] as Dictionary).get("rs", ""))).is_equal(rs)
	_end_session()


## The strike-back question of the guest's unit, pending at the host.
func _start_strike_back_question() -> int:
	var unit := _unit(2, "Guard")
	var before: Array = _rejoin.pending_ids()
	_rejoin.owner_choice(unit, "strike_back:a:%s" % unit.unit_id, ["strike", "hold"], "strike-back choice")
	for _i in 20:
		await get_tree().process_frame
		for req in _rejoin.pending_ids():
			if not before.has(req):
				return int(req)
	return 0


## The cancel of a released question is lost with the owner's link, so its card stayed open and its answer counted for
## nothing: the host says it again once that seat is back, and names on both tables what was picked meanwhile.
func test_a_question_released_for_an_absent_owner_is_cancelled_again_after_the_rejoin(timeout := 120000) -> void:
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	_rejoin.set_timeout(5.0)
	_net.connected_peers = Array([GUEST_PEER], TYPE_INT, "", null)
	var req := await _start_strike_back_question()
	assert_int(req).is_greater(0)
	_net.connected_peers.clear()
	_rejoin.release(GUEST_PEER)
	await _settle_requests()
	var back := GUEST_PEER + 1
	await _rejoin_into_slot(back, 2)
	var again := _cancellations().filter(func(c: Array) -> bool: return int(c[2]) == back)
	assert_int(again.size()).override_failure_message(
		"the returning owner must be told once that the question is over").is_equal(1)
	if not again.is_empty():
		assert_int(int((again[0][1] as Dictionary).get("req", 0))).is_equal(req)
	var line := "Guard: strike-back choice answered automatically while the link was down - it strikes back"
	assert_str(_log_text()).contains(line)
	assert_array(_net.told).contains([line])
	await _rejoin_into_slot(back + 1, 2)
	assert_int(_cancellations().filter(func(c: Array) -> bool: return int(c[2]) == back + 1).size()).override_failure_message(
		"it is said once, not again at every join").is_equal(0)
	_end_session()


## A question whose timeout falls while the host's link is down is auto-answered on the host's table,
## but its card stays on the owner's table: the host keeps the notice and cancels it once on return.
func test_a_question_that_times_out_during_a_lost_link_is_cancelled_after_the_rejoin(timeout := 120000) -> void:
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	_rejoin.set_timeout(0.4)
	_net.connected_peers = Array([GUEST_PEER], TYPE_INT, "", null)
	var req := await _start_strike_back_question()
	assert_int(req).is_greater(0)
	var asked := _requests()
	assert_int(asked.size()).is_equal(1)
	var rs := str(((asked[0] as Array)[1] as Dictionary).get("rs", ""))
	_net.active = false
	_net.connected_peers.clear()
	await _settle_requests()
	await get_tree().create_timer(0.1).timeout
	assert_bool(_rejoin.is_pending(req)).override_failure_message(
		"the timed-out request is over on the host").is_false()
	assert_array(_cancellations()).override_failure_message(
		"no cancel can reach the owner while the link is down").is_empty()
	_net.active = true
	var back := GUEST_PEER + 1
	await _rejoin_into_slot(back, 2)
	var again := _cancellations().filter(func(c: Array) -> bool: return int(c[2]) == back)
	assert_int(again.size()).override_failure_message(
		"the returning owner must be told once that the timed-out question is over").is_equal(1)
	if not again.is_empty():
		assert_int(int((again[0][1] as Dictionary).get("req", 0))).is_equal(req)
		assert_str(str((again[0][1] as Dictionary).get("rs", ""))).is_equal(rs)
	var line := "Guard: strike-back choice answered automatically while the link was down - it strikes back"
	assert_str(_log_text()).contains(line)
	assert_array(_net.told).contains([line])
	await _rejoin_into_slot(back + 1, 2)
	assert_int(_cancellations().filter(func(c: Array) -> bool: return int(c[2]) == back + 1).size()).override_failure_message(
		"it is said once, not again at every join").is_equal(0)
	_end_session()


## A kept cancel belongs to its table and its room: once either is gone, a later join hears nothing about it.
func test_a_kept_cancel_does_not_outlive_its_table_or_room(gone: String,
		test_parameters := [["table_replaced"], ["new_room"]]) -> void:
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	_rejoin.set_timeout(5.0)
	_net.connected_peers = Array([GUEST_PEER], TYPE_INT, "", null)
	var req := await _start_strike_back_question()
	assert_int(req).is_greater(0)
	_net.connected_peers.clear()
	_rejoin.release(GUEST_PEER)
	await _settle_requests()
	var sent_before := _cancellations().size()
	if gone == "table_replaced":
		_rejoin.replace_table()
	else:
		_rejoin.open_new_room()
		assert_str(str(_net.player_names.get(1, ""))).override_failure_message("the new room registers the host by name").is_equal("Ada")
	await _rejoin_into_slot(GUEST_PEER + 1, 2)
	assert_int(_cancellations().size()).override_failure_message(
		"a cancel from the last %s was said again" % ("table" if gone == "table_replaced" else "room")).is_equal(sent_before)
	assert_str(_log_text()).not_contains("while the link was down")
	_end_session()


## A question released while its owner is there (the table was replaced) is cancelled at once: a later join repeats nothing.
func test_a_question_released_with_its_owner_present_is_not_repeated(timeout := 120000) -> void:
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	_rejoin.set_timeout(5.0)
	_net.connected_peers = Array([GUEST_PEER], TYPE_INT, "", null)
	await _start_strike_back_question()
	_rejoin.release(0)
	await _settle_requests()
	await _rejoin_into_slot(GUEST_PEER + 1, 2)
	assert_int(_cancellations().size()).is_equal(1)
	assert_str(_log_text()).not_contains("while the link was down")
	_end_session()


## #1886: an open save PromptCard closes on `request_cancelled` for its id (ignoring a mismatched id),
## rolls no stray dice and sends no stale `roll_result`.
func test_request_cancelled_closes_open_save_card_and_sends_no_stale_reply(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Host"})
	SoloHarness.auto_saves(_main, false)
	var unit := _unit(1, "Rifles")
	var rq := _save_request(88, unit)
	rq["rs"] = "s1"
	_rejoin.owner_receives(rq, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_cards("incoming fire").size()).override_failure_message("save card is open").is_equal(1)
	var dice_before: int = _rejoin.dice_log_count()
	_rejoin.cancel_on_wire(89, "s1", GUEST_PEER)   # wrong req id must leave card open
	for _i in 4:
		await get_tree().process_frame
	assert_int(_cards("incoming fire").size()).override_failure_message(
		"mismatched req id must not close the card").is_equal(1)
	_rejoin.cancel_on_wire(88, "s1", GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_cards("incoming fire").size()).override_failure_message(
		"matching request_cancelled must close the open save card").is_equal(0)
	assert_int(_results().size()).override_failure_message(
		"a cancelled card must not send a stale roll_result").is_equal(0)
	assert_int(_rejoin.dice_log_count()).override_failure_message(
		"a cancelled save card must not roll dice").is_equal(dice_before)
	_end_session()


## A lost guest builds its table anew and its action begins again or ends at the host: nobody waits for this answer any more, and
## dice thrown for it would count for nothing. The host's question waits for the host's return.
func test_a_question_closes_when_its_asker_is_lost(asker: int, stays: int, test_parameters := [[GUEST_PEER, 0], [1, 1]]) -> void:
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	SoloHarness.auto_saves(_main, false)
	var rq := _save_request(88, _unit(1, "Rifles"))
	rq["rs"] = "s1"
	_rejoin.owner_receives(rq, asker)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_cards("incoming fire").size()).override_failure_message("fixture: no card").is_equal(1)
	var dice_before: int = _rejoin.dice_log_count()
	_end_session()   # the real net is back: what follows a lost player needs one in the tree
	_main.network_manager.player_disconnected.emit(asker)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_cards("incoming fire").size()).is_equal(stays)
	assert_int(_rejoin.dice_log_count()).override_failure_message("a closed card throws dice").is_equal(dice_before)
	_rejoin.cancel_on_wire(88, "s1", asker)
	for _i in 6:
		await get_tree().process_frame


## The same for the two questions that cost something: tokens for the cast, and the hits of an attack that is now settled again.
func test_help_and_parry_close_when_their_asker_is_lost(id: String, ctx: Dictionary, test_parameters := [
		["boost:u0:u1:0", {"mode": "boost", "caster": "Seer", "spell": "Bolt", "targets": "Foe", "base": 4, "boost": 0}],
		["parry_pick:u0:u1:melee:strike#1", {"parry": {"blocked": 2, "recommendation": [2], "mark": "m",
			"groups": [{"count": 3, "sources": ["Swords"]}]}}]]) -> void:
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	SoloHarness.instant(_main, false)
	var unit := _unit(1, "Rifles")
	_rejoin.owner_receives({"req": 89, "rs": "s1", "unit": unit.unit_id, "kind": "choice", "count": 0, "target": 0, "purpose": "",
		"ask": {"choice": {"id": id, "options": ["0", "1", "2"], "wounds": 0, "ctx": ctx}}}, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	var open := _main.find_children("*", "PromptCard", true, false).filter(func(c: Node) -> bool: return c.visible)
	assert_int(open.size()).override_failure_message("fixture: no card").is_equal(1)
	_end_session()
	_main.network_manager.player_disconnected.emit(GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_array(_main.find_children("*", "PromptCard", true, false).filter(func(c: Node) -> bool: return c.visible)) \
		.override_failure_message("still asked for a player who is gone").is_empty()
	_rejoin.cancel_on_wire(89, "s1", GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame


## A copy of a question that was sent again arrives after its asker has cancelled it, or the cancel overtakes the first copy:
## no card opens. The same number from another asker is another question.
func test_a_cancelled_question_stays_closed(card_was_open: bool, test_parameters := [[true], [false]]) -> void:
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Host"})
	SoloHarness.auto_saves(_main, false)
	var rq := _save_request(88, _unit(1, "Rifles"))
	rq["rs"] = "s1"
	if card_was_open:
		_rejoin.owner_receives(rq, GUEST_PEER)
		for _i in 6:
			await get_tree().process_frame
		assert_int(_cards("incoming fire").size()).override_failure_message("fixture: no card").is_equal(1)
	_rejoin.cancel_on_wire(88, "s1", GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	_rejoin.owner_receives(rq, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_cards("incoming fire").size()).override_failure_message("the cancelled question opened again").is_equal(0)
	assert_int(_results().size()).is_equal(0)
	rq["rs"] = "s2"
	_rejoin.owner_receives(rq, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_cards("incoming fire").size()).override_failure_message("another table's question is not asked").is_equal(1)
	_end_session()


## #1886: `request_cancelled` closes an open InterferenceDialog AND keeps any already-stored answer
## for a request the owner finished answering before the cancel arrived.
func test_request_cancelled_closes_interference_dialog_and_keeps_stored_answer(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Host"})
	var unit := _unit(1, "Rifles")
	var interf_rq := {
		"req": 91, "rs": "s2", "unit": unit.unit_id, "kind": "choice",
		"count": 0, "target": 0, "purpose": "Bolt",
		"ask": {"choice": {"id": "interference:u0:u1:0", "options": ["0", "1"], "wounds": 0,
			"ctx": {"caster": "Seer", "spell": "Bolt", "targets": "Rifles", "base": 4, "boost": 0}}}
	}
	_rejoin.owner_receives(interf_rq, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_cards("enemy spell").size()).override_failure_message("interference dialog is open").is_equal(1)
	_rejoin.cancel_on_wire(91, "s2", GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_cards("enemy spell").size()).override_failure_message(
		"matching request_cancelled must close the open InterferenceDialog").is_equal(0)
	assert_int(_results().size()).override_failure_message(
		"a cancelled InterferenceDialog must not send a stale roll_result").is_equal(0)
	# Already-answered request: late request_cancelled must preserve the stored answer.
	SoloHarness.auto_saves(_main, true)
	var done_rq := _save_request(92, unit)
	done_rq["rs"] = "s2"
	_rejoin.owner_receives(done_rq, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_results().size()).is_equal(1)
	var first_faces: Array = (_results()[0] as Array)[1].get("faces", [])
	_rejoin.cancel_on_wire(92, "s2", GUEST_PEER)
	for _i in 4:
		await get_tree().process_frame
	_rejoin.owner_receives(done_rq, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_results().size()).override_failure_message(
		"stored answer survives a late request_cancelled and still replays").is_equal(2)
	if _results().size() >= 2:
		assert_array((_results()[1] as Array)[1].get("faces", [])).is_equal(first_faces)
	_end_session()


class _ReusedNode3D extends Node3D:
	var tag: int = 9
	var label: String = "reused"


func _drive_wire_request(wire: OwnerRequests, peer: int, out: Dictionary) -> void:
	out["reply"] = await wire.request(peer, {"unit": "u1", "kind": "morale", "count": 1,
		"target": 4, "purpose": "morale test"})
	out["done"] = true


## Leaving the table mid-owner-request (End Battle -> startup_menu, Host Left -> Back to
## menu, or scene teardown) must close main's OwnerRequests in _exit_tree() so no 120 s coroutine
## outlives main and later dereferences freed main memory in OwnerRequests._net().
func test_leaving_the_table_closes_pending_owner_requests_without_crashing(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	var wire: OwnerRequests = _rejoin.wire()
	var out := {"done": false, "reply": {}}
	_drive_wire_request(wire, GUEST_PEER, out)
	for _i in 4:
		await get_tree().process_frame
	assert_int(wire.waiters.size()).override_failure_message("request is pending on main").is_equal(1)
	# Detach and free main (the same _exit_tree -> free lifecycle change_scene_to_file runs).
	_end_session()
	_main.free()
	_main = null
	assert_bool(wire.waiters.is_empty()).override_failure_message(
		"main._exit_tree() must close pending OwnerRequests waiters immediately").is_true()
	var others: Array = []
	for _i in 2000:
		others.append(_ReusedNode3D.new())
	for _i in 6:
		if bool(out["done"]):
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(bool(out["done"])).override_failure_message(
		"the 120 s OwnerRequests.request() coroutine must stop after main exits the tree").is_true()
	assert_bool(bool((out["reply"] as Dictionary).get("done", true))).is_false()
	# Post-teardown wire calls must be safe no-ops even after Node3D heap reuse.
	wire.release()
	assert_bool(wire.handshake_pending()).is_false()
	wire.resend(GUEST_PEER)
	for other in others:
		(other as Node).free()


## Ending an online session (End Battle, Host Left -> Stay) must release pending owner
## requests immediately instead of leaving the table stalled for 120 s.
func test_ending_an_online_session_releases_pending_owner_requests(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	var wire: OwnerRequests = _rejoin.wire()
	var out := {"done": false, "reply": {}}
	_drive_wire_request(wire, GUEST_PEER, out)
	for _i in 4:
		await get_tree().process_frame
	assert_int(wire.waiters.size()).is_equal(1)
	_end_session()
	_rejoin.end_online_session(false)
	for _i in 6:
		if bool(out["done"]):
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(bool(out["done"])).override_failure_message(
		"_end_online_session() must release pending owner requests").is_true()
	assert_bool(wire.waiters.is_empty()).is_true()
	assert_bool(bool((out["reply"] as Dictionary).get("done", true))).is_false()


func _wait_for_choice_request(id: String, peer: int) -> Dictionary:
	for _i in 120:
		for s in _requests():
			var p: Dictionary = (s as Array)[1]
			var c: Dictionary = (p.get("ask", {}) as Dictionary).get("choice", {})
			if int((s as Array)[2]) == peer and str(c.get("id", "")) == id:
				return p
		await get_tree().process_frame
	return {}


## M18: the second Protection Feat question of one unit survives a real disconnect and rejoin. The first question is
## declined; the second is pending when the owner's socket goes and returns under a new peer id, so the host sends the
## same request again. The answer spends the feat once and the receipt reaches both tables once.
func test_a_real_disconnect_on_the_second_protection_feat_question_spends_once(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Guest"})
	_rejoin.set_timeout(5.0)
	SoloHarness.instant(_main, false)
	var unit := _unit(2, "Ghost")
	unit.unit_properties["game_system"] = "gf"
	unit.unit_properties["faction_folder"] = "robot_legions"
	unit.unit_properties["special_rules"] = ["Protection Feat"]
	var first := {"done": false, "answer": ""}
	(func() -> void:
		first["answer"] = await _rejoin.owner_choice(unit, "feat:protection:dangerous:b", ["use", "keep"], "Protection Feat")
		first["done"] = true).call()
	var first_rq := await _wait_for_choice_request("feat:protection:dangerous:b", GUEST_PEER)
	assert_dict(first_rq).override_failure_message("the first question is sent").is_not_empty()
	if first_rq.is_empty():
		_end_session()
		return
	_net.my_slot = 2
	_rejoin.owner_receives(first_rq, GUEST_PEER)
	for _i in 6:
		if not _cards("protection feat").is_empty():
			break
		await get_tree().process_frame
	assert_int(_cards("protection feat").size()).override_failure_message("the first question opens its card").is_equal(1)
	(_cards("protection feat")[0] as PromptCard).resolve(false)
	_net.my_slot = 1
	_rejoin.answer(int(first_rq["req"]), ["keep"], GUEST_PEER)
	for _i in 30:
		if bool(first["done"]):
			break
		await get_tree().create_timer(0.1).timeout
	for _i in 10:
		if _cards("protection feat").is_empty():
			break
		await get_tree().process_frame
	assert_str(str(first["answer"])).override_failure_message("the first answer is kept").is_equal("keep")
	var second := {"done": false, "answer": ""}
	(func() -> void:
		second["answer"] = await _rejoin.owner_choice(unit, "feat:protection:dangerous:b#2", ["use", "keep"], "Protection Feat")
		second["done"] = true).call()
	var second_rq := await _wait_for_choice_request("feat:protection:dangerous:b#2", GUEST_PEER)
	assert_dict(second_rq).override_failure_message("the second question is sent").is_not_empty()
	if second_rq.is_empty():
		_end_session()
		return
	_net.my_slot = 2
	_rejoin.owner_receives(second_rq, GUEST_PEER)
	for _i in 6:
		if not _cards("protection feat").is_empty():
			break
		await get_tree().process_frame
	assert_int(_cards("protection feat").size()).override_failure_message("the second question opens its card").is_equal(1)
	_net.my_slot = 1
	# The owner's socket drops during the second question and returns under a new peer id in the same slot: the pending
	# request is not aborted and the host sends it again to the returning seat.
	var table: Dictionary = (_net.peer_to_slot as Dictionary).duplicate()
	table.erase(GUEST_PEER)
	table[REJOIN_PEER] = 2
	_net.peer_to_slot = table
	_net.connected_peers = Array([REJOIN_PEER], TYPE_INT, "", null)
	_rejoin.peer_joined(REJOIN_PEER)
	var resent: Dictionary = {}
	for _i in 20:
		for s in _requests():
			if int((s as Array)[2]) == REJOIN_PEER and int(((s as Array)[1] as Dictionary).get("req", 0)) == int(second_rq["req"]):
				resent = (s as Array)[1]
		if not resent.is_empty():
			break
		await get_tree().process_frame
	assert_dict(resent).override_failure_message("the pending second question is sent again after the rejoin").is_not_empty()
	if not resent.is_empty():
		assert_str(str((resent.get("ask", {}) as Dictionary).get("choice", {}).get("id", ""))).override_failure_message(
			"the re-sent question keeps its occurrence").is_equal("feat:protection:dangerous:b#2")
	(_cards("protection feat")[0] as PromptCard).resolve(true)
	_rejoin.answer(int(second_rq["req"]), ["use"], REJOIN_PEER)
	for _i in 30:
		if bool(second["done"]):
			break
		await get_tree().create_timer(0.1).timeout
	assert_str(str(second["answer"])).override_failure_message("the second answer is use").is_equal("use")
	# The table lands the core's single use once; the receipt is said once on this table and broadcast once to the other.
	var flag := CoreActivation._ignore_flag("Protection Feat")
	CoreActivation._land_feats(_main, unit, {"feats_used": ["Protection Feat"]})
	CoreActivation._land_feats(_main, unit, {"feats_used": ["Protection Feat"]})
	var line := "Protection Feat: Ghost spends its once-per-game ignore roll"
	assert_bool(bool(unit.unit_properties.get(flag, false))).override_failure_message("the feat is spent").is_true()
	assert_int(_log_text().count(line)).override_failure_message("the spend receipt is said once on this table").is_equal(1)
	assert_int((_net.told as Array).filter(func(l: Variant) -> bool: return str(l) == line).size()).override_failure_message(
		"the spend receipt reaches the other table once").is_equal(1)
	_end_session()


func _choice_request(req: int, rs: String, unit: GameUnit, id: String) -> Dictionary:
	return {"req": req, "rs": rs, "unit": unit.unit_id, "kind": "choice", "count": 0, "target": 0,
		"purpose": "Protection Feat", "ask": {"choice": {"id": id, "options": ["use", "keep"],
			"wounds": 0, "ctx": {}}}}


## M18: two Protection Feat tests are separate occurrences. Even when a request id repeats, the answer stored for the
## first test never replays for the second; a cancel for the second closes only its card, keeps the first answer and
## stores no stale answer for the dropped test. One use is sent once, one receipt stays.
func test_owner_answers_and_cancels_are_scoped_to_the_protection_occurrence(timeout := 120000) -> void:
	assert_bool(_seam_exists()).is_true()
	if not _seam_exists():
		return
	_fake_session({1: 1, GUEST_PEER: 2}, {GUEST_PEER: "Host"})
	SoloHarness.instant(_main, false)
	var unit := _unit(1, "Ghost")
	var first_id := "feat:protection:dangerous:b"
	var second_id := "feat:protection:dangerous:b#2"
	var first := _choice_request(501, "occ", unit, first_id)
	_rejoin.owner_receives(first, GUEST_PEER)
	for _i in 6:
		if not _cards("protection feat").is_empty():
			break
		await get_tree().process_frame
	assert_int(_cards("protection feat").size()).override_failure_message("first test card opens").is_equal(1)
	(_cards("protection feat")[0] as PromptCard).resolve(true)
	for _i in 30:
		if _results().size() >= 1:
			break
		await get_tree().create_timer(0.1).timeout
	assert_array((_results()[0] as Array)[1].get("faces", [])).is_equal(["use"])
	var second := _choice_request(501, "occ", unit, second_id)
	_rejoin.owner_receives(second, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_results().size()).override_failure_message(
		"the first saved answer must not replay for the second occurrence").is_equal(1)
	assert_int(_cards("protection feat").size()).override_failure_message(
		"the second occurrence asks its own card").is_equal(1)
	_rejoin.cancel_on_wire(501, "occ", GUEST_PEER, second_id)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_cards("protection feat").size()).override_failure_message(
		"the cancel closes the second occurrence card").is_equal(0)
	assert_int(_results().size()).override_failure_message(
		"a cancelled second occurrence sends no answer").is_equal(1)
	_rejoin.owner_receives(second, GUEST_PEER)
	for _i in 6:
		await get_tree().process_frame
	assert_int(_cards("protection feat").size()).override_failure_message(
		"a late copy opened the cancelled second occurrence again").is_equal(0)
	var third := _choice_request(501, "occ", unit, "feat:protection:dangerous:b#3")
	_rejoin.owner_receives(third, GUEST_PEER)
	for _i in 6:
		if not _cards("protection feat").is_empty():
			break
		await get_tree().process_frame
	assert_int(_cards("protection feat").size()).override_failure_message(
		"the cancel of the second occurrence closed the third").is_equal(1)
	(_cards("protection feat")[0] as PromptCard).resolve(false)
	for _i in 30:
		if _results().size() >= 2:
			break
		await get_tree().create_timer(0.1).timeout
	assert_array((_results()[1] as Array)[1].get("faces", [])).is_equal(["keep"])
	_rejoin.owner_receives(first, GUEST_PEER)
	for _i in 30:
		if _results().size() >= 3:
			break
		await get_tree().create_timer(0.1).timeout
	assert_array((_results()[2] as Array)[1].get("faces", [])).override_failure_message(
		"the first occurrence still replays its own saved use").is_equal(["use"])
	_end_session()
