class_name BoardgenVenueVaultExtras
extends RefCounted
## What the foundry vault's wide view adds (openspec/changes/small-tables-in-venues, the acceptance set's S3): on the LEFT wall a
## lancet louvre with a faint grey-green shaft, a wash trough and rusted drums; a recessed sump grating in the floor by the left wall
## (its small olive glow is one of the room's lights, never behind the board); chains hanging in the side alcoves; a dice tin and
## bolts on the table's near-right corner field. Outside the start view's frame, as S1 is the master.

const TONE := {"iron": Color(0.075, 0.07, 0.065), "rust": Color(0.12, 0.075, 0.05), "grate": Color(0.05, 0.05, 0.048), "sump": Color(0.3, 0.36, 0.12), "tin": Color(0.16, 0.14, 0.12)}


static func build(room: Node3D, x0: float, floor_y: float) -> void:
	var lx := x0 + 0.06   # the LEFT wall's face
	_box(room, "LouvreFrame", Vector3(0.12, 2.3, 1.1), Vector3(lx, floor_y + 1.75, 0.7), TONE["iron"], "metal_plate_02")
	var pane := MeshInstance3D.new()   # the grey-teal daylight between the slats: the shaft's source, lit from outside
	pane.name = "LouvreGlow"
	var quad := QuadMesh.new()
	quad.size = Vector2(0.95, 2.1)
	pane.mesh = quad
	pane.transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(lx + 0.065, floor_y + 1.75, 0.7))
	pane.material_override = BoardgenVenue._unshaded(Color(0.16, 0.22, 0.21))
	pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	room.add_child(pane)
	var slats: Array = []
	for k in 11:
		slats.append({"xf": Transform3D(BoardgenVenue.turned(Vector3.BACK, 0.6, Vector3(0.14, 0.03, 0.9)), Vector3(lx + 0.05, floor_y + 0.75 + 0.19 * k, 0.7)), "colour": TONE["iron"]})
	BoardgenKit.add_multimesh(room, "LouvreSlats", BoxMesh.new(), slats, false).material_override = BoardgenVenue.surface(TONE["iron"], "metal_plate_02", 0.5)
	_shaft(room, lx, floor_y)
	_box(room, "WashTrough", Vector3(0.5, 0.5, 1.3), Vector3(lx + 0.3, floor_y + 0.25, 2.1), TONE["iron"], "metal_plate_02")
	var drum := CylinderMesh.new()
	drum.top_radius = 0.28
	drum.bottom_radius = 0.28
	drum.height = 0.88
	drum.radial_segments = 16
	var drums: Array = []
	for k in 3:
		drums.append({"xf": Transform3D(Basis(), Vector3(lx + 0.35 + 0.06 * (k % 2), floor_y + 0.44, -1.4 + 0.6 * k)), "colour": TONE["rust"]})
	BoardgenKit.add_multimesh(room, "Drums", drum, drums, false).material_override = BoardgenVenue.surface(TONE["rust"], "rusty_metal_02", 0.55)
	_box(room, "SumpGrating", Vector3(1.0, 0.03, 0.6), Vector3(-2.3, floor_y + 0.005, 1.6), TONE["grate"], "metal_grate_rusty")
	var glow := BoardgenVenue._unshaded(TONE["sump"])
	var pool := MeshInstance3D.new()
	pool.name = "SumpGlow"
	var plane := PlaneMesh.new()
	plane.size = Vector2(0.9, 0.5)
	pool.mesh = plane
	pool.position = Vector3(-2.3, floor_y - 0.02, 1.6)
	pool.material_override = glow
	pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	room.add_child(pool)
	var links: Array = []
	for side in [-1, 1]:   # a chain in each side alcove, from its roof down to head height
		for k in 26:
			links.append({"xf": Transform3D(Basis(Vector3.UP, (k % 2) * PI * 0.5).scaled(Vector3(0.05, 0.09, 0.012)), Vector3(side * 2.27, floor_y + 4.3 - 0.075 * k, -3.3)), "colour": TONE["iron"]})
	BoardgenKit.add_multimesh(room, "Chains", BoxMesh.new(), links, false).material_override = BoardgenVenue.surface(TONE["iron"], "metal_plate_02", 0.3)


## The game-night kit on the iron table's near-right corner field: a dice tin and a few bolts (low: up to 15 cm).
static func table_kit(table: Node3D, top: float) -> void:
	_box(table, "DiceTin", Vector3(0.14, 0.045, 0.1), Vector3(1.35, top + 0.0225, 0.62), TONE["tin"], "metal_plate_02")
	var bolts: Array = []
	for k in 5:
		bolts.append({"xf": Transform3D(Basis(Vector3.UP, k * 1.3).scaled(Vector3(0.012, 0.035, 0.012)), Vector3(1.5 + 0.03 * k, top + 0.006, 0.58 + 0.02 * (k % 3))), "colour": TONE["iron"]})
	BoardgenKit.add_multimesh(table, "Bolts", BoxMesh.new(), bolts, false).material_override = BoardgenVenue.standing_on(BoardgenVenue.surface(TONE["iron"]), top)
	BoardgenVenue.standing_on((table.get_node("DiceTin") as MeshInstance3D).material_override, top)


## The louvre's light: one soft slanting shaft from its slats to the floor, two crossed sheets in one additive mesh (one seen side-on
## from the door, one across the louvre's width), faint and fading at its edges and along its length. Over the camera box's floor
## (y 0.02) it stays left of the box (x < -2.65); under it the shaft runs on to the floor (a second mesh: each keeps its box clear).
static func _shaft(room: Node3D, lx: float, floor_y: float) -> void:
	var top := Vector3(lx + 0.08, floor_y + 1.9, 0.7)
	var mid := Vector3(-2.83, -0.14, 0.7)
	var end := Vector3(-2.3, floor_y, 0.7)
	for part: Array in [["LouvreShaft", top, mid, 1.0, 0.5], ["LouvreShaftLow", mid, end, 0.5, 0.15]]:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var a: Vector3 = part[1]
		var b: Vector3 = part[2]
		var across := Vector3(b.y - a.y, a.x - b.x, 0.0).normalized()   # in the x-y plane, square to the shaft
		_sheet(st, a, b, across * 0.3, part[3], part[4])
		_sheet(st, a, b, Vector3(0.0, 0.0, 0.95), part[3], part[4])
		var shaft := MeshInstance3D.new()
		shaft.name = part[0]
		shaft.mesh = st.commit()
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://shaders/venue_shaft.gdshader")
		mat.set_shader_parameter("colour", Color(0.42, 0.52, 0.5))
		mat.set_shader_parameter("strength", 0.11)
		shaft.material_override = mat
		shaft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		room.add_child(shaft)


## One sheet of the shaft from a to b, `side` wide (centred on the line); its light fades from va to vb (the shader's 1 - UV.y).
static func _sheet(st: SurfaceTool, a: Vector3, b: Vector3, side: Vector3, va: float, vb: float) -> void:
	var h := side * 0.5
	var p := [a - h, a + h, b + h, b - h]
	var uv := [Vector2(0.0, 1.0 - va), Vector2(1.0, 1.0 - va), Vector2(1.0, 1.0 - vb), Vector2(0.0, 1.0 - vb)]
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_uv(uv[i])
		st.add_vertex(p[i])


static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color, set_name := "") -> void:
	BoardgenVenue._box(parent, box_name, size, at, tone, set_name)
