extends RefCounted
## Test facade for the owner-request wire's rejoin path: a pending request, the host's
## peer-joined handler (main._on_peer_version_validated -> owner_requests.resend) and the
## wire's own state. The private-access gate counts every `main._x` a test writes; keep those
## accesses here so an extraction out of main.gd moves this one file, not the suites.


var _main: Node


func _init(main: Node) -> void:
	_main = main


func set_timeout(seconds: float) -> void:
	_main._owner_roll_timeout_s = seconds


## Start one real pending owner request; the coroutine runs in the background (call without await).
func fire_request(peer: int) -> void:
	await _main._owner_request(peer, {"unit": "u1", "kind": "morale", "count": 1, "target": 4,
		"purpose": "morale test"})


## One owner roll through the production seam (`main._owner_roll`): another human's unit rolls on its owner's machine. null: called off, its
## table is gone.
func owner_roll(unit: GameUnit, count: int, target: int, kind: String, purpose: String, ask: Dictionary) -> Variant:
	return await _main._owner_roll(unit, count, target, kind, purpose, ask)


## One owner choice through the production seam (`main._owner_choice`): another human's unit is asked on its owner's machine.
func owner_choice(unit: GameUnit, id: String, options: Array, purpose: String) -> String:
	return await _main._owner_choice(unit, id, options, purpose)


## One local Parry card through the production seam (`main._solo_choice_local`), with the core's facts.
func local_parry_choice(unit: GameUnit, id: String, parry: Dictionary) -> String:
	return await _main._solo_choice_local(unit, id, [], 0, {"parry": parry})


## The open owner-question cancellation keys (`main._solo_owner_cancel`).
func owner_cancel_keys() -> Array:
	return _main._solo_owner_cancel.keys()


## Runs the cancellation bound to the question at `at` among the open owner questions; true when one was bound.
func cancel_owner_question(at: int = 0) -> bool:
	var keys: Array = _main._solo_owner_cancel.keys()
	if at < 0 or at >= keys.size():
		return false
	var fn: Variant = _main._solo_owner_cancel[keys[at]]
	if fn is Callable and (fn as Callable).is_valid():
		(fn as Callable).call()
		return true
	return false


## The guest leaves for good: the final-departure path cancels the open owner question (main._release_host_waits).
func release_host_waits() -> void:
	_main._release_host_waits()


## The table is replaced (a load, Clear Table) through the production handler.
func replace_table() -> void:
	_main._end_play_on_replaced_table()


## This table opens a new room, as the lobby reports it.
func open_new_room(code: String = "ABCDEF") -> void:
	_main.internet_lobby.room_code_ready.emit(code)


## The owner is asked to place a new unit (`main._reinforcement_owner_spots`): the automatic spots when nobody answers.
func owner_spots(unit: GameUnit, auto_spots: Array) -> Array:
	return await _main._reinforcement_owner_spots(unit, [], auto_spots)


## The request ids still waiting for an owner's answer.
func pending_ids() -> Array:
	return _main._solo_remote_save_waiters.keys()


func is_pending(req: int) -> bool:
	return _main._solo_remote_save_waiters.has(req)


## The owner's machine receives the host's request (`main._rpc_request_roll`); await it for its whole answer.
func owner_receives(request: Dictionary, from_peer: int) -> void:
	await _main._rpc_request_roll(request, from_peer)


## The command channel's router (`main._on_network_command`), as the network manager's signal reaches it.
func route(type: String, payload: Variant, from_peer: int) -> void:
	_main._on_network_command(type, payload, from_peer)


## The host's waiting driver receives the owner's reply (`main._rpc_roll_result`).
func host_receives(req: int, faces: Array) -> void:
	_main._rpc_roll_result(req, faces)


## The owner's answer arrives on the command channel.
func answer(req: int, faces: Array, peer: int) -> void:
	_main._on_network_command("roll_result", answer_frame(_main, req, faces), peer)


## The answer to the open request `req` as its owner's table sends it.
static func answer_frame(main: Node, req: int, faces: Array) -> Dictionary:
	var requests: OwnerRequests = main._owner_requests_instance()
	var asked: Dictionary = requests.waiters.get(req, {}).get("payload", {})
	return {"req": req, "rs": requests.session, "occ": OwnerRequests.ActivationJournal.occurrence_of(asked), "faces": faces}


## The host's peer-joined handler: the peer has its seat back after a rejoin.
func peer_joined(peer_id: int) -> void:
	_main._on_peer_version_validated(peer_id)


## The host releases pending owner waiters for a departed peer (0 = all).
func release(peer_id: int = 0) -> void:
	_main._solo_release_owner_waiters(peer_id)


## A `request_cancelled` command arrives on the owner's command channel (#1886).
func cancel_on_wire(req: int, rs: String, peer: int, occurrence: String = "") -> void:
	var payload := {"req": req, "rs": rs}
	if not occurrence.is_empty():
		payload["occ"] = occurrence
	_main._on_network_command("request_cancelled", payload, peer)


## Number of dice-log rows currently rendered on the table.
func dice_log_count() -> int:
	return _main._dice_log_vbox.get_child_count()


## The table's live OwnerRequests wire (created on demand).
func wire() -> OwnerRequests:
	return _main._owner_requests_instance()


## End the table's online session (the path End Battle and Host Left run before leaving main).
func end_online_session(notify: bool = true) -> void:
	_main._end_online_session(notify)
