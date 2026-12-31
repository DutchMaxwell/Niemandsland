extends RefCounted
## Records a real host's rules_state frame on the wire and hands the same frame to a guest test.

static func record_host_state(suite: Node, level: int, wants: Array = [], peer := 2) -> Dictionary:
	var t: SkirmishTable = await SkirmishTable.boot(suite, "O")
	t.net.is_host = true
	t.net.my_slot = 1
	t.net.peer_to_slot = {1: 1, peer: peer}
	t.net.slot_to_peer = {1: 1, peer: peer}
	t.net.token_to_slot = {"tok-1": 1, "tok-%d" % peer: peer}
	t.net.human_slots = [peer]
	t.net.connected_peers.assign([peer])
	t.net.validated_peers.clear()
	t.net.validated_peers[peer] = true
	t.main.opr_army_manager.rules_automation = level
	t.main._rules_room.open_room("tok-1", level == RulesAutomation.Level.AUTOMATIC)
	for seat: int in wants:
		var token := t.net.token_for_slot(seat)
		if not token.is_empty():
			t.main._rules_room.yes[token] = true
	t.main._rules_start_asked = true
	t.net.wire.clear()
	t.main._on_peer_version_validated(peer)
	await t.runner.simulate_frames(4)
	var frame := frame_after_table(t.net.wire, peer)
	if frame.is_empty():
		suite.call("fail", "the host sent no rules_state after the full table to peer %d" % peer)
	t.teardown()
	return frame


static func reaches(frame: Dictionary, peer: int) -> bool:
	var to := int(frame.get("to", 0))
	return to == 0 or to == peer


static func table_index(wire: Array, peer: int) -> int:
	for i in wire.size():
		var frame: Dictionary = wire[i]
		if str(frame.get("t", "")) == "sync_game_state" and reaches(frame, peer):
			return i
	return -1


static func state_index_after_table(wire: Array, peer: int) -> int:
	var table_at := table_index(wire, peer)
	if table_at < 0:
		return -1
	for i in range(table_at + 1, wire.size()):
		var frame: Dictionary = wire[i]
		if str(frame.get("t", "")) == "rules_state" and reaches(frame, peer):
			return i
	return -1


static func frame_after_table(wire: Array, peer: int) -> Dictionary:
	var index := state_index_after_table(wire, peer)
	if index < 0:
		return {}
	return (wire[index].get("p", {}) as Dictionary).duplicate(true)


static func deliver(net, frame: Dictionary, from_peer := 1) -> void:
	if frame.is_empty():
		return
	net._on_raw_command(from_peer, MPCommand.encode("rules_state", 1, frame.duplicate(true)))
