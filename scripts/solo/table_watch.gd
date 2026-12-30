class_name TableWatch
extends RefCounted
## An open activation plays on the core's board of its Start (`CoreActivation._sessions`). Until a die is out it goes on with the table
## as it stands: a unit of another player that was moved, wounded, revived, deleted or took a transport since is read anew. What has
## been rolled stays as measured. Asked before each drop, target, shot, cast, charge and End, so no verb has to report its change.

const INCH := 0.0254


## What of the units beside `gu` counts here: whether each is off the table, Shaken, Fatigued, and its living models with wounds, place and
## turn. The marks that only rules write (`CoreActivation.JOURNAL_KEYS`) are read as at the Start and cannot be set by hand. A
## figure in another player's hand counts where it rests.
static func others(main, gu: GameUnit) -> Dictionary:
	return main.object_manager.read_at_rest(_others.bind(main, gu))


static func _others(main, gu: GameUnit) -> Dictionary:
	var out := {}
	for u: GameUnit in main.opr_army_manager.game_units.values():
		if u == gu or u.get_attached_to() == gu:
			continue
		var off: bool = SoloController.is_passenger(u) or SoloController.unit_in_reserve(u)
		out[u] = [[[off, u.is_shaken, u.is_fatigued]]]
		for m: ModelInstance in [] if off else u.get_alive_models():
			if is_instance_valid(m.node):
				out[u].append([m, m.wounds_current, m.node.global_position, m.node.global_rotation.y])
	return out


## The units that differ between two reads of `others`. A model within `CoreActivation.STOOD_IN` of its place has not moved (two tables
## round a sent place differently), nor has one whose edge a turn moved no further.
static func changed(before: Dictionary, now: Dictionary) -> Array:
	return before.merged(now).keys().filter(func(u: GameUnit) -> bool:
		var a: Array = before.get(u, [])
		var b: Array = now.get(u, [])
		return a.size() != b.size() or range(a.size()).any(func(i: int) -> bool: return _differs(a[i], b[i])))


static func _differs(a: Array, b: Array) -> bool:
	if a[0] != b[0] or a.size() == 1:
		return a[0] != b[0]
	var turned: float = absf(angle_difference(a[3], b[3])) * SoloController.model_base_radius_m(a[0])
	return a[1] != b[1] or maxf((a[2] as Vector3).distance_to(b[2]), turned) > CoreActivation.STOOD_IN * INCH


## Brings the board of `gu`'s open activation up to the table: "", or what to say when the walk already made does not fit the changed
## table. Then the board stays as it was, so taking the walk back, Cancel and End stay open. `charging`: the walk is an Auto Charge.
static func follow(main, gu: GameUnit, charging := false) -> String:
	var s: Dictionary = CoreActivation._sessions.get(gu.unit_id, {})
	if s.is_empty() or bool(s["dice"]) or bool(s["cast"]) or s.has("stands"):   # `stands`: what a stopped attack had done lies on that board
		return ""
	var now := others(main, gu)
	var names := changed(s["others"], now).map(func(u: GameUnit) -> String: return u.get_name())
	if names.is_empty():
		return ""
	# At rest first, the active unit's start places inside it: a figure of its own that another player holds goes back to its Start too.
	var form: Dictionary = main.object_manager.read_at_rest(_form_now.bind(main, gu, s))
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	var h := int(core.capture_plain(form)) if not form.is_empty() else 0
	if h == 0:
		push_error("TableWatch.follow: %s" % core.last_error())
		return ""
	if not charging and not main.object_manager.read_at_rest(_walk_fits.bind(main, gu, s, core, h)):
		core.release(h)
		return str(CoreActivation._table_changed(gu)["reason"])
	core.release(int(s["handle"]))
	s.merge({"handle": h, "form": form, "others": now}, true)
	CoreActivation.last_plain = form
	var own: Array = s["start_models"].filter(func(e: Dictionary) -> bool: return _is_own(gu, e["model"].unit))
	s["start_models"] = CoreActivation._start_models(main).filter(func(e: Dictionary) -> bool: return not _is_own(gu, e["model"].unit)) + own
	main._log_rule_event(BattleLog.Category.GENERAL, "%s goes on with the table as it stands now - changed since its start: %s" % [
			gu.get_name(), ", ".join(names)])
	return ""


static func _is_own(gu: GameUnit, u: GameUnit) -> bool:
	return u == gu or u.get_attached_to() == gu


## Whether the walk made so far may be made on the board `h`. A Charge is judged with its target, when it is declared.
static func _walk_fits(main, gu: GameUnit, s: Dictionary, core: Object, h: int) -> bool:
	var t := CoreActivation._tape(main, gu, s)
	var mode := CoreActivation.declared_mode(main, gu)
	if mode in [0, AiDecision.Action.CHARGE] or not t.any(func(e: Dictionary) -> bool: return str(e["t"]) == "placed"):
		return true
	var r: Dictionary = core.step_activation(h, gu.unit_id, t + [{"t": "intent", "kind": mode, "shoot": "", "no_step": true}],
			main.object_manager._strict_movement_enforced())
	if r.has("handle"):
		core.release(int(r["handle"]))
	if str(r["step"]) == "refused":
		return false
	# the step judges a block's inches and ground, its way past the other units is asked as at its drop
	return not is_instance_valid(s.get("block_tray")) or CoreActivation.whole_unit_shaken(gu) or not main.object_manager._strict_movement_enforced() \
			or bool(CoreActivation._block_path(main, s["block_tray"], mode, {}, "", h).get("ok", true))


