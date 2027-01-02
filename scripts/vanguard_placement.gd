class_name VanguardPlacement
extends RefCounted
## A player's free Vanguard placement (GF / AoF army books v3.6.1, Vanguard; Union Assault, Fanatic and Drakesworn read the same):
## once deployed, a unit may be placed anywhere fully within 9" of its position, over 9" from enemy units without the rule.
## The player drags and the rules core judges (`NmlCore.vanguard_place_break`); this remembers where the unit was deployed and
## words the answer. A spot inside its zone is the deployment. A spot past the zone is the placement, always measured from the
## deployed one, so drags never add up.

## Unit property: each model's [x, z] in metres where the unit last stood in its zone. It is saved with the unit. In an online
## room the host's value counts, read off the host's own table.
const FROM := "vanguard_from"
const _ISSUED := &"vanguard_origins"   # host only, cleared by Sort Table with the unit's other metadata

var _main: Node
var _ring: MeshInstance3D
var _said := {}       # unit id -> what the battle log last said of it: "placed" or "stayed"
var _placed := {}     # unit id -> the spots the core allowed last: an enemy that comes closer afterwards breaks nothing


func _init(main: Node) -> void:
	_main = main


static func _dragged_unit(anchor: Node3D) -> GameUnit:
	var gu := UnitUtils.get_game_unit(anchor)
	if gu != null and gu.is_attached():
		return gu.unit_properties.get("attached_to") as GameUnit
	return gu


## A drag previews the same judgement as a drop, without changing the saved spots.
## A null anchor ends the preview on either release or cancellation.
func preview(anchor: Node3D) -> void:
	var gu := _dragged_unit(anchor)
	if gu == null or not gu.unit_properties.has(FROM) or not _main.opr_army_manager.is_deployment_phase() \
			or not _offers() or not _main._solo_i_own_unit(gu) or not _may_place(gu) or _from(gu).is_empty():
		if _ring != null:
			_ring.free()
			_ring = null
		return
	# Trays have no individual model under the cursor. Use their first base.
	var index := gu.get_alive_models_with_attached().find(UnitUtils.get_model_instance(anchor))
	var spot: Array = _from(gu)[maxi(index, 0)]
	var may := movers(gu)
	var back := not drag_break(_main.object_manager.lifted().map(UnitUtils.get_model_instance)).is_empty()
	if not back and not may.is_empty() and not may[maxi(index, 0)]:   # no ring round a base that may not move
		if _ring != null:
			_ring.free()
			_ring = null
		return
	if _ring == null:
		var reach_m := float(SoloController.deploy_unit_kind(_bearer(gu))["place_in_in"]) * SoloController.INCHES_TO_METERS
		_ring = PlacementGhost.range_ring(Vector3.ZERO, reach_m)
		_ring.name = "VanguardRing"
		_main.add_child(_ring)
	_ring.position = Vector3(spot[0], _ring.position.y, spot[1])   # the host's answer may come during the drag
	var mat := _ring.material_override as StandardMaterial3D
	mat.albedo_color = PlacementGhost.placement_color(not back and _place_break(gu, false).is_empty())


## Why this drag goes back whole: past the zone it carries a model whose member has no rule, off the spot that model was
## deployed on ("" = it may stand). The release and the preview both ask this first. `held`: the models the drag has lifted.
func drag_break(held: Array) -> String:
	for m: ModelInstance in held.filter(func(h: Variant) -> bool: return h != null and h.node != null):
		var gu := _dragged_unit(m.node)
		var may := movers(gu) if gu != null and _offers() and not _from(gu).is_empty() else []
		var i: int = gu.get_alive_models_with_attached().find(m) if may.has(true) else -1
		if i < 0 or may[i] or [m.node.global_position.x, m.node.global_position.z] == _from(gu)[i] \
				or not DeployRest.over_table(m, _main, false) or not _past_zone(gu):
			continue
		var names := ([gu] + gu.get_attached_heroes()).filter(func(u: GameUnit) -> bool: return u.get_alive_count() > 0 \
				and bool(SoloController.deploy_unit_kind(u)["vanguard"])).map(func(u: GameUnit) -> String: return "the " + u.get_name())
		return "%s: only %s %s it. Drag them on their own." % [_rule(gu), " and ".join(names),
			"has" if names.size() == 1 and _bearer(gu) != gu else "have"]
	return ""


