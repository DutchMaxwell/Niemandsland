class_name TerrainGroupBase
extends StaticBody3D
## A single draggable base hosting several terrain visuals — a tree-group "forest" or a
## dangerous-terrain cluster — so they push and rotate as ONE casual-sandbox piece. This is
## the terrain analogue of RegimentTray: members are reparented under the base and ride it
## rigidly. Members are visual-only Node3Ds; the base owns one footprint collider for
## click-selection.
##
## Forests and hazard fields are flat AREA terrain — Forests are Difficult Terrain and
## minefields are Dangerous Terrain in OPR — so a miniature stays at table level inside them
## (the base is NOT on the ground layer). Representation/handling only; no rule is enforced
## here (difficult/dangerous effects live in the measure/terrain code).
##
## Member scatter is seeded so every multiplayer client builds an identical cluster.

# === Constants ===

const GROUP := "terrain_group_base"
## Back-pointer meta set on each member so a click on a member resolves to its base
## (see ObjectManager._regiment_root).
const MEMBER_META := "terrain_group_base"
## Kept in sync with object_manager.gd — movable terrain, off the ground layer so minis
## pass through at table level; mask 0 so it never settles on anything.
const MOVABLE_TERRAIN_COLLISION_LAYER := 4

const INCHES_TO_METERS := 0.0254
## Selection collider height (metres): tall enough that clicking the cluster from a shallow
## camera angle still hits the base, short enough not to block neighbouring drops.
const SELECT_COLLIDER_HEIGHT_M := 0.12

## Sandbox kind ids — kept in sync with ObjectManager.SandboxPropKind (referenced by value,
## not by name, so this class does NOT depend on ObjectManager and the two don't form a
## cyclic class_name dependency that would stall the threaded scene loader).
const KIND_FOREST := 1
const KIND_HAZARD_CLUSTER := 2

## Tree count scales with the oval area (~this many trees per square inch), clamped.
const FOREST_TREE_DENSITY := 0.08
const FOREST_TREE_MAX := 14
## Even fill of the oval via phyllotaxis (sunflower): trees out to this radius fraction at the
## golden angle + a little jitter, so ANY count covers the whole pad evenly without clustering.
const FOREST_FILL_RADIUS := 0.82
const FOREST_JITTER := 0.05
const GOLDEN_ANGLE := 2.39996323
const HAZARD_MINE_COUNT := 6
const TREE_VARIANTS: Array[String] = ["tree_a", "tree_b", "tree_c"]

## A forest is an OVAL textured ground pad (the movable area-terrain base) populated with trees.
## footprint = the oval's bounding box (long axis × widest point); trees scatter inside the
## ellipse. The pad sits UP from the table (a thin plinth) to avoid z-fighting.
const FOREST_FLOOR_TEX_DEFAULT := "res://assets/sandbox_forest_floor.webp"
## EVERY biome (incl. grassland) crops its pad floor from that biome's BATTLEMAP (the same R2 photo
## the table uses) so the pad matches the table ground — keyed by the prop_id biome prefix. The
## bundled FOREST_FLOOR_TEX_DEFAULT above is only the instant fallback shown until the crop loads.
## Kept in sync with ObjectManager's prefix list.
const FOREST_FLOOR_BATTLEMAP_KEY_BY_PREFIX: Dictionary = {
	"": "temperate_grassland",
	"desert_": "arid_desert",
	"tundra_": "frozen_tundra",
	"volcanic_": "volcanic_ash",
	"jungle_": "alien_jungle",
	"urban_": "urban_ruins",
}
## Crop this many inches square out of the battlemap so one tile reads at roughly the same scale
## as FOREST_FLOOR_TILE_INCHES, given the table's reference width (battlemap spans the whole table).
const FOREST_FLOOR_CROP_INCHES := 6.0
const BATTLEMAP_REFERENCE_WIDTH_INCHES := 72.0
## Inset the (seeded-random) crop origin from the battlemap edges so it never samples the border.
const FOREST_FLOOR_CROP_MARGIN := 0.08
## Anti-tiling shader that hides the texture's repetition on larger pads (see the .gdshader).
const FOREST_FLOOR_SHADER := "res://shaders/forest_floor.gdshader"
const FOREST_BASE_THICKNESS_INCHES := 0.12
const FOREST_OVAL_SEGMENTS := 32
## Forest-floor texture tiles every this many inches (≈ the battlefield stone scale ~3.3"), so
## leaves/moss read at the right small size instead of one giant image stretched over the pad.
const FOREST_FLOOR_TILE_INCHES := 3.0

