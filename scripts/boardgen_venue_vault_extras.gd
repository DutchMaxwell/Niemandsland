class_name BoardgenVenueVaultExtras
extends RefCounted
## What the foundry vault's wide view adds (openspec/changes/small-tables-in-venues, the acceptance set's S3): on the LEFT wall a
## lancet louvre with a faint grey-green shaft, a wash trough and rusted drums; a recessed sump grating in the floor by the left wall
## (its small olive glow is one of the room's lights, never behind the board); chains hanging in the side alcoves; a dice tin and
## bolts on the table's near-right corner field. Outside the start view's frame, as S1 is the master.

const TONE := {"iron": Color(0.075, 0.07, 0.065), "rust": Color(0.12, 0.075, 0.05), "grate": Color(0.05, 0.05, 0.048), "sump": Color(0.3, 0.36, 0.12), "tin": Color(0.16, 0.14, 0.12)}


static func build(room: Node3D, x0: float, floor_y: float) -> void:
	var lx := x0 + 0.06   # the LEFT wall's face
	_box(room, "LouvreFrame", Vector3(0.12, 2.3, 1.1), Vector3(lx, floor_y + 2.15, 0.7), TONE["iron"], "rusty_metal_02")
	var slats: Array = []
	for k in 11:
		slats.append({"xf": Transform3D(Basis(Vector3.BACK, 0.6).scaled(Vector3(0.14, 0.03, 0.9)), Vector3(lx + 0.05, floor_y + 1.15 + 0.19 * k, 0.7)), "colour": TONE["iron"]})
	BoardgenKit.add_multimesh(room, "LouvreSlats", BoxMesh.new(), slats, false).material_override = BoardgenVenue.surface(TONE["iron"], "rusty_metal_02", 0.5)
	var shaft := MeshInstance3D.new()
	shaft.name = "LouvreShaft"
	var quad := QuadMesh.new()
	quad.size = Vector2(0.9, 1.5)   # it stays in the wall's zone: a shaft is light, but nothing of the room crosses the camera box
	shaft.mesh = quad
	shaft.transform = Transform3D(Basis(Vector3.BACK, -0.5) * Basis(Vector3.UP, PI * 0.5), Vector3(lx + 0.31, floor_y + 1.4, 0.7))
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/venue_shaft.gdshader")
	shaft.material_override = mat
	shaft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	room.add_child(shaft)
	_box(room, "WashTrough", Vector3(0.5, 0.5, 1.3), Vector3(lx + 0.3, floor_y + 0.25, 2.1), TONE["iron"], "rusty_metal_02")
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
	BoardgenKit.add_multimesh(room, "Chains", BoxMesh.new(), links, false).material_override = BoardgenVenue.surface(TONE["iron"], "rusty_metal_02", 0.3)


## The game-night kit on the iron table's near-right corner field: a dice tin and a few bolts (low: up to 15 cm).
static func table_kit(table: Node3D, top: float) -> void:
	_box(table, "DiceTin", Vector3(0.14, 0.045, 0.1), Vector3(1.35, top + 0.0225, 0.62), TONE["tin"], "metal_plate_02")
	var bolts: Array = []
	for k in 5:
		bolts.append({"xf": Transform3D(Basis(Vector3.UP, k * 1.3).scaled(Vector3(0.012, 0.035, 0.012)), Vector3(1.5 + 0.03 * k, top + 0.006, 0.58 + 0.02 * (k % 3))), "colour": TONE["iron"]})
	BoardgenKit.add_multimesh(table, "Bolts", BoxMesh.new(), bolts, false).material_override = BoardgenVenue.surface(TONE["iron"])


static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color, set_name := "") -> void:
	BoardgenVenue._box(parent, box_name, size, at, tone, set_name)
