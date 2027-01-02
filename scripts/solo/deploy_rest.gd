class_name DeployRest
extends RefCounted
## Deployment: the models that cannot physically stand where they are - past the table edge, on
## impassable ground, on another base. The rules core judges every base on the table
## (`NmlCore.impossible_rest`); this packs the bases and words the answer. One list for its three
## readers: the drop, the guided ✓ and the Start gate, solo, hot-seat and online.


## {ModelInstance: [the core's kind, why in words]} over every unit with a base on the table; {} =
## all can stand. `dropping`: models being released right now, judged at their live landing spot;
## every other model is read at its resting place.
static func breaks(main, dropping: Array = []) -> Dictionary:
	var army: OPRArmyManager = main.opr_army_manager
	if army == null or main.table == null:
		return {}
	var feet: Vector2 = main.table.table_size
	var models: Array = []
	var q := {"bases": [], "blocks": [], "table_ft": [feet.x, feet.y]}
	var rest: Array = (
		main.object_manager.enter_rest(dropping.is_empty()) if main.object_manager != null else []
	)
	for unit: GameUnit in army.get_all_game_units():
		if unit == null:
			continue
		var alive := unit.get_alive_models().filter(_has_node)
		if not alive.any(
			func(m: ModelInstance) -> bool: return over_table(m, main, not dropping.has(m))
		):
			continue  # it waits on its tray
		var host: GameUnit = unit.get_attached_to() if unit.is_attached() else unit
		var block := army.regiments.keys().find(host.unit_id)  # -1 = loose
		for m: ModelInstance in alive:
			models.append(m)
			q["bases"].append(main._judged_base(m, not dropping.has(m)))
			q["blocks"].append(block)
	if main.object_manager != null:
		main.object_manager.leave_rest(rest)
	if models.is_empty():
		return {}
	var core: Object = CoreActivation.rules_core()
	var board: Variant = null
	if main.terrain_overlay != null:
		board = AiActRecorder.terrain_line_of(main.terrain_overlay)
	var res: Dictionary = core.call("impossible_rest", JSON.stringify(q, "", false, true), board)
	if not res.has("bases"):
		push_error("NmlCore.impossible_rest refused the table: %s" % str(core.call("last_error")))
		return {}
	var out := {}
	for row: Array in res.get("bases", []):
		var idx := int(row[0])
		if idx < 0 or idx >= models.size():
			continue
		var on: ModelInstance = (
			models[int(row[2])] if int(row[2]) >= 0 and int(row[2]) < models.size() else null
		)
		var m: ModelInstance = models[idx]
		out[m] = [str(row[1]), _words(m, str(row[1]), on)]
	return out


## Whether any part of the model's base is over the table: a drop without one carries its models
## back to the tray.
static func over_table(m: ModelInstance, main, include_local := true) -> bool:
	if not _has_node(m) or SoloController.waits_off_table(m.unit):
		return false
	var at: Vector3 = (
		main.object_manager.rest_of(m.node, include_local)
		if main.object_manager != null
		else m.node.global_position
	)
	var reach: Rect2 = main._table_rect().grow(SoloController.model_base_radius_m(m))
	return reach.has_point(Vector2(at.x, at.z))


## Why a model of `unit` (or of a joined hero) cannot stand where it is, "" = all can. `earlier`: a
## refusal the caller already found (a mission gate) is returned as it is.
static func of_unit(main, unit: GameUnit, earlier := "") -> String:
	if not earlier.is_empty():
		return earlier
	var bad := breaks(main)
	if unit != null:
		for m in unit.get_alive_models_with_attached():
			if bad.has(m):
				return bad[m][1]
	return ""


static func _has_node(m: ModelInstance) -> bool:
	return m != null and m.node != null and is_instance_valid(m.node)


static func _words(m: ModelInstance, kind: String, on: ModelInstance) -> String:
	if kind == "off_table":
		return "stands past the table edge"
	if kind == "stacked":
		if on == null:
			return "stands on another base"
		if on.unit == m.unit:
			return "has models standing on each other"
		return "stands on top of %s" % (on.unit as GameUnit).get_name()
	var cite := OPRApiClient.rules_cite(RulesRegistry.system_of_unit(m.unit))
	return "stands where no model may stand (impassable terrain, %s)" % cite
