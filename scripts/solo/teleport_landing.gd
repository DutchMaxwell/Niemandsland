class_name TeleportLanding
extends PlacementGhost
## A human chooses a translation. The core owns range, clear ground and the cost of Ethereal.
signal chosen(positions: Array)
var _space: Dictionary
var _apart := Callable()   # () -> the landing under the cursor would leave the joined unit apart
var _cut := false   # the start that asked is over: nobody answers any more


static func attach(session: Dictionary, tape: Array) -> bool:
	var plan: Dictionary = session.get("landing", {})
	if not plan.has("to"): return false
	tape[-1]["teleport"] = plan.to
	tape.insert(tape.size() - 1, plan.space)
	return true


## Whether the members of `unit` act each by his own rule (GF / AoF Core Rules v3.6.1 p.2, Hero): from EPOCH_JOINED_EXTRA_MOVES, at every seat.
static func joined(unit: GameUnit) -> bool:
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_JOINED_EXTRA_MOVES and not unit.get_attached_heroes().is_empty() \
		and str(unit.unit_properties.get("game_system", "")) in ["gf", "aof"]


## Those members (the core's `placement::bearers`). Empty = the unit is placed as a whole, as before: it is not `joined`, or its squad has
## fallen (the core then acts by the first survivor for everybody).
static func _own_members(unit: GameUnit) -> Array:
	if not joined(unit) or unit.get_alive_models().is_empty():
		return []
	return ([unit] + unit.get_attached_heroes()).filter(func(m: GameUnit): return not m.get_alive_models().is_empty())


## Who is set down in an activation of `mode`, and how far: the one answer for a player's ring, an online guest's and the computer's choice.
## {"rule": "" = nobody has one, "spent": whoever has one has used it, "cap_in": set down together they go as far as the shortest reach
## among them, "reaches", "priced": who pays with movement, "goes": the members that go, [] = the unit as a whole, "stays"}.
static func party(unit: GameUnit, mode: int, exited := false, early := false) -> Dictionary:
	var own := _own_members(unit)
	var used := func(m: GameUnit) -> bool: return m.unit_properties.get("teleport_used_this_activation", false)
	var asked := (own if not own.is_empty() else [CoreActivation.rules_holder(unit)]).filter(func(m: GameUnit) -> bool:
		var named := CoreActivation.member_teleport_rule(m)
		return named == "Ethereal" or not early and not named.is_empty())
	var out := {"rule": "", "spent": false, "cap_in": 0.0, "reaches": [], "priced": [], "goes": [], "stays": []}
	if asked.is_empty(): return out
	out.rule = CoreActivation.member_teleport_rule(asked[0])
	# a unit placed as a whole is asked of every member: its squad may have fallen after the Hero was set down
	out.spent = asked.all(used) if not own.is_empty() else ([unit] + unit.get_attached_heroes()).any(used)
	var reach := func(m: GameUnit) -> float:
		return CoreActivation.rules_core().teleport_reach_in(CoreActivation.member_teleport_rule(m), mode, exited, AiActRecorder.rules_epoch)
	var goes := asked.filter(func(m: GameUnit) -> bool: return not out.spent and not used.call(m) and reach.call(m) > 0.0)
	if goes.is_empty(): return out
	out.reaches = goes.map(reach)
	out.cap_in = out.reaches.min()
	out.rule = CoreActivation.member_teleport_rule(goes[out.reaches.find(out.cap_in)])
	out.priced = goes.filter(func(m: GameUnit) -> bool: return CoreActivation.member_teleport_rule(m) == "Ethereal")
	if not own.is_empty():
		out.goes = goes
		out.stays = own.filter(func(m: GameUnit) -> bool: return not goes.has(m))
	return out


## The models that are set down: those of `goes`, or of the whole unit.
static func movers(sc: SoloController, unit: GameUnit, goes: Array) -> Array:
	return sc._moving_models(unit).filter(func(m: ModelInstance) -> bool: return goes.is_empty() or goes.any(func(u: GameUnit): return u.models.has(m)))


