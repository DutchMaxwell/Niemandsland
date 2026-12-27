extends "res://test/support/real_clicks_suite.gd"
## E2E — the shooting-target left click asks the rules core for the volley before any attack die has fallen.
## A before-attack die (Reckless Piercing, Spell Drain, Mend, Fatigue Debuff) must not make the core answer
## "could not check this target": the target click still opens the shot, and the real volley rolls afterwards.
## Real: main.tscn, the card's Activate, a real right-click + radial Shoot entry, a real viewport left click,
## the production TTS list parser + OPRArmyManager.spawn_army and NmlCore. Constructed: the list JSON and board spots.

const ARMY_DAEMONS := "Q59-nh6A1AhRBrLR"
const ARMY_SKY_CITY := "AcDXPPXmWrgHChlS"
const ARMY_JACKALS := "BKi_hJaJflN8ZorH"
const OwnerResend := preload("res://test/support/owner_resend_harness.gd")
const Shot := preload("res://test/support/shot_facade.gd")


func _list_data(system: String, army_id: String, rows: Array) -> Dictionary:
	var units: Array = []
	for row: Dictionary in rows:
		var weapons: Array = []
		for weapon: Dictionary in row.get("weapons", []):
			weapons.append({"name": str(weapon["name"]), "range": int(weapon.get("range", 24)),
				"attacks": int(weapon.get("attacks", 1)), "count": int(weapon.get("count", 1)),
				"specialRules": []})
		var key := str(row["name"]).to_lower().replace(" ", "_")
		units.append({
			"id": "u_" + key, "selectionId": "u_%s-0" % key, "name": str(row["name"]), "customName": "",
			"size": int(row.get("size", 1)), "cost": 100, "quality": int(row.get("quality", 4)),
			"defense": int(row.get("defense", 4)), "bases": {"round": "32", "square": "32"},
			"rules": row.get("rules", []), "loadout": weapons, "combined": false, "joinToUnit": null,
			"armyId": army_id,
		})
	return {"id": "list_%s" % army_id, "name": "List %s" % army_id, "gameSystem": system, "units": units}


func _place(unit: GameUnit, pos: Vector3) -> void:
	unit.unit_properties.erase("in_reserve")
	for i in unit.models.size():
		var model := unit.models[i] as ModelInstance
		if model == null or model.node == null or not is_instance_valid(model.node):
			continue
		model.node.global_position = pos + Vector3(0.0, 0.0, 0.045 * i)
		model.node.visible = true


func _spawn_list(pid: int, data: Dictionary, spots: Dictionary) -> Dictionary:
	var manager: OPRArmyManager = _t.main.opr_army_manager
	manager.model_library = null
	var client := OPRApiClient.new()
	var army := client.build_army_offline(data)
	client.free()
	assert_object(army).override_failure_message("the production list importer rejected P%d's list" % pid).is_not_null()
	if army == null:
		return {}
	army.player_id = pid
	manager.armies[pid] = army
	await manager.spawn_army(army)
	manager.settle_spawn_drop()
	await _t.runner.simulate_frames(4)
	var out := {}
	for entry in manager.get_game_units_for_player(pid):
		var unit := entry as GameUnit
		var unit_name := str(unit.unit_properties.get("name", ""))
		if spots.has(unit_name):
			_place(unit, spots[unit_name])
			out[unit_name] = unit
	await _t.runner.simulate_frames(4)
	assert_int(out.size()).override_failure_message(
		"missing list units for P%d (wanted %s)" % [pid, spots.keys()]).is_equal(spots.size())
	return out


func _frame_table() -> void:
	var camera: Camera3D = _t.main.get_viewport().get_camera_3d()
	if camera != null:
		camera.global_position = Vector3(0.0, 0.55, 0.35)
		camera.look_at(Vector3(0.0, 0.0, 0.0), Vector3.UP)
	await _t.runner.simulate_frames(4)


