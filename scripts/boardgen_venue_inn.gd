class_name BoardgenVenueInn
extends RefCounted
## The watchman's inn's walls and ceiling (openspec/changes/small-tables-in-venues task 5.1): a rubble-stone plinth under smoked
## half-timbering on every wall, beams and joists overhead, the arched stone hearth nook on the HERO wall's left with a low ember glow,
## and two leaded diamond-pane windows with open shutters and moonlit panes behind the board (shaders/venue_inn_pane.gdshader).
## Everything unshaded and shadowless like the rest of the venue; the embers stay below 0.6 m.

const PLINTH_H := 1.0   # rubble stone up to the window sills, as in the targets
const POST_M := 0.2
const POST_STEP := 1.6
const RAIL_H := Vector2(1.72, 1.86)
const BEAM_H := 2.75   # the main beams' underside over the floor
const HEARTH := {"x": Vector2(-3.3, -1.3), "depth": 0.6, "half_span": 0.7, "spring": 0.7}   # the inn's hero light: a wide arched fire opening, as in the target
const WINDOWS := [-0.05, 1.05]   # the windows' centres on the HERO wall
const WINDOW_M := Vector2(0.8, 1.05)   # pane width, height
const WINDOW_SILL := 1.1
const TONE := {"stone": Color(0.1, 0.098, 0.095), "timber": Color(0.045, 0.039, 0.034), "hearth": Color(0.11, 0.105, 0.1), "soot": Color(0.025, 0.02, 0.018), "ember": Color(0.8, 0.28, 0.06)}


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
	for n: Node in room.get_children():   # old oak: worn lighter where hands and years rubbed it, catching the fire against the dark infill
		if ["Sill", "Rail", "TopPlate", "Post", "Beam", "Joist"].any(func(k: String) -> bool: return str(n.name).begins_with(k)):
			((n as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("wear", 0.5)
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
	_box(room, "Firebox", Vector3(2 * a, spring + a, 0.05), Vector3(cx, floor_y + (spring + a) * 0.5, z0 + 0.03), TONE["hearth"], "medieval_blocks_03")   # stone: the fire lights it
	var ember := BoardgenVenue._unshaded(TONE["ember"])
	ember.emission_enabled = true
	ember.emission = TONE["ember"]
	ember.emission_energy_multiplier = 1.2
	var log_mesh := CylinderMesh.new()   # firedogs, three split logs on the ember bed, the cauldron on its crane hook
	log_mesh.top_radius = 0.06
	log_mesh.bottom_radius = 0.07
	log_mesh.height = 0.6
	log_mesh.radial_segments = 8
	var logs: Array = []
	for k in 3:
		logs.append({"xf": Transform3D(Basis(Vector3.BACK, PI * 0.5).rotated(Vector3.UP, 0.25 * (k - 1)), Vector3(cx + 0.05 * (k - 1), floor_y + 0.24 + 0.09 * (k % 2), z0 + depth * 0.4)), "colour": TONE["soot"]})
	BoardgenKit.add_multimesh(room, "Logs", log_mesh, logs, false).material_override = BoardgenVenue.surface(Color(0.06, 0.04, 0.03), "rough_wood", 0.6)
	for side in [-1, 1]:
		_box(room, "Firedog", Vector3(0.04, 0.28, 0.4), Vector3(cx + side * a * 0.55, floor_y + 0.14, z0 + depth * 0.45), TONE["soot"])
	var pot := SphereMesh.new()
	pot.radius = 0.16
	pot.height = 0.26
	BoardgenKit.add_multimesh(room, "Cauldron", pot, [{"xf": Transform3D(Basis(), Vector3(cx, floor_y + 0.62, z0 + depth * 0.45)), "colour": TONE["soot"]}], false).material_override = BoardgenVenue.surface(Color(0.05, 0.045, 0.04), "", 0.4)
	var bed := MeshInstance3D.new()
	bed.name = "Embers"
	var box := BoxMesh.new()
	box.size = Vector3(0.72, 0.08, depth * 0.5)   # the glowing bed stays this wide in a wider hearth: it stands over the board's far edge in the start view
	bed.mesh = box
	bed.position = Vector3(cx, floor_y + 0.16, z0 + depth * 0.4)
	bed.material_override = ember
	bed.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	room.add_child(bed)
	var flames := MeshInstance3D.new()   # the fire's glow over the logs: three crossed additive sheets, under the 0.6 m skyline
	flames.name = "Flames"
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 3:
		var turn := Basis(Vector3.UP, PI / 3.0 * k)
		var c := Vector3(cx, floor_y + 0.18, z0 + depth * 0.42)
		var corners := [Vector3(-a * 0.75, 0.0, 0.0), Vector3(a * 0.75, 0.0, 0.0), Vector3(a * 0.75, 0.4, 0.0), Vector3(-a * 0.75, 0.4, 0.0)]
		var uvs := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
		for i in [0, 1, 2, 0, 2, 3]:
			st.set_uv(Vector2(uvs[i].x, 1.0 - uvs[i].y))
			st.add_vertex(c + turn * corners[i])
	flames.mesh = st.commit()
	var glow := ShaderMaterial.new()
	glow.shader = preload("res://shaders/venue_shaft.gdshader")
	glow.set_shader_parameter("colour", Color(1.0, 0.5, 0.16))
	glow.set_shader_parameter("strength", 1.0)
	glow.set_shader_parameter("rising", true)
	flames.material_override = glow
	flames.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	room.add_child(flames)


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
	var mid_y := floor_y + WINDOW_SILL + WINDOW_M.y * 0.5
	_cames(room, Vector3(cx, mid_y, z0 + 0.03))
	var deep := 0.24   # the reveal: the pane sits this far behind the frame's face, in the thick wall
	for side in [-1, 1]:
		_box(room, "Jamb", Vector3(0.1, WINDOW_M.y + 0.2, deep), Vector3(cx + side * (WINDOW_M.x * 0.5 + 0.05), mid_y, z0 + deep * 0.5), TONE["stone"], "medieval_blocks_03")
		_box(room, "Shutter", Vector3(WINDOW_M.x * 0.5, WINDOW_M.y, 0.04), Vector3(cx + side * (WINDOW_M.x * 0.5 + 0.1 + WINDOW_M.x * 0.25), mid_y, z0 + deep + 0.02), TONE["timber"], "medieval_wood")
	_box(room, "WindowSill", Vector3(WINDOW_M.x + 0.3, 0.08, deep + 0.06), Vector3(cx, floor_y + WINDOW_SILL - 0.04, z0 + (deep + 0.06) * 0.5), TONE["stone"], "medieval_blocks_03")
	_box(room, "WindowHead", Vector3(WINDOW_M.x + 0.2, 0.12, deep), Vector3(cx, floor_y + WINDOW_SILL + WINDOW_M.y + 0.06, z0 + deep * 0.5), TONE["timber"], "rough_wood")


## Lead cames as real strips over the pane (the shader's lines alias away from the door): two diagonal families 0.12 m apart, each strip
## cut to the pane's rectangle, and the frame and mullion. One MultiMesh per window.
static func _cames(room: Node3D, centre: Vector3) -> void:
	var w := WINDOW_M.x * 0.5
	var h := WINDOW_M.y * 0.5
	var items: Array = []
	var lead := Color(0.03, 0.03, 0.035)
	for dir in [1.0, -1.0]:   # lines y = dir * x + c, c stepping across the rectangle
		var c := -(w + h)
		while c <= w + h:
			var pts: Array = []
			for x in [-w, w]:
				var y: float = dir * x + c
				if absf(y) <= h:
					pts.append(Vector2(x, y))
			for y in [-h, h]:
				var x: float = (y - c) / dir
				if absf(x) <= w:
					pts.append(Vector2(x, y))
			if pts.size() >= 2:
				var a: Vector2 = pts[0]
				var b: Vector2 = pts[1]
				var mid := (a + b) * 0.5
				var length := a.distance_to(b)
				if length > 0.02:
					items.append({"xf": Transform3D(BoardgenVenue.turned(Vector3.BACK, (b - a).angle(), Vector3(length, 0.008, 0.01)), centre + Vector3(mid.x, mid.y, 0.0)), "colour": lead})
			c += 0.12 * 1.4142
	for bar: Array in [[Vector3(0.025, WINDOW_M.y, 0.012), Vector3.ZERO], [Vector3(WINDOW_M.x, 0.02, 0.012), Vector3(0.0, -0.08 * WINDOW_M.y, 0.0)]]:
		items.append({"xf": Transform3D(Basis().scaled(bar[0]), centre + bar[1]), "colour": lead})
	BoardgenKit.add_multimesh(room, "Cames", BoxMesh.new(), items, false).material_override = BoardgenVenue.surface(lead, "", 0.0)


static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color, set_name := "") -> void:
	BoardgenVenue._box(parent, box_name, size, at, tone, set_name)
