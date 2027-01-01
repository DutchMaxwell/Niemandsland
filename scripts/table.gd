extends StaticBody3D
## Tabletop surface with configurable size
## Standard wargaming table sizes: 4x4, 4x6, 6x4 feet

## Emitted whenever the table is rebuilt to a new size (in feet). Dependents that must
## track the play-field extent (ground mist, ...) connect here, so EVERY resize path —
## size dialog, save load, network sync — keeps them in sync.
signal table_resized(size_feet: Vector2)
## Wave-3 tutorial seam: the biome switch was silent (set_biome had no signal).
signal biome_changed(biome_name: String)
## The battlemap of `biome_name` is on the table (`applied`), or none will come (no library, not published, unreadable):
## the bundled surface stays. The menu's hand-over waits for it (TableRevealGate).
signal battlemap_settled(biome_name: String, applied: bool)
## The ground a generated board lays over the table moved (ground_lift_m): flat overlays drawn ON the ground follow it.
signal ground_lift_changed(lift_m: float)

@export var default_color: Color = Color(0.2, 0.35, 0.2)  # Gaming mat green
@export var show_grid: bool = true
@export var grid_size_inches: float = 1.0
@export var default_texture_path: String = "res://assets/terrain/table_surface_default.png"

var _default_texture: Texture2D = null
var _battlemap_biome := ""    # the biome whose battlemap is on the table ("" = the fallback surface)
var _battlemap_loading := ""  # the biome whose battlemap is being fetched right now
var _ground_nr := 0           # counts the applied grounds: an answer to an older one settles and clears nothing
var _settled := false         # what the chosen biome gets is on the table: its battlemap, or the bundled surface for good
var _battlemap_jobs: Array[Dictionary] = []  # battlemap image work on the worker pool (see _start_battlemap_job)
## The battlemap of the last table, by its cached file: the next table on the same ground (a new game, a load) wears it
## without the ~2.3 s of image work. One is kept (about 60 MB); a table that stands shares it.
static var _kept_battlemap := {}   # file path -> Texture2D
## Holds the bundled surface between two tables (about 17 MB): with nobody holding it, each new table loaded it again in ~105 ms.
static var _kept_surface: Texture2D = null

## Detail noise is biome-independent — generated ONCE and reused. NoiseTexture2D
## fills in on a background thread; regenerating it per material rebuild (twice per
## biome switch) raced the renderer and produced garbage normals (rainbow speckle).
var _detail_normal_tex: Texture2D = null
var _detail_height_tex: Texture2D = null

## On-demand biome battlemap delivery (R2 + local cache); see BiomeLibrary.
var _biome_library: BiomeLibrary = null

## Area-wide grass tufts (grassland biome only); see GrassField.
var _grass_field: GrassField = null

var table_size: Vector2 = Vector2(4, 4)  # In feet, will be converted to meters

const FEET_TO_METERS: float = 0.3048  # 1 foot = 0.3048 meters
const INCHES_TO_METERS: float = 0.0254  # 1 inch = 0.0254 meters

# One biome battlemap covers the whole table at a FIXED real-world extent
# (REFERENCE_TABLE_FEET); smaller tables show a centred crop, so ground features keep a
# constant real-world scale regardless of table size. A densely-tiled procedural
# micro-relief is layered on top for crisp close-up surface detail.
const GROUND_SHADER: Shader = preload("res://shaders/table_ground.gdshader")
const REFERENCE_TABLE_FEET: Vector2 = Vector2(6, 4)  # battlemaps are authored for 6x4 ft
const DETAIL_TILING: float = 28.0
const DETAIL_NOISE_SIZE: int = 512
## Micro-relief normal-map depth — SHARED by the ground and the base top so a base answers the sun
## identically to the board it sits on (identical texture => identical brightness).
const DETAIL_NORMAL_STRENGTH: float = 0.35
## Base-top rim shading: SHIPPED DEFAULT IS 0.0 — the black beveled rim alone grounds the base, and
## the terrain top must read identical to the board (verified numerically to < 1 %, see
## tools/base_luminance_qa.gd). The uniform is retained only for later taste-tuning: raise the
## strength to reintroduce a thin contact-shadow band toward the rim.
const BASE_TOP_VIGNETTE_STRENGTH: float = 0.0    # max darkening at the very rim (0 = off, shipped)
const BASE_TOP_VIGNETTE_START: float = 0.80      # rim_t where the shading begins (thin outer band)

