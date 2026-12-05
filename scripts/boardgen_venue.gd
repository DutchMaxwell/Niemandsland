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
const SEAM_DROP := 0.003   # the table's body sits this far under its boards / plates: their joints read as dark seams
const CARRIER_M := Vector3(1.253, 0.009, 1.253)   # the dark panel the board lies on: a framed terrain board on the table, not a box on a slab
## Where the camera may stand, venue-local: the players' side and both ends of the table, from just over the board to a standing eye.
const CAMERA_BOX := AABB(Vector3(-2.65, 0.02, -1.90), Vector3(5.30, 1.73, 4.80))
const GROUP := "venue_shown"   # the shown venues; the army trays (ArmyTrayStyle, group TRAY_GROUP) ask it where they stand
const TRAY_GROUP := "army_tray_style"
const SURFACE := preload("res://shaders/venue_surface.gdshader")
## Per venue: the kit's texture set of each big surface (a flat tone while it is not cached), the room's own lights (venue-local
## position, radius, colour, energy; shaders/venue_common.gdshaderinc) and its ambient. The board never takes these.
const SETS := {
	FOUNDRY_VAULT: {"floor": "damaged_concrete_floor_02", "wall": "metal_plate_02", "ceiling": "metal_plate_02", "table": "metal_plate_02"},   # gunmetal iron (rust as streaks in the shader)
	WATCHMANS_INN: {"floor": "old_wood_floor", "wall": "plastered_stone_wall", "ceiling": "rough_wood", "table": "wood_table_worn"},
}
const LIGHTS := {
	FOUNDRY_VAULT: [[Vector3(0, 2.3, 0.1), 5.2, Color(1.0, 0.8, 0.6), 1.6], [Vector3(-2.35, -0.5, -2.2), 2.0, Color(1.0, 0.45, 0.15), 2.2],
		[Vector3(2.3, 1.6, -1.9), 3.0, Color(1.0, 0.7, 0.35), 1.0], [Vector3(-3.1, 1.6, 0.6), 3.0, Color(0.55, 0.75, 0.6), 0.9],
		[Vector3(3.1, 1.4, 2.0), 2.6, Color(1.0, 0.75, 0.45), 0.9], [Vector3(-2.3, -0.75, 1.6), 1.2, Color(0.45, 0.55, 0.2), 1.2]],
	WATCHMANS_INN: [[Vector3(0, 1.9, 0), 4.8, Color(0.8, 0.82, 0.88), 1.2], [Vector3(-2.3, -0.25, -2.45), 3.6, Color(1.0, 0.5, 0.2), 4.5],
		[Vector3(0.5, 0.7, -2.4), 2.0, Color(0.5, 0.65, 1.0), 0.7], [Vector3(-3.2, 0.7, 0.8), 2.2, Color(0.5, 0.65, 1.0), 0.7],
		[Vector3(3.2, -0.6, -1.6), 1.2, Color(0.85, 0.82, 0.78), 0.5], [Vector3(1.6, 0.3, -0.55), 1.4, Color(0.85, 0.82, 0.78), 0.5]],
}   # the inn: the fire is the only warm light, the windows cool, the rest a dim neutral
## Sets whose structure (stone joints, wood grain, rivets) carries the look: less desaturated, so it reads under the room's light.
const STRUCTURED_SETS := ["medieval_wall_02", "medieval_blocks_03", "rough_wood", "plastered_stone_wall", "metal_plate_02", "damaged_concrete_floor_02"]
## Sets whose scan is warmer than the target's grey rubble stone, plaster and oak: desaturated further.
const GREY_SETS := {"medieval_wall_02": 0.85, "medieval_blocks_03": 0.85, "plastered_stone_wall": 0.7, "wood_table_worn": 0.8}
const BAKE_GAIN := {FOUNDRY_VAULT: 0.48, WATCHMANS_INN: 1.1}   # the baked lightmap's level in the game (venue_checks: room 0.40-0.65 of the board)
## Lights only the bake uses (the analytic fallback keeps six): in the vault, a low light at the back of each alcove (behind its
## coolant pipes: a light at a pipe is shaded by it) so the openings read lit and deep, a low warm pool on the floor before the table
## (under the table top: no light on the board's surround), and dim washes on the walls the wide view looks at. Venue-local position,
## radius, colour, energy.
const BAKE_LIGHTS := {
	FOUNDRY_VAULT: [[Vector3(-2.27, 0.5, -3.85), 2.4, Color(0.55, 0.8, 0.75), 2.6], [Vector3(0, 0.5, -3.85), 2.4, Color(1.0, 0.7, 0.4), 2.6],
		[Vector3(2.27, 0.5, -3.85), 2.4, Color(0.55, 0.8, 0.75), 2.6], [Vector3(0.2, -0.15, 1.6), 3.0, Color(1.0, 0.78, 0.55), 4.0], [Vector3(-2.75, -0.45, 0.75), 1.6, Color(0.6, 0.75, 0.68), 1.2], [Vector3(0, 2.6, -1.6), 3.2, Color(0.8, 0.85, 0.9), 0.7],
		[Vector3(-2.6, 2.4, 1.6), 2.8, Color(0.8, 0.85, 0.9), 0.5], [Vector3(2.6, 2.4, 1.6), 2.8, Color(0.8, 0.85, 0.9), 0.5]],
	WATCHMANS_INN: [[Vector3(0, 1.4, -1.6), 2.8, Color(0.76, 0.79, 0.86), 0.4], [Vector3(2.4, 1.2, 0.8), 2.6, Color(0.74, 0.77, 0.84), 0.3],
		[Vector3(-2.4, 1.2, 1.6), 2.6, Color(0.6, 0.7, 0.95), 0.4], [Vector3(-3.0, 0.8, -0.5), 2.6, Color(0.62, 0.72, 0.92), 0.6],
		[Vector3(3.0, 0.9, -0.6), 2.6, Color(0.78, 0.8, 0.85), 0.5], [Vector3(1.4, 1.6, -2.4), 2.4, Color(0.74, 0.77, 0.86), 0.5],
		[Vector3(0.0, -0.3, 1.7), 2.8, Color(0.85, 0.83, 0.8), 0.9], [Vector3(0.0, -0.4, 2.8), 2.8, Color(0.8, 0.81, 0.84), 1.0],
		[Vector3(0.0, 1.9, 1.2), 3.2, Color(0.72, 0.76, 0.86), 0.7], [Vector3(-2.3, -0.7, -1.6), 2.6, Color(1.0, 0.55, 0.25), 3.0],
		# the hearth as the room's hero light through what it lights: its stone arch and surround (a light over the opening: the logs
		# below stay dim, they stand over the board's far edge in the start view), a long warm pool on the floor, the near wall's corner
		[Vector3(-2.3, 0.1, -1.5), 2.2, Color(1.0, 0.56, 0.26), 4.0], [Vector3(-2.0, -0.72, -0.7), 2.4, Color(1.0, 0.56, 0.26), 2.4],
		[Vector3(-3.15, 0.1, -1.75), 1.8, Color(1.0, 0.55, 0.25), 1.2]],
}
const AMBIENT := {FOUNDRY_VAULT: Color(1.5, 1.45, 1.42), WATCHMANS_INN: Color(0.86, 0.88, 0.95)}   # linear multipliers

