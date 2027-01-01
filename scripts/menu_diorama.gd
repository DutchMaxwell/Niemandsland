class_name MenuDiorama
extends SubViewportContainer
## Live, isolated nighttime biome vignette. The menu UI remains usable while assets
## prepare. Performance/test mode keeps the inexpensive procedural sky.

signal first_frame_rendered
signal loading_progress(label: String, ratio: float)
signal diorama_ready
signal rebuild_started
signal lighting_changed(controller: Node)

enum Mode { AUTO, FORCED, SKY_ONLY }
@export var mode: Mode = Mode.AUTO
@export_enum("urban_ruins", "alien_jungle", "grassland", "arid_desert", "frozen_tundra", "volcanic_ash") var biome := "urban_ruins"

const Battlefield = preload("res://scripts/menu_battlefield.gd")
const SKYBOX_MATERIAL_PATH := "res://materials/space_skybox.tres"
## A still of each finished backdrop (tools/menu_backdrop_render.gd), shown until the live scene is complete.
const POSTER_PATH := "res://assets/ui/menu_backdrop/%s.res"
const REVEAL_FADE_S := 0.6
## The whole board from above: the camera stands high over the board's near corner and looks down at its
## middle, so the table lies in the frame as one lit object with a corner towards the player.
const CAMERA_REST := Vector3(-1.84,1.51,1.84)
const CAMERA_LOOK := Vector3(-0.08,0.0,0.08)
## A narrow lens flattens depth and keeps the board's far half from shrinking.
const CAMERA_FOV := 30.0
## Shifts the picture so the board sits clear of the menu column, in the right two thirds of the frame.
const CAMERA_H_OFFSET := -0.46
## The visit: from the whole board the lens closes in on the hero squads in the lit middle and opens again, so
## the miniatures are more than specks for half of the time. A zoom, not a flight: the camera keeps its place.
const VISIT_LOOK := Vector3(0.08,0.02,0.12)
const VISIT_FOV := 12.0
const VISIT_PERIOD_S := 100.0
## The backdrop breathes: the camera drifts sideways along its right vector and pushes in slowly, back and
## forth. The stills are taken at rest (t = 0).
const DRIFT_M := 0.012
const DRIFT_PERIOD_S := 40.0
## Share of the way to the look target at the deepest push-in; 60 s in, 60 s out.
const PUSH_IN := 0.02
const PUSH_PERIOD_S := 120.0
## Cover tone for a biome without a still: the night sky's own.
const COVER_COLOR := Color(0.02,0.03,0.05)
var _poster: Texture2D
var _cover_alpha := 0.0
var _reveal_frame := -1
var _viewport: SubViewport
var _camera: Camera3D
var _lighting: Node
var _battlefield: Node3D
var _diorama_built := false
var _built_hero_spot_only := false
var _generation := 0
var _drift_t := 0.0
var _fov_bias := 0.0
var _ambience_enabled := true
var _war: WarAmbience


func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var config := ConfigFile.new()
	if config.load("user://menu.cfg") == OK:
		var saved: String = str(config.get_value("menu","biome","urban_ruins"))
		if saved in Battlefield.BIOMES:
			biome = saved
	_setup()
	GraphicsSettings.settings_applied.connect(_on_graphics_settings_applied)


static func should_build_diorama(tier: int) -> bool:
	return tier > GraphicsSettings.QualityPreset.PERFORMANCE


static func shows_still_without_scene(backdrop_mode: Mode, has_still: bool, display_name: String) -> bool:
	return backdrop_mode == Mode.AUTO and has_still and display_name != "headless"


func _diorama_active() -> bool:
	if mode == Mode.FORCED:
		return true
	if mode == Mode.SKY_ONLY or DisplayServer.get_name() == "headless":
		return false
	var scene_root: Node = owner if owner != null else self
	return should_build_diorama(GraphicsSettings.current_preset) and get_tree().current_scene == scene_root


