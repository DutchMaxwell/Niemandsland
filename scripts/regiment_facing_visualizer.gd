class_name RegimentFacingVisualizer
extends Node3D
## Display-only facing aids for an Age of Fantasy: Regiments movement-tray block.
## Lives as a child of the RegimentTray, so its geometry follows the tray's transform
## rigidly — the tray's local +Z is the unit's facing (RegimentFormation puts the front
## rank toward +Z). Renders:
##   • a flat facing ARROW just ahead of the front rank (always visible), and
##   • four arcs bounded by 45° rays from the block corners (toggleable, KEY_F).
## The measure tool labels targets using the same corners. No game rule is enforced.

enum ArcQuadrant { FRONT, FLANK_RIGHT, REAR, FLANK_LEFT }

const RAY_LENGTH_M := 18.0 * 0.0254
const DASH_LENGTH_M := 0.012
const RAY_WIDTH_M := 0.0018
# Allow for single-precision roundoff when rotating world points into the tray frame.
const ON_RAY_EPS_M := 0.0000001

## Flat-on-the-table heights (mirrors the coherency visualizer's flat overlays).
const ARC_Y := 0.004    # the wide wedges sit lowest
const ARROW_Y := 0.006  # the arrow rides just above the wedges

## Facing arrow geometry (metres), measured from the front edge it is anchored to.
const ARROW_LENGTH_M := 0.025   # ~1" long chevron
const ARROW_HALF_WIDTH_M := 0.012
const ARROW_GAP_M := 0.004      # clearance between the front rank and the arrow base

## Overlay colours (front = cyan to match the facing arrow; flanks = amber; rear = red).
const COLOR_ARROW := Color(0.20, 0.85, 0.95, 0.85)
const COLOR_FRONT := Color(0.20, 0.85, 0.95, 0.20)
const COLOR_FLANK := Color(0.95, 0.70, 0.20, 0.16)
const COLOR_REAR := Color(0.90, 0.25, 0.25, 0.18)
const COLOR_RAY := Color(0.95, 0.95, 0.90, 0.85)

## Cosine tolerance so a target dead-on a quadrant boundary counts as the nearer arc
## despite float error in cos(half_angle) — ~0.08° at a 45° boundary, negligible.
const ARC_COS_EPSILON := 0.000001

# === Private state ===

var _arrow: MeshInstance3D = null
var _arcs: Array[MeshInstance3D] = []
var _turn_label: Label3D
var _rear: float

# === Public ===

## Local half width and half depth in metres. Adjacent wedges share a corner ray.
func rebuild(half_extents: Vector2) -> void:
	var showing := is_arc_visible()
	_clear()
	var directions: Array[Vector2] = [Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1), Vector2(-1, -1)]
	var colors := [COLOR_FRONT, COLOR_FLANK, COLOR_REAR, COLOR_FLANK]
	var rays := SurfaceTool.new()
	rays.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 4:
		var a := directions[i]
		var b := directions[(i + 1) % 4]
		var start := a * half_extents
		var end := b * half_extents
		var wedge := SurfaceTool.new()
		wedge.begin(Mesh.PRIMITIVE_TRIANGLES)
		_quad(wedge, start, start + a.normalized() * RAY_LENGTH_M,
				end + b.normalized() * RAY_LENGTH_M, end, ARC_Y)
		_add_arc_mesh(wedge, colors[i])
		_dashed_ray(rays, start, a.normalized())
	_add_arc_mesh(rays, COLOR_RAY)
	_arrow = _build_arrow(half_extents.y)
	add_child(_arrow)
	set_arc_visible(showing)
	_rear = -half_extents.y - 0.027
	if _turn_label:
		_turn_label.position.z = _rear


## The core owns the angle budget, including the accepted prefix of a refused move.
func show_turn(preview: Dictionary) -> void:
	if not preview.has("left_rad"):
		if _turn_label:
			_turn_label.hide()
		return
	if not _turn_label:
		_turn_label = MovementRangeController.range_label()
		_turn_label.name = "TurnRemaining"
		_turn_label.position = Vector3(0, ARROW_Y + 0.02, _rear)
		add_child(_turn_label)
	var degrees := roundi(rad_to_deg(preview.left_rad))
	_turn_label.text = "%d°" % degrees
	_turn_label.modulate = Color("ff544c") if degrees <= 0 or not preview.ok else Color("85efff")
	_turn_label.show()