## Shared terrain-projected material for model base tops (BaseDecor). ONE material for the whole
## table: every base samples the SAME biome texture via world-space XZ (see base_terrain_top.gdshader),
## so a biome/size change here updates every model's base in one place. Parameters are refreshed from
## the SAME source the ground material uses, on the SAME rebuild seam (_build_ground_material).
const BASE_TOP_SHADER: Shader = preload("res://shaders/base_terrain_top.gdshader")
## PlaneMesh maps u = x/size_x + 0.5 and v = z/size_z + 0.5 (both increase with +axis; verified in
## table_ground_projection_test.gd). The base shader reconstructs plane UV from world XZ the same way.
const BASE_UV_AXIS_SIGN: Vector2 = Vector2(1.0, 1.0)
var _base_top_material: ShaderMaterial = null

# Biome battlemaps are delivered on demand from R2 (see docs/ASSET_DELIVERY.md) and cached
# locally; assets/biome_manifest.json maps each key -> { url, sha256 }. This is the canonical
# list of selectable biomes (the standard map is the default); delivery is resolved by
# BiomeLibrary at runtime, with table_surface_default.png as the offline fallback.
const DEFAULT_BIOME: String = "temperate_grassland"
const BIOMES: Array[String] = [
	"temperate_grassland", "arid_desert", "frozen_tundra",
	"volcanic_ash", "alien_jungle", "urban_ruins",
]

## Currently selected biome (key into BIOMES).
var biome: String = DEFAULT_BIOME

@onready var mesh_instance: MeshInstance3D = $TableMesh
@onready var collision_shape: CollisionShape3D = $TableCollision


func _ready() -> void:
	# Add to table group for raycasting
	add_to_group("table")
	# Ensure collision layer is set
	collision_layer = 1
	collision_mask = 1

	# Physics material for table surface (stable values)
	var table_physics = PhysicsMaterial.new()
	table_physics.friction = 0.9  # High friction for stability
	table_physics.bounce = 0.1  # Very low bounce
	physics_material_override = table_physics

	# Biome battlemaps load on demand from R2 (BiomeLibrary). Start with the bundled
	# fallback surface so the table always renders, then swap in the biome once cached.
	_biome_library = BiomeLibrary.new()
	_biome_library.name = "BiomeLibrary"
	add_child(_biome_library)
	_grass_field = GrassField.new()
	_grass_field.name = "GrassField"
	add_child(_grass_field)
	_grass_field.set_biome(biome)
	_load_fallback_texture()
	_apply_biome(biome)
	GraphicsSettings.settings_applied.connect(_apply_frame_finish)


## Setup table with given size in feet
func setup_table(size_feet: Vector2) -> void:
	table_size = size_feet
	var size_meters = size_feet * FEET_TO_METERS

	# Remove old borders if any, but preserve overlay nodes
	for child in get_children():
		if child != mesh_instance and child != collision_shape:
			# Preserve terrain overlay and other overlay nodes
			if child.name == "TerrainOverlay" or child.is_in_group("table_overlay"):
				continue
			# Preserve the biome delivery service (it owns the HTTPRequest): freeing it
			# here killed the battlemap download started by the table-size dialog, so
			# the chosen biome never replaced the fallback surface. The grass field
			# resizes itself instead of being rebuilt.
			if child == _biome_library or child == _grass_field:
				continue
			child.queue_free()

	# Create table mesh
	var plane_mesh = PlaneMesh.new()
	plane_mesh.size = size_meters
	plane_mesh.subdivide_width = int(size_feet.x * 12 / grid_size_inches) if show_grid else 1
	plane_mesh.subdivide_depth = int(size_feet.y * 12 / grid_size_inches) if show_grid else 1

	mesh_instance.mesh = plane_mesh

	mesh_instance.material_override = _build_ground_material()

	# Create collision shape - MUCH larger to catch falling dice
	# Top surface at y=0 (same as visual mesh)
	var box_shape = BoxShape3D.new()
	# Extend collision 1 meter beyond table edges on all sides
	box_shape.size = Vector3(size_meters.x + 2.0, 0.5, size_meters.y + 2.0)  # 50cm thick, extended
	collision_shape.shape = box_shape
	collision_shape.position = Vector3(0, -0.25, 0)  # Top at y=0 (aligned with visual)

	# Add table edge/border
	_create_table_border(size_meters)

	if _grass_field != null:
		_grass_field.set_table_size(size_meters)
	table_resized.emit(size_feet)