## Whether `gu` stands past its deployment zone where it is now: the zone is asked alone, so no fault of spacing hides it.
func _past_zone(gu: GameUnit) -> bool:
	var why: String = _main._solo_phase_zone_violation(gu, false, false) if _main._solo_deploy_fsm.has("phases") \
		else _main.table_deploy_break(gu, Callable(), true)
	return not why.is_empty()


## Every origin this host knows for this unit during setup, including an empty one.
static func remember_origin(gu: GameUnit, spots: Variant) -> void:
	var issued: Array = gu.get_meta(_ISSUED, [])
	if not issued.has(spots):
		issued.append(spots)
		gu.set_meta(_ISSUED, issued)


## The battle begins: no unit is placed any more.
func close() -> void:
	for gu: GameUnit in _main.opr_army_manager.get_all_game_units():
		gu.unit_properties.erase(FROM)
		gu.remove_meta(_ISSUED)


## The guided deployment starts, or its roll-off has given the sides: a unit that stood somewhere before was not deployed there.
func forget() -> void:
	_said.clear()
	_placed.clear()
	for gu: GameUnit in _main.opr_army_manager.get_all_game_units():
		_main._sync_unit_property(gu, FROM, null)
		gu.remove_meta(_ISSUED)


## Only the unit's player can take back a deployment to a known origin, even in a room with common zones.
## For a new deployment the host measures where the unit stands. With separate zones only its own player can report it.
func deployed_by(gu: GameUnit, peer: int, reported: Variant) -> void:
	if not _main.opr_army_manager.is_deployment_phase():
		return   # the battle has begun: every table drops the spots
	remember_origin(gu, gu.unit_properties.get(FROM))   # also the initial empty spot or the one loaded from a save
	var owns: bool = _main.network_manager.slot_for_peer(peer) == int(gu.unit_properties.get("player_id", 0))
	var issued: Array = gu.get_meta(_ISSUED, [])
	var previous := issued.find(reported) if owns else -1
	if previous >= 0:
		if issued[previous] == null:
			gu.unit_properties.erase(FROM)
		else:
			gu.unit_properties[FROM] = issued[previous]
		_placed.erase(gu.unit_id)
		_main.network_manager.broadcast_unit_property(gu, FROM, issued[previous])
		return
	var rest: Array = _main.object_manager.enter_rest(true) if _main.object_manager != null else []
	# Taking back the first deployment leaves every base on the tray. Check this table's positions.
	var on_table := gu.get_alive_models_with_attached().any(
		func(m: ModelInstance) -> bool: return DeployRest.over_table(m, _main)
	)
	var why: String = _main.deploy_spot_break(gu) if on_table and _judges(gu) else ""
	if not on_table:
		gu.unit_properties.erase(FROM)
		_placed.erase(gu.unit_id)
	elif why.is_empty() and (owns or _judges(gu)) and _may_place(gu):
		gu.unit_properties[FROM] = _spots(gu)
		_placed.erase(gu.unit_id)
	if _main.object_manager != null:
		_main.object_manager.leave_rest(rest)
	_main.network_manager.broadcast_unit_property(gu, FROM, gu.unit_properties.get(FROM))
	if not why.is_empty():
		_main.network_manager.send_command("deploy_refused", {"why": "%s %s" % [gu.get_name(), why]}, peer)


## Only a room with a computer seat has one set of zones, the host's. Between two people each one picks an edge on their own screen
## alone: this table would name the wrong edge for the other's unit, whoever drags it. So it judges its own units only.
func _judges(gu: GameUnit) -> bool:
	return not _main.solo_ai_slots.is_empty() or _main._solo_i_own_unit(gu)


## Every unit a player dropped during deployment.
func dropped(moves: Array) -> void:
	var seen := {}
	for mv in moves:
		var gu := _dragged_unit((mv as Dictionary).get("node") as Node3D)
		if gu == null or seen.has(gu.unit_id) or not _judges(gu) or not _may_place(gu):
			continue
		seen[gu.unit_id] = true
		_judge(gu)


