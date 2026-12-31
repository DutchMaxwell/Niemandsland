extends GdUnitTestSuite
## Tests for RelayMultiplayerPeer
## Tests the custom MultiplayerPeerExtension that routes traffic through a WebSocket relay.


func test_initial_status_is_disconnected() -> void:
	var peer = RelayMultiplayerPeer.new()
	assert_that(peer.get_connection_status()).is_equal(MultiplayerPeer.CONNECTION_DISCONNECTED)


func test_initial_unique_id_is_zero() -> void:
	var peer = RelayMultiplayerPeer.new()
	assert_that(peer.get_unique_id()).is_equal(0)


func test_initial_is_server_false() -> void:
	var peer = RelayMultiplayerPeer.new()
	assert_that(peer._is_server_relay()).is_false()


func test_close_resets_all_state() -> void:
	var peer = RelayMultiplayerPeer.new()
	# Simulate having been connected
	peer._my_peer_id = 1
	peer._connection_status = MultiplayerPeer.CONNECTION_CONNECTED
	peer._room_code = "ABC123"
	peer._incoming_packets.append(RelayMultiplayerPeer.IncomingPacket.new(2, PackedByteArray([1, 2, 3])))

	peer._close()

	assert_that(peer._my_peer_id).is_equal(0)
	assert_that(peer._connection_status).is_equal(MultiplayerPeer.CONNECTION_DISCONNECTED)
	assert_that(peer._room_code).is_equal("")
	assert_that(peer._incoming_packets.size()).is_equal(0)


func test_host_gets_peer_id_one() -> void:
	var peer = RelayMultiplayerPeer.new()
	# Simulate room_created response
	peer._handle_room_created("TESTCD", 1)
	assert_that(peer.get_unique_id()).is_equal(1)
	assert_that(peer._is_server_relay()).is_true()


func test_guest_gets_assigned_peer_id() -> void:
	var peer = RelayMultiplayerPeer.new()
	# Simulate room_joined response
	peer._handle_room_joined(3)
	assert_that(peer.get_unique_id()).is_equal(3)
	assert_that(peer._is_server_relay()).is_false()


func test_room_code_stored_on_create() -> void:
	var peer = RelayMultiplayerPeer.new()
	peer._handle_room_created("XYZ789", 1)
	assert_that(peer.get_room_code()).is_equal("XYZ789")


func test_put_packet_prepends_target_peer_header() -> void:
	var peer = RelayMultiplayerPeer.new()
	peer._my_peer_id = 1
	peer._target_peer = 2

	var payload = PackedByteArray([10, 20, 30])
	var result = peer._build_outgoing_frame(payload, RelayMultiplayerPeer.FRAME_CHANNEL_RPC, peer._target_peer)

	# [target_peer: 4 bytes BE][channel: 1 byte][payload]
	assert_that(result.slice(0, 4)).is_equal(PackedByteArray([0, 0, 0, 2]))
	assert_that(result[4]).is_equal(RelayMultiplayerPeer.FRAME_CHANNEL_RPC)
	assert_that(result.slice(5)).is_equal(payload)


func test_incoming_binary_queued_as_packet() -> void:
	var peer = RelayMultiplayerPeer.new()
	peer._my_peer_id = 2

	# [source_peer_id: 4 bytes BE][channel: 1 byte][payload]; channel 0 -> SceneMultiplayer queue
	var frame = PackedByteArray([0, 0, 0, 1, RelayMultiplayerPeer.FRAME_CHANNEL_RPC, 42, 43, 44])

	peer._process_incoming_binary(frame)

	assert_that(peer._get_available_packet_count()).is_equal(1)
	var packet = peer._incoming_packets[0]
	assert_that(packet.from_peer).is_equal(1)
	assert_that(packet.data).is_equal(PackedByteArray([42, 43, 44]))


