class_name BoardgenVenueInn
extends RefCounted
## The watchman's inn's walls and ceiling (openspec/changes/small-tables-in-venues task 5.1): a rubble-stone plinth under smoked
## half-timbering on every wall, beams and joists overhead, the arched stone hearth nook on the HERO wall's left with a low ember glow,
## and two leaded diamond-pane windows with open shutters and moonlit panes behind the board (shaders/venue_inn_pane.gdshader).
## Everything unshaded and shadowless like the rest of the venue; the embers stay below 0.6 m.

const PLINTH_H := 0.55
const POST_M := 0.2
const POST_STEP := 1.6
const RAIL_H := Vector2(1.0, 1.14)
const BEAM_H := 2.75   # the main beams' underside over the floor
const HEARTH := {"x": Vector2(-2.85, -1.15), "depth": 0.6, "half_span": 0.55, "spring": 0.62}
const WINDOWS := [-0.05, 1.05]   # the windows' centres on the HERO wall
const WINDOW_M := Vector2(0.8, 1.05)   # pane width, height
const WINDOW_SILL := 1.1
const TONE := {"stone": Color(0.11, 0.095, 0.08), "timber": Color(0.07, 0.058, 0.048), "hearth": Color(0.13, 0.11, 0.09), "soot": Color(0.025, 0.02, 0.018), "ember": Color(1.0, 0.35, 0.08)}


## The inn's walls under `room`: x0..x1 and z0..z1 the inside of the room, floor at floor_y, ceiling height h.
static func build(room: Node3D, x0: float, x1: float, z0: float, z1: float, floor_y: float, h: float) -> void:
	var w := x1 - x0
	var d := z1 - z0
	for wall: Array in [[Vector3((x0 + x1) * 0.5, 0, z0 + 0.04), Vector3(w, 0, 0.08)], [Vector3((x0 + x1) * 0.5, 0, z1 - 0.04), Vector3(w, 0, 0.08)],
			[Vector3(x0 + 0.04, 0, (z0 + z1) * 0.5), Vector3(0.08, 0, d)], [Vector3(x1 - 0.04, 0, (z0 + z1) * 0.5), Vector3(0.08, 0, d)]]:
		var at: Vector3 = wall[0]
		var size: Vector3 = wall[1]
		_box(room, "Plinth", size + Vector3(0, PLINTH_H, 0), at + Vector3(0, floor_y + PLINTH_H * 0.5, 0), TONE["stone"], "medieval_wall_02")
		_box(room, "Sill", size + Vector3(0, 0.2, 0) + (Vector3(0, 0, 0.06) if size.z < 1 else Vector3(0.06, 0, 0)), at + Vector3(0, floor_y + PLINTH_H + 0.1, 0), TONE["timber"], "rough_wood")
		_box(room, "Rail", size + Vector3(0, RAIL_H.y - RAIL_H.x, 0), at + Vector3(0, floor_y + (RAIL_H.x + RAIL_H.y) * 0.5, 0), TONE["timber"], "rough_wood")
		_box(room, "TopPlate", size + Vector3(0, 0.2, 0), at + Vector3(0, floor_y + BEAM_H - 0.1, 0), TONE["timber"], "rough_wood")
		var length := maxf(size.x, size.z)
		for k in int(length / POST_STEP) + 1:
			var t := -length * 0.5 + k * length / int(length / POST_STEP)
			var offset := Vector3(t, 0, 0) if size.x > size.z else Vector3(0, 0, t)
			_box(room, "Post", Vector3(POST_M, BEAM_H - PLINTH_H, POST_M), at + offset + Vector3(0, floor_y + (PLINTH_H + BEAM_H) * 0.5, 0), TONE["timber"], "rough_wood")
	for x in [-1.7, 1.7]:   # main beams along z, joists along x
		_box(room, "Beam", Vector3(0.28, 0.32, d), Vector3(x, floor_y + BEAM_H + 0.16, (z0 + z1) * 0.5), TONE["timber"], "rough_wood")
	for k in int(d / 0.6):
		_box(room, "Joist", Vector3(w, 0.16, 0.12), Vector3((x0 + x1) * 0.5, floor_y + BEAM_H + 0.4, z0 + 0.3 + k * 0.6), TONE["timber"], "rough_wood")
	_hearth(room, z0, floor_y, h)
	for cx: float in WINDOWS:
		_window(room, cx, z0, floor_y)