## Tree height range (inches) — each tree is randomly scaled within this for variety. Applied
## to both the R2 GLB (fit to height) and the procedural fallback.
const TREE_MIN_HEIGHT_INCHES := 4.0
const TREE_MAX_HEIGHT_INCHES := 6.0
const TREE_TRUNK_COLOR := Color(0.36, 0.26, 0.16)
const TREE_FOLIAGE_COLOR := Color(0.20, 0.42, 0.18)
const MINE_RADIUS_INCHES := 0.35
const MINE_COLOR := Color(0.22, 0.20, 0.18)

## Per-biome dangerous-terrain GLB props, resolved from HazardsLibrary like the forest trees:
## volcanic → lava crater, jungle/alien → carnivore plant. Biomes not listed (grassland, desert,
## tundra, urban) keep the procedural anti-tank mine. Kept in sync with terrain_overlay.gd
## BIOME_HAZARD_MODELS.
const BIOME_HAZARD_MODEL_BY_PREFIX: Dictionary = {
	"volcanic_": "lava_crater",
	"jungle_": "carnivore_plant",
}
## A fantasy table (aof / aofs / aofr) has no minefield and no warning signs: each biome draws its own hazard prop
## (assets/terrain_systems.json hazard_look). Volcanic keeps the lava crater; the rest fall back to the thorn field.
const FANTASY_HAZARD_MODEL_BY_PREFIX: Dictionary = {
	"": "thorn_field",
	"desert_": "sinkhole",
	"tundra_": "stone_circle",
	"volcanic_": "lava_crater",
}
## Marks the root of fantasy_fallback() (the async GLB upgrade and the tests find it).
const FANTASY_FALLBACK_META := "fantasy_hazard_fallback"
## The footprint diameter (inches) each hazard GLB is scaled to fit (matches terrain_overlay.gd).
const HAZARD_MODEL_DIAMETER_INCHES: Dictionary = {
	"lava_crater": 2.4,
	"carnivore_plant": 1.8,
	"thorn_field": 2.2,
	"sinkhole": 2.4,
	"stone_circle": 2.2,
}
## GLB-prop biomes (lava crater / carnivore plant) place fewer, larger props than a minefield: at most this many.
const HAZARD_PROP_COUNT := 3
## How far a fitted hazard prop reaches from its centre, in footprint radii: the GLB is fit by its bounding box
## (HAZARD_MODEL_DIAMETER_INCHES), and its rim reaches up to 1.17 of that half-width (measured on sinkhole, stone_circle
## and thorn_field), so two props whose centres are two reaches apart never touch.
const HAZARD_PROP_REACH := 1.2
## Hazard props that read as ONE tangle: their props cross on purpose (a thicket, look decision 20.12.) instead of
## standing apart, scattered as before; each prop's base lies on the pad, and a pad that fits only one prop gets one.
const THICKET_HAZARD_MODELS: Array[String] = ["thorn_field", "carnivore_plant"]
## Seeded draws per thicket prop for a spot wholly on the pad (fixed, so every peer builds the same thicket).
const THICKET_SPOT_TRIES := 32
## Textured anti-tank mine — the real R2 asset (an olive disc with the `mine_top` pressure-plate
## texture on top), matching the map-layout minefield (terrain_overlay.gd). The procedural dome is
## only a fallback shown while the `mine_top` panel downloads.
const MINE_DISC_RADIUS_INCHES := 0.3
const MINE_DISC_HEIGHT_INCHES := 0.12
const MINE_BODY_COLOR := Color(0.25, 0.27, 0.18)

# === Public state ===

var prop_id: String = ""
var prop_kind: int = 0
var footprint_inches: Vector2 = Vector2.ZERO
## Biome prefix ("" = grassland) selecting the forest's tree set + floor texture.
var biome_prefix: String = ""
## The table's setting ("grimdark" / "fantasy", GameSystem.setting) when the cluster was built; picks the hazard look.
var table_setting: String = ""

# === Private state ===

## Stored so the async tree upgrade can rebuild the IDENTICAL seeded scatter on every client.
var _seed_val: int = 0
var _trees_lib: TreesLibrary = null
var _tree_upgrade_started: bool = false
## Battlemap source for the non-grassland forest-floor crop (async, one-shot). _floor_mesh is the
## pad whose material gets swapped once the biome battlemap is cropped.
var _biome_lib: BiomeLibrary = null
var _floor_mesh: MeshInstance3D = null
var _floor_upgrade_started: bool = false
var _base_top := 0.0   # the pad top the trees stand on (S8.5 re-grows them there)
## Hazard-prop GLB resolver + one-shot upgrade guard (mirrors the tree upgrade), for biomes whose
## dangerous terrain is a real prop (lava crater / carnivore plant) rather than a procedural mine.
var _hazards_lib: HazardsLibrary = null
var _hazard_upgrade_started: bool = false

# === Public ===