## The form of `gu`'s board with every other unit as it stands now, less what a one-time effect of this activation spent on it. The rows of
## `gu` and its joined Heroes stay, and so does what belongs to no unit (markers, the round's ledgers): nothing this activation did is read
## again. Only whom they see is, so they stand at their Start for that. All of it is back on return. {} = no board.
static func _form_now(main, gu: GameUnit, s: Dictionary) -> Dictionary:
	var stood := {}
	for node: Node3D in s["start_trays"].map(func(row: Array) -> Node3D: return row[0]) \
			+ s["start_own"].map(func(m: ModelInstance) -> Node3D: return m.node):
		if is_instance_valid(node):
			stood[node] = node.global_transform
	for row: Array in s["start_trays"].filter(func(row: Array) -> bool: return stood.has(row[0])):
		row[0].global_position = row[1]
		row[0].rotation.y = row[2]
	for e: Dictionary in s["start_models"]:
		if stood.has(e["model"].node):
			e["model"].node.rotation.y = s["start_rot"][s["start_own"].find(e["model"])]
			e["model"].node.global_position = e["at"]
	var props := {}
	for u: GameUnit in main.opr_army_manager.get_all_game_units().filter(func(x: GameUnit) -> bool: return not _is_own(gu, x)):
		var then: Dictionary = (s["journal"]["props"] as Dictionary).get(u.get_instance_id(), {}).duplicate()
		for k in CoreActivation.JOURNAL_KEYS:
			then[k] = then.get(k)
		props[u] = u.unit_properties
		u.unit_properties = u.unit_properties.merged(then, true)
		for k in then:
			if then[k] == null:
				u.unit_properties.erase(k)
	var read := {}
	var h := CoreActivation.capture_sc(main.solo_controller, func(plain: Dictionary) -> void: read["now"] = plain)   # stamped: never the reach board
	for u: GameUnit in props:
		u.unit_properties = props[u]
	for node: Node3D in stood:
		node.global_transform = stood[node]
	if h == 0:
		return {}
	(main.solo_controller as SoloController)._core_node_ready().release(h)
	var form := CoreActivation.AttackRecord.form_of(main, s["form"], int(s["handle"]))
	var units: Dictionary = read["now"]["units"]
	for id: String in form["units"]:
		if units.has(id) and _is_own(gu, main.opr_army_manager.game_units[id]):
			units[id] = form["units"][id].merged({"los": units[id].get("los", {})}, true)
	return form.merged({"units": units, "unit_order": read["now"]["unit_order"]}, true)


## Whether an attack of `gu` on `target` stops here, said to the player: the target is gone, or the walk no longer fits. End stays open.
static func stops_attack(main, gu: GameUnit, target: GameUnit, charging := false) -> bool:
	return gone(main, gu, target) or stops_here(main, gu, charging)


static func stops_here(main, gu: GameUnit, charging := false) -> bool:
	return _say(main, follow(main, gu, charging))


## `unit` has left the table since the Start, whatever the board still holds.
static func _left(main, unit: GameUnit) -> bool:
	var host: GameUnit = main._solo_combat_unit(unit) if unit != null else null
	return host == null or main.opr_army_manager.game_units.get(host.unit_id) != host or SoloController.combined_alive(host) == 0 \
			or SoloController.is_passenger(host) or SoloController.unit_in_reserve(host)


## A unit that has left the table attacks nobody, and a target that has left it is neither shot nor charged. True = the attack stops here,
## said to the player; End stays open.
static func gone(main, gu: GameUnit, target: GameUnit) -> bool:
	if _left(main, gu):
		return _say(main, "%s has left the table and attacks nobody." % gu.get_name())
	return _left(main, target) and _say(main, str(CoreActivation._table_changed(gu, false)["reason"]))


## The same for every unit that the attack in `tape` is made at: then its stage closes too.
static func stops(main, gu: GameUnit, tape: Array) -> bool:
	for e: Dictionary in tape.filter(func(x: Dictionary) -> bool: return str(x["t"]) == "intent"):
		var ids: Array = [e.get("shoot"), e.get("charge")] + (e.get("split", []) as Array).map(func(p: Dictionary) -> String: return p["target"])
		if ids.any(func(id: Variant) -> bool: return id != null and gone(main, gu, main.opr_army_manager.game_units.get(id))):
			main._solo_stage_end()
			return true
	return false


## Says `why` to the player, also at the other tables. False = there is nothing to say.
static func _say(main, why: String) -> bool:
	if why.is_empty(): return false
	main._log_rule_event(BattleLog.Category.MOVEMENT, why)
	main._show_toast(why)
	return true
