extends GdUnitTestSuite
const LIST := "res://test/fixtures/wolf_brothers_3000.json"
const INCH := 0.0254

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _import(names: Array, player: int) -> Array[GameUnit]:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LIST))
	data["units"] = (data["units"] as Array).filter(
		func(u: Dictionary) -> bool: return u["name"] in names
	)
	for u: Dictionary in data["units"]:
		u["rules"] = (u["rules"] as Array).filter(
			func(r: Dictionary) -> bool: return r["name"] != "Wolfborn"
		)
	var had: Array = _t.main.opr_army_manager.game_units.values()
	await _t.import_data(data, player)
	var out: Array[GameUnit] = []
	for wanted: String in names:
		for u: GameUnit in _t.main.opr_army_manager.game_units.values():
			if u not in had and u.get_name().begins_with(wanted):
				out.append(u)
	return out


func _deploy(unit: GameUnit, x_in: float) -> void:
	var pos: Vector3 = unit.models[0].node.global_position
	await _t.walk(unit, x_in - pos.x / INCH, -pos.z / INCH, CoreActivation.CAP_OFF)


func _offered(unit: GameUnit, enabled := true) -> bool:
	var old := GraphicsSettings.auto_action_verbs
	GraphicsSettings.auto_action_verbs = enabled
	var offered: bool = _t.main.radial_menu_controller._solo_auto_available(unit)
	GraphicsSettings.auto_action_verbs = old
	return offered