static var _kind := ""   # the venue being built (the surfaces take its lights)
static var _lib: TiefwerkLibrary   # its texture sets, during a build
static var _means: Dictionary = {}   # set -> mean linear albedo (venue manifest)
static var _made: Array = []   # the surface materials of the build: placed in venue space when the venue enters the tree (place)
## Per venue: the ceiling's height over the floor and the flat tones, set against each board's exposure (the town runs at 2.24) so the
## room's median stays at 0.40-0.65 of the board's (tools/boardgen/venue_checks.py).
const LOOK := {
	FOUNDRY_VAULT: {"rim": Color(0.42, 0.24, 0.14), "rim_metal": 0.8, "carrier": Color(0.05, 0.05, 0.05), "height": 5.0, "floor": Color(0.095, 0.09, 0.085), "wall": Color(0.1, 0.095, 0.09), "ceiling": Color(0.05, 0.05, 0.05), "table": Color(0.1, 0.096, 0.09)},
	WATCHMANS_INN: {"rim": Color(0.36, 0.2, 0.1), "rim_metal": 0.0, "carrier": Color(0.06, 0.04, 0.03), "height": 3.07, "floor": Color(0.08, 0.074, 0.068), "wall": Color(0.08, 0.076, 0.066), "ceiling": Color(0.05, 0.045, 0.04), "table": Color(0.07, 0.066, 0.06)},
}


