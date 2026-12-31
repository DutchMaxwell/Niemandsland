class_name OwnerRequests
extends RefCounted
## The resolver side of the owner request wire: a roll or a choice that belongs to a unit is asked
## of the human who owns it, over the same command channel every other sync uses. The table sends
## `request_roll` and waits for `roll_result`; no answer within the bound is a visible automatic
## roll (see docs/glossary.md, "owner request").
##
## The module owns only the wire and its state. It reads the network manager through `net_of` at
## call time, because a test swaps it per session, and writes its battle-log lines through
## `log_line`.

## No-reply bound: a disconnect mid-volley must fall back to a visible auto-roll, not freeze
## the whole attack resolution forever.
const SOLO_REMOTE_SAVE_TIMEOUT_S := 120.0
const ActivationJournal := preload("res://scripts/activation_journal.gd")

var timeout_s := SOLO_REMOTE_SAVE_TIMEOUT_S  # tests shorten it; play never does
var waiters: Dictionary = {}  # request id -> {"faces": Array, "done": bool}
var unheard: Array = []  # released while the owner could not hear it
var session := "%08x%08x" % [randi(), Time.get_ticks_usec() & 0xffffffff]
var seq := 0

var _closed := false
var _net_of: Callable
var _slot_of: Callable
var _log_line: Callable
var _net_owner_id: int = 0
var _slot_owner_id: int = 0
var _log_owner_id: int = 0


func _init(net_of: Callable, slot_of: Callable, log_line: Callable) -> void:
	_net_of = net_of
	_slot_of = slot_of
	_log_line = log_line
	_net_owner_id = net_of.get_object_id()
	_slot_owner_id = slot_of.get_object_id()
	_log_owner_id = log_line.get_object_id()


## Check the recorded ObjectID before touching Callable.is_valid(): in Godot 4.6 a self-capturing
## lambda keeps a raw Object* pointer, so calling is_valid() after the owner is freed and its heap
## slot is reused dereferences freed memory.
func _callable_alive(cb: Callable, owner_id: int) -> bool:
	if _closed or (owner_id != 0 and not is_instance_id_valid(owner_id)):
		return false
	return cb.is_valid()


func _net() -> Variant:
	return _net_of.call() if _callable_alive(_net_of, _net_owner_id) else null


func _tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


## End the wire with its owning scene: mark every pending waiter aborted, drop them and clear the
## host callbacks so no sleeping request coroutine (or deferred flush) outlives the table.
func close() -> void:
	_closed = true
	for req in waiters:
		var waiter: Dictionary = waiters[req]
		waiter["aborted"] = true
	waiters.clear()
	unheard.clear()
	_net_of = Callable()
	_slot_of = Callable()
	_log_line = Callable()
	_net_owner_id = 0
	_slot_owner_id = 0
	_log_owner_id = 0


## `request_roll` to `owner_peer`, then a bounded wait for its `roll_result`. Returns the reply
## ({"faces", "done"}); "done" false = no answer within the timeout.
func request(owner_peer: int, rq: Dictionary) -> Dictionary:
	if _closed:
		return {"faces": [], "done": false, "aborted": true}
	var net: Variant = _net()
	if net == null:
		return {"faces": [], "done": false, "aborted": true}
	seq += 1
	var req := seq
	var payload := {"req": req, "rs": session}
	payload.merge(rq)
	var slot: int = _slot_of.call(owner_peer) if _callable_alive(_slot_of, _slot_owner_id) else 0
	waiters[req] = {
		"faces": [],
		"done": false,
		"peer": owner_peer,
		"aborted": false,
		"slot": slot,
		"payload": payload
	}
	net.send_command("request_roll", payload, owner_peer)
	var waiter: Dictionary = waiters[req]
	var waited := 0.0
	while (
		not _closed
		and (_net_owner_id == 0 or is_instance_id_valid(_net_owner_id))
		and not bool(waiter.get("done", false))
		and not bool(waiter.get("aborted", false))
		and waited < timeout_s
	):
		var tree := _tree()
		if tree == null:
			break
		await tree.create_timer(0.1).timeout
		waited += 0.1
	if _closed or (_net_owner_id != 0 and not is_instance_id_valid(_net_owner_id)):
		waiters.erase(req)
		return {"faces": [], "done": false, "aborted": true}
	var reply: Dictionary = waiters.get(req, {})
	if not bool(reply.get("done", false)) and not bool(reply.get("aborted", false)):
		reply["aborted"] = true
		_send_cancelled(
			req,
			int(reply.get("peer", owner_peer)),
			ActivationJournal.occurrence_of(reply.get("payload", {}))
		)
		_keep_if_unheard(req, reply)
	waiters.erase(req)
	return reply


## #1886: tell the owner that a pending request was abandoned (real leave, failed rejoin, or
## timeout) so its open prompt card closes instead of staying stuck on screen.
func _send_cancelled(req: int, target_peer: int, occurrence: String = "") -> void:
	var net: Variant = _net()
	if net == null or not net.is_multiplayer_active() or target_peer <= 0:
		return
	var payload := {"req": req, "rs": session}
	if not occurrence.is_empty():
		payload["occ"] = occurrence
	net.send_command("request_cancelled", payload, target_peer)