func _activate_card(unit: GameUnit) -> void:
	_t.main.unit_dock.present_unit(unit)
	await _t.runner.simulate_frames(4)
	var activate: Button = null
	for node in _t.main.unit_dock.find_children("*", "Button", true, false):
		var button := node as Button
		if button != null and button.text == "Activate" and button.is_visible_in_tree() \
				and not button.disabled and not button.is_queued_for_deletion():
			activate = button
			break
	assert_object(activate).override_failure_message("no Activate button on %s's card" % unit.get_name()).is_not_null()
	if activate == null:
		return
	var vp_size: Vector2 = _t.main.get_viewport().get_visible_rect().size
	await _wait_until(func() -> bool:
		var r := activate.get_global_rect()
		return r.position.x >= 0.0 and r.end.x <= vp_size.x and r.position.y >= 0.0 and r.end.y <= vp_size.y - 8.0, 5000)
	await _click_control(activate)
	await _t.runner.simulate_frames(2)


func _wait_session(unit: GameUnit) -> bool:
	return await _wait_until(func() -> bool: return CoreActivation.session_open(unit.unit_id), 5000)


func _roll_reckless(unit: GameUnit) -> void:
	var title := "%s — Reckless Piercing" % unit.get_name()
	var card: PromptCard = await _wait_card(title)
	assert_object(card).override_failure_message("Reckless Piercing card did not open").is_not_null()
	if card == null:
		return
	await _press_card(card, "Roll")
	assert_bool(await _wait_until(func() -> bool: return _card(title) == null, 5000)).override_failure_message(
		"Reckless Piercing card did not close after Roll").is_true()


func _wheel_shoot(unit: GameUnit) -> bool:
	var node: Node3D = (unit.models[0] as ModelInstance).node
	var opened := await _right_click_model(node)
	assert_bool(opened).override_failure_message("a real right-click opened no radial menu on %s" % unit.get_name()).is_true()
	if not opened:
		return false
	var picked := await _pick("solo_shoot")
	assert_bool(picked).override_failure_message("the real radial click picked no Shoot (picked %s)" % [_picked]).is_true()
	assert_bool(await _wait_until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == unit, 5000)).override_failure_message(
		"Shoot armed no targeting").is_true()
	return picked


func _model_screen_pt(unit: GameUnit) -> Vector2:
	var viewport := _t.main.get_viewport()
	var camera: Camera3D = viewport.get_camera_3d()
	if camera == null:
		return Vector2.INF
	var models: Array = unit.get_alive_models()
	if models.is_empty():
		return Vector2.INF
	var node: Node3D = (models[0] as ModelInstance).node
	for h in [0.02, 0.035, 0.01, 0.05, 0.0]:
		var pt: Vector2 = camera.unproject_position(node.global_position + Vector3(0.0, h, 0.0))
		var origin: Vector3 = camera.project_ray_origin(pt)
		var direction: Vector3 = camera.project_ray_normal(pt)
		var hit: Dictionary = _t.main.get_world_3d().direct_space_state.intersect_ray(
			PhysicsRayQueryParameters3D.create(origin, origin + direction * 100.0))
		if hit.get("collider") == node:
			return pt
	return camera.unproject_position(node.global_position + Vector3(0.0, 0.02, 0.0))


func _left_click_unit(unit: GameUnit) -> void:
	var viewport := _t.main.get_viewport()
	var pt := _model_screen_pt(unit)
	assert_bool(pt != Vector2.INF).override_failure_message("no screen point on %s" % unit.get_name()).is_true()
	if pt == Vector2.INF:
		return
	E2EBoot.motion_canvas(viewport, pt)
	await _t.runner.simulate_frames(1)
	E2EBoot.click_canvas(viewport, pt, true)
	await _t.runner.simulate_frames(1)
	E2EBoot.click_canvas(viewport, pt, false)
	await _t.runner.simulate_frames(8)


func _log_since(since: int) -> String:
	var out := PackedStringArray()
	for line in _t.lines.slice(since):
		out.append(str(line))
	return "\n".join(out)


func _wait_log(needle: String, since: int, ms := 20000) -> bool:
	return await _wait_until(func() -> bool: return _log_since(since).contains(needle), ms)


