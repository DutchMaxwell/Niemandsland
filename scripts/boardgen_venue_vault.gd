class_name BoardgenVenueVault
extends RefCounted
## The foundry vault's HERO wall (openspec/changes/small-tables-in-venues task 4.1): three bays of monumental pointed iron arches behind
## the board. Each bay is a pierced iron screen (shaders/venue_vault_web.gdshader: the arch opening and the spandrel rosettes cut out),
## a rib of iron segments along the arch, and a dark alcove behind it; iron pilasters between the bays carry a cap beam. The centre
## alcove holds the corroded coolant pipes that arch through it. Everything unshaded and shadowless like the rest of the venue.

const BAYS := 3
const DEPTH_M := 1.4   # the alcoves behind the screen
const PILASTER_M := Vector2(0.42, 0.5)   # width, depth (standing proud of the screen)
const SPRING_H := 1.2   # the arches' springing over the floor: low enough that the rose over the apex sits in the wide view (S3)
const CAP_H := 3.75   # the cap beam's underside over the floor
const RIB_M := Vector2(0.14, 0.3)   # a rib segment's section: thickness, depth
const SEGMENTS := 14   # per arc
const ROSE_R := 0.46   # the rose window over each arch: about 0.9 m across, as in the target
const ROSE_GAP := 0.1   # between the arch's apex and the rose's ring (the shader cuts it at the same place)
const ROSE_GLOW := Color(0.012, 0.011, 0.01)   # the rose's piercings: deep dark against the lit iron tracery, as in the target (whatever the bake puts behind)
const ARCH_RADIUS := 1.25   # the arcs' radius per half span: a pointed arch, not a lancet
const TONE := {"screen": Color(0.09, 0.092, 0.095), "rib": Color(0.13, 0.133, 0.137), "moulding": Color(0.17, 0.172, 0.176), "alcove": Color(0.075, 0.074, 0.072), "pipe": Color(0.11, 0.07, 0.05)}   # gunmetal iron; rust only on the pipes


## The HERO wall of the vault under `room` (the venue's Room), the wall's plane at z = z0, the floor at floor_y, ceiling height h.
static func build(room: Node3D, x0: float, x1: float, z0: float, floor_y: float, h: float) -> void:
	var bay := (x1 - x0) / BAYS
	var half_span := (bay - PILASTER_M.x) * 0.5 - 0.1
	var radius := half_span * ARCH_RADIUS
	var ribs: Array = []
	var frame := tympanum(bay, half_span, radius)
	for i in BAYS:
		var cx := x0 + bay * (i + 0.5)
		var web := MeshInstance3D.new()
		web.name = "Screen%d" % i
		var quad := QuadMesh.new()
		quad.size = Vector2(bay, CAP_H)
		web.mesh = quad
		web.position = Vector3(cx, floor_y + CAP_H * 0.5, z0)
		var mat := BoardgenVenue.surface(TONE["screen"], "metal_plate_02", 0.45, preload("res://shaders/venue_vault_web.gdshader"))
		mat.set_shader_parameter("size_m", quad.size)
		mat.set_shader_parameter("half_span", half_span)
		mat.set_shader_parameter("spring_h", SPRING_H)
		mat.set_shader_parameter("radius", radius)
		mat.set_shader_parameter("rose_r", ROSE_R)
		mat.set_shader_parameter("rose_gap", ROSE_GAP)
		mat.set_shader_parameter("rose_glow", ROSE_GLOW)
		for key: String in ["foil", "corner"]:
			mat.set_shader_parameter(key, frame[key])
		web.material_override = mat
		web.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		room.add_child(web)
		ribs.append_array(arch_points(cx, half_span, radius, floor_y + SPRING_H))
		ribs.append_array(arch_points(cx, half_span - 0.16, radius - 0.16, floor_y + SPRING_H))   # the inner moulding
		ribs.append_array(arch_points(cx, frame["outer_half"], frame["outer_radius"], floor_y + SPRING_H))   # the tympanum's frame
	_box(room, "AlcoveBack", Vector3(x1 - x0, h, 0.2), Vector3((x0 + x1) * 0.5, floor_y + h * 0.5, z0 - DEPTH_M - 0.1), TONE["alcove"], "metal_plate_02")
	_box(room, "AlcoveFloor", Vector3(x1 - x0, 0.2, DEPTH_M), Vector3((x0 + x1) * 0.5, floor_y - 0.1, z0 - DEPTH_M * 0.5), TONE["alcove"])
	_box(room, "AlcoveRoof", Vector3(x1 - x0, 0.2, DEPTH_M), Vector3((x0 + x1) * 0.5, floor_y + CAP_H + 0.1, z0 - DEPTH_M * 0.5), TONE["alcove"])
	for i in BAYS + 1:   # pilasters, full height, standing proud of the screen and running back as the alcoves' side walls
		var px := x0 + bay * i
		_box(room, "Pilaster", Vector3(PILASTER_M.x, h, PILASTER_M.y + DEPTH_M), Vector3(px, floor_y + h * 0.5, z0 + PILASTER_M.y * 0.5 - DEPTH_M * 0.5), TONE["rib"], "metal_plate_02")
	_box(room, "CapBeam", Vector3(x1 - x0, h - CAP_H, PILASTER_M.y), Vector3((x0 + x1) * 0.5, floor_y + (h + CAP_H) * 0.5, z0 + PILASTER_M.y * 0.5), TONE["screen"], "metal_plate_02")
	_segments(room, "Ribs", ribs, Vector2(RIB_M.x, RIB_M.y), z0 + RIB_M.y * 0.5, TONE["rib"], BoxMesh.new())
	_tracery(room, x0, bay, half_span, radius, floor_y, z0)
	# the transom over the tympanums' heads, under the cap beam: the frame of the tracery panels, as in the target
	_box(room, "Transom", Vector3(x1 - x0, 0.14, 0.18), Vector3((x0 + x1) * 0.5, floor_y + SPRING_H + float(frame["outer_h"]) + 0.09, z0 + 0.09), TONE["moulding"], "metal_plate_02")
	var pipe := CylinderMesh.new()
	pipe.top_radius = 0.09
	pipe.bottom_radius = 0.09
	pipe.radial_segments = 10
	var pipes: Array = []   # the centre alcove's coolant pipes: two lower, flatter arches inside it
	for b in BAYS:   # coolant pipes arching through every alcove (the centre one holds two)
		for k in (2 if b == 1 else 1):
			pipes.append_array(arch_points(x0 + bay * (b + 0.5), half_span * (0.78 - 0.14 * k), half_span * 1.1, floor_y + SPRING_H - 0.25 - 0.3 * k))
	_segments(room, "CoolantPipes", pipes, Vector2(0.18, 0.18), z0 - DEPTH_M * 0.55, TONE["pipe"], pipe)


