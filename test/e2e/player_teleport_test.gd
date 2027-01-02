extends GdUnitTestSuite
## A player supplies a landing on the live table.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
var _runner: GdUnitSceneRunner
var _main: Node
var _before: Array
var _asked := false
var _old_limit: bool
var _old_epoch: int


class WireNet extends "res://scripts/network_manager.gd":
	var batches: Array = []
	func is_multiplayer_active() -> bool:
		return true
	func get_my_player_slot() -> int:   # asks the tree's multiplayer API, and this net stands outside the tree
		return 1
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func send_command(_type: String, payload: Variant = {}, _target_peer: int = 0) -> bool:
		if payload.get("m", "") == "move_objects_batch_networked":
			batches.append(payload.a[0])
		return true


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_old_epoch = AiActRecorder.rules_epoch
	_old_limit = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.no_autosave(_main)
	_asked = false


func after_test() -> void:
	AiActRecorder.rules_epoch = _old_epoch
	GraphicsSettings.enforce_movement_limit = _old_limit
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _before)
	_main = null
	_runner = null


func _unit(pid: int, title: String, position: Vector3, system: String) -> GameUnit:
	var u := E2EBoot.make_unit(_main.object_manager, pid, title, [position])
	u.models[0].node.set_meta("network_id", 7100 + pid)
	u.source_type = "opr"
	u.source_data = OPRApiClient.OPRUnit.new()
	u.unit_properties["game_system"] = system
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _click(at: Vector3) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = _main.get_viewport().get_camera_3d().unproject_position(at)
	_main.get_viewport().push_input(motion, true)
	var click := InputEventMouseButton.new()
	click.position = motion.position
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_main.get_viewport().push_input(click, true)


func _answer(rule: String, inches: int, skip: bool, early := false, occupied := true) -> void:
	var ghost := _main.get_node_or_null("TeleportLanding") as PlacementGhost
	if ghost == null:
		return
	_asked = true
	var labels := _main.find_children("*", "Label", true, false)
	assert_bool(labels.any(func(l): return l.is_visible_in_tree() and l.text.contains(rule) and l.text.contains("landing"))).is_true()
	assert_bool(labels.any(func(l): return l.is_visible_in_tree() and l.text.contains("landing within %d\"" % inches))).is_true()
	assert_bool(labels.any(func(l): return l.is_visible_in_tree() and l.text.contains("-6\" movement"))).is_equal(rule == "Ethereal")
	assert_float(ghost._zone.m).is_equal_approx(inches * INCH, 0.00001)
	_click(Vector3.RIGHT * (inches + 0.2) * INCH)
	assert_bool(ghost.is_valid_now()).is_false()
	if not skip and not early and occupied:
		_click(Vector3.LEFT * 2 * INCH)
		assert_bool(ghost.is_valid_now()).is_false()
	assert_bool(ghost.is_queued_for_deletion()).is_false()
	if skip:
		assert_bool(SoloHarness.press_deploy_ui_button(_main, "Later" if early else "Skip")).is_true()
	else:
		_click(Vector3.RIGHT * (inches - 0.1) * INCH)
		assert_bool(ghost.is_valid_now()).is_true()
	if not ghost.is_queued_for_deletion():
		ghost._finish(false)


func _end(system: String, book: String, rule: String, inches: int, skip := false, rush := false, exited := false) -> void:
	if system == "gff":
		SoloHarness.start(_main, [2], 1)
	else:
		SoloHarness.controller(_main)
	var wire: WireNet = auto_free(WireNet.new())
	_main.solo_controller.network_manager = wire
	var u := _unit(1, "Scout", Vector3.ZERO, system)
	u.unit_properties.merge({"faction_folder": book, "special_rules": [rule]}, true)
	if exited:
		u.unit_properties["exit_move_round"] = _main.opr_army_manager.current_round
	_unit(2, "Guard", Vector3.LEFT * 2 * INCH, system)
	if rule == "Ethereal":
		_answer.call_deferred(rule, inches, true, true)
	await _main.radial_menu_controller.card_start_activation(u)
	# End is a second player input, after the Later button has dismissed the first ring.
	await _runner.simulate_frames(2)
	_asked = false
	assert_bool(CoreActivation.session_open(u.unit_id)).is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH if rush else ObjectManager.MovementCap.ADVANCE)
	var start: int = _main.battle_log.entries().size()
	_answer.call_deferred(rule, inches, skip)
	await _main.radial_menu_controller.card_end_activation(u)
	await _runner.simulate_frames(2)
	assert_bool(_asked).override_failure_message("The player's End offered no %s landing" % rule).is_true()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	var want := Vector3.ZERO if skip else Vector3.RIGHT * (inches - 0.1) * INCH
	assert_float(u.models[0].node.global_position.distance_to(want)).is_less(0.00001)
	assert_bool(u.unit_properties.has("teleport_to")).is_equal(not skip)
	# Replay the real transport frames on a peer whose copy has not moved.
	u.models[0].node.global_position = Vector3.ZERO
	for batch in wire.batches:
		_main.network_manager.move_objects_batch_networked(batch)
	assert_float(u.models[0].node.global_position.distance_to(want)).override_failure_message("peer landing").is_less(0.00001)
	var lines: Array = _main.battle_log.entries().slice(start).filter(func(e: Dictionary) -> bool:
		return str(e.text).contains(rule))
	assert_int(lines.size()).is_equal(1)