## The ground round a landing for the core (`Input::TeleportSpace`), measured from the middle of `first`. A joined unit names who goes, and
## where the middle of each stands from that one ("middles"): for the marks and the record of the landing.
static func space(sc: SoloController, unit: GameUnit, goes: Array, first: GameUnit, target: GameUnit = null) -> Dictionary:
	var middle := func(m: GameUnit) -> Vector2: return Vector2(sc.unit_centre(m).x, sc.unit_centre(m).z)
	var radii := movers(sc, unit, goes).map(func(m): return SoloController.model_base_radius_m(m))
	var out := {"t": "teleport_space", "from": middle.call(first), "radius": sc._deploy_footprint_radius(unit) if goes.is_empty()
			else CoreActivation.rules_core().deploy_footprint_radius(radii.size(), radii.max()),
		"walls": sc._rest_walls().duplicate(true), "discs": sc._spacing_zones_world(unit, target)}
	if not goes.is_empty(): out["who"] = goes.map(func(m: GameUnit): return m.unit_id)   # the core sets down only these
	if joined(unit):
		out["middles"] = {}
		for m: GameUnit in (goes if not goes.is_empty() else [first]): out.middles[m.unit_id] = middle.call(m) - out.from
	return out


static func may_offer(unit: GameUnit) -> bool:
	var own := _own_members(unit)
	if own.is_empty():
		return not CoreActivation.teleport_rule_name(unit).is_empty()
	return own.any(func(m: GameUnit): return not CoreActivation.member_teleport_rule(m).is_empty())


