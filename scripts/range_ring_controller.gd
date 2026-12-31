class_name RangeRingController
extends Node3D
## Per-model, base-anchored range rings ("auras"): a flat coloured ring at a chosen
## distance from a model's base edge, so a player reads 3"/6"/… at a glance without
## laying a ruler. Display-only (shows range, decides/enforces nothing) and LOCAL — not
## synced to other players and not written to the .nml save, exactly like the
## special-weapon rings whose flat-annulus + base-radius + player-colour logic this
## reuses (radial_menu_controller.gd). The ring is parented to the model node, so it
## follows the model automatically — no per-frame tracking.

# === Constants ===

const INCHES_TO_METERS: float = 0.0254
const RING_NODE_NAME: String = "RangeRing"
## The ranges the cycle steps through (inches). Index -1 = off.
const RING_RANGES_INCHES: Array[int] = [3, 6, 9, 12, 18, 24]
## Temporary spell-range preview ring: a SEPARATE node + colour from the persistent G rings, so
## previewing a spell's reach on hover never touches the player's cycled rings.
const SPELL_PREVIEW_NODE_NAME: String = "SpellRangePreview"
const SPELL_PREVIEW_COLOR: Color = Color(0.8, 0.53, 1.0, 0.75)  # purple, matches the spell colour
var _preview_inches := 0
var _preview_models: Array = []  # nodes currently showing a spell preview ring
## Custom minis without a player_id use this neutral colour.
const NEUTRAL_COLOR: Color = Color(0.6, 0.6, 0.65)
const DEFAULT_BASE_RADIUS_M: float = 0.016  # 32 mm base
const RING_Y: float = 0.005
const RING_SEGMENTS: int = 48
const RING_BAND_M: float = 0.004  # 4 mm visible band
const LABEL_FONT_SIZE: int = 22
const LABEL_PIXEL_SIZE: float = 0.001
const LABEL_OUTLINE: int = 6

# === Private variables ===

var _state: Dictionary = {}  # model_node (Node3D) -> index into RING_RANGES_INCHES (-1 = off)

# === Public: pure logic (unit-tested) ===

## Outer ring radius (metres) = base edge radius + range. Round bases use half the round
## size; oval bases use the averaged radius (same approximation as the special-weapon
## ring). Empty props → the default 32 mm base radius.
func base_radius_for_props(props: Dictionary) -> float:
	if props.get("base_is_oval", false) or props.get("base_is_square", false):
		var w: float = float(props.get("base_width_mm", 0))
		var d: float = float(props.get("base_depth_mm", 0))
		if w > 0.0 and d > 0.0:
			return ((w + d) / 4.0) * 0.001
	if props.has("base_size_round"):
		return (float(props["base_size_round"]) / 2.0) * 0.001
	return DEFAULT_BASE_RADIUS_M


func ring_outer_radius_for_props(props: Dictionary, range_inches: int) -> float:
	return base_radius_for_props(props) + float(range_inches) * INCHES_TO_METERS


func color_for_props(props: Dictionary) -> Color:
	if props.has("player_id"):
		return OPRArmyManager.army_color(int(props["player_id"]), NEUTRAL_COLOR)
	return NEUTRAL_COLOR


## Next index in the cycle: off (-1) → 0 → … → last → off.
func cycle_next_index(index: int) -> int:
	var next := index + 1
	return -1 if next >= RING_RANGES_INCHES.size() else next

# === Public: ring management ===

## Advance every given model's ring one step (off → 3 → 6 → … → 24 → off) and rebuild.
func cycle(model_nodes: Array) -> void:
	for node in model_nodes:
		if not is_instance_valid(node) or not node is Node3D:
			continue
		_set_range(node, cycle_next_index(_state.get(node, -1)))
	_place_labels(_state.keys())