## Set identity + dimensions and build the selection collider. Call once after `new()`.
func configure(p_prop_id: String, p_kind: int, p_footprint_inches: Vector2, p_biome_prefix: String = "") -> void:
	prop_id = p_prop_id
	prop_kind = p_kind
	footprint_inches = p_footprint_inches
	biome_prefix = p_biome_prefix

	add_to_group("selectable")
	add_to_group("terrain")
	add_to_group("sandbox_terrain")
	add_to_group(GROUP)
	collision_layer = MOVABLE_TERRAIN_COLLISION_LAYER
	collision_mask = 0
	set_meta("prop_id", prop_id)
	set_meta("prop_kind", prop_kind)

	_build_select_collider()


## Build and adopt the cluster's members (trees or mines) with a seeded scatter. `trees_lib`
## may be null (procedural trees then). Safe to call once, after adding to the tree.
func build(seed_val: int, trees_lib: TreesLibrary, biome_lib: BiomeLibrary = null, hazards_lib: HazardsLibrary = null) -> void:
	_seed_val = seed_val
	_trees_lib = trees_lib
	_biome_lib = biome_lib
	_hazards_lib = hazards_lib
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	match prop_kind:
		KIND_HAZARD_CLUSTER:
			_build_hazards(rng)
		_:
			_build_forest(rng, trees_lib)


## S8.5: a wood grows another biome's trees in place — the same seeded spots (like the GLB upgrade below), the pad
## re-cropped from that biome's map; footprint, collider and rules stay. Hazard fields keep their own models.
func retheme(prefix: String) -> void:
	if prefix == biome_prefix or prop_kind != KIND_FOREST:
		return
	prop_id = prefix + prop_id.substr(biome_prefix.length())
	biome_prefix = prefix
	set_meta("prop_id", prop_id)
	for child in get_children():
		if child.has_meta(MEMBER_META):
			remove_child(child)
			child.queue_free()
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed_val
	_populate_forest(rng, _trees_lib, _base_top)
	_tree_upgrade_started = false
	if _trees_lib != null and not _trees_lib.all_models_cached(biome_prefix):
		_upgrade_forest_trees(_base_top)
	_floor_upgrade_started = false
	_maybe_upgrade_pad_floor()


## Serialized member arrangement (local position + Y rotation per member) for save files.
func member_states() -> Array:
	var states: Array = []
	for child in get_children():
		if not child.has_meta(MEMBER_META):
			continue
		var n := child as Node3D
		states.append({
			"position": [n.position.x, n.position.y, n.position.z],
			"rotation_y": n.rotation.y,
		})
	return states

# === Private ===

func _build_select_collider() -> void:
	var shape := BoxShape3D.new()
	shape.size = Vector3(
		footprint_inches.x * INCHES_TO_METERS,
		SELECT_COLLIDER_HEIGHT_M,
		footprint_inches.y * INCHES_TO_METERS)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	collider.position.y = SELECT_COLLIDER_HEIGHT_M * 0.5
	add_child(collider)


## Tree count for this oval: scales with its area, clamped to [1, FOREST_TREE_MAX].
func _forest_tree_count() -> int:
	var area := PI * (footprint_inches.x * 0.5) * (footprint_inches.y * 0.5)
	return clampi(int(round(area * FOREST_TREE_DENSITY)), 1, FOREST_TREE_MAX)


## Fill the oval EVENLY (phyllotaxis) with a size-scaled number of trees, each randomly sized
## and turned + a little jitter so it reads natural, not mechanical.
func _build_forest(rng: RandomNumberGenerator, trees_lib: TreesLibrary) -> void:
	var base_top := _build_ground_pad()
	_base_top = base_top
	# Instant pass: real GLB trees where the biome's models are already cached, procedural cones
	# otherwise. If the biome set isn't cached yet, download it and swap the cones for real trees
	# at the SAME seeded layout, so every client converges on identical art.
	_populate_forest(rng, trees_lib, base_top)
	if trees_lib != null and not trees_lib.all_models_cached(biome_prefix):
		_upgrade_forest_trees(base_top)
	# A non-grassland forest swaps its grassland-fallback floor for a crop of the biome battlemap.
	_maybe_upgrade_pad_floor()