## The room of venue `kind` under `node`: Room (floor, ceiling, four walls) and Table.
static func build(node: Node3D, kind: String) -> void:
	_kind = kind
	_lib = TiefwerkLibrary.new("venues")
	_made = []
	_build(node, kind)
	var kit := BoardgenKit.new("venues")
	bake_from_kit(node, kind, kit, _lib)   # the baked room light when the kit has it, the six lights otherwise
	kit.free()
	node.set_meta("venue_materials", _made)
	_lib.free()
	_lib = null


## The table's surface: the inn's six oak boards with iron straps over the ends, the vault's three riveted iron plates; their top is
## TABLE_TOP_Y (the trays' underside), the body under them shows in the joints.
static func _table_boards(table: Node3D, kind: String, set_name: String, tone: Color) -> void:
	var rows := 6 if kind == WATCHMANS_INN else 3
	var along_x := kind == FOUNDRY_VAULT   # plates split the length, boards run along it
	var gap := 0.012 if kind == WATCHMANS_INN else 0.006   # the inn's board joints read from the start view
	for i in rows:
		var size := Vector3((TABLE_TOP_M.x - gap * (rows - 1)) / rows, SEAM_DROP * 2.0, TABLE_TOP_M.z) if along_x else Vector3(TABLE_TOP_M.x, SEAM_DROP * 2.0, (TABLE_TOP_M.z - gap * (rows - 1)) / rows)
		var at := Vector3(-TABLE_TOP_M.x * 0.5 + size.x * 0.5 + i * (size.x + gap), TABLE_TOP_Y - SEAM_DROP, 0.0) if along_x else Vector3(0.0, TABLE_TOP_Y - SEAM_DROP, -TABLE_TOP_M.z * 0.5 + size.z * 0.5 + i * (size.z + gap))
		_box(table, "Board", size, at, tone * (0.92 + 0.08 * float(i % 3)), set_name)
	var studs: Array = []
	var iron := Color(0.06, 0.055, 0.05)
	if along_x:   # rivets round every plate, 8 cm apart
		for i in rows:
			var x0 := -TABLE_TOP_M.x * 0.5 + i * (TABLE_TOP_M.x / rows) + 0.03
			var x1 := x0 + TABLE_TOP_M.x / rows - 0.06
			for z in [-TABLE_TOP_M.z * 0.5 + 0.03, TABLE_TOP_M.z * 0.5 - 0.03]:
				for k in int((x1 - x0) / 0.08) + 1:
					studs.append({"xf": Transform3D(Basis().scaled(Vector3(0.012, 0.004, 0.012)), Vector3(x0 + k * 0.08, TABLE_TOP_Y + 0.002, z)), "colour": iron})
			for x in [x0, x1]:
				for k in int((TABLE_TOP_M.z - 0.06) / 0.08) + 1:
					studs.append({"xf": Transform3D(Basis().scaled(Vector3(0.012, 0.004, 0.012)), Vector3(x, TABLE_TOP_Y + 0.002, -TABLE_TOP_M.z * 0.5 + 0.03 + k * 0.08)), "colour": iron})
		var stud := CylinderMesh.new()
		stud.radial_segments = 6
		stud.rings = 0
		BoardgenKit.add_multimesh(table, "Rivets", stud, studs, false).material_override = standing_on(surface(iron, "", 0.2), TABLE_TOP_Y)
	else:   # iron straps across the boards near both ends
		for x in [-TABLE_TOP_M.x * 0.5 + 0.12, TABLE_TOP_M.x * 0.5 - 0.12]:
			_box(table, "Strap", Vector3(0.05, 0.003, TABLE_TOP_M.z + 0.004), Vector3(x, TABLE_TOP_Y + 0.0015, 0.0), iron, "rusty_metal_02")