func test_command_channel_frame_emits_signal_not_queued() -> void:
	var peer = RelayMultiplayerPeer.new()
	# [source: 4][channel = 1 (command)][payload] -> surfaced via command_received, NOT the @rpc queue
	var frame = PackedByteArray([0, 0, 0, 1, RelayMultiplayerPeer.FRAME_CHANNEL_COMMAND, 7, 8])
	var got := {"from": -1, "data": PackedByteArray()}
	peer.command_received.connect(func(from_peer, data): got.from = from_peer; got.data = data)

	peer._process_incoming_binary(frame)

	assert_that(peer._get_available_packet_count()).is_equal(0)  # not in the @rpc path
	assert_that(got.from).is_equal(1)
	assert_that(got.data).is_equal(PackedByteArray([7, 8]))


func test_get_available_packet_count() -> void:
	var peer = RelayMultiplayerPeer.new()
	assert_that(peer._get_available_packet_count()).is_equal(0)

	peer._incoming_packets.append(RelayMultiplayerPeer.IncomingPacket.new(1, PackedByteArray([1])))
	assert_that(peer._get_available_packet_count()).is_equal(1)

	peer._incoming_packets.append(RelayMultiplayerPeer.IncomingPacket.new(2, PackedByteArray([2])))
	assert_that(peer._get_available_packet_count()).is_equal(2)


func test_broadcast_uses_target_zero() -> void:
	var peer = RelayMultiplayerPeer.new()
	peer._my_peer_id = 1
	peer._target_peer = 0  # Broadcast

	var payload = PackedByteArray([99])
	var result = peer._build_outgoing_frame(payload, RelayMultiplayerPeer.FRAME_CHANNEL_RPC, 0)

	# Target 0 = broadcast
	assert_that(result.slice(0, 4)).is_equal(PackedByteArray([0, 0, 0, 0]))


func test_room_joined_stores_room_code_for_reconnect() -> void:
	# A guest must remember its room code so it can rejoin after a drop.
	var peer = RelayMultiplayerPeer.new()
	peer._pending_code = "ABC123"
	peer._handle_room_joined(2)
	assert_that(peer.get_room_code()).is_equal("ABC123")


func test_is_host_peer_distinguishes_host_and_guest() -> void:
	var host = RelayMultiplayerPeer.new()
	host._handle_room_created("XYZ999", 1)
	assert_that(host.is_host_peer()).is_true()

	var guest = RelayMultiplayerPeer.new()
	guest._pending_code = "XYZ999"
	guest._handle_room_joined(2)
	assert_that(guest.is_host_peer()).is_false()


func test_attempt_reconnect_without_room_code_fails() -> void:
	var peer = RelayMultiplayerPeer.new()
	# No room code yet -> cannot rejoin.
	assert_that(peer.attempt_reconnect()).is_equal(ERR_UNAVAILABLE)


## Regression: the rooms_list listing reply must deliver the rooms and must NOT
## tear the socket down inline — an inline _close() nulled _ws while _poll's
## receive loop was still iterating (null deref; crashed the engine live).
func test_rooms_list_emits_rooms_and_defers_close() -> void:
	var peer = RelayMultiplayerPeer.new()
	var received: Array = []
	peer.rooms_list_received.connect(func(rooms: Array) -> void: received.append(rooms))

	peer._process_control_message('{"type": "rooms_list", "rooms": [{"code": "ABC123", "players": 2}]}')

	assert_that(received.size()).is_equal(1)
	assert_that(received[0].size()).is_equal(1)
	assert_that(received[0][0]["code"]).is_equal("ABC123")
	# The close is DEFERRED — state is still intact right after the handler...
	assert_that(peer._pending_action).is_equal("")
	# ...and fully reset once deferred calls flush (end of frame).
	await get_tree().process_frame
	assert_that(peer.get_connection_status()).is_equal(MultiplayerPeer.CONNECTION_DISCONNECTED)
	assert_that(peer.get_room_code()).is_equal("")


func test_rooms_list_with_empty_array_emits_empty() -> void:
	var peer = RelayMultiplayerPeer.new()
	var received: Array = []
	peer.rooms_list_received.connect(func(rooms: Array) -> void: received.append(rooms))

	peer._process_control_message('{"type": "rooms_list", "rooms": []}')

	assert_that(received.size()).is_equal(1)
	assert_that(received[0].is_empty()).is_true()