static func offer(main, unit: GameUnit, tape: Array = [], session: Dictionary = {}, target: GameUnit = null) -> bool:
	if session.has("landing"): return attach(session, tape)
	var early := tape.is_empty()
	if early:   # for every unit that starts: a spell may lend it the rule in this activation, as it did in an earlier one
		for member: GameUnit in [unit] + unit.get_attached_heroes():
			member.unit_properties.erase("teleport_used_this_activation")
			member.unit_properties.erase("teleport_activation")
	var mode := AiDecision.Action.HOLD if early else int(tape[-1].kind)
	var who_goes := party(unit, mode, tape.has({"t": "exited"}), early)
	var rule: String = who_goes.rule
	if rule.is_empty() or who_goes.spent or CoreActivation.whole_unit_shaken(unit) or SoloController.unit_gone(unit) or (main.solo_ai_slots.is_empty() and not main._solo_engine_automatic()):
		return false
	if early and (not CoreActivation.is_core_unit(main, unit) or _has_landed(main, unit)): return false
	var pick := {"spots": {}, "early": early}
	session["landing"] = pick
	var goes: Array = who_goes.goes
	var cap_in: float = who_goes.cap_in
	var priced: Array = who_goes.priced
	if cap_in <= 0.0: return false
	if not priced.is_empty() and tape.any(func(e): return e.t == "placed" and not _fits(main, unit, priced, mode, e)): return false
	var ghost := TeleportLanding.new()
	ghost.name = "TeleportLanding"
	main.add_child(ghost)
	if early: ghost.add_to_group(&"start_landing")
	var sc: SoloController = main.solo_controller
	# the core measures from the first bearer's own middle, without one from the member the unit acts by (the first survivor)
	var first: GameUnit = CoreActivation.rules_holder(unit) if goes.is_empty() else goes[0]
	var centre := sc.unit_centre(first)
	var origin := Vector2(centre.x, centre.z)
	var models := movers(sc, unit, goes)
	var who: String = unit.get_name() if goes.is_empty() else " and ".join(goes.map(func(u: GameUnit): return u.get_name()))
	var shape := models.map(func(m): return {"off": Vector2(m.node.global_position.x, m.node.global_position.z) - origin, "r": SoloController.model_base_radius_m(m)})
	ghost._space = space(sc, unit, goes, first, target)
	pick["space"] = ghost._space
	if not who_goes.stays.is_empty():   # somebody stays: the whole unit must stand together after the landing
		ghost._apart = func() -> bool:
			var at := {}
			var spots := ghost.placement_positions()
			for i in models.size(): at[models[i]] = spots[i]
			return not CoreActivation.unit_together_at(sc, unit, at)
	# Only a player answer resumes the activation. Losing the table discards the pending action; a start ends there.
	var abort := ghost._abort.bind(unit.unit_id, early)
	for event: Signal in [main.opr_army_manager.round_advanced, main.radial_menu_controller.unit_deleted,
			main.save_manager.load_completed, main.network_manager.player_disconnected]:
		event.connect(abort.unbind(1))
	main.opr_army_manager.loose_model_dead_changed.connect(abort.unbind(2))
	main.network_manager.server_disconnected.connect(abort)
	ghost.begin(shape, circle_zone(centre, cap_in * SoloController.INCHES_TO_METERS), [], Rect2(), ghost.chosen.emit, ghost.chosen.emit.bind([]))
	var cost := "" if priced.is_empty() else (" Then -6\" movement this activation." if goes.is_empty()
		else " Then -6\" movement for %s this activation." % " and ".join(priced.map(func(m: GameUnit): return m.get_name())))
	main._solo_deploy_ui_show("%s · %s — Click a landing within %.0f\".%s" % [rule, who, cap_in, cost],
		"Later" if early else "Skip", ghost._finish.bind(false))
	var positions: Array = await ghost.chosen
	if ghost._cut:
		session["cut"] = true
		return false
	main._solo_deploy_ui_hide()
	if positions.is_empty():
		if not early: main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: %s stays in place." % [rule, unit.get_name()])
		return false
	pick["to"] = Vector2(ghost._cursor.x, ghost._cursor.z)
	var stays: Array = who_goes.stays.map(func(m: GameUnit): return m.get_name())
	if not stays.is_empty():
		main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: %s is set down, %s stays." % [rule, who, " and ".join(stays)])
	if who_goes.reaches.any(func(r): return r != cap_in):
		main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: set down together within %.0f\" - %s's reach." % [rule, cap_in,
			goes[who_goes.reaches.find(cap_in)].get_name()])
	if early:   # Open the movement session at the landing, with the reduced bands.
		# The mark goes out before the place, so a link that breaks between the two never leaves a jump without its price.
		var mark := {"round": main.opr_army_manager.current_round, "from": [origin.x, origin.y], "to": [pick.to.x, pick.to.y]}
		if not goes.is_empty(): mark["who"] = goes.map(func(m: GameUnit): return m.unit_id)   # a joined unit: who of it was set down
		main._sync_unit_property(unit, "start_landing", mark)
		sc._apply_model_positions(models, positions)
		for member: GameUnit in ([unit] if goes.is_empty() else goes):
			main._solo_stamp_teleport(member, pick.to + pick.space.get("middles", {}).get(member.unit_id, Vector2.ZERO))
		main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: %s lands before moving." % [rule, who])
	else:
		for i in models.size():
			pick.spots[int(models[i].node.get_meta("network_id", 0))] = pick.to + shape[i].off
		attach(session, tape)
	return true


## This activation has begun before (a load, a lost connection, a mark taken back) and stands where it landed: there is no second landing,
## and the first one is paid for with the movement, as before. A unit that still stands where it jumped from never landed on this
## table: the link broke before its place came. It is asked as at a first start. "Where it jumped from" is within 0.1 in, and for a jump
## shorter than 0.2 in within half of it. Not "nearer to that end than to the other": a unit may land and then walk back.
static func _has_landed(main, unit: GameUnit) -> bool:
	var mark: Dictionary = unit.unit_properties.get("start_landing", {})
	if int(mark.get("round", 0)) != main.opr_army_manager.current_round:
		return false
	var who: Array = mark.get("who", [])   # none named: the unit as a whole
	var landed: Array = [unit] if who.is_empty() else ([unit] + unit.get_attached_heroes()).filter(func(m: GameUnit): return who.has(m.unit_id))
	if landed.is_empty():
		return false
	var at: Vector3 = main.solo_controller.unit_centre(landed[0])
	var from := Vector2(mark["from"][0], mark["from"][1])
	var near := minf(0.1 * SoloController.INCHES_TO_METERS, from.distance_to(Vector2(mark["to"][0], mark["to"][1])) / 2.0)
	if Vector2(at.x, at.z).distance_to(from) <= near:
		main._sync_unit_property(unit, "start_landing", null)
		return false
	for m: GameUnit in landed:
		var spot: Vector3 = main.solo_controller.unit_centre(m)
		main._solo_stamp_teleport(m, Vector2(spot.x, spot.z))
	main._log_rule_event(BattleLog.Category.MOVEMENT, "Ethereal: %s has landed in this activation already, and moves less for it."
		% " and ".join(landed.map(func(m: GameUnit): return m.get_name())))
	return true


