class_name BoardgenVenueVault
extends RefCounted
## The foundry vault's HERO wall (openspec/changes/small-tables-in-venues task 4.1): three bays of monumental pointed iron arches behind
## the board. Each bay is a pierced iron screen (shaders/venue_vault_web.gdshader: the arch opening and the spandrel rosettes cut out),
## a rib of iron segments along the arch, and a dark alcove behind it; iron pilasters between the bays carry a cap beam. The centre
## alcove holds the corroded coolant pipes that arch through it. Everything unshaded and shadowless like the rest of the venue.

const BAYS := 3
const DEPTH_M := 1.4   # the alcoves behind the screen
const PILASTER_M := Vector2(0.42, 0.5)   # width, depth (standing proud of the screen)
const SPRING_H := 2.3   # the arches' springing over the floor
const CAP_H := 4.55   # the cap beam's underside over the floor
const RIB_M := Vector2(0.14, 0.3)   # a rib segment's section: thickness, depth
const SEGMENTS := 14   # per arc
const TONE := {"screen": Color(0.085, 0.078, 0.072), "rib": Color(0.125, 0.115, 0.105), "alcove": Color(0.032, 0.03, 0.028), "pipe": Color(0.11, 0.07, 0.05)}


## The HERO wall of the vault under `room` (the venue's Room), the wall's plane at z = z0, the floor at floor_y, ceiling height h.
static func build(room: Node3D, x0: float, x1: float, z0: float, floor_y: float, h: float) -> void:
	var bay := (x1 - x0) / BAYS
	var half_span := (bay - PILASTER_M.x) * 0.5 - 0.1
	var radius := half_span * 1.7
	var ribs: Array = []
	for i in BAYS:
		var cx := x0 + bay * (i + 0.5)
		var web := MeshInstance3D.new()
		web.name = "Screen%d" % i
		var quad := QuadMesh.new()
		quad.size = Vector2(bay, CAP_H)
		web.mesh = quad
		web.position = Vector3(cx, floor_y + CAP_H * 0.5, z0)
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://shaders/venue_vault_web.gdshader")
		mat.set_shader_parameter("tone", TONE["screen"])
		mat.set_shader_parameter("size_m", quad.size)
		mat.set_shader_parameter("half_span", half_span)
		mat.set_shader_parameter("spring_h", SPRING_H)
		mat.set_shader_parameter("radius", radius)
		web.material_override = mat
		web.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		room.add_child(web)
		ribs.append_array(arch_points(cx, half_span, radius, floor_y + SPRING_H))
	_box(room, "AlcoveBack", Vector3(x1 - x0, h, 0.2), Vector3((x0 + x1) * 0.5, floor_y + h * 0.5, z0 - DEPTH_M - 0.1), TONE["alcove"])
	_box(room, "AlcoveFloor", Vector3(x1 - x0, 0.2, DEPTH_M), Vector3((x0 + x1) * 0.5, floor_y - 0.1, z0 - DEPTH_M * 0.5), TONE["alcove"])
	_box(room, "AlcoveRoof", Vector3(x1 - x0, 0.2, DEPTH_M), Vector3((x0 + x1) * 0.5, floor_y + CAP_H + 0.1, z0 - DEPTH_M * 0.5), TONE["alcove"])
	for i in BAYS + 1:   # pilasters, full height, standing proud of the screen and running back as the alcoves' side walls
		var px := x0 + bay * i
		_box(room, "Pilaster", Vector3(PILASTER_M.x, h, PILASTER_M.y + DEPTH_M), Vector3(px, floor_y + h * 0.5, z0 + PILASTER_M.y * 0.5 - DEPTH_M * 0.5), TONE["rib"])
	_box(room, "CapBeam", Vector3(x1 - x0, h - CAP_H, PILASTER_M.y), Vector3((x0 + x1) * 0.5, floor_y + (h + CAP_H) * 0.5, z0 + PILASTER_M.y * 0.5), TONE["screen"])
	_segments(room, "Ribs", ribs, Vector2(RIB_M.x, RIB_M.y), z0 + RIB_M.y * 0.5, TONE["rib"], BoxMesh.new())
	var pipe := CylinderMesh.new()
	pipe.top_radius = 0.09
	pipe.bottom_radius = 0.09
	pipe.radial_segments = 10
	var pipes: Array = []   # the centre alcove's coolant pipes: two lower, flatter arches inside it
	for k in 2:
		pipes.append_array(arch_points(x0 + bay * 1.5, half_span * (0.78 - 0.14 * k), half_span * 1.1, floor_y + SPRING_H - 0.25 - 0.3 * k))
	_segments(room, "CoolantPipes", pipes, Vector2(0.18, 0.18), z0 - DEPTH_M * 0.55, TONE["pipe"], pipe)


## The pointed arch over a span of 2 * half_span centred at cx, springing at y_spring: SEGMENTS points per arc, left foot to apex to right foot.
static func arch_points(cx: float, half_span: float, radius: float, y_spring: float) -> Array:
	var out: Array = []
	var c := radius - half_span   # the left arc's centre stands at cx + c, the right one's at cx - c
	var apex := acos(c / radius)
	for k in SEGMENTS + 1:   # the left arc, foot (angle PI) to apex
		var t := lerpf(PI, PI - apex, float(k) / SEGMENTS)
		out.append(Vector2(cx + c + radius * cos(t), y_spring + radius * sin(t)))
	for k in SEGMENTS + 1:   # the right arc, apex to foot (angle 0)
		var t := lerpf(apex, 0.0, float(k) / SEGMENTS)
		out.append(Vector2(cx - c + radius * cos(t), y_spring + radius * sin(t)))
	return out


## One MultiMesh of `mesh` (a unit box or a cylinder along y) stretched between consecutive points (a break where the arcs meet the feet).
static func _segments(room: Node3D, node_name: String, points: Array, section: Vector2, z: float, tone: Color, mesh: Mesh) -> void:
	var items: Array = []
	for k in points.size() - 1:
		if k % (SEGMENTS + 1) == SEGMENTS:
			continue   # from the left arc's apex to the right arc's foot: no segment
		var a: Vector2 = points[k]
		var b: Vector2 = points[k + 1]
		var along := Vector3(b.x - a.x, b.y - a.y, 0.0)
		var basis := Basis(along.normalized().cross(Vector3.BACK), along.normalized(), Vector3.BACK)
		basis = basis.scaled_local(Vector3(section.x, along.length() + 0.02, section.y)) if mesh is BoxMesh else basis.scaled_local(Vector3(section.x / 0.18, (along.length() + 0.02) / 2.0, section.y / 0.18))
		items.append({"xf": Transform3D(basis, Vector3((a.x + b.x) * 0.5, (a.y + b.y) * 0.5, z)), "colour": tone})
	var mmi := BoardgenKit.add_multimesh(room, node_name, mesh, items, false)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tone
	mat.disable_fog = true
	mmi.material_override = mat


static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color) -> void:
	BoardgenVenue._box(parent, box_name, size, at, tone)
