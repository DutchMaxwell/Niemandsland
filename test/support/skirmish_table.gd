class_name SkirmishTable
extends RefCounted
## Feature-test facade for the skirmish systems (gff / aofs) on the real table: one booted main.tscn in a seat, units
## built over ParityTable, the battle log tapped, the card's doors pressed, a pending rules epoch pinned on record.
## No rule logic lives here: a feature test asserts what a player sees, this file only sets the table up.
##
## Seats: "H" hot-seat (two humans, no AI seat), "S" human (slot 1) vs AI (slot 2), "A" both slots AI,
## "O" an agreed Automatic online room with the transport swapped for `WireNet` (frames land in `net.wire`).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RollLog := preload("res://test/support/roll_log_facade.gd")
const INCH := 0.0254

## The receive doors main connects in _ready ([signal of the manager, main's handler]) that the O seat rewires.
const RECEIVE_DOORS := [["remote_activation_updated", "_on_remote_activation_updated"],
	["turn_state_received", "_on_turn_state_received"], ["command_received", "_on_network_command"],
	["remote_wounds_updated", "_on_remote_wounds_updated"], ["remote_round_advanced", "_on_remote_round_advanced"],
	["remote_regiment_wounds_updated", "_on_remote_regiment_wounds_updated"],
	["player_disconnected", "_on_player_left"], ["remote_spell_mods_updated", "_on_remote_spell_mods_updated"],
	["remote_objective_owner_updated", "_on_remote_objective_owner_updated"], ["left_as_guest", "_on_left_as_guest"],
	["seat_settled", "_on_room_seat_settled"],
	["guest_deployed_unit", "_on_guest_deployed_unit"], ["remote_sort_table_received", "_on_remote_sort_table"]]

## Every epoch a feature test pinned through `need_epoch` (the shipped-epoch gate reads it).
static var pins: Array[int] = []


## The REAL NetworkManager with its transport swapped out (as core_activation_mp_test.gd): every frame lands in `wire`.
class WireNet extends "res://scripts/network_manager.gd":
	var active := true
	var wire: Array = []
	func is_multiplayer_active() -> bool:
		return active
	func _validate_rpc_ready(_context: String = "") -> bool:
		return active
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "to": target_peer, "n": number_for(type, payload)})
		if host_grants and type == "activation_ask" and payload.has("unit"):   # the host's table is not here to answer
			command_received.emit("activation_answer", {"nr": payload["nr"], "no": ""}, 1)
		if host_grants and type == "coordinate_activation":
			command_received.emit("coordinate_answer", payload.merged({"yes": true}), 1)
		return sends
	var sends := true
	var host_grants := true   # these suites play what one table does; whether the host grants a start has a suite of its own
	var human_slots: Array = []   # the slots a human peer plays (their units are asked through the wire)
	func slot_has_human_peer(slot: int) -> bool:
		return human_slots.has(slot)
	func _is_session_host() -> bool:   # asks the tree's multiplayer API too
		return is_host
	var my_peer := 1
	func get_my_peer_id() -> int:
		return my_peer
	var my_slot := 1   # 2 for a guest's table
	func get_my_player_slot() -> int:
		return host_seat if is_host and my_slot == 1 else my_slot   # a case that sets it plays that seat's table
	func seed_host_identity() -> void:
		pass
	func announce_version_to_host() -> void:   # asks the tree's multiplayer API, and this net stands outside the tree
		pass
	func push_roster_to_peer(_peer_id: int) -> void:   # all three ask the tree's multiplayer API, and this net stands outside the tree
		pass
	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass
	func sync_rulers_to_peer(_peer_id: int) -> void:   # asks the tree's absolute /root/Main path, and this net stands outside the tree
		pass
	func broadcast_army_batched(_units: Array[Dictionary], _objects: Array[Array], _player: int, _name: String,
			_rules: Dictionary) -> void:   # the real one waits on the tree's timer between its frames
		pass
	func disconnect_game() -> void:   # the real one needs the tree's multiplayer API; the room is gone all the same
		drop_held_frames()
		var was_guest: bool = not is_host and table_number.known()
		active = false
		is_host = false
		connected_peers.clear()
		peer_to_slot.clear()
		slot_to_peer.clear()
		table_number.leave_room()
		_clear_all_busy_peers()
		if was_guest:
			left_as_guest.emit()

	## What `_process` does with the messages held during a rebuild. This net stands outside the tree, nobody calls it there.
	func hand_out_held() -> void:
		while not _held_frames.is_empty() and not _table_is_rebuilding():
			var held: Array = _held_frames.pop_front()
			_deliver(held[0], held[1])

	## Replay only the requested guest writes on a host without those local properties.
	func replay_on_host(u: GameUnit, keys: Array, keep_previous := false) -> Array:
		var frames := wire.duplicate(true)
		wire.clear()
		for key in keys:
			if not keep_previous:
				u.unit_properties.erase(key)
		is_host = true
		var received := []
		for frame in frames:
			if frame.p is Dictionary and frame.p.get("m") == "sync_unit_property":
				var args: Array = frame.p.a
				if args[0] == u.unit_id and args[1] in keys:
					sync_unit_property(args[0], args[1], args[2])
					received.append(args[1])
			if frame.p is Dictionary and frame.p.get("m") == "sync_unit_embark":   # an exit brings its marks along
				sync_unit_embark.callv(frame.p.a)
				var marks: Dictionary = frame.p.a[3].get("marks", {}).get(u.unit_id, {})
				received.append_array(keys.filter(func(key: String) -> bool: return marks.has(key)))
		return received


