extends GdUnitTestSuite
## E2E — an OPEN targeting window must not outlive its unit's activation by another route.
##
## solo_begin_targeting refuses a unit that already activated, but a window that is ALREADY open was
## only closed by a pick, a right-click or Esc. Activate the same unit through the unit card's
## "Activate" function (radial_menu_controller.card_start_activation -> _on_solo_human_activated)
## and the window stayed open: the opponent answered, and a later pick could still resolve an attack
## for a unit that is marked activated.
##
## Two hypothesis tests (shooting, melee): open the window, activate the unit through the card's own
## function, then assert (a) the window is gone and (b) a real pick on the enemy resolves NO attack.
## Two controls: the same pick WITHOUT the activation in between does resolve an attack - without
## them a green hypothesis test could just mean the pick never reaches the resolver.
##
## Real: scenes/main.tscn, solo_begin_targeting, the card's activation function, the real pick ray
## (_solo_pick_unit_at over a spawned miniature) and the SAME handler main._unhandled_input feeds
## (_solo_targeting_input). Boot pattern: e2e_auto_preview_test.gd, e2e_auto_charge_test.gd.

const SlicePin := preload("res://test/one_core/slice_pin.gd")
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _pump: Timer
var _resolved: Array = []   # one entry per human_attack_resolved emission


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.fast(_main)
	SoloHarness.instant(_main)   # no player at the board: every board-side question takes its first option
	_resolved = []
	_main.human_attack_resolved.connect(func(attacker: GameUnit, melee: bool) -> void:
		_resolved.append({"attacker": attacker, "melee": melee}))
	_arm_pump()


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_pump = null


## The melee resolver awaits the human's OWN save confirmation for the AI's strikes-back
## ("Incoming fire!"); no headless run can click it, so a repeating timer answers it
## (pattern: e2e_auto_charge_test.gd).
func _arm_pump() -> void:
	_pump = Timer.new()
	_pump.name = "StaleTargetingPump"
	_pump.wait_time = 0.02
	_pump.one_shot = false
	get_tree().root.add_child(_pump)   # freed by free_stray_root_nodes in after_test
	_pump.timeout.connect(_answer_save_prompt)
	_pump.start()


func _answer_save_prompt() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	for c in _main.get_children():
		var card := c as PromptCard
		if card != null and card.title == "Incoming fire!":
			card.ok_button.pressed.emit()


## A one-model unit: a 24" rifle (2 attacks) or a close-combat weapon (3 attacks).
func _armed(pid: int, unit_name: String, pos: Vector3, melee: bool) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [pos])
	u.unit_properties["defense"] = 2   # saves on 2+: a one-model foe survives the exchange almost surely
	var opr := OPRApiClient.OPRUnit.new()
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "CCW" if melee else "Rifle"
	w.range_value = 0 if melee else 24
	w.attacks = 3 if melee else 2
	opr.weapons = [w]
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## Same unit, but its model is a REAL spawned miniature (StaticBody3D + collider) so the real pick
## ray can hit it (pattern: e2e_auto_preview_test.gd).
func _pickable(pid: int, unit_name: String, pos: Vector3, melee: bool) -> GameUnit:
	var u := _armed(pid, unit_name, pos, melee)
	var m := u.models[0] as ModelInstance
	var body: Node3D = (_main.object_manager as Object).call("spawn_miniature", m.node.global_position, false)
	body.set_meta("game_unit", u)
	m.node.queue_free()
	m.node = body
	return u


## A screen point the real pick ray resolves to `u` (INF when none: a fixture failure, asserted).
func _pick_point(u: GameUnit) -> Vector2:
	var cam: Camera3D = _main.get_viewport().get_camera_3d()
	if cam == null:
		return Vector2.INF
	var node: Node3D = (u.models[0] as ModelInstance).node
	for dy in [0.016, 0.03, 0.0]:
		var pt: Vector2 = cam.unproject_position(node.global_position + Vector3(0.0, dy, 0.0))
		if _main._solo_pick_unit_at(pt) == u:
			return pt
	return Vector2.INF