## A baked room light (tools/boardgen/venue_bake.sh): each part of `baked` (named by its path under the venue, "/" as "__") gives
## the venue's part of that path its baked mesh (the lightmap UV2) and the part's surface samples `lightmap` instead of the six
## lights. A MultiMesh part becomes one plain mesh (the bake merged its instances). Returns how many parts took the bake.
static func apply_bake(node: Node3D, baked: Node, lightmap: Texture2D) -> int:
	var count := 0
	for src: Node in baked.find_children("*", "", true, false):
		var src_mesh: Mesh = (src as MeshInstance3D).mesh if src is MeshInstance3D else ((src as ImporterMeshInstance3D).mesh.get_mesh() if src is ImporterMeshInstance3D else null)   # a runtime glTF load can give importer nodes
		if src_mesh == null:
			continue
		var part := node.get_node_or_null(NodePath(str(src.name).replace("__", "/"))) as GeometryInstance3D
		var mat := part.material_override as ShaderMaterial if part != null else null
		if mat == null:
			continue
		var mi := part as MeshInstance3D
		if mi == null:   # a MultiMesh: one plain mesh in its place
			mi = MeshInstance3D.new()
			mi.transform = part.transform
			mi.material_override = mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var parent := part.get_parent()
			var at := part.get_index()
			var part_name := part.name
			parent.remove_child(part)
			part.free()
			mi.name = part_name
			parent.add_child(mi)
			parent.move_child(mi, at)
		mi.mesh = src_mesh
		mat.set_shader_parameter("lightmap", lightmap)
		mat.set_shader_parameter("use_lightmap", true)
		mat.set_shader_parameter("lightmap_gain", BAKE_GAIN.get(_kind, 1.0))
		count += 1
	return count



## The venue kit's bake of `kind` (models "<kind>_baked", sets "<kind>_lightmap"), applied when both are cached; 0 otherwise.
static func bake_from_kit(node: Node3D, kind: String, kit: BoardgenKit, lib: TiefwerkLibrary) -> int:
	var path := kit.cached_path(kind + "_baked") if kit != null else ""
	var lightmap := lib.set_texture(kind + "_lightmap", "albedo") if lib != null and lib.has_set(kind + "_lightmap") else null
	if path.is_empty() or lightmap == null:
		return 0
	var state := GLTFState.new()
	if GLTFDocument.new().append_from_file(path, state) != OK:
		return 0
	var baked := GLTFDocument.new().generate_scene(state)
	var count := apply_bake(node, baked, lightmap)
	baked.free()
	return count


## Every surface material of a built venue learns where the venue stands (its lights and heights are venue-local).
static func place(node: Node3D) -> void:
	for mat: ShaderMaterial in node.get_meta("venue_materials", []):
		mat.set_shader_parameter("venue_inv", Projection(node.global_transform.affine_inverse()))


## `mat` for a small detail standing on a surface at height `y` (venue-local): its foot darkens there like a baked contact shadow.
static func standing_on(mat: ShaderMaterial, y: float) -> ShaderMaterial:
	mat.set_shader_parameter("contact_y", y)
	return mat