var main: Node
var runner: Object
var lines: Array = []
var net: WireNet
var _root_before: Array
var _epoch_before: int
var _real_net: Node
var _tree: SceneTree


## Boot main.tscn for `suite` in `seat`: PLAYING, round 1, instant dice, fast pacing, auto saves, the lesson paused, the log tapped.
static func boot(suite: Node, seat: String, build_controller := true) -> SkirmishTable:
	var t := SkirmishTable.new()
	t._tree = suite.get_tree()
	t._epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	t._root_before = E2EBoot.root_children(t._tree)
	t.runner = suite.scene_runner(E2EBoot.MAIN_SCENE)
	t.main = t.runner.scene()
	await t.runner.simulate_frames(4)
	t._real_net = t.main.network_manager
	t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	t.main.opr_army_manager.current_round = 1
	match seat:
		"H":
			t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
			t.main.solo_ai_slots = {}
			if build_controller:
				SoloHarness.controller(t.main)
		"S":
			SoloHarness.start(t.main, [2], 1)
		"A":
			SoloHarness.start(t.main, [1, 2], 1)
		"O":
			t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
			t.main.solo_ai_slots = {}
			# The suite owns the swapped manager (auto_free): out of the tree, a bare instance counts as an orphan when the
			# test ends - before teardown frees it - and gdUnit's orphan scan then walks its member graph (army manager, main)
			# until the next suite overflows the stack.
			t.net = suite.auto_free(WireNet.new())
			t.net.is_host = true   # this table is the host, slot 1: it owns the turn token
			t.net.token_to_slot = {"tok-1": 1}
			t.net.peer_to_slot = {1: 1}
			t.net.army_manager = t.main.opr_army_manager
			t.main.network_manager = t.net
			t.main.radial_menu_controller.network_manager = t.net
			for pair in RECEIVE_DOORS:   # main wired its receive doors to the real manager in _ready: wire the swapped one
				if t.net.has_signal(pair[0]) and t.main.has_method(pair[1]):
					t.net.connect(pair[0], Callable(t.main, pair[1]))
			if build_controller:
				SoloHarness.controller(t.main)
			t.seed_room([1], RulesAutomation.Level.AUTOMATIC)
			t.main._apply_turn_token(1)
	SoloHarness.instant(t.main)
	SoloHarness.fast(t.main)
	SoloHarness.auto_saves(t.main)
	SoloHarness.lesson_paused(t.main)
	t.main.battle_log.entry_added.connect(t._tap)
	return t


## A clean table in the same seat for the next case (a seed scan, a twin): no units, no turn state, round 1, no lines.
func reset() -> void:
	CoreActivation.reset_all(main)
	main.object_manager._deselect_all()   # no selection may outlive the models freed below
	for u in main.opr_army_manager.game_units.values():
		for m in (u as GameUnit).models:
			(m as ModelInstance).node.queue_free()
	main.opr_army_manager.game_units.clear()
	main._hotseat_turn = null
	main._solo_game_finished = false
	main.opr_army_manager.current_round = 1
	main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	lines.clear()