## Fill the oval EVENLY (phyllotaxis) with a size-scaled number of trees, each randomly sized and
## turned + a little jitter so it reads natural, not mechanical. Deterministic in `rng`, so a
## re-seeded re-run reproduces the exact scatter (used by the async GLB upgrade below).
func _populate_forest(rng: RandomNumberGenerator, trees_lib: TreesLibrary, base_top: float) -> void:
	var a := footprint_inches.x * INCHES_TO_METERS * 0.5
	var b := footprint_inches.y * INCHES_TO_METERS * 0.5
	var count := _forest_tree_count()
	var base_off := rng.randf_range(0.0, TAU)
	for i in range(count):
		var variant := TREE_VARIANTS[rng.randi() % TREE_VARIANTS.size()]
		var h := rng.randf_range(TREE_MIN_HEIGHT_INCHES, TREE_MAX_HEIGHT_INCHES) * INCHES_TO_METERS
		var tree := _make_tree(variant, trees_lib, h)
		add_child(tree)
		var r := sqrt((i + 0.5) / float(count)) * FOREST_FILL_RADIUS
		var ang := base_off + i * GOLDEN_ANGLE
		var jx := rng.randf_range(-FOREST_JITTER, FOREST_JITTER)
		var jz := rng.randf_range(-FOREST_JITTER, FOREST_JITTER)
		# _make_tree already set position.y so the trunk base sits at 0; ADD the pad top + x/z
		# (don't overwrite y, or the base would sink/float by the GLB's pivot offset).
		tree.position += Vector3(a * (r * cos(ang) + jx), base_top, b * (r * sin(ang) + jz))
		tree.rotation.y = rng.randf_range(0.0, TAU)
		tree.set_meta(MEMBER_META, self)


## Download the biome's tree GLBs, then replace the procedural members with real trees at the
## identical seeded layout. One-shot; the floor pad + collider are left untouched.
func _upgrade_forest_trees(base_top: float) -> void:
	if _tree_upgrade_started or _trees_lib == null:
		return
	_tree_upgrade_started = true
	var ok: bool = await _trees_lib.ensure_all_models(biome_prefix)
	if not ok or not is_instance_valid(self):
		return
	for child in get_children():
		if child.has_meta(MEMBER_META):
			child.queue_free()
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed_val
	_populate_forest(rng, _trees_lib, base_top)


## Crop a tile of this piece's biome battlemap (forest OR hazard, every biome incl. grassland) and
## swap it onto the floor pad (downloading the battlemap if the table hasn't cached it). One-shot;
## the pad was built on the bundled fallback so it's never untextured. An unknown prefix keeps the
## fallback.
func _maybe_upgrade_pad_floor() -> void:
	if _floor_upgrade_started or _biome_lib == null or not is_instance_valid(_floor_mesh):
		return
	var key: String = FOREST_FLOOR_BATTLEMAP_KEY_BY_PREFIX.get(biome_prefix, "")
	if key.is_empty():
		return  # unknown prefix — keep the bundled fallback
	_floor_upgrade_started = true
	var path: String = _biome_lib.get_cached_path(key)
	if path.is_empty():
		path = await _biome_lib.ensure_biome(key)
	if path.is_empty() or not is_instance_valid(self) or not is_instance_valid(_floor_mesh):
		return  # unavailable / offline — keep the grassland fallback
	var crop_tex := _crop_floor_tile(path)
	if crop_tex == null:
		return
	_floor_mesh.material_override = _forest_floor_material_for_texture(crop_tex)


## Bake a tile-sized square crop of the battlemap WebP at `path` into an ImageTexture. The crop
## origin is seeded-random within an inset region, so each forest samples a different patch (no two
## pads look identical) and the anti-tiling shader hides the crop's own repetition. Seeded from
## _seed_val so every multiplayer client crops the identical patch.
func _crop_floor_tile(path: String) -> Texture2D:
	var img := Image.new()
	if img.load(ProjectSettings.globalize_path(path)) != OK:
		push_warning("TerrainGroupBase: failed to load battlemap %s" % path)
		return null
	var px_per_inch := float(img.get_width()) / BATTLEMAP_REFERENCE_WIDTH_INCHES
	var crop_px := clampi(int(round(FOREST_FLOOR_CROP_INCHES * px_per_inch)), 1, mini(img.get_width(), img.get_height()))
	var margin_x := int(img.get_width() * FOREST_FLOOR_CROP_MARGIN)
	var margin_y := int(img.get_height() * FOREST_FLOOR_CROP_MARGIN)
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed_val
	var ox := rng.randi_range(margin_x, maxi(margin_x, img.get_width() - crop_px - margin_x))
	var oy := rng.randi_range(margin_y, maxi(margin_y, img.get_height() - crop_px - margin_y))
	var crop := img.get_region(Rect2i(ox, oy, crop_px, crop_px))
	if crop.get_format() != Image.FORMAT_RGBA8:
		crop.convert(Image.FORMAT_RGBA8)  # WebP RGB8 can corrupt on some NVIDIA GPUs (see GPU memory)
	crop.generate_mipmaps()
	return ImageTexture.create_from_image(crop)