## A venue surface: the kit's set `set_name` (or the flat `tone` while it is not cached), `dirt` grime, the room's light. `shader` = a
## variant built on venue_common (the vault's pierced screen).
static func surface(tone: Color, set_name := "", dirt := 0.35, shader: Shader = SURFACE) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("desat", GREY_SETS.get(set_name, 0.4 if set_name in STRUCTURED_SETS else 0.65))
	mat.set_shader_parameter("tone", tone)
	var tex: Texture2D = _lib.set_texture(set_name, "albedo") if _lib != null and not set_name.is_empty() else null
	mat.set_shader_parameter("has_tex", tex != null)
	if tex != null:
		mat.set_shader_parameter("albedo_tex", tex)
		mat.set_shader_parameter("tile_m", _lib.tile_in(set_name) * 0.0254)
		mat.set_shader_parameter("tex_gain", 1.0 / maxf(float(_set_means().get(set_name, 0.14)), 0.02))
	mat.set_shader_parameter("grime", dirt)
	if _kind == FOUNDRY_VAULT and set_name == "metal_plate_02":   # gunmetal iron: rust only as streaks, worn bright spots
		mat.set_shader_parameter("rust", 0.35)
		mat.set_shader_parameter("wear", 0.9)
	mat.set_shader_parameter("floor_y", FLOOR_Y)
	mat.set_shader_parameter("contact_y", FLOOR_Y)
	mat.set_shader_parameter("ceiling_y", FLOOR_Y + float(LOOK.get(_kind, {}).get("height", 3.0)))
	var pos: Array[Vector4] = []
	var col: Array[Vector4] = []
	for l: Array in LIGHTS.get(_kind, []):
		pos.append(Vector4(l[0].x, l[0].y, l[0].z, l[1]))
		col.append(Vector4(l[2].r, l[2].g, l[2].b, l[3]))
	mat.set_shader_parameter("light_pos", pos)
	mat.set_shader_parameter("light_col", col)
	mat.set_shader_parameter("ambient", AMBIENT.get(_kind, Color(0.5, 0.5, 0.5)))
	mat.set_shader_parameter("venue_inv", Projection(Transform3D.IDENTITY))
	_made.append(mat)
	return mat


## The sets' mean linear albedo from the venue manifest (the dev folder's while NML_VENUES_LIB_DIR is set, as TiefwerkLibrary reads it).
static func _set_means() -> Dictionary:
	if _means.is_empty():
		var dev := OS.get_environment(TiefwerkLibrary.dev_env_of("venues"))
		var path := dev.path_join("manifest.json") if not dev.is_empty() and FileAccess.file_exists(dev.path_join("manifest.json")) else BoardgenKit.manifest_path_of("venues")
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
		for set_name: String in (data.get("sets", {}) if data is Dictionary else {}):
			_means[set_name] = data["sets"][set_name].get("albedo_mean", 0.14)
	return _means


