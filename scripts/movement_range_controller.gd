class_name MovementRangeController
extends Node3D
## Per-model movement reach indicator: two flat, base-anchored rings showing how far a
## model may move this turn — the inner Advance band and the outer Rush/Charge band — so a
## player can eyeball reach without a ruler. Display-only (shows reach, decides/enforces
## NOTHING — it never moves the model) and LOCAL: not synced to other players and not
## written to the .nml save, exactly like the base-anchored range rings whose flat-annulus +
## base-radius + player-colour logic this reuses. Each indicator is WORLD-ANCHORED at the
## model's position when shown (NOT parented to the model), so it stays put while the player
## drags the mini toward a band edge to judge its reach — no per-frame tracking.
##
## OPR core movement (Grimdark Future / Age of Fantasy): Advance = 6", Rush/Charge = 12".
## The core supplies the starting distances and the printed Fast and Slow changes even without an army book.

# === Constants ===

const INCHES_TO_METERS: float = 0.0254
const ROOT_NODE_NAME: String = "MovementRange"
## Custom minis without a player_id use this neutral colour.
const NEUTRAL_COLOR: Color = Color(0.6, 0.6, 0.65)
const DEFAULT_BASE_RADIUS_M: float = 0.016  # 32 mm base

const RING_Y: float = 0.004
const RING_SEGMENTS: int = 96
const RING_BAND_M: float = 0.004  # 4 mm visible band
const ADVANCE_ALPHA: float = 0.85
const RUSH_ALPHA: float = 0.4     # outer band dimmer so the two read apart
const LABEL_FONT_SIZE: int = 20
const LABEL_PIXEL_SIZE: float = 0.001
const LABEL_OUTLINE: int = 6

# === Private variables ===

var lesson_labels := false
var _active: Dictionary = {}  # model_node (Node3D) -> true while its indicator is shown
var _terrain_at := Callable() # the live overlay's type-at-point query, found once by node name

# === Public: pure logic (unit-tested) ===

## Base edge radius (metres) for a unit's props — round bases use half the round size, oval
## bases the averaged radius (same approximation as the range rings); empty props → 32 mm.
## STATIC + pure (reads only `props`): the static band pass (`_band_terrain`) reads it
## for the board's per-model fallback radius.
static func base_radius_for_props(props: Dictionary) -> float:
	if props.get("base_is_oval", false) or props.get("base_is_square", false):
		var w: float = float(props.get("base_width_mm", 0))
		var d: float = float(props.get("base_depth_mm", 0))
		if w > 0.0 and d > 0.0:
			return ((w + d) / 4.0) * 0.001
	if props.has("base_size_round"):
		return (float(props["base_size_round"]) / 2.0) * 0.001
	return DEFAULT_BASE_RADIUS_M


## The Advance + Rush/Charge distances (inches) for a unit, applying every movement-modifying
## rule it effectively carries. NML-1115: the bands read the unit's rule NAMES and the mechanics
## REGISTRY only — never the imported rule TEXT. The description pass that used to run first was
## the project's whole prose-divergence engine: it out-ranked the registry wherever the two
## disagreed, it fired on rules the unit did not carry (the transitive
## `_effective_rule_descriptions` pull), it braked the CARRIER with an enemy's penalty
## (Melee Shrouding #441, Speed Debuff NML-1122), and neither the Godot-free trainer nor the Rust
## core has that text at all — so every reading it produced was a table/trainer split, and an
## upstream text edit could change what the table plays without a commit. Aura- and item-granted
## rules still reach the bands, through the STRUCTURED path (`OPRArmyManager.expand_auras_of`
## stamps the granted rule NAME into special_rules).
## Returns advance, rush and charge distances, each clamped at zero.
## STATIC + pure (reads only `props`): so callers WITHOUT a live controller instance — the Solo AI
## when no MovementRangeController is injected — resolve Fast/Slow through this ONE band source
## instead of a hardcoded 6"/12" fallback (field-test finding 1: a Slow unit moved the full 6").
## The core compares the Ethereal stamp with the live serial. Only a supplied, nonempty board receives a trace.
## `applied` (DAT-16a): optional out-list that collects the carried rule names which WIDENED a band,
## in the same pass and order — callers write the rules-must-log line, never this pure function.
static func move_bands_for_props(props: Dictionary, applied: Array = []) -> Dictionary:
	var core := CoreActivation.rules_core()
	var reg_system := RulesRegistry.normalize_system(str(props.get("game_system", "")))
	var reg_faction := str(props.get("faction_folder", ""))
	var raw_rules := PackedStringArray()
	for r in props.get("special_rules", []):
		raw_rules.append(str(r))
	var names: PackedStringArray = core.movement_rule_names(raw_rules)
	var printed: Dictionary = core.printed_movement(reg_system, names)
	# Keep every lookup aligned with its name, including misses and repeated Aura aliases.
	var entries: Array[Dictionary] = []
	for rule_name: String in names:
		entries.append(RulesRegistry.lookup(reg_system, reg_faction, rule_name))
	var spell: Dictionary = props.get("spell_move_mod", {})
	var board: Dictionary = props.get("activation_board", {})
	var folded: Dictionary = core.registry_move_bands(names, printed, entries,
		int(props.get("teleport_activation", -1)), AiActRecorder.activation_serial, AiActRecorder.rules_epoch,
		int(spell.get("advance", 0)), int(spell.get("rush", 0)), _band_terrain(props, board), applied)
	if folded.is_empty():
		push_error("MovementRangeController.move_bands_for_props: NmlCore.registry_move_bands rejected movement input for %s"
			% str(props.get("name", "<unnamed>")))
		return {}
	if not board.is_empty() and not folded.band_trace.is_empty():
		board["band_trace"] = folded.band_trace
	for rule_name: String in folded.applied:
		applied.append(rule_name)
	var bands: PackedInt64Array = folded.bands
	return {"advance": int(bands[0]), "rush": int(bands[1]), "charge": int(bands[2])}


