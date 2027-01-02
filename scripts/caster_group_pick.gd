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
static var _rings: Array = []
static var _at: Dictionary = {}
## The table whose pick is open: a pick belongs to one table, and only that table clears or finishes it.
static var _table: Node = null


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


## The core's live slot of the caster `u` names now, or -1 when none is named.
static func bearer_slot(u: GameUnit) -> int:
	return slot_of(u, caster_model(u))


## The durable model index named by a captured plain row `row` (`caster_bearer` live slot -> card number), or -1.
static func durable_in_row(row: Dictionary) -> int:
	var slot := int(row.get("caster_bearer", -1))
	var numbers: Variant = row.get("model_numbers", [])
	if slot < 0 or not (numbers is Array) or slot >= (numbers as Array).size():
		return -1
	return int((numbers as Array)[slot]) - 1


static func _model_of(unit: GameUnit, durable: int) -> ModelInstance:
	for m in unit.get_alive_models():
		if int((m as ModelInstance).model_index) == durable and (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node): return m as ModelInstance
	return null


## Every unit with Caster Group prints the rule on all its models (and a joined Hero is his own unit): the carriers
## are the living models standing on the table.
static func _carriers(unit: GameUnit) -> Array:
	return unit.get_alive_models().filter(func(m: ModelInstance) -> bool: return m.node != null and is_instance_valid(m.node))


## The one answer to "which model is the caster of this group now", without asking the core: the stored or locked
## bearer while it stands, else the bearer of an open activation's start form, else the first living model once the
## first cast die locked the group (the same slot 0 core_activation.gd fills for the core), else `chosen` (the
## target picker's answer). -1 when nobody is named yet.
static func caster_model(unit: GameUnit, chosen := -1) -> int:
	if unit == null or not unit.caster_group_eligible():
		return -1
	var stored := unit.caster_group_bearer()
	if stored >= 0 and _model_of(unit, stored) != null:
		return stored
	var session := CoreActivation.session_caster_model(unit)
	if session >= 0 and _model_of(unit, session) != null:
		return session
	if unit.caster_group_committed():
		return model_at(unit, 0)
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


## Whether this table plays with a named caster: an Automatic table or one with a computer seat.
static func refusal(main, unit: GameUnit) -> String:
	if unit == null or not unit.caster_group_eligible(): return "not a Caster Group"
	if main == null or not (main._solo_engine_automatic() or not main.solo_ai_slots.is_empty()): return "the table is Manual: the players pick their caster themselves"
	if main._solo_is_ai_unit(unit) or not main._solo_i_own_unit(unit): return "only %s's owner picks its caster" % unit.get_name()
	if not CoreActivation.open_unit_name(main, null).is_empty(): return "Finish the open activation first."
	if unit.caster_group_committed(): return "%s's caster is locked by its first cast" % unit.get_name()
	if _carriers(unit).size() < 2: return "%s needs two living models to choose a caster" % unit.get_name()
	return ""


static func actions(main, unit: GameUnit) -> Array:
	if unit == null or not unit.caster_group_eligible(): return []
	if picking == unit and not _other_table(main):
		return [["Set caster", "caster_confirm"], ["Cancel", "caster_cancel"]] if preview_model >= 0 and _model_of(unit, preview_model) != null else [["Cancel", "caster_cancel"]]
	if main == null or not main.only_to_look_at().is_empty(): return []
	return [["Change caster", "caster_pick"]] if refusal(main, unit).is_empty() else []


static func _clear_rings() -> void:
	for r in _rings:
		if is_instance_valid(r): (r as Node).queue_free()
	_rings.clear()
	_at.clear()


static func _draw(main) -> void:
	_clear_rings()
	for mi: ModelInstance in _carriers(picking):
		var ring: MeshInstance3D = main._solo_spawn_picked_ring(mi.node.global_position) if int(mi.model_index) == preview_model else main._solo_spawn_pulse_ring(mi.node.global_position, Color(0.25, 0.95, 1.0, 0.8))
		var torus := ring.mesh as TorusMesh
		torus.inner_radius = SoloController.model_base_radius_m(mi) + 0.003
		torus.outer_radius = torus.inner_radius + (0.006 if int(mi.model_index) == preview_model else 0.003)
		_rings.append(ring)
		_at[int(mi.model_index)] = mi.node.global_position