func test_firefight_end_takes_teleport_against_the_computer() -> void:
	await _end("gff", "wormhole_daemons_of_change", "Teleport", 3)


func test_skirmish_end_takes_ethereal_at_one_table() -> void:
	await _end("aofs", "shadow_stalkers", "Ethereal", 6)


func test_skirmish_skip_teleport_stays_and_logs_once() -> void:
	await _end("aofs", "hidden_syndicates", "Teleport", 3, true)


func _ethereal(later: bool) -> GameUnit:
	assert_object(_main.solo_controller).is_null()
	var u := _unit(1, "Scout", Vector3.ZERO, "aofs")
	u.unit_properties.merge({"faction_folder": "shadow_stalkers", "special_rules": ["Ethereal"]}, true)
	_unit(2, "Guard", Vector3.LEFT * 2 * INCH, "aofs")
	_answer.call_deferred("Ethereal", 6, later, true)
	await _main.radial_menu_controller.card_start_activation(u)
	# The choice signal resumes inside the click. Let the first ring leave the tree before End.
	await _runner.simulate_frames(2)
	assert_object(_main.solo_controller).is_not_null()
	assert_bool(_asked).override_failure_message("No Ethereal before the move").is_true()
	_asked = false
	return u


func test_early_ethereal_sets_new_origin_and_reduces_all_bands_only_once() -> void:
	var u := await _ethereal(false)
	assert_float(u.models[0].node.global_position.x).is_equal_approx(5.9 * INCH, 0.00001)
	assert_dict(CoreActivation.bands(_main, u)).is_equal({"advance": 0.0, "rush": 6.0, "charge": 6.0})
	assert_bool(CoreActivation.has_moved(_main, u)).is_false()
	_answer.call_deferred("Ethereal", 6, true)
	await _main.radial_menu_controller.card_end_activation(u)
	await _runner.simulate_frames(2)
	assert_bool(_asked).is_false()
	assert_int(_main.battle_log.entries().filter(func(e): return str(e.text).contains("Ethereal")).size()).is_equal(1)


func test_full_advance_leaves_no_free_ethereal_at_end() -> void:
	var u := await _ethereal(true)
	assert_float(CoreActivation.bands(_main, u).advance).is_equal(6.0)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var end := Vector3.RIGHT * 6 * INCH
	u.models[0].node.global_position = end
	await SoloHarness.drop(_main, [{"node": u.models[0].node, "inches": 6.0}])
	assert_bool(CoreActivation.place(_main, u, AiDecision.Action.ADVANCE, {}).ok).is_true()
	_answer.call_deferred("Ethereal", 6, false)
	await _main.radial_menu_controller.card_end_activation(u)
	await _runner.simulate_frames(2)
	assert_float(u.models[0].node.global_position.distance_to(end)).is_less(0.00001)
	assert_bool(u.unit_properties.has("teleport_to")).is_false()
	var lines: Array = _main.battle_log.entries().filter(func(e): return str(e.text).contains("Ethereal"))
	assert_int(lines.size()).is_equal(1)
	if lines.size() == 1:
		assert_str(lines[0].text).contains("Advance allowance is 0.0")


func test_gf_rush_uses_longer_teleport() -> void:
	await _end("gf", "wormhole_daemons_of_change", "Teleport", 6, false, true)