func set_biome(value: String) -> void:
	if value not in Battlefield.BIOMES or value == biome:
		return
	biome = value
	if is_node_ready():
		_rebuild()


func get_lighting_controller() -> Node:
	return _lighting


func _setup() -> void:
	_generation += 1
	var generation := _generation
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_viewport)
	stretch_shrink = 2 if GraphicsSettings.current_preset == GraphicsSettings.QualityPreset.LOW else 1
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	var env := world.environment
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.sky = Sky.new()
	env.sky.sky_material = load(SKYBOX_MATERIAL_PATH).duplicate()
	env.sky.sky_material.set_shader_parameter("star_brightness",2.8)
	env.sky.sky_material.set_shader_parameter("nebula_intensity",0.8)
	_viewport.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = GraphicsSettings.current_preset >= GraphicsSettings.QualityPreset.MEDIUM
	_viewport.add_child(sun)
	_lighting = load("res://scripts/lighting_controller.gd").new()
	_viewport.add_child(_lighting)
	_lighting.initialize(sun,world,null)
	_lighting.apply_preset("Night")
	lighting_changed.emit(_lighting)
	_camera = Camera3D.new()
	_camera.fov = CAMERA_FOV
	_camera.h_offset = CAMERA_H_OFFSET
	_viewport.add_child(_camera)
	_place_camera()
	# Cover the live scene until it is complete: the player sees the finished backdrop at once and never
	# watches placeholders pop in. The cover is drawn here, so the menu UI above stays usable.
	_poster = load(POSTER_PATH % biome) if ResourceLoader.exists(POSTER_PATH % biome) else null
	# Without the live scene (the lowest tier) the finished still stands in for it; a test or the headless
	# display keeps the bare sky.
	var still_stands_in := shows_still_without_scene(mode,_poster != null,DisplayServer.get_name())
	_cover_alpha = 1.0 if _diorama_active() or still_stands_in else 0.0
	_reveal_frame = -1
	queue_redraw()
	await get_tree().process_frame
	if generation != _generation:
		return
	first_frame_rendered.emit()
	if not _diorama_active():
		_cover_alpha = 1.0 if still_stands_in else 0.0
		queue_redraw()
		diorama_ready.emit()
		return
	var stage := Battlefield.new()
	_battlefield = stage
	_built_hero_spot_only = Battlefield.hero_spot_only(GraphicsSettings.current_preset)
	_viewport.add_child(stage)
	stage.progress.connect(func(label: String, ratio: float) -> void: loading_progress.emit(label,ratio))
	# Do not suspend this surviving menu on a scene that a later choice may free.
	# A cancelled build must release its captured environment and sky resources.
	stage.finished.connect(_on_battlefield_ready.bind(stage,generation),CONNECT_ONE_SHOT)
	stage.build(biome,world,sun,_lighting,_camera)


func _on_battlefield_ready(stage: Node3D, generation: int) -> void:
	if generation != _generation or not is_instance_valid(stage):
		return
	_diorama_built = true
	_war = WarAmbience.new()
	stage.add_child(_war)
	_war.set_volume_offset_db(-10)
	_war.set_war_sounds_enabled(_ambience_enabled)
	_war.update_fire_crackle(stage.terrain_overlay.get_fire_positions())
	# Fade two frames later: the first frame of the dressed scene compiles its pipelines and uploads its
	# textures (seconds on a cold start) and would swallow the fade. The stills are taken at drift 0.
	_reveal_frame = Engine.get_process_frames()+2
	_drift_t = 0.0
	diorama_ready.emit()


func _process(delta: float) -> void:
	if _reveal_frame >= 0 and Engine.get_process_frames() >= _reveal_frame and _cover_alpha > 0.0:
		# A stalled frame must not skip the fade: advance by at most a 20 fps step.
		_cover_alpha = maxf(0.0,_cover_alpha-minf(delta,0.05)/REVEAL_FADE_S)
		queue_redraw()
	if not is_instance_valid(_camera):
		return
	if not GraphicsSettings.reduce_motion:
		_drift_t += delta
	_place_camera()