## The oval ground pad (shared by forests and dangerous-terrain clusters): a thin elliptical disc
## (custom mesh so the floor texture tiles at a real-world scale via planar UVs, not one stretched
## image) sitting up from the table. Returns its top Y (where the trees / mines stand).
func _build_ground_pad() -> float:
	var a := footprint_inches.x * INCHES_TO_METERS * 0.5
	var b := footprint_inches.y * INCHES_TO_METERS * 0.5
	var t := FOREST_BASE_THICKNESS_INCHES * INCHES_TO_METERS
	var tile := FOREST_FLOOR_TILE_INCHES * INCHES_TO_METERS
	var seg := FOREST_OVAL_SEGMENTS
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(seg):
		var a0 := TAU * i / seg
		var a1 := TAU * (i + 1) / seg
		var p0 := Vector3(a * cos(a0), t, b * sin(a0))
		var p1 := Vector3(a * cos(a1), t, b * sin(a1))
		# Top fan (planar UVs from world XZ → tiles every `tile`).
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(Vector3(0, t, 0))
		st.set_uv(Vector2(p0.x / tile, p0.z / tile)); st.add_vertex(p0)
		st.set_uv(Vector2(p1.x / tile, p1.z / tile)); st.add_vertex(p1)
		# Rim down to the table, outward-facing.
		var b0 := Vector3(p0.x, 0, p0.z)
		var b1 := Vector3(p1.x, 0, p1.z)
		var nrm := Vector3(cos(a0), 0, sin(a0))
		st.set_normal(nrm)
		st.set_uv(Vector2(0, 0)); st.add_vertex(p0)
		st.set_uv(Vector2(0, 1)); st.add_vertex(b0)
		st.set_uv(Vector2(1, 1)); st.add_vertex(b1)
		st.set_uv(Vector2(0, 0)); st.add_vertex(p0)
		st.set_uv(Vector2(1, 1)); st.add_vertex(b1)
		st.set_uv(Vector2(1, 0)); st.add_vertex(p1)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _forest_floor_material()
	add_child(mi)
	_floor_mesh = mi
	return t


## The initial floor material: every forest builds on the grassland tile; non-grassland biomes then
## async-swap to a crop of their battlemap (see _maybe_upgrade_pad_floor).
func _forest_floor_material() -> Material:
	var tex := _load_texture(FOREST_FLOOR_TEX_DEFAULT)
	if tex == null:
		return _forest_floor_fallback_material()
	return _forest_floor_material_for_texture(tex)


## Wrap a floor texture in the anti-tiling shader (it samples a second rotated tap + varies macro
## brightness, hiding the repetition on larger pads); falls back to a plain tiled material if the
## shader fails to load. Shared by the initial build and the battlemap-crop swap.
func _forest_floor_material_for_texture(tex: Texture2D) -> Material:
	var shader: Shader = load(FOREST_FLOOR_SHADER) if ResourceLoader.exists(FOREST_FLOOR_SHADER) else null
	if shader == null:
		var plain := _forest_floor_fallback_material()
		plain.albedo_texture = tex
		plain.albedo_color = Color.WHITE
		return plain
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("albedo_tex", tex)
	return mat


func _forest_floor_fallback_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = TREE_FOLIAGE_COLOR.darkened(0.4)
	mat.roughness = 1.0
	mat.metallic = 0.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.texture_repeat = true                       # UVs tile the texture across the pad
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


static var _tex_cache: Dictionary = {}

static func _load_texture(path: String) -> Texture2D:
	if _tex_cache.has(path):
		return _tex_cache[path]
	var tex: Texture2D = load(path) if ResourceLoader.exists(path) else null
	_tex_cache[path] = tex
	return tex


## A dangerous-terrain cluster: the SAME oval ground pad the forests use (so dangerous terrain reads
## as area terrain with a biome-matched base, not bare props on the table), populated with the
## biome's hazard props sitting ON the pad — a procedural anti-tank mine by default, or the biome's
## GLB prop (volcanic lava crater, jungle/alien carnivore plant) where one exists. The pad is
## biome-aware via the shared battlemap-crop upgrade below.
func _build_hazards(rng: RandomNumberGenerator) -> void:
	var base_top := _build_ground_pad()
	var model := hazard_model_for(biome_prefix, table_setting)
	var count := HAZARD_PROP_COUNT if not model.is_empty() else HAZARD_MINE_COUNT
	_scatter_hazards(model, rng, base_top, count)
	# Download the needed hazard asset (the biome's GLB prop, or the textured mine's panel) if it
	# isn't cached, then swap the procedural fallbacks for the real art at the SAME seeded layout
	# (mirrors the forest tree upgrade).
	if _needs_hazard_asset(model):
		_upgrade_hazard_props(base_top, model, count)
	# Swap the bundled-fallback pad floor for a crop of the biome battlemap (every biome).
	_maybe_upgrade_pad_floor()