## Build the play-surface material: macro battlefield mat + tiled procedural micro-relief
## (anisotropic mipmaps + a seamless detail normal/height so it stays crisp up close).
func _build_ground_material() -> Material:
	# Detail noise is shared with the base-top material (same relief), so generate it BEFORE the
	# base top is refreshed below — otherwise the base would miss the normal map on the first build.
	if _detail_normal_tex == null:
		_detail_normal_tex = _make_detail_noise(true)
		_detail_height_tex = _make_detail_noise(false)

	# Keep the shared base-top material in lock-step with the displayed ground: same rebuild seam,
	# same source texture / uv_scale / detail, so a biome or table-size change updates every base.
	_update_base_top_material()
	if not _default_texture:
		var fallback := StandardMaterial3D.new()
		fallback.albedo_color = default_color
		fallback.roughness = 0.9
		fallback.metallic = 0.0
		return fallback

	var mat := ShaderMaterial.new()
	mat.shader = GROUND_SHADER
	mat.set_shader_parameter("albedo_tex", _default_texture)
	mat.set_shader_parameter("uv_scale", _biome_uv_scale())
	mat.set_shader_parameter("detail_normal", _detail_normal_tex)
	mat.set_shader_parameter("detail_height", _detail_height_tex)
	mat.set_shader_parameter("detail_tiling", DETAIL_TILING)
	mat.set_shader_parameter("detail_normal_strength", DETAIL_NORMAL_STRENGTH)
	mat.set_shader_parameter("detail_albedo_strength", 0.12)
	mat.set_shader_parameter("roughness_value", 0.9)
	return mat


## Load the bundled fallback surface into _default_texture (used until/unless a biome
## battlemap is cached from R2).
func _load_fallback_texture() -> void:
	_kept_surface = load(default_texture_path) if ResourceLoader.exists(default_texture_path) else null
	_default_texture = _kept_surface


## Switch the play-surface biome and resolve its battlemap (async, from R2 + cache).
## Also re-themes the terrain props (ruin walls, trees) to the biome's set. The biome already on the table
## rebuilds nothing unless `force`: each re-push re-decoded the battlemap (~2 s on the main thread) and
## rebuilt the presentation (every online state sync pushed it, twice per join). Only a battlemap that
## never arrived (a failed download on a flaky link) is fetched again, without the rebuild.
func set_biome(biome_name: String, force: bool = false) -> void:
	if not BIOMES.has(biome_name):
		push_warning("Unknown biome '%s' (known: %s)" % [biome_name, ", ".join(BIOMES)])
		return
	if biome_name == biome and not force:
		if _battlemap_biome != biome_name and _battlemap_loading != biome_name:
			_apply_biome(biome_name)
		elif _battlemap_biome == biome_name:
			battlemap_settled.emit(biome_name, true)   # already on the table: a waiter hears it at once
		return
	biome = biome_name
	_apply_biome(biome_name)
	biome_changed.emit(biome_name)
	if _grass_field != null:
		_grass_field.set_biome(biome_name)
	var overlay := get_node_or_null("TerrainOverlay")
	if overlay != null and overlay.has_method("set_biome"):
		overlay.set_biome(biome_name)


## Available biome keys (for a selection UI).
func get_biomes() -> Array:
	return BIOMES


## Resolve the biome's battlemap from R2 (cached locally), then swap it onto the table.
## The bundled fallback stays visible while the download and the image work run / if the
## biome is unavailable (e.g. before the first R2 publish).
func _apply_biome(biome_name: String) -> void:
	_settled = false
	_ground_nr += 1
	var nr := _ground_nr
	mesh_instance.material_override = _build_ground_material()  # show fallback immediately
	if not is_instance_valid(_biome_library):
		_settle(false)
		return
	_battlemap_loading = biome_name
	var path: String = await _biome_library.ensure_biome(biome_name)
	if nr != _ground_nr:
		return  # a ground was applied again during the download: that one's answer counts
	if path.is_empty():
		_settle(false)   # not available (yet)
		return
	_start_battlemap_job(nr, biome_name, path)


## What the chosen biome gets is there. The last ground stays until then; with no battlemap to come it gives way to the bundled surface.
func _settle(applied: bool) -> void:
	_settled = true
	_battlemap_loading = ""
	if not applied and _battlemap_biome != "" and _battlemap_biome != biome:
		_battlemap_biome = ""
		_load_fallback_texture()
		mesh_instance.material_override = _build_ground_material()
	battlemap_settled.emit(biome, applied)


