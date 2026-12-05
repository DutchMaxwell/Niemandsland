class_name BoardgenVenue
extends RefCounted
## The room a small-system board is played in (openspec/changes/small-tables-in-venues): the foundry vault round a Tiefwerk board, the
## watchman's inn round a ruin town. Built under a BoardgenSetting (which keeps the theme choice, the High / Ultra gate and the board's
## lifetime) while the venues switch is on (BoardgenSetting.venues_on). One room box for both (ROOM_MIN..ROOM_MAX inside, the floor FLOOR_Y
## under the board's top) and the long table that carries the board and both army trays. Every surface is unshaded, shadowless and
## fog-free: no game light reaches the room (its own light comes baked later) and the room casts nothing on the board. No collider.

const FOUNDRY_VAULT := "foundry_vault"
const WATCHMANS_INN := "watchmans_inn"
const FLOOR_Y := -0.80   # a real table: the board's top 0.80 m above the floor
const ROOM_MIN := Vector2(-3.40, -2.70)   # inside the walls, x and z; the HERO wall at z -2.70 stands behind the board from the start view
const ROOM_MAX := Vector2(3.40, 3.30)
const WALL_M := 0.20
const TABLE_TOP_M := Vector3(3.40, 0.075, 1.60)   # carries the board and both 32 in trays (x +-1.48)
const TABLE_TOP_Y := -0.010   # the trays' underside
const CARRIER_M := Vector3(1.253, 0.009, 1.253)   # the dark panel the board lies on: a framed terrain board on the table, not a box on a slab
## Where the camera may stand, venue-local: the players' side and both ends of the table, from just over the board to a standing eye.
const CAMERA_BOX := AABB(Vector3(-2.65, 0.02, -1.90), Vector3(5.30, 1.73, 4.80))
const GROUP := "venue_shown"   # the shown venues; the army trays (ArmyTrayStyle, group TRAY_GROUP) ask it where they stand
const TRAY_GROUP := "army_tray_style"
## Per venue: the ceiling's height over the floor and the flat tones, set against each board's exposure (the town runs at 2.24) so the
## room's median stays at 0.40-0.65 of the board's (tools/boardgen/venue_checks.py).
const LOOK := {
	FOUNDRY_VAULT: {"rim": Color(0.11, 0.105, 0.1), "rim_metal": 0.6, "carrier": Color(0.05, 0.05, 0.05), "height": 5.0, "floor": Color(0.075, 0.07, 0.065), "wall": Color(0.1, 0.095, 0.09), "ceiling": Color(0.05, 0.05, 0.05), "table": Color(0.11, 0.105, 0.1)},
	WATCHMANS_INN: {"rim": Color(0.16, 0.105, 0.065), "rim_metal": 0.0, "carrier": Color(0.06, 0.04, 0.03), "height": 3.07, "floor": Color(0.1, 0.073, 0.05), "wall": Color(0.125, 0.098, 0.074), "ceiling": Color(0.06, 0.045, 0.03), "table": Color(0.14, 0.095, 0.06)},
}


