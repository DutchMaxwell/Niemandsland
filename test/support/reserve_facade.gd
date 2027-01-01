extends RefCounted
## Test facade for the mission reserve round-start beat (the private-access gate counts `_main._...` outside
## test/support/ only): tests ask here instead of calling main.gd's privates.


static func reserves_lost(main: Node, round_number: int) -> void:
	main._solo_recycle_reserves_lost(round_number)


static func mission_reserve_rolls(main: Node, round_number: int) -> void:
	await main._solo_mission_reserve_rolls(round_number)


## Opens the human's round-start Ambush prompt for `pool` (not awaited: it waits on the buttons).
static func open_human_ambush_prompt(main: Node, round_number: int, pool: Array) -> void:
	main._solo_ambush_human_turn(round_number, pool)


static func prompt_text(main: Node) -> String:
	return main._solo_deploy_ui_label.text if main._solo_deploy_ui_label != null else ""


## "✓ Unit placed": hands the placed reserve units over.
static func confirm_placed(main: Node) -> void:
	main._solo_deploy_ui_btn1.pressed.emit()


## "None this round - keep waiting": closes the prompt and releases the placement lock.
static func keep_waiting(main: Node) -> void:
	main._solo_deploy_ui_btn2.pressed.emit()


## Every model of `gu` dies and the table hears it (the battle-log death signal, as a volley parks its casualties).
static func destroy_unit(main: Node, gu: GameUnit) -> void:
	for m in gu.models:
		(m as ModelInstance).is_alive = false
	main._on_battle_log_dead((gu.models[0] as ModelInstance).node, true)


## The host's set-aside of off-table Ambush units (online: both sides, the flag synced to the guest).
## `release`: a start caller (Ready/Start gate, host's post-entry pass), never an automation switch.
static func set_aside_offtable_ambush(main: Node, release := false) -> void:
	main._set_aside_offtable_ambush(release)


## The host's round-start Ambush handshake for an online room, `opener` first.
static func online_ambush_arrivals(main: Node, round_number: int, opener: int) -> void:
	await main._online_ambush_arrivals(round_number, opener)


## D7-M: the human mission reserve judge (main.gd adapter, core door mission_reserve_judge): the refusal text, "" = fine.
static func reserve_arrival_violation(main: Node, placed: Array) -> String:
	return main._solo_reserve_arrival_violation(placed)


## The catalog reserves entry of the running roles mission ({} = none) and the board size the zones are cut for.
static func reserve_cfg(main: Node) -> Dictionary:
	return main._solo_reserve_cfg()


static func deploy_board_in(main: Node) -> Vector2:
	return main._deploy_board_in()


## The table's Start Game / Ready button (its deployment gate and the Start-Game set-aside included).
static func press_start(main: Node) -> void:
	main._on_start_game_pressed()


## The running mission by catalog id ("" = Duel), as a save or the mission picker sets it.
static func set_mission(main: Node, mission_id: String) -> void:
	main._solo_mission_id = mission_id


## The online owner's side of the Ambush handshake (the host's `request_ambush_turn` arrived): its own prompt over
## the reserves the core door arrival_turn names ready (not awaited: it waits on the buttons).
static func online_owner_turn(main: Node, round_number: int, slot: int) -> void:
	main._online_ambush_owner_turn({"round": round_number, "slot": slot})


## "Unit placed" on the open reserve prompt (no prompt built: nothing to press).
static func unit_placed(main: Node) -> void:
	if main._solo_deploy_ui_btn1 != null:
		main._solo_deploy_ui_btn1.pressed.emit()


## Whether the reserve prompt stands on screen.
static func prompt_open(main: Node) -> bool:
	return main._solo_deploy_ui != null and is_instance_valid(main._solo_deploy_ui) and main._solo_deploy_ui.visible


## The host's Next Round (an online room: the advance and its round-start beats).
static func next_round(main: Node) -> void:
	await main._do_next_round()


## Begin the real round-start turns without waiting on the owner's buttons.
static func local_arrivals(main: Node, round_number: int, opener: int, solo: bool) -> void:
	if solo:
		main._solo_ai_took_last_activation = opener == main.solo_controller.human_slot
		main._solo_alternate_ambush_arrivals(round_number)
	else:
		main._hotseat_ambush_arrivals(round_number, opener)