## Show or hide the four arc quadrants. The facing arrow stays visible regardless.
func set_arc_visible(p_visible: bool) -> void:
	for arc in _arcs:
		if arc:
			arc.visible = p_visible


## Whether the arc quadrants are currently shown.
func is_arc_visible() -> bool:
	return not _arcs.is_empty() and _arcs[0].visible


## Pure facing test: is `point_xz` within the forward arc of a block at `apex_xz`
## facing `facing_xz` (any non-zero vector), with the given half-angle? Points at the
## apex count as inside. For a regiment with a footprint use classify_arc.
static func front_arc_contains(facing_xz: Vector2, apex_xz: Vector2,
		point_xz: Vector2, half_angle_rad: float) -> bool:
	var to_point := point_xz - apex_xz
	if to_point.length_squared() < 0.0000001:
		return true
	if facing_xz.length_squared() < 0.0000001:
		return false
	var cos_to := facing_xz.normalized().dot(to_point.normalized())
	return cos_to >= cos(half_angle_rad) - ARC_COS_EPSILON


## Match regiment::arc_of (AoF:R v3.6.1 p.5). In the block frame +X is its own
## left and +Z is forward. A front ray belongs to front, a rear ray to the flank.
static func classify_arc(facing_xz: Vector2, centre_xz: Vector2, point_xz: Vector2,
		half_extents: Vector2 = Vector2.ZERO) -> ArcQuadrant:
	if facing_xz.is_zero_approx():
		return ArcQuadrant.FRONT
	var facing := facing_xz.normalized()
	var delta := point_xz - centre_xz
	var lx := delta.cross(facing)
	var lz := delta.dot(facing)
	var side := maxf(absf(lx) - half_extents.x, 0.0)
	if lz - half_extents.y >= side - ON_RAY_EPS_M:
		return ArcQuadrant.FRONT
	if -lz - half_extents.y > side + ON_RAY_EPS_M:
		return ArcQuadrant.REAR
	return ArcQuadrant.FLANK_LEFT if lx > 0.0 else ArcQuadrant.FLANK_RIGHT


## Human-readable label for a quadrant (used by the measure tool).
static func quadrant_label(q: ArcQuadrant) -> String:
	match q:
		ArcQuadrant.FRONT:
			return "Front"
		ArcQuadrant.FLANK_RIGHT:
			return "Right Flank"
		ArcQuadrant.FLANK_LEFT:
			return "Left Flank"
		ArcQuadrant.REAR:
			return "Rear"
		_:
			return "?"

# === Private ===

func _clear() -> void:
	if _arrow and is_instance_valid(_arrow):
		_arrow.queue_free()
	for arc in _arcs:
		if arc and is_instance_valid(arc):
			arc.queue_free()
	_arrow = null
	_arcs.clear()


## Flat chevron arrowhead pointing +Z, its base anchored just ahead of the front rank.
func _build_arrow(front_z: float) -> MeshInstance3D:
	var base_z := front_z + ARROW_GAP_M
	var tip := Vector3(0.0, ARROW_Y, base_z + ARROW_LENGTH_M)
	var left := Vector3(-ARROW_HALF_WIDTH_M, ARROW_Y, base_z)
	var right := Vector3(ARROW_HALF_WIDTH_M, ARROW_Y, base_z)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.add_vertex(left)
	st.add_vertex(tip)
	st.add_vertex(right)

	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _overlay_material(COLOR_ARROW, true)
	return mi


func _quad(st: SurfaceTool, a: Vector2, b: Vector2, c: Vector2, d: Vector2, y: float) -> void:
	for p: Vector2 in [a, b, c, a, c, d]:
		st.add_vertex(Vector3(p.x, y, p.y))


func _dashed_ray(st: SurfaceTool, corner: Vector2, direction: Vector2) -> void:
	var offset := direction.orthogonal() * RAY_WIDTH_M * 0.5
	var t := 0.0
	while t < RAY_LENGTH_M:
		var a := corner + direction * t
		var b := corner + direction * minf(t + DASH_LENGTH_M, RAY_LENGTH_M)
		_quad(st, a + offset, b + offset, b - offset, a - offset, ARC_Y + 0.001)
		t += 2.0 * DASH_LENGTH_M


func _add_arc_mesh(st: SurfaceTool, color: Color) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _overlay_material(color)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	_arcs.append(mi)
	add_child(mi)


func _overlay_material(color: Color, on_top := false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.no_depth_test = on_top
	return material