## `why` a unit's spot breaks deployment, or for a unit that was deployed before what breaks its Vanguard placement there
## ("" = nothing).
func verdict(gu: GameUnit, why: String) -> String:
	return why if why.is_empty() or _from(gu).is_empty() else _place_break(gu, true, true)


## The deployment of `units` is handed over: one line for each that could have used the rule and stayed.
func settle(units: Array) -> void:
	var rest: Array = _main.object_manager.enter_rest(true) if _main.object_manager != null else []
	for gu: GameUnit in units:
		if _offers() and _said.get(gu.unit_id) != "stayed" and not _from(gu).is_empty() and _main.deploy_spot_break(gu).is_empty():
			_said[gu.unit_id] = "stayed"
			_main._log_rule_event(BattleLog.Category.GENERAL, "%s: %s stays where it was deployed" % [_rule(gu), gu.get_name()])
	if _main.object_manager != null:
		_main.object_manager.leave_rest(rest)


func _judge(gu: GameUnit) -> void:
	var rest: Array = _main.object_manager.enter_rest(true) if _main.object_manager != null else []
	var spot_why: String = _main.deploy_spot_break(gu)
	var spots: Array = _spots(gu) if spot_why.is_empty() else []
	if _main.object_manager != null:
		_main.object_manager.leave_rest(rest)
	if spot_why.is_empty():
		_placed.erase(gu.unit_id)   # its next placement is a new one, judged against every enemy again
		if _from(gu).is_empty():
			_said.erase(gu.unit_id)   # a new deployment: its placement is named again
		if _from(gu).is_empty() and _offers():
			var kind := SoloController.deploy_unit_kind(_bearer(gu))
			_main._solo_show_toast("%s: %s may now be dragged anywhere fully within %d\" of this spot, over %d\" from enemy units without %s%s" % [
				_rule(gu), gu.get_name(), int(kind["place_in_in"]), int(kind["place_gap_in"]), _rule(gu), _stays_part(gu)])
		_main._sync_unit_property(gu, FROM, spots)
		return
	if _from(gu).is_empty():
		return   # never stood in its zone: the deployment's own check speaks
	var why := _place_break(gu, true, true)
	if not why.is_empty():
		if _offers():
			_main._solo_show_toast("%s %s" % [gu.get_name(), why])
	elif _said.get(gu.unit_id) != "placed":
		_said[gu.unit_id] = "placed"
		_main._log_rule_event(BattleLog.Category.GENERAL, SoloController._vanguard_note(_bearer(gu), gu) + _stays_part(gu))


func _place_break(gu: GameUnit, remember := true, at_rest := false) -> String:
	if at_rest and _main.object_manager != null:
		return str(_main.object_manager.read_at_rest(func() -> String: return _place_break(gu, remember, false), true))
	var stands: bool = _placed.get(gu.unit_id, []) == _spots(gu)
	var foes: Dictionary = _main.deploy_foes(gu, func(u: GameUnit) -> bool: return stands or bool(SoloController.deploy_unit_kind(u)["vanguard"]))
	var others: Array = _main.deploy_others(gu)
	var q := {"unit": gu.get_alive_models_with_attached().map(func(m: ModelInstance) -> Array: return _main._judged_base(m)),
		"from": _from(gu), "enemies": foes["bases"], "enemy_facts": foes["facts"],
		"others": others.map(func(o: Array) -> Array: return o[0]),
		"reach_in": float(SoloController.deploy_unit_kind(_bearer(gu))["place_in_in"]), "moves": movers(gu), "epoch": AiActRecorder.rules_epoch}
	var why: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("vanguard_place_break", JSON.stringify(q))
	match str(why.get("kind", "")):
		"fixed":
			return "has no %s on %s — that model stays where it was deployed" % [_rule(gu), _member_name(gu, int(why["model"]))]
		"too_far":
			return "reaches %.1f\" from where it was deployed — %s places it fully within %d\"" % [float(why["far_in"]), _rule(gu), int(why["limit_in"])]
		"enemy_gap":
			return "stands %.1f\" from %s — %s keeps it over %d\" from enemy units without %s" % [
				float(why["gap_in"]), (foes["units"][int(why["enemy"])] as GameUnit).get_name(), _rule(gu), int(why["limit_in"]), _rule(gu)]
		"too_close":
			return "stands %.1f\" from %s — units keep 1\" from other units" % [float(why["gap_in"]), (others[int(why["other"])][1] as GameUnit).get_name()]
	if not movers(gu).is_empty() and _from(gu) != _spots(gu) and not CoherencyChecker.check_unit_coherency(gu).valid:
		return "would fall out of coherency — a joined unit must hang together after %s" % _rule(gu)
	if remember:
		_placed[gu.unit_id] = _spots(gu)
	return ""