## Whether the ground of the biome chosen now is final: its battlemap is worn, or none will come.
func ground_settled() -> bool:
	return _settled


## The image work of a delivered battlemap (decode + scale + convert + mipmaps) took ~2.3 s in ONE
## main-thread frame: a 2.3-2.8 s freeze after every table load. It runs on the worker pool; _process
## collects it and only the texture upload stays on the main thread. No await holds the job, so a table
## freed mid-decode leaks nothing. Outside the tree (unit tests) the result is collected at once.
## The battlemap the last table wore needs no task. It is collected by _process all the same: whoever listens for
## battlemap_settled connects after the table's _ready.
func _start_battlemap_job(nr: int, biome_name: String, path: String) -> void:
	var job := {"nr": nr, "biome": biome_name, "path": path, "map": _kept_battlemap.get(path), "out": [null], "started": Time.get_ticks_msec()}
	if job.map == null:
		job.task = WorkerThreadPool.add_task(_battlemap_image_into.bind(path, job.out), false, "battlemap " + biome_name)
	_battlemap_jobs.append(job)
	if is_inside_tree():
		set_process(true)
	else:
		_collect_battlemaps(true)


func _process(_delta: float) -> void:
	_collect_battlemaps(false)


func _collect_battlemaps(wait: bool) -> void:
	for job in _battlemap_jobs.duplicate():
		if job.has("task") and not wait and not WorkerThreadPool.is_task_completed(job.task):
			continue
		_battlemap_jobs.erase(job)
		_end_battlemap_job(job)
		if job.nr != _ground_nr:
			continue  # a ground was applied again meanwhile (stale)
		if job.map == null:
			_settle(false)   # the file was unreadable
			continue
		_default_texture = job.map
		_battlemap_biome = job.biome
		mesh_instance.material_override = _build_ground_material()
		_settle(true)
	set_process(not _battlemap_jobs.is_empty())


## Waits for the job's worker task, if it has one. The map of the ground applied last is kept for the next table.
func _end_battlemap_job(job: Dictionary) -> void:
	if not job.has("task"):
		return
	WorkerThreadPool.wait_for_task_completion(job.task)
	print("TABLE battlemap %s prepared off the main thread in %d ms" % [job.biome, Time.get_ticks_msec() - job.started])
	if job.nr == _ground_nr and job.out[0] != null:
		job.map = ImageTexture.create_from_image(job.out[0])   # the upload stays on the main thread
		_kept_battlemap = {job.path: job.map}


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for job in _battlemap_jobs:   # every worker task is waited for, even when the table goes mid-decode
			_end_battlemap_job(job)


## Battlemaps are delivered very large (up to ~7.5k px); cap the GPU texture at this
## width. Plenty for a 6 ft table on a 4K screen, cuts the upload from ~200 MB to
## ~45 MB — full-size single-shot uploads triggered sporadic texture corruption
## (magenta/rainbow battlemap) on 8 GB laptop GPUs.
const BATTLEMAP_MAX_WIDTH := 4096


## The battlemap image (scaled, RGBA8, with mipmaps) from a cached file on disk (user://), into out[0].
## Thread-safe: touches nothing but the image, so it runs on the worker pool.
static func _battlemap_image_into(path: String, out: Array) -> void:
	var img := Image.new()
	if img.load(path) != OK:
		push_warning("Table: failed to load biome image %s" % path)
		return
	if img.get_width() > BATTLEMAP_MAX_WIDTH:
		var scaled_height := int(round(img.get_height() * float(BATTLEMAP_MAX_WIDTH) / float(img.get_width())))
		img.resize(BATTLEMAP_MAX_WIDTH, scaled_height, Image.INTERPOLATE_LANCZOS)
	# WebP decodes to RGB8 (3-byte stride) — a niche GPU upload path that corrupted
	# into rainbow/magenta hues on NVIDIA here. RGBA8 is the well-trodden 4-byte-
	# aligned path; convert before upload.
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	out[0] = img


## UV scale mapping the fixed 6x4 ft battlemap onto the current table, centred. A 6x4
## table shows the whole image (scale 1); smaller tables show a centred crop (<1).
func _biome_uv_scale() -> Vector2:
	return Vector2(table_size.x / REFERENCE_TABLE_FEET.x, table_size.y / REFERENCE_TABLE_FEET.y)