func _answer_guest_rolls(seen: Dictionary) -> void:
	if _guest == null:
		return
	for frame in _guest.wire.duplicate():
		if str(frame["t"]) != "request_roll":
			continue
		var p: Dictionary = frame["p"]
		var req := int(p["req"])
		if seen.has(req):
			continue
		seen[req] = true
		var faces: Array = []
		if str(p.get("kind", "")) == "choice":
			var ask: Dictionary = p.get("ask", {})
			var options: Array = (ask.get("choice", {}) as Dictionary).get("options", [])
			faces = [str(options[0])] if not options.is_empty() else []
		else:
			faces.resize(int(p.get("count", 0)))
			faces.fill(6)
		_guest.command_received.emit("roll_result", OwnerResend.answer_frame(_t.main, req, faces), int(frame["to"]))


func _wait_guest_log(needle: String, since: int, seen: Dictionary, ms := 20000) -> bool:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		_answer_guest_rolls(seen)
		if _log_since(since).contains(needle):
			return true
		await get_tree().process_frame
	return _log_since(since).contains(needle)


func _fire_button() -> Button:
	for node in _t.main.find_children("*", "Button", true, false):
		var button := node as Button
		if button != null and button.text == "Fire!" and button.is_visible_in_tree() \
				and not button.is_queued_for_deletion():
			return button
	return null


func test_hold_reckless_piercing_target_click_is_not_refused(timeout := 240000) -> void:
	await _boot("S1")
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var mine := await _spawn_list(1, _list_data("aof", ARMY_DAEMONS, [
		{"name": "Gunners", "rules": ["Reckless Piercing"], "weapons": [{"name": "Rifle", "attacks": 2}]},
	]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0)})
	var theirs := await _spawn_list(2, _list_data("aof", ARMY_DAEMONS, [
		{"name": "Foe"},
	]), {"Foe": Vector3(2.5 * INCH, 0.0, 0.0)})
	_frame_table()
	var shooter: GameUnit = mine["Gunners"]
	var foe: GameUnit = theirs["Foe"]
	await _activate_card(shooter)
	await _roll_reckless(shooter)
	SoloHarness.instant(_t.main, true)
	assert_bool(await _wait_session(shooter)).override_failure_message("Activate opened no core session").is_true()
	assert_bool(await _wheel_shoot(shooter)).is_true()
	var since := _t.lines.size()
	var runs := CoreActivation.target_door_runs
	await _left_click_unit(foe)
	assert_bool(await _wait_until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == null, 5000)) \
		.override_failure_message("the target click was refused:\n%s" % _log_since(since)).is_true()
	assert_int(CoreActivation.target_door_runs).is_greater(runs)
	var said := _log_since(since)
	assert_str(said).override_failure_message("the target check still refused the shot:\n%s" % said) \
		.not_contains("could not check this target")
	assert_bool(await _wait_log("%s fires" % shooter.get_name(), since)) \
		.override_failure_message("the accepted click fired nothing:\n%s" % _log_since(since)).is_true()
	assert_bool(await _wait_log("%s activated" % shooter.get_name(), since, 20000)) \
		.override_failure_message("the shot did not complete the activation:\n%s" % _log_since(since)).is_true()
	await E2EBoot.settle(get_tree())


