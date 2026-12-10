extends RefCounted
## Plain-state deserialization helpers for replay tools and position-parity tests.
## Rebuilds a BattleSim state Dictionary (with stand-in GameUnits) and static terrain
## callables directly from plain JSON captures.

const EPS := 1e-6


static func _rebuild_state(plain: Dictionary, profiles: Dictionary) -> Dictionary:
	var state := {"round": int(plain["round"]), "rounds_total": int(plain["rounds_total"]),
		"scoring": str(plain["scoring"])}
	for k in ["vp", "vp_flavour", "vp_memo", "markers_meta", "destroy_seq"]:
		if plain.has(k):
			state[k] = plain[k]
	var objectives: Array = []
	for o in (plain.get("objectives", []) as Array):
		objectives.append({"pos": _vec3((o as Dictionary)["pos"]), "owner": (o as Dictionary)["owner"]})
	state["objectives"] = objectives
	var units := {}
	var plain_units: Dictionary = plain["units"]
	var order: Array = plain.get("unit_order", plain_units.keys())
	for uid in order:
		var su: Dictionary = (plain_units[uid] as Dictionary).duplicate(true)
		su["unit"] = _stand_in_unit(profiles[uid], su)
		su["positions"] = _vec3s(su.get("positions", []))
		units[uid] = su
	state["units"] = units
	return state


static func _stand_in_unit(p_static: Dictionary, dyn: Dictionary = {}) -> GameUnit:
	var p := p_static.duplicate(true)
	p.merge(dyn.get("prof", {}) as Dictionary, true)
	var u := GameUnit.new()
	u.unit_id = str(p.get("unit_id", ""))
	u.unit_properties = {"name": p.get("name", ""), "quality": int(p.get("quality", 0)),
		"defense": int(p.get("defense", 0)), "special_rules": p.get("special_rules", []),
		"game_system": str(p.get("game_system", "")), "faction_folder": str(p.get("faction_folder", "")),
		"size": int(p.get("model_count", 0))}
	for wm in (p.get("wounds_max", []) as Array):
		var m := ModelInstance.new()
		m.wounds_max = int(wm)
		u.models.append(m)
	u.casts_per_round = int(p.get("caster_value", 0))
	var weapons: Array = p.get("weapons", [])
	if not weapons.is_empty():
		u.source_type = "opr"
		var ou := OPRApiClient.OPRUnit.new()
		for w in weapons:
			var ow := OPRApiClient.OPRWeapon.new()
			ow.name = str((w as Dictionary).get("name", ""))
			ow.range_value = int((w as Dictionary).get("range", 0))
			ow.attacks = int((w as Dictionary).get("attacks", 0))
			ow.count = int((w as Dictionary).get("count", 1))
			for r in ((w as Dictionary).get("rules", []) as Array):
				ow.special_rules.append(str(r))
			ou.weapons.append(ow)
		u.source_data = ou
	u.unit_properties["item_grants"] = {"_": p.get("item_grants", [])}
	var heroes: Array = []
	for hero_rules in (p.get("attached_hero_rules", []) as Array):
		var h := GameUnit.new()
		h.unit_properties = {"special_rules": hero_rules}
		var hm := ModelInstance.new()
		h.models.append(hm)
		heroes.append(h)
	u.unit_properties["attached_heroes"] = heroes
	var want: Dictionary = dyn.get("bands", p.get("move_bands", {}))
	if not want.is_empty():
		var nat: Dictionary = SoloController.sim_move_bands(u)
		var d_adv := int(roundf(float(want.get("advance", 0.0)) - float(nat.get("advance", 0.0))))
		var d_rush := int(roundf(float(want.get("rush", 0.0)) - float(nat.get("rush", 0.0))))
		if d_adv != 0 or d_rush != 0:
			u.unit_properties["spell_move_mod"] = {"advance": d_adv, "rush": d_rush}
	if p.has("shooting_range_bonus"):
		var nat_range := CoreActivation.boardless_range_bonus_in(u)
		if int(p["shooting_range_bonus"]) != nat_range:
			u.unit_properties["spell_range_mod"] = int(u.unit_properties.get("spell_range_mod", 0)) \
				+ int(p["shooting_range_bonus"]) - nat_range
	if p.has("max_activation_advance_bonus_in"):
		var nat_adv := SoloController.max_activation_advance_bonus_in(u)
		if absf(float(p["max_activation_advance_bonus_in"]) - nat_adv) > EPS:
			push_warning("[REPLAY] %s: max_activation_advance_bonus_in recorded=%f stand-in=%f" \
				% [str(p.get("unit_id", "")), float(p["max_activation_advance_bonus_in"]), nat_adv])
	return u


static func terrain_at_from_plain(terrain: Dictionary) -> Callable:
	var cells := {}
	for c in (terrain["cells"] as Array):
		cells[Vector2i(int(c[0]), int(c[1]))] = int(c[2])
	var sandbox: Array = terrain["sandbox"]
	var cp: Dictionary = terrain["cell_params"]
	var tsize: Array = cp["table_size_feet"]
	var width_in := float(tsize[0]) * 12.0
	var height_in := float(tsize[1]) * 12.0
	var grid_in := float(cp["grid_size_inches"])
	var cell_m := grid_in * float(cp["inches_to_meters"])
	var rot_rad := deg_to_rad(float(cp["grid_rotation_degrees"]))
	var grid_size := int(ceil(sqrt(width_in * width_in + height_in * height_in) / grid_in))
	if grid_size % 2 != 0:
		grid_size += 1
	return func(world_pos: Vector3) -> int:
		var rx := world_pos.x * cos(-rot_rad) - world_pos.z * sin(-rot_rad)
		var rz := world_pos.x * sin(-rot_rad) + world_pos.z * cos(-rot_rad)
		var cell := Vector2i(int(floor(rx / cell_m + grid_size / 2.0)), int(floor(rz / cell_m + grid_size / 2.0)))
		var t := int(cells.get(cell, 0))
		if t != 0:
			return t
		var p := Vector2(world_pos.x, world_pos.z)
		for s in sandbox:
			var sd: Dictionary = s
			var c: Array = sd["c"]
			var he: Array = sd["he"]
			if TerrainRules.point_in_obb(p, Vector2(c[0], c[1]), Vector2(he[0], he[1]), float(sd["yaw"])):
				return int(sd["type"])
		return 0


static func los_blocked_from_plain(terrain: Dictionary) -> Callable:
	var cells := {}
	for c in (terrain["cells"] as Array):
		cells[Vector2i(int(c[0]), int(c[1]))] = int(c[2])
	var cp: Dictionary = terrain["cell_params"]
	var tsize: Array = cp["table_size_feet"]
	var width_in := float(tsize[0]) * 12.0
	var height_in := float(tsize[1]) * 12.0
	var grid_in := float(cp["grid_size_inches"])
	var grid_size := int(ceil(sqrt(width_in * width_in + height_in * height_in) / grid_in))
	if grid_size % 2 != 0:
		grid_size += 1
	var world := {"cells": cells, "n": grid_size}
	return func(a: Vector3, b: Vector3) -> bool:
		return SchoolTerrain.los_blocked(world, a, b)


static func _vec3(v: Array) -> Vector3:
	return Vector3(float(v[0]), float(v[1]), float(v[2]))


static func _vec3s(a: Array) -> Array:
	var out: Array = []
	for v in a:
		out.append(_vec3(v))
	return out