static func _hearth(room: Node3D, z0: float, floor_y: float, h: float) -> void:
	var hx: Vector2 = HEARTH["x"]
	var cx := (hx.x + hx.y) * 0.5
	var a: float = HEARTH["half_span"]
	var depth: float = HEARTH["depth"]
	var spring: float = HEARTH["spring"]
	var jamb := (hx.y - hx.x) * 0.5 - a
	for side in [-1, 1]:
		_box(room, "HearthJamb", Vector3(jamb, spring + a, depth), Vector3(cx + side * (a + jamb * 0.5), floor_y + (spring + a) * 0.5, z0 + depth * 0.5), TONE["hearth"], "medieval_blocks_03")
	_box(room, "HearthBreast", Vector3(hx.y - hx.x, h - spring - a, depth), Vector3(cx, floor_y + spring + a + (h - spring - a) * 0.5, z0 + depth * 0.5), TONE["hearth"], "medieval_blocks_03")
	var arch: Array = []
	for p: Vector2 in BoardgenVenueVault.arch_points(cx, a, a, floor_y + spring):   # a round arch: radius = half span
		arch.append({"xf": Transform3D(Basis().scaled(Vector3(0.09, 0.09, depth)), Vector3(p.x, p.y, z0 + depth * 0.5)), "colour": TONE["hearth"]})
	var voussoirs := BoardgenKit.add_multimesh(room, "HearthArch", BoxMesh.new(), arch, false)
	voussoirs.material_override = BoardgenVenue.surface(TONE["hearth"], "medieval_blocks_03", 0.5)
	_box(room, "Firebox", Vector3(2 * a, spring + a, 0.05), Vector3(cx, floor_y + (spring + a) * 0.5, z0 + 0.03), TONE["soot"])
	var ember := BoardgenVenue._unshaded(TONE["ember"])
	ember.emission_enabled = true
	ember.emission = TONE["ember"]
	ember.emission_energy_multiplier = 1.5
	var bed := MeshInstance3D.new()
	bed.name = "Embers"
	var box := BoxMesh.new()
	box.size = Vector3(a * 1.3, 0.08, depth * 0.5)
	bed.mesh = box
	bed.position = Vector3(cx, floor_y + 0.16, z0 + depth * 0.4)
	bed.material_override = ember
	bed.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	room.add_child(bed)


static func _window(room: Node3D, cx: float, z0: float, floor_y: float) -> void:
	var pane := MeshInstance3D.new()
	pane.name = "Window"
	var quad := QuadMesh.new()
	quad.size = WINDOW_M
	pane.mesh = quad
	pane.position = Vector3(cx, floor_y + WINDOW_SILL + WINDOW_M.y * 0.5, z0 + 0.02)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/venue_inn_pane.gdshader")
	mat.set_shader_parameter("size_m", WINDOW_M)
	pane.material_override = mat
	pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	room.add_child(pane, true)
	for side in [-1, 1]:   # plank shutters, folded open flat against the wall
		_box(room, "Shutter", Vector3(WINDOW_M.x * 0.5, WINDOW_M.y, 0.04), Vector3(cx + side * WINDOW_M.x * 0.78, floor_y + WINDOW_SILL + WINDOW_M.y * 0.5, z0 + 0.03), TONE["timber"], "rough_wood")


static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color, set_name := "") -> void:
	BoardgenVenue._box(parent, box_name, size, at, tone, set_name)
