extends GdUnitTestSuite


class NetOwner extends Node3D:
	var network_manager: Node

	func pending() -> OwnerRequests:
		var requests := OwnerRequests.new(func() -> Variant: return network_manager, Callable(), Callable())
		requests.waiters[1] = {"peer": 2, "done": false, "aborted": false}
		return requests

	func live_requests() -> OwnerRequests:
		return OwnerRequests.new(
			func() -> Variant: return network_manager,
			func(_peer: int) -> int: return 2,
			func(_text: String) -> void: pass)


class OtherScripted3D extends Node3D:
	var tag: int = 7
	var label: String = "reused"


class StubNet extends Node:
	var sent: Array = []
	var connected_peers: Array = [42]   # the asked owner is there
	var active := true

	func is_multiplayer_active() -> bool:
		return active

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append([type, payload, target_peer])
		return true


func test_release_after_the_network_owner_is_freed() -> void:
	var owner := NetOwner.new()
	var requests := owner.pending()
	owner.free()
	requests.release()
	assert_bool(requests.waiters[1].aborted).is_true()


## Godot 4.6's GDScriptLambdaSelfCallable keeps a raw Object* pointer to `self`.
## Freeing the owner and reusing its heap slot with a differently-scripted Node3D previously
## crashed with SIGSEGV (signal 11) inside OwnerRequests._net() even with Callable.is_valid().
func test_release_after_freed_owner_slot_is_reused_by_another_scripted_node() -> void:
	var owners: Array = []
	var reqs: Array = []
	for _i in 100:
		var owner := NetOwner.new()
		owners.append(owner)
		reqs.append(owner.pending())
	for owner in owners:
		(owner as Node).free()
	owners.clear()
	var others: Array = []
	for _i in 4000:
		others.append(OtherScripted3D.new())
	for r in reqs:
		var requests := r as OwnerRequests
		requests.release()
		assert_bool(bool(requests.waiters[1]["aborted"])).is_true()
	for other in others:
		(other as Node).free()


func _drive_request(requests: OwnerRequests, peer: int, out: Dictionary) -> void:
	out["reply"] = await requests.request(peer, {"unit": "u1", "kind": "morale", "count": 1, "target": 4})
	out["done"] = true


## A sleeping request() coroutine must exit promptly once its owning node is freed,
## never sleeping for 120 s and later calling _send_cancelled() -> _net() on freed memory.
func test_pending_request_exits_promptly_when_owner_is_freed() -> void:
	var net := StubNet.new()
	var owner := NetOwner.new()
	owner.network_manager = net
	var requests := owner.live_requests()
	requests.timeout_s = 30.0
	var out := {"done": false, "reply": {}}
	_drive_request(requests, 42, out)
	await get_tree().process_frame
	assert_int(requests.waiters.size()).override_failure_message("request must be pending").is_equal(1)
	owner.free()
	var junk: Array = []
	for _i in 500:
		var buf := PackedByteArray()
		buf.resize(512)
		buf.fill(0xFE)
		junk.append(buf)
		junk.append(OtherScripted3D.new())
	for _i in 6:
		if bool(out["done"]):
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(bool(out["done"])).override_failure_message(
		"request coroutine must stop promptly once its owner is freed").is_true()
	assert_bool(requests.waiters.is_empty()).is_true()
	assert_bool(bool((out["reply"] as Dictionary).get("done", true))).is_false()
	assert_int(net.sent.size()).override_failure_message(
		"must not send request_cancelled after the owner is gone").is_equal(1)
	for item in junk:
		if item is Node:
			(item as Node).free()
	net.free()


