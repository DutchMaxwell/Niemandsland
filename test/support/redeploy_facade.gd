extends RefCounted
## Test facade for the Start button (the private-access gate counts `_main._...` outside test/support/ only).


static func press_start(main: Node) -> void:
	main._on_start_game_pressed()


## What a load does before it replaces the table.
static func load_replaces_table(main: Node) -> void:
	main._on_load_replacing_table()


static func press_next_round(main: Node) -> void:
	main._on_next_round()


## The side that activates next, as the two-human turn holds it.
static func turn_to(main: Node, slot: int) -> void:
	main._apply_turn_token(slot)


## Against the computer: who won the deployment roll-off, and an objective the computer's pass is drawn to.
static func roll_off(main: Node, fsm: Dictionary) -> void:
	main._solo_deploy_fsm = fsm


static func objective_at(main: Node, at: Vector2) -> void:
	main.solo_controller._deploy_objectives = [at]


## The computer still has a unit queued and a player starts fighting: the game-start fill-up deploys the rest and starts.
## Returns how many units the computer had queued.
static func begin_with_the_computer_queued(main: Node) -> int:
	var queued: int = main.solo_controller.deploy_begin(Rect2(-0.6, -0.6, 1.2, 0.5), [], Callable(), Callable(), 7)
	main._solo_ensure_playing_phase()
	return queued


## A Re-Deployment answer arriving from `peer`, with player 2 sitting at peer 7.
static func answer_from(main: Node, peer: int, pid: int, unit_id: String) -> void:
	main.network_manager.peer_to_slot[7] = 2
	main._redeploy_setup.apply_remote(main, {"pid": pid, "unit": unit_id}, peer)


## The newest toast text, shown or already faded.
static func last_toast(main: Node) -> String:
	return main._solo_toast.text if main._solo_toast != null else ""


## A Re-Deployment answer as the other machine's `redeploy_step` delivers it.
static func remote_answer(main: Node, step: Dictionary, from_peer: int) -> void:
	main._redeploy_setup.apply_remote(main, step, from_peer)


## Record a unit's deployment zone on the controller, as guided deployment does.
static func record_zone(main: Node, unit: GameUnit, zone: Rect2) -> void:
	main.solo_controller._deploy_zone_of[unit] = zone


## Run the game-start Re-Deployment pass directly (the online co-op transition path).
static func run_start_redeployment(main: Node, opener: int = 0) -> void:
	main._solo_run_redeployment(opener)


## Ask the Re-Deployment setup gate directly for a given online slot.
static func refuses_start(main: Node, slot: int) -> bool:
	return main._redeploy_setup.refuses_start(main, slot)


## The Re-Deployment answers this table counts, [side, unit_id] each.
static func set_answers(main: Node, answers_given: Array) -> void:
	main._redeploy_setup.restore(answers_given)


static func answers(main: Node) -> Array:
	return main._redeploy_setup.snapshot()


## The online co-op question as the host's room state carries it, and what this table holds of it.
static func restore_question(main: Node, state: Dictionary) -> void:
	main._redeploy_setup.restore_coop(main, state)


static func coop_redeploy_state(main: Node) -> Dictionary:
	return main._redeploy_setup.coop_state()


static func broadcast_room(main: Node) -> void:
	main._broadcast_coop_room_state()


static func select_objects(main: Node, objs: Array) -> void:
	main.object_manager._deselect_all()
	for o in objs:
		main.object_manager._add_to_selection(o)


static func capture_checkpoint(main: Node) -> Variant:
	return main._checkpoint.capture(main)


static func restore_checkpoint(main: Node, saved: Variant) -> void:
	main._checkpoint.restore(main, saved)


static func checkpoint_lost(main: Node) -> bool:
	return bool(main._checkpoint.lost)


static func deploy_strip_text(main: Node) -> String:
	return main._solo_deploy_ui_label.text if main._solo_deploy_ui_label != null and main._solo_deploy_ui != null and main._solo_deploy_ui.visible else ""


## The host's room state as a host without the question sends it, delivered to `guest`.
static func deliver_room_without_question(host: Node, guest: Node) -> void:
	var state: Dictionary = host._build_coop_room_state()
	state.erase("redeploy_coop")
	guest._apply_coop_room_state(state)