func test_advance_spell_drain_target_click_is_not_refused(timeout := 240000) -> void:
	await _boot("S1")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var mine := await _spawn_list(1, _list_data("aof", ARMY_SKY_CITY, [
		{"name": "Gunners", "rules": ["Spell Drain"], "weapons": [{"name": "Rifle", "attacks": 2}]},
	]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0)})
	var theirs := await _spawn_list(2, _list_data("aof", ARMY_SKY_CITY, [
		{"name": "Foe", "rules": ["Caster(2)", "Tough(3)"]},
	]), {"Foe": Vector3(2.5 * INCH, 0.0, 0.0)})
	_frame_table()
	var shooter: GameUnit = mine["Gunners"]
	var foe: GameUnit = theirs["Foe"]
	foe.casts_per_round = 3
	foe.casts_current = 3
	await _activate_card(shooter)
	assert_bool(await _wait_session(shooter)).override_failure_message("Activate opened no core session").is_true()
	var before: Vector3 = (shooter.get_alive_models()[0] as ModelInstance).node.global_position
	await _t.walk(shooter, 1.5, 0.0, CoreActivation.CAP_ADVANCE)
	await _t.runner.simulate_frames(3)
	var after: Vector3 = (shooter.get_alive_models()[0] as ModelInstance).node.global_position
	assert_bool(after.distance_to(before) > 0.5 * INCH).override_failure_message("the Advance drag moved nothing").is_true()
	assert_bool(await _wheel_shoot(shooter)).is_true()
	var since := _t.lines.size()
	var runs := CoreActivation.target_door_runs
	await _left_click_unit(foe)
	assert_bool(await _wait_until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == null, 5000)) \
		.override_failure_message("the target click was refused:\n%s" % _log_since(since)).is_true()
	assert_int(CoreActivation.target_door_runs).is_greater(runs)
	var said := _log_since(since)
	assert_str(said).override_failure_message("the target check still refused the shot:\n%s" % said) \
		.not_contains("could not check this target")
	assert_bool(await _wait_log("Spell Drain", since)) \
		.override_failure_message("Spell Drain never ran on the accepted shot:\n%s" % _log_since(since)).is_true()
	assert_bool(await _wait_log("%s fires" % shooter.get_name(), since)) \
		.override_failure_message("the accepted click fired nothing:\n%s" % _log_since(since)).is_true()
	assert_bool(await _wait_log("%s activated" % shooter.get_name(), since, 20000)) \
		.override_failure_message("the shot did not complete the activation:\n%s" % _log_since(since)).is_true()
	await E2EBoot.settle(get_tree())


func test_split_over_two_targets_with_mend_is_not_refused(timeout := 240000) -> void:
	await _boot("S1")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var mine := await _spawn_list(1, _list_data("aof", ARMY_SKY_CITY, [
		{"name": "Gunners", "rules": ["Mend"], "weapons": [
			{"name": "Rifle", "attacks": 2}, {"name": "Cannon", "attacks": 2}]},
		{"name": "Patient", "rules": ["Tough(3)"]},
	]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0), "Patient": Vector3(-3.5 * INCH, 0.0, -1.8 * INCH)})
	var theirs := await _spawn_list(2, _list_data("aof", ARMY_SKY_CITY, [
		{"name": "FoeA"}, {"name": "FoeB"},
	]), {"FoeA": Vector3(2.5 * INCH, 0.0, 0.0), "FoeB": Vector3(2.5 * INCH, 0.0, 3.0 * INCH)})
	_frame_table()
	var shooter: GameUnit = mine["Gunners"]
	var patient: GameUnit = mine["Patient"]
	var foe_a: GameUnit = theirs["FoeA"]
	var foe_b: GameUnit = theirs["FoeB"]
	var wound := patient.get_alive_models()[0] as ModelInstance
	wound.wounds_max = 3
	wound.wounds_current = 2
	patient.unit_properties["wounds_taken"] = 1
	await _activate_card(shooter)
	assert_bool(await _wait_session(shooter)).override_failure_message("Activate opened no core session").is_true()
	assert_bool(await _wheel_shoot(shooter)).is_true()
	await SoloHarness.choose_split(_t.main, shooter, foe_a, ["Rifle"], ["Cannon"])
	await _t.runner.simulate_frames(2)
	var since := _t.lines.size()
	await _left_click_unit(foe_b)
	assert_bool(await _wait_until(func() -> bool: return _log_since(since).contains("Split fire declared"), 5000)) \
		.override_failure_message("the second target click was refused:\n%s" % _log_since(since)).is_true()
	var said := _log_since(since)
	assert_str(said).override_failure_message("the target check still refused the second target:\n%s" % said) \
		.not_contains("could not check this target")
	assert_bool(await _wait_until(func() -> bool: return _fire_button() != null, 5000)).override_failure_message(
		"the declared split offered no Fire! button:\n%s" % _log_since(since)).is_true()
	var fire := _fire_button()
	assert_object(fire).override_failure_message("the declared split offered no Fire! button").is_not_null()
	if fire == null:
		return
	await _click_control(fire)
	var expected := "Split fire: %s fires at %s and %s" % [shooter.get_name(), foe_a.get_name(), foe_b.get_name()]
	assert_bool(await _wait_log(expected, since)) \
		.override_failure_message("the split did not fire both groups:\n%s" % _log_since(since)).is_true()
	assert_bool(await _wait_log("fires Cannon at %s" % foe_a.get_name(), since)) \
		.override_failure_message("the Cannon group missed its first target:\n%s" % _log_since(since)).is_true()
	assert_bool(await _wait_log("fires Rifle at %s" % foe_b.get_name(), since)) \
		.override_failure_message("the Rifle group missed its second target:\n%s" % _log_since(since)).is_true()
	assert_bool(await _wait_log("Mend:", since)) \
		.override_failure_message("Mend never ran on the split volley:\n%s" % _log_since(since)).is_true()
	assert_bool(await _wait_log("%s activated" % shooter.get_name(), since, 20000)) \
		.override_failure_message("the split did not complete the activation:\n%s" % _log_since(since)).is_true()
	await E2EBoot.settle(get_tree())