func test_a_five_inch_drag_spends_the_auto_move_but_leaves_the_shot(timeout := 60000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.main.child_entered_tree.connect(
		func(n: Node) -> void:
			if n is PromptCard:
				n.call_deferred("resolve", true)
	)
	var am: OPRArmyManager = _t.main.opr_army_manager
	am.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var walker: GameUnit = (await _import(["Wolf Veteran Combat Walker"], 1))[0]
	var foe: GameUnit = (await _import(["Wolf Master Brother"], 2))[0]
	await _deploy(walker, -6.0)
	await _deploy(foe, 6.0)
	am.game_phase = OPRArmyManager.GamePhase.PLAYING
	assert_bool(await _t.start(walker)).override_failure_message("\n".join(_t.lines)).is_true()
	var sc: SoloController = _t.main.solo_controller
	assert_bool(_offered(walker, false)).is_false()
	assert_bool(_offered(walker)).is_true()
	assert_bool(sc.player_intent(walker, AiDecision.Action.CHARGE, foe).has("refused")).is_false()
	var model: Node3D = walker.models[0].node
	var start := model.global_position
	await _t.walk(walker, 5.0, 0.0, CoreActivation.CAP_ADVANCE)
	var landed := model.global_position
	assert_float((landed.x - start.x) / INCH).is_equal_approx(5.0, 0.05)
	assert_bool(_offered(walker)).is_false()
	for verb in [AiDecision.Action.CHARGE, AiDecision.Action.ADVANCE, AiDecision.Action.RUSH]:
		assert_str(sc.player_intent(walker, verb, foe).get("refused", "")).contains("already moved")
	for verb in [AiDecision.Action.ADVANCE, AiDecision.Action.RUSH]:
		assert_str(sc.player_intent(walker, verb, null, start).get("refused", "")).contains(
			"already moved"
		)
	assert_bool(sc.player_intent(walker, AiDecision.Action.HOLD, foe).get("shoot", false)).is_true()
	await SoloHarness.auto_verb(_t.main, walker, AiDecision.Action.CHARGE, foe)
	assert_str("\n".join(_t.lines)).contains("already moved")
	assert_vector(model.global_position).is_equal(landed)


func test_a_joined_hero_walks_out_and_back_without_undo(timeout := 90000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	var switches: Array[bool] = []
	_t.main.child_entered_tree.connect(
		func(n: Node) -> void:
			if n is PromptCard:
				if n.title == "Change movement mode?":
					switches.append(not switches.is_empty())  # Keep first, reset on the second request.
					n.call_deferred("resolve", switches.back())
				else:
					n.call_deferred("resolve", true)
	)
	var am: OPRArmyManager = _t.main.opr_army_manager
	am.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
		"res://test/fixtures/card_list_gf_custodian_brothers_1000.json"))
	data.units = [data.units[1], data.units[2]]
	await _t.import_data(data, 1)
	var hero: GameUnit = am.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.is_attached())[0]
	var host: GameUnit = hero.get_attached_to()
	var i := 0
	for m: ModelInstance in host.get_alive_models_with_attached():
		var p := m.node.global_position
		await _t.walk(host, -p.x / INCH, (i - 3) * 1.65 - p.z / INCH, CoreActivation.CAP_OFF, [m])
		i += 1
	var foe: GameUnit = (await _import(["Wolf Master Brother"], 2))[0]
	await _deploy(foe, 8.0)
	am.game_phase = OPRArmyManager.GamePhase.PLAYING
	assert_bool(await _t.start(host)).override_failure_message("\n".join(_t.lines)).is_true()
	var sc: SoloController = _t.main.solo_controller
	assert_bool(_offered(host)).is_true()
	assert_bool(sc.player_intent(host, AiDecision.Action.CHARGE, foe).has("refused")).is_false()
	var start: Vector3 = hero.models[0].node.global_position
	var ledger = _t.main.move_trails.ledger
	var before: int = ledger.entries_for_unit(hero.unit_id).size()
	var peer: int = _t.main.network_manager.get_my_peer_id()
	# Undo only takes back the latest release. Try it first with a single drop.
	await _t.walk(host, 1.0, 0.0, CoreActivation.CAP_ADVANCE, hero.models)
	assert_bool(_offered(host)).is_false()
	assert_str(_t.main.undo_manager.undo_for(peer)).starts_with("Take back move")
	assert_int(ledger.entries_for_unit(hero.unit_id).size()).is_equal(before)
	assert_bool(_offered(host)).is_true()
	assert_bool(sc.player_intent(host, AiDecision.Action.CHARGE, foe).has("refused")).is_false()

	await _t.walk(host, 1.0, 0.0, CoreActivation.CAP_ADVANCE, hero.models)
	await _t.walk(host, -1.0, 0.0, CoreActivation.CAP_ADVANCE, hero.models)
	assert_vector(hero.models[0].node.global_position).is_equal_approx(start, Vector3.ONE * 0.0001)
	assert_int(ledger.entries_for_unit(hero.unit_id).size()).is_equal(before + 2)
	assert_bool(_offered(host)).is_false()
	assert_str(sc.player_intent(host, AiDecision.Action.CHARGE, foe).get("refused", "")).contains("already moved")
	var point := start + Vector3.LEFT * 4.0 * INCH
	assert_str(sc.player_intent(host, AiDecision.Action.RUSH, null, point).get("refused", "")).contains("already moved")
	assert_bool(sc.player_intent(host, AiDecision.Action.HOLD, foe).get("shoot", false)).is_true()
	await _t.main._on_movement_cap_pressed(ObjectManager.MovementCap.RUSH)
	assert_int(switches.size()).override_failure_message("Ask before clearing the Hero's two drops").is_equal(1)
	assert_int(_t.main.object_manager._movement_cap).is_equal(ObjectManager.MovementCap.ADVANCE)
	assert_int(ledger.entries_for_unit(hero.unit_id).size()).is_equal(before + 2)
	assert_str(_t.main.undo_manager.undo_for(peer)).starts_with("Take back move")
	assert_int(ledger.entries_for_unit(hero.unit_id).size()).is_equal(before + 1)
	assert_bool(_offered(host)).is_false()

	await _t.walk(host, -1.0, 0.0, CoreActivation.CAP_ADVANCE, hero.models)
	await _t.main._on_movement_cap_pressed(ObjectManager.MovementCap.RUSH)
	assert_int(switches.size()).is_equal(2)
	assert_int(_t.main.object_manager._movement_cap).is_equal(ObjectManager.MovementCap.RUSH)
	assert_int(ledger.entries_for_unit(hero.unit_id).size()).is_equal(before)
	assert_bool(_offered(host)).is_true()