## A unit of `sys` ("gff" | "aofs") for `player`: `models` in a row 1.2 in apart along z from (x_in, z_in), Quality 4,
## Defense 4, `tough` per model, `weapon` (ParityTable shape; {} = a 24 in rifle, one attack per model), `rules`.
func unit(sys: String, player: int, name: String, models: int, tough: int, x_in: float, z_in: float,
		weapon: Dictionary = {}, rules: Array = []) -> GameUnit:
	var w := weapon if not weapon.is_empty() else {"name": "Rifle", "range_in": 24, "attacks": 1, "count": models, "rules": []}
	var u := ParityTable._make_unit(main, {"player": player, "name": name, "models": models, "x_in": x_in,
		"z_step_in": 1.2, "quality": 4, "defense": 4, "tough": tough, "game_system": sys,
		"faction_folder": "robot_legions", "rules": rules}, w)
	for i in u.models.size():
		var mi := u.models[i] as ModelInstance
		mi.model_index = i
		mi.node.global_position += Vector3(0, 0, z_in * INCH)
		mi.node.set_meta("network_id", 900 + 10 * player + main.opr_army_manager.game_units.size() * 4 + i)
		mi.node.set_meta("model_instance", mi)
		mi.node.set_meta("model_index", i)   # as the game's spawn does: a loaded file links each figure to its model by it
	return u


func _tap(e: Dictionary) -> void:
	lines.append(str(e["text"]))


## How many logged lines begin with `prefix`.
func count(prefix: String) -> int:
	return lines.filter(func(l: String) -> bool: return l.begins_with(prefix)).size()


## The card of `gu` shows the button `text` and its controller door runs (the button's own path: card_face ->
## unit_dock._card_action -> radial_menu_controller). False when the card does not show it (nothing runs then).
func press(gu: GameUnit, text: String) -> bool:
	main.unit_dock.present_unit(gu)
	var shown := false
	for b in main.unit_dock.find_children("*", "Button", true, false):
		if (b as Button).text == text and (b as Button).is_visible_in_tree() and not b.is_queued_for_deletion():
			shown = true
	if not shown:
		return false
	var radial: Node = main.radial_menu_controller
	match text:
		"End activation":
			await radial.card_end_activation(gu)
		"Place for me":
			radial.card_place_for_me(gu)
		"Cancel":
			radial.card_cancel_activation(gu)
		_:
			return false
	return true


## True when `gu`'s presented card shows a visible Label or Button whose text holds `needle`.
func card_shows(gu: GameUnit, needle: String) -> bool:
	main.unit_dock.present_unit(gu)
	for c in main.unit_dock.find_children("*", "Control", true, false):
		if (c is Label or c is Button) and str(c.text).find(needle) != -1 and (c as Control).is_visible_in_tree() \
				and not c.is_queued_for_deletion():
			return true
	return false


## Import the card-list JSON at `path` for `player` through the table's real import door (system check included).
func import_list(path: String, player: int) -> OPRApiClient.OPRArmy:
	var client := OPRApiClient.new()   # a Node: freed here, or the suite reports it as an orphan (CI exit 101)
	var army := client.build_army_offline(JSON.parse_string(FileAccess.get_file_as_string(path)))
	army.player_id = player   # as the import dialog stamps it; the units take their player from the army
	client.free()
	await main._on_opr_army_imported(army, player, false)
	main.opr_army_manager.settle_spawn_drop()   # they stand: a slow machine would still see them falling onto the tray
	await E2EBoot.settle(_tree)
	return army


## The same real import door with a list Dictionary in hand (no file on disk).
func import_data(data: Dictionary, player: int, ai_controlled := false) -> OPRApiClient.OPRArmy:
	var client := OPRApiClient.new()
	var army := client.build_army_offline(data)
	client.free()
	if army == null:
		return null
	army.player_id = player
	await main._on_opr_army_imported(army, player, ai_controlled)
	main.opr_army_manager.settle_spawn_drop()   # they stand: a slow machine would still see them falling onto the tray
	await E2EBoot.settle(_tree)
	return army


## A whole AI-vs-AI game on this table through the table's own both-AI loop, `opener` taking round 1's first turn.
func run_ai_game(opener := 1) -> void:
	await main._solo_run_both_ai_game(opener)
	await E2EBoot.settle(_tree)