## Where a bay's tracery sits (floor-relative, x from the bay's centre), shared by the screen's shader (it cuts the piercings) and the
## rings (they mould them): the outer pointed arch framing the tympanum (its foot at the pilaster, its apex just over the rose), the
## rose's centre, a cinquefoil each side of the opening's apex and one in each upper spandrel outside the frame. Vector3(x, y, r).
static func tympanum(bay: float, half_span: float, radius: float) -> Dictionary:
	var apex := SPRING_H + sqrt(radius * radius - (radius - half_span) * (radius - half_span))
	var rose_y := apex + ROSE_GAP + ROSE_R
	var oa := bay * 0.5 - PILASTER_M.x * 0.5 - 0.02
	var oh := rose_y + ROSE_R + 0.2 - SPRING_H
	var orad := (oh * oh + oa * oa) / (2.0 * oa)   # the radius whose pointed arch over 2 * oa reaches height oh
	var width := func(r: float, a: float, y: float) -> float: return sqrt(maxf(r * r - pow(y - SPRING_H, 2.0), 0.0)) - (r - a)   # half width at height y
	var fy := apex - 0.15
	var fin: float = width.call(radius, half_span, fy)
	var fout: float = width.call(orad, oa, fy)
	var cy := SPRING_H + oh * 0.78   # high in the spandrel, where the frame has drawn in
	var cin: float = width.call(orad, oa, cy)
	return {"apex": apex, "rose_y": rose_y, "outer_half": oa, "outer_radius": orad, "outer_h": oh,
		"foil": Vector3((fin + fout) * 0.5, fy, clampf((fout - fin) * 0.5 - 0.07, 0.0, 0.15)),
		"corner": Vector3((cin + oa) * 0.5, cy, clampf((oa - cin) * 0.5 - 0.06, 0.0, 0.15))}


## Iron rings moulding the screen's piercings (the shader cuts the holes; these give them depth and a lit edge): the rose's outer ring
## and the ring round its quatrefoil, and a ring round every cinquefoil; one MultiMesh for the wall.
static func _tracery(room: Node3D, x0: float, bay: float, half_span: float, radius: float, floor_y: float, z0: float) -> void:
	var ring := TorusMesh.new()
	ring.inner_radius = 0.8
	ring.outer_radius = 1.0
	ring.rings = 16
	ring.ring_segments = 6
	var items: Array = []
	var spots := tympanum(bay, half_span, radius)
	var moulding := func(at: Vector2, r: float, depth: float) -> Dictionary:
		return {"xf": Transform3D(BoardgenVenue.turned(Vector3.RIGHT, PI * 0.5, Vector3(r, depth, r)), Vector3(at.x, at.y, z0 + 0.03)), "colour": TONE["moulding"]}
	for b in BAYS:
		var cx := x0 + bay * (b + 0.5)
		var rose := Vector2(cx, floor_y + spots["rose_y"])   # the rose window over the arch, as the shader cuts it
		items.append(moulding.call(rose, ROSE_R, 0.07))
		items.append(moulding.call(rose, ROSE_R * 0.8, 0.045))
		for key: String in ["foil", "corner"]:
			var f: Vector3 = spots[key]
			if f.z > 0.04:
				for sx in [-1, 1]:
					items.append(moulding.call(Vector2(cx + sx * f.x, floor_y + f.y), f.z * 1.18, 0.035))
	BoardgenKit.add_multimesh(room, "Tracery", ring, items, false).material_override = BoardgenVenue.surface(TONE["moulding"], "metal_plate_02", 0.45)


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
	BoardgenKit.add_multimesh(room, node_name, mesh, items, false).material_override = BoardgenVenue.surface(tone, "rusty_metal_02" if node_name == "CoolantPipes" else "metal_plate_02", 0.5)


static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color, set_name := "") -> void:
	BoardgenVenue._box(parent, box_name, size, at, tone, set_name)