static func _build(node: Node3D, kind: String) -> void:
	var room := Node3D.new()
	room.name = "Room"
	node.add_child(room)
	var look: Dictionary = LOOK[kind]
	var h: float = look["height"]
	var size := ROOM_MAX - ROOM_MIN
	var mid := (ROOM_MIN + ROOM_MAX) * 0.5
	var slab := Vector3(size.x + 2 * WALL_M, WALL_M, size.y + 2 * WALL_M)
	var sets: Dictionary = SETS[kind]
	_box(room, "Floor", slab, Vector3(mid.x, FLOOR_Y - WALL_M * 0.5, mid.y), look["floor"], sets["floor"])
	if kind == FOUNDRY_VAULT:   # the vault's concrete is cracked, as in the target
		((room.get_node("Floor") as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("cracks", 1.0)
	_box(room, "Ceiling", slab, Vector3(mid.x, FLOOR_Y + h + WALL_M * 0.5, mid.y), look["ceiling"], sets["ceiling"])
	var y := FLOOR_Y + h * 0.5
	if kind == FOUNDRY_VAULT:   # three bays of pointed iron arches with alcoves behind them
		BoardgenVenueVault.build(room, ROOM_MIN.x, ROOM_MAX.x, ROOM_MIN.y, FLOOR_Y, h)
	else:
		_box(room, "WallHero", Vector3(size.x, h, WALL_M), Vector3(mid.x, y, ROOM_MIN.y - WALL_M * 0.5), look["wall"], sets["wall"])
		BoardgenVenueInn.build(room, ROOM_MIN.x, ROOM_MAX.x, ROOM_MIN.y, ROOM_MAX.y, FLOOR_Y, h)   # plinth, timbers, beams, hearth, windows
	_box(room, "WallEntrance", Vector3(size.x, h, WALL_M), Vector3(mid.x, y, ROOM_MAX.y + WALL_M * 0.5), look["wall"], sets["wall"])
	_box(room, "WallLeft", Vector3(WALL_M, h, size.y), Vector3(ROOM_MIN.x - WALL_M * 0.5, y, mid.y), look["wall"], sets["wall"])
	_box(room, "WallRight", Vector3(WALL_M, h, size.y), Vector3(ROOM_MAX.x + WALL_M * 0.5, y, mid.y), look["wall"], sets["wall"])
	if kind == WATCHMANS_INN:   # old plaster: stained and smoked, darker against its timbers
		for wall in ["WallHero", "WallEntrance", "WallLeft", "WallRight"]:
			var w := room.get_node_or_null(wall) as MeshInstance3D
			if w != null:
				(w.material_override as ShaderMaterial).set_shader_parameter("grime", 0.65)
	var table := Node3D.new()
	table.name = "Table"
	node.add_child(table)
	var tone: Color = look["table"]
	_box(table, "Top", TABLE_TOP_M, Vector3(0.0, TABLE_TOP_Y - TABLE_TOP_M.y * 0.5 - SEAM_DROP, 0.0), tone * 0.2, sets["table"])   # the dark joints between the boards / plates
	_table_boards(table, kind, sets["table"], tone)
	_box(table, "Carrier", CARRIER_M, Vector3(0.0, TABLE_TOP_Y + CARRIER_M.y * 0.5, 0.0), look["carrier"])
	var leg_h := TABLE_TOP_Y - TABLE_TOP_M.y - FLOOR_Y
	if kind == FOUNDRY_VAULT:   # the stations of the vault's bays and the iron table's pointed-arch trestles
		var kit := BoardgenKit.new("venues")
		BoardgenVenueVaultStations.build(room, FLOOR_Y, ROOM_MIN.y, kit)
		BoardgenVenueVaultExtras.build(room, ROOM_MIN.x, FLOOR_Y)
		BoardgenVenueVaultExtras.table_kit(table, TABLE_TOP_Y)
		kit.free()
		BoardgenVenueVaultStations.trestles(table, FLOOR_Y, TABLE_TOP_Y - TABLE_TOP_M.y, TABLE_TOP_M.x * 0.5, TABLE_TOP_M.z * 0.5)
		return
	if kind == WATCHMANS_INN:   # the inn's furniture, and the plank table on trestles with its game-night kit
		var inn_kit := BoardgenKit.new("venues")
		BoardgenVenueInnStations.build(room, FLOOR_Y, ROOM_MIN.y, inn_kit)
		BoardgenVenueInnStations.table(table, inn_kit, FLOOR_Y, TABLE_TOP_Y - TABLE_TOP_M.y, TABLE_TOP_M.x * 0.5, TABLE_TOP_M.z * 0.5)
		BoardgenVenueInnExtras.build(room, ROOM_MIN.x, ROOM_MAX.x, ROOM_MIN.y, FLOOR_Y, inn_kit)
		BoardgenVenueInnExtras.table_kit(table, TABLE_TOP_Y)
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
## A part's basis: its section `size` turned by `angle` round `axis` (scale first, then turn; Basis.scaled() after a turn scales along the
## world's axes and shears a tilted part).
static func turned(axis: Vector3, angle: float, size: Vector3) -> Basis:
	return Basis(axis, angle) * Basis.from_scale(size)


static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color, set_name := "") -> void:
	var mesh := MeshInstance3D.new()
	mesh.name = box_name
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.position = at
	mesh.material_override = surface(tone, set_name)
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mesh, true)


## The venue's surface: unshaded and fog-free (the board's haze is the board's own world, not the room's air).
static func _unshaded(tone: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tone
	mat.disable_fog = true
	return mat