## Regression: _disconnect_peer MUST be overridden (the engine errors otherwise) so the
## host's failed-handshake kick actually completes. The relay has no host-kick message, so
## the override drops the peer locally: forget it + emit peer_disconnected for SceneMultiplayer.
func test_disconnect_peer_emits_and_forgets() -> void:
	var peer = RelayMultiplayerPeer.new()
	peer._my_peer_id = 1
	peer._known_peers[3] = true
	var disconnected: Array = []
	peer.peer_disconnected.connect(func(id: int) -> void: disconnected.append(id))

	peer._disconnect_peer(3, false)

	assert_that(disconnected).is_equal([3])
	assert_that(peer._known_peers.has(3)).is_false()


## Never disconnect ourselves or an invalid id — on a client, emitting peer_disconnected(1)
## would trigger server_disconnected and tear the whole session down.
func test_disconnect_peer_ignores_self_and_invalid() -> void:
	var peer = RelayMultiplayerPeer.new()
	peer._my_peer_id = 1
	var disconnected: Array = []
	peer.peer_disconnected.connect(func(id: int) -> void: disconnected.append(id))

	peer._disconnect_peer(1, false)   # self (host id)
	peer._disconnect_peer(0, false)   # invalid

	assert_that(disconnected.is_empty()).is_true()


## Guard: the wall-clock send budget (steady rate + a full burst) must stay under the relay
## server's RATE_LIMIT_MESSAGES_PER_SECOND (300). A per-frame cap once scaled with fps and
## blew past it on high-refresh displays — this invariant fails loudly if someone re-raises it.
func test_send_rate_cap_stays_under_relay_limit() -> void:
	var steady := RelayMultiplayerPeer.MAX_SENDS_PER_SECOND
	var burst := RelayMultiplayerPeer.SEND_BURST_MAX
	assert_that(steady + burst < 300.0).is_true()


## Regression: a reconnect that runs past RECONNECT_TIMEOUT emits relay_reconnect_failed from inside _poll, and the
## game's handler leaves the room right there (internet_lobby.disconnect_internet_game -> leave_room -> _close), which
## nulls _ws inside the emit. _poll then called get_ready_state() on the closed socket: SCRIPT ERROR on every timed-out
## reconnect (acceptance run 23.10.). The poll must return cleanly instead.
func test_timed_out_reconnect_whose_handler_leaves_never_touches_the_closed_socket() -> void:
	var peer = RelayMultiplayerPeer.new()
	peer._room_code = "ABC123"
	peer._ws = WebSocketPeer.new()
	peer._is_reconnecting = true
	peer._reconnect_start_ms = Time.get_ticks_msec() - int(RelayMultiplayerPeer.RECONNECT_TIMEOUT * 1000.0) - 1000
	var reasons: Array = []
	peer.relay_reconnect_failed.connect(func(reason: String) -> void:
		reasons.append(reason)
		peer.leave_room())   # what the game does on a failed reconnect
	@warning_ignore("redundant_await")   # the interface declares is_success() plainly; the impl is a coroutine
	await assert_error(func() -> void: peer._poll()).is_success()
	assert_array(reasons).is_equal(["timed out"])
	assert_object(peer._ws).is_null()
	assert_that(peer.get_connection_status()).is_equal(MultiplayerPeer.CONNECTION_DISCONNECTED)


func _hears(peer: RelayMultiplayerPeer, type: String, id := 0) -> void:
	peer._process_control_message(JSON.stringify({"type": type, "peer_id": id, "code": "ABC123"}))


## A guest comes into the room. The relay names who is there before it acks the heartbeat behind the join: a host who is not
## named is away, and their return is told like every other one, so that this guest announces itself again. `here`: the usual
## join, where nothing of this happens.
func test_a_guest_who_came_in_without_the_host_hears_of_their_return(here: bool, test_parameters := [[false], [true]]) -> void:
	var peer := RelayMultiplayerPeer.new()
	peer._pending_code = "ABC123"
	var heard: Array = []
	peer.host_paused.connect(func() -> void: heard.append("paused"))
	peer.host_rejoined.connect(func() -> void: heard.append("back"))
	_hears(peer, "room_joined", 2)
	_hears(peer, "peer_connected", 3)
	if here:
		_hears(peer, "peer_connected", 1)
	_hears(peer, "heartbeat_ack")
	_hears(peer, "heartbeat_ack")
	assert_array(heard).is_equal([] if here else ["paused"])
	if not here:
		_hears(peer, "peer_connected", 1)
		assert_array(heard).is_equal(["paused", "back"])