func test_hold_after_leaving_a_transport_offers_three_inches_of_teleport() -> void:
	SoloHarness.controller(_main)
	var u := _unit(1, "Scout", Vector3.ZERO, "gf")
	u.unit_properties.merge({"faction_folder": "wormhole_daemons_of_change", "special_rules": ["Teleport"],
		"exit_move_round": _main.opr_army_manager.current_round}, true)
	await _main.radial_menu_controller.card_start_activation(u)
	var tape: Array = CoreActivation._sessions[u.unit_id].transcript + [{"t": "intent", "kind": AiDecision.Action.HOLD}]
	_answer.call_deferred("Teleport", 3, false, false, false)
	assert_bool(await TeleportLanding.offer(_main, u, tape)).is_true()
	assert_bool(_asked).is_true()
	assert_bool(tape[-1].has("teleport")).is_true()


func test_a_rush_after_leaving_a_transport_offers_three_inches_of_teleport() -> void:
	await _end("gf", "wormhole_daemons_of_change", "Teleport", 3, false, true, true)


func test_aof_ethereal_uses_the_same_picker() -> void:
	await _end("aof", "shadow_stalkers", "Ethereal", 6)


func test_player_shot_resolves_from_the_landing() -> void:
	SoloHarness.start(_main, [2], 1)
	var u := _unit(1, "Scout", Vector3.ZERO, "gff")
	u.unit_properties.merge({"faction_folder": "wormhole_daemons_of_change", "special_rules": ["Teleport"]}, true)
	var gun := OPRApiClient.OPRWeapon.new()
	gun.name = "Rifle"
	gun.range_value = 6
	gun.attacks = 2
	u.source_data.weapons.append(gun)
	var target := _unit(2, "Guard", Vector3.RIGHT * 8.5 * INCH, "gff")
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	_answer.call_deferred("Teleport", 3, false, false, false)
	assert_bool(CoreActivation.shoot_verdict(_main, u, target).ok).is_false()
	await _main.solo_begin_targeting(u, false)
	await _runner.simulate_frames(2)
	assert_bool(CoreActivation.shoot_verdict(_main, u, target).ok).is_true()
	if not _asked:
		_answer.call_deferred("Teleport", 3, false, false, false)
	assert_bool(await CoreActivation.human_shoot(_main, u, target)).is_true()
	assert_object(CoreActivation.last_target).is_same(target)
	assert_bool(_asked).is_true()
	assert_float(u.models[0].node.global_position.x).is_equal_approx(2.9 * INCH, 0.00001)
	CoreActivation.close_session(_main, u.unit_id)


func test_charge_target_measured_from_the_landing() -> void:
	assert_object(_main.solo_controller).is_null()
	var u := _unit(1, "Scout", Vector3.ZERO, "gff")
	u.unit_properties.merge({"faction_folder": "wormhole_daemons_of_change", "special_rules": ["Teleport"]}, true)
	var target := _unit(2, "Guard", Vector3.RIGHT * 4.9 * INCH, "gff")
	var m: ModelInstance = target.models[0]
	var body: Node3D = _main.object_manager.spawn_miniature(m.node.global_position, false)
	body.set_meta("game_unit", target)
	m.node.queue_free()
	m.node = body
	await _runner.simulate_frames(3)
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	assert_bool(CoreActivation.melee_verdict(u, target).ok).is_false()
	await _main.solo_begin_targeting(u, true)
	_answer.call_deferred("Teleport", 3, false, false, false)
	assert_bool(await SoloHarness.click_target(_main, target)).is_true()
	for i in 8:
		if u.unit_properties.has("teleport_to"): break
		await _runner.simulate_frames(1)
	assert_bool(_asked).is_true()
	assert_object(SoloHarness.targeting_unit(_main)).is_null()
	assert_bool(u.unit_properties.has("teleport_to")).is_true()


func test_manual_activation_does_not_prompt_or_move() -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var u := _unit(1, "Scout", Vector3.ZERO, "aofs")
	u.unit_properties.merge({"faction_folder": "shadow_stalkers", "special_rules": ["Ethereal"]}, true)
	_answer.call_deferred("Ethereal", 6, false, true)
	await _main.radial_menu_controller.card_start_activation(u)
	await _runner.simulate_frames(2)
	assert_bool(_asked).is_false()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	assert_vector(u.models[0].node.global_position).is_equal(Vector3.ZERO)


func _finish_with_landing(u: GameUnit, resumed: Array) -> void:
	await _main.radial_menu_controller.card_end_activation(u)
	resumed.append(true)