## A hazard member: the biome's GLB prop (lava crater / carnivore plant) fit to its footprint if
## cached, else the textured anti-tank mine (or its procedural dome while the panel downloads).
## Consumes no RNG, so the async upgrade re-scatters the identical seeded layout.
func _make_hazard_member(model: String) -> Node3D:
	if not model.is_empty() and _hazards_lib != null:
		var scene := _hazards_lib.get_model_scene(model)
		if scene != null:
			var inst := scene.instantiate() as Node3D
			var d: float = float(HAZARD_MODEL_DIAMETER_INCHES.get(model, 2.0)) * INCHES_TO_METERS
			_fit_to_diameter(inst, d)
			return inst
	return fantasy_fallback() if table_setting == GameSystem.SETTING_FANTASY else _make_mine()


## The hazard prop of a biome on a table of `setting`: a GLB model name, or "" for the anti-tank mine (grimdark only).
static func hazard_model_for(prefix: String, setting: String) -> String:
	if setting == GameSystem.SETTING_FANTASY:
		return FANTASY_HAZARD_MODEL_BY_PREFIX.get(prefix, "thorn_field")
	return BIOME_HAZARD_MODEL_BY_PREFIX.get(prefix, "")


## What a fantasy table shows while its hazard GLB is not cached (offline, first use): a dark trampled patch with a few low stones -
## never the mine. Low (0.25 in) so models on Dangerous terrain stay readable.
static func fantasy_fallback() -> Node3D:
	var root := Node3D.new()
	root.name = "FantasyHazardFallback"
	root.set_meta(FANTASY_FALLBACK_META, true)
	var earth := StandardMaterial3D.new()
	earth.albedo_color = Color(0.24, 0.19, 0.14)
	earth.roughness = 0.95
	var patch := CylinderMesh.new()
	patch.top_radius = 0.9 * INCHES_TO_METERS
	patch.bottom_radius = 1.0 * INCHES_TO_METERS
	patch.height = 0.04 * INCHES_TO_METERS
	var disc := MeshInstance3D.new()
	disc.mesh = patch
	disc.material_override = earth
	disc.position.y = patch.height * 0.5
	root.add_child(disc)
	for i in 5:
		var stone := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.22, 0.25, 0.16) * INCHES_TO_METERS
		stone.mesh = box
		stone.material_override = earth
		var a := TAU * i / 5.0
		stone.position = Vector3(cos(a), 0.0, sin(a)) * 0.65 * INCHES_TO_METERS + Vector3(0, box.size.y * 0.5, 0)
		stone.rotation.y = a
		root.add_child(stone)
	return root


## Whether the biome's hazard art still needs downloading (so the procedural fallback should be
## upgraded once it lands): the GLB prop for lava/plant biomes, else the `mine_top` panel.
func _needs_hazard_asset(model: String) -> bool:
	if _hazards_lib == null:
		return false
	if not model.is_empty():
		return _hazards_lib.get_cached_model_path(model).is_empty()
	return _hazards_lib.get_cached_path("mine_top").is_empty()


## Download the biome's hazard art (GLB prop, or the textured mine's panel), then replace the
## procedural fallbacks with the real art at the identical seeded layout. One-shot; the pad + floor
## are left untouched. Mirrors _upgrade_forest_trees.
func _upgrade_hazard_props(base_top: float, model: String, count: int) -> void:
	if _hazard_upgrade_started or _hazards_lib == null:
		return
	_hazard_upgrade_started = true
	var ok: bool
	if not model.is_empty():
		ok = await _hazards_lib.ensure_model(model)
	else:
		ok = await _hazards_lib.ensure_panel("mine_top")
	if not ok or not is_instance_valid(self):
		return
	for child in get_children():
		if child.has_meta(MEMBER_META):
			child.queue_free()
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed_val
	_scatter_hazards(model, rng, base_top, count)


## The field's hazard members: mines scatter freely; GLB props (and their fallbacks) stand apart on the pad at the
## spots of hazard_prop_spots with a seeded facing, so two props never overlap (the same layout before and after the
## GLB upgrade, and on every peer).
func _scatter_hazards(model: String, rng: RandomNumberGenerator, base_top: float, count: int) -> void:
	if model.is_empty():
		for i in range(count):
			_adopt_scattered(_make_hazard_member(model), rng, base_top)
		return
	var d_in := float(HAZARD_MODEL_DIAMETER_INCHES.get(model, 2.0))
	var thicket := model in THICKET_HAZARD_MODELS
	var spots := hazard_prop_spots(footprint_inches, d_in, count)
	if thicket and spots.size() > 1:
		spots.clear()
		for i in count:   # per prop: its spot, then its facing (the draw order of the free scatter)
			spots.append(thicket_spot(footprint_inches, d_in, rng))
			_place_hazard_member(model, spots[i], rng, base_top)
		return
	for spot: Vector2 in spots:
		_place_hazard_member(model, spot, rng, base_top)


