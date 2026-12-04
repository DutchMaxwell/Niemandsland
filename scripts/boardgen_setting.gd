class_name BoardgenSetting
extends Node3D
## The venue round a generated board's table (openspec/changes/small-tables-in-venues): the room a small-system game is played in.
## A Tiefwerk board stands in the foundry vault, a ruin town in the watchman's inn, chosen by the BOARD's theme (never the table biome).
## One room box for both (ROOM_MIN..ROOM_MAX inside, floor FLOOR_Y under the board's top), the long table that carries the board and both
## army trays, and the Room root the venue's architecture goes under. Every surface is unshaded: no game light reaches the room (the room's
## light is its own, baked later), and the room casts no shadow on the board. Shown at High and Ultra on Forward+ only
## (GraphicsSettings.world_enabled); while shown, the town's plank Surround is hidden. DISPLAY ONLY: no collider, no GI, never saved; the
## board's child, so it leaves with the board.

const FOUNDRY_VAULT := "foundry_vault"
const WATCHMANS_INN := "watchmans_inn"
const FLOOR_Y := -0.80   # a real table: the board's top 0.80 m above the floor
const ROOM_MIN := Vector2(-3.40, -2.70)   # inside the walls, x and z; the HERO wall at z -2.70 stands behind the board from the start view
const ROOM_MAX := Vector2(3.40, 3.30)
const WALL_M := 0.20
const TABLE_TOP_M := Vector3(3.40, 0.075, 1.60)   # carries the board and both 32 in trays (x +-1.48)
const TABLE_TOP_Y := -0.010   # the trays' underside
## Per venue: the ceiling's height over the floor and the flat tones, set against each board's exposure (the town runs at 2.24) so the room's
## median stays at 0.40-0.65 of the board's (tools/boardgen/venue_checks.py).
const LOOK := {
	FOUNDRY_VAULT: {"height": 5.0, "floor": Color(0.075, 0.07, 0.065), "wall": Color(0.1, 0.095, 0.09), "ceiling": Color(0.05, 0.05, 0.05), "table": Color(0.11, 0.105, 0.1)},
	WATCHMANS_INN: {"height": 3.07, "floor": Color(0.1, 0.073, 0.05), "wall": Color(0.125, 0.098, 0.074), "ceiling": Color(0.06, 0.045, 0.03), "table": Color(0.14, 0.095, 0.06)},
}

var kind := ""


## The venue a board of `theme` (BoardgenTheme) stands in; "" = none (the board keeps today's look).
static func kind_for(theme: String) -> String:
	return {BoardgenTheme.DEEPWORKS: FOUNDRY_VAULT, BoardgenTheme.RUIN_TOWN: WATCHMANS_INN}.get(theme, "")


## Shown at `preset` (GraphicsSettings.QualityPreset) on `renderer`: High and Ultra on Forward+, as TableWorld.
static func shown_at(preset: int, renderer: String) -> bool:
	return preset >= 3 and renderer == "forward_plus"


## The venue of a board of `theme` on a table of `table_feet`; null for a theme without one. `board_seed` is kept for the venues' props.
static func make(theme: String, table_feet: Vector2, _board_seed := 0) -> BoardgenSetting:
	var k := kind_for(theme)
	if k.is_empty():
		return null
	var node := BoardgenSetting.new()
	node.name = "TableSetting"
	node.kind = k
	var room := Node3D.new()
	room.name = "Room"
	node.add_child(room)
	var look: Dictionary = LOOK[k]
	var h: float = look["height"]
	var size := ROOM_MAX - ROOM_MIN
	var mid := (ROOM_MIN + ROOM_MAX) * 0.5
	_box(room, "Floor", Vector3(size.x + 2 * WALL_M, WALL_M, size.y + 2 * WALL_M), Vector3(mid.x, FLOOR_Y - WALL_M * 0.5, mid.y), look["floor"])
	_box(room, "Ceiling", Vector3(size.x + 2 * WALL_M, WALL_M, size.y + 2 * WALL_M), Vector3(mid.x, FLOOR_Y + h + WALL_M * 0.5, mid.y), look["ceiling"])
	var y := FLOOR_Y + h * 0.5
	_box(room, "WallHero", Vector3(size.x, h, WALL_M), Vector3(mid.x, y, ROOM_MIN.y - WALL_M * 0.5), look["wall"])
	_box(room, "WallEntrance", Vector3(size.x, h, WALL_M), Vector3(mid.x, y, ROOM_MAX.y + WALL_M * 0.5), look["wall"])
	_box(room, "WallLeft", Vector3(WALL_M, h, size.y), Vector3(ROOM_MIN.x - WALL_M * 0.5, y, mid.y), look["wall"])
	_box(room, "WallRight", Vector3(WALL_M, h, size.y), Vector3(ROOM_MAX.x + WALL_M * 0.5, y, mid.y), look["wall"])
	node.fit_table(table_feet)
	return node


## The long table under the board (its size is the venue's, not the board's: it carries the 4 x 4 ft board and both trays).
func fit_table(_table_feet: Vector2) -> void:
	var old := get_node_or_null("Table")
	if old != null:
		remove_child(old)
		old.free()
	var table := Node3D.new()
	table.name = "Table"
	add_child(table)
	var tone: Color = LOOK[kind]["table"]
	_box(table, "Top", TABLE_TOP_M, Vector3(0.0, TABLE_TOP_Y - TABLE_TOP_M.y * 0.5, 0.0), tone)
	var leg_h := TABLE_TOP_Y - TABLE_TOP_M.y - FLOOR_Y
	for sx in [-1, 1]:
		for sz in [-1, 1]:
			_box(table, "Leg", Vector3(0.1, leg_h, 0.1), Vector3(sx * (TABLE_TOP_M.x * 0.5 - 0.15), FLOOR_Y + leg_h * 0.5, sz * (TABLE_TOP_M.z * 0.5 - 0.12)), tone)
	_no_gi(self)


func _ready() -> void:
	var settings := get_node_or_null("/root/GraphicsSettings")
	if settings != null:
		settings.settings_applied.connect(func(_name: String) -> void: refresh())
	refresh()


## Shown or hidden for the current preset; the board's Surround takes the other state.
func refresh() -> void:
	var settings := get_node_or_null("/root/GraphicsSettings")
	var renderer := "forward_plus" if DisplayServer.get_name() == "headless" else RenderingServer.get_current_rendering_method()
	visible = settings != null and shown_at(int(settings.current_preset), renderer)
	var surround := get_parent().get_node_or_null("Surround") as Node3D if get_parent() != null else null
	if surround != null:
		surround.visible = not visible


## An unshaded box of `tone` that casts no shadow.
static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color) -> void:
	var mesh := MeshInstance3D.new()
	mesh.name = box_name
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.position = at
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tone
	mat.disable_fog = true   # the board's haze is the board's own world, not the room's air
	mesh.material_override = mat
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mesh, true)


static func _no_gi(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	for child in node.get_children():
		_no_gi(child)