func test_next_round_discards_the_open_landing_instead_of_answering_it() -> void:
	_unit(2, "Guard", Vector3.LEFT * 2 * INCH, "gff")
	var u := _unit(1, "Scout", Vector3.ZERO, "gff")
	u.unit_properties.merge({"faction_folder": "wormhole_daemons_of_change", "special_rules": ["Teleport"]}, true)
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var resumed := []
	_finish_with_landing(u, resumed)
	await _runner.simulate_frames(2)
	assert_bool(_main.has_node("TeleportLanding")).is_true()
	(_main.get_node("UI/HUD/TopBar").items()["next"] as Button).pressed.emit()
	await _runner.simulate_frames(2)
	var prompt := SoloHarness.action_confirm(_main)
	assert_object(prompt).is_not_null()
	prompt.ok_button.pressed.emit()
	await _runner.simulate_frames(4)
	assert_int(_main.opr_army_manager.current_round).is_equal(2)
	assert_bool(_main.has_node("TeleportLanding")).is_false()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	assert_bool(_main.find_children("*", "Button", true, false).any(func(b): return b.is_visible_in_tree() and b.text == "Skip")).is_false()
	_click(Vector3.RIGHT * 2 * INCH)
	await _runner.simulate_frames(2)
	assert_array(resumed).is_empty()
	assert_bool(u.is_activated).is_false()
	assert_vector(u.models[0].node.global_position).is_equal(Vector3.ZERO)
	assert_bool(_main.battle_log.entries().any(func(e): return str(e.text).contains("Teleport"))).is_false()
	# A cancelled End must release its re-entry guard, too.
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	_answer.call_deferred("Teleport", 3, false)
	await _main.radial_menu_controller.card_end_activation(u)
	await _runner.simulate_frames(2)
	assert_bool(_asked).is_true()
	assert_bool(u.is_activated).is_true()
	assert_float(u.models[0].node.global_position.x).is_equal_approx(2.9 * INCH, 0.00001)


func test_interrupt_landing_when_removing_loading_or_disconnecting(interruption: String,
		test_parameters := [["delete"], ["load"], ["peer"], ["server"]]) -> void:
	var u := _unit(1, "Scout", Vector3.ZERO, "gff")
	u.unit_properties.merge({"faction_folder": "wormhole_daemons_of_change", "special_rules": ["Teleport"]}, true)
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var resumed := []
	_finish_with_landing(u, resumed)
	await _runner.simulate_frames(2)
	assert_bool(_main.has_node("TeleportLanding")).is_true()
	match interruption:
		"delete": _main.radial_menu_controller._delete_unit({"game_unit": u})
		"load": _main.save_manager.load_completed.emit(1)
		"peer": _main.network_manager.player_disconnected.emit(2)
		"server": _main.network_manager.server_disconnected.emit()
	await _runner.simulate_frames(2)
	assert_bool(_main.has_node("TeleportLanding")).is_false()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	assert_array(resumed).is_empty()
	assert_bool(u.unit_properties.has("teleport_to")).is_false()


# === A joined unit: each member by his own rule (rules epoch 249) ===

## Two squad models at 0 and -2 inches, the Hero at 2 inches: one unit, and only `bearer` has Ethereal.
func _joined(bearer: String, other := "") -> Array:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_JOINED_EXTRA_MOVES
	var squad := E2EBoot.make_unit(_main.object_manager, 1, "Squad", [Vector3.ZERO, Vector3(0, 0, -2 * INCH)])
	var hero := E2EBoot.make_unit(_main.object_manager, 1, "Captain", [Vector3(2 * INCH, 0, 0)])
	var n := 7200
	for u: GameUnit in [squad, hero]:
		for m: ModelInstance in u.models:
			n += 1
			m.node.set_meta("network_id", n)
		u.source_type = "opr"
		u.source_data = OPRApiClient.OPRUnit.new()
		var named := u.get_name() == bearer
		var book := "halflings" if other == "Teleport" and not named else "shadow_stalkers"   # a book that knows the rule
		u.unit_properties.merge({"game_system": "aof", "faction_folder": book, "special_rules": ["Ethereal"] if named else ([] if other.is_empty() else [other])}, true)
		_main.opr_army_manager.game_units[u.unit_id] = u
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	var foe := _unit(2, "Guard", Vector3(-9 * INCH, 0, 0), "aof")
	assert_object(foe).is_not_null()
	SoloHarness.controller(_main)
	return [squad, hero]


func _spots(u: GameUnit) -> Array:
	return u.models.map(func(m): return Vector2(m.node.global_position.x, m.node.global_position.z) / INCH)


func _said(part: String) -> int:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e.text).contains(part)).size()


var _space_seen := {}
var _texts_seen := []


