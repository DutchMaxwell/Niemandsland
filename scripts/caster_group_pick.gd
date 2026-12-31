class_name CasterGroupPick
extends RefCounted
## The Caster Group caster on the table. Only the owner's choice and the first cast die's lock are stored; while
## neither stands the core ranks the living carriers on the board as it is each time it is asked, so the card shows
## a suggested caster and nothing is written, sent or logged for it. The owner may preview, cancel and redesignate
## until the group's first cast die locks the bearer. The unit keeps its single token pool; only the cast origin and
## the visible aimable model move with the designation.



## The live slot of the living durable model `durable` in `u`, or -1 when it no longer stands.
static func slot_of(u: GameUnit, durable: int) -> int:
	if durable < 0:
		return -1
	var live := 0
	for m in u.models:
		if not m.is_alive or m.node == null:
			continue
		if int(m.model_index) == durable:
			return live
		live += 1
	return -1


## The durable `ModelInstance.model_index` of the living model in `slot` (the capture order), or -1 when none stands there.
static func model_at(u: GameUnit, slot: int) -> int:
	if slot < 0:
		return -1
	var live := 0
	for m in u.models:
		if not m.is_alive or m.node == null:
			continue
		if live == slot:
			return int(m.model_index)
		live += 1
	return -1


## The core's live slot for `u`'s stored Caster Group bearer, or -1 when no choice is stored or the model no longer stands.
static func bearer_slot(u: GameUnit) -> int:
	return slot_of(u, u.caster_group_bearer())


static var _defaults: Dictionary = {}   # unit_id -> {sig, index}


static func _model_of(unit: GameUnit, durable: int) -> ModelInstance:
	for m in unit.get_alive_models():
		if int((m as ModelInstance).model_index) == durable:
			return m as ModelInstance
	return null


## Everything the core's ranked default reads: the board as it stands (positions, living models, attachments, terrain
## generation, round, phase, rules epoch). A refresh with an unchanged board asks the core nothing.
static func _board_sig(main, unit: GameUnit) -> int:
	var parts: Array = [main.get_instance_id(), int(main._table_generation), AiActRecorder.rules_epoch,
		int(main.opr_army_manager.current_round), int(main.opr_army_manager.game_phase), unit.unit_id]
	for gu in main.opr_army_manager.game_units.values():
		if not (gu is GameUnit):
			continue
		var u := gu as GameUnit
		var host: Variant = u.get_attached_to()
		var row: Array = [u.unit_id, u.get_instance_id(), u.is_shaken, u.is_attached(), u.is_destroyed(),
			SoloController.unit_in_reserve(u), (host as GameUnit).unit_id if host is GameUnit else ""]
		for m in u.models:
			var mi := m as ModelInstance
			row.append(int(mi.model_index))
			row.append(mi.is_alive)
			if mi.is_alive and mi.node != null and is_instance_valid(mi.node):
				var p: Vector3 = mi.node.global_position
				row.append([snappedf(p.x, 0.001), snappedf(p.y, 0.001), snappedf(p.z, 0.001)])
				if SoloController.sight_axes_mm(mi) != Vector2.ZERO:
					row.append(snappedf(mi.node.global_rotation.y, 0.001))
		parts.append(row)
	return hash(parts)


## Asks the core for the unit's ranked default bearer on the board as it is: the capture's `fill_casters` writes the
## bearer into `last_plain`, the same slot the core reads; returns its durable model index, -1 when the core answers none.
static func _ask_default(main, unit: GameUnit) -> int:
	if main.get("solo_controller") == null and main.has_method("_ensure_solo_controller"):
		main._ensure_solo_controller()
	var sc = main.get("solo_controller")
	if sc == null:
		return -1
	var h := CoreActivation.capture(main)
	if h == 0:
		return -1
	sc._core_node_ready().release(h)
	var row: Variant = CoreActivation.last_plain.get("units", {}).get(unit.unit_id)
	if not (row is Dictionary):
		return -1
	return model_at(unit, int((row as Dictionary).get("caster_bearer", -1)))


## The durable index of the model the core casts from right now: the stored pick while its model stands, else the core's
## ranked default on the board as it stands; -1 when the unit has no caster.
static func caster_model(main, unit: GameUnit) -> int:
	if unit == null or not unit.caster_group_eligible():
		return -1
	var stored := unit.caster_group_bearer()
	if stored >= 0 and _model_of(unit, stored) != null:
		return stored
	if main == null:
		return -1
	var sig := _board_sig(main, unit)
	var hit: Dictionary = _defaults.get(unit.unit_id, {})
	if not hit.is_empty() and int(hit.get("sig", 0)) == sig:
		return int(hit.get("index", -1))
	var index := _ask_default(main, unit)
	_defaults[unit.unit_id] = {"sig": sig, "index": index}
	return index


## The chosen caster model itself, or null when the unit is not a Caster Group or the core names none.
static func bearer_model(main, unit: GameUnit) -> ModelInstance:
	if unit == null or not unit.caster_group_eligible():
		return null
	return _model_of(unit, caster_model(main, unit))


## The chosen caster alone as a unit view (spell range, candidates and the cast origin), or null when none is named.
static func bearer_view(main, unit: GameUnit) -> GameUnit:
	var m := bearer_model(main, unit)
	if m == null:
		return null
	var view := GameUnit.new()
	view.models.assign([m])
	view.set_meta(&"sight_source", unit)
	view.unit_properties = unit.unit_properties.merged({"attached_heroes": []}, true)
	return view