## Rules-must-log (DAT-16a): the carried rule names that actually WIDENED this unit's bands —
## exactly the names the same pass used, so the log can never invent a rule or miss one.
static func move_band_rule_names_for_props(props: Dictionary) -> Array:
	var applied: Array = []
	move_bands_for_props(props, applied)
	return applied


## Pack positions and radii once. The core samples only for eligible terrain rules.
static func _band_terrain(props: Dictionary, board: Dictionary) -> Dictionary:
	var sample_v: Variant = board.get("terrain_at")
	var sample: Callable = sample_v if sample_v is Callable else Callable()
	var positions: Array = board.get("positions", [])
	if not sample.is_valid() or positions.is_empty():
		return {}
	var radii: Array = board.get("radii", [])
	var fallback_r := base_radius_for_props(props)
	var rows := PackedFloat64Array()
	for i in range(positions.size()):
		var p: Vector3 = positions[i]
		rows.append_array([p.x, p.y, p.z, float(radii[i]) if i < radii.size() else fallback_r])
	return {"terrain_at": sample, "rows": rows, "fallback": fallback_r}


## The Advance/Rush bands (inches) for a model NODE — resolves its effective props (base upgrade +
## movement rules + auras) then computes the bands. Public entry for callers like the movement cap.
## B10: an unresolvable node is NAMED loudly instead of silently moving at the bare 6"/12" bands.
func bands_for_model(model_node: Node3D) -> Dictionary:
	var props := _props_of(model_node)
	if props.is_empty():
		push_warning("bands_for_model: no GameUnit resolved for '%s' — bare 6\"/12\" OPR bands in effect" % model_node.name)
	return _activation_bands(model_node, props)


## E3 (EPOCH_76_MOVE_FIXES): the unit's bands from all valid living models (`nodes`, `radii`); the core door
## `NmlCore.grounded_in_terrain` picks first-model (<76) vs strict-majority (>=76) by `AiActRecorder.rules_epoch`,
## while props come from the first node. The human's rings keep the one-node board of `bands_for_model`.
func bands_for_unit_board(nodes: Array, radii: Array, log_verdict := true) -> Dictionary:
	var props := _props_of(nodes[0])
	if props.is_empty():
		push_warning("bands_for_unit_board: no GameUnit resolved for '%s' — bare 6\"/12\" OPR bands in effect" % nodes[0].name)
	var sample := _terrain_sampler()
	if sample.is_valid():
		var positions: Array = []
		for n in nodes:
			positions.append((n as Node3D).global_position)
		props["activation_board"] = {"positions": positions, "radii": radii, "terrain_at": sample}
	var bands := move_bands_for_props(props)
	_flush_band_trace(props, log_verdict)
	return bands


## The bands the HUMAN sees and is capped to: bands_for_model plus Musician's +1" on every move band
## (army data 3.6 _common.json: the model and its unit move +1" on move actions) and the Bounding
## family's best D3 roll (Wolfborn: the unit may move up to D3" on activation). Kept out of
## bands_for_model itself because the AI adds the same inches on top of that call (musician_move_bonus_in,
## its own seeded Bounding roll in _act).
func ui_bands_for_model(model_node: Node3D) -> Dictionary:
	return _with_human_move_rules(bands_for_model(model_node), _game_unit_of(model_node))