func _place_hazard_member(model: String, spot: Vector2, rng: RandomNumberGenerator, base_top: float) -> void:
	var member := _make_hazard_member(model)
	add_child(member)
	member.position = Vector3(spot.x, 0.0, spot.y) * INCHES_TO_METERS + Vector3.UP * base_top
	member.rotation.y = rng.randf_range(0.0, TAU)
	member.set_meta(MEMBER_META, self)


## Up to `count` prop centres (inches, pad-local) for props `diameter_in` across on the oval pad of `footprint` (inches):
## evenly along the pad's long axis, each prop wholly on the pad and no two closer than two reaches, so rims never
## overlap. A pad that fits only one gets one intact prop in its middle. Draws no RNG.
static func hazard_prop_spots(footprint: Vector2, diameter_in: float, count: int) -> Array[Vector2]:
	var spots: Array[Vector2] = []
	if count <= 0:
		return spots
	var reach := diameter_in * 0.5 * HAZARD_PROP_REACH
	var long_x := footprint.x >= footprint.y
	var semi := Vector2(footprint.x, footprint.y) * 0.5 if long_x else Vector2(footprint.y, footprint.x) * 0.5
	var room := 0.0   # how far from the middle a prop's centre may stand along the long axis, still wholly on the pad
	while room + 0.02 <= semi.x and _disc_on_oval(Vector2(room + 0.02, 0.0), reach, semi):
		room += 0.02
	var n := mini(count, 1 + int(floor(room / reach))) if _disc_on_oval(Vector2.ZERO, reach, semi) else 1
	for k in n:
		var t := 0.0 if n == 1 else -room + 2.0 * room * k / (n - 1)
		spots.append(Vector2(t, 0.0) if long_x else Vector2(0.0, t))
	return spots


## One thicket prop's centre (inches, pad-local): the free scatter's seeded draw inside the pad (FOREST_FILL_RADIUS),
## redrawn while the prop's base (its footprint, `diameter_in` across) would leave the pad; the middle if no draw fits.
static func thicket_spot(footprint: Vector2, diameter_in: float, rng: RandomNumberGenerator) -> Vector2:
	var semi := footprint * 0.5
	for t in THICKET_SPOT_TRIES:
		var r := sqrt(rng.randf()) * FOREST_FILL_RADIUS
		var ang := rng.randf_range(0.0, TAU)
		var p := Vector2(semi.x * r * cos(ang), semi.y * r * sin(ang))
		if _disc_on_oval(p, diameter_in * 0.5, semi):
			return p
	return Vector2.ZERO


## Whether a disc of radius `r` centred at `c` lies wholly inside the oval of semi-axes `semi` (same frame).
static func _disc_on_oval(c: Vector2, r: float, semi: Vector2) -> bool:
	for k in 32:
		var p := c + Vector2(cos(TAU * k / 32.0), sin(TAU * k / 32.0)) * r
		if (p.x * p.x) / (semi.x * semi.x) + (p.y * p.y) / (semi.y * semi.y) > 1.0:
			return false
	return true


## Parent a member, scatter it WITHIN THE OVAL PAD (the ellipse, not the bounding box, so members
## sit on the visible pad), lift it onto the pad top, give it a random facing + a back-pointer.
func _adopt_scattered(member: Node3D, rng: RandomNumberGenerator, base_top: float) -> void:
	add_child(member)
	var a := footprint_inches.x * INCHES_TO_METERS * 0.5
	var b := footprint_inches.y * INCHES_TO_METERS * 0.5
	# Uniform-area fill of the ellipse (sqrt for even radial density), clamped to the same fill
	# fraction the forest trees use, so mines stay clear of the pad rim.
	var r := sqrt(rng.randf()) * FOREST_FILL_RADIUS
	var ang := rng.randf_range(0.0, TAU)
	member.position = Vector3(a * r * cos(ang), base_top, b * r * sin(ang))
	member.rotation.y = rng.randf_range(0.0, TAU)
	member.set_meta(MEMBER_META, self)