## Set a model's ring to a specific range index (-1 = off) and (re)build the visual.
func set_range_for(model_node: Node3D, index: int) -> void:
	_set_range(model_node, index)
	_place_labels(_state.keys())


func _set_range(model_node: Node3D, index: int) -> void:
	if not is_instance_valid(model_node):
		return
	_clear_ring_node(model_node)
	if index < 0 or index >= RING_RANGES_INCHES.size():
		_state.erase(model_node)
		return
	_state[model_node] = index
	_build_ring(model_node, RING_RANGES_INCHES[index])


## Current ring range for a model in inches, or 0 if off.
func current_range_inches(model_node: Node3D) -> int:
	var idx: int = _state.get(model_node, -1)
	return RING_RANGES_INCHES[idx] if idx >= 0 else 0


func clear(model_node: Node3D) -> void:
	set_range_for(model_node, -1)


func clear_all() -> void:
	for node in _state.keys():
		if is_instance_valid(node):
			_clear_ring_node(node)
	_state.clear()


func active_count() -> int:
	return _state.size()

# === Private ===

## Show a temporary spell-range preview ring around the given caster model nodes (purple). Replaces
## any current preview; does NOT touch the persistent per-model G rings. range_inches <= 0 -> clears.
## Whether a spell-range preview ring is currently up (wave-1 tutorial poll seam).
func has_spell_preview() -> bool:
	return not _preview_models.is_empty()


func show_spell_preview(model_nodes: Array, range_inches: int) -> void:
	clear_spell_preview()
	if range_inches <= 0:
		return
	_preview_inches = range_inches
	for node in model_nodes:
		if is_instance_valid(node) and node is Node3D and not _preview_models.has(node):
			_build_preview_ring(node, range_inches)
			_preview_models.append(node)
	_place_labels(_preview_models, _preview_inches)


## Remove the spell-range preview ring(s).
func clear_spell_preview() -> void:
	for node in _preview_models:
		if is_instance_valid(node):
			var ex: Node = node.get_node_or_null(SPELL_PREVIEW_NODE_NAME)
			if ex:
				ex.free()
	_preview_models.clear()


func _build_preview_ring(model_node: Node3D, range_inches: int) -> void:
	var props := _props_of(model_node)
	var outer := ring_outer_radius_for_props(props, range_inches)
	var inner := maxf(0.001, outer - RING_BAND_M)
	var root := Node3D.new()
	root.name = SPELL_PREVIEW_NODE_NAME
	var ring := MeshInstance3D.new()
	ring.mesh = MovementRangeController.make_flat_ring_mesh(inner, outer, RING_SEGMENTS)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = SPELL_PREVIEW_COLOR
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.render_priority = 8  # above ground stains (1) / zones (2) / seize rings (3) — issue #82
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring.material_override = mat
	ring.position = Vector3(0, RING_Y, 0)
	root.add_child(ring)
	PhotoView.mark(ring)
	model_node.add_child(root)


func _build_ring(model_node: Node3D, range_inches: int) -> void:
	var props := _props_of(model_node)
	var outer := ring_outer_radius_for_props(props, range_inches)
	var inner := maxf(0.001, outer - RING_BAND_M)
	var color := color_for_props(props).lightened(0.25)
	color.a = 0.7

	var root := Node3D.new()
	root.name = RING_NODE_NAME

	var ring := MeshInstance3D.new()
	ring.name = "Ring"
	ring.mesh = MovementRangeController.make_flat_ring_mesh(inner, outer, RING_SEGMENTS)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.render_priority = 8  # above ground stains (1) / zones (2) / seize rings (3) — issue #82
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring.material_override = mat
	ring.position = Vector3(0, RING_Y, 0)
	root.add_child(ring)
	PhotoView.mark(ring)
	model_node.add_child(root)