static func _with_human_move_rules(bands: Dictionary, unit: GameUnit) -> Dictionary:
	return CoreActivation.rules_core().human_preview_bands(bands, SoloController.musician_move_bonus_in(unit), CoreActivation.bounding_worst_reach_in(unit))


## Outer radius (metres) of a band = base edge radius + the band distance.
func band_radius_for_props(props: Dictionary, band_inches: int) -> float:
	return base_radius_for_props(props) + float(band_inches) * INCHES_TO_METERS


func color_for_props(props: Dictionary) -> Color:
	if props.has("player_id"):
		return OPRArmyManager.army_color(int(props["player_id"]), NEUTRAL_COLOR)
	return NEUTRAL_COLOR

# === Public: indicator management ===

## Toggle the movement indicator on each given model (shown ⇄ hidden), independently.
func toggle(model_nodes: Array) -> void:
	for node in model_nodes:
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		if _active.has(node):
			clear(node)
		else:
			_build_indicator(node)
	if lesson_labels:
		_group_lesson_labels()


## Keep every model's ring. Label each distinct reach once per squad, away
## from the bottom edge and the open card in the movement lesson.
func _group_lesson_labels() -> void:
	var seen := {}
	for model in _active:
		var unit := _game_unit_of(model)
		if unit == null:
			continue
		if not seen.has(unit):
			seen[unit] = {}
		for label in _active[model].get_children():
			if label is Label3D:
				label.visible = not seen[unit].has(label.text)
				var radius := Vector2(label.position.x, label.position.z).length()
				label.position = Vector3(0, label.position.y, -radius).rotated(Vector3.UP, PI / 6.0)
				seen[unit][label.text] = true


func is_active(model_node: Node3D) -> bool:
	return _active.has(model_node)


func clear(model_node: Node3D) -> void:
	if _active.has(model_node):
		var root = _active[model_node]
		if is_instance_valid(root):
			root.queue_free()
		_active.erase(model_node)
		if lesson_labels:
			_group_lesson_labels()


func clear_all() -> void:
	for node in _active.keys():
		var root = _active[node]
		if is_instance_valid(root):
			root.queue_free()
	_active.clear()


func active_count() -> int:
	return _active.size()

# === Private ===

## The band computation WITH the per-activation board context: the model's current spot
## (activation start — the rings are shown before the player drags) against the live overlay
## sampler, so a terrain-gated band rule (Grounded Speed) answers the verdict the core answers
## (sim.rs grounded_speed_bonus_in). No overlay -> no board -> the verdict honestly reads false.
func _activation_bands(model_node: Node3D, props: Dictionary) -> Dictionary:
	var sample := _terrain_sampler()
	if sample.is_valid():
		props["activation_board"] = {"positions": [model_node.global_position], "terrain_at": sample}
	var bands := move_bands_for_props(props)
	_flush_band_trace(props)
	return bands


## The verdict trace into the battle log (main's _log_rule_event — the radial-menu climb),
## then wiped so the next model's evaluation starts clean. Silent without the channel.
func _flush_band_trace(props: Dictionary, log_verdict := true) -> void:
	var board: Dictionary = props.get("activation_board", {})
	var trace := str(board.get("band_trace", ""))
	board.erase("band_trace")
	if not log_verdict or trace.is_empty() or board.has("traced"):
		return
	board["traced"] = true
	var n: Node = self
	while n != null and not n.has_method("_log_rule_event"):
		n = n.get_parent()
	if n != null:
		var unit := str(props.get("name", ""))
		n._log_rule_event(BattleLog.Category.MOVEMENT, trace if unit.is_empty() else "%s — %s" % [unit, trace], false)


## The live overlay's type-at-point query, found once by node name (main owns the node; an
## injection would touch main.gd — this builder's brief leaves main.gd to its neighbours).
## Invalid without an overlay (headless/tests): the caller skips the board stamp.
func _terrain_sampler() -> Callable:
	if _terrain_at.is_valid():
		return _terrain_at
	if not is_inside_tree():
		return Callable()
	var overlay: Node = get_tree().root.find_child("TerrainOverlay", true, false)
	if overlay != null and overlay.has_method("get_terrain_at_world_position"):
		_terrain_at = Callable(overlay, "get_terrain_at_world_position")
	return _terrain_at