## Pure world-XZ -> plane-UV parameters for a table size (feet), shared by the ground and base
## projections. Returns { uv_scale, inv_size_m } so a model base can reconstruct the plane UV the
## table's PlaneMesh carries (see base_terrain_top.gdshader). Kept static + pure for testing.
static func plane_uv_params(size_feet: Vector2) -> Dictionary:
	var size_m := Vector2(size_feet.x * FEET_TO_METERS, size_feet.y * FEET_TO_METERS)
	var inv_size := Vector2(
		1.0 / size_m.x if size_m.x > 0.0 else 0.0,
		1.0 / size_m.y if size_m.y > 0.0 else 0.0)
	return {
		"uv_scale": Vector2(size_feet.x / REFERENCE_TABLE_FEET.x, size_feet.y / REFERENCE_TABLE_FEET.y),
		"inv_size_m": inv_size,
	}


## A rect of table-local metres whose ground stays flat (empty = none): the reference ground lifts mounds and 7 mm ridges along terrain walls, which would poke through
## whatever covers the table with a thin skin. Whoever owns that footprint (a generated board) sets it; the biome presenter calls sync_flat_rect() after it builds a ground.
var flat_rect := Rect2()


func set_flat_rect(rect: Rect2) -> void:
	flat_rect = rect
	sync_flat_rect()


## Height (table-local metres) of the ground a generated board lays over the table: its level-0 skin top (0 = the bare table).
## The deployment zones lie on this ground, not on the table plane under it (TerrainOverlay._zone_y).
var ground_lift_m := 0.0


func set_ground_lift(lift_m: float) -> void:
	if is_equal_approx(lift_m, ground_lift_m):
		return
	ground_lift_m = lift_m
	ground_lift_changed.emit(lift_m)


## Writes flat_rect (world metres: min x, min z, max x, max z; zero = none) to the shader uniform of the table mesh's ground and of the shared base top.
func sync_flat_rect() -> void:
	var at := Vector2(global_position.x, global_position.z) if is_inside_tree() else Vector2.ZERO
	var flat := Vector4(flat_rect.position.x + at.x, flat_rect.position.y + at.y, flat_rect.end.x + at.x, flat_rect.end.y + at.y) if flat_rect.has_area() else Vector4.ZERO
	for mat in [mesh_instance.material_override if mesh_instance != null else null, get_base_top_material()]:
		if mat is ShaderMaterial:
			mat.set_shader_parameter("flat_rect", flat)


## The shared terrain-projected material for model base tops. Created on first use; kept current by
## _update_base_top_material() on every ground rebuild. BaseDecor bases reference this one instance.
func get_base_top_material() -> ShaderMaterial:
	if _base_top_material == null:
		_base_top_material = ShaderMaterial.new()
		_base_top_material.shader = BASE_TOP_SHADER
		_update_base_top_material()
	return _base_top_material


## A generated board's own ground under every base: `albedo` is the board's top-down bake (BoardgenGroundBake), `rect` its
## world xz in metres. A null texture or an empty rect hands the bases back to the biome ground.
func set_board_ground(albedo: Texture2D, rect: Rect2) -> void:
	var mat := get_base_top_material()
	var on := albedo != null and rect.has_area()
	mat.set_shader_parameter("has_board", on)
	mat.set_shader_parameter("board_albedo", albedo if on else null)
	mat.set_shader_parameter("board_rect", Vector4(rect.position.x, rect.position.y, 1.0 / rect.size.x, 1.0 / rect.size.y) if on else Vector4.ZERO)