func test_online_guest_shoots_past_fatigue_debuff(timeout := 240000) -> void:
	await _boot("OG2")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var mine := await _spawn_list(2, _list_data("aof", ARMY_DAEMONS, [
		{"name": "Gunners", "rules": ["Fatigue Debuff"], "weapons": [{"name": "Rifle", "attacks": 2}]},
	]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0)})
	var theirs := await _spawn_list(1, _list_data("aof", ARMY_DAEMONS, [
		{"name": "Foe"},
	]), {"Foe": Vector3(2.5 * INCH, 0.0, 0.0)})
	_frame_table()
	var shooter: GameUnit = mine["Gunners"]
	var foe: GameUnit = theirs["Foe"]
	await _activate_card(shooter)
	assert_bool(await _wait_session(shooter)).override_failure_message("Activate opened no core session").is_true()
	assert_bool(await _wheel_shoot(shooter)).is_true()
	var since := _t.lines.size()
	var runs := CoreActivation.target_door_runs
	await _left_click_unit(foe)
	assert_bool(await _wait_until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == null, 5000)) \
		.override_failure_message("the online guest's target click was refused:\n%s" % _log_since(since)).is_true()
	assert_int(CoreActivation.target_door_runs).is_greater(runs)
	var said := _log_since(since)
	assert_str(said).override_failure_message("the online guest's target check still refused:\n%s" % said) \
		.not_contains("could not check this target")
	var seen := {}
	assert_bool(await _wait_guest_log("Fatigue Debuff", since, seen)) \
		.override_failure_message("Fatigue Debuff never ran on the guest's shot:\n%s" % _log_since(since)).is_true()
	assert_bool(await _wait_guest_log("%s fires" % shooter.get_name(), since, seen)) \
		.override_failure_message("the online guest's accepted click fired nothing:\n%s" % _log_since(since)).is_true()
	assert_bool(await _wait_guest_log("%s activated" % shooter.get_name(), since, seen, 20000)) \
		.override_failure_message("the online guest's shot did not complete the activation:\n%s" % _log_since(since)).is_true()
	await E2EBoot.settle(get_tree())


func _advance_shooter(shooter: GameUnit) -> void:
	var before: Vector3 = (shooter.get_alive_models()[0] as ModelInstance).node.global_position
	await _t.walk(shooter, 1.5, 0.0, CoreActivation.CAP_ADVANCE)
	await _t.runner.simulate_frames(3)
	var after: Vector3 = (shooter.get_alive_models()[0] as ModelInstance).node.global_position
	assert_bool(after.distance_to(before) > 0.5 * INCH).override_failure_message("the Advance drag moved nothing").is_true()


