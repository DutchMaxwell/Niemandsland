extends RefCounted
## The doors into scripts/main.gd that the deployment-sides suite uses: one place to change when they move.


static func fsm(main: Node) -> Dictionary:
	return main._solo_deploy_fsm


static func set_fsm(main: Node, state: Dictionary) -> void:
	main._solo_deploy_fsm = state


static func press_start_deployment(main: Node) -> void:
	await main._on_solo_deploy_pressed()


static func flip_zone_colours(main: Node, on: bool) -> void:
	main._on_deployment_flip_toggled(on)


static func check_loaded_zones(main: Node) -> void:
	main._sync_loaded_zone_check()


static func clear_table(main: Node) -> void:
	await main._do_clear_all()


static func release_slot_to_human(main: Node, slot: int) -> void:
	main._solo_release_slot_to_human(slot)


static func push_state_to(main: Node, peer: int) -> void:
	main._sync_state_to_peer(peer)


static func receive_state(main: Node, state: Dictionary) -> void:
	await main._rpc_sync_game_state(state)


## What Re-Deployment asks the computer for: its markers and the units with a recorded set-up zone.
## The loaded file could not say where the guide stood.
static func loaded_guide_lost(main: Node) -> bool:
	return main._checkpoint.lost


static func computer_memory(main: Node) -> Array:
	var sc: SoloController = main.solo_controller
	var ids: Array = sc._deploy_zone_of.keys().map(func(u: GameUnit) -> String: return u.unit_id)
	ids.sort()
	return [sc._deploy_objectives.duplicate(), ids]