## A returning guest knew the host and other guests before the drop. Whoever the relay does not name before the
## heartbeat behind the join returns has left meanwhile: the guest drops them before the roster settles.
func test_a_returning_guest_misses_who_has_left() -> void:
	var peer := RelayMultiplayerPeer.new()
	peer._pending_code = "ABC123"
	peer._known_peers = {1: true, 3: true}
	var heard: Array = []
	peer.peer_left.connect(func(id: int) -> void: heard.append("left:%d" % id))
	peer.peer_disconnected.connect(func(id: int) -> void: heard.append("gone:%d" % id))
	peer.room_roster_settled.connect(func() -> void: heard.append("settled"))
	_hears(peer, "room_joined", 2)
	_hears(peer, "peer_connected", 1)
	_hears(peer, "heartbeat_ack")
	assert_array(heard).override_failure_message(
		"a known guest not named after the rejoin must leave before the roster settles").is_equal(["left:3", "gone:3", "settled"])
	assert_bool(peer.is_known_peer(3)).is_false()
	assert_bool(peer.is_known_peer(1)).is_true()
	assert_bool(peer.has_unnamed_peers()).is_false()


## Guards for that expectation: a known peer the relay names stays, a new peer named during the rejoin is added,
## and a missing host still pauses as before.
func test_a_returning_guest_keeps_named_known_peers_and_adds_new_ones() -> void:
	var peer := RelayMultiplayerPeer.new()
	peer._pending_code = "ABC123"
	peer._known_peers = {1: true, 3: true}
	var left: Array = []
	var joined: Array = []
	var settled := [0]
	peer.peer_left.connect(func(id: int) -> void: left.append(id))
	peer.peer_connected.connect(func(id: int) -> void: joined.append(id))
	peer.room_roster_settled.connect(func() -> void: settled[0] += 1)
	_hears(peer, "room_joined", 2)
	_hears(peer, "peer_connected", 1)
	_hears(peer, "peer_connected", 3)
	_hears(peer, "peer_connected", 4)
	_hears(peer, "heartbeat_ack")
	assert_array(left).override_failure_message("a named known peer must not be reported as left").is_empty()
	assert_array(joined).is_equal([1, 3, 4])
	assert_int(settled[0]).is_equal(1)
	assert_bool(peer.has_unnamed_peers()).is_false()
	assert_bool(peer.is_known_peer(3)).is_true()
	assert_bool(peer.is_known_peer(4)).is_true()


func test_a_returning_guest_still_pauses_when_the_host_is_missing() -> void:
	var peer := RelayMultiplayerPeer.new()
	peer._pending_code = "ABC123"
	peer._known_peers = {1: true, 3: true}
	var heard: Array = []
	peer.host_paused.connect(func() -> void: heard.append("paused"))
	peer.peer_left.connect(func(id: int) -> void: heard.append("left:%d" % id))
	_hears(peer, "room_joined", 2)
	_hears(peer, "peer_connected", 3)
	_hears(peer, "heartbeat_ack")
	assert_array(heard).is_equal(["paused"])
	assert_bool(peer.is_known_peer(3)).is_true()
	assert_bool(peer.has_unnamed_peers()).is_false()