func _spawn_rule_case(rule: String) -> Dictionary:
	var mine := {}
	var theirs := {}
	var patient: GameUnit = null
	match rule:
		"reckless_piercing":
			mine = await _spawn_list(1, _list_data("aof", ARMY_DAEMONS, [
				{"name": "Gunners", "rules": ["Reckless Piercing"], "weapons": [{"name": "Rifle", "attacks": 2}]},
			]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0)})
			theirs = await _spawn_list(2, _list_data("aof", ARMY_DAEMONS, [
				{"name": "Foe"},
			]), {"Foe": Vector3(2.5 * INCH, 0.0, 0.0)})
		"mend":
			mine = await _spawn_list(1, _list_data("aof", ARMY_SKY_CITY, [
				{"name": "Gunners", "rules": ["Mend"], "weapons": [{"name": "Rifle", "attacks": 2}]},
				{"name": "Patient", "rules": ["Tough(3)"]},
			]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0), "Patient": Vector3(-3.5 * INCH, 0.0, -1.8 * INCH)})
			theirs = await _spawn_list(2, _list_data("aof", ARMY_SKY_CITY, [
				{"name": "Foe"},
			]), {"Foe": Vector3(2.5 * INCH, 0.0, 0.0)})
			patient = mine["Patient"]
			var wound := patient.get_alive_models()[0] as ModelInstance
			wound.wounds_max = 3
			wound.wounds_current = 2
			patient.unit_properties["wounds_taken"] = 1
		"spell_drain":
			mine = await _spawn_list(1, _list_data("aof", ARMY_SKY_CITY, [
				{"name": "Gunners", "rules": ["Spell Drain"], "weapons": [{"name": "Rifle", "attacks": 2}]},
			]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0)})
			theirs = await _spawn_list(2, _list_data("aof", ARMY_SKY_CITY, [
				{"name": "Foe", "rules": ["Caster(2)", "Tough(3)"]},
			]), {"Foe": Vector3(2.5 * INCH, 0.0, 0.0)})
			var caster: GameUnit = theirs["Foe"]
			caster.casts_per_round = 3
			caster.casts_current = 3
		"mind_control":
			mine = await _spawn_list(1, _list_data("gf", ARMY_JACKALS, [
				{"name": "Gunners", "rules": ["Mind Control"], "weapons": [{"name": "Droideridoo", "range": 9, "attacks": 2}]},
			]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0)})
			theirs = await _spawn_list(2, _list_data("gf", ARMY_JACKALS, [
				{"name": "Foe"},
			]), {"Foe": Vector3(2.5 * INCH, 0.0, 0.0)})
		"fatigue_debuff":
			mine = await _spawn_list(1, _list_data("aof", ARMY_DAEMONS, [
				{"name": "Gunners", "rules": ["Fatigue Debuff"], "weapons": [{"name": "Rifle", "attacks": 2}]},
			]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0)})
			theirs = await _spawn_list(2, _list_data("aof", ARMY_DAEMONS, [
				{"name": "Foe"},
			]), {"Foe": Vector3(2.5 * INCH, 0.0, 0.0)})
	return {"shooter": mine["Gunners"], "foe": theirs["Foe"], "patient": patient}