## #1867: end pending owner requests at once when their owner is gone — a departed peer (its id)
## or a lost link (all). Callers read "done": false as the existing visible fallback.
func release(peer: int = 0) -> void:
	for req in waiters:
		var waiter: Dictionary = waiters[req]
		var target := int(waiter.get("peer", 0))
		if peer == 0 or target == peer:
			if not bool(waiter.get("done", false)) and not bool(waiter.get("aborted", false)):
				waiter["aborted"] = true
				_send_cancelled(
					int(req), target, ActivationJournal.occurrence_of(waiter.get("payload", {}))
				)
				_keep_if_unheard(int(req), waiter)


## A cancel sent into a lost link is dropped by the relay: the card stays on the owner's screen and
## its answer would count for nothing. Kept until that seat is back.
func _keep_if_unheard(req: int, waiter: Dictionary) -> void:
	var net: Variant = _net()
	var peer := int(waiter.get("peer", 0))
	if net != null and net.is_multiplayer_active() and net.connected_peers.has(peer):
		return
	var rq: Dictionary = waiter.get("payload", {})
	var choice: Dictionary = (rq.get("ask", {}) as Dictionary).get("choice", {})
	# Solo & Co-Op p.57, the core's answer when nobody gives one: the unit strikes back.
	var pick := (
		" - it strikes back" if str(choice.get("id", "")).begins_with("strike_back:") else ""
	)
	var said := "%s: %s answered automatically while the link was down%s"
	var line := said % [rq.get("who", "A unit"), rq.get("purpose", ""), pick]
	unheard.append(
		{
			"req": req,
			"slot": int(waiter.get("slot", 0)),
			"line": "" if rq.has("again") else line,  # asked again: nobody has answered
			"occ": ActivationJournal.occurrence_of(rq)
		}
	)


## The seat is back: close the card it was left with and say, on both tables, what happened
## meanwhile.
func _cancel_again(net: Variant, peer_id: int, slot: int) -> void:
	for entry: Dictionary in unheard.duplicate():
		if int(entry["slot"]) != slot:
			continue
		unheard.erase(entry)
		var payload := {"req": entry["req"], "rs": session}
		var occurrence := str(entry.get("occ", ""))
		if not occurrence.is_empty():
			payload["occ"] = occurrence
		net.send_command("request_cancelled", payload, peer_id)
		if _callable_alive(_log_line, _log_owner_id) and not str(entry["line"]).is_empty():
			_log_line.call(entry["line"])


## #1882: true while a connected peer has no seat yet - the window between the relay's reused-id
## flush and the version handshake that rebuilds peer_to_slot. A roll waits through it instead of
## treating a returning player as absent.
func handshake_pending() -> bool:
	var net: Variant = _net()
	if net == null or not net.is_multiplayer_active():
		return false
	for peer in net.connected_peers:
		if not (net.peer_to_slot as Dictionary).has(int(peer)):
			return true
	return false


## #1882: a reused-id rejoin is reported as peer_disconnected + peer_connected in the SAME frame
## (relay_multiplayer_peer.gd _emit_peer_connected). One frame later the peer is back, so the
## request release is deferred: only a peer that stays away is a leave (#1867 still holds).
func release_after_flush(peer_id: int) -> void:
	var tree := _tree()
	if _closed or tree == null:
		return
	await tree.process_frame
	if _closed:
		return
	var net: Variant = _net()
	if net != null and net.connected_peers.has(peer_id):
		return
	release(peer_id)


## #1882 part 2: the relay drops a frame whose target socket is gone, so an owner's answer given
## during the host's outage dies on the wire. Once the returning peer has its seat back, re-send
## every still-pending request with the SAME id — the owner replays its stored answer.
func resend(peer_id: int) -> void:
	var net: Variant = _net()
	if net == null or not _callable_alive(_slot_of, _slot_owner_id):
		return
	var slot: int = _slot_of.call(peer_id)
	if slot <= 0:
		return
	_cancel_again(net, peer_id, slot)
	for req in waiters:
		var waiter: Dictionary = waiters[req]
		# Answered or released, only not yet noticed by its own wait: nothing is asked again.
		var over: bool = bool(waiter.get("done", false)) or bool(waiter.get("aborted", false))
		if over or int(waiter.get("slot", 0)) != slot:
			continue
		waiter["peer"] = peer_id
		net.send_command("request_roll", waiter.get("payload", {}), peer_id)
		if _callable_alive(_log_line, _log_owner_id):
			_log_line.call("Roll request sent again after the rejoin")


## True when `answer` belongs to a question that waits here: it comes from the seat that was asked
## and names this table's session and the occurrence of the question, not only its number.
func is_answered_by(answer: Dictionary, from_peer: int) -> bool:
	var waiter: Dictionary = waiters.get(int(answer.get("req", 0)), {})
	if waiter.is_empty() or not _callable_alive(_slot_of, _slot_owner_id):
		return false
	return (
		int(_slot_of.call(from_peer)) == int(waiter["slot"])
		and str(answer.get("rs", "")) == session
		and str(answer.get("occ", "")) == ActivationJournal.occurrence_of(waiter["payload"])
	)


## Resolver side: the owner's faces arrived — release the waiting roll.
func on_result(req: int, faces: Array) -> void:
	if not waiters.has(req):
		return
	var waiter: Dictionary = waiters[req]
	if bool(waiter.get("done", false)) or bool(waiter.get("aborted", false)):
		# P4.D-23: the first answer is the answer; a second one (stale or replayed) never overwrites it
		return
	waiter["faces"] = faces
	waiter["done"] = true