## close() marks waiters aborted, clears them and drops host callbacks so nothing
## touches the owner after teardown.
func test_close_aborts_pending_waiters_and_drops_callbacks() -> void:
	var net := StubNet.new()
	var owner := NetOwner.new()
	owner.network_manager = net
	var requests := owner.live_requests()
	requests.timeout_s = 30.0
	var out := {"done": false, "reply": {}}
	_drive_request(requests, 42, out)
	await get_tree().process_frame
	assert_int(requests.waiters.size()).is_equal(1)
	requests.close()
	assert_bool(requests.waiters.is_empty()).is_true()
	owner.free()
	for _i in 6:
		if bool(out["done"]):
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(bool(out["done"])).is_true()
	assert_bool(bool((out["reply"] as Dictionary).get("done", true))).is_false()
	assert_int(net.sent.size()).override_failure_message("close() sends no cancel on teardown").is_equal(1)
	net.free()


## A request that was released or answered is over, also before its own wait has noticed: a seat that returns in that
## moment gets nothing again. A request that still waits is the one that is sent twice.
func test_a_resend_skips_a_request_that_is_over(how: String, sends: int, test_parameters := [["released", 0], ["answered", 0],
		["pending", 1]]) -> void:
	var net := StubNet.new()
	var owner := NetOwner.new()
	owner.network_manager = net
	var said: Array = []
	var requests := OwnerRequests.new(func() -> Variant: return net, func(_peer: int) -> int: return 2,
		func(text: String) -> void: said.append(text))
	requests.timeout_s = 30.0
	var out := {"done": false, "reply": {}}
	_drive_request(requests, 42, out)
	await get_tree().process_frame
	if how == "released":
		requests.release()
	elif how == "answered":
		requests.on_result(int(requests.waiters.keys()[0]), [6])
	requests.resend(43)
	var again := net.sent.filter(func(s: Array) -> bool: return s[0] == "request_roll").size() - 1
	assert_int(again).override_failure_message("%s: sent again %d times" % [how, again]).is_equal(sends)
	assert_int(said.size()).is_equal(sends)
	requests.close()
	for _i in 6:
		if bool(out["done"]):
			break
		await get_tree().create_timer(0.1).timeout
	owner.free()
	net.free()


## The 120 s timeout can fall while the link is down: the cancellation must be kept like any other cancel
## into a lost link and said once when the owner's seat is back (W1), never lost with the drop.
func test_a_timeout_during_a_lost_link_is_told_when_the_seat_returns() -> void:
	var net := StubNet.new()
	var owner := NetOwner.new()
	owner.network_manager = net
	var said: Array = []
	var requests := OwnerRequests.new(func() -> Variant: return net, func(_peer: int) -> int: return 2,
		func(text: String) -> void: said.append(text))
	requests.timeout_s = 0.25
	var out := {"done": false, "reply": {}}
	_drive_request(requests, 42, out)
	await get_tree().process_frame
	net.active = false
	net.connected_peers.clear()
	for _i in 20:
		if bool(out["done"]):
			break
		await get_tree().create_timer(0.1).timeout
	assert_bool(bool(out["done"])).override_failure_message("the request never timed out").is_true()
	assert_int(requests.unheard.size()).override_failure_message(
		"the timeout cancellation was not kept for the lost link").is_equal(1)
	assert_int(net.sent.filter(func(s: Array) -> bool: return s[0] == "request_cancelled").size()) \
		.override_failure_message("a cancellation was sent into the lost link").is_equal(0)
	assert_array(said).is_empty()
	net.active = true
	net.connected_peers.append(42)
	requests.resend(43)
	await get_tree().process_frame
	var cancels := net.sent.filter(func(s: Array) -> bool: return s[0] == "request_cancelled")
	assert_int(cancels.size()).override_failure_message(
		"the returning owner was not told once that the question timed out").is_equal(1)
	if not cancels.is_empty():
		assert_int(int((cancels[0][1] as Dictionary).get("req", 0))).is_equal(1)
	assert_int(said.size()).override_failure_message("the automatic answer was not named in the log").is_equal(1)
	if not said.is_empty():
		assert_str(str(said[0])).contains("while the link was down")
	requests.resend(43)
	assert_int(net.sent.filter(func(s: Array) -> bool: return s[0] == "request_cancelled").size()) \
		.override_failure_message("the cancellation is told once, not on every return").is_equal(1)
	requests.close()
	owner.free()
	net.free()