func _run_rule_row(rule: String, mode: String) -> void:
	await _boot("S1")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	if rule == "reckless_piercing":
		SoloHarness.instant(_t.main, false)
	var fixture: Dictionary = await _spawn_rule_case(rule)
	_frame_table()
	var shooter: GameUnit = fixture["shooter"]
	var foe: GameUnit = fixture["foe"]
	await _activate_card(shooter)
	if rule == "reckless_piercing":
		await _roll_reckless(shooter)
		SoloHarness.instant(_t.main, true)
	assert_bool(await _wait_session(shooter)).override_failure_message("Activate opened no core session").is_true()
	if mode == "advance":
		await _advance_shooter(shooter)
	assert_bool(await _wheel_shoot(shooter)).is_true()
	if rule == "mind_control" or rule == "fatigue_debuff":
		assert_bool(SkirmishTable.next_dice(_t.main, [6])).override_failure_message("no seed made the morale test pass").is_true()
	var since := _t.lines.size()
	var runs := CoreActivation.target_door_runs
	await _left_click_unit(foe)
	assert_bool(await _wait_until(func() -> bool: return SoloHarness.targeting_unit(_t.main) == null, 5000)) \
		.override_failure_message("%s %s: the target click was refused:\n%s" % [rule, mode, _log_since(since)]).is_true()
	assert_int(CoreActivation.target_door_runs).is_greater(runs)
	var said := _log_since(since)
	assert_str(said).override_failure_message("%s %s: the target check still refused the shot:\n%s" % [rule, mode, said]) \
		.not_contains("could not check this target")
	if rule == "mind_control":
		assert_str(said).override_failure_message("Mind Control (%s) falsely said out of range:\n%s" % [mode, said]) \
			.not_contains("out of range")
	var needles := {
		"reckless_piercing": "Reckless Piercing:",
		"mend": "Mend:",
		"spell_drain": "Spell Drain:",
		"mind_control": "Mind Control:",
		"fatigue_debuff": "Fatigue Debuff:",
	}
	assert_bool(await _wait_log(str(needles[rule]), since)) \
		.override_failure_message("%s %s: the rule did not resolve on the accepted shot:\n%s" % [rule, mode, _log_since(since)]).is_true()
	if rule == "mind_control" or rule == "fatigue_debuff":
		assert_bool(await _wait_log("passed", since)) \
			.override_failure_message("%s %s: the target did not pass the morale test:\n%s" % [rule, mode, _log_since(since)]).is_true()
	assert_bool(await _wait_log("%s fires" % shooter.get_name(), since)) \
		.override_failure_message("%s %s: the accepted click fired nothing:\n%s" % [rule, mode, _log_since(since)]).is_true()
	assert_bool(await _wait_log("%s activated" % shooter.get_name(), since, 20000)) \
		.override_failure_message("%s %s: the shot did not complete the activation:\n%s" % [rule, mode, _log_since(since)]).is_true()
	await E2EBoot.settle(get_tree())


func test_advance_reckless_piercing_target_click_is_not_refused(timeout := 240000) -> void:
	await _run_rule_row("reckless_piercing", "advance")


func test_hold_mend_target_click_is_not_refused(timeout := 240000) -> void:
	await _run_rule_row("mend", "hold")


func test_advance_mend_target_click_is_not_refused(timeout := 240000) -> void:
	await _run_rule_row("mend", "advance")


func test_hold_spell_drain_target_click_is_not_refused(timeout := 240000) -> void:
	await _run_rule_row("spell_drain", "hold")


func test_hold_mind_control_target_click_is_not_refused(timeout := 240000) -> void:
	await _run_rule_row("mind_control", "hold")


func test_advance_mind_control_target_click_is_not_refused(timeout := 240000) -> void:
	await _run_rule_row("mind_control", "advance")


func test_hold_fatigue_debuff_target_click_is_not_refused(timeout := 240000) -> void:
	await _run_rule_row("fatigue_debuff", "hold")


func test_advance_fatigue_debuff_target_click_is_not_refused(timeout := 240000) -> void:
	await _run_rule_row("fatigue_debuff", "advance")