## The room of venue `kind` under `node`: Room (floor, ceiling, four walls) and Table.
static func build(node: Node3D, kind: String) -> void:
	var room := Node3D.new()
	room.name = "Room"
	node.add_child(room)
	var look: Dictionary = LOOK[kind]
	var h: float = look["height"]
	var size := ROOM_MAX - ROOM_MIN
	var mid := (ROOM_MIN + ROOM_MAX) * 0.5
	var slab := Vector3(size.x + 2 * WALL_M, WALL_M, size.y + 2 * WALL_M)
	_box(room, "Floor", slab, Vector3(mid.x, FLOOR_Y - WALL_M * 0.5, mid.y), look["floor"])
	_box(room, "Ceiling", slab, Vector3(mid.x, FLOOR_Y + h + WALL_M * 0.5, mid.y), look["ceiling"])
	var y := FLOOR_Y + h * 0.5
	if kind == FOUNDRY_VAULT:   # three bays of pointed iron arches with alcoves behind them
		BoardgenVenueVault.build(room, ROOM_MIN.x, ROOM_MAX.x, ROOM_MIN.y, FLOOR_Y, h)
	else:
		_box(room, "WallHero", Vector3(size.x, h, WALL_M), Vector3(mid.x, y, ROOM_MIN.y - WALL_M * 0.5), look["wall"])
		BoardgenVenueInn.build(room, ROOM_MIN.x, ROOM_MAX.x, ROOM_MIN.y, ROOM_MAX.y, FLOOR_Y, h)   # plinth, timbers, beams, hearth, windows
	_box(room, "WallEntrance", Vector3(size.x, h, WALL_M), Vector3(mid.x, y, ROOM_MAX.y + WALL_M * 0.5), look["wall"])
	_box(room, "WallLeft", Vector3(WALL_M, h, size.y), Vector3(ROOM_MIN.x - WALL_M * 0.5, y, mid.y), look["wall"])
	_box(room, "WallRight", Vector3(WALL_M, h, size.y), Vector3(ROOM_MAX.x + WALL_M * 0.5, y, mid.y), look["wall"])
	var table := Node3D.new()
	table.name = "Table"
	node.add_child(table)
	var tone: Color = look["table"]
	_box(table, "Top", TABLE_TOP_M, Vector3(0.0, TABLE_TOP_Y - TABLE_TOP_M.y * 0.5, 0.0), tone)
	_box(table, "Carrier", CARRIER_M, Vector3(0.0, TABLE_TOP_Y + CARRIER_M.y * 0.5, 0.0), look["carrier"])
	var leg_h := TABLE_TOP_Y - TABLE_TOP_M.y - FLOOR_Y
	if kind == FOUNDRY_VAULT:   # the stations of the vault's bays and the iron table's pointed-arch trestles
		var kit := BoardgenKit.new("venues")
		BoardgenVenueVaultStations.build(room, FLOOR_Y, ROOM_MIN.y, kit)
		kit.free()
		BoardgenVenueVaultStations.trestles(table, FLOOR_Y, TABLE_TOP_Y - TABLE_TOP_M.y, TABLE_TOP_M.x * 0.5, TABLE_TOP_M.z * 0.5)
		return
	if kind == WATCHMANS_INN:   # the inn's furniture, and the plank table on trestles with its game-night kit
		var inn_kit := BoardgenKit.new("venues")
		BoardgenVenueInnStations.build(room, FLOOR_Y, ROOM_MIN.y, inn_kit)
		BoardgenVenueInnStations.table(table, inn_kit, FLOOR_Y, TABLE_TOP_Y - TABLE_TOP_M.y, TABLE_TOP_M.x * 0.5, TABLE_TOP_M.z * 0.5)
		inn_kit.free()
		return
	for sx in [-1, 1]:
		for sz in [-1, 1]:
			_box(table, "Leg", Vector3(0.1, leg_h, 0.1), Vector3(sx * (TABLE_TOP_M.x * 0.5 - 0.15), FLOOR_Y + leg_h * 0.5, sz * (TABLE_TOP_M.z * 0.5 - 0.12)), tone)


## The game table's rim (table.gd's frame boxes) in venue `kind`'s frame material while `shown`, the table's own finish otherwise.
static func dress_table(table: Node, kind: String, shown: bool) -> void:
	var rim := StandardMaterial3D.new()
	rim.albedo_color = LOOK[kind]["rim"]
	rim.metallic = LOOK[kind]["rim_metal"]
	rim.roughness = 0.6
	for child in table.get_children():   # the meta holds when the table re-applies its finish later (table.gd _apply_frame_finish)
		if child is MeshInstance3D and child.has_meta("graphics_frame_original"):
			if shown:
				child.set_meta("venue_frame", rim)
				(child as MeshInstance3D).material_override = rim
			else:
				child.remove_meta("venue_frame")
				(child as MeshInstance3D).material_override = child.get_meta("graphics_frame_original")
	if not shown and table.has_method("_apply_frame_finish"):
		table.call("_apply_frame_finish")


## True when a point (venue-local) lies over the long table's top: a tray there lies on the table.
static func on_table(at: Vector3) -> bool:
	return absf(at.x) <= TABLE_TOP_M.x * 0.5 and absf(at.z) <= TABLE_TOP_M.z * 0.5


## An unshaded, fog-free box of `tone` that casts no shadow.
static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color) -> void:
	var mesh := MeshInstance3D.new()
	mesh.name = box_name
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.position = at
	mesh.material_override = _unshaded(tone)
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mesh, true)


## The venue's surface: unshaded and fog-free (the board's haze is the board's own world, not the room's air).
static func _unshaded(tone: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tone
	mat.disable_fog = true
	return mat
