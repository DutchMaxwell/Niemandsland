class_name TeleportLanding
extends PlacementGhost
## A human chooses a translation. The core owns range, clear ground and the cost of Ethereal.
var _space: Dictionary


static func attach(session: Dictionary, tape: Array) -> void:
	var plan: Dictionary = session.get("landing", {})
	if plan.has("to"):
		tape[-1]["teleport"] = plan.to
		tape.insert(tape.size() - 1, plan.space)


static func offer(main, unit: GameUnit, tape: Array = [], session: Dictionary = {}, target: GameUnit = null) -> bool:
	if session.has("landing"):
		attach(session, tape)
		return session.landing.has("to")
	var early := tape.is_empty()
	var rule := CoreActivation.teleport_rule_name(unit)
	if rule.is_empty() or unit.is_shaken or unit.is_destroyed() or (main.solo_ai_slots.is_empty() and not main._solo_engine_automatic()):
		return false
	if early:
		unit.unit_properties.erase("teleport_used_this_activation")
		unit.unit_properties.erase("teleport_activation")
		if rule != "Ethereal" or not CoreActivation.is_core_unit(main, unit): return false
	elif unit.unit_properties.get("teleport_used_this_activation", false):
		return false
	var mode := AiDecision.Action.HOLD if early else int(tape[-1].kind)
	var pick := {"spots": {}}
	session["landing"] = pick
	if rule == "Teleport" and mode == AiDecision.Action.HOLD: return false
	if rule == "Ethereal" and tape.any(func(e): return e.t == "placed" and not _fits(main, unit, mode, e)):
		return false
	var ghost := TeleportLanding.new()
	ghost.name = "TeleportLanding"
	main.add_child(ghost)
	var sc: SoloController = main.solo_controller
	var centre := sc.unit_centre(unit)
	var origin := Vector2(centre.x, centre.z)
	var models := sc._moving_models(unit)
	var shape := models.map(func(m): return {"off": Vector2(m.node.global_position.x, m.node.global_position.z) - origin, "r": SoloController.model_base_radius_m(m)})
	ghost._space = {"t": "teleport_space", "from": origin, "radius": sc._deploy_footprint_radius(unit),
		"walls": sc._rest_walls().duplicate(true), "discs": sc._spacing_zones_world(unit, target)}
	var cap_in := SoloController.teleport_cap_in(rule, mode == AiDecision.Action.RUSH)
	pick["space"] = ghost._space
	var land := func(ps: Array) -> void:
		pick["positions"] = ps
		pick["to"] = Vector2(ghost._cursor.x, ghost._cursor.z)
	ghost.begin(shape, circle_zone(centre, cap_in * SoloController.INCHES_TO_METERS), [], Rect2(), land, Callable())
	var cost := " Then -6\" movement this activation." if rule == "Ethereal" else ""
	main._solo_deploy_ui_show("%s · %s — Click a landing within %.0f\".%s" % [rule, unit.get_name(), cap_in, cost],
		"Later" if early else "Skip", ghost._finish.bind(false))
	await ghost.tree_exited
	main._solo_deploy_ui_hide()
	if not pick.has("to"):
		if not early:
			main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: %s stays in place." % [rule, unit.get_name()])
		return false
	if early:   # Open the movement session at the landing, with the reduced bands.
		sc._apply_model_positions(models, pick.positions)
		main._solo_stamp_teleport(unit, pick.to)
		main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: %s lands before moving." % [rule, unit.get_name()])
	else:
		for i in models.size():
			var q: Vector3 = pick.positions[i]
			pick.spots[int(models[i].node.get_meta("network_id", 0))] = Vector2(q.x, q.z)
		attach(session, tape)
	return true


## Replay the walked route against the core's bands with the landing cost included.
static func _fits(main, unit: GameUnit, mode: int, entry: Dictionary) -> bool:
	unit.unit_properties["teleport_activation"] = AiActRecorder.activation_serial
	var h := CoreActivation.capture(main, false, unit)
	unit.unit_properties.erase("teleport_activation")
	if h == 0: return false
	var core: Object = main.solo_controller._core_node_ready()
	var result: Dictionary = core.check_move(h, unit.unit_id,
		{"mode": mode, "positions": PackedVector3Array(entry.positions), "trails": entry.trails}, true)
	core.release(h)
	if result.get("ok", false): return true
	var reason := "Ethereal: %s" % result.reason
	main._log_rule_event(BattleLog.Category.MOVEMENT, reason)
	main._show_toast(reason)
	return false


func is_valid_now() -> bool:
	var sc: SoloController = get_parent().solo_controller
	var core := CoreActivation.rules_core()
	var pt := Vector2(_cursor.x, _cursor.z)
	if not core.teleport_candidate_in_range(_zone.m / SoloController.INCHES_TO_METERS, _space.from, pt):
		return false
	var clear: Array = core.rest_spots_legal(PackedVector2Array([pt]), _zone.c.y, _space.radius,
		_space.walls, _space.discs, sc._table_half_extents(), sc.terrain_type_at)
	return not clear.is_empty() and clear[0]


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_R: return  # A jump never rotates the formation.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
	super._unhandled_input(event)