## Press Later (at a start) or Skip (at the end), whichever ring shows up.
func _decline(word: String) -> void:
	if _main.get_node_or_null("TeleportLanding") == null:
		return
	_asked = true
	_texts_seen = _main.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text)
	SoloHarness.press_deploy_ui_button(_main, word)


## The player's two clicks on the ring that shows up: `apart` first (refused, if given), then `to`.
func _land(shown: int, to: Vector2, apart: Variant = null) -> void:
	var ghost := _main.get_node_or_null("TeleportLanding") as PlacementGhost
	if ghost == null:
		return
	_asked = true
	_space_seen = ghost._space.duplicate()
	_texts_seen = _main.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text)
	assert_int(ghost._shape.size()).override_failure_message("models in the ghost").is_equal(shown)
	if apart != null:
		_click(Vector3(apart.x, 0, apart.y) * INCH)
		assert_bool(ghost.is_queued_for_deletion()).override_failure_message("a landing that leaves the unit apart went through").is_false()
	_click(Vector3(to.x, 0, to.y) * INCH)
	if not ghost.is_queued_for_deletion():
		ghost._finish(false)


func test_only_the_hero_who_has_ethereal_is_set_down_and_not_away_from_his_squad() -> void:
	var pair := _joined("Captain")
	var squad: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	var stood := _spots(squad)
	_land.call_deferred(1, Vector2(0, 1.9), Vector2(6, 0))
	await _main.radial_menu_controller.card_start_activation(squad)
	await _runner.simulate_frames(2)
	assert_bool(_asked).override_failure_message("the Hero's own Ethereal was not offered").is_true()
	assert_bool(_texts_seen.any(func(t): return str(t).contains("-6\" movement for Captain"))).override_failure_message("who pays is not named").is_true()
	assert_array(_spots(squad)).override_failure_message("the squad went along").is_equal(stood)
	assert_float((_spots(hero)[0] as Vector2).distance_to(Vector2(0, 1.9))).is_less(0.05)
	assert_int(_said("would not stand together there")).is_equal(1)
	assert_int(_said("Captain is set down, Squad stays")).is_equal(1)
	assert_bool(hero.unit_properties.has("teleport_used_this_activation")).is_true()
	assert_bool(squad.unit_properties.has("teleport_used_this_activation")).is_false()
	# a landing at the start commits the activation, as it does for a whole unit: there is no Cancel
	assert_bool(CoreActivation.can_cancel(squad.unit_id)).is_false()
	# a load or a lost connection opens the same activation again: no second landing for the Hero, and he still pays
	CoreActivation.close_session(_main, squad.unit_id)
	_asked = false
	_land.call_deferred(1, Vector2(0, 3))
	assert_bool(await TeleportLanding.offer(_main, squad, [], {})).is_false()
	await _runner.simulate_frames(2)
	assert_bool(_asked).override_failure_message("the Hero was asked for a second landing").is_false()
	assert_int(_said("Captain has landed in this activation already")).is_equal(1)
	assert_float((_spots(hero)[0] as Vector2).distance_to(Vector2(0, 1.9))).is_less(0.05)
	assert_bool(hero.unit_properties.has("teleport_used_this_activation")).is_true()
	assert_bool(squad.unit_properties.has("teleport_used_this_activation")).is_false()


func test_the_squads_ethereal_leaves_the_hero_where_he_stands_at_the_end() -> void:
	var pair := _joined("Squad")
	var squad: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	hero.unit_properties["teleport_activation"] = AiActRecorder.activation_serial   # left over from an earlier activation
	_answer.call_deferred("Ethereal", 6, true, true)
	await _main.radial_menu_controller.card_start_activation(squad)
	await _runner.simulate_frames(2)
	assert_bool(hero.unit_properties.has("teleport_activation")).override_failure_message("the Hero still pays for an old landing").is_false()
	# a start that set nobody down keeps its Cancel, and the Cancel takes back what was stamped in the activation
	squad.unit_properties.merge({"teleport_used_this_activation": true, "teleport_to": Vector2.ZERO}, true)
	CoreActivation.cancel(_main, squad)
	await _runner.simulate_frames(2)
	assert_bool(CoreActivation.session_open(squad.unit_id)).is_false()
	for key in ["teleport_used_this_activation", "teleport_to"]:
		assert_bool(squad.unit_properties.has(key)).override_failure_message("Cancel left the mark %s" % key).is_false()
	_answer.call_deferred("Ethereal", 6, true, true)
	await _main.radial_menu_controller.card_start_activation(squad)
	await _runner.simulate_frames(2)
	_asked = false
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	_land.call_deferred(2, Vector2(4, -1))
	await _main.radial_menu_controller.card_end_activation(squad)
	await _runner.simulate_frames(2)
	assert_bool(_asked).is_true()
	assert_float((_spots(squad)[0] as Vector2).distance_to(Vector2(4, 0))).is_less(0.05)
	assert_float((_spots(squad)[1] as Vector2).distance_to(Vector2(4, -2))).is_less(0.05)
	assert_float((_spots(hero)[0] as Vector2).distance_to(Vector2(2, 0))).override_failure_message("the Hero went along").is_less(0.05)
	assert_int(_said("Squad is set down, Captain stays")).is_equal(1)


