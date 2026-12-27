class_name LessonSquadPulses
extends Node
## A step owns its cues, independently of selection, range previews and unit boundaries.


func bind(runner: LessonRunner, armies: OPRArmyManager) -> void:
	runner.add_child(self)
	runner.step_changed.connect(_show_step.bind(armies))
	runner.chapter_completed.connect(_clear.unbind(1))
	runner.chapter_skipped.connect(_clear)
	runner.chapter_lost.connect(_clear)


func _clear() -> void:
	for ring in get_children():
		ring.free()


func _show_step(_index: int, _total: int, step: Dictionary, armies: OPRArmyManager) -> void:
	_clear()
	var tags: Array = step.get("pulse", [])
	if tags.is_empty():
		return
	for unit in armies.get_all_game_units():
		var tag := String(unit.unit_properties.get("lesson_tag", ""))
		if tag in tags:
			var ring := Ring.new()
			ring.name = "SquadPulse_" + tag
			add_child(ring)
			ring.follow(unit, HudTokens.CYAN if tag == tags[0] else HudTokens.AMBER)


class Ring extends MeshInstance3D:
	const PERIOD := 1.6
	const GAP := 0.012  # metres from base edge, outside the affiliation border
	const HALF_WIDTH := 0.003

	var _unit: GameUnit
	var _material := StandardMaterial3D.new()
	var _elapsed := 0.0
	var _bases := PackedVector3Array()

	func follow(unit: GameUnit, color: Color) -> void:
		_unit = unit
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_material.render_priority = UnitBoundaryVisualizer.BORDER_RENDER_PRIORITY + 1
		_material.albedo_color = color
		material_override = _material
		_process(0.0)

	func _process(delta: float) -> void:
		_elapsed += delta
		_material.albedo_color.a = 1.0 if UiMotion.reduced() else 0.7 + 0.3 * cos(TAU * _elapsed / PERIOD)
		var bases := PackedVector3Array()
		for model in _unit.get_alive_models():
			if is_instance_valid(model.node) and model.node.is_inside_tree():
				var pos := model.node.global_position
				bases.append(Vector3(pos.x, SoloController.model_base_radius_m(model), pos.z))
		visible = not bases.is_empty()
		if visible and bases != _bases:
			_bases = bases
			mesh = _outline()

	## Wrap the actual formation, including a lone leader or a unit that has taken losses.
	func _outline() -> ImmediateMesh:
		# A lone figure carries tokens beside its base, including the Archivist's spell count.
		var gap := 2.0 * RadialMenuController.TOKEN_RADIUS + 0.008 if _bases.size() == 1 else GAP
		var points := PackedVector2Array()
		for base in _bases:
			for i in UnitBoundaryVisualizer.HULL_SMOOTHING:
				var angle := TAU * i / UnitBoundaryVisualizer.HULL_SMOOTHING
				points.append(Vector2(base.x, base.z) + Vector2.from_angle(angle) * (base.y + gap))
		var hull := Geometry2D.convex_hull(points)
		var strip := ImmediateMesh.new()
		strip.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		var count := hull.size() - 1  # convex_hull repeats its first vertex
		for i in hull.size():
			var p := hull[i]
			var incoming := (p - hull[(i + count - 1) % count]).normalized()
			var outgoing := (hull[(i + 1) % count] - p).normalized()
			var offset := (incoming + outgoing).orthogonal().normalized() * HALF_WIDTH
			for edge: Vector2 in [p - offset, p + offset]:
				strip.surface_add_vertex(Vector3(edge.x, UnitBoundaryVisualizer.BOUNDARY_HEIGHT, edge.y))
		strip.surface_end()
		return strip
