extends RefCounted
## Test facade for co-op team-side setup, sync and persistence (keeps main.gd private calls inside test/support/).


static func toggle_ai_seat(main: Node, pressed: bool, seat: int) -> void:
	main._on_solo_ai_toggled(pressed, seat)


static func deliver_command(main: Node, cmd_type: String, payload: Variant, from_peer: int = 1) -> void:
	await main._on_network_command(cmd_type, payload, from_peer)


static func push_state_to_peer(main: Node, peer_id: int) -> void:
	main._sync_state_to_peer(peer_id)


static func notify_disconnected(main: Node) -> void:
	main._on_network_disconnected()


static func notify_player_left(main: Node, peer_id: int) -> void:
	main._on_player_left(peer_id)


static func settle_room_after_load(main: Node) -> void:
	main._settle_room_after_load()


static func peer_version_validated(main: Node, peer_id: int) -> void:
	main._on_peer_version_validated(peer_id)


static func sync_loaded_state_to_clients(main: Node) -> void:
	main._sync_loaded_state_to_clients()