## A tree member at the given height (metres): the R2 GLB fit to height if cached, else a
## procedural trunk + foliage cone.
func _make_tree(variant: String, trees_lib: TreesLibrary, height_m: float) -> Node3D:
	if trees_lib != null:
		var scene := trees_lib.get_model_scene(biome_prefix + variant)
		if scene != null:
			var inst := scene.instantiate() as Node3D
			_fit_height(inst, height_m)
			return inst
	var root := Node3D.new()
	var h := height_m
	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = TREE_TRUNK_COLOR
	trunk_mat.roughness = 0.95
	var trunk := CylinderMesh.new()
	trunk.top_radius = h * 0.05
	trunk.bottom_radius = h * 0.06
	trunk.height = h * 0.4
	root.add_child(_mesh_node(trunk, trunk_mat, Vector3(0, h * 0.2, 0)))
	var foliage_mat := StandardMaterial3D.new()
	foliage_mat.albedo_color = TREE_FOLIAGE_COLOR
	foliage_mat.roughness = 0.95
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = h * 0.3
	cone.height = h * 0.7
	root.add_child(_mesh_node(cone, foliage_mat, Vector3(0, h * 0.6, 0)))
	return root


## A mine member: the real textured anti-tank mine (olive disc + the `mine_top` pressure-plate
## texture) if the panel is cached, else a low procedural dome while it downloads.
func _make_mine() -> Node3D:
	var tex: Texture2D = _hazards_lib.get_texture("mine_top") if _hazards_lib != null else null
	if tex != null:
		return _make_textured_mine(tex)
	return _make_procedural_mine()


## The textured anti-tank mine (mirrors terrain_overlay.gd _create_textured_mine): a flat olive disc
## with the keyed-alpha `mine_top` pressure-plate texture laid on top.
func _make_textured_mine(top_tex: Texture2D) -> Node3D:
	var radius := MINE_DISC_RADIUS_INCHES * INCHES_TO_METERS
	var height := MINE_DISC_HEIGHT_INCHES * INCHES_TO_METERS
	var root := Node3D.new()
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = MINE_BODY_COLOR
	body_mat.roughness = 0.9
	body_mat.metallic = 0.0
	var disc := CylinderMesh.new()
	disc.top_radius = radius
	disc.bottom_radius = radius
	disc.height = height
	root.add_child(_mesh_node(disc, body_mat, Vector3(0, height * 0.5, 0)))
	var top_mat := StandardMaterial3D.new()
	top_mat.albedo_texture = top_tex
	top_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	top_mat.alpha_scissor_threshold = 0.5
	top_mat.roughness = 0.9
	top_mat.metallic = 0.0
	top_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var top_quad := QuadMesh.new()
	top_quad.size = Vector2(radius * 2.0, radius * 2.0)
	var top := _mesh_node(top_quad, top_mat, Vector3(0, height + 0.001, 0))
	top.rotation.x = -PI * 0.5
	root.add_child(top)
	return root


## A low dark dome — the procedural fallback shown only while the mine texture downloads.
func _make_procedural_mine() -> Node3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = MINE_COLOR
	mat.metallic = 0.4
	mat.roughness = 0.6
	var dome := SphereMesh.new()
	var r := MINE_RADIUS_INCHES * INCHES_TO_METERS
	dome.radius = r
	dome.height = r
	return _mesh_node(dome, mat, Vector3(0, r * 0.2, 0))


func _mesh_node(mesh: Mesh, mat: Material, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	return mi


## Uniformly scale a runtime GLB to a target height (metres) and drop its base to y = 0.
static func _fit_height(node: Node3D, target_h: float) -> void:
	var aabb: AABB = _mesh_aabb(node, Transform3D.IDENTITY, AABB(), true)[1]
	if aabb.size.y < 0.0001 or target_h < 0.0001:
		return
	var s := target_h / aabb.size.y
	node.scale = Vector3(s, s, s)
	node.position.y = -aabb.position.y * s


## Uniformly scale a runtime GLB so its widest XZ footprint = target diameter (metres), base at
## y = 0. Used for hazard props (lava crater / carnivore plant), which are sized by footprint, not
## height (a flat crater would mis-scale if fit by height).
static func _fit_to_diameter(node: Node3D, target_d: float) -> void:
	var aabb: AABB = _mesh_aabb(node, Transform3D.IDENTITY, AABB(), true)[1]
	var d := maxf(aabb.size.x, aabb.size.z)
	if d < 0.0001 or target_d < 0.0001:
		return
	var s := target_d / d
	node.scale = Vector3(s, s, s)
	node.position.y = -aabb.position.y * s


static func _mesh_aabb(node: Node, xform: Transform3D, acc: AABB, first: bool) -> Array:
	var node_xform := xform
	if node is Node3D:
		node_xform = xform * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var mesh_aabb: AABB = node_xform * (node as MeshInstance3D).mesh.get_aabb()
		acc = mesh_aabb if first else acc.merge(mesh_aabb)
		first = false
	for child: Node in node.get_children():
		var result := _mesh_aabb(child, node_xform, acc, first)
		first = result[0]
		acc = result[1]
	return [first, acc]
