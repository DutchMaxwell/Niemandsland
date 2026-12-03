class_name TablePreviewStage
extends Node3D
## One render of the setup preview (docs/specs/setup-preview-render.md, part of TablePreviewRender): the table of an
## editor layout built in a SubViewport world of its own - the terrain overlay from the layout's cells, walls and
## objects, the biome presentation at the game table's tier and density - drawn once from straight above, then freed.
## It is the scene contract the biome presentation reads (MenuBattlefield supplies the same for the menu backdrop):
## Table (TableMesh, GrassField), WorldEnvironment, DirectionalLight3D, FillLight, CameraPivot/Camera3D, ObjectManager,
## TerrainOverlay, and the vars below.

const Battlefield := preload("res://scripts/menu_battlefield.gd")
const OverlayScript := preload("res://scripts/terrain_overlay.gd")
const ReferenceScript := preload("res://scripts/visual/grassland_reference.gd")
## The picture's longer side in pixels (the rail shows it at up to ~460 px; 1024 keeps it sharp on a HiDPI screen).
const PX := 1024
## How long a build may wait for its terrain models (a cold download) before it gives up.
const TIMEOUT_S := 90.0
const FEET_TO_M := 0.3048
const CAMERA_ABOVE_M := 4.0
## The neutral light the presentation's table mood starts from.
const LIGHT_PRESET := "Default"

## Stages alive right now (one at a time is the module's promise; tests read it).
static var alive := 0

var terrain_overlay: Node3D
var object_manager: ObjectManager
var lighting_controller: Node
var presentation: Node3D
var camera: Camera3D
var biome := ""


## The picture of the editor layout `spec` ({feet, biome, cells, walls, objects, rotation}), or null when there is
## none to make: the dummy renderer, a preset the game table is not dressed on, a stale request (`is_current`), or
## terrain models that did not come within TIMEOUT_S. `host` holds the viewport while it renders.
static func render(host: Node, spec: Dictionary, is_current: Callable) -> Texture2D:
	var feet: Vector2 = spec.get("feet", Vector2.ZERO)
	var density := TableBiomePresenter.density_for(int(GraphicsSettings.current_preset), feet)
	if DisplayServer.get_name() == "headless" or feet.x <= 0.0 or feet.y <= 0.0 or density <= 0.0:
		return null
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.size = pixels(feet)
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED   # nothing is drawn until the table stands
	var stage := TablePreviewStage.new()
	viewport.add_child(stage)
	host.add_child(viewport)
	var picture: Texture2D = null
	if await stage._build(spec, density, is_current):
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		if is_instance_valid(viewport) and is_current.call():
			var image := viewport.get_texture().get_image()
			if image != null and not image.is_empty():
				picture = ImageTexture.create_from_image(image)
	if is_instance_valid(stage) and is_instance_valid(stage.presentation):
		stage.presentation.free()   # first: its table hooks would build a world when the stage's NoWorld leaves
	if is_instance_valid(viewport):
		viewport.queue_free()
	return picture


## The picture's size for a table of `feet`: the longer side PX, the table's aspect. Pure.
static func pixels(feet: Vector2) -> Vector2i:
	var scale := PX / maxf(feet.x, feet.y)
	return Vector2i(maxi(1, roundi(feet.x * scale)), maxi(1, roundi(feet.y * scale)))


func _enter_tree() -> void:
	alive += 1


func _exit_tree() -> void:
	alive -= 1


## Builds the table of `spec`; false when the request went stale or the models did not come.
func _build(spec: Dictionary, density: float, is_current: Callable) -> bool:
	var feet: Vector2 = spec["feet"]
	_skeleton(feet, TableBiomePresenter.reference_biome(str(spec.get("biome", ""))))
	var rotation_deg := float(spec.get("rotation", 0.0))
	terrain_overlay.update_overlay(spec.get("cells", {}), feet, rotation_deg)
	terrain_overlay.update_wall_models(spec.get("walls", []), feet, rotation_deg)
	terrain_overlay.update_placed_objects(spec.get("objects", []), feet, rotation_deg)
	terrain_overlay.set_overlay_mode(1)
	terrain_overlay.set_deployment_zones_visible(false)   # the zones are the 2D overlay
	var deadline := Time.get_ticks_msec() + int(TIMEOUT_S * 1000.0)
	while not _models_ready():
		await get_tree().process_frame
		if not is_current.call() or Time.get_ticks_msec() > deadline:
			return false
	presentation = ReferenceScript.new()
	presentation.biome = biome
	presentation.table_tier = true
	presentation.density_scale = density
	add_child(presentation)
	await presentation.prepare()
	if not is_current.call() or not is_inside_tree():
		return false
	presentation.apply(self)
	presentation.set_tilt_shift_enabled(false)
	for label: Node in terrain_overlay._terrain_labels:
		label.hide()
	return true


## The stage's fixed nodes for a table of `feet` in `biome_id`: the scene contract, the camera at its final size.
func _skeleton(feet: Vector2, biome_id: String) -> void:
	var size_m := feet * FEET_TO_M
	biome = biome_id
	var world := WorldEnvironment.new()
	world.name = "WorldEnvironment"
	world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR
	world.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.name = "DirectionalLight3D"
	sun.shadow_enabled = true
	add_child(sun)
	var fill := DirectionalLight3D.new()   # the table tier's lighting turns it (table_lighting.gd)
	fill.name = "FillLight"
	add_child(fill)
	lighting_controller = load("res://scripts/lighting_controller.gd").new()
	add_child(lighting_controller)
	lighting_controller.initialize(sun, world, null)
	lighting_controller.apply_preset(LIGHT_PRESET)
	var pivot := Node3D.new()
	pivot.name = "CameraPivot"
	add_child(pivot)
	camera = Camera3D.new()   # at its final size before it enters the tree: a resized ortho camera in a SubViewport keeps its old size
	camera.name = "Camera3D"
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.size = size_m.y
	camera.near = 0.05
	camera.far = CAMERA_ABOVE_M * 2.0
	camera.transform = Transform3D(Basis.from_euler(Vector3(-PI * 0.5, 0.0, 0.0)), Vector3(0.0, CAMERA_ABOVE_M, 0.0))   # image up = world -z
	pivot.add_child(camera)
	var table := Battlefield.MenuSurface.new()
	table.name = "Table"
	table.table_size = feet
	add_child(table)
	var surface := MeshInstance3D.new()
	surface.name = "TableMesh"
	var plane := PlaneMesh.new()
	plane.size = size_m
	surface.mesh = plane
	table.add_child(surface)
	var grass := Node3D.new()
	grass.name = "GrassField"
	table.add_child(grass)
	var no_world := Node3D.new()   # the picture ends at the table's edge: no landscape or sky world is built beyond it
	no_world.name = "NoWorld"
	no_world.add_to_group(TableBiomePresenter.HIDES_WORLD_GROUP)
	table.add_child(no_world)
	object_manager = Battlefield.MenuObjects.new()
	object_manager.name = "ObjectManager"
	object_manager.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(object_manager)
	terrain_overlay = OverlayScript.new()
	terrain_overlay.name = "TerrainOverlay"
	add_child(terrain_overlay)
	terrain_overlay.set_biome(biome)   # its walls and trees start loading now


func _models_ready() -> bool:
	return terrain_overlay._ruin_panels_ready() and terrain_overlay._tree_panels_ready() and terrain_overlay._tree_models_ready()