func test_really_out_of_range_target_still_says_out_of_range(timeout := 240000) -> void:
	await _boot("S1")
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var mine := await _spawn_list(1, _list_data("aof", ARMY_DAEMONS, [
		{"name": "Gunners", "weapons": [{"name": "Short Rifle", "range": 6, "attacks": 2}]},
	]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0)})
	var theirs := await _spawn_list(2, _list_data("aof", ARMY_DAEMONS, [
		{"name": "Far Foe"},
	]), {"Far Foe": Vector3(8.5 * INCH, 0.0, 0.0)})
	_frame_table()
	var shooter: GameUnit = mine["Gunners"]
	var foe: GameUnit = theirs["Far Foe"]
	await _activate_card(shooter)
	assert_bool(await _wait_session(shooter)).override_failure_message("Activate opened no core session").is_true()
	assert_bool(await _wheel_shoot(shooter)).is_true()
	var since := _t.lines.size()
	var runs := CoreActivation.target_door_runs
	await _left_click_unit(foe)
	assert_bool(await _wait_log("out of range (", since, 5000)) \
		.override_failure_message("the far target did not log an out of range refusal:\n%s" % _log_since(since)).is_true()
	var said := _log_since(since)
	assert_str(said).override_failure_message("the far target's refusal lost the edge-to-edge text:\n%s" % said) \
		.contains("edge to edge")
	assert_str(said).override_failure_message("the far target's refusal became a core check failure:\n%s" % said) \
		.not_contains("could not check this target")
	assert_int(CoreActivation.target_door_runs).is_greater(runs)
	assert_bool(SoloHarness.targeting_unit(_t.main) == shooter) \
		.override_failure_message("the far target's refusal closed the targeting pick instead of staying open").is_true()
	await E2EBoot.settle(get_tree())


func test_split_card_opens_for_a_unit_with_two_weapons(timeout := 240000) -> void:
	await _boot("S1")
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var mine := await _spawn_list(1, _list_data("aof", ARMY_SKY_CITY, [
		{"name": "Gunners", "rules": ["Mend"], "weapons": [
			{"name": "Rifle", "attacks": 2}, {"name": "Cannon", "attacks": 2}]},
		{"name": "Patient", "rules": ["Tough(3)"]},
	]), {"Gunners": Vector3(-3.5 * INCH, 0.0, 0.0), "Patient": Vector3(-3.5 * INCH, 0.0, -1.8 * INCH)})
	var theirs := await _spawn_list(2, _list_data("aof", ARMY_SKY_CITY, [
		{"name": "FoeA"}, {"name": "FoeB"},
	]), {"FoeA": Vector3(2.5 * INCH, 0.0, 0.0), "FoeB": Vector3(2.5 * INCH, 0.0, 3.0 * INCH)})
	_frame_table()
	var shooter: GameUnit = mine["Gunners"]
	var patient: GameUnit = mine["Patient"]
	var foe_a: GameUnit = theirs["FoeA"]
	var wound := patient.get_alive_models()[0] as ModelInstance
	wound.wounds_max = 3
	wound.wounds_current = 2
	patient.unit_properties["wounds_taken"] = 1
	await _activate_card(shooter)
	assert_bool(await _wait_session(shooter)).override_failure_message("Activate opened no core session").is_true()
	assert_bool(await _wheel_shoot(shooter)).is_true()
	var names: Array = Shot.split_offer_names(_t.main, shooter, foe_a)
	assert_array(names).override_failure_message("the core offered no two-weapon split (got %s)" % [names]) \
		.contains_exactly(["Rifle", "Cannon"])
	var out: Array = []
	(func() -> void: out.append(await Shot.ask_split_names(_t.main, foe_a, names))).call()
	var card: PromptCard = await _wait_card("Split fire?")
	assert_object(card).override_failure_message("Split fire? card did not open").is_not_null()
	if card == null:
		return
	assert_bool(_button(card, "Rifle") != null).override_failure_message("Split fire? card lacks the Rifle box").is_true()
	assert_bool(_button(card, "Cannon") != null).override_failure_message("Split fire? card lacks the Cannon box").is_true()
	await _press_card(card, "Cannon")
	await _press_card(card, "Pick 2nd target")
	assert_bool(await _wait_until(func() -> bool: return not out.is_empty(), 5000)) \
		.override_failure_message("the Split fire? card did not answer").is_true()
	if not out.is_empty():
		assert_array(out[0]).override_failure_message("the Split fire? card returned %s" % [out[0]]).contains_exactly(["Cannon"])
	await E2EBoot.settle(get_tree())