static func set_arrival_objective(main: Node, objective: Vector2) -> void:
	main.solo_controller._deploy_objectives = [objective]


static func still_on_tray(main: Node, slot: int) -> Array:
	return main._units_still_on_tray(slot)


static func deployed_count(main: Node, slot: int) -> int:
	return main._deployed_count(slot, main._table_rect())


## Why a unit (or a joined hero's host) cannot act or move now, "" = not in reserve.
static func refusal_text(main: Node, gu: GameUnit) -> String:
	return main._reserve_refusal_text(gu)


## Whether the unit's host is in the open arrival prompt's pool.
static func in_arrival_pool(main: Node, gu: GameUnit) -> bool:
	return main._arrival_pool_ids.has(main._solo_combat_unit(gu).unit_id)


## Presses the movement-cap button `mode` (Advance / Rush / Charge) as the player does.
static func press_movement_cap(main: Node, mode: int) -> void:
	(main._movement_cap_buttons[mode] as Button).pressed.emit()


## The radial menu's activation signal, as the table hears it for `gu`.
static func human_activated(main: Node, gu: GameUnit) -> void:
	await main._on_solo_human_activated(gu)


static func start_round(main: Node, opener: int) -> void:
	main._hotseat_start_round(opener)


static func solo_round_start(main: Node, round_number: int) -> void:
	main._solo_round_start(round_number)


## Begin the solo round through the caller that also chooses who activates first.
static func solo_round_and_opener(main: Node) -> void:
	main._solo_start_round_and_open()


static func release_seat(main: Node, slot: int) -> void:
	main._solo_release_slot_to_human(slot)


static func awaiting_answer(main: Node) -> bool:
	return not main._ambush_turn_waiters.is_empty()


## The number of the host's newest arrival question: an answer carries it back.
static func newest_ask(main: Node) -> int:
	var asks: Variant = main.get("_ambush_asks")
	return asks if asks is int else 0


## Read the actual token. The table displays P1 by default even if start_round never ran.
static func round_opener(main: Node) -> int:
	return main._hotseat_turn.side_on_turn


## Use the same online seats for the selection filter and the round-start question.
static func connect_drag_owner(main: Node, net: Node) -> void:
	main.object_manager._network_manager = net


static func rapid_ambush_round_one(main: Node) -> void:
	main._hotseat_rapid_ambush_round_one()


## The game starts as the last player's Start does it: round 1's Rapid Ambush arrivals and the Growth sweep they hold back.
static func begin_round_one(main: Node) -> void:
	main._solo_growth_one_owed = true
	main._solo_begin_rapid_ambush_round_one()


## The computer's reserves, as its deployment lists them.
static func hold_for_ai(main: Node, units: Array) -> void:
	for unit: GameUnit in units:
		unit.unit_properties["ambush_reserve"] = true
		main.solo_controller.ambush_reserve.append(unit)


## Whether the computer is placing or activating now.
static func computer_busy(main: Node) -> bool:
	return main._solo_ai_busy


## The units of `slot` the arrival step offers.
static func held_of(main: Node, slot: int) -> Array:
	return main._arrival_held_of(slot)


## The held units of `slot` the core arrival step at `round_number` offers that seat (mode hotseat/online).
static func ready_in_round(main: Node, round_number: int, slot: int, mode: String) -> Array:
	var held: Array = main._arrival_held_of(slot)
	var step: Dictionary = main._arrival_ask(round_number, slot, 0, {slot: held}, {}, 0, null, mode)
	return main._arrival_ready_units(step, held)


## A guest has answered the host's question: the units it named, [] before its answer.
static func guest_named(t: SkirmishTable) -> Array:
	var answers: Array = t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "ambush_turn_done")
	return [] if answers.is_empty() else answers.back().p.get("units", [])


## The host's word when it takes that arrival: `unit` is there at every table, at the guest's too.
static func host_takes(t: SkirmishTable, unit: GameUnit) -> void:
	var heard := Callable(t.main, "_on_remote_unit_visibility_updated")
	if not t.net.remote_unit_visibility_updated.is_connected(heard):
		t.net.remote_unit_visibility_updated.connect(heard)
	t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": "sync_unit_visible", "a": [unit.unit_id, true, false]}, t.net.table_number.wire()))