func _draw() -> void:
	if _cover_alpha <= 0.0:
		return
	if _poster == null:
		draw_rect(Rect2(Vector2.ZERO,size),Color(COVER_COLOR,_cover_alpha))
		return
	# Fill the height and crop the sides, as the camera keeps its height: the wide still lines up with
	# the live view in every window up to its own aspect.
	var source_size := _poster.get_size()
	var scale_value := maxf(size.x/source_size.x,size.y/source_size.y)
	var region := Rect2((source_size-size/scale_value)*0.5,size/scale_value)
	draw_texture_rect_region(_poster,Rect2(Vector2.ZERO,size),region,Color(1,1,1,_cover_alpha))


## Where the camera stands `t` seconds into the menu; `still` (Reduce Motion) keeps it at rest.
static func camera_position(t: float, still: bool) -> Vector3:
	if still:
		return CAMERA_REST
	var ahead := CAMERA_LOOK-CAMERA_REST
	var right := ahead.normalized().cross(Vector3.UP).normalized()
	var push := PUSH_IN*(0.5-0.5*cos(TAU*t/PUSH_PERIOD_S))
	return CAMERA_REST+right*DRIFT_M*sin(TAU*t/DRIFT_PERIOD_S)+ahead*push


## How far the visit has closed in `t` seconds into the menu: 0 = the whole board, 1 = the hero squads.
static func visit_share(t: float, still: bool) -> float:
	return 0.0 if still else 0.5-0.5*cos(TAU*t/VISIT_PERIOD_S)


## Puts `lens` where the backdrop camera stands `t` seconds into the menu. The sideways shift shrinks with the
## lens angle, so what the camera looks at keeps its place on the screen while the lens closes in.
static func place_camera(lens: Camera3D, t: float, still: bool) -> void:
	var share := visit_share(t,still)
	lens.position = camera_position(t,still)
	lens.look_at(CAMERA_LOOK.lerp(VISIT_LOOK,share))
	lens.fov = lerpf(CAMERA_FOV,VISIT_FOV,share)
	lens.h_offset = CAMERA_H_OFFSET*tan(deg_to_rad(lens.fov*0.5))/tan(deg_to_rad(CAMERA_FOV*0.5))


func _place_camera() -> void:
	place_camera(_camera,_drift_t,GraphicsSettings.reduce_motion)
	if not GraphicsSettings.reduce_motion:
		_camera.fov += _fov_bias


func _rebuild() -> void:
	rebuild_started.emit()
	_take_down()
	_setup()


## `on`: the finished still in place of the live scene, and nothing is loaded any more, because an update changes the data file under this game.
func rest(on: bool) -> void:
	if on:
		_take_down()
		_reveal_frame = -1
		_cover_alpha = 1.0
		queue_redraw()
	elif _camera == null:
		_rebuild()


func _take_down() -> void:
	_generation += 1
	_diorama_built = false
	_battlefield = null
	_camera = null
	_lighting = null
	_war = null
	if is_instance_valid(_viewport) and not _viewport.is_queued_for_deletion():
		remove_child(_viewport)
		_viewport.queue_free()


func _on_graphics_settings_applied(_preset_name: String) -> void:
	if mode != Mode.AUTO:
		return
	# Low stands a smaller scene on the board than Medium and up: crossing that line builds the other one.
	if _diorama_built != _diorama_active() or (_diorama_built
			and _built_hero_spot_only != Battlefield.hero_spot_only(GraphicsSettings.current_preset)):
		_rebuild()
	elif is_instance_valid(_battlefield):
		stretch_shrink = 2 if GraphicsSettings.current_preset == GraphicsSettings.QualityPreset.LOW else 1
		_battlefield.get_node("DirectionalLight3D").shadow_enabled = GraphicsSettings.current_preset >= GraphicsSettings.QualityPreset.MEDIUM
		_battlefield.apply_night()