func test_after_the_heros_landing_only_the_squad_jumps_by_its_own_teleport() -> void:
	var pair := _joined("Captain", "Teleport")
	var squad: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	_land.call_deferred(1, Vector2(0, 1.9))
	await _main.radial_menu_controller.card_start_activation(squad)
	await _runner.simulate_frames(2)
	var hero_at := _spots(hero)
	_asked = false
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	assert_str(CoreActivation.member_teleport_rule(squad)).is_equal("Teleport")
	_land.call_deferred(2, Vector2(1, -1))
	await _main.radial_menu_controller.card_end_activation(squad)
	await _runner.simulate_frames(2)
	assert_bool(_asked).is_true()
	assert_array(_space_seen.get("who", [])).is_equal([squad.unit_id])
	assert_float((_space_seen.from as Vector2).distance_to(Vector2(0, -INCH))).override_failure_message("the ring is not the squad's").is_less(0.001)
	assert_array(_spots(hero)).override_failure_message("the Hero jumped a second time").is_equal(hero_at)
	assert_float((_spots(squad)[0] as Vector2).distance_to(Vector2(1, 0))).is_less(0.05)
	assert_bool(hero.unit_properties.has("teleport_activation")).override_failure_message("the Hero keeps the price past the end").is_false()


func test_a_squad_that_falls_after_the_heros_landing_gives_him_no_second_one() -> void:
	var squad: GameUnit = _joined("Captain")[0]
	_land.call_deferred(1, Vector2(0, 1.9))
	await _main.radial_menu_controller.card_start_activation(squad)
	await _runner.simulate_frames(2)
	for m in squad.models:
		m.is_alive = false
	_asked = false
	_decline.call_deferred("Skip")
	await _main.radial_menu_controller.card_end_activation(squad)
	await _runner.simulate_frames(2)
	assert_bool(_asked).override_failure_message("the Hero got a second landing").is_false()


func test_a_fallen_squad_is_measured_from_its_first_survivor() -> void:
	var pair := _joined("nobody", "Teleport")
	var squad: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	hero.unit_properties.merge({"faction_folder": "halflings", "special_rules": ["Teleport"]}, true)
	hero.models[0].node.global_position = Vector3.ZERO
	var second := E2EBoot.make_unit(_main.object_manager, 1, "Herald", [Vector3(2 * INCH, 0, 0)])
	second.models[0].node.set_meta("network_id", 7299)
	second.source_type = "opr"
	second.source_data = OPRApiClient.OPRUnit.new()
	second.unit_properties.merge({"game_system": "aof", "faction_folder": "halflings", "special_rules": []}, true)
	_main.opr_army_manager.game_units[second.unit_id] = second
	EquipmentDistributor.attach_hero_to_unit(second, squad)
	for m in squad.models:
		m.is_alive = false
	var session := {}
	_land.call_deferred(2, Vector2(2, 0), Vector2(3.5, 0))   # 3.5" from the first Hero is out of reach
	assert_bool(await TeleportLanding.offer(_main, squad, [{"t": "intent", "kind": AiDecision.Action.ADVANCE}], session)).is_true()
	var spots: Dictionary = session.landing.spots
	assert_float((spots[7299] as Vector2).x).override_failure_message("both move by 2 inches").is_equal_approx(4 * INCH, 0.001)


func test_a_fallen_squad_is_asked_by_its_first_survivor_alone() -> void:
	var squad: GameUnit = _joined("nobody")[0]
	var second := E2EBoot.make_unit(_main.object_manager, 1, "Herald", [Vector3(-2 * INCH, 0, 0)])
	second.models[0].node.set_meta("network_id", 7299)
	second.source_type = "opr"
	second.source_data = OPRApiClient.OPRUnit.new()
	second.unit_properties.merge({"game_system": "aof", "faction_folder": "shadow_stalkers", "special_rules": ["Ethereal"]}, true)
	_main.opr_army_manager.game_units[second.unit_id] = second
	EquipmentDistributor.attach_hero_to_unit(second, squad)
	for m in squad.models:
		m.is_alive = false
	assert_bool(TeleportLanding.may_offer(squad)).is_false()
	_land.call_deferred(1, Vector2(0, 3))
	assert_bool(await TeleportLanding.offer(_main, squad, [], {})).is_false()


