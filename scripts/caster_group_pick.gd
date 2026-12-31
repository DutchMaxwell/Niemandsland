class_name CasterGroupPick
extends RefCounted
## The Caster Group caster on the table. Only the owner's choice and the first cast die's lock are stored. While
## neither stands, the marker and hover range name nobody (all living models), and only a cast's target picker asks
## the core once for the ranked caster. The owner may preview, cancel and redesignate until the group's first cast
## die locks the bearer. The unit keeps its single token pool; only the cast origin and the visible aimable model
## move with the designation.



## The owner's preview state: `picking` is the unit whose caster is being chosen and `preview_model` the durable
## index under the pointer, -1 before a click.
static var picking: GameUnit = null
static var preview_model := -1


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


## The durable model index named by a captured plain row `row` (`caster_bearer` live slot -> card number), or -1.
static func durable_in_row(row: Dictionary) -> int:
	var slot := int(row.get("caster_bearer", -1))
	var numbers: Variant = row.get("model_numbers", [])
	if slot < 0 or not (numbers is Array) or slot >= (numbers as Array).size():
		return -1
	return int((numbers as Array)[slot]) - 1


static func _model_of(unit: GameUnit, durable: int) -> ModelInstance:
	for m in unit.get_alive_models():
		if int((m as ModelInstance).model_index) == durable:
			return m as ModelInstance
	return null


## The durable index of the caster the table shows for `unit`, without asking the core: the stored or locked bearer
## while it stands, else the bearer of an open activation's start form, else `chosen` (the target picker's answer).
static func caster_model(unit: GameUnit, chosen := -1) -> int:
	if unit == null or not unit.caster_group_eligible():
		return -1
	var stored := unit.caster_group_bearer()
	if stored >= 0 and _model_of(unit, stored) != null:
		return stored
	var session := CoreActivation.session_caster_model(unit)
	if session >= 0 and _model_of(unit, session) != null:
		return session
	if chosen >= 0 and _model_of(unit, chosen) != null:
		return chosen
	return -1


## The chosen caster model itself, or null when none stands.
static func bearer_model(unit: GameUnit, chosen := -1) -> ModelInstance:
	if unit == null or not unit.caster_group_eligible():
		return null
	return _model_of(unit, caster_model(unit, chosen))


## The chosen caster alone as a unit view (spell range, candidates and the cast origin), or null when none is named.
static func bearer_view(unit: GameUnit, chosen := -1) -> GameUnit:
	var m := bearer_model(unit, chosen)
	if m == null:
		return null
	var view := GameUnit.new()
	view.models.assign([m])
	view.set_meta(&"sight_source", unit)
	view.unit_properties = unit.unit_properties.merged({"attached_heroes": []}, true)
	return view


## The zero-based durable index the card shows and the arrow reads: -1 while the owner is choosing and for a unit
## without a named caster.
static func shown_model(unit: GameUnit) -> int:
	if unit == null or not unit.caster_group_eligible():
		return -1
	if picking == unit:
		return -1
	return caster_model(unit)


## The card's caster line: plain after a stored choice, "(suggested)" from an open activation's form, "(locked)"
## after the first cast die, "(preview)" while the owner is choosing, and empty when nobody is named yet.
static func card_line(unit: GameUnit) -> String:
	if unit == null or not unit.caster_group_eligible():
		return ""
	if picking == unit and preview_model >= 0 and _model_of(unit, preview_model) != null:
		return "Caster: model %d (preview)" % (preview_model + 1)
	var idx := caster_model(unit)
	if idx < 0:
		return ""
	var line := "Caster: model %d" % (idx + 1)
	if unit.caster_group_committed():
		line += " (locked)"
	elif unit.caster_group_bearer() < 0:
		line += " (suggested)"
	return line


## Asks the core once for the ranked caster on the board as it stands (a target picker with no open activation),
## puts `last_plain` back, and returns the durable index; -1 when none is named.
static func ask_caster(main, unit: GameUnit) -> int:
	if main == null or unit == null or not unit.caster_group_eligible():
		return -1
	if main.get("solo_controller") == null and main.has_method("_ensure_solo_controller"):
		main._ensure_solo_controller()
	var sc = main.get("solo_controller")
	if sc == null:
		return -1
	var was := CoreActivation.last_plain
	var h := CoreActivation.capture(main)
	var row: Variant = CoreActivation.last_plain.get("units", {}).get(unit.unit_id)
	if h != 0:
		sc._core_node_ready().release(h)
	var index := durable_in_row(row as Dictionary) if row is Dictionary else -1
	CoreActivation.last_plain = was
	return index
