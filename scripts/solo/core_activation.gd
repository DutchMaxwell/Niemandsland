class_name CoreActivation
extends RefCounted
## Core-resolved activations for AI and Automatic tables.

const _JOURNAL := preload("res://scripts/activation_journal.gd")

## Startup requires the rules core. Tests can simulate its absence or presence with 0 or 1.
static var offer_override := -1


static func engine_offered() -> bool:
	if offer_override >= 0:
		return offer_override == 1
	return ClassDB.class_exists("NmlCore")


## M15: from epoch 244 the table owns the player's own Dangerous-wound morale at the end of the activation.
static func _defer_dangerous_morale() -> bool:
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_DANGEROUS_MORALE_END


## The rules core the AI estimate and the table's dice cards ask single numbers of (`NmlCore.combat_*`: save target,
## defence folds, success chance): the one shared instance `AiEv.core`, which the hot estimate reads directly.
static func rules_core() -> Object:
	return AiEv.core


## The Scout band at the recorded rules epoch, the rules core's answer (`NmlCore.scout_band`): {band_in, gap_in} in
## inches. An answer without both is reported and comes back empty, so no caller draws a band of its own numbers.
static func scout_band() -> Dictionary:
	var sb: Dictionary = rules_core().call("scout_band", AiActRecorder.rules_epoch)
	if not (sb.has("band_in") and sb.has("gap_in")):
		push_error("CoreActivation.scout_band: the rules core gave no Scout band (%s)" % [sb])
		return {}
	return sb


## WHETHER `unit` counts as held this round (GF/AoF 3.6.1 pp. 1-2 Shooting, Artillery "as long as they haven't moved
## during this round"): the rules core's answer (`NmlCore.unit_held`) over the unit's `moved_round` stamp and the
## army manager's round. No unit means held, the old default; a missing stamp is -1.
static func unit_held(unit: GameUnit, round_no: int) -> bool:
	if unit == null:
		return true
	return bool(rules_core().unit_held(int(unit.unit_properties.get("moved_round", -1)), round_no))


## Drop point for a carried marker (`NmlCore.drop_point` over `mission::drop_point`): `drop_in` inches
## (default 1", 6" in The Rescue — GF/AoF Advanced v3.6.0 pp. 24-26) past the carrier's first base edge
## toward the nearest living opposing model horizontally. The first model stays readable after destruction.
static func drop_point(carrier: GameUnit, opponent_units: Array, drop_in := 1.0) -> Vector3:
	if carrier == null or carrier.models.is_empty():
		return Vector3.ZERO
	var first := carrier.models[0] as ModelInstance
	if first == null or first.node == null:
		return Vector3.ZERO
	var enemies_xz := PackedFloat64Array()
	for opponent in opponent_units:
		var enemy := opponent as GameUnit
		if enemy == null:
			continue
		for model in enemy.get_alive_models():
			var target := model as ModelInstance
			if target.node == null:
				continue
			var pos: Vector3 = target.node.global_position
			enemies_xz.append(pos.x)
			enemies_xz.append(pos.z)
	return Vector3(rules_core().drop_point(first.node.global_position, SoloController.model_base_radius_m(first),
		enemies_xz, drop_in))


## One owner's live roster in army order. No board capture. A missing ID, reserve or cargo link
## makes the whole set unsuitable for the core's on-table activation query.
static func activation_pool(army: OPRArmyManager, units: Array) -> Dictionary:
	var ids := PackedStringArray()
	var rows := PackedInt64Array()
	for u: GameUnit in units:
		if u.unit_id.is_empty() or army.get_game_unit_by_id(u.unit_id) != u:
			return {"ok": false, "reason": "unit_id"}
		var host := u.get_attached_to() as GameUnit
		if SoloController.unit_in_reserve(u) or SoloController.unit_in_reserve(host) \
				or SoloController.on_army_tray(u, army) or army.transport_of(u) != null:
			return {"ok": false, "reason": "reserve_or_cargo"}
		ids.append(u.unit_id)
		rows.append(int(u.is_activated))
		rows.append(u.get_alive_count())
		rows.append(host.get_alive_count() if host != null else -1)
	return rules_core().activation_set(ids, rows, AiActRecorder.rules_epoch)


## The compulsory start after unit selection, the rules core's (`NmlCore.solo_activation_start`; GF 3.6.1 pp.1-2
## Shaken, Aircraft and Transport, GF Advanced 3.6.0 p.60 Solo Transport): route idle / disembark / empty / flight /
## ground, the fixed action where there is one, the flight length in inches and the idle-recovery flag. `whole` false
## leaves Shaken and transport to a caller that already settled them. Packs the unit, decides nothing.
static func solo_activation_start(sc: SoloController, unit: GameUnit, whole := true) -> Dictionary:
	var aboard := whole and sc.army_manager != null and sc.army_manager.transport_of(unit) != null
	return rules_core().solo_activation_start(whole and whole_unit_shaken(unit), SoloController.is_aircraft(unit), aboard,
		not SoloController.alive_positions(unit).is_empty(), SoloController.aircraft_move_in(unit))


## Must `unit` Regroup at activation start? The rules core's answer (`NmlCore.regroup_required`; GF Core 3.6.1 p.1
## Movement, GF Advanced 3.6.0 p.7 Unit Coherency): the moving chain (own models plus a joined hero), 1" links (3" across a
## different elevation from the core's elevation epoch, p.12) and the book's span (inches) at the live epoch, no slack; a
## rigid regiment never diverts. Packs the bases
## as the coherency report does (`CoherencyChecker._base_row`), decides nothing.
static func regroup_required(sc: SoloController, unit: GameUnit) -> bool:
	var bases := []
	for model in sc._moving_models(unit):
		bases.append(CoherencyChecker._base_row(model))
	return bool(rules_core().regroup_required(JSON.stringify({"bases": bases}, "", false, true),
		str(unit.unit_properties.get("game_system", "")), AiActRecorder.rules_epoch, sc._is_regiment(unit)))


## Cover Terrain (GF/AoF Advanced Rulebook v3.6.0 p.12) of `unit`, the rules core's answer (`NmlCore.cover_majority_in`):
## its living models' positions and base radii and the models it was built with, over the controller's board read
## (`sc.terrain_type_at`). Packs the models, decides nothing. The capture's cover read is `unit_in_cover.bind(sc)`.
static func unit_in_cover(unit: GameUnit, sc: SoloController) -> bool:
	if unit == null or sc == null:
		return false
	var rows := PackedFloat64Array()
	for m in unit.get_alive_models():
		var node: Node3D = (m as ModelInstance).node
		if node != null and is_instance_valid(node):
			var p := node.global_position
			rows.append_array([p.x, p.y, p.z, SoloController.model_base_radius_m(m as ModelInstance)])
	return bool(rules_core().cover_majority_in(rows, unit.models.size(), sc.terrain_type_at))


## The table space a base of `radius_m` may rest in, packed once for many `rest_spot_legal` asks: the live wall board and
## every on-table model's spacing disc with its flags (`sc._spacing_zones_world`; `unit` null = no discs). Decides nothing.
static func rest_space(sc: SoloController, unit: GameUnit, radius_m: float) -> Dictionary:
	return {"radius": radius_m, "walls": sc._rest_walls(),
		"discs": sc._spacing_zones_world(unit, null) if unit != null else []}


## GF/AoF Core Rules v3.6.1 p.1 Movement: may the base of `space` rest at world XZ `pt` (height `y`)? The rules core's
## answer (`NmlCore.rest_spots_legal`): on the table, off ground no model may stand on, clear of every wall and of the
## other units' 1" spacing (the core drops the mover's own, reserve and Aircraft discs). Packs, decides nothing.
static func rest_spot_legal(sc: SoloController, space: Dictionary, pt: Vector2, y: float) -> bool:
	var v: Array = rules_core().rest_spots_legal(PackedVector2Array([pt]), y, float(space["radius"]), space["walls"],
		space["discs"], sc._table_half_extents(), sc.terrain_type_at)
	return not v.is_empty() and bool(v[0])


## `p` kept inside the table edge (the core's move clamp, `NmlCore.clamp_to_table`), its height unchanged.
static func clamp_to_table(sc: SoloController, p: Vector3) -> Vector3:
	return rules_core().clamp_to_table(p, sc._table_half_extents())


## GF/AoF Core Rules v3.6.1 p.1 Dangerous Terrain: do the straight path `from` -> `to` and both 4" detours cross
## Dangerous ground for a base of `probe_r` metres (`NmlCore.dangerous_corridor_forced`, the corridor probe of the
## Difficult cap)? Read over the controller's board (`sc.terrain_type_at`). Decides nothing.
static func dangerous_corridor_forced(sc: SoloController, from: Vector3, to: Vector3, probe_r: float) -> bool:
	return bool(rules_core().dangerous_corridor_forced(from, to, probe_r, sc.terrain_type_at))


## Does any leg of `trails` (per model its world points) pass over an alive base of `models`? The core's crossing test
## (`NmlCore.legs_cross_discs`, the one its strike reads). Packs the bases, decides nothing.
static func trails_cross_bases(trails: Array, models: Array) -> bool:
	var discs := PackedFloat64Array()
	for mi: ModelInstance in models:
		if mi != null and mi.is_alive and mi.node != null and is_instance_valid(mi.node):
			discs.append_array([mi.node.global_position.x, mi.node.global_position.z, SoloController.model_base_radius_m(mi)])
	return bool(rules_core().legs_cross_discs(trails, discs))


## The bearer count of `weapon_name` in `member`'s LIVING models' kits, the rules core's answer
## (`NmlCore.combat_alive_bearers_of` over `sim::alive_bearers_of`; GF/AoF 3.6.1 Shooting p.1: a dead bearer
## carries no gun); -1 when the unit carries no per-model loadout at all. Packs the kits, decides nothing.
static func alive_bearers_of(member: GameUnit, weapon_name: String, attacks_per_copy: int = -1) -> int:
	var has_loadout := false
	var names := PackedStringArray()
	var attacks := PackedInt64Array()
	for m in (member.models if member != null else []):
		var mi := m as ModelInstance
		if mi == null:
			continue
		var weapons: Array = mi.properties.get("weapons", [])
		if weapons.is_empty():
			continue
		has_loadout = true
		if not mi.is_alive:
			continue
		for w in weapons:
			var w_name := ""
			var w_attacks := 0
			if w is Dictionary:
				w_name = str((w as Dictionary).get("name", ""))
				w_attacks = int((w as Dictionary).get("attacks", 0))
			elif "name" in w:
				w_name = str(w.name)
				w_attacks = int(w.attacks) if "attacks" in w else 0
			names.append(w_name)
			attacks.append(w_attacks)
	return int(rules_core().combat_alive_bearers_of(weapon_name, attacks_per_copy, has_loadout, names, attacks))


## The nearest base-edge gap between two units, the rules core's measure (`NmlCore.melee_gap`,
## nml_core::combat::contact_gap_in; GF/AoF Advanced Rulebook v3.6.0 p.5: closest model to closest model, base to base):
## each side's living models with its joined heroes', through the measuring tool's shapes. `in_reach` counts only the
## pairs within the epoch's vertical strike reach (p.9 Who Can Strike: 3", 4" before EPOCH_73_V36); false is the 3.6
## charge-from distance and the height-blocked refusal's pair. `start_xz` (network id -> world XZ, FAB-B4) measures a
## model of `a` from where it stood before a hand drag. Answers {"gap_in": INF when no pair, "height_in": that pair's}.
## Packs the bases, decides nothing.
static func melee_gap(a: GameUnit, b: GameUnit, in_reach := true, start_xz: Dictionary = {}) -> Dictionary:
	var r: PackedFloat64Array = rules_core().melee_gap(_contact_rows(a, start_xz), _contact_rows(b, {}), in_reach,
		AiActRecorder.rules_epoch)
	return {"gap_in": r[0], "height_in": r[1]}


## The flat closest-base gap in inches between two units' OWN living models (GF/AoF Advanced Rulebook v3.6.0 p.5), the
## rules core's measure (`NmlCore.melee_gap` without the vertical reach). A unit whose own models are gone measures from
## its joined heroes'. INF when no pair. Packs the bases, decides nothing.
static func own_base_gap_in(a: GameUnit, b: GameUnit) -> float:
	var rows := func(u: GameUnit) -> PackedFloat64Array:
		var own := _contact_rows(u, {}, true)
		return own if not own.is_empty() else _contact_rows(u, {})
	return float(rules_core().melee_gap(rows.call(a), rows.call(b), false, AiActRecorder.rules_epoch)[0])


## `melee_gap`'s gap within the vertical strike reach, in inches: 0 or less = touching, INF when no pair is in reach.
static func melee_gap_in(a: GameUnit, b: GameUnit) -> float:
	return float(melee_gap(a, b)["gap_in"])


## The nearest living-model gap (inches) from `unit` to a world position, the rules core's measure
## (`NmlCore.nearest_model_gap_in` over `geom::nearest_model_gap_in`; GF/AoF 3.6.1 p.2 range from the firing
## models, objectives within 3"): horizontal table-plane distance to the nearest living model, INF when empty.
## Packs the positions, decides nothing.
static func nearest_model_gap_in(unit: GameUnit, pos: Vector3) -> float:
	var points: Array = SoloController.alive_positions(unit) if unit != null and not SoloController.is_passenger(unit) else []
	return float(rules_core().nearest_model_gap_in(PackedVector3Array(points), pos))


## True when `target` already carries an unspent record identical to `fields` (`NmlCore.spell_already_active`
## over `mods::spell_already_active`; GF/AoF 3.6.1 p.2 Caster "on 4+ resolve the spell's effect"; the same
## spell does not stack from epoch 95): a repeat has no benefit. Packs the records, decides nothing.
static func spell_already_active(target: GameUnit, fields: Dictionary) -> bool:
	var held: Array = _unit_records(target) if target != null else []
	return bool(rules_core().spell_already_active(fields, held, AiActRecorder.rules_epoch))


## Pre-charge / nearest-model measure asked of `NmlCore.charge_from_in` (`combat::charge_from_distance_in`): packs
## living bases (host plus joined heroes, with pre-drag `start_xz` applied) and forwards `centre_in` and `rules_epoch`.
static func charge_from_in(a: GameUnit, b: GameUnit, centre_in: float, start_xz: Dictionary = {}) -> float:
	return float(rules_core().charge_from_in(_contact_rows(a, start_xz), _contact_rows(b, {}),
		INF if SoloController.is_passenger(a) or SoloController.is_passenger(b) else centre_in, AiActRecorder.rules_epoch))


## The nearest charger-model / target-model pair, the rules core's answer (`NmlCore.nearest_contact_pair` over
## `combat::nearest_contact_pair`; GF/AoF Core Rules v3.6.1 p.1 Melee, a charge closes it; Advanced v3.6.0 p.5, closest
## model to closest model, base to base): {"gap": edge-to-edge inches (INF = no pair), "dir": the normalised table-plane
## (x, z) direction from the charger's base centre toward the target's (ZERO when degenerate)}. Packs, decides nothing.
static func nearest_pair(charger: GameUnit, target: GameUnit) -> Dictionary:
	var a := _contact_rows(charger, {})
	var b := _contact_rows(target, {})
	var r: PackedFloat64Array = rules_core().nearest_contact_pair(a, b, AiActRecorder.rules_epoch)
	var i := int(r[1]) * 8
	var j := int(r[2]) * 8
	if i < 0 or j < 0:
		return {"gap": INF, "dir": Vector2.ZERO}
	var dir := Vector2(b[j] - a[i], b[j + 2] - a[i + 2])
	return {"gap": r[0], "dir": dir.normalized() if dir.length() >= 0.00001 else Vector2.ZERO}


## Is `unit` in coherency now, the rules core's answer (`NmlCore.unit_coherency` over `coherency::unit_report`; GF/AoF
## Core Rules v3.6.1 p.1 Movement, GF Advanced v3.6.0 p.12 3" across a different elevation): the moving chain (own
## models plus joined heroes, with a node) packed as the coherency report packs it, the book's chain, no slack.
static func unit_coherent(sc: SoloController, unit: GameUnit) -> bool:
	var bases := []
	for model in sc._moving_models(unit):
		bases.append(CoherencyChecker._base_row(model))
	if bases.size() <= 1:
		return true
	var q := {"bases": bases, "max_chain_in": RulesRegistry.book_chain_in(unit), "slack_in": 0.0,
		"rules_epoch": AiActRecorder.rules_epoch}
	return bool(rules_core().unit_coherency(JSON.stringify(q, "", false, true)).get("valid", false))


## `unit_coherent` with the models of `at` ({model: world point}) standing there instead, and none of them on the base of a
## member who stays: what the core's `placement::barred` asks of a placement at its end.
static func unit_together_at(sc: SoloController, unit: GameUnit, at: Dictionary) -> bool:
	var bases := []
	var moved := []
	var stay := []
	for model in sc._moving_models(unit):
		var row: Array = CoherencyChecker._base_row(model)
		if at.has(model):
			var p: Vector3 = at[model]
			row[0] = p.x
			row[1] = p.z
			if sc.surface_y_provider.is_valid() and climb_on():
				row[2] = sc.surface_y_provider.call(Vector2(p.x, p.z))
			moved.append(row)
		else:
			stay.append(row)
		bases.append(row)
	if moved.any(func(a): return stay.any(func(b): return Vector2(a[0] - b[0], a[1] - b[1]).length() + 1e-6 < a[3] + b[3])):
		return false
	var q := {"bases": bases, "max_chain_in": RulesRegistry.book_chain_in(unit), "slack_in": 0.0, "rules_epoch": AiActRecorder.rules_epoch}
	return bases.size() <= 1 or bool(rules_core().unit_coherency(JSON.stringify(q, "", false, true)).get("valid", false))


## Packs a unit's living models for `NmlCore.casualty_order` and `NmlCore.attacker_pick_model`.
static func _casualty_models(unit: GameUnit) -> Array:
	var rows: Array = []
	for i in range(unit.models.size()):
		var m: ModelInstance = unit.models[i]
		if m == null or not m.is_alive:
			continue
		var row: Dictionary = BattleSim._model_kit(m)
		row["index"] = i
		row["wounds"] = int(m.wounds_current)
		if m.node != null and is_instance_valid(m.node):
			row["pos"] = m.node.global_position
		rows.append(row)
	return rows


## Living model indices in removal order (`NmlCore.casualty_order`, GF/AoF 3.6.1 pp.1-2).
static func casualty_order(unit: GameUnit) -> Array:
	if unit == null:
		return []
	var out: Array = []
	for i in rules_core().casualty_order(_casualty_models(unit), AiActRecorder.rules_epoch) as PackedInt64Array:
		out.append(int(i))
	return out


## Model index of the attacker's Takedown pick (`NmlCore.attacker_pick_model`, GF/AoF 3.6.1 p.2), or -1.
static func attacker_pick_model(unit: GameUnit) -> int:
	return -1 if unit == null else int(rules_core().attacker_pick_model(_casualty_models(unit), AiActRecorder.rules_epoch))


## Target dict `{"unit", "index"}` of the attacker's Takedown pick (GF/AoF 3.6.1 p.2), or `{}`.
static func attacker_pick_target(unit: GameUnit) -> Dictionary:
	var idx := attacker_pick_model(unit)
	return {} if idx < 0 else {"unit": unit, "index": idx}


## The melee target verdict of the target gate, the rules core's answer (`NmlCore.melee_engage_verdict` over
## `combat::melee_engage_verdict`): the two `melee_gap` facts — the nearest pair within the epoch's vertical
## strike reach and the flat pair — against the core's engage distance (`sim::MELEE_ENGAGE_IN`, GF/AoF Advanced
## Rules v3.5.1 p.8/p.9). Answers {"ok", "reason": in_range | above | out_of_range | aircraft, "gap_in", "height_in"}: the
## pair the reason names. Packs the measuring, decides nothing.
static func melee_verdict(a: GameUnit, b: GameUnit) -> Dictionary:
	var spots: Dictionary = _sessions.get(a.unit_id if a else "", {}).get("landing", {}).get("spots", {})
	var reach := melee_gap(a, b, true, spots)
	var flat := melee_gap(a, b, false, spots)
	return rules_core().melee_engage_verdict(reach["gap_in"], reach["height_in"], flat["gap_in"], flat["height_in"],
		SoloController.is_aircraft(a) or SoloController.is_aircraft(b), AiActRecorder.rules_epoch)


## The epoch's vertical strike reach in inches and whether two world heights (metres) are within it, the rules core's
## answer (`NmlCore.melee_vertical_reach`: nml_core::combat::melee_reach_in / within_melee_height_at; GF/AoF Advanced
## Rules v3.5.1 p.9 Who Can Strike — 3" up from EPOCH_73_V36, 4" before). `[reach_in, 1.0 when within else 0.0]`.
## Packs the epoch, decides nothing.
static func melee_vertical_reach(y_a_m: float, y_b_m: float) -> PackedFloat64Array:
	return rules_core().melee_vertical_reach(y_a_m, y_b_m, AiActRecorder.rules_epoch)


## True when two world heights (metres) are within the epoch's vertical strike reach (the core's answer).
static func within_melee_height(y_a_m: float, y_b_m: float) -> bool:
	return bool(melee_vertical_reach(y_a_m, y_b_m)[1])


## Who Can Strike, the rules core's answer (`NmlCore.melee_strikers` over `combat::striking_bases`; GF/AoF Core Rules
## v3.6.1 p.1 Melee, the epoch's reach across and up): how many of `member`'s OWN living models stand within reach of
## any living model of `enemy` or its joined heroes, base edge to base edge. Packs the bases, decides nothing.
static func strikers(member: GameUnit, enemy: GameUnit) -> int:
	return int(rules_core().melee_strikers(_contact_rows(member, {}, true), _contact_rows(enemy, {}),
		AiActRecorder.rules_epoch))


## Who Can Strike in centre space, the rules core's answer (`NmlCore.melee_strikers_centre` over
## `combat::striking_models`): world positions in metres; an empty side keeps every striker. Packs, decides nothing.
static func strikers_centre(striker_positions: Array, enemy_positions: Array) -> int:
	var flat := func(points: Array) -> PackedFloat64Array:
		var out := PackedFloat64Array()
		for p in points:
			var v := p as Vector3
			out.append_array([v.x, v.y, v.z])
		return out
	return int(rules_core().melee_strikers_centre(flat.call(striker_positions), flat.call(enemy_positions),
		AiActRecorder.rules_epoch))


const REGIMENT_BASE_RANGE := 273


## Shared by the contact and sight snapshots. A joined Hero on the tray turns with it.
## Reads at rest already restore the tray's transform. A local preview owns its live turn.
static func block_base(m: ModelInstance, start_xz := {}) -> Dictionary:
	if AiActRecorder.rules_epoch < REGIMENT_BASE_RANGE or m.unit == null or RulesRegistry.system_of_unit(m.unit) != "aofr":
		return {}
	var tray := m.node.get_parent() as RegimentTray
	if tray == null:
		return {}
	var yaw := tray.global_rotation.y
	if not start_xz.is_empty():
		var host: GameUnit = m.unit.get_attached_to() if m.unit.is_attached() else m.unit
		for row: Array in _sessions.get(host.unit_id, {}).get("start_trays", []):
			if row[0] == tray:
				yaw = row[2]
				break
		yaw = float(start_xz.get("facing", yaw))
	var props := OPRArmyManager.model_base_props(m.unit.unit_properties, m)
	return {"width": float(props.get("base_width_mm", 25)), "depth": float(props.get("base_depth_mm", 25)), "yaw": yaw}


static func block_unit(u: GameUnit) -> bool:
	return AiActRecorder.rules_epoch >= REGIMENT_BASE_RANGE and u != null and RulesRegistry.system_of_unit(u) == "aofr"


static func preview_fire(sc: SoloController, u: GameUnit, target: GameUnit, held: bool) -> Dictionary:
	if not block_unit(u) or target == null:
		return {}
	var core := _reach_board(sc, true)
	if core != null:
		var row: Dictionary = core.shot_preview(u.unit_id, target.unit_id, held)
		if not row.is_empty():
			return row
	return {"fires": false, "gap_in": INF, "reach_in": 0, "shortfall": INF}



## Living models as [x, y, z, kind (round, oval, block), radius, semi_x, semi_z, yaw] in metres.
static func _contact_rows(unit: GameUnit, start_xz: Dictionary, own_only := false) -> PackedFloat64Array:
	var rows := PackedFloat64Array()
	if unit == null or SoloController.is_passenger(unit):
		return rows
	for m in (unit.get_alive_models() if own_only else unit.get_alive_models_with_attached()):
		var node := (m as ModelInstance).node
		if node == null or not is_instance_valid(node):
			continue
		var s := SeparationChecker.shape_for_model(m as ModelInstance)
		var was: Variant = start_xz.get(int(node.get_meta("network_id", 0)))
		var at: Vector2 = was if was != null else s.center
		var block := block_base(m, start_xz if was != null else {})
		if not block.is_empty():
			rows.append_array([at.x, node.global_position.y, at.y, 2.0, s.radius, block.width / 2000.0, block.depth / 2000.0, block.yaw])
			continue
		rows.append_array([at.x, node.global_position.y, at.y, 1.0 if s.kind == SeparationChecker.BaseShape.Kind.OVAL else 0.0,
			s.radius, s.semi_x, s.semi_z, s.yaw])
	return rows


## G4-T2 (the Hero rule): the member of `unit`'s joined chain that holds its models now, the rules core's answer
## (`NmlCore.rules_chain_holder` over `AiEv.rules_view`): the unit while it has living models, else its first living
## joined hero, else null; below EPOCH_73_V36 the unit. Maps the core's index back to the unit; decides nothing.
static func chain_holder(unit: GameUnit) -> GameUnit:
	if unit == null:
		return null
	var k := int(rules_core().rules_chain_holder(AiEv.rules_view(unit), AiActRecorder.rules_epoch))
	if k <= 0:
		return unit if k == 0 else null
	return unit.get_attached_heroes().filter(func(h) -> bool: return h is GameUnit)[k - 1]


## The actor a cast is named by: the core's declaration form. `Seer (with Guard)` while the host lives,
## `Seer` alone, `Cult` for a Caster Group.
static func cast_actor_name(caster: Variant, acting: Variant) -> String:
	if not (caster is GameUnit):
		return ""
	var name := (caster as GameUnit).get_name()
	if acting is GameUnit and acting != caster and (acting as GameUnit).get_alive_count() > 0:
		return "%s (with %s)" % [name, (acting as GameUnit).get_name()]
	return name


## The core's name for a cast's target list: a lone Hero is named himself, not his fallen squad.
static func cast_target_names(targets: Array) -> String:
	var names := PackedStringArray()
	for t in targets:
		if not (t is GameUnit):
			continue
		var held := chain_holder(t as GameUnit)
		var named: GameUnit = held if held != null else (t as GameUnit)
		names.append(named.get_name())
	return ", ".join(names)


## The member of `unit` whose printed rules answer for it now, the core's answer (`NmlCore.rules_holder`): from version 199 the
## joined Hero once the squad's own models are gone (not in AoF: Regiments).
static func rules_holder(unit: GameUnit) -> GameUnit:
	if unit == null or unit.get_attached_heroes().is_empty():
		return unit
	var k := int(rules_core().rules_holder(AiEv.rules_view(unit), AiActRecorder.rules_epoch))
	return unit if k == 0 else unit.get_attached_heroes().filter(func(h) -> bool: return h is GameUnit)[k - 1]


## Who pays each price in `costs` for a cast of `caster` as the table stands, the core's answer (`NmlCore.cast_payers`: its own
## tokens, then the Spell Accumulators): price -> [{unit, tokens}] in spend order, the caster first; [] = they hold too few.
static func cast_payers(sc: SoloController, caster: GameUnit, costs: Array) -> Dictionary:
	var out := {}
	var h := capture_sc(sc)
	for cost: int in costs:
		var rows: Array = sc._core_node_ready().cast_payers(h, caster.unit_id, cost) if h != 0 else []
		out[cost] = rows.map(func(r: Array) -> Dictionary: return {"unit": sc.army_manager.get_game_unit_by_id(str(r[0])), "tokens": int(r[1])})
	if h != 0:
		sc._core_node_ready().release(h)
	return out


## What `rows` of `cast_payers` leave each payer: instance id -> tokens (`SoloController._aura_casters`' `priced`).
static func left_after(rows: Array) -> Dictionary:
	var left := {}
	for r: Dictionary in rows:
		left[(r["unit"] as GameUnit).get_instance_id()] = (r["unit"] as GameUnit).casts_current - int(r["tokens"])
	return left


## NML-936 (GF/AoF v3.5.3) — the Shaken `Spell Accumulator` batteries of `slot` whose tokens cannot
## feed friendly casters ("Friendly casters may only use this rule if this unit isn't Shaken").
## `NmlCore.shaken_spell_lenders` answers both the units and the rule decision; this maps the keys
## back to the table's GameUnits and nothing else. [{unit, rule}], table order.
static func shaken_spell_lenders(sc: SoloController, slot: int) -> Array:
	var out: Array = []
	if sc == null or sc.army_manager == null:
		return out
	var core: Object = sc._core_node_ready()
	if core == null:
		return out
	var h := capture_sc(sc)
	if h == 0:
		return out
	var keys := PackedStringArray(core.shaken_spell_lenders(h, slot))
	core.release(h)
	for key in keys:
		var u: GameUnit = sc.army_manager.get_game_unit_by_id(str(key))
		if u != null:
			out.append({"unit": u, "rule": "Spell Accumulator"})
	return out


## Extended Buff Range (Human Defense Force / Human Empire 3.6.1 army books): the friendly units `caster`'s unit relays the
## rule to, the rules core's answer (`NmlCore.ebr_relayed`): both ends carry it, the relay has its Hero (in the unit; in the
## skirmish books any carrier within 6" of the casting Hero relays), and the closest-base gap is within the target's 24" (GF/AoF Advanced Rulebook v3.6.0
## p.5 Measuring Distances). Maps the keys back to the table's GameUnits, decides nothing. Table order.
static func ebr_relayed(sc: SoloController, caster: GameUnit) -> Array:
	var out: Array = []
	if sc == null or sc.army_manager == null or caster == null:
		return out
	var core: Object = sc._core_node_ready()
	if core == null:
		return out
	var h := capture_sc(sc)
	if h == 0:
		return out
	var keys := PackedStringArray(core.ebr_relayed(h, caster.unit_id))
	core.release(h)
	for key in keys:
		var u: GameUnit = sc.army_manager.get_game_unit_by_id(str(key))
		if u != null:
			out.append(u)
	return out


## P4.D-43c: a local hotseat Automatic table (two human sides, no AI seat, no peer). It always resolves through the core,
## like a solo or an agreed online room (its NML_ONE_CORE_HOTSEAT switch is retired: with it off nobody could shoot).
## Manual rooms never enter the core door.
static func hotseat_room(main) -> bool:
	return main._solo_hotseat_automatic()


## The engine resolves at this table: an AI seat, an agreed Automatic online room, or (P4.D-43c) a
## local hotseat Automatic table. Manual rooms: false.
static func applies(main) -> bool:
	return not main.solo_ai_slots.is_empty() or main._online_turn_room() or hotseat_room(main)


## P4.0-6: the per-choice switch. A choice id's prefix (`takedown_model:<shooter>:<target>`) names its
## switch: ON only for `NML_ONE_CORE_CHOICE_<PREFIX>` = "1"/"on", so the core's automatic pick resolves exactly as before
## unless it is turned on. P4.D-27: the kinds in CHOICE_DEFAULT_ON start ON instead - `NML_ONE_CORE_CHOICE_WOUND_ALLOC=0`
## (or "off") is the way back until the switch and the #172 guard are deleted. Tests set the entry per kind. CC-14a / one-core-cast K1:
## `interference` (a foe's token spend against an AI cast, `interference:<seq>:<caster>:<slot>`) starts ON with the cast door.
const CHOICE_KINDS := ["takedown_model", "wound_alloc", "interference", "strike_back", "reanimation", "parry_pick"]
const CHOICE_DEFAULT_ON := ["feat", "takedown_model", "wound_alloc", "strike_back", "versatile_mode", "versatile_defense", "spot_markers", "tag_target",
	"blast_split", "push", "push_to", "push_replace", "post_melee", "mind_control", "interference", "reanimation", "hero_morale", "reckless_piercing",
	"parry_pick"]
static var _choice_on: Dictionary = {}
static var dangerous_core_runs := 0
static var wound_morale_core_runs := 0
## one-core-beats DOOR-1b: Surprise Attack bursts the core resolved outside an activation (`run_surprise`).
static var surprise_core_runs := 0


static func choice_enabled(id: String) -> bool:
	var kind := id.get_slice(":", 0)
	if not _choice_on.has(kind):
		var raw := OS.get_environment("NML_ONE_CORE_CHOICE_%s" % kind.to_upper()).to_lower()
		_choice_on[kind] = (raw != "0" and raw != "off") if CHOICE_DEFAULT_ON.has(kind) else (raw == "1" or raw == "on")
	return bool(_choice_on[kind])


static func any_choice_enabled() -> bool:
	for kind in CHOICE_KINDS:
		if choice_enabled(str(kind)):
			return true
	return false


## The volley the core resolves exactly as the table does: `CoreSlice` takes the unit (today: no unit rule, no attachment,
## no weapon rule, an OPR profile - the slice's groups widen it).
static func is_plain(gu: GameUnit) -> bool:
	return CoreSlice.takes(gu)


## P4.D-13b: the TARGET half of `is_plain`. The core takes a target's profile from unit_properties
## (`BattleSim._unit_profile`), so a target needs no OPR profile: a loaded save from before the profile was saved is shot
## like any other unit. What it needs is a statline the core can hand a save to.
static func is_plain_target(gu: GameUnit) -> bool:
	return has_statline(gu) and CoreSlice.takes(gu, true)


## C-19: `is_plain` / `is_plain_target` for the HUMAN door (a human unit's lifecycle, move path and shot): the slice the human
## door reads (`CoreSlice.human_path`, H-30: the live deny slice, the AI door's own). The AI door asks the two above.
static func is_plain_human(gu: GameUnit) -> bool:
	return CoreSlice.takes_human(gu)


static func is_plain_target_human(gu: GameUnit) -> bool:
	return has_statline(gu) and CoreSlice.takes_human(gu, true)


## Quality and defense both in 2..6 (the rules' range). A hand-written foreign save may carry none: get_quality() and
## get_defense() then answer 0, and there is nothing to hand the core.
static func has_statline(gu: GameUnit) -> bool:
	return rules_core().has_statline(gu.get_quality(), gu.get_defense())


## P4.D-13c: a unit with no statline cannot be shot at a core table. True = the shot must not happen; ONE battle-log line
## says why. Manual rooms can still make a free dice roll.
static func refuses_statlineless(main, attacker: GameUnit, target: GameUnit) -> bool:
	if not applies(main) or has_statline(target):
		return false
	main._log_rule_event(BattleLog.Category.COMBAT, "%s cannot shoot %s: it has no Quality or Defense (a hand-written save), so it is not a valid target" % [
		attacker.get_name(), target.get_name()], main._solo_is_ai_unit(attacker))
	return true


## A start is the player's to make now. Asked at the press and once more after the wait for the host.
static func can_begin(main, gu: GameUnit) -> bool:
	return is_lifecycle_unit(main, gu) and not gu.is_activated and not session_open(gu.unit_id)


## (1) A human unit of this table's player while the game is PLAYING: it gets the explicit activation (O14 (1b)).
static func is_lifecycle_unit(main, gu: GameUnit) -> bool:
	return gu != null and applies(main) and not main._solo_is_ai_unit(gu) and main._solo_i_own_unit(gu) \
		and main.opr_army_manager.game_phase == OPRArmyManager.GamePhase.PLAYING


## (2) A lifecycle unit whose shot, End and digest resolve in the core. PLAN_FIRST_DELETION step 21: a Hit & Run bearer is taken - its
## intent says `no_step` (step 20), so the core takes no step and keeps the round's use open for the player's drag (fab_a6_test).
## A Crossing Attack carrier is one too: the core rolls the mandatory attack from the trails the session holds (the table never
## rolled it for a player's unit).
static func is_core_unit(main, gu: GameUnit) -> bool:
	return is_lifecycle_unit(main, gu) and is_plain_human(gu)


## (3) Equal to (2) for now; step 82 widens it by movement rule.
static func on_move_path(main, gu: GameUnit) -> bool:
	return is_core_unit(main, gu)


## The core that holds the sessions' handles.
static var _board_core: Object = null

## Before Start all the range rings and drag limits in a frame can read the same board.
static var _ring_board := {}


static func _release_ring_board() -> void:
	if not _ring_board.is_empty():
		_ring_board.core.release(_ring_board.handle)
		_ring_board = {}


static func _ring_capture(main) -> int:
	var frame := Engine.get_process_frames()
	if not _ring_board.is_empty() and _ring_board.frame == frame and _ring_board.main_id == main.get_instance_id():
		return _ring_board.handle
	_release_ring_board()
	var h := capture(main)
	if h != 0:
		_ring_board = {"frame": frame, "main_id": main.get_instance_id(), "core": _board_core, "handle": h}
		var tree: SceneTree = main.get_tree()
		if not tree.process_frame.is_connected(_release_ring_board):
			tree.process_frame.connect(_release_ring_board, CONNECT_ONE_SHOT)
	return h


static var capture_calls := 0   # test seam: display reads must add none

## A core handle for the board as it stands (BattleSim.capture, plain form, gate reads); 0 on failure. `ai`: the AI activation's board, whose table once-records
## the landing compares against later (`land_late_once_records`); with `at_start`, the last way walked is then that unit's own. The first
## capture of a game sends the game header, exactly as the AI's `_core_plan` does (one header per game, shared with it),
## so every step runs at the game's rules epoch, not at epoch 0.
static func capture(main, ai := false, at_start: GameUnit = null, viewer := -1, replay := {}) -> int:
	capture_calls += 1
	var sc: SoloController = main.solo_controller
	if sc == null:
		return 0
	var core: Object = sc._core_node_ready()
	_board_core = core
	if core != null:   # EPOCH_130_SPEED_FEAT_FAMILY: a person's seat gets no endgame Speed Feat auto-spend on the step doors
		core.set_human_seats(_human_sides(main))
	var stamp := Callable()
	var stamped := {}
	var start := {}
	if at_start != null:
		var block := _ai_block(sc, at_start) if ai else {}
		start = _start_spots(main, at_start, ai) if block.is_empty() else block.starts
		stamp = func(plain: Dictionary) -> void:
			_put_on(plain, at_start, start)
			if not block.is_empty() and plain.units.has(at_start.unit_id):
				var row: Dictionary = plain.units[at_start.unit_id]
				row.facing = block.before.facing
				row.anchor = BattleSim._plain_vec3(block.before.anchor)
			if not replay.is_empty():
				_refresh_figures(plain, replay.form)
			stamped["form"] = plain
	var h := _capture_standing_on(sc, start if not replay.is_empty() or has_instinctive(at_start) else {}, stamp, viewer)
	if ai and h != 0:   # the AI activation's own board (main's activation start): the shadow's capture of the same moment must not replace it
		_once_seen = {"core_id": core.get_instance_id(), "h": h, "mods": _once_sigs(main) if replay.is_empty() else replay.mods,
			"figures": _living_figures(main), "form": stamped.get("form", last_plain)}
	return h


## The walk replays from the original form, including tokens and one-use speed already spent on the table.
## Only the compact model slots, their places and sight come from the table with the walker back at the start.
static func _refresh_figures(plain: Dictionary, original: Dictionary) -> void:
	var live := plain.duplicate()
	plain.clear()
	plain.merge(original)
	for key in ["units", "unit_order", "los_pairs"]:
		if live.has(key):
			plain[key] = live[key]
	for id in plain.units:
		if not original.units.has(id):
			continue
		var figures: Dictionary = plain.units[id]
		var row: Dictionary = original.units[id].duplicate()
		for key in ["positions", "alive", "wounds", "radii", "base_turns", "kits", "model_numbers", "speed_debuff",
				"cmd_bearer", "cmd_musician", "caster_bearer", "carried_rules", "dormant_models", "dormant_wounds",
				"anchor", "facing", "frontage", "charge_probe_r", "los", "in_cover"]:
			if figures.has(key):
				row[key] = figures[key]
			else:
				row.erase(key)
		plain.units[id] = row


## Slots count living figures in order. A drag leaves the slots and wounds alone.
static func _living_figures(main) -> Dictionary:
	var figures := {}
	for gu: GameUnit in main.opr_army_manager.game_units.values():
		var row := PackedInt64Array()
		for m: ModelInstance in gu.get_alive_models():
			row.append(m.get_instance_id())
			row.append(m.wounds_current)
		figures[gu.unit_id] = row
	return figures


## The seats people play (every army seat the AI does not hold, `main._solo_is_ai_unit`), for table checks.
static func human_seats(main) -> Array:
	var seats := {}
	for gu in main.opr_army_manager.game_units.values():
		var pid := int((gu as GameUnit).unit_properties.get("player_id", 0))
		if not seats.has(pid) and not main._solo_is_ai_unit(gu):
			seats[pid] = true
	return seats.keys()


static func _side_of(main, slot: int) -> int:
	return int(main.side_for_slot(slot)) if main != null and main.has_method("side_for_slot") else slot


static func _human_sides(main) -> Array:
	var sides := {}
	for seat in human_seats(main): sides[_side_of(main, int(seat))] = true
	return sides.keys()


## The core's Speed Feat spend door (`NmlCore.speed_feat_spend`) for `gu` on the board as it stands: the unit's one feat while
## it can still spend it (`{"open": true, "name", "advance_mod", "rush_mod"}`), `{"open": false}` (with name and reason
## if the unit has already activated with an unused feat), or {} without a core.
## `h`: the caller's open board (it frees it), 0 = capture one here.
static func speed_feat_spend(sc: SoloController, gu: GameUnit, h := 0) -> Dictionary:
	if sc == null or gu == null:
		return {}
	var own := h == 0
	if own:
		h = capture_sc(sc)
	if h == 0:
		return {}
	var core: Object = sc._core_node_ready()
	var d: Dictionary = core.speed_feat_spend(h, gu.unit_id)
	if own:
		core.release(h)
	return d if bool(d.get("ok", false)) else {}


## The AI activation's working bands (`NmlCore.activation_bands`) of `unit` against `target` on the open board `h`: the inches
## its Bounding roll gave, the Speed Feat it spends (`feat`: the spend door's answer, {} = none) and the Versatile Reach charge
## inches its pick took go in; the core adds every band rule, the target's Rapid Charge Mark and Melee Shrouding. `{"ok": true,
## "advance", "rush", "reach" (charge band without the Mark), "rapid_mark_in", "charge", "charge_band", "shroud"}`, else ok false.
## Pass null before selecting a target. Only a selected target can supply a mark or shrouding.
## On move_board(sc, unit), gather_advance and gather_rush include that unit's board verdict before activation choices.
static func activation_bands(sc: SoloController, h: int, unit: GameUnit, target: GameUnit, bounding_in: Variant, feat: Dictionary,
		vr_charge_in := 0.0) -> Dictionary:
	if h == 0:
		return {"ok": false, "reason": "the core could not read the board"}
	if target != null and target.unit_id.is_empty():
		return {"ok": false, "reason": "unknown unit"}
	var target_id := target.unit_id if target != null else ""
	return sc._core_node_ready().activation_bands(h, unit.unit_id, target_id, bounding_in, float(feat.get("advance_mod", 0.0)),
		float(feat.get("rush_mod", 0.0)), vr_charge_in, AiActRecorder.rules_epoch)


## `capture` from the controller alone (its army manager is main's `opr_army_manager`): the move door's board (B1).
## `stamp` may edit the plain form before the core reads it. 0 without a core or when the header is refused.
## All of it, the places the reach board is kept for too, is read with every piece in its resting place (`at_rest`).
static func capture_sc(sc: SoloController, stamp := Callable(), viewer := -1, gather: GameUnit = null) -> int:
	return at_rest(sc, _capture_board.bind(sc, stamp, viewer, gather))


## `ObjectManager.read_at_rest` of `sc`'s table.
static func at_rest(sc: SoloController, read: Callable) -> Variant:
	var hands: Variant = sc.army_manager.object_manager if sc != null and sc.army_manager != null else null
	return hands.read_at_rest(read) if is_instance_valid(hands) and hands.has_method("read_at_rest") else read.call()


static func _capture_board(sc: SoloController, stamp: Callable, viewer: int, gather: GameUnit) -> int:
	var core: Object = sc._core_node_ready()
	if core == null or sc.army_manager == null:
		return 0
	var round_no: int = sc.army_manager.current_round
	var state := BattleSim.capture(sc.army_manager, sc.objectives_provider, sc.objective_owner_of, round_no,
		maxi(sc.game_rounds, round_no), unit_in_cover.bind(sc), sc._has_los, sc.terrain_type_at,
		int(sc.ai_slot) if viewer < 0 else viewer, sc.los_env_key(), bool(sc._coop().get("coop", false)), sc._coop().get("ai_slots", []))
	if not sc._core_header_done:
		var head := AiActRecorder._header_line(state, sc.terrain_type_at)
		if head["terrain"] == null:
			head["terrain"] = _controller_terrain(sc)
		if not bool(core.set_game_header(head)):
			return 0
		sc._core_header_done = true
		sc._core_header_by_planner = false   # sent before the planner's knobs: `_core_plan` re-sends its own once
		sc._core_terrain_sig = hash(head["terrain"])
		sc._core_statics_builds = int(core.statics_builds())   # the header's build is #1, as in _core_plan
	else:
		var tline: Variant = AiActRecorder._terrain_line(sc.terrain_type_at)
		if tline != null:
			sc._core_refresh_terrain()
		else:
			var syn := _controller_terrain(sc)
			var sig := hash(syn)
			if sig != sc._core_terrain_sig and bool(core.set_terrain(syn)):
				sc._core_terrain_sig = sig
		SoloController.core_join_units(core, state)
	var plain := BattleSim.state_to_plain(state, true, gather, sc.movement_range)
	AiActRecorder._stamp_gate_reads(state, plain)
	_stamp_spent_ignore_feats(state, plain)
	_stamp_step_ledger(state, plain, sc)
	if stamp.is_valid():
		stamp.call(plain)
	var h := fill_casters(core, plain, state, 0)
	if h != 0 and not stamp.is_valid():   # a stamp may have put a unit back on its start
		_reach_adopt(sc, core, h)
		last_plain = plain
	return h


static func _has_ai_start(core: Object, h: int) -> bool:
	return h != 0 and h == _once_seen.get("h", 0) and core.get_instance_id() == _once_seen.core_id


## A core can give a released number to any capture, including the temporary board for a caster pick.
static func capture_plain(core: Object, plain: Dictionary) -> int:
	var h := int(core.capture_plain(plain))
	if _has_ai_start(core, h):
		_once_seen = {}
	return h


## Fills the Caster Group bearer into `plain` for every eligible unit that stores none, so the core reads the caster the
## card shows: the open activation's caster, slot 0 for a locked old row without a number, else the core's ranked default
## on the board as it is (`NmlCore.caster_group_default`). Nothing is stored on the unit. `h` = an open handle on `plain`
## or 0; returns the handle the caller keeps (a new capture when the fill changed `plain`; 0 on failure).
## No eligible unit that needs a fill: nothing is copied, no profile is built and `keep` false (`fill_casters_in_plain`,
## the planner keeps no handle) returns 0 without calling the core. A missing profile is filled with the expression
## `state_to_plain(state, true)` uses (the header's `BattleSim._unit_profile` with `special_rules` overlaid by
## `AuraPicks.live_rules`, the same reading the planner's `prof` block stamps), so a filled and an unfilled board carry
## the same profile.
static func fill_casters(core: Object, plain: Dictionary, state: Dictionary, h: int, keep := true) -> int:
	var pending: Array = []
	var writes: Dictionary = {}
	var slots: Dictionary = {}
	var units: Dictionary = plain.get("units", {})
	var state_units: Dictionary = state.get("units", {})
	for uid in state_units:
		var su: Dictionary = state_units[uid]
		var gu: Variant = su.get("unit")
		if not (gu is GameUnit) or not (gu as GameUnit).caster_group_eligible() or not units.has(uid):
			continue
		var u := gu as GameUnit
		var row: Dictionary = units[uid]
		if row.has("caster_bearer") and int(row["caster_bearer"]) >= 0:
			slots[uid] = int(row["caster_bearer"])
			continue
		if u.caster_group_committed():
			slots[uid] = 0
			writes[uid] = 0
			continue
		pending.append(uid)
	if pending.is_empty() and writes.is_empty():
		return (capture_plain(core, plain) if keep else 0) if h == 0 else h
	var cap_units := {}
	for uid in units:
		var row: Dictionary = (units[uid] as Dictionary).duplicate(false)
		if not row.has("profile"):
			var su: Dictionary = state_units.get(uid, {})
			if su.get("unit") is GameUnit:
				var pu := su["unit"] as GameUnit
				row["profile"] = BattleSim._unit_profile(pu).merged({"special_rules": AuraPicks.live_rules(pu, pu.get_special_rules())}, true)
		cap_units[uid] = row
	for uid in writes:
		(cap_units[uid] as Dictionary)["caster_bearer"] = int(writes[uid])
	var cap_plain := plain.duplicate(false)
	cap_plain["units"] = cap_units
	if h == 0:
		h = capture_plain(core, cap_plain)
		if h == 0:
			for uid in slots:
				(units[uid] as Dictionary)["caster_bearer"] = int(cap_units[uid]["caster_bearer"])
			return 0
	var changed := false
	for uid in pending:
		var slot := int(core.caster_group_default(h, uid))
		if slot >= 0:
			(cap_units[uid] as Dictionary)["caster_bearer"] = slot
			slots[uid] = slot
			changed = true
	if changed:
		core.release(h)
		h = capture_plain(core, cap_plain)
	for uid in slots:
		(units[uid] as Dictionary)["caster_bearer"] = int(cap_units[uid]["caster_bearer"])
	return h


## `fill_casters` for a plain form sent to the core without a handle of its own (`_core_plan`): the caller keeps none.
static func fill_casters_in_plain(core: Object, plain: Dictionary, state: Dictionary) -> void:
	var h := fill_casters(core, plain, state, 0, false)
	if h != 0:
		core.release(h)


## The form the core took its last board in, unit profiles included (`plain_of` leaves them out): what another table needs to
## take the same board (`AttackRecord.begin`).
static var last_plain: Dictionary = {}


## C-10: the table's round stamps and latches `_ledger_of` does not carry, the table property each is read from (the State name where
## it differs). `_ledger_of` is a recorded corpus format and the AI search's input, so it stays byte-identical; the door's capture sends
## these under each unit's `step_ledger` and Second Wind's army cap of the round under `second_wind`, for THIS capture only.
const STEP_STAMPS := {"reckless_rolled_round": "reckless_rolled_round", "reckless_ap_round": "reckless_ap_round",
	"reckless_backfire_round": "reckless_backfire_round", "retreating_strike_round": "retreating_strike_round",
	"mind_control_moved_round": "mind_control_moved_round", "growth_strike_round": "regenerative_strength_round",
	"piercing_spot_round": "piercing_spot_round", "act_moved_round": "act_moved_round"}


## The step ledger of one unit: the stamps above (absent = never stamped), the latched Versatile pick as the round and the int mode the
## core keeps (1 = +1 to hit, 2 = AP(+1)). {} for a unit with none.
static func step_ledger_of(gu: GameUnit) -> Dictionary:
	var out := {}
	for key in STEP_STAMPS:
		if int(gu.unit_properties.get(STEP_STAMPS[key], -1)) != -1:
			out[key] = int(gu.unit_properties[STEP_STAMPS[key]])
	var pick: Dictionary = gu.unit_properties.get("versatile_pick", {})
	if int(gu.unit_properties.get("versatile_pick_round", -1)) != -1 and (int(pick.get("ap", 0)) > 0 or int(pick.get("hit_mod", 0)) > 0):
		out["versatile_pick_round"] = int(gu.unit_properties["versatile_pick_round"])
		out["versatile_pick_mode"] = 2 if int(pick.get("ap", 0)) > 0 else 1
	return out


static func second_wind_plain(state: Dictionary, sc: SoloController) -> Dictionary:
	var round_no := sc._second_wind_round_no()
	var computer := int(sc.ai_slot)
	var rules := sc.army_manager.rule_state
	var by_player := {computer: SoloController.second_wind_uses(rules, round_no, computer, computer)}
	for key in state["units"]:
		var su: Dictionary = state["units"][key]
		var owner := int(su.get("owner", su["player"]))
		if not by_player.has(owner):
			by_player[owner] = SoloController.second_wind_uses(rules, round_no, owner, computer)
	return {"round": round_no, "uses": by_player[computer], "by_player": by_player}


static func _stamp_step_ledger(state: Dictionary, plain: Dictionary, sc: SoloController) -> void:
	for key in state["units"]:
		var sl := step_ledger_of((state["units"][key] as Dictionary)["unit"])
		if not sl.is_empty() and plain["units"].has(str(key)):
			plain["units"][str(key)]["step_ledger"] = sl
	plain["second_wind"] = second_wind_plain(state, sc)


## P4.D-38a: the once-per-game ignore feat (the Protection Feat family) a table roll spent closes the core's latch: its name
## joins the unit's `feats_used` in THIS capture (the recorder's ledger, a recorded corpus format, is not touched).
static func _stamp_spent_ignore_feats(state: Dictionary, plain: Dictionary) -> void:
	for key in state["units"]:
		var u: GameUnit = (state["units"][key] as Dictionary)["unit"]
		var spent: Array = ignore_feats_of(u).filter(func(n: String) -> bool: return bool(u.unit_properties.get(_ignore_flag(n), false)))
		if not spent.is_empty():
			var ledger: Dictionary = plain["units"][str(key)]["ledger"]
			ledger["feats_used"] = (ledger.get("feats_used", []) as Array) + spent


## The once-per-game ignore rules `gu` carries (Regeneration-primitive entries with `uses_per_game`) and the flag that closes one
## (main.gd `_solo_ignore_feat_flag`).
static func ignore_feats_of(gu: GameUnit) -> Array:
	var out: Array = []
	for e in RulesRegistry.unit_rules_of_primitive(gu, "Regeneration"):
		if int(((e as Dictionary).get("params", {}) as Dictionary).get("uses_per_game", 0)) > 0:
			out.append(str((e as Dictionary)["name"]))
	return out


## P4.D-38a follow-up: the once-per-game SHOT feats `gu` carries, the two families main.gd `_solo_spend_shot_feats` spends (a Shot
## Modifier or Piercing Assault entry with `uses_per_game`), and the flag that closes one (`SoloController.shot_feat_flag`).
static func shot_feats_of(gu: GameUnit) -> Array:
	var out: Array = []
	for primitive in ["Shot Modifier", "Piercing Assault"]:
		for e in RulesRegistry.unit_rules_of_primitive(gu, primitive):
			if int(((e as Dictionary).get("params", {}) as Dictionary).get("uses_per_game", 0)) > 0:
				out.append(str((e as Dictionary)["name"]))
	return out


## The once-per-game Takedown bonus attacks `gu` carries (Takedown-primitive entries with `uses_per_game`), by their raw names.
static func takedown_feats_of(gu: GameUnit) -> Array:
	var out: Array = []
	for e in RulesRegistry.unit_rules_of_primitive(gu, "Takedown"):
		if int(((e as Dictionary).get("params", {}) as Dictionary).get("uses_per_game", 0)) > 0:
			out.append(str((e as Dictionary)["name"]))
	return out


static func _ignore_flag(rule_name: String) -> String:
	return "ignore_feat_used_%s" % rule_name.to_snake_case()


## Calls per activation before the driver gives up (a plain volley asks three to four times).
const MAX_STEPS := 64

## The movement selector's values and the metre-inch factor, mirrored from ObjectManager (MovementCap, METERS_TO_INCHES)
## on purpose: naming the ObjectManager class here made every `-s` tool that reaches this file (arena_match,
## core_dormant_check) compile object_manager.gd and its scene-side chain before the autoloads exist, which died with
## "Identifier not found: GraphicsSettings". test/one_core/core_activation_object_manager_parity_test.gd pins the match.
const CAP_OFF := 0
const CAP_ADVANCE := 1
const CAP_RUSH := 2
const CAP_CHARGE := 3
const METERS_TO_INCHES := 39.3701
## The core's trail tolerance in inches (`STANDS_IN` in `mv/step.rs`): a shorter trail stands, and joins/limits read equal within it.
const TRAIL_TOLERANCE_IN := 0.01


## Offer the core a way to ask each human owner. Only the core knows which rules apply.
static func feat_probes(main, unit: GameUnit, transcript: Array) -> Array:
	if AiActRecorder.rules_epoch < 199 or not choice_enabled("feat") \
			or (main.solo_ai_slots.is_empty() and not main._solo_engine_automatic()):
		return []
	var ids := {}
	var ask := func(key, attack: String, rules: Array) -> void:
		var owner = main.opr_army_manager.game_units.get(key)
		if owner is GameUnit and not main._solo_is_ai_unit(owner):
			for candidate in [key, main._solo_combat_unit(owner).unit_id]:
				for kind in rules:
					ids["feat:%s:%s:%s" % [kind, attack, candidate]] = true
	for e in transcript:
		match str(e.get("t", "")):
			"cast":
				ask.call(e.get("caster", unit.unit_id), "backlash%d" % int(e.get("seq", 0)), ["protection"])
				for key in main.opr_army_manager.game_units:
					ask.call(key, "cast%d" % int(e.get("seq", 0)), ["protection"])
			"intent":
				for key in main.opr_army_manager.game_units:
					for atk in ["breath", "storm", "surprise", "self_destruct", "hazardous", "dangerous", "shoot", "melee", "retaliate", "deathstrike", "crossing_attack", "crossing_strike", "retreating_strike"]:
						ask.call(key, atk, ["protection"])
				if e.has("charge"):
					var charged = main.opr_army_manager.game_units.get(str(e.charge))
					for key in [unit.unit_id, rules_holder(charged).unit_id if charged is GameUnit else e.charge]:
						ask.call(key, "melee", ["precision", "piercing", "takedown_strike"])
				elif e.has("shoot"):
					ask.call(unit.unit_id, "shoot", ["precision", "piercing", "takedown_shot"])
	for e in transcript:
		if e.get("t") == "choice":
			ids.erase(e.get("id"))
	return ids.keys()


## P4.0-6: the choices the step API may open for this activation, as their stable ids ([] = none). Only a choice whose
## switch is ON is built. The shot's Takedown pick is probed for every Takedown shooter: the core's `takedown_choice`
## decides whether 2+ options exist (host models, joined Heroes, the rules epoch) and an empty probe asks nothing where
## it does not. P4.D-23: the wound allocation of the volley's one group (`wound_alloc:<shooter>:<target>:0`; split
## groups join it with their own index) is probed unseen - the core opens it only where a group's landing has a real
## choice, and a probe nothing reached asks nothing. An empty answer means "no probe", i.e. the automatic pick.
static func pending_choices(main, unit: GameUnit, transcript: Array, h := 0) -> Array:
	var ids: Array = interference_probes(transcript) + surprise_alloc_probes(main, unit, transcript) \
		+ cast_wound_probes(main, transcript) + effect_wound_probes(main, unit, transcript) \
		+ dangerous_wound_probes(main, unit, transcript) + reanimation_probes(main, unit, transcript) \
		+ tag_target_probes(main, unit, transcript, h) \
		+ mind_control_probes(main, unit, transcript) + feat_probes(main, unit, transcript)
	if not any_choice_enabled():
		return ids
	for i in range(transcript.size() - 1, -1, -1):
		var e: Dictionary = transcript[i]
		if str(e.get("t", "")) == "choice" and str(e.get("option", "")) != "auto":
			return ids   # already asked in this transcript: never a second probe
		if str(e.get("t", "")) != "intent":
			continue
		# Split fire: every target is asked what a single one is, under the core's group number (the targets' order in the split).
		var aims: Array = e.get("split", []).reduce(func(seen: Array, shot: Dictionary) -> Array: return seen if shot.target in seen else seen + [shot.target], [])
		for g in aims.size():
			ids += pending_choices(main, unit, transcript + [{"t": "intent", "shoot": aims[g], "group": g}], h).filter(func(id: String) -> bool: return id not in ids)
		if not aims.is_empty():
			return ids
		if choice_enabled("versatile_defense"):
			# One probe per target, including the charger on a strike back.
			var targets := [e.charge, unit.unit_id] if e.has("charge") else [e.get("shoot", "")]
			for key in targets:
				var defender = main.opr_army_manager.game_units.get(key)
				if defender is GameUnit and not main._solo_is_ai_unit(defender):
					ids.append("versatile_defense:%s" % rules_holder(defender).unit_id)
		# Plan E-25: a charge at a human-owned defender probes its strike-back (`strike_back:<charger>:<defender>`): the core asks
		# where the table's `_solo_confirm_strike_back` would, the owner's answer follows; an AI defender always strikes back.
		var charged = main.opr_army_manager.game_units.get(str(e.get("charge", "")))
		if charged is GameUnit:
			var cg := rules_holder(charged as GameUnit)   # the squad fallen, the core asks under the Hero's id
			if choice_enabled("strike_back") and not main._solo_is_ai_unit(cg):
				ids.append("strike_back:%s:%s" % [unit.unit_id, cg.unit_id])
			if choice_enabled("wound_alloc"):
				if not main._solo_is_ai_unit(cg):
					for ph in ["impact", "strike", "retaliate", "deathstrike", "selfdestruct"]:
						ids.append("wound_alloc:%s:%s:melee:%s" % [unit.unit_id, cg.unit_id, ph])
					for ph in ["retaliate", "deathstrike", "selfdestruct"] if rules_holder(unit) != unit else []:   # a lone Hero's own
						ids.append("wound_alloc:%s:%s:melee:%s" % [rules_holder(unit).unit_id, cg.unit_id, ph])
				if not main._solo_is_ai_unit(unit):
					for ph in ["counter", "back", "retaliate", "deathstrike", "selfdestruct"]:
						ids.append("wound_alloc:%s:%s:melee:%s" % [cg.unit_id, unit.unit_id, ph])
				ids += _blast_spill_probes(main, unit, cg) + _blast_spill_probes(main, cg, unit)
			if choice_enabled("takedown_model"):
				if not main._solo_is_ai_unit(unit) and _takedown_weapon(unit):
					ids.append("takedown_model:%s:%s:melee" % [unit.unit_id, cg.unit_id])
				if not main._solo_is_ai_unit(cg) and _takedown_weapon(cg):
					ids.append("takedown_model:%s:%s:melee" % [cg.unit_id, unit.unit_id])
			if choice_enabled("versatile_mode") and not main._solo_is_ai_unit(unit) \
					and _versatile_bearer(unit) != null:
				ids.append("versatile_mode:%s" % unit.unit_id)
			if choice_enabled("post_melee"):
				if not main._solo_is_ai_unit(unit):
					if _skip_post_melee != unit.unit_id:
						ids.append("post_melee:%s" % unit.unit_id)
					ids += ["post_melee:%s:step" % unit.unit_id, "post_melee:%s:target" % unit.unit_id]
				if not main._solo_is_ai_unit(cg):
					ids.append("post_melee:%s" % cg.unit_id)
					ids.append("post_melee:%s:step" % cg.unit_id)
					ids.append("post_melee:%s:target" % cg.unit_id)
			ids += _spot_marker_probes(main, unit, charged) + _spot_marker_probes(main, charged, unit)   # the charge and the strike-back
			return ids + _push_probes(main, unit)
		var target = main.opr_army_manager.game_units.get(str(e.get("shoot", "")))
		if not target is GameUnit:
			return ids
		if choice_enabled("takedown_model") and _takedown_weapon(unit, true):
			ids.append("takedown_model:%s:%s" % [unit.unit_id, (target as GameUnit).unit_id])
		if choice_enabled("wound_alloc"):
			ids.append("wound_alloc:%s:%s:%d" % [unit.unit_id, (target as GameUnit).unit_id, int(e.get("group", 0))])
			ids += _blast_spill_probes(main, unit, target)
		# Step 29c (D-29-R1): a human-owned skirmish target's owner places the even Blast split's remainder; the core asks
		# only where a remainder has a choice, so the probe is unseen like the wound allocation's.
		if choice_enabled("blast_split") and RulesRegistry.is_skirmish(target) and not main._solo_is_ai_unit(target):
			ids.append("blast_split:%s:%s" % [unit.unit_id, (target as GameUnit).unit_id])
		# Step 22b (OD-2: a player's pick is asked through the core): a human Versatile Attack shooter picks the mode (22a).
		if choice_enabled("versatile_mode") and not main._solo_is_ai_unit(unit) \
				and _versatile_bearer(unit) != null:
			ids.append("versatile_mode:%s" % unit.unit_id)
		return ids + _spot_marker_probes(main, unit, target) + _push_probes(main, unit)
	return ids


## A human attacker picks how many Precision and Piercing Spotter markers to remove from its target, and whether its Tag
## token goes (the core asks where the volley or the melee attack spends them; no answer takes them, as the AI does). Once only
## a joined Hero is left the core asks with the Hero's name, for its unit's markers too: both names are offered.
static func _spot_marker_probes(main, attacker: GameUnit, target: GameUnit) -> Array:
	var ids: Array = []
	if choice_enabled("spot_markers") and not main._solo_is_ai_unit(attacker):
		var struck := [target] + target.get_attached_heroes()
		for pool in [["piercing_spot_markers", ":ap"], ["spot_markers", ""], ["piercing_tag_markers", ":tag:ap"], ["tag_markers", ":tag"]]:
			if struck.any(func(u: GameUnit) -> bool: return int(u.unit_properties.get(pool[0], 0)) > 0):
				for by: GameUnit in [attacker] + attacker.get_attached_heroes():
					for at: GameUnit in struck:
						ids.append("spot_markers:%s:%s%s" % [by.unit_id, at.unit_id, pool[1]])
	return ids


## The owner's picks (`tag_target:<bearer>` and `tag_target:<bearer>:<rule>`) a human-owned activation is offered once an action is declared. The core names
## the ids from its own state; an AI unit keeps the core's automatic pick.
static func tag_target_probes(main, unit: GameUnit, transcript: Array, h: int) -> Array:
	if not choice_enabled("tag_target") or main._solo_is_ai_unit(unit) \
			or not transcript.any(func(e: Dictionary) -> bool: return str(e.get("t", "")) == "intent"):
		return []
	var held := transcript.map(func(e: Dictionary) -> String: return str(e.get("id", "")) if str(e.get("t", "")) == "choice" else "")
	return Array((main.solo_controller as SoloController)._core_node_ready().pick_ids(h, unit.unit_id)) \
		.filter(func(id: String) -> bool: return not held.has(id))


## D-PAR1: the wound allocation of the core's pre-attack beats: the Surprise Attack burst (`wound_alloc:<bearer>:<target>:surprise`),
## Breath Attack (`:breath`, keyed by the activating unit), Crossing Attack (`:crossing`) and Storm Attack (`:storm:<k>`, one per
## success of the bearer). The core picks each beat's target itself, so every ready bearer probes every living human-owned enemy,
## unseen like the volley's: the core asks only where a beat lands with a real choice (the table's #172 prompt asked there). An
## AI-owned target keeps the automatic pick; an id the transcript already answered is not probed again.
static func surprise_alloc_probes(main, unit: GameUnit, transcript: Array) -> Array:
	var ids: Array = []
	if not choice_enabled("wound_alloc"):
		return ids
	var held := transcript.map(func(e: Dictionary) -> String: return str(e.get("id", "")) if str(e.get("t", "")) == "choice" else "")
	var tails := {}   # bearer unit_id -> the id tails its beats may open
	for b in [unit] + unit.get_attached_heroes():
		var bu := b as GameUnit
		if bu == null or bu.get_alive_count() <= 0:
			continue
		var t: Array = tails.get(bu.unit_id, [])
		if main.solo_controller != null and main.solo_controller.surprise_attack_bearer_ready(bu):
			t.append("surprise")
		if bu.has_special_rule("Crossing Attack"):
			t.append("crossing")
		var storm_dice := 0
		for e in RulesRegistry.unit_rules_of_primitive(bu, "Storm Attack"):
			storm_dice += int(((e as Dictionary).get("params", {}) as Dictionary).get("dice", 3))
		for k in storm_dice:
			t.append("storm:%d" % k)
		tails[bu.unit_id] = t
		if RulesRegistry.unit_rule_active(bu, "Breath Attack") and not (tails.get(unit.unit_id, []) as Array).has("breath"):
			tails[unit.unit_id] = (tails.get(unit.unit_id, []) as Array) + ["breath"]
	var side := _side_of(main, int(unit.unit_properties.get("player_id", 0)))
	for u in main.opr_army_manager.game_units.values():
		var gu := u as GameUnit
		if SoloController.unit_gone(gu) or _side_of(main, int(gu.unit_properties.get("player_id", 0))) == side or main._solo_is_ai_unit(gu):
			continue
		for bid in tails:
			for tail in tails[bid]:
				var id := "wound_alloc:%s:%s:%s" % [bid, gu.unit_id, tail]
				if not held.has(id):
					ids.append(id)
	return ids


## CC-14a: the interference choices the transcript's OPEN casts may ask, probed unseen like the wound allocation: one
## `interference:<seq>:<caster>:<slot>` per pool slot that holds a token. An open cast whose pools hold none still needs ONE entry
## (the core's static check wants a choice for every open cast; nothing reaches it, the core says "no caster ... no interference"),
## so its first pool's id covers it. [] with the switch OFF (the core then refuses an open cast and the table keeps it). Pure.
static func interference_probes(transcript: Array) -> Array:
	var ids: Array = []
	if not choice_enabled("interference"):
		return ids
	for e in transcript:
		var c: Dictionary = e
		if str(c.get("t", "")) != "cast" or not bool(c.get("open", false)):
			continue
		var pools: Array = c.get("pools", [])
		var stem := "interference:%d:%s:" % [int(c["seq"]), str(c["caster"])]
		var from := ids.size()
		for p in pools:
			if ((p as Array)[1] as Array).any(func(pay: Variant) -> bool: return int((pay as Array)[1]) > 0):
				ids.append(stem + str(int((p as Array)[0])))
		if ids.size() == from:
			ids.append(stem + str(int((pools[0] as Array)[0]) if not pools.is_empty() else 0))
	return ids


## one-core-cast / D-PAR1: the wound-allocation choices the transcript's casts may open, probed unseen like the volley's:
## `wound_alloc:<caster>:<target>:cast:<seq>` (`sim.rs` `tray_spell_damage`) for each non-AI target (and each living non-AI
## unit of the target's side in skirmish systems, where Blast spreads hits). [] with the switch OFF or no casts.
static func cast_wound_probes(main, transcript: Array) -> Array:
	var ids: Array = []
	var want_alloc := choice_enabled("wound_alloc")
	if not want_alloc and not choice_enabled("takedown_model"):
		return ids
	var seen := {}
	for e in transcript:
		if str((e as Dictionary).get("t", "")) == "choice":
			seen[str((e as Dictionary).get("id", ""))] = true
	for e in transcript:
		var c: Dictionary = e
		if str(c.get("t", "")) != "cast":
			continue
		var ck := str(c.get("caster", ""))
		var caster = main.opr_army_manager.game_units.get(ck)
		var tail := ":cast:%d" % int(c.get("seq", 0))
		for tid in c.get("targets", []):
			var target = main.opr_army_manager.game_units.get(str(tid))
			if not target is GameUnit:
				continue
			var td_id := "takedown_model:%s:%s%s" % [ck, (target as GameUnit).unit_id, tail]
			if choice_enabled("takedown_model") and caster is GameUnit and not main._solo_is_ai_unit(caster) and not seen.has(td_id):
				seen[td_id] = true
				ids.append(td_id)
			if not want_alloc or main._solo_is_ai_unit(target):
				continue
			var id := "wound_alloc:%s:%s%s" % [ck, (target as GameUnit).unit_id, tail]
			if not seen.has(id):
				seen[id] = true
				ids.append(id)
			if RulesRegistry.is_skirmish(target):
				var side := _side_of(main, int((target as GameUnit).unit_properties.get("player_id", -1)))
				for u in main.opr_army_manager.game_units.values():
					var gu := u as GameUnit
					if gu != null and gu.get_alive_count() > 0 and side > 0 and _side_of(main, int(gu.unit_properties.get("player_id", -2))) == side \
							and not main._solo_is_ai_unit(gu):
						var sid := "wound_alloc:%s:%s%s" % [ck, gu.unit_id, tail]
						if not seen.has(sid):
							seen[sid] = true
							ids.append(sid)
	return ids


## A skirmish Blast spill also lands on the target's side: each human owner picks their own unit's casualties
## (`wound_alloc:<attacker>:<hit unit>:blast:<k>`, k counts the spills on that pair). A probe nothing reaches asks nothing.
const BLAST_SPILL_IDS := 8   # more spills on one unit than an attacker and its heroes carry Blast weapons


static func _blast_spill_probes(main, attacker: GameUnit, target: GameUnit) -> Array:
	var ids: Array = []
	if RulesRegistry.is_skirmish(target):
		var target_side := _side_of(main, int(target.unit_properties.get("player_id", -1)))
		for gu: GameUnit in main.opr_army_manager.game_units.values():
			if gu != target and not main._solo_is_ai_unit(gu) and target_side > 0 and _side_of(main, int(gu.unit_properties.get("player_id", -2))) == target_side:
				ids += range(BLAST_SPILL_IDS).map(func(k: int) -> String: return "wound_alloc:%s:%s:blast:%d" % [attacker.unit_id, gu.unit_id, k])
	return ids


## Dangerous terrain wound allocation (`wound_alloc:dangerous:<unit>:0`), probed unseen like the cast's: offered for every
## human-owned unit that is no regiment. The core opens it only where host + living joined heroes have a real choice.
static func dangerous_wound_probes(main, unit: GameUnit, transcript: Array) -> Array:
	if unit == null or not choice_enabled("wound_alloc") or main._solo_is_ai_unit(unit): return []
	if main.opr_army_manager != null and main.opr_army_manager.regiments.has(unit.unit_id): return []
	var id := "wound_alloc:dangerous:%s:0" % unit.unit_id
	return [] if transcript.any(func(e: Variant) -> bool: return str((e as Dictionary).get("id", "")) == id) else [id]


## Human allocation of a morale test's No Retreat self-wounds (`wound_alloc:morale:<unit>:0`), asked by the morale doors.
static func morale_wound_probes(main, unit: GameUnit) -> Array:
	if unit == null or not choice_enabled("wound_alloc") or main._solo_is_ai_unit(unit): return []
	if main.opr_army_manager != null and main.opr_army_manager.regiments.has(unit.unit_id): return []
	return ["wound_alloc:morale:%s:0" % unit.unit_id]


## Human hero-morale choice (`hero_morale:<unit>`) of the standalone morale doors while `hero_tests_morale` is undecided, probed
## unseen: the core opens it only where a living joined Hero or a Hero's morale aura can lend its Quality. In an activation and a
## Surprise Attack the core asks by itself (`ask_who_tests` answers).
static func hero_morale_probes(main, unit: GameUnit) -> Array:
	if not choice_enabled("hero_morale") or unit == null or main._solo_is_ai_unit(unit) or unit.unit_properties.has("hero_tests_morale") \
			or SoloController.unit_gone(unit):
		return []
	return ["hero_morale:%s" % unit.unit_id]


## The answer to a `hero_morale:` the core asked. The owner decides once per game: a stored choice is given again without a card.
## `auto` = nobody answered, so the core decides this test and the next one asks again.
static func ask_who_tests(main, who: GameUnit, id: String, options: Array) -> String:
	if not who.unit_properties.has("hero_tests_morale"):
		var table_no := _tables
		var option: String = await main._owner_choice(who, id, options, choice_purpose(id)) if choice_enabled(id) else ""
		if _tables != table_no or not options.has(option):
			return "auto"
		main._sync_unit_property(who, "hero_tests_morale", option == "hero")
	return "hero" if who.unit_properties["hero_tests_morale"] else "unit"


## one-core-effects: probe `wound_alloc:effect:<unit>:0` for human-owned effect transcripts (`[{"t": "begin"}, {"t": "effect"}]`).
static func effect_wound_probes(main, unit: GameUnit, transcript: Array) -> Array:
	if not choice_enabled("wound_alloc") or unit == null or main._solo_is_ai_unit(unit):
		return []
	if transcript.size() < 2 or str((transcript[1] as Dictionary).get("t", "")) != "effect":
		return []
	var id := "wound_alloc:effect:%s:0" % unit.unit_id
	for e in transcript:
		if str((e as Dictionary).get("t", "")) == "choice" and str((e as Dictionary).get("id", "")) == id:
			return []
	return [id]


## Supply the host book and all attached rule lines, including a fallen aura bearer.
## The core checks whether Start is needed before we capture a board or ask for a choice.
static func _carries_reanimation_chain(unit: GameUnit) -> bool:
	if unit == null:
		return false
	var system := RulesRegistry.system_of_unit(unit)
	var lines: Array = []
	for member in [unit] + unit.get_attached_heroes():
		if member is GameUnit:
			lines.append_array((member as GameUnit).get_special_rules())
	return rules_core().reanimation_start_candidate(lines, RulesRegistry.map_for(system).is_empty(),
		RulesRegistry.has_primitive(system, RulesRegistry.faction_of_unit(unit), "Reanimation"))


## Whether the activation start still owes a Reanimation roll this round (GF/AoF 3.6.1 p. 1 Activation: one activation
## per unit per round; p. 2 Reanimation): the rules core's answer (`NmlCore.reanimation_round_open`) over the unit's
## `reanimated_round` stamp and the army manager's round. A missing stamp is -1.
static func reanimation_round_open(reanimated_round: int, current_round: int) -> bool:
	return bool(rules_core().reanimation_round_open(reanimated_round, current_round))


## one-core-reanimation (2.3): probe `reanimation:<unit>` for a human-owned activation start.
static func reanimation_probes(main, unit: GameUnit, transcript: Array) -> Array:
	if not choice_enabled("reanimation") or unit == null or main._solo_is_ai_unit(unit):
		return []
	if transcript.size() < 2 or str((transcript[1] as Dictionary).get("t", "")) != "start":
		return []
	if not _carries_reanimation_chain(unit):
		return []
	var id := "reanimation:%s" % unit.unit_id
	for e in transcript:
		if str((e as Dictionary).get("t", "")) == "choice" and str((e as Dictionary).get("id", "")) == id:
			return []
	return [id]


## one-core-effects: resolve standalone effect hits (e.g. secret Trap hits) through `NmlCore.step_effect_hits`.
## Throws dice on the table tray (host tray for effect hit count, owning player for saves/regeneration), asks the
## human owner for `wound_alloc:effect:<unit>:0` via `_owner_choice` (local or remote peer with drop fallback),
## lands all casualties via `land_step`, and releases every core handle.
static func run_effect_hits(main, victim: GameUnit, opts := {}) -> int:
	if victim == null or main.opr_army_manager == null or main.solo_controller == null:
		return 0
	var h := capture(main)
	if h == 0:
		push_error("CoreActivation.run_effect_hits: capture failed for %s" % victim.get_name())
		return 0
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	var ai: bool = main._solo_is_ai_unit(victim)
	var name := str(opts.get("name", "Trap"))
	var args := opts.duplicate()
	args["rules_epoch"] = AiActRecorder.rules_epoch
	args["human_owner"] = not effect_wound_probes(main, victim, [{"t": "begin"}, {"t": "effect"}]).is_empty()
	if not ai and not main._solo_batch and choice_enabled("feat") and (not main.solo_ai_slots.is_empty() or main._solo_engine_automatic()):
		args["protection"] = ""
	var supplied: Array = []
	var choice := ""
	var printed := 0; var table_no := _tables
	var start_models := _start_models(main)
	var landed := {}
	var wounds_landed := 0
	var label: String = "AI (%s)" % victim.get_name() if ai else main._roller_label(victim)
	for _step in 16:
		if _tables != table_no: _say_cut(main, victim); break
		var r: Dictionary = core.step_effect_hits(h, victim.unit_id, args, supplied, choice)
		var lines: Array = r.get("lines", [])
		for i in range(printed, lines.size()):
			var ln: Dictionary = lines[i]
			main._log_rule_event(int(ln.get("category", BattleLog.Category.COMBAT)), str(ln.get("text", "")),
				ai, str(ln.get("detail", "")))
		printed = maxi(printed, lines.size())
		await land_step(main, victim, r.get("landings", []), start_models, landed)
		var step := str(r.get("step", ""))
		if step == "need_roll":
			var kind := str(r.get("kind", ""))
			var count := int(r.get("faces", 0))
			var target := int(r.get("target", 1))
			var faces: Variant
			if kind == "effect_hits":
				var dice := "2D3" if count == 2 else "D6+1"
				faces = await main._solo_tray_roll(count, target, label, "attack",
					"%s: %s hits on %s" % [name, dice, victim.get_name()], opts.get("source", "") == "trap")
			else:
				var purpose := ("Defense save vs %s" if kind == "defense" else "Regeneration vs %s") % name
				faces = await main._owner_roll(victim, count, target, kind, purpose, {"label": label, "what": purpose})
			if faces == null: continue   # a gone table: the loop's head says the cut line
			if faces.is_empty():
				main._log_rule_event(BattleLog.Category.COMBAT, "%s: %s roll cancelled — no wounds landed" % [name, victim.get_name()], ai)
				break
			supplied.append(faces)
			continue
		if step == "need_choice":
			var id := str(r.get("id", ""))
			var options: Array = r.get("options", [])
			var owner: GameUnit = main.opr_army_manager.game_units.get(r.get("owner", ""), victim)
			var opt: String = await main._owner_choice(owner, id, options, choice_purpose(id), int(r.get("wounds", 0)))
			if id.begins_with("feat:"):
				args["protection"] = opt if answer_fits(id, options, opt) else "keep"
				continue
			choice = opt if answer_fits(id, options, opt) else "auto"
			continue
		if step == "done":
			for d in r.get("delta", []):
				if main.opr_army_manager.game_units.has(d.unit):
					_land_feats(main, main.opr_army_manager.game_units[d.unit], d, {"Protection Feat": true})
					_land_growth(main, main.opr_army_manager.game_units[d.unit], d)
			if bool(r.get("spent_regen_grant", false)):
				main._solo_mark_regen_grant_used(victim)
				main._solo_mirror_spell_state()
			wounds_landed = int(r.get("wounds_landed", 0))
			if int(r.get("handle", 0)) != 0:
				core.release(int(r["handle"]))
			break
		push_error("CoreActivation.run_effect_hits: %s refused %s" % [victim.get_name(), r])
		break
	core.release(h)
	return wounds_landed


## The ranged pick needs a living bearer and a shooting profile. Keep the
## melee probe's existing weapon scan. The core filters ranged profiles.
## An unused unit-level Takedown feat (GF: Firefight "Takedown Shot", AoF: Skirmish "Takedown Strike") asks the same pick;
## the core's `takedown_choice` decides for which attack it holds, so the probe does not tell shooting from melee.
static func _takedown_weapon(unit: GameUnit, shooting := false) -> bool:
	for u in [unit] + unit.get_attached_heroes():
		if shooting and (u as GameUnit).is_destroyed():
			continue
		if takedown_feats_of(u).any(func(n: String) -> bool:
				if n == "Takedown Strike" and AiActRecorder.rules_epoch >= 199:
					return not AiEv.core.limited_spent(true, PackedStringArray(u.unit_properties.get("limited_used", [])), n)
				return not bool((u as GameUnit).unit_properties.get("takedown_bonus_used_%s" % n, false))):
			return true
		var src := (u as GameUnit).source_data as OPRApiClient.OPRUnit
		for w in src.weapons if src != null else []:
			for r in (w as OPRApiClient.OPRWeapon).special_rules:
				if not GameUnit.rule_name_matches(str(r), "Takedown"):
					continue
				if not shooting or AiShooting.profiles_in_range([w], 0.0).any(func(p: Dictionary) -> bool: return p.takedown):
					return true
	return false


## Step 29e-1 (D-29-R2): a human skirmish attacker may push any enemy unit its attack shakes - probed unseen per enemy unit
## (the core asks only where a push holds): `push:<attacker>:<unit>` and its spot `push_to:<attacker>:<unit>`.
static func _push_probes(main, unit: GameUnit) -> Array:
	var ids: Array = []
	if main._solo_is_ai_unit(unit) or not RulesRegistry.is_skirmish(unit) or not choice_enabled("push"):
		return ids
	var side := _side_of(main, int(unit.unit_properties.get("player_id", 0)))
	for u in main.opr_army_manager.game_units.values():
		var gu := u as GameUnit
		if not SoloController.unit_gone(gu) and _side_of(main, int(gu.unit_properties.get("player_id", 0))) != side:
			ids.append_array(["push:%s:%s" % [unit.unit_id, gu.unit_id], "push_to:%s:%s" % [unit.unit_id, gu.unit_id]])
			if choice_enabled("push_replace") and not main._solo_is_ai_unit(gu):   # 29e-2a: a human defender places the rest
				ids.append("push_replace:%s" % gu.unit_id)
	return ids


## Probe `mind_control:<bearer>:<enemy>` for human Mind Control bearers and human spell casts.
static func mind_control_probes(main, unit: GameUnit, transcript: Array) -> Array:
	if not choice_enabled("mind_control") or main.opr_army_manager == null:
		return []
	var seen := {}
	var has_intent := false
	for e in transcript:
		var t := str((e as Dictionary).get("t", ""))
		if t == "choice": seen[str((e as Dictionary).get("id", ""))] = true
		elif t == "intent": has_intent = true
	var ids: Array = []
	var add := func(bid: String, tid: String) -> void:
		var id := "mind_control:%s:%s" % [bid, tid]
		if not seen.has(id):
			seen[id] = true
			ids.append(id)
	for e in transcript:
		var c: Dictionary = e
		if str(c.get("t", "")) == "cast":
			var caster = main.opr_army_manager.game_units.get(str(c.get("caster", "")))
			if caster is GameUnit and not main._solo_is_ai_unit(caster):
				for tid in c.get("targets", []):
					var at = main.opr_army_manager.game_units.get(str(tid))
					add.call((caster as GameUnit).unit_id, rules_holder(at).unit_id if at is GameUnit else str(tid))
	if has_intent and unit != null and not main._solo_is_ai_unit(unit):
		var side := _side_of(main, int(unit.unit_properties.get("player_id", 0)))
		for b in [unit] + unit.get_attached_heroes():
			var bu := b as GameUnit
			if bu == null or bu.get_alive_count() <= 0 or RulesRegistry.unit_rules_of_primitive(bu, "Mind Control").is_empty():
				continue
			for u in main.opr_army_manager.game_units.values():
				var gu := u as GameUnit
				if gu.get_alive_count() > 0 and _side_of(main, int(gu.unit_properties.get("player_id", 0))) != side:
					add.call(bu.unit_id, gu.unit_id)
	return ids


## Step 29e-1 (D-29 Q2): the attacker's push spot - every living model of `target` wears a ring 2 in past its base; the
## attacker drags one, and the drop is the answer `<slot>:<x>,<y>,<z>` (the model goes back to its spot: the core moves it
## when it takes the push). Esc skips ("skip"). The drag is the table's own; nothing takes the mouse. `whole` = the answer
## moves the whole unit (Mind Control and its spell twins): its joined Heroes wear rings and can be dragged too.
static var push_pick: Dictionary = {}


static func pick_push_spot(main, target: GameUnit, range_in := 2.0, label := "Push", whole := false) -> String:
	if target == null:
		return "skip"
	var mine := {"target": target, "out": [], "rings": [], "whole": whole}
	push_pick = mine
	for m in target.get_alive_models_with_attached() if whole else target.get_alive_models():
		var ring: MeshInstance3D = main._solo_spawn_picked_ring((m as ModelInstance).node.global_position)
		var r := SoloController.model_base_radius_m(m) + range_in * 0.0254
		(ring.mesh as TorusMesh).inner_radius = r - 0.003
		(ring.mesh as TorusMesh).outer_radius = r + 0.003
		(push_pick["rings"] as Array).append(ring)
	main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: drag one of %s's models up to %.0f in - Esc skips" % [label, target.get_name(), range_in])
	var out: Array = mine["out"]
	var owner_key: String = main._bind_owner_cancel(func() -> void: (mine["out"] as Array).append("skip"))
	while out.is_empty() and is_instance_valid(main) and main.is_inside_tree() and is_same(push_pick, mine):
		await PromptCard.next_frame(main)
	main._solo_owner_cancel.erase(owner_key)
	for ring in mine.get("rings", []):
		if is_instance_valid(ring):
			(ring as Node).queue_free()
	if is_same(push_pick, mine):
		push_pick = {}
	if not out.is_empty():
		main.answer_stands()
	return str(out[0]) if not out.is_empty() else "skip"


## True when `gu`'s models are a handle of the standing pick: its target, and a joined Hero when the whole unit moves.
static func push_handle(gu: GameUnit) -> bool:
	if gu == null or push_pick.is_empty():
		return false
	var target: GameUnit = push_pick["target"]
	return gu == target or (bool(push_pick.get("whole", false)) and target.get_attached_heroes().has(gu))


## A table drop while the push spot is asked: a model of the target is the answer (true, the drop is taken and every
## handle of it restored - `moves`: a unit dragged as a whole); anything else is an ordinary drop (false).
static func take_push_drop(main, mv: Dictionary, moves: Array) -> bool:
	var node := mv.get("node") as Node3D
	var gu := UnitUtils.get_game_unit(node)
	if not push_handle(gu):
		return false
	var m: ModelInstance = gu.get_model_for_node(node)
	var own: Array = (push_pick["target"] as GameUnit).get_alive_models()
	var slot := own.find(m) if gu == push_pick["target"] else 0
	if m == null or slot < 0 or own.is_empty():
		return false
	var p := node.global_position
	var from: Vector3 = mv.get("from_raw", p)
	for other: Dictionary in moves:
		var n := other.get("node") as Node3D
		var o := UnitUtils.get_game_unit(n)
		if push_handle(o):
			main.solo_controller._apply_model_positions([o.get_model_for_node(n)], [other.get("from_raw", n.global_position)])
	if gu != push_pick["target"]:   # the unit moves as one: the Hero's drag, named on the unit's own first model
		p = (own[0] as ModelInstance).node.global_position + (p - from)
	(push_pick["out"] as Array).append("%d:%f,%f,%f" % [slot, p.x, p.y, p.z])
	return true


## Step 29e-2a (3.6 p.15 "then the opponent must place any other models from the unit within 1" of it"; Q3 by the book): the
## DEFENDER's answer. "Place for me" = "auto" (the core's D14 placer); "I place" rings the pushed model 1 in past its base,
## the owner drags the others (their drags are exempt from the turn and activation locks) and Enter answers their spots;
## Esc takes "auto". `hints` carries the core's `pushed:<slot>`.
static var replace_pick: Dictionary = {}
static var _pullback_band_in := 0.0


static func pick_push_replace(main, gu: GameUnit, hints: Array) -> String:
	var slot := -1
	for h in hints:
		if str(h).begins_with("pushed:"):
			slot = int(str(h).get_slice(":", 1))
	var alive := gu.get_alive_models() if gu != null else []
	if slot < 0 or slot >= alive.size():
		return "auto"
	var pushed: ModelInstance = alive[slot]
	var asked: String = main._solo_owner_active_key   # the other table's question: the card below takes it, and the drag ends with it too
	if not await main._solo_ask("Place the rest", "%s's model %d was pushed.\nPlace the other models within 1 in of it?" % [gu.get_name(), slot + 1],
			"I place", "Place for me") or main._solo_owner_cancelled.has(asked):   # withdrawn in the frame of the press: nobody waits for the places
		return "auto"
	gu = main.opr_army_manager.get_game_unit_by_id(gu.unit_id)   # the table may have been rebuilt behind the dialog
	alive = gu.get_alive_models() if gu != null else []
	if slot >= alive.size():
		return "auto"
	pushed = alive[slot]
	var ring: MeshInstance3D = main._solo_spawn_picked_ring(pushed.node.global_position)
	var r := SoloController.model_base_radius_m(pushed) + 0.0254
	(ring.mesh as TorusMesh).inner_radius = r - 0.003
	(ring.mesh as TorusMesh).outer_radius = r + 0.003
	var stood: Dictionary = main.object_manager.loose_places(gu)
	replace_pick = {"unit": gu, "out": []}
	main._log_rule_event(BattleLog.Category.MOVEMENT, "Push: drag %s's other models within 1 in of model %d, then Enter - Esc places for you" % [gu.get_name(), slot + 1])
	var out: Array = replace_pick["out"]
	main._solo_owner_active_key = asked
	var placed := await _placed(main, out, stood)
	if is_instance_valid(ring):
		ring.queue_free()
	if not placed:
		return "auto"
	var ok := not out.is_empty() and str(out[0]) == "done"
	var spots := PackedStringArray()
	for k in (alive.size() if ok else 0):
		var nd: Node3D = (alive[k] as ModelInstance).node
		if k != slot and nd != null and not main.object_manager.is_parked(nd):   # removed meanwhile: no place
			spots.append("%d:%f,%f,%f" % [k, nd.global_position.x, nd.global_position.y, nd.global_position.z])
	main.object_manager.put_back(stood, not ok)
	return ";".join(spots) if not spots.is_empty() else "auto"


## Whether an answer about places names one: only a player who has confirmed them does (`pick_push_replace`, `pick_post_melee`), and
## keeps the way the figures were turned meanwhile, also when none has left its place. ";" is a list without a place: they stay.
static func names_places(answer: String) -> bool:
	return answer.contains(":")


## Waits until the drag of `replace_pick` is answered into `out`. Nobody waits for the answer any more (the time is over, the one
## who asked is gone): it closes, what is held goes back, and no take-back leads to a place that was only shown. False then, and
## when a load or a teardown has discarded it. The figures of `stood` go back with a question that is withdrawn: only here, the table
## that asked says it to the others.
static func _placed(main, out: Array, stood: Dictionary) -> bool:
	var since := Time.get_ticks_usec()
	var key: String = main._bind_owner_cancel(func() -> void:
		if is_same(replace_pick.get("out"), out):
			main.object_manager.put_down(true)
			main.object_manager.put_back(stood)
			main.answer_stands(stood, since)
			replace_pick = {})
	while out.is_empty() and is_instance_valid(main) and main.is_inside_tree() and is_same(replace_pick.get("out"), out):
		await PromptCard.next_frame(main)
	if not is_instance_valid(main) or not main.is_inside_tree():   # the table is gone, and the drag with it
		return false
	main._solo_owner_cancel.erase(key)
	if not is_same(replace_pick.get("out"), out):   # who ended it has let go of its figures: the hand may be at the next question by now
		return false
	main.object_manager.put_down()
	main.answer_stands(stood, since)
	replace_pick = {}
	return true


## Player drag for a post-melee consolidation (up to 3") or 1" pull-back (`post_melee:<unit>`): reuses `replace_pick`
## so the unit's drags pass turn and activation locks. Escape declines a voluntary step or takes the automatic goal.
static func pick_post_melee(main, gu: GameUnit, hints: Array, retry := {}) -> String:
	if gu == null: return ""
	var band := float(hints[0]) if not hints.is_empty() else 3.0
	var pullback := hints.size() > 1 and str(hints[1]) == "pullback"
	_pullback_band_in = band if pullback else 0.0
	var alive := gu.get_alive_models_with_attached()
	# A Regiments block (last hint "block") steps as one: its tray is dragged or turned, and goes back here too.
	var block := hints.size() >= 3 and str(hints[-1]) == "block"   # answered "pose:...", "auto", or "stay" for the step of a rule, never ""
	var step := hints.size() >= 3 and str(hints[1]) == "step"
	var why := ""
	if step:
		why = "%s: %s may step out of the melee." % [hints[2], gu.get_name()]
		if hints.size() >= (5 if block else 4):
			why += " End within %s\" of an enemy to use Retreating Strike." % hints[3]
	var trays: Array = RegimentTray.trays_of(alive) if block else []
	var tray: RegimentTray = trays[0] if not trays.is_empty() else null
	if tray != null and AiActRecorder.rules_epoch >= 213:
		return await load("res://scripts/hud/block_choice.gd").new(gu, tray, false, band, false, why).pick(main, retry)
	var tray_stood: Transform3D = tray.global_transform if tray != null else Transform3D.IDENTITY
	var stood: Dictionary = main.object_manager.loose_places(gu)
	replace_pick = {"unit": gu, "band": band, "out": []}
	var msg := ("Consolidation: drag %s back to 1\" from the enemy. Enter to confirm, Esc for auto." % gu.get_name()) if pullback else ("Consolidation: drag %s up to %.0f\" (Enter to confirm, Esc for auto)" % [gu.get_name(), band])
	if tray != null:
		msg = "Consolidation: move %s up to %d\" or turn it in place, not both. Enter to confirm, Esc for auto." % [gu.get_name(), int(band)]
	if not step:
		main._log_rule_event(BattleLog.Category.MOVEMENT, msg)
	var out: Array = replace_pick["out"]
	var card: PromptCard = null
	if block:
		main._show_toast(msg)
	else:
		card = load("res://scripts/hud/block_choice.gd").new(gu, null, false, band, pullback, why)
		card.stand_beside(main, out, band)
	var answered := await _placed(main, out, stood)
	if is_instance_valid(card):
		card.queue_free()
	if not answered:
		return "auto" if block else ""   # A load or teardown discarded this choice. Never restore its old positions.
	if not step and not out.is_empty() and str(out[0]) == "auto" and main.battle_log != null:
		main.battle_log.log_event(BattleLog.Category.MOVEMENT, "Consolidation: %s moves automatically (%s)" % [
			gu.get_name(), main._solo_owner_name(gu)], true)
	var ok := not out.is_empty() and str(out[0]) == "done"
	# Up to 0.1 inch is no move, as at every drop: then each model is named where it stood. The way back to 1" from the enemy is owed however short it is.
	var still := not block and not pullback and not stood.keys().any(func(nd: Variant) -> bool: return is_instance_valid(nd) \
			and not main.object_manager.is_parked(nd) and not stands_at(nd.global_position, stood[nd][0]))
	var pose: Dictionary = tray.core_pose() if tray != null else {}
	if tray != null:
		tray.global_transform = tray_stood
		RegimentTray.broadcast_poses(main.network_manager, alive)   # the drag was sent as it went: take it back there too
	var spots := PackedStringArray()
	for k in alive.size():
		var nd: Node3D = (alive[k] as ModelInstance).node
		if nd == null or main.object_manager.is_parked(nd): continue   # removed meanwhile: the core takes a list without it
		if ok:
			var p: Vector3 = stood[nd][0] if still and stood.has(nd) else main.object_manager.resting_position(nd)
			spots.append("%d:%f,%f,%f" % [k, p.x, p.y, p.z])
	main.object_manager.put_back(stood, not ok)
	if block:   # the core judges the step: move or turn, never both
		if not ok or pose.is_empty():
			return "auto"
		var anchor: Vector3 = pose["anchor"]
		return "pose:%f;%f,%f" % [float(pose["facing"]), anchor.x, anchor.z]
	if not spots.is_empty():
		return ";".join(spots)
	return "stay" if step else ";" if str(out[0]) == "stay" else ""


## A refused pull-back reads with two decimals and the explicit excess: a move of 1.09" against a 1.06" allowance must
## not show as 1.1" against 1.1". The core's sentence keeps one decimal; the allowance is the band the core asked for.
static func _pullback_refusal(main, id: String, option: String, band_in: float) -> String:
	var unit: GameUnit = main.opr_army_manager.get_game_unit_by_id(id.get_slice(":", 1))
	if unit == null:
		return ""
	var alive := unit.get_alive_models_with_attached()
	var moved_in := 0.0
	for entry in option.split(";", false):
		var slot := int(entry.get_slice(":", 0))
		var xyz := entry.get_slice(":", 1).split(",")
		if slot < 0 or slot >= alive.size() or xyz.size() != 3:
			continue
		var nd: Node3D = (alive[slot] as ModelInstance).node
		if nd == null:
			continue
		moved_in = maxf(moved_in, Vector2(float(xyz[0]) - nd.global_position.x, float(xyz[2]) - nd.global_position.z).length() * METERS_TO_INCHES)
	if moved_in <= band_in:
		return ""
	return "%s: a model moved %.2f\" - the pull-back allowance is %.2f\" (+%.2f\" over)." % [
		unit.get_name(), moved_in, band_in, moved_in - band_in]


## True while `gu`'s owner places the rest after a push, drags a post-melee move, or places after a fall: its drags pass
## the locks and are no move of its own.
static func replacing(gu: GameUnit) -> bool:
	var ru: GameUnit = replace_pick.get("unit") if not replace_pick.is_empty() else null
	if gu == null:
		return false
	if ru != null and (gu == ru or ru.get_attached_heroes().has(gu)):
		return true
	if push_handle(gu) or fall_pending(gu.unit_id):
		return true
	var host: GameUnit = gu.get_attached_to() as GameUnit if gu.is_attached() else null
	return host != null and fall_pending(host.unit_id)


## Enter (true) or Esc (false) while the rest is placed; true = the key is taken.
static func finish_replace_pick(done: bool) -> bool:
	if not place_is_asked():
		return false
	(last_card.loose if replace_pick.is_empty() else replace_pick["out"] as Array).append("done" if done else "auto")
	return true


static var last_card: Node   # the card of the open last move of an activation


## Whether a place on the table waits for its Enter or Esc: of a question, or of the last move of an activation.
static func place_is_asked() -> bool:
	return not replace_pick.is_empty() or (is_instance_valid(last_card) and not last_card.is_queued_for_deletion())


## Esc while the push spot is asked: no push (true = the key is taken).
static func skip_push_pick() -> bool:
	if push_pick.is_empty():
		return false
	(push_pick["out"] as Array).append("skip")
	return true


## One mode under the activating unit's id, even when only a joined Hero can use it.
static func _versatile_bearer(unit: GameUnit) -> GameUnit:
	var joined := AiActRecorder.rules_epoch >= 199 and RulesRegistry.system_of_unit(unit) in ["gf", "aof"]
	for member in ([unit] + unit.get_attached_heroes() if joined else [unit]):
		if member is GameUnit and (not joined or member.get_alive_count() > 0) \
				and not RulesRegistry.unit_rules_of_primitive(member, "Versatile Attack").is_empty():
			return member
	return null


## Step 22b: what the owner's Versatile prompt shows - the weapon and the mode the AI's own EV would pick (the recommended button), as the
## table's `_solo_prompt_versatile` did; {} for any other choice.
static func _versatile_context(main, unit: GameUnit, transcript: Array, id: String) -> Dictionary:
	if not (id.begins_with("versatile_mode:") or id.begins_with("versatile_defense:")):
		return {}
	var intent: Dictionary = transcript.filter(func(e: Dictionary) -> bool: return str(e.get("t", "")) == "intent").back()
	var target = main.opr_army_manager.game_units.get(str(intent.get("shoot", intent.get("charge", ""))))
	if id.begins_with("versatile_defense:"):
		var attacker: GameUnit = target if id == "versatile_defense:%s" % unit.unit_id else unit
		return {"attacker": attacker.get_name()} if attacker != null else {}
	var bearer := _versatile_bearer(unit)
	if bearer == null:
		return {}
	var src := bearer.source_data as OPRApiClient.OPRUnit
	var w: OPRApiClient.OPRWeapon = src.weapons[0] if src != null and not src.weapons.is_empty() else null
	var defense := int((target as GameUnit).get_defense()) if target is GameUnit else 4
	return {"weapon": w.name if w != null else "Weapon",
		"recommended": AiEv.versatile_best_mode(bearer.get_quality(), defense, 0, false)}


## A wound allocation the core refused (only the p.15 Tough order can: `answer_fits` drops unknown slots). The third
## part of the id is the unit that takes the wounds.
static func _alloc_refusal(main, id: String) -> String:
	var unit: GameUnit = main.opr_army_manager.get_game_unit_by_id(id.get_slice(":", 2))
	return "%s: that allocation is refused — the wounded Tough model takes the wounds until it is killed (Tough, %s)" % [
		unit.get_name() if unit != null else "This unit", OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))]


static func feat_rule_name(id: String) -> String:
	var key := id.get_slice(":", 1)
	return key.capitalize() + ("" if key.begins_with("takedown_") else " Feat")


## The sentence the fallback line and the owner's request use for a choice id.
static func choice_purpose(id: String, transcript: Array = []) -> String:
	match id.get_slice(":", 0):
		"feat":
			return "Use a once-per-game rule now or keep it for later"
		"takedown_model":
			return "Takedown model pick"
		"wound_alloc":
			return "wound allocation"
		"strike_back":
			return "strike-back choice"
		"versatile_defense":
			return "Versatile Defense against this attack"
		"reckless_piercing":
			return "Reckless Piercing"
		"versatile_mode":
			return "Versatile Attack mode"
		"spot_markers":
			return ("%s Tag marker" if ":tag" in id else "%s Spotter markers") % ("Piercing" if id.ends_with(":ap") else "Precision")
		"tag_target":
			return "Speed Debuff target" if id.ends_with(":Speed Debuff") else "Precision Tag target"
		"blast_split":
			return "Blast split"
		"push":
			return "push"
		"push_to":
			return "push spot"
		"push_replace":
			return "placement after the push"
		"post_melee":
			return "Retreating Strike target" if id.ends_with(":target") else "post-melee move"
		"mind_control":
			return "Mind Control move"
		"interference":
			return _cast_spell_of(transcript, id.get_slice(":", 2)) if not transcript.is_empty() else "interference"   # the table's request names the spell
		"hero_morale":
			return "hero morale choice"
		"reanimation":
			return "Reanimation allocation"
		"parry_pick":
			return "Parry choice"
	return "choice"


static func _parry_answer_fits(option: String) -> bool:
	if option.is_empty() or option == "auto":
		return true
	var parts := option.split("@")
	if parts.size() > 2 or (parts.size() == 2 and parts[1].is_empty()):
		return false
	for part in parts[0].split(","):
		if not part.strip_edges().is_valid_int() or int(part.strip_edges()) < 0:
			return false
	return true


## Whether an owner's answer fits the choice the core opened: one of its options, or - the wound allocation - a list of
## them (`slot:1,slot:1,slot:0`, a slot may repeat). The one test both the owner's reply and the driver go through.
static func answer_fits(id: String, options: Array, option: String) -> bool:
	var kind := id.get_slice(":", 0)
	if kind == "parry_pick":
		return _parry_answer_fits(option)
	if option.is_empty():
		return false
	if kind == "feat":
		return option in ["use", "keep"] and options.has(option)
	if kind == "post_melee" and id.ends_with(":target"):
		return option == "auto" or options.has(option)
	if kind in ["push_to", "push_replace", "shaken_pivot", "post_melee", "mind_control"]:
		return true   # a free answer (a spot or spots); the core referees it and refuses with the reason
	if kind == "reanimation":
		if option == "auto":
			return true
		for part in option.split(","):
			if not options.has(part):
				return false
		return true
	if kind != "wound_alloc" and kind != "tag_target":
		return options.has(option)
	if kind == "tag_target" and (option == "auto" or (option == "keep" and id.count(":") == 1)):
		return true
	for slot in option.split(","):
		if (kind == "tag_target" and slot.begins_with("max:")) or not options.has(slot):
			return false
	return true


## R5: the Precision Spotter picks the core offers `gu`'s open activation where its chain stands now (`NmlCore.spot_targets`):
## bearer key -> the enemy units in the entry's range and sight. {} = not a core unit, no session, or nothing to spot.
static func spot_targets(main, gu: GameUnit) -> Dictionary:
	var core: Object = (main.solo_controller as SoloController)._core_node_ready() if main.solo_controller != null else null
	if core == null or not is_core_unit(main, gu) or not _sessions.has(gu.unit_id):
		return {}
	var at := PackedVector3Array(gu.get_alive_models_with_attached().map(func(m: ModelInstance) -> Vector3: return m.node.global_position))
	var out := {}
	for row in core.spot_targets(int(_sessions[gu.unit_id]["handle"]), gu.unit_id, at):
		var units: Array = (row["targets"] as Array).map(func(k: Variant) -> Variant: return main.opr_army_manager.game_units.get(str(k)))
		out[str(row["bearer"])] = units.filter(func(u: Variant) -> bool: return u is GameUnit)
	return out


## R5: the Precision Spotter's once-per-ACTIVATION gate (book 3.6) — the core answers whether the stamp it wrote
## (`spotted_round`) still leaves a spot open in `current_round` (`NmlCore.spot_round_open`): false = already spotted.
static func spot_round_open(spotted_round: int, current_round: int) -> bool:
	return bool(_boardless_core().spot_round_open(spotted_round, current_round))


## R5: the owner's Spot pick: `target` answers `spot_target:<bearer>` for each bearer of `gu` that offers it. The answer rides the
## activation's action (`drive`), where the core rolls the 4+; a later pick replaces it. False = no bearer offers `target`.
static func record_spot(main, gu: GameUnit, target: GameUnit) -> bool:
	var picks := spot_targets(main, gu)
	var ids: Array = picks.keys().filter(func(k: String) -> bool: return (picks[k] as Array).has(target))
	for k in ids:
		(_sessions[gu.unit_id].get_or_add("spot_pick", {}) as Dictionary)["spot_target:" + str(k)] = target.unit_id
	return not ids.is_empty()


## One activation through the core: ask, print the lines not printed yet, land, throw on the owner's tray, ask again.
## `transcript` gains one faces entry per throw; `on_throw(kind, index)` runs right before each throw, behind its card.
## `beat(event, answer, faces)` (step 42b, the table's presentation) is awaited before each throw ("throw"), after it
## ("thrown", with its faces) and at the last answer (its step name).
## Returns the core's last answer plus "steps" (calls), "core_us" (their total time) and "max_us" (the slowest).
## A `done` answer's state handle is released once the table landed it (R4); `keep_handle` hands it to the caller instead,
## who releases it.
## P4.0-6: a choice whose switch is ON is probed once; a `need_choice` answer asks its OWNER (local, or over the
## owner-request path), and only an answer the core offered is appended; no answer leaves the core's automatic pick.
## CC-12: `cx` (`cast_context`) is the activation's planned casts: the core's cast legs are thrown on the tray under the
## table's own kind, leg and purpose (`CAST_KINDS`), the cast presentation follows the core's lines and dice, a hit buff /
## debuff lands on the table as the cast resolves, and the cast leg's `pre` block is written when the casts are over. Empty = no casts.
static func drive(main, h: int, unit: GameUnit, transcript: Array, ai: bool,
		on_throw: Callable = Callable(), keep_handle := false, beat: Callable = Callable(), cx := {},
		on_line: Callable = Callable(), resume := {}) -> Dictionary:   # `resume`: a cut attack that goes on (`AttackRecord.finish`)
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	var enforce: bool = resume.get("enforce", main.object_manager._strict_movement_enforced())
	var printed := int(resume.get("printed", 0))
	var start_models: Array = resume.get("models", _board_models(main, h, unit))
	var landed: Dictionary = resume.get("landed", {})
	if not cx.is_empty():
		landed["cx"] = cx   # `_land_spell_buffs` reads the planned casts from here
	for e in transcript:
		if str((e as Dictionary).get("t", "")) == "teleport_space":
			landed.merge({"who": e.get("who", []), "ends": {}}, true)
		if str((e as Dictionary).get("t", "")) != "intent":
			continue
		landed["move_kind"] = int(e.get("kind", -1))
		if (e as Dictionary).has("teleport"):
			var tp: Variant = (e as Dictionary)["teleport"]
			if tp is Vector2:
				landed["teleport_to"] = tp
			elif tp is Array and (tp as Array).size() == 2:
				landed["teleport_to"] = Vector2(float(tp[0]), float(tp[1]))
	var core_us := 0
	var max_us := 0
	var r: Dictionary = {}
	var requested := pending_choices(main, unit, transcript, h)
	# At End the core substitutes a recorded hand turn for this question, including after a partial undo.
	if AiActRecorder.rules_epoch >= 214 and not ai and _ending.has(unit.unit_id) and started_shaken(unit) \
			and not main._solo_is_ai_unit(unit) and core.recovers_as_block(h, unit.unit_id):
		requested.append("shaken_pivot:%s" % unit.unit_id)
	var retry := {}
	var probes: Array = resume.get("probes", requested).duplicate()   # an attack that goes on asks only what is still open
	var move_kind := int(landed.get("move_kind", -1))
	var is_charge := move_kind == AiDecision.Action.CHARGE
	var spot: Dictionary = resume.get("spot", {} if ai else (_sessions.get(unit.unit_id, {}) as Dictionary).get("spot_pick", {}))
	var declared := landed.has("move_kind")
	var round_no: int = main.opr_army_manager.current_round
	var session: Variant = _sessions.get(unit.unit_id)
	var table_no := _tables
	var fallen := int(resume.get("fallen", 0))   # the landings of the answers so far
	var attacked: bool = resume.get("attacked", false)    # a die of the attack itself has been thrown: what lands from here on is its effect
	var owing: Array = resume.get("owing", [])    # the units this action has told `morale_owed` of
	# A target that has left the table is not attacked. Asked here and right before the first die of the strike itself, behind every wait.
	var opens: bool = not ai and resume.is_empty() and unit in [_shooting, _charging]
	if opens and TableWatch.stops(main, unit, transcript):
		return {"step": "cancelled", "walk_back": true}
	if opens:
		AttackRecord.begin(main, h, unit, is_charge, start_models)
	# What a stopped attack on this board threw and landed before its strike stands: the next action goes through it without the players.
	var stands: Dictionary = (session as Dictionary).get("stands", {}) if session is Dictionary and not ai and h == int(session.get("handle", 0)) else {}
	var given: Array = stands.get("given", []).duplicate()
	var replies: Array = []   # the question and the answer of each die and each choice of this action
	var stood := 0   # how many of them stand: a die, or a choice after which something landed or that stood already
	var strikes := -1   # how many rolls of the strike itself came before the last one, below 0 = it was none of them
	landed.merge(stands.get("landed", {}))
	for step in MAX_STEPS:
		if _human_cast_ended(main, unit, cx):
			return {"step": "cancelled"}
		# A question or another table's dice were waited for: the round, or the activation with its table, may be gone by now.
		if step > 0 and (_tables != table_no or ((not ai or str(r.get("id", "")).begins_with("feat:")) and (
				main.opr_army_manager.current_round != round_no
				or (session != null and not is_same(session, _sessions.get(unit.unit_id)))))):
			var line := "%s's action is cut short and has no effect: " % unit.get_name()
			if _tables != table_no or main.opr_army_manager.get_game_unit_by_id(unit.unit_id) != unit:
				_say_cut(main, unit, cx.get("human_cast"))
			else:
				main._log_rule_event(BattleLog.Category.GENERAL, line + ("its round is over"
					if main.opr_army_manager.current_round != round_no else "its activation is over"))
			main._solo_stage_end(int((cx.get("cur", {}) as Dictionary).get("stage", -1)))
			return {"step": "cancelled"}
		var inputs := transcript
		# R5: the radial Spot's picks answer `spot_target:<bearer>` once an action is declared (the core rolls the spot in it).
		var picks: Array = spot.keys().map(func(id: String) -> Dictionary: return {"t": "choice", "id": id, "option": spot[id]}) \
			if declared else []
		if not probes.is_empty() or not picks.is_empty():
			inputs = transcript.duplicate() + picks
			for id in probes:
				inputs.append({"t": "choice", "id": id, "option": ""})
		var t0 := Time.get_ticks_usec()
		r = core.step_activation(h, unit.unit_id, inputs, enforce)
		var us := Time.get_ticks_usec() - t0
		core_us += us
		max_us = maxi(max_us, us)
		if str(r.get("waits", "")) not in ["", str(_sessions.get(unit.unit_id, {}).get("late_speed", ""))]:
			main._solo_spend_once_kind(unit, ["speed"], "", move_kind)   # cast after the move: the move used what the unit carried
		var lines: Array = r.get("lines", [])
		var casters: Array = r.get("line_casters", [])
		var cast_over := int(r.get("cast_over", -1))
		var cast_landings := int(r.get("cast_landings", -1))
		if not cx.is_empty():
			cx["step_landings"] = r.get("landings", [])   # the reply's cast share lands before a cast finishes, the handoff to the next cast too
			cx["step_cast_landings"] = cast_landings   # -1 (no mark: the reply asks the next cast's die): the whole reply's landings are the cast's
		# The host's lost-link morale debts name the strength BEFORE this reply's losses: recorded before any of them lands (the mark, the hand-off, the late landing).
		if not ai and not (attacked and is_charge):   # a melee has a test of its own, for its loser
			for entry: Dictionary in (r.get("landings", []) as Array).slice(fallen):
				owing.append(_owe_morale(main, main.opr_army_manager.game_units.get(str(entry["unit"]))))
		for i in range(printed, lines.size()):
			if i == cast_over and not cx.is_empty() and not bool(cx.get("closed", false)):
				await land_step(main, unit, (r.get("landings", []) as Array).slice(0, maxi(0, cast_landings)), start_models, landed)
				if _table_gone(main, table_no, cx.get("cur", {})):
					return {"step": "cancelled"}
				await _cast_close(main, cx)
				if _table_gone(main, table_no, cx.get("cur", {})):
					return {"step": "cancelled"}
			var line: Dictionary = lines[i]
			landed["drained"] = landed.get("drained", false) or str(line.get("rule", "")) == "drain"   # tokens taken by the core
			if not cx.is_empty():
				await _cast_line(main, unit, cx, line, str(casters[i]) if i < casters.size() else "", start_models, landed)
				if _table_gone(main, table_no, cx.get("cur", {})):
					return {"step": "cancelled"}
			if on_line.is_valid():
				await on_line.call(line)   # the melee show cuts its phase card before the line that opens the next one
				if _table_gone(main, table_no, cx.get("cur", {})):
					return {"step": "cancelled"}
			# P4.D-48: a melee line carries "{cite}" where the table cites its rules book (the core holds no book version).
			var log_text := str(line["text"]).replace("{cite}",
				OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)))
			if not cx.is_empty() and str(line.get("rule", "")) == "cast":
				log_text = _append_cast_spell_text(main, cx, log_text)
			# Only the placement check names the action in the limit. A later Hit & Run can turn by the same angle.
			if ai and not attacked and log_text.begins_with("Pivot:") and not _ai_block(main.solo_controller, unit).is_empty():
				var turn := log_text.rsplit(" degrees (", true, 1)
				if turn.size() == 2 and turn[1].contains("up to ") and main.solo_controller.board_clamp_notes.any(
					func(note): return str(note).begins_with(turn[0] + " degrees (")
				):
					continue
			if not str(line["text"]) in _sessions.get(unit.unit_id, {}).get("said_drop", []):
				main._log_rule_event(int(line["category"]), log_text, ai, str(line["detail"]))
		if cast_over == lines.size() and not cx.is_empty() and not bool(cx.get("closed", false)):
			await land_step(main, unit, (r.get("landings", []) as Array).slice(0, maxi(0, cast_landings)), start_models, landed)
			if _table_gone(main, table_no, cx.get("cur", {})):
				return {"step": "cancelled"}
			await _cast_close(main, cx)
			if _table_gone(main, table_no, cx.get("cur", {})):
				return {"step": "cancelled"}
		if not cx.is_empty() and bool(cx.get("closed", false)):
			_cast_leg_end(main, cx)   # the core's cast mark: the leg's `pre` block is written before anything after the casts lands
		printed = maxi(printed, lines.size())
		var prev_cl := _charge_landing
		_charge_landing = prev_cl or is_charge
		if strikes >= 0 and (r.get("landings", []) as Array).size() > fallen and unit in [_shooting, _charging]:
			if unit == _shooting: main._sync_unit_property(unit, "shot_round", round_no)   # before the wound itself
			else: main._sync_unit_property(unit, "fought_round", round_no)
		fallen = (r.get("landings", []) as Array).size()
		var had := landed.size()
		await land_step(main, unit, r.get("landings", []), start_models, landed)
		if landed.size() > had: stood = replies.size()
		landed.erase("again")   # only what a cut attack had thrown can have landed before
		_charge_landing = prev_cl
		if _tables == table_no:
			AttackRecord.step(main, unit, transcript, landed, {"printed": printed, "fallen": fallen, "attacked": attacked, "probes": probes, "given": {"enforce": enforce, "spot": spot}}, owing)
		if _table_gone(main, table_no, cx.get("cur", {})): return {"step": "cancelled"}   # a Split unit waited for its place, and said so
		# R5: a Spot pick the core refuses (the unit moved since) is said and dropped; the core then spots the nearest.
		if str(r["step"]) == "refused" and int(r["index"]) - transcript.size() in range(picks.size()):
			main._log_rule_event(BattleLog.Category.COMBAT, "%s - the nearest enemy is spotted" % str(r["reason"]), ai)
			spot.erase(str(picks[int(r["index"]) - transcript.size()]["id"]))
			continue
		# Step 29e-1: a push spot the core refuses is said once and asked again (the dice are in the transcript, nothing rerolls).
		# A wound allocation the core refuses (p.15 Tough: the wounded Tough model first) is said and asked again the same way.
		if str(r["step"]) == "refused" and int(r["index"]) < transcript.size():
			var bad: Dictionary = transcript[int(r["index"])]
			var bad_kind := str(bad.get("id", "")).get_slice(":", 0)
			if str(bad.get("t", "")) == "choice" and bad_kind in ["push_to", "push_replace", "shaken_pivot", "post_melee", "wound_alloc", "mind_control", "parry_pick"]:
				var why := str(r["reason"])
				if bad_kind == "wound_alloc":   # the core's sentence is unit ids and slot numbers: say it by name
					why = _alloc_refusal(main, str(bad["id"]))
				elif bad_kind == "post_melee" and _pullback_band_in > 0.0 and why.find("the pull-back allowance is") != -1:
					var tight := _pullback_refusal(main, str(bad["id"]), str(bad.get("option", "")), _pullback_band_in)
					if tight != "":
						why = tight
					_pullback_band_in = 0.0
				main._log_rule_event(BattleLog.Category.COMBAT if bad_kind in ["wound_alloc", "parry_pick"] else BattleLog.Category.MOVEMENT,
					why, ai)
				if bad_kind == "shaken_pivot" or (bad_kind == "post_melee" and str(bad.option).begins_with("pose:")):
					retry[bad.id] = {"retry": {"option": bad.option, "reason": why}}
				main._show_toast(why)
				transcript.remove_at(int(r["index"]))
				if bad_kind != "parry_pick":
					probes.append(str(bad["id"]))
				continue
		if str(r["step"]) == "need_choice":
			var options: Array = r.get("options", [])
			# The choice's owner is a roster KEY (the Takedown shooter, the wounded target): never the shooter by default.
			var owner := _roller_of(main, unit, transcript, str(r["owner"]), str(r["owner"]))
			var wounds := int(r.get("wounds", 0))   # what the wound card asks for: the core counts them after the ignore rolls
			var id := str(r["id"])
			var interference := id.begins_with("interference:")
			if interference and not cx.is_empty():
				await _cast_throw(main, cx)   # CC-14a: the table shows the cast (markers, seal, "Cast" card) BEFORE the foe is asked
				if _table_gone(main, table_no, cx["cur"]):
					return {"step": "cancelled"}   # no foe question on the new table
			var words: Dictionary = core.pick_card(h, id, options)   # the core writes a pick's card: title, sentence, buttons
			words.merge(retry.get(id, {}))
			retry.erase(id)
			var parry_attacker = main.opr_army_manager.get_game_unit_by_id(id.get_slice(":", 1))
			var parry_ctx := {"attacker": parry_attacker.get_name() if parry_attacker != null else "",
				"groups": r.get("groups", []), "blocked": r.get("blocked", 0),
				"recommendation": r.get("recommendation", []), "faces": r.get("faces", []), "mark": r.get("mark", "")}
			var option := ""
			var before: Variant = _answered(given, [id, options])
			if before != null:
				option = before
			elif id.get_slice(":", 0) != "parry_pick" or choice_enabled(id):
				option = await ask_who_tests(main, owner, id, options) if id.begins_with("hero_morale:") \
					else await main._owner_choice(owner, id, options, str(words.get("name", choice_purpose(id, transcript))), wounds,
						_interference_context(main, cx) if interference else words.merged(_versatile_context(main, unit, transcript, id)).merged({"deadly": r.get("deadly", []), "parry": parry_ctx}),
						AttackRecord.seat_of(resume, owner, id))
			if _human_cast_ended(main, unit, cx):
				return {"step": "cancelled"}
			if is_charge and not ai and id.begins_with("post_melee:") and _charging != unit:
				return {"step": "cancelled"}   # reset_all released the source handle during the prompt
			replies.append([[id, options], option])
			if before != null: stood = replies.size()
			probes.erase(id)   # asked once: the answer follows, or the core's automatic pick stands
			if answer_fits(id, options, option):
				if interference and int(option) > 0:
					var gone := payer_gone(main, r.get("payers", []), int(option))
					if gone != "":
						main._log_rule_event(BattleLog.Category.COMBAT, "%s no longer has the spell tokens: nobody interferes." % gone, true)
						option = "0"
				transcript.append({"t": "choice", "id": id, "option": option})
				if id.begins_with("feat:") and option == "use":
					var rule := feat_rule_name(id)
					for member in [owner] + owner.get_attached_heroes():
						(landed.get_or_add("feat:" + member.unit_id, {}) as Dictionary)[rule] = true
				if interference and int(option) > 0:
					_land_interference(main, cx, r.get("payers", []), int(option))
			elif (id not in requested or id.begins_with("wound_alloc:dangerous:")) and AiActRecorder.rules_epoch >= 199 \
					and id.get_slice(":", 0) in ["wound_alloc", "blast_split", "versatile_defense", "hero_morale"]:
				# The core reopens its own questions on every replay, including the shot after a move.
				if id in requested:   # offered here and reopened there; the core numbers these by the ones on record
					transcript.append({"t": "choice", "id": id, "option": ""})
				transcript.append({"t": "choice", "id": id, "option": "auto"})
			elif interference or id.begins_with("tag_target:"):   # no answer is sent on: the log says automatic (or keep for human tag cards)
				transcript.append({"t": "choice", "id": id, "option": "0" if interference else ("keep" if bool(words.get("keep", false)) and not main._solo_is_ai_unit(owner) else "auto")})   # O3: no answer is no interference
			continue
		if str(r["step"]) == "done":
			if not ai and declared and session is Dictionary:
				(session as Dictionary)["speed_move"] = int(r.get("speed_move", -1))
			if not ai and _sessions.has(unit.unit_id) and landed.get("moved_self") != null \
					and lines.any(func(l: Dictionary) -> bool: return str(l.get("rule", "")) == "fall") \
					and fall_replace_needed(main, unit, landed["moved_self"]):
				_sessions[unit.unit_id]["fall_replace"] = landed["moved_self"]
				_sessions[unit.unit_id]["fall_ring"] = _fall_ring(main, landed["moved_self"])
				_refresh_card(main)   # the card shows "Place for me"
			elif ai and landed.get("moved_self") != null \
					and lines.any(func(l: Dictionary) -> bool: return str(l.get("rule", "")) == "fall"):
				regroup(main, unit, landed["moved_self"])   # 27c-3 (D-27c Q3): an AI unit always takes the core placer
			if not cx.is_empty():
				await _cast_finish(main, cx)
				if _table_gone(main, table_no):
					return {"step": "cancelled"}   # the old table's delta is not landed on the new one
			held_defender_steps += lines.filter(func(l: Dictionary) -> bool: return str(l.get("rule", "")) == "hit_and_run_held").size()
			var prev_cl2 := _charge_landing
			_charge_landing = prev_cl2 or is_charge
			var prev_actor := _beat_actor
			if not ai and prev_actor == null and not _beats_paid(transcript):
				_beat_actor = unit   # #4316: no table runs a player's beats, the core resolves them with the action: it writes them first
			await land_delta(main, _tokens_the_core_changed(core, h, r.get("delta", [])), start_models, landed,
				new_breaks(core, h, r.get("illegal", [])))
			_beat_actor = prev_actor
			_charge_landing = prev_cl2
			for u: GameUnit in owing:
				main._sync_unit_property(u, "morale_owed", null)   # tested, or not due
			if not ai and transcript.any(func(e: Dictionary) -> bool: return str(e.get("t", "")) == "faces"):
				tell_step(main)   # an End without dice is no step of its own: nothing of it is missing at the host
			if not keep_handle:
				core.release(int(r.get("handle", 0)))
				r.erase("handle")
		if str(r["step"]) != "need_roll":
			if not cx.is_empty():
				await _cast_finish(main, cx)
				if _table_gone(main, table_no):
					return {"step": "cancelled"}
				_cast_leg_end(main, cx)
			if beat.is_valid():
				await beat.call(str(r["step"]), r, [])
			r.merge({"steps": step + 1, "core_us": core_us, "max_us": max_us}, true)
			return r
		var owner := str(r["owner"])
		var kind := str(r["kind"])
		strikes = int(r.get("strike", -1))
		var asked := [kind, owner, str(r.get("owner_key", "")), int(r["target"]), int(r["faces"])]
		var known: Variant = _answered(given, asked) if strikes < 0 else null
		var roller := _roller_of(main, unit, transcript, owner, str(r.get("owner_key", "")))
		var label: String = "AI (%s)" % _shown_owner(roller, owner) if main._solo_is_ai_unit(roller) else main._roller_label(roller)
		# CC-12b/12c: a cast leg is the tray's own kind with the table's leg and purpose; it ends only at the core's cast_over marker.
		var mapped: Array = CAST_KINDS.get(kind, [])
		if mapped.is_empty() and not cx.is_empty() and bool(cx["began"]) and not bool(cx.get("closed", false)):
			mapped = [kind, "spell"]
		var tray_kind := kind if mapped.is_empty() else str(mapped[0])
		var purpose := ""
		if kind == "cast":
			purpose = "Casting %s (%d+)" % [_cast_spell_of(transcript, str(r.get("owner_key", ""))), int(r["target"])]
		if beat.is_valid() and mapped.is_empty():
			await beat.call("throw", r, [])
		if kind == "cast" and not cx.is_empty():
			_name_cast_caster(cx, r)
			await _cast_throw(main, cx)
			if _table_gone(main, table_no, cx["cur"]):
				return {"step": "cancelled"}   # no cast die on the new table
		if known == null and kind == "defense" and roller != unit and not main._solo_is_ai_unit(roller) \
				and main._solo_i_own_unit(roller):   # step 42 (O21): a local defender sees its saves coming, as on the table
			await main._solo_ask_saves(unit, roller, _shot_weapon(unit, lines), int(r["faces"]), int(r["target"]), 0)
		if opens and strikes <= 0:   # what is asked here still holds when the die is thrown, so every wait before it is waited out first
			var until := Time.get_ticks_msec() + int(main.OWNER_REJOIN_WAIT_S * 1000.0)
			while main._rejoin_handshake_pending() and not main._solo_i_own_unit(roller) and Time.get_ticks_msec() < until:
				await main.get_tree().process_frame
			await main._solo_tray_free()
			if _tables != table_no or main.opr_army_manager.current_round != round_no: continue   # the next step says so
			if session != null and not is_same(session, _sessions.get(unit.unit_id)): main._solo_stage_end(); return {"step": "cancelled"}   # Cancel has said so
		if opens and strikes == 0 and TableWatch.stops(main, unit, transcript):
			replies.resize(stood)
			for key: Variant in landed.keys():   # only what has landed stands
				if str(key).get_slice(":", 0) in ["move_kind", "teleport_to", "feat", "drained"]: landed.erase(key)
			if session is Dictionary and not replies.is_empty():
				session.merge({"stands": {"given": replies + given, "landed": landed}, "said_drop": session.get("said_drop", []) + lines.map(func(l: Dictionary) -> String: return str(l["text"]))}, true)
			return {"step": "cancelled", "walk_back": replies.is_empty()}
		if on_throw.is_valid():
			on_throw.call(kind, int(r["index"]))
		if kind == "dangerous" and known == null:
			# #3858: the core rolls a Dangerous test with no sentence (P4.D-19); the table names the test the core asked for, with
			# its dice count, before the dice line. A later move's test may be another unit's; a Hero whose unit fell is named himself.
			main._solo_log_dangerous_test(roller, int(r["faces"]))
		var leg_before: String = main._solo_leg
		if not mapped.is_empty():
			main._solo_leg = str(mapped[1])   # AI-G4 H1a: dice.jsonl's `leg` of the roll
		if kind == "cast" and not cx.is_empty():
			main._cast_on_faces = func(f: Array) -> void: _cast_thrown(main, cx, r, f, true)
		if _human_cast_ended(main, unit, cx):
			main._solo_leg = leg_before
			return {"step": "cancelled"}
		var faces: Variant = known if known != null else await main._owner_roll(roller, int(r["faces"]), int(r["target"]), tray_kind, purpose,
			{"label": label, "what": purpose if not purpose.is_empty() else "%s dice" % kind}, AttackRecord.seat_of(resume, roller, kind))
		main._cast_on_faces = Callable()
		if _human_cast_ended(main, unit, cx):
			main._solo_leg = leg_before
			return {"step": "cancelled"}
		if faces == null:   # its table is gone: no failure, no seal, and the stage may hold another card by now
			main._solo_leg = leg_before
			_say_cut(main, unit, cx.get("human_cast"))
			return {"step": "cancelled"}
		replies.append([asked, faces])
		stood = replies.size()
		main._solo_leg = leg_before
		transcript.append({"t": "faces", "faces": faces})
		attacked = attacked or (mapped.is_empty() and kind not in MOVEMENT_KINDS)
		if _tables == table_no:   # thrown is thrown: the host has the dice before anything lands
			AttackRecord.step(main, unit, transcript, landed, {"printed": printed, "fallen": fallen, "attacked": attacked, "probes": probes, "given": {"enforce": enforce, "spot": spot}}, owing)
		if kind == "cast" and not cx.is_empty():
			_cast_thrown(main, cx, r, faces)
		elif kind == "spell_defense" and not cx.is_empty() and not (cx["cur"] as Dictionary).is_empty():
			var seen: Dictionary = (cx["cur"] as Dictionary)["hits"]   # one save die per spell hit: the outcome toast's hit count
			seen[str(r.get("owner_key", ""))] = int(seen.get(str(r.get("owner_key", "")), 0)) + faces.size()
		if beat.is_valid() and mapped.is_empty():
			await beat.call("thrown", r, faces)
	push_error("CoreActivation.drive: %s still needs dice after %d steps" % [unit.get_name(), MAX_STEPS])
	r.merge({"steps": MAX_STEPS, "core_us": core_us, "max_us": max_us}, true)
	return r


## Takes the first answer to `asked` out of `given`; null = there is none, the players say it.
static func _answered(given: Array, asked: Array) -> Variant:
	var at := given.map(func(reply: Array) -> Array: return reply[0]).find(asked)
	return given.pop_at(at)[1] if at >= 0 else null


## Whether `transcript` says the table paid the activation's pre-attack beats (`paid` entry, `beats` true): then the core does
## not resolve them, else it does (a player's door since #4316 never pays them on the table).
static func _beats_paid(transcript: Array) -> bool:
	return transcript.any(func(e: Dictionary) -> bool: return str(e.get("t", "")) == "paid" and bool(e.get("beats", false)))


## Step 42 (O21): the weapon named by the core's last shot line ("<shooter> fires <weapon> at <target> — <n> hits",
## dice.rs) among `unit`'s own weapons, for the save card; "" when no line names one.
static func _shot_weapon(unit: GameUnit, lines: Array) -> String:
	var src := unit.source_data as OPRApiClient.OPRUnit
	for i in range(lines.size() - 1, -1, -1):
		for w in src.weapons if src != null else []:
			if str((lines[i] as Dictionary)["text"]).contains(" fires %s at " % w.name):
				return w.name
	return ""


## CC-12b/12c: the core's cast legs as the door names them on the tray: [tray kind, leg]. `cast` is the die (tray kind attack,
## leg cast); every `spell_*` leg is a plain kind with leg spell (the table's own tags).
## The shadow reads the same map (`CoreShadow.CAST_KINDS`). `surprise` is the Surprise Attack burst's die: the table's tray kind attack on
## the main leg, and, like the cast legs, never the volley's (the stage and the Dangerous check skip it).
const CAST_KINDS := {"surprise": ["attack", "main"], "cast": ["attack", "cast"], "spell_attack": ["attack", "spell"],
	"spell_defense": ["defense", "spell"], "spell_morale": ["morale", "spell"],
	"spell_fearless": ["fearless", "spell"], "spell_no_retreat": ["no_retreat", "spell"]}
## What a unit rolls for its own way, and to ignore the wounds of it: no attack has begun. A Regeneration roll for a blow
## comes after the dice of that blow.
const MOVEMENT_KINDS: PackedStringArray = ["dangerous", "jump", "fall", "dash", "regeneration"]


## CC-12b: the spell of `owner_key`'s cast in the transcript (a caster casts once per activation), "?" when none.
static func _cast_spell_of(transcript: Array, owner_key: String) -> String:
	for e in transcript:
		if str((e as Dictionary).get("t", "")) == "cast" and str(e["caster"]) == owner_key:
			return str(e["spell"])
	return "?"


static var _cast_token_seq := 0
static var _cast_token_live := 0

static func _new_cast_token() -> int:
	_cast_token_live = _cast_token_seq + 1
	_cast_token_seq = _cast_token_live
	return _cast_token_live

static func _end_cast_token(token: int) -> void:
	if token > 0 and _cast_token_live == token:
		_cast_token_live = 0

static func end_cast_token() -> void:
	_cast_token_live = 0

## CC-12: the cast side of one core-driven activation: the planned casts (`report["casts"]`, plan order), the indices already
## taken (`taken`, `cur` the cast on the stage), which casts landed their effect on the table, the board's flags from before the
## activation's Dangerous test (the `pre` diff's start) and `volley`, called once the casts are over (the volley's stage opens
## then: the table's casts run in their own stages before it).
static func cast_context(main, report: Dictionary, volley: Callable = Callable()) -> Dictionary:
	var before: Dictionary = main._solo_act_flags if not main._solo_act_flags.is_empty() else main._solo_unit_flags()
	var casts: Array = report.get("casts", [])
	var caster: Variant = (casts[0] as Dictionary).get("caster") if not casts.is_empty() else null
	var session: Variant = _sessions.get((caster as GameUnit).unit_id) if caster is GameUnit else null
	var token := _new_cast_token() if not casts.is_empty() else 0
	return {"report": report, "casts": casts, "taken": [], "cur": {}, "began": false, "ended": false, "closed": false, "landed": {},
		"before": before, "volley": volley, "volley_open": false, "table": _tables, "session": session,
		"token": token}


## The cast whose show runs on the table (rings, line, toast, stage card): a table change sweeps it at once.
static var _cast_show: Dictionary = {}


## The table was replaced (load, Clear Table): the running cast's show leaves with it here - rings, line, toast, card and
## the wait behind the card - so nothing of it holds or shows on the new table.
static func sweep_cast_show(main) -> void:
	var cur: Dictionary = _cast_show
	_cast_show = {}
	if main == null:
		return
	if not cur.is_empty():
		main._solo_clear_announce(cur.get("announce", []))
		main._solo_hide_toast_gen(int(cur.get("toast", 0)))
	main._solo_stage_abort()
	if not cur.is_empty() and int(cur.get("seal", 0)) > 0:
		main._vfx_emit({"k": "seal_end", "sid": int(cur["seal"]), "o": int(SpellSeal.Outcome.CANCEL), "tg": [], "dmg": false})


## True when `cast` is over: the host is gone (`ended`), or its session is no longer `cast.began`. Says the one line (when
## `spell_name` names a closed session's wait) and emits `human_cast_resolved` once. Every wait of the cast asks it.
static func cast_ended(main, unit: GameUnit, cast: Dictionary, spell_name := "", actor_name := "") -> bool:
	if unit == null:
		return true
	if cast.is_empty():
		return false
	var closed := not cast.has("began") or not is_same(cast.get("began"), _sessions.get(unit.unit_id))
	if not bool(cast.get("ended", false)) and not closed:
		return false
	cast["ended"] = true
	if not bool(cast.get("said", false)) and spell_name != "":
		cast["said"] = true
		if main != null and main.has_method("_log_rule_event"):
			main._log_rule_event(BattleLog.Category.COMBAT, "%s: %s is not cast: its activation ended before the boost was answered. No spell token is spent" % [
				actor_name if not actor_name.is_empty() else unit.get_name(), spell_name])
	if not bool(cast.get("resolved", false)):
		cast["resolved"] = true
		if main != null and main.has_signal("human_cast_resolved"):
			main.human_cast_resolved.emit(unit)
	return true


## True when the human cast of `cx` has ended (the host is gone, or an earlier wait closed it): nothing more of it is asked,
## thrown or landed. Asked before every throw and after every reply of the cast.
static func _human_cast_ended(main, unit: GameUnit, cx: Dictionary) -> bool:
	if cx.is_empty() or not bool(cx.get("human", false)):
		return false
	var cast: Variant = cx.get("human_cast")
	if not (cast is Dictionary) or (cast as Dictionary).is_empty():
		return false
	return cast_ended(main, unit, cast, "")


## The host is gone while this machine's own cast runs (its table is only to look at now): the cast ends here, once. Its show
## leaves at once (rings, line, toast, the card and the wait behind it), its token is marked ended, the table number goes up so
## no roll it asks stands any more, and one line says why. Nothing of it lands in the copy. Harmless with no cast open and a
## second time at one break.
static func abandon_cast(main) -> bool:
	if main == null:
		return false
	var caster: GameUnit = null
	var cast: Dictionary = {}
	for id in _sessions:
		var c: Variant = (_sessions[id] as Dictionary).get("casting", {})
		if c is Dictionary and not (c as Dictionary).is_empty():
			cast = c
			caster = main.opr_army_manager.get_game_unit_by_id(str(id)) if main.opr_army_manager != null else null
			break
	if caster == null and _cast_show.is_empty():
		return false
	if not cast.is_empty() and bool(cast.get("ended", false)): return false   # this cast has ended (its line is said): a second break changes nothing
	_tables += 1
	main._table_generation += 1
	end_cast_token()
	sweep_cast_show(main)
	if not push_pick.is_empty():
		skip_push_pick()   # the cast's own push-spot wait answers skip; its rings leave with the waiter
	if caster == null: return true
	if not cast.is_empty():
		cast["ended"] = true
		cast["said"] = true
	_cut_said[caster.get_instance_id()] = true   # no later cut line for this cast either
	if main.battle_log != null:
		main.battle_log.log_event(BattleLog.Category.GENERAL,
			"%s's cast ends here: the host is gone and this table is only to look at" % caster.get_name())
	return true


## A landing or a show waited while the table was replaced (a load, Clear Table): the cast on the stage (its announce rings, line
## and toast) is swept and the stage ends here; the action is cancelled.
static func _table_gone(main, table_no: int, cur := {}) -> bool:
	if _tables == table_no:
		return false
	var announce: Array = (cur as Dictionary).get("announce", [])
	if not announce.is_empty():
		main._solo_clear_announce(announce)
	main._solo_hide_toast_gen(int((cur as Dictionary).get("toast", 0)))   # only this cast's own toast, never a newer notice
	main._solo_stage_end(int(cur.get("stage", 0)))   # only this cast's own activation: a newer one stays
	return true


## CC-12b: the cast presentation, driven by the core's lines, each looked at before it is printed. The first line tagged `cast` /
## `spell` of a caster opens that caster's first planned cast not yet taken (the core names the caster on the line,
## `line_casters`); the next cast's first `cast` line closes the one on the stage; the volley's own announce ("<unit> fires at
## ...") ends the cast leg (the spell's saves, wounds and morale lines carry the shared machinery's tags - `save`, `shoot`,
## `morale` - so the tag alone cannot say where the leg ends). The cards close where the table's do: the cast die's line closes
## "Cast roll", the spell's own lines "Effect".
static func _cast_close(main, cx: Dictionary) -> void:
	if bool(cx["closed"]):
		return
	await _cast_finish(main, cx)
	cx["closed"] = true


static func _cast_line(main, unit: GameUnit, cx: Dictionary, line: Dictionary, caster_key := "", start_models: Array = [], landed: Dictionary = {}) -> void:
	var rule := str(line["rule"])
	var text := str(line["text"])
	if bool(cx["began"]) and bool(cx.get("closed", false)) \
			and (rule == "indirect" or text.begins_with("%s fires" % unit.get_name())):
		if rule == "indirect":
			(cx["report"] as Dictionary).erase("volley_note")
		else:
			main._solo_flush_volley_note(cx["report"])   # the table's order: casts, the volley's note, then its first line
		_cast_open_volley(cx)
		return
	if bool(cx["ended"]) or bool(cx.get("closed", false)):
		return
	var is_result := text.contains(": cast roll ")   # the die's own line (rule `cast`) belongs to the cast on the stage
	var cur: Dictionary = cx["cur"]
	if not cur.is_empty() and bool(cur.get("result", false)) and not bool(cur.get("roll_card", false)):
		cur["roll_card"] = true
		await main._solo_stage_phase("Cast roll")
		if _table_gone(main, int(cx.get("table", _tables)), cur):
			return
	if rule != "cast" and rule != "spell":
		if not cur.is_empty():
			var wound := CAST_WOUND_LINE.search(text)   # the spell damage's landed wounds, for the outcome toast
			if wound != null:
				(cur["wounds"] as Dictionary)[wound.get_string(1)] = int(wound.get_string(2))
		return   # an effect line of the cast on the stage: it joins that card
	var casts: Array = cx["casts"]
	var taken: Array = cx["taken"]
	var known := false
	var idx := -1
	for i in casts.size():
		var caster: Variant = (casts[i] as Dictionary).get("caster")
		if caster_key.is_empty() or not (caster is GameUnit) or (caster as GameUnit).unit_id != caster_key:
			continue
		known = true
		if idx < 0 and not taken.has(i):
			idx = i
	if not known:
		var why := ("Cast line names a caster outside the plan (%s): %s" % [caster_key, text]) if not caster_key.is_empty() \
			else ("Cast line has no caster: %s" % text)
		push_warning(why)
		if main.has_method("_log_rule_event"):
			main._log_rule_event(BattleLog.Category.GENERAL, why, main._solo_is_ai_unit(unit))
		return
	if not cur.is_empty() and rule == "cast" and not is_result and (bool(cur.get("rolled", false)) or bool(cur.get("fizzle", false))):
		var step_landings: Array = cx.get("step_landings", [])
		var share: int = int(cx.get("step_cast_landings", -1))   # no mark (share < 0): the reply stops at the next cast's cast die, so its landings are only those of casts already resolved
		await land_step(main, unit, step_landings if share < 0 else step_landings.slice(0, share), start_models, landed)
		if _table_gone(main, int(cx.get("table", _tables)), cur):
			return   # the table was replaced while the landing waited: no _cast_finish and no next caster
		await _cast_finish(main, cx)
		cur = {}
	if cur.is_empty():
		if idx < 0 or _tables != int(cx.get("table", _tables)):   # no next caster's stage on a replaced table
			return
		taken.append(idx)
		cx["began"] = true
		cur = {"idx": idx, "announce": [], "seal": 0, "rolled": false, "success": false, "hits": {}, "wounds": {}, "before": {}}
		cx["cur"] = cur
		_cast_show = cur
		var c: Dictionary = casts[idx]
		var acting: Variant = c.get("caster_unit", c["caster"])
		cur["stage"] = main._solo_stage_begin("%s casts %s" % [cast_actor_name(c["caster"], acting),
			str(c.get("name", "?"))])
	if is_result:
		cur["result"] = true
	elif text.contains(" fizzles ") and text.contains("no target remains"):
		cur["fizzle"] = true


## The core's "<target> takes N wound(s) (a/b)" line of a spell's damage.
static var CAST_WOUND_LINE := RegEx.create_from_string("^(.+) takes (\\d+) wounds? \\(")


## The planned cast on the stage: its cast dict, its caster, the targets that still stand.
static func _cast_of(cx: Dictionary) -> Dictionary:
	var cur: Dictionary = cx["cur"]
	return (cx["casts"] as Array)[int(cur["idx"])] if not cur.is_empty() else {}


static func _cast_targets(c: Dictionary) -> Array:
	return (c.get("targets", []) as Array).filter(func(t: Variant) -> bool: return t is GameUnit and not SoloController.unit_gone(t as GameUnit))


static func _name_cast_caster(cx: Dictionary, r: Dictionary) -> void:
	var cur: Dictionary = cx.get("cur", {})
	var caster: Variant = _cast_of(cx).get("caster")
	if cur.is_empty() or not (caster is GameUnit):
		return
	if not (caster as GameUnit).caster_group_eligible():
		return
	var model := int(r.get("caster_model", -1))
	cur["caster"] = model - 1 if model > 0 else -1


## CC-12b: before the cast die is thrown (the table: announce markers, the seal, the "needs" line, then the "Cast" card).
## CC-14a: once per cast - a foe's interference choice shows it first (the table asks the foe after the card), the die finds it done.
static func _cast_throw(main, cx: Dictionary) -> void:
	var c := _cast_of(cx)
	var targets := _cast_targets(c)
	if c.is_empty() or targets.is_empty() or bool((cx["cur"] as Dictionary).get("thrown", false)):
		return
	var cur: Dictionary = cx["cur"]
	cur["thrown"] = true
	for t in targets:
		(cur["before"] as Dictionary)[(t as GameUnit).unit_id] = main._solo_combined_alive(t)
	var name := str(c.get("name", "?"))
	var entry: Dictionary = c.get("spell", {})
	var acting: Variant = c.get("caster_unit", c["caster"])
	var actor := cast_actor_name(c["caster"], acting)
	cur["announce"] = main._solo_show_attack_announce(acting, targets[0], "casts %s at" % name, false, actor,
		cast_target_names([targets[0]]))
	cur["toast"] = main._solo_toast_gen
	cur["seal"] = main._vfx_seal_begin(c["caster"], entry, entry.get("effect", {}), name)
	await main._solo_stage_phase("Cast", SoloController.Pace.ANNOUNCE)


## Exact army-book effect text for `spell_name` cast by `caster` (from `OPRArmyManager.get_spells_for_unit`).
## Returns "" when missing so callers fall back to the spell name only (no hand-written short forms).
static func spell_book_text(main, caster: GameUnit, spell_name: String) -> String:
	if main == null or caster == null or spell_name.is_empty():
		return ""
	var am = main.get("opr_army_manager")
	if am == null or not am.has_method("get_spells_for_unit"):
		return ""
	var want := spell_name.strip_edges().to_lower()
	for sp in am.get_spells_for_unit(caster):
		if not (sp is Dictionary):
			continue
		var d := sp as Dictionary
		if str(d.get("name", "")).strip_edges().to_lower() == want:
			var t := str(d.get("effect", "")).strip_edges()
			if not t.is_empty():
				return t
	return ""


static func _cast_spell_book_text(main, c: Dictionary) -> String:
	var spell_name := str(c.get("name", ""))
	var desc := spell_book_text(main, c.get("caster") as GameUnit, spell_name)
	if desc.is_empty() and c.get("caster_unit") is GameUnit:
		desc = spell_book_text(main, c.get("caster_unit") as GameUnit, spell_name)
	return desc


## Appends the spell's exact army-book text to the cast's "— needs <target>+ (...)" battle-log line
## before any interference token is spent or declined. Unchanged when no army-book text exists.
static func _append_cast_spell_text(main, cx: Dictionary, text: String) -> String:
	if not text.contains(" — needs "):
		return text
	var c := _cast_of(cx)
	if c.is_empty():
		return text
	var desc := _cast_spell_book_text(main, c)
	if desc.is_empty():
		return text
	return "%s — %s" % [text, desc]


## CC-14b: what the foe's dialog shows about the cast on the stage: caster, spell, targets, the base target after the casting net
## (conduit mod included), boost, and the spell's army-book effect text when present. {} when no cast is on the stage.
static func _interference_context(main, cx: Dictionary) -> Dictionary:
	var c := _cast_of(cx)
	if c.is_empty():
		return {}
	var caster: GameUnit = c["caster"]
	var base := int(c.get("base_target", 4))   # the planner always sets it; 4 is the book's base cast target
	var conduit := int(main.solo_controller.caster_conduit(caster).get("mod", 0))
	var acting: Variant = c.get("caster_unit", caster)
	var ctx := {"caster": cast_actor_name(caster, acting),
		"spell": str(c.get("name", "?")), "targets": cast_target_names(_cast_targets(c)),
		"base": int(SoloController.caster_casting_net(caster, conduit, base)["target"]), "boost": int(c.get("boost", 0))}
	var desc := _cast_spell_book_text(main, c)
	if not desc.is_empty():
		ctx["effect_text"] = desc
	return ctx


## The first of `payers` (the core's rows: [unit key, most it gives]) who cannot give its part of `n` tokens any more, by name: they are spent,
## or its last model has fallen; "The caster" once its unit has left the table. "" = everybody can.
static func payer_gone(main, payers: Array, n: int) -> String:
	for pay: Array in payers:
		var take := mini(int(pay[1]), n)
		var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(pay[0]))
		if take > 0 and (gu == null or gu.casts_current < take \
				or main.opr_army_manager.get_game_unit_by_id(str(pay[0]).trim_suffix("+")).get_alive_count() == 0):   # "+": its second pool
			return "The caster" if gu == null else gu.get_name()
		n -= take
	return "" if n == 0 else "The caster"


## CC-14a: a foe's interference answer `n`: the tokens leave the pool's units the way the core takes them and the table
## did (in the pool's list order, nearest first = the planner's `_draw_aura_tokens`), every machine hears of it, and the seal dims.
## Done at the answer, so the core's end counts (`land_delta`'s casts check) agree with the table's.
static func _land_interference(main, cx: Dictionary, payers: Array, n: int) -> void:
	var left := n
	for pay in payers:
		var gu = main.opr_army_manager.get_game_unit_by_id(str((pay as Array)[0]))
		var take := mini(int((pay as Array)[1]), left)
		if gu is GameUnit and take > 0:
			(gu as GameUnit).spend_caster_points(take)
			if main.network_manager != null and main.network_manager.has_method("broadcast_unit_casts"):
				main.network_manager.broadcast_unit_casts(gu)
			left -= take
	var cur: Dictionary = cx.get("cur", {})
	if n > 0 and not cur.is_empty() and int(cur.get("seal", 0)) > 0:
		main._vfx_emit({"k": "seal_dim", "sid": int(cur["seal"])})


## CC-12b: after the cast die: the core's own target number reads the face as the table does; the seal ends with the outcome.
static func _cast_thrown(main, cx: Dictionary, r: Dictionary, faces: Array, lock_only := false) -> void:
	var cur: Dictionary = cx["cur"]
	if cur.is_empty():
		return
	cur["rolled"] = true
	var success := not faces.is_empty() and DiceRules.is_success(int(faces[0]), int(r["target"]), 0)
	cur["success"] = success
	var c := _cast_of(cx)
	var caster: Variant = c.get("caster")
	# The lock is written only when a cast die lies on the table and the activation that threw it still runs; an empty
	# throw locks nothing, and a table replaced while the die rolled leaves no lock on the new one.
	if caster is GameUnit and (caster as GameUnit).caster_group_eligible() and not faces.is_empty() \
			and _cast_activation_runs(main, cx, caster as GameUnit):
		var unit := caster as GameUnit
		var bearer := int(cur.get("caster", -1))
		if bearer < 0:
			if not lock_only:
				var why := "Caster Group: %s cast and the core named no caster; the lock stays open" % unit.get_name()
				push_warning(why)
				if main.has_method("_log_rule_event"):
					main._log_rule_event(BattleLog.Category.GENERAL, why, main._solo_is_ai_unit(unit))
		else:
			var pick := unit.caster_group_pick()
			if bearer != int(pick[0]) or not bool(pick[1]):
				main._sync_unit_property(unit, "caster_pick", [bearer, true])
	if lock_only: return
	if int(cur["seal"]) > 0:
		main._vfx_emit({"k": "seal_end", "sid": int(cur["seal"]), "o": int(SpellSeal.Outcome.SUCCESS if success else SpellSeal.Outcome.FAIL),
			"tg": _cast_targets(c).map(main._vfx_unit_eye).filter(func(e: Vector3) -> bool: return e != Vector3.INF) if success else [],
			"dmg": str(((c.get("spell", {}) as Dictionary).get("effect", {}) as Dictionary).get("kind", "")) == "damage"})


## Whether the activation that threw this cast still runs: the same table, the unit still on it, the cast token
## still live (not ended by the next cast context, close_session, reset_all or AI body end / activation start),
## and the same player session for a person's unit.
static func _cast_activation_runs(main, cx: Dictionary, unit: GameUnit) -> bool:
	if bool(cx.get("ended", false)) or int(cx.get("token", 0)) <= 0:
		return false
	if _tables != int(cx.get("table", -1)) or main.opr_army_manager.get_game_unit_by_id(unit.unit_id) != unit:
		return false
	if int(cx["token"]) != _cast_token_live:
		return false
	return main._solo_is_ai_unit(unit) or is_same(_sessions.get(unit.unit_id), cx.get("session"))


## CC-12b: the cast on the stage is over: its "Cast roll" card, the effect (a hit buff / debuff lands on the table now,
## `land_cast_effect`: the table's own lines and token) and its "Effect" card, then the outcome toast and the stage's end.
## A fizzle closes after its "Cast" card, as the table's does.
static func _cast_finish(main, cx: Dictionary) -> void:
	var shown: Dictionary = cx["cur"]
	await _cast_finish_show(main, cx)
	if is_same(_cast_show, shown): _cast_show = {}


static func _cast_finish_show(main, cx: Dictionary) -> void:
	var cur: Dictionary = cx["cur"]
	if cur.is_empty():
		return
	cx["cur"] = {}
	var table_no := int(cx.get("table", _tables))
	var c: Dictionary = (cx["casts"] as Array)[int(cur["idx"])]
	var name := str(c.get("name", "?"))
	var caster: GameUnit = c["caster"]
	var acting: Variant = c.get("caster_unit", caster)
	var actor := cast_actor_name(caster, acting)
	if bool(cur.get("fizzle", false)):
		await main._solo_stage_phase("Cast")
		if _table_gone(main, table_no, cur):
			return
		main._solo_stage_end(int(cur.get("stage", 0)))
		return
	var effect: Dictionary = (c.get("spell", {}) as Dictionary).get("effect", {})
	var success := bool(cur["success"])
	if not bool(cur.get("roll_card", false)):
		await main._solo_stage_phase("Cast roll")
		if _table_gone(main, table_no, cur):
			return
	if not success:
		main._solo_clear_announce(cur["announce"])
		await main._solo_show_outcome("%s fails to cast %s" % [actor, name], cur)
		if _table_gone(main, table_no, cur):
			return
		main._solo_stage_end(int(cur.get("stage", 0)))
		return
	if str(effect.get("kind", "")) != "damage":
		land_cast_effect(main, cx, int(cur["idx"]))
	else:
		for t in c.get("targets", []):   # the table's toast after each target's damage
			var hits := int((cur["hits"] as Dictionary).get((t as GameUnit).unit_id, 0))
			if hits <= 0:
				continue
			var landed := int((cur["wounds"] as Dictionary).get((t as GameUnit).get_name(), 0))
			var lost: int = int((cur["before"] as Dictionary).get((t as GameUnit).unit_id, 0)) - main._solo_combined_alive(t)
			await main._solo_show_outcome("%s: %d hit%s → %d wound%s land — %s loses %d model%s" % [
				name, hits, ("" if hits == 1 else "s"), landed, ("" if landed == 1 else "s"), cast_target_names([t]), lost,
				("" if lost == 1 else "s")], cur)
			if _table_gone(main, table_no, cur):
				return
	await main._solo_stage_phase("Effect")
	if _table_gone(main, table_no, cur):
		return
	main._solo_clear_announce(cur["announce"])
	await main._solo_show_outcome("%s resolves %s" % [actor, name], cur)
	if _table_gone(main, table_no, cur):
		return
	main._solo_stage_end(int(cur.get("stage", 0)))


## CC-12a: a hit buff / debuff / other non-damage cast takes effect on the table, once: the table's own announce line,
## its spell record and token on every standing target (`_solo_announce_spell_effect`, `_solo_place_spell_tokens`) - the table
## rebuilds the effect from ITS spell entry, the core only said it landed. The cast presentation lands it as the cast resolves
## (before the volley's first die, as the table's order); `_land_spell_buffs` lands what the delta names and nothing did yet.
static func land_cast_effect(main, cx: Dictionary, idx: int) -> void:
	var landed: Dictionary = cx["landed"]
	if landed.has(idx):
		return
	landed[idx] = true
	var c: Dictionary = (cx["casts"] as Array)[idx]
	var targets := _cast_targets(c).map(chain_holder)   # an empty unit's spell stands on its living Hero, as the core lands it
	if targets.is_empty():
		return
	var caster: GameUnit = c["caster"]
	var name := str(c.get("name", "?"))
	var spell_effect: Dictionary = (c.get("spell", {}) as Dictionary).get("effect", {})
	if spell_token_drain(name, str(spell_effect.get("kind", ""))) > 0:
		return   # instantaneous token loss is applied and logged directly by the rules core
	var effect := cast_effect_of(name, spell_effect, AiActRecorder.rules_epoch)
	main._solo_announce_spell_effect(caster, name, effect, targets, core_resolves_cast(name, str(spell_effect.get("kind", ""))))
	var placed := effect.duplicate()
	placed.merge(SoloController.spell_duration(main.opr_army_manager, caster, name, effect), true)
	main._solo_place_spell_tokens(name, targets, placed)


## The effect a landed spell leaves on the table: the spell entry's own, and for a marked-target spell (Coordinated Aggression,
## Ancestral Guidance, Berserker Frenzy; `NmlCore.marked_target_grant`) the attackers-side once-record the core's cast placed,
## in the grant's own scope (`NmlCore.marked_target_scope`: shooting, or melee for the melee mark).
static func cast_effect_of(spell_name: String, effect: Dictionary, rules_epoch: int) -> Dictionary:
	var terrain := str(rules_core().terrain_mark(spell_name, rules_epoch))
	if not terrain.is_empty():   # EPOCH_184_TRAY_TERRAIN_MARK: the terrain once-mark the core's cast placed
		return effect.merged({"grants_rule": terrain, "duration": "once", "once": true}, true)
	var ap: Dictionary = rules_core().utility_ap_once(spell_name, rules_epoch)
	if not ap.is_empty():   # EPOCH_186_TRAY_AP_ONCE: the own-weapon AP once-record, its number from the core
		return effect.merged({"modifier": {"ap_mod": int(ap["ap_mod"])}, "scope": str(ap["scope"]), "duration": "once", "once": true}, true)
	var grant := str(rules_core().marked_target_grant(spell_name, rules_epoch))
	if grant.is_empty():
		return effect
	var scope := str(rules_core().marked_target_scope(grant))
	return effect.merged({"grants_rule": grant, "scope": scope, "beneficiary": "attackers", "duration": "once",
		"once": true}, true)


## CC-12b: the volley's stage opens once the cast leg is over (the table's casts run in their own stages before it), BEFORE the
## volley's first line is printed. Once per activation.
static func _cast_open_volley(cx: Dictionary) -> void:
	if bool(cx["volley_open"]):
		return
	cx["volley_open"] = true
	if (cx["volley"] as Callable).is_valid():
		(cx["volley"] as Callable).call()


## CC-12a/12c: the cast leg is over and its casualties have landed (the next roll is the volley's, or the core is done): the
## caster discs show the spent tokens, and the leg's `pre` block is written - the units the casts changed, so the replay gates
## start the core from the state the volley started from. Once per activation.
## A Shaken a spell's morale test left lands with the delta, after a volley's `pre`: the block misses it (known gap).
static func _cast_leg_end(main, cx: Dictionary) -> void:
	if bool(cx["ended"]):
		return
	cx["ended"] = true
	_end_cast_token(int(cx.get("token", 0)))
	main._solo_refresh_caster_markers()
	var before: Dictionary = main._solo_act_flags if not main._solo_act_flags.is_empty() else cx["before"]
	main._solo_act_flags = {}
	if not bool(cx.get("human", false)):   # a player's cast writes no AI `pre` block
		main._solo_record_pre_leg(before)
	_cast_open_volley(cx)


## Step 43: the AI volleys the core resolved and the ones it refused (the AI smoke resets and reads them).
static var ai_runs := 0


## Test seam (D-PAR3 15a): false leaves `paid{start}` out of the AI transcript - the control that shows the double pool roll it prevents.
static var start_paid_input := true
static var ai_refusals := 0


## Index each member's local models in core order for the picker and for applying its answer.
static func reanimation_models(unit: GameUnit, alive_slots: Dictionary, dead_pools: Dictionary) -> void:
	for m_u in [unit] + unit.get_attached_heroes():
		var gu := m_u as GameUnit
		if gu == null:
			continue
		var al: Array = []
		var dp: Array = []
		for m in gu.models:
			var mi := m as ModelInstance
			if mi.is_alive and mi.node != null and is_instance_valid(mi.node):
				al.append(mi)
			elif not mi.is_alive:
				dp.append(mi)
		alive_slots[gu.unit_id] = al
		dead_pools[gu.unit_id] = dp

## one-core-reanimation (2.1 / 2.3): resolve the activation start (Reanimation) through `step_activation` `[begin, start]`.
## Returns `{"acted": bool}` (true when a pool die was rolled or any model/wound was restored, so Activate locks Cancel).
static func run_start(main, unit: GameUnit) -> Dictionary:
	if unit == null or main.opr_army_manager == null or main.solo_controller == null:
		return {"acted": false}
	unit = main._solo_combat_unit(unit)
	if unit == null or main.opr_army_manager.game_phase != OPRArmyManager.GamePhase.PLAYING:
		return {"acted": false}
	var cur_round: int = main.opr_army_manager.current_round
	if not reanimation_round_open(int(unit.unit_properties.get("reanimated_round", -1)), cur_round):
		return {"acted": false}
	if not _carries_reanimation_chain(unit):
		return {"acted": false}
	var h := capture(main)
	if h == 0:
		return {"acted": false}
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	var enforce: bool = main.object_manager._strict_movement_enforced() if main.object_manager != null else false
	var ai: bool = main._solo_is_ai_unit(unit)
	var alive_slots := {}
	var dead_pools := {}
	reanimation_models(unit, alive_slots, dead_pools)
	var t: Array = [{"t": "begin"}, {"t": "start"}]
	var rolled := false
	var successes := 0
	var acted := false
	var outcome := {}
	var mark := start_mark(unit)
	var standalone := mark.is_empty()
	if standalone: mark = begin_start_mark(main, unit)
	for _step in 8:
		if not start_mark_live(main, unit, mark): break
		var inputs := t
		if not main._solo_batch and not main._solo_both_ai:
			var probes := reanimation_probes(main, unit, t)
			if not probes.is_empty():
				inputs = t + probes.map(func(pid: String) -> Dictionary: return {"t": "choice", "id": pid, "option": ""})
		var r: Dictionary = core.step_activation(h, unit.unit_id, inputs, enforce)
		var kind_step := str(r.get("step", ""))
		if kind_step == "need_roll":
			rolled = true
			var target := int(r.get("target", 5))
			var label: String = "AI (%s)" % unit.get_name() if ai else main._roller_label(unit)
			var purpose := "Reanimation: %d+ restores models/wounds" % target
			var faces: Variant = await main._owner_roll(unit, int(r.get("faces", 0)), target, "attack", purpose,
				{"label": label, "what": purpose})
			if faces == null: continue   # a gone table: the loop's head ends it
			successes = faces.filter(func(f: Variant) -> bool: return DiceRules.is_success(int(f), target, 0)).size()
			t.append({"t": "faces", "faces": faces})
			continue
		if kind_step == "need_choice":
			var id := str(r.get("id", ""))
			var options: Array = r.get("options", [])
			var answer: String = await main._owner_choice(unit, id, options, choice_purpose(id),
				successes, {"spots": core.revive_spots(h, unit.unit_id)})
			if not answer_fits(id, options, answer):
				answer = "auto"
			t.append({"t": "choice", "id": id, "option": answer})
			continue
		if kind_step == "refused":
			if not t.is_empty() and str((t[-1] as Dictionary).get("t", "")) == "choice" \
					and str((t[-1] as Dictionary).get("option", "")) != "auto":
				main._log_rule_event(BattleLog.Category.COMBAT,
					"Reanimation: %s — falling back to automatic allocation" % str(r.get("reason", "choice refused")), ai)
				(t[-1] as Dictionary)["option"] = "auto"
				continue
			push_error("CoreActivation.run_start: %s refused %s" % [unit.get_name(), r])
			break
		if kind_step == "done":
			if int(r.get("handle", 0)) != 0:
				core.release(int(r["handle"]))
			# A fallen aura is the start's only line. Report it once across retries.
			var repeated := bool(r["aura_ended"]) and bool(unit.unit_properties.get("reanimation_aura_ended", false))
			if r["aura_ended"]:
				unit.unit_properties["reanimation_aura_ended"] = true
			for line in [] if repeated else r.get("lines", []):
				var txt := str((line as Dictionary).get("text", ""))
				main._log_rule_event(int((line as Dictionary).get("category", BattleLog.Category.COMBAT)),
					txt, ai, str((line as Dictionary).get("detail", "")))
			var landed := _land_reanimation(main, unit, r.get("revived", []), r.get("healed", []), alive_slots, dead_pools)
			if rolled or bool(r["shaken_skip"]) or not landed.restored.is_empty():
				unit.unit_properties["reanimated_round"] = cur_round
				outcome["reanimation"] = landed.restored
			acted = rolled or int(landed["models"]) > 0 or int(landed["wounds"]) > 0
			break
		push_error("CoreActivation.run_start: %s unexpected step %s" % [unit.get_name(), r])
		break
	core.release(h)
	if standalone: finish_start_mark(main, unit, mark)
	outcome["acted"] = acted or rolled
	return outcome


## Snap a world point onto the table surface height (the surface provider the solo controller carries).
static func surface_snap(main, p: Vector3) -> Vector3:
	var sy: Callable = main.solo_controller.surface_y_provider if main.solo_controller != null else Callable()
	return Vector3(p.x, float(sy.call(Vector2(p.x, p.z))), p.z) if sy.is_valid() else p


## Land `done["healed"]` and `done["revived"]` from `step_activation` `Start` onto the live table models.
## Each revived entry names its casualty (`dead`: the ordinal among the unit's casualties at the start, `dead_pools[unit][dead]`):
## the door lands exactly that model and picks none itself; an entry without a valid name is a defect (push_error, skipped).
## Collect final wounds and loose positions for a single start message. The tray places its own members.
static func _land_reanimation(main, unit: GameUnit, revived: Array, healed: Array,
		alive_slots: Dictionary, dead_pools: Dictionary) -> Dictionary:
	var restored: Array = []
	var models_back := 0
	var wounds_back := 0
	for item in healed:
		var d := item as Dictionary
		var uid := str(d.get("unit", ""))
		var slot := int(d.get("slot", -1))
		var al: Array = alive_slots.get(uid, [])
		if slot < 0 or slot >= al.size():
			continue
		var m := al[slot] as ModelInstance
		var before_w := m.wounds_current
		m.wounds_current = clampi(int(d.get("wounds_left", m.wounds_current)), 1, maxi(m.wounds_max, 1))
		main.opr_army_manager.refresh_regiment_pool(uid)
		wounds_back += maxi(m.wounds_current - before_w, 0)
		if main.radial_menu_controller != null:
			main.radial_menu_controller._update_wound_marker(m)
		restored.append([uid, m.model_index, m.wounds_current, null])
	var landed_dead := {}
	for item in revived:
		var d := item as Dictionary
		var uid := str(d.get("unit", ""))
		var gu := main.opr_army_manager.game_units.get(uid) as GameUnit
		var dp: Array = dead_pools.get(uid, [])
		if gu == null or dp.is_empty():
			continue
		var w := int(d.get("wounds", 1))
		var k := int(d.get("dead", -1))
		var landed_k: Array = landed_dead.get(uid, [])
		if k < 0 or k >= dp.size() or landed_k.has(k):
			push_error("CoreActivation._land_reanimation: %s revived entry names no fallen model: %s" % [uid, d])
			continue
		landed_k.append(k)
		landed_dead[uid] = landed_k
		var m := dp[k] as ModelInstance
		if main.radial_menu_controller != null:
			main.radial_menu_controller._revive_single_model(m, gu, false)
		else:
			m.reset_wounds()
		m.wounds_current = clampi(w, 1, maxi(m.wounds_max, 1))
		m.is_alive = true
		main.opr_army_manager.refresh_regiment_pool(uid)
		var in_regiment: bool = m.node != null and is_instance_valid(m.node) and m.node.has_meta(RegimentTray.MEMBER_META)
		if not in_regiment and m.node != null and is_instance_valid(m.node):
			m.node.global_position = surface_snap(main, d["at"] as Vector3)
		models_back += 1
		wounds_back += maxi(m.wounds_current - 1, 0)
		if main.radial_menu_controller != null:
			main.radial_menu_controller._update_wound_marker(m)
		var at = m.node.global_position if not in_regiment and is_instance_valid(m.node) else null
		restored.append([uid, m.model_index, m.wounds_current, at])
	if models_back > 0 or wounds_back > 0:
		main._solo_rule_float(unit, "Reanimation +%d" % (models_back + wounds_back), Color(0.5, 1.0, 0.6))
	return {"models": models_back, "wounds": wounds_back, "restored": restored}

## The success target the tray stamps on a Dangerous test's roll (`sim.rs` DANGEROUS_TARGET): a 1 wounds, never a 6.
const DANGEROUS_TARGET := 6


## P4.D-19: the core and the table disagree about the Dangerous test of an activation the core took (the table's report
## names dice the core did not roll): a defect, counted here and reported. The test is not repaired after the fact.
static var dangerous_mismatches := 0


static func _dangerous_mismatch(unit: GameUnit, dice: int, why: String) -> void:
	dangerous_mismatches += 1
	push_error("CoreActivation.run_ai: %s - the table reported a Dangerous test of %d dice, the core did not roll it: %s" % [
		unit.get_name(), dice, why])


## P4.D-37: the activation_level group (core_slice_allow.json): a unit whose rules fire when it moves through an enemy
## (a Strafing weapon, Crossing Attack). The core's activation resolves them from the trails it is handed, in its
## pre-attack slots. Both doors take both: a player's bearer strikes with the activation's Fire / End (`human_strafing`
## leaves a Strafing strike to the core; the table never rolled Crossing Attack for a player's unit).
const MOVE_THROUGH := ["Strafing", "Crossing Attack"]


static func _joined_strike(gu: GameUnit) -> bool:
	return AiActRecorder.rules_epoch >= 199 and not gu.get_attached_heroes().is_empty() and RulesRegistry.system_of_unit(gu) in ["gf", "aof"]


## A joined weapon can reach only the enemies its bearer moved over. The host still owns the strike.
static func _strike_bearers(gu: GameUnit, rules := ["Strafing"]) -> Array:
	var members: Array = [gu]
	if _joined_strike(gu):
		members.append_array(gu.get_attached_heroes())
	return members.filter(func(m) -> bool: return m is GameUnit and m.get_alive_count() > 0 and CoreSlice.carries(m, rules))


static func moves_through(gu: GameUnit) -> bool:
	return CoreSlice.carries(gu, MOVE_THROUGH) or (_joined_strike(gu) and not _strike_bearers(gu).is_empty())


## The actions the AI door takes: every Hold, Advance, and Rush (Charges use `run_ai_charge`).
static func takes_action(_unit: GameUnit, kind: int, _casting := false) -> bool:
	return kind in [AiDecision.Action.HOLD, AiDecision.Action.ADVANCE, AiDecision.Action.RUSH]


## P4.D-19: does the AI body hand this activation to the core? A board was captured for it before its move, the tray
## exists, the action is one the door takes (`takes_action`), and the unit is plain. True = the activation's Dangerous test
## and the end morale from its wounds are the core's: the body rolls neither (see `run_ai`'s `owns_dangerous`).
## C-19 (deny mode): a casting activation IS taken here (including chains carrying pre-attack beats or a Surprise Attack), but the
## body probes the casts (`probe_casts`) before it pays or resolves anything, so a caster the Dangerous test kills never casts.
## `run_ai`'s "cast" clause still refuses a casting report it was handed without the probe's mark; the body never does that.
## D-PAR3 15b: a capture taken after the table moved `gu` puts it and its joined heroes back on each model's route start
## (`last_move_paths`), so the transcript's placement replays the move through the core's move check. After a player's drag
## that is where the open activation's own board has each model, the spot its trail begins at; the move ledger speaks only
## for a model that board does not know. A model without either stays. Stamps and latches stay the table's (fd_paid_brief.md (iii)).
## `walked`: the last way is the one this unit has just walked (the computer's activation, an Auto charge). A person's own drag
## never reads it: the computer, or this unit's Auto button a round before, may have left it.
static func _start_spots(main, gu: GameUnit, walked: bool) -> Dictionary:
	var start := _path_starts(main.solo_controller) if walked else {}
	if start.is_empty():
		var ledger: Dictionary = main._human_charge_starts(gu)
		var own := gu.get_alive_models_with_attached()
		for m in own:
			if m.node != null and ledger.has(int(m.node.get_meta("network_id", 0))):
				var v: Vector2 = ledger[int(m.node.get_meta("network_id", 0))]
				start[m] = Vector3(v.x, m.node.global_position.y, v.y)
		for e: Dictionary in (_sessions.get(gu.unit_id, {}) as Dictionary).get("start_models", []):
			if e["model"] in own:   # every other unit is read where it stands now
				start[e["model"]] = e["at"]
	return start


## `capture_sc` with the models of `start` standing on those spots while it reads the table, so a board of the move's start
## carries the SIGHT from there too, not only the positions (Instinctive's closest VALID target). They are back on return.
static func _capture_standing_on(sc: SoloController, start: Dictionary, stamp := Callable(), viewer := -1) -> int:
	return at_rest(sc, _standing_on.bind(sc, start, stamp, viewer))


static func _standing_on(sc: SoloController, start: Dictionary, stamp: Callable, viewer: int) -> int:
	var back := {}
	for m: ModelInstance in start:
		if m.node != null:
			back[m] = m.node.global_position
			m.node.global_position = start[m]
	var h := capture_sc(sc, stamp, viewer)
	for m: ModelInstance in back:
		m.node.global_position = back[m]
	return h


## A Rush may have no later step. Share the pivot when the computer lands.
static func log_move_notes(main) -> void:
	for note in main.solo_controller.board_clamp_notes:
		if str(note).begins_with("Pivot:"):
			main._log_rule_event(BattleLog.Category.MOVEMENT, str(note), true)
		else:
			main.battle_log.log_event(BattleLog.Category.GENERAL, str(note), true)


## Only the acting regiment can replay this move. The paid trails can start after a free turn.
static func _ai_block(sc, unit: GameUnit) -> Dictionary:
	if sc is SoloController and sc.last_move_block.get("unit") == unit:
		return sc.last_move_block
	return {}


## {model: where its last move started}.
static func _path_starts(sc: SoloController) -> Dictionary:
	var start := {}
	for p in sc.last_move_paths:
		if not ((p as Dictionary)["path"] as Array).is_empty():
			start[p["model"]] = (p["path"] as Array)[0]
	return start


## `gu`'s chain in the captured `plain` board, each model on its `start` spot (else where it stands).
static func _put_on(plain: Dictionary, gu: GameUnit, start: Dictionary) -> void:
	for u in [gu] + gu.get_attached_heroes():
		var key := str((u as GameUnit).unit_id)
		if not (plain["units"] as Dictionary).has(key):
			continue
		var at: Array = []
		for m in (u as GameUnit).models:
			if m.is_alive and m.node != null:
				at.append(start.get(m, m.node.global_position))
		plain["units"][key]["positions"] = BattleSim._plain_vec3s(at)


## A chain member whose once-per-game Surprise Attack burst is still unspent. An activation the core takes leaves that burst to the
## core's one call (main.gd sets `report["core_surprise"]`, `ai_transcript` sends `paid {surprise: false}`): the core fires it at the
## activation start, from the board captured before the move ("the first time this unit is activated", D-PAR1).
static func surprise_due(main, unit: GameUnit) -> bool:
	return ([unit] + unit.get_attached_heroes()).any(func(u) -> bool: return main.solo_controller.surprise_attack_bearer_ready(u))


## D-PAR3 15b: the table paid the activation's start, Dangerous test, casts and beats (`takes_ai_activation` said no) and the
## volley may still be the core's: the body recaptures the board right before it.
static func recapture_due(main, unit: GameUnit, report: Dictionary, target: GameUnit) -> bool:
	return target != null and bool(report.get("table_paid", false)) and main._solo_core_ai_h != 0 and is_plain(unit)


static func takes_ai_activation(main, unit: GameUnit, report: Dictionary) -> bool:
	var casts: Array = report.get("casts", [])
	var takes: bool = main._solo_core_ai_h != 0 and main.dice_roller_control != null and is_plain(unit) \
		and takes_action(unit, int(report.get("action", -1)), not casts.is_empty())
	if takes and moves_through(unit) and not main.solo_controller.last_move_paths.is_empty() \
			and not crossed_plain(main, unit, chords_of(main.solo_controller.last_move_paths, unit)):
		report["through_refused"] = true   # P4.D-37c: the decision is made once, here; `run_ai` honours it after the table struck
		return false
	return takes


## The planner's walked paths ({"model", "path"}) as the core's strike legs: one start-to-end leg per model that moved.
static func chords_of(paths: Array, unit: GameUnit) -> Array:
	if _joined_strike(unit) and not _strike_bearers(unit).is_empty():
		var armed: Array = []
		for member: GameUnit in _strike_bearers(unit, MOVE_THROUGH):
			armed.append_array(member.get_alive_models())
		paths = paths.filter(func(p: Dictionary) -> bool: return p["model"] in armed)
	return paths.filter(func(p: Dictionary) -> bool: return (p["path"] as Array).size() >= 2).map(
		func(p: Dictionary) -> Array: return [(p["path"] as Array)[0], (p["path"] as Array)[-1]])


## P4.D-37c: every enemy the core's strike legs (`chords`: one start-to-end leg per model) cross is a plain target. The core strikes
## what those legs cross with the rules it ports; the slice vouches only for units it lists, so any other crossed enemy
## (even one the strike would not pick) leaves the strike to the table, as before.
static func crossed_plain(main, gu: GameUnit, chords: Array, human := false) -> bool:
	for e in main.solo_controller._side_units(main.solo_controller.enemy_slot_of(gu)):
		var eu := e as GameUnit
		if eu == null or SoloController.unit_gone(eu) or SoloController.off_field(eu) or eu.is_attached():
			continue
		var crossed: Array = eu.get_alive_models_with_attached() \
			if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS else eu.models
		if trails_cross_bases(chords, crossed) and not (is_plain_target_human(eu) if human else is_plain_target(eu)):
			return false
	return true


## P4.D-37c: a drop of this human unit handed its strike to the table (a crossed enemy is not a plain target): the activation's
## Fire and End are the table's too, so the strike is not made twice.
static func table_struck(gu: GameUnit) -> bool:
	return bool((_sessions.get(gu.unit_id, {}) as Dictionary).get("table_strike", false))


## The core receipt of the denied target `place` stored for a `table_struck` activation; {} before it or on another table.
static func strafe_receipt(gu: GameUnit) -> Dictionary:
	return {} if gu == null else (_sessions.get(gu.unit_id, {}) as Dictionary).get("strafe_receipt", {})


## P4.D-3 census: volleys the TABLE resolved instead of the core, door -> reason -> count ("_all" = the door's table
## calls). Counting only: no RNG, no log line, nothing the game reads.
static var legacy := {}
## The same volleys by their whole reason SET (door -> "reason|reason" sorted -> volleys): what allowing groups would unlock.
static var legacy_sets := {}


## Why the core door refuses this shooter (and target): "no_core", "attached", "non_opr", "unit_rule:<name>",
## "weapon_rule:<name>" for the shooter; the target's carry a "target_" prefix ("target_rule:<name>" = its unit rules).
static func why_not(main, unit: GameUnit, target: GameUnit, human := false) -> Array:
	var out: Array = [] if applies(main) else ["no_core"]
	out.append_array((CoreSlice.refusals_human(unit) if human else CoreSlice.refusals(unit)) if unit != null else [])
	for r in ((CoreSlice.refusals_human(target, true) if human else CoreSlice.refusals(target, true)) if target != null else []):
		out.append("target_rule:" + r.trim_prefix("unit_rule:") if r.begins_with("unit_rule:") else "target_" + r)
	return out


## One table volley, counted once per reason. `extra` = comma-joined door facts ("split", "no_handle").
static func note_legacy(main, door: String, unit: GameUnit, targets: Array, extra: String = "") -> void:
	var human := door.begins_with("human")   # C-19: the human doors count under the slice the human door reads
	var why: Array = why_not(main, unit, null, human)
	for t in targets:
		for r in why_not(main, null, t as GameUnit, human) + CoreSlice.pair_refusals(unit, t as GameUnit):
			if not why.has(r):
				why.append(r)
	why.append_array(Array(extra.split(",", false)))
	var d: Dictionary = legacy.get(door, {})
	d["_all"] = int(d.get("_all", 0)) + 1
	var seen := {}
	for r in (why if not why.is_empty() else ["other"]):
		if not seen.has(r):
			seen[r] = true
			d[r] = int(d.get(r, 0)) + 1
	legacy[door] = d
	var reasons: Array = seen.keys()
	reasons.sort()
	var key := "|".join(PackedStringArray(reasons))
	var sets: Dictionary = legacy_sets.get(door, {})
	sets[key] = int(sets.get(key, 0)) + 1
	legacy_sets[door] = sets


## NML_TABLE_CENSUS=<path>: a both-AI game writes the census when it ends (the core's own AI volleys ride along).
static func dump_legacy() -> void:
	var path := OS.get_environment("NML_TABLE_CENSUS")
	var f := FileAccess.open(path, FileAccess.WRITE) if path != "" else null
	if f != null:
		var out := {"legacy": legacy, "legacy_sets": legacy_sets, "core_ai_runs": ai_runs, "core_ai_refusals": ai_refusals, "land_illegal": land_illegal,
			"core_ai_charges": ai_charges, "held_ai_charges": held_charges, "held_defender_steps": held_defender_steps,
			"cast_door": {"seen": cast_seen, "taken": cast_taken, "fallbacks": cast_fallbacks, "probe_refusals": cast_probe_refusals,
			"reasons": cast_probe_reasons.slice(0, 40), "not_asked": cast_not_asked, "sub_taken": cast_sub_taken,
			"sub_refusals": cast_sub_refusals, "sub_reasons": cast_sub_reasons.slice(0, 40)}}
		f.store_string(JSON.stringify(out))


## Step 42: the AI's volley through the core - Hold or Advance (P4.D-37: a Rush too, for a unit that moves through), the unit and its one target (the table's own pick) plain,
## no Dangerous test this activation (the table rolled it already; the core would roll it again). `h` is the board
## before the move (the AI body captured it and releases it). True = the core resolved the volley. A refusal is a
## defect: reported, and the table shoots instead - unless a die was already thrown (never resolve a volley twice).
## P4.D-18: `owns_dangerous` = the caller rolled no Dangerous test and leaves it to the core (the activation's test and
## the end-of-activation morale from its wounds ride this call). Only then may `target` be null (a unit that cannot shoot
## or has no target: the activation has no shot). Default false = the table's own roll stays authoritative: a report that
## names Dangerous dice is refused, as before.
## P4.D-14: `rest` = split fire's further groups ({target, shots}, the table's order); `target` and `shots` are the first. The core
## fires them from the aim (`split_aim`) and the table stages each group as its own volley. A group that is not plain, or an aim the
## core would pool, keeps the whole activation on the table (false before any die).
## With `board_ready` the AI body already refreshed its board. Other callers borrow a board for one call.
static func run_ai(main, unit: GameUnit, report: Dictionary, target: GameUnit, h: int, shots: Array = [],
		owns_dangerous := false, rest: Array = [], board_ready := false) -> bool:
	if (target == null and not owns_dangerous) or (target != null and not is_plain_target(target)) \
			or rest.any(func(p: Dictionary) -> bool: return not is_plain_target(p["target"])):
		return false
	# A player can remove a figure while the computer walks. Replay the walk from its start with the survivors
	# before resolving any crossing strike or volley, including all split targets. The caller owns the old board.
	var original := _once_seen
	var board := h if board_ready else ai_board_for(main, unit, h)
	var borrowed := _once_seen
	var core := _board_core
	var took := await _run_ai_on_board(main, unit, report, target, board, shots, owns_dangerous, rest)
	if board != h and board != 0:
		core.release(board)
		if is_same(_once_seen, borrowed):
			_once_seen = original   # the caller may retry on its original handle
	return took


## The caller owns both handles when the answer differs.
static func ai_board_for(main, unit: GameUnit, h: int) -> int:
	if h == 0 or not _has_ai_start(main.solo_controller._core_node_ready(), h) or _once_seen.figures == _living_figures(main):
		return h
	return capture(main, true, unit, -1, _once_seen)


static func _run_ai_on_board(main, unit: GameUnit, report: Dictionary, target: GameUnit, h: int, shots: Array,
		owns_dangerous: bool, rest: Array) -> bool:
	if bool(report.get("through_refused", false)):
		return false   # P4.D-37c: the body left the strike to the table (a crossed enemy is not a plain target)
	var kind := int(report.get("action", -1))
	var reported := int(report.get("dangerous_dice", report.get("dangerous_models", 0)))
	var paid := bool(report.get("core_paid", false))   # D-PAR3 15b: recaptured after the table's start, test, casts and beats
	var table_rolled := not owns_dangerous and reported > 0 and not paid
	var parts: Array = [{"target": target, "shots": shots}] + rest
	var aim := split_aim(parts)
	# A unit that cast this activation: the casts were resolved after the capture, so the
	# board `h` holds no spell effect - the volley stays on the table (the shadow's "cast" reason names it). CC-12: unless the
	# caller marked the report `cast_door` (the cast door took the activation; CC-13a sets it, nothing does today): then the core
	# resolves the planned casts from this capture and the table does not.
	var cast := not (report.get("casts", []) as Array).is_empty()
	var cast_taken := cast and bool(report.get("cast_door", false))
	if h == 0 or not takes_action(unit, kind, cast_taken) or not is_plain(unit) or table_rolled or (cast and not cast_taken and not paid) or _aim_ambiguous(aim) \
			or parts.any(func(p: Dictionary) -> bool: return not CoreSlice.pair_refusals(unit, p["target"]).is_empty()):
		return false
	var t: Array = ai_transcript(main, unit, report, target, aim)
	if cast_taken:
		t.append_array(cast_inputs(report))   # CC-12: the planned casts, after the intent and before the first faces
	# Step 42b: the table's presentation of the volley (_present); its stage opens before the core's first line.
	# P4.D-19: the core prints no sentence that opens the Dangerous test (its first throw): the table's own stands in for it,
	# before the roll (`drive`) - and the staged volley does not take that throw for its first hit roll. `reported` is the table's dice count; a first throw of another
	# size or target means the core did not roll the test the table reported (a defect, reported; it then shows as a hit roll).
	var dice := reported if owns_dangerous else 0
	var st := {"n": 0, "open": false, "result": false, "hits": 0, "landed": 0, "announce": [], "first": dice > 0, "test": false,
		"before": main._solo_combined_alive(target) if target != null else 0, "indirect_held": indirect_hold(kind, not bool(report.get("moved", false)))}
	var shows := target != null and not shots.is_empty()   # a shotless activation has no volley to stage
	var sts: Array = [st]   # split fire: one stage state per group (the first is `st`, which also holds the Dangerous test's)
	for p in rest:
		sts.append(st.merged({"n": 0, "open": false, "result": false, "hits": 0, "landed": 0, "announce": [], "first": false, "test": false,
			"before": main._solo_combined_alive(p["target"])}, true))
	var at := [0]   # the group being shown
	# The core's Surprise Attack burst opens the call (`core_surprise`): its die never reaches here (`CAST_KINDS`), and its saves and
	# morale, which come before any Dangerous or attack die, are neither the Dangerous test nor the volley's.
	var burst := [report.has("core_surprise")]
	var beat := func(ev: String, a: Dictionary, faces: Array) -> void:
		if burst[0] and (ev == "throw" or ev == "thrown") and not (ev == "throw" and str(a.get("kind", "")) in ["attack", "dangerous"]):
			return
		if burst[0]:   # the burst landed: each volley's losses count from here
			burst[0] = false
			for i in sts.size():
				sts[i]["before"] = main._solo_combined_alive(parts[i]["target"]) if parts[i]["target"] != null else 0
		if ev == "throw" and st["first"]:
			st["first"] = false
			st["test"] = int(a["count"]) == dice and int(a["target"]) == DANGEROUS_TARGET
			if not st["test"]:
				_dangerous_mismatch(unit, dice, "its first throw is %s dice at %s+" % [a["count"], a["target"]])
		if st["test"] and (ev == "throw" or ev == "thrown"):
			if ev == "thrown":
				st["test"] = false
			return
		if shows:
			var g: Dictionary = parts[at[0]]
			var cur: Dictionary = sts[at[0]]
			if ev == "throw" and str(a.get("kind", "")) == "attack" and at[0] < parts.size() - 1 and cur.has("rolling") \
					and int(cur["n"]) >= (cur["rolling"] as Array).size():
				await _present(main, unit, g["target"], g["shots"], cur, "done", {}, [])   # the group's last weapon fired: close its stage
				at[0] += 1
				g = parts[at[0]]
				cur = sts[at[0]]
				main._solo_stage_begin("%s fires at %s" % [unit.get_name(), g["target"].get_name()])
			await _present(main, unit, g["target"], g["shots"], cur, ev, a, faces)
	# CC-12b: with casts the volley's stage opens when the cast leg is over (`cast_context`'s `volley`): the casts run in their own stages.
	var open_volley := func() -> void:
		if shows:
			main._solo_stage_begin("%s fires at %s" % [unit.get_name(), target.get_name()])
	var cx := cast_context(main, report, open_volley) if cast_taken else {}
	if cx.is_empty():
		open_volley.call()
	_beat_actor = unit if report.has("core_beats") else null   # H-8: the beats guard handed this unit's beats to the core
	var r: Dictionary = await drive(main, h, unit, t, true, Callable(), false, beat if shows or dice > 0 else Callable(), cx)
	_beat_actor = null
	if str(r["step"]) == "done":
		_note_morale(main, unit, r, report)
		if r.has("volley_fired"):
			report["volley_fired"] = r["volley_fired"]
		if st["first"] and dice > 0:
			_dangerous_mismatch(unit, dice, "it threw no die")
		ai_runs += 1
		if shows and _has_ai_start(main.solo_controller._core_node_ready(), h):   # after a volley, never a bare Dangerous test or cast
			var kept: Array = (cx.get("casts", []) as Array).map(func(c: Dictionary) -> String: return str(c.get("name", "")))
			for d in r.get("delta", []):   # what the core left standing after the volley is not late
				kept.append_array((d.get("beat_buffs_left", []) as Array).map(func(b: Dictionary) -> String: return str(b.get("name", ""))))
			land_late_once_records(main, h, unit, parts.map(func(p: Dictionary) -> GameUnit: return p["target"]), kept)
		announce(main, unit, target, cast_touched(report) if cast_taken else [])   # step 50/51 (+ CC-13c: the casts' targets and payers): the table that ran the AI activation announces its digest check
		return true
	if str(r["step"]) == "cancelled":   # its table is gone, and nothing is owed
		return true
	ai_refusals += 1
	push_error("CoreActivation.run_ai: %s - the core answered %s: %s" % [unit.get_name(), r["step"], r.get("reason", "")])
	return t.any(func(e: Dictionary) -> bool: return str(e["t"]) == "faces")


## P4.D-48: the AI charges the core resolved through the charge door (the AI smoke and the door test read them).
static var ai_charges := 0
## AI charges the door held because the core could not take them (no table resolved them; `_hold_charge`).
static var held_charges := 0
## M4a: how often the core refused a charged unit its Hit & Run step and said so (a mixed unit, or nowhere to step).
static var held_defender_steps := 0
## True while the charge door drives: the core moves both units before it wounds them, so a landing names its model by slot
## (the table's start positions are the planner's, not the core's), and the fatigue the fight writes is the core's own.
static var _charge_landing := false
## The unit whose pre-attack beats the core resolves in this call (`report["core_beats"]`); null else.
static var _beat_actor: GameUnit = null


## One core (M1, one-core-melee): why the core cannot take this AI charge ([] = it takes it). Every unit rule, size, Dangerous
## test, cast and beat is the core's now; what is left is not a charge at all, or a target with no statline to hand a save to
## (a hand-written foreign save).
static func charge_refusals(_main, unit: GameUnit, report: Dictionary) -> Array:
	var target = report.get("target")
	if unit == null or not target is GameUnit or int(report.get("action", -1)) != AiDecision.Action.CHARGE:
		return ["no_charge"]
	return [] if has_statline(target) else ["no_statline"]


## P4.D-48 / M1: every AI charge at every AI seat (solo, both-AI, an online room's AI seat) goes through the core's step path; the
## table has no AI melee. The board is captured HERE, after the table paid the activation's start, Dangerous test, casts and beats
## (`paid`), with the charger and its joined heroes back on their route starts (`capture(main, true, unit)`), so the core lands the
## charge with its own `charge_move` (authoritative, lead decision: the planner's drop is not sent), then the snap, the pile-in, the
## strikes, the melee result, the loser's morale and the consolidation, and writes their lines; the delta lands Shaken, Fatigue and
## every moved model's end position. `pre_melee` hands over the wounds the table's part dealt before the capture (rules 3.6 tally:
## the charger's Dangerous wounds and the target's since the charger's move), `wounds_start` the charger's activation-start wounds:
## the core counts the charger's loss since then from its own board and keeps it or the Dangerous wounds, whichever is more.
## A human defender's strike-back is its owner's choice (`drive` -> `_owner_choice`). True = the core resolved it; false = HELD:
## one battle-log line naming the reason, nothing rolled by any table.
static func run_ai_charge(main, unit: GameUnit, report: Dictionary) -> bool:
	var target = report.get("target")
	var why: Array = charge_refusals(main, unit, report)
	if why.is_empty():
		if main._solo_core_ai_h != 0:
			main.solo_controller._core_node_ready().release(main._solo_core_ai_h)
		main._solo_core_ai_h = capture(main, true, unit)
		if main._solo_core_ai_h == 0 or main.dice_roller_control == null:
			why = ["no_core"]
	if not why.is_empty():
		_hold_charge(main, unit, target, str(why[0]))
		_hold_charge_beats(main, unit, report, str(why[0]))
		return false
	var tu: GameUnit = main._solo_combat_unit(target)
	var pre_melee := [int(report.get("dangerous_wounds_taken", 0)),
		maxi(0, int(report.get("target_wounds_start", main._solo_unit_wounds_now(tu))) - main._solo_unit_wounds_now(tu))]
	var t: Array = [{"t": "begin"}, {"t": "paid", "start": true, "dangerous": true, "beats": not report.has("charge_door"),
		"surprise": not report.has("charge_door"), "pre_melee": pre_melee}.merged(wounds_start(main, unit)),
		{"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": target.unit_id, "no_defender_step": not main._solo_is_ai_unit(target)}]
	if report.has("bounding_in"):   # the start is paid, rolled inches and all: without them the core rolls again from its own seed
		(t[1] as Dictionary)["bounding_in"] = report["bounding_in"]
	var wounds := [main._solo_unit_wounds_now(unit), main._solo_unit_wounds_now(target), main._solo_combined_alive(target)]
	main._solo_stage_begin("%s charges %s" % [unit.get_name(), target.get_name()])
	_charge_landing = true
	_beat_actor = unit if report.has("charge_door") else null   # the charge call resolves the charger's beats: the core writes them first
	var show := {"cur": "Charge", "att": unit, "def": tu}
	var r: Dictionary = await drive(main, main._solo_core_ai_h, unit, t, true, Callable(), false,
		func(ev: String, a: Dictionary, faces: Array) -> void: await _melee_beat(main, t, show, ev, a, faces), {},
		func(line: Dictionary) -> void: await _melee_line(main, show, line))
	_beat_actor = null
	_charge_landing = false
	if str(r["step"]) == "done":
		ai_charges += 1
		var lost: int = wounds[2] - main._solo_combined_alive(target)
		await main._solo_show_outcome("Melee: %s deals %d — takes %d back — %s loses %d model%s" % [unit.get_name(),
			wounds[1] - main._solo_unit_wounds_now(target), wounds[0] - main._solo_unit_wounds_now(unit), target.get_name(),
			lost, "" if lost == 1 else "s"])
		main._solo_stage_end()
		announce(main, unit, target)
		return true
	main._solo_stage_end()
	if str(r["step"]) == "cancelled":
		return true
	ai_refusals += 1
	push_error("CoreActivation.run_ai_charge: %s - the core answered %s: %s" % [unit.get_name(), r["step"], r.get("reason", "")])
	if t.any(func(e: Dictionary) -> bool: return str(e["t"]) == "faces"):
		return true   # a refusal after a die: the dice stand, never a second resolution
	_hold_charge(main, unit, target, "refused")
	_hold_charge_beats(main, unit, report, "refused")
	return false


## OD-B1: a charge the core took (`charge_door`) and then held before any die leaves no table to resolve what it deferred: its
## pre-attack beats, its move-through attacks and an unspent Surprise Attack burst are held with the charge, one line.
static func _hold_charge_beats(main, unit: GameUnit, report: Dictionary, reason: String) -> void:
	if report.has("charge_door") and unit != null:
		hold_beats(main, unit, "charge_" + reason, BEAT_PRIMITIVES + MOVE_THROUGH,
			["Surprise Attack"] if surprise_due(main, unit) else [])


## An AI charge the core cannot take is HELD - the models stay where the planner's move left them, one battle-log line names
## the reason, the census counts it (`melee_charge` / `held:<reason>`) and push_error reports it (expected only for a target with no
## statline, a hand-written foreign save).
static func _hold_charge(main, unit: GameUnit, target, reason: String) -> void:
	held_charges += 1
	note_legacy(main, "melee_charge", unit, [target] if target is GameUnit else [], "held:" + reason)
	push_error("CoreActivation.run_ai_charge: %s - the charge is held (%s)" % [unit.get_name() if unit != null else "?", reason])
	if main.battle_log != null and unit != null:
		main._log_rule_event(BattleLog.Category.COMBAT, "%s holds its charge%s: the rules core cannot resolve it (%s)" % [unit.get_name(),
			(" at %s" % (target as GameUnit).get_name()) if target is GameUnit else "", reason], true)


## C-2: the AI activation's transcript before its first die: begin, the models where they stand now (with the routes they
## walked) and the intent (`target` null = no shot). `split` (an array of {member, weapon, target}, P4.D-14) is split fire's
## aim; empty = none, the intent then carries no "split" key. Shared by `run_ai` and the shadow replay (C-4).
static func ai_transcript(main, unit: GameUnit, report: Dictionary, target: GameUnit, split: Array = []) -> Array:
	# S1: the joined heroes' models follow the host's (get_alive_models_with_attached), so the core moves them with the unit
	# as the table does; a hero left at its start would be out of range of the volley it fires in.
	var chain: Array = unit.get_alive_models_with_attached()
	var at: Array = chain.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	# Step 42c: each model's walked route (the planner's, world XZ) rides along, so the core's move check measures the
	# route, not the chord (R3); a model that did not move sends none.
	var routes := {}
	for p in main.solo_controller.last_move_paths:
		var route: Array = (p["path"] as Array).map(func(v: Vector3) -> Vector2: return Vector2(v.x, v.z))
		# The glide rests on the placement the gate left (`end`), which the retraced route may fall up to 0.0005 m short of: the core's move
		# check wants the route to end where the model stands (0.01 in), so the hop to the placement rides along.
		var end: Variant = (p as Dictionary).get("end")
		if end is Vector3 and route.size() >= 2 and Vector2((end as Vector3).x, (end as Vector3).z).distance_to(route.back()) > 0.000001:
			route.append(Vector2((end as Vector3).x, (end as Vector3).z))
		routes[p["model"]] = route
	var trails: Array = chain.map(func(m: ModelInstance) -> Array: return routes.get(m, []))
	var intent := {"t": "intent", "kind": int(report.get("action", -1))}
	if target != null:
		intent["shoot"] = target.unit_id
	if not split.is_empty():
		intent["split"] = split
	if report.has("teleport_to") and report["teleport_to"] is Vector2:
		intent["teleport"] = report["teleport_to"]
	# D-PAR3 15a: every AI board is captured after the table's activation start (`begin_activation`): the core skips its own.
	var paid := bool(report.get("core_paid", false))   # D-PAR3 15b: the table paid the test, casts and beats too
	var paid_entry := {"t": "paid", "start": true, "dangerous": paid, "beats": paid}
	if report.has("core_surprise"):
		paid_entry["surprise"] = false   # the body left the Surprise Attack burst to this call (absent = `start`)
	# the inches the unit rolled at its start (Bounding, Wolfborn, Wave-Step, Rapid Blink): the move below holds them, so the
	# core's move check has to know them
	if report.has("bounding_in"):
		paid_entry["bounding_in"] = report["bounding_in"]
	var placed := {"t": "placed", "positions": at, "trails": trails}
	var block := _ai_block(main.solo_controller, unit)
	var pose: Dictionary = block.get("pose", {})
	if block.is_empty() and not whole_unit_shaken(unit):   # a block names its pose; a Shaken one's would read as its own turn
		pose = _block_drop_pose(main, unit)
	if not pose.is_empty():
		placed["pose"] = pose
	var tape := [{"t": "begin"}] + ([paid_entry] if start_paid_input else [])
	if report.get("disembarked", false):
		tape.append({"t": "exited"})   # The board was captured after the exit, which spent the move.
	tape.append(placed)
	if intent.has("teleport") and report.has("teleport_space"):
		tape.append(report["teleport_space"])
	tape.append(intent)
	return tape


## Rule primitives of the pre-attack beats resolved by the rules core on a taken AI activation (`main.gd` beats guard).
const BEAT_PRIMITIVES := ["Mend", "Breath Attack", "Utility Buff", "Mind Control", "Piercing Tag", "Precision Tag",
	"Precision Target", "Precision Spotter", "Reckless Piercing", "Storm Attack", "Teleport"]


## Whether any living member of `unit`'s chain (the unit and its joined heroes) carries a pre-attack beat rule.
static func carries_beat(unit: GameUnit) -> bool:
	if unit == null:
		return false
	for u in [unit] + unit.get_attached_heroes():
		var gu := u as GameUnit
		if gu != null and gu.get_alive_count() > 0 \
				and (CoreSlice.carries(gu, BEAT_PRIMITIVES) or AuraPicks.has_rule(gu, "Precision Spotter")):
			return true
	return false


## OD-B1 (lead 07.12.): a pre-attack beat the core did not resolve is HELD, never resolved by a table beat function: one battle-log
## line naming the chain's beat rules (`prims`), counted under `held_beats` (the soak's to-do list; done = 0 held). A player's unit
## gets the "resolve by hand" line instead (reason `human:<reason>`): the players resolve it at the table.
static func hold_beats(main, unit: GameUnit, reason: String, prims: Array = BEAT_PRIMITIVES, extra_names: Array = []) -> void:
	var names: Array = extra_names.duplicate()
	for u in [unit] + unit.get_attached_heroes():
		var gu := u as GameUnit
		if gu == null or gu.get_alive_count() <= 0:
			continue
		var own: Array = CoreSlice.rules_of(gu, prims)
		if prims.has("Precision Spotter") and AuraPicks.has_rule(gu, "Precision Spotter"):
			own.append("Precision Spotter")
		for n in own:
			if not names.has(n):
				names.append(n)
	if names.is_empty():
		return
	var ai: bool = main._solo_is_ai_unit(unit)
	note_legacy(main, "held_beats", unit, [], reason if ai else "human:" + reason)
	var text := "%s: %s is held - the rules core did not resolve this activation (%s)" if ai else "%s: resolve %s by hand (%s)"
	main._log_rule_event(BattleLog.Category.COMBAT, text % [unit.get_name(), ", ".join(names), reason], ai)


## 3.5 (charge half): an AI charge the core takes leaves its Surprise Attack burst and its pre-attack beats to the core's charge
## call (`run_ai_charge` sends them unpaid, report["charge_door"]); the table resolves neither.
static func takes_ai_charge(main, unit: GameUnit, report: Dictionary) -> bool:
	return charge_refusals(main, unit, report).is_empty()


## CC-13a: the casts a probe refused (named reasons, before any die) and how many: what the AI smoke reads.
static var cast_probe_refusals := 0
static var cast_probe_reasons: Array = []
## CC-15 prep: the cast door's census for the soak (`dump_legacy`, key "cast_door"): casting activations that reached the body's cast
## slot (`cast_seen`), the probe's takes (`cast_taken`), and the marked ones whose core call could not run, so the casts-alone call
## resolves them after the test (`cast_fallbacks`, the late-lines case: the volley's own pre-lines print before the casts).
static var cast_seen := 0
static var cast_taken := 0
static var cast_fallbacks := 0
## CC-15 prep: why a casting activation was not even asked of the door, reason -> count (`note_cast_not_asked`).
static var cast_not_asked: Dictionary = {}


## The first reason `takes_ai_activation` (in its own order) said no to a casting activation: no board, no dice roller,
## a unit the slice refuses (its first refusal named), an action the door does not take, else the move-through refusal.
static func note_cast_not_asked(main, unit: GameUnit, report: Dictionary) -> void:
	var why := "through_refused"
	if main._solo_core_ai_h == 0:
		why = "no_handle"
	elif main.dice_roller_control == null:
		why = "no_dice_roller"
	elif not is_plain(unit):
		why = "unit:%s" % str((CoreSlice.refusals(unit) + ["?"])[0])
	elif not takes_action(unit, int(report.get("action", -1))):
		why = "action:%d" % int(report.get("action", -1))
	cast_not_asked[why] = int(cast_not_asked.get(why, 0)) + 1


## CC-13a: the dry probe at the body's cast slot: the activation's placement, intent and cast inputs, no faces. The core checks every
## planned cast (keys, spell, kind, target rule, interference choice) BEFORE it rolls anything, so a refusal costs no die and the
## table then pays the Dangerous test and resolves the casts in its own order; anything else (the first die asked, a choice,
## done) is a taken activation. A `done` answer holds a board: released here.
static func probe_casts(main, unit: GameUnit, report: Dictionary) -> bool:
	var h: int = main._solo_core_ai_h
	if h == 0:
		return false
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	var t: Array = ai_transcript(main, unit, report, null) + cast_inputs(report)
	var probes := interference_probes(t)
	for id in probes:
		t.append({"t": "choice", "id": id, "option": ""})
	var r: Dictionary = core.step_activation(h, unit.unit_id, t, main.object_manager._strict_movement_enforced())
	if r.has("handle"):
		core.release(int(r["handle"]))
	return str(r["step"]) != "refused" or _probe_refused(str(r.get("reason", "")))


static func _probe_refused(why: String) -> bool:
	cast_probe_refusals += 1
	cast_probe_reasons.append(why)
	return false


## one-core-cast K1: the casts-alone sub-call's census (`dump_legacy`, key "cast_door"): taken, and refused before any die (with the
## core's reasons; the table casts then).
static var cast_sub_taken := 0
static var cast_sub_refusals := 0
static var cast_sub_reasons: Array = []


## one-core-cast K1: the AI body's casts where the one call does not resolve them (a Charge, a pre-attack beat on the chain, a Surprise
## chain, a probe the core refused, a Rush that does not cast through the door): `[begin, casts, cast..]` on a FRESH board of the table
## as it stands - the start, the move and the Dangerous test are the table's - with the planned casts' tokens before the planner's
## spend (the core pays them from its board). The casts are presented, landed and announced as in the one call
## (`cast_context`; `_cast_leg_end` writes the `pre` block), then the table runs the rest of the activation. True = the core
## dealt with: the core resolved the casts, or the list was HELD with one line and a count (the core's reason; R-RULES F1 adds
## the guard's own reason: no_roller), or the caster died to its Dangerous test and only the
## table's cast-leg tail was written (F3). False only when nothing was planned, so a caller has no fallback left to run.
static func run_casts(main, unit: GameUnit, report: Dictionary) -> bool:
	if (report.get("casts", []) as Array).is_empty():
		return false   # nothing planned: no line, no count
	var table_no := _tables
	if unit == null or main._solo_activation_unit_gone(unit):   # the body's own question (a living joined hero goes on): only the cast-leg tail stands
		_casts_tail(main)
		return true
	if main.dice_roller_control == null:
		return _hold_casts(main, unit, report, "no_roller")
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	# The planner spent the casts' tokens at plan time: the board the core captures holds them as they stood before that spend, so
	# the core pays each token once (`spend_cast_tokens`). Synchronous: the table's counts are back before anything else runs.
	var spent := _planned_spend(report)
	_shift_tokens(main, spent, 1)
	var h := capture(main)
	_shift_tokens(main, spent, -1)
	if h == 0:
		return _hold_casts(main, unit, report, "no_handle")
	var t: Array = [{"t": "begin"}, {"t": "casts"}] + cast_inputs(report)
	var dry := t.duplicate()   # the probe: the core checks every planned cast before it rolls anything
	for id in interference_probes(t):
		dry.append({"t": "choice", "id": id, "option": ""})
	var probe: Dictionary = core.step_activation(h, unit.unit_id, dry, main.object_manager._strict_movement_enforced())
	if probe.has("handle"):
		core.release(int(probe["handle"]))
	var r: Dictionary = probe
	if str(probe["step"]) != "refused":
		r = await drive(main, h, unit, t, true, Callable(), false, Callable(), cast_context(main, report))
	core.release(h)
	if _tables != table_no: return true   # the table was replaced while the casts ran: nothing is held or reported on the new one
	if str(r["step"]) == "done":
		cast_sub_taken += 1
		announce(main, unit, null, cast_touched(report))
		return true
	var rolled := t.any(func(e: Dictionary) -> bool: return str(e["t"]) == "faces")
	if rolled:   # a refusal after a die is a defect: the casts are not resolved twice
		cast_sub_refusals += 1
		cast_sub_reasons.append(str(r.get("reason", r["step"])))
		push_error("CoreActivation.run_casts: %s - the core answered %s after a die: %s" % [unit.get_name(), r["step"], r.get("reason", "")])
		return true
	return _hold_casts(main, unit, report, str(r.get("reason", r["step"])))


## one-core-cast DOOR (OD-C1, AI half): a cast the core refuses before any die is HELD, never resolved on the table: one battle-log
## line names the core's reason, the census counts it (`legacy["held_cast"]`, `cast_door.sub_reasons`), the planned spend stands and
## the defect is reported. True = the casts are dealt with (the caller resolves nothing more).
static func _hold_casts(main, unit: GameUnit, report: Dictionary, why: String) -> bool:
	cast_sub_refusals += 1
	cast_sub_reasons.append(why)
	push_error("CoreActivation.run_casts: %s - held (%s)" % [unit.get_name(), why])
	_casts_tail(main)
	var targets: Array = []
	for c in report.get("casts", []):
		targets.append_array(((c as Dictionary).get("targets", []) as Array).filter(func(x) -> bool: return x is GameUnit and not targets.has(x)))
	note_legacy(main, "held_cast", unit, targets, why.replace(",", ";"))
	main._log_rule_event(BattleLog.Category.COMBAT, "%s: the rules core cannot resolve its cast (%s) - held" % [unit.get_name(), why], true)
	return true


## R-RULES F3: the table's cast-leg tail, kept for a cast list the core never resolves (held, or the caster died to its
## Dangerous test): the caster markers show the tokens as spent and the leg's `pre` block is written from the flags the
## activation started with, exactly as the deleted table resolver wrote them after its loop. Once per held list.
static func _casts_tail(main) -> void:
	main._solo_refresh_caster_markers()
	var before: Dictionary = main._solo_act_flags if not main._solo_act_flags.is_empty() else main._solo_unit_flags()
	main._solo_act_flags = {}
	main._solo_record_pre_leg(before)


## The `placed` input the core reads for `unit`'s open activation, [] when nobody walked. A drop places the unit's own models alone,
## so a joined hero that walked goes in here after them (the core's `placed_chain_len`), with its own path. GF / AoF / GFF / AoFS
## Core Rules v3.6.1, Dangerous Terrain: one model of the unit that moves across it is enough for the unit's test. A Hero who
## stood goes in as well, so the core reads the unit whole; while nobody walked there is no input, and the unit stays a Hold.
## At rest: a joined Hero that another player holds stands where its walk ended.
static func _cast_placed(main, unit: GameUnit, s: Dictionary) -> Array:
	return at_rest(main.solo_controller, _placed_now.bind(main, unit, s))


static func _placed_now(main, unit: GameUnit, s: Dictionary) -> Array:
	var own := unit.get_alive_models().size()
	# The drop measured the joined Heroes too; their rows are read afresh below, so only the unit's own part is kept here.
	var placed := (s["transcript"] as Array).filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed" and own > 0).slice(-1)
	# A block's single placed row already has all the live slots, Heroes included.
	if not placed.is_empty() and placed[0].has("pose"):
		return placed
	placed = placed.map(
		func(e: Dictionary) -> Dictionary: return e.merged({"positions": e["positions"].slice(0, own), "trails": e["trails"].slice(0, own)}, true))
	var row := func(u: GameUnit) -> Dictionary:
		var at: Array = u.get_alive_models().map(func(m: ModelInstance) -> Vector3: return main.object_manager.resting_position(m.node))
		return {"t": "placed", "positions": at, "trails": session_trails(main, u, {}, false, at, unit)}
	var heroes: Array = unit.get_attached_heroes().map(row)
	if placed.is_empty() and heroes.all(func(h: Dictionary) -> bool: return h["trails"].all(func(p: PackedVector2Array) -> bool: return p.is_empty())):
		return placed
	var rows := ([row.call(unit)] if placed.is_empty() else placed) + heroes
	var all := func(key: String) -> Array: return rows.reduce(func(sum: Array, e: Dictionary) -> Array: return sum + e[key], [])
	return [rows[0].merged({"positions": all.call("positions"), "trails": all.call("trails")}, true)]


## Reckless Piercing is decided "when activated": right after Activate the core says whether this unit's die is still open; the
## owner's answer waits in the transcript until the core reaches the die. A load or Next Round with the card open drops it.
static func ask_reckless(main, gu: GameUnit) -> void:
	var s: Dictionary = _sessions.get(gu.unit_id, {})
	var id := "reckless_piercing:%s" % gu.unit_id
	var ask: Array = [{"t": "begin"}, {"t": "start"}, {"t": "choice", "id": id, "option": ""}]
	var r: Dictionary = main.solo_controller._core_node_ready().step_activation(int(s["handle"]), gu.unit_id, ask, false)
	if r.has("handle"): main.solo_controller._core_node_ready().release(int(r["handle"]))   # no die: a state comes back
	if choice_enabled(id) and r.get("step") == "need_choice" and not main._solo_is_ai_unit(gu):
		(s["transcript"] as Array).append({"t": "choice", "id": id,
			"option": await main._owner_choice(gu, id, r["options"], choice_purpose(id))})


## `gu`'s open transcript as every door sends it to the core (a copy; the placement comes last, as `place` leaves it).
static func _tape(main, gu: GameUnit, s: Dictionary) -> Array:
	return (s["transcript"] as Array).filter(func(e: Dictionary) -> bool: return str(e["t"]) != "placed") + _cast_placed(main, gu, s)


## Prunes any models of `unit` that a cast removed (e.g. Hazardous self-wounds) out of `s["transcript"]`'s `placed` entry
## (keeping `begin`, any `paid` at `t[1]`, and surviving slots intact). Closes the session cleanly if `unit` was wiped.
static func _prune_cast_losses(main, unit: GameUnit, s: Dictionary, delta: Array) -> void:
	for d in delta:
		if str((d as Dictionary).get("unit", "")) != unit.unit_id:
			continue
		if int((d as Dictionary).get("alive", 1)) <= 0 and SoloController.unit_gone(unit):   # a living Hero is the unit: it ends its activation itself
			_note_resolved(main, unit)
			close_session(main, unit.unit_id)
			return
		var gone: Array = (d as Dictionary).get("removed", [])
		if gone.is_empty():
			return
		for i in (s["transcript"] as Array).size():
			var e: Dictionary = (s["transcript"] as Array)[i]
			if str(e.get("t", "")) != "placed":
				continue
			(s["transcript"] as Array)[i] = _prune_row(e, gone)
			break
		for entry in s.get("drops", []):
			if (entry as Dictionary).get("row") is Dictionary:
				(entry as Dictionary)["row"] = _prune_row(entry["row"], gone)
		return


## `e` with the models whose alive-model indices are in `gone` dropped from positions and trails.
static func _prune_row(e: Dictionary, gone: Array) -> Dictionary:
	var copy := e.duplicate()
	for k in ["positions", "trails"]:
		var out: Array = []
		var a: Array = e.get(k, [])
		for j in a.size():
			if not gone.has(j): out.append(a[j])
		copy[k] = out
	return copy


## Spell names `caster` already tried in `unit`'s open activation, read from the core's session state (no GDScript memory).
static func tried_spells(main, unit: GameUnit, caster: GameUnit) -> PackedStringArray:
	if unit == null or caster == null or not _sessions.has(unit.unit_id):
		return PackedStringArray()
	var sc: SoloController = main.solo_controller
	var core: Object = sc._core_node_ready() if sc != null else null
	if core == null or not core.has_method("tried_spells"):
		return PackedStringArray()
	return core.tried_spells(int(_sessions[unit.unit_id]["handle"]), caster.unit_id)


## one-core-cast DOOR (C5a/C5b, OD-C1 human half): the player's `cast` (a planned-cast dict: payers named, nothing spent) through the
## casts-alone call on the activation's SESSION board: `[begin, placed?, casts, cast]` - the caster is measured from where it stands
## (the session's placement), and the answer's board keeps it on its start (the later shot / End sees the whole move). The session
## transcript keeps its shape (any Hazardous losses on `unit` are pruned from its `placed` entry); the session handle becomes the
## post-cast board. The cast's die commits the activation (`note_die`). A refusal before any die: one line + toast with the core's
## reason, nothing spent, the activation stays open. True = resolved.
static func human_cast(main, unit: GameUnit, cast: Dictionary, cast_own: Dictionary = {}) -> bool:
	if cast_ended(main, unit, cast_own):
		return true
	var acting: Variant = cast.get("caster_unit", unit)
	var actor := cast_actor_name(cast.get("caster", unit), acting)
	if refuses_re_run(main, unit, "spell"):   # GF 3.6.1 Caster(X): one cast per activation; false = the table refunds the payment
		return false
	var s: Dictionary = _sessions.get(unit.unit_id, {})
	if s.is_empty():
		push_error("CoreActivation.human_cast: %s has no open activation" % unit.get_name())
		main._show_toast("%s: the cast cannot be resolved - no open activation." % actor)
		return false
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	var report := {"casts": [cast]}
	var made: Array = [{"t": "exited"}] if exit_spent(unit) else []   # the exit was its move
	var t: Array = [{"t": "begin"}] + made + _cast_placed(main, unit, s) + [{"t": "casts"}] + cast_inputs(report)
	var dry := t.duplicate()
	for id in interference_probes(t):
		dry.append({"t": "choice", "id": id, "option": ""})
	var r: Dictionary = core.step_activation(int(s["handle"]), unit.unit_id, dry, main.object_manager._strict_movement_enforced())
	if r.has("handle"):
		core.release(int(r["handle"]))
	if str(r["step"]) != "refused":
		for spent: Array in cast["spends"]:   # [line, the computer's]: who pays is told once nothing refuses the cast any more
			main._log_rule_event(BattleLog.Category.COMBAT, spent[0], spent[1])
		var cx := cast_context(main, report)
		cx["human"] = true
		cx["human_cast"] = cast_own
		r = await drive(main, int(s["handle"]), unit, t, false, Callable(), true, Callable(), cx)
	if str(r["step"]) == "done":
		core.release(int(s["handle"]))
		s["handle"] = int(r["handle"])
		s["late_speed"] = str(r.get("waits", s.get("late_speed", "")))
		_prune_cast_losses(main, unit, s, r.get("delta", []))
		human_casts += 1
		return true
	if str(r["step"]) == "cancelled":
		return true
	if t.any(func(e: Dictionary) -> bool: return str(e["t"]) == "faces"):
		_say_core_stopped(main, unit, "spell", r)
		return true   # its tokens stay spent: the players finish the spell they saw rolled
	var why := "%s cannot cast %s: %s" % [actor, str(cast.get("name", "?")), str(r.get("reason", r["step"]))]
	main._log_rule_event(BattleLog.Category.COMBAT, why)
	main._show_toast(why)
	return false


## A player's cast nobody can resolve, because the door does not apply at this table (the master door off: no session can
## open): one battle-log line says what to do, the census counts it as held (`legacy["held_cast"]`, reason `no_session`).
## `_run_human_cast_core` asks before the activation begins, so nothing has been spent, asked or started.
static func hold_human_cast(main, unit: GameUnit, cast: Dictionary) -> void:
	var acting: Variant = cast.get("caster_unit", unit)
	var actor := cast_actor_name(cast.get("caster", unit), acting)
	var why := "%s: no open activation - resolve the cast by hand" % actor
	main._log_rule_event(BattleLog.Category.COMBAT, why, true)
	main._show_toast(why)
	note_legacy(main, "held_cast", unit, (cast.get("targets", []) as Array) if cast.get("targets") is Array else [], "no_session")


## one-core-cast DOOR: the players' casts the core resolved (`human_cast`).
static var human_casts := 0


## Adds `sign` times each unit's tokens in `spent` (unit key -> tokens) to its count, without a broadcast (`run_casts`' capture).
static func _shift_tokens(main, spent: Dictionary, sign: int) -> void:
	for key in spent:
		var gu = main.opr_army_manager.get_game_unit_by_id(key)
		if gu is GameUnit:
			(gu as GameUnit).casts_current += sign * int(spent[key])


## The tokens the planner spent for `report`'s casts at plan time, per payer key: the caster's threshold, the boost and the
## planned interference payers (`_plan_member_cast`). A foe's open interference is spent at its answer, after the capture.
static func _planned_spend(report: Dictionary) -> Dictionary:
	var out := {}
	for c in report.get("casts", []):
		var cast := c as Dictionary
		var caster: GameUnit = cast.get("caster")
		if caster != null:
			out[caster.unit_id] = int(out.get(caster.unit_id, 0)) + int(cast.get("threshold", 0))
		for row in _cast_payers(cast.get("lent", [])):   # a part of the threshold, paid by others
			out[caster.unit_id] -= int(row[1])
		for row in _cast_payers(cast.get("lent", [])) + _cast_payers(cast.get("boost_sources", [])) + _cast_payers(cast.get("interference_sources", [])):
			out[str(row[0])] = int(out.get(str(row[0]), 0)) + int(row[1])
	return out


## CC-10b: the planner's cast dicts (`report["casts"]`, plan order) as the core's `Input::Cast` entries: one per planned
## cast, `seq` 0-based, every unit named by its roster key (`unit_id`), payers as `[[key, tokens]..]` in spend order and
## the pools per foe slot. Pure. Nothing sends this array to the core yet (CC-13).
static func cast_inputs(report: Dictionary) -> Array:
	var out: Array = []
	for c in report.get("casts", []):
		var cast := c as Dictionary
		var caster: GameUnit = cast.get("caster")
		if caster == null:
			continue
		var targets: Array = []
		for t in cast.get("targets", []):
			if t is GameUnit:
				targets.append((t as GameUnit).unit_id)
		var conduit: GameUnit = cast.get("conduit")
		var shaken: Array = []
		for sh in cast.get("conduit_shaken", []):
			var su: GameUnit = (sh as Dictionary).get("unit")
			if su != null:
				shaken.append(su.unit_id)
		var pools: Array = []
		for p in cast.get("pools", []):
			var row: Array = p as Array
			pools.append([int(row[0]), _cast_payers(row[1])])
		var effect: Dictionary = (cast.get("spell", {}) as Dictionary).get("effect", {})
		out.append({"t": "cast", "seq": out.size(), "caster": caster.unit_id,
			"spell": str(cast.get("name", "")), "targets": targets,
			"base": int(cast.get("base_target", 0)),
			"threshold": int(cast.get("threshold", 0)), "lent": _cast_payers(cast.get("lent", [])),
			"boost": int(cast.get("boost", 0)), "boost_sources": _cast_payers(cast.get("boost_sources", [])),
			"interference": int(cast.get("interference", 0)),
			"interference_sources": _cast_payers(cast.get("interference_sources", [])),
			"conduit": (conduit.unit_id if conduit != null else ""), "conduit_shaken": shaken,
			"pools": pools, "once": bool(effect.get("once", str(effect.get("duration", "")) == "once")),
			"open": bool(cast.get("interference_open", false))})
	return out


## One payer list of a cast as the core reads it: `[[unit key, tokens]..]` in spend order.
static func _cast_payers(srcs: Array) -> Array:
	var rows: Array = []
	for s in srcs:
		var sd := s as Dictionary
		var su: GameUnit = sd.get("unit")
		if su != null:
			rows.append([su.unit_id, int(sd.get("tokens", 0))])
	return rows


## P4.D-14: split fire's aim of `parts` (the volley's groups, {target, shots}): one {member, weapon, target} per shot in the table's
## group order; [] for one group. The member is the unit NAME (`sim.rs split_plan` finds it by name), the target its roster key.
static func split_aim(parts: Array) -> Array:
	var aim: Array = []
	for p in parts if parts.size() > 1 else []:
		for shot in p["shots"]:
			aim.append({"member": (shot["member"] as GameUnit).get_name(), "weapon": str(shot["profile"].get("name", "")), "target": (p["target"] as GameUnit).unit_id})
	return aim


## An aim that names one (member, weapon) for two targets: the core fires that weapon once and pools the rest (`split_weapon_reaimed`).
static func _aim_ambiguous(aim: Array) -> bool:
	var seen := {}
	for e in aim:
		var key := "%s|%s" % [e["member"], e["weapon"]]
		if seen.get(key, e["target"]) != e["target"]:
			return true
		seen[key] = e["target"]
	return false


## Step 42c-2: the table's shot rows of one AI volley (`_solo_resolve_ai_volley` writes one per shot, in `shots` order,
## before it skips a weapon with no attacks), and the shots that roll (attacks > 0, same order: the order of the core's
## hit rolls; all of them when none rolls, so the show only closes). A silent weapon has no hit roll to hang its row on,
## so `_present` writes them all at the first hit roll, or at the end when none rolls.
static func _record_shots(main, unit: GameUnit, target: GameUnit, shots: Array, indirect_held: bool) -> Array:
	var rolling: Array = []
	for shot in shots:
		var d: Dictionary = main._solo_shot_eligibility(shot["member"], shot["profile"], shot, target, indirect_uses_declaration() and indirect_granted(unit, null), indirect_held)
		var attacks := int((d["report"] as Dictionary)["attacks"])
		main._solo_record_shot(unit, shot["member"], target, shot["profile"], int(d["sighted"]), int(d["bearers"]),
			int(shot["max"]), attacks, int(reach_vs(main.solo_controller, float(shot["reach"]), target, shot["member"])))
		if attacks > 0:
			rolling.append(shot)
	return rolling if not rolling.is_empty() else shots


## The melee show on the core's steps (presentation only: stage cards and hit cues, no die, no state, no log line). `show` holds the
## open card's title (`cur`), the charger (`att`), the charged unit (`def`) and the unit of the last hit roll (`striker`). A card
## is titled when it closes, so a line can still rename the open one (the Impact dice are thrown before the line that names them).
static func _melee_card(main, show: Dictionary, next: String) -> void:
	if str(show["cur"]) != next:
		await main._solo_stage_phase(str(show["cur"]))
		show["cur"] = next


## Before each hit roll the striker's card opens (the charger's side: "<charger> strikes"; the other: "Counter" after the
## core's strike-first line, else "<target> strikes back"); after each save roll the hits burst at the struck models; the
## morale roll opens "Morale"; the end closes the open card.
static func _melee_beat(main, transcript: Array, show: Dictionary, ev: String, a: Dictionary, faces: Array) -> void:
	var kind := str(a.get("kind", ""))
	if ev == "done":
		await main._solo_stage_phase(str(show["cur"]))
	elif ev != "throw" and ev != "thrown":
		return
	var roller := _roller_of(main, show["att"], transcript, str(a.get("owner", "")), str(a.get("owner_key", "")))
	var side := func(u: GameUnit) -> int: return _side_of(main, int(u.unit_properties.get("player_id", 0)))
	var own: bool = roller != null and side.call(roller) == side.call(show["att"])
	if ev == "throw" and kind == "attack":
		show["striker"] = roller
		var counter: bool = not own and bool(show.get("counter", false))
		show.erase("counter")
		await _melee_card(main, show, "%s strikes" % (show["att"] as GameUnit).get_name() if own else "Counter" if counter \
			else "%s strikes back" % (show["def"] as GameUnit).get_name())
	elif ev == "throw" and kind == "morale":
		await _melee_card(main, show, "Morale")
	elif ev == "thrown" and kind == "defense" and show.get("striker") != null and roller != null \
			and side.call(show["striker"]) != side.call(roller):
		var saves := int(rules_core().combat_faces_to_hits(PackedInt64Array(faces), int(a["target"])))
		main._vfx_hit_strip(roller, faces.size(), saves, show["striker"])


## The result line's rule in the player's words: the core names Regeneration for every rule that ignores
## a wound. `show["ignored"]` holds each roller's wounds per printed rule, from the core's roll lines.
static func _melee_result_plain_text(show: Dictionary, text: String) -> String:
	var re := RegEx.create_from_string(" \\(\\d+ wounds? cancelled by Regeneration (?:does|do) not count\\)")
	var hit := re.search(text)
	if hit == null:
		return text
	var by_roller: Dictionary = show.get("ignored", {})
	var counts := {}
	for roller in by_roller:
		for rule in by_roller[roller]:
			counts[rule] = int(counts.get(rule, 0)) + int(by_roller[roller][rule])
	var parts: Array[String] = []
	var total := 0
	for rule in counts:
		var n := int(counts[rule])
		if n <= 0:
			continue
		total += n
		parts.append("%d wound%s ignored by %s" % [n, "" if n == 1 else "s", str(rule)])
	if parts.is_empty():
		return text.replace(" cancelled by Regeneration ", " ignored by Regeneration ")
	var note := " (%s %s not count)" % [" and ".join(PackedStringArray(parts)), "does" if total == 1 else "do"]
	return text.substr(0, hit.get_start()) + note + text.substr(hit.get_end())


## Count one core wound-ignore roll line under its roller and printed rule name. Bypass lines
## ("ignore Regeneration — no ... roll") and zero-ignored rolls add nothing: only the rule that
## really ignored a wound is named.
static func _melee_ignored_line(show: Dictionary, text: String) -> void:
	var re := RegEx.create_from_string("^(.+) rolls \\d+ (.+) di(?:e|ce) \\(\\d+\\+\\) — (\\d+) wounds? ignored$")
	var hit := re.search(text)
	if hit == null or int(hit.get_string(3)) <= 0:
		return
	var rule := hit.get_string(2)
	match rule:
		"regeneration": rule = "Regeneration"
		"self-repair": rule = "Self-Repair"
		"resistance": rule = "Resistance"
	var by_roller: Dictionary = show.get("ignored", {})
	var roller := hit.get_string(1)
	var counts: Dictionary = by_roller.get(roller, {})
	counts[rule] = int(counts.get(rule, 0)) + int(hit.get_string(3))
	by_roller[roller] = counts
	show["ignored"] = by_roller


## The cards a core line opens or renames, before the line is logged: Impact, the strike-back nobody rolls, the result, Morale
## without a roll, Consolidation.
static func _melee_line(main, show: Dictionary, line: Dictionary) -> void:
	var text := str(line["text"])
	_melee_ignored_line(show, text)
	if text.contains("Impact(") and text.contains(" rolls "):
		show["cur"] = "Impact"
	elif text.begins_with("Counter: "):
		show["counter"] = true
	elif text.contains("no melee weapons"):
		await _melee_card(main, show, "%s strikes back" % (show["def"] as GameUnit).get_name())
	elif text.begins_with("Melee result:"):
		line["text"] = _melee_result_plain_text(show, text)
		await _melee_card(main, show, "Melee result")
	elif text.begins_with("Consolidation:") or text.contains(" consolidates "):
		await _melee_card(main, show, "Consolidation")
	elif str(show["cur"]) == "Melee result" and text.contains("morale"):
		await _melee_card(main, show, "Morale")


## Step 42b: the table's show around an AI volley (_solo_resolve_ai_volley's calls in its order) on the core's steps:
## at the first hit roll the announce (the core says its line), the fan and the Declaration beat; a tracer before each
## hit roll (`shots`: the shots that roll, in the table's order); a weapon's hit strip and beat after its saves, or at
## the next hit roll or the end if it missed; before the morale roll or at the end the outcome toast and the Result beat;
## the Morale beat. A refusal only closes.
static func _present(main, unit: GameUnit, target: GameUnit, shots: Array, st: Dictionary, ev: String, a: Dictionary,
		faces: Array) -> void:
	var kind := str(a.get("kind", ""))
	# Step 42c-2: the rows at the first hit roll, or at the end; never at a refusal (the table then writes them).
	if not st.has("rolling") and (ev == "done" or (ev == "throw" and kind == "attack")):
		st["rolling"] = _record_shots(main, unit, target, shots, st["indirect_held"])
	shots = st.get("rolling", shots)
	var n: int = st["n"]
	var prev := str((shots[clampi(n - 1, 0, shots.size() - 1)]["profile"] as Dictionary).get("name", "weapon"))
	if ev == "throw" and kind == "attack":
		if n == 0:
			# One snapshot per target, after any opening effects. Failed saves can multiply or be ignored.
			st["wounds_before"] = main._solo_unit_wounds_now(target)
			st["announce"] = main._solo_show_attack_announce(unit, target, "fires at", false)
			main._solo_show_fan_for_unit(unit)
			await main._solo_stage_phase("Declaration", SoloController.Pace.ANNOUNCE)
		elif st["open"]:
			await main._solo_stage_phase(prev)
		var shot: Dictionary = shots[mini(n, shots.size() - 1)]
		# The table's own reading (`_solo_resolve_ai_volley`): Indirect fire, own or granted, tests no sight line, so its cue
		# draws no chalk tracer (deletion blocker before PLAN_FIRST_DELETION step 35).
		var granted := indirect_granted(unit, null)
		var d: Dictionary = main._solo_shot_eligibility(shot["member"], shot["profile"], shot, target, granted, st["indirect_held"])
		var pairs: Array = d["pairs"]
		main._vfx_volley(shot["member"], target, shot["profile"],
			pairs.slice(0, int(d["bearers"]) if int(d["bearers"]) >= 0 else pairs.size()),
			bool((shot["profile"] as Dictionary).get("indirect", false)) or granted)
		st.merge({"n": n + 1, "open": true}, true)
	elif ev == "thrown" and kind == "defense":
		var saves := int(rules_core().combat_faces_to_hits(PackedInt64Array(faces), int(a["target"])))
		st.merge({"hits": st["hits"] + faces.size(), "landed": st["landed"] + faces.size() - saves, "open": false}, true)
		main._vfx_hit_strip(target, faces.size(), saves)
		await main._solo_stage_phase(prev)
	elif ev == "done" or (ev == "throw" and kind == "morale"):
		if st["open"]:
			st["open"] = false
			await main._solo_stage_phase(prev)
		if not st["result"]:
			st["result"] = true
			main._solo_clear_announce(st["announce"])
			main._solo_clear_auto_fan()
			var dealt := maxi(0, int(st.get("wounds_before", 0)) - int(main._solo_unit_wounds_now(target)))
			await main._solo_show_outcome(CoreActivation.volley_outcome(target, st["hits"], dealt,
				int(st["before"]) - main._solo_combined_alive(target)))
			await main._solo_stage_phase("Result")
		if ev == "done" and int(st["landed"]) > 0:
			await main._solo_stage_phase("Morale")
		if ev == "done":
			main._solo_stage_end()
	elif ev != "throw" and ev != "thrown":
		main._solo_clear_announce(st["announce"])
		main._solo_clear_auto_fan()
		main._solo_stage_end()


## P4.D-41: the outcome sentence the AI volley toast shows, moved verbatim out of the table so the core door owns it.
## DN-2: the table's wrapper is gone; the AI volley resolver asks this sentence itself.
static func volley_outcome(target: GameUnit, hits: int, wounds: int, lost: int) -> String:
	return "%s: %d hit%s → %d %s — %s loses %d model%s" % [target.get_name(), hits, ("" if hits == 1 else "s"),
		wounds, ("wound lands" if wounds == 1 else "wounds land"), target.get_name(), lost, ("" if lost == 1 else "s")]


## Step 38b / volley_shots DOOR: the weapons of a human volley as `_present_human` shows them, {member, profile}, in the
## core's roll order: what the volley's own selection seam keeps (`NmlCore.volley_shots`) on a throw-away replay of the
## session's transcript `t` (with its shoot intent) on handle `h`, each weapon that rolls dice.
static func _human_shots(main, unit: GameUnit, target: GameUnit, h: int, t: Array) -> Array:
	var out: Array = []
	for shot in volley_record(main, unit, target, h, t):
		if int(shot["attacks"]) > 0:
			out.append({"member": shot["member"], "profile": shot["profile"]})
	return out


## volley_shots DOOR: every weapon the core's volley keeps against `target` (in range; attacks 0 = it fires nothing, `why`
## says why), {member, profile, attacks, why}. `h`/`t` default to the unit's open session plus a shoot intent at the
## declared mode. No session or a refused replay = []. An inexact record (a roll before the volley starved) is shown as
## the core recorded it and said once on the console. The profile is the member's own weapon profile by name, with the
## core's attack count.
static func volley_record(main, unit: GameUnit, target: GameUnit, h := 0, t: Array = []) -> Array:
	var core: Object = (main.solo_controller as SoloController)._core_node_ready() if main.solo_controller != null else null
	if core == null or unit == null or target == null:
		return []
	if h == 0:
		var s: Dictionary = _sessions.get(unit.unit_id, {})
		if s.is_empty():
			return []
		h = int(s["handle"])
		t = _tape(main, unit, s)
		t.append({"t": "intent", "kind": human_shot_mode(main, unit), "shoot": target.unit_id, "no_step": true})
		TeleportLanding.attach(s, t)
	var r: Dictionary = core.volley_shots(h, unit.unit_id, t, main.object_manager._strict_movement_enforced())
	if not bool(r.get("exact", false)):
		push_warning("volley_shots: %s at %s answered %s (exact: false) - the shown weapons may differ from the dice" % [
			unit.get_name(), target.get_name(), str(r.get("step", "?"))])
	var members := {}
	for m in [unit] + unit.get_attached_heroes():
		members[(m as GameUnit).unit_id] = m
	var out: Array = []
	for shot in r.get("shots", []):
		var member := members.get(str(shot["member"])) as GameUnit
		if member == null or str(shot["weapon"]) == "" or str(shot["why"]) == "Limited: used up":
			continue   # the shoot-target door's rows (a cut that left no reach, a spent Limited weapon) fire nothing
		var weapons: Array = (member.source_data as OPRApiClient.OPRUnit).weapons if member.source_data is OPRApiClient.OPRUnit else []
		var profile := {"name": str(shot["weapon"])}
		for p in AiShooting.profiles_in_range(weapons, 0.0):
			if str((p as Dictionary).get("name", "")) == str(shot["weapon"]):
				profile = (p as Dictionary).duplicate()
				break
		profile["attacks"] = int(shot["attacks"])
		out.append({"member": member, "profile": profile, "attacks": int(shot["attacks"]), "why": str(shot["why"])})
	return out


## GF 3.6.1 p. 1, Shaken: is the whole unit (the host or a living joined Hero) Shaken? The rules core's answer
## (`NmlCore.whole_unit_shaken`; from EPOCH_199_MARK_GRANTS any living member counts, below 199 the host's own flag).
## The table passes the flags, decides nothing.
static func whole_unit_shaken(unit: GameUnit) -> bool:
	if unit == null:
		return false
	var host := unit
	if unit.has_method("is_attached") and unit.is_attached() and unit.get_attached_to() is GameUnit:
		host = unit.get_attached_to() as GameUnit
	var heroes := []
	for h in host.get_attached_heroes():
		var hu := h as GameUnit
		if hu != null:
			heroes.append([not hu.is_destroyed(), hu.is_shaken])
	return bool(rules_core().whole_unit_shaken(not host.is_destroyed(), host.is_shaken, heroes, AiActRecorder.rules_epoch))


## GF 3.6.1 p. 1, Shaken. Only the acting unit must idle. A defender may still strike back.
static func shaken_refusal(unit: GameUnit) -> String:
	var why: String = str(rules_core().shaken_idle_refusal(whole_unit_shaken(unit), false, AiActRecorder.rules_epoch))
	return "" if why.is_empty() else "%s (%s)" % [why, OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))]


## Whether the unit began its open activation Shaken (the session snapshot, else its current whole-unit answer).
static func started_shaken(unit: GameUnit) -> bool:
	return bool((_sessions.get(unit.unit_id, {}) as Dictionary).get("started_shaken", not shaken_refusal(unit).is_empty()))


## Wheel and targeting entry. Only Shoot needs the additional Rush check.
static func attack_refusal(main, unit: GameUnit, melee: bool) -> String:
	var host: GameUnit = main._solo_combat_unit(unit)
	var reason := shaken_refusal(host)
	if melee or not reason.is_empty():
		return reason
	var s: Dictionary = _sessions.get(host.unit_id, {})
	if s.is_empty() or int(main.object_manager._movement_cap) == CAP_OFF:
		return ""
	var core: Object = main.solo_controller._core_node_ready()
	var verdict: Dictionary = core.rush_shot_refusal(int(s["handle"]), host.unit_id, human_shot_mode(main, host), _tape(main, host, s))
	if not verdict.get("ok", false):
		push_error("rush_shot_refusal: %s" % verdict.get("reason", "missing verdict"))
		return ""
	return str(verdict["reason"])


## Pick before range checks. A cancelled attack moves nothing. A new declaration starts fresh.
static func aim_landing(main, unit: GameUnit, target: GameUnit = null) -> void:
	var s: Dictionary = _sessions.get(unit.unit_id, {})
	if s.is_empty() or not TeleportLanding.may_offer(unit): return
	s.erase("landing")
	var mode := AiDecision.Action.CHARGE if target else human_shot_mode(main, unit)
	await TeleportLanding.offer(main, unit, s.transcript + [{"t": "intent", "kind": mode}], s, target)


## Shoot-target DOOR: whether `unit` may shoot `target` is the core's answer - the volley_shots record of the unit's open
## session with a shoot intent at the declared mode; valid when a weapon rolls dice. {"ok": true}, or {"ok": false,
## "shots": record} (the refusal text reads the record's reach, cut and hold_lost), or {"ok": false, "refused": why} when no
## session answers (no open activation, or an inexact replay): a logged refusal, never the table's maths.
static var target_door_runs := 0


static func shoot_verdict(main, unit: GameUnit, target: GameUnit) -> Dictionary:
	var core: Object = (main.solo_controller as SoloController)._core_node_ready() if main.solo_controller != null else null
	var s: Dictionary = _sessions.get(unit.unit_id, {})
	var why := "%s has no open activation in the rules core - press Activate first" % unit.get_name()
	why = why if core == null or s.is_empty() else TableWatch.follow(main, unit)
	if not why.is_empty(): return _target_refused(unit, target, why)
	var t := _tape(main, unit, s) + [{"t": "intent", "kind": human_shot_mode(main, unit), "shoot": target.unit_id, "no_step": true}]
	TeleportLanding.attach(s, t)
	var r: Dictionary = core.volley_shots(int(s["handle"]), unit.unit_id, t, main.object_manager._strict_movement_enforced())
	target_door_runs += 1
	return shoot_answer(r)


## Shoot-target DOOR answer mapping: `ok`, `shots` and the core's read-only `refusal` detail handed on unchanged;
## a missing exact replay is the only engine-failure text.
static func shoot_answer(r: Dictionary) -> Dictionary:
	if not bool(r.get("exact", false)):
		return {"ok": false, "refused": "the rules core could not check this target (%s)" % str(r.get("reason", r.get("step", "?")))}
	var shots: Array = r.get("shots", [])
	var out := {"ok": shots.any(func(x: Dictionary) -> bool: return int(x["attacks"]) > 0), "shots": shots}
	if r.has("refusal"): out["refusal"] = r["refusal"]
	return out


static func _target_refused(unit: GameUnit, target: GameUnit, why: String) -> Dictionary:
	push_warning("shoot target: %s at %s refused: %s" % [unit.get_name(), target.get_name(), why])
	return {"ok": false, "refused": why}


## Step 38b: what `_run_human_shooting` shows around a volley, on the core's steps: the Declaration beat at the first hit
## roll; a tracer before each hit roll; a weapon's hit strip and beat after its saves, or at the next hit roll or the end
## if it missed; the Result beat before the morale roll or at the end; the Morale beat and the close. The table's human
## volley shows no announce card and no outcome toast (those are the AI's), so neither does this. A refusal only closes.
static func _present_human(main, unit: GameUnit, target: GameUnit, shots: Array, st: Dictionary, ev: String, a: Dictionary,
		faces: Array) -> void:
	var kind := str(a.get("kind", ""))
	var n: int = st["n"]
	var prev := str((shots[clampi(n - 1, 0, shots.size() - 1)]["profile"] as Dictionary).get("name", "weapon"))
	if ev == "throw" and kind == "attack":
		if n == 0:
			await main._solo_stage_phase("Declaration")
		elif st["open"]:
			await main._solo_stage_phase(prev)
		var shot: Dictionary = shots[mini(n, shots.size() - 1)]
		var profile: Dictionary = shot["profile"]
		main._vfx_player_volley(shot["member"], target, profile, bool(profile.get("indirect", false))
			or indirect_granted(unit, target))
		st.merge({"n": n + 1, "open": true}, true)
	elif ev == "thrown" and kind == "defense":
		st["open"] = false
		var saves := int(rules_core().combat_faces_to_hits(PackedInt64Array(faces), int(a["target"])))
		main._vfx_hit_strip(target, faces.size(), saves)
		await main._solo_stage_phase(prev)
	elif ev == "done" or (ev == "throw" and kind == "morale"):
		if st["open"]:
			st["open"] = false
			await main._solo_stage_phase(prev)
		if not st["result"]:
			st["result"] = true
			await main._solo_stage_phase("Result")
		if ev == "done":
			await main._solo_stage_phase("Morale")
			main._solo_stage_end()
	elif ev != "throw" and ev != "thrown":
		main._solo_stage_end()


## The unit a roll belongs to: the core names it by roster key (`owner_key`: two units may share a display name, and a
## unit may be renamed mid-game). Only when the core could not tell: the actor or the target of its shot by `owner`
## (the name), else the actor.
static func _roller_of(main, unit: GameUnit, transcript: Array, owner: String, owner_key: String = "") -> GameUnit:
	var keyed = main.opr_army_manager.game_units.get(owner_key)
	if keyed is GameUnit:
		return keyed
	if unit.get_name() == owner:
		return unit
	for e in transcript:
		if str((e as Dictionary).get("t", "")) == "intent":
			var foe = main.opr_army_manager.game_units.get(str((e as Dictionary).get("shoot", "")))
			if foe is GameUnit and (foe as GameUnit).get_name() == owner:
				return foe
	return unit


## The unit name a roll's label shows: a lone hero (its host has no model left) rolls for its host in the table's log, which was
## aimed at the host ("AI (Cultists) defends"); every other roller shows the owner the core named.
static func _shown_owner(roller: GameUnit, owner: String) -> String:
	var host = roller.get_attached_to()
	return (host as GameUnit).get_name() if host is GameUnit and (host as GameUnit).get_alive_count() <= 0 else owner


## Every living model on the table and its position at the activation start, in get_alive_models() order; as the board has it (`at_rest`).
static func _start_models(main) -> Array:
	return at_rest(main.solo_controller, _living_models.bind(main))


static func _living_models(main) -> Array:
	var out: Array = []
	for gu in main.opr_army_manager.game_units.values():
		for m in (gu as GameUnit).get_alive_models():
			if m.node != null and is_instance_valid(m.node):
				out.append({"model": m, "at": m.node.global_position})
	return out


## `_start_models` with the places of the core's board `h`, the one this call was given: from the Start, or after a cast. Since
## then a unit's player may have put it elsewhere, or hold it in the hand (online the other table sees each step of that drag),
## and a landing names the place on the board. The table's own places stay for the acting unit with its joined Heroes, which walked
## on purpose, and for a unit with another number of figures than on the board: one was taken off by hand, or it rides in a
## transport or waits in reserve (no places there). Only the number is compared: one off and one back on is not noticed.
static func _board_models(main, h: int, active: GameUnit) -> Array:
	var out := _start_models(main)
	var units: Dictionary = (main.solo_controller as SoloController)._core_node_ready().plain_of(h).get("units", {})
	for gu: GameUnit in main.opr_army_manager.game_units.values():
		var at: Array = (units.get(gu.unit_id, {}) as Dictionary).get("positions", [])
		var rows := out.filter(func(e: Dictionary) -> bool: return (e["model"] as ModelInstance).unit == gu)
		if main._solo_combat_unit(gu) == main._solo_combat_unit(active) or rows.size() != at.size():
			continue
		for i in at.size():
			rows[i]["at"] = Vector3(at[i][0], at[i][1], at[i][2])
	return out


## The start model of `gu` that stands at `at` on the table (XZ, within a millimetre); null when none does. The height is
## not compared: a placed position carries the drag's lift (the drop is checked before the models settle), the model's own
## node is back on the table.
static func _model_at(start_models: Array, gu: GameUnit, at: Vector3) -> ModelInstance:
	for e in start_models:
		var m: ModelInstance = e["model"]
		var p: Vector3 = e["at"]
		if m.unit == gu and Vector2(p.x, p.z).distance_to(Vector2(at.x, at.z)) < 0.001:
			return m
	return null


## The drop door gives the core the spot a player let the model go at; after that the table moves a base that overlaps another
## one clear of it. A wound of the acting unit or its joined hero then lands where nobody stands: the slot names the model, in the
## list the session captured (the living list moves up when a model falls). A computer's unit has no session: its call's own
## `start_models` are that list, for a walk of at most `STOOD_IN`, which the core reads as a Hold (the unit keeps its start there).
## null: no such model, it is dead, or it stands elsewhere.
static func _shifted_model(main, active: GameUnit, gu: GameUnit, slot: int, start_models: Array, at: Vector3) -> ModelInstance:
	if main._solo_combat_unit(gu) != main._solo_combat_unit(active):
		return null
	var session: Dictionary = _sessions.get(active.unit_id, {})
	var captured := _models_by_slot(session.get("start_models", start_models), gu)
	if slot < 0 or slot >= captured.size() or not (captured[slot] as ModelInstance).is_alive:
		return null
	var here: Vector3 = (captured[slot] as ModelInstance).node.global_position
	var off_in := Vector2(here.x - at.x, here.z - at.z).length() / SoloController.INCHES_TO_METERS
	return captured[slot] if not session.is_empty() or off_in <= STOOD_IN + 0.001 else null


## P4.0-1: `gu`'s start models in capture order. The core names a model by its slot, the index it had in its unit's list of
## living models when the board was captured (BattleSim.capture: get_alive_models() order, the order `_start_models` keeps).
static func _models_by_slot(start_models: Array, gu: GameUnit) -> Array:
	return start_models.filter(func(e: Dictionary) -> bool: return (e["model"] as ModelInstance).unit == gu) \
		.map(func(e: Dictionary) -> ModelInstance: return e["model"])


## Under this name `done` keeps whether the core has killed `m`: the same name at every table, for a cut attack that goes on.
static func _fell(m: ModelInstance) -> String:
	return "fell:%s:%d" % [(m.unit as GameUnit).unit_id, (m.unit as GameUnit).models.find(m)]


## The core's places `at`, each by the model of `gu` it is for. The core also places a model that was taken off by hand under its dice:
## nobody stands there, and the others keep their own places. `fell` holds whom the core has killed by then (`_fell`). {} = the lists do
## not belong together.
static func _places_of(start_models: Array, gu: GameUnit, at: Array, fell: Dictionary) -> Dictionary:
	var held := _models_by_slot(start_models, gu)
	var alive := held.filter(func(m: ModelInstance) -> bool: return m.is_alive)
	if alive.size() != at.size():
		alive = held.filter(func(m: ModelInstance) -> bool: return not fell.get(_fell(m), false))
	var out := {}
	for i in at.size() if alive.size() == at.size() else 0:
		out[alive[i]] = at[i]
	return out


## Only a living model of the core's board is landed on, and Reanimation stands its own up (`_land_reanimation`). So an `m` that is off the
## table was taken off by hand under the dice, or fell by what `lm` tells again: true, and it stays off. The first is said once. A cut
## attack that goes on cannot tell the two apart from its own record.
static func _taken_off(main, m: ModelInstance, lm: Dictionary, done: Dictionary) -> bool:
	var fell := _fell(m)
	var known: bool = done.get(fell, false)
	done[fell] = known or bool(lm["dead"])
	if not m.is_alive and not known and not done.has("again") and not done.has("said:" + fell):
		done["said:" + fell] = true
		main._log_rule_event(BattleLog.Category.COMBAT, "%s: a model left the table under the dice, its wounds go with it." % (m.unit as GameUnit).get_name())
	return not m.is_alive


## Members who are set down each for himself (`who`, `TeleportLanding.space`): the middle of each where the core has stood it, for his mark and
## the record. Not reckoned from the plan: whoever fell to Dangerous ground before the landing has moved the middle of his unit since. Read once:
## the rows carry no step, and every other move of an activation that could stand the first member on the chosen spot comes after the jump.
static func _note_ends(rows: Array, done: Dictionary) -> void:
	var ends := {}
	for row: Dictionary in rows:
		var at := MoveIntent.anchor_of(row.get("moved_to", []))
		ends[row["unit"]] = Vector2(at.x, at.z)
	if not ends.is_empty() and done["ends"].is_empty() and ends.keys() == done["who"] and ends.values()[0].distance_to(done.get("teleport_to", Vector2.INF)) < 0.001:
		done["ends"] = ends


## Lands one step's landings on the table (O4 b): a wound shows at once on the wound marker, the dead leave right
## after the saves. Every need_roll repeats the earlier landings; `done` skips what this activation already landed. The list grows
## at its end, but for a move after the melee left to the core: the spot shown for the question is gone, and the spot after the
## move has its number. So a move counts as landed by its number and its spots.
## P4.0-2: what is remembered is the landing, `(event index, unit, slot)` -> the model it landed on, not the model: a model
## wounded by one landing and wounded or killed by a later one takes both.
## P4.0-1: each landed model also carries the core's `(unit, slot)`. For now the position still decides which model it is
## (the 1 mm XZ match, as before: a table that lost a model after the capture shifts its slot list, the position stays
## right); the slot is the cross-check, and a landing whose slot names another model is a push_error, never silent.
static func land_step(main, active: GameUnit, landings: Array, start_models: Array, done: Dictionary) -> void:
	var fallen := {}   # whom the core has killed up to this landing (`_fell`)
	for event in landings.size():
		var entry: Dictionary = landings[event]
		var lgu: GameUnit = main.opr_army_manager.game_units.get(str(entry["unit"]))
		var by_slot: Array = _models_by_slot(start_models, lgu) if lgu != null else []
		for lm: Dictionary in entry.get("models", []):
			if bool(lm["dead"]) and int(lm["slot"]) in range(by_slot.size()): fallen[_fell(by_slot[int(lm["slot"])])] = true
		if lgu != null and not (entry.get("moved_to", []) as Array).is_empty():
			var key := "%d:%s:move:%s" % [event, entry["unit"], entry["moved_to"]]
			if lgu == active and not done.has(key):   # 27c: the active unit's own move is a fall's - the model the core moved
				done["moved_self"] = _moved_model(start_models, lgu, entry["moved_to"])
			_note_ends(landings.slice(event, event + done.get("who", []).size()), done)
			_land_push(main, lgu, entry["moved_to"], start_models, done, key, entry.get("pose", {}), fallen)
			continue
		var reg = main.opr_army_manager.regiments.get(lgu.unit_id) if lgu != null else null
		if reg != null:   # AoF:R p.9: a regiment's wounds go on its pool, the back row first (`_land_regiment`)
			await _land_regiment(main, lgu, reg, entry, "%d:%s" % [event, entry["unit"]], by_slot, done)
			continue
		var died: Array[ModelInstance] = []
		for lm in entry["models"]:
			var slot := int(lm["slot"])
			var landed_key := "%d:%s:%d:%d" % [event, entry["unit"], slot, lm["wounds_left"]]
			if done.has(landed_key):
				continue   # a repeat; the model may stand elsewhere by now (Ethereal, Dash place it at the activation's end)
			var m: ModelInstance = _model_at(start_models, lgu, lm["at"]) if lgu != null else null
			if _charge_landing and slot >= 0 and slot < by_slot.size():
				m = by_slot[slot]   # P4.D-48: the core moved the model first; its slot names it
			var shifted: ModelInstance = _shifted_model(main, active, lgu, slot, start_models, lm["at"]) if m == null and lgu != null else null
			if m == null and shifted == null:
				push_error("CoreActivation.land_step: no model of %s at %s" % [entry["unit"], lm["at"]])
				continue
			if shifted != null:
				m = shifted
			elif (by_slot[slot] if slot >= 0 and slot < by_slot.size() else null) != m:
				push_error("CoreActivation.land_step: slot %d of %s is not the model at %s" % [slot, entry["unit"], lm["at"]])
			done[landed_key] = m
			if _taken_off(main, m, lm, done):
				continue
			var before := m.wounds_current
			if bool(lm["dead"]):
				m.apply_damage(before)
				main._vfx_pip(ResultPips.Kind.KILL, m, 1)
				died.append(m)
			elif int(lm["wounds_left"]) < before:
				m.wounds_current = int(lm["wounds_left"])
				main._vfx_pip(ResultPips.Kind.WOUND, m, before - m.wounds_current)
				main.radial_menu_controller._update_wound_marker(m)
				if main.network_manager != null and main.network_manager.has_method("broadcast_model_wounds"):
					main.network_manager.broadcast_model_wounds(m)
			elif int(lm["wounds_left"]) > before:
				# H-5a (Plan H): more wounds left than the model holds = the core healed it (Mend, `sim.rs` `tray_mend`, which
				# also said the table's line); the table's own writers, as `_solo_apply_mend`.
				m.heal(int(lm["wounds_left"]) - before)
				main.radial_menu_controller._update_wound_marker(m)
				if main.network_manager != null and main.network_manager.has_method("broadcast_model_wounds"):
					main.network_manager.broadcast_model_wounds(m)
		if not died.is_empty():
			main._core_said_losses = bool(entry.get("loss_line", false))   # step 27: the core said this loss line
			await main._solo_remove_dead_models(lgu, died, int(lgu.unit_properties.get("player_id", 1)))
			main._core_said_losses = false
## AoF: Regiments p.9 ("remove one model as a casualty from the back row"): a landing on a regiment goes on its wound pool
## (`apply_regiment_wounds`), as the table's own pool always did, so the counter, the rearmost models and the tray
## stay one and a later pooled wound revives nobody. `NmlCore.regiment_split_wound` answers the landing's unique slots,
## landed wounds, Split verdict and anchor; `done["regw:<unit>"]` keeps each capture slot's wounds as the core left
## them; a model the core picked out of the back-row order keeps its own (`_regiment_picks`, `Regiment.picked`). The models
## the pool took are remembered in `done` for `land_delta`.
static func _land_regiment(main, gu: GameUnit, reg, entry: Dictionary, key: String, by_slot: Array, done: Dictionary) -> void:
	var wkey := "regw:%s" % gu.unit_id
	if by_slot.any(func(m: ModelInstance) -> bool: return not m.is_alive):   # the block's own count may not know of one a hand took off
		main.opr_army_manager.refresh_regiment_pool(gu.unit_id, true)
	if not done.has(wkey):
		done[wkey] = by_slot.map(func(m: ModelInstance) -> int: return m.wounds_current)
	# a figure that a hand has taken off since holds nothing any more
	var core_w: Array = range(by_slot.size()).map(func(i: int) -> int: return done[wkey][i] if by_slot[i].is_alive else 0)
	var rows: Array = []
	for lm in entry["models"]:
		var slot := int(lm["slot"])
		if done.has("%s:%d" % [key, slot]) or slot < 0 or slot >= core_w.size():
			continue
		var off: bool = not by_slot[slot].is_alive and _taken_off(main, by_slot[slot], lm, done)
		done["%s:%d" % [key, slot]] = by_slot[slot] if off else null
		if off: continue
		var left := 0 if lm["dead"] else int(lm["wounds_left"])
		# A cut attack goes on: this landing may have come through before the word of it. Only what is missing of it on the figure lands.
		if done.has("again"): core_w[slot] = clampi(by_slot[slot].wounds_current, mini(left, core_w[slot]), maxi(left, core_w[slot]))
		rows.append({"slot": slot, "dead": bool(lm["dead"]), "wounds_left": left})
	var alive := gu.get_alive_models()
	var pool_left := 0
	for m in alive:
		pool_left += (m as ModelInstance).wounds_current
	var answer: Dictionary = rules_core().regiment_split_wound(
		PackedInt64Array(core_w), rows, int(reg.wounds_taken), pool_left,
		alive.size(), main._solo_combined_alive(gu), not main._solo_split_rules(gu).is_empty())
	core_w = Array(answer["core_w"])
	done[wkey] = core_w
	if int(answer["landed"]) == 0:
		return
	var said := bool(entry.get("loss_line", false))
	main._core_said_losses = said   # the core said the wounds line: the pool's signal stays quiet
	if bool(answer["check_split"]):
		if int(answer["keep_wounds"]) >= 0:
			main.opr_army_manager.apply_regiment_wounds(reg, int(answer["keep_wounds"]), null, true, said, true)
		await main._solo_split_from_last_model(gu, gu.get_alive_models()[0] as ModelInstance, bool(answer["lethal"]))
	main.opr_army_manager.apply_regiment_wounds(reg, int(answer["final_taken"]), _regiment_picks(gu, by_slot, core_w), true, said, true)
	main._core_said_losses = false
	var lost := 0
	for i in alive.size():
		if not (alive[i] as ModelInstance).is_alive:
			done["%s:r%d" % [key, i]] = alive[i]
			lost += 1
	# A Dangerous step may only announce wounds. The pool parks no individual
	# models, so the usual model death signal cannot report these casualties.
	if lost > 0 and not bool(entry.get("loss_line", false)):
		var left := SoloController.combined_alive(gu)
		var line := "%s destroyed" % gu.get_name()
		if left > 0:
			line = "%s loses %s (%d/%d)" % [gu.get_name(), "a model" if lost == 1 else "%d models" % lost,
				left, SoloController.combined_total(gu)]
		main._log_rule_event(BattleLog.Category.COMBAT, line, main._solo_is_ai_unit(gu))


## The core's picks on a regiment (a Takedown's model, AoF:R 3.5.1 p.16): walking the models back to front, the pool's own
## order is a dead back row, then at most one model it is soaking, then whole models; a model that lost wounds past that
## point was picked and keeps them (model index -> wounds). `core_w`: each capture slot's wounds as the core left them.
## A picked model keeps its own remaining loss even when it happens to be last in the rank.
static func _regiment_picks(gu: GameUnit, by_slot: Array, core_w: Array, known := {}) -> Dictionary:
	var picked := {}
	var past_pool := false
	for i in range(gu.models.size() - 1, -1, -1):
		var m: ModelInstance = gu.models[i]
		var s := by_slot.find(m)
		var lost: int = maxi(m.wounds_max, 1) - (int(core_w[s]) if s >= 0 else 0)
		if lost <= 0:
			past_pool = true
		elif past_pool or known.has(i):
			picked[i] = lost
		elif lost < maxi(m.wounds_max, 1):
			past_pool = true   # the model the pool is soaking
	return picked


## H-8 (Plan H): a pre-attack beat's push (Mind Control) as its own step event: the unit's living models, in capture slot order,
## move to the core's positions with the table's own writer (`_apply_model_positions`), and their start entries follow them, so
## a later landing of the same activation (the volley's, `at` = the pushed position) finds them. Landed once (`done`).
static func _land_push(main, gu: GameUnit, to: Array, start_models: Array, done: Dictionary, key: String, pose: Dictionary, fallen: Dictionary) -> void:
	var landed := done.has(key)   # by an attack that was stopped: only the places the core names are taken up again
	done[key] = null
	var alive: Array = _models_by_slot(start_models, gu).filter(func(m: ModelInstance) -> bool: return m.is_alive)
	var fit := _places_of(start_models, gu, to, fallen)
	if landed and fit.is_empty(): return
	if fit.is_empty() and pose.is_empty():
		push_error("CoreActivation.land_step: %s was pushed with %d models in the core, the table holds %d" % [gu.get_name(), to.size(), alive.size()])
		return
	if fit.is_empty():   # a block stands by its pose, with the models it has
		RegimentTray.stand_at_core_pose(alive, pose, main.solo_controller.network_manager)
		return
	alive = fit.keys().filter(func(m: ModelInstance) -> bool: return m.is_alive)
	if not landed: main.solo_controller._apply_model_positions(alive, alive.map(func(m: ModelInstance) -> Vector3: return fit[m]), [], pose)
	for e in start_models:   # one that is off the table too: its old place may be another's now
		e["at"] = fit.get(e["model"], e["at"])


## The activation's final delta (binding step 17): Shaken onto the table; a unit that moved AND lost models is
## accepted only when its losses already landed per step, else nothing lands and done["unknown"] is set.
## `illegal` = the breaks the activation created (`new_breaks`, PLAN_FIRST_DELETION 3c): a unit named there is not moved.
static func land_delta(main, delta: Array, start_models: Array, done: Dictionary, illegal: Array = []) -> void:
	for d in delta:
		var gu: GameUnit = main.opr_army_manager.game_units.get(str(d["unit"]))
		if gu == null:
			continue
		if bool(d["unknown"]):
			var start_alive := start_models.filter(func(e) -> bool: return (e["model"] as ModelInstance).unit == gu)
			var landed := done.values()   # P4.0-2: the models some landing of this activation touched
			var landed_dead := start_alive.filter(func(e) -> bool: return landed.has(e["model"]) \
				and not (e["model"] as ModelInstance).is_alive and done.get(_fell(e["model"]), true))
			if landed_dead.size() != start_alive.size() - int(d["alive"]):
				push_error("CoreActivation.land_delta: %s moved and lost models the steps did not land" % gu.get_name())
				done["unknown"] = true
				return
		if bool(d["shaken"]) != gu.is_shaken:
			main.radial_menu_controller.card_toggle_shaken(gu)
			main._solo_mirror_shaken(gu)
			if gu.is_shaken:
				main._solo_drop_carried(gu, "shaken")
		_land_positions(main, gu, d, start_models, done, illegal)
		_land_ledger(main, gu, d, done)
		_land_versatile_mode(main, gu, d)   # before the stamps: it reads the table's own `versatile_pick_round`
		_land_own_step(main, gu, d)
		_land_stamps(main, gu, d)
		_land_pools(main, gu, d)
		_land_piercing(main, gu, d)
		_land_surprise(main, gu, d)
		_land_feats(main, gu, d, done.get("feat:" + gu.unit_id, {}))
		_land_once_latches(main, gu, d)
		if d.has("speed_debuff"):
			main._sync_unit_property(gu, "speed_debuff", d.speed_debuff if not d.speed_debuff.is_empty() else null)
		_land_growth(main, gu, d)
		_land_buffs(main, gu, d, int(done.get("move_kind", -1)))
		_land_spell_buffs(main, gu, d, done)
		_land_marks_left(main, gu, d)
		_land_beat_buffs(main, gu, d)
		_land_teleport(main, gu, d, done)


## HR-POS: the unit's surviving model positions after the activation (the delta's `positions`, capture slot order with the
## dead left out, world metres), present when the unit moved. A unit that lost models in the same activation (a Hazardous
## self-wound in the volley) and then stepped carries its survivors: they map onto the start models still alive, in order
## (the per-step landings already removed the same dead). The core's own steps move models the table never placed (the Hit & Run
## sidestep after a volley, `sim.rs` `tray_hit_and_run`, whose line the core already logged): each model that does not stand
## where the core left it (XZ, within `LAND_EPSILON_M`) is put there with the table's own writer (`_apply_model_positions`:
## MP move batch, surface height). A model the table already placed there (a walked move) is no news.
## meleefix: the landing tolerance of `_land_positions`, 0.01 mm: above the float32 noise of a spot both sides computed (the walked move
## agrees with the core to ~3e-6 m), below anything a rule measures.
const LAND_EPSILON_M := 0.00001

## DOOR-LAND-NO-LEGALITY (PLAN_FIRST_DELETION 3c): a unit the core's checker names in `illegal` (overlap, forbidden ground,
## off the board, coherency, an enemy within 1") is not moved: it stays where the table holds it, one line says why, and
## `land_illegal` counts it (the census). The volley's results and the step's stamps land as before. The ruling refuses an illegal
## OPTIONAL step; the charge door's moves (the charge, the 1" separation) are not optional: they land and only the counter shows them.
static var land_illegal := 0


## Lead ruling 3c: a step is judged by the breaks IT creates. `after` = the done step's `illegal` list (3b: the checker on the
## end board of every unit the call moved); a break the board before the activation (handle `h`) already had for the same
## unit, model and kind (overlap: and the same other base; coherency: per unit, i.e. "no worse") is not the step's.
static func new_breaks(core: Object, h: int, after: Array) -> Array:
	if after.is_empty():
		return after
	var units := PackedStringArray()
	for e in after:
		if not units.has(str(e["unit"])):
			units.append(str(e["unit"]))
	var had := {}
	for e in core.check_rest(h, units).get("illegal", []):
		had[_break_key(e)] = true
	return after.filter(func(e: Dictionary) -> bool: return not had.has(_break_key(e)))


static func _break_key(e: Dictionary) -> String:
	var kind := str(e.get("kind", ""))
	if kind == "coherency":
		return "%s|coherency" % str(e["unit"])
	var other := "%s.%s" % [str(e.get("other", "")), str(e.get("other_model", ""))] if kind == "overlap" else ""
	return "%s|%s|%s|%s" % [str(e["unit"]), str(e.get("model", "")), kind, other]

static func _land_positions(main, gu: GameUnit, d: Dictionary, start_models: Array, done: Dictionary, illegal: Array = []) -> void:
	var at: Array = d.get("positions", [])
	var pose: Dictionary = d.get("pose", {})
	if at.is_empty() and pose.is_empty():
		return
	var alive: Array = _models_by_slot(start_models, gu).filter(func(m: ModelInstance) -> bool: return m.is_alive)
	var fit := _places_of(start_models, gu, at, done)
	if fit.is_empty() and pose.is_empty():
		push_error("CoreActivation.land_delta: %s moved %d models in the core, the table holds %d" % [gu.get_name(), at.size(), alive.size()])
		return
	if not fit.is_empty(): alive = fit.keys().filter(func(m: ModelInstance) -> bool: return m.is_alive)
	at = [] if fit.is_empty() else alive.map(func(m: ModelInstance) -> Vector3: return fit[m])   # a block stands by its pose, with the models it has
	var models: Array = []
	var to: Array = []
	for i in at.size():
		var m: ModelInstance = alive[i]
		var p: Vector3 = at[i]
		if m.node == null or not is_instance_valid(m.node):
			continue
		var now: Vector3 = m.node.global_position
		# Any core end spot above float noise is landed: a 1 in separation can end a model 0.36 mm from the spot the board holds (its landing
		# spot), and the old 0.0005 m dead zone left it 0.014 in off the core's end state. A spot the table already walked to is skipped, so
		# an equal move still sends no MP batch.
		if Vector2(now.x, now.z).distance_to(Vector2(p.x, p.z)) < LAND_EPSILON_M:
			continue
		models.append(m)
		to.append(p)
	if models.is_empty():
		# A pivot can change the front without moving a base. Skip poses already landed per step.
		if pose.is_empty() or main.solo_controller._preview_depth > 0:
			return
		var reg: Regiment = main.opr_army_manager.regiments.get(gu.unit_id)
		if reg == null or not is_instance_valid(reg.tray):
			return
		var held := (reg.tray as RegimentTray).core_pose()
		if is_zero_approx(angle_difference(held.facing, pose.facing)) and held.anchor.is_equal_approx(pose.anchor):
			return
	var why := PackedStringArray()
	for e in illegal:
		if str(e.get("unit", "")) == str(d["unit"]) and not why.has(str(e.get("kind", ""))):
			why.append(str(e.get("kind", "")))
	if why.is_empty() or _charge_landing:
		if models.is_empty():
			RegimentTray.stand_at_core_pose(alive, pose, main.solo_controller.network_manager)
			return
		main.solo_controller._apply_model_positions(models, to, [], pose)
		var gu_side := _side_of(main, int(gu.unit_properties.get("player_id", -1)))
		if why.is_empty() and _beat_actor != null and gu != _beat_actor \
				and not _beat_actor.get_attached_heroes().has(gu) \
				and gu_side > 0 and gu_side == _side_of(main, int(_beat_actor.unit_properties.get("player_id", -2))):
			var rname := _reposition_beat_name(_beat_actor)
			if not rname.is_empty():
				main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: %s re-positions %s" % [
					rname, _beat_actor.get_name(), gu.get_name()], main._solo_is_ai_unit(_beat_actor))
	land_illegal += 0 if why.is_empty() else 1
	if not why.is_empty() and not _charge_landing:
		main._log_rule_event(BattleLog.Category.MOVEMENT, "%s stays where it is - the step would not be legal (%s)" % [
			gu.get_name(), ", ".join(why)], main._solo_is_ai_unit(gu))


## A step the core took itself this activation (Hit & Run, the end-of-activation Dash) IS the table's step (the table's tail never runs
## it on this path), so the stamps the table's own step writes are written here; `_land_stamps` then finds the
## table agreeing instead of reporting a split. Whether a model still has to move does not matter: `land_step` may have moved them
## all before (a Dash), or the step found no room.
static func _land_own_step(main, gu: GameUnit, d: Dictionary) -> void:
	var stamps: Dictionary = d.get("stamps", {})
	var round_no := int(main.opr_army_manager.current_round)   # not the solo controller's: a table without a solo game has none
	for key in ["hit_and_run_round", "dash_round"]:
		if int(stamps.get(key, -1)) == round_no:
			main._sync_unit_property(gu, key, round_no)
			if int(stamps.get("moved_round", -1)) == round_no:
				main._sync_unit_property(gu, "moved_round", round_no)


## C-11: the rule name of each Precision latch and the table flag that closes it.
const PRECISION_FLAGS := {"Precision Tag": "precision_tag_used", "Precision Target": "precision_target_used"}


## C-11: the once-per-game name lists the core SPENT in this activation (the delta's `limited_used`, `storm_used`, `precision_used`:
## the names `State` gained, inventory class (a)). The table's own writer for each ran only on the table path, so on this one the
## core's after is the first writer: the weapon through `mark_limited_used` (the controller's record, the MP latch and the
## decision record), the other two through their `unit_properties` flag (MP-synced). A name the table already holds is no news.
static func _land_once_latches(main, gu: GameUnit, d: Dictionary) -> void:
	for name in d.get("limited_used", []):
		if not (gu.unit_properties.get("limited_used", []) as Array).has(str(name)):
			main.solo_controller.mark_limited_used(gu, {"name": str(name)})
	for name in d.get("storm_used", []):
		var flag := "storm_used_%s" % str(name).to_snake_case()
		if not bool(gu.unit_properties.get(flag, false)):
			main._sync_unit_property(gu, flag, true)
	for name in d.get("precision_used", []):
		if not PRECISION_FLAGS.has(str(name)):
			push_error("CoreActivation.land_delta: %s spent the precision rule %s, which no table flag closes yet" % [gu.get_name(), name])
		elif not bool(gu.unit_properties.get(PRECISION_FLAGS[str(name)], false)):
			main._sync_unit_property(gu, PRECISION_FLAGS[str(name)], true)


## Apply the absolute balance of each named rule once. An aggregate alone still needs a unique owner.
static func _land_growth(main, gu: GameUnit, d: Dictionary) -> void:
	var balances: Dictionary = d.get("growth_by_rule", {})
	if not balances.is_empty():
		for rule in balances:
			var key := "growth_%s" % str(rule).to_snake_case()
			if int(gu.unit_properties.get(key, 0)) != int(balances[rule]):
				main._sync_unit_property(gu, key, int(balances[rule]))
		return
	var keys: Array = RulesRegistry.unit_rules_of_primitive(gu, "Growth Markers").map(
		func(e: Variant) -> String: return "growth_%s" % str((e as Dictionary)["name"]).to_snake_case())
	var held := 0
	for k in keys:
		held += int(gu.unit_properties.get(k, 0))
	var count := int(d.get("growth_markers", 0))
	if count == held:
		return
	if keys.size() != 1:
		push_error("CoreActivation.land_delta: %s holds %d Growth markers in the core (table %d) but carries %d Growth Markers rules" % [
			gu.get_name(), count, held, keys.size()])
		return
	main._sync_unit_property(gu, keys[0], count)


## C-15: the once buffs the core SPENT in this activation (the delta's `buffs_spent`: per record its name and scope; the core's own
## morale / hit / defense / grant spends, Great Banner and Regeneration grant rules included). The core is the authority: each named
## once-record of the table (same spell, scope, duration "once") is spent with the table's own spend (`_solo_spend_records`: its record,
## token, log line, wire message); a record the table no longer holds is no news. This replaces the table's own spend after a volley
## and after the morale die (P4.0-4b / -4c), which picked the records by role and knew no grant. From epoch 81 the core keeps a
## once morale buff through a Shaken unit's auto-failed test, as the table does (#2804).
static func _land_buffs(main, gu: GameUnit, d: Dictionary, move_kind: int = -1) -> void:
	# One spend for the whole delta: records of the same spell stacked on the unit (a cast that was not used up in an earlier round) are
	# all spent by the core's exchange; the table says that once (`_solo_spend_records` dedupes the sentence), not once per record.
	var spend: Array = []
	var pool: Array = (main._solo_spell_mods.get(gu.get_instance_id(), []) as Array).duplicate()
	for e in d.get("buffs_spent", []):
		var hit: Array = pool.filter(func(rd: Variant) -> bool: return str((rd as Dictionary).get("spell", "")) == str(e[0]) \
			and str((rd as Dictionary).get("scope", "")) == str(e[1]) and str((rd as Dictionary).get("duration", "")) == "once")
		if not hit.is_empty():
			spend.append(hit[0])
			pool.erase(hit[0])   # equal records are interchangeable: the next entry takes the next one
	main._solo_spend_records(gu, spend, move_kind)
	# A lent rule for the move after a volley stays until its player has taken that move (role "offered"), the unit starts again or the round ends (both the core's).
	for rd in pool.filter(func(r: Dictionary) -> bool: return d.get("buffs_offered", []).has([str(r.get("spell", "")), str(r.get("scope", ""))])):
		rd["offered"] = true
		main._broadcast_spell_mods(gu)
		main._solo_mirror_spell_state()


## Landing lane (PLAN H): the once-records the TABLE placed between the capture and the core's call are not on the board the core
## captured: the table's pre-attack beat block (a Furious Buff on a friend, a Shred / Slayer / Indirect / Quick Shot / Increased Shooting
## Range Mark on the foe) runs first, the core resolves its own copy of the beat and spends it, and the delta cannot name the table's record
## (`buffs_spent` diffs against the capture's ledger). Without this the record stays stale and the table's `"X" on U is consumed` line is
## never said. WORKS ONLY on records the capture did not hold (`_once_seen`, by signature), so the core stays the authority on every
## record it knew (`_land_buffs`), and spends them with the table's own exchange spend (`_solo_spend_once_mods`: its roles, scope, log line,
## wire message). Test seam: false = the old behaviour.
static var land_late_once := true
## The AI start form, living figures and once-records belong to one handle on one core.
static var _once_seen := {}


## A spell/beat record's rule identity (without instance-dependent `granted_to` or Regeneration's `used` flag).
static func rec_sig(rd: Dictionary) -> String:
	var c := rd.duplicate()
	c.erase("granted_to")
	c.erase("used")
	return JSON.stringify(c, "", true)


static func _rec_sig(rd: Dictionary) -> String:
	return rec_sig(rd)


static func _once_sigs(main) -> Dictionary:
	var out := {}
	for key in main._solo_spell_mods:
		var sigs: Array = []
		for rd in main._solo_spell_mods[key]:
			if str((rd as Dictionary).get("duration", "")) == "once":
				sigs.append(_rec_sig(rd))
		if not sigs.is_empty():
			out[key] = sigs
	return out


## After a core-resolved exchange of `attacker` at `targets` (the capture is handle `h`): spend the table's once-records this exchange
## would spend (the attacker chain's own / grant / range, the defenders' vs_target / defense / grants) that the capture did not hold.
## `skip` names records a cast placed (the cast lane's `buffs_gained` / `buffs_spent` own them) and records the core's own beat left
## standing (`beat_buffs_left`: a rule the volley did not use, as a Furious Buff). The pick per unit is the rules core's
## (`NmlCore.late_once_ids`: the occurrence-keeping difference against the capture, the stale or zero handle); the spend stays the table's.
static func land_late_once_records(main, h: int, attacker: GameUnit, targets: Array, skip: Array = []) -> void:
	if not land_late_once or _once_seen.is_empty():
		return
	var sides: Array = [[attacker, ["attacker_own", "grant", "range"]]]
	for t in targets:
		sides.append([t, ["vs_target", "defense", "grant", "grant_vs"]])
	for side in sides:
		var unit := side[0] as GameUnit
		if unit == null:
			continue
		for u in [unit, unit.get_attached_to() if unit.has_method("get_attached_to") else null]:
			var uu := u as GameUnit
			if uu == null:
				continue
			var recs: Array = main._solo_spell_mods.get(uu.get_instance_id(), [])
			var known: Array = (_once_seen["mods"] as Dictionary).get(uu.get_instance_id(), [])
			var late: Array = []
			for i in rules_core().late_once_ids(h, int(_once_seen["h"]), known, recs, recs.map(rec_sig), skip):
				late.append(recs[i])
			if not late.is_empty():
				main._solo_spend_once_mods(uu, side[1], false, "", unit == attacker, late)


## Landing lane (PLAN H, `EPOCH_94_PARITY_BATCH`): the melee-scoped Marks (Rapid Charge, Piercing Fighting) a core volley placed on the marked unit and left
## standing (the delta's `marks_left`: record name, scope, granted rule). After a volley the table keeps such a record for a later charger (`_solo_apply_vs_marks` records
## it on the target and the volley's spend skips a melee-scoped record); the door never ran that seam, so the record is landed here, with the table's own writer and
## silently (the core already said the pick and the `... is ACTIVE` line). A record the table holds already (its own pre-attack beat placed it) is no news: only the
## difference in count lands.
static func _land_marks_left(main, gu: GameUnit, d: Dictionary) -> void:
	var left := {}   # "name|scope" -> [count, grant]
	for e in d.get("marks_left", []):
		var key := "%s|%s" % [e[0], e[1]]
		left[key] = [int((left.get(key, [0, ""]) as Array)[0]) + 1, str(e[2])]
	for key in left:
		var parts: PackedStringArray = str(key).split("|")
		var held: int = (main._solo_spell_mods.get(gu.get_instance_id(), []) as Array).filter(func(rd: Variant) -> bool:
			return str((rd as Dictionary).get("spell", "")) == parts[0] and str((rd as Dictionary).get("scope", "")) == parts[1] \
				and str((rd as Dictionary).get("duration", "")) == "once").size()
		for _i in int(left[key][0]) - held:
			main._solo_record_spell_mod(gu, parts[0], {"grants_rule": left[key][1], "scope": parts[1], "beneficiary": "attackers",
				"duration": "once", "no_live_grant": true, "quiet": true})


## Pre-attack beat buff / debuff records the core placed and left standing (`beat_buffs_left`): the core's comparison
## (`NmlCore.beat_buffs_to_land`) names the copies still to land against the unit's held records, landed through the
## table's own `_solo_utility_record` / `_solo_record_spell_mod` writer, so while the table still runs the beat (default
## mode), the difference is 0 and nothing double-lands.
static func _land_beat_buffs(main, gu: GameUnit, d: Dictionary) -> void:
	var wanted: Array = []
	var rows: Array = []   # [effect, name] per requested record
	for b in d.get("beat_buffs_left", []):
		var bd := b as Dictionary
		var name := str(bd.get("name", ""))
		var effect: Dictionary = main._solo_utility_record(bd)
		var rec: Dictionary = main._solo_spell_rec(name, effect)
		if rec.is_empty():
			continue
		wanted.append(rec)
		rows.append([effect, name])
	var held: Array = main._solo_spell_mods.get(gu.get_instance_id(), [])
	for i in rules_core().beat_buffs_to_land(wanted, held, AiActRecorder.rules_epoch):
		var row: Array = rows[int(i)]
		var quiet: Dictionary = (row[0] as Dictionary).merged({"quiet": true})   # the core said the ACTIVE line
		main._solo_record_spell_mod(gu, str(row[1]), quiet)


## Teleport / Ethereal: when the core executed the activation's reposition (`teleport_used`), write the three table stamps
## with the table's shared writer (`_solo_stamp_teleport`) so the band pass and `AiActRecorder` match the table beat.
static func _land_teleport(main, gu: GameUnit, d: Dictionary, done: Dictionary) -> void:
	if not bool(d.get("teleport_used", false)):
		return
	var to: Vector2 = done.get("ends", {}).get(gu.unit_id, done.get("teleport_to", Vector2.ZERO))
	if not done.has("teleport_to"):
		var c: Vector3 = main.solo_controller.unit_centre(gu)
		to = Vector2(c.x, c.z)
	main._solo_stamp_teleport(gu, to)
	if done.get("who", []).find(gu.unit_id) == 0 and main._solo_is_ai_unit(gu):   # once, and only the computer's activations
		AiActRecorder.placed_members(main.solo_controller.move_act_seq(), done["who"])


## CC-12a (CC-8c's `buffs_gained`): the buff / debuff effects this activation's casts landed on the unit and left standing
## (spell names, placement order). The planned cast with that name and this unit among its targets lands from the table's own
## spell entry (`land_cast_effect`), unless the cast presentation landed it already (no news). A name no planned cast explains is a
## core/table split: reported, nothing written. A record placed and spent in the same activation is not named (it is in
## `buffs_spent`; the table placed it at the cast and `_land_buffs` spends it).
static func _land_spell_buffs(main, gu: GameUnit, d: Dictionary, done: Dictionary) -> void:
	var cx: Dictionary = done.get("cx", {})
	for name in d.get("buffs_gained", []):
		var idx := -1
		for i in (cx.get("casts", []) as Array).size():
			var c: Dictionary = cx["casts"][i]
			if str(c.get("name", "")) == str(name) and ((c.get("targets", []) as Array).has(gu) or _cast_targets(c).map(chain_holder).has(gu)) \
					and (idx < 0 or not (cx["landed"] as Dictionary).has(i) and (cx["landed"] as Dictionary).has(idx)):
				idx = i
		if idx < 0:
			push_error("CoreActivation.land_delta: the core landed %s on %s, no planned cast explains it" % [name, gu.get_name()])
			continue
		land_cast_effect(main, cx, idx)


## True when a cast of this activation (`done["cx"]`) aimed at `gu` or at its joined chain (the host it joined, a Hero joined to
## it): the core's failed test fatigues the whole chain (`sim::fatigue_test_on`), the cast lists only the picked unit.
static func _cast_aimed_at(done: Dictionary, gu: GameUnit) -> bool:
	var chain: Array = [gu, gu.get_attached_to()] + gu.get_attached_heroes()
	var cx: Dictionary = done.get("cx", {})
	return (cx.get("casts", []) as Array).any(func(c: Variant) -> bool:
		return ((c as Dictionary).get("targets", []) as Array).any(func(t: Variant) -> bool: return t != null and chain.has(t)))


## P4.D-38a: the once-per-game feat latches the core SPENT in this activation (the delta's `feats_used`, inventory row of the
## same name). The core spent them in its own copy; the table's flag is what its own roll and the next capture read. Closed for
## the ignore feats (the Protection Feat family) and, the same follow-up, the once-per-game shot feats the table's own
## `_solo_spend_shot_feats` spends (main.gd), each with that writer's flag and sentence; any other name is a core/table split
## nobody mapped yet (reported).
static func _land_feats(main, gu: GameUnit, d: Dictionary, announced := {}) -> void:
	for name in d.get("feats_used", []):
		if ignore_feats_of(gu).has(str(name)):
			if bool(gu.unit_properties.get(_ignore_flag(str(name)), false)):
				continue
			main._sync_unit_property(gu, _ignore_flag(str(name)), true)
			if not announced.has(name):
				main._log_rule_event(BattleLog.Category.COMBAT, "%s: %s spends its once-per-game ignore roll" % [name, gu.get_name()], true)
			continue
		if shot_feats_of(gu).has(str(name)):
			var flag := SoloController.shot_feat_flag(str(name))
			if bool(gu.unit_properties.get(flag, false)):
				continue
			main._sync_unit_property(gu, flag, true)
			if not announced.has(name):
				main._log_rule_event(BattleLog.Category.COMBAT, "%s: %s spends its once-per-game feat on this attack" % [name, gu.get_name()], true)
			continue
		# Coverage ledger m2 (gf_811): the once-per-game Takedown bonus attack (Takedown Shot / Strike) closes the table's own latch
		# (the raw rule name); the core's volley already named the extra attack, so no second line.
		if takedown_feats_of(gu).has(str(name)):
			main._sync_unit_property(gu, "takedown_bonus_used_%s" % str(name), true)
			continue
		if str(name) == "Speed Feat" or str(name) == "Speed Feat Aura":
			main._sync_unit_property(gu, SoloController.speed_feat_flag(str(name)), true)
			continue
		push_error("CoreActivation.land_delta: %s spent the feat %s, which no table flag closes yet" % [gu.get_name(), name])


## P4.0-4g: the latched Versatile pick the delta now carries (inventory class (a)). The table holds it as the
## Dictionary `versatile_pick` (`{"hit_mod": int, "ap": int}`), the shape the old path's own writer stores, so the
## core's int mode maps onto it. A difference is a core/table split (reported); mode 0 means "no pick", nothing lands.
static func _land_versatile_mode(main, gu: GameUnit, d: Dictionary) -> void:
	var mode := int(d.get("versatile_pick_mode", 0))
	if mode == 0:
		return
	var vm := {"hit_mod": 1, "ap": 0} if mode == 1 else {"hit_mod": 0, "ap": 1}
	var was: Dictionary = gu.unit_properties.get("versatile_pick", {})
	if was == vm:
		return
	# The table's latch counts only in the round it was written (`_solo_versatile_latch_read`): a core-resolved volley never ran the table's
	# pick, so an empty or older latch is no table pick to differ from - the core is the first writer this round.
	if int(gu.unit_properties.get("versatile_pick_round", -1)) == int(main.opr_army_manager.current_round):
		stamp_splits += 1
		push_error("CoreActivation.land_delta: %s.versatile_pick differs (table %s, core %s)" % [gu.get_name(), str(was), str(vm)])
	main._sync_unit_property(gu, "versatile_pick", vm)


## P4.0-4e: the `State` field names whose table property is spelled differently (every other stamp is 1:1).
const STAMP_KEYS := {"spot_round": "spotted_round", "growth_strike_round": "regenerative_strength_round"}


## HR-POS: how many stamp differences `_land_stamps` reported (a test reads it; each is also a push_error).
static var stamp_splits := 0


## Name of a friendly-reposition Utility Buff (`reposition_in > 0`, e.g. Re-Position Artillery) on `actor`'s chain, else "".
static func _reposition_beat_name(actor: GameUnit) -> String:
	for u in [actor] + actor.get_attached_heroes():
		var gu := u as GameUnit
		if gu == null or gu.get_alive_count() <= 0:
			continue
		for e in RulesRegistry.unit_rules_of_primitive(gu, "Utility Buff"):
			var sp: Dictionary = (e as Dictionary).get("params", {})
			if float(sp.get("reposition_in", 0.0)) > 0.0:
				return str((e as Dictionary).get("name", ""))
	return ""


## Per-round stamps whose first writer is the rules core when the beats guard holds pre-attack beats (`_beat_actor != null`).
const BEAT_STAMPS := ["piercing_spot_round", "spot_round",
	"reckless_rolled_round", "reckless_ap_round", "reckless_backfire_round"]
## Marker pools whose first writer is the rules core when the beats guard holds pre-attack beats (`_beat_actor != null`).
const BEAT_POOLS := ["piercing_tag_markers", "tag_markers", "spot_markers", "piercing_spot_markers"]
## Marker pools only the rules core writes: it places them (the Spotter's 4+, R5; the Precision and Piercing Tag beats;
## Vengeance on a unit's destruction, whose table writer left with #5223) and spends them (the table's spends left with
## #3566; the Piercing spend and its line are the core's too), so a count that differs from the table's lands as the
## core's own write, never a split.
const CORE_POOLS := ["spot_markers", "tag_markers", "piercing_tag_markers", "piercing_spot_markers", "vengeance_markers"]


## effective_kind compares horizontal endpoints in metres before applying the core's inch floor.
static func _step_inches(a: Vector3, b: Vector3) -> float:
	var dx := b.x - a.x
	var dz := b.z - a.z
	return sqrt(dx * dx + dz * dz) / SoloController.INCHES_TO_METERS


## A glide carries one verdict for all living members of a joined unit, including stationary paths.
static func glide_stands(entry: Dictionary) -> bool:
	if entry.has("group_stands"):
		return entry["group_stands"]
	var unit := (entry["model"] as ModelInstance).unit as GameUnit
	var path: Array = entry.get("path", [])
	if path.is_empty():
		return false
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_199_MARK_GRANTS and (unit.is_attached() or not unit.get_attached_heroes().is_empty()):
		return false
	var inches := PackedFloat64Array([_step_inches(path[0], entry.get("end", path[-1]))])
	return (rules_core().human_drop_stamps(inches, false)["indices"] as Array).is_empty()


## P4.0-4e: the per-unit once-per-round stamps the delta now carries (inventory class (a)). The table's own writer
## owns each on this path, so a difference is a core/table split (reported) and the core's value lands, as `shaken` does.
static func _land_stamps(main, gu: GameUnit, d: Dictionary) -> void:
	for key in d.get("stamps", {}):
		var prop := str(STAMP_KEYS.get(key, key))
		var value := int(d["stamps"][key])
		var was := int(gu.unit_properties.get(prop, -1))
		if value == was:
			continue
		# On a core-resolved charge, the table never ran `_solo_melee_strike_phase`, so the core is the first writer
		# of melee-only once-per-round stamps (`growth_strike_round` -> `regenerative_strength_round`).
		var first_pick: bool = key == "versatile_pick_round" and value == int(main.opr_army_manager.current_round) and was < value   # the core latched this round, the table did not (see `_land_versatile_mode`)
		first_pick = first_pick or key == "act_moved_round"   # lead ruling R2: the core is the only writer of the own-activation move stamp
		first_pick = first_pick or key == "fired_round"   # the core is the only writer of who fired in a joined unit
		first_pick = first_pick or key == "vs_mark_round"   # the core is the only writer of the Mark latch: the table writer left the volley with #3546
		first_pick = first_pick or key == "spot_round"   # R5: the core is the only writer of the Spotter's stamp (the radial records a pick)
		first_pick = first_pick or key == "mind_control_moved_round"   # the core is the only writer: an ability or a spell moves the target there
		if not (_charge_landing and key in ["growth_strike_round", "moved_round", "vs_mark_round", "retreating_strike_round"]) and not first_pick and not (_beat_actor != null and BEAT_STAMPS.has(key)):
			stamp_splits += 1
			push_error("CoreActivation.land_delta: %s.%s differs (table %d, core %d)" % [gu.get_name(), prop, was, value])
		main._sync_unit_property(gu, prop, value)


## P4.0-4f: the marker pools the delta now carries (inventory class (a)). Every name is the table's own property
## name and an absent pool reads 0, so a difference is a core/table split (reported) and the core's count lands.
static func _land_pools(main, gu: GameUnit, d: Dictionary) -> void:
	for key in d.get("pools", {}):
		var value := int(d["pools"][key])
		var was := int(gu.unit_properties.get(key, 0))
		if value == was:
			continue
		if not (_beat_actor != null and BEAT_POOLS.has(key)) and not CORE_POOLS.has(key):
			push_error("CoreActivation.land_delta: %s.%s differs (table %d, core %d)" % [gu.get_name(), key, was, value])
		main._sync_unit_property(gu, key, value)
		if key == "spot_markers" and (was > 0) != (value > 0):
			spot_token(main, gu, value > 0)


## The visible "Spotted" token on `gu` (data, visual and the marker channel to the peers): on with its first Precision Spotter
## marker, off with its last. The rules core places and spends the markers, so the token follows the count where it lands.
static func spot_token(main, gu: GameUnit, on: bool) -> void:
	var rmc: RadialMenuController = main.radial_menu_controller
	if rmc == null or rmc.token_library == null:
		return
	if not on:
		rmc.remove_library_token(gu, "Spotted")
		return
	if not rmc.token_library.has("Spotted"):
		rmc.token_library.define("Spotted", Color(1.0, 0.55, 0.15), false,
			"Precision Spotter mark — attackers may remove markers for +1 to hit each")
	rmc.apply_library_token(gu, "Spotted")


## C-12: the two Piercing-Tag latches the delta now carries (inventory rows of the same names). The bearer's
## once-per-game `piercing_tag_used` is a bool on both sides; the target's standing pool the table keeps as the
## NAME that placed it (`piercing_tag_source`): only "Piercing Target" stands, so the core's bool maps onto that
## name. A difference is a core/table split (reported) and the core's value lands, as the pools do.
static func _land_piercing(main, gu: GameUnit, d: Dictionary) -> void:
	var used := bool(d.get("piercing_tag_used", false))
	var was_used := bool(gu.unit_properties.get("piercing_tag_used", false))
	if used != was_used:
		if _beat_actor == null:
			push_error("CoreActivation.land_delta: %s.piercing_tag_used differs (table %s, core %s)" % [gu.get_name(), was_used, used])
		main._sync_unit_property(gu, "piercing_tag_used", used)
	var standing := bool(d.get("piercing_tag_persistent", false))
	var source := str(gu.unit_properties.get("piercing_tag_source", ""))
	if standing == (source == "Piercing Target"):
		return
	var core_source := "Piercing Target" if standing else ""
	if _beat_actor == null:
		push_error("CoreActivation.land_delta: %s.piercing_tag_source differs (table %s, core %s)" % [gu.get_name(), source, core_source])
	main._sync_unit_property(gu, "piercing_tag_source", core_source)


## D19 (a): the unit's once-per-game Surprise Attack latch after the activation (the delta's `surprise_attack_used`). The core
## fires the burst at the activation trigger from its own copy (`sim.rs`, `tray_surprise_attack`), so on this path it is the
## first writer for a bearer the table's beat did not reach. It lands with the writer that beat uses (`_sync_unit_property`,
## MP-synced), which stamps BEFORE the candidate search: a bearer with no target in range burns the latch too. Monotone, like
## the table's own latch: a `false` row never re-opens a once-per-game burst the table already spent.
static func _land_surprise(main, gu: GameUnit, d: Dictionary) -> void:
	if not bool(d.get("surprise_attack_used", false)) or bool(gu.unit_properties.get("surprise_attack_used", false)):
		return
	main._sync_unit_property(gu, "surprise_attack_used", true)


## The delta's rows without a spell-token count the core did not change. The table owns the tokens: a human cast pays
## them on the table after the activation's capture (the Start comes first), so the core's row still carries the
## captured count, and landing it handed a paid cast's tokens back at the End (cast or failed alike). A count the core
## changed itself (its own casts) still lands. The rows are copied, never edited: the caller's answer stays as given.
static func _tokens_the_core_changed(core: Object, h: int, delta: Array) -> Array:
	var before: Dictionary = core.plain_of(h).get("units", {}) if h != 0 else {}
	var out: Array = []
	for d in delta:
		var row: Dictionary = d
		var was: Variant = (before.get(str(row.get("unit", "")), {}) as Dictionary).get("casts")
		if row.has("casts") and was != null and int(was) == int(row["casts"]):
			row = row.duplicate()
			row.erase("casts")
		out.append(row)
	return out


## P4.0-4d: the table-owned per-activation ledger the delta now carries (inventory class (a)): the fatigue flag and the
## unspent spell tokens. A plain activation changes neither and the table's own writer owns both, so a difference is a
## core/table split (reported); the core's value lands either way, as `shaken` does.
static func _land_ledger(main, gu: GameUnit, d: Dictionary, done: Dictionary = {}) -> void:
	# Second Wind: at the round's last activation the core hands the next one out by itself, for its own look ahead, and clears that
	# carrier's Fatigue (`finish_activation`). On the table the round's loop hands it out (`spend_second_wind`) and clears it then.
	var looked_ahead := gu.is_fatigued and not RulesRegistry.unit_rules_of_primitive(gu, "Second Wind").is_empty()
	if d.has("fatigued") and bool(d["fatigued"]) != gu.is_fatigued and not looked_ahead:
		# P4.D-48: the fight's fatigue is the core's outcome, not a split; H-8: so is the fatigue a held beat (Fatigue Debuff) put on
		# another unit than the actor; EPOCH_185_TRAY_FATIGUE_TEST: and the fatigue a cast's failed morale test put on its target.
		if not _charge_landing and not (_beat_actor != null and gu != _beat_actor and bool(d["fatigued"])) \
				and not (bool(d["fatigued"]) and _cast_aimed_at(done, gu)):
			push_error("CoreActivation.land_delta: %s fatigue differs (table %s, core %s)" % [
				gu.get_name(), gu.is_fatigued, bool(d["fatigued"])])
		if main.radial_menu_controller != null:
			main.radial_menu_controller.card_toggle_fatigued(gu)
	if d.has("casts") and int(d["casts"]) != gu.casts_current:
		var cx: Dictionary = done.get("cx", {})
		var host: GameUnit = gu.get_attached_to() as GameUnit if gu.has_method("get_attached_to") and gu.get_attached_to() is GameUnit else gu
		var drained := (cx.get("casts", []) as Array).any(func(c: Variant) -> bool:
			var cd := c as Dictionary
			var eff: Dictionary = (cd.get("spell", {}) as Dictionary).get("effect", {})
			var tgs: Array = cd.get("targets", [])
			return spell_token_drain(str(cd.get("name", "")), str(eff.get("kind", ""))) > 0 \
				and (tgs.has(gu) or tgs.has(host)))
		# one-core-cast DOOR: on a player's cast the core is the first and only spender (nothing pre-spent on the table);
		# on a 3.6.1 token-drain cast the core also drains the targeted unit chain directly.
		drained = drained or (bool(done.get("drained", false)) and int(d["casts"]) < gu.casts_current)   # a drain before the attack
		if not bool(cx.get("human", false)) and not drained:
			push_error("CoreActivation.land_delta: %s casts differ (table %d, core %d)" % [
				gu.get_name(), gu.casts_current, int(d["casts"])])
		gu.set_caster_points(int(d["casts"]))
		if main.network_manager != null and main.network_manager.has_method("broadcast_unit_casts"):
			main.network_manager.broadcast_unit_casts(gu)
		if main.has_method("_solo_refresh_caster_markers"):
			main._solo_refresh_caster_markers()
	if d.has("lends") and gu.pool != null:
		_land_ledger(main, gu.pool, {"casts": d["lends"]}, done)


## Step 28: the open activations, unit_id -> {handle, transcript, start_models, start_pos, start_rot, moved_round_before
## (absent when the unit had no stamp), dice, journal}. A session opens at the Start door (step 29) for EVERY lifecycle
## unit and closes at its End or Cancel (steps 35, 36).
static var _sessions: Dictionary = {}
static var _tables := 0   # goes up with each table that is replaced (reset_all): a waiting action sees that its own is gone


## Opens `gu`'s session: a core capture of the board as it stands, plus the unit's start snapshot in get_alive_models()
## order - each model's position and facing exactly as ObjectManager._start_dragging stores them (before the lift).
## R6: a unit that already moved this round (an MP rejoin brings it back moved but not activated) starts where the move
## ledger says the round began for it (XZ; the height stays the model's own), so a new Start cannot launder that move.
## `again`: this activation was started before and got lost, so a move of the round is its own; else an earlier activation's.
## False, and nothing changes, when `gu` is not a lifecycle unit, already has a session, or the capture failed.
static func open_session(main, gu: GameUnit, rean_before: Variant = -999, again := false) -> bool:
	if not is_lifecycle_unit(main, gu) or _sessions.has(gu.unit_id):
		return false
	_release_ring_board()
	var h := capture(main)
	if h == 0:
		return false
	end_cast_token()
	var round_no: int = main.opr_army_manager.current_round
	var starts: Dictionary = {}
	if int(gu.unit_properties.get("moved_round", -1)) == round_no and main.move_trails != null:
		starts = main.move_trails.ledger.round_starts_for_unit(gu.unit_id, round_no)
	var start_pos: Array[Vector3] = []
	var start_rot: Array[float] = []
	var start_own: Array = []   # step 32: the models start_pos / start_rot belong to, in the same order
	for m in gu.get_alive_models_with_attached():   # a joined hero moves with its host (step 30), so it starts with it
		if m.node != null and is_instance_valid(m.node):
			var p: Vector3 = main.object_manager.rest_of(m.node)
			var was: Variant = starts.get(int(m.node.get_meta("network_id", 0)))
			start_pos.append(Vector3((was as Vector2).x, p.y, (was as Vector2).y) if was is Vector2 else p)
			start_rot.append(m.node.rotation.y)
			start_own.append(m)
	var host: GameUnit = main._solo_combat_unit(gu)
	var rb: Variant = rean_before if not (rean_before is int and int(rean_before) == -999) \
		else (host.unit_properties.get("reanimated_round") if host != null else null)
	var start_t: Array = [{"t": "begin"}, {"t": "paid", "start": true, "surprise": false}] if start_paid_input else [{"t": "begin"}]
	if int(gu.unit_properties.get("exit_move_round", -1)) == round_no:
		start_t.append({"t": "exited"})   # it left its transport before the Start
	_begun += 1
	_settled.erase(0)   # the host's word was about an older start: in a game opened again this one may have its number
	var s := {"handle": h, "form": last_plain, "nr": _begun, "transcript": start_t, "start_models": _start_models(main), "start_pos": start_pos,
		"others": TableWatch.others(main, gu),
		"start_trays": at_rest(main.solo_controller, func() -> Array: return RegimentTray.trays_of(start_own).map(_tray_row)),
		"start_rot": start_rot, "start_own": start_own, "dice": false, "cast": false, "reanimated_round_before": rb,
		"started_shaken": gu.is_shaken or (host != null and not shaken_refusal(host).is_empty()),
		"journal": _journal_records(main).merged({"props": _journal_props(main)}), "moved_before": {}, "act_moved_before": {}, "moved_earlier": [],
		"ledger_mark": main.move_trails.ledger.entries.size() if main.move_trails != null else 0,
		"resolved_before": _resolved.get(host.unit_id) if host != null
			and _resolved_unit.get(host.unit_id, 0) == host.get_instance_id() else null}
	if gu.unit_properties.has("moved_round"):
		s["moved_round_before"] = gu.unit_properties["moved_round"]
	for u in [gu] + gu.get_attached_heroes():   # step 32: each moved_round before the Start (null = none), for the reset
		s["moved_before"][u.unit_id] = u.unit_properties.get("moved_round")
		s["act_moved_before"][u.unit_id] = u.unit_properties.get("act_moved_round")
		if not again and u.unit_properties.get("act_moved_round") == round_no:
			s["moved_earlier"].append(u.unit_id)
	if _defer_dangerous_morale():
		_JOURNAL.restore_dangerous(main, gu, s, round_no)
	# Setting the cap can preview a tray already selected at Start.
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE:
		var reg := _regiment_of(gu)
		if reg != null and reg.game_unit == gu and is_instance_valid(reg.tray):
			s["block_tray"] = reg.tray
			s["block_start"] = main.object_manager.rest_of(reg.tray)
	_sessions[gu.unit_id] = s
	if _defer_dangerous_morale() and (s.has("ground_before") or s.has("late_before") or s.has("morale_taken")):
		table_paid_dangerous(gu)   # the reopened activation already paid its Dangerous test
	_ended.erase(gu.unit_id)
	_roll_start_inches(main, gu, s)
	_tell_start(main, gu)   # after the roll: the host takes its picture of this start as it hears of it
	if main.save_manager != null:
		main.save_manager.note_activation_start(gu.get_name(), gu.unit_id)   # P4.0-7 (D5): what a mid-step save stores
	last_target = null   # step 50: a new activation never inherits the target of a cancelled one
	# An Indirect shooter can keep Off for Hold. Otherwise start on Advance unless the player pressed Rush or Charge
	# for this very unit before its Start: that press is the declaration, and resetting it refused a Rush drag at 6".
	var picked: bool = str(main.get("_movement_cap_picked_for")) == gu.unit_id \
		and int(main.object_manager._movement_cap) in [CAP_RUSH, CAP_CHARGE]
	var keep_off := int(main.object_manager._movement_cap) == CAP_OFF and can_select_hold(gu, main)
	if on_move_path(main, gu) and not picked and not keep_off:
		main.object_manager.set_movement_cap(CAP_ADVANCE)
	if s.has("block_tray"):
		preview_block(main, s.block_tray)
	main._update_movement_cap_display()
	_refresh_card(main, gu)
	return true


## The durable bearer named by `unit`'s open activation form while he lives, else the first living model, or -1.
## A pick cannot arrive during an open activation: the cast die's lock is the only writer.
static func session_caster_model(unit: GameUnit) -> int:
	var s: Variant = _sessions.get(unit.unit_id)
	if not (s is Dictionary):
		return -1
	var row: Variant = ((s as Dictionary).get("form", {}) as Dictionary).get("units", {}).get(unit.unit_id)
	if not (row is Dictionary):
		return -1
	var bearer := CasterGroupPick.durable_in_row(row as Dictionary)
	return bearer if bearer >= 0 and CasterGroupPick.slot_of(unit, bearer) >= 0 else CasterGroupPick.model_at(unit, 0)


## Bounding, Wolfborn, Wave-Step, Rapid Blink (army books 3.6.1: "When this unit is activated, you may move all models with this
## rule in it by up to ..."): a player's activation rolls the inches once at its start, with the roll the AI's activation
## uses, and says it once. The result is kept on the unit for the round, so a Cancel, an undo or a re-opened activation
## never rolls again. The session's `paid` entry carries it into every core call of the activation.
static func _roll_start_inches(main, gu: GameUnit, s: Dictionary) -> void:
	if whole_unit_shaken(gu) or not on_move_path(main, gu) or (s["transcript"] as Array).size() < 2:
		return
	var round_no: int = main.opr_army_manager.current_round
	var kept: Dictionary = gu.unit_properties.get("bounding_roll", {})
	if int(kept.get("round", -1)) != round_no:
		var sc: SoloController = main.solo_controller
		# A joined unit whose members roll for themselves (PENDING_EPOCH_JOINED_EXTRA_MOVES): the core rolls, each bearer his own.
		var each: Dictionary = sc._core_node_ready().roll_start_inches(int(s["handle"]), gu.unit_id, sc._rng.state, AiActRecorder.rules_epoch)
		if not each.is_empty():
			if (each["own"] as Dictionary).is_empty():
				return
			sc._rng.state = int(each["state"])
			kept = {"round": round_no, "in": each["own"], "rule": str(each["lines"][0]).get_slice(":", 0)}
			main._sync_unit_property(gu, "bounding_roll", kept)
			for line in each["lines"]:
				main._log_rule_event(BattleLog.Category.MOVEMENT, str(line))
		else:
			var d := bounding_roll(gu, sc._rng)
			if d.is_empty():
				return
			kept = {"round": round_no, "in": float(d["inches"]), "rule": str(d["rule"])}
			main._sync_unit_property(gu, "bounding_roll", kept)
			var dice := ("%dD3" % int(d["dice"]) if int(d["dice"]) > 1 else "D3") + ("+%d" % int(d["plus"]) if int(d["plus"]) > 0 else "")
			main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: %s rolled %.0f\" of %s\" - every move band +%.0f\" this activation" % [
				str(d["rule"]), rules_holder(gu).get_name(), kept["in"], dice, kept["in"]])
	(s["transcript"][1] as Dictionary)["bounding_in"] = kept["in"]


## The inches `gu` itself gets of what its unit's open activation rolled at its start (`_roll_start_inches`), 0.0 without a roll
## or an open activation. The core's answer (`NmlCore.rolled_of`): the table never reads the roll itself.
## `ring`: what the player's range rings show, so before the start the best possible roll.
static func rolled_inches(gu: GameUnit, ring := false) -> float:
	var host := acting(gu)
	if gu == null or not _sessions.has(host.unit_id):
		return bounding_worst_reach_in(gu) if ring else 0.0
	return float(_board_core.rolled_of(int(_sessions[host.unit_id]["handle"]), gu.unit_id, start_inches(host)))


## The bands of an automatic move where each bearer of a joined unit rolled for himself, as the computer's move reads them
## (`activation_bands`): advance and rush of the one who goes least far, `reach_own` the charge band of each, `charge` the furthest
## of those. {} everywhere else: one number holds and the caller's own bands stand.
static func bearer_bands(sc: SoloController, unit: GameUnit, target: GameUnit = null) -> Dictionary:
	var kept: Variant = start_inches(acting(unit))
	if not (kept is Dictionary) or (kept as Dictionary).is_empty():
		return {}
	var h := capture_sc(sc)
	var bands := activation_bands(sc, h, unit, target, kept, {})
	if h != 0:
		sc._core_node_ready().release(h)
	if not bands.has("reach_own"):
		return {}
	return {"advance": bands["advance"], "rush": bands["rush"], "charge": far_in(bands["reach_own"]), "reach_own": bands["reach_own"]}


## What the core is handed for `gu`'s open activation: one number, or `{unit id: inches}` of each bearer in a joined unit.
static func start_inches(gu: GameUnit) -> Variant:
	if gu == null or not _sessions.has(gu.unit_id):
		return 0.0
	var t: Array = _sessions[gu.unit_id]["transcript"]
	return (t[1] as Dictionary).get("bounding_in", 0.0) if t.size() > 1 else 0.0


## Whether anybody of `gu`'s unit goes further by the roll of its open activation.
static func rolled_any(gu: GameUnit) -> bool:
	var all: Variant = start_inches(gu)
	return not (all as Dictionary).is_empty() if all is Dictionary else float(all) > 0.0


## The core's move bands of `gu` ({advance, rush, charge} inches, from its session's capture) when `gu` has a session
## and is on the move path; else {}: every other unit keeps the table's bands.
static func bands(main, gu: GameUnit, member: GameUnit = null, model: ModelInstance = null) -> Dictionary:
	if not replace_pick.is_empty() and replace_pick.has("band") and replacing(gu):
		var b := float(replace_pick["band"])   # a way back after a melee can be a fraction, like 1.19 in
		return {"advance": b, "rush": b, "charge": b}
	if last_move_open(gu):
		var steps: Dictionary = _last_move(gu)["own"]
		var own := int(_last_move(gu)["in"] if steps.is_empty() else steps.get(member if member != null else gu, {}).get("move_in", 0.0))
		return {"advance": own, "rush": own, "charge": own}
	# A joined unit's open activation is the squad's; where its parts move by their own rules, each asks under its own name.
	var part := member if member != null else gu
	var host := acting(part)
	if part == null:
		return {}
	var preview := model != null and AiActRecorder.rules_epoch >= BattleSim.SPEED_DEBUFF_EPOCH
	if not _sessions.has(host.unit_id) or not on_move_path(main, host):
		# Before Start there is no take-off snapshot. Capture only for a marked group.
		if preview and ([host] + host.get_attached_heroes()).any(
				func(u: GameUnit): return u.unit_properties.has("speed_debuff")):
			var fresh := _ring_capture(main)
			if fresh != 0:
				return _ring_board.core.mover_preview(fresh, part.unit_id, model.model_index + 1, rolled_inches(part, true))
		return {}
	var sc: SoloController = main.solo_controller
	var core: Object = sc._core_node_ready() if sc != null else null
	var h := int(_sessions[host.unit_id]["handle"])
	if preview and core != null:
		var own: Dictionary = core.mover_preview(h, part.unit_id, model.model_index + 1, rolled_inches(part))
		if not own.is_empty():
			return own
	var a: Dictionary = core.move_allowance(h, part.unit_id) if core != null else {}
	if not bool(a.get("by_member", false)):
		if (gu != host and not host.get_alive_models().is_empty()) or a.is_empty():   # a fallen squad's Hero moves by the core too
			return {}
		part = host
		a = core.move_allowance(h, part.unit_id)
	var more := rolled_inches(part)
	var most: float = core.charge_most(h, part.unit_id, start_inches(host))
	var at_enemies := most > 0.0 and _regiment_of(host) != null   # a block's ring is its longest Charge, cuts and all
	return {"advance": a["advance"] + more, "rush": a["rush"] + more, "charge": most if at_enemies else maxf(a["charge"] + more, most)}


## Ticket 12 (DRAG-BAND-DIFFICULT): how far does the core's drop check let `gu` go through Difficult terrain, for the walked
## trails (`now`: the drag in flight, ObjectManager.drag_paths(); a model in it stands at its path's end, every other one
## where it stands now)? The core's own test
## (`move_difficult`), so the drag band and the drop's refusal never disagree. -1 = not on the core move path: the caller's
## own check applies; INF = not held; else the inches left to the models in the hand (`spent`: node -> what it had walked at the pickup).
static func drag_difficult(main, gu: GameUnit, now: Dictionary, spent := {}) -> float:
	if gu == null or not _sessions.has(gu.unit_id) or not on_move_path(main, gu):
		return -1
	var sc: SoloController = main.solo_controller
	var core: Object = sc._core_node_ready() if sc != null else null
	if core == null:
		return -1
	var at: Array = drag_models(gu).map(func(m: ModelInstance) -> Vector3:
		var p: Variant = now.get(int(m.node.get_meta("network_id", 0)))
		return Vector3(p[-1].x, 0.0, p[-1].y) if p != null else main.object_manager.resting_position(m.node))
	var r: Dictionary = core.move_difficult(int(_sessions[gu.unit_id]["handle"]), gu.unit_id, {"positions": PackedVector3Array(at), "bounding_in": start_inches(gu),
		"trails": session_trails(main, gu, now), "spent_in": PackedFloat64Array(drag_models(gu).map(func(m: ModelInstance) -> float: return spent.get(m.node, -1.0)))})
	if not bool(r.get("ok", false)):
		push_error("drag_difficult: the core answered %s for %s" % [r, gu.get_name()])
		return -1
	return float(r["left_in"])


## Read-only price of one drag of `gu`: `spec` carries the common stroke geometry (`mode`, `anchor`, `offsets`,
## `models`, `path`); the session supplies the accepted earlier legs, the start inches and the transport exit.
## Returns the door's answer, or {} when the unit has no open ordinary move session or the core refuses the ask.
static func drag_price(main, gu: GameUnit, spec: Dictionary) -> Dictionary:
	if main == null or gu == null or not _sessions.has(gu.unit_id) or not on_move_path(main, gu) \
			or replacing(gu) or last_move_open(gu):
		return {}
	var sc: SoloController = main.solo_controller
	var core: Object = sc._core_node_ready() if sc != null else null
	if core == null:
		return {}
	var ask := spec.duplicate()
	ask["prior"] = _drag_prior(main, gu)
	ask["bounding_in"] = start_inches(gu)
	ask["exited"] = exit_spent(gu)
	ask["half"] = sc._table_half_extents()
	var r: Dictionary = core.drag_price(int(_sessions[gu.unit_id]["handle"]), gu.unit_id, ask)
	if not bool(r.get("ok", false)):
		push_error("drag_price: the core answered %s for %s" % [r, gu.get_name()])
		return {}
	return r


## Accepted earlier legs of `gu`'s open activation per chain model (drag_models order), from the ledger only:
## the drop in flight is never part of the prior, so each motion is priced fresh after an undo or a take-back.
static func _drag_prior(main, gu: GameUnit) -> Array:
	var s: Dictionary = _sessions[gu.unit_id]
	var models: Array = drag_models(gu)
	var ids: Array = models.map(func(m: ModelInstance) -> String: return (m.unit as GameUnit).unit_id)
	var entries: Array = main.move_trails.ledger.entries if main.move_trails != null else []
	var walked := {}
	for i in range(mini(int(s["ledger_mark"]), entries.size()), entries.size()):
		if ids.has(str(entries[i]["unit"])):
			var id := int(entries[i]["model"])
			var legs: Array = walked.get(id, [])
			legs.append(entries[i]["points"])
			walked[id] = legs
	var out: Array = []
	for m in models:
		out.append(walked.get(int(m.node.get_meta("network_id", 0)), []))
	return out

## Whether `unit_id`'s activation is open (Started and not yet ended or cancelled).
static func session_open(unit_id: String) -> bool:
	return _sessions.has(unit_id)


## The open activation of `unit` itself, to ask with `is_same` whether it is still the one: a unit that has begun again has another.
static func session_of(unit: GameUnit) -> Dictionary:
	return _sessions.get(unit.unit_id, {})


## To ask after a wait: whether the activation that `unit` is in now is still the open one. Without one (a table played by hand) its table and its
## round are asked.
static func still_acts(main, unit: GameUnit) -> Callable:
	var began := session_of(unit)
	var now := func() -> Array: return [main._table_generation, main.opr_army_manager.current_round]
	var then: Array = now.call()
	return func() -> bool: return now.call() == then if began.is_empty() else is_same(began, session_of(unit))


## The unit that acts when `unit` does: a joined Hero has no activation of its own (GF / AoF Core Rules v3.6.1 p. 2, Hero), so its
## card and its wheel work on the unit's, and that is the only way there once the unit's own models have fallen.
static func acting(unit: GameUnit) -> GameUnit:
	return unit.get_attached_to() if unit != null and unit.is_attached() else unit


## The models a drag inside `gu`'s activation moves and the core measures: from 199 its joined Heroes' after its own (GF / AoF
## Core Rules v3.6.1 p. 2, Hero), so a unit whose own models have fallen is its Hero. Without a Hero: the unit's own.
static func drag_models(gu: GameUnit) -> Array[ModelInstance]:
	return gu.get_alive_models_with_attached() if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS else gu.get_alive_models()


## GF v3.6.1 p.2, Caster: cast before attacking. The cast owns this session from the
## boost choice through the roll and effect, until human_cast replaces its board handle.
static func set_cast_pending(unit: GameUnit, pending: bool, cast: Dictionary = {}) -> Dictionary:
	if pending and _sessions.has(unit.unit_id):
		_cast_flag_seq += 1
		var made := {"token": _cast_flag_seq, "began": _sessions[unit.unit_id], "ended": false, "said": false, "resolved": false}
		_cut_said.erase(unit.get_instance_id())   # a line about an earlier cut does not keep this cast's own line quiet
		_sessions[unit.unit_id]["casting"] = made
		return made
	cast.erase("began")
	if not _sessions.has(unit.unit_id):
		return {}
	if not cast.is_empty() and not is_same(_sessions[unit.unit_id].get("casting"), cast):
		return {}   # the flag now belongs to a newer cast of the same unit id: leave it
	if _sessions[unit.unit_id].get("casting", false) is Dictionary: _sessions[unit.unit_id]["casting"].erase("began")
	_sessions[unit.unit_id].erase("casting")
	return cast


## The token of the human cast whose flag is up (0 = none).
static var _cast_flag_seq := 0


static func cast_pending(main, unit: GameUnit) -> bool:
	if unit == null or (_sessions.get(unit.unit_id, {}).get("casting", {}) as Dictionary).is_empty():
		return false
	main._show_toast("Finish the spell first.")
	return true


## Plan step 27-pre P3: whether the core listed a jump for `unit_id`'s current placement - it sees that ledge and rolls the
## jump when the activation resolves (`place` records it from the drop check's "jump" lines).
static func core_sees_jump(unit_id: String) -> bool:
	return _sessions.has(unit_id) and bool((_sessions[unit_id] as Dictionary).get("core_jump", false))


## The name of ANOTHER unit whose session or start is open ("" when none; `except` null = any unit): check_begin's input.
static func open_unit_name(main, except: GameUnit) -> String:
	for id in _sessions:
		var gu = main.opr_army_manager.game_units.get(id)
		if gu is GameUnit and (except == null or id != except.unit_id):
			return (gu as GameUnit).get_name()
	for key in _starts_running:
		var gu = instance_from_id(key)
		if gu is GameUnit and (except == null or (gu as GameUnit).unit_id != except.unit_id) and start_running(main, gu):
			return (gu as GameUnit).get_name()
	return ""


## Releases the session's core handle and forgets the session; a unit without one is a no-op. `main` null (the scene is
## gone) only forgets it.
static func close_session(main, unit_id: String, over := true) -> void:
	if not _sessions.has(unit_id):
		return
	var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(unit_id) if over and main != null else null
	if gu != null:
		_JOURNAL.clear_dangerous_pending(main, gu)
	if gu != null and gu.is_activated:
		_ended[unit_id] = [main.opr_army_manager.current_round, _sessions[unit_id].get("told", 0), _sessions[unit_id].get("table", [])]
	elif over:
		_tell_start(main, null, _sessions[unit_id].get("nr", 0))
	var sc: SoloController = main.solo_controller if main != null else null
	var core: Object = sc._core_node_ready() if sc != null else null
	if core != null:
		core.release(int(_sessions[unit_id]["handle"]))
	var tray: Variant = _sessions[unit_id].get("block_tray")
	if is_instance_valid(tray):
		tray.path_preview = {}
	if not _sessions[unit_id].get("start_trays", []).is_empty() and main != null and main.undo_manager != null:
		main.undo_manager.expire_move_takebacks(unit_id)
	_free_fall_ring(_sessions[unit_id])
	if _sessions[unit_id].get("casting", false) is Dictionary: _sessions[unit_id]["casting"].erase("began")
	_sessions[unit_id].erase("casting")
	_sessions.erase(unit_id)
	_ending.erase(unit_id)
	end_cast_token()
	if main != null and str(main.get("_movement_cap_picked_for")) == unit_id:
		main.set("_movement_cap_picked_for", "")   # a mode pressed in this activation is not the next one's declaration
	if main != null and main.save_manager != null:
		main.save_manager.note_activation_end()   # P4.0-7 (D5): an ended activation saves as the table stands
	if main != null:
		main._refresh_movement_cap_row()   # step 31: an ended unit shows Off again
	_refresh_card(main, gu)


## Step 35 (O9): the first die of a roll THIS table throws commits every open activation: from then on its Cancel is gone.
## Idempotent; the card follows (its Cancel button goes) only when a session was still cancellable.
static func note_die(main) -> void:
	var changed := false
	for id in _sessions:
		if not bool((_sessions[id] as Dictionary)["dice"]):
			(_sessions[id] as Dictionary)["dice"] = true
			changed = true
	if changed:
		_refresh_card(main)


## Step 36: the presented unit card follows the sessions (its End / Cancel buttons); a table without a dock (a scene being
## freed) has nothing to refresh. The session's Caster Group disc follows the same door.
static func _refresh_card(main, unit: GameUnit = null) -> void:
	if main != null and main.unit_dock != null:
		main.unit_dock.refresh_presented()
	if main != null and unit != null and main.radial_menu_controller != null:
		main.radial_menu_controller._update_caster_marker(unit)


## Step 36: round advance ends every activation, so every open session closes.
static func close_all(main) -> void:
	for id in _sessions.keys():
		close_session(main, id)
	_resolved.clear()   # one-core-beats/human-door: a new round, no activation of it is resolved yet
	_resolved_unit.clear()


## Step 68 (O16): an effect that adds, removes or re-hosts a unit (the Reinforcement sacrifice, Disembark, Unload) commits THAT
## unit's open activation like a die: its Cancel is gone (the card follows), nothing is undone, `committed` keeps the first
## reason. Idempotent; a unit without a session is a no-op.
static func note_commit(main, gu: GameUnit, why: String) -> void:
	if gu == null or not _sessions.has(gu.unit_id):
		return
	var s: Dictionary = _sessions[gu.unit_id]
	var open: bool = not bool(s["dice"])
	s["dice"] = true
	if not s.has("committed"):
		s["committed"] = why
	if open:
		_refresh_card(main)


## Step 35: whether `unit_id`'s activation can still be cancelled: open, and no die thrown since the Start.
static func can_cancel(unit_id: String) -> bool:
	return _sessions.has(unit_id) and not bool((_sessions[unit_id] as Dictionary)["dice"])


## Step 35 (O9, O15 (3)): Cancel. The core says its sentence (its answer must be `cancelled`: a refusal is a defect, reported,
## and nothing is undone), then the table puts the unit back (step 32: positions, chalk, ledger, moved_round, take-backs,
## and for the other table the move, rotation and trails-undo frames), gives back what a one-time effect spent (step 37) and
## closes the session. The unit is NOT activated by a cancel: no unit_deactivated, no activation broadcast, no AI reply.
static func cancel(main, gu: GameUnit) -> void:
	if gu == null or not can_cancel(gu.unit_id):
		return
	var sc: SoloController = main.solo_controller
	var core: Object = sc._core_node_ready() if sc != null else null
	if core == null:
		push_error("cancel: no core for %s's open activation" % gu.get_name())
		return
	var s: Dictionary = _sessions[gu.unit_id]
	var r: Dictionary = core.step_activation(int(s["handle"]), gu.unit_id, (s["transcript"] as Array) + [{"t": "cancel"}],
		main.object_manager._strict_movement_enforced())
	if str(r.get("step", "")) != "cancelled":
		push_error("cancel: the core answered %s to the Cancel of %s" % [r, gu.get_name()])
		return
	for line in r.get("lines", []):
		main._log_rule_event(int(line["category"]), str(line["text"]), false, str(line["detail"]))
	var left: GameUnit = s.get("exit_from")
	# The Cancel takes the exit of this activation back too - unless that transport is gone meanwhile: then the exit stands.
	if left != null and (not bool(main.opr_army_manager.can_embark(gu, left)["ok"]) or bool(left.unit_properties.get("ambush_reserve", false))):
		for u: GameUnit in [gu] + gu.get_attached_heroes() + [left]:   # nothing about the exit is left to undo or to report
			s["moved_before"][u.unit_id] = u.unit_properties.get("moved_round")
			s["act_moved_before"][u.unit_id] = u.unit_properties.get("act_moved_round")
			for snap: Dictionary in [s["journal"]["all"], s["journal"]["props"]]:
				for key in ["embarked_in", "embark_return_spots", "cargo_unit_ids", "disembarked_round", "exit_move_round", "act_moved_round"]:
					if u.unit_properties.has(key):
						snap[u.get_instance_id()][key] = _copy(u.unit_properties[key])
					else:
						snap[u.get_instance_id()].erase(key)
		main._log_rule_event(BattleLog.Category.MOVEMENT, "%s stays out of %s - the transport is gone, the exit stands." % [gu.get_name(), left.get_name()])
		left = null
	if left != null:
		s.erase("exit_spots")
	reset_to_start(main, gu, "")
	if left != null and main.opr_army_manager.set_unit_embarked(gu, left, true):
		# Aboard again with the spots it had at the Start, not the tray slots the way back ran over.
		gu.unit_properties["embark_return_spots"] = _copy(s["journal"]["all"][gu.get_instance_id()].get("embark_return_spots", []))
		if main.network_manager != null:
			main.network_manager.broadcast_unit_embark(gu.unit_id, left.unit_id, true)
		for u: GameUnit in [gu] + gu.get_attached_heroes():
			main._sync_unit_property(u, "disembarked_round", null)
			main._sync_unit_property(u, "exit_move_round", null)
	undo_journal(main, gu)
	var host: GameUnit = main._solo_combat_unit(gu)
	if host != null:
		main._solo_activation_wounds_start.erase(host.get_instance_id())
		main._sync_unit_property(host, "reanimated_round", s.get("reanimated_round_before"))
		# one-core-beats 2.3: the cancelled activation is undone, an earlier one of the round (un-mark, re-mark) keeps its mark
		var was: Variant = s.get("resolved_before")
		if was != main.opr_army_manager.current_round:
			main._sync_unit_property(host, "activation_started_round", null)
		if was == null:
			_resolved.erase(host.unit_id)
		else:
			_resolved[host.unit_id] = was
	close_session(main, gu.unit_id)


## Step 34 (N2 b): the core re-checks a drop of `gu` (a move-path unit with an open session) - every alive model where it
## stands now, at the declared mode, Enforce Movement Limit as set. Ok: this placement replaces the session's one and the
## core's lines are written (with Enforce off, the escape hatch's overrun line); false. Refused: the reason is logged
## (it reaches the other table) and toasted; true - the caller snaps the drag back and broadcasts the restore.
## Two defects are reported with push_error and the drop STANDS unchecked (a refusal would trap the unit with no way to
## move it): a selector that is not Advance, Rush or Charge (declared_mode), and an open session without its core.
static func drop_refused(main, gu: GameUnit, check_only := false) -> bool:
	# Before block movement, measuring a pivot from each soldier's trail charges the outer ranks for turning.
	if check_only and AiActRecorder.rules_epoch < AiActRecorder.EPOCH_AOFR_BLOCK_MOVE: return false
	if last_move_open(gu):
		return _last_move_refused(main, gu)
	var mode := declared_mode(main, gu)
	if mode == 0:
		return false   # declared_mode reported the defect
	var touched := _touched_by_block(main, gu) if mode == AiDecision.Action.CHARGE else ""
	var r := place(main, gu, mode, main.object_manager.drag_paths(), check_only, "", touched)
	if r.get("past_limit", false):
		var legal := func() -> bool:
			return bool(place(main, gu, mode, main.object_manager.drag_paths(), true, "", touched).get("ok", false))
		if main.object_manager.shorter_landing(legal, _regiment_of(gu) == null):
			var reason := str(r.get("reason", ""))
			r = place(main, gu, mode, main.object_manager.drag_paths(), false, "", touched)
			if r.get("ok", false):
				main._log_rule_event(BattleLog.Category.MOVEMENT, reason + " Move shortened.")
	if r.is_empty() or bool(r.get("ok", false)):
		if not check_only and whole_unit_shaken(gu):
			_sessions[gu.unit_id]["dragged_while_shaken"] = true
		return false
	main._log_rule_event(BattleLog.Category.MOVEMENT, str(r.get("reason", "")) + " Drop refused.")
	main._show_toast(str(r.get("reason", "")))
	return true


## A drop by hand ends this close to an enemy when it means to touch it (inches): a block has no contact snap.
const DROP_REACH_IN := 0.25


## AoF: Regiments: the enemy a block's Charge drop means. One it touches (the core's contact slack) before one within
## `DROP_REACH_IN`; of several the one under a Rapid Charge Mark. "" = none or no single one: the drop keeps the block's
## plain band. Asked once, at the release: the placed row keeps the answer for End; a new drop, Undo or Cancel drop it
## with the row.
static func _touched_by_block(main, gu: GameUnit) -> String:
	if _regiment_of(gu) == null:
		return ""
	var near: Array = main.opr_army_manager.get_all_game_units().filter(func(e: GameUnit) -> bool:
		return main._engine_enemy(gu, e) and not e.is_attached() and not SoloController.unit_gone(e) and not SoloController.off_field(e) \
			and melee_gap_in(gu, e) <= DROP_REACH_IN)
	var touched := near.filter(func(e: GameUnit) -> bool: return melee_gap_in(gu, e) <= SeparationChecker.BASE_CONTACT_EPSILON_INCHES)
	if touched.is_empty():
		touched = near
	if touched.size() > 1:
		touched = touched.filter(func(e: GameUnit) -> bool: return float(charge_band_vs(main.solo_controller, gu, e, 12).rapid_mark_in) > 0.0)
	return (touched[0] as GameUnit).unit_id if touched.size() == 1 else ""


## Measure every member of a tray at its centre and each loose model at its own base.
## Count drops since the last move opened plus the current drag, falling back to straight distance.
static func _walked_in(main, gu: GameUnit, member: GameUnit = null) -> float:
	var last := _last_move(gu)
	var length_in := func(p: PackedVector2Array) -> float:
		var d := 0.0
		for i in range(1, p.size()):
			d += p[i - 1].distance_to(p[i])
		return d * METERS_TO_INCHES
	var walked := {}   # model id -> inches
	var x := 0.0
	var whose: Array = [member] if member != null else [gu] + gu.get_attached_heroes()
	var entries: Array = main.move_trails.ledger.entries if main.move_trails != null else []
	for i in range(mini(int(last["mark"]), entries.size()), entries.size()):
		var id := int(entries[i]["model"])
		walked[id] = float(walked.get(id, 0.0)) + float(entries[i].get("inches", length_in.call(entries[i]["points"])))
		if whose.any(func(u: GameUnit) -> bool: return u.unit_id == entries[i]["unit"]):
			x = maxf(x, walked[id])   # also of one who has fallen since
	var now: Dictionary = main.object_manager.drag_paths()
	var pieces := {}
	for m in member.get_alive_models() if member != null else (main._solo_combat_unit(gu) as GameUnit).get_alive_models_with_attached():
		var tray := m.node.get_parent() as RegimentTray
		pieces[tray if tray != null else m.node] = true
	for piece: Node3D in pieces:
		var id := int(piece.get_meta("network_id", 0))
		var live_in := 0.0
		if now.has(id):
			live_in = main.object_manager.priced_walk_inches(now[id], piece) \
					if main.object_manager.has_method("priced_walk_inches") else float(length_in.call(now[id]))
		var w: float = float(walked.get(id, 0.0)) + live_in
		if w == 0.0 and (last["from"] as Dictionary).has(id):
			w = (last["from"][id] as Vector2).distance_to(Vector2(piece.global_position.x, piece.global_position.z)) * METERS_TO_INCHES
		x = maxf(x, w)
	return x


## The open last move by who makes it: the unit as one, or each member with a step of his own. Rule, inches, the use before it, and the
## inches walked so far.
static func _movers(main, gu: GameUnit) -> Dictionary:
	var last := _last_move(gu)
	var own: Dictionary = last["own"]
	if own.is_empty():
		return {main._solo_combat_unit(gu): {"rule": last["rule"], "move_in": last["in"], "was": last["was"], "walked": _walked_in(main, gu)}}
	for member: GameUnit in own:
		own[member]["walked"] = _walked_in(main, gu, member)
	return own


## The drop check of the last move: the walk of its farthest model against the move's inches, for each member by himself where he has a
## step of his own. Over it: the line is logged; with Enforce Movement Limit on it is toasted and the whole drop refused (true), off it
## stands.
static func _last_move_refused(main, gu: GameUnit) -> bool:
	var movers := _movers(main, gu)
	var over := []
	for unit: GameUnit in movers:
		var x: float = movers[unit]["walked"]
		var y := float(movers[unit].get("move_in", 0.0))
		if y == 0.0 and x > STOOD_IN:
			over.append(str(movers[unit].get("log", "")))
		elif y > 0.0 and x > y + 0.01:
			over.append("%s: a model moved %.1f\" - the %s allowance is %.1f\"." % [unit.get_name(), x, movers[unit]["rule"], y])
	# A block "may only pivot if it's explicitly stated" (AoF: Regiments Advanced Rules v3.6.1, p.8); no step after a volley states it.
	var began: Dictionary = _last_move(gu)["back"].get("rows", {}) if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_REGIMENT_STEP_WITHOUT_TURN else {}
	for tray: RegimentTray in RegimentTray.trays_of(gu.get_alive_models_with_attached()):
		var row: Array = began.get(int(tray.get_meta("network_id", 0)), [])
		if not row.is_empty() and absf(angle_difference(row[1], tray.rotation.y)) > 0.001:
			over.append("%s: %s moves the block, it does not turn it." % [gu.get_name(), _last_move(gu)["rule"]])
	var held: bool = not over.is_empty() and main.object_manager._strict_movement_enforced()
	for text: String in over:
		main._log_rule_event(BattleLog.Category.MOVEMENT, text)
		if held:
			main._show_toast(text)
	return held   # with the limit off the overrun is named and the drop stands


## A drop of the open step that stands marks the round's use of those who moved, at both tables, and Ctrl+Z gives it back: whoever loses the
## connection or loads the other table's file before End gets no second step.
static func _book_step(main, gu: GameUnit) -> void:
	var movers := _movers(main, gu) if _last_move(gu).get("step", false) else {}
	for unit: GameUnit in movers:
		var used: bool = float(movers[unit]["walked"]) > STOOD_IN and float(movers[unit].get("move_in", 0.0)) > 0.0
		main._sync_unit_property(unit, "hit_and_run_round", main.opr_army_manager.current_round if used else movers[unit]["was"])


## Only an ordinary open move spends its earlier drops. A replacement or consolidation has its own origin.
static func pickup_paths(main, gu: GameUnit) -> Dictionary:
	if gu == null or not session_open(gu.unit_id) or not on_move_path(main, gu) or replacing(gu) or last_move_open(gu):
		return {}
	var alive := drag_models(gu)
	var trails := session_trails(main, gu, {}, true)
	var paths := {}
	for i in alive.size():
		paths[alive[i].node] = trails[i]
	return paths


const DROP_STATE_KEYS := ["overrun", "core_jump", "table_strike", "strafe_receipt", "pick_line", "dragged_while_shaken"]


## Mirrors PENDING_EPOCH_AOFR_CHARGE_ALIGN in core/nml-core/src/acts.rs.
const BLOCK_CHARGE_ALIGN := 205


## The Start handle fixes the board and the allowance. Only accepted releases are
## part of the trace. Mouse motion replaces the last proposal, never a previous leg.
static func _block_path(main, tray: RegimentTray, mode: int, sample := {}, target_id := "", board := 0) -> Dictionary:
	var gu := UnitUtils.get_game_unit(tray)
	if gu == null or not session_open(gu.unit_id) or last_move_open(gu):
		return {}
	var s: Dictionary = _sessions[gu.unit_id]
	var placed := (s["transcript"] as Array).filter(func(row: Dictionary) -> bool: return row.t == "placed")
	var trace: Array = [] if placed.is_empty() else placed[-1].get("trace", [])
	var declared := mode
	if mode in [AiDecision.Action.ADVANCE, AiDecision.Action.RUSH] and block_has_held(main, gu):
		mode = AiDecision.Action.HOLD
		if not sample.is_empty():
			var drift := tray.global_position - (s.block_start as Vector3)
			drift.y = 0.0
			sample = sample.merged({"anchor": sample.anchor - drift}, true)
	var sc := main.solo_controller as SoloController
	var spec := {"unit": gu.unit_id, "mode": ["hold", "advance", "rush", "charge"][mode],
		"bounding_in": start_inches(gu), "trace": trace if sample.is_empty() else trace + [sample], "half_m": sc._table_half_extents()}
	if not target_id.is_empty():
		spec["target"] = target_id
	var reply: Dictionary = sc._core_node_ready().block_path(board if board != 0 else int(s["handle"]), spec)
	# At pickup the declared walk is still available, even though a stationary turn is a Hold.
	if sample.is_empty() and mode != declared and reply.has("left_in"):
		spec.mode = "advance" if declared == AiDecision.Action.ADVANCE else "rush"
		reply.left_in = sc._core_node_ready().block_path(int(s["handle"]), spec).get("left_in", reply.left_in)
	if exit_spent(gu) and main.object_manager._strict_movement_enforced():
		reply.left_in = 0.0
	if target_id.is_empty() and board == 0: tray.path_preview = reply   # not for a board that is only tried
	return reply


## The guide reads this same answer while the mouse is down and at rest.
static func preview_block(main, tray: RegimentTray, moving := false) -> Dictionary:
	var gu := UnitUtils.get_game_unit(tray)
	if gu == null or not session_open(gu.unit_id) or main == null:
		return {}
	if whole_unit_shaken(gu):   # a Shaken block has a turn guide only: what is left of its 90 degrees from the start
		if main.solo_controller._core_node_ready().recovers_as_block(int(_sessions[gu.unit_id].handle), gu.unit_id):
			for row: Array in _sessions[gu.unit_id].get("start_trays", []):
				if row[0] == tray:
					var used := absf(angle_difference(row[2], tray.rotation.y))
					tray.path_preview = {"ok": true, "spent_in": 0.0, "left_in": 0.0, "left_rad": maxf(0.0, PI / 2.0 - used)}
					return tray.path_preview
		return {}
	if not _sessions[gu.unit_id].has("block_tray"):
		return {}
	return _block_path(main, tray, declared_mode(main, gu), _block_drop_pose(main, gu) if moving else {})


## A placed block carries the same front midpoint (world metres) and yaw (radians) as
## the captured board. The tray may still be lifted when the player releases the button.
static func _block_drop_pose(main, gu: GameUnit) -> Dictionary:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_AOFR_BLOCK_MOVE:
		return {}
	var reg := _regiment_of(gu)
	if reg == null or reg.game_unit != gu or not is_instance_valid(reg.tray):
		return {}
	var pose := (reg.tray as RegimentTray).core_pose()
	if not pose.is_empty():
		pose.anchor.y = main.object_manager.resting_position(reg.tray).y
	return pose


## AoF: Regiments: after a drop that turned the block, a later drop of the same activation is read with the ranks that
## turn was made with, so a model lost in between does not change the walk already made. Whether it turned is the core's
## answer; a straight walk reads the same at every depth and hands nothing on.
static func _hand_on_ranks(s: Dictionary, pose: Dictionary) -> void:
	var prior := (s["transcript"] as Array).filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed").slice(-1)
	var walked: Dictionary = prior[0].get("pose", {}) if not prior.is_empty() else {}
	if walked.get("turned", false) and walked.has("ranks"):
		pose["ranks"] = walked["ranks"]


## The core's drop check of `gu`'s placement (an open session): every alive model where it stands now, at `mode`, with the walked
## trails (`now`: the drag in flight, ObjectManager.drag_paths()). The core's answer: ok = the placement replaces the
## session's one and its lines are written; not ok = nothing changes (the caller says why). {} = no core: reported, unchecked.
static func place(main, gu: GameUnit, mode: int, now: Dictionary, check_only := false, target_id := "", reach_at := "") -> Dictionary:
	var sc: SoloController = main.solo_controller
	var core: Object = sc._core_node_ready() if sc != null else null
	if core == null:
		push_error("drop_refused: no core for %s's open activation - the drop is not checked" % gu.get_name())
		return {}
	var s: Dictionary = _sessions[gu.unit_id]
	if not TableWatch.follow(main, gu).is_empty():
		return _table_changed(gu)
	var at: Array = drag_models(gu).map(func(m: ModelInstance) -> Vector3: return main.object_manager.resting_position(m.node))   # step 69b: no drag lift
	var trails := session_trails(main, gu, now)   # step 66 (MOVE_GAPS 5)
	var drop_id: int = int(main.object_manager.drag_drop_id()) if main.object_manager.has_method("drag_drop_id") else -1
	var gone := _gone_before(gu, trails, now if drop_id >= 0 else {})   # what no hand drags (Auto) keeps the way it went
	var drop := {"mode": mode, "positions": PackedVector3Array(at), "trails": trails, "gone": gone}
	var pose := _block_drop_pose(main, gu)
	if not pose.is_empty():
		_hand_on_ranks(s, pose)
		drop["pose"] = pose
	if not target_id.is_empty(): drop.target = target_id
	if not reach_at.is_empty(): drop.reach_at = reach_at
	var r := _check_drop(main, gu, drop)
	if check_only or r.has("accepted"):
		return r
	if not bool(r.get("ok", false)):
		# Ask the core whether this refusal is the movement cap. Never retry
		# an impassable landing or a broken trail, and never log a trial.
		if main.object_manager.has_method("shorter_landing"):
			var soft := _check_drop(main, gu, drop, false)
			for line: Dictionary in soft.get("lines", []):   # a block's check words the refusal otherwise: the overrun line says why
				if line["rule"] == "move_overrun" and (line["text"] == r["reason"] or _regiment_of(gu) != null):
					r.merge({"past_limit": true, "reason": line["text"]}, true)
		return r
	# Keep one start for all frames of a turn.
	if drop_id >= 0 and not (s.get("drops", []) as Array).any(func(d: Dictionary) -> bool: return int(d["id"]) == drop_id):
		(s.get_or_add("drops", []) as Array).append(_drop_snapshot(s, drop_id))
	if r.has("trace") and main.object_manager.turn_in_progress():
		return r
	if r.has("ways"):
		var ways := _ways_of_drag(gu, r["ways"], gone, now)
		main.object_manager.take_ways(ways)
		now = now.merged(ways, true)
	s["transcript"] = (s["transcript"] as Array).filter(func(e: Dictionary) -> bool: return str(e["t"]) != "placed") \
		+ [{"t": "placed", "positions": at, "trails": session_trails(main, gu, now, false, at)}]
	if not reach_at.is_empty():
		s["transcript"][-1]["reach_at"] = reach_at
	if not pose.is_empty():
		for k in ["ranks", "turned"]:   # what the walk was judged with stays with it
			if r.has(k): pose[k] = r[k]
		s["transcript"][-1]["pose"] = pose
		if r.has("trace"):
			s["transcript"][-1]["trace"] = r.trace
	s.erase("overrun")
	# Plan step 27-pre P3: the core listed a jump for this placement, so it rolls it when the activation resolves
	s["core_jump"] = (r.get("lines", []) as Array).any(func(l: Dictionary) -> bool: return str(l.get("rule", "")) == "jump")
	var bearers := _strike_bearers(gu)
	if not bearers.is_empty() and not table_struck(gu):   # P4.D-37c: sticky for the activation (one strike, one resolver)
		var from: Dictionary = {}
		for e in s["start_models"]:
			from[e["model"]] = e["at"]
		var legs: Array = []
		for member: GameUnit in bearers:
			var alive := member.get_alive_models()
			var points: Array = at if member == gu else alive.map(func(m: ModelInstance) -> Vector3: return main.object_manager.resting_position(m.node))
			var paths := trails if member == gu else session_trails(main, member, now, false, points, gu)
			for i in alive.size():
				var a: Vector3 = from.get(alive[i], points[i]) as Vector3
				var b: Vector3 = points[i] as Vector3
				var path: PackedVector2Array = paths[i] if i < paths.size() else PackedVector2Array()
				if path.size() < 2:
					path = PackedVector2Array([Vector2(a.x, a.z), Vector2(b.x, b.z)])
				var leg: Array = []
				for p: Vector2 in path:
					leg.append(Vector3(p.x, 0.0, p.y))
				legs.append(leg)
		var pick := strafing_pick(main, gu, legs)
		s["table_strike"] = not pick.is_empty() and bool(pick.get("unsupported_target", false))
		if bool(s["table_strike"]):
			s["strafe_receipt"] = pick
	_say_drop(main, s, r.get("lines", []))
	return r


## Per model of `gu` how many points of its trail it had walked before the drag in flight picked it up; all of them for a model that is
## not in the hand. The core looks for a way round other units from there on.
static func _gone_before(gu: GameUnit, trails: Array, now: Dictionary) -> PackedInt32Array:
	var models: Array = drag_models(gu)
	var out := PackedInt32Array()
	for i in models.size():
		var held: PackedVector2Array = now.get(int(models[i].node.get_meta("network_id", 0)), PackedVector2Array())
		out.append(maxi(trails[i].size() - maxi(held.size() - 1, 0), 0))
	return out


## Network id -> the leg of the drag in flight each model of `gu` walked, cut from the `ways` the core gave (whole trails, `check_move`):
## a figure that went round other units walked that way, not the drawn one.
static func _ways_of_drag(gu: GameUnit, ways: Array, gone: PackedInt32Array, now: Dictionary) -> Dictionary:
	var models: Array = drag_models(gu)
	var out := {}
	for i in models.size():
		var id := int(models[i].node.get_meta("network_id", 0))
		if now.has(id) and ways[i].size() >= 2:
			out[id] = ways[i].slice(maxi(gone[i] - 1, 0))
	return out


## The core's check of a drop of `gu` (`mode`, `positions`, `trails`; `target` = the enemy the player names for a Charge that
## already stands) with the inches the unit rolled. {} without a core.
static func _check_drop(main, gu: GameUnit, drop: Dictionary, enforce := true) -> Dictionary:
	var core: Object = (main.solo_controller as SoloController)._core_node_ready() if main.solo_controller != null else null
	# Naming a charge target aligns the last accepted pose. A new release proposes one more leg.
	var path := {}
	var target_id: String = drop.get("target", "")
	var loose_contact: bool = not target_id.is_empty() and drop.get("t") == "placed" and not bool(main.object_manager._strict_movement_enforced())
	if core != null and drop.has("pose") and is_instance_valid(_sessions[gu.unit_id].get("block_tray")) and not whole_unit_shaken(gu) \
			and not loose_contact and (target_id.is_empty() or AiActRecorder.rules_epoch >= BLOCK_CHARGE_ALIGN):
		path = _block_path(main, _sessions[gu.unit_id].block_tray, drop.mode, drop.pose if target_id.is_empty() else {}, target_id)
		if not path.get("ok", false) and main.object_manager._strict_movement_enforced():
			return path
	if core != null and AiActRecorder.rules_epoch >= 199 and SoloController.is_aircraft(gu):
		drop["aircraft_bases"] = _contact_rows(gu, {})
		drop["half"] = (main.solo_controller as SoloController)._table_half_extents()
	var result: Dictionary = {} if core == null else core.check_move(int(_sessions[gu.unit_id]["handle"]), gu.unit_id,
		drop.merged({"bounding_in": start_inches(gu), "exited": exit_spent(gu)}), enforce and main.object_manager._strict_movement_enforced())
	if not path.is_empty() and result.get("ok", false):
		result["trace"] = path.accepted if path.get("ok", false) else []
		if path.get("ok", false): result["turned"] = path.turned   # the accepted way's, a drifting hand taken out
		drop.pose.erase("walk")
		if not target_id.is_empty() and path.get("ok", false) and path.accepted.size() > 1:
			drop.pose["walk"] = path.accepted[-2]   # the last leg is the approach: the Charge goes on from the walk before it
	elif not path.is_empty():
		_block_path(main, _sessions[gu.unit_id].block_tray, drop.mode)
	return result


## The lines of an accepted drop. The Versatile Reach pick waits for the charge, which says it once. `named` (the player names
## the target of a drop that spoke already): the overrun alone is new, and only when the drop had none (Enforce off).
static func _say_drop(main, s: Dictionary, lines: Array, named := false) -> void:
	var said: bool = named and s.get("overrun", false)
	s.erase("pick_line")
	var before: Array = s.get("said_drop", [])   # a line a drop said is not said again, by a further drag or by the step
	# the naming says the overrun alone: what it keeps quiet (how the charge ends) is left for the step to say
	s["said_drop"] = lines.filter(func(l: Dictionary) -> bool: return not named or str(l["rule"]) == "move_overrun" or str(l["text"]) in before) \
		.map(func(l: Dictionary) -> String: return str(l["text"]))
	for line in lines:
		var rule := str(line["rule"])
		if rule == "move_overrun": s["overrun"] = true
		if rule == "versatile_reach": s["pick_line"] = str(line["text"])
		elif (not named or (rule == "move_overrun" and not said)) and not str(line["text"]) in before:
			var text := str(line["text"]).replace("{cite}", OPRApiClient.rules_cite(main._solo_rules_system()))
			main._log_rule_event(BattleLog.Category.MOVEMENT, text, false, str(line["detail"]))


## Replay the same trace against today's obstacles. A paid leg or a glide
## has already moved the tray, so replay those from the original pose.
static func _charge_change(main, gu: GameUnit, target: GameUnit, s: Dictionary, walk: Dictionary, landing := false) -> Dictionary:
	var last: Variant = _drop_snapshot(s, -1).row
	var core: Object = main.solo_controller._core_node_ready()
	var old: Dictionary = core.plain_of(int(s.handle)).units
	# Closing ranks after a loss moves the centre but keeps the front midpoint.
	var start: Dictionary = old[gu.unit_id]
	var pose := _block_drop_pose(main, gu)
	# the noted pose also keeps what the walk was judged with (ranks, turned): compare what a fresh read of the tray holds
	var moved: bool = last != null and pose.keys().any(func(k: String) -> bool: return last.pose.get(k) != pose[k])
	if not landing and (pose.is_empty() or moved): return _table_changed(gu)
	if not landing and last == null and (not pose.anchor.is_equal_approx(BattleSim._vec3_of(start.anchor)) \
			or not is_zero_approx(angle_difference(start.facing, pose.facing))): return _table_changed(gu)
	var fresh := capture_sc(main.solo_controller, func(plain: Dictionary) -> void:
		if not landing and last == null: return
		for id in [gu.unit_id] + old[gu.unit_id].attached:
			for field in ["positions", "anchor", "facing"]:
				if plain.units.has(id) and old[id].has(field): plain.units[id][field] = old[id][field]
	)
	if fresh == 0: return _table_changed(gu, false)
	var current := _block_path(main, s.block_tray, AiDecision.Action.CHARGE, {}, target.unit_id, fresh)
	core.release(fresh)
	# A different approach or alignment is not the walk that was offered.
	for field in ["ok", "reason", "accepted", "pose", "target_pose"]:
		if walk.get(field) != current.get(field): return _table_changed(gu, false)
	if landing and melee_verdict(gu, target).reason == "above": return _table_changed(gu, false)
	return {}


static func _table_changed(gu: GameUnit, moved := true) -> Dictionary:
	var end := " or cancel this activation and start again." if can_cancel(gu.unit_id) else "."
	return {"ok": false, "reason": "The table has changed. " + ("Put the unit back" if moved else "Press End") + end}


## A click asks about the remaining walk. Keep the guide on the last accepted drop.
static func charge_walk(main, gu: GameUnit, target: GameUnit) -> Dictionary:
	var s: Dictionary = _sessions.get(gu.unit_id, {})
	var tray: Variant = s.get("block_tray")
	if AiActRecorder.rules_epoch < BLOCK_CHARGE_ALIGN or not is_instance_valid(tray) \
			or whole_unit_shaken(gu) or declared_mode(main, gu) != AiDecision.Action.CHARGE:
		return {}
	var loose: bool = not main.object_manager._strict_movement_enforced() and melee_verdict(gu, target).ok
	var walk := _block_path(main, tray, AiDecision.Action.CHARGE, {}, target.unit_id)
	var change := _charge_change(main, gu, target, s, walk)
	if not change.is_empty(): return change
	return {} if loose else walk


static func _return_walk(main, gu: GameUnit, s: Dictionary, before: Dictionary) -> void:
	if before.is_empty() or not is_instance_valid(s.get("block_tray")): return
	s.block_tray.global_transform = before.at
	_restore_drop(s, before)
	if before.get("sent", false): RegimentTray.broadcast_poses(main.network_manager, drag_models(gu))


static func _walk_charge(main, gu: GameUnit, target: GameUnit, s: Dictionary, picked: Variant) -> Dictionary:
	var walk: Dictionary = charge_walk(main, gu, target) if picked == null else picked
	if walk.is_empty() or not walk.ok: return walk
	var tray: RegimentTray = s.block_tray
	var before := _drop_snapshot(s, -1).merged({"at": tray.global_transform})
	var yaw := float(walk.pose.facing)
	var at: Vector3 = walk.pose.anchor - Basis(Vector3.UP, yaw).z * tray.front_edge_offset(gu)
	at.y = tray.global_position.y
	var speed := SoloController.PACE_MOVE_SPEED_M_S / (SoloController.PACE_FAST_SCALE if main._solo_fast else 1.0)
	var secs := tray.global_position.distance_to(at) / speed
	if not main._solo_batch and secs > 0.01:
		var elapsed := 0.0
		RegimentTray.walking_charge = tray
		while elapsed < secs:
			await main.get_tree().process_frame
			if not is_instance_valid(tray) or RegimentTray.walking_charge != tray: return _table_changed(gu)
			elapsed += main.get_process_delta_time()
			var fraction := minf(elapsed / secs, 1.0)
			tray.global_position = before.at.origin.lerp(at, fraction)
			tray.global_rotation.y = lerp_angle(before.at.basis.get_euler().y, yaw, fraction)
		RegimentTray.walking_charge = null
		var change := _charge_change(main, gu, target, s, walk, true) if is_same(_sessions.get(gu.unit_id), s) else {"reason": ""}
		if not change.is_empty():
			tray.global_transform = before.at
			return change
	tray.global_rotation.y = yaw
	tray.global_position = at
	var r := place(main, gu, AiDecision.Action.CHARGE, {}, false, target.unit_id)
	var why := charge_target_refusal(main, gu, target) if r.get("ok", false) else str(r.get("reason", "Charge refused."))
	if not why.is_empty():
		_return_walk(main, gu, s, before)
		return {"reason": why}
	RegimentTray.broadcast_poses(main.network_manager, drag_models(gu))
	before.sent = true
	return before


## A Charge drop that touches two enemies is held to the longer of its two bands. The one the player then names is the target,
## so the core holds the same drop to the band against that enemy (Melee Shrouding cuts it). "" or the core's reason.
static func charge_target_refusal(main, gu: GameUnit, target: GameUnit) -> String:
	var s: Dictionary = _sessions.get(gu.unit_id, {})
	var drops := (s.get("transcript", []) as Array).filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed")
	if drops.is_empty(): return ""
	var r := _check_drop(main, gu, drops[-1].merged({"mode": AiDecision.Action.CHARGE,
		"positions": PackedVector3Array(drops[-1]["positions"]), "target": target.unit_id}, true))
	if bool(r.get("ok", false)): _say_drop(main, s, r["lines"], true)
	return str(r.get("reason", ""))


## AoF: Regiments v3.6.1, Charge Moves: a block with no way into contact may still declare its charge and ends short, so a
## player's block that has placed its drop may name a target beyond the engage distance; `charge_target_refusal` answers.
static func may_name_short(gu: GameUnit) -> bool:
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_CHARGE_ALIGN and _regiment_of(gu) != null \
		and (_sessions.get(gu.unit_id, {}).get("transcript", []) as Array).any(func(e: Dictionary) -> bool: return str(e["t"]) == "placed")


## Step 66 (MOVE_GAPS 5): per alive model of `gu` (get_alive_models() order) the path it walked this activation, as the
## core's drop check takes it: this unit's ledger entries since its session opened (drop order, each join point once) and
## then the drag in flight (`now`: model id -> path, ObjectManager.drag_paths(); a refused drop is never recorded). A model
## that did not walk, or whose path does not run unbroken (`_unbroken`) from where the core captured it to where it stands (the
## ledger and the board disagree: a take-back, a move the ledger never saw), gets [] and is checked by its chord, as before.
## `sent` = the placements a transcript carries beside the paths: a path ends there, and a model that stands elsewhere without an
## unbroken one gets the straight line to it (the core resolves a missing path as "crossed nothing"). `host` = the unit whose
## open activation `gu`, its joined hero, walks in.
static func session_trails(main, gu: GameUnit, now: Dictionary, preview := false, sent: Array = [], host: GameUnit = null) -> Array:
	var s: Dictionary = _sessions[(gu if host == null else host).unit_id]
	var models: Array = drag_models(gu) if host == null else gu.get_alive_models()   # `host` set: one member's own row
	var ids: Array = models.map(func(m: ModelInstance) -> String: return (m.unit as GameUnit).unit_id)
	var entries: Array = main.move_trails.ledger.entries if main.move_trails != null else []
	var walked := {}   # model id -> its paths in drop order
	for i in range(mini(int(s["ledger_mark"]), entries.size()), entries.size()):
		if ids.has(str(entries[i]["unit"])):
			(walked.get_or_add(int(entries[i]["model"]), []) as Array).append(entries[i]["points"])
	var begun := {}   # model -> where the core captured it
	for e in s["start_models"]:
		begun[e["model"]] = Vector2((e["at"] as Vector3).x, (e["at"] as Vector3).z)
	var out: Array = []
	for m in models:
		var id := int(m.node.get_meta("network_id", 0))
		var paths: Array = walked.get(id, [])
		if now.has(id):
			paths.append(now[id])
		var end: Vector2 = (now[id] as PackedVector2Array)[-1] if now.has(id) else Vector2(m.node.global_position.x, m.node.global_position.z)
		if not sent.is_empty(): end = Vector2(sent[out.size()].x, sent[out.size()].z)
		var path := _unbroken(paths, begun.get(m, Vector2.INF), end)
		if path.is_empty() and begun.has(m) and (preview or (not sent.is_empty() and end.distance_to(begun[m]) > 0.1 / METERS_TO_INCHES)):   # the core's DROP_FLOOR_IN
			path = PackedVector2Array([begun[m], end])
		out.append(path)
	return out


## `paths` joined end to start (each join point once) when the first starts at `start`, each starts where the one before
## ended and the last ends at `end`, all within the core's 0.01" trail tolerance; else an empty path. A step of up to
## `STOOD_IN` between them (a small group turn) is kept on the table and booked nowhere: it is walked straight, as a leg of its own.
static func _unbroken(paths: Array, start: Vector2, end: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	var at := start
	for p: PackedVector2Array in paths:
		var gap := INF if p.size() < 2 else at.distance_to(p[0]) * METERS_TO_INCHES
		if gap > STOOD_IN:
			return PackedVector2Array()
		if gap > 0.01 and out.is_empty():
			out.append(start)
		out.append_array(p if out.is_empty() or gap > 0.01 else p.slice(1))
		at = out[-1]
	var left := at.distance_to(end) * METERS_TO_INCHES
	if out.is_empty() or left > STOOD_IN:
		return PackedVector2Array()
	if left > 0.01:
		out.append(end)
	return out


## Keep the existing Off selector available to humans who can shoot Indirect (native weapon, own grant, or a living
## enemy marked with Indirect / Ancestral Guidance).
static func can_select_hold(unit: GameUnit, main = null) -> bool:
	if not indirect_uses_declaration() or unit == null:
		return false
	if indirect_waives(unit, true, true):
		return true
	for member in [unit] + unit.get_attached_heroes():
		if indirect_granted(member as GameUnit, null):
			return true
	if main != null and main.opr_army_manager != null:
		var pid := _side_of(main, int(unit.unit_properties.get("player_id", 0)))
		for other in main.opr_army_manager.game_units.values():
			var foe := other as GameUnit
			if foe != null and _side_of(main, int(foe.unit_properties.get("player_id", 0))) != pid and (foe.get_alive_count() > 0 or SoloController.combined_alive(foe) > 0):
				var vs: Array = AiSpell.mods_for(foe.unit_properties.get("spell_records", []), "grant_vs", false)
				var grants: PackedStringArray = AiEv.core.spell_granted_rules([], vs, true)
				if grants.has("Indirect") or grants.has("Indirect weapons"):
					return true
	return false


## Off declares Hold only until this activation moves. Explicit actions stand even at zero inches. The move of an earlier
## activation of the round (Second Wind) does not count, the exit from a transport before the Start does.
## From EPOCH_199_MARK_GRANTS Rush or Charge on the selector is no action yet: a shot before a model moves is an Advance of zero
## inches (only Off declares the Hold that Indirect asks for), a shot after a move is no charge but a Rush.
static func human_shot_mode(main, unit: GameUnit) -> int:
	if unit != null and (block_has_held(main, unit) or _stepped_on_hold(main, unit)):
		return AiDecision.Action.HOLD
	var cap := int(main.object_manager._movement_cap)
	var picked: bool = cap in [CAP_RUSH, CAP_CHARGE] and pick_is_no_action()
	if unit != null and (picked or cap == CAP_OFF and indirect_uses_declaration()):
		var moved_as: int = mini(declared_mode(main, unit), AiDecision.Action.RUSH) if picked else AiDecision.Action.ADVANCE
		var stood_as: int = AiDecision.Action.ADVANCE if picked else AiDecision.Action.HOLD
		var round_no: int = main.opr_army_manager.current_round
		var earlier: Array = (_sessions.get(unit.unit_id, {}) as Dictionary).get("moved_earlier", [])
		for member in [unit] + unit.get_attached_heroes():
			var moved: bool = int(member.unit_properties.get("act_moved_round", -1)) == round_no and not earlier.has(member.unit_id)
			if moved:
				return moved_as
			if int(member.unit_properties.get("exit_move_round", -1)) == round_no:
				stood_as = AiDecision.Action.ADVANCE
		return moved_as if session_open(unit.unit_id) and has_moved(main, unit) else stood_as
	return declared_mode(main, unit)


## A move inside the inches rolled at the start leaves the Hold (PENDING_EPOCH_BOUNDING_ON_HOLD): the core judges the open
## placement. With Off selected and no declaration in use there is no mode to ask about.
static func _stepped_on_hold(main, unit: GameUnit) -> bool:
	var host: GameUnit = main._solo_combat_unit(unit)
	if not rolled_any(host) or (int(main.object_manager._movement_cap) == CAP_OFF and not indirect_uses_declaration()):
		return false
	var s: Dictionary = _sessions[host.unit_id]
	var core: Object = main.solo_controller._core_node_ready()
	var mode: int = declared_mode(main, host)
	if pick_is_no_action():   # an unused Charge pick is a Rush, as the refusal and the shot itself ask it
		mode = mini(mode, AiDecision.Action.RUSH)
	return bool(core.rush_shot_refusal(int(s["handle"]), host.unit_id, mode, _tape(main, host, s)).get("stepped", false))


## AoF: Regiments v3.6.1, Hold and Pivoting: a block that only turned, or that nobody touched, has held - from the block-move
## epoch its tray stands within the drop floor of where the activation started (the core: activation/block_turn.rs).
static func block_has_held(main, unit: GameUnit) -> bool:
	var s: Dictionary = _sessions.get(unit.unit_id, {})
	if not is_instance_valid(s.get("block_tray")) or whole_unit_shaken(unit) \
			or int(unit.unit_properties.get("exit_move_round", -1)) == main.opr_army_manager.current_round:
		return false
	var drift: Vector3 = s.block_tray.global_position - s.block_start
	return Vector2(drift.x, drift.z).length() <= 0.1 / METERS_TO_INCHES


## Whether Rush or Charge on the selector is only a pick until the unit does it (GF / AoF core rules v3.6.1, actions).
static func pick_is_no_action() -> bool:
	return AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS


## An Aircraft has the Advance alone, whatever is picked (GF / AoF core rules v3.6.1, Aircraft).
static func only_advances(unit: GameUnit) -> bool:
	return unit != null and pick_is_no_action() and SoloController.is_aircraft(unit)


## A unit that has shot did what its shot declared: a selector still on Rush or Charge shows that.
static func _selector_follows(main, declared: int) -> void:
	if int(main.object_manager._movement_cap) in [CAP_RUSH, CAP_CHARGE] and pick_is_no_action():
		main.object_manager.set_movement_cap(declared)
		main._update_movement_cap_display()


## Movement placement still needs a band with Off selected (matching ObjectManager's max Rush band). Only a shot can declare Hold.
static func declared_mode(main, unit: GameUnit = null) -> int:
	if only_advances(unit):
		return AiDecision.Action.ADVANCE
	match int(main.object_manager._movement_cap):
		CAP_OFF:
			if indirect_uses_declaration():
				return AiDecision.Action.RUSH
		CAP_ADVANCE:
			return 1
		CAP_RUSH:
			return 2
		CAP_CHARGE:
			return 3
	push_error("declared_mode: the movement selector is %d - not Advance, Rush or Charge" % int(main.object_manager._movement_cap))
	return 0


## Why the core refused the last Auto shot's placement ("" = it did not, or the reason is the door's own).
static var auto_refused := ""


## True when this activation already resolved a spell: the core's capture is from the Start, before the table's cast,
## so its board holds no spell effect: the door refuses the volley and the player rolls it freely.
static func cast_this_activation(gu: GameUnit) -> bool:
	return gu != null and bool((_sessions.get(gu.unit_id, {}) as Dictionary).get("cast", false))


## Records that `gu`'s activation resolved a spell; called by the human cast path once the spell is over. A unit
## without an open session has nothing to mark.
static func note_cast(gu: GameUnit) -> void:
	if gu != null and _sessions.has(gu.unit_id):
		(_sessions[gu.unit_id] as Dictionary)["cast"] = true


static func _drop_snapshot(s: Dictionary, drop_id: int) -> Dictionary:
	var before := {}
	for k in DROP_STATE_KEYS:
		if s.has(k): before[k] = s[k]
	var placed := (s["transcript"] as Array).filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed").slice(-1)
	return {"id": drop_id, "row": placed[0] if not placed.is_empty() else null, "state": before}


static func _restore_drop(s: Dictionary, d: Dictionary) -> void:
	var row: Variant = d.get("row")
	s["transcript"] = (s["transcript"] as Array).filter(func(e: Dictionary) -> bool: return str(e["t"]) != "placed") \
		+ ([row] if row is Dictionary else [])
	for k in DROP_STATE_KEYS:
		s.erase(k)
	s.merge(d.get("state", {}), true)
	var tray: Variant = s.get("block_tray")
	if is_instance_valid(tray) and tray.is_inside_tree():
		var main: Node = tray.get_node_or_null("/root/Main")
		preview_block(main, tray)
		if d.has("withdrawn") and main != null and main.undo_manager != null:
			main.undo_manager.drop_gone_actions()


## Takes back one drop's placement in the moving unit's open session first, then in its host's: restores the
## transcript's single placed row to the one that stood before the drop (or none), restores every drop state key from
## the entry, and removes the entry from that session's drop stack. Only the session holding `drop_id` changes; a
## negative drop id or no matching entry is a no-op. Returns whether a drop was taken back.
static func forget_drop(unit: GameUnit, drop_id: int, redo: Variant = null) -> bool:
	if unit == null or drop_id < 0:
		return false
	var candidates: Array[GameUnit] = [unit]
	if unit.is_attached():
		var host: GameUnit = unit.get_attached_to() as GameUnit
		if host != null and host != unit:
			candidates.append(host)
	for gu in candidates:
		var s: Dictionary = _sessions.get(gu.unit_id, {})
		if s.is_empty():
			continue
		var drops: Array = s.get("drops", [])
		for i in range(drops.size() - 1, -1, -1):
			var d: Dictionary = drops[i]
			if int(d.get("id", -2)) != drop_id:
				continue
			# A traced pivot can be replayed only while the march it follows still stands.
			if redo is Dictionary and i > 0 and d.row is Dictionary and d.row.has("trace"):
				redo[unit] = {"base": drops[i - 1], "before": d, "after": _drop_snapshot(s, drop_id), "handle": s.handle}
			d["withdrawn"] = true
			_restore_drop(s, d)
			if s.has("landing") and not bool((s["landing"] as Dictionary).get("early", false)):
				s.erase("landing")
			drops.remove_at(i)
			if drops.is_empty():
				s.erase("drops")
			return true
	return false


static func can_redo_turn(unit: GameUnit, saved: Dictionary) -> bool:
	var s: Dictionary = _sessions.get(unit.unit_id, {})
	var drops: Array = s.get("drops", [])
	return s.get("handle") == saved.handle and not saved.base.has("withdrawn") \
		and not drops.is_empty() and is_same(drops.back(), saved.base)


static func redo_turn(unit: GameUnit, saved: Dictionary) -> void:
	if can_redo_turn(unit, saved):
		var s: Dictionary = _sessions[unit.unit_id]
		saved.before.erase("withdrawn")
		s.drops.append(saved.before)
		_restore_drop(s, saved.after)


static func has_instinctive(unit: GameUnit) -> bool:
	return unit != null and RulesRegistry.unit_rule_active(rules_holder(unit), "Instinctive")


static func instinctive_check(sc, unit: GameUnit, kind: int, targets := PackedStringArray(), start := 0) -> Dictionary:
	var core: Object = sc._core_node_ready() if sc != null and has_instinctive(unit) else null
	if core == null or not core.has_method("instinctive_check"):
		return {}
	var sh := int((_sessions.get(unit.unit_id, {}) as Dictionary).get("handle", 0))
	var before := sh if sh != 0 else start   # `start`: the computer activation's own board, sight as it was before the move
	var rebuilt := 0
	if before == 0 and not sc.last_move_paths.is_empty():   # no such board: one of the move's start
		rebuilt = _capture_standing_on(sc, _path_starts(sc))
		before = rebuilt
	if before != 0:
		var pre: Dictionary = core.instinctive_check(before, unit.unit_id, kind, targets)
		if rebuilt != 0:
			core.release(rebuilt)
		if bool(pre.get("ok", false)) and bool(pre.get("has_valid", false)):
			return pre
	var h := capture_sc(sc)
	if h == 0:
		return {}
	var res: Dictionary = core.instinctive_check(h, unit.unit_id, kind, targets)
	core.release(h)
	return res if bool(res.get("ok", false)) else {}


## Step 38 (O15 (1)): the human attack door. False = not taken, the old path runs: `attacker` is not a core unit, the
## target is not plain (`is_plain_target`) or the table already struck. True =
## taken. No open activation: "Activate <Unit> first.", nothing rolls. No declaration
## (declared_mode still reports the defect) is refused, and a Charge selector (a melee action) for the Auto shot, below
## EPOCH_199_MARK_GRANTS for every shot: one toast says why, nothing was shot, the session stays open (the caller returns). Else the shot and its declaration from human_shot_mode go through the core with the
## session's transcript; the session's own transcript is not touched, so a refusal can be tried again. `done`: the steps
## have landed and `last_target` is noted for step 50; the session stays open until the door ENDS the activation (the
## toggle that completes a shot ends it only while the session is open - with none, "Activate" would start a new one),
## and the door closes it after. `refused` below the transcript's size (an order rule, the O3 Rush sentence): logged and
## toasted, nothing was shot, the session stays open (the caller returns then). `refused` at the transcript's size is the
## core's own defect: reported, nothing toasted, the session stays open. `auto` (the Auto verbs' shot after the
## engine's own move): the unit's end positions reach the core first through `place`, the same check a dropped drag gets,
## and the core rolls the move's Dangerous test in this shot (one test, end morale); a placement or a shot it refuses is not taken,
## its reason in `auto_refused` (the caller's free roll names it). P4.D-13c: a target with no statline is no valid
## target: one line, nothing shot, the session stays open (the caller returns).
static func human_shoot(main, attacker: GameUnit, target: GameUnit, on_throw: Callable = Callable(), auto := false, declared := -1) -> bool:
	if cast_pending(main, attacker) or attack_pending(main):
		return true   # refused, not a free roll
	auto_refused = ""
	if refuses_statlineless(main, attacker, target):
		return true   # nothing was shot: `last_target` is not the target, the caller returns and the activation stays open
	if not is_core_unit(main, attacker) or not is_plain_target_human(target) or table_struck(attacker):
		return false
	if main.core_door_refused(attacker) or refuses_re_run(main, attacker, "shot"):
		return true
	# Auto Hold has no movement selector button. Keep the movement mode for placement.
	var auto_hold := auto and declared == AiDecision.Action.HOLD and indirect_uses_declaration()
	if not auto_hold and int(main.object_manager._movement_cap) == CAP_CHARGE and (auto or not pick_is_no_action()):
		main._show_toast("Charge is a melee action - pick Advance or Hold to shoot.")
		return true   # nothing was shot: the caller returns and the activation stays open
	var mode := declared_mode(main, attacker)
	var s: Dictionary = _sessions.get(attacker.unit_id, {})
	if mode == 0:
		main._show_toast("Pick a movement mode before shooting.")
		return true   # declared_mode reported the defect; nothing was shot, the caller returns
	if s.is_empty():
		push_error("human_shoot: %s has no session after the door let it through" % attacker.get_name())
		return true
	if TableWatch.stops_attack(main, attacker, target): return true
	if auto:
		var p := place(main, attacker, mode, {})
		if not bool(p.get("ok", false)) or table_struck(attacker):
			auto_refused = str(p.get("reason", "")) if not p.is_empty() and not bool(p.get("ok", false)) else ""
			return false   # the core cannot take the Auto move: the caller's free roll says why
	else:
		mode = human_shot_mode(main, attacker)
	# An owed Dangerous test comes first (an Auto move's too): the volley list below would read it as all 1s.
	if not await ground_test(main, attacker):
		return true   # nobody is left: nothing is shot, the test said so and ended the activation
	var t := _tape(main, attacker, s)
	t.append({"t": "intent", "kind": declared if auto_hold else mode, "shoot": target.unit_id, "no_step": true})   # step 21: the player drags a Hit & Run step
	await TeleportLanding.offer(main, attacker, t, {} if auto else s)
	_shooting = attacker
	# Step 38b: the table's presentation of a human volley (_present_human); its stage opens before the core's first line.
	var shots := _human_shots(main, attacker, target, int(s["handle"]), t)
	var st := {"n": 0, "open": false, "result": false}
	var beat := func(ev: String, a: Dictionary, faces: Array) -> void:
		await _present_human(main, attacker, target, shots, st, ev, a, faces)
	if not shots.is_empty():
		main._solo_stage_begin("%s fires at %s" % [attacker.get_name(), target.get_name()])
	var record := AttackRecord.next()
	var r: Dictionary = await drive(main, int(s["handle"]), attacker, t, false, on_throw, false, Callable() if shots.is_empty() else beat)
	AttackRecord.end(main, record)
	if _shooting == attacker:   # a shot cut short earlier leaves a newer one its lock
		_shooting = null
	if str(r["step"]) == "done":
		last_target = target
		last_volley_fired = bool(r.get("volley_fired", true))
		_selector_follows(main, declared if auto_hold else mode)
		_note_resolved(main, attacker, r)
		if not _defer_dangerous_morale():
			await _ground_morale(main, attacker)
	elif str(r["step"]) == "refused" and int(r["index"]) < t.size() and auto:
		auto_refused = str(r["reason"])   # the engine already ran the Auto verb, so its refused shot is the free roll, never a stuck activation
		return false
	elif str(r["step"]) == "refused" and int(r["index"]) < t.size():
		main._log_rule_event(BattleLog.Category.MOVEMENT, str(r["reason"]))
		main._show_toast(str(r["reason"]))
	elif str(r["step"]) != "cancelled":
		_say_core_stopped(main, attacker, "shot", r, [target])
	return true


## P4.D-43a: the human's declared split through the core. `b_names` = the weapons the player sent at `target_b`; the
## table's `_run_human_attack_split` fires the rest at `target_a`. False = not taken, the table resolves the split (an
## aim the core would pool, a target whose owner has a wound-allocation choice, or BOTH groups with nothing to fire). One
## group with nothing to fire is no split: the other group fires alone through `human_shoot` at its target and its answer
## is this door's. True =
## the core took it: `last_target` is `target_a` when the split resolved (a refusal leaves it null and the session open,
## the caller returns). The caller does the table's side effects (the declared line, `shot_round`,
## `human_attack_resolved`, `_solo_complete_human_attack`) and closes the session.
static func human_shoot_split(main, attacker: GameUnit, target_a: GameUnit, target_b: GameUnit, b_names: Array) -> bool:
	if cast_pending(main, attacker) or attack_pending(main):
		return true   # refused, not a free roll
	if not is_core_unit(main, attacker) or not is_plain_target_human(target_a) or not is_plain_target_human(target_b) \
			or int(main.object_manager._movement_cap) == CAP_CHARGE and not pick_is_no_action() or table_struck(attacker):
		return false
	if main.core_door_refused(attacker) or refuses_re_run(main, attacker, "shot"):
		return true
	var mode := declared_mode(main, attacker)
	var s: Dictionary = _sessions.get(attacker.unit_id, {})
	if mode == 0:
		return false
	if s.is_empty():
		push_error("human_shoot_split: %s has no session after the door let it through" % attacker.get_name())
		return true
	if TableWatch.stops_attack(main, attacker, target_a) or TableWatch.stops_attack(main, attacker, target_b) or not await ground_test(main, attacker):
		return true
	var parts: Array = [
		{"target": target_a, "shots": _human_shots(main, attacker, target_a, 0, []).filter(
			func(sh: Dictionary) -> bool: return not b_names.has(str((sh["profile"] as Dictionary).get("name", ""))))},
		{"target": target_b, "shots": _human_shots(main, attacker, target_b, 0, []).filter(
			func(sh: Dictionary) -> bool: return b_names.has(str((sh["profile"] as Dictionary).get("name", ""))))}]
	if (parts[0]["shots"] as Array).is_empty() and (parts[1]["shots"] as Array).is_empty():
		return false   # both groups have nothing to fire: the table's own "no volley" line
	if (parts[0]["shots"] as Array).is_empty() or (parts[1]["shots"] as Array).is_empty():
		var alone: Dictionary = parts[1] if (parts[0]["shots"] as Array).is_empty() else parts[0]
		return await human_shoot(main, attacker, alone["target"] as GameUnit)
	var aim := split_aim(parts)
	if aim.is_empty() or _aim_ambiguous(aim):
		return false
	var t := _tape(main, attacker, s)
	mode = human_shot_mode(main, attacker)
	t.append({"t": "intent", "kind": mode, "shoot": target_a.unit_id, "split": aim, "no_step": true})
	await TeleportLanding.offer(main, attacker, t, s)
	_shooting = attacker
	var sts: Array = parts.map(func(p: Dictionary) -> Dictionary: return {"n": 0, "open": false, "result": false})
	var at := [0]
	var beat := func(ev: String, a: Dictionary, faces: Array) -> void:
		var g: Dictionary = parts[at[0]]
		var cur: Dictionary = sts[at[0]]
		if ev == "throw" and str(a.get("kind", "")) == "attack" and at[0] < parts.size() - 1 \
				and int(cur["n"]) >= (g["shots"] as Array).size():
			await _present_human(main, attacker, g["target"], g["shots"], cur, "done", {}, [])
			at[0] += 1
			g = parts[at[0]]
			cur = sts[at[0]]
			main._solo_stage_begin("%s fires at %s" % [attacker.get_name(), g["target"].get_name()])
		await _present_human(main, attacker, g["target"], g["shots"], cur, ev, a, faces)
	main._solo_stage_begin("%s fires at %s" % [attacker.get_name(), target_a.get_name()])
	var record := AttackRecord.next()
	var r: Dictionary = await drive(main, int(s["handle"]), attacker, t, false, Callable(), false, beat)
	AttackRecord.end(main, record)
	if _shooting == attacker:   # a shot cut short earlier leaves a newer one its lock
		_shooting = null
	if str(r["step"]) == "done":
		last_target = target_a
		last_volley_fired = bool(r.get("volley_fired", true))
		_selector_follows(main, mode)
		_note_resolved(main, attacker, r)
		if not _defer_dangerous_morale():
			await _ground_morale(main, attacker)
	elif str(r["step"]) == "refused" and int(r["index"]) < t.size():
		main._log_rule_event(BattleLog.Category.MOVEMENT, str(r["reason"]))
		main._show_toast(str(r["reason"]))
	elif str(r["step"]) != "cancelled":
		_say_core_stopped(main, attacker, "split shot", r, [target_a, target_b])
	return true


static var human_charges := 0
static var _skip_post_melee := ""
static var _charging: GameUnit
static var _shooting: GameUnit


static func set_attacker(gu: GameUnit, charge: bool) -> void:
	_charging = gu if charge else _charging
	_shooting = _shooting if charge else gu


## Nothing may close or repeat an attack before it has landed: a melee through its last owner choice and both fatigue flags,
## a shot through its saves, which another table may roll. Nothing of the player begins while the computer acts either: each
## side would be judged on the board from before the other's losses. What the computer asks the player goes other ways.
static func attack_pending(main) -> bool:
	if AttackRecord.at_host or not settling.is_empty():   # at the host until the turn has moved on
		main._show_toast("The host's table finishes your attack first." if AttackRecord.at_host else "Wait until the interrupted attack is settled.")
		return true
	# A spell waits for its dice on the same tray: an End under it took them, or closed the activation and lost the spell.
	if _sessions.keys().any(func(id: String) -> bool: return cast_pending(main, main.opr_army_manager.get_game_unit_by_id(id))): return true
	if _charging == null and _shooting == null and not replace_pick.has("band"):
		var testing := _sessions.values().any(func(s: Dictionary) -> bool: return s.has("ground_rolling"))   # `ground_test`
		if testing: main._show_toast("Finish the Dangerous terrain test first.")
		elif main._solo_ai_busy: main._show_toast("Wait for the computer to finish its activation.")
		return testing or main._solo_ai_busy
	var prompt := "Finish the post-melee move (Enter to confirm, Esc for auto)."
	main._show_toast(prompt if replace_pick.has("band") else "Finish the %s first." % ("shot" if _charging == null else "melee"))
	return true


## An attack is open here: this table's own, the computer's activation, one of a guest who is here, or one that asks this player for
## dice. A spell and a Dangerous test count too. What it costs lands on the wounds its board has. A cut one that waits does not count.
static func attack_open(main) -> bool:
	return _charging != null or _shooting != null or AttackRecord.at_host != 0 or main._solo_ai_busy or not _pending_results.is_empty() \
		or _sessions.values().any(func(s: Dictionary) -> bool: return not (s.get("casting", {}) as Dictionary).is_empty() or s.has("ground_rolling")) \
		or not main._solo_owner_open.is_empty() or AttackRecord.guest_attacks(main)


## A standalone result can outlive the activation that caused it. Track the whole
## resolution, including guest rolls and their fallback on disconnect.
static var _pending_results: Dictionary[RefCounted, String] = {}


static func _await_result(label: String, resolve: Callable) -> Dictionary:
	var key := RefCounted.new()
	_pending_results[key] = label
	var result: Dictionary = await resolve.call()
	_pending_results.erase(key)
	return result


## Quiet twin of `result_pending` for a caller that waits instead of refusing with a toast.
static func result_open(main) -> bool:
	if AttackRecord.at_host or not settling.is_empty():
		return true
	if _sessions.values().any(func(s: Dictionary) -> bool: return not (s.get("casting", {}) as Dictionary).is_empty()):
		return true
	if _charging != null or _shooting != null or replace_pick.has("band"):
		return true
	if _sessions.values().any(func(s: Dictionary) -> bool: return s.has("ground_rolling")):
		return true
	if main._ambush_placing != 0 or main._solo_ai_busy:
		return true
	return not _pending_results.is_empty()


## A move requested by the current rule must still reach its own drag checks.
static func result_pending(main, drag: GameUnit = null) -> bool:
	if drag != null and (replacing(drag) or main._arrival_pool_ids.has(main._solo_combat_unit(drag).unit_id)):
		return false
	if main._ambush_placing != 0:
		main._show_toast("P%d is still placing from Ambush." % main._ambush_placing)
		return true
	if attack_pending(main):
		return true
	if _pending_results.is_empty():
		return false
	main._show_toast("Finish the %s first." % _pending_results.values()[0])
	return true


## From epoch 244 a human-owned unit with a synced pending Dangerous-wound Morale Test holds Next Round. An AI-owned
## unit, a dead or spent unit, one whose owner has left the table, or one whose wounds owe no test does not hold it.
static func next_round_morale_hold(main) -> bool:
	if not _defer_dangerous_morale() or main == null or main.opr_army_manager == null:
		return false
	var round_no := int(main.opr_army_manager.current_round)
	for raw in main.opr_army_manager.get_all_game_units():
		var gu := raw as GameUnit
		if gu == null or gu.is_activated or SoloController.unit_gone(gu):
			continue
		var pending: Dictionary = _JOURNAL.dangerous_pending(gu, round_no)
		if pending.is_empty():
			continue
		if main._solo_is_ai_unit(gu):
			continue
		var owner := int(gu.unit_properties.get("player_id", 0))
		var seated: bool = main._solo_i_own_unit(gu) \
			or (main.network_manager != null and main.network_manager.slot_has_human_peer(owner))
		if not seated or not _wound_morale_due(main, gu, pending["before"] as Array):
			continue
		main._show_toast("End the activation of %s first: a Morale Test is due." % gu.get_name())
		return true
	return false


## A start waiting for its answer holds Next Round: the round does not go on under it.
static func next_round_start_hold(main) -> bool:
	if main == null or main.opr_army_manager == null:
		return false
	for key in _starts_running:
		var gu = instance_from_id(key)
		if gu is GameUnit and start_running(main, gu):
			main._show_toast("Finish the start of %s first." % (gu as GameUnit).get_name())
			return true
	return false


## Whether the core says the pending before snapshot owes a Morale Test on the board as it stands (no die supplied).
static func _wound_morale_due(main, gu: GameUnit, before: Array) -> bool:
	var cap: Dictionary = main._solo_capture_for_morale(gu)
	var core: Object = cap["core"]
	var h := int(cap["h"])
	if core == null or h == 0:
		return false
	var r: Dictionary = core.step_wound_morale(h, gu.unit_id, _wound_morale_opts(main, gu, int(before[0]), int(before[1])), [])
	core.release(h)
	return bool(r.get("triggered", false))


## Rules 3.6 p.10 melee tally: the acting unit's combined wounds (its models and joined heroes) at its activation start, the FACT
## the table snapshots at begin_activation, as the `paid` entry's `wounds_start`; the core counts the wounds the unit took since
## from its own board. {} = no snapshot.
static func wounds_start(main, unit: GameUnit) -> Dictionary:
	var host: GameUnit = main._solo_combat_unit(unit) if unit != null else null
	if host == null or not main._solo_activation_wounds_start.has(host.get_instance_id()):
		return {}
	return {"wounds_start": int(main._solo_activation_wounds_start[host.get_instance_id()])}

## The table rolled the Dangerous test of `gu`'s move (its open session): the core reads it as paid and does not roll it again.
static func table_paid_dangerous(gu: GameUnit) -> void:
	if not _sessions.has(gu.unit_id):
		push_error("table_paid_dangerous: %s has no open session" % gu.get_name())
		return
	_merge_paid(_sessions[gu.unit_id]["transcript"], {"dangerous": true})

static func _merge_paid(t: Array, patch: Dictionary) -> void:
	if t.size() > 1 and str((t[1] as Dictionary).get("t", "")) == "paid":
		var p: Dictionary = (t[1] as Dictionary).duplicate()
		for k in patch:
			if k == "wounds_start":
				p[k] = int(patch[k])   # a fact, not a flag
				continue
			p[k] = [maxi(int(p.get(k, [0, 0])[0]), int(patch[k][0])), maxi(int(p.get(k, [0, 0])[1]), int(patch[k][1]))] if k == "pre_melee" else (bool(p.get(k, false)) or bool(patch[k]))
		t[1] = p
	else:
		t.insert(1, {"t": "paid", "start": false, "dangerous": false, "beats": false}.merged(patch, true))

## What a player's charge sends to the core: the open transcript, where the models stand, and the charge.
static func _charge_tape(main, attacker: GameUnit, target: GameUnit, s: Dictionary, auto: bool) -> Array:
	var t: Array = _tape(main, attacker, s) if not s.is_empty() else [{"t": "begin"}]
	if auto:
		t = t.filter(func(e: Dictionary) -> bool: return str(e["t"]) != "placed")
	elif not t.any(func(e: Dictionary) -> bool: return str(e["t"]) == "placed"):
		t.append({"t": "placed", "positions": attacker.get_alive_models_with_attached().map(func(m: ModelInstance) -> Vector3: return main.object_manager.resting_position(m.node)), "trails": []})
	if not main.object_manager._strict_movement_enforced():   # the players let a move run over: the row says it, so the last step is free too
		t = t.map(func(e: Dictionary) -> Dictionary: return e.merged({"free": true}) if str(e["t"]) == "placed" else e)
	# M4a: the core takes the charged unit's Hit & Run step for an AI-owned unit; a player's own unit is the player's drag.
	return t + [{"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": target.unit_id, "no_step": true,
		"no_defender_step": not main._solo_is_ai_unit(target)}]


## Whether the core takes this charge and a die of the way comes first in it.
static func _charge_tests_way(main, core: Object, attacker: GameUnit, target: GameUnit, s: Dictionary) -> bool:
	var r: Dictionary = core.step_activation(int(s["handle"]), attacker.unit_id, _charge_tape(main, attacker, target, s, false),
		main.object_manager._strict_movement_enforced())
	if str(r["step"]) == "done": core.release(int(r.get("handle", 0)))
	return str(r["step"]) == "need_roll" and str(r["kind"]) in MOVEMENT_KINDS


static func human_charge(main, attacker: GameUnit, target: GameUnit, auto := false, picked: Variant = null) -> bool:
	if cast_pending(main, attacker):
		return true   # refused, not a free roll
	if not applies(main): return false
	if attack_pending(main): return true
	if refuses_re_run(main, attacker, "charge"): return true   # a re-opened activation is not a new one: one charge
	if refuses_statlineless(main, attacker, target) or (not auto and main.core_door_refused(attacker)): return true
	main._ensure_solo_controller()
	var core: Object = (main.solo_controller as SoloController)._core_node_ready() if main.solo_controller != null else null
	if core == null: return false
	var s: Dictionary = _sessions.get(attacker.unit_id, {})
	if TableWatch.stops_attack(main, attacker, target, auto): return true
	var tu: GameUnit = main._solo_combat_unit(target)
	var recapture := auto or s.is_empty() or cast_this_activation(attacker) or int(attacker.unit_properties.get("reanimated_round", -1)) == int(main.opr_army_manager.current_round)
	var before := {}
	if not auto:
		_charging = attacker
		before = await _walk_charge(main, attacker, target, s, picked)
		_charging = null
		if not s.is_empty() and not is_same(_sessions.get(attacker.unit_id), s): return true
		if before.has("reason"):
			main._log_rule_event(BattleLog.Category.MOVEMENT, str(before.reason))
			main._show_toast(str(before.reason))
			return true
	var tested := ground_tested(attacker)
	# A board captured below reads the test as paid, so it is rolled first; else only for a charge the core takes: a refused one costs none.
	if not auto and not s.is_empty() and (recapture or _charge_tests_way(main, core, attacker, target, s)) and not await ground_test(main, attacker):
		return true
	if not tested and ground_tested(attacker): before = {}   # Dice committed the walk.
	var t := _charge_tape(main, attacker, target, s, auto)
	var h := int(s.get("handle", 0))
	var temp_h := 0
	if not auto:
		main.solo_controller.last_move_paths = []   # a drag is no move the computer or an Auto button walked before it
	if recapture:
		var pre_w := 0
		if h != 0:
			var units: Dictionary = (core.plain_of(h) as Dictionary).get("units", {})
			for u in [tu] + tu.get_attached_heroes():
				for w in (units.get((u as GameUnit).unit_id, {}) as Dictionary).get("wounds", []): pre_w += int(w)
		temp_h = capture(main, true, attacker)
		if temp_h == 0:
			_return_walk(main, attacker, s, before)
			return false
		h = temp_h
		# The table paid the start and the Dangerous test; no table runs a player's pre-attack beats (one-core-beats DOOR-2b), so
		# the core resolves them with the charge (a Spotter's 4+, Mend, ...): paid beats here skipped them without a word. But those that a
		# stopped attack has rolled are on this board already.
		var rolled: bool = (s.get("stands", {}).get("given", []) as Array).any(func(e: Array) -> bool: return e[1] is Array and e[0][0] not in MOVEMENT_KINDS)
		var paid := {"start": true, "dangerous": true, "beats": rolled, "pre_melee": [0, maxi(0, pre_w - main._solo_unit_wounds_now(tu))]}
		_merge_paid(t, paid.merged(wounds_start(main, attacker)))
	elif ground_tested(attacker):
		_merge_paid(t, wounds_start(main, attacker))   # its wounds count in the melee's result
	await TeleportLanding.offer(main, attacker, t, {} if auto else s, target)
	if auto: t.append({"t": "choice", "id": "post_melee:%s" % attacker.unit_id, "option": "auto"})
	elif s.has("pick_line"): main._log_rule_event(BattleLog.Category.MOVEMENT, str(s["pick_line"]))
	s.erase("pick_line")
	main._solo_stage_begin("%s charges %s" % [attacker.get_name(), target.get_name()])
	_skip_post_melee = attacker.unit_id if auto else ""
	var show := {"cur": "Charge", "att": attacker, "def": tu}
	_charging = attacker
	var record := AttackRecord.next()
	var r: Dictionary = await drive(main, h, attacker, t, false, func(_k: String, _i: int) -> void: note_commit(main, attacker, "charge"), false,
		func(ev: String, a: Dictionary, faces: Array) -> void: await _melee_beat(main, t, show, ev, a, faces), {},
		func(line: Dictionary) -> void: await _melee_line(main, show, line))
	AttackRecord.end(main, record)
	if str(r["step"]) == "cancelled":
		if temp_h != 0: core.release(temp_h)
		if r.get("walk_back", false): _return_walk(main, attacker, s, before)   # a die on the way has committed the walk
		if _charging == attacker:
			_charging = null
			_skip_post_melee = ""
		return true
	_charging = null
	_skip_post_melee = ""
	main._solo_stage_end()
	if temp_h != 0: core.release(temp_h)
	if str(r["step"]) != "done": _return_walk(main, attacker, s, before)
	if str(r["step"]) == "done":
		human_charges += 1
		last_target = target
		_note_resolved(main, attacker)
		(_sessions.get(attacker.unit_id, {}) as Dictionary)["fought"] = true
	elif str(r["step"]) == "refused" and int(r["index"]) < t.size():
		main._log_rule_event(BattleLog.Category.MOVEMENT, str(r["reason"]))
		main._show_toast(str(r["reason"]))
	else:
		_say_core_stopped(main, attacker, "charge", r, [target])
	return true


## OD-B1 for a player's charge the core did not take (the switch is off, or the core gave no board): no table melee. One
## battle-log line, counted under `human_charge_held` with the reason; the caller leaves the activation open.
static func hold_human_charge(main, unit: GameUnit, target: GameUnit) -> void:
	var reason := "the rules core is switched off" if not applies(main) else "the rules core gave no board"
	note_legacy(main, "human_charge_held", unit, [target], reason)
	HandWounds.ask(main, target)
	main._log_rule_event(BattleLog.Category.COMBAT, "%s: resolve this melee by hand (%s)" % [unit.get_name(), reason])


## one-core-beats/human-door: the combat units (a joined hero's beat belongs to its host) whose activation the core resolved
## this round, unit_id -> round: its End or its shot answered `done`, so the core already ran the unit's pre-attack beats.
## Round-keyed like main's `_solo_replied_ids`: the radial marker is a toggle, an un-mark and re-mark keeps the mark.
static var _resolved: Dictionary = {}
## One-core-beats 2.3: the GameUnit object each `_resolved` mark was written for (unit_id -> instance id). A re-opened
## activation is the same object's; a unit built anew under an old id (a reloaded or rebuilt table) is not re-opened.
static var _resolved_unit: Dictionary = {}


## Notes that the core resolved `gu`'s activation (the round mark, and its open session: unit_activated reads that one
## after a round end inside the activation door already advanced the round).
## `answer`: the core's, where a Morale Test of `gu` in it counts for the whole activation (`_note_morale`).
static func _note_resolved(main, gu: GameUnit, answer := {}) -> void:
	var host: GameUnit = main._solo_combat_unit(gu)
	_resolved[host.unit_id] = int(main.opr_army_manager.current_round)
	_resolved_unit[host.unit_id] = host.get_instance_id()
	if _sessions.has(gu.unit_id):
		(_sessions[gu.unit_id] as Dictionary)["resolved"] = true
		_note_morale(main, gu, answer, _sessions[gu.unit_id])


## A rule bought `gu` one more whole activation this round (Second Wind): the marks its earlier one left - resolved by the
## core, shot, answered by the computer - do not count against it. An un-mark by hand keeps them.
static func forget_activation(main, gu: GameUnit) -> void:
	_resolved.erase(gu.unit_id)
	_resolved_unit.erase(gu.unit_id)
	main._solo_replied_ids.erase(gu.unit_id)
	for u in [gu] + gu.get_attached_heroes():
		for mark in ["shot_round", "fought_round", "activation_started_round", "reanimated_round", "bounding_roll", "start_landing"]:
			u.unit_properties.erase(mark)   # that a model moved stays: the rules that ask for it speak of the round
		_JOURNAL.clear_dangerous(main, u)
		main.move_trails.ledger.close_moves(u.unit_id)   # the first activation's moves are no part of the new one


## Last committed activation by instance id. See _commit_note for the fields.
## The hand-over that follows may end the round and close the session, so `unit_activated` reads this note, not the marks.
static var _committed: Dictionary = {}


static func note_committed(gu: GameUnit, main) -> void:
	_committed[gu.get_instance_id()] = _commit_note(main, gu)


## [round, resolved by core, spell kept for the next move, move that used the speed band (-1 if none)].
static func _commit_note(main, gu: GameUnit) -> Array:
	var s: Dictionary = _sessions.get(gu.unit_id, {}) if gu != null else {}
	return [int(main.opr_army_manager.current_round), resolved_by_core(main, gu), str(s.get("late_speed", "")), int(s.get("speed_move", -1))]


## The note of the activation `gu` just ended, read once. Without one (nothing was committed) it is judged as it stands.
static func take_committed(main, gu: GameUnit) -> Array:
	var note: Variant = _committed.get(gu.get_instance_id()) if gu != null else null
	if note == null:
		return _commit_note(main, gu)
	_committed.erase(gu.get_instance_id())
	return note


## Whether the core resolved `gu`'s activation (see `_resolved`): the table must not run the beats the core ran.
static func resolved_by_core(main, gu: GameUnit) -> bool:
	if gu == null or main.opr_army_manager == null:
		return false
	var host: GameUnit = main._solo_combat_unit(gu)
	for id in [gu.unit_id, host.unit_id]:
		if _sessions.has(id) and bool((_sessions[id] as Dictionary).get("resolved", false)):
			return true
	var r: Variant = _resolved.get(host.unit_id)
	return r != null and int(r) == int(main.opr_army_manager.current_round)


## Whether `gu`'s open session re-opened an activation the core already resolved this round (an un-mark, then a re-mark).
static func _resolved_before(main, gu: GameUnit) -> bool:
	var was: Variant = (_sessions.get(gu.unit_id, {}) as Dictionary).get("resolved_before")
	return was != null and int(was) == int(main.opr_army_manager.current_round)


## One-core-beats 2.3: the shot door refuses a re-opened activation (an un-mark, then a re-mark) the core already
## resolved this round: a unit activates once per round, and the re-opened shot would run its Start beats (Mend) again.
## One battle-log line and a toast say why; the End of the re-opened activation still closes it (`end`).
static func refuses_re_run(main, gu: GameUnit, what: String) -> bool:
	if gu == null or main.opr_army_manager == null or not _resolved_before(main, gu):
		return false
	var line := "%s already activated this round (one activation per round): the %s is refused" % [gu.get_name(), what]
	main._log_rule_event(BattleLog.Category.GENERAL, line)
	main._show_toast(line)
	return true


## GF / AoF / GFF / AoFS Core Rules v3.6.1, Dangerous Terrain: the test is due as the models cross the ground (or activate in
## it), so it comes before a spell or a shot that follows the move. Rolls what `unit`'s open activation owes so far, once: its
## board takes the wounds, the later shot, charge or End reads the test as paid. False = stop: nobody is left (one line, the
## activation ends here), the activation is gone or the test still rolls. True = go on; whether a joined hero still stands is the caller's question.
static func ground_test(main, unit: GameUnit) -> bool:
	var s: Dictionary = _sessions.get(unit.unit_id, {})
	if s.is_empty() or ground_tested(unit):
		return true
	if s.has("ground_rolling"):
		return false   # its dice still roll: the door that asked first goes on
	s["ground_rolling"] = true
	var were := unit.get_alive_models_with_attached()
	var before := [SoloController.combined_alive(unit), main._solo_unit_wounds_now(unit)]
	var owes := _owe_morale(main, unit)
	var r := await run_dangerous(main, unit, 0, {"from_terrain": true, "session": s, "walked": (_cast_placed(main, unit, s) + [{}])[0]})
	s.erase("ground_rolling")
	if not is_same(s, _sessions.get(unit.unit_id)):
		return false
	if int(r.get("rolled", 0)) == 0:
		main._sync_unit_property(owes, "morale_owed", null)
		return true
	table_paid_dangerous(unit)
	s["ground_before"] = before
	if SoloController.combined_alive(unit) == 0:
		main._log_rule_event(BattleLog.Category.COMBAT, "%s is lost to Dangerous terrain: no spell, no attack, its activation ends" % unit.get_name())
		set_cast_pending(unit, false)
		await main.radial_menu_controller.card_end_activation(unit)
		return false
	if _defer_dangerous_morale() and main.opr_army_manager != null:
		_JOURNAL.note_dangerous_pending(main, unit, int(main.opr_army_manager.current_round), before, true)
	_prune_cast_losses(main, unit, s, [{"unit": unit.unit_id,
		"removed": range(were.size()).filter(func(i: int) -> bool: return not (were[i] as ModelInstance).is_alive)}])
	return true


## Whether the Dangerous test of `gu`'s open activation is rolled (its session's `paid` entry).
static func ground_tested(gu: GameUnit) -> bool:
	return (_sessions.get(gu.unit_id, {}).get("transcript", []) as Array).any(func(e: Dictionary) -> bool: return bool(e.get("dangerous", false)))


## Core Rules v3.6.1, Morale: the wounds of a test rolled before the cast count at the activation's end (never after a melee).
static func _ground_morale(main, gu: GameUnit) -> void:
	await _test_ground_morale(main, gu)
	main._sync_unit_property(gu, "morale_owed", null)


static func _test_ground_morale(main, gu: GameUnit) -> void:
	var s: Dictionary = _sessions.get(gu.unit_id, {})
	if not _defer_dangerous_morale():
		var was: Array = s.get("ground_before", [])
		if not was.is_empty() and not SoloController.unit_gone(gu):
			s["ground_rolling"] = true   # a second End waits for the dice
			_note_morale(main, gu, await run_wound_morale(main, gu, was[0], was[1]), s)
			s.erase("ground_rolling")
		return
	if s.is_empty():
		return
	if s.has("fought") or s.has("morale_taken"):
		_JOURNAL.clear_dangerous_pending(main, gu)
		return
	var was: Array = s.get("ground_before", s.get("late_before", []))
	if was.is_empty() or SoloController.unit_gone(gu):
		_JOURNAL.clear_dangerous_pending(main, gu)
		return
	s["ground_rolling"] = true   # a second End waits for the dice
	var answer: Dictionary = await run_wound_morale(main, gu, was[0], was[1])
	if is_same(s, _sessions.get(gu.unit_id)):
		_note_morale(main, gu, answer, s)
		_JOURNAL.clear_dangerous_pending(main, gu)
	s.erase("ground_rolling")


## Core Rules v3.6.1, Morale: one test at the end of an activation. Notes that `gu` has taken it in the core's `answer`: the wounds
## of a later move (`late_ground_test`) ask for no second one.
static func _note_morale(main, gu: GameUnit, answer: Dictionary, notes: Dictionary) -> void:
	var side := _side_of(main, int(gu.unit_properties.get("player_id", 0)))
	if (answer.get("lines", []) as Array).any(func(l: Dictionary) -> bool: return str(l["rule"]) == "morale" and int(l["side"]) == side):
		notes["morale_taken"] = true
		if _defer_dangerous_morale() and main != null and main.opr_army_manager != null \
				and _sessions.has(gu.unit_id) and is_same(notes, _sessions[gu.unit_id]):
			_JOURNAL.note_dangerous_taken(main, gu, int(main.opr_army_manager.current_round))


## The End of an activation whose last move is open or already resolved: the old epoch rolls morale before the move, 244 after.
static func _end_last_move(main, gu: GameUnit, morale_first := false) -> bool:
	if _defer_dangerous_morale():
		if _open_last_move(main, gu):
			return true
		await _ground_morale(main, gu)
		return false
	if morale_first:
		await _ground_morale(main, gu)
	return _open_last_move(main, gu)


## Step 69: the units whose End is running through the core (unit_id -> true).
static var _ending: Dictionary = {}


## Step 69 (D3 yes): the card's End of a core unit's activation goes through the core first, so a move that ends without a
## shot tests Dangerous terrain along its walked path too (steps 59-61). The declared intent has no target (the core turns it
## into Hold when nothing moved); the session's transcript is not touched. False = not taken, the door ends the activation:
## not a core unit, no session, a shot already went through the core (its run held the move's tests), or no declaration
## (declared_mode reported it); also `done`, whose throws have landed. A missed charge keeps the allowance used to drag.
## Its action is a Rush if the unit moved. True = the activation stays open: the core refused (the reason is logged and
## toasted, the player sees why), or answered otherwise (a defect, reported), or this End is already running (a second press
## while the dice roll).
static func end(main, gu: GameUnit, on_throw: Callable = Callable()) -> bool:
	if attack_pending(main):
		return true
	if gu != null and _sessions.has(gu.unit_id) and (_sessions[gu.unit_id] as Dictionary).has("fall_replace"):
		if fall_lock(main, gu):
			return true
		if _defer_dangerous_morale():
			return await _end_last_move(main, gu)
		return false
	if last_move_open(gu):   # its joined Hero has no End of its own
		return await _close_last_move(main, gu) if _sessions.has(gu.unit_id) else last_move_only(main, gu)
	if not is_core_unit(main, gu) or not _sessions.has(gu.unit_id) or SoloController.combined_alive(gu) == 0:
		return false
	if last_target != null or table_struck(gu):
		return await _end_last_move(main, gu)
	if _ending.has(gu.unit_id):
		return true
	if _resolved_before(main, gu):
		return await _end_last_move(main, gu)   # one-core-beats 2.3: not run again; a Dash not yet taken this round still opens
	var mode := declared_mode(main, gu)
	var missed_charge := mode == AiDecision.Action.CHARGE
	if missed_charge:
		mode = AiDecision.Action.RUSH
	if mode == 0:
		return await _end_aside(main, gu)
	if _defer_dangerous_morale() and not await ground_test(main, gu):
		return true   # nobody is left, or another door waits for its dice
	TableWatch.follow(main, gu)   # an End is never held up: a walk that no longer fits ends as it was judged
	var t := _tape(main, gu, _sessions[gu.unit_id])
	if missed_charge:
		var placed := t.filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed")
		t.append({"t": "missed_charge", "reach_at": "" if placed.is_empty() else str(placed[-1].get("reach_at", ""))})
	t.append({"t": "intent", "kind": mode, "shoot": "", "no_step": true})
	_ending[gu.unit_id] = true
	await TeleportLanding.offer(main, gu, t)
	var r: Dictionary = await drive(main, int(_sessions[gu.unit_id]["handle"]), gu, t, false, on_throw)
	_ending.erase(gu.unit_id)
	if str(r["step"]) == "done":
		_note_resolved(main, gu, r)
		if bool(r.get("volley_fired", false)):   # a strike while it moved is a shot: a step after shooting is offered
			main._sync_unit_property(gu, "shot_round", main.opr_army_manager.current_round)
		if not _defer_dangerous_morale():
			await _ground_morale(main, gu)
			return (_sessions.has(gu.unit_id) and (_sessions[gu.unit_id] as Dictionary).has("fall_replace") and fall_lock(main, gu)) or _open_last_move(main, gu)
		if _sessions.has(gu.unit_id) and (_sessions[gu.unit_id] as Dictionary).has("fall_replace") and fall_lock(main, gu):
			return true
		if _open_last_move(main, gu):
			return true
		await _ground_morale(main, gu)
		return false
	if str(r["step"]) == "refused" and int(r["index"]) < t.size():
		main._log_rule_event(BattleLog.Category.MOVEMENT, str(r["reason"]))
		main._show_toast(str(r["reason"]))
	elif str(r["step"]) != "cancelled":
		_say_core_stopped(main, gu, "End", r)
	return true


## The core stopped inside an action it had taken (a defect, its dice may lie on the table): the player reads it, not only the error log.
static func _say_core_stopped(main, unit: GameUnit, what: String, r: Dictionary, targets: Array = []) -> void:
	for t in targets:
		HandWounds.ask(main, t)
	push_error("%s of %s: the core answered %s" % [what, unit.get_name(), r])
	var line := "%s: resolve this %s by hand (the rules core stopped: %s)" % [unit.get_name(), what, str(r.get("reason", r["step"]))]
	main._log_rule_event(BattleLog.Category.COMBAT, line)
	main._show_toast(line)


## An End the core does not run: the Dangerous test the move owes, the declined Instinctive attack, the Dash. Answers as `end`.
static func _end_aside(main, gu: GameUnit) -> bool:
	if not await ground_test(main, gu):
		return true   # it ended the activation itself, or another door waits for its dice
	var dec := str(instinctive_check(main.solo_controller, gu, AiDecision.Action.HOLD).get("declined", ""))
	if not dec.is_empty():
		main._log_rule_event(BattleLog.Category.COMBAT, dec)
	return await _end_last_move(main, gu, true)


## The last move of a player's activation while it is open ({} = none): the step after a shot, or a Dash. {rule, in, step, from,
## was, mark}: the rule, its inches, whether it is the step, where each model stood (network id -> XZ), the step's round mark and
## the ledger's length then.
## A joined Hero shares the move of its unit.
static func _last_move(gu: GameUnit) -> Dictionary:
	var host: GameUnit = gu.get_attached_to() if gu != null and gu.is_attached() else gu
	return (_sessions.get(host.unit_id, {}) as Dictionary).get("last_move", {}) if host != null else {}


static func open_last_move(gu: GameUnit) -> Dictionary:
	return _last_move(gu)


## True while `gu` has all but its last move behind it: its activation is still open, the drag has that move's own inches and
## the next End closes it.
static func last_move_open(gu: GameUnit) -> bool:
	return not _last_move(gu).is_empty()


## Whether `gu` has only its last move left: then no attack, spell or feat may start (true, with one line and a toast). Also a
## started unit whose attack has landed while no last move is open: its player lost the table between the first wound and End and
## came back. Its End offers the move again. A second activation (Second Wind) has forgotten the attack of the first.
static func last_move_only(main, gu: GameUnit) -> bool:
	var host: GameUnit = main._solo_combat_unit(gu)
	var struck: bool = host != null and session_open(host.unit_id) and main.opr_army_manager != null \
		and attack_landed(host, int(main.opr_army_manager.current_round))
	if not last_move_open(gu) and not struck:
		return false
	var line := "%s has only its %s move left: drag it, or press End" % [gu.get_name(), _last_move(gu)["rule"]] if last_move_open(gu) \
		else "%s has already %s this round: press End" % [gu.get_name(), "attacked" if cut_fight(main, host) else "shot"]
	main._log_rule_event(BattleLog.Category.MOVEMENT, line)
	main._show_toast(line)
	return true


## An attack of `gu` rolled by hand: the core does not know who fired. Where each member has a step of his own, the table trusts the hand:
## everybody who stands and carries a ranged weapon has fired. `why` opens the line of the log.
static func note_hand_shot(main, gu: GameUnit, why := "Rolled by hand") -> void:
	if gu.get_attached_heroes().is_empty() or not bool(main.hit_and_run_proposal(gu, STOOD_IN).get("each", false)):
		return
	var fired := ([gu] + gu.get_attached_heroes()).filter(func(member: GameUnit) -> bool:
		return member.get_alive_count() > 0 and member.source_data is OPRApiClient.OPRUnit \
			and AiArchetype.max_range_inches((member.source_data as OPRApiClient.OPRUnit).weapons) > 0)
	for member: GameUnit in fired:
		main._sync_unit_property(member, "fired_round", main.opr_army_manager.current_round)
	main._log_rule_event(BattleLog.Category.COMBAT, "%s: the table counts it as a shot of everybody who carries a ranged weapon (%s)" \
		% [why, ", ".join(fired.map(func(member: GameUnit) -> String: return member.get_name()))])


## Whether an attack of `gu` in this round has had an effect: it is made, also when the link broke before it was over.
static func attack_landed(gu: GameUnit, round_no: int) -> bool:
	return round_no in [int(gu.unit_properties.get("shot_round", -1)), int(gu.unit_properties.get("fought_round", -1))]


## Whether the melee of `gu`'s activation was cut by a lost connection after its first wound: End is all that is left.
static func cut_fight(main, gu: GameUnit) -> bool:
	return _sessions.has(gu.unit_id) and _charging != gu and not (_sessions[gu.unit_id] as Dictionary).has("fought") \
		and int(gu.unit_properties.get("fought_round", -1)) == int(main.opr_army_manager.current_round)


## Opens the last move, if a rule gives one: the step after a shot first, then Dash. True = open: the player drags and presses
## End again.
static func _open_last_move(main, gu: GameUnit) -> bool:
	if gu == null or SoloController.unit_gone(gu) or not _sessions.has(gu.unit_id) or main.opr_army_manager == null:
		return false
	return _open_step(main, gu) or _open_dash(main, gu)


## The step after a shot (Hit & Run, Hit & Run Shooter, Harassing, Guerrilla, printed or lent; GF / AoF army books v3.6.1). The
## core says whether the whole unit has it, how far it goes and whether this round's use is still there. An End without a step
## declined it: a unit that is un-marked and marked again by hand gets no late one.
static func _open_step(main, gu: GameUnit) -> bool:
	if int(gu.unit_properties.get("shot_round", -1)) != int(main.opr_army_manager.current_round) or _resolved_before(main, gu):
		return false
	var a: Dictionary = main.hit_and_run_proposal(gu, STOOD_IN)
	if bool(a.get("each", false)):
		return _open_own_steps(main, gu)
	if not str(a.get("note", "")).is_empty():   # UX-19: only some models carry the rule
		main._log_rule_event(BattleLog.Category.MOVEMENT, str(a["note"]))
	if str(a.get("rule", "")).is_empty():
		return false
	_begin_last_move(main, gu, float(a["move_in"]), str(a["rule"]), "%s: %s may step after its shot" % [a["rule"], gu.get_name()], true)
	return true


## The step where squad and Heroes have one each: the core is asked for everybody who stands. Its answers stay with the last move: who may
## go, by which rule and how far (`move_in`, 0 = not at all, `log` says why).
static func _open_own_steps(main, gu: GameUnit) -> bool:
	var own := {}
	var said := []
	var rules := []
	if not ([gu] + gu.get_attached_heroes()).any(func(m: GameUnit) -> bool: return int(m.unit_properties.get("fired_round", -1)) == int(main.opr_army_manager.current_round)):
		note_hand_shot(main, gu, "The shot was cut off")   # a table left between the first wound and the End
	for member: GameUnit in [gu] + gu.get_attached_heroes():
		var a: Dictionary = main.hit_and_run_proposal(member, STOOD_IN) if member.get_alive_count() > 0 \
				else {"move_in": 0.0, "log": "%s had fallen when the step began - it has none" % member.get_name()}
		a["was"] = int(member.unit_properties.get("hit_and_run_round", -1))
		own[member] = a
		if not str(a.get("note", "")).is_empty():
			main._log_rule_event(BattleLog.Category.MOVEMENT, str(a["note"]))
		if not str(a.get("rule", "")).is_empty():
			said.append("%s: %s may step up to %.0f\"" % [a["rule"], member.get_name(), a["move_in"]])
			if not a["rule"] in rules:
				rules.append(a["rule"])
	if said.is_empty():
		return false
	var far: float = own.values().map(func(a: Dictionary) -> float: return float(a.get("move_in", 0.0))).max()
	_begin_last_move(main, gu, far, " / ".join(rules), "; ".join(said) + " after its shot", true, own)
	return true


## A model this near its start did not move (inches; the core's DROP_FLOOR_IN).
const STOOD_IN := 0.1


## Is `at` no more than that from `start`, over the table? (metres; our slack: exactly 0.1 inch reads as 0.10000005 here)
static func stands_at(at: Vector3, start: Vector3) -> bool:
	return Vector2(at.x - start.x, at.z - start.z).length() * METERS_TO_INCHES <= STOOD_IN + 0.001


static func _begin_last_move(main, gu: GameUnit, inches: float, rule: String, what: String, step := false, own := {}) -> void:
	if main.undo_manager != null:
		main.undo_manager.expire_move_takebacks()   # the move before the shot stands; from here Ctrl+Z takes back this one
	var from := {}
	var back: Dictionary = at_rest(main.solo_controller, _step_start.bind(main, gu))
	for id: int in back["rows"]:
		from[id] = Vector2(back["rows"][id][0].x, back["rows"][id][0].z)
	_sessions[gu.unit_id]["last_move"] = {"rule": rule, "in": inches, "step": step, "own": own, "from": from, "back": back if step else {}, "was": int(gu.unit_properties.get("hit_and_run_round", -1)),
		"mark": main.move_trails.ledger.entries.size() if main.move_trails != null else 0}
	_sessions[gu.unit_id]["dice"] = true
	var msg := "%s — drag%s, then press End" % [what, " up to %.0f\"" % inches if own.is_empty() else ""]
	main._log_rule_event(BattleLog.Category.MOVEMENT, msg)
	if step:
		_tell_start(main, gu)   # before the first drag: a held figure shows at the other tables ahead of its drop
	load("res://scripts/hud/block_choice.gd").new(gu, null, false, inches if own.is_empty() else 0.0, false, what + ".",
		"After shooting" if step else "Dash").ask_last_move(main, _last_move(gu))


## A block for its way back: the tray, its centre and facing, and the middle of its front edge. Ranks that fall later leave the front there.
static func _tray_row(t: RegimentTray) -> Array:
	return [t, t.global_position, t.rotation.y, t.core_pose().get("anchor", t.global_position)]


## Where the step of `gu` begins, in the words of `_start_of`: who comes back after a lost connection starts it again from there.
static func _step_start(main, gu: GameUnit) -> Dictionary:
	var units: Array = [gu] + gu.get_attached_heroes()
	var marks := func(key: String) -> Dictionary:
		var was := {}
		for u: GameUnit in units:
			was[u.unit_id] = u.unit_properties.get(key)
		return was
	var rows := {}
	var models := gu.get_alive_models_with_attached()
	for m: ModelInstance in models:
		rows[int(m.node.get_meta("network_id", 0))] = [m.node.global_position, m.node.rotation.y]
	for t: RegimentTray in RegimentTray.trays_of(models):
		rows[int(t.get_meta("network_id", 0))] = _tray_row(t).slice(1)
	var drops: Array = []
	for u: GameUnit in units if main.move_trails != null else []:
		drops.append_array(main.move_trails.ledger.entries_for_unit(u.unit_id).map(func(e: Dictionary) -> int: return int(e.get("drop_id", -1))))
	return {"rows": rows, "moved_before": marks.call("moved_round"), "act_moved_before": marks.call("act_moved_round"),
		"stepped_before": marks.call("hit_and_run_round"), "older_drops": drops}


## The End of the last move. A step after a shot is the round's one use only if a model moved, however often it was dragged
## or taken back before: then the core books it with all its inches and a lent rule is used up with it, else the mark of the
## first drop goes. A Dash may follow the step.
static func _close_last_move(main, gu: GameUnit) -> bool:
	var last := _last_move(gu)
	var movers := _movers(main, gu)
	var s: Dictionary = _sessions[gu.unit_id]
	var way := _last_way(main, gu)
	s.erase("last_move")
	if last["step"]:
		var stepped := false
		for unit: GameUnit in movers:
			var m: Dictionary = movers[unit]
			var marked := int(unit.unit_properties.get("hit_and_run_round", -1))
			unit.unit_properties["hit_and_run_round"] = m["was"]   # the core rules on the step as if its first drop were still to come
			var a: Dictionary = {} if m["walked"] <= STOOD_IN or m["move_in"] == 0.0 else main.hit_and_run_proposal(unit, minf(m["walked"], m["move_in"])) \
					if unit.get_alive_count() > 0 else {"hit_and_run_round": marked, "log": "%s: %s stepped after shooting and fell" % [m["rule"], unit.get_name()]}
			unit.unit_properties["hit_and_run_round"] = marked
			main._sync_unit_property(unit, "hit_and_run_round", int(a.get("hit_and_run_round", m["was"])))
			if not a.is_empty():
				stepped = true
				main._log_rule_event(BattleLog.Category.MOVEMENT, str(a["log"]))
		if stepped:
			main._solo_spend_once_kind(gu, ["offered"])
		_tell_start(main, gu)   # booked: a connection lost while the dice below are out does not take it back any more
	s["ground_rolling"] = true   # a second End waits for the dice, those of the Morale Test too
	await late_ground_test(main, gu, s, 0, {"from_terrain": true, "stepped": way})
	if is_same(s, _sessions.get(gu.unit_id)) and not SoloController.unit_gone(gu) and not (last["step"] and _open_dash(main, gu)):
		if _defer_dangerous_morale():
			if not s.has("fought"):   # Core Rules v3.6.1, Morale: never after a melee
				await _ground_morale(main, gu)
		elif s.has("late_before") and not s.has("fought"):
			await run_wound_morale(main, gu, s["late_before"][0], s["late_before"][1])
	s.erase("ground_rolling")
	return not is_same(s, _sessions.get(gu.unit_id)) or last_move_open(gu)   # a load, a new round: this End closes nothing there


## The Dangerous terrain test of a move after the activation's own one (a step after an attack, Dash). `notes` keeps what the unit
## had before the first wounds of such a test, for the morale test at the end of the activation.
static func late_ground_test(main, gu: GameUnit, notes: Dictionary, dice: int, opts := {}) -> void:
	var had := [SoloController.combined_alive(gu), main._solo_unit_wounds_now(gu)]
	var r := await run_dangerous(main, gu, dice, opts)
	if int(r.get("wounds_landed", 0)) > 0 and not notes.has("late_before") and not notes.has("morale_taken") \
			and not notes.has("fought"):
		notes["late_before"] = had
		if _defer_dangerous_morale() and main.opr_army_manager != null and _sessions.has(gu.unit_id) \
				and is_same(notes, _sessions[gu.unit_id]):
			var before: Array = notes.get("ground_before", had)
			_JOURNAL.note_dangerous_pending(main, gu, int(main.opr_army_manager.current_round), before, notes.has("ground_before"))


## The `placed` input of `gu`'s open last move for its Dangerous terrain test: where each model stood before it and its path, none
## for a model that stayed.
static func _last_way(main, gu: GameUnit) -> Dictionary:
	var last := _last_move(gu)
	var entries: Array = main.move_trails.ledger.entries.slice(int(last["mark"])) if main.move_trails != null else []
	var at := []
	var trails := []
	for m: ModelInstance in gu.get_alive_models_with_attached():
		var id := int(m.node.get_meta("network_id", 0))
		var to := Vector2(m.node.global_position.x, m.node.global_position.z)
		var from: Vector2 = last["from"].get(id, to)
		var path := _unbroken(entries.filter(func(e: Dictionary) -> bool: return int(e["model"]) == id).map(
			func(e: Dictionary) -> PackedVector2Array: return e["points"]), from, to)
		at.append(Vector3(from.x, m.node.global_position.y, from.y))
		trails.append(path if not path.is_empty() or from.distance_to(to) <= STOOD_IN / METERS_TO_INCHES else PackedVector2Array([from, to]))
	return {"t": "placed", "positions": at, "trails": trails}


## End-of-activation Dash for a human unit (`EPOCH_198_GRANT_SCOPE` 198), once per round.
static func _open_dash(main, gu: GameUnit) -> bool:
	var round_no := int(main.opr_army_manager.current_round)
	var s: Dictionary = _sessions[gu.unit_id]
	var rng: RandomNumberGenerator = main.solo_controller._rng if main.solo_controller != null else RandomNumberGenerator.new()
	var d := {} if int(gu.unit_properties.get("dash_round", -1)) == round_no else dash_roll(gu, rng, gu.is_shaken or bool(s.get("started_shaken", false)))
	if d.is_empty():
		return false
	main._sync_unit_property(gu, "dash_round", round_no)
	_begin_last_move(main, gu, float(d["inches"]), str(d["rule"]), "%s: %s rolled %.0f\"" % [d["rule"], rules_holder(gu).get_name(), d["inches"]])
	return true


## Plan step 27c-2a (D-27c Q2): while a model of `gu` that fell stands more than 1 in from the others, End is locked with one
## line (true); once it does not, the state lifts and End ends the activation (false). The core's step is over - its jump was
## rolled once, in the End or the shot that made the model fall: nothing here drives it again.
static func fall_lock(main, gu: GameUnit) -> bool:
	var fell: ModelInstance = _sessions[gu.unit_id]["fall_replace"]
	if fall_replace_needed(main, gu, fell):
		var line := "Place the other models within 1 in of %s's model that fell" % gu.get_name()
		main._log_rule_event(BattleLog.Category.MOVEMENT, line)
		main._show_toast(line)
		return true
	(_sessions[gu.unit_id] as Dictionary).erase("fall_replace")
	return false   # the End goes on: the activation's close_session takes the ring off


## Plan step 27c-2b (D-27c Q1): the 1 in ring round the model that fell, drawn as the picked-target ring (solid, no pulse:
## its edge is the measure) sized to the model's base + 1 in; the owner drags the others into it, no modal.
static func _fall_ring(main, fell: ModelInstance) -> MeshInstance3D:
	var ring: MeshInstance3D = main._solo_spawn_picked_ring(fell.node.global_position)
	var r := SoloController.model_base_radius_m(fell) + 0.0254
	(ring.mesh as TorusMesh).inner_radius = r - 0.003
	(ring.mesh as TorusMesh).outer_radius = r + 0.003
	return ring


static func _free_fall_ring(s: Dictionary) -> void:
	var ring: Variant = s.get("fall_ring")
	if is_instance_valid(ring) and ring is Node:   # validity first: `is` on a freed instance raises
		(ring as Node).queue_free()
	s.erase("fall_ring")


## Plan step 27c-3 (D-27c Q2/Q3): the core's 1 in placer ("Place for me", ruling D14) for `gu` round its model `fell`, on the
## board as it stands: the positions land as a move (broadcast, as a push's) and the core's line is logged. False when the
## core had no answer; a placement nobody needed moves nothing and says nothing.
static func regroup(main, gu: GameUnit, fell: ModelInstance) -> bool:
	var alive := gu.get_alive_models()
	var slot := alive.find(fell)
	var h := capture(main) if slot >= 0 else 0
	if h == 0:
		return false
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	var r: Dictionary = core.regroup_around(h, gu.unit_id, slot)
	core.release(h)
	if not bool(r.get("ok", false)):
		push_error("regroup: the core refused %s: %s" % [gu.get_name(), r.get("reason", "")])
		return false
	main.solo_controller._apply_model_positions(alive, r["positions"])
	if not str(r["line"]).is_empty():
		main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: %s" % [gu.get_name(), r["line"]], main._solo_is_ai_unit(gu))
	return true


## The dice of the Dangerous terrain test the last `hit_and_run` owes.
static var step_dice := 0


## T19 — the core's own post-attack Hit & Run step for `gu` on the board as it stands: the family / matching-half gate, the
## UX-19 mixed refusal, the once-per-round stamp and the move are the core's (`sim.rs` `tray_hit_and_run`). The step's
## positions land with the table's own writer; the refusal line goes to `SoloController.last_hit_and_run_note`. True = the
## unit stepped. `after_shoot` = the trigger leg (true after a volley, false after melee).
static func hit_and_run(sc: SoloController, gu: GameUnit, after_shoot: bool, attacked := true) -> bool:
	sc.last_hit_and_run_note = ""
	step_dice = 0
	var h := capture_sc(sc)
	if h == 0:
		return false
	var core: Object = sc._core_node_ready()
	var r: Dictionary = core.hit_and_run(h, gu.unit_id, after_shoot, attacked)
	core.release(h)
	if not bool(r.get("ok", false)):
		push_error("hit_and_run: the core refused %s: %s" % [gu.get_name(), r.get("reason", "")])
		return false
	if r.has("refusal"):
		var rule := sc._hit_and_run_pick(gu, after_shoot)
		sc.last_hit_and_run_note = "%s: %s stays put - %s" % [rule if not rule.is_empty() else r["rule"], gu.get_name(), r["refusal"]]
	elif bool(r.get("mixed", false)):
		sc.last_hit_and_run_note = "Hit & Run: %s stays put - not every model in the unit has the rule" % gu.get_name()
	if not bool(r.get("moved", false)):
		return false
	var units: Dictionary = r.get("units", {})
	for key in units:
		var mover: GameUnit = sc.army_manager.game_units.get(str(key))
		if mover == null:
			continue
		var alive := mover.get_alive_models()
		var ps: Array = units[key]
		var models: Array = []
		var to: Array = []
		for i in mini(alive.size(), ps.size()):
			var m: ModelInstance = alive[i]
			if m.node != null and is_instance_valid(m.node):
				models.append(m)
				to.append(ps[i])
		if not models.is_empty():
			sc._apply_model_positions(models, to, [], r.get("pose", {}) if mover == gu else {})
	var round_no := int(sc._current_round())
	sc._sync_unit_latch(gu, "hit_and_run_round", round_no)
	_land_marks(sc, r["marks"])
	step_dice = int(r.get("dice", 0))
	return true


## End-of-activation Dash step for an AI unit (`NmlCore.dash_step`, `EPOCH_198_GRANT_SCOPE` 198).
static func dash_step(sc: SoloController, gu: GameUnit) -> Dictionary:
	var round_no := int(sc._current_round())
	var core: Object = sc._core_node_ready()
	if gu == null or SoloController.unit_gone(gu) or core == null or not core.has_method("dash_step") \
			or int(gu.unit_properties.get("dash_round", -1)) == round_no:
		return {}
	var h := capture_sc(sc)
	if h == 0:
		return {}
	var r: Dictionary = core.dash_step(h, gu.unit_id, sc._rng.state)
	core.release(h)
	if not bool(r.get("ok", false)):
		return {}
	sc._rng.state = int(r["state"])
	if not bool(r.get("moved", false)):
		return {}
	for key in r.get("units", {}):
		var mover: GameUnit = sc.army_manager.game_units.get(str(key))
		if mover != null:
			var alive := mover.get_alive_models().filter(func(m): return m.node != null and is_instance_valid(m.node))
			var ps: Array = (r["units"][key] as Array).slice(0, alive.size())
			if not ps.is_empty():
				sc._apply_model_positions(alive.slice(0, ps.size()), ps)
	sc._sync_unit_latch(gu, "dash_round", round_no)
	_land_marks(sc, r["marks"])
	return r


## The move marks the core has set for a step or a Dash, per unit: a joined Hero who went along has his own.
static func _land_marks(sc: SoloController, marks: Dictionary) -> void:
	for key: String in marks:
		for mark: String in marks[key]:
			sc._sync_unit_latch(sc.army_manager.game_units.get(key), mark, int(marks[key][mark]))


## The charge close-in (core `mv::close_in`, `NmlCore.charge_close_in`; from AiActRecorder.EPOCH_113_CHARGE_CLOSE_IN): once
## the AI charge has moved and snapped, the core re-places every charging model not yet in base contact from where it stood
## before the charge (the move's own paths, `last_move_paths` path[0]) within the band: into base contact, or as close as
## possible, keeping coherency (GF / AoF 3.6 Charge Moves). The same code lands a self-play charge, so table and core agree.
## Returns the moves to glide ({model, path, radius_m}); [] below the epoch, without a core or start, or when the core refused.
static func charge_close_in(main, charger: GameUnit, target: GameUnit) -> Array:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_113_CHARGE_CLOSE_IN:
		return []
	var sc: SoloController = main.solo_controller
	var start_of := {}
	var limit_of := {}
	for mp in sc.last_move_paths:
		if mp.has("limit"):
			limit_of[mp["model"]] = mp["limit"]
		var path: Array = (mp as Dictionary).get("path", [])
		if not path.is_empty():
			start_of[(mp as Dictionary).get("model")] = path[0]
	var origins := PackedVector3Array()
	var limits := PackedFloat64Array()
	for m in sc._moving_models(charger):
		if limit_of.has(m):
			limits.append(limit_of[m])
		if not start_of.has(m):
			return []
		origins.append(start_of[m])
	var h := capture(main)
	if h == 0:
		return []
	var core: Object = sc._core_node_ready()
	var budget: Variant = sc.last_move_budget_in
	if not limits.is_empty():
		budget = {-1: limits}
	elif not sc.last_move_budget_own.is_empty():
		budget = sc.last_move_budget_own
	var r: Dictionary = core.charge_close_in(h, charger.unit_id, target.unit_id, origins,
		budget, AiActRecorder.rules_epoch)
	core.release(h)
	return _land_core_moves(main, charger, r, "charge close-in")


## Land a close-in answer (`{"ok", "units": {key: positions}}`) on `gu` and its joined heroes: every model that the
## core moved gets its new spot (broadcast) and one glide entry {model, path, radius_m}.
static func _land_core_moves(main, gu: GameUnit, r: Dictionary, what: String) -> Array:
	if not bool(r.get("ok", false)):
		push_error("%s: the core refused %s: %s" % [what, gu.get_name(), r.get("reason", "")])
		return []
	var sc: SoloController = main.solo_controller
	var moves: Array = []
	var units: Dictionary = r.get("units", {})
	for member in [gu] + (gu.get_attached_heroes() if gu.has_method("get_attached_heroes") else []):
		var alive: Array = (member as GameUnit).get_alive_models()
		var to: Array = units.get((member as GameUnit).unit_id, [])
		if to.size() != alive.size():
			continue
		var was: Array = sc._positions_of(alive)
		sc._apply_model_positions(alive, to)
		for i in range(alive.size()):
			var now: Vector3 = (alive[i] as ModelInstance).node.global_position
			if Vector2(now.x - (was[i] as Vector3).x, now.z - (was[i] as Vector3).z).length() > 0.0005:
				moves.append({"model": alive[i], "path": [was[i], now], "radius_m": SoloController.model_base_radius_m(alive[i])})
	return moves


## one-core-move B1, the move door: one automatic move of `unit` - `kind` CAP_CHARGE on `target`, else a plain move toward
## `goal` (an Advance, a Rush, a move away, a consolidation, a separation, Hit & Run) within `band_in` inches - solved by the
## core on the board as it stands (`NmlCore.unit_move`) and checked by its legality checker. Landed with the table's own
## writer (`_apply_model_positions`, which broadcasts it); fills the controller's move facts, its rules-must-log notes and
## one `move` decision. Returns the core's answer plus "dangerous" (models that take the p.12 test); `ok` false = nothing
## landed and the caller holds the unit.


static func unit_move(sc: SoloController, unit: GameUnit, kind: int, goal: Vector3, target: GameUnit, band_in: float,
		player := false) -> Dictionary:
	var h := move_board(sc, null, sc._walk_start)
	if h == 0:
		return {"ok": false, "reason": "the core could not read the board"}
	var r := ask_move(sc, h, unit, kind, goal, target, band_in, player)
	sc._core_node_ready().release(h)
	if not bool(r.get("ok", false)):
		return r
	return land_move(sc, unit, r, band_in, goal, player)


## one-core-move MV-6, the move door for an Aircraft's mandatory straight run (GF 3.6.1 p.2 Aircraft): the core's
## straight trails along `dir` for `move_in` inches inside the table (`NmlCore.aircraft_move`), checked by the door's
## legality checker and landed with `land_move` like every door move; `record` false (the caller's own Aircraft record
## names the move). `ok` false = nothing landed and the caller holds the unit.
static func aircraft_move(sc: SoloController, unit: GameUnit, dir: Vector2, move_in: float) -> Dictionary:
	var h := move_board(sc)
	if h == 0:
		return {"ok": false, "reason": "the core could not read the board"}
	var r: Dictionary = sc._core_node_ready().aircraft_move(h, unit.unit_id, dir, move_in, sc._table_half_extents(),
		AiActRecorder.rules_epoch, _contact_rows(unit, {}) if AiActRecorder.rules_epoch >= 199 else PackedFloat64Array())
	sc._core_node_ready().release(h)
	if not bool(r.get("ok", false)):
		return r
	return land_move(sc, unit, r, move_in, Vector3.ZERO, false, false)


## The move door's board: a capture of the table as it stands, stamped with this round's lateral-escape budget. 0 = no core.
## `rolled`: the inches rolled at the start of the activation that moves now. The caller releases it.
static func move_board(sc: SoloController, gather: GameUnit = null, rolled: Variant = 0.0) -> int:
	return capture_sc(sc, func(plain: Dictionary) -> void:   # the table's lateral-escape budget of this round
		plain["walk_start"] = rolled
		plain["sidestep_budget"] = {"round": int(plain.get("round", sc._current_round())),
			"used": SoloController.SIDESTEP_BUDGET_PER_ROUND - sc._sidestep_budget}, -1, gather)


## The core's answer for one move of `unit` on the move board `h` (`NmlCore.unit_move`, reads only; see `unit_move`).
static func ask_move(sc: SoloController, h: int, unit: GameUnit, kind: int, goal: Vector3, target: GameUnit, band_in: float,
		player := false) -> Dictionary:
	var core: Object = sc._core_node_ready()
	var target_id := target.unit_id if target != null else ""
	var each_own := kind == CAP_CHARGE and not sc._charge_own.is_empty()
	var r: Dictionary = core.unit_move(h, unit.unit_id, kind, goal, target_id, sc._charge_own if each_own else band_in,
		SoloController.fast_planner, SoloController.fast_planner_guard, AiActRecorder.rules_epoch, player)
	const CAP := SoloController.DIFFICULT_MOVE_CAP_IN
	# A block's landing (`pose`) has judged its own ground, each member by the rules of its own unit.
	if player or kind not in [CAP_ADVANCE, CAP_RUSH] or not r.get("ok", false) or not r["moved"] or r["budget_in"] <= CAP or r.has("pose"):
		return r
	# A final detour can cross Difficult even when the original plan was clear. Ask the activation
	# check about the actual trails of all who walk (`model_ids`, the unit's own first) before landing anything.
	var positions := []
	var trails := []
	for i in (r["model_ids"] as Array).size():
		var id := str(r["model_ids"][i]).rsplit(":", true, 1)
		positions.append(r["units"][id[0]][int(id[1])])
		trails.append(Array(r["trails"][i]).map(func(v: Vector3) -> Vector2: return Vector2(v.x, v.z)))
	var check: Dictionary = core.move_difficult(h, unit.unit_id, {"positions": positions, "trails": trails, "bounding_in": sc._walk_start})
	if not check.get("ok", false):
		return check
	if r["budget_in"] <= check["left_in"]:   # endless where nobody is held
		return r
	var again: Dictionary = core.unit_move(h, unit.unit_id, kind, goal, target_id, check["left_in"],
		SoloController.fast_planner, SoloController.fast_planner_guard, AiActRecorder.rules_epoch, player)
	if again.get("ok", false) and (r["notes"] as Dictionary).has("marker_band_in"):
		again["notes"]["marker_band_in"] = r["notes"]["marker_band_in"]   # granted before this terrain cap
	return again


## The door's charge close-in sentence (GF / AoF 3.6 Charge Moves), worded as the melee's close-in line: for a charge
## that closes in and ends before the melee; `band_in`: how far the charge might go. Empty when `closed` <= 0.
static func charge_close_in_line(who: String, closed: int, band_in: float) -> String:
	if closed <= 0:
		return ""
	return "%s: %d model%s close in to base contact, or as close as possible (Charge: up to %.0f\"; Unit Coherency)" % [
		who, closed, "" if closed == 1 else "s", band_in]


## Lands the core's legal answer `r` for `unit` (see `unit_move`); `record` false writes no `move` decision (the caller's
## own action record names the move). Returns the answer unchanged.
static func land_move(sc: SoloController, unit: GameUnit, r: Dictionary, band_in: float, goal: Vector3, player := false,
		record := true) -> Dictionary:
	var alive := {}
	for member in [unit] + unit.get_attached_heroes():
		alive[(member as GameUnit).unit_id] = (member as GameUnit).get_alive_models()
	var models: Array = []
	var ends: Array = []
	for i in (r["model_ids"] as Array).size():
		var id := str(r["model_ids"][i]).rsplit(":", true, 1)
		models.append((alive.get(id[0], []) as Array)[int(id[1])])
		ends.append(r["units"][id[0]][int(id[1])])
	sc.last_flow_order = []
	sc.last_move_paths = []
	if r.has("pose") and sc._preview_depth == 0 and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE:
		var reg := _regiment_of(unit)
		if reg != null:
			var starts := {}
			for model: ModelInstance in models:
				starts[model] = model.node.global_position
			sc.last_move_block = {"unit": unit, "starts": starts, "before": (reg.tray as RegimentTray).core_pose(), "pose": r.pose}
	sc.last_core_snap_in = 0.0
	sc.last_charge_close_in = int(r.get("close_in", 0))
	sc.last_move_budget_in = 0.0
	sc.last_move_climb_in = 0.0
	sc.last_dangerous_dice = 0
	sc.last_dangerous_unstable_unit = null
	sc.last_move_toll_note = ""
	var n: Dictionary = r["notes"]
	if not bool(r["moved"]):   # no placement or crossing test; a block may still have turned on the spot
		if r.has("pose") and sc._preview_depth == 0:
			RegimentTray.stand_at_core_pose(models, r["pose"], sc.network_manager)
			sc.board_clamp_notes.append_array(move_notes(unit.get_name(), n, float(r["budget_in"])))
		return r
	var was: Array = sc._positions_of(models)
	sc._apply_model_positions(models, ends, Array(r["heights"]))
	if r.has("pose") and sc._preview_depth == 0:   # from the block-move epoch: the tray stands where the core's block does
		RegimentTray.stand_at_core_pose(models, r["pose"], sc.network_manager)
	for i in models.size():
		sc.last_move_paths.append({"model": models[i], "path": Array(r["trails"][i]), "end": ends[i],
			"radius_m": SoloController.model_base_radius_m(models[i])})
		if r.has("model_limits"):
			sc.last_move_paths[-1]["limit"] = r["model_limits"][i]
	if bool(r.get("only_turned", false)):
		for entry in sc.last_move_paths:
			entry["group_stands"] = true
	elif alive.size() > 1 and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS:
		var inches := PackedFloat64Array()
		for i in models.size():
			inches.append(_step_inches(was[i], ends[i]))
		var stands := (rules_core().human_drop_stamps(inches, false)["indices"] as Array).is_empty()
		for entry in sc.last_move_paths:
			entry["group_stands"] = stands
	sc.last_move_budget_in = float(r["budget_in"])
	sc.last_move_budget_own = r.get("budget_own", {})
	sc.last_move_climb_in = float(r["climb_in"])
	sc.last_core_snap_in = float(r["snap_in"]) if r.get("snap_in") != null else 0.0
	sc.last_dangerous_dice = int(n["dangerous_dice"])
	sc.last_dangerous_unstable_unit = unit if int(r["dangerous"]) > 0 and bool(n["unstable"]) else null
	if bool(r["sidestep_spent"]):
		sc._sidestep_budget -= 1
	if n.has("stall_toll"):
		var crossed := int(r["dangerous"]) > 0
		sc.last_move_toll_note = "%s: %s Dangerous Terrain%s" % [unit.get_name(),
			"crosses" if crossed else "stops before",
			" as ordered" if crossed and player and float(n["stall_toll"]) >= float(n["stall_cap"]) else ""]
	sc.board_clamp_notes.append_array(move_notes(unit.get_name(), n, float(r["budget_in"])))
	var data := {"band_in": band_in, "budget_in": r["budget_in"], "arc_in": r["arc_in"], "achieved_in": r["arc_in"],
		"dangerous_models": r["dangerous"], "door": "core",
		"goal_gap_in": MoveIntent.distance_inches(MoveIntent.anchor_of(was), goal)}
	if n.has("marker_band_in"):
		data["marker_band_in"] = n["marker_band_in"]
	if int(r["dangerous"]) > 0:
		data["dangerous_why"] = dangerous_why(n)
	data.merge(sc._move_extra, true)
	sc._move_extra = {}
	if not record:
		return r
	var why := short_move_why(r, band_in)
	sc.record_decision({"kind": "move", "unit": unit.get_name(), "candidates": [], "chosen": "", "why": why,
		"rule": "%s move bands, difficult 6\" cap; the rules core's move" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
		"data": data})
	return r


## DOOR-R, the rules core's shooting reach (`NmlCore.shoot_reach`) on the board as it stands: `shooter`'s range bonus
## ("bonus_in": Royal Legion family / a granted reach / spell range buffs) and `range_in` (plus that bonus when
## `with_bonus`) against `target` ("reach_in": the Aircraft cut, then the target's live Ranged Shrouding, whole inches;
## "aircraft_cut_in"; "shroud" = the cutting rule's name or ""). Either unit may be null. No board: no bonus, nothing cut.
## Pure read.
static func shoot_reach(sc: SoloController, shooter: GameUnit, target: GameUnit, range_in := 0.0, with_bonus := false) -> Dictionary:
	var out := {"bonus_in": 0.0, "reach_in": range_in, "aircraft_cut_in": 0.0, "shroud": ""}
	var core := _reach_board(sc)
	if core == null:
		return out
	var r: Dictionary = core.shoot_reach_board(shooter.unit_id if shooter != null else "",
		target.unit_id if target != null else "", range_in, with_bonus, AiActRecorder.rules_epoch)
	if bool(r.get("ok", false)):
		out.merge(r, true)
	return out


## `unit`'s charge band against `target` (`NmlCore.charge_vs_board`, on the reach board): `band_in` plus the target's
## attackers-side Rapid Charge grant as the core's charge reads it (`rapid_mark_in`; a Mark, or a spell debuff such as World
## of Pain), then the target's Melee Shrouding (`charge_band`; `shroud` = [penalty_in, floor_in] or []). `versatile_in`: the
## Versatile Reach inches that would reach it from there, in none of the bands. The reach board carries spell records, the
## moved-this-round stamp and the round. No board: `band_in` unchanged. `gap_in`: the gap the band is held against.
## Where a joined Hero and his squad charge each their own distance, `band_in` may be {unit key: inches}; the numbers are
## then those of the one with the most to spare, `charge_own` has each one's band, `picked_own` each one's `band_in` with
## Versatile Reach picked.
static func charge_band_vs(sc: SoloController, unit: GameUnit, target: GameUnit, band_in: Variant) -> Dictionary:
	var far := far_in(band_in)
	var out := {"rapid_mark_in": 0.0, "charge": far, "charge_band": far, "shroud": [], "versatile_in": 0.0}
	var core := _reach_board(sc, true) if unit != null and target != null else null
	if core == null:
		return out
	out["gap_in"] = at_rest(sc, melee_gap_in.bind(unit, target))
	var r: Dictionary = core.charge_vs_board(unit.unit_id, target.unit_id, band_in, AiActRecorder.rules_epoch)
	if bool(r.get("ok", false)):
		out.merge(r, true)
	return out


## The inches the block `unit` may Charge `target`: the core's band for a drop at that enemy (`NmlCore.block_charge_reach`).
static func block_charge_reach(sc: SoloController, unit: GameUnit, target: GameUnit) -> float:
	var core := _reach_board(sc, true)
	if core == null:
		return 0.0
	return core.block_charge_reach(unit.unit_id, target.unit_id, start_inches(unit), AiActRecorder.rules_epoch)


## Use the final declaration after any planner replacement. Earlier recordings keep their movement read.
static func indirect_hold(declared: int, effective_held: bool) -> bool:
	return bool(rules_core().indirect_hold(declared, effective_held, AiActRecorder.rules_epoch))


static func indirect_uses_declaration() -> bool:
	return bool(rules_core().indirect_uses_declaration(AiActRecorder.rules_epoch))


## DOOR-I, the rules core's Indirect sight waiver (`NmlCore.indirect_waiver`), read with no board at the live rules epoch:
## `unit`'s own Indirect weapons (with `chain`, its joined heroes' too) may fire without line of sight - the book entry's
## `ignores_los`, and under rules 3.6 only when `held` (its action is Hold) where the entry says the waiver needs Hold.
## Any table asks it, with or without an AI seat. Pure read.
static func indirect_waives(unit: GameUnit, held: bool, chain := false) -> bool:
	if unit == null:
		return false
	var profiles: Array = []
	for m in [rules_holder(unit)] + (unit.get_attached_heroes() if chain else []):   # a fallen squad fires no gun
		var p := BattleSim._unit_profile(m as GameUnit)
		p["special_rules"] = AuraPicks.live_rules(m as GameUnit, (m as GameUnit).get_special_rules())   # the live reading (unit_profile_dyn)
		profiles.append(p)
	return bool(_boardless_core().indirect_waiver(profiles, held, AiActRecorder.rules_epoch))


## The spell records that speak for `unit`: its own, and from 199 those on the Hero who is all that is left of it.
static func _unit_records(unit: GameUnit) -> Array:
	var hero := rules_holder(unit)
	return unit.unit_properties.get("spell_records", []) + (hero.unit_properties.get("spell_records", []) if hero != unit else [])


## DOOR-I, a spell's Indirect: `unit`'s own token ("Indirect when Shooting") or `target`'s Indirect Mark, which belongs
## to whoever shoots at it. Either may be null. The records a shot may use are the rules core's (`AiSpell.mods_for`,
## `mods::table_matches`: a melee- or charging-scoped grant does not apply to a shot), their granted base names too
## (`NmlCore.spell_granted_rules`, `mods::table_granted_rules`).
static func indirect_granted(unit: GameUnit, target: GameUnit) -> bool:
	var own: Array = AiSpell.mods_for(_unit_records(unit), "grant", false) if unit != null else []
	var vs: Array = AiSpell.mods_for(_unit_records(target), "grant_vs", false) if target != null and target != unit else []
	return AiEv.core.spell_granted_rules(own, vs, true).has("Indirect")


## The core with `sc`'s table as its reach board (captured again when the reach inputs changed), or null. `placed`: the
## answer depends on where the models stand, so a board from before one of them last moved is captured again too.
static func _reach_board(sc: SoloController, placed := false) -> Object:
	var core: Object = sc._core_node_ready() if sc != null and sc.army_manager != null else null
	if core == null:
		return null
	if _reach_core_id != core.get_instance_id() or _reach_sig != _reach_signature(sc) or (placed and _reach_places != at_rest(sc, _places.bind(sc))):
		var h := capture_sc(sc)   # adopts its board as the reach board
		if h == 0:
			return null
		core.release(h)
	return core


## `capture_sc`'s board becomes the core's reach board (`NmlCore.reach_board_adopt`: a copy kept outside the handle
## slab - no live handle, and it dies with the core object) when the reach's inputs changed since the last one. The
## reach depends on the units on the table, their rules, alive models, joined heroes, reserve state, the
## moved-this-round stamp and spell records, and the round, a charge's answers also on where the models stand
## (`_places`: the inches of Versatile Reach, each member's own gap), so the AI's many reach reads within one decision share one capture.
## A board that a `stamp` has rewritten is never adopted.
static func _reach_adopt(sc: SoloController, core: Object, h: int) -> void:
	var sig := _reach_signature(sc)
	var places := _places(sc)
	if _reach_core_id == core.get_instance_id() and _reach_sig == sig and _reach_places == places:
		return
	if bool(core.reach_board_adopt(h)):
		_reach_sig = sig
		_reach_places = places
		_reach_core_id = core.get_instance_id()


static func _reach_signature(sc: SoloController) -> int:
	var parts: Array = [sc.army_manager.current_round, AiActRecorder.rules_epoch]
	for u in sc.army_manager.game_units.values():
		var gu := u as GameUnit
		parts.append([gu.unit_id, gu.models.map(func(m: ModelInstance) -> bool: return m.is_alive), gu.unit_properties.get("ambush_reserve", false), gu.get_special_rules(),
			gu.unit_properties.get("act_moved_round", -1), gu.unit_properties.get("spell_records", []),
			gu.unit_properties.get("item_grants", {}), gu.unit_properties.get("limited_used", []),
			gu.get_attached_heroes().map(func(x: Variant) -> String: return (x as GameUnit).unit_id)])
	return hash(parts)


## Turning an oval in place changes the gap between rims, so include each living model's facing.
static func _places(sc: SoloController) -> int:
	return hash(sc.army_manager.game_units.values().map(func(gu: GameUnit) -> Array:
		var places := SoloController.alive_positions(gu)
		for m: ModelInstance in gu.get_alive_models():
			if is_instance_valid(m.node):
				places.append(m.node.global_rotation.y)
		return places))


static var _reach_sig := 0
static var _reach_places := 0
static var _reach_core_id := 0


## `shoot_reach`'s reach alone: `range_in` against `target` (optional `shooter` enables Unstoppable cut waivers).
static func reach_vs(sc: SoloController, range_in: float, target: GameUnit, shooter: GameUnit = null) -> float:
	return float(shoot_reach(sc, shooter, target, range_in)["reach_in"])


## `shoot_reach`'s bonus alone: `unit`'s range bonus in whole inches (the old `shooting_range_bonus` seam).
static func range_bonus_in(sc: SoloController, unit: GameUnit) -> int:
	return int(shoot_reach(sc, unit, null)["bonus_in"])


## DOOR-R, the reach the shooting gates read (`NmlCore.joined_shoot_reach`; GF v3.6.1 pp.1-2 Shooting, Hero): the host,
## then its joined heroes, each sent as alive plus [printed range in inches, living bearers] per gun (-1 bearers = no
## per-model loadout, the gun stays). From EPOCH_73_V36 the core drops dead members and lost guns and adds each armed
## member's own `range_bonus_in` before the maximum; below it the host's printed list plus the host's bonus. Target cuts
## stay with `reach_vs`. Whole inches. Pure read.
static func joined_reach_in(sc: SoloController, unit: GameUnit) -> int:
	var members: Array = [unit] + unit.get_attached_heroes()
	var rows: Array = []
	for m in members:
		var gm := m as GameUnit
		var guns: Array = []
		for w in (sc._unit_weapons(gm) if gm != null else []):
			if w != null:
				guns.append([w.range_value, SoloController.alive_bearers_of(gm, w.name)])
		rows.append({"alive": gm != null and gm.get_alive_count() > 0, "guns": guns})
	var bonus := func(i: int) -> int: return range_bonus_in(sc, members[i] as GameUnit)
	return int(rules_core().joined_shoot_reach(rows, AiActRecorder.rules_epoch, bonus))


## A unit's range bonus read with no board (the activation recorder's `prof`, the tools' stand-in units): its Royal Legion
## family from the rules core (`NmlCore.royal_legion_range_in`) plus the spell range tokens stamped on it
## (`spell_range_mod`). On the board the live answer is `range_bonus_in`.
static func boardless_range_bonus_in(unit: GameUnit) -> int:
	return int(unit.unit_properties.get("spell_range_mod", 0)) \
		+ int(_boardless_core().royal_legion_range_in(_boardless_profile(unit), AiActRecorder.rules_epoch))


## A unit's own shooting permissions with no board (`NmlCore.shoot_flags`): `{"quick_shot"` (army-book Quick Shot carried
## and live in its book), `"versatile_reach_range_in"` (the Versatile Reach range half, 0 without the rule)`}`.
static func shoot_flags(unit: GameUnit) -> Dictionary:
	return _boardless_core().shoot_flags(_boardless_profile(unit), AiActRecorder.rules_epoch)


## MOR-15 (rules 3.6, `EPOCH_73_V36`): a WEAPON-borne "Spell Amplifier" adds its `casting_mod` to the
## bearer's own casting rolls (`NmlCore.spell_amplifier_casting_mod`, the stamp `sim::casting_net_of`
## folds). Weapon-only by the row's text: a `special_rules` entry never grants it.
static func spell_amplifier_mod(unit: GameUnit) -> int:
	if unit == null:
		return 0
	var weapons: Array = []
	if unit.source_type == "opr" and unit.source_data is OPRApiClient.OPRUnit:
		for w in (unit.source_data as OPRApiClient.OPRUnit).weapons:
			weapons.append({"rules": w.special_rules})
	var profile := {"game_system": str(unit.unit_properties.get("game_system", "")),
		"faction_folder": str(unit.unit_properties.get("faction_folder", "")), "weapons": weapons}
	return int(_boardless_core().spell_amplifier_casting_mod(profile, AiActRecorder.rules_epoch))


## Quick Shot, shooting after a Rush (`NmlCore.quick_shot_allows`): own rule, a living joined Hero's,
## own shooting grant, or an attackers-side Quick Shot mark on `target` (`target` null = no mark read).
static func quick_shot(unit: GameUnit, target: GameUnit) -> bool:
	if unit == null:
		return false
	var own: Variant = _unit_records(unit)
	var vs: Variant = _unit_records(target) if target != null and target != unit else []
	var heroes := unit.get_attached_heroes().filter(func(h: GameUnit) -> bool: return h.get_alive_count() > 0)
	var profile := _boardless_profile(unit).merged({"own_dead": not unit.models.is_empty() and unit.is_destroyed(), "attached_hero_rules": heroes.map(func(h: GameUnit) -> Array: return _boardless_profile(h)["special_rules"])})
	return bool(_boardless_core().quick_shot_allows(profile, own, vs, AiActRecorder.rules_epoch))


## [method quick_shot] for one enemy among many in a search: of the target the core gets only its records, so an enemy without any is the very
## question asked with no target. `bare` is that answer, asked once by the caller.
static func quick_shot_among(unit: GameUnit, target: GameUnit, bare: bool) -> bool:
	return bare if _unit_records(target).is_empty() else quick_shot(unit, target)


## The Counter facts of `unit` with its attached heroes, the rules core's (`NmlCore.counter_facts`; GF / AoF 3.6.1 p.2
## Counter, p.1 Shaken counts as Fatigued): `{"has_counter", "strikes_back", "strikes_first", "counter_models"}`
## (`counter_models` is the pre-3.6 Impact cut, 0 from `EPOCH_73_V36`). No board. Reads the unit; decides nothing.
static func counter_facts(unit: GameUnit) -> Dictionary:
	if unit == null:
		return {"has_counter": false, "strikes_back": false, "strikes_first": true, "counter_models": 0}
	var view := _counter_member(unit)
	view["fatigued"] = unit.is_fatigued
	view["shaken"] = unit.is_shaken
	var heroes: Array = []
	for h in unit.get_attached_heroes():
		if h is GameUnit:
			heroes.append(_counter_member(h))
	view["heroes"] = heroes
	return _boardless_core().counter_facts(view, AiActRecorder.rules_epoch)


## `counter_facts(unit)["counter_models"]`, the AI estimate's Impact-cut input.
static func counter_models(unit: GameUnit) -> int:
	return int(counter_facts(unit)["counter_models"])


static func _counter_member(u: GameUnit) -> Dictionary:
	var weapons: Array = []
	if u.source_type == "opr" and u.source_data is OPRApiClient.OPRUnit:
		for w in (u.source_data as OPRApiClient.OPRUnit).weapons:
			weapons.append({"name": w.name, "range": w.range_value, "attacks": w.attacks, "count": w.count,
				"rules": w.special_rules})
	return {"alive": u.get_alive_count(), "special_rules": AuraPicks.kept_rules(u), "item_grants": BattleSim._granted_rules(u),
		"game_system": RulesRegistry.system_of_unit(u), "faction_folder": RulesRegistry.faction_of_unit(u),
		"weapons": weapons, "limited_used": u.unit_properties.get("limited_used", [])}


## Whether `unit` or a hero joined to it carries `rule` (`NmlCore.rules_chain_has`, the old
## the deleted `SoloController._chain_has_special_rule`): the host and each attached hero, living or dead, printed rules only.
static func chain_has_special_rule(unit: GameUnit, rule: String) -> bool:
	if unit == null:
		return false
	return bool(_boardless_core().rules_chain_has(AiEv.rules_view(unit), rule))


## Whether `unit` moves through other units as a Flying unit (`NmlCore.flies_through_units`, `unit::table_flies_through_units`):
## GF / AoF Core Rules 3.6.1 p.2 Flying, from `EPOCH_75_TABLE_FIXES` on the table.
static func flies_through_units(unit: GameUnit) -> bool:
	if unit == null:
		return false
	var rules: Array = []
	rules.assign(unit.get_special_rules())
	return bool(_boardless_core().flies_through_units(rules, AiActRecorder.rules_epoch))


## Whether the AI climbs at the live rules epoch (`NmlCore.climb_on`, `acts::climb_on`: from `EPOCH_70_TRAY_EXACT`).
static func climb_on() -> bool:
	return bool(_boardless_core().climb_on(AiActRecorder.rules_epoch))


## The unit's teleport rule name (`NmlCore.teleport_rule_name`, `unit::teleport_rule_name`): "Teleport", else the first
## other Teleport-primitive name carried (Ethereal), else "".
static func teleport_rule_name(unit: GameUnit) -> String:
	if unit == null:
		return ""
	return member_teleport_rule(rules_holder(unit))


## The teleport rule `member` has himself, whatever unit he is joined to.
static func member_teleport_rule(member: GameUnit) -> String:
	return str(_boardless_core().teleport_rule_name(_boardless_profile(member), AiActRecorder.rules_epoch))


## Whether the once-per-game Shot Modifier / Piercing Assault `entry` is spent on `unit` (`NmlCore.shot_feat_spent`,
## `unit::shot_feat_spent`): from `EPOCH_73_V36`, an entry with `uses_per_game > 0` whose latch flag stands.
static func shot_feat_spent(unit: GameUnit, entry: Dictionary) -> bool:
	if unit == null:
		return false
	var uses := int((entry.get("params", {}) as Dictionary).get("uses_per_game", 0))
	var latched := bool(unit.unit_properties.get(SoloController.shot_feat_flag(str(entry.get("name", ""))), false))
	return bool(_boardless_core().shot_feat_spent(AiActRecorder.rules_epoch, uses, latched))


## The ordered draw of `total` spell tokens across the `helpers` list (`NmlCore.aura_token_draw`, the core's
## `spell::draw_aura_tokens`; GF / AoF 3.6.1 p.2 Caster(X)). Returns [{unit, tokens}] for the helpers that pay.
static func draw_aura_tokens(helpers: Array, total: int) -> Array:
	var held := PackedInt64Array()
	for h in helpers:
		held.append(int((h as Dictionary)["tokens"]))
	var takes: PackedInt64Array = _boardless_core().aura_token_draw(held, total)
	var out: Array = []
	for i in range(mini(helpers.size(), takes.size())):
		var take := int(takes[i])
		if take > 0:
			out.append({"unit": (helpers[i] as Dictionary)["unit"], "tokens": take})
	return out


## Number of spell tokens a utility token-drain spell removes at the current rules epoch (0 below the pending epoch).
static func spell_token_drain(spell_name: String, effect_kind: String) -> int:
	return int(_boardless_core().spell_token_drain(spell_name, effect_kind, AiActRecorder.rules_epoch))


## Whether the core's cast resolved this landed spell itself (`NmlCore.tray_resolves_utility`: every mapped utility spell, each
## from its own epoch); the table's announce then asks for no manual application.
static func core_resolves_cast(spell_name: String, effect_kind: String) -> bool:
	return bool(_boardless_core().tray_resolves_utility(spell_name, effect_kind, AiActRecorder.rules_epoch))


## 3.6.1 utility token-drain reservation: caps an opposing interference pool via the core's drain & draw doors.
static func cap_interference_helpers(spell_name: String, effect_kind: String, targets: Array, helpers: Array) -> Array:
	var drain := spell_token_drain(spell_name, effect_kind)
	if drain <= 0 or helpers.is_empty() or targets.is_empty():
		return helpers
	var reserved := {}
	for t in targets:
		var host := t as GameUnit
		if host != null and host.has_method("get_attached_to") and host.get_attached_to() is GameUnit:
			host = host.get_attached_to() as GameUnit
		if host == null:
			continue
		var members: Array = []
		var held := PackedInt64Array()
		for m in [host] + (host.get_attached_heroes() if host.has_method("get_attached_heroes") else []):
			if m is GameUnit and not (m as GameUnit).is_destroyed() and (m as GameUnit).is_caster():
				members.append(m)
				held.append(maxi(int((m as GameUnit).casts_current), 0))
		var takes: PackedInt64Array = _boardless_core().aura_token_draw(held, drain)
		for i in range(mini(members.size(), takes.size())):
			reserved[(members[i] as GameUnit).unit_id] = maxi(int(reserved.get((members[i] as GameUnit).unit_id, 0)), int(takes[i]))
	var out: Array = []
	for h in helpers:
		var hu := (h as Dictionary)["unit"] as GameUnit
		var cap := mini(int((h as Dictionary)["tokens"]), maxi(int(hu.casts_current) - int(reserved.get(hu.unit_id, 0)), 0))
		if cap > 0:
			out.append((h as Dictionary).merged({"tokens": cap}, true))
	return out


static func _boardless_profile(unit: GameUnit) -> Dictionary:
	return {"unit_id": unit.unit_id, "name": unit.get_name(),
		"game_system": str(unit.unit_properties.get("game_system", "")), "special_rules": AuraPicks.live_rules(unit, unit.get_special_rules()),
		"faction_folder": str(unit.unit_properties.get("faction_folder", "")), "item_grants": BattleSim._granted_rules(unit)}


static func _boardless_core() -> Object:
	if _reach_core == null:
		_reach_core = ClassDB.instantiate("NmlCore")
	return _reach_core


static var _reach_core: Object = null


## `shoot_reach`'s Aircraft cut alone: what `target` takes off a shooter's range (the old `target_range_penalty_in`).
static func aircraft_cut_in(sc: SoloController, target: GameUnit, shooter: GameUnit = null, range_in := 0.0) -> float:
	return float(shoot_reach(sc, shooter, target, range_in)["aircraft_cut_in"])


## Charge declaration gate (one-core-move MV-9b): asks `NmlCore.charge_reach` whether `unit`'s executable corridor
## reaches base contact with `target` within `band_in`. Pure read on models, RNG, decisions and move caches.
static func charge_reach(sc: SoloController, unit: GameUnit, target: GameUnit, band_in: float) -> Dictionary:
	var nearest := sc.nearest_charge_vector(unit, target)
	var gap_in: float = float(nearest.get("gap", INF))
	var direction: Vector2 = nearest.get("dir", Vector2.ZERO)
	var out := {"reachable": true, "gap_in": gap_in, "band_in": band_in, "effective_band_in": band_in,
		"direction": direction, "reason": ""}
	if gap_in == INF or direction == Vector2.ZERO:
		return out
	var h := capture_sc(sc)
	if h == 0:
		out["reachable"] = false
		out["reason"] = "the core could not read the board"
		return out
	var core: Object = sc._core_node_ready()
	var r: Dictionary = core.charge_reach(h, unit.unit_id, target.unit_id, band_in, AiActRecorder.rules_epoch)
	core.release(h)
	if not bool(r.get("ok", false)):
		out["reachable"] = false
		out["reason"] = str(r.get("reason", "the core refused the charge probe"))
		return out
	var band_used := float(r.get("band_in_used", band_in))
	out["reachable"] = bool(r.get("reaches", false))
	out["effective_band_in"] = band_used
	out["arc_in"] = float(r.get("arc_in", -1.0))
	out["remaining_in"] = float(r.get("remaining_in", -1.0))
	out["residual_in"] = float(r.get("residual_in", -1.0))
	out["failed_clauses"] = str(r.get("failed_clauses", ""))
	if not bool(out["reachable"]):
		out["reason"] = str(r.get("reason", "executable corridor cannot reach base contact within %.1f\"" % band_used))
	return out


## The furthest any model goes: `band_in` is inches for the whole unit, or {unit key: inches}.
static func far_in(band_in: Variant) -> float:
	if band_in is Dictionary and band_in.has(-1):
		return float(Array(band_in[-1]).max())
	return float((band_in as Dictionary).values().max()) if band_in is Dictionary else float(band_in)


## The charge declaration gate (`NmlCore.charge_gate`): the rules core judges Aircraft, the band, the p.11 difficult cap
## and - when those pass - the executable corridor, on the board as it stands. `band_in` is the caller's charge reach with
## Melee Shrouding and the attackers-side Rapid Charge grant folded (`charge_band_vs` / `activation_bands`), `gap_in` its nearest base-to-base gap. A pair with no
## live shapes skips the corridor, as `charge_reach` does. Answers the door's dictionary (`clause` "" = legal); `ok` false
## (no board) answers clause "core". Pure read on models, RNG, decisions and move caches. `h`: the caller's open board (it
## frees it), 0 = capture one here.
static func charge_gate(sc: SoloController, unit: GameUnit, target: GameUnit, band_in: Variant, gap_in: float, h := 0) -> Dictionary:
	var own := h == 0
	if own:   # with the inches the unit rolled at its start: the player's are in the session
		h = move_board(sc, null, start_inches(acting(unit)) if _sessions.has(acting(unit).unit_id) else sc._walk_start)
	var r: Dictionary = {}
	if h != 0:
		var core: Object = sc._core_node_ready()
		var probe: bool = core.charge_needs_probe(h, unit.unit_id, target.unit_id)
		r = core.charge_gate(h, unit.unit_id, target.unit_id, band_in, gap_in, at_rest(sc, sc.unit_centre.bind(unit)),
			at_rest(sc, sc.unit_centre.bind(target)), probe, AiActRecorder.rules_epoch)
		if own:
			core.release(h)
	if not bool(r.get("ok", false)):
		return {"ok": false, "clause": "core", "probed": false, "reachable": false, "effective_band_in": far_in(band_in),
			"reason": str(r.get("reason", "the core could not read the board"))}
	return r


## How many D3 a Bounding-family placement rolls (NML-937; v3.5.3 raised the boosted blink/step upgrades to 2D3): the
## core's read of a rule entry's `params` (`NmlCore.bounding_dice`, `unit::bounding_dice_count`) - `dice_count` (the GF /
## GFF books), else the head of an "NdM" `place_die` (the AoF books), else one. Pure; the same parse the core's
## activation placement rolls.
static func bounding_dice(params: Dictionary) -> int:
	return int((ClassDB.instantiate("NmlCore") as Object).call("bounding_dice", JSON.stringify(params)))


static var _roll_core: Object = null


## The Bounding family's activation roll, the core's (`NmlCore.bounding_roll`; army books 3.6 Bounding D3+1", Wolfborn /
## Rapid Blink / Wave-Step D3, their Enhanced forms 2D3): the carried member (`rule`), its `dice` and flat `plus`, the
## `faces` and the `inches` they give, one D3 per die drawn on `rng`'s own stream, which is written back so every later
## draw stays where it was. {} for a unit without the family (no draw). Its own core: the door stamps the rules epoch.
static func bounding_roll(gu: GameUnit, rng: RandomNumberGenerator) -> Dictionary:
	if _roll_core == null:
		_roll_core = ClassDB.instantiate("NmlCore")
	var d: Dictionary = _roll_core.bounding_roll(_rules_profile(gu), AiActRecorder.rules_epoch, rng.state)
	if not d.is_empty():
		rng.state = int(d["state"])
	return d


## End-of-activation Dash roll (`NmlCore.dash_roll`, `EPOCH_198_GRANT_SCOPE` 198).
static func dash_roll(gu: GameUnit, rng: RandomNumberGenerator, shaken := false) -> Dictionary:
	var d: Dictionary = rules_core().dash_roll(_rules_profile(gu), AiActRecorder.rules_epoch, rng.state, shaken or gu.is_shaken)
	if not d.is_empty():
		rng.state = int(d["state"])
	return d


## The Bounding family's WORST (largest) activation move in inches, the core's member pick (`NmlCore.bounding_place`:
## the carried rule, its dice and flat inches, no roll): 3" per die plus the flat; 0.0 without the family. The human's
## move rings and strict cap show it (the player rolls the D3 by hand) and the capture's worst-case advance adds it. Pure.
static func bounding_worst_reach_in(gu: GameUnit) -> float:
	if gu == null:
		return 0.0
	if _roll_core == null:
		_roll_core = ClassDB.instantiate("NmlCore")
	var d: Dictionary = _roll_core.bounding_place(_rules_profile(gu), AiActRecorder.rules_epoch)
	return 0.0 if d.is_empty() else float(int(d["dice"]) * 3 + int(d["plus"]))


## Pass the mission choice and weapons in source order. The core returns the action, shot and first trigger.
static func solo_hold_instruction(unit: GameUnit, weapons: Array, reach_in: int, distance_in: float,
		action: int, shoot: bool) -> Dictionary:
	var enabled := unit == null or bool(RulesRegistry.unit_param(unit, "Indirect", "hold_and_shoot", true))
	return rules_core().solo_hold_instruction(weapons, reach_in, distance_in, enabled, action, shoot)


## The hold-only (GF / AoF 3.5.1 p.13 Immobile; Artillery before rules 3.6) and rules 3.6 SHO-16 Cumbersome limits on
## the AI's picked `action`, the core's (`NmlCore.action_gate`): `{"action", "shoot", "rule"}` with `rule` the name
## that cut it ("" = untouched). `can_shoot`: a target is in range; `with_hold` false asks only Cumbersome. An Aircraft
## always Advances and, Shaken, keeps no shot (GF 3.6.1 pp. 1–2).
static func action_gate(gu: GameUnit, action: int, shoot: bool, can_shoot: bool, with_hold: bool) -> Dictionary:
	if _roll_core == null:
		_roll_core = ClassDB.instantiate("NmlCore")
	return _roll_core.action_gate(_rules_profile(gu), AiActRecorder.rules_epoch, action, shoot, can_shoot, with_hold,
		gu.is_shaken)


## Main has filtered placements and marked the dragged member and its host. Include the other living Heroes
## before resolving any crossing strike, even at a table without a computer player.
static func _mark_joined_drop(main, moves: Array) -> void:
	var inches := PackedFloat64Array()
	for mv in moves:
		inches.append(float(mv.get("inches", 0.0)))
	for index in rules_core().human_drop_stamps(inches, false)["indices"]:
		var host := acting(UnitUtils.get_game_unit(moves[index].get("node") as Node3D))
		if host == null:
			continue
		for hero: GameUnit in host.get_attached_heroes():
			if hero.get_alive_count() > 0:
				main._sync_unit_property(hero, "moved_round", main.opr_army_manager.current_round)
				main._sync_unit_property(hero, "act_moved_round", main.opr_army_manager.current_round)


## The human drop's move-through Strafing path (AIG-G2 R3, EPOCH_73_V36): groups each human unit's
## eligible drop trails (asking the core door `human_strafe_drop_open`) and resolves the strike from
## the core receipt (`strafing_pick` / `strafe_receipt`), preserving single-strike core resolution on
## Fire / End and the shared free-roll handoff.
static func human_strafing(main, moves: Array) -> void:
	if main != null and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS:
		_mark_joined_drop(main, moves)
	if main == null or main.solo_controller == null or main.solo_ai_slots.is_empty():
		return
	var legs := {}   # unit -> its models' executed paths, as Vector3 legs
	for mv in moves:
		var unit := UnitUtils.get_game_unit((mv as Dictionary).get("node") as Node3D)
		var member := unit
		if unit != null and unit.is_attached() and unit.get_attached_to() is GameUnit:
			unit = unit.get_attached_to()
		if unit == null or not human_strafe_drop_open(float((mv as Dictionary).get("inches", 0.0)), main._solo_is_ai_unit(unit)):
			continue
		if _joined_strike(unit) and not CoreSlice.carries(member, ["Strafing"]):
			continue
		var leg: Array = []
		for p in (mv as Dictionary).get("path", PackedVector2Array()):
			leg.append(Vector3((p as Vector2).x, 0.0, (p as Vector2).y))
		legs[unit] = legs.get(unit, []) + [leg]
	for unit in legs:
		while main._solo_tray_busy:
			if not main.is_inside_tree():
				return
			await main.get_tree().process_frame
			if not is_instance_valid(main):
				return   # the battle was ended while the dice lay on the tray
		var gu := unit as GameUnit
		if is_core_unit(main, gu) and session_open(gu.unit_id):
			if not table_struck(gu):
				continue   # P4.D-37b: the core strikes with the activation's Fire / End, from the trails the session holds
			note_commit(main, gu, "strike")   # P4.D-37c: the table's strike is a die: no Cancel after it
		var pick: Dictionary = strafe_receipt(gu) if table_struck(gu) else {}
		if pick.is_empty():
			pick = await owner_strafing_pick(main, gu, legs[unit])
		if pick.is_empty():
			continue
		var target := pick.get("target") as GameUnit
		if target == null or not pick.get("strafe_round") is int or int(gu.unit_properties.get("strafe_round", -1)) == int(pick["strafe_round"]):
			continue
		main._sync_unit_property(gu, "strafe_round", pick["strafe_round"])
		if main.battle_log != null:
			main.battle_log.log_event(BattleLog.Category.COMBAT,
				"%s: %s passes over %s — attacks it as if shooting (once per activation)%s" % [
				str(pick.get("rule_name", "Strafing")), gu.get_name(), target.get_name(), pick.get("how", "")], true)
		note_legacy(main, "ai_strafe", gu, [target], "move_through")
		main._solo_hand_roll(gu, target, main._solo_free_roll_why(gu, [target]))


## Whether rules 3.6 SHO-16 Cumbersome limits `gu` (only Hold or Advance, no shot after moving): the core's
## `action_gate` asked without the hold-only limit names Cumbersome as what cuts a Rush.
static func cumbersome(gu: GameUnit) -> bool:
	return gu != null and str(action_gate(gu, AiDecision.Action.RUSH, false, false, false)["rule"]) == "Cumbersome"


## Relays the human move-through Strafing drop gate to `NmlCore.human_strafe_drop_open`. Decides nothing.
static func human_strafe_drop_open(inches: float, is_ai: bool) -> bool:
	if _roll_core == null:
		_roll_core = ClassDB.instantiate("NmlCore")
	return bool(_roll_core.call("human_strafe_drop_open", AiActRecorder.rules_epoch, inches, is_ai))


## Maps the core's target index back to the unit and passes through the rule name and round stamp.
static func strafing_pick(main, unit: GameUnit, trails: Array) -> Dictionary:
	if unit == null or main == null or main.solo_controller == null or trails.is_empty():
		return {}
	var members: Array = [unit] + (unit.get_attached_heroes() if unit.has_method("get_attached_heroes") else [])
	var weapons: Array = []
	for m in members:
		var mem := m as GameUnit
		if mem != null and mem.get_alive_count() > 0 and mem.source_type == "opr" and mem.source_data is OPRApiClient.OPRUnit:
			weapons.append_array((mem.source_data as OPRApiClient.OPRUnit).weapons)
	var units: Array = []
	var enemies: Array = []
	var mark_grants := AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS
	for eu: GameUnit in main.opr_army_manager.get_game_units_for_player(main.solo_controller.ai_slot):
		if eu == null:
			continue
		var discs := PackedFloat64Array()
		var bases: Array = eu.get_alive_models_with_attached() if mark_grants else eu.models
		for mi: ModelInstance in bases:
			if mi != null and mi.is_alive and mi.node != null and is_instance_valid(mi.node):
				discs.append_array(PackedFloat64Array([mi.node.global_position.x, mi.node.global_position.z, SoloController.model_base_radius_m(mi)]))
		var shown: GameUnit = eu
		if mark_grants and eu.get_alive_count() == 0:
			for h in eu.get_attached_heroes():
				if h is GameUnit and (h as GameUnit).get_alive_count() > 0:
					shown = h
					break
		units.append(shown)
		enemies.append({"alive": (not SoloController.unit_gone(eu)) if mark_grants else eu.get_alive_count() > 0,
			"in_reserve": SoloController.off_field(eu),
			"attached": eu.has_method("is_attached") and eu.is_attached(),
			"supported": is_plain_target_human(shown),
			"centre": main.solo_controller.unit_centre(eu), "discs": discs})
	if _roll_core == null:
		_roll_core = ClassDB.instantiate("NmlCore")
	var ans: Dictionary = _roll_core.call("strafing_pick", int(unit.unit_properties.get("strafe_round", -1)),
		main.opr_army_manager.current_round, weapons, AiActRecorder.rules_epoch,
		main.solo_controller.unit_centre(unit), trails, enemies)
	var idx := int(ans.get("target_index", -1)) if bool(ans.get("ok", false)) else -1
	if idx < 0 or idx >= units.size() or not ans.get("strafe_round") is int:
		return {}
	return {"target": units[idx], "rule_name": str(ans.get("rule_name", "Strafing")), "strafe_round": ans["strafe_round"],
		"unsupported_target": bool(ans.get("unsupported_target", false)), "units": units, "core": ans}


## A drag no activation holds strikes at the table: among several crossed enemies the OWNER picks, as in the core's strike.
static func owner_strafing_pick(main, gu: GameUnit, trails: Array) -> Dictionary:
	var pick := strafing_pick(main, gu, trails)
	var crossed: Array = Array((pick.get("core", {}) as Dictionary).get("crossed", [])).map(
		func(i: int) -> GameUnit: return (pick["units"] as Array)[i])
	var h := capture_sc(main.solo_controller) if crossed.size() > 1 else 0
	if h == 0:
		return pick
	var id := "tag_target:%s:%s" % [gu.unit_id, pick["rule_name"]]
	var options: Array = ["max:1"] + crossed.map(func(u: GameUnit) -> String: return u.unit_id)
	var core: Object = main.solo_controller._core_node_ready()
	var words: Dictionary = core.pick_card(h, id, options)
	core.release(h)
	var table: int = main._table_generation
	var at := options.find(await main._owner_choice(gu, id, options, str(words.get("name", "")), 0, words)) - 1
	if table != main._table_generation:
		return {}
	if at >= 0:
		pick["target"] = crossed[at]
	pick["how"] = " (picked by the owner)" if at >= 0 else " (automatic)"
	return pick


## The rule-reading part of a unit's profile, as the core's registry doors read it: rule names, item grants, system,
## faction.
static func _rules_profile(unit: GameUnit) -> Dictionary:
	var gu := rules_holder(unit)
	var rules: Array = []
	for r in AuraPicks.kept_rules(gu):
		rules.append(str(r) if r is String else str((r as Dictionary).get("name", "")))
	return {"special_rules": rules, "item_grants": BattleSim._granted_rules(gu),
		"game_system": str(gu.unit_properties.get("game_system", "")),
		"faction_folder": str(gu.unit_properties.get("faction_folder", ""))}


## NML-1038, the move-to-point twin of the charge gate's difficult cap (`NmlCore.reach_capped`): for each of `points`
## (`dists` = its distance in inches from `unit`'s centre), to how many inches is the move held because every corridor crosses
## difficult ground (GF / AoF 3.6 Difficult Terrain; Strider / Flying exempt)? 0 = it is not. `rolled` = the inches `unit` rolled at the
## start of its activation: 6" come after them. One board capture for the whole list; no board answers 0. Pure read.
static func reach_capped(sc: SoloController, unit: GameUnit, points: Array, dists: Array, rolled: Variant = 0.0) -> Array:
	var out: Array = []
	out.resize(points.size())
	out.fill(0.0)
	var h := 0
	if not points.is_empty():   # a board without rolled inches also serves the later reach questions
		h = capture_sc(sc) if rolled is float and rolled == 0.0 else move_board(sc, null, rolled)
	if h == 0:
		return out
	var core: Object = sc._core_node_ready()
	var from := sc.unit_centre(unit)
	for i in points.size():
		out[i] = float((core.reach_capped(h, unit.unit_id, float(dists[i]), from, points[i] as Vector3) as Dictionary).get("held_in", 0.0))
	core.release(h)
	return out


## Terrain line synthesized for a bare SoloController without a TerrainOverlay (unit-test fixtures).
static func _controller_terrain(sc: SoloController) -> Dictionary:
	var half: Vector2 = sc._table_half_extents()
	var w_ft: float = half.x * 2.0 / (12.0 * 0.0254)
	var d_ft: float = half.y * 2.0 / (12.0 * 0.0254)
	var walls: Array = AiActRecorder._flatten(sc.walls_provider.call()) if sc.walls_provider.is_valid() else []
	var cells: Array = []
	if sc.terrain_type_at.is_valid():
		var cell_m := 3.0 * 0.0254
		var gs := int(ceili(sqrt(w_ft * w_ft + d_ft * d_ft) * 12.0 / 3.0))
		if gs % 2 != 0:
			gs += 1
		var hg := gs * 0.5
		for gx in gs:
			for gz in gs:
				var tt: int = int(sc.terrain_type_at.call(Vector3((gx + 0.5 - hg) * cell_m, 0.0, (gz + 0.5 - hg) * cell_m)))
				if tt != TerrainRules.TerrainType.NONE:
					cells.append([gx, gz, tt])
	return {"cells": cells, "sandbox": [], "walls": walls,
		"cell_params": {"table_size_feet": [w_ft, d_ft], "grid_rotation_degrees": 0.0,
			"grid_size_inches": 3.0, "inches_to_meters": 0.0254}}


## The rules-must-log lines of a core move (`NmlCore.unit_move` "notes"), worded as the table's executor words them.
static func move_notes(who: String, n: Dictionary, band_in: float) -> Array:
	var out: Array = []
	var count := func(k: String) -> String: return "%d model%s" % [int(n[k]), "" if int(n[k]) == 1 else "s"]
	if int(n["flier_cut"]) > 0:
		out.append("%s: %s stop short of a container or wall (Flying: may move through terrain, but may not end a move on it)" % [who, count.call("flier_cut")])
	if n.has("detour") and float(n["detour"]["shift_in"]) != 0.0:
		var shift := float(n["detour"]["shift_in"])
		out.append("%s sidesteps %s (%.1f\" %s)" % [who, "Unstable ruins" if bool(n["detour"]["ruins"]) else "Dangerous ground",
			absf(shift), "right" if shift > 0.0 else "left"])
	elif n.has("detour"):
		out.append("%s stops before %s" % [who, "Unstable ruins" if bool(n["detour"]["ruins"]) else "Dangerous Terrain"])
	if int(n["charge_cut"]) > 0:
		out.append("%s: %s stop at the %.0f\" charge band (Charge: move up to the band, or as close as possible)" % [who, count.call("charge_cut"), band_in])
	if bool(n["charge_torn"]):
		out.append("%s: out of Unit Coherency after the charge (Coherency: or as close as possible)" % who)
	if int(n["wall_kept"]) > 0:
		out.append("%s: %s stay on their own side of a wall (Charge: no moving through walls; Unit Coherency waits)" % [who, count.call("wall_kept")])
	if int(n["container_cut"]) > 0:
		out.append("%s: %s stop short of a container or wall (Terrain height: a base may not end its move on a container or its wall; Unit Coherency waits)" % [who, count.call("container_cut")])
	out.append_array(Array(n.get("lines", [])))   # the core mover's own lines (a regiment's Pivot)
	return out


## Why the core granted a move less than its band (inches), for the move record and the player's Auto line: the Difficult cap
## (GF / AoF Core Rules v3.6.1 p. 1) when it took length off, Unit Coherency (p. 1) when the whole unit stops sooner to stay together.
static func short_move_why(r: Dictionary, band_in: float) -> String:
	var from: Variant = (r["notes"] as Dictionary).get("shortened_from")
	# A marker order hands the door the whole band: what it was granted before terrain is the core's answer.
	var asked := float((r["notes"] as Dictionary).get("marker_band_in", band_in))
	var why: PackedStringArray = []
	if float(r["budget_in"] if from == null else from) + 0.01 < asked:
		why.append("difficult cap")
	if from != null:
		why.append("kept together (Unit Coherency)")
	return "core move door" if why.is_empty() else ", then ".join(why)


## Why a core move takes the Dangerous test (`dangerous_why` of the move record, the table's wording).
static func dangerous_why(n: Dictionary) -> String:
	var parts: Array = []
	if bool(n["goal_in_danger"]):
		parts.append("goal inside DANGEROUS ground")
	if bool(n.get("way_through_danger", false)):
		parts.append("the way to the marker leads through DANGEROUS ground (the way round is longer than the test is worth)")
	if bool(n["goal_in_unstable"]):
		parts.append("goal inside an Unstable ruin")
	if bool(n["stall_through"]):
		parts.append("stall through-plan (toll %.1f, cap %.1f)" % [float(n.get("stall_toll", float(n["dangerous_dice"]) / 6.0)),
			float(n.get("stall_cap", 1.0))])
	if int(n["stood"]) > 0:
		parts.append("stood in/at the field edge at start")
	if bool(n["debuff"]):
		parts.append("carries the Dangerous Terrain rule")
	return "; ".join(parts) if not parts.is_empty() else "route crossed despite avoidance"


## The "Place for me" button of `gu`'s fall lock: the core places the others; the lock lifts at the next End.
static func place_for_me(main, gu: GameUnit) -> void:
	if fall_pending(gu.unit_id):
		regroup(main, gu, _sessions[gu.unit_id]["fall_replace"])
		_refresh_card(main)


## Does `unit_id`'s open activation wait for the others to stand within 1 in of a model that fell (27c-2a)? Only the table
## that runs the activation holds a session, so only the owner sees the lock and the button.
static func fall_pending(unit_id: String) -> bool:
	return _sessions.has(unit_id) and (_sessions[unit_id] as Dictionary).has("fall_replace")


## Does a model of `gu` stand more than 1 in from its model `fell`, on the board as it stands now (a fresh capture: the
## player re-places after the step)? The core measures (`NmlCore.fall_replace_needed`); false when `fell` died.
static func fall_replace_needed(main, gu: GameUnit, fell: ModelInstance) -> bool:
	var slot := gu.get_alive_models().find(fell)
	var h := capture(main) if slot >= 0 else 0
	if h == 0:
		return false
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	var needed := bool(core.fall_replace_needed(h, gu.unit_id, slot))
	core.release(h)
	return needed


## The model of `gu` whose position the core's `to` moves (XZ, more than a millimetre), or null.
static func _moved_model(start_models: Array, gu: GameUnit, to: Array) -> ModelInstance:
	var rows: Array = start_models.filter(func(e: Dictionary) -> bool:
		return (e["model"] as ModelInstance).unit == gu and (e["model"] as ModelInstance).is_alive)
	for i in mini(rows.size(), to.size()):
		var at: Vector3 = rows[i]["at"]
		if Vector2(at.x - (to[i] as Vector3).x, at.z - (to[i] as Vector3).z).length() > 0.001:
			return rows[i]["model"]
	return null


## Reopening a finished block starts a new trail at the finished pose. Keep its earlier
## drops out of both the movement check and the reset. A rejoin still uses the round's drops.
static func _activation_entries(main, gu: GameUnit, unit_id: String) -> Array:
	var s: Dictionary = _sessions.get(gu.unit_id, {})
	var ledger: MoveLedger = main.move_trails.ledger
	var told: Array = s.get("told_drops", []).filter(func(e: Dictionary) -> bool: return e["unit"] == unit_id)
	if s.has("older_drops"):   # a cut step goes back, the move before the shot stands
		return (told + ledger.entries_for_unit(unit_id)).filter(func(e: Dictionary) -> bool: return not int(e.get("drop_id", -1)) in s["older_drops"])
	if s.has("block_tray") and _resolved_before(main, gu):
		return ledger.entries.slice(int(s["ledger_mark"])).filter(func(e: Dictionary): return e["unit"] == unit_id)
	return told + ledger.entries_for_unit(unit_id)


## One-core P3 step 32 (the snap-back answer): `gu` back where its open activation started. Every model that is still
## alive goes to its starting position and facing. Restore each tray before its members. The first take-back
## sends loose models individually. Each drop clears its chalk and ledger entries on both tables,
## then each regiment travels in one pose. Restore moved_round to its value before Start. No Ctrl+Z can undo a reset
## move, the transcript loses its placed inputs, and a non-empty `line` is ONE rule line (log + broadcast). The caller
## never runs it during a drag (O11 a); a unit without a session is a no-op.
static func reset_to_start(main, gu: GameUnit, line: String) -> void:
	if gu == null or not _sessions.has(gu.unit_id):
		return
	var s: Dictionary = _sessions[gu.unit_id]
	s.erase("dragged_while_shaken")
	back_rows(gu).map(func(row: Array) -> void: main.object_manager.walks.finish(row[0], true))
	var nodes: Array[Node3D] = []
	var at: Array[Vector3] = []
	var rot: Array[float] = []
	# Restore trays before their members, locally. Only loose models take the per-model
	# network path below. The other table gets the whole block once the drops are gone.
	var block: Array[Node3D] = []
	var block_at: Array[Vector3] = []
	var block_rot: Array[float] = []
	for row in back_rows(gu):
		var node: Node3D = row[0]
		if node is RegimentTray or node.get_parent() is RegimentTray:
			block.append(node)
			block_at.append(row[1])
			block_rot.append(row[2])
		else:
			nodes.append(node)
			at.append(row[1])
			rot.append(row[2])
	if not block.is_empty():
		UndoManager.MoveTakebackAction.new(block, block_at, block_rot, 0, gu.unit_id, gu.get_name(),
			-1, null, null, null).undo()
	var round_no: int = main.opr_army_manager.current_round
	var units: Array = s.get("began", [gu] + gu.get_attached_heroes())   # a joined hero's models record their drops under its own key
	var drops: Array = []   # [unit, drop id] of this round
	for u in units:
		for e in _activation_entries(main, gu, u.unit_id):
			var d := [u, int(e.get("drop_id", -1))]
			if int(e.get("round", -1)) == round_no and not drops.has(d):
				drops.append(d)
	if drops.is_empty():
		drops.append([gu, -1])   # nothing in the ledger: the models still go back (no drop has id -1: ids are msec stamps)
	var peer: int = main.network_manager.get_my_peer_id() if main.network_manager != null else 0
	var none: Array[Node3D] = []
	for d in drops:
		var u: GameUnit = d[0]
		var owner := int(u.unit_properties.get("player_id", 0))
		UndoManager.MoveTakebackAction.new(nodes if d == drops[0] else none, at, rot, owner, u.unit_id, u.get_name(),
			int(d[1]), main.move_trails, main.network_manager, null, peer, null).undo()
	for u in units:   # the stamp the other table reads (Entrenched, Artillery) goes back through the sync seam
		main._sync_unit_property(u, "moved_round", (s["moved_before"] as Dictionary).get(u.unit_id))
		main._sync_unit_property(u, "act_moved_round", (s.get("act_moved_before", {}) as Dictionary).get(u.unit_id))
		main.undo_manager.expire_move_takebacks(u.unit_id)
	s["transcript"] = (s["transcript"] as Array).filter(func(t: Dictionary) -> bool: return str(t.get("t", "")) != "placed")
	s.erase("drops")
	if not block.is_empty():
		RegimentTray.broadcast_poses(main.network_manager, s["start_own"])
	if not line.is_empty():
		main._log_rule_event(BattleLog.Category.MOVEMENT, line)


## A failed melee morale test can shake the charger after its drag. The compulsory separation is
## a placement, so only an ordinary drag accepted while Shaken counts here. Keep free drags as before.
static func moved_while_shaken(main, gu: GameUnit) -> bool:
	if not whole_unit_shaken(gu):
		return false
	if session_open(gu.unit_id) and on_move_path(main, gu) and not _sessions[gu.unit_id].get("dragged_while_shaken", false):
		return false
	return has_moved(main, gu)


## The activation a rejoin cut: its unit, the round, where Cancel would have put each model (by network id) and the move marks.
static var _cut: Dictionary = {}
## Running starts by unit instance. Each mark holds the table generations, round and guest arrival (-1 for host or offline).
static var _starts_running: Dictionary = {}
## Units whose cut line this table has already said (acting unit instance id): one line per cut.
static var _cut_said: Dictionary = {}
static var _host_cut: Dictionary = {}   # a guest: what the newest state of the host says of it
## The starts that the host has settled because their player was away or took too long to build. At the host by seat; a guest keeps the
## host's word of its own under 0 until its table stands: it does not settle that start again.
static var _settled: Dictionary = {}
static var _begun := 0   # counts the activations this player has started
## At the host: seat -> where that guest's newest activation began, in the same words. It outlives the guest's game.
static var _told_starts: Dictionary = {}
## The activations this player has ended: unit id -> [round, what the host had been told of it by then, the table it was on].
static var _ended: Dictionary = {}
## At a guest: the unit that has ended here while its player still chooses who acts next (Coordinate), also over a broken link.
static var choosing := ""
## The host waits this long, from the first loss it sees, for the player of an open activation; then its own table settles it.
const CUT_WAIT_S := 25.0
const BUILD_WAIT_S := 60.0   # the most a returned player's table may take, from the return of the link
static var _lost_since: Dictionary = {}   # seat -> msec of that first loss
enum { THERE, LOST, GONE }   # the player of a seat: their table stands, their link is broken, their time is over
static var _hosts_loss: Dictionary = {}   # the seats whose time runs because of the host's own link
static var settling: Dictionary = {}     # seat -> one of these, while `settle_cut` finishes its attack
const AttackRecord := preload("res://scripts/solo/attack_record.gd")
static var _follow_ups := 0   # what runs now outside a noted activation: its start rules, and the tests and questions its End leaves


## At the host a guest's activation is open until its End is here or the host has settled it, also while they are away.
static func work_is_open() -> bool:
	return _follow_ups > 0 or not (_told_starts.is_empty() and settling.is_empty() and ActionReservation.open_grant.is_empty())


static func followed_up(step: Callable) -> Variant:
	var table_no := _tables
	_follow_ups += 1
	var answer: Variant = await step.call()
	if _tables == table_no:   # a replaced table starts at zero
		_follow_ups -= 1
	return answer


## The host sends the same table again under an open activation: remember where it began. Another table (`gone`) forgets it.
## `told`: what the host knows of it. A guest whose game was closed meanwhile has no activation of its own to remember.
static func note_cut(main, gone: bool, told := {}) -> void:
	_host_cut = {} if gone else told
	if told.has("settled"):
		_settled[0] = told
	if gone:
		_cut = {}
		_settled = {}
		_told_starts = {}
		_ended = {}
		choosing = ""
		_lost_since = {}
		_hosts_loss = {}
		settling = {}
		AttackRecord._kept = {}
		return
	for id: String in _sessions:
		var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(id)
		if gu != null:
			_cut = _start_of(main, gu)


## Where `gu`'s open activation began and on which table, as it is kept beyond this table or this game.
static func _start_of(main, gu: GameUnit) -> Dictionary:
	var rows := {}
	for row in back_rows(gu):
		rows[int(row[0].get_meta("network_id", 0))] = row.slice(1)
	var s: Dictionary = _sessions[gu.unit_id]
	return {"unit": gu.unit_id, "nr": s["nr"], "round": main.opr_army_manager.current_round, "rows": rows,
		"moved_before": s["moved_before"], "act_moved_before": s["act_moved_before"], "told": s.get("told", 0),
		"table": s.get("table", []), "step": _last_move(gu).get("back", {})}


## A guest tells the host where its activation began, and again after each step of it (a release, an undo, an exit, dice that
## have landed): the count shows later whether the host has seen them all. `gu` null: its activation number `over` is over
## without an End. The number keeps a late word of one activation away from the next.
static func _tell_start(main, gu: GameUnit, over := 0) -> void:
	var start := _start_word(main, gu, over)
	if not start.is_empty():
		main.network_manager.send_command("activation_start", start, 1)


## What `_tell_start` says; {} where no host is told.
static func _start_word(main, gu: GameUnit, over := 0) -> Dictionary:
	if main == null or main.network_manager == null or not main.network_manager.follows_a_host():
		return {}
	var table := {"table": main.network_manager.table_number.stamp()}
	if gu != null:
		_sessions[gu.unit_id].merge(table.merged({"told": int(_sessions[gu.unit_id].get("told", 0)) + 1}), true)
	return ({"over": over} if gu == null else _start_of(main, gu)).merged(table)


static func tell_step(main) -> void:
	for id: String in _sessions:
		_book_step(main, main.opr_army_manager.get_game_unit_by_id(id))
		_tell_start(main, main.opr_army_manager.get_game_unit_by_id(id))


## `gu`'s mark is there at the host, or taken back at this table: nothing of its activation is open or to be told again.
static func forget_end(main, gu: GameUnit) -> void:
	var seat := int(gu.unit_properties.get("player_id", 0))
	var open: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(told_start(seat).get("unit", "")))
	if open == null or main._solo_combat_unit(open) == main._solo_combat_unit(gu):
		_forget_start(main, seat)
		_lost_since.erase(seat)
	if not main.network_manager.is_host:
		_ended.erase(gu.unit_id)


## The host keeps a guest's start; one for a table that is gone counts nothing.
static func on_start_told(main, start: Dictionary, seat: int) -> void:
	if start.has("settled") and not main.network_manager.is_host and main.save_manager.is_restore_in_flight():
		_settled[0] = start   # a table that stands has put its unit back itself: the word is too late
	if seat <= 0 or not main.network_manager.is_host or start.get("table") != main.network_manager.table_number.stamp():
		return
	if start.has("unit"):
		if start["unit"] != told_start(seat).get("unit"):
			_forget_start(main, seat)
			var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(start["unit"]))
			if gu != null:   # this table stands at that start now: a save on the way holds it, as for an own activation
				main.save_manager.note_activation_start(gu.get_name(), gu.unit_id)
		_told_starts[seat] = start
		_settled.erase(seat)
	elif told_start(seat).get("nr") == start.get("over"):
		_forget_start(main, seat)


static func _forget_start(main, seat: int) -> void:
	if not told_start(seat).is_empty():
		main.save_manager.note_activation_end()
		if not settling.has(seat):
			AttackRecord.close(main, seat)   # an attack whose end was never told is over with the activation
	_told_starts.erase(seat)


static func told_start(seat: int) -> Dictionary:
	return _told_starts.get(seat, {})


## What a full state says to the player of `seat`: their open start with its drops (a game that was opened again knows none), or that
## this table has settled it.
static func start_for(main, seat: int) -> Dictionary:
	var s: Dictionary = _told_starts.get(seat, _settled.get(seat, {}))
	var drops: Array = []
	for id: String in s.get("moved_before", {}) if main.move_trails != null else {}:
		drops.append_array(main.move_trails.ledger.entries_for_unit(id).map(func(e: Dictionary) -> Dictionary:
			return {"unit": id, "drop_id": e["drop_id"], "round": e["round"]}))
	return s.merged({"told_drops": drops})


## At the host: the player of `seat` has an activation open here, or this table finishes it for them.
static func seat_is_open(seat: int) -> bool:
	return _told_starts.has(seat) or settling.has(seat)


## The host has lost a player: the time runs for every seat that has an activation open and nobody there.
static func wait_for_lost(main) -> void:
	ActionReservation.player_lost(main)
	for seat: int in _told_starts:
		if main.network_manager.is_host and main._solo_peer_for_slot(seat) == 0:
			if settling.get(seat) == THERE: settling[seat] = LOST
			_wait_for_seat(main, seat)


## The host's own link stands again. A player who was there when it broke has lost nothing: their time begins now, and it ends
## for good when their table stands. For one who was lost before, the time has gone on.
static func host_is_back(main) -> void:
	for seat: int in _told_starts:
		if main._solo_peer_for_slot(seat) != 0:
			_lost_since[seat] = Time.get_ticks_msec()
			_hosts_loss[seat] = true


## A second loss in the same activation does not start the time again.
static func _wait_for_seat(main, seat: int) -> void:
	var since: int = _lost_since.get_or_add(seat, Time.get_ticks_msec())
	await main.get_tree().create_timer(maxf(0.0, CUT_WAIT_S - (Time.get_ticks_msec() - since) / 1000.0)).timeout
	if is_instance_valid(main) and _lost_since.get(seat) == since and main._solo_peer_for_slot(seat) == 0:
		await settle_cut(main, seat, true)


## A lost player's link stands again: they are there, and their table takes its time to build. One that has not reported when
## the longest time is over is settled as for a player who stays away.
static func wait_for_table(main, peer: int, attempt: int) -> void:
	await main.get_tree().create_timer(BUILD_WAIT_S).timeout
	if is_instance_valid(main) and main.network_manager.table_number.give_up(peer, attempt):
		var seat := int(main.network_manager.peer_to_slot.get(peer, 0))
		if seat > 0:
			main.network_manager.seat_is_settled(seat)
			await settle_cut(main, seat, true)


## The room is over: this table waits for nobody any more.
static func settle_all(main) -> void:
	ActionReservation.reset()
	for seat: int in _told_starts.keys():
		await settle_cut(main, seat, true)


## The round is to go on while a player is away: what the lost connection has left is settled first, as when their time is over. True: it was.
static func settle_away(main) -> bool:
	var gone: Array = _told_starts.keys().filter(func(seat: int) -> bool: return main._solo_peer_for_slot(seat) == 0)
	for seat: int in gone:
		await settle_cut(main, seat, true)
	return gone.any(func(seat: int) -> bool: return told_start(seat).is_empty())


## The host settles what a lost connection has left of `seat`'s activation, once: the player's table stands again, or they
## stay away. No die of an attack is recorded: the unit is back at its start. Otherwise this table finishes the attack; its
## player still has the End, and for one who stays away this table ends it. The Morale Tests for other wounds are taken.
static func settle_cut(main, seat: int, away: bool, still_choosing := "") -> void:
	var s := told_start(seat)
	var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(s.get("unit", "")))
	if _hosts_loss.erase(seat) and not away:
		_lost_since.erase(seat)
	if not away and not s.is_empty():   # their table has taken back what stood there: a figure that came back only here follows
		s.merge({"choosing": still_choosing, "late": SoloController.unit_gone(gu)}, true)
		if not s["late"] and not gu.is_activated: _step_back(main, gu, s)
	if settling.has(seat):   # a time that is over stays over, also when they come back now
		settling[seat] = GONE if away or settling[seat] == GONE else THERE
		return
	var table_no := _tables
	if not s.is_empty() and SoloController.unit_gone(gu) and _wounds_card_open(main, gu):   # its last figure may still be given back
		settling[seat] = GONE if away else THERE
		if not await _nothing_open(main, seat, gu, table_no): return
		away = settling[seat] == GONE
		settling.erase(seat)
		s = told_start(seat)
	if s.is_empty():
		AttackRecord.close(main, seat)
		return
	var made: bool = gu != null and (attack_landed(gu, main.opr_army_manager.current_round) or AttackRecord.attacked(main, seat) \
		or SoloController.unit_gone(gu) and int(s["round"]) == main.opr_army_manager.current_round)   # nobody of it is left to begin again
	if away:
		_settled[seat] = {"settled": s["unit"], "nr": s["nr"], "table": s["table"]}
		if main._solo_peer_for_slot(seat) != 0:   # there, but their table still builds
			main.network_manager.send_command("activation_start", _settled[seat], main._solo_peer_for_slot(seat))
	if not made and (away or s["unit"] != s.get("choosing")):   # at once: their player may begin and attack again while the tests below are taken
		_cut = s
		restart_cut(main)
		_forget_start(main, seat)
		_lost_since.erase(seat)
		AttackRecord.close(main, seat)
	if made:
		settling[seat] = GONE if away else THERE
		await AttackRecord.finish(main, seat, gu)
	for unit: GameUnit in main.opr_army_manager.get_all_game_units():
		var owed: Array = unit.unit_properties.get("morale_owed", [])
		if owed.is_empty() or int(owed[3]) != seat or _tables != table_no:
			continue   # another guest's action, still running, or another table
		main._sync_unit_property(unit, "morale_owed", null)
		if int(owed[0]) == main.opr_army_manager.current_round and not SoloController.unit_gone(unit):
			await run_wound_morale(main, unit, int(owed[1]), int(owed[2]), {"cause": "wounds before the lost connection"})
			if _tables != table_no:
				return
	if not made or not await _nothing_open(main, seat, gu, table_no): return
	away = away or settling.get(seat) == GONE   # back, and lost for good on the way
	s = told_start(seat)
	settling.erase(seat)
	AttackRecord.close(main, seat)
	var fallen := SoloController.unit_gone(gu)   # a dead unit has no End button after a rebuild: this table ends it for its player too
	if (away or s.get("late", false)) and not gu.is_activated:   # nobody else takes the step back
		_step_back(main, gu, s)
	if (away or fallen) and not gu.is_activated:
		gu.activate(1)
		main._log_rule_event(BattleLog.Category.GENERAL, "%s: %s, the activation ends with what has landed." % [gu.get_name(),
			"no model of it is left" if fallen else "its player is away"])
		var over: bool = not main.network_manager.is_multiplayer_active()   # asked once: the link may change under a card below
		main.network_manager.broadcast_unit_activation(gu)
		await main._on_remote_activation_updated(gu)   # forgets the start, not before: who comes back is told that the attack is open
		if over:   # the room is over: the turn moves on at this table alone
			await main.hotseat_record_activation(seat)
	elif away:   # the unit is spent already: no End comes for it any more
		forget_end(main, gu)


## Waits until nothing can change any more how `gu`'s activation ends: its player is back or away for good, and the wounds card on
## it is closed here. The End and the turn go out over the host's own link: they wait for it, or for the end of the room. False:
## nothing is left to settle, for the player's own End has arrived after all, or another table stands here now.
static func _nothing_open(main, seat: int, gu: GameUnit, table_no: int) -> bool:
	while _tables == table_no and told_start(seat).get("unit") == gu.unit_id and (settling.get(seat) == LOST \
			or _wounds_card_open(main, gu) or main._is_reconnecting and main.network_manager.table_number.known()):
		await main.get_tree().create_timer(0.2).timeout
	if _tables == table_no and told_start(seat).get("unit") != gu.unit_id:
		settling.erase(seat)
		AttackRecord.close(main, seat)
		return false
	return _tables == table_no


## This table's wounds card is open on a figure of `gu`, or of a Hero that has joined it.
static func _wounds_card_open(main, gu: GameUnit) -> bool:
	var card: WoundsDialog = main.radial_menu_controller.wounds_dialog if main.radial_menu_controller != null else null
	var unit: GameUnit = card.edited_unit() if card != null else null
	return unit != null and main._solo_combat_unit(unit) == main._solo_combat_unit(gu)


## A guest tells every table what `gu` was before its first wounds of this action, ahead of the wounds: after a lost connection
## the host knows whose Morale Test is owed. Returns the unit when this call wrote it.
static func _owe_morale(main, gu: GameUnit) -> GameUnit:
	var unit: GameUnit = main._solo_combat_unit(gu) if gu != null else null
	if unit == null or unit.unit_properties.has("morale_owed") or main.network_manager == null or not main.network_manager.follows_a_host():
		return null
	main._sync_unit_property(unit, "morale_owed",
		[main.opr_army_manager.current_round, SoloController.combined_alive(unit), main._solo_unit_wounds_now(unit), main.network_manager.get_my_player_slot()])
	return unit


## The table stands again, with the cut activation's unit where it had walked to. As after a load it begins again at its
## start: the walk is taken back at every table, before anybody can move onto that place. What it caused stays.
## `level_comes`: this room is Automatic, and the host's word on it is still on its way to this table.
static func restart_cut(main, level_comes := false) -> void:
	var own := _cut if _cut.get("table") == main.network_manager.table_number.stamp() else {}   # joined anew, it may be another table
	var hosts := _host_cut
	var chose := choosing
	_cut = {}
	_host_cut = {}
	choosing = ""
	if main.network_manager.follows_a_host():
		var word: Dictionary = _settled.get(0, {})
		_settled.erase(0)
		if word.get("table") == main.network_manager.table_number.stamp():
			var over := [word["settled"], word["nr"]]
			own = {} if [own.get("unit"), own.get("nr")] == over else own
			hosts = {} if [hosts.get("unit"), hosts.get("nr")] == over else hosts
	if not own.is_empty() and own["unit"] != hosts.get("unit"):   # the host never heard that this one has ended and the next has begun
		_restart(main, hosts)
	_restart(main, own if not own.is_empty() else hosts, chose, level_comes)


static func _restart(main, s: Dictionary, chose := "", level_comes := false) -> void:
	var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(s.get("unit", "")))
	var round_no: int = main.opr_army_manager.current_round
	if SoloController.unit_gone(gu) or gu.is_activated or int(s["round"]) != round_no \
			or int(gu.unit_properties.get("activation_started_round", -1)) != round_no:
		return   # nobody of it is left, or a Start the host never heard of: the unit has not begun
	# Only the End was lost: the host has seen every step, and it is still that table.
	if _ended.get(gu.unit_id) == [round_no, s.get("told"), main.network_manager.table_number.stamp()]:
		gu.activate(1)
		main.radial_menu_controller._update_activated_markers(gu)
		choosing = chose if chose == gu.unit_id else ""
		if not level_comes or choosing == "":
			choose_again(main, gu)
		return
	if attack_landed(gu, round_no) or AttackRecord.at_host or gu.unit_properties.has("embarked_in"):
		if not AttackRecord.at_host:
			_step_back(main, gu, s)
		return   # an attack that is made (`last_move_only`: End is left), and a unit aboard: its models lie on a tray
	if _put_back(main, gu, s) or not main.network_manager.is_host:   # the host only adds what the player's table has not taken back
		main._log_rule_event(BattleLog.Category.GENERAL, "%s: the activation restarts from its start." % gu.get_name())


## The step after a shot was open when the connection broke. Nothing of it is rolled before its End: it goes back to where it began, with
## its marks. Who comes back has the whole step again; for one who stays away there was none.
static func _step_back(main, gu: GameUnit, s: Dictionary) -> void:
	var step: Dictionary = s.get("step", {})
	if step.is_empty() or SoloController.unit_gone(gu) or gu.unit_properties.has("embarked_in"):
		return
	var went := _put_back(main, gu, step.merged({"told_drops": s.get("told_drops", [])}))
	for u: GameUnit in _who_began(main, step):
		main._sync_unit_property(u, "hit_and_run_round", step["stepped_before"].get(u.unit_id))
	if went: main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: the step after its shot was cut off and goes back to where it began." % gu.get_name())


## The squad and the Heroes it had when `s` was noted: one of them may have fallen since.
static func _who_began(main, s: Dictionary) -> Array:
	return s["moved_before"].keys().map(main.opr_army_manager.get_game_unit_by_id).filter(func(u: GameUnit) -> bool: return u != null)


## `gu` stands again where `s` says it began, at every table. False: it had not left.
static func _put_back(main, gu: GameUnit, s: Dictionary) -> bool:
	var here: Array = gu.get_alive_models_with_attached().filter(func(m: ModelInstance) -> bool:
		return m.node != null and s["rows"].has(int(m.node.get_meta("network_id", 0))))
	var trays := {}   # each block to its old front edge; its models ride on it in the ranks they have now
	for t: RegimentTray in RegimentTray.trays_of(here):
		var row: Array = s["rows"].get(int(t.get_meta("network_id", 0)), [])
		if not row.is_empty():
			var turned := Basis(Vector3.UP, row[1])
			trays[t] = Transform3D(turned, row[2] - turned.z * t.front_edge_offset(gu))
	var from: Array = here.map(func(m: ModelInstance) -> Array:
		var row: Array = s["rows"][int(m.node.get_meta("network_id", 0))]
		return [trays[m.node.get_parent()] * m.node.position, row[1]] if trays.has(m.node.get_parent()) else row)
	_sessions[gu.unit_id] = s.merged({"began": _who_began(main, s), "start_own": here, "start_pos": from.map(func(r: Array) -> Vector3: return r[0]),
		"start_trays": trays.keys().map(func(t: RegimentTray) -> Array: return [t, trays[t].origin, trays[t].basis.get_euler().y]),
		"start_rot": from.map(func(r: Array) -> float: return r[1]), "transcript": []})
	var left: bool = _who_began(main, s).any(func(u: GameUnit) -> bool: return _dropped(main, gu, u)) or back_rows(gu).any(func(row: Array) -> bool: return row[0].global_position.distance_to(row[1]) > 0.001 \
			or absf(angle_difference(row[0].rotation.y, row[2])) > 0.001)   # 1 mm, 0.06 degrees: a small turn alone goes back too
	if left:
		reset_to_start(main, gu, "")
	_sessions.erase(gu.unit_id)
	return left


## The rings of a choice that was open when the link broke stand again. Without one, or with nobody left to choose, the End
## alone is told again.
static func choose_again(main, gu: GameUnit) -> void:
	if choosing == "" or not main.hotseat_offer_coordinate(gu):
		choosing = ""
		main.network_manager.broadcast_unit_activation(gu)
		main._log_rule_event(BattleLog.Category.GENERAL, "%s has ended its activation: told again after the lost connection." % gu.get_name())


static func group_has_moved(main, host: GameUnit, rows: Array = []) -> bool:
	# A return walk restores the coordinates, but each drop belongs to the unit picked up.
	for member: GameUnit in [host] + host.get_attached_heroes():
		if has_moved(main, member, rows if member == host else []):
			return true
	return false


## Has `member` a drop of this round in the activation of `gu`?
static func _dropped(main, gu: GameUnit, member: GameUnit) -> bool:
	return _activation_entries(main, gu, member.unit_id).any(func(e: Dictionary) -> bool:
		return int(e.get("round", -1)) == main.opr_army_manager.current_round)


## Step 33: whether a model of `gu` moved this activation: more than the table's drop floor (0.1") from its start, or an
## entry of this round in the unit's ledger.
static func has_moved(main, gu: GameUnit, rows: Array = []) -> bool:
	if _dropped(main, gu, gu):
		return true
	for row in (start_rows(gu) if rows.is_empty() else rows):
		var p: Vector3 = (row[0] as Node3D).global_position
		if Vector2(p.x, p.z).distance_to(Vector2((row[1] as Vector3).x, (row[1] as Vector3).z)) * 39.3701 > 0.1:
			return true
	return false


## Step 32: the living models of `gu`'s activation (a joined hero's too) with where it started them,
## [[node, position, facing], ...]; `start_own` holds those models in the order of start_pos, set at the Start.
static func start_rows(gu: GameUnit) -> Array:
	var s: Dictionary = _sessions.get(gu.unit_id, {})   # no open activation (the game not started): no starts
	var out: Array = []
	for i in (s.get("start_own", []) as Array).size():
		var m: ModelInstance = s["start_own"][i]
		if m.is_alive and m.node != null and is_instance_valid(m.node):
			out.append([m.node, s["start_pos"][i], float(s["start_rot"][i])])
	return out


## Where "Reset and switch" puts the models: their start, or - once the unit left its transport inside this activation -
## the spots it left it on. The start itself stays: a shot and a charge still count the exit as this activation's move.
## A block's tray goes first: its figures are its children, it would take them along.
static func back_rows(gu: GameUnit) -> Array:
	var exit: Dictionary = (_sessions[gu.unit_id] as Dictionary).get("exit_spots", {})
	var trays := (_sessions[gu.unit_id].get("start_trays", []) as Array).filter(func(row: Array) -> bool: return is_instance_valid(row[0]))
	return (trays + start_rows(gu)).map(func(row: Array) -> Array: return [row[0]] + exit.get(row[0], row.slice(1)))   # a tray's row also holds its front edge


## Has `gu`'s open activation already made its move by leaving its transport?
static func exit_spent(gu: GameUnit) -> bool:
	return gu != null and _sessions.has(gu.unit_id) and (_sessions[gu.unit_id]["transcript"] as Array).has({"t": "exited"})


## The unit just left its transport: remember where (the way back never ends on the army tray). The session's board still has it on
## the tray, so the core gets it where it stands: its cast, its shot and its End are measured from there. Returns the start with the
## NEW places, for the host to keep: it goes out with the exit (`TransportExit.of`).
static func note_exit(main, gu: GameUnit, transport: GameUnit) -> Dictionary:
	if not _sessions.has(gu.unit_id):
		return {}
	var s: Dictionary = _sessions[gu.unit_id]
	var spots := {}
	for row in start_rows(gu):
		var n: Node3D = row[0]
		spots[n] = [n.global_position, n.rotation.y]
	var trays := RegimentTray.trays_of(gu.get_alive_models()).map(_tray_row)   # a block's tray goes back to the exit too
	s.merge({"exit_spots": trays.reduce(func(all: Dictionary, r: Array) -> Dictionary: return all.merged({r[0]: r.slice(1)}), spots),
		"exit_from": transport}, true)
	(s["transcript"] as Array).append({"t": "exited"})
	for e: Dictionary in s["start_models"]:
		e["at"] = spots.get(e["model"].node, [e["at"]])[0]
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	var h: int = core.stand_after_exit(int(s["handle"]), gu.unit_id, PackedVector3Array(spots.values().map(func(p: Array) -> Vector3: return p[0])),
			_block_drop_pose(main, gu))
	if h != 0:
		core.release(int(s["handle"]))
		s["handle"] = h
	elif AiActRecorder.rules_epoch >= 199:
		push_error("note_exit: the core does not take the place where %s left %s" % [gu.get_name(), transport.get_name()])
	return _start_word(main, gu)


static func start_mark(gu: GameUnit) -> Array:
	return _starts_running.get(gu.get_instance_id(), [])


## Whether `gu`'s own start is running on this table.
static func start_running(main, gu: GameUnit) -> bool:
	if gu == null:
		return false
	var stored: Array = _starts_running.get(gu.get_instance_id(), [])
	return stored.size() == 4 and int(stored[0]) == int(main._table_generation) and int(stored[1]) == _tables \
		and main.opr_army_manager.get_game_unit_by_id(gu.unit_id) == gu


## Marks the acting unit's start as running on this table; [] when its start already runs.
static func begin_start_mark(main, gu: GameUnit) -> Array:
	if gu == null:
		return []
	var key := gu.get_instance_id()
	if _starts_running.has(key):
		return []
	var guest: bool = main.network_manager != null and main.network_manager.is_multiplayer_active() and not main.network_manager.is_host
	var mark: Array = [int(main._table_generation), _tables, main.opr_army_manager.current_round, main._states_arrived if guest else -1]
	_starts_running[key] = mark
	return mark


## True while `mark` is the running start of `gu` on this very table and unit.
static func start_mark_live(main, gu: GameUnit, mark: Array) -> bool:
	return start_running(main, gu) and is_same(start_mark(gu), mark) and main.opr_army_manager.current_round == mark[2] \
		and (mark[3] < 0 or (main._states_arrived == mark[3] and main.network_manager != null and main.network_manager.is_multiplayer_active()))


## Release only this start, even if a different start already runs on the replacement table.
static func finish_start_mark(main, gu: GameUnit, mark: Array) -> bool:
	var live: bool = start_mark_live(main, gu, mark)
	if not live and gu != null and not mark.is_empty():
		if not start_running(main, gu):
			_say_cut(main, gu)
		elif main.battle_log != null:
			var why := "the round changed" if mark[2] != main.opr_army_manager.current_round else "the connection was lost"
			main.battle_log.log_event(BattleLog.Category.GENERAL, "%s cannot finish its activation start because %s." % [gu.get_name(), why])
	if gu != null and is_same(start_mark(gu), mark):
		_starts_running.erase(gu.get_instance_id())
	return live


## True when `unit` is not on this table any more: a load replaced it while something waited. Says so.
static func left_behind(main, unit: GameUnit) -> bool:
	if main.opr_army_manager.get_game_unit_by_id(unit.unit_id) == unit:
		return false
	_say_cut(main, unit)
	return true


## A load or Clear Table replaced the table while `unit`'s action or rule waited. This table only: the old one says nothing to the host any more.
static func _say_cut(main, unit: GameUnit, cast: Variant = null) -> void:
	if unit == null or _cut_said.has(unit.get_instance_id()):
		return
	if cast == null:
		cast = _sessions.get(unit.unit_id, {}).get("casting", {})
	if cast is Dictionary and bool((cast as Dictionary).get("ended", false)) and bool((cast as Dictionary).get("said", false)):
		return   # the host-gone line of this cast stands; a reset does not make it a replaced table
	_cut_said[unit.get_instance_id()] = true
	if main.battle_log != null:
		main.battle_log.log_event(BattleLog.Category.GENERAL, "%s's action is cut short and has no effect: the table was replaced" % unit.get_name())


## Closes every open session, and the next capture sends the game header again (a loaded game's units are not the
## header's). The store is static, so the game's lifecycle calls this: main's `_exit_tree` (quit to menu, which a new game
## follows) and its save load.
static func reset_all(main) -> void:
	_release_ring_board()
	_tables += 1
	sweep_cast_show(main)
	_follow_ups = 0
	_cast_token_live = 0
	ActionReservation.reset()
	for id in _sessions.keys():
		close_session(main, id, false)   # the host keeps where it began: this game may be closed before it goes back there
	if main != null and main.save_manager != null:
		main.save_manager.note_activation_end()   # P4.0-7 (D5): a reset (a load) ends the activation on the save side too
		main._solo_model_pick = {}   # an open pick is about the old table's models, whoever asked for it
	_announced.clear()
	_pending_results.clear()
	_starts_running.clear()
	_cut_said.clear()
	_ending.clear()   # step 69
	_charging = null
	_charge_landing = false   # a computer charge the old table was left in, and its actor
	_beat_actor = null
	_shooting = null
	AttackRecord.forget()
	_skip_post_melee = ""
	_pullback_band_in = 0.0
	_resolved.clear()   # one-core-beats/human-door
	_committed.clear()
	_resolved_unit.clear()
	if main != null and not replace_pick.is_empty() and main.object_manager.is_inside_tree():   # not when the whole table leaves
		main.object_manager.put_down(true)
	replace_pick.clear()
	if main != null and main.get("_leaving_tree") == true:
		push_pick = {}   # the rings leave with the table, no answer to deliver
	else:
		skip_push_pick()   # a live reset lets the waiter remove its rings
	last_target = null
	_fixes_due.clear()
	_put_right.clear()
	_ended_round = -1   # step 52c
	_ended_rows.clear()
	if main != null and is_instance_valid(main.solo_controller):
		main.solo_controller._core_header_done = false
		if int(main._solo_core_ai_h) != 0:   # step 42c: the AI body's capture dies with the game too
			var core: Object = main.solo_controller._core_node_ready()
			if core != null:
				core.release(int(main._solo_core_ai_h))
		main._solo_core_ai_h = 0
		CoreShadow.release(main)   # C-3


## Step 37 (O9, O15 (4)): the unit properties a Cancel-reachable one-time spend writes, each with the rule its line names.
## The Speed Feat latches are SoloController.speed_feat_flag(<feat name>) of the two once-per-game Quick rules; the
## Utility Buff stamp and the Precision Tag latch are table-local; `tag_markers` sits on the TAGGED enemy and travels.
const JOURNAL_KEYS := {
	"speed_feat_used_speed_feat": "Speed Feat",
	"speed_feat_used_speed_feat_aura": "Speed Feat Aura",
	"utility_buff_round": "Utility Buff",
	"precision_tag_used": "Precision Tag",
	"tag_markers": "Precision Tag",
	"teleport_used_this_activation": "",   # a placement's marks come back with the models; no rule line of their own
	"teleport_activation": "",
	"teleport_to": "",
}
const _NET := preload("res://scripts/network_manager.gd")
## Step 67 (R8): the unit_properties keys the tripwire never reports, each with why. Every other key is a gameplay key.
const TRIPWIRE_SKIP := {
	"moved_round": "the reset (step 32) restores it",
	"bounding_roll": "kept for the round, journal-exempt (step 83, O17 (b))",
	"dash_round": "end-of-activation Dash round stamp (once per round)",
	"display_suffix": "UI only: the ' (2)' disambiguator of the card and the node names",
	"dangerous_morale_pending": "M16: pending Dangerous-wound morale, cleared at the activation's end",
	"dangerous_morale_taken": "M16: final Dangerous-wound morale receipt for the round",
	"caster_pick": "the Caster Group pick is the owner's own choice and lock, no part of another unit's activation",
}
## Step 67: how many unit properties a Cancel found changed by a door the journal misses (tests and gates read it).
static var tripwire_hits := 0


## Step 37: JOURNAL_KEYS of EVERY game unit on the table (a spend can write on another unit), instance_id -> {key: value};
## a key the unit does not carry stays out of its row.
static func _journal_props(main) -> Dictionary:
	var out := {}
	for u in main.opr_army_manager.get_all_game_units():
		var row := {}
		for k in JOURNAL_KEYS:
			if u.unit_properties.has(k):
				row[k] = _copy(u.unit_properties[k])
		out[u.get_instance_id()] = row
	return out


## Step 67: every unit's spell records (a deep copy of main._solo_spell_mods; a unit without records stays out) and a
## deep copy of every unit's unit_properties (the tripwire's reference). Step 67b: every regiment block's width.
static func _journal_records(main) -> Dictionary:
	var mods := {}
	var all := {}
	for u in main.opr_army_manager.get_all_game_units():
		if main._solo_spell_mods.has(u.get_instance_id()):
			mods[u.get_instance_id()] = (main._solo_spell_mods[u.get_instance_id()] as Array).duplicate(true)
		all[u.get_instance_id()] = u.unit_properties.duplicate(true)
	var widths := {}
	for id in main.opr_army_manager.regiments:
		var reg: Regiment = main.opr_army_manager.regiments[id]
		if reg != null and is_instance_valid(reg.tray) and reg.tray is RegimentTray:   # a freed tray asked for its type ends an exported game
			widths[id] = (reg.tray as RegimentTray).frontage
	return {"mods": mods, "all": all, "widths": widths}


## Step 37 (Cancel, step 35): every JOURNAL_KEYS value that changed on ANY unit since `gu`'s Start is put back (erased
## when the unit did not carry it) - a wire-listed key through main._sync_unit_property (it reaches the other table), a
## table-local one by a direct write, as its spender wrote it - and one "<Unit>: <Rule> is unspent again." line per rule
## names the ACTING unit. The Utility Buff stamp is written on every human unit that opens a Shoot or Fight pick, rule or
## not (main._solo_apply_utility_buffs), so it names its rule only when the unit or a joined hero carries one.
## Step 67: then every unit's spell records as they were (stamps, wire and the save mirror follow; one line per removed
## record name not named yet) and its granted-rule overlay, in place. Last the tripwire: any OTHER key that differs from
## the Start (TRIPWIRE_SKIP aside) is reported (push_error, tripwire_hits) and left as it is. Nothing without a session.
static func undo_journal(main, gu: GameUnit) -> void:
	if gu == null or not _sessions.has(gu.unit_id):
		return
	var props: Dictionary = (_sessions[gu.unit_id]["journal"] as Dictionary).get("props", {})
	var rules: Array = []
	for u in main.opr_army_manager.get_all_game_units():
		if not props.has(u.get_instance_id()):
			continue
		var was: Dictionary = props[u.get_instance_id()]
		for k in JOURNAL_KEYS:
			var had := was.has(k)
			if had == u.unit_properties.has(k) and (not had or u.unit_properties[k] == was[k]):
				continue
			if _NET.is_syncable_unit_property(k):
				main._sync_unit_property(u, k, _copy(was[k]) if had else null)
			elif had:
				u.unit_properties[k] = _copy(was[k])
			else:
				u.unit_properties.erase(k)
			if JOURNAL_KEYS[k] != "" and not rules.has(JOURNAL_KEYS[k]) and (k != "utility_buff_round" or _carries_buff(u)):
				rules.append(JOURNAL_KEYS[k])
	var mods: Dictionary = _sessions[gu.unit_id]["journal"].get("mods", {})
	var all: Dictionary = _sessions[gu.unit_id]["journal"].get("all", {})
	var units: Array = main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return all.has(u.get_instance_id()))
	var records_changed := false
	for u: GameUnit in units:
		var now: Array = main._solo_spell_mods.get(u.get_instance_id(), [])
		var was: Array = mods.get(u.get_instance_id(), [])
		if now != was:
			for rec in now:
				if not was.has(rec) and not rules.has(str(rec["spell"])):
					rules.append(str(rec["spell"]))
			if was.is_empty():
				main._solo_spell_mods.erase(u.get_instance_id())
			else:
				main._solo_spell_mods[u.get_instance_id()] = was.duplicate(true)
			main._solo_refresh_spell_stamps(u)
			main._broadcast_spell_mods(u)
			records_changed = true
		main.core_overlay_restore(u, all[u.get_instance_id()])   # the granted-rule overlay, in place (main.gd)
	if records_changed:
		main._solo_mirror_spell_state()   # the save mirror (spell_records) follows the records
	var widths: Dictionary = _sessions[gu.unit_id]["journal"].get("widths", {})
	for id in widths:   # step 67b: a re-rank is undone as its own undo does it (layout, Regiment, key, the wire)
		var reg: Regiment = main.opr_army_manager.regiments.get(id)
		if reg != null and is_instance_valid(reg.tray) and (reg.tray as RegimentTray).frontage != int(widths[id]):
			UndoManager.FrontageAction.new(reg.tray, reg.game_unit, int(widths[id]), (reg.tray as RegimentTray).frontage,
				main.network_manager).undo()
	if rules.has("Utility Buff") and _carries_buff(gu, rules):
		rules.erase("Utility Buff")   # one line per spend: the record's line names the buff that was spent
	for u: GameUnit in units:
		var at_start: Dictionary = all[u.get_instance_id()]
		var keys := at_start.duplicate()
		keys.merge(u.unit_properties)
		for k in keys:
			var n: Variant = u.unit_properties.get(k)
			if TRIPWIRE_SKIP.has(k) or (typeof(n) == typeof(at_start.get(k)) and n == at_start.get(k)):
				continue
			push_error("cancel: %s.%s changed by an unjournaled door" % [u.get_name(), k])
			tripwire_hits += 1
	for rule in rules:
		main._log_rule_event(BattleLog.Category.GENERAL, "%s: %s is unspent again." % [gu.get_name(), rule])


## Step 37: a journaled Array or Dictionary is its own deep copy, at the Start and at every restore, so an in-place
## change of the live value never reaches the journal (every JOURNAL_KEYS value is a bool or an int on main today).
static func _copy(v: Variant) -> Variant:
	return v.duplicate(true) if v is Array or v is Dictionary else v


## Step 37: whether `u` or a hero joined to it carries a rule of the Utility Buff family (its stamp's line); step 67:
## with `named`, only a rule of one of those names (a record the Cancel removed names the buff that was spent).
static func _carries_buff(u: GameUnit, named: Array = []) -> bool:
	for m in [u] + u.get_attached_heroes():
		for e in RulesRegistry.unit_rules_of_primitive(m, "Utility Buff") if m is GameUnit else []:
			if named.is_empty() or named.has(str(e["name"])):
				return true
	return false


## Step 49 (N6 b): the units an activation touched - the actor and its joined chain (the host it joined, its attached
## heroes), then the target's chain; a null target = the actor side only. Each unit once. CC-13c: `extra` = further units the
## activation touched (`cast_touched`), each with its own joined chain, after the target's.
static func touched_units(main, actor: GameUnit, target: GameUnit = null, extra: Array = []) -> Array:
	var out: Array = main._solo_joined_chain(actor)
	for gu in main._solo_joined_chain(target):
		if not out.has(gu):
			out.append(gu)
	for x in extra:
		for gu in main._solo_joined_chain(x as GameUnit):
			if not out.has(gu):
				out.append(gu)
	return out


## CC-13c: the units the core-resolved casts of a report touched beyond the actor's chain and the volley's target: every cast's
## targets (a spell's wounds, a buff's record land there) and the units that paid its boost / interference tokens (their counts
## moved), each once, in plan order. [] for a report without casts. Pure.
static func cast_touched(report: Dictionary) -> Array:
	var out: Array = []
	for c in report.get("casts", []):
		var cast := c as Dictionary
		var units: Array = (cast.get("targets", []) as Array).duplicate()
		for key in ["boost_sources", "interference_sources"]:
			for src in cast.get(key, []):
				units.append((src as Dictionary).get("unit"))
		for u in units:
			if u is GameUnit and not out.has(u):
				out.append(u)
	return out


## Step 49 (N6 b): the RESULT of an activation on `units`, equal on both tables when they agree. Per unit (sorted by
## unit_id): id, Activated, [Shaken, Fatigued], and per model (sorted by model_index): wounds, alive and - for a LIVING model only -
## its X and Z in whole millimetres (positions travel as exact floats). A regiment unit's row carries two more elements
## after the models: its tray's yaw wrapped into one turn (0 <= yaw < 360000) in whole milli-degrees and the regiment's
## frontage; loose units keep the four-element row. Not in it: the height (each table probes its own surface) and a dead
## model's parking slot (it travels with the wound frame).
static func rows(units: Array) -> Array:
	var by_id := units.duplicate()
	by_id.sort_custom(func(a: GameUnit, b: GameUnit) -> bool: return a.unit_id < b.unit_id)
	var out: Array = []
	for gu: GameUnit in by_id:
		var models: Array = gu.models.duplicate()
		models.sort_custom(func(a: ModelInstance, b: ModelInstance) -> bool: return a.model_index < b.model_index)
		var ms: Array = []
		for m: ModelInstance in models:
			var at: Variant = null
			if m.is_alive and m.node != null and is_instance_valid(m.node):
				at = [roundi(m.node.global_position.x * 1000.0), roundi(m.node.global_position.z * 1000.0)]
			ms.append([m.model_index, m.wounds_current, m.is_alive, at])
		var row: Array = [gu.unit_id, gu.is_activated, [gu.is_shaken, gu.is_fatigued], ms]
		var reg := _regiment_of(gu)
		if reg != null and is_instance_valid(reg.tray):
			row.append(_yaw_mdeg(reg.tray.rotation.y))
			row.append(reg.frontage)
		out.append(row)
	return out


## Who is with whom at this table, one picture for both armies: Hero -> [the unit they name or "", then the units whose list
## names them, sorted]. Both sides of a join stand in it, so one that only one side names shows too.
static func joins(main) -> Dictionary:
	var out := {}
	var units: Array = main.opr_army_manager.game_units.values()
	units.sort_custom(func(a: GameUnit, b: GameUnit) -> bool: return a.unit_id < b.unit_id)
	for gu: GameUnit in units:
		if gu.is_attached():
			out[gu.unit_id] = [(gu.get_attached_to() as GameUnit).unit_id]
	for gu: GameUnit in units:
		for hero: GameUnit in gu.get_attached_heroes():
			out.get_or_add(hero.unit_id, [""]).append(gu.unit_id)
	return out


## The Heroes whom two pictures show in different places, then every unit that one of the two shows them with.
static func _apart(here: Dictionary, there: Dictionary) -> Array:
	var heroes: Array = (here.keys() + there.keys()).filter(func(id: Variant) -> bool: return str(here.get(id)) != str(there.get(id)))
	var out := {}
	for id: Variant in heroes:
		out[id] = true
	for id: Variant in heroes:
		for row: Variant in [here.get(id), there.get(id)]:
			for host: Variant in row if row is Array else []:
				if str(host) != "":
					out[host] = true
	return out.keys()


## The units of `ids` that this table knows.
static func _known(main, ids: Array) -> Array:
	return ids.map(func(id: Variant) -> GameUnit: return main.opr_army_manager.get_game_unit_by_id(str(id))) \
		.filter(func(gu: GameUnit) -> bool: return gu != null)


## A tray yaw in whole milli-degrees wrapped into one turn, so PI and -PI (or a global_position write that
## canonicalises the rotation) name the same facing.
static func _yaw_mdeg(yaw: float) -> int:
	return posmod(roundi(rad_to_deg(yaw) * 1000.0), 360000)


## The regiment a unit stands as, through its members' tray; null for a loose unit.
static func _regiment_of(gu: GameUnit) -> Regiment:
	for m: ModelInstance in gu.models:
		if m.node != null and is_instance_valid(m.node) and m.node.get_parent() is RegimentTray:
			var tray := m.node.get_parent() as RegimentTray
			if tray.has_meta("regiment") and tray.get_meta("regiment") is Regiment:
				return tray.get_meta("regiment") as Regiment
	return null


## Step 49 (N6 b): one hash of `rows(units)`.
static func digest(units: Array) -> String:
	return JSON.stringify(rows(units)).sha256_text()


## Step 50 (N6 b): the target of the shot of the activation that is ending - set by `human_shoot` (step 38), read and
## cleared by main's `core_activation_ended`, cleared at every Start and by `reset_all` too, so a cancelled or abandoned
## activation never hands its target on. Null = an End without an action (the actor side only).
static var last_target: GameUnit = null

## Whether a weapon rolled in the shot that set `last_target`, the core's answer. With no weapon in range or sight the activation
## is over as well, but the unit has not shot: no rule that follows a shot applies. A game from before epoch 151 has no such
## answer: there a shot counts, as it did when it was recorded.
static var last_volley_fired := false
## Step 50: unit_id -> the round in which THIS table ran and announced that unit's activation (step 52 reads it).
static var _announced: Dictionary = {}
## The units of those activations whose repair stands in this table's log.
static var _put_right: Dictionary = {}


## Step 50 (N6 b): after an activation of a core unit, or of a plain AI unit this table runs (step 42), in a room: one
## `activation_check` to every other table with the touched units, their digest and their rows (the rows let the
## receiver tell a sub-millimetre rounding split from a real difference, step 51). Nothing with the flag off, outside a
## room (solo, hotseat), in a Manual room, or for any other unit.
static func announce(main, actor: GameUnit, target: GameUnit = null, extra: Array = []) -> void:
	var nm = main.network_manager
	if actor == null or not applies(main) or nm == null or not nm.is_multiplayer_active():
		return
	if not is_core_unit(main, actor) and not resolved_by_core(main, actor) and not (main._solo_is_ai_unit(actor) and is_plain(actor)):
		return
	var round_no: int = main.opr_army_manager.current_round
	var touched := touched_units(main, actor, target, extra)
	var ids: Array = touched.map(func(gu: GameUnit) -> String: return gu.unit_id)
	_announced[actor.unit_id] = round_no
	_put_right.erase(actor.unit_id)
	nm.send_command("activation_check", {"unit": actor.unit_id, "units": ids, "round": round_no, "digest": at_rest(main.solo_controller, digest.bind(touched)),
		"rows": at_rest(main.solo_controller, rows.bind(touched)), "joins": joins(main), "retry": 0}, 0)


## Step 51: the checks that matched this table (read by the gates).
static var checks_ok := 0


## Step 51 (N6 b): another table's `activation_check`. Ignored with the flag off (a mixed room keeps playing as it is) and
## for another round. When our rows of the named units equal theirs - the hash, or else the rows with every position
## within 1 mm (two tables a hair either side of a half millimetre round apart) - it is silent (`checks_ok`). Else one
## `activation_mismatch` with OUR rows goes back to the sender alone (the winner pushes only what differs, step 52); this
## table changes nothing (O13 (b): the table that ran the activation wins). A unit unknown here is a mismatch. So is a Hero of
## either army who is with somebody else: the notice names them too, and the units they are with at either table.
static func on_check(main, payload: Dictionary, from_peer: int) -> void:
	if not applies(main):
		return
	var round_no := int(payload.get("round", -1))
	var asker := [from_peer, str(payload.get("unit", ""))]
	if int(payload.get("retry", 0)) >= 1:   # the repair is through: what it has not used of its permission ends here
		for key: String in _fixes_due.keys():
			if _fixes_due[key] == asker:
				_fixes_due.erase(key)
	var late: bool = round_no != int(main.opr_army_manager.current_round)
	if late and round_no != _ended_round:   # step 52c: never a silent drop
		checks_dropped += 1
		push_warning("CoreActivation.on_check: the check of %s for round %d came at round %d - not compared"
			% [payload.get("unit", ""), round_no, main.opr_army_manager.current_round])
		return
	var ids: Array = payload.get("units", [])
	var mine: Array = main.save_manager.with_standing_block(rows.bind(_known(main, ids)))
	if late:   # step 52c: this table ended round `round_no` before the check came - compare that round's result
		var by_id := ids.duplicate()
		by_id.sort()
		mine = by_id.map(func(id: Variant) -> Variant: return _ended_rows.get(str(id))).filter(func(r: Variant) -> bool:
			return r != null)
	var ours := JSON.stringify(mine).sha256_text()
	var apart := _apart(_ended_joins if late else joins(main), payload.get("joins") if payload.get("joins") is Dictionary else {})
	if apart.is_empty() and mine.size() == ids.size() and (ours == str(payload.get("digest", "")) or rows_match(mine, payload.get("rows"))):
		checks_ok += 1
		return
	if int(payload.get("retry", 0)) >= 1:   # step 52: the re-check after a push still differs - one line, no notice
		var gu0: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(payload.get("unit", "")))
		main._log_rule_event(BattleLog.Category.GENERAL, "%s: the tables still disagree - nothing more was changed."
			% (gu0.get_name() if gu0 != null else str(payload.get("unit", ""))))
		return
	var other_joins := not apart.is_empty()
	if other_joins:
		apart = apart.filter(func(id: Variant) -> bool: return not ids.has(id))
		ids = ids + apart
		mine += main.save_manager.with_standing_block(rows.bind(_known(main, apart)))
		_fixes_due["%d|joins|%d" % [from_peer, round_no]] = asker
	for id in ids:   # step 52: the Activated corrections this notice may bring back (sender, unit, round), each once
		_fixes_due["%d|%s|%d" % [from_peer, id, round_no]] = asker
	main.network_manager.send_command("activation_mismatch", {"unit": payload.get("unit", ""), "units": ids,
		"round": payload["round"], "theirs": payload.get("digest", ""), "ours": ours, "rows": mine,
		"other_joins": other_joins, "retry": int(payload.get("retry", 0))}, from_peer)


## Step 51: two `rows` lists are the same result when everything but the positions is equal and each living model's X and
## Z differ by at most 1 mm.
static func rows_match(ours: Array, theirs: Variant) -> bool:
	if not theirs is Array or (theirs as Array).size() != ours.size():
		return false
	for i in ours.size():
		var a: Array = ours[i]
		var b: Variant = theirs[i]
		if not b is Array or (b as Array).size() != a.size() or a.size() < 4:
			return false
		var br: Array = b as Array
		if a.slice(0, 3) != br.slice(0, 3) or a.slice(4) != br.slice(4) \
				or not br[3] is Array or (br[3] as Array).size() != (a[3] as Array).size():
			return false
		for j in (a[3] as Array).size():
			if not same_model(a[3][j], br[3][j]):
				return false
	return true


## Step 51: two model rows agree - index, wounds and alive equal, and a living model's X and Z within 1 mm.
static func same_model(a: Array, b: Variant) -> bool:
	return b is Array and (b as Array).size() == 4 and a.slice(0, 3) == (b as Array).slice(0, 3) and near(a[3], b[3])


## Step 51: two positions in whole millimetres within 1 mm per axis; both null (dead) agree too.
static func near(a: Variant, b: Variant) -> bool:
	if a == null or b == null:
		return a == null and b == null
	return b is Array and (b as Array).size() == 2 and absi(int(a[0]) - int(b[0])) <= 1 and absi(int(a[1]) - int(b[1])) <= 1


## Step 52 (O13 (b)): whether THIS table's state wins a mismatch on `unit_id`'s activation of round `round_no` - true iff
## this table ran and announced it (only a unit's owner moves it or rolls for it; an out-of-turn activation is undone
## before any check goes out).
static func wins(_main, unit_id: String, round_no: int) -> bool:
	return int(_announced.get(unit_id, -1)) == round_no


## Step 52 (O10, O13 (b)): another table reported a mismatch on an activation THIS table ran, with its rows. Push exactly
## what differs through today's paths - a wound frame per model whose wounds or life differ, one move and one rotation
## batch of the living models more than 1 mm off, a regiment's width when its frontage differs and its tray pose when
## the yaw or frontage differs (or a member moved or was lost), the Shaken or Fatigued marker that differs, and the activation flag as a
## correction (never the activation fact, which the room's turn gate would take for a new activation), the joins first - then the
## O15 (5) line and ONE re-check (retry 1), all to the reporter alone. A table that does not win does nothing: it waits for the push.
static func on_mismatch(main, payload: Dictionary, from_peer: int) -> void:
	var actor: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(payload.get("unit", "")))
	if not applies(main) or actor == null or int(payload.get("retry", 0)) != 0 \
			or not wins(main, actor.unit_id, int(payload.get("round", -1))):
		return
	main.network_manager.to_one(from_peer,   # a table that agrees is not to be moved, and may have gone on
		main.save_manager.with_standing_block.bind(_correct_activation.bind(main, actor, payload, from_peer)))


static func _correct_activation(main, actor: GameUnit, payload: Dictionary, from_peer: int) -> void:
	var nm = main.network_manager
	var theirs := {}
	for r in (payload.get("rows") if payload.get("rows") is Array else []):
		if r is Array and (r as Array).size() >= 4:
			theirs[str(r[0])] = r
	var units: Array = []
	var models: Array = []
	var moves: Array = []
	var turns: Array = []
	var poses := str(payload.get("other_joins")) == "true"   # the blocks close up as their Heroes change
	if poses:
		nm.send_command("correct_joins", {"joins": joins(main), "round": int(payload["round"])}, from_peer)
	for id in payload.get("units", []):
		var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(id))
		if gu == null:
			continue
		units.append(gu)
		models.append_array(gu.models)
		var their: Array = theirs.get(gu.unit_id, [gu.unit_id, null, null, []])
		var our: Array = rows([gu])[0]
		var reg := _regiment_of(gu)
		if reg != null and is_instance_valid(reg.tray) and our.size() > 5 \
				and (their.size() <= 5 or int(their[5]) != int(our[5])):
			nm.broadcast_regiment_frontage(gu.unit_id, reg.frontage)
			poses = true
		if reg != null and is_instance_valid(reg.tray) and our.size() > 4 \
				and (their.size() <= 4 or posmod(int(their[4]), 360000) != posmod(int(our[4]), 360000)):
			poses = true
		for mr: Array in our[3]:
			var m: ModelInstance = gu.get_model(int(mr[0]))
			var tr := _model_row(their[3], int(mr[0]))
			if tr.is_empty() or mr.slice(1, 3) != tr.slice(1, 3):
				nm.broadcast_model_wounds(m)
				poses = true   # who hears of a loss closes the ranks of the block: the places as they stand here follow
			if mr[3] != null and not near(mr[3], null if tr.is_empty() else tr[3]) and m.node.has_meta("network_id"):
				moves.append_array([int(m.node.get_meta("network_id")), m.node.global_position.x,
					m.node.global_position.y, m.node.global_position.z])
				turns.append_array([int(m.node.get_meta("network_id")), m.node.rotation.y])
		var marks: Array = their[2] if their[2] is Array and their[2].size() == 2 else [null, null]   # a unit unknown there has none
		if marks[0] != gu.is_shaken:
			nm.broadcast_unit_marker(gu, "ShakenMarker", gu.is_shaken)
		if marks[1] != gu.is_fatigued:
			nm.broadcast_unit_marker(gu, "FatiguedMarker", gu.is_fatigued)
		if their[1] != gu.is_activated:
			nm.send_command("correct_unit_activated", {"unit": gu.unit_id, "activated": gu.is_activated,
				"activation_round": gu.activation_round, "round": int(payload["round"])}, from_peer)
	if not moves.is_empty():
		nm.broadcast_move_batch(moves)
		nm.broadcast_rotation_batch(turns)
	if poses or not moves.is_empty():
		RegimentTray.broadcast_poses(nm, models)   # regiment members are tray children: the move batch cannot reach them
	var slot: int = int(actor.unit_properties.get("player_id", 1))
	var peer: int = main._solo_peer_for_slot(slot)
	var who: String = main._peer_display_name(peer) if peer != 0 and nm.player_names.has(peer) else main._solo_player_label(slot)
	var line := "%s: the tables disagreed after its activation - the state of %s was applied." % [actor.get_name(), who]
	if _put_right.has(actor.unit_id):
		nm.broadcast_log_event(BattleLog.Category.GENERAL, line)   # a second table asks: here it stands already
	else:
		_put_right[actor.unit_id] = true
		main._log_rule_event(BattleLog.Category.GENERAL, line)
	nm.send_command("activation_check", {"unit": actor.unit_id, "units": units.map(func(gu: GameUnit) -> String:
		return gu.unit_id), "round": int(main.opr_army_manager.current_round), "digest": digest(units),
		"rows": rows(units), "joins": joins(main), "retry": 1}, from_peer)


## Step 52: the row of model `index` in a reported list of model rows, or [] when the reporter has none.
static func _model_row(models: Variant, index: int) -> Array:
	for x in (models if models is Array else []):
		if x is Array and (x as Array).size() == 4 and int(x[0]) == index:
			return x
	return []


## Step 52: the corrections this table asked for, "<peer>|<unit_id>|<round>" for Activated and "<peer>|joins|<round>" for all
## joins -> [peer, the unit whose activation was checked]. Consumed on use, closed with that activation's second check or with
## the round.
static var _fixes_due: Dictionary = {}


## Step 52 (O10): the winner's activation flag of one unit, applied as a CORRECTION - set directly, the turn token
## untouched, no activation line, nothing re-broadcast; never counted as a new activation. Only one this table asked for:
## from the peer it sent the mismatch to, for a unit of that mismatch, in its round, once.
static func on_correct_activated(main, payload: Dictionary, from_peer: int) -> void:
	var gu: GameUnit = main.opr_army_manager.get_game_unit_by_id(str(payload.get("unit", "")))
	var key := "%d|%s|%d" % [from_peer, payload.get("unit", ""), int(payload.get("round", -1))]
	if not applies(main) or gu == null or not _fixes_due.erase(key):
		return
	gu.is_activated = bool(payload.get("activated", gu.is_activated))
	gu.activation_round = int(payload.get("activation_round", gu.activation_round))
	main.radial_menu_controller._update_activated_markers(gu)


## The winner's picture of all joins, applied as a correction under the same terms, in one go: every Hero whom it shows elsewhere
## leaves all lists and is where it says, then the blocks concerned let them go or take them in as after a loss. The places
## follow. One who is unknown here is not made up.
static func on_correct_joins(main, payload: Dictionary, from_peer: int) -> void:
	if not applies(main) or not payload.get("joins") is Dictionary \
			or not _fixes_due.erase("%d|joins|%d" % [from_peer, int(payload.get("round", -1))]):
		return
	main.object_manager.end_held_input()   # let go after the repair it would go back to where it was picked up
	var here := joins(main)
	var told: Dictionary = payload["joins"]
	var concerned := _known(main, _apart(here, told))
	for hero: GameUnit in concerned:
		if str(here.get(hero.unit_id)) == str(told.get(hero.unit_id)):
			continue   # a unit that is only named, or whose Hero stays
		var row: Array = told[hero.unit_id] if told.get(hero.unit_id) is Array else []
		hero.unit_properties["attached_to"] = null
		for gu: GameUnit in concerned:
			var list := gu.get_attached_heroes()
			list.erase(hero)
			if row.slice(1).has(gu.unit_id):
				list.append(hero)
			gu.unit_properties["attached_heroes"] = list
			if row.slice(0, 1).has(gu.unit_id):
				hero.unit_properties["attached_to"] = gu
		if hero.get_attached_to() == null and hero.source_data is OPRApiClient.OPRUnit:
			hero.source_data.join_to_unit = ""   # the capture derives joins from the list link: it must not re-join him
	for gu: GameUnit in concerned:
		var reg: Regiment = main.opr_army_manager.regiments.get(gu.unit_id)
		if reg != null and is_instance_valid(reg.tray):
			reg.tray.reform_from_unit(gu)
		main.radial_menu_controller._update_activated_markers(gu)
		main.radial_menu_controller._update_shaken_markers(gu)
		main.radial_menu_controller._update_fatigued_markers(gu)


## Step 52c: every unit's rows as round `_ended_round` ended - taken by `OPRArmyManager.advance_round` before it refreshes
## the units - so the check of a round's LAST activation, whose activation fact ends the round on the receiving table
## before the check is handled, is still compared against that round's result. Only where checks run (a room
## where the engine resolves, a live session): solo and hotseat pay nothing.
static var _ended_round := -1
static var _ended_rows: Dictionary = {}
static var _ended_joins: Dictionary = {}
## Step 52c: the checks this table could not compare (another round than the current or the one that just ended).
static var checks_dropped := 0


static func note_round_end(army) -> void:
	var main: Node = army.get_node_or_null("/root/Main") if army is Node else null
	if main == null or not applies(main) or main.network_manager == null or not main.network_manager.is_multiplayer_active():
		return
	_ended_round = int(army.current_round)
	_fixes_due.clear()   # a check of this round that comes later opens its own permission
	_ended_joins = joins(main)   # a unit deleted later takes its Hero out of it
	_ended_rows.clear()
	for gu in army.game_units.values():
		_ended_rows[(gu as GameUnit).unit_id] = at_rest(main.solo_controller, rows.bind([gu]))[0]


## An exit of the Dangerous door that skips the test (or the morale test it owes): nothing is rolled on the table. One
## battle-log line says what to do by hand, the census counts the hold (`legacy["held_dangerous"]` /
## `legacy["held_wound_morale"]`) under `reason`: no_tray, no_board, refused, empty_roll.
static func _hold_effect(main, unit: GameUnit, is_dangerous: bool, reason: String, text: String) -> void:
	var what := "Dangerous test" if is_dangerous else "morale test"
	if is_dangerous:
		HandWounds.ask(main, unit)
	main._log_rule_event(BattleLog.Category.COMBAT, "%s: resolve this %s by hand (%s)" % [unit.get_name(), what, text], true)
	note_legacy(main, "held_dangerous" if is_dangerous else "held_wound_morale", unit, [], reason)


## `session` = the open activation whose board takes the result (its handle is replaced); {} = a board captured for this step.
static func _step_effect(main, unit: GameUnit, is_dangerous: bool, core_opts: Dictionary, owner_label: String, session := {}) -> Dictionary:
	var cap: Dictionary = main._solo_capture_for_morale(unit) if session.is_empty() \
		else {"core": (main.solo_controller as SoloController)._core_node_ready(), "h": session["handle"]}
	var core: Object = cap["core"]; var h := int(cap["h"])
	if core == null or h == 0:
		_hold_effect(main, unit, is_dangerous, "no_board", "the rules core gave no board"); return {}
	var cite: String = OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))
	var start_models: Array = _start_models(main) if session.is_empty() \
		else (session["start_models"] as Array).filter(func(e: Dictionary) -> bool: return (e["model"] as ModelInstance).is_alive)   # its board holds the start
	var landed := {}; var supplied: Array = []; var choice := ""; var printed := 0; var r: Dictionary = {}; var table_no := _tables
	var cast_left: Variant = session.get("casting", {})
	for _step in 10:
		if _tables != table_no:
			_say_cut(main, unit, cast_left)
			if session.is_empty(): core.release(h)
			return {}
		r = core.step_dangerous(h, unit.unit_id, core_opts, supplied, choice) if is_dangerous else core.step_wound_morale(h, unit.unit_id, core_opts, supplied)
		for i in range(printed, (r.get("lines", []) as Array).size()):
			var line: Dictionary = r["lines"][i]
			var text := str(line["text"]).replace("{cite}", cite)
			# The core's chain casualty report uses the shoot log category even for terrain.
			var pooled_loss: bool = is_dangerous and str(line.get("rule", "")) == "shoot" \
				and main.opr_army_manager.regiments.has(unit.unit_id)
			if pooled_loss or str(line.get("rule", "")) in ["dangerous", "dangerous_wounds", "morale", "banner", "wound_alloc", "Caster Group"] or text.contains("is already Shaken") or text.contains("fights on alone"):
				main._log_rule_event(int(line["category"]), text, true, str(line.get("detail", "")))
			elif main.battle_log != null: main.battle_log.log_event(int(line["category"]), text, true)
		printed = maxi(printed, (r.get("lines", []) as Array).size())
		await land_step(main, unit, r.get("landings", []), start_models, landed)   # a regiment's through its pool (`_land_regiment`)
		var st := str(r.get("step", ""))
		if st == "need_choice":
			var id := str(r["id"]); var options: Array = r.get("options", [])
			var opt: String = await ask_who_tests(main, unit, id, options) if id.begins_with("hero_morale:") \
				else await main._owner_choice(unit, id, options, choice_purpose(id), int(r.get("wounds", 0)))
			if id.begins_with("wound_alloc:morale:"): core_opts["morale_alloc"] = opt if answer_fits(id, options, opt) else "auto"
			elif id.begins_with("wound_alloc:"): choice = opt if answer_fits(id, options, opt) else "auto"
			elif id.begins_with("feat:"): core_opts["protection"] = opt if answer_fits(id, options, opt) else "keep"
			else:
				core_opts["use_hero"] = opt != "unit"   # nobody answered: the Hero, for this test
				core_opts["ask_hero_morale"] = false
			continue
		if st != "need_roll": break
		var kind := str(r["kind"]); var tgt := int(r["target"])
		var meta: Array = {"dangerous": ["Dangerous terrain: %s (a 1 wounds)" % unit.get_name(), "Dangerous terrain test"],
			"regeneration": ["Regeneration: %s (%d+)" % [unit.get_name(), tgt], "Regeneration"],
			"fearless": ["Morale recovery die — Fearless (%d+)" % tgt, "Fearless recovery die"],
			"no_retreat": ["No Retreat self-wounds (1-%d = wound)" % (tgt - 1), "No Retreat self-wound dice"]}.get(kind,
			["Morale test: %s (%d+)" % [unit.get_name(), tgt], "morale test"])
		var faces: Variant = await main._owner_roll(unit, int(r["faces"]), tgt, kind, str(meta[0]), {"label": owner_label, "what": str(meta[1])})
		if faces == null: continue   # a gone table: the loop's head says the cut line
		main._solo_spend_once_kind(unit, r.get("spend_roles", []), str(r.get("keep_spell", "")))
		if faces.is_empty():
			if session.is_empty(): core.release(h)
			_hold_effect(main, unit, is_dangerous, "empty_roll", "the roll came back empty"); return r
		supplied.append(faces)
	r["rolled"] = supplied.size()
	if session.is_empty() or supplied.is_empty():   # nothing rolled: an open activation keeps its board
		if int(r.get("handle", 0)) != 0: core.release(int(r["handle"]))
		if session.is_empty(): core.release(h)
	elif int(r.get("handle", 0)) != 0:
		session["handle"] = int(r["handle"]); core.release(h)
	r.erase("handle")
	if str(r.get("step", "")) != "done":
		_hold_effect(main, unit, is_dangerous, "refused", "the rules core refused: %s" % str(r.get("reason", r.get("step", "no answer")))); return r
	if bool(r.get("morale_checked", false)) or bool(r.get("triggered", false)):
		var outcome := str(r.get("outcome", "passed"))   # the door landed the self-wounds / the rout and said the outcome
		if outcome != "routed":   # a routed chain the door landed is off the table already
			main._solo_apply_morale_outcome(unit, outcome, bool(r.get("already_shaken", false)), true)
	return r


## Standalone Dangerous Terrain test routed exclusively through `NmlCore.step_dangerous`.
static func run_dangerous(main, unit: GameUnit, dice: int, opts := {}) -> Dictionary:
	if unit == null or (dice <= 0 and not bool(opts.get("from_terrain", false))): return {}
	if main.dice_roller_control == null:
		_hold_effect(main, unit, true, "no_tray", "no dice tray"); return {}
	var reg = main.opr_army_manager.regiments.get(unit.unit_id) if main.opr_army_manager != null else null
	var ai: bool = main._solo_is_ai_unit(unit)
	var r: Dictionary = await _await_result("Dangerous terrain test", _step_effect.bind(main, unit, true, {
		"dice": dice, "wreck": bool(opts.get("wreck", false)),
		"unstable": bool(opts["unstable"]) if opts.has("unstable") else (main.solo_controller != null and main.solo_controller.take_unstable_cause(unit)),
		"cite": OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit)),
		"human_owner": reg == null and not dangerous_wound_probes(main, unit, []).is_empty(),
		"protection": "" if not ai and not main._solo_batch and choice_enabled("feat") and (not main.solo_ai_slots.is_empty() or main._solo_engine_automatic()) else "use",
		"check_morale": bool(opts.get("check_morale", false)), "rules_epoch": AiActRecorder.rules_epoch, "land": true,
		"use_hero": ai or bool(unit.unit_properties.get("hero_tests_morale", true)),
		"ask_hero_morale": not hero_morale_probes(main, unit).is_empty(),
		"walked": opts.get("walked", {}), "stepped": opts.get("stepped", {}),
	}, main._roller_label(unit), opts.get("session", {})))
	if str(r.get("step", "")) == "done":
		dangerous_core_runs += 1
		for d in r.get("delta", []):
			if main.opr_army_manager.game_units.has(d.unit):
				_land_feats(main, main.opr_army_manager.game_units[d.unit], d, {"Protection Feat": true})
				_land_growth(main, main.opr_army_manager.game_units[d.unit], d)
		var w := int(r.get("wounds_landed", 0))
		if r.has("regen_spent"):
			for member in [unit, unit.get_attached_to()] + unit.get_attached_heroes():
				if member == null:
					continue
				var spent: Array = []
				for row in r["regen_spent"]:
					if row[0] == member.unit_id:
						spent.append([row[1], row[2]])
				if not spent.is_empty():
					_land_buffs(main, member, {"buffs_spent": spent})
		elif bool(r.get("spent_regen_grant", false)):
			main._solo_mark_regen_grant_used(unit)
		if w > 0 and reg == null and unit.is_destroyed() and main.radial_menu_controller != null:
			for hu in unit.get_attached_heroes():
				if hu is GameUnit and (hu as GameUnit).get_alive_count() > 0:
					main.radial_menu_controller._update_shaken_markers(hu); main.radial_menu_controller._update_fatigued_markers(hu)
	return r


## What a manual resolution would spend. This needs no live board or dice tray.
static func surprise_hold_delta(bearer: GameUnit) -> Dictionary:
	if bearer == null:
		return {}
	return rules_core().surprise_hold_delta(bearer.get_alive_count(), bearer.has_special_rule("Surprise Attack"),
		bool(bearer.unit_properties.get("surprise_attack_used", false)))


## one-core-beats DOOR-1b: a Surprise Attack burst the table used to roll by hand (a human bearer the core did not resolve,
## an AI bearer the core did not take, a refused core call) through `NmlCore.step_surprise`: the core's own latch, target
## pick, burst die, saves, wounds and shooting-morale test. The burst dice are rolled by the bearer's side, saves /
## Regeneration / morale by the target's side (`_owner_roll`); `tag_target:<bearer>:Surprise Attack` is asked of the bearer's
## owner, `wound_alloc:<bearer>:<target>:surprise` and `hero_morale:<target>` of the target's (`_owner_choice`). The state the core leaves lands through
## `land_delta` (wounds, Shaken, the latch). A hold says one line and burns the latch (D19 (a): no second try).
static func run_surprise(main, unit: GameUnit) -> Dictionary:
	if unit == null or main.opr_army_manager == null or main.solo_controller == null:
		return {}
	var pending := {}
	for member in [unit] + unit.get_attached_heroes():
		var delta := surprise_hold_delta(member as GameUnit)
		if not delta.is_empty():
			pending[member] = delta
	if pending.is_empty():
		return {}
	return await _await_result("Surprise Attack", _run_surprise.bind(main, unit, pending))


static func _run_surprise(main, unit: GameUnit, pending: Dictionary) -> Dictionary:
	var hold := func(reason: String, text: String) -> void:
		for bearer in pending:
			_land_surprise(main, bearer, pending[bearer])
		main._log_rule_event(BattleLog.Category.COMBAT, "%s: resolve Surprise Attack by hand (%s)" % [unit.get_name(), text], true)
		note_legacy(main, "held_surprise", unit, [], reason)
	if main.dice_roller_control == null:
		hold.call("no_tray", "no dice tray"); return {}
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	var h := capture(main) if core != null else 0
	if h == 0:
		hold.call("no_board", "the rules core gave no board"); return {}
	var offers: Array = (tag_target_probes(main, unit, [{"t": "intent"}], h) + surprise_alloc_probes(main, unit, [])) \
		.filter(func(id: String) -> bool: return id.ends_with(":surprise") or id.ends_with(":Surprise Attack")) \
		+ feat_probes(main, unit, [{"t": "intent"}]).filter(func(id: String) -> bool: return id.begins_with("feat:protection:surprise:"))
	var answers := {}
	var supplied: Array = []
	var printed := 0; var table_no := _tables
	var start_models := _start_models(main)
	var landed := {}
	var r: Dictionary = {}
	for _step in 16:
		if _tables != table_no: _say_cut(main, unit); core.release(h); return {}
		r = core.step_surprise(h, unit.unit_id, offers, answers, supplied)
		var lines: Array = r.get("lines", [])
		for i in range(printed, lines.size()):
			var ln: Dictionary = lines[i]
			main._log_rule_event(int(ln.get("category", BattleLog.Category.COMBAT)), str(ln.get("text", "")), true, str(ln.get("detail", "")))
		printed = maxi(printed, lines.size())
		await land_step(main, unit, r.get("landings", []), start_models, landed)
		var st := str(r.get("step", ""))
		if st == "need_choice":
			var id := str(r["id"])
			var options: Array = r.get("options", [])
			var who: GameUnit = main.opr_army_manager.game_units.get(str(r.get("owner", "")), unit)
			var words: Dictionary = core.pick_card(h, id, options)
			var opt: String = await ask_who_tests(main, who, id, options) if id.begins_with("hero_morale:") \
				else await main._owner_choice(who, id, options, str(words.get("name", choice_purpose(id))), int(r.get("wounds", 0)), words)
			answers[id] = opt if answer_fits(id, options, opt) else ("keep" if id.begins_with("feat:") else "auto")
			continue
		if st != "need_roll":
			break
		var kind := str(r["kind"])
		var tgt := int(r["target"])
		var roller: GameUnit = main.opr_army_manager.game_units.get(str(r.get("owner_key", "")), unit)
		var what := "Surprise Attack hits: %d+" % tgt if kind == "surprise" else "%s (%d+) vs Surprise Attack" % [kind.capitalize(), tgt]
		var faces: Variant = await main._owner_roll(roller, int(r["faces"]), tgt, "attack" if kind == "surprise" else kind, what,
			{"label": main._roller_label(roller), "what": what})
		if faces == null: continue   # a gone table: the loop's head ends it
		if faces.is_empty():
			core.release(h); hold.call("empty_roll", "the roll came back empty"); return r
		supplied.append(faces)
	if str(r.get("step", "")) != "done":
		core.release(h)
		hold.call("refused", "the rules core refused: %s" % str(r.get("reason", r.get("step", "no answer")))); return r
	await land_delta(main, r.get("delta", []), start_models, landed)
	if int(r.get("handle", 0)) != 0:
		core.release(int(r["handle"])); r.erase("handle")
	core.release(h)
	surprise_core_runs += 1
	return r


## Core options of the deferred wound-triggered morale check, shared by the roll and the due question.
static func _wound_morale_opts(main, unit: GameUnit, alive_before: int, wounds_before: int, opts := {}) -> Dictionary:
	var ai: bool = main._solo_is_ai_unit(unit)
	return {
		"alive_before": alive_before, "wounds_before": wounds_before, "melee": bool(opts.get("melee", false)),
		"cause": str(opts.get("cause", "Dangerous terrain")), "rules_epoch": AiActRecorder.rules_epoch,
		"use_hero": ai or bool(unit.unit_properties.get("hero_tests_morale", true)),
		"ask_hero_morale": not hero_morale_probes(main, unit).is_empty(),
		"land": true, "human_owner": not morale_wound_probes(main, unit).is_empty(),
	}


## Deferred wound-triggered morale check routed exclusively through `NmlCore.step_wound_morale`.
static func run_wound_morale(main, unit: GameUnit, alive_before: int, wounds_before: int, opts := {}) -> Dictionary:
	if unit == null: return {}
	var r: Dictionary = await followed_up(_await_result.bind("morale test", _step_effect.bind(main, unit, false,
		_wound_morale_opts(main, unit, alive_before, wounds_before, opts), str(opts.get("owner", main._roller_label(unit))))))
	if str(r.get("step", "")) == "done": wound_morale_core_runs += 1
	return r
