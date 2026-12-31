extends RefCounted
## Drive session transitions and inspect local turn ownership through one test facade.


static func reconnecting(main: Node) -> bool:
	return main._is_reconnecting


static func runs_turns(main: Node) -> bool:
	return main._turn_is_host()


static func end_session(main: Node) -> void:
	main._end_online_session()


static func host_left(main: Node) -> void:
	main._on_peer_session_ended(1, main._peer_display_name(1))


static func link_lost(main: Node) -> void:
	main._on_network_disconnected()


static func finish_activation(main: Node, unit: GameUnit) -> void:
	await main._solo_finish_human_activation(unit)