func _build_indicator(model_node: Node3D) -> void:
	var props := _props_of(model_node)
	var unit := _game_unit_of(model_node)
	var bands := _with_human_move_rules(_activation_bands(model_node, props), unit)
	var base_color := color_for_props(props)
	var main := get_parent()
	var spent := float(main.object_manager.spent_move_inches(model_node, unit)) if main != null and main.get("object_manager") != null else 0.0
	var root := Node3D.new()
	root.name = ROOT_NODE_NAME
	var separate_charge := int(bands["charge"]) != int(bands["rush"])
	if separate_charge:
		_add_band(root, props, maxf(0.0, float(bands["charge"]) - spent), base_color, RUSH_ALPHA, "Charge", model_node)
	_add_band(root, props, maxf(0.0, float(bands["rush"]) - spent), base_color, RUSH_ALPHA, "Rush" if separate_charge else "Rush/Charge", model_node)
	_add_band(root, props, maxf(0.0, float(bands["advance"]) - spent), base_color, ADVANCE_ALPHA, "Advance", model_node)
	add_child(root)
	root.global_position = model_node.global_position
	_active[model_node] = root
	var on_exit := _on_model_gone.bind(model_node)
	if not model_node.tree_exiting.is_connected(on_exit):
		model_node.tree_exiting.connect(on_exit, CONNECT_ONE_SHOT)


func _add_band(root: Node3D, props: Dictionary, dist_inches: float, base_color: Color, alpha: float, tag: String, model_node: Node3D = null) -> void:
	var base_r := base_radius_for_props(props)
	var outer := base_r + maxf(0.0, dist_inches) * INCHES_TO_METERS
	var ov: Object = _terrain_at.get_object() if _terrain_at.is_valid() else null
	var u := _game_unit_of(model_node) if model_node != null else null
	var radii: PackedFloat64Array = ov.sight().range_radii(Vector2(model_node.global_position.x, model_node.global_position.z), dist_inches * INCHES_TO_METERS, RING_SEGMENTS, u != null and (u.has_special_rule("Flying") or u.has_special_rule("Aircraft")), u != null and RulesRegistry.is_skirmish(u)) if model_node != null and dist_inches > 0.0 and ov != null and ov.has_method("sight") and ClassDB.class_exists("NmlSight") else PackedFloat64Array()
	var ring := MeshInstance3D.new()
	ring.name = "%sRing" % tag.replace("/", "")
	ring.mesh = make_flat_ring_mesh(maxf(0.001, outer - RING_BAND_M), outer, RING_SEGMENTS, radii, base_r)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(base_color.lightened(0.2), alpha)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring.material_override = mat
	ring.position = Vector3(0, RING_Y, 0)
	root.add_child(ring)
	var label := Label3D.new()
	label.name = "%sLabel" % tag.replace("/", "")
	label.text = ("%s %d\"" % [tag, int(roundf(dist_inches))]) if absf(dist_inches - roundf(dist_inches)) < 0.05 else ("%s %.1f\"" % [tag, dist_inches])
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.pixel_size = LABEL_PIXEL_SIZE
	label.font_size = LABEL_FONT_SIZE
	label.modulate = Color.WHITE
	label.outline_modulate = Color.BLACK
	label.outline_size = LABEL_OUTLINE
	label.position = Vector3(0, RING_Y + 0.02, base_r + float(radii[radii.size() / 4]) if radii.size() >= 4 else outer)
	root.add_child(label)


## A shown model left the tree (e.g. table clear): drop its now-orphaned world-anchored indicator.
func _on_model_gone(model_node: Node3D) -> void:
	clear(model_node)


## A model node's unit_properties (game_unit meta, or via model_instance.unit), or {}.
func _props_of(model_node: Node3D) -> Dictionary:
	var game_unit := _game_unit_of(model_node)
	if game_unit == null or game_unit.unit_properties == null:
		return {}
	# Anchor the bands to the model's ACTUAL base: a per-model Tough upgrade enlarges it (the mesh
	# stays natural-sized, but the base — and so the measuring edge — grows).
	var effective := OPRArmyManager.effective_base_props(game_unit.unit_properties, model_tough_of(model_node))
	# An unchanged base returns the unit's own dictionary. Keep the sampler and trace local to this query.
	if is_same(effective, game_unit.unit_properties):
		effective = effective.duplicate()
	# Fold in aura-granted movement rules from the rest of the combined unit, so a hero's "Swift
	# Aura" (which grants Swift to the whole unit) affects every model's reach — not just the
	# hero's (#79 aura).
	effective["rule_descriptions"] = _combined_unit_rule_descriptions(
		game_unit, effective.get("rule_descriptions", {}))
	return effective