## Whether `mark` (`start_landing`, told by another table) names members of `unit` and the two ends of a jump. Where they may stand is not
## judged: the table that plays the activation has asked its core.
static func mark_fits(unit: GameUnit, mark: Variant) -> bool:
	if not mark is Dictionary or not mark.get("round") is int or not mark.get("who", []) is Array: return false
	var ids := ([unit] + unit.get_attached_heroes()).map(func(m: GameUnit): return m.unit_id)
	return mark.get("who", []).all(func(id): return ids.has(id)) and [mark.get("from"), mark.get("to")].all(func(at): return at is Array \
		and at.size() == 2 and at.all(func(v): return v is float and is_finite(v)))


## Replay the walked route against the core's bands with the landing cost included.
static func _fits(main, unit: GameUnit, priced: Array, mode: int, entry: Dictionary) -> bool:
	for member: GameUnit in priced:
		member.unit_properties["teleport_activation"] = AiActRecorder.activation_serial
	var h := CoreActivation.capture(main, false, unit)
	for member: GameUnit in priced:
		member.unit_properties.erase("teleport_activation")
	if h == 0: return false
	var core: Object = main.solo_controller._core_node_ready()
	var drop := {"mode": mode, "positions": PackedVector3Array(entry.positions), "trails": entry.trails}
	if entry.has("pose"):
		drop = {"mode": mode, "positions": PackedVector3Array(), "trails": [], "pose": entry.pose}
	var result: Dictionary = core.check_move(h, unit.unit_id, drop, true)
	core.release(h)
	if result.get("ok", false): return true
	var reason := "Ethereal: %s" % result.reason
	main._log_rule_event(BattleLog.Category.MOVEMENT, reason)
	main._show_toast(reason)
	return false


## Its table is gone or sorted: nobody lands any more, and nothing of the action goes on.
func cancel() -> void:
	_abort("", is_in_group(&"start_landing"))


func _abort(unit_id: String, early: bool) -> void:
	get_parent()._solo_deploy_ui_hide()
	get_parent()._solo_end_targeting()
	CoreActivation.close_session(get_parent(), unit_id)
	if early:
		_cut = true
		chosen.emit([])
	set_block_signals(true)
	queue_free()


func is_valid_now() -> bool:
	return _spot_legal() and not (_apart.is_valid() and _apart.call())


func _spot_legal() -> bool:
	var pt := Vector2(_cursor.x, _cursor.z)
	var sc: SoloController = get_parent().solo_controller
	return CoreActivation.rules_core().teleport_candidate_in_range(_zone.m / SoloController.INCHES_TO_METERS, _space.from, pt) \
		and CoreActivation.rest_spot_legal(sc, _space, pt, _zone.c.y) \
		and _on_table(get_parent()._table_rect())


## No base leaves the table, asked of the core with every base's own radius. An edge strip as wide as the table is the
## zone that judges whole bases; the ghost's empty zone judges their centres only.
func _on_table(table_rect: Rect2) -> bool:
	return validate(_shape, _cursor, _rot, edge_strip_zone(table_rect.size.x + table_rect.size.y), [], table_rect)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_R: return  # A jump never rotates the formation.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		if event.pressed and _apart.is_valid() and _spot_legal() and _apart.call():
			var why := "The landing is refused - the unit would not stand together there."
			get_parent()._log_rule_event(BattleLog.Category.MOVEMENT, why)
			get_parent()._show_toast(why)
	super._unhandled_input(event)