func test_a_hero_who_has_not_used_his_ethereal_cannot_walk_and_jump(other: String, test_parameters := [[""], ["Teleport"]]) -> void:
	var pair := _joined("Captain", other)
	var squad: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	assert_str(CoreActivation.member_teleport_rule(squad)).is_equal(other)
	_decline.call_deferred("Later")
	await _main.radial_menu_controller.card_start_activation(squad)
	await _runner.simulate_frames(2)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var walked := []
	for m in squad.models + hero.models:
		m.node.global_position += Vector3.RIGHT * 6 * INCH
		walked.append({"node": m.node, "inches": 6.0})
	await SoloHarness.drop(_main, walked)
	assert_bool(CoreActivation.place(_main, squad, AiDecision.Action.ADVANCE, {}).ok).is_true()
	_asked = false
	_decline.call_deferred("Skip")
	await _main.radial_menu_controller.card_end_activation(squad)
	await _runner.simulate_frames(2)
	assert_bool(_asked).override_failure_message("a landing was offered that the Hero cannot pay for").is_false()
	assert_int(_said("allowance is 0.0")).is_equal(1)


func test_a_landing_keeps_every_model_on_the_table() -> void:
	SoloHarness.controller(_main)
	var edge: float = _main.solo_controller._table_half_extents().x / INCH
	var u := E2EBoot.make_unit(_main.object_manager, 1, "Rank", [Vector3((edge - 5) * INCH, 0, 0), Vector3((edge - 3) * INCH, 0, 0)])
	u.models[0].node.set_meta("network_id", 7301)
	u.models[1].node.set_meta("network_id", 7302)
	u.source_type = "opr"
	u.source_data = OPRApiClient.OPRUnit.new()
	u.unit_properties.merge({"game_system": "aof", "faction_folder": "shadow_stalkers", "special_rules": ["Ethereal"]}, true)
	_main.opr_army_manager.game_units[u.unit_id] = u
	_unit(2, "Guard", Vector3.LEFT * 9 * INCH, "aof")
	_land.call_deferred(2, Vector2(edge - 2.5, 0), Vector2(edge - 1, 0))   # the first click puts a model over the edge
	await _main.radial_menu_controller.card_start_activation(u)
	await _runner.simulate_frames(2)
	assert_float((_spots(u)[1] as Vector2).x).is_equal_approx(edge - 1.5, 0.05)


## Ask the open ring whether the unit may stand at each of these points, then close it unanswered.
func _probe(points: Array, seen: Array) -> void:
	var ghost := _main.get_node_or_null("TeleportLanding") as PlacementGhost
	if ghost == null:
		return
	for p: Vector3 in points:
		ghost._cursor = p
		seen.append(ghost.is_valid_now())
	ghost._finish(false)


## `metres` from the right table edge for each model; the first base flush with it, a 1" jump along the edge.
func _at_the_edge(base_mm: int, metres: Array, centres: Array) -> Array:
	SoloHarness.controller(_main)
	var edge: float = _main.solo_controller._table_half_extents().x
	var u := E2EBoot.make_unit(_main.object_manager, 1, "Rank", metres.map(func(d): return Vector3(edge - d, 0, 0)))
	for i in u.models.size():
		u.models[i].node.set_meta("network_id", 7301 + i)
	u.source_type = "opr"
	u.source_data = OPRApiClient.OPRUnit.new()
	u.unit_properties.merge({"game_system": "aof", "faction_folder": "shadow_stalkers", "special_rules": ["Ethereal"], "base_size_round": base_mm}, true)
	_main.opr_army_manager.game_units[u.unit_id] = u
	_unit(2, "Guard", Vector3.LEFT * 9 * INCH, "aof")
	var seen := []
	_probe.call_deferred(centres.map(func(d): return Vector3(edge - d, 0, INCH)), seen)
	await TeleportLanding.offer(_main, u, [], {})
	return seen


func test_a_base_flush_with_the_edge_may_jump_along_it() -> void:
	assert_array(await _at_the_edge(32, [0.0161, 0.0661], [0.0411, 0.0401])).is_equal([true, false])