## After a relay restart guest 2 is back before guest 3: 3 leaves the roster at the rejoin, and when the
## relay names the guest again it is a new peer number, added like any new peer.
func test_a_guest_missed_on_the_return_is_added_normally_when_named_later() -> void:
	var peer := RelayMultiplayerPeer.new()
	peer._pending_code = "ABC123"
	peer._known_peers = {1: true, 3: true}
	var heard: Array = []
	peer.peer_left.connect(func(id: int) -> void: heard.append("left:%d" % id))
	peer.peer_disconnected.connect(func(id: int) -> void: heard.append("gone:%d" % id))
	peer.peer_connected.connect(func(id: int) -> void: heard.append("here:%d" % id))
	peer.room_roster_settled.connect(func() -> void: heard.append("settled"))
	_hears(peer, "room_joined", 2)
	_hears(peer, "peer_connected", 1)
	_hears(peer, "heartbeat_ack")
	assert_array(heard).override_failure_message(
		"the departed guest must leave before the roster settles").is_equal(["here:1", "left:3", "gone:3", "settled"])
	assert_bool(peer.is_known_peer(3)).is_false()
	heard.clear()
	_hears(peer, "peer_connected", 4)
	_hears(peer, "heartbeat_ack")
	assert_array(heard).override_failure_message(
		"a guest named again with a new number after leaving the stale roster must be added like any new peer").is_equal(["here:4"])
	assert_bool(peer.is_known_peer(4)).is_true()
	assert_bool(peer.is_known_peer(3)).is_false()
	assert_bool(peer.has_unnamed_peers()).is_false()


## The host comes back into the room that has been kept: a guest who is not named has left meanwhile, and that counts as
## leaving now. In a room that had to be opened again everybody has their own way back first, as long as a lost link has.
func test_a_host_who_is_back_misses_who_has_left(opened_again: bool, test_parameters := [[false], [true]]) -> void:
	var peer := RelayMultiplayerPeer.new()
	_hears(peer, "room_created", 1)
	_hears(peer, "peer_connected", 2)
	_hears(peer, "peer_connected", 3)
	_hears(peer, "heartbeat_ack")
	var left: Array = []
	peer.peer_left.connect(func(id: int) -> void: left.append(id))
	peer._is_reconnecting = true
	_hears(peer, "room_created" if opened_again else "room_rejoined_host", 1)
	_hears(peer, "peer_connected", 3)
	_hears(peer, "heartbeat_ack")
	assert_array(left).is_equal([] if opened_again else [2])
	if opened_again:   # no answer of the relay is waited for
		var opened := peer._unnamed_until_ms - int(RelayMultiplayerPeer.RECONNECT_TIMEOUT * 1000.0)
		peer._miss_late(opened + 24900)
		assert_array(left).is_empty()
		peer._miss_late(opened + 25000)
	assert_array(left).is_equal([2])
	assert_bool(peer.is_known_peer(2)).is_false()
	assert_bool(peer.is_known_peer(3)).is_true()
	_hears(peer, "heartbeat_ack")
	assert_array(left).is_equal([2])


## The host's link breaks again before the time to come back is over (`opened_again`), or before the relay has answered in a room
## that was kept. The first time a player who has not come is gone with the link, and is not expected anew. The second time
## nobody knows yet who is there.
func test_a_host_who_is_cut_off_again_expects_nobody_anew(opened_again: bool, test_parameters := [[true], [false]]) -> void:
	var peer := RelayMultiplayerPeer.new()
	_hears(peer, "room_created", 1)
	_hears(peer, "peer_connected", 2)
	_hears(peer, "peer_connected", 3)
	var heard: Array = []
	peer.peer_left.connect(func(id: int) -> void: heard.append(id))
	peer.relay_connection_lost.connect(func() -> void: heard.append("cut"))
	peer._on_connection_lost()
	peer._is_reconnecting = true
	_hears(peer, "room_created" if opened_again else "room_rejoined_host", 1)
	_hears(peer, "peer_connected", 3)
	peer._on_connection_lost()
	assert_array(heard).is_equal(["cut", 2, "cut"] if opened_again else ["cut", "cut"])
	peer._is_reconnecting = true
	_hears(peer, "room_created", 1)
	assert_array(peer._unnamed).is_equal([3] if opened_again else [2, 3])
	if opened_again:
		_hears(peer, "peer_connected", 3)
		peer._miss_late(peer._unnamed_until_ms)
		assert_array(heard).override_failure_message("gone twice").is_equal(["cut", 2, "cut"])
		_hears(peer, "peer_connected", 2)   # late, like everybody who comes into a room
		assert_bool(peer.is_known_peer(2)).is_true()
