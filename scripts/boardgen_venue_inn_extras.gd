class_name BoardgenVenueInnExtras
extends RefCounted
## What the watchman's inn's wide view adds (openspec/changes/small-tables-in-venues, the acceptance set's S3): casks on a stillage
## by the RIGHT wall, the kitchen door ajar at the HERO corner with a warm sliver that lights only the floor by the door (never the
## board), a moonlit leaded window on the LEFT wall; and the game-night kit on the plank table (a coiled cord, a cup, dice). Outside
## the start view's frame, as S1 is the master.

const TONE := {"oak": Color(0.07, 0.048, 0.033), "sliver": Color(1.0, 0.62, 0.3), "bone": Color(0.42, 0.38, 0.3), "cord": Color(0.16, 0.11, 0.07)}


static func build(room: Node3D, x0: float, x1: float, z0: float, floor_y: float, kit: BoardgenKit) -> void:
	var rx := x1 - 0.06
	_box(room, "Stillage", Vector3(0.7, 0.3, 1.9), Vector3(rx - 0.4, floor_y + 0.15, 1.3), TONE["oak"], "rough_wood")
	for k in 2:   # casks lying on the stillage, heads to the room
		BoardgenVenueVaultStations._scan(room, kit, "wine_barrel_01", Vector3(0.74, 0.87, 0.76), Transform3D(Basis(Vector3.BACK, PI * 0.5).scaled(Vector3.ONE * 0.85), Vector3(rx - 0.4 + 0.37, floor_y + 0.3 + 0.32, 0.85 + 0.85 * k)), BoardgenVenueInnStations.SCAN_DARKEN)
	BoardgenVenueVaultStations._scan(room, kit, "wooden_bucket_01", Vector3(0.37, 0.55, 0.34), Transform3D(Basis(), Vector3(rx - 0.35, floor_y, 2.55)), BoardgenVenueInnStations.SCAN_DARKEN)
	_box(room, "KitchenDoor", Vector3(0.06, 1.9, 0.85), Vector3(rx - 0.02, floor_y + 0.95, -2.0), TONE["oak"], "medieval_wood")
	var hot := BoardgenVenue._unshaded(TONE["sliver"])
	hot.emission_enabled = true
	hot.emission = TONE["sliver"]
	hot.emission_energy_multiplier = 1.2
	for part: Array in [[Vector3(0.02, 1.86, 0.03), Vector3(rx - 0.05, floor_y + 0.95, -1.56)], [Vector3(0.5, 0.005, 0.08), Vector3(rx - 0.3, floor_y + 0.003, -1.6)]]:
		var sliver := MeshInstance3D.new()
		sliver.name = "DoorSliver"
		var box := BoxMesh.new()
		box.size = part[0]
		sliver.mesh = box
		sliver.position = part[1]
		sliver.material_override = hot
		sliver.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		room.add_child(sliver, true)
	var pane := MeshInstance3D.new()   # the LEFT wall's leaded window, facing into the room
	pane.name = "WindowLeft"
	var quad := QuadMesh.new()
	quad.size = BoardgenVenueInn.WINDOW_M
	pane.mesh = quad
	pane.transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(x0 + 0.02, floor_y + BoardgenVenueInn.WINDOW_SILL + quad.size.y * 0.5, 0.7))
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/venue_inn_pane.gdshader")
	mat.set_shader_parameter("size_m", quad.size)
	pane.material_override = mat
	pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	room.add_child(pane)


## The plank table's game-night kit: a coiled cord on the far margin, a cup and dice in the corner fields (all low, 15 cm and under).
static func table_kit(table: Node3D, top: float) -> void:
	var coil := TorusMesh.new()
	coil.inner_radius = 0.06
	coil.outer_radius = 0.075
	var cord := MeshInstance3D.new()
	cord.name = "Cord"
	cord.mesh = coil
	cord.position = Vector3(0.45, top + 0.008, -0.71)
	cord.scale = Vector3(1.0, 0.4, 1.0)
	cord.material_override = BoardgenVenue.standing_on(BoardgenVenue.surface(TONE["cord"], "hessian_380", 0.2), top)
	cord.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	table.add_child(cord)
	var cup := CylinderMesh.new()
	cup.top_radius = 0.045
	cup.bottom_radius = 0.038
	cup.height = 0.1
	BoardgenKit.add_multimesh(table, "Cup", cup, [{"xf": Transform3D(Basis(), Vector3(1.25, top + 0.05, -0.6)), "colour": TONE["oak"]}], false).material_override = BoardgenVenue.standing_on(BoardgenVenue.surface(TONE["oak"], "rough_wood", 0.3), top)
	var dice: Array = []
	for k in 3:
		dice.append({"xf": Transform3D(Basis(Vector3.UP, k * 0.7).scaled(Vector3.ONE * 0.016), Vector3(0.95 + 0.04 * k, top + 0.008, 0.66 - 0.02 * k)), "colour": TONE["bone"]})
	BoardgenKit.add_multimesh(table, "Dice", BoxMesh.new(), dice, false).material_override = BoardgenVenue.standing_on(BoardgenVenue.surface(TONE["bone"], "", 0.0), top)


static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color, set_name := "") -> void:
	BoardgenVenue._box(parent, box_name, size, at, tone, set_name)
