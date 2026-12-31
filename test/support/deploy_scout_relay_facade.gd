extends RefCounted
## Test facade for deployment scout identity and relay roster settlement.


static func begin_deploy_side(main: Node, ai_edge: Variant = "neg_z") -> void:
	main._solo_deploy_fsm = {
		"phase": "main",
		"winner_is_ai": false,
		"human_out": false,
		"human_scouts": PackedStringArray(),
		"w": 72.0,
		"d": 48.0,
		"seed": 7,
	}
	await main._solo_deploy_begin_side(ai_edge)


static func deploy_fsm(main: Node) -> Dictionary:
	return main._solo_deploy_fsm


static func deploy_presence(main: Node, seat: int = -1) -> Dictionary:
	return main._solo_deploy_presence(seat)


static func attach_relay(lobby: Node, known_peers: Dictionary) -> RelayMultiplayerPeer:
	var relay := RelayMultiplayerPeer.new()
	relay._known_peers = known_peers.duplicate()
	lobby.relay_peer = relay
	lobby._connect_recovery_signals()
	return relay


static func relay_control(relay: RelayMultiplayerPeer, msg: Dictionary) -> void:
	relay._process_control_message(JSON.stringify(msg))


static func relay_close(relay: RelayMultiplayerPeer) -> void:
	relay._close()