## Same distance on different units (or unbound minis) still needs separate labels.
func _unit_key(model: Node3D) -> Object:
	if model.has_meta("game_unit") and model.get_meta("game_unit") is GameUnit:
		return model.get_meta("game_unit")
	if model.has_meta("model_instance"):
		var instance := model.get_meta("model_instance") as ModelInstance
		if instance and instance.unit is GameUnit:
			return instance.unit
	return model


func _place_labels(models: Array, preview_inches := 0) -> void:
	var bands := {}
	var root_name := SPELL_PREVIEW_NODE_NAME if preview_inches else RING_NODE_NAME
	for model: Node3D in models:
		var inches := preview_inches if preview_inches else current_range_inches(model)
		var units: Dictionary = bands.get_or_add(inches, {})
		units.get_or_add(_unit_key(model), []).append(model)
		var old := model.get_node(root_name).get_node_or_null("RangeLabel")
		if old:
			old.free()
		var leaving := _model_left.bind(model)
		if not model.tree_exiting.is_connected(leaving):
			model.tree_exiting.connect(leaving, CONNECT_ONE_SHOT)
	for inches in bands:
		for group in bands[inches].values():
			_label_band(group, inches, root_name)


func _model_left(model: Node3D) -> void:
	if _state.erase(model):
		_place_labels(_state.keys())
	if model in _preview_models:
		_preview_models.erase(model)
		_place_labels(_preview_models, _preview_inches)


## Local +Z faces the target. For a group use a rear diagonal, choosing the circle
## that reaches furthest in that direction so the number sits on the outer contour.
func _label_band(models: Array, range_inches: int, root_name: String) -> void:
	var owner: Node3D = models[0]
	var offset := Vector3.BACK * ring_outer_radius_for_props(_props_of(owner), range_inches)
	if models.size() > 1:
		var away := (owner.global_basis * Vector3(1, 0, -1)).normalized()
		var furthest := -INF
		for model: Node3D in models:
			var radius := ring_outer_radius_for_props(_props_of(model), range_inches)
			var local := (model.global_basis.inverse() * away).normalized() * radius
			var reach := model.to_global(local).dot(away)
			if reach > furthest:
				furthest = reach
				owner = model
				offset = local
	var label := Label3D.new()
	label.name = "RangeLabel"
	label.text = "%d\"" % range_inches
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED  # always readable regardless of facing
	label.no_depth_test = true
	label.render_priority = 9  # above ground stains (issue #82)
	label.pixel_size = LABEL_PIXEL_SIZE
	label.font_size = LABEL_FONT_SIZE
	label.modulate = SPELL_PREVIEW_COLOR if root_name == SPELL_PREVIEW_NODE_NAME else Color.WHITE
	label.outline_modulate = Color.BLACK
	label.outline_size = LABEL_OUTLINE
	label.position = offset + Vector3.UP * (RING_Y + 0.02)
	owner.get_node(root_name).add_child(label)
	PhotoView.mark(label)


func _clear_ring_node(model_node: Node3D) -> void:
	if not is_instance_valid(model_node):
		return
	var existing := model_node.get_node_or_null(RING_NODE_NAME)
	if existing:
		existing.free()  # immediate, so a same-call rebuild gets a clean node


## A model node's unit_properties (game_unit meta, or via model_instance.unit), or {}.
func _props_of(model_node: Node3D) -> Dictionary:
	var props: Dictionary = {}
	if model_node.has_meta("game_unit"):
		var gu = model_node.get_meta("game_unit")
		if gu is GameUnit and gu.unit_properties != null:
			props = gu.unit_properties
	if props.is_empty() and model_node.has_meta("model_instance"):
		var m = model_node.get_meta("model_instance")
		if m is ModelInstance and m.unit is GameUnit and m.unit.unit_properties != null:
			props = m.unit.unit_properties
	if props.is_empty():
		return {}
	# Anchor the rings to the model's ACTUAL base: a per-model Tough upgrade enlarges it.
	return OPRArmyManager.model_base_props(props, UnitUtils.get_model_instance(model_node))