## The game-over summary's text as the player reads it, or "" while none stands.
func summary_text() -> String:
	for c in main.get_children():
		if c is CanvasLayer and c.name == "GameOverLayer" and not c.is_queued_for_deletion():
			var label := c.find_child("Summary", true, false) as Label
			return label.text if label != null else ""
	return ""


## Press the visible button whose text is `text` anywhere in the main scene (a board prompt's answer); false if none.
func press_button(text: String) -> bool:
	for b in main.find_children("*", "Button", true, false):
		if (b as Button).text == text and (b as Button).is_visible_in_tree() and not b.is_queued_for_deletion():
			(b as Button).pressed.emit()
			return true
	return false


## A table of `feet` (the size the setup screen hands the table: 4 x 4 ft for the skirmish systems).
func table_feet(feet: Vector2) -> void:
	set_table_feet(main, feet)
	await runner.simulate_frames(2)


## Seeds the tray so its next dice are `faces` (0 = any face but a 1). False = no seed found.
static func next_dice(main_node: Node, faces: Array) -> bool:
	for s in range(1, 100000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if faces.all(func(f: int) -> bool:
			var d := rng.randi_range(1, 6)
			return d == f if f > 0 else d > 1):
			main_node.seed_tray_rng(s)
			return true
	return false


## From here on a die thrown outside instant mode (`SoloHarness.instant`) shows the next face of the tray's seed instead of
## rolling: a suite that leaves instant mode for a question keeps its dice, whatever is thrown before or after the answer.
static func seed_every_throw(main_node: Node) -> void:
	var tray: DiceTray = main_node.dice_roller_control
	tray.roll_started.connect(func() -> void:
		if tray._rolling:
			RollLog.lay.call_deferred(main_node, range(tray.dice_count).map(func(_i: int) -> int: return main_node._tray_rng.randi_range(1, 6))))


## The table size the setup screen hands `main` (feet), for suites that boot the main scene without a SkirmishTable.
static func set_table_feet(main_node: Node, feet: Vector2) -> void:
	main_node._set_table_size(feet)


## The table's Start Game / Ready button (its deployment gate included).
func press_start() -> void:
	main._on_start_game_pressed()
	await E2EBoot.settle(_tree)


## The top bar's Next Round as a player clicks it: refresh its state, press it, then press the confirmation's OK
## button. False when the button is unavailable.
func confirm_next_round() -> bool:
	main._update_round_button()
	var bar := main.get_node("UI/HUD/TopBar") as TopBar
	bar.refresh()
	var button: Button = bar.items()["next"]
	if not button.is_visible_in_tree() or button.disabled:
		return false
	button.pressed.emit()
	await runner.simulate_frames(2)
	var card := SoloHarness.action_confirm(main)
	if card == null:
		return false
	card.ok_button.pressed.emit()
	await runner.simulate_frames(4)
	return true


## A ladder-free x-ledge of the generated board `seed_value` that drops `drop_in` inches: [high, low] cell centres in


## world metres (y = the cell's height), or [] when the board has none. Neither cell is a solid one (a tank cluster or
## a crane foot is no ground to jump from or to).
static func ledge(seed_value: int, drop_in: float) -> Array:
	var core := ClassDB.instantiate("NmlCore") as Object
	var layout: Dictionary = core.call("boardgen_layout_themed", seed_value, "")
	var solid: Array = (core.call("boardgen_tiers", seed_value, "") as Dictionary)["solid_cells"]
	var nx := int(layout["nx"])
	var cell := float(layout["cell_in"])
	var cells: Array = layout["cells"]
	var lv: Array = layout["level_in"]
	var ladders := {}
	for c in layout["connectors"]:
		ladders[[int(c["low"]), int(c["high"])]] = true
	for i in cells.size():
		if i % nx + 1 >= nx:
			continue
		var a := int(cells[i]["level"])
		var b := int(cells[i + 1]["level"])
		if a <= b or ladders.has([i + 1, i]) or not is_equal_approx(float(lv[a]) - float(lv[b]), drop_in) \
				or solid.has(i) or solid.has(i + 1):
			continue
		var centre := func(k: int, lvl: int) -> Vector3:
			return Vector3(((k % nx) + 0.5 - nx / 2.0) * cell * INCH, float(lv[lvl]) * INCH,
				((k / nx) + 0.5 - int(layout["nz"]) / 2.0) * cell * INCH)
		return [centre.call(i, a), centre.call(i + 1, b)]
	return []


## The card's Activate (the committed start). True when the activation is open afterwards.
func start(gu: GameUnit) -> bool:
	return await E2EBoot.start_activation(main, gu)


## `start`, and the ring for a landing before the move, if one comes up, answered with a landing `dx_in` inches along x. True: one came up.
func start_and_land(gu: GameUnit, dx_in: float) -> bool:
	var ring := {"came": false, "over": false}
	_land_when_asked(ring, dx_in)
	await start(gu)
	await runner.simulate_frames(2)
	ring["over"] = true
	return ring["came"]


func _land_when_asked(ring: Dictionary, dx_in: float) -> void:
	while not ring["came"] and not ring["over"] and is_instance_valid(main):
		var ghost := main.get_node_or_null("TeleportLanding") as PlacementGhost
		if ghost != null:
			ring["came"] = true
			ghost._cursor += Vector3(dx_in * 0.0254, 0.0, 0.0)
			ghost._finish(ghost.is_valid_now())
		await _tree.process_frame


## The computer's Coordinate offer for `bearer`, as its activation asks it.
func coordinate_ai(bearer: GameUnit) -> void:
	await main._solo_try_coordinate_ai(bearer)


## The card's End activation.
func end(gu: GameUnit) -> void:
	await main.radial_menu_controller.card_end_activation(gu)


## A player's drag of `model` to `to` (world metres) over `inches`, released as the drag's release runs it: the table's
## drop check first (the core's move check, a jump included; a refusal puts the model back), then the drop door.
## False when the drop was refused.
func drop(model: ModelInstance, to: Vector3, inches: float) -> bool:
	var from: Vector3 = model.node.global_position
	model.node.global_position = to
	if main.attacked_unit_drag_refused(model.unit, inches):
		model.node.global_position = from
		return false
	await SoloHarness.drop(main, [{"node": model.node, "inches": inches, "from_raw": from,
		"path": PackedVector2Array([Vector2(from.x, from.z), Vector2(to.x, to.z)])}])
	return true


## The helper over a main scene a suite has booted itself: for `walk` and the doors that need no seat of `boot`.
static func over(suite: Node, main_scene: Node, scene_runner: Object) -> SkirmishTable:
	var t := SkirmishTable.new()
	t._tree = suite.get_tree()
	t.main = main_scene
	t.runner = scene_runner
	return t


## A player's real drag of every live model of `gu` (or only the models `only`) by (dx_in, dz_in) inches under the
## movement selector `cap` (CoreActivation.CAP_ADVANCE / CAP_RUSH / CAP_CHARGE): grab, move, release, the drop door and
## its tween landed.
func walk(gu: GameUnit, dx_in: float, dz_in: float, cap: int, only: Array = []) -> void:
	var om: Node3D = main.object_manager
	om.set_movement_cap(cap)
	om._deselect_all()
	var picked: Array = only if not only.is_empty() else gu.get_alive_models()
	for m in picked:
		om._add_to_selection((m as ModelInstance).node)
	var a: Vector3 = (picked[0] as ModelInstance).node.global_position
	var cam: Camera3D = main.get_viewport().get_camera_3d()
	om._start_dragging(cam.unproject_position(Vector3(a.x, 0.0, a.z)))
	om._update_drag(cam.unproject_position(Vector3(a.x + dx_in * INCH, 0.0, a.z + dz_in * INCH)))
	await runner.simulate_frames(1)
	om._stop_dragging()
	await runner.simulate_frames(3)
	await _tree.create_timer(0.3).timeout   # a new drop id (a millisecond stamp) for the next drag


## The inches a drag of `m` alone may go under the movement selector `cap`.
func cap_inches(m: ModelInstance, cap: int) -> float:
	var om: Node3D = main.object_manager
	om.set_movement_cap(cap)
	m.node.add_to_group("miniature")   # as a spawned model is: the cap reads the selection from the group
	om._deselect_all()
	om._add_to_selection(m.node)
	var inches: float = om._compute_movement_cap_meters() / INCH
	om._deselect_all()
	return snappedf(inches, 0.01)


## What the range ring of `m` says (key M): its bands in inches.
func ring(m: ModelInstance) -> String:
	var rings: Node = main.movement_range_controller
	rings.toggle([m.node])
	var said := ", ".join(rings.find_children("*Label", "Label3D", true, false).map(func(l: Label3D) -> String: return l.text))
	rings.clear(m.node)
	return said


## A player's shot of `att` at `target` through the table's human attack door.
func shoot(att: GameUnit, target: GameUnit) -> void:
	await main._run_human_attack(att, target, false)
	await E2EBoot.settle(_tree)


## A player's Shoot (`melee` false) or Fight through the radial's targeting door and a left click on `target`'s first live
## model: the click handler picks it with a ray (each target model gets a pick body, as spawned models carry), validates
## it and logs the refusal or resolves the attack.
func aim(att: GameUnit, target: GameUnit, melee := false) -> void:
	await main.solo_begin_targeting(att, melee)
	await prepare_pick(target)
	var at: Vector3 = (target.get_alive_models()[0] as ModelInstance).node.global_position + Vector3(0, 0.03, 0)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = main.get_viewport().get_camera_3d().unproject_position(at)
	await main._solo_targeting_input(click)
	await E2EBoot.settle(_tree)


func prepare_pick(target: GameUnit) -> void:
	for m in target.get_alive_models():
		var n: Node3D = (m as ModelInstance).node
		if n.get_node_or_null("FtPick") == null:
			var body := StaticBody3D.new()
			body.name = "FtPick"
			body.set_meta("game_unit", target)
			var shape := CollisionShape3D.new()
			var ball := SphereShape3D.new()
			ball.radius = 0.016
			shape.shape = ball
			body.add_child(shape)
			n.add_child(body)
			body.position = Vector3(0, 0.03, 0)
	await runner.simulate_frames(3)


## The guided solo deployment (vs the AI) standing in its SCOUT phase with the human on turn and `placed` (units already
## down) recorded - the state the deploy flow reaches after the main phase (as e2e_deploy_phases_test arms it).
func scout_phase(placed: Array) -> void:
	var seen := {}
	for u in placed:
		seen[(u as GameUnit).unit_id] = true
	main._solo_deploy_fsm = {"phase": "scout", "winner_is_ai": false, "human_turn": true, "human_out": false,
		"human_placed": seen, "objectives": [], "seed": 5}


## The guided solo deployment's MAIN phase with the human on turn (`placed` already on record), the AI side out.
func main_phase(placed: Array, human_scouts: PackedStringArray = PackedStringArray()) -> void:
	scout_phase(placed)
	main._solo_deploy_fsm["phase"] = "main"
	main._solo_deploy_fsm["ai_out"] = true
	if not human_scouts.is_empty():
		main._solo_deploy_fsm["human_scouts"] = human_scouts


## Open the human deployment turn panel for the current guided-deployment stage.
func show_deploy_turn() -> void:
	main._solo_deploy_show_human_turn()


## The human's "✓ Unit placed" in the guided deployment; true when the placement was taken (the unit is on record).
func deploy_done(gu: GameUnit) -> bool:
	var seat: int = main._deploy_local_press_seat()
	main._solo_deploy_human_done_one(seat, main._solo_deploy_presence(seat)["placed"])
	await runner.simulate_frames(2)
	return (main._solo_deploy_fsm.get("human_placed", {}) as Dictionary).has(gu.unit_id)


## The solo action toast's text (the deployment refusals speak there).
func toast_text() -> String:
	var t := main.get_node_or_null("UI/SoloActionToast") as Label
	return "" if t == null else t.text


## True when a brief on-screen toast (a Label under UI, e.g. a rule warning) contains `needle`.
func toast_shows(needle: String) -> bool:
	for c in main.get_node("UI").get_children():
		if c is Label and (c as Label).text.contains(needle):
			return true
	return false


## An open card has a label with these words.
func card_says(words: String) -> bool:
	return main.get_children().any(func(c: Node) -> bool: return c is PromptCard and c.visible and not c.is_queued_for_deletion() \
		and c.find_children("*", "Label", true, false).any(func(l: Label) -> bool: return l.text.contains(words)))


## A card with this title is open.
func card_open(title: String) -> bool:
	return main.get_children().any(func(c: Node) -> bool: return c is PromptCard and c.title == title and c.visible and not c.is_queued_for_deletion())


## A spell's effect stays on `gu` until it is used, as after a cast that worked.
func record_spell(gu: GameUnit, spell_name: String, effect: Dictionary) -> void:
	main._solo_record_spell_mod(gu, spell_name, effect)


## O seat: a human guest (peer 2) holds slot 2 - its units' owner choices go over the wire; `timeout_s` bounds the wait.
func seat_guest(timeout_s: float) -> void:
	net.human_slots = [2]
	net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	net.peer_to_slot = {1: 1, 2: 2}
	net.slot_to_peer = {1: 1, 2: 2}
	net.connected_peers.assign([2])
	net.table_number.open_room()
	main._owner_requests_instance().timeout_s = timeout_s


## This host's room holds the wishes of `seats` (their tokens), and the level is `level`.
func seed_room(seats: Array, level := RulesAutomation.Level.AUTOMATIC) -> void:
	main._rules_room.yes.clear()
	for seat: int in seats:
		var token := net.token_for_slot(seat)
		if not token.is_empty():
			main._rules_room.yes[token] = true
	main.opr_army_manager.rules_automation = level


## The guest's link closes: the manager's own handler frees the seat and tells the table.
func guest_leaves() -> void:
	net.human_slots = []
	net._on_peer_disconnected(2)


## The guest's answer frame to the owner request `req`, through the host's command receive door.
func answer_owner(req: int, faces: Array) -> void:
	main._on_network_command("roll_result", preload("res://test/support/owner_resend_harness.gd").answer_frame(main, req, faces), 2)


## Pin the table to the pending rules epoch `n` and record the pin (R-FT1); teardown restores the shipped epoch.
func need_epoch(n: int) -> void:
	AiActRecorder.rules_epoch = n
	if not pins.has(n):
		pins.append(n)


## Undo everything boot did: the tap, the core sessions, the env switches, the epoch, the transport, stray nodes.
## The manager main.gd wired its receive doors to in _ready (the "O" seat swaps `main.network_manager` for `net`).
func real_net() -> Node:
	return _real_net if _real_net != null else main.network_manager


func use_wire_net_on_objects() -> void:
	if is_instance_valid(main) and net != null:
		main.object_manager._network_manager = net


## Restore a saved rules version after teardown(), never before: teardown writes back the version boot saw.
func teardown() -> void:
	# gdUnit frees a scene booted inside a test body before after_test: restore the static stores and
	# the rules version even when the scene is gone. Only the tap and the swapped transport need it.
	var alive := is_instance_valid(main)
	if alive and main.battle_log.entry_added.is_connected(_tap):
		main.battle_log.entry_added.disconnect(_tap)
	CoreActivation.reset_all(main if alive else null)
	AiActRecorder.rules_epoch = _epoch_before
	SoloController.mission_scoring = "end"
	SoloController.mission_markers = []
	SoloController.mission_vp = [0, 0]
	SoloController.mission_vp_memo = {}
	SoloController.mission_vp_flavour = {}
	if alive and net != null:
		main.network_manager = _real_net
		main.radial_menu_controller.network_manager = _real_net
		main.object_manager._network_manager = _real_net
	net = null   # auto_free releases it
	E2EBoot.free_stray_root_nodes(_tree, _root_before)
	main = null
	runner = null


## Observe a placement through the same facts binding as a Game School lesson.
func placement_lesson(chapter: String, retry := false) -> LessonFacts:
	main._scenario_mode = true
	main._scenario_chapter = chapter
	var facts := LessonFacts.new()
	facts.setup({"main": main, "army_manager": main.opr_army_manager, "terrain_overlay": main.terrain_overlay,
		"deployment_practice": true, "allow_retry": retry})
	return facts


func offer_last_scout(placed: Array) -> void:
	scout_phase(placed)
	main._solo_deploy_fsm["human_scouts"] = PackedStringArray(["Pathfinders"])
	main._solo_deploy_phase_advance()


func offer_main_turn(placed: Array) -> void:
	main_phase(placed)
	main._solo_deploy_phase_advance()


## `spots`: where the player puts the models (world metres), the unit's first, then its joined Heroes'; none = the table picks.
func disembark(unit: GameUnit, spots := []) -> void:
	main.radial_menu_controller.network_manager = net
	main.radial_menu_controller._disembark_unit(unit, spots)


func land_beats(actor: GameUnit, row: Dictionary) -> void:
	CoreActivation._beat_actor = actor
	CoreActivation.land_delta(main, [row], [], {})
	CoreActivation._beat_actor = null