## The player's targeting click: a real left-button InputEventMouseButton through the SAME handler
## main._unhandled_input feeds.
func _click_target(pt: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = pt
	ev.global_position = pt
	await _main._solo_targeting_input(ev)


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


## Board and window: the human attacker, a pickable enemy the AI already activated (so the AI's
## answer goes to its bystander and the enemy stays where the player sees it), a bystander per side
## (with one unit a side the round would end by itself), then the targeting window for `melee`.
func _open_window(melee: bool) -> Dictionary:
	var attacker := _armed(1, "Strikers" if melee else "Riflemen", Vector3.ZERO, melee)
	var foe := _pickable(2, "Foe", Vector3((1.5 if melee else 8.0) * INCH, 0, 0), melee)
	foe.is_activated = true
	_armed(1, "Reserves", Vector3(50.0 * INCH, 0, 0), melee)
	_armed(2, "Watchers", Vector3(-50.0 * INCH, 0, 0), melee)
	await _runner.simulate_frames(1)   # the pick is a raycast: let physics register the fresh body
	await E2EBoot.start_activation(_main, attacker)   # the explicit activation a player opens first
	await _main.solo_begin_targeting(attacker, melee)
	return {"attacker": attacker, "foe": foe}


## What the unit card's "Activate" button does (unit_dock.gd "start_activation"), then let the
## activation's coroutines (the AI's answer included) settle.
func _activate_like_the_card(unit: GameUnit) -> void:
	await _main.radial_menu_controller.card_end_activation(unit)   # one-core release: the card's End activation ends the open one
	await _runner.simulate_frames(4)
	await E2EBoot.settle(get_tree())


## The pick starts the attack as a detached coroutine (_solo_targeting_input does not await it), so
## wait on the resolved signal - up to `max_ms` - before reading the outcome.
func _wait_resolved(count: int, max_ms: int) -> void:
	var deadline := Time.get_ticks_msec() + max_ms
	while _resolved.size() < count and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


## The battle-log line a resolved attack leaves: the volley's sight count, or the melee declaration.
func _attack_line_logged(attacker: GameUnit, melee: bool) -> bool:
	var text := _log_text()
	if melee:
		return text.find("%s charges Foe into melee" % attacker.get_name()) != -1 \
			or text.find("%s charges Foe\n" % attacker.get_name()) != -1
	# The table prints the sight count; a plain human unit's volley goes through the core (one-core release), whose
	# declaration beat reads "<unit> fires at <target>" instead (by design, plan note 14.11).
	return (text.find("%s: " % attacker.get_name()) != -1 and text.find("with line of sight + range") != -1) \
		or text.find("%s fires at " % attacker.get_name()) != -1


## Drive one scenario. `activate_first` is the hypothesis (activate by the card between the window
## and the pick); false is the control. Returns what the game did.
func _run(melee: bool, activate_first: bool, wait_ms: int) -> Dictionary:
	var s := await _open_window(melee)
	var attacker: GameUnit = s["attacker"]
	var foe: GameUnit = s["foe"]
	var window_opened: bool = (_main._solo_target_mode.get("unit") == attacker)
	var legal: String = _main._solo_validate_target(attacker, foe, melee)
	if activate_first:
		await _activate_like_the_card(attacker)
	var window_after: bool = not _main._solo_target_mode.is_empty()
	var pt := _pick_point(foe)
	var foe_alive_before := foe.get_alive_count()
	if pt != Vector2.INF:
		await _click_target(pt)
		await _runner.simulate_frames(2)
		if _attack_line_logged(attacker, melee):   # an attack began: let it finish before reading the outcome
			await _wait_resolved(1, wait_ms)
		await _runner.simulate_frames(4)
		await E2EBoot.settle(get_tree())
	return {
		"attacker": attacker, "foe": foe, "melee": melee,
		"window_opened": window_opened, "legal": legal,
		"activated": attacker.is_activated, "window_open_after_activation": window_after,
		"pick_point_found": pt != Vector2.INF,
		"resolved": _resolved.size(), "line": _attack_line_logged(attacker, melee),
		"drop_logged": _log_text().find("the open target pick is dropped") != -1,
		"foe_alive_before": foe_alive_before, "foe_alive_after": foe.get_alive_count(),
	}


func _assert_fixture(r: Dictionary) -> void:
	assert_bool(bool(r["window_opened"])) \
		.override_failure_message("fixture: solo_begin_targeting did not open the window") \
		.is_true()
	assert_str(str(r["legal"])) \
		.override_failure_message("fixture: the enemy is not a legal target (%s)" % r["legal"]) \
		.is_empty()
	assert_bool(bool(r["pick_point_found"])) \
		.override_failure_message("fixture: no screen point resolves to the enemy through the real pick ray") \
		.is_true()


func _hypothesis(melee: bool) -> void:
	var r := await _run(melee, true, 20000)
	_assert_fixture(r)
	assert_bool(bool(r["activated"])) \
		.override_failure_message("fixture: the card's activation did not mark the unit activated") \
		.is_true()
	# (a) activating the unit another way closes its open window
	assert_bool(bool(r["window_open_after_activation"])) \
		.override_failure_message("the targeting window stayed open after its unit was activated by the card") \
		.is_false()
	assert_bool(bool(r["drop_logged"])) \
		.override_failure_message("the battle log does not say the open pick was dropped") \
		.is_true()
	# (b) a later pick on the enemy resolves nothing
	assert_int(int(r["resolved"])) \
		.override_failure_message("a pick resolved an attack for a unit that was already activated") \
		.is_equal(0)
	assert_bool(bool(r["line"])) \
		.override_failure_message("the battle log shows an attack by the already activated unit") \
		.is_false()
	assert_int(int(r["foe_alive_after"])) \
		.override_failure_message("the enemy lost models to an attack by an already activated unit") \
		.is_equal(int(r["foe_alive_before"]))
	await E2EBoot.settle(get_tree())


func _control(melee: bool) -> void:
	var r := await _run(melee, false, 20000)
	_assert_fixture(r)
	assert_bool(bool(r["window_open_after_activation"])) \
		.override_failure_message("control: the window was open before the pick (nothing closed it)") \
		.is_true()
	assert_int(int(r["resolved"])) \
		.override_failure_message("control: the pick did not resolve an attack") \
		.is_equal(1)
	assert_bool(bool(r["line"])) \
		.override_failure_message("control: no attack line in the battle log (log: %s)" % _log_text().strip_edges()) \
		.is_true()
	assert_bool(bool(r["activated"])) \
		.override_failure_message("control: the resolved attack did not complete the activation") \
		.is_true()
	await E2EBoot.settle(get_tree())


func _charge_hint() -> Label:
	for label: Label in _main.unit_dock.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and label.text.contains("Fight"):
			return label
	return null


func test_charge_card_explains_fight_before_ending_the_activation() -> void:
	var attacker := _armed(1, "Strikers", Vector3.ZERO, true)
	_armed(2, "Foe", Vector3(1.5 * INCH, 0, 0), true)
	assert_bool(await E2EBoot.start_activation(_main, attacker)).is_true()
	assert_bool(_main.solo_combat_available(attacker)).is_true()
	_main.unit_dock.present_unit(attacker)
	await E2EBoot.settle(get_tree())
	assert_object(_charge_hint()).is_null()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	_main.unit_dock.refresh_presented()
	await E2EBoot.settle(get_tree())
	var hint := _charge_hint()
	assert_object(hint).override_failure_message("Explain Fight before the player ends the charge").is_not_null()
	if hint != null:
		assert_str(hint.text).contains("right-click").contains("your unit").contains("enemy")
		assert_int(hint.mouse_filter).is_equal(Control.MOUSE_FILTER_IGNORE)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	_main.unit_dock.refresh_presented()
	await E2EBoot.settle(get_tree())
	assert_object(_charge_hint()).is_null()
	CoreActivation.close_session(_main, attacker.unit_id)


func test_charge_card_does_not_ask_for_fight_during_a_pullback() -> void:
	var attacker := _armed(1, "Strikers", Vector3.ZERO, true)
	_armed(2, "Foe", Vector3(1.5 * INCH, 0, 0), true)
	assert_bool(await E2EBoot.start_activation(_main, attacker)).is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	_main.unit_dock.present_unit(attacker)
	await E2EBoot.settle(get_tree())
	assert_object(_charge_hint()).override_failure_message("control: the charge card lost its Fight hint before the melee").is_not_null()
	(func() -> void: await CoreActivation.pick_post_melee(_main, attacker, ["1", "pullback"])).call()
	await E2EBoot.settle(get_tree())
	_main.unit_dock.refresh_presented()
	await E2EBoot.settle(get_tree())
	assert_object(_charge_hint()).override_failure_message("the charge card still asks for Fight while the pull-back is asked").is_null()
	CoreActivation.finish_replace_pick(false)
	await E2EBoot.settle(get_tree())
	CoreActivation.close_session(_main, attacker.unit_id)


func test_shooting_window_closes_when_the_unit_activates_by_the_card(timeout := 120000) -> void:
	await _hypothesis(false)


func test_melee_window_closes_when_the_unit_activates_by_the_card(timeout := 120000) -> void:
	await _hypothesis(true)


func test_control_shooting_pick_without_activation_resolves_an_attack(timeout := 120000) -> void:
	await _control(false)


func test_control_melee_pick_without_activation_resolves_an_attack(timeout := 120000) -> void:
	await _control(true)


func _reload_during_pick(melee: bool) -> void:
	const SAVE := "user://attack_pick.nml"
	var attacker := _pickable(1, "Strikers", Vector3.ZERO, melee)
	var foe := _pickable(2, "Foe", Vector3((1.5 if melee else 8.0) * INCH, 0, 0), melee)
	# Save these miniatures as army models so loading rebinds them to fresh units.
	for unit in [attacker, foe]:
		unit.models[0].node.add_to_group("opr_unit")
	await _runner.simulate_frames(2)
	assert_bool(await E2EBoot.start_activation(_main, attacker)).is_true()
	await _main.solo_begin_targeting(attacker, melee)
	assert_object(SoloHarness.targeting_unit(_main)).is_same(attacker)
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_object(SoloHarness.targeting_unit(_main)).is_same(attacker)
	assert_int(await _main.save_manager.load_game(SAVE)).is_equal(OK)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	await _runner.simulate_frames(4)

	var restored: GameUnit = _main.opr_army_manager.get_game_unit_by_id(foe.unit_id)
	assert_object(restored).is_not_null().is_not_same(foe)
	if restored == null:
		return
	assert_bool(CoreActivation.session_open(attacker.unit_id)).is_false()
	assert_object(SoloHarness.targeting_unit(_main)).is_null()
	assert_bool(_main.solo_owns_mouse()).is_false()
	assert_object(_main.get_node_or_null("UI/FightTargetHint")).is_null()
	# The first click after load should inspect the restored model without needing Esc.
	var pt := _pick_point(restored)
	assert_vector(pt).is_not_equal(Vector2.INF)
	if pt == Vector2.INF:
		return
	E2EBoot.motion_canvas(_main.get_viewport(), pt)
	E2EBoot.click_canvas(_main.get_viewport(), pt, true)
	await _runner.simulate_frames(2)
	E2EBoot.click_canvas(_main.get_viewport(), pt, false)
	await _runner.simulate_frames(8)
	assert_object(_main.unit_dock.get_presented_unit()).is_same(restored)
	assert_array(_resolved).is_empty()


func test_load_while_picking_a_shot_restores_selection() -> void:
	await _reload_during_pick(false)


func test_load_while_picking_a_fight_restores_selection() -> void:
	await _reload_during_pick(true)


# === The Coordinate offer belongs to an ALREADY activated unit by design ==========================
##
## The hand-off offer (`_solo_try_coordinate_human`) is a window whose unit is the activated bearer. It
## owns the activation flow: only its pick or its decline books the AI's reply. Un-marking and
## re-marking the bearer while the offer is open ("a mis-click fix") emits unit_activated again; that
## must NOT close the offer, or nothing is left to book the owed reply.

## A human bearer with Coordinate (the book that fields it, as e2e_wave4_ebr_coordinate_test.gd stamps
## it), a friend in reach to hand off to, and an AI unit far away. The AI is frozen: this measures the
## reply LEDGER, not the AI's turn. Opens the REAL offer by activating the bearer through the card's
## toggle; `_solo_try_coordinate_human` offers nothing while `_solo_batch` is on, so it is switched off.
func _open_coordinate_offer() -> GameUnit:
	var bearer := _armed(1, "Comms Team", Vector3.ZERO, false)
	var receiver := _armed(1, "Riflemen", Vector3(8.0 * INCH, 0, 0), false)
	_armed(2, "Watchers", Vector3(-50.0 * INCH, 0, 0), false)
	bearer.unit_properties["game_system"] = "gf"
	bearer.unit_properties["faction_folder"] = "human_defense_force"
	bearer.unit_properties["special_rules"] = ["Coordinate"]
	assert_bool(receiver.is_activated).is_false()
	SoloHarness.instant(_main, false)
	_main._solo_pending_replies = 0
	await E2EBoot.start_activation(_main, bearer)   # the explicit activation a player opens first ...
	await _main.radial_menu_controller.card_end_activation(bearer)   # ... and the End that offers the hand-off
	var deadline := Time.get_ticks_msec() + 5000
	while not _main._solo_target_mode.has("coordinate") and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return bearer


## "Un-mark and re-mark": the unit card's activation toggle twice.
func _toggle_off_and_on(bearer: GameUnit) -> void:
	await _main.radial_menu_controller.card_toggle_activation(bearer)
	assert_bool(bearer.is_activated).override_failure_message("fixture: the toggle did not un-mark the bearer").is_false()
	await E2EBoot.start_activation(_main, bearer)   # re-marking = Activate again + End activation
	await _main.radial_menu_controller.card_end_activation(bearer)
	assert_bool(bearer.is_activated).override_failure_message("fixture: the toggle did not re-mark the bearer").is_true()
	await _runner.simulate_frames(4)


func _assert_offer_open_and_undropped(bearer: GameUnit) -> void:
	assert_bool(_main._solo_target_mode.has("coordinate")) \
		.override_failure_message("the Coordinate offer was closed by re-marking its bearer") \
		.is_true()
	assert_bool(_main._solo_target_mode.get("unit") == bearer).is_true()
	assert_bool(_log_text().find("the open target pick is dropped") != -1) \
		.override_failure_message("the log says the Coordinate offer was dropped") \
		.is_false()


func test_coordinate_offer_survives_a_re_toggle_and_decline_books_one_reply(timeout := 120000) -> void:
	var bearer := await _open_coordinate_offer()
	assert_bool(_main._solo_target_mode.has("coordinate")) \
		.override_failure_message("fixture: no Coordinate offer opened for the bearer") \
		.is_true()
	assert_bool(bearer.is_activated).override_failure_message("fixture: the bearer is not activated").is_true()
	await _toggle_off_and_on(bearer)
	_assert_offer_open_and_undropped(bearer)
	SoloHarness.hold_ai_reply(_main)   # the reply is counted, not played
	var before: int = _main._solo_pending_replies
	await _main._solo_coordinate_decline(bearer)
	assert_int(_main._solo_pending_replies) \
		.override_failure_message("declining the offer must book exactly one AI reply") \
		.is_equal(before + 1)
	_main._solo_ai_busy = false
	await E2EBoot.settle(get_tree())


## The same through the player's real decline (Esc): with the offer gone, Esc finds no window and the
## owed reply is never booked - the ledger is where a dropped offer shows.
func test_coordinate_offer_esc_after_a_re_toggle_books_one_reply(timeout := 120000) -> void:
	var bearer := await _open_coordinate_offer()
	assert_bool(_main._solo_target_mode.has("coordinate")) \
		.override_failure_message("fixture: no Coordinate offer opened for the bearer") \
		.is_true()
	await _toggle_off_and_on(bearer)
	SoloHarness.hold_ai_reply(_main)   # the reply is counted, not played
	var before: int = _main._solo_pending_replies
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	await _main._solo_targeting_input(esc)
	assert_int(_main._solo_pending_replies) \
		.override_failure_message("Esc on the Coordinate offer must book exactly one AI reply") \
		.is_equal(before + 1)
	_main._solo_ai_busy = false
	await E2EBoot.settle(get_tree())


func _attack_outcome(melee: bool, refuse: bool, manual: bool) -> void:
	_main.seed_tray_rng(7)
	var scene := await _open_window(melee)
	var unit: GameUnit = scene.attacker
	var foe: GameUnit = scene.foe
	# The activation tail clears the target after announcing the digest to peers.
	var targets := []
	_main.radial_menu_controller.activation_committed.connect(func(u: GameUnit):
		if u == unit:
			targets.append(CoreActivation.last_target == foe))
	var replies := []
	_main.solo_controller.ai_unit_activated.connect(func(u: GameUnit): replies.append(u.get_name()))
	assert_bool(CoreActivation.session_open(unit.unit_id)).is_true()
	if manual:
		SlicePin.deny(foe)
	if refuse:
		_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	if melee:
		await SoloHarness.human_charge(_main, unit, foe)
	else:
		await SoloHarness.fire(_main, unit, foe)
	await E2EBoot.settle(get_tree())
	var stamp := int(unit.unit_properties.get("shot_round", -1))
	var open := CoreActivation.session_open(unit.unit_id)
	print("ATTACK OUTCOME ", [melee, refuse, manual, stamp, targets, open, unit.is_activated, _resolved.size(), replies])
	assert_bool(_log_text().contains("free roll:")).is_equal(manual)
	assert_int(stamp).is_equal(-1 if melee or refuse else 1)
	assert_array(targets).contains_exactly([] if refuse else [not manual])
	assert_object(CoreActivation.last_target).is_null()
	assert_bool(open).is_equal(refuse)
	assert_bool(unit.is_activated).is_equal(not refuse)
	assert_int(_resolved.size()).is_equal(0 if refuse else 1)
	assert_array(replies).contains_exactly([] if refuse else ["Watchers"])


## Below epoch 199; from there the unit shoots (e2e_shot_after_charge_pick_test).
func test_shot_during_charge_stays_open() -> void:
	var live := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 198
	await _attack_outcome(false, true, false)
	AiActRecorder.rules_epoch = live


func test_manual_shot_spends_the_action() -> void:
	await _attack_outcome(false, false, true)


func test_resolved_volley_stamps_the_shot() -> void:
	await _attack_outcome(false, false, false)


func test_resolved_melee_has_no_shot_stamp() -> void:
	await _attack_outcome(true, false, false)


func test_cancel_targeting_then_decline_the_optional_shot() -> void:
	var human := []
	var replies := []
	_main.radial_menu_controller.unit_activated.connect(func(u: GameUnit): human.append(u.get_name()))
	_main.solo_controller.ai_unit_activated.connect(func(u: GameUnit): replies.append(u.get_name()))
	_main.seed_tray_rng(7)
	var shooter: GameUnit = (await _open_window(false)).attacker
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	await SoloHarness.targeting_input(_main, esc)
	assert_bool(shooter.is_activated).is_false()
	assert_bool(CoreActivation.session_open(shooter.unit_id)).is_true()
	assert_array(human).is_empty()
	assert_array(replies).is_empty()
	await _main.solo_begin_auto(shooter, AiDecision.Action.ADVANCE)
	var goal := Vector3(3.0 * INCH, 0, 0)
	await SoloHarness.click_auto_point(_main, goal)
	await _runner.simulate_frames(1)   # The landing preview must have been visible before committing.
	await SoloHarness.click_auto_point(_main, goal)
	assert_str(_log_text()).contains("Advance & Shoot — click a lit enemy")
	assert_object(SoloHarness.targeting_unit(_main)).is_same(shooter)
	await SoloHarness.targeting_input(_main, esc)
	await E2EBoot.settle(get_tree())
	assert_str(_log_text()).contains("Riflemen holds its fire")
	assert_array(_resolved).is_empty()
	assert_bool(shooter.unit_properties.has("shot_round")).is_false()
	assert_bool(shooter.is_activated).is_true()
	assert_array(human).contains_exactly(["Riflemen"])
	assert_array(replies).contains_exactly(["Watchers"])
	print("ATTACK END decline ", [shooter.is_activated, human, replies, _resolved.size(), shooter.unit_properties.get("shot_round", -1)])


func test_repeated_completion_after_strike_back_runs_only_the_remaining_tail() -> void:
	_main.opr_army_manager.current_round = 4
	_main.seed_tray_rng(7)
	var charger := _armed(1, "Strikers", Vector3.ZERO, true)
	var foe := _armed(2, "Guard", Vector3(1.5 * INCH, 0, 0), true)
	foe.is_activated = true
	charger.unit_properties["defense"] = 6
	charger.source_data.weapons[0].attacks = 1
	foe.source_data.weapons[0].attacks = 20
	_armed(2, "Watchers", Vector3(-20 * INCH, 0, 0), false)
	var human := []
	var tail := []
	_main.radial_menu_controller.unit_activated.connect(func(u: GameUnit): human.append(u.get_name()))
	_main.solo_controller.ai_unit_activated.connect(func(u: GameUnit): tail.append(u.get_name()))
	RoundHarness.hold_ai_reply_from(_main, _main.radial_menu_controller.activation_committed)
	await E2EBoot.start_activation(_main, charger)
	await SoloHarness.human_charge(_main, charger, foe)
	assert_str(_log_text()).contains("Guard strikes with CCW at Strikers")
	assert_bool(charger.is_destroyed()).is_true()
	assert_bool(charger.is_activated).is_true()
	assert_array(tail).is_empty()
	SoloHarness.hold_ai_reply(_main, false)   # Drop the reply. Only the tail can run.
	await SoloHarness.complete_human_attack(_main, charger)
	assert_array(human).contains_exactly(["Strikers"])
	assert_array(tail).contains_exactly(["Watchers"])
	assert_int(_resolved.size()).is_equal(1)
	print("ATTACK END wipe ", [charger.is_destroyed(), charger.is_activated, human, tail, _resolved.size()])


func test_fight_prompts_for_an_enemy_with_the_log_closed_and_clears_on_escape() -> void:
	_main.battle_log_panel.set_open(false)
	await _open_window(true)
	assert_bool(_main._solo_target_mode.get("melee", false)).is_true()
	var hint := _main.get_node_or_null("UI/FightTargetHint") as Label
	assert_object(hint).override_failure_message("Fight must give a visible instruction outside the log").is_not_null()
	if hint != null:
		assert_bool(hint.is_visible_in_tree()).is_true()
		assert_str(hint.text).contains("enemy").contains("Esc").contains("right-click")
		assert_int(hint.mouse_filter).is_equal(Control.MOUSE_FILTER_IGNORE)
		var miss := InputEventMouseButton.new()
		miss.pressed = true
		miss.button_index = MOUSE_BUTTON_LEFT
		miss.position = Vector2(5, 5)
		await SoloHarness.targeting_input(_main, miss)
		assert_bool(hint.is_visible_in_tree()).is_true()
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	await SoloHarness.targeting_input(_main, esc)
	await _runner.simulate_frames(2)
	assert_object(_main.get_node_or_null("UI/FightTargetHint")).is_null()


func test_shaken_unit_can_end_idle_but_cannot_open_an_attack() -> void:
	var unit := _pickable(1, "Shaken unit", Vector3.ZERO, false)
	unit.models[0].node.set_meta("model_instance", unit.models[0])
	_armed(1, "Reserves", Vector3(50 * INCH, 0, 0), false)
	_armed(2, "Watchers", Vector3(-50 * INCH, 0, 0), false)
	unit.is_shaken = true
	await E2EBoot.start_activation(_main, unit)
	await _main.solo_begin_auto(unit, AiDecision.Action.CHARGE)
	assert_object(SoloHarness.targeting_unit(_main)).is_null()
	assert_str(_log_text()).contains("must stay idle")
	var attacks := SoloHarness.attack_wedges(_main, unit)
	assert_int(attacks.size()).is_equal(2)
	for wedge in attacks:
		assert_bool(wedge.enabled).is_false()
		assert_str(wedge.tooltip).contains("Shaken").contains("idle")
	for melee in [false, true]:
		await _main.solo_begin_targeting(unit, melee)
		assert_object(SoloHarness.targeting_unit(_main)).is_null()
		SoloHarness.end_targeting(_main)
	assert_str(_log_text()).contains("must stay idle")
	assert_bool(CoreActivation.session_open(unit.unit_id)).is_true()
	assert_bool(unit.is_shaken).is_true()
	await _activate_like_the_card(unit)
	assert_bool(unit.is_shaken).is_false()
	assert_array(_resolved).is_empty()


func _shaken_after_pick(melee: bool) -> void:
	var pair := await _open_window(melee)
	var unit: GameUnit = pair.attacker
	assert_object(SoloHarness.targeting_unit(_main)).is_same(unit)
	unit.is_shaken = true
	_main.seed_tray_rng(2)   # Without the guard the rifle hits twice and the first save fails.
	var before := SoloHarness.tray_rng_state(_main)
	await _click_target(_pick_point(pair.foe))
	if _attack_line_logged(unit, melee):
		await _wait_resolved(1, 15000)
	await E2EBoot.settle(get_tree())
	assert_str(_log_text()).contains("must stay idle")
	assert_int(SoloHarness.tray_rng_state(_main)).is_equal(before)
	assert_int(pair.foe.get_alive_count()).is_equal(1)
	assert_array(_resolved).is_empty()
	assert_bool(unit.unit_properties.has("shot_round")).is_false()
	assert_bool(unit.is_activated).is_false()
	assert_bool(CoreActivation.session_open(unit.unit_id)).is_true()


func test_shaken_after_opening_shoot_cannot_fire() -> void:
	await _shaken_after_pick(false)


func test_shaken_after_opening_fight_cannot_strike() -> void:
	await _shaken_after_pick(true)


func test_shaken_defender_still_strikes_back_on_sixes() -> void:
	var attacker := _armed(1, "Strikers", Vector3.ZERO, true)
	var defender := _armed(2, "Guard", Vector3(1.5 * INCH, 0, 0), true)
	defender.is_shaken = true
	attacker.source_data.weapons[0].attacks = 1
	_main.seed_tray_rng(2)
	RoundHarness.hold_ai_reply_from(_main, _main.radial_menu_controller.activation_committed)
	await E2EBoot.start_activation(_main, attacker)
	await SoloHarness.human_charge(_main, attacker, defender)
	assert_str(_log_text()).contains("Shaken: Guard strikes back counting as fatigued (6+)")
	assert_str(_log_text()).contains("Guard strikes with CCW at Strikers")
	assert_int(_resolved.size()).is_equal(1)