## Refresh the shared base-top material from the CURRENT ground state (texture, uv_scale, detail).
## Mirrors _build_ground_material's parameters so a base reads as a seamless window onto the ground.
func _update_base_top_material() -> void:
	if _base_top_material == null:
		_base_top_material = ShaderMaterial.new()
		_base_top_material.shader = BASE_TOP_SHADER
	var params := plane_uv_params(table_size)
	# The table is at world origin; read global_position only when in-tree (avoids a benign
	# "!is_inside_tree()" engine error in pure-parameter tests that never add the table to the tree).
	var center: Vector3 = global_position if is_inside_tree() else position
	_base_top_material.set_shader_parameter("uv_scale", params["uv_scale"])
	_base_top_material.set_shader_parameter("inv_table_size", params["inv_size_m"])
	_base_top_material.set_shader_parameter("table_center_xz", Vector2(center.x, center.z))
	_base_top_material.set_shader_parameter("uv_axis_sign", BASE_UV_AXIS_SIGN)
	_base_top_material.set_shader_parameter("detail_tiling", DETAIL_TILING)
	_base_top_material.set_shader_parameter("detail_normal_strength", DETAIL_NORMAL_STRENGTH)
	_base_top_material.set_shader_parameter("detail_albedo_strength", 0.12)
	_base_top_material.set_shader_parameter("roughness_value", 0.9)
	# Contact-shadow hint only (subtle rim shading) — the centre reads identical to the board.
	_base_top_material.set_shader_parameter("vignette_strength", BASE_TOP_VIGNETTE_STRENGTH)
	_base_top_material.set_shader_parameter("vignette_start", BASE_TOP_VIGNETTE_START)
	_base_top_material.set_shader_parameter("fallback_color", Vector3(default_color.r, default_color.g, default_color.b))
	if _default_texture != null:
		_base_top_material.set_shader_parameter("albedo_tex", _default_texture)
		_base_top_material.set_shader_parameter("has_texture", true)
	else:
		_base_top_material.set_shader_parameter("has_texture", false)
	# Match the ground's detail relief so the base catches the same sun glints (guarded so the
	# pure-parameter tests, which never build the ground, don't force noise generation).
	if _detail_normal_tex != null:
		_base_top_material.set_shader_parameter("detail_normal", _detail_normal_tex)
	if _detail_height_tex != null:
		_base_top_material.set_shader_parameter("detail_height", _detail_height_tex)


## Generate a seamless tiling noise texture for ground micro-detail. As a normal map
## when `as_normal` is true (surface relief), otherwise a height field (albedo variation).
func _make_detail_noise(as_normal: bool) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.05 if as_normal else 0.035
	noise.fractal_octaves = 4

	var tex := NoiseTexture2D.new()
	tex.width = DETAIL_NOISE_SIZE
	tex.height = DETAIL_NOISE_SIZE
	tex.seamless = true
	tex.noise = noise
	if as_normal:
		tex.as_normal_map = true
		tex.bump_strength = 6.0
	return tex


func _apply_frame_finish(_preset_name: String = "") -> void:
	for child in get_children():
		if child is MeshInstance3D and child.has_meta("graphics_frame_original"):
			if child.has_meta("venue_frame"):   # a venue's frame while one stands round the table (set by the venue)
				child.material_override = child.get_meta("venue_frame")
				continue
			var original: Material = child.get_meta("graphics_frame_original")
			if GraphicsSettings.current_preset >= GraphicsSettings.QualityPreset.MEDIUM:
				original = child.get_meta("graphics_frame_reference", original)
			child.material_override = GraphicsSettings.table_frame_material(
				original, child.get_meta("graphics_frame_axis"))


## The visual rim only: no collider. The invisible 15 cm walls that once kept rolled dice on the table are gone - dice
## roll in the dice roller's own world - because they caught the pick ray aimed at a model just past the edge, on an
## army tray (Player 2's Heroes could not be lifted off the tray; test/table_rim_pick_test.gd).
func _create_table_border(size_meters: Vector2) -> void:
	var border_height = 0.05
	var border_width = 0.015  # thin rim (halved from 0.03)
	var border_material = StandardMaterial3D.new()
	border_material.albedo_color = Color(0.3, 0.2, 0.1)  # Wood color
	border_material.roughness = 0.7

	var positions = [
		Vector3(0, border_height / 2, -size_meters.y / 2 - border_width / 2),  # Front
		Vector3(0, border_height / 2, size_meters.y / 2 + border_width / 2),   # Back
		Vector3(-size_meters.x / 2 - border_width / 2, border_height / 2, 0),  # Left
		Vector3(size_meters.x / 2 + border_width / 2, border_height / 2, 0),   # Right
	]

	var sizes = [
		Vector3(size_meters.x + border_width * 2, border_height, border_width),
		Vector3(size_meters.x + border_width * 2, border_height, border_width),
		Vector3(border_width, border_height, size_meters.y),
		Vector3(border_width, border_height, size_meters.y),
	]

	for i in range(4):
		# Visual border
		var border_mesh = BoxMesh.new()
		border_mesh.size = sizes[i]

		var border_instance = MeshInstance3D.new()
		border_instance.mesh = border_mesh
		border_instance.set_meta("graphics_frame_original", border_material)
		border_instance.set_meta("graphics_frame_axis", i >= 2)
		border_instance.material_override = GraphicsSettings.table_frame_material(border_material, i >= 2)
		border_instance.position = positions[i]
		add_child(border_instance)