static func _refresh(main) -> void:
	if main == null or main.unit_dock == null: return
	if picking != null: main.unit_dock.present_unit(picking)
	else: main.unit_dock.refresh_presented()


## Whether the open pick belongs to a table other than `main`: another table neither clears nor finishes it.
static func _other_table(main) -> bool:
	return main != null and _table != null and _table != main


## Whether `main`'s table owns the open pick (a test that set the state directly names no table).
static func open_on(main) -> bool:
	return picking != null and not _other_table(main)


static func begin(main, unit: GameUnit) -> void:
	var why := refusal(main, unit)
	if not why.is_empty():
		main._show_toast(why)
		return
	finish(_table)
	_table = main
	picking = unit
	_draw(main)
	_refresh(main)


static func finish(main) -> void:
	if _other_table(main): return
	_clear_rings()
	picking = null
	preview_model = -1
	_table = null
	_refresh(main)


## Empties the open pick and its preview rings without touching any card: a new table starts with no pick of its
## own, while a pick of another live table stays.
static func reset(main) -> void:
	if _other_table(main): return
	_clear_rings()
	picking = null
	preview_model = -1
	_table = null


## Whether `unit` may still be confirmed as the open pick on this table: the unit is the one in game_units under
## its id, still selected, the table is not read-only or paused, and `refusal` names no reason.
static func _still_valid(main, unit: GameUnit) -> bool:
	if main == null or unit == null:
		return false
	if not main.only_to_look_at().is_empty():
		return false
	if main.opr_army_manager.game_units.get(unit.unit_id) != unit:
		return false
	if not UnitUtils.get_unique_units(main.object_manager.get_selected_objects()).has(unit):
		return false
	return refusal(main, unit).is_empty()


static func recheck(main) -> void:
	if picking == null or _other_table(main): return
	if not _still_valid(main, picking):
		finish(main)
		return
	var fell := preview_model >= 0 and _model_of(picking, preview_model) == null
	if fell: preview_model = -1
	var now := {}
	for mi: ModelInstance in _carriers(picking):
		now[int(mi.model_index)] = mi.node.global_position
	if fell or now != _at: _draw(main)
	if fell: _refresh(main)


static func confirm(main) -> void:
	if _other_table(main): return
	if picking == null or preview_model < 0 or _model_of(picking, preview_model) == null: return
	if not _still_valid(main, picking):
		var why := refusal(main, picking)
		if not why.is_empty(): main._show_toast(why)
		finish(main)
		return
	main._sync_unit_property(picking, "caster_pick", [preview_model, false])
	main._log_rule_event(BattleLog.Category.GENERAL, "Caster Group: %s - model %d is the caster" % [picking.get_name(), preview_model + 1])
	finish(main)


static func _model_at(main, screen_pos: Vector2) -> ModelInstance:
	var camera: Camera3D = main.get_viewport().get_camera_3d()
	if camera == null: return null
	var query := PhysicsRayQueryParameters3D.create(camera.project_ray_origin(screen_pos), camera.project_ray_origin(screen_pos) + camera.project_ray_normal(screen_pos) * 100.0)
	var col: Object = main.get_viewport().world_3d.direct_space_state.intersect_ray(query).get("collider")
	if col is Node and (col as Node).has_meta("model_instance"): return (col as Node).get_meta("model_instance") as ModelInstance
	return null


static func input(main, event: InputEvent) -> bool:
	if picking == null or _other_table(main): return false
	var key := event as InputEventKey
	var mb := event as InputEventMouseButton
	if (key != null and key.pressed and not key.echo and key.keycode == KEY_ESCAPE) \
			or (mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT):
		finish(main)
		return true
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT: return false
	var mi := _model_at(main, mb.position)
	if mi != null and mi.is_alive and mi.unit == picking and _model_of(picking, int(mi.model_index)) != null:
		preview_model = int(mi.model_index)
		_draw(main)
		_refresh(main)
	return true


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
