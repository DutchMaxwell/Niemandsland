extends RefCounted
## Test facade for the deployment roll-off (solo strip + online button). The private-access gate counts every
## `main._x` a test writes; keep those accesses here so an extraction out of main.gd moves this one file.


var _main: Node


func _init(main: Node) -> void:
	_main = main


## The guided solo deployment's phase ("rolloff" while it waits for the button).
func solo_phase() -> String:
	return str(_main._solo_deploy_fsm.get("phase", ""))


func solo_winner_is_ai() -> Variant:
	return _main._solo_deploy_fsm.get("winner_is_ai")


## Put the guided deployment into a given state (a running roll-off, or a finished deployment).
func set_solo_fsm(fsm: Dictionary) -> void:
	_main._solo_deploy_fsm = fsm


func show_human_turn() -> void:
	_main._solo_deploy_show_human_turn()


func press_start_game() -> void:
	_main._start_game_button.pressed.emit()


func start_gate_refuses() -> bool:
	return _main._deployment_gate_refuses_start()


func ai_busy() -> bool:
	return _main._solo_ai_busy


## The mission the Solo panel's picker armed for this game ("" = Duel).
func arm_mission(mission_id: String) -> void:
	_main._solo_mission_id = mission_id


func choose_solo_role(role: String, human_roll: int, ai_roll: int) -> void:
	_main._solo_roles_chosen(role, human_roll, ai_roll)


## The solo toast's text while it shows ("" when hidden or never shown).
func toast_text() -> String:
	return _main._solo_toast.text if _main._solo_toast != null and _main._solo_toast.visible else ""


## The deployment strip's go-on button (null before the strip is first shown).
func strip_button() -> Button:
	return _main._solo_deploy_ui_btn1


func strip_text() -> String:
	return _main._solo_deploy_ui_label.text if _main._solo_deploy_ui_label != null else ""


## Press the strip's go-on button and await the roll-off coroutine it starts.
func press_strip() -> void:
	_main._solo_deploy_ui_btn1.pressed.emit()


## The strip's second button ("Take the other zone" at the side question).
func press_other() -> void:
	_main._solo_deploy_ui_btn2.pressed.emit()


## A restored table drops its open aura card; the partner's next frame opens a new one.
func close_aura_picks() -> void:
	_main._close_aura_picks()


## The online roll-off's applied result on this table (empty before).
func online_result() -> Dictionary:
	return _main._roll_off.result if _main._roll_off != null else {}


## Put a finished online roll-off result on this table (the Automatic room reopens its aura card by it).
func set_online_result(result: Dictionary) -> void:
	_main._roll_off_wire().result = result.duplicate(true)


func deploy_first_slot() -> int:
	return _main._deploy_first_slot


## This table becomes another machine: its roll-off state starts empty again.
func forget_roll_off() -> void:
	_main._roll_off = null
	_main._deploy_first_slot = 0


## A frame from the command channel reaches this table's receiver.
func deliver(type: String, payload: Variant, from_peer: int) -> void:
	_main._on_network_command(type, payload, from_peer)


func refresh_phase_ui() -> void:
	_main._update_game_phase_ui()


## Tick `slot` as NACHTMAHR's seat (the Solo panel's tick).
func tick_ai(slot: int) -> void:
	_main._on_solo_ai_toggled(true, slot)


## The Solo panel's "Start Deployment".
func press_start_deployment() -> void:
	await _main._on_solo_deploy_pressed()


## The host's full-state push to `peer` (main._sync_state_to_peer).
func sync_state_to_peer(peer: int) -> void:
	_main._sync_state_to_peer(peer)


## A guest adopts a full-state push (main._rpc_sync_game_state); await it for the whole rebuild.
func adopt_state(state: Dictionary) -> void:
	await _main._rpc_sync_game_state(state)


## The guided solo deployment's state (read-only use: phase_i, phase_left, ...).
func solo_fsm() -> Dictionary:
	return _main._solo_deploy_fsm


## Starts the side-by-side placement after the roll-off (`ai_first`: the AI places first).
func begin_side(ai_first: bool) -> void:
	await _main._solo_deploy_begin_side(ai_first)


## The human's "this unit is placed" hand-over.
func human_done_one() -> void:
	var seat: int = _main._deploy_local_press_seat()
	_main._solo_deploy_human_done_one(seat, _main._solo_deploy_presence(seat)["placed"])


## The deploy gate refusal text for one of the human's units ("" = the gates admit it).
func human_gate_violation(gu: GameUnit) -> String:
	return _main._solo_human_gate_violation(gu)


## The phase-zone refusal text for one of the human's units ("" = the phase zone admits it).
func phase_zone_violation(gu: GameUnit) -> String:
	return _main._solo_phase_zone_violation(gu)


## Choose the edge relative to the colours currently on the table.
func pick_side(swap: bool) -> void:
	await _main._solo_deploy_pick_side(swap)


## Choose one of the four table edges (AoFS any-edge deployment).
func pick_edge(edge: String) -> void:
	await _main._solo_deploy_pick_edge(edge)


## Open the roll-off winner's deployment-edge prompt.
func show_side_prompt(you_roll: int, ai_roll: int) -> void:
	_main._solo_deploy_side_prompt(you_roll, ai_roll)


## The labels of the visible strip buttons, left to right.
func strip_button_texts() -> Array:
	var texts: Array = []
	for b: Button in [_main._solo_deploy_ui_btn1, _main._solo_deploy_ui_btn2,
			_main._solo_deploy_ui_btn3, _main._solo_deploy_ui_btn4]:
		if b != null and b.visible:
			texts.append(b.text)
	return texts


## Seed the local host's roll-off (the hotseat/online host draws from it) when the wire supports it.
func seed_roll_off(seed_value: int) -> bool:
	var wire: Variant = _main._roll_off_wire()
	if wire == null or not wire.has_method("seed_with"):
		return false
	wire.call("seed_with", seed_value)
	return true


## The dice the wire has revealed so far (empty before the first press).
func roll_off_shown() -> Array:
	if _main._roll_off == null:
		return []
	var v: Variant = _main._roll_off.get("shown")
	return v if v is Array else []


func points_advice_text() -> String:
	return _main._solo_points_advice_text()


func apply_mission(layout_seed: int = 0) -> void:
	_main._solo_apply_mission_if_chosen(layout_seed)


## The core objective layout the table draws for a mission (`ai_slots` place by the Solo & Co-op
## procedure from its rules epoch on); returns the core's stamp.
func place_core_layout(mission_id: String, layout_seed: int, ai_slots: Array) -> Dictionary:
	return _main._solo_place_core_layout(MissionCatalog.get_mission(mission_id), layout_seed, ai_slots)


func set_solo_roles(winner_slot: int, winner_role: String) -> void:
	_main._solo_roles_set(winner_slot, winner_role)


func assign_secret_markers() -> void:
	_main._solo_secret_markers_assign()


func apply_vip(start: Dictionary, picked: Variant = null) -> void:
	_main._solo_vip_apply(start, picked)


## One AI deployment turn of the guided solo deployment (`alone` = the AI places the rest of its stage).
func ai_deploy_turn(alone: bool = false) -> void:
	_main._solo_deploy_ai_turn(alone)


## The host starts an online game once everybody is ready.
func host_starts_the_game() -> void:
	_main._deployment_gate_refuses_start()   # the Ready press asks it: it sets the Ambush units aside
	_main.opr_army_manager.start_game()


## "Clear Table" after its confirmation.
func clear_table() -> void:
	await _main._do_clear_all()