func test_a_wide_base_that_hangs_over_the_edge_is_refused() -> void:
	assert_array(await _at_the_edge(50, [0.075], [0.021, 0.026])).is_equal([false, true])


func _marks(u: GameUnit) -> Array:
	return ["teleport_used_this_activation", "teleport_activation", "teleport_to"].map(func(k): return u.unit_properties.get(k))


## The guest's own table asks as the host's does: the same members, the same tape, the same marks. Before epoch 249 the whole unit goes.
func test_an_online_guest_is_asked_member_by_member_as_the_host_is() -> void:
	var pair := _joined("Squad")
	var squad: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	var kept: Node = _main.network_manager
	var slots: Dictionary = _main.solo_ai_slots
	var guest: WireNet = auto_free(WireNet.new())
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var all: Array = squad.models + hero.models
	var home := all.map(func(m): return m.node.global_position)
	for epoch: int in [AiActRecorder.EPOCH_JOINED_EXTRA_MOVES - 1, AiActRecorder.EPOCH_JOINED_EXTRA_MOVES]:
		AiActRecorder.rules_epoch = epoch
		var alone := epoch == AiActRecorder.EPOCH_JOINED_EXTRA_MOVES
		for tape: Array in [[], [{"t": "intent", "kind": AiDecision.Action.ADVANCE}]]:
			var seen := []
			for net: Node in [kept, guest]:
				_main.network_manager = net
				_main.solo_ai_slots = slots if net == kept else {}
				assert_bool(net.is_multiplayer_active() and not net.is_host).is_equal(net == guest)
				for i in all.size():
					all[i].node.global_position = home[i]
				for u: GameUnit in pair:
					for key in ["teleport_used_this_activation", "teleport_activation", "teleport_to", "start_landing"]:
						u.unit_properties.erase(key)
				if tape.is_empty():   # a mark from an earlier activation: the start clears it at every seat
					hero.unit_properties["teleport_used_this_activation"] = true
				var session := {}
				var played := tape.duplicate(true)
				_land.call_deferred(2 if alone else 3, Vector2(0, 1))
				assert_bool(await TeleportLanding.offer(_main, squad, played, session)).is_true()
				await _runner.simulate_frames(2)
				if not tape.is_empty():
					assert_array(played[0].get("who", [])).is_equal([squad.unit_id] if alone else [])
				assert_bool(_spots(hero) == [Vector2(2, 0)] or tape.is_empty() and not alone).override_failure_message("the Hero went along").is_true()
				seen.append(var_to_bytes([played, _spots(squad), _spots(hero), _marks(squad), _marks(hero), session.get("landing", {}).get("spots", {}),
					_texts_seen.filter(func(l: String) -> bool: return l.contains("Click a landing"))]))
			assert_bool(seen[0] == seen[1]).override_failure_message("the guest's landing differs, epoch %d, %s" % [epoch, tape]).is_true()
	_main.network_manager = kept
	_main.solo_ai_slots = slots


## The table goes while the ring of a joined unit's start is open: nobody landed, no mark is spent or told, and the next start asks again.
func test_a_ring_that_ends_with_its_table_leaves_no_half_landing(interruption: String,
		test_parameters := [["load"], ["peer"], ["server"], ["round"]]) -> void:
	var pair := _joined("Captain")
	var squad: GameUnit = pair[0]
	var stood := [_spots(pair[0]), _spots(pair[1])]
	_main.radial_menu_controller.card_start_activation(squad)
	await _runner.simulate_frames(3)
	assert_bool(_main.has_node("TeleportLanding")).is_true()
	match interruption:
		"load": _main.save_manager.load_completed.emit(1)
		"peer": _main.network_manager.player_disconnected.emit(2)
		"server": _main.network_manager.server_disconnected.emit()
		"round": _main.opr_army_manager.round_advanced.emit(2)
	await _runner.simulate_frames(3)
	assert_bool(_main.has_node("TeleportLanding")).is_false()
	assert_array([_spots(pair[0]), _spots(pair[1])]).is_equal(stood)
	for u: GameUnit in pair:
		assert_array(_marks(u) + [u.unit_properties.get("start_landing")]).is_equal([null, null, null, null])
	assert_bool(CoreActivation.session_open(squad.unit_id)).is_false()
	_asked = false
	_land.call_deferred(1, Vector2(0, 1.9))
	await _main.radial_menu_controller.card_start_activation(squad)
	await _runner.simulate_frames(2)
	assert_bool(_asked).override_failure_message("the next start does not ask").is_true()
	assert_bool(pair[1].unit_properties.has("teleport_used_this_activation")).is_true()