## The table offers the rule against the computer and between players on an Automatic table. On a manual one it asks nothing, and
## only keeps the zone warning off a placement the rule allows.
func _offers() -> bool:
	return not _main.solo_ai_slots.is_empty() or _main._solo_engine_automatic()


## A living player's unit that carries the rule and stands whole on the table.
func _may_place(gu: GameUnit) -> bool:
	var on: Dictionary = _main._unit_presence_on_table(gu, _main._table_rect())
	return int(on["total"]) > 0 and int(on["on"]) == int(on["total"]) and not _main._solo_is_ai_unit(gu) \
		and not SoloController.unit_in_reserve(gu) and bool(SoloController.deploy_unit_kind(_bearer(gu))["vanguard"])


## The spots the unit was deployed on, or none when they are not this unit's models (a Hero joined it since).
static func _from(gu: GameUnit) -> Array:
	var from: Array = gu.unit_properties.get(FROM, [])
	return from if from.size() == gu.get_alive_models_with_attached().size() else []


static func _rule(gu: GameUnit) -> String:
	return RulesRegistry.primitive_book_name(_bearer(gu), "Vanguard")


## Model by model (the order of `get_alive_models_with_attached`), who of a joined unit may use the rule: from
## `EPOCH_JOINED_EXTRA_MOVES` each member answers by its own rules (GF / AoF). [] = the unit is judged as a whole.
static func movers(gu: GameUnit) -> Array:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_JOINED_EXTRA_MOVES or gu.get_attached_heroes().is_empty() \
			or not str(gu.unit_properties.get("game_system", "")) in ["gf", "aof"]:
		return []
	var out: Array = []
	for member: GameUnit in [gu] + gu.get_attached_heroes():
		var may := bool(SoloController.deploy_unit_kind(member)["vanguard"])
		out.append_array(member.get_alive_models().map(func(_m: ModelInstance) -> bool: return may))
	return out


## The member whose rule speaks for the unit: the unit itself, unless only a joined member has it.
static func _bearer(gu: GameUnit) -> GameUnit:
	if movers(gu).has(true):
		for member: GameUnit in [gu] + gu.get_attached_heroes():
			if member.get_alive_count() > 0 and bool(SoloController.deploy_unit_kind(member)["vanguard"]):
				return member
	return gu


static func _member_name(gu: GameUnit, model: int) -> String:
	var models := gu.get_alive_models_with_attached()
	return gu.get_name() if model < gu.get_alive_models().size() else UnitUtils.get_game_unit(models[model].node).get_name()


static func _stays_part(gu: GameUnit) -> String:
	var names := lacking(gu)
	return "" if names.is_empty() else "; %s stays where it was deployed (no %s)" % [names, _rule(gu)]


## The joined unit's living members without the rule, by name; "" unless some of it may move and some may not.
static func lacking(gu: GameUnit) -> String:
	var may := movers(gu)
	if not may.has(true) or not may.has(false):
		return ""
	return ", ".join(([gu] + gu.get_attached_heroes()).filter(func(m: GameUnit) -> bool: return m.get_alive_count() > 0 \
			and not bool(SoloController.deploy_unit_kind(m)["vanguard"])).map(func(m: GameUnit) -> String: return m.get_name()))


static func _spots(gu: GameUnit) -> Array:
	return gu.get_alive_models_with_attached().map(func(m: ModelInstance) -> Array: return [m.node.global_position.x, m.node.global_position.z])