## The GameUnit a model node belongs to (via the game_unit meta, or model_instance.unit), or null.
## B10: walks UP the parents too — a nested pickable child (mount part, proxy mesh) otherwise
## resolved nothing and the caller silently fell back to the bare 6"/12" bands, losing Fast/Slow.
func _game_unit_of(model_node: Node3D) -> GameUnit:
	var n: Node = model_node
	while n != null:
		if n.has_meta("game_unit"):
			var gu = n.get_meta("game_unit")
			if gu is GameUnit:
				return gu
		if n.has_meta("model_instance"):
			var m = n.get_meta("model_instance")
			if m is ModelInstance and m.unit is GameUnit:
				return m.unit
		n = n.get_parent()
	return null


## `own` rule descriptions merged with the AURA-granted rules of the OTHER members of `game_unit`'s
## combined unit (host + attached heroes). So a hero's "Swift Aura" reaches the unit's models, and
## a unit aura reaches its hero. Non-aura members contribute nothing (a hero's personal Fast won't
## leak to the unit). Own descriptions win on a key clash.
func _combined_unit_rule_descriptions(game_unit: GameUnit, own: Dictionary) -> Dictionary:
	var host: GameUnit = game_unit
	var attached_to = game_unit.unit_properties.get("attached_to", null)
	if attached_to is GameUnit:
		host = attached_to
	var members: Array = []
	if host != game_unit:
		members.append(host)
	for hero in host.unit_properties.get("attached_heroes", []):
		if hero is GameUnit and hero != game_unit:
			members.append(hero)
	var member_data: Array = []
	for m: GameUnit in members:
		member_data.append({
			"rules": m.unit_properties.get("special_rules", []),
			"descriptions": m.unit_properties.get("rule_descriptions", {}),
		})
	return merge_aura_descriptions(own, member_data)


## Merge AURA-granted rule descriptions from combined-unit members into `own`. Each member is
## {"rules": Array, "descriptions": Dictionary}; a member contributes its descriptions only if it
## carries an aura rule. Own keys are never overwritten. Static + pure for unit testing.
static func merge_aura_descriptions(own: Dictionary, members: Array) -> Dictionary:
	var merged: Dictionary = own.duplicate()
	for m in members:
		if not _has_aura_rule(m.get("rules", [])):
			continue
		var descriptions: Dictionary = m.get("descriptions", {})
		for key in descriptions:
			if not merged.has(key):
				merged[key] = descriptions[key]
	return merged


## True if any rule name marks an aura (name contains "aura"), e.g. "Swift Aura".
static func _has_aura_rule(rules: Array) -> bool:
	for r in rules:
		if "aura" in str(r).to_lower():
			return true
	return false


## The per-model Tough value (drives the enlarged base), 0 if none.
static func model_tough_of(model_node: Node3D) -> int:
	if model_node and model_node.has_meta("model_instance"):
		var m = model_node.get_meta("model_instance")
		if m is ModelInstance and m.properties != null:
			return int(m.properties.get("tough", 0))
	return 0


## Flat ring (annulus) mesh in the XZ plane between inner and outer radius (or per-ray `radii`
## from `base_r` when non-empty, for terrain-priced movement contours).
static func make_flat_ring_mesh(inner: float, outer: float, segments: int,
		radii: PackedFloat64Array = PackedFloat64Array(), base_r: float = 0.0, band_m: float = RING_BAND_M) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := radii.size() if not radii.is_empty() else segments
	for i in range(n):
		var a0 := TAU * i / n
		var a1 := TAU * (i + 1) / n
		var o0 := base_r + float(radii[i]) if not radii.is_empty() else outer
		var o1 := base_r + float(radii[(i + 1) % n]) if not radii.is_empty() else outer
		var ci0 := Vector3(cos(a0) * (maxf(0.001, o0 - band_m) if not radii.is_empty() else inner), 0, sin(a0) * (maxf(0.001, o0 - band_m) if not radii.is_empty() else inner))
		var co0 := Vector3(cos(a0) * o0, 0, sin(a0) * o0)
		var ci1 := Vector3(cos(a1) * (maxf(0.001, o1 - band_m) if not radii.is_empty() else inner), 0, sin(a1) * (maxf(0.001, o1 - band_m) if not radii.is_empty() else inner))
		var co1 := Vector3(cos(a1) * o1, 0, sin(a1) * o1)
		for v in [co0, ci0, ci1, co0, ci1, co1]:
			st.set_normal(Vector3.UP)
			st.add_vertex(v)
	return st.commit()
