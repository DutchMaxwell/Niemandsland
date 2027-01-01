extends Node3D
## Terrain Overlay - Displays terrain zones on the 3D table surface
##
## Shows colored, transparent overlays for each terrain type placed on the map layout editor.
## Meshes are positioned slightly above the table surface to prevent z-fighting.
##
## The overlay automatically updates when the map layout changes and applies rotation
## to match the grid orientation.

# ==============================================================================
# CONSTANTS
# ==============================================================================

const INCHES_TO_METERS := 0.0254
const GRID_SIZE_INCHES := 3.0
const FINE_GRID_SIZE_INCHES := 1.0  # 1" grid for custom zone editing

## Height offset above table to prevent z-fighting (2mm)
const Z_FIGHT_OFFSET := 0.002

## Flat-overlay heights above the TABLE SURFACE (world metres). Draw order between these
## near-coplanar TRANSPARENT layers is fixed by the *_RENDER_PRIORITY constants above, NOT by
## these sub-mm Y values, so they never flip with the camera angle. The deployment zone sits
## just above the table — BELOW the unit base bodies (which span 0–3 mm, see opr_army_manager)
## — so it reads as printed on the table UNDER the minis instead of tinting the lower two-thirds
## of every base (issue #71). The overlay node sits at Z_FIGHT_OFFSET, so child positions are
## derived as (WORLD_Y - Z_FIGHT_OFFSET).
const TERRAIN_TILE_WORLD_Y := 0.001
const DEPLOYMENT_ZONE_WORLD_Y := 0.0006  # just above the table, under the base bodies (issue #71)
const OBJECTIVE_WORLD_Y := 0.003
const SEIZE_RING_HEIGHT := 0.002  # the 3" seize ring disc; the token sits on top of it
## The translucent 3" seize-area ring is drawn just above the table, UNDER the unit base bodies
## (which span 0–3 mm), so the opaque bases occlude it where they overlap — it tints the table,
## not the bases / on-model tokens standing on the objective (issue #71). render_priority keeps it
## above the terrain tiles + deployment zone. The objective TOKEN (opaque) stays up at OBJECTIVE_WORLD_Y.
const SEIZE_RING_WORLD_Y := 0.0006

## Render priority deterministically orders the near-coplanar TRANSPARENT overlay layers so
## they never flip draw order as the camera orbits (issue #71). Higher = drawn on top. Opaque
## layers (table, unit bases, objective tokens) sort by depth and need no priority; battlefield
## blood/oil stains sit at priority 1 (see battlefield_stains.gd), between tiles and zones.
const TERRAIN_TILE_RENDER_PRIORITY := 0
const DEPLOYMENT_ZONE_RENDER_PRIORITY := 2
const SEIZE_RING_RENDER_PRIORITY := 3

## Mesh size reduction factor to show grid lines between cells
const CELL_SIZE_REDUCTION := 0.95

## Terrain type enumeration (matches map_layout.gd TerrainType enum)
enum TerrainType {
	NONE = 0,
	RUINS = 1,
	FOREST = 2,
	CONTAINER = 3,
	DANGEROUS = 4
}

## Overlay display mode for terrain visualization
## FLAT: Colored 2D planes only (default, existing behavior)
## MODELS: 3D GLB models only (generated terrain)
## BOTH: 2D planes + 3D models overlaid
enum OverlayMode {
	FLAT = 0,
	MODELS = 1,
	BOTH = 2
}

## Deployment zone types
## NOTE: Only FRONT_LINE is included from OPR free rules.
## Other deployment types (Ground War, Spearhead, etc.) are behind OPR's paywall.
## CUSTOM allows players to draw their own deployment zones using polygon vertices.
enum DeploymentType {
	NONE = 0,
	FRONT_LINE = 1,   # 12" from long edges (OPR free rules)
	CUSTOM = 2,       # User-defined polygon zones
	STYLE = 3         # A DeploymentCatalog style (polygons + discs), see set_style_zones
}

## Front Line: each player's zone reaches this far in from their long table edge (inches; OPR free rules, Front Line).
const FRONT_LINE_DEPTH_INCHES := 12.0
## An objective is seized by a model within this distance (inches; OPR Solo & Co-Op v3.5.0 p.6); its ring shows it.
const OBJECTIVE_SEIZE_RADIUS_INCHES := 3.0


## The Front Line zones of a table of `table_feet` (feet) on the table plane, centred on the table, in metres: x along
## the long edge, y along world Z. Player 1 first (the -Z edge), then player 2. Pure: the setup's picture draws these too.
## `axis` = "z" for the long edges, "x" for the short edges (AoFS Advanced 3.6.1 one table edge).
static func front_line_zone_rects(table_feet: Vector2, axis: String = "z") -> Array[Rect2]:
	var size_m := table_feet * 12.0 * INCHES_TO_METERS
	var depth_m := FRONT_LINE_DEPTH_INCHES * INCHES_TO_METERS
	if axis == "x":
		return [Rect2(-size_m.x / 2.0, -size_m.y / 2.0, depth_m, size_m.y),
			Rect2(size_m.x / 2.0 - depth_m, -size_m.y / 2.0, depth_m, size_m.y)]
	return [Rect2(-size_m.x / 2.0, -size_m.y / 2.0, size_m.x, depth_m),
		Rect2(-size_m.x / 2.0, size_m.y / 2.0 - depth_m, size_m.x, depth_m)]

# Terrain colors (matching map_layout.gd)
const TERRAIN_COLORS := {
	TerrainType.RUINS: Color(0.3, 0.5, 0.8, 0.4),      # Blue
	TerrainType.FOREST: Color(0.2, 0.6, 0.2, 0.4),     # Green
	TerrainType.CONTAINER: Color(0.6, 0.4, 0.2, 0.4),  # Brown
	TerrainType.DANGEROUS: Color(0.8, 0.2, 0.2, 0.4)   # Red
}

# Deployment zone colors
const DEPLOYMENT_COLORS := {
	"player1": Color(0.2, 0.5, 1.0, 0.3),  # Blue for Player 1
	"player2": Color(1.0, 0.3, 0.2, 0.3)   # Red for Player 2
}

## Scout deployment phase overlay colors & geometry (issue #4645).
const SCOUT_ZONE_FILL_COLOR := Color(0.14, 0.78, 0.86, 0.22)
const SCOUT_ZONE_RIM_COLOR := Color(0.24, 0.92, 0.98, 0.95)
const SCOUT_EXCLUSION_FILL_COLOR := Color(0.95, 0.16, 0.14, 0.22)
const SCOUT_EXCLUSION_RIM_COLOR := Color(1.0, 0.22, 0.18, 0.95)
const PHASE_OVERLAY_RIM_WIDTH_M := 0.22 * INCHES_TO_METERS
const PHASE_OVERLAY_RIM_RISE_M := 0.0003
const PLACEMENT_SCOUT_ZONE := &"scout_zone"   # the Scout band: the allowed area
const PLACEMENT_SCOUT_GAP := &"scout_gap"     # the Scout gap around enemy units that are not Scouts: a no-go area
const PLACEMENT_AMBUSH_NO_GO := &"ambush_no_go"   # the arrival rings around enemy units during an Ambush placement
const PLACEMENT_AMBUSH_WAIVER := &"ambush_waiver"   # own Ambush Beacon circles: no enemy distance restriction inside
const SCOUT_EXCLUSION_SEGMENTS := 48

# ==============================================================================
# PROCEDURAL TERRAIN PROP DIMENSIONS (inches)
# ==============================================================================
# All terrain props (walls, trees, containers, dangerous hazards) are built from
# primitive meshes with the shared holographic material. Since the elevation program
# these ARE the sight heights: the volume registry extrudes every piece to the very
# number its mesh is built from, so what the table looks like is what the rules measure.
# The per-TYPE heights are declared once in the pure module (TerrainRules) and only
# aliased here — one wood is 3.4" tall in the mesh, in the registry and in the editor.

const WALL_HEIGHT_INCHES := 2.5
const WALL_THICKNESS_INCHES := 0.25
const CORNER_SIZE_INCHES := 0.25

const TREE_TRUNK_HEIGHT_INCHES := 1.2
const TREE_TRUNK_RADIUS_INCHES := 0.25
const TREE_CROWN_HEIGHT_INCHES := 2.2
const TREE_CROWN_RADIUS_INCHES := 1.0

## Textured deciduous trees (R2 panels via TreesLibrary): each tree is two crossed
## alpha-scissor quads showing a keyed tree photo — organic from every angle, with a
## deterministic per-tree variant / size / facing so all clients match. The procedural
## trunk+cone above stays as the offline fallback.
const TREE_HEIGHT_INCHES := TerrainRules.FOREST_HEIGHT_INCHES  # billboard height at 100% (trunk+crown of the fallback)
const TREE_SCALE_MIN := 0.75
const TREE_SCALE_MAX := 1.25
const TREE_CROWN_CAP_FRAC := 0.68  # crown-cap quad height (the crown's widest point)
const TREE_MODEL_MIN_DEPTH_RATIO := 0.05  # thinner GLBs are degenerate "relief" slabs -> billboard

const CONTAINER_LENGTH_INCHES := 6.0
const CONTAINER_DEPTH_INCHES := 3.0
const CONTAINER_HEIGHT_INCHES := TerrainRules.CONTAINER_HEIGHT_INCHES

## Height of a grid-painted RUINS zone for the 3D volume registry (elevation program, Phase A).
## Painted ruins stand for the two-storey shelf ruins whose upper floor sits at 6", so that is how
## tall the zone is: a model on a 6" roof looks over it, a model on the ground does not.
const RUIN_ZONE_HEIGHT_INCHES := TerrainRules.RUIN_ZONE_HEIGHT_INCHES

const MINE_BOTTOM_RADIUS_INCHES := 0.7
const MINE_TOP_RADIUS_INCHES := 0.3
const MINE_HEIGHT_INCHES := 0.5

const PUDDLE_RADIUS_INCHES := 1.3
const PUDDLE_HEIGHT_INCHES := 0.08

## Textured minefield props (R2 via HazardsLibrary): flat anti-tank mine discs wearing
## the pressure-plate texture on top, and warning signs on posts at the field corners.
const MINE_DISC_RADIUS_INCHES := 0.3
const MINE_DISC_HEIGHT_INCHES := 0.12
const SIGN_WIDTH_INCHES := 0.9
const SIGN_POST_HEIGHT_INCHES := 1.2
const SIGN_POST_RADIUS_INCHES := 0.04
const MINE_BODY_COLOR := Color(0.25, 0.27, 0.18)  # olive-drab side of the mine disc
const SIGN_POST_COLOR := Color(0.35, 0.33, 0.3)   # weathered steel post
## Z-fight margin for overlays on SMALL props (mine top, sign plates). The global
## Z_FIGHT_OFFSET (2 mm) is sized for walls — on a 3 mm mine disc it visibly floats.
const PROP_SURFACE_LIFT := 0.0003

## Glowing lava pool: the DANGEROUS-terrain prop in the volcanic biome (replaces the mine
## disc; no warning signs there — the lava is self-evident). A shallow molten disc with a
## dark cooled-crust rim, emissive so it glows under the scene's bloom. Decorative:
## dangerous terrain stays passable (OPR: Dangerous, not Impassable). Orientation is
## seeded from the object's identity (deterministic -> MP/save safe; never a global RNG).
const LAVA_POOL_RADIUS_INCHES := 1.0
const LAVA_POOL_HEIGHT_INCHES := 0.05        # very shallow molten pool
const LAVA_POOL_SIDES := 9                     # low-poly disc -> slightly irregular rim
const LAVA_CORE_FRAC := 0.72                   # bright molten core radius vs the crust rim
const LAVA_CRUST_COLOR := Color(0.09, 0.05, 0.04)     # dark cooled basalt crust rim
const LAVA_EMISSION_COLOR := Color(1.0, 0.35, 0.06)    # molten orange-red core
## Emission is kept LOW: the scene runs a strong bloom, so even a low multiplier reads as
## molten glow. Higher values blow the whole pool to flat white and hide the texture.
const LAVA_EMISSION_ENERGY := 0.7              # procedural-fallback core
## R2 hazard panel name for the lava-pool texture (top-down round molten pool, alpha-keyed);
## used as both albedo and emission map. Until cached, the pool uses the procedural fallback.
const LAVA_PANEL := "lava_pool"
const LAVA_TEXTURE_EMISSION_ENERGY := 0.35     # textured pool (the texture is already bright)

## Preferred prop: a TRELLIS 3D lava CRATER GLB (rocky bowl + molten lava, overflowing the
## rim). Scaled to this footprint and given a targeted OmniLight for the emanating glow.
## Falls back to the texture quad, then the procedural pool, until the GLB is cached.
const LAVA_CRATER_MODEL := "lava_crater"
const LAVA_CRATER_DIAMETER_INCHES := 2.4       # footprint the GLB is scaled to fit
## Craters must not overlap: the dense grassland minefield layout (MINES_PER_CELL) is
## thinned at render time for volcanic to non-overlapping craters at least this far apart
## (centre-to-centre, a touch over a crater diameter). This naturally yields ~3-5 craters
## per dangerous field; the rest of the mine slots are skipped.
const CRATER_MIN_SPACING_INCHES := LAVA_CRATER_DIAMETER_INCHES * 1.1
## Targeted glow light for each crater (the molten lava). Every kept crater gets one — they
## are few (non-overlapping) so the scene isn't flooded, and no field is left dark.
const LAVA_LIGHT_COLOR := Color(1.0, 0.45, 0.13)
const LAVA_LIGHT_RANGE_M := 0.17
const LAVA_LIGHT_ENERGY := 0.4   # dialed down — the craters were still radiating too hard
const LAVA_LIGHT_HEIGHT_M := 0.02

## Alien-jungle dangerous terrain: a TRELLIS 3D carnivorous-plant clump GLB. Same
## non-overlapping thinning as the lava craters (CRATER_MIN_SPACING_INCHES, ~3-5 per field).
## No glow light (unlike the lava crater). Per-biome model picked in update_placed_objects.
const BIOME_HAZARD_MODELS := {"volcanic_": LAVA_CRATER_MODEL, "jungle_": "carnivore_plant"}
const CARNIVORE_MODEL := "carnivore_plant"
const CARNIVORE_DIAMETER_INCHES := 1.8

## Textured ruins walls (first pass): the wall + corner-post props use a lit, world-
## triplanar stone material instead of the hologram look (other props stay holographic for
## now). The texture repeats every STONE_TILE_METERS in world space.
const RUINS_WALL_TEX_PATH := "res://assets/terrain/props/ruins_wall.webp"
const STONE_TILE_METERS := 0.085  # ~3.3" per tile -> ~1 cm stone blocks at 28 mm scale

## Shell-wall ruins (second pass): per-role mossy masonry panels delivered on demand from
## R2 (RuinsLibrary). Each wall cell renders as a SHELL — front + back panel quad + a
## plain-stone top cap — so doorway/window/crumble holes are see-through; collision stays
## a full-height Impassable box (OPR: ruin walls are Impassable). Until the panel set is
## cached locally, walls keep the triplanar first-pass material above as the fallback.
## Ported from tools/render_ruin_walls.gd.
const RUIN_SHELL_THICKNESS_INCHES := 0.4  # shell depth; reads better than the 0.25" box
const RUIN_PANEL_ROUGHNESS := 0.93
const RUIN_NORMAL_STRENGTH := 1.4
const RUIN_ALPHA_SCISSOR_THRESHOLD := 0.5
const RUIN_WINDOW_CHANCE := 0.05   # share of "full" panels showing the gothic window
const RUIN_OPENING_CHANCE := 0.25  # cumulative roll: 0.05..0.25 -> see-through doorway
const _RUIN_SOLID_PANELS: Array[String] = ["solid_a", "solid_b", "topdmg_a"]

## Shell closure: the wall's top/side faces follow the panel's alpha profile, so caps sit
## on the real stone silhouette (stepped crumble, knocked-out top courses) instead of
## floating at full height, and free wall ends + interior openings get stone reveals.
const RUIN_POST_SIZE_INCHES := 0.6  # corner posts sit proud of the 0.4" shells (kills coplanar z-fighting)
const RUIN_POST_EXTRA_HEIGHT_INCHES := 0.1  # ...and rise past the wall caps (same reason, on top)
const RUIN_CAP_STRIPS := 96         # alpha-profile resolution: ~16 strips per stone course
const RUIN_CAP_MERGE_FRAC := 0.025  # strips within 2.5% wall height merge into one cap
const RUIN_ALPHA_OPAQUE := 0.5      # alpha >= this counts as stone when profiling panels
const RUIN_PROFILE_SAMPLE_PX := 4   # pixel step when scanning panel alpha
const RUIN_HOLE_GRID := 64          # downsample width for interior-opening detection
const RUIN_HOLE_MIN_CELLS := 4      # ignore alpha specks smaller than this many grid cells
const RUIN_HOLE_REFINE_STEP_PX := 2 # pixel step when snapping a hole onto its alpha edges
const RUIN_MIN_CAP_FRAC := 0.04     # skip caps/end faces below 4% wall height

## Quad +U world direction per edge_side (N=0,E=1,S=2,W=3) under this renderer's
## wall_y_rotation convention (N=0, E=+90°, S=180°, W=-90°). A crumble panel is U-mirrored
## iff its taper_dir (the arm's free-end direction, from TerrainPrefabs) differs from this,
## so the wall steps DOWN toward the open end.
const _RUIN_QUAD_U_DIR: Array[int] = [1, 0, 3, 2]

## Spatial-hash primes seeding the per-segment panel pick. Walls are rebuilt locally on
## every client, so the "full" panel draw must be deterministic from stable segment
## identity — never a global RNG (§6 gotcha #5).
const _RUIN_SEED_PRIME_X := 73856093
const _RUIN_SEED_PRIME_Y := 19349663
const _RUIN_SEED_PRIME_SIDE := 83492791

## Biome-themed prop sets: per-biome name prefix into the ruins/trees manifests
## (grassland = the default unprefixed set; desert = adobe walls + cacti; tundra =
## snowed-in stone + snow-laden conifers). Containers have their own theme map (only
## the tundra snows them in); minefield props are biome-agnostic.
const BIOME_PROP_THEMES := {
	"arid_desert": "desert_", "frozen_tundra": "tundra_",
	"volcanic_ash": "volcanic_", "alien_jungle": "jungle_", "urban_ruins": "urban_",
}
const BIOME_CONTAINER_THEMES := {
	"frozen_tundra": "tundra_",
	"volcanic_ash": "volcanic_", "alien_jungle": "jungle_", "urban_ruins": "urban_",
}

## War-torn ruin fires: a deterministic share of wall cells carries a small FireProp
## (flames + smoke + flickering light). The pick derives ONLY from synced segment data
## via a salted, FRESH RNG — it must never consume draws from the panel RNG, or every
## window/doorway pick on every map would silently change (multiplayer + saves!).
const RUIN_FIRE_CHANCE := 0.22
const _RUIN_SEED_SALT_FIRE := 2654435761
## Max flickering OmniLights per quality tier (PERFORMANCE..ULTRA); beyond the cap,
## fires render without a light. PERFORMANCE spawns no fires at all.
const FIRE_MAX_LIGHTS: Array[int] = [0, 4, 8, 12, 12]
const FIRE_INSET_FROM_WALL_M := 0.012
const FIRE_ALONG_WALL_MAX_FRAC := 0.3  # offset from the wall centre, fraction of length

## Rubble at ruin wall bases: small loose stones scattered along both sides of every
## wall segment, densest directly at the wall and tapering out to 1". One MultiMesh
## for the whole overlay (a single draw call), deterministic per segment (own salt),
## stone counts gated by quality tier (PERFORMANCE..ULTRA; 0 = no rubble).
const _RUIN_SEED_SALT_RUBBLE := 40503
const RUBBLE_STONES_PER_SEGMENT: Array[int] = [0, 40, 80, 130, 180]
const RUBBLE_MAX_DIST_M := 0.0254          # taper ends 1" from the wall face
const RUBBLE_STONE_MIN_M := 0.003
const RUBBLE_STONE_MAX_M := 0.010
const RUBBLE_EMBED_FRAC := 0.35            # stones sink partly into the ground
## Fragments wear the wall's own themed masonry via WORLD triplanar projection, so
## every brick samples a different patch of the texture (same tile scale as the
## first-pass wall material) and the biome theme carries over for free.
const RUBBLE_TEXTURE_TILE_M := 0.085

# ==============================================================================
# STATE
# ==============================================================================

var overlay_meshes: Array[MeshInstance3D] = []
var deployment_zone_meshes: Array[MeshInstance3D] = []
## The placement overlay (deploy-zone-overlays): named layers drawn while a player places a unit, each layer the fill and
## rim meshes of one area kind (allowed area, no-go area, waiver circle). StringName -> Array[MeshInstance3D].
var _placement_layers: Dictionary = {}
## The Scout phase overlay's two layers (its allowed area and its no-go area); its meshes, read-only.
var scout_overlay_meshes: Array[MeshInstance3D]:
	get:
		var both := placement_layer_meshes(PLACEMENT_SCOUT_ZONE)
		both.append_array(placement_layer_meshes(PLACEMENT_SCOUT_GAP))
		return both
var _scout_overlay_state: Dictionary = {"active": false}
var _style_only_player := 0   # 0 = draw both players' zones of the style, else just that one
var _style_zones: Dictionary = {}   # the catalog style drawn while DeploymentType.STYLE is current
var table_size_feet := Vector2(6, 4)
var current_deployment_type := DeploymentType.NONE
var deployment_zones_visible := false
var _deployment_preview := false
## When true the two deployment-zone colours are swapped, so a player who takes the OTHER table
## edge on an asymmetric map can make the zone colour match their side (issue: deployment flip).
var deployment_colors_flipped := false
## "z" = long edges (default), "x" = short edges (AoFS any table edge from EPOCH_175_AOFS_DEPLOY_ANY_EDGE).
var deployment_axis := "z"
var grid_cells := {}  # Dictionary[Vector2i, TerrainType] - stores terrain data
var grid_rotation_degrees := 0.0

## Overlay mode: FLAT (2D planes), MODELS (3D GLBs), BOTH
var overlay_mode := OverlayMode.FLAT

## Custom deployment zone polygons (in meters, world coordinates)
## Each zone is an array of Vector3 points defining the polygon vertices
var custom_zone_player1: Array[Vector3] = []
var custom_zone_player2: Array[Vector3] = []

## Custom zone editing mode
enum CustomZoneMode {
	NONE,           # Not editing custom zones
	SYMMETRIC,      # Both zones mirrored (point-symmetric around table center)
	ASYMMETRIC_P1,  # Drawing Player 1 zone
	ASYMMETRIC_P2   # Drawing Player 2 zone
}
var custom_zone_mode := CustomZoneMode.NONE

## Signal emitted when custom zone editing state changes
signal custom_zone_editing_changed(is_editing: bool, mode: CustomZoneMode)
signal custom_zone_vertex_added(player: int, vertex: Vector3)
signal custom_zone_completed(player: int)
## Emitted after the war-torn ruin fires were (re)built (also when cleared), so the
## atmosphere layer can re-park its fire-crackle audio emitters.
signal fires_rebuilt
## Emitted once update_placed_objects has built the props (a layout change or a finished panel download), so a dressed
## table can seat the new props in the same frame instead of showing them at y = 0 for a frame.
signal objects_rebuilt

## Fine grid (1") for custom zone editing
var fine_grid_meshes: Array[MeshInstance3D] = []
var fine_grid_visible := false

## Vertex markers showing placed polygon points during editing
var vertex_markers: Array[MeshInstance3D] = []
var preview_line_mesh: MeshInstance3D = null

## Mission objectives - displayed as markers with 3" seize radius
var objective_meshes: Array[Node3D] = []  # Can be MeshInstance3D or Node3D containers
var objective_ring_meshes: Array[MeshInstance3D] = []
var mission_objectives: Array[Vector3] = []  # World positions in meters
var objective_owners: Array[int] = []  # Owner per objective (0 = neutral, else player_id)

## Wall instances (procedural walls + corner posts; ruins use a textured stone material)
var _wall_instances: Array[Node3D] = []

## Lit, world-triplanar stone material for the ruins walls + corner posts (built once,
## shared). Null until first built; falls back to the hologram material if the texture is
## missing.
var _ruins_wall_material: Material = null

## On-demand ruin shell-wall panel delivery (R2) + the per-(panel|mirror|slice) material
## cache. The last wall layout is kept so the triplanar fallback can upgrade itself to
## shell walls in place once the panel download finishes.
var _ruins_library: RuinsLibrary = null
var _stone_blocker := preload("res://scripts/visual/stone_blocker.gd").new()
var _ruin_panel_materials: Dictionary = {}
static var _ruin_panel_shapes := {}   # cached panel file -> [strip heights, interior openings]

## On-demand tree billboard delivery (R2) + per-panel material cache. The last placed
## objects are kept so fallback trees can upgrade to textured ones once cached.
var _trees_library: TreesLibrary = null
var _tree_panel_materials: Dictionary = {}
var _tree_fetch_started := false
## Parse the tree GLBs on the worker pool (TreesLibrary.prepare_models) and show the billboard tier until they
## are ready, instead of parsing them inline (~2 s main-thread stall per theme, measured). Set before the first
## layout. The main menu's diorama sets it; the game table does not (yet).
var defer_tree_model_parse := false
var _last_objects: Array = []
var _last_stone_blockers := false
var _last_obj_table_size := Vector2.ZERO
var _last_obj_rotation := 0.0

## On-demand container face delivery (R2) + per-panel material cache.
var _containers_library: ContainersLibrary = null
var _container_panel_materials: Dictionary = {}
var _container_fetch_started := false

## On-demand minefield texture delivery (R2) + material cache.
var _hazards_library: HazardsLibrary = null
var _hazard_materials: Dictionary = {}
var _hazard_fetch_started := false

## One-time async fetches for the volcanic lava texture + the per-biome 3D hazard GLBs
## (lava crater, carnivore plant), keyed by model name.
var _lava_fetch_started := false
var _hazard_model_fetch_started: Dictionary = {}
## XZ centres (metres) of lava craters kept this layout, so further mine slots that would
## overlap are skipped (reset per update_placed_objects). Keeps craters from clumping.
var _crater_positions: Array[Vector2] = []

## Active biome prop themes (name prefixes into the panel sets).
var _prop_theme := ""
var _container_theme := ""

## War-torn ruin fires (FireProp instances + their world positions, capped order).
var _fires_enabled := false
var _fire_instances: Array[Node3D] = []
var _fire_positions: Array[Vector3] = []

## Rubble at the ruin wall bases (one MultiMesh for the whole overlay).
var _rubble_instance: MultiMeshInstance3D = null
var _ruin_fetch_started := false
var _last_wall_segments: Array = []
var _blocker_edges: Array = []   # container OBB edges [[Vector2 a, Vector2 b], ...] (world XZ, m) — ONE geometry truth
## Parallel per-container OBBs [{c: Vector2, he: Vector2, yaw: float}] — the elevation
## exemption (community #171: a model ON a container sees over its own edge) needs the
## WHOLE box, not just its edges. Cleared/filled in lockstep with _blocker_edges.
var _blocker_obbs: Array = []
## NML-001: frei platzierte Shelf-Terrain-Stücke (Regal-Ruinen/Wälder/Gefahrenfelder) als typed
## OBBs — main liefert sie live (frame-gecacht); Terrain-Lookup + LoS falten sie ein, damit die
## KI sie in Bewegung, Cover und Sichtlinien sieht (Maintainer 2026-07-22: "Gelände, das nicht
## durch den Map-Layouter generiert wird, mit berücksichtigen").
var sandbox_shapes_provider: Callable = Callable()
var _sight: Object = null   # NmlSight over this board (sight()); rebuilt when _sight_dirty or its signature moves
var _sight_dirty := true
var _sight_sig := 0
var _sight_revision := 0   # count of sight() rebuilds: the AI's line-of-sight cache key (sight_revision)


func _sandbox_shapes() -> Array:
	return sandbox_shapes_provider.call() if sandbox_shapes_provider.is_valid() else []
var _last_wall_table_size := Vector2.ZERO
var _last_wall_rotation := 0.0

## Placed object instances (trees + containers)
var _object_instances: Array[Node3D] = []
var _tree_clearance := preload("res://scripts/visual/table_tree_clearance.gd").new(
	TREE_TRUNK_RADIUS_INCHES * INCHES_TO_METERS)
var _rebuild_serial := 0   # bumped on every update_placed_objects entry; a moved serial = a nested rebuild ran

## Always-visible Asgard terrain-effect labels (one Label3D per terrain zone).
var _terrain_labels: Array[Node3D] = []

## Cells that carry a wall (from the last wall_segments) so effect labels can avoid
## sitting under a wall. Cached grid geometry lets labels rebuild once walls arrive.
var _wall_cells: Dictionary = {}
var _grid_dims: Vector2i = Vector2i.ZERO
var _cell_size_m: float = 0.0

## Terrain label plaque size: ~5 mm per line, wrapped at 5" so the plaque's turning circle (half its diagonal,
## about 2.6") stays on a 9" x 6" piece and on the table.
const TERRAIN_LABEL_PIXEL_SIZE := 0.0003
const TERRAIN_LABEL_WRAP_M := 5.0 * INCHES_TO_METERS
const TERRAIN_LABEL_REACH_M := 2.6 * INCHES_TO_METERS
## Neighbour offset per edge_side (0=N, 1=E, 2=S, 3=W).
const _EDGE_DELTA: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]


func _ready() -> void:
	# Position slightly above table surface to avoid z-fighting
	position.y = Z_FIGHT_OFFSET
	# A generated board coming or going moves the ground under the zones, tiles and objectives (_ground_lift): follow it.
	var table := get_parent()
	if table != null and table.has_signal("ground_lift_changed"):
		table.connect("ground_lift_changed", _on_ground_lift_changed)
	_ruins_library = RuinsLibrary.new()
	_ruins_library.name = "RuinsLibrary"
	add_child(_ruins_library)
	_trees_library = TreesLibrary.new()
	_trees_library.name = "TreesLibrary"
	add_child(_trees_library)
	_containers_library = ContainersLibrary.new()
	_containers_library.name = "ContainersLibrary"
	add_child(_containers_library)
	_hazards_library = HazardsLibrary.new()
	_hazards_library.name = "HazardsLibrary"
	add_child(_hazards_library)
	# Re-gate the war-torn fires (light/smoke caps) when the quality tier changes.
	GraphicsSettings.settings_applied.connect(_on_graphics_settings_applied)


## Clear all terrain overlay meshes from the scene
func clear_overlay() -> void:
	for mesh in overlay_meshes:
		if is_instance_valid(mesh):
			mesh.queue_free()
	overlay_meshes.clear()
	_clear_terrain_labels()
	clear_scout_phase_overlay()


## Update terrain overlay based on map layout
##
## @param cells_data: Dictionary mapping Vector2i cell positions to terrain types
## @param table_size: Table dimensions in feet (Vector2)
## @param grid_rotation: Grid rotation angle in degrees
func update_overlay(cells_data: Dictionary, table_size: Vector2, grid_rotation: float) -> void:
	# Validate inputs
	if not is_instance_valid(self):
		push_error("TerrainOverlay: Invalid instance during update")
		return

	if table_size.x <= 0 or table_size.y <= 0:
		push_error("TerrainOverlay: Invalid table size (%.1f, %.1f)" % [table_size.x, table_size.y])
		return

	clear_overlay()
	table_size_feet = table_size
	grid_rotation_degrees = grid_rotation

	# Store grid_cells for terrain lookup
	self.grid_cells = cells_data
	_sight_dirty = true

	# Update deployment zones when table size changes
	_update_deployment_zones()

	if cells_data.is_empty():
		return

	var grid_dims := _calculate_grid_dims(table_size)
	var cell_size_meters := GRID_SIZE_INCHES * INCHES_TO_METERS
	var rotation_rad := deg_to_rad(grid_rotation)
	var table_width_m := table_size_feet.x * 12.0 * INCHES_TO_METERS
	var table_depth_m := table_size_feet.y * 12.0 * INCHES_TO_METERS
	_grid_dims = grid_dims
	_cell_size_m = cell_size_meters

	# Per-cell colored planes: one flat, transparent quad per terrain cell.
	# Colors follow the rulebook scheme (ruins blue / forest green / container brown /
	# dangerous red); the standing 3D props on top are holographic (see wall/object code).
	for cell_pos: Vector2i in cells_data:
		var terrain_type: int = cells_data[cell_pos]
		if terrain_type == TerrainType.NONE:
			continue
		if not _is_cell_visible(cell_pos, grid_dims, cell_size_meters, rotation_rad, table_width_m, table_depth_m):
			continue
		var color: Color = TERRAIN_COLORS.get(terrain_type, Color.WHITE)
		var local_x: float = (cell_pos.x - grid_dims.x / 2.0 + 0.5) * cell_size_meters
		var local_z: float = (cell_pos.y - grid_dims.y / 2.0 + 0.5) * cell_size_meters
		var rotated_x: float = local_x * cos(rotation_rad) - local_z * sin(rotation_rad)
		var rotated_z: float = local_x * sin(rotation_rad) + local_z * cos(rotation_rad)
		var mesh_instance := _lay_on_ground(_create_cell_mesh(
				Vector3(rotated_x, TERRAIN_TILE_WORLD_Y - Z_FIGHT_OFFSET, rotated_z),
				cell_size_meters, color, grid_rotation)) as MeshInstance3D
		# #1888, 28.10.2026: a late rebuild must not resurrect the flat tiles while MODELS is active.
		mesh_instance.visible = overlay_mode != OverlayMode.MODELS
		add_child(mesh_instance)
		PhotoView.mark(mesh_instance)
		overlay_meshes.append(mesh_instance)

	# Always-visible Asgard effect labels per terrain zone (shown in any overlay mode).
	# Wall-aware: rebuilt again from update_wall_models() once wall data is known.
	_rebuild_terrain_labels()


## Calculate grid dimensions from table size
func _calculate_grid_dims(table_size: Vector2) -> Vector2i:
	var width_inches := table_size.x * 12.0
	var height_inches := table_size.y * 12.0
	var diagonal := sqrt(width_inches * width_inches + height_inches * height_inches)
	var grid_size := int(ceil(diagonal / GRID_SIZE_INCHES))
	if grid_size % 2 != 0:
		grid_size += 1
	return Vector2i(grid_size, grid_size)


## Check if a cell has any corner within table bounds (for culling)
func _is_cell_visible(cell_pos: Vector2i, grid_dims: Vector2i, cell_size_meters: float, rotation_rad: float, table_width_m: float, table_depth_m: float) -> bool:
	var local_x := (cell_pos.x - grid_dims.x / 2.0 + 0.5) * cell_size_meters
	var local_z := (cell_pos.y - grid_dims.y / 2.0 + 0.5) * cell_size_meters
	var half_cell := cell_size_meters / 2.0
	var corners: Array[Vector2] = [
		Vector2(local_x - half_cell, local_z - half_cell),
		Vector2(local_x + half_cell, local_z - half_cell),
		Vector2(local_x + half_cell, local_z + half_cell),
		Vector2(local_x - half_cell, local_z + half_cell)
	]
	for corner: Vector2 in corners:
		var rx: float = corner.x * cos(rotation_rad) - corner.y * sin(rotation_rad)
		var rz: float = corner.x * sin(rotation_rad) + corner.y * cos(rotation_rad)
		if abs(rx) <= table_width_m / 2.0 and abs(rz) <= table_depth_m / 2.0:
			return true
	return false


## Create a mesh instance for a single terrain cell
##
## Creates a flat quad mesh with transparent colored material
##
## @param pos: World position for the mesh center (already rotated)
## @param cell_size: Cell size in meters
## @param color: Terrain color with alpha for transparency
## @param grid_rotation: Grid rotation for the mesh itself
## @return: Configured MeshInstance3D ready to be added to scene tree
func _create_cell_mesh(pos: Vector3, cell_size: float, color: Color, grid_rotation: float = 0.0) -> MeshInstance3D:
	var mesh_instance = MeshInstance3D.new()

	# Create a flat quad (slightly smaller to show grid lines between cells)
	var plane_mesh = PlaneMesh.new()
	plane_mesh.size = Vector2(cell_size * CELL_SIZE_REDUCTION, cell_size * CELL_SIZE_REDUCTION)

	mesh_instance.mesh = plane_mesh
	mesh_instance.position = pos
	# Negate rotation because Godot Y-axis rotation is clockwise (viewed from above)
	# while our position rotation is counter-clockwise
	mesh_instance.rotation.y = -deg_to_rad(grid_rotation)

	# Create transparent, unshaded material
	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED  # Visible from both sides
	material.render_priority = TERRAIN_TILE_RENDER_PRIORITY  # lowest overlay layer (issue #71)

	mesh_instance.material_override = material

	return mesh_instance


## Toggle visibility of all terrain overlay meshes
##
## @param show_overlay: true to show overlays, false to hide them
func set_visible_overlay(show_overlay: bool) -> void:
	for mesh in overlay_meshes:
		if is_instance_valid(mesh):
			mesh.visible = show_overlay


## The deployment-zone colour for a player key, swapped when the zones are flipped.
func _zone_color(player_key: String) -> Color:
	var key := player_key
	if deployment_colors_flipped:
		key = "player2" if player_key == "player1" else "player1"
	return DEPLOYMENT_COLORS[key]


## Set the Front Line deployment edge pair: "z" long edges or "x" short edges, and redraw.
func set_deployment_axis(axis: String) -> void:
	var next := "x" if axis == "x" else "z"
	if deployment_axis == next:
		return
	deployment_axis = next
	_update_deployment_zones()


## Swap the two deployment-zone colours (asymmetric-map side choice) and redraw. Idempotent set.
func set_deployment_colors_flipped(flipped: bool) -> void:
	if deployment_colors_flipped == flipped:
		return
	deployment_colors_flipped = flipped
	_update_deployment_zones()


## Toggle the deployment-zone colour swap; returns the new state.
func toggle_deployment_colors_flipped() -> bool:
	set_deployment_colors_flipped(not deployment_colors_flipped)
	return deployment_colors_flipped


## Set deployment zone type and create visualizations
##
## @param deployment_type: Type of deployment zone to display
func set_deployment_zones(deployment_type: int) -> void:
	current_deployment_type = deployment_type
	_update_deployment_zones()
	if deployment_type == DeploymentType.NONE:
		clear_scout_phase_overlay()


## Toggle visibility of deployment zones
##
## @param show_zones: true to show deployment zones, false to hide them
func set_deployment_zones_visible(show_zones: bool) -> void:
	deployment_zones_visible = show_zones
	for mesh in deployment_zone_meshes:
		if is_instance_valid(mesh):
			mesh.visible = show_zones


## The roll-off prompt can show the edges without changing the map or the visibility preference.
func set_deployment_preview(enabled: bool) -> void:
	if _deployment_preview == enabled:
		return
	_deployment_preview = enabled
	_update_deployment_zones()


## Clear all deployment zone meshes
func _clear_deployment_zones() -> void:
	for mesh in deployment_zone_meshes:
		if is_instance_valid(mesh):
			mesh.queue_free()
	deployment_zone_meshes.clear()


## Update deployment zone visualization based on current type
func _update_deployment_zones() -> void:
	_clear_deployment_zones()

	var draw_type := current_deployment_type
	if draw_type == DeploymentType.NONE:
		if not _deployment_preview:
			return
		draw_type = DeploymentType.FRONT_LINE

	match draw_type:
		DeploymentType.FRONT_LINE:
			_create_front_line_zones()
		DeploymentType.CUSTOM:
			_create_custom_polygon_zones()
		DeploymentType.STYLE:
			_create_style_zones()
	if _deployment_preview:
		for mesh in deployment_zone_meshes:
			mesh.show()


## D4a: draw a catalog style's zones (polygons, discs as 48-gons, bands as four polygons).
func set_style_zones(style: Dictionary, only_player: int = 0) -> void:
	_style_zones = style
	_style_only_player = only_player
	set_deployment_zones(DeploymentType.STYLE)


## The catalog style drawn while DeploymentType.STYLE is current (the table's deployment warning reads it).
func style_zones() -> Dictionary:
	return _style_zones


## Which player's style zone is drawn alone (0 = both players).
func style_only_player() -> int:
	return _style_only_player


func _create_style_zones() -> void:
	for player in ([_style_only_player] if _style_only_player > 0 else [1, 2]):
		for poly in DeploymentCatalog.zone_polygons(_style_zones, player):
			var verts: Array[Vector3] = []
			for p2 in poly:
				verts.append(Vector3(p2.x * INCHES_TO_METERS, 0.0, p2.y * INCHES_TO_METERS))
			var mesh := _create_polygon_zone_mesh(verts, _zone_color("player%d" % player))
			add_child(mesh)
			deployment_zone_meshes.append(mesh)
			mesh.visible = deployment_zones_visible


## Overlay-local Y of the deployment zones: DEPLOYMENT_ZONE_WORLD_Y over the GROUND, not over the bare table plane. A generated
## board lays a 1 mm skin over the table (BoardgenGreybox.SKIN_IN) that hid the 0.6 mm zones, so only the slits along its house
## walls showed them; the table hands on that skin's top (Table.ground_lift_m, 0 on a bare table: unchanged there).
func _zone_y() -> float:
	return DEPLOYMENT_ZONE_WORLD_Y - Z_FIGHT_OFFSET + _ground_lift()


## The table's ground lift (metres): a generated board's skin top, 0 on a bare table or without a table.
func _ground_lift() -> float:
	var table := get_parent()
	var lift: Variant = table.get("ground_lift_m") if table != null else null
	return float(lift) if lift is float else 0.0


## The other ground-lying layers (terrain tiles, seize rings, objective tokens) ride the same lift as the zones. Each node
## remembers the lift it was placed on (GROUND_LIFT_META), so a lift change moves it by the difference, wherever it came from.
const GROUND_LIFT_META := &"ground_lift"


func _lay_on_ground(node: Node3D) -> Node3D:
	var lift := _ground_lift()
	node.position.y += lift
	node.set_meta(GROUND_LIFT_META, lift)
	return node


func _on_ground_lift_changed(lift_m: float) -> void:
	_update_deployment_zones()
	if bool(_scout_overlay_state.get("active", false)):
		show_scout_phase_overlay(bool(_scout_overlay_state.get("own_neg_z", true)), float(_scout_overlay_state.get("band_in", 9.0)),
			float(_scout_overlay_state.get("gap_in", 9.0)), _scout_overlay_state.get("_raw_shapes", []) as Array,
			str(_scout_overlay_state.get("axis", "z")))
	for node: Variant in overlay_meshes + objective_ring_meshes + objective_meshes:
		if is_instance_valid(node) and (node as Node3D).has_meta(GROUND_LIFT_META):
			(node as Node3D).position.y += lift_m - float((node as Node3D).get_meta(GROUND_LIFT_META))
			(node as Node3D).set_meta(GROUND_LIFT_META, lift_m)


## Create the Front Line deployment zones (front_line_zone_rects): player 1 on the -Z edge, player 2 on the +Z edge.
## Absolute world Y = DEPLOYMENT_ZONE_WORLD_Y (0.0006, just under the 3 mm base bodies); draw order vs bases/tokens is
## fixed by render_priority (issue #71).
func _create_front_line_zones() -> void:
	var rects := front_line_zone_rects(table_size_feet, deployment_axis)
	for i in rects.size():
		var rect: Rect2 = rects[i]
		var centre := rect.get_center()
		var mesh := _create_deployment_zone_mesh(Vector3(centre.x, _zone_y(), centre.y), rect.size,
			_zone_color("player%d" % (i + 1)))
		add_child(mesh)
		deployment_zone_meshes.append(mesh)
		mesh.visible = deployment_zones_visible


# ==============================================================================
# CUSTOM POLYGON DEPLOYMENT ZONES
# ==============================================================================

## Create custom polygon deployment zones from stored vertices
func _create_custom_polygon_zones() -> void:
	# Create Player 1 zone if vertices exist
	if custom_zone_player1.size() >= 3:
		var p1_mesh = _create_polygon_zone_mesh(custom_zone_player1, _zone_color("player1"))
		add_child(p1_mesh)
		deployment_zone_meshes.append(p1_mesh)
		p1_mesh.visible = deployment_zones_visible

	# Create Player 2 zone if vertices exist
	if custom_zone_player2.size() >= 3:
		var p2_mesh = _create_polygon_zone_mesh(custom_zone_player2, _zone_color("player2"))
		add_child(p2_mesh)
		deployment_zone_meshes.append(p2_mesh)
		p2_mesh.visible = deployment_zones_visible


## Create a mesh from polygon vertices using triangulation
func _create_polygon_zone_mesh(vertices: Array[Vector3], color: Color) -> MeshInstance3D:
	var mesh_instance = MeshInstance3D.new()

	if vertices.size() < 3:
		return mesh_instance

	# Convert 3D vertices to 2D for triangulation (XZ plane)
	var points_2d: PackedVector2Array = PackedVector2Array()
	for v in vertices:
		points_2d.append(Vector2(v.x, v.z))

	# Triangulate the polygon
	var indices = Geometry2D.triangulate_polygon(points_2d)
	if indices.is_empty():
		push_warning("TerrainOverlay: Failed to triangulate custom zone polygon")
		return mesh_instance

	# Create mesh using SurfaceTool
	var st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Add vertices
	var zone_y := _zone_y()
	for i in range(indices.size()):
		var idx = indices[i]
		var v = vertices[idx]
		st.add_vertex(Vector3(v.x, zone_y, v.z))

	st.generate_normals()
	mesh_instance.mesh = st.commit()

	# Create semi-transparent material
	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.render_priority = DEPLOYMENT_ZONE_RENDER_PRIORITY  # above terrain tiles + stains (issue #71)

	mesh_instance.material_override = material
	_board_zone_look(mesh_instance, points_2d, zone_y)
	PhotoView.mark(mesh_instance)

	return mesh_instance


# ==============================================================================
# CUSTOM ZONE EDITING API
# ==============================================================================

## Start editing custom deployment zones
## @param symmetric: If true, both zones are drawn simultaneously (point-symmetric)
func start_custom_zone_editing(symmetric: bool) -> void:
	if symmetric:
		custom_zone_mode = CustomZoneMode.SYMMETRIC
	else:
		custom_zone_mode = CustomZoneMode.ASYMMETRIC_P1

	# Clear existing custom zones
	custom_zone_player1.clear()
	custom_zone_player2.clear()

	# Show fine grid for vertex placement
	show_fine_grid()
	_clear_vertex_markers()

	custom_zone_editing_changed.emit(true, custom_zone_mode)


## Add a vertex to the current custom zone being edited
## @param world_pos: Position in world coordinates (meters)
## Note: Position is automatically snapped to 1" grid intersection
func add_custom_zone_vertex(world_pos: Vector3) -> void:
	# Snap to 1" grid intersection
	var snapped_pos = snap_to_fine_grid(world_pos)

	match custom_zone_mode:
		CustomZoneMode.SYMMETRIC:
			# Add vertex to P1 zone
			custom_zone_player1.append(snapped_pos)
			custom_zone_vertex_added.emit(1, snapped_pos)

			# Add point-symmetric vertex to P2 zone (mirrored around center)
			var mirrored_pos = Vector3(-snapped_pos.x, snapped_pos.y, -snapped_pos.z)
			custom_zone_player2.append(mirrored_pos)
			custom_zone_vertex_added.emit(2, mirrored_pos)

		CustomZoneMode.ASYMMETRIC_P1:
			custom_zone_player1.append(snapped_pos)
			custom_zone_vertex_added.emit(1, snapped_pos)

		CustomZoneMode.ASYMMETRIC_P2:
			custom_zone_player2.append(snapped_pos)
			custom_zone_vertex_added.emit(2, snapped_pos)

	# Update visualization
	_update_deployment_zones()
	_update_vertex_markers()


## Complete the current custom zone and move to next (for asymmetric mode)
func complete_current_custom_zone() -> void:
	match custom_zone_mode:
		CustomZoneMode.SYMMETRIC:
			# Both zones completed simultaneously
			custom_zone_mode = CustomZoneMode.NONE
			custom_zone_completed.emit(1)
			custom_zone_completed.emit(2)
			custom_zone_editing_changed.emit(false, CustomZoneMode.NONE)
			# Hide editing aids
			hide_fine_grid()
			_clear_vertex_markers()

		CustomZoneMode.ASYMMETRIC_P1:
			# P1 done, start P2
			custom_zone_completed.emit(1)
			custom_zone_mode = CustomZoneMode.ASYMMETRIC_P2
			custom_zone_editing_changed.emit(true, custom_zone_mode)
			# Keep grid, clear markers for new zone
			_clear_vertex_markers()

		CustomZoneMode.ASYMMETRIC_P2:
			# P2 done, editing complete
			custom_zone_completed.emit(2)
			custom_zone_mode = CustomZoneMode.NONE
			custom_zone_editing_changed.emit(false, CustomZoneMode.NONE)
			# Hide editing aids
			hide_fine_grid()
			_clear_vertex_markers()


## Cancel custom zone editing
func cancel_custom_zone_editing() -> void:
	custom_zone_mode = CustomZoneMode.NONE
	custom_zone_player1.clear()
	custom_zone_player2.clear()
	_update_deployment_zones()
	# Hide editing aids
	hide_fine_grid()
	_clear_vertex_markers()
	custom_zone_editing_changed.emit(false, CustomZoneMode.NONE)


## Remove the last vertex from the current zone being edited
func undo_last_custom_zone_vertex() -> void:
	match custom_zone_mode:
		CustomZoneMode.SYMMETRIC:
			if not custom_zone_player1.is_empty():
				custom_zone_player1.pop_back()
			if not custom_zone_player2.is_empty():
				custom_zone_player2.pop_back()

		CustomZoneMode.ASYMMETRIC_P1:
			if not custom_zone_player1.is_empty():
				custom_zone_player1.pop_back()

		CustomZoneMode.ASYMMETRIC_P2:
			if not custom_zone_player2.is_empty():
				custom_zone_player2.pop_back()

	_update_deployment_zones()
	_update_vertex_markers()


## Check if currently editing custom zones
func is_editing_custom_zones() -> bool:
	return custom_zone_mode != CustomZoneMode.NONE


## Get the current editing mode
func get_custom_zone_mode() -> CustomZoneMode:
	return custom_zone_mode


## Set custom zone vertices directly (for loading saved zones)
func set_custom_zones(p1_vertices: Array[Vector3], p2_vertices: Array[Vector3]) -> void:
	custom_zone_player1 = p1_vertices.duplicate()
	custom_zone_player2 = p2_vertices.duplicate()
	if current_deployment_type == DeploymentType.CUSTOM:
		_update_deployment_zones()


## Get custom zone vertices (for saving)
func get_custom_zones() -> Dictionary:
	return {
		"player1": custom_zone_player1.duplicate(),
		"player2": custom_zone_player2.duplicate()
	}


# ==============================================================================
# FINE GRID (1") FOR CUSTOM ZONE EDITING
# ==============================================================================

## Show the 1" fine grid for custom zone editing
func show_fine_grid() -> void:
	if fine_grid_visible:
		return

	_create_fine_grid()
	fine_grid_visible = true


## Hide the 1" fine grid
func hide_fine_grid() -> void:
	_clear_fine_grid()
	fine_grid_visible = false


## Clear all fine grid meshes
func _clear_fine_grid() -> void:
	for mesh in fine_grid_meshes:
		if is_instance_valid(mesh):
			mesh.queue_free()
	fine_grid_meshes.clear()


## Create the 1" fine grid visualization
func _create_fine_grid() -> void:
	_clear_fine_grid()

	var table_width_m = table_size_feet.x * 12.0 * INCHES_TO_METERS
	var table_depth_m = table_size_feet.y * 12.0 * INCHES_TO_METERS
	var cell_size = FINE_GRID_SIZE_INCHES * INCHES_TO_METERS

	# Grid line color (subtle gray)
	var line_color = Color(0.4, 0.4, 0.4, 0.5)

	# Create horizontal lines (along X axis)
	var num_z_lines = int(table_depth_m / cell_size) + 1
	for i in range(num_z_lines + 1):
		var z = -table_depth_m / 2.0 + i * cell_size
		if z > table_depth_m / 2.0 + 0.001:
			continue
		var line = _create_grid_line(
			Vector3(-table_width_m / 2.0, 0.003, z),
			Vector3(table_width_m / 2.0, 0.003, z),
			line_color
		)
		add_child(line)
		fine_grid_meshes.append(line)

	# Create vertical lines (along Z axis)
	var num_x_lines = int(table_width_m / cell_size) + 1
	for i in range(num_x_lines + 1):
		var x = -table_width_m / 2.0 + i * cell_size
		if x > table_width_m / 2.0 + 0.001:
			continue
		var line = _create_grid_line(
			Vector3(x, 0.003, -table_depth_m / 2.0),
			Vector3(x, 0.003, table_depth_m / 2.0),
			line_color
		)
		add_child(line)
		fine_grid_meshes.append(line)


## Create a single grid line mesh
func _create_grid_line(start: Vector3, end: Vector3, color: Color) -> MeshInstance3D:
	var mesh_instance = MeshInstance3D.new()

	var im = ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	im.surface_add_vertex(start)
	im.surface_add_vertex(end)
	im.surface_end()

	mesh_instance.mesh = im

	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

	mesh_instance.material_override = material

	return mesh_instance


## Snap a world position to the nearest 1" grid intersection
## @param world_pos: Position in world coordinates
## @return: Snapped position on the nearest grid intersection
func snap_to_fine_grid(world_pos: Vector3) -> Vector3:
	var cell_size = FINE_GRID_SIZE_INCHES * INCHES_TO_METERS
	var table_width_m = table_size_feet.x * 12.0 * INCHES_TO_METERS
	var table_depth_m = table_size_feet.y * 12.0 * INCHES_TO_METERS

	# Snap to nearest intersection
	var snapped_x = round((world_pos.x + table_width_m / 2.0) / cell_size) * cell_size - table_width_m / 2.0
	var snapped_z = round((world_pos.z + table_depth_m / 2.0) / cell_size) * cell_size - table_depth_m / 2.0

	# Clamp to table bounds
	snapped_x = clamp(snapped_x, -table_width_m / 2.0, table_width_m / 2.0)
	snapped_z = clamp(snapped_z, -table_depth_m / 2.0, table_depth_m / 2.0)

	return Vector3(snapped_x, 0.0, snapped_z)


## Clear vertex markers
func _clear_vertex_markers() -> void:
	for marker in vertex_markers:
		if is_instance_valid(marker):
			marker.queue_free()
	vertex_markers.clear()


## Update vertex markers to show current polygon vertices
func _update_vertex_markers() -> void:
	_clear_vertex_markers()

	# Get current vertices based on mode
	var vertices: Array[Vector3] = []
	match custom_zone_mode:
		CustomZoneMode.SYMMETRIC, CustomZoneMode.ASYMMETRIC_P1:
			vertices = custom_zone_player1
		CustomZoneMode.ASYMMETRIC_P2:
			vertices = custom_zone_player2

	# Create marker for each vertex
	for i in range(vertices.size()):
		var v = vertices[i]
		var marker = _create_vertex_marker(v, i + 1)
		add_child(marker)
		vertex_markers.append(marker)

	# In symmetric mode, also show P2 markers
	if custom_zone_mode == CustomZoneMode.SYMMETRIC:
		for i in range(custom_zone_player2.size()):
			var v = custom_zone_player2[i]
			var marker = _create_vertex_marker(v, i + 1, _zone_color("player2"))
			add_child(marker)
			vertex_markers.append(marker)


## Create a vertex marker (small sphere with number)
func _create_vertex_marker(pos: Vector3, number: int, color: Color = Color(0.2, 0.5, 1.0, 0.8)) -> MeshInstance3D:
	var mesh_instance = MeshInstance3D.new()

	var sphere = SphereMesh.new()
	sphere.radius = 0.01  # 1cm radius
	sphere.height = 0.02
	mesh_instance.mesh = sphere
	mesh_instance.position = Vector3(pos.x, 0.015, pos.z)  # Slightly above table

	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	mesh_instance.material_override = material

	# Add number label
	var label = Label3D.new()
	label.text = str(number)
	label.position.y = 0.02
	label.pixel_size = 0.001
	label.font_size = 32
	label.modulate = Color.WHITE
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	mesh_instance.add_child(label)

	return mesh_instance


func _create_deployment_zone_mesh(pos: Vector3, size: Vector2, color: Color) -> MeshInstance3D:
	var mesh_instance = MeshInstance3D.new()

	# Create a flat quad for the deployment zone
	var plane_mesh = PlaneMesh.new()
	plane_mesh.size = size

	mesh_instance.mesh = plane_mesh
	mesh_instance.position = pos

	# Create semi-transparent, unshaded material
	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.render_priority = DEPLOYMENT_ZONE_RENDER_PRIORITY  # above terrain tiles + stains (issue #71)

	mesh_instance.material_override = material
	var h := size / 2.0
	_board_zone_look(mesh_instance, PackedVector2Array([Vector2(-h.x, -h.y), Vector2(h.x, -h.y), Vector2(h.x, h.y), Vector2(-h.x, h.y)]), 0.0)
	PhotoView.mark(mesh_instance)

	return mesh_instance


## On a generated board (town, Tiefwerk: the table carries a ground lift) a zone is a glowing RIM along its outline plus a faint
## tint, so the cobbles stay readable (maintainer, 03.12.: the 0.3 fill turned the streets into pools). A bare table keeps its fill.
const BOARD_ZONE_FILL_ALPHA := 0.1
const BOARD_ZONE_TINT := 0.3   # how far the multiply tint leans from white to the zone colour
const BOARD_ZONE_RIM_WIDTH_M := 0.2 * INCHES_TO_METERS
const BOARD_ZONE_RIM_RISE_M := 0.0002   # a hair over the tint


## `outline` and `y` are in the zone mesh's own space; the rim is its child, so it shows, hides and frees with the zone.
func _board_zone_look(zone: MeshInstance3D, outline: PackedVector2Array, y: float) -> void:
	var table := get_parent()
	var lift: Variant = table.get("ground_lift_m") if table != null else null
	if not (lift is float and float(lift) > 0.0) or outline.size() < 2:
		return
	var fill := zone.material_override as StandardMaterial3D
	var color := fill.albedo_color
	# A MULTIPLY tint: an unshaded alpha fill ignores the board's dim dusk light and still outshone the cobbles at 10 %;
	# multiplying scales with the ground's own brightness, so the cobbles stay readable in the dark and under the lamps.
	fill.blend_mode = BaseMaterial3D.BLEND_MODE_MUL
	fill.albedo_color = Color(Color.WHITE.lerp(color, BOARD_ZONE_TINT), minf(color.a, BOARD_ZONE_FILL_ALPHA))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := BOARD_ZONE_RIM_WIDTH_M / 2.0
	var ry := y + BOARD_ZONE_RIM_RISE_M
	for i in outline.size():
		var a := outline[i]
		var b := outline[(i + 1) % outline.size()]
		var along := (b - a).normalized() * half   # a square cap at both ends closes the corners
		var side := Vector2(-along.y, along.x)
		var q := [a - along - side, b + along - side, b + along + side, a - along + side]
		for k in [0, 1, 2, 0, 2, 3]:
			st.add_vertex(Vector3(q[k].x, ry, q[k].y))
	var rim := MeshInstance3D.new()
	rim.name = "Rim"
	rim.mesh = st.commit()
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()   # opaque + unshaded: a solid glowing line, depth-tested (houses hide it), bases stand on it
	mat.albedo_color = Color(color.r, color.g, color.b, 1.0).lightened(0.15)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	rim.material_override = mat
	zone.add_child(rim)
	PhotoView.mark(rim)


## Get terrain type at a world position
##
## @param world_pos: Position to check (in 3D world coordinates)
## @return: TerrainType enum value at that position
func get_terrain_at_world_position(world_pos: Vector3) -> int:
	var t: int = int(grid_cells.get(world_to_cell(world_pos), TerrainType.NONE)) \
		if not grid_cells.is_empty() else TerrainType.NONE
	if t != TerrainType.NONE:
		return t
	# NML-001: free-placed shelf pieces (not in the layout grid) — exact OBB point test.
	var p := Vector2(world_pos.x, world_pos.z)
	for s in _sandbox_shapes():
		var sd := s as Dictionary
		if TerrainRules.point_in_obb(p, sd["c"], sd["he"], float(sd["yaw"])):
			return int(sd["type"])
	return TerrainType.NONE


## Convert a world position to its terrain grid cell, matching update_overlay's
## centered + rotated layout (reverse rotation; even grid dims from the diagonal).
func world_to_cell(world_pos: Vector3) -> Vector2i:
	var width_inches := table_size_feet.x * 12.0
	var height_inches := table_size_feet.y * 12.0
	var diagonal := sqrt(width_inches * width_inches + height_inches * height_inches)
	var grid_size := int(ceil(diagonal / GRID_SIZE_INCHES))
	if grid_size % 2 != 0:
		grid_size += 1
	var cell_size_meters := GRID_SIZE_INCHES * INCHES_TO_METERS
	var rotation_rad := deg_to_rad(grid_rotation_degrees)
	var rotated_x := world_pos.x * cos(-rotation_rad) - world_pos.z * sin(-rotation_rad)
	var rotated_z := world_pos.x * sin(-rotation_rad) + world_pos.z * cos(-rotation_rad)
	var grid_x := int(floor(rotated_x / cell_size_meters + grid_size / 2.0))
	var grid_z := int(floor(rotated_z / cell_size_meters + grid_size / 2.0))
	return Vector2i(grid_x, grid_z)


## True if a terrain type blocks a sight line drawn THROUGH it. From rules 3.6 (EPOCH_73_V36) ruins are
## Cover + Unstable and see-through; forests stay Dense (not through) and containers hard-block. Older
## epochs keep the ruin block, and dangerous ground is always open.
func terrain_blocks_los(terrain_type: int) -> bool:
	return TerrainRules.blocks_los(terrain_type)


## AREA terrain (forests, and ruins before rules 3.6): seen into and out of, not through. Containers
## hard-block and are never area terrain. From 3.6 ruins block no sight at all.
func terrain_is_area(terrain_type: int) -> bool:
	return TerrainRules.is_area_terrain(terrain_type)


# ==============================================================================
# SIGHT (the core's line of sight and standing surfaces over this board)
# ==============================================================================

## Height (metres) of the surface a model standing at the flat world point `p` would stand on: a
## container roof or a generated tier, else the table - the core's answer (`sight().surface_y`).
func surface_y_at(p: Vector2) -> float:
	return float(sight().surface_y(p))


## The core's line of sight over THIS board (`NmlSight`, core/nml-core-godot/src/sightcall.rs): the terrain line the game
## header carries (`AiActRecorder.terrain_line_of`), so the target gate, the ruler, the sight fan and the AI read the
## very zones the core's volley reads - generated tiers and free shelf pieces included. One shared object, rebuilt when
## a registration site drops the cache, the rules epoch moves, a free piece moves or the generated board changes; a
## query batch takes its own view with `with_blockers`.
func sight() -> Object:
	# The painted cells, the placed boxes and the grid frame are in the signature too: a caller (or a test) that writes
	# them without passing a registration site still gets the board it wrote.
	var sig := hash([AiActRecorder.rules_epoch, grid_cells, _blocker_obbs, grid_rotation_degrees, table_size_feet,
		_sandbox_shapes(), AiActRecorder.generated_board_of(self)])
	if _sight == null or _sight_dirty or sig != _sight_sig:
		if _sight == null:
			_sight = ClassDB.instantiate("NmlSight")
		_sight.load_terrain(AiActRecorder.terrain_line_of(self), AiActRecorder.rules_epoch)
		_sight_dirty = false
		_sight_sig = sig
		_sight_revision += 1
	return _sight


## The board's sight revision, rebuilding the sight first when anything it reads moved: equal revisions = the same
## terrain answers, so the AI's snapshots may reuse their line-of-sight answers (SoloController.sight_revision).
func sight_revision() -> int:
	sight()
	return _sight_revision


## Real height (INCHES) of a terrain type as a 3D volume — the per-piece DATA the elevation program
## rests on, so a future hill or tower only has to declare its own height here (0 = never a volume).
func terrain_volume_height_inches(terrain_type: int) -> float:
	match terrain_type:
		TerrainType.FOREST:
			return TREE_HEIGHT_INCHES
		TerrainType.RUINS:
			return RUIN_ZONE_HEIGHT_INCHES
		TerrainType.CONTAINER:
			return CONTAINER_HEIGHT_INCHES
	return 0.0


## The piece's REAL height for a battlefield label — `6" tall`, the same wording the map editor's
## terrain tooltips use. It replaces the old Asgard category "Height 5", which said nothing about
## what a model can actually see over and which the volumetric sight truth no longer uses at all.
func _height_label(terrain_type: int) -> String:
	return "%s\" tall" % String.num(terrain_volume_height_inches(terrain_type), 1).trim_suffix(".0")


## Compact, always-visible effect label for a terrain type (empty for NONE).
## Players read it to apply Cover/Difficult/Dangerous etc. themselves.
## Three stacked lines for a terrain zone: Type / Height / Special Rules (English).
func _terrain_effect_label(terrain_type: int) -> String:
	match terrain_type:
		TerrainType.RUINS:
			return "Ruins\n%s\nCover, Unstable: over 6\" of movement into or through it counts as Dangerous" % _height_label(terrain_type)
		TerrainType.FOREST:
			return "Forest\n%s\nDifficult, Cover, Dense" % _height_label(terrain_type)
		TerrainType.CONTAINER:
			return "Container\n%s\nImpassable, Sight Blocking" % _height_label(terrain_type)
		TerrainType.DANGEROUS:
			return "Dangerous\nGround\nDangerous Terrain"
	return ""


## Group terrain cells into contiguous same-type zones (4-connected components).
## Each entry: {"type": int, "cells": Array[Vector2i]}.
func _terrain_zones(cells_data: Dictionary) -> Array:
	var zones: Array = []
	var visited := {}
	for cell in cells_data:
		var ttype: int = cells_data[cell]
		if ttype == TerrainType.NONE or visited.has(cell):
			continue
		var stack: Array[Vector2i] = [cell]
		visited[cell] = true
		var comp: Array = []
		while not stack.is_empty():
			var c: Vector2i = stack.pop_back()
			comp.append(c)
			for nb in [Vector2i(c.x + 1, c.y), Vector2i(c.x - 1, c.y), Vector2i(c.x, c.y + 1), Vector2i(c.x, c.y - 1)]:
				if not visited.has(nb) and cells_data.get(nb, TerrainType.NONE) == ttype:
					visited[nb] = true
					stack.append(nb)
		zones.append({"type": ttype, "cells": comp})
	return zones


## World position of a (possibly fractional) grid cell, matching update_overlay's
## centered + rotated layout. y is 0 (caller lifts the label above the table).
func _cell_to_world(cell_x: float, cell_y: float, grid_dims: Vector2i, cell_size: float, rotation_rad: float) -> Vector3:
	var local_x := (cell_x - grid_dims.x / 2.0 + 0.5) * cell_size
	var local_z := (cell_y - grid_dims.y / 2.0 + 0.5) * cell_size
	var rx := local_x * cos(rotation_rad) - local_z * sin(rotation_rad)
	var rz := local_x * sin(rotation_rad) + local_z * cos(rotation_rad)
	return Vector3(rx, 0.0, rz)


## (Re)build one always-visible effect label per terrain zone — small, lying FLAT on the
## terrain, at the centre of the zone's on-table part (see _label_anchor) so it stays readable. Uses cached grid
## geometry + _wall_cells, so it can run from update_overlay() and again from
## update_wall_models() once walls are known. Pure-derived; no save/network sync needed.
func _rebuild_terrain_labels() -> void:
	const LABEL_Y := 0.006  # metres above the terrain plane — lies flat, clear of z-fighting
	_clear_terrain_labels()
	if grid_cells.is_empty() or _cell_size_m <= 0.0:
		return
	var rotation_rad := deg_to_rad(grid_rotation_degrees)
	var table_w := table_size_feet.x * 12.0 * INCHES_TO_METERS
	var table_d := table_size_feet.y * 12.0 * INCHES_TO_METERS
	var reach := TERRAIN_LABEL_REACH_M
	for zone in _terrain_zones(grid_cells):
		var ttype: int = zone["type"]
		var text := _terrain_effect_label(ttype)
		if text.is_empty():
			continue
		# Only the part of the piece that lies on the table counts: a piece hanging off a rotated grid
		# keeps its label on the board, and a piece wholly off the table gets none.
		var cells: Array = []
		for c: Vector2i in zone["cells"]:
			if _is_cell_visible(c, _grid_dims, _cell_size_m, rotation_rad, table_w, table_d):
				cells.append(c)
		if cells.is_empty():
			continue
		var zone_set := {}
		for c in cells:
			zone_set[c] = true
		var pos := _label_anchor(cells, zone_set, rotation_rad)
		# The plaque turns toward the camera around its centre, so keep its whole turning circle on the table.
		pos.x = clampf(pos.x, minf(0.0, -table_w / 2.0 + reach), maxf(0.0, table_w / 2.0 - reach))
		pos.z = clampf(pos.z, minf(0.0, -table_d / 2.0 + reach), maxf(0.0, table_d / 2.0 - reach))
		var lbl := Label3D.new()
		lbl.name = "TerrainLabel"
		lbl.text = text
		lbl.billboard = BaseMaterial3D.BILLBOARD_DISABLED  # lie flat on the terrain
		lbl.font_size = 16
		lbl.outline_size = 5
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.modulate = Color.WHITE
		lbl.outline_modulate = Color(0.03, 0.03, 0.03, 0.95)
		lbl.pixel_size = TERRAIN_LABEL_PIXEL_SIZE  # small (~5 mm per line)
		# Wrap the long rule line (the ruins' Unstable text alone is ~19 cm on one line) into a compact plaque
		# that fits on a piece even while it turns toward the camera.
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.width = TERRAIN_LABEL_WRAP_M / TERRAIN_LABEL_PIXEL_SIZE
		lbl.rotation_degrees = Vector3(-90.0, rad_to_deg(rotation_rad), 0.0)  # flat, grid-aligned
		lbl.position = Vector3(pos.x, LABEL_Y, pos.z)
		add_child(lbl)
		PhotoView.mark(lbl)
		_terrain_labels.append(lbl)


## Keep the flat terrain labels yawed toward the viewer so they read from any camera angle
## (playtest feedback: the plaques stay flat on the table but follow the viewing direction instead
## of staying grid-aligned). Cheap — only a handful of labels, no per-frame allocations.
func _process(_delta: float) -> void:
	_tree_clearance.update(get_tree())
	if _terrain_labels.is_empty():
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var cam_pos := cam.global_position
	for lbl in _terrain_labels:
		if not is_instance_valid(lbl):
			continue
		var to_cam := cam_pos - lbl.global_position
		# Stay flat (-90° about X) and yaw around the table normal to face the camera horizontally.
		lbl.rotation = Vector3(-PI / 2.0, atan2(to_cam.x, to_cam.z), 0.0)


## Where a zone's label lies: the centre of the piece's on-table cells, so the turning plaque stays on the piece.
## When a wall stands on that centre (an odd ruin shape), fall back to the wall-free cell pick below.
func _label_anchor(cells: Array, zone_set: Dictionary, rotation_rad: float) -> Vector3:
	var sum := Vector2.ZERO
	for c: Vector2i in cells:
		sum += Vector2(c)
	var centre := sum / cells.size()
	if not _wall_cells.has(_central_cell(cells)):
		return _cell_to_world(centre.x, centre.y, _grid_dims, _cell_size_m, rotation_rad)
	var cell := _pick_label_cell(cells, zone_set)
	return _cell_to_world(float(cell.x), float(cell.y), _grid_dims, _cell_size_m, rotation_rad)


## Pick a zone cell for the effect label: prefer a wall-free EDGE cell (a Randfeld), then
## any wall-free cell, then the first cell. Returns the candidate nearest the candidates'
## centroid for a stable, central placement.
func _pick_label_cell(cells: Array, zone_set: Dictionary) -> Vector2i:
	var edge_clear: Array = []
	var any_clear: Array = []
	for c: Vector2i in cells:
		if _wall_cells.has(c):
			continue
		any_clear.append(c)
		for d: Vector2i in _EDGE_DELTA:
			if not zone_set.has(c + d):
				edge_clear.append(c)
				break
	if not edge_clear.is_empty():
		return _central_cell(edge_clear)
	if not any_clear.is_empty():
		return _central_cell(any_clear)
	return cells[0]


## The cell nearest the centroid of the candidates (deterministic, central).
func _central_cell(cands: Array) -> Vector2i:
	var sx := 0.0
	var sy := 0.0
	for c: Vector2i in cands:
		sx += c.x
		sy += c.y
	var cx := sx / cands.size()
	var cy := sy / cands.size()
	var best: Vector2i = cands[0]
	var best_d := INF
	for c: Vector2i in cands:
		var d: float = (c.x - cx) * (c.x - cx) + (c.y - cy) * (c.y - cy)
		if d < best_d:
			best_d = d
			best = c
	return best


## Remove all terrain effect labels.
func _clear_terrain_labels() -> void:
	for lbl in _terrain_labels:
		if is_instance_valid(lbl):
			lbl.queue_free()
	_terrain_labels.clear()


# ==============================================================================
# MISSION OBJECTIVES
# ==============================================================================

## Update mission objectives display
##
## @param objectives: Array of Vector3 world positions (in meters)
## @param owners: Optional per-objective owner (0 = neutral, else player_id),
##                index-aligned to `objectives`. Missing entries default to 0.
func update_objectives(objectives: Array, owners: Array = []) -> void:
	_clear_objectives()
	mission_objectives.clear()
	objective_owners.clear()

	for i in range(objectives.size()):
		var obj = objectives[i]
		if obj is Vector3:
			mission_objectives.append(obj)
			objective_owners.append(int(owners[i]) if i < owners.size() else 0)

	if mission_objectives.is_empty():
		return

	# Create meshes for each objective
	for i in range(mission_objectives.size()):
		_create_objective_marker(mission_objectives[i], i + 1, objective_owners[i])


## Two markers closer than this (metres, ~2") are the SAME marker: real ones sit at least 9" apart.
const OBJECTIVE_SAME_SPOT_M := 0.05


## update_objectives for a rebuild from an authoritative list (the Map Layout editor's): a marker that
## stays where it was keeps its captured owner, only a new or moved marker starts neutral. A plain
## update_objectives(list) hands every captured marker back to neutral.
func update_objectives_keeping_owners(objectives: Array) -> void:
	var kept: Array = []
	for obj in objectives:
		var owner_id := 0
		for i in range(mission_objectives.size()):
			if obj is Vector3 and (obj as Vector3).distance_to(mission_objectives[i]) < OBJECTIVE_SAME_SPOT_M:
				owner_id = objective_owners[i] if i < objective_owners.size() else 0
				break
		kept.append(owner_id)
	update_objectives(objectives, kept)


## Color for an objective owner: neutral gold for 0, else the army's player color
## (shared with unit boundaries/bases via OPRArmyManager.PLAYER_COLORS).
func _objective_owner_color(owner_id: int) -> Color:
	if owner_id <= 0:
		return Color(1.0, 0.85, 0.2, 1.0)  # Neutral gold/yellow
	var c: Color = OPRArmyManager.army_color(owner_id, Color(1.0, 0.85, 0.2, 1.0))
	return Color(c.r, c.g, c.b, 1.0)


## Sets the owner of an objective and recolors its token + seize ring in place.
func set_objective_owner(index: int, owner_id: int) -> void:
	if index < 0 or index >= objective_meshes.size():
		return
	while objective_owners.size() <= index:
		objective_owners.append(0)
	objective_owners[index] = owner_id

	var color := _objective_owner_color(owner_id)
	var token := objective_meshes[index]
	if is_instance_valid(token):
		var fill := token.get_node_or_null("Fill") as MeshInstance3D
		if fill and fill.material_override is StandardMaterial3D:
			(fill.material_override as StandardMaterial3D).albedo_color = color
		var label := token.get_node_or_null("Number") as Label3D
		if label:
			label.outline_modulate = color
	if index < objective_ring_meshes.size():
		var ring := objective_ring_meshes[index]
		if is_instance_valid(ring) and ring.material_override is StandardMaterial3D:
			(ring.material_override as StandardMaterial3D).albedo_color = Color(color.r, color.g, color.b, 0.25)


## 0.05 inches in metres: the same-marker tolerance for a guest's objective edit.
const OBJECTIVE_EDIT_SAME_SPOT_M := 0.05 * 0.0254


## Index of the marker within the edit tolerance of `pos`, or -1.
func objective_index_near(world: Array, pos: Vector3) -> int:
	for i in range(world.size()):
		if (world[i] as Vector3).distance_to(pos) <= OBJECTIVE_EDIT_SAME_SPOT_M: return i
	return -1


## Moves an objective's token + seize ring to `pos` (world metres) without touching its owner —
## the carry step's drop point (NML-1010 wave C step C2). The token/ring formulas only ever use
## x/z of the input position (y is a fixed render-layer offset), so only those two move.
func set_objective_position(index: int, pos: Vector3) -> void:
	if index < 0 or index >= mission_objectives.size():
		return
	mission_objectives[index] = pos
	if index < objective_meshes.size() and is_instance_valid(objective_meshes[index]):
		objective_meshes[index].position.x = pos.x
		objective_meshes[index].position.z = pos.z
	if index < objective_ring_meshes.size() and is_instance_valid(objective_ring_meshes[index]):
		objective_ring_meshes[index].position.x = pos.x
		objective_ring_meshes[index].position.z = pos.z


## Hides an objective's token + seize ring while it is CARRIED (NML-1010 wave C step C2) — the
## marker moves with its carrier, so its own token has nothing true to show until it drops; call
## set_objective_position first, then set_objective_carried(index, false) to re-show it there.
func set_objective_carried(index: int, carried: bool) -> void:
	if index < 0 or index >= objective_meshes.size():
		return
	if is_instance_valid(objective_meshes[index]):
		objective_meshes[index].visible = not carried
	if index < objective_ring_meshes.size() and is_instance_valid(objective_ring_meshes[index]):
		objective_ring_meshes[index].visible = not carried


## Returns the owner of an objective (0 = neutral) or 0 if out of range.
func get_objective_owner(index: int) -> int:
	if index < 0 or index >= objective_owners.size():
		return 0
	return objective_owners[index]


## Returns a copy of the per-objective owner list (for saving).
func get_objective_owners() -> Array[int]:
	return objective_owners.duplicate()


## Clear all objective meshes
func _clear_objectives() -> void:
	var picker: Node = get_node_or_null("/root/Main/ObjectManager") if is_inside_tree() else null
	for mesh in objective_meshes:
		if is_instance_valid(mesh):
			if picker != null:
				picker.deselect_object(mesh)
			mesh.queue_free()
	objective_meshes.clear()

	for mesh in objective_ring_meshes:
		if is_instance_valid(mesh):
			mesh.queue_free()
	objective_ring_meshes.clear()


## Create a single objective marker with 3" seize radius ring
##
## @param pos: World position in meters
## @param number: Objective number for label
## @param owner_id: Owner (0 = neutral gold, else player_id -> army color)
func _create_objective_marker(pos: Vector3, number: int, owner_id: int = 0) -> void:
	var objective_color = _objective_owner_color(owner_id)
	var border_color = Color(0.1, 0.1, 0.1, 1.0)  # Black border
	var ring_color = Color(objective_color.r, objective_color.g, objective_color.b, 0.25)

	# Create 3" seize radius ring (flat disc)
	var seize_radius_m = OBJECTIVE_SEIZE_RADIUS_INCHES * INCHES_TO_METERS
	var ring_mesh = _lay_on_ground(_create_seize_radius_ring(pos, seize_radius_m, ring_color))
	add_child(ring_mesh)
	objective_ring_meshes.append(ring_mesh)

	# Create objective token marker (1" diameter flat disc with black border)
	var token_container = _lay_on_ground(_create_objective_token(pos, number, objective_color, border_color))   # it rests on its ring
	add_child(token_container)
	objective_meshes.append(token_container)


## Create a ring mesh for the 3" seize radius
func _create_seize_radius_ring(pos: Vector3, radius: float, color: Color) -> MeshInstance3D:
	var mesh_instance = MeshInstance3D.new()

	# Create a flat disc mesh using CylinderMesh with very small height
	var cylinder = CylinderMesh.new()
	cylinder.top_radius = radius
	cylinder.bottom_radius = radius
	cylinder.height = SEIZE_RING_HEIGHT
	cylinder.radial_segments = 64

	mesh_instance.mesh = cylinder
	# Sit just above the table, under the base bodies (cylinder is centre-anchored). render_priority
	# keeps it above the other flat overlays; the opaque bases occlude it where they overlap (#71).
	mesh_instance.position = Vector3(pos.x,
			SEIZE_RING_WORLD_Y - Z_FIGHT_OFFSET + cylinder.height / 2.0, pos.z)

	# Create transparent material
	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.render_priority = SEIZE_RING_RENDER_PRIORITY  # topmost overlay layer, above zones (issue #71)

	mesh_instance.material_override = material
	PhotoView.mark(mesh_instance)

	return mesh_instance


## Create an objective token marker (like unit tokens: 1" diameter, black border,
## numbered). Returns a StaticBody3D so it can be right-clicked for the radial
## capture menu: it joins the "selectable" + "objective" groups and carries an
## "objective_index" meta (see ObjectManager / RadialMenuController).
func _create_objective_token(pos: Vector3, number: int, fill_color: Color, border_color: Color) -> StaticBody3D:
	# Token dimensions: 1" diameter = 0.0254m, but we use half for radius
	var token_radius = 0.5 * INCHES_TO_METERS  # 0.5" radius = 1" diameter
	var border_width = 0.08 * INCHES_TO_METERS  # Border thickness
	var token_height = 0.003  # 3mm thick

	var container = StaticBody3D.new()
	# The token disc rests ON TOP of its seize ring (which sits on the objective
	# layer); the border cylinder is centre-anchored on the container.
	container.position = Vector3(pos.x,
			OBJECTIVE_WORLD_Y - Z_FIGHT_OFFSET + SEIZE_RING_HEIGHT + token_height / 2.0, pos.z)
	container.add_to_group("selectable")
	container.add_to_group("objective")
	container.set_meta("objective_index", number - 1)
	container.collision_layer = 1
	container.collision_mask = 1

	# Collision shape so the raycast picker can hit the token (a bit taller than
	# the disc for an easy click target).
	var collision = CollisionShape3D.new()
	var collision_cyl = CylinderShape3D.new()
	collision_cyl.radius = token_radius + border_width
	collision_cyl.height = token_height + 0.02
	collision.shape = collision_cyl
	collision.position = Vector3(0, token_height / 2.0, 0)
	container.add_child(collision)

	# Create black border disc (slightly larger)
	var border_mesh = MeshInstance3D.new()
	border_mesh.name = "Border"
	var border_cylinder = CylinderMesh.new()
	border_cylinder.top_radius = token_radius + border_width
	border_cylinder.bottom_radius = token_radius + border_width
	border_cylinder.height = token_height
	border_cylinder.radial_segments = 32
	border_mesh.mesh = border_cylinder
	border_mesh.position = Vector3(0, 0, 0)

	var border_material = StandardMaterial3D.new()
	border_material.albedo_color = border_color
	border_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	border_mesh.material_override = border_material
	container.add_child(border_mesh)
	PhotoView.mark(border_mesh)

	# Create fill disc (on top of border) - colored by owner
	var fill_mesh = MeshInstance3D.new()
	fill_mesh.name = "Fill"
	var fill_cylinder = CylinderMesh.new()
	fill_cylinder.top_radius = token_radius
	fill_cylinder.bottom_radius = token_radius
	fill_cylinder.height = token_height + 0.001  # Slightly higher to prevent z-fighting
	fill_cylinder.radial_segments = 32
	fill_mesh.mesh = fill_cylinder
	fill_mesh.position = Vector3(0, 0.001, 0)

	var fill_material = StandardMaterial3D.new()
	fill_material.albedo_color = fill_color
	fill_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fill_mesh.material_override = fill_material
	container.add_child(fill_mesh)
	PhotoView.mark(fill_mesh)

	# Create 3D text label for the objective number
	var label_3d = Label3D.new()
	label_3d.name = "Number"
	label_3d.text = str(number)
	label_3d.font_size = 72
	label_3d.pixel_size = 0.0003  # Scale to fit on token
	label_3d.position = Vector3(0, token_height + 0.002, 0)
	label_3d.rotation_degrees = Vector3(-90, 0, 0)  # Face upward
	label_3d.modulate = border_color  # Black text
	label_3d.outline_modulate = fill_color
	label_3d.outline_size = 8
	label_3d.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label_3d.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label_3d.no_depth_test = false  # terrain hides the number like the token; the lift keeps it off the token top
	label_3d.shaded = false
	container.add_child(label_3d)
	PhotoView.mark(label_3d)

	return container


func get_objectives() -> Array[Vector3]:
	return mission_objectives.duplicate()


## World-space wall segments as [Vector2 a, Vector2 b] pairs in the table XZ plane (metres) — the SAME
## geometry the physical wall bodies use (via _segment_world_placement's already-rotated along_dir). For
## the Solo-AI MovementPlanner, which treats walls as impassable barriers to steer around (goal 003 P3).
## Empty when the current layout has no walls. Read-only; does not touch rendering state.
## NML-005: the LOS-relevant obstacle edges ONLY (container OBBs) — the sight fan cuts at
## these; ruin WALLS deliberately excluded (rules truth: ruins are AREA terrain, see-into/
## not-through via the zone logic — a wall cut in the fan contradicted the engine's verdict).
func get_blocker_edges_world() -> Array:
	var out: Array = []
	for e in _blocker_edges:
		out.append([e[0], e[1]])
	return out


## Heights B2 (GF p.11): the container OBB edges as climbable ledges — `{"a","b": Vector2 world m, "dy_in"}`,
## each priced at the container's real height. The planner treats a leg crossing one as a climb, not a wall.
func get_ledges_world() -> Array:
	var out: Array = []
	for e in _blocker_edges:
		out.append({"a": e[0], "b": e[1], "dy_in": CONTAINER_HEIGHT_INCHES})
	return out


func get_wall_segments_world() -> Array:
	var out: Array = []
	for e in _blocker_edges:
		out.append([e[0], e[1]])   # container OBB edges — exact obstacle geometry (container wave)
	if _last_wall_segments.is_empty():
		return out
	var t_size: Vector2 = _last_wall_table_size
	var rot_deg: float = _last_wall_rotation
	var cell_size_meters := GRID_SIZE_INCHES * INCHES_TO_METERS
	var width_inches := t_size.x * 12.0
	var height_inches := t_size.y * 12.0
	var diagonal := sqrt(width_inches * width_inches + height_inches * height_inches)
	var grid_size := int(ceil(diagonal / GRID_SIZE_INCHES))
	if grid_size % 2 != 0:
		grid_size += 1
	var grid_dims := Vector2i(grid_size, grid_size)
	var rotation_rad := deg_to_rad(rot_deg)
	for segment in _last_wall_segments:
		var placement := _segment_world_placement(segment, grid_dims, cell_size_meters, rotation_rad, rot_deg, t_size)
		if placement.is_empty():
			continue
		var pos: Vector3 = placement["position"]
		var along: Vector3 = placement["along_dir"]
		var half_m: float = float(segment.get("length_inches", GRID_SIZE_INCHES)) * INCHES_TO_METERS * 0.5
		var a := Vector2(pos.x - along.x * half_m, pos.z - along.z * half_m)
		var b := Vector2(pos.x + along.x * half_m, pos.z + along.z * half_m)
		out.append([a, b])
	return out


# ==============================================================================
# OVERLAY MODE
# ==============================================================================

## Set the overlay display mode
## FLAT: Shows colored 2D planes (default behavior)
## MODELS: Hides the flat colored planes (only the standing 3D props remain)
## BOTH: Shows flat overlays AND 3D models
func set_overlay_mode(mode: OverlayMode) -> void:
	overlay_mode = mode

	# Update flat overlay visibility based on mode
	var show_flat := mode != OverlayMode.MODELS
	for mesh in overlay_meshes:
		if is_instance_valid(mesh):
			mesh.visible = show_flat


## Get the current overlay mode
func get_overlay_mode() -> OverlayMode:
	return overlay_mode


# ==============================================================================
# WALL 3D PLACEMENT (S8)
# ==============================================================================

## Update wall model instances based on wall segments from map layout
## @param wall_segments: Array of Dictionaries with {edge_cell, edge_side, wall_key,
##                       length_inches, sub_position, role, taper_dir}
## @param t_size: Table size in feet
## @param rotation: Grid rotation in degrees
func update_wall_models(wall_segments: Array, t_size: Vector2, rot_deg: float) -> void:
	_clear_wall_instances()

	# Remember the layout so a finishing panel download can upgrade fallback walls in
	# place; start the one-time fetch as soon as a map actually shows ruin walls.
	_last_wall_segments = wall_segments
	_last_wall_table_size = t_size
	_last_wall_rotation = rot_deg
	_sight_dirty = true
	var use_shell := _ruin_panels_ready()
	if not use_shell and not wall_segments.is_empty():
		_request_ruin_panels()

	# Record which cells carry a wall (the edge cell + its neighbour across that edge), so
	# terrain effect labels can pick a wall-free field; then rebuild them wall-aware.
	_wall_cells.clear()
	for segment in wall_segments:
		var ec: Vector2i = segment.get("edge_cell", Vector2i.ZERO)
		var es: int = segment.get("edge_side", 0)
		_wall_cells[ec] = true
		if es >= 0 and es < _EDGE_DELTA.size():
			_wall_cells[ec + _EDGE_DELTA[es]] = true
	_rebuild_terrain_labels()

	if wall_segments.is_empty():
		_rebuild_fires()  # clears stale fires (and notifies the atmosphere layer)
		_rebuild_rubble()
		return

	var cell_size_meters := GRID_SIZE_INCHES * INCHES_TO_METERS

	# Compute grid dimensions (same as update_overlay)
	var width_inches := t_size.x * 12.0
	var height_inches := t_size.y * 12.0
	var diagonal := sqrt(width_inches * width_inches + height_inches * height_inches)
	var grid_size := int(ceil(diagonal / GRID_SIZE_INCHES))
	if grid_size % 2 != 0:
		grid_size += 1
	var grid_dims := Vector2i(grid_size, grid_size)

	var rotation_rad := deg_to_rad(rot_deg)

	# Endpoint usage per grid corner point: an endpoint touched by exactly one wall is a
	# FREE end and gets a stone end face; shared endpoints are covered by the collinear
	# neighbour or a corner post (capping those too would z-fight on coplanar quads).
	var corner_counts := {}
	for segment in wall_segments:
		for point in _wall_corner_points(segment):
			corner_counts[point] = int(corner_counts.get(point, 0)) + 1

	for segment in wall_segments:
		var edge_cell: Vector2i = segment.get("edge_cell", Vector2i.ZERO)
		var edge_side: int = segment.get("edge_side", 0)
		var length_inches: float = segment.get("length_inches", GRID_SIZE_INCHES)
		var sub_position: int = segment.get("sub_position", 0)

		# Build the wall for this segment: a textured shell once the panel set is
		# cached, else the triplanar box fallback (upgraded after the download).
		var model: StaticBody3D
		if use_shell:
			# Quad-local +X endpoint per edge_side under the wall_y_rotation set below:
			# N/W walls run +X toward corner_b, E/S walls toward corner_a.
			var points := _wall_corner_points(segment)
			var pos_x_point: Vector2i = points[1] if (edge_side == 0 or edge_side == 3) else points[0]
			var neg_x_point: Vector2i = points[0] if (edge_side == 0 or edge_side == 3) else points[1]
			var cap_neg_x := int(corner_counts.get(neg_x_point, 0)) == 1
			var cap_pos_x := int(corner_counts.get(pos_x_point, 0)) == 1
			model = _create_shell_wall(segment, length_inches, cap_neg_x, cap_pos_x)
		else:
			model = _create_procedural_wall(length_inches, WALL_HEIGHT_INCHES)

		# Place the wall — its mesh is already lifted so the base sits on the table.
		# Placement math is shared with the war-torn fires (_segment_world_placement).
		var placement := _segment_world_placement(segment, grid_dims, cell_size_meters, rotation_rad, rot_deg, t_size)
		if placement.is_empty():
			model.free()  # outside table boundaries
			continue
		var wall_position: Vector3 = placement["position"]
		model.position.x = wall_position.x
		model.position.z = wall_position.z
		model.rotation.y = placement["y_rotation"]
		add_child(model)
		_wall_instances.append(model)

	# Add corner pieces where perpendicular walls meet
	_add_wall_corner_pieces(wall_segments, grid_dims, cell_size_meters, rotation_rad, rot_deg, t_size)

	# (Re)place the war-torn fires + the wall-base rubble for the new layout.
	_rebuild_fires()
	_rebuild_rubble()


## Add corner pieces at intersections where two perpendicular walls meet
func _add_wall_corner_pieces(wall_segments: Array, grid_dims: Vector2i, cell_size_meters: float, rotation_rad: float, rot_deg: float, t_size: Vector2) -> void:
	# In shell mode the post is a masonry prism slightly PROUD of the 0.4" wall shells —
	# matching their depth exactly put its faces coplanar with the wall quads (z-fighting
	# right at the post). Fallback keeps the slim triplanar box post.
	var use_shell := _ruin_panels_ready()
	var corner_inches := RUIN_POST_SIZE_INCHES if use_shell else CORNER_SIZE_INCHES
	var corner_size := corner_inches * INCHES_TO_METERS
	# NML-1088: the ART may grow (0.6" post), the RULE size never does. The collider is
	# what AiDeployment.best_spot and the arena's blocked_normal probe read, and
	# _ruin_panels_ready() follows an async DOWNLOAD CACHE — sizing collision from the
	# art made the same seed deploy differently on a cold box than on a warm one.
	var rule_corner_size := CORNER_SIZE_INCHES * INCHES_TO_METERS

	# Build a dictionary of wall endpoints: corner_pos -> Array of wall_keys
	# Each wall segment touches two corners of its edge
	var corner_walls := {}  # Vector2i corner point -> Array[String] of adjacent wall keys

	for segment in wall_segments:
		var wall_key: String = segment.get("wall_key", "")
		for point in _wall_corner_points(segment):
			if not corner_walls.has(point):
				corner_walls[point] = []
			corner_walls[point].append(wall_key)

	# Place corner pieces where 2+ walls share a corner point
	for corner_point: Vector2i in corner_walls:
		var keys: Array = corner_walls[corner_point]
		if keys.size() < 2:
			continue

		# Corner position in local grid coordinates (grid points are at cell boundaries)
		var local_x := (corner_point.x - grid_dims.x / 2.0) * cell_size_meters
		var local_z := (corner_point.y - grid_dims.y / 2.0) * cell_size_meters

		var rotated_x := local_x * cos(rotation_rad) - local_z * sin(rotation_rad)
		var rotated_z := local_x * sin(rotation_rad) + local_z * cos(rotation_rad)

		if not _is_position_within_table(rotated_x, rotated_z, t_size):
			continue

		var target_height := WALL_HEIGHT_INCHES * INCHES_TO_METERS

		# Procedural holographic corner post (StaticBody so it blocks like a wall)
		var body := StaticBody3D.new()
		body.add_to_group("terrain")
		body.add_to_group("terrain_piece")

		if use_shell:
			# Masonry prism from quads: a BoxMesh would smear the 0..1-UV panel through
			# its per-face UV atlas. Sides wear a post-width slice of the wall masonry.
			# The post rises slightly past the wall caps — flush tops were coplanar with
			# the neighbouring caps and z-fought right above the post.
			var post_height := target_height + RUIN_POST_EXTRA_HEIGHT_INCHES * INCHES_TO_METERS
			var y_mid := post_height / 2.0 - Z_FIGHT_OFFSET
			var half := corner_size / 2.0
			var post_mat := _ruin_panel_material("solid_a", false, corner_inches / GRID_SIZE_INCHES, 0.0)
			var side := Vector2(corner_size, post_height)
			var batch := RuinShellBatch.new()
			batch.add_quad(side, Vector3(0, y_mid, half), Vector3.ZERO, post_mat)
			batch.add_quad(side, Vector3(0, y_mid, -half), Vector3.ZERO, post_mat)
			batch.add_quad(side, Vector3(half, y_mid, 0), Vector3(0, PI / 2.0, 0), post_mat)
			batch.add_quad(side, Vector3(-half, y_mid, 0), Vector3(0, PI / 2.0, 0), post_mat)
			batch.add_quad(Vector2(corner_size, corner_size),
					Vector3(0, post_height - Z_FIGHT_OFFSET, 0), Vector3(-PI / 2.0, 0, 0), post_mat)
			batch.build(body)
		else:
			var mesh_instance := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(corner_size, target_height, corner_size)
			mesh_instance.mesh = box
			mesh_instance.material_override = _get_ruins_wall_material()
			mesh_instance.position.y = target_height / 2.0 - Z_FIGHT_OFFSET
			mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			body.add_child(mesh_instance)

		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(rule_corner_size, target_height, rule_corner_size)
		collision.shape = shape
		collision.position.y = target_height / 2.0 - Z_FIGHT_OFFSET
		body.add_child(collision)

		body.position.x = rotated_x
		body.position.z = rotated_z
		add_child(body)
		_wall_instances.append(body)


## Lit, world-triplanar stone material for the ruins walls + corner posts. Built once and
## shared; falls back to the holographic material if the bundled texture is unavailable.
func _get_ruins_wall_material() -> Material:
	if _ruins_wall_material != null:
		return _ruins_wall_material
	var tex: Texture2D = load(RUINS_WALL_TEX_PATH) if ResourceLoader.exists(RUINS_WALL_TEX_PATH) else null
	if tex == null:
		_ruins_wall_material = TerrainHologram.make_material()
		return _ruins_wall_material
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	var tile_scale := 1.0 / STONE_TILE_METERS
	mat.uv1_scale = Vector3(tile_scale, tile_scale, tile_scale)
	mat.roughness = 0.95
	mat.metallic = 0.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_ruins_wall_material = mat
	return _ruins_wall_material


## Build a procedural wall sized to a segment, with a matching collision body so it
## physically blocks movement (ruin walls are Impassable per the rulebook). The ruins use
## a textured stone material (see _get_ruins_wall_material).
func _create_procedural_wall(length_inches: float, height_inches: float) -> StaticBody3D:
	var target_length := length_inches * INCHES_TO_METERS
	var target_height := height_inches * INCHES_TO_METERS
	var thickness := WALL_THICKNESS_INCHES * INCHES_TO_METERS

	var body := StaticBody3D.new()
	body.add_to_group("terrain")
	body.add_to_group("terrain_piece")

	var mesh_instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(target_length, target_height, thickness)
	mesh_instance.mesh = box
	mesh_instance.material_override = _get_ruins_wall_material()
	# Box centered at half height so the bottom sits on the table surface.
	mesh_instance.position.y = target_height / 2.0 - Z_FIGHT_OFFSET
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	body.add_child(mesh_instance)

	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box.size
	collision.shape = shape
	collision.position.y = target_height / 2.0 - Z_FIGHT_OFFSET
	body.add_child(collision)

	return body


# ==============================================================================
# RUIN SHELL WALLS (per-role masonry panels, delivered from R2)
# ==============================================================================

## Switch the prop texture theme to the biome's set and rebuild walls + props in place.
## Called by table.set_biome; unknown biomes use the default (grassland) set.
func set_biome(biome_name: String) -> void:
	var theme: String = BIOME_PROP_THEMES.get(biome_name, "")
	var container_theme: String = BIOME_CONTAINER_THEMES.get(biome_name, "")
	if theme == _prop_theme and container_theme == _container_theme:
		return
	_prop_theme = theme
	_container_theme = container_theme
	# Allow fresh fetches for the new theme's panel sets, then re-render in place.
	_ruin_fetch_started = false
	_tree_fetch_started = false
	_container_fetch_started = false
	_hazard_fetch_started = false
	_lava_fetch_started = false
	_hazard_model_fetch_started.clear()
	if not _last_wall_segments.is_empty():
		update_wall_models(_last_wall_segments, _last_wall_table_size, _last_wall_rotation)
	if not _last_objects.is_empty():
		update_placed_objects(_last_objects, _last_obj_table_size, _last_obj_rotation)


## True once the full ruin panel set is cached locally (sync; no network access).
func _ruin_panels_ready() -> bool:
	return _ruins_library != null and _ruins_library.all_panels_cached(_prop_theme)


## Start the one-time async panel download. On success the last wall layout is rebuilt,
## upgrading the triplanar fallback walls to shells in place; on failure the flag resets
## so the next layout update retries (e.g. after the player comes back online).
func _request_ruin_panels() -> void:
	if _ruin_fetch_started or _ruins_library == null:
		return
	_ruin_fetch_started = true
	_fetch_ruin_panels()


func _fetch_ruin_panels() -> void:
	var ok: bool = await _ruins_library.ensure_all_panels(_prop_theme)
	if not ok:
		_ruin_fetch_started = false
		return
	_stone_blocker.refresh_wall(_ruins_library)
	if not _last_wall_segments.is_empty():
		update_wall_models(_last_wall_segments, _last_wall_table_size, _last_wall_rotation)


## Build one wall cell as a textured SHELL — front + back masonry quad, closed along the
## panel's real stone silhouette: stepped top caps + risers from the alpha profile, stone
## end faces at free wall ends, and reveal faces lining interior openings (gothic window
## lights, doorways). Collision stays a full-height Impassable box: the holes are visual
## only (OPR: ruin walls are Impassable). Look based on tools/render_ruin_walls.gd::_wall.
func _create_shell_wall(segment: Dictionary, length_inches: float, cap_neg_x: bool, cap_pos_x: bool) -> StaticBody3D:
	var width := length_inches * INCHES_TO_METERS
	var height := WALL_HEIGHT_INCHES * INCHES_TO_METERS
	var thickness := RUIN_SHELL_THICKNESS_INCHES * INCHES_TO_METERS
	# NML-1088: collision follows the RULE thickness (the 0.25" WALL_THICKNESS_INCHES), never the shell's art depth — see
	# _add_wall_corner_pieces. The mesh below keeps the 0.4" look.
	var rule_thickness := WALL_THICKNESS_INCHES * INCHES_TO_METERS

	var body := StaticBody3D.new()
	body.add_to_group("terrain")
	body.add_to_group("terrain_piece")

	var panel := _panel_for_segment(segment)
	var mirrored := panel.begins_with("crumble") and _crumble_needs_flip(segment)
	_ruin_panel_shape(panel)   # before the material: both then take the one decoded picture
	# Sub-3" free-wall segments show their matching horizontal slice of the panel so the
	# stone course scale + alignment stay identical to full segments (§6 gotcha #3).
	var u_width := length_inches / GRID_SIZE_INCHES
	var u_offset := 0.0
	if length_inches < GRID_SIZE_INCHES:
		u_offset = float(segment.get("sub_position", 0)) * u_width
	var face := _ruin_panel_material(panel, mirrored, u_width, u_offset)

	var y_mid := height / 2.0 - Z_FIGHT_OFFSET
	# All faces go into one mesh per material (RuinShellBatch): one draw call per material, not per face.
	var batch := RuinShellBatch.new()
	batch.add_quad(Vector2(width, height), Vector3(0, y_mid, thickness / 2.0), Vector3.ZERO, face)
	batch.add_quad(Vector2(width, height), Vector3(0, y_mid, -thickness / 2.0), Vector3.ZERO, face)
	_add_shell_caps(batch, panel, mirrored, u_width, u_offset, width, height, thickness, cap_neg_x, cap_pos_x)
	_add_shell_reveals(batch, panel, mirrored, u_width, u_offset, width, height, thickness)
	batch.build(body)

	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(width, height, rule_thickness)
	collision.shape = shape
	collision.position.y = y_mid
	body.add_child(collision)

	return body


## Close the shell from above along the panel's stone silhouette: per-strip top caps at
## the alpha-profile height (so crumble steps and knocked-out top courses are capped on
## the stones themselves — never a lid floating at full height), vertical risers closing
## every step, and a stone end face where a wall end is FREE (not continued by a
## neighbour or covered by a corner post).
func _add_shell_caps(batch: RuinShellBatch, panel: String, mirrored: bool, u_width: float, u_offset: float, width: float, height: float, thickness: float, cap_neg_x: bool, cap_pos_x: bool) -> void:
	var profile := _ruin_panel_profile(panel)
	# Profile strips covering this wall's texture slice, mapped into local-x order.
	var strips: Array[Dictionary] = []
	for j in RUIN_CAP_STRIPS:
		var strip_u0 := float(j) / float(RUIN_CAP_STRIPS)
		var strip_u1 := float(j + 1) / float(RUIN_CAP_STRIPS)
		var lo := maxf(strip_u0, u_offset)
		var hi := minf(strip_u1, u_offset + u_width)
		if hi <= lo:
			continue
		var x0 := ((lo - u_offset) / u_width - 0.5) * width
		var x1 := ((hi - u_offset) / u_width - 0.5) * width
		if mirrored:
			var mirrored_x0 := -x1
			x1 = -x0
			x0 = mirrored_x0
		strips.append({"x0": x0, "x1": x1, "h": profile[j]})
	if strips.is_empty():
		return
	strips.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.x0 < b.x0)

	# Merge near-equal neighbours (stone-surface noise) so each painted step stays one
	# cap quad; the cap height hugs the LOWEST merged strip so it never floats.
	var runs: Array[Dictionary] = []
	for strip in strips:
		if not runs.is_empty() and absf(runs[-1].h - strip.h) < RUIN_CAP_MERGE_FRAC:
			runs[-1].x1 = strip.x1
			runs[-1].h = minf(runs[-1].h, strip.h)
			continue
		runs.append(strip.duplicate())

	var previous_h := 0.0  # ground level at the wall's -X start
	for i in runs.size():
		var run: Dictionary = runs[i]
		var run_w: float = run.x1 - run.x0
		if run.h > RUIN_MIN_CAP_FRAC and run_w > 0.001:
			var cap_mat := _ruin_panel_material("solid_a", false, u_width * run_w / width,
					u_offset + (run.x0 + width / 2.0) / width * u_width)
			batch.add_quad(Vector2(run_w, thickness),
					Vector3((run.x0 + run.x1) / 2.0, run.h * height - Z_FIGHT_OFFSET, 0),
					Vector3(-PI / 2.0, 0, 0), cap_mat)
		# Riser at this run's leading edge; at the very start only when the end is free.
		if (i > 0 or cap_neg_x) and absf(run.h - previous_h) > RUIN_CAP_MERGE_FRAC:
			_add_shell_end_face(batch, run.x0, minf(previous_h, run.h), maxf(previous_h, run.h),
					height, thickness, u_width, u_offset, width)
		previous_h = run.h
	if cap_pos_x and previous_h > RUIN_MIN_CAP_FRAC:
		_add_shell_end_face(batch, runs[-1].x1, 0.0, previous_h, height, thickness, u_width, u_offset, width)


## One vertical stone face across the wall thickness (step riser, free end, window jamb).
func _add_shell_end_face(batch: RuinShellBatch, x: float, lo_frac: float, hi_frac: float, height: float, thickness: float, u_width: float, u_offset: float, width: float) -> void:
	var face_h := (hi_frac - lo_frac) * height
	var face_u_width := u_width * thickness / width
	var face_u_offset := clampf(u_offset + (x + width / 2.0) / width * u_width - face_u_width / 2.0,
			0.0, 1.0 - face_u_width)
	var mat := _ruin_panel_material("solid_a", false, face_u_width, face_u_offset)
	batch.add_quad(Vector2(thickness, face_h),
			Vector3(x, (lo_frac + hi_frac) / 2.0 * height - Z_FIGHT_OFFSET, 0),
			Vector3(0, PI / 2.0, 0), mat)


## Line interior see-through openings (gothic window lights, doorway slots) with stone
## reveal faces — jambs, head and sill — so the opening reads as a thick wall, not as a
## hollow two-plane shell.
func _add_shell_reveals(batch: RuinShellBatch, panel: String, mirrored: bool, u_width: float, u_offset: float, width: float, height: float, thickness: float) -> void:
	for rect: Rect2 in _ruin_panel_hole_list(panel):
		var lo := maxf(rect.position.x, u_offset)
		var hi := minf(rect.end.x, u_offset + u_width)
		if hi <= lo:
			continue
		var x0 := ((lo - u_offset) / u_width - 0.5) * width
		var x1 := ((hi - u_offset) / u_width - 0.5) * width
		if mirrored:
			var mirrored_x0 := -x1
			x1 = -x0
			x0 = mirrored_x0
		var top_frac := 1.0 - rect.position.y
		var bottom_frac := 1.0 - rect.end.y
		# Jambs left/right.
		_add_shell_end_face(batch, x0, bottom_frac, top_frac, height, thickness, u_width, u_offset, width)
		_add_shell_end_face(batch, x1, bottom_frac, top_frac, height, thickness, u_width, u_offset, width)
		# Head + sill.
		var span := x1 - x0
		var cap_mat := _ruin_panel_material("solid_a", false, u_width * span / width,
				u_offset + (x0 + width / 2.0) / width * u_width)
		batch.add_quad(Vector2(span, thickness),
				Vector3((x0 + x1) / 2.0, top_frac * height - Z_FIGHT_OFFSET, 0),
				Vector3(-PI / 2.0, 0, 0), cap_mat)
		batch.add_quad(Vector2(span, thickness),
				Vector3((x0 + x1) / 2.0, bottom_frac * height + Z_FIGHT_OFFSET, 0),
				Vector3(-PI / 2.0, 0, 0), cap_mat)


## One face of a wall shell.
func _add_shell_quad(parent: Node3D, size: Vector2, pos: Vector3, rot: Vector3, mat: Material) -> void:
	var mesh_instance := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = size
	mesh_instance.mesh = quad
	mesh_instance.material_override = mat
	mesh_instance.position = pos
	mesh_instance.rotation = rot
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(mesh_instance)


## Texture panel for a wall segment: crumble roles map 1:1 onto their texture; "full"
## cells (and role-less free walls / legacy saves) draw a deterministic random pick —
## seeded from the segment's stable cell identity so every client and every rebuild
## shows the same window/doorway (§6 gotcha #5; never a global RNG).
func _panel_for_segment(segment: Dictionary) -> String:
	var role: String = segment.get("role", "full")
	if role.begins_with("crumble"):
		return role
	var edge_cell: Vector2i = segment.get("edge_cell", Vector2i.ZERO)
	var edge_side: int = segment.get("edge_side", 0)
	var rng := RandomNumberGenerator.new()
	rng.seed = edge_cell.x * _RUIN_SEED_PRIME_X ^ edge_cell.y * _RUIN_SEED_PRIME_Y ^ edge_side * _RUIN_SEED_PRIME_SIDE
	var roll := rng.randf()
	if roll < RUIN_WINDOW_CHANCE:
		return "window"
	if roll < RUIN_OPENING_CHANCE:
		return "opening_a"
	return _RUIN_SOLID_PANELS[rng.randi() % _RUIN_SOLID_PANELS.size()]


## Alpha-top profile of a panel: RUIN_CAP_STRIPS height fractions (1.0 = full).
func _ruin_panel_profile(panel: String) -> PackedFloat32Array:
	return _ruin_panel_shape(panel)[0]


## Interior see-through openings of a panel (normalized texture-UV rects).
func _ruin_panel_hole_list(panel: String) -> Array[Rect2]:
	return _ruin_panel_shape(panel)[1]


## [profile, openings] of a panel, measured once per file and program. A panel without a file is solid until it is there.
func _ruin_panel_shape(panel: String) -> Array:
	var themed := _prop_theme + panel
	var file := _ruins_library.get_cached_path(themed) if _ruins_library != null else ""
	if not _ruin_panel_shapes.has(file):
		var img := _ruins_library.get_image(themed) if not file.is_empty() else null
		_ruin_panel_shapes[file] = [_alpha_top_profile(img, RUIN_CAP_STRIPS), _alpha_interior_holes(img)]
	return _ruin_panel_shapes[file]


## Top stone silhouette of a panel: for each of `strips` vertical strips, the fraction of
## the panel height (from the bottom) that is opaque, scanning columns from the top. The
## lowest column in a strip wins, so caps never float above missing stones. Panels
## without alpha yield 1.0 everywhere. Static so tests can feed synthetic images.
static func _alpha_top_profile(img: Image, strips: int) -> PackedFloat32Array:
	var profile := PackedFloat32Array()
	profile.resize(maxi(strips, 0))
	profile.fill(1.0)
	if img == null or strips <= 0:
		return profile
	var w := img.get_width()
	var h := img.get_height()
	if w <= 0 or h <= 0 or img.detect_alpha() == Image.ALPHA_NONE:
		return profile
	for j in strips:
		var x0 := int(j * w / float(strips))
		var x1 := maxi(x0 + 1, int((j + 1) * w / float(strips)))
		var deepest_top := 0
		var x := x0
		while x < x1:
			var first_opaque := h
			var y := 0
			while y < h:
				if img.get_pixel(x, y).a >= RUIN_ALPHA_OPAQUE:
					first_opaque = y
					break
				y += RUIN_PROFILE_SAMPLE_PX
			deepest_top = maxi(deepest_top, first_opaque)
			x += RUIN_PROFILE_SAMPLE_PX
		profile[j] = 1.0 - float(deepest_top) / float(h)
	return profile


## Interior see-through openings of a panel: connected transparent regions NOT touching
## the image border (border-connected damage is silhouette, handled by the caps), as
## normalized UV rects. Flood-filled on a RUIN_HOLE_GRID-wide downsample. Static for tests.
static func _alpha_interior_holes(img: Image) -> Array[Rect2]:
	var holes: Array[Rect2] = []
	if img == null:
		return holes
	var w := img.get_width()
	var h := img.get_height()
	if w <= 0 or h <= 0 or img.detect_alpha() == Image.ALPHA_NONE:
		return holes
	var gw := mini(RUIN_HOLE_GRID, w)
	var gh := maxi(1, int(gw * h / float(w)))
	var open := PackedByteArray()
	open.resize(gw * gh)
	for gy in gh:
		for gx in gw:
			var px := int((gx + 0.5) * w / float(gw))
			var py := int((gy + 0.5) * h / float(gh))
			open[gy * gw + gx] = 1 if img.get_pixel(px, py).a < RUIN_ALPHA_OPAQUE else 0
	var visited := PackedByteArray()
	visited.resize(gw * gh)
	for start in gw * gh:
		if open[start] == 0 or visited[start] == 1:
			continue
		# Flood fill one transparent component, tracking its bounds.
		var queue: Array[int] = [start]
		visited[start] = 1
		var min_x := gw
		var max_x := -1
		var min_y := gh
		var max_y := -1
		var cells := 0
		var touches_border := false
		while not queue.is_empty():
			var idx: int = queue.pop_back()
			var cx := idx % gw
			var cy := int(idx / float(gw))
			cells += 1
			min_x = mini(min_x, cx)
			max_x = maxi(max_x, cx)
			min_y = mini(min_y, cy)
			max_y = maxi(max_y, cy)
			if cx == 0 or cy == 0 or cx == gw - 1 or cy == gh - 1:
				touches_border = true
			for delta: Vector2i in _EDGE_DELTA:
				var nx := cx + delta.x
				var ny := cy + delta.y
				if nx < 0 or ny < 0 or nx >= gw or ny >= gh:
					continue
				var neighbour := ny * gw + nx
				if open[neighbour] == 1 and visited[neighbour] == 0:
					visited[neighbour] = 1
					queue.append(neighbour)
		if touches_border or cells < RUIN_HOLE_MIN_CELLS:
			continue
		# Pixel-precise refinement: the coarse grid is off by up to one cell (~1.5%), so
		# snap the bounds onto the actual alpha edges — reveals must sit flush with the
		# opening. Scans the coarse bbox expanded by one cell on each side.
		var cell_w := w / float(gw)
		var cell_h := h / float(gh)
		var px0 := maxi(0, int((min_x - 1) * cell_w))
		var px1 := mini(w - 1, int((max_x + 2) * cell_w))
		var py0 := maxi(0, int((min_y - 1) * cell_h))
		var py1 := mini(h - 1, int((max_y + 2) * cell_h))
		var fine_min_x := w
		var fine_max_x := -1
		var fine_min_y := h
		var fine_max_y := -1
		for py in range(py0, py1 + 1, RUIN_HOLE_REFINE_STEP_PX):
			for px in range(px0, px1 + 1, RUIN_HOLE_REFINE_STEP_PX):
				if img.get_pixel(px, py).a < RUIN_ALPHA_OPAQUE:
					fine_min_x = mini(fine_min_x, px)
					fine_max_x = maxi(fine_max_x, px)
					fine_min_y = mini(fine_min_y, py)
					fine_max_y = maxi(fine_max_y, py)
		if fine_max_x < fine_min_x:
			continue
		holes.append(Rect2(float(fine_min_x) / w, float(fine_min_y) / h,
				float(fine_max_x - fine_min_x + 1) / w, float(fine_max_y - fine_min_y + 1) / h))
	return holes


## The two grid corner points (grid-point space) bounding a wall segment's edge.
static func _wall_corner_points(segment: Dictionary) -> Array[Vector2i]:
	var edge_cell: Vector2i = segment.get("edge_cell", Vector2i.ZERO)
	match int(segment.get("edge_side", 0)):
		1:  # East edge
			return [Vector2i(edge_cell.x + 1, edge_cell.y), Vector2i(edge_cell.x + 1, edge_cell.y + 1)]
		2:  # South edge
			return [Vector2i(edge_cell.x, edge_cell.y + 1), Vector2i(edge_cell.x + 1, edge_cell.y + 1)]
		3:  # West edge
			return [edge_cell, Vector2i(edge_cell.x, edge_cell.y + 1)]
		_:  # North edge
			return [edge_cell, Vector2i(edge_cell.x + 1, edge_cell.y)]


## World placement of a wall segment: edge-centre position (y = 0), the wall's Y
## rotation, the unit direction from the wall toward its cell's interior and the unit
## direction along the wall (all grid-rotation aware). Empty if the segment lies
## outside the table. Shared by the walls and the war-torn fires so the two can never
## drift apart.
func _segment_world_placement(segment: Dictionary, grid_dims: Vector2i, cell_size_meters: float, rotation_rad: float, rot_deg: float, t_size: Vector2) -> Dictionary:
	var edge_cell: Vector2i = segment.get("edge_cell", Vector2i.ZERO)
	var edge_side: int = segment.get("edge_side", 0)
	var length_inches: float = segment.get("length_inches", GRID_SIZE_INCHES)
	var sub_position: int = segment.get("sub_position", 0)

	# Edge centre position
	var local_x := (edge_cell.x - grid_dims.x / 2.0 + 0.5) * cell_size_meters
	var local_z := (edge_cell.y - grid_dims.y / 2.0 + 0.5) * cell_size_meters
	var half_cell := cell_size_meters / 2.0
	var edge_offset := Vector2.ZERO
	var wall_y_rotation := 0.0
	match edge_side:
		0:  # Nord (top edge, -Z)
			edge_offset = Vector2(0, -half_cell)
			wall_y_rotation = 0.0
		1:  # Ost (right edge, +X)
			edge_offset = Vector2(half_cell, 0)
			wall_y_rotation = PI / 2.0
		2:  # Sued (bottom edge, +Z)
			edge_offset = Vector2(0, half_cell)
			wall_y_rotation = PI
		3:  # West (left edge, -X)
			edge_offset = Vector2(-half_cell, 0)
			wall_y_rotation = -PI / 2.0
	local_x += edge_offset.x
	local_z += edge_offset.y

	# Offset for 1"-segments within the 3"-edge (sub_position: 0=left, 1=center, 2=right)
	if length_inches < GRID_SIZE_INCHES:
		var sub_offset := (float(sub_position) - 1.0) * INCHES_TO_METERS
		match edge_side:
			0, 2:  # Horizontal edges
				local_x += sub_offset
			1, 3:  # Vertical edges
				local_z += sub_offset

	# Apply grid rotation; skip segments outside the table boundaries.
	var rotated_x := local_x * cos(rotation_rad) - local_z * sin(rotation_rad)
	var rotated_z := local_x * sin(rotation_rad) + local_z * cos(rotation_rad)
	if not _is_position_within_table(rotated_x, rotated_z, t_size):
		return {}

	var interior := -edge_offset.normalized()
	var along := Vector2(interior.y, -interior.x)
	return {
		"position": Vector3(rotated_x, 0.0, rotated_z),
		"y_rotation": wall_y_rotation - deg_to_rad(rot_deg),
		"interior_dir": Vector3(
				interior.x * cos(rotation_rad) - interior.y * sin(rotation_rad), 0.0,
				interior.x * sin(rotation_rad) + interior.y * cos(rotation_rad)),
		"along_dir": Vector3(
				along.x * cos(rotation_rad) - along.y * sin(rotation_rad), 0.0,
				along.x * sin(rotation_rad) + along.y * cos(rotation_rad)),
	}


# ==============================================================================
# WAR-TORN RUIN FIRES
# ==============================================================================

## Toggle the war-torn fires; rebuilds immediately for the current layout.
func set_fires_enabled(enabled: bool) -> void:
	if enabled == _fires_enabled:
		return
	_fires_enabled = enabled
	_rebuild_fires()


func get_fires_enabled() -> bool:
	return _fires_enabled


## World positions of the active fires, in the deterministic capped order (for the
## atmosphere layer's fire-crackle audio emitters).
func get_fire_positions() -> Array[Vector3]:
	return _fire_positions


## Deterministic per-segment fire pick from synced wall data — a FRESH salted RNG, so
## the panel RNG's draw sequence (windows/doorways) stays byte-identical (§6 gotcha #5).
static func segment_has_fire(segment: Dictionary) -> bool:
	return _fire_rng_for(segment).randf() < RUIN_FIRE_CHANCE


## The fire RNG for a segment: draw #1 decides has-fire, draws #2/#3 are the along-wall
## offset and the FireProp seed (consumed in _rebuild_fires).
static func _fire_rng_for(segment: Dictionary) -> RandomNumberGenerator:
	var edge_cell: Vector2i = segment.get("edge_cell", Vector2i.ZERO)
	var edge_side: int = segment.get("edge_side", 0)
	var rng := RandomNumberGenerator.new()
	rng.seed = edge_cell.x * _RUIN_SEED_PRIME_X ^ edge_cell.y * _RUIN_SEED_PRIME_Y \
			^ edge_side * _RUIN_SEED_PRIME_SIDE ^ _RUIN_SEED_SALT_FIRE
	return rng


## Rebuild the FireProp instances for the last wall layout. Sorted by segment identity
## so the light/crackle caps land on the same fires on every client; light and smoke
## are gated by the graphics quality tier (PERFORMANCE spawns nothing).
func _rebuild_fires() -> void:
	_clear_fire_instances()
	var tier: int = clampi(GraphicsSettings.current_preset, 0, FIRE_MAX_LIGHTS.size() - 1)
	if not _fires_enabled or _last_wall_segments.is_empty() \
			or tier == GraphicsSettings.QualityPreset.PERFORMANCE:
		fires_rebuilt.emit()
		return

	# Same grid math as update_wall_models (kept in lockstep via the shared placement).
	var cell_size_meters := GRID_SIZE_INCHES * INCHES_TO_METERS
	var width_inches := _last_wall_table_size.x * 12.0
	var height_inches := _last_wall_table_size.y * 12.0
	var diagonal := sqrt(width_inches * width_inches + height_inches * height_inches)
	var grid_size := int(ceil(diagonal / GRID_SIZE_INCHES))
	if grid_size % 2 != 0:
		grid_size += 1
	var grid_dims := Vector2i(grid_size, grid_size)
	var rotation_rad := deg_to_rad(_last_wall_rotation)

	var fire_segments: Array[Dictionary] = []
	for segment in _last_wall_segments:
		if segment_has_fire(segment):
			fire_segments.append(segment)
	fire_segments.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var cell_a: Vector2i = a.get("edge_cell", Vector2i.ZERO)
		var cell_b: Vector2i = b.get("edge_cell", Vector2i.ZERO)
		if cell_a.x != cell_b.x:
			return cell_a.x < cell_b.x
		if cell_a.y != cell_b.y:
			return cell_a.y < cell_b.y
		return int(a.get("edge_side", 0)) < int(b.get("edge_side", 0)))

	var with_smoke: bool = tier >= GraphicsSettings.QualityPreset.MEDIUM
	var max_lights: int = FIRE_MAX_LIGHTS[tier]
	for segment in fire_segments:
		var placement := _segment_world_placement(segment, grid_dims, cell_size_meters,
				rotation_rad, _last_wall_rotation, _last_wall_table_size)
		if placement.is_empty():
			continue
		var rng := _fire_rng_for(segment)
		rng.randf()  # draw #1: the has-fire decision (already consumed semantically)
		var length_m: float = segment.get("length_inches", GRID_SIZE_INCHES) * INCHES_TO_METERS
		var along: float = rng.randf_range(-FIRE_ALONG_WALL_MAX_FRAC, FIRE_ALONG_WALL_MAX_FRAC) * length_m
		var fire_seed := rng.randi()

		var fire := FireProp.new()
		fire.setup(fire_seed, _fire_instances.size() < max_lights, with_smoke)
		var base: Vector3 = placement["position"]
		fire.position = base + placement["interior_dir"] * FIRE_INSET_FROM_WALL_M \
				+ placement["along_dir"] * along
		add_child(fire)
		_fire_instances.append(fire)
		_fire_positions.append(fire.position)
	fires_rebuilt.emit()


# ==============================================================================
# RUBBLE AT RUIN WALL BASES
# ==============================================================================

## Deterministic local rubble placements for one wall segment: positions in the
## WALL's local frame (x along the wall, z across it, y = embed height), scale and
## rotation per stone. Density is highest at the wall face and tapers quadratically
## to RUBBLE_MAX_DIST_M. Static + pure for tests.
static func rubble_placements_for(segment: Dictionary, count: int) -> Array[Transform3D]:
	var placements: Array[Transform3D] = []
	if count <= 0:
		return placements
	var edge_cell: Vector2i = segment.get("edge_cell", Vector2i.ZERO)
	var edge_side: int = segment.get("edge_side", 0)
	var rng := RandomNumberGenerator.new()
	rng.seed = edge_cell.x * _RUIN_SEED_PRIME_X ^ edge_cell.y * _RUIN_SEED_PRIME_Y \
			^ edge_side * _RUIN_SEED_PRIME_SIDE ^ _RUIN_SEED_SALT_RUBBLE
	var length_m: float = segment.get("length_inches", GRID_SIZE_INCHES) * INCHES_TO_METERS
	var half_wall := RUIN_SHELL_THICKNESS_INCHES * INCHES_TO_METERS / 2.0
	for _i in count:
		var along := rng.randf_range(-0.5, 0.5) * length_m
		# Quadratic falloff: squaring a uniform draw clusters distances at the wall.
		var dist := rng.randf() * rng.randf() * RUBBLE_MAX_DIST_M
		var side := 1.0 if rng.randf() < 0.5 else -1.0
		var stone := rng.randf_range(RUBBLE_STONE_MIN_M, RUBBLE_STONE_MAX_M)
		var basis := Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU))
		# Brick-format fragments (the rubble's source IS the wall): elongated boxes
		# with flat-ish height, randomly tumbled.
		basis = basis.scaled(Vector3(stone * rng.randf_range(1.0, 2.0),
				stone * rng.randf_range(0.45, 0.75), stone * rng.randf_range(0.6, 1.1)))
		var origin := Vector3(along, stone * RUBBLE_EMBED_FRAC, side * (half_wall + dist))
		placements.append(Transform3D(basis, origin))
	return placements


## Rebuild the rubble MultiMesh for the last wall layout (one draw call total).
func _rebuild_rubble() -> void:
	if _rubble_instance != null:
		_rubble_instance.queue_free()
		_rubble_instance = null
	var tier: int = clampi(GraphicsSettings.current_preset, 0, RUBBLE_STONES_PER_SEGMENT.size() - 1)
	var per_segment: int = RUBBLE_STONES_PER_SEGMENT[tier]
	if per_segment <= 0 or _last_wall_segments.is_empty():
		return

	# Same grid math as update_wall_models (shared placement helper).
	var cell_size_meters := GRID_SIZE_INCHES * INCHES_TO_METERS
	var width_inches := _last_wall_table_size.x * 12.0
	var height_inches := _last_wall_table_size.y * 12.0
	var diagonal := sqrt(width_inches * width_inches + height_inches * height_inches)
	var grid_size := int(ceil(diagonal / GRID_SIZE_INCHES))
	if grid_size % 2 != 0:
		grid_size += 1
	var grid_dims := Vector2i(grid_size, grid_size)
	var rotation_rad := deg_to_rad(_last_wall_rotation)

	var transforms: Array[Transform3D] = []
	for segment in _last_wall_segments:
		var placement := _segment_world_placement(segment, grid_dims, cell_size_meters,
				rotation_rad, _last_wall_rotation, _last_wall_table_size)
		if placement.is_empty():
			continue
		var wall_xform := Transform3D(Basis.from_euler(Vector3(0.0, placement["y_rotation"], 0.0)),
				placement["position"])
		for local in rubble_placements_for(segment, per_segment):
			transforms.append(wall_xform * local)
	if transforms.is_empty():
		return

	var color_rng := RandomNumberGenerator.new()
	color_rng.seed = _RUIN_SEED_SALT_RUBBLE

	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _rubble_stone_mesh()
	multimesh.instance_count = transforms.size()
	for i in transforms.size():
		multimesh.set_instance_transform(i, transforms[i])
		# Brightness jitter over the masonry texture (alpha untouched).
		var jitter := color_rng.randf_range(0.65, 1.0)
		multimesh.set_instance_color(i, Color(jitter, jitter, jitter, 1.0))

	_rubble_instance = MultiMeshInstance3D.new()
	_rubble_instance.multimesh = multimesh
	_rubble_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_rubble_instance)


## Shared brick fragment: an angular box wearing the theme's masonry panel in WORLD
## triplanar projection — each fragment samples a different patch automatically.
## Falls back to the bundled triplanar wall texture (or flat grey) while the themed
## panel is not cached yet.
func _rubble_stone_mesh() -> Mesh:
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.95
	mat.metallic = 0.0
	var tex: Texture2D = null
	if _ruins_library != null:
		tex = _ruins_library.get_texture(_prop_theme + "solid_a")
	if tex == null and ResourceLoader.exists(RUINS_WALL_TEX_PATH):
		tex = load(RUINS_WALL_TEX_PATH) as Texture2D
	if tex != null:
		mat.albedo_texture = tex
		mat.uv1_triplanar = true
		mat.uv1_world_triplanar = true
		var tile := 1.0 / RUBBLE_TEXTURE_TILE_M
		mat.uv1_scale = Vector3(tile, tile, tile)
		# Match the wall: the same masonry normal map, so the loose stones read as
		# broken-off pieces of the ruin instead of smooth grey blocks.
		var normal_tex: Texture2D = _ruins_library.get_texture(_prop_theme + "normal") if _ruins_library != null else null
		if normal_tex != null:
			mat.normal_enabled = true
			mat.normal_texture = normal_tex
			mat.normal_scale = RUIN_NORMAL_STRENGTH
	else:
		mat.albedo_color = Color(0.45, 0.43, 0.4)
	box.material = mat
	return box


func _clear_fire_instances() -> void:
	for fire in _fire_instances:
		if is_instance_valid(fire):
			fire.queue_free()
	_fire_instances.clear()
	_fire_positions.clear()


func _on_graphics_settings_applied(_preset_name: String) -> void:
	if _fires_enabled:
		_rebuild_fires()
	_rebuild_rubble()


## A crumble panel descends toward its +U (right) edge. Mirror U iff the quad's local +U
## (per _RUIN_QUAD_U_DIR) does not already point at the arm's free end (taper_dir, emitted
## by TerrainPrefabs and transformed with the piece). Unknown taper — legacy saves or
## hand-drawn walls — keeps the unmirrored panel (§6 gotcha #1).
func _crumble_needs_flip(segment: Dictionary) -> bool:
	var taper_dir: int = segment.get("taper_dir", -1)
	if taper_dir < 0 or taper_dir >= _RUIN_QUAD_U_DIR.size():
		return false
	var edge_side: int = segment.get("edge_side", 0)
	if edge_side < 0 or edge_side >= _RUIN_QUAD_U_DIR.size():
		return false
	return _RUIN_QUAD_U_DIR[edge_side] != taper_dir


## Lit material for a ruin panel, cached by (panel | mirror | U-slice). Panels keep their
## authored 0..1 UVs (bottom-anchored, shared masonry scale — §6 gotcha #3); holed panels
## use alpha scissor whose hard edges survive the runtime WebP decode (§6 gotcha #4). All
## panels render double-sided: the shell's back quad shares the front's orientation, so
## its back face IS the wall's correct world-space appearance from behind — and the orbit
## camera can look at every wall from both sides.
func _ruin_panel_material(panel: String, mirrored: bool, u_width: float, u_offset: float) -> Material:
	var themed := _prop_theme + panel
	var key := "%s|%s|%.3f|%.3f" % [themed, mirrored, u_width, u_offset]
	if _ruin_panel_materials.has(key):
		return _ruin_panel_materials[key]
	var tex: Texture2D = _ruins_library.get_texture(themed)
	if tex == null:
		# Mid-download / decode-failure safety net; intentionally not cached so a later
		# rebuild can pick up the real panel.
		return _get_ruins_wall_material()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.roughness = RUIN_PANEL_ROUGHNESS
	mat.metallic = 0.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	# Panels are 0..1-UV one-shot images, never tiled. Repeat would wrap-bleed the
	# opposite texture edge at u=1.0 under anisotropic filtering — full-height stone
	# slivers at the free end of (mirrored) crumble walls.
	mat.texture_repeat = false
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var normal_tex: Texture2D = _ruins_library.get_texture(_prop_theme + "normal")
	if normal_tex != null:
		mat.normal_enabled = true
		mat.normal_texture = normal_tex
		mat.normal_scale = RUIN_NORMAL_STRENGTH
	if panel != "solid_a" and panel != "solid_b":
		# Everything else has knocked-out stones (RGBA): top damage, doorway, crumble,
		# window — exactly the reference renderer's use_alpha rule.
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		mat.alpha_scissor_threshold = RUIN_ALPHA_SCISSOR_THRESHOLD
	# Map the quad's 0..1 U onto [u_offset, u_offset + u_width], mirrored when the
	# crumble must step the other way (u' = (u_offset + u_width) - u * u_width).
	var u_scale := (-u_width) if mirrored else u_width
	var u_off := (u_offset + u_width) if mirrored else u_offset
	mat.uv1_scale = Vector3(u_scale, 1.0, 1.0)
	mat.uv1_offset = Vector3(u_off, 0.0, 0.0)
	# The batched wall bakes this UV transform into its faces and draws them with the panel's
	# untransformed base material, shared by every slice of the panel (RuinShellBatch).
	var base_key := "%s|base" % themed
	if not _ruin_panel_materials.has(base_key):
		var base: StandardMaterial3D = mat.duplicate()
		base.uv1_scale = Vector3.ONE
		base.uv1_offset = Vector3.ZERO
		_ruin_panel_materials[base_key] = base
	mat.set_meta(RuinShellBatch.BASE_META, _ruin_panel_materials[base_key])
	_ruin_panel_materials[key] = mat
	return mat


## Clear all wall instances
func _clear_wall_instances() -> void:
	for instance in _wall_instances:
		if is_instance_valid(instance):
			instance.queue_free()
	_wall_instances.clear()


# ==============================================================================
# PLACED OBJECTS: TREES + CONTAINERS (S9)
# ==============================================================================

## Update placed object instances (trees and containers)
## @param objects: Array of Dictionaries {object_key, cell, offset, object_type}
## @param t_size: Table size in feet
## @param rotation: Grid rotation in degrees
func update_placed_objects(objects: Array, t_size: Vector2, rot_deg: float) -> void:
	_rebuild_serial += 1
	var my_serial := _rebuild_serial
	_blocker_edges.clear()
	_blocker_obbs.clear()
	_sight_dirty = true
	_clear_placed_objects()

	# Remember the layout so a finishing panel download can upgrade fallback trees in
	# place; start the one-time fetch as soon as a map actually shows trees.
	_last_objects = objects
	_last_stone_blockers = _stone_blockers()
	_last_obj_table_size = t_size
	_last_obj_rotation = rot_deg
	var use_tree_panels := _tree_panels_ready() or _tree_models_ready()
	var use_container_panels := _container_panels_ready()
	var use_hazard_panels := _hazard_panels_ready()
	# Biomes with a 3D dangerous-terrain prop (volcanic lava crater / alien-jungle carnivore
	# plant) render their own GLB instead of mines and show NO warning signs, so they fetch
	# the model GLB (+ the lava texture for volcanic) rather than the mine/sign panel set.
	var hazard_model := TerrainGroupBase.hazard_model_for(_prop_theme, _table_setting())   # a fantasy table: no mines, no signs
	_crater_positions.clear()
	for obj in objects:
		var obj_type: String = obj.get("object_type", "tree")
		if obj_type == "tree" and not (_tree_panels_ready() and _tree_models_ready()):
			_request_tree_panels()
		elif obj_type == "container" and not use_container_panels and not _last_stone_blockers:
			_request_container_panels()
		elif obj_type == "mine" and hazard_model != "":
			if not _hazard_model_ready(hazard_model):
				_request_hazard_model(hazard_model)
			# Volcanic also fetches the flat lava texture as a fallback while the GLB loads.
			if _prop_theme == "volcanic_" and not _lava_panel_ready():
				_request_lava_panel()
		elif (obj_type == "mine" or obj_type == "warning_sign") and not use_hazard_panels \
				and hazard_model == "":
			_request_hazard_panels()

	# The requests above can re-enter this function (cached panels/models make the library's awaits finish
	# synchronously): that nested call already built the current objects, so building again here would
	# stack a second, live copy of every object on top of it.
	if _rebuild_serial != my_serial:
		print("overlay rebuild superseded by nested rebuild (%d objects)" % objects.size())
		return

	if objects.is_empty():
		return

	var cell_size_meters := GRID_SIZE_INCHES * INCHES_TO_METERS

	# Compute grid dimensions
	var width_inches := t_size.x * 12.0
	var height_inches := t_size.y * 12.0
	var diagonal := sqrt(width_inches * width_inches + height_inches * height_inches)
	var grid_size := int(ceil(diagonal / GRID_SIZE_INCHES))
	if grid_size % 2 != 0:
		grid_size += 1
	var grid_dims := Vector2i(grid_size, grid_size)

	var rotation_rad := deg_to_rad(rot_deg)

	for obj in objects:
		var cell: Vector2i = obj.get("cell", Vector2i.ZERO)
		var offset: Vector2 = obj.get("offset", Vector2(0.5, 0.5))
		var object_type: String = obj.get("object_type", "tree")

		# Calculate world position
		var local_x := (cell.x - grid_dims.x / 2.0 + offset.x) * cell_size_meters
		var local_z := (cell.y - grid_dims.y / 2.0 + offset.y) * cell_size_meters

		# Apply grid rotation
		var rotated_x := local_x * cos(rotation_rad) - local_z * sin(rotation_rad)
		var rotated_z := local_x * sin(rotation_rad) + local_z * cos(rotation_rad)

		# Skip objects outside table boundaries
		if not _is_position_within_table(rotated_x, rotated_z, t_size):
			continue

		# Build the prop for this object type (trees, containers and minefield props
		# upgrade to their textured versions once cached; the rest stays procedural).
		# Textured props set their own deterministic facing.
		var model: Node3D
		var handles_own_facing := false
		if object_type == "tree" and use_tree_panels:
			model = _create_textured_tree(obj)
			handles_own_facing = true
		elif object_type == "container" and _last_stone_blockers:
			model = _create_stone_blocker()
		elif object_type == "container" and use_container_panels:
			model = _create_textured_container(obj)
		elif object_type == "mine" and hazard_model != "":
			# Biomes with a 3D hazard prop (volcanic lava crater / jungle carnivore plant):
			# thin the dense mine layout to a non-overlapping few (~3-5 per field); skip
			# slots that would overlap an already-placed one.
			if _crater_spot_free(rotated_x, rotated_z):
				_crater_positions.append(Vector2(rotated_x, rotated_z))
				if hazard_model == LAVA_CRATER_MODEL:
					model = _create_lava_pool(obj)
				elif hazard_model == CARNIVORE_MODEL:
					model = _create_carnivore_plant(obj)
				else:
					model = _create_fantasy_hazard(obj, hazard_model)
				handles_own_facing = true
			# else: model stays null -> this overlapping mine slot is skipped
		elif object_type == "warning_sign" and hazard_model != "":
			# No warning signs in biomes with a self-evident 3D hazard prop.
			model = null
		elif object_type == "mine" and use_hazard_panels:
			model = _create_textured_mine(obj)
			handles_own_facing = true
		elif object_type == "warning_sign" and use_hazard_panels:
			model = _create_textured_warning_sign(obj)
			handles_own_facing = true
		else:
			model = _get_object_model(object_type)
		if not model:
			continue

		model.position.x = rotated_x
		model.position.z = rotated_z
		if object_type == "container":
			# Blockers align to the grid + the piece's own rotation so the 6x3 box
			# fits its (possibly rotated) footprint.
			var angle_deg: float = obj.get("angle_deg", 0.0)
			model.rotation.y = -rotation_rad + deg_to_rad(angle_deg)
			# ONE geometry truth (maintainer 2026-07-22, container wave): record the box's exact
			# OBB edges so planner (walls), LOS and sight fan all test the SAME 6x3 rectangle
			# instead of quantised 3" cells. Same transform as the visual above.
			var yaw: float = model.rotation.y
			var dx := Vector2(cos(yaw), -sin(yaw)) * (CONTAINER_LENGTH_INCHES * INCHES_TO_METERS * 0.5)
			var dz := Vector2(sin(yaw), cos(yaw)) * (CONTAINER_DEPTH_INCHES * INCHES_TO_METERS * 0.5)
			var cc := Vector2(rotated_x, rotated_z)
			var corners := [cc + dx + dz, cc + dx - dz, cc - dx - dz, cc - dx + dz]
			for ci in range(4):
				_blocker_edges.append([corners[ci], corners[(ci + 1) % 4]])
			_blocker_obbs.append({"c": cc, "yaw": yaw,
				"he": Vector2(CONTAINER_LENGTH_INCHES * INCHES_TO_METERS * 0.5,
					CONTAINER_DEPTH_INCHES * INCHES_TO_METERS * 0.5)})
		elif not handles_own_facing:
			model.rotation.y = randf() * TAU
		add_child(model)
		_object_instances.append(model)
		if object_type == "tree":
			_tree_clearance.track(model)
	objects_rebuilt.emit()


## Build a procedural holographic prop for a placed object type.
## "tree"/"mine"/"puddle" are decorative (no collision); "container" blocks like a wall.
func _get_object_model(object_type: String) -> Node3D:
	match object_type:
		"container":
			return _create_procedural_container()
		"tree":
			return _create_procedural_tree()
		"mine":
			return _create_procedural_mine()
		"warning_sign":
			return _create_procedural_sign()
		"puddle":
			return _create_procedural_puddle()
	return null


## Blocker / container: a solid 6x3 box that blocks movement (Impassable + Blocking).
func _create_procedural_container() -> StaticBody3D:
	var length := CONTAINER_LENGTH_INCHES * INCHES_TO_METERS
	var depth := CONTAINER_DEPTH_INCHES * INCHES_TO_METERS
	var height := CONTAINER_HEIGHT_INCHES * INCHES_TO_METERS

	var body := StaticBody3D.new()
	body.add_to_group("terrain")
	body.add_to_group("terrain_piece")

	var mesh_instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(length, height, depth)
	mesh_instance.mesh = box
	mesh_instance.material_override = TerrainHologram.make_material()
	mesh_instance.position.y = height / 2.0 - Z_FIGHT_OFFSET
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mesh_instance)

	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box.size
	collision.shape = shape
	collision.position.y = height / 2.0 - Z_FIGHT_OFFSET
	body.add_child(collision)

	return body


## Forest tree: trunk + conical crown. Decorative only — forests stay passable.
func _create_procedural_tree() -> Node3D:
	var root := Node3D.new()
	var trunk_height := TREE_TRUNK_HEIGHT_INCHES * INCHES_TO_METERS
	var crown_height := TREE_CROWN_HEIGHT_INCHES * INCHES_TO_METERS

	var trunk := MeshInstance3D.new()
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = TREE_TRUNK_RADIUS_INCHES * INCHES_TO_METERS
	trunk_mesh.bottom_radius = TREE_TRUNK_RADIUS_INCHES * INCHES_TO_METERS
	trunk_mesh.height = trunk_height
	trunk.mesh = trunk_mesh
	trunk.material_override = TerrainHologram.make_material()
	trunk.position.y = trunk_height / 2.0 - Z_FIGHT_OFFSET
	trunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(trunk)

	var crown := MeshInstance3D.new()
	var crown_mesh := CylinderMesh.new()
	crown_mesh.top_radius = 0.0
	crown_mesh.bottom_radius = TREE_CROWN_RADIUS_INCHES * INCHES_TO_METERS
	crown_mesh.height = crown_height
	crown.mesh = crown_mesh
	crown.material_override = TerrainHologram.make_material()
	crown.position.y = trunk_height + crown_height / 2.0 - Z_FIGHT_OFFSET
	crown.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(crown)

	return root


# ==============================================================================
# TEXTURED TREES (deciduous billboard panels, delivered from R2)
# ==============================================================================

## True once the full tree panel set is cached locally (sync; no network access).
func _tree_panels_ready() -> bool:
	return _trees_library != null and _trees_library.all_panels_cached(_prop_theme)


## True once the textured tree GLBs are cached locally (sync; no network access) — and, when their parse is
## deferred, parsed too.
func _tree_models_ready() -> bool:
	return _trees_library != null and _trees_library.all_models_cached(_prop_theme) \
			and (not defer_tree_model_parse or _trees_library.models_prepared(_prop_theme))


## Start the one-time async panel download. On success the last object layout is
## rebuilt, upgrading the procedural fallback trees in place; on failure the flag
## resets so the next layout update retries.
func _request_tree_panels() -> void:
	if _tree_fetch_started or _trees_library == null:
		return
	_tree_fetch_started = true
	_fetch_tree_panels()


## Progressive enhancement: the small billboard panels land first (trees pop in as
## cutouts), then the textured GLBs upgrade them to volumetric models in place.
func _fetch_tree_panels() -> void:
	# A deferred parse starts here with the panels already cached, synchronously inside the
	# update_placed_objects() that requested it: no rebuild there (it would build every object twice).
	var panels_were_ready := defer_tree_model_parse and _tree_panels_ready()
	var panels_ok: bool = await _trees_library.ensure_all_panels(_prop_theme)
	if panels_ok and not panels_were_ready and not _last_objects.is_empty():
		update_placed_objects(_last_objects, _last_obj_table_size, _last_obj_rotation)
	var models_ok: bool = await _trees_library.ensure_all_models(_prop_theme)
	if models_ok and defer_tree_model_parse:
		models_ok = await _trees_library.prepare_models(_prop_theme)
	if models_ok and not _last_objects.is_empty():
		update_placed_objects(_last_objects, _last_obj_table_size, _last_obj_rotation)
	if not panels_ok and not models_ok:
		_tree_fetch_started = false  # offline — retry on the next layout update


## A deciduous tree, volumetric when available: the textured TRELLIS GLB of the variant
## (a real 3D model, like a model-railroad tree), else two crossed alpha-scissor quads
## plus a bird's-eye crown cap, else the procedural fallback. Variant, size (75-125%)
## and facing are seeded from the object's stable cell+offset identity so every client
## and rebuild shows the same tree. Decorative only — forests stay passable.
func _create_textured_tree(obj: Dictionary) -> Node3D:
	var rng := RandomNumberGenerator.new()
	rng.seed = _placed_object_seed(obj)
	var variants: Array[String] = TreesLibrary.TREE_VARIANTS
	var panel: String = _prop_theme + variants[rng.randi() % variants.size()]
	var tree_scale := rng.randf_range(TREE_SCALE_MIN, TREE_SCALE_MAX)
	var height := TREE_HEIGHT_INCHES * INCHES_TO_METERS * tree_scale
	var facing := rng.randf() * TAU

	# Volumetric tree: instance the variant's GLB, scaled so the model stands on the
	# table at the same height the billboard would have.
	var scene: PackedScene = _trees_library.get_prepared_model_scene(panel) if defer_tree_model_parse \
			else _trees_library.get_model_scene(panel)
	if scene != null:
		var model := scene.instantiate() as Node3D
		if model != null:
			var aabb := _model_space_aabb(model)
			# Reject degenerate flat "relief" reconstructions (TRELLIS occasionally
			# fails to infer depth) — the billboard tier looks far better than a slab.
			var depth_ok := aabb.size.y > 0.001 \
					and minf(aabb.size.x, aabb.size.z) / aabb.size.y >= TREE_MODEL_MIN_DEPTH_RATIO
			if depth_ok:
				var fit := height / aabb.size.y
				model.scale = Vector3(fit, fit, fit)
				model.position.y = -aabb.position.y * fit
				var model_root := Node3D.new()
				model_root.add_child(model)
				model_root.rotation.y = facing
				return model_root
			model.free()

	var tex: Texture2D = _trees_library.get_texture(panel)
	if tex == null:
		return _create_procedural_tree()  # mid-download / decode-failure safety net

	var width := height * float(tex.get_width()) / float(tex.get_height())

	var root := Node3D.new()
	var side_mat := _tree_panel_material(panel)
	for i in 2:
		var quad_instance := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(width, height)
		quad_instance.mesh = quad
		quad_instance.material_override = side_mat
		quad_instance.position.y = height / 2.0
		quad_instance.rotation.y = i * PI / 2.0
		quad_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		root.add_child(quad_instance)

	var top_tex: Texture2D = _trees_library.get_texture(panel + "_top")
	if top_tex != null:
		var cap_instance := MeshInstance3D.new()
		var cap := QuadMesh.new()
		cap.size = Vector2(width, width * float(top_tex.get_height()) / float(top_tex.get_width()))
		cap_instance.mesh = cap
		cap_instance.material_override = _tree_panel_material(panel + "_top")
		cap_instance.position.y = height * TREE_CROWN_CAP_FRAC
		cap_instance.rotation.x = -PI / 2.0
		cap_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		root.add_child(cap_instance)

	root.rotation.y = facing
	return root


## Combined local-space AABB of all meshes under `node` (transforms accumulated), used
## to scale a runtime GLB tree to its target height and stand it on the table.
static func _model_space_aabb(node: Node3D) -> AABB:
	return _merge_mesh_aabbs(node, Transform3D.IDENTITY, AABB(), true)[1]


## Uniformly scale a runtime GLB so its widest horizontal extent fits `target_diameter_m`,
## and drop it so its base sits on the table (y = 0). For wide-and-flat props like the
## lava crater (scaled by footprint, not height, unlike the trees).
func _fit_to_footprint(node: Node3D, target_diameter_m: float) -> void:
	var aabb := _model_space_aabb(node)
	var widest := maxf(aabb.size.x, aabb.size.z)
	if widest < 0.0001:
		return
	var fit := target_diameter_m / widest
	node.scale = Vector3(fit, fit, fit)
	node.position.y = -aabb.position.y * fit


static func _merge_mesh_aabbs(node: Node, xform: Transform3D, acc: AABB, first: bool) -> Array:
	var node_xform := xform
	if node is Node3D:
		node_xform = xform * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var mesh_aabb: AABB = node_xform * (node as MeshInstance3D).mesh.get_aabb()
		acc = mesh_aabb if first else acc.merge(mesh_aabb)
		first = false
	for child: Node in node.get_children():
		var result := _merge_mesh_aabbs(child, node_xform, acc, first)
		first = result[0]
		acc = result[1]
	return [first, acc]


## Lit cutout material for a tree panel, cached per panel (0..1 UVs, never tiled).
func _tree_panel_material(panel: String) -> Material:
	if _tree_panel_materials.has(panel):
		return _tree_panel_materials[panel]
	var tex: Texture2D = _trees_library.get_texture(panel)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.roughness = 0.95
	mat.metallic = 0.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.texture_repeat = false
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.alpha_scissor_threshold = RUIN_ALPHA_SCISSOR_THRESHOLD
	_tree_panel_materials[panel] = mat
	return mat


## Stable per-object seed from the synced placed-object data (cell + sub-cell offset),
## so visual draws (tree variant/size, container colourway) are identical on every
## client (never a global RNG).
func _placed_object_seed(obj: Dictionary) -> int:
	var cell: Vector2i = obj.get("cell", Vector2i.ZERO)
	var offset: Vector2 = obj.get("offset", Vector2(0.5, 0.5))
	return cell.x * _RUIN_SEED_PRIME_X ^ cell.y * _RUIN_SEED_PRIME_Y \
			^ int(offset.x * 4096.0) * _RUIN_SEED_PRIME_SIDE ^ int(offset.y * 4096.0)


# ==============================================================================
# TEXTURED CONTAINERS (shipping-container faces, delivered from R2)
# ==============================================================================

## True once the container face set is cached locally (sync; no network access).
func _container_panels_ready() -> bool:
	return _containers_library != null and _containers_library.all_panels_cached(_container_theme)


## Start the one-time async panel download; the last object layout rebuilds on success.
func _request_container_panels() -> void:
	if _container_fetch_started or _containers_library == null:
		return
	_container_fetch_started = true
	_fetch_container_panels()


func _fetch_container_panels() -> void:
	var ok: bool = await _containers_library.ensure_all_panels(_container_theme)
	if not ok:
		_container_fetch_started = false
		return
	if not _last_objects.is_empty():
		update_placed_objects(_last_objects, _last_obj_table_size, _last_obj_rotation)


## A save or full peer sync draws the layout before restoring the system and armies.
func refresh_blocker_look() -> void:
	if not _blocker_obbs.is_empty() and _last_stone_blockers != _stone_blockers():
		update_placed_objects(_last_objects, _last_obj_table_size, _last_obj_rotation)


## Fantasy grid blockers use the biome's stonework. The type and rule box stay the container's.
func _stone_blockers() -> bool:
	return not GameSystem.offers("container_look", "container_red", _table_system())


func _table_system() -> String:
	var main := get_node_or_null("/root/Main") if is_inside_tree() else null
	return str(main.call("_table_system")) if main != null and main.has_method("_table_system") else ""


## "grimdark" / "fantasy" of the table's game system, "" when no Main answers (tests, tools).
func _table_setting() -> String:
	var system := _table_system()
	return GameSystem.setting(system) if not system.is_empty() else ""


## A fantasy hazard prop (thorn field / sinkhole / stone circle): the GLB fit to its footprint once
## cached, else TerrainGroupBase's low procedural patch - never a mine. Facing seeded from the object's identity.
func _create_fantasy_hazard(obj: Dictionary, model_name: String) -> Node3D:
	var root := Node3D.new()
	var scene: PackedScene = _hazards_library.get_model_scene(model_name) if _hazard_model_ready(model_name) else null
	if scene != null:
		var prop := scene.instantiate() as Node3D
		_fit_to_footprint(prop, float(TerrainGroupBase.HAZARD_MODEL_DIAMETER_INCHES.get(model_name, 2.2)) * INCHES_TO_METERS)
		root.add_child(prop)
	else:
		root.add_child(TerrainGroupBase.fantasy_fallback())
	var rng := RandomNumberGenerator.new()
	rng.seed = _placed_object_seed(obj)
	root.rotation.y = rng.randf() * TAU
	return root


## Each instance shares the biome mesh. Its foot sits on the same plane as the box.
func _create_stone_blocker() -> StaticBody3D:
	var length := CONTAINER_LENGTH_INCHES * INCHES_TO_METERS
	var depth := CONTAINER_DEPTH_INCHES * INCHES_TO_METERS
	var height := CONTAINER_HEIGHT_INCHES * INCHES_TO_METERS
	var body := StaticBody3D.new()
	body.add_to_group("terrain")
	body.add_to_group("terrain_piece")
	var visual := MeshInstance3D.new()
	visual.mesh = _stone_blocker.mesh_for(_prop_theme, _ruins_library)
	visual.position.y = -Z_FIGHT_OFFSET
	body.add_child(visual)
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(length, height, depth)
	collision.shape = shape
	collision.position.y = height / 2.0 - Z_FIGHT_OFFSET
	body.add_child(collision)
	return body


## A blocker as a textured shipping container: a 6x3x2.5" box built from quads wearing
## the corrugated side / cargo-door end / roof faces, in a colourway seeded from the
## object's stable identity. Collision stays the full Impassable box.
func _create_textured_container(obj: Dictionary) -> StaticBody3D:
	var length := CONTAINER_LENGTH_INCHES * INCHES_TO_METERS
	var depth := CONTAINER_DEPTH_INCHES * INCHES_TO_METERS
	var height := CONTAINER_HEIGHT_INCHES * INCHES_TO_METERS

	var rng := RandomNumberGenerator.new()
	rng.seed = _placed_object_seed(obj)
	var colourways: Array[String] = ContainersLibrary.COLOURWAYS
	var colourway: String = _container_theme + colourways[rng.randi() % colourways.size()]
	var side_mat := _container_panel_material(colourway + "_side")
	var end_mat := _container_panel_material(colourway + "_end")
	var top_mat := _container_panel_material(colourway + "_top")
	if side_mat == null or end_mat == null or top_mat == null:
		return _create_procedural_container()  # mid-download safety net

	var body := StaticBody3D.new()
	body.add_to_group("terrain")
	body.add_to_group("terrain_piece")

	# Each face is rotated so its normal points OUTWARD: container materials keep
	# backface culling (correct sun shading), unlike the cull-disabled wall shells.
	var y_mid := height / 2.0 - Z_FIGHT_OFFSET
	_add_shell_quad(body, Vector2(length, height), Vector3(0, y_mid, depth / 2.0), Vector3.ZERO, side_mat)
	_add_shell_quad(body, Vector2(length, height), Vector3(0, y_mid, -depth / 2.0), Vector3(0, PI, 0), side_mat)
	_add_shell_quad(body, Vector2(depth, height), Vector3(length / 2.0, y_mid, 0), Vector3(0, PI / 2.0, 0), end_mat)
	_add_shell_quad(body, Vector2(depth, height), Vector3(-length / 2.0, y_mid, 0), Vector3(0, -PI / 2.0, 0), end_mat)
	_add_shell_quad(body, Vector2(length, depth), Vector3(0, height - Z_FIGHT_OFFSET, 0), Vector3(-PI / 2.0, 0, 0), top_mat)

	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(length, height, depth)
	collision.shape = shape
	collision.position.y = y_mid
	body.add_child(collision)

	return body


## Lit material for a container face, cached per panel (full-bleed RGB, never tiled).
## Returns null while the panel is not cached/decodable so the caller keeps a fallback.
func _container_panel_material(panel: String) -> Material:
	if _container_panel_materials.has(panel):
		return _container_panel_materials[panel]
	var tex: Texture2D = _containers_library.get_texture(panel)
	if tex == null:
		return null
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.roughness = 0.85
	mat.metallic = 0.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.texture_repeat = false
	_container_panel_materials[panel] = mat
	return mat


# ==============================================================================
# TEXTURED MINEFIELD (anti-tank mines + warning signs, delivered from R2)
# ==============================================================================

## True once the minefield texture set is cached locally (sync; no network access).
func _hazard_panels_ready() -> bool:
	return _hazards_library != null and _hazards_library.all_panels_cached()


## Start the one-time async panel download; the last object layout rebuilds on success.
func _request_hazard_panels() -> void:
	if _hazard_fetch_started or _hazards_library == null:
		return
	_hazard_fetch_started = true
	_fetch_hazard_panels()


func _fetch_hazard_panels() -> void:
	var ok: bool = await _hazards_library.ensure_all_panels()
	if not ok:
		_hazard_fetch_started = false
		return
	if not _last_objects.is_empty():
		update_placed_objects(_last_objects, _last_obj_table_size, _last_obj_rotation)


## True once the volcanic lava-pool texture is cached (sync; no network access). Kept off
## RUNTIME_PANELS so it never gates the grassland mine/sign set.
func _lava_panel_ready() -> bool:
	return _hazards_library != null \
			and not _hazards_library.get_cached_path(LAVA_PANEL).is_empty()


## Start the one-time async lava-texture download; the layout rebuilds (textured) on success.
func _request_lava_panel() -> void:
	if _lava_fetch_started or _hazards_library == null:
		return
	_lava_fetch_started = true
	_fetch_lava_panel()


func _fetch_lava_panel() -> void:
	var ok: bool = await _hazards_library.ensure_panel(LAVA_PANEL)
	if not ok:
		_lava_fetch_started = false
		return
	if not _last_objects.is_empty():
		update_placed_objects(_last_objects, _last_obj_table_size, _last_obj_rotation)


## True once the 3D lava-crater GLB is cached (sync; no network access).
func _hazard_model_ready(model_name: String) -> bool:
	return _hazards_library != null \
			and not _hazards_library.get_cached_model_path(model_name).is_empty()


## Start the one-time async hazard-GLB download (per model name); rebuilds the layout on
## success so the prop upgrades to 3D in place.
func _request_hazard_model(model_name: String) -> void:
	if _hazard_model_fetch_started.get(model_name, false) or _hazards_library == null:
		return
	_hazard_model_fetch_started[model_name] = true
	_fetch_hazard_model(model_name)


func _fetch_hazard_model(model_name: String) -> void:
	var ok: bool = await _hazards_library.ensure_model(model_name)
	if not ok:
		_hazard_model_fetch_started[model_name] = false
		return
	if not _last_objects.is_empty():
		update_placed_objects(_last_objects, _last_obj_table_size, _last_obj_rotation)


## An anti-tank mine: a flat olive-drab disc with the pressure-plate texture laid on
## top (keyed alpha), facing seeded from the object's identity. Decorative only —
## dangerous terrain stays passable (OPR: Dangerous, not Impassable).
func _create_textured_mine(obj: Dictionary) -> Node3D:
	var top_tex: Texture2D = _hazards_library.get_texture("mine_top")
	if top_tex == null:
		return _create_procedural_mine()  # mid-download safety net
	var radius := MINE_DISC_RADIUS_INCHES * INCHES_TO_METERS
	var height := MINE_DISC_HEIGHT_INCHES * INCHES_TO_METERS

	var rng := RandomNumberGenerator.new()
	rng.seed = _placed_object_seed(obj)

	var root := Node3D.new()
	var disc := MeshInstance3D.new()
	var disc_mesh := CylinderMesh.new()
	disc_mesh.top_radius = radius
	disc_mesh.bottom_radius = radius
	disc_mesh.height = height
	disc.mesh = disc_mesh
	disc.material_override = _hazard_flat_material("mine_body", MINE_BODY_COLOR)
	disc.position.y = height / 2.0
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	root.add_child(disc)

	var top := MeshInstance3D.new()
	var top_quad := QuadMesh.new()
	top_quad.size = Vector2(radius * 2.0, radius * 2.0)
	top.mesh = top_quad
	top.material_override = _hazard_texture_material("mine_top", true)
	top.position.y = height + PROP_SURFACE_LIFT
	top.rotation.x = -PI / 2.0
	root.add_child(top)

	root.rotation.y = rng.randf() * TAU
	return root


## A minefield warning sign: weathered plate on a steel post, readable from both sides
## (two back-to-back quads), facing seeded from the object's identity. Decorative.
func _create_textured_warning_sign(obj: Dictionary) -> Node3D:
	var sign_tex: Texture2D = _hazards_library.get_texture("warning_sign")
	if sign_tex == null:
		return _create_procedural_sign()  # mid-download safety net
	var post_height := SIGN_POST_HEIGHT_INCHES * INCHES_TO_METERS
	var post_radius := SIGN_POST_RADIUS_INCHES * INCHES_TO_METERS
	var sign_w := SIGN_WIDTH_INCHES * INCHES_TO_METERS
	var sign_h := sign_w * float(sign_tex.get_height()) / float(sign_tex.get_width())

	var rng := RandomNumberGenerator.new()
	rng.seed = _placed_object_seed(obj)

	var root := Node3D.new()
	var post := MeshInstance3D.new()
	var post_mesh := CylinderMesh.new()
	post_mesh.top_radius = post_radius
	post_mesh.bottom_radius = post_radius
	post_mesh.height = post_height
	post.mesh = post_mesh
	post.material_override = _hazard_flat_material("sign_post", SIGN_POST_COLOR)
	post.position.y = post_height / 2.0
	post.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	root.add_child(post)

	var plate_y := post_height - sign_h / 2.0
	var plate_mat := _hazard_texture_material("warning_sign", false)
	for i in 2:
		var plate := MeshInstance3D.new()
		var plate_quad := QuadMesh.new()
		plate_quad.size = Vector2(sign_w, sign_h)
		plate.mesh = plate_quad
		plate.material_override = plate_mat
		plate.position = Vector3(0, plate_y, (post_radius + PROP_SURFACE_LIFT) * (1 if i == 0 else -1))
		plate.rotation.y = i * PI
		plate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		root.add_child(plate)

	root.rotation.y = rng.randf() * TAU
	return root


## Lit cutout/full-bleed material for a hazard texture, cached per panel.
func _hazard_texture_material(panel: String, alpha_cutout: bool) -> Material:
	if _hazard_materials.has(panel):
		return _hazard_materials[panel]
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _hazards_library.get_texture(panel)
	mat.roughness = 0.8
	mat.metallic = 0.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.texture_repeat = false
	if alpha_cutout:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		mat.alpha_scissor_threshold = RUIN_ALPHA_SCISSOR_THRESHOLD
	_hazard_materials[panel] = mat
	return mat


## Plain coloured material for hazard prop bodies (mine side, sign post), cached.
func _hazard_flat_material(key: String, color: Color) -> Material:
	if _hazard_materials.has(key):
		return _hazard_materials[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.85
	mat.metallic = 0.0
	_hazard_materials[key] = mat
	return mat


## Lava-pool surface material (cached): the round lava texture as albedo + emission map,
## alpha-scissored to the round shape, so the molten cracks glow. Two-sided so the flat
## quad reads from any camera angle.
func _lava_texture_material() -> Material:
	if _hazard_materials.has(LAVA_PANEL):
		return _hazard_materials[LAVA_PANEL]
	var tex := _hazards_library.get_texture(LAVA_PANEL)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.alpha_scissor_threshold = RUIN_ALPHA_SCISSOR_THRESHOLD
	mat.emission_enabled = true
	mat.emission_texture = tex
	mat.emission = Color.WHITE
	mat.emission_energy_multiplier = LAVA_TEXTURE_EMISSION_ENERGY
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.texture_repeat = false
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_hazard_materials[LAVA_PANEL] = mat
	return mat


## Dangerous mine: a small tapered dome. Decorative — dangerous terrain is passable.
func _create_procedural_mine() -> Node3D:
	var root := Node3D.new()
	var dome_height := MINE_HEIGHT_INCHES * INCHES_TO_METERS

	var dome := MeshInstance3D.new()
	var dome_mesh := CylinderMesh.new()
	dome_mesh.top_radius = MINE_TOP_RADIUS_INCHES * INCHES_TO_METERS
	dome_mesh.bottom_radius = MINE_BOTTOM_RADIUS_INCHES * INCHES_TO_METERS
	dome_mesh.height = dome_height
	dome.mesh = dome_mesh
	dome.material_override = TerrainHologram.make_material()
	dome.position.y = dome_height / 2.0 - Z_FIGHT_OFFSET
	dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(dome)

	return root


## True if a crater centred at (x, z) world metres is at least CRATER_MIN_SPACING from
## every crater already kept this layout — thins the dense mine layout to non-overlapping
## lava craters (≈3-5 per dangerous field) in the volcanic biome.
func _crater_spot_free(x: float, z: float) -> bool:
	var min_d := CRATER_MIN_SPACING_INCHES * INCHES_TO_METERS
	var p := Vector2(x, z)
	for c in _crater_positions:
		if p.distance_to(c) < min_d:
			return false
	return true


## Glowing lava prop: the DANGEROUS-terrain prop in the volcanic biome (replaces the mine
## disc). Best: a TRELLIS 3D crater GLB + a targeted OmniLight for the molten glow. Until
## that GLB is cached it falls back to a flat alpha-keyed lava-texture quad, then to a
## procedural dark-crust + molten-core disc. Orientation seeded from the object's identity so
## every client + reload matches. Decorative: dangerous terrain stays passable.
func _create_lava_pool(obj: Dictionary) -> Node3D:
	var rng := RandomNumberGenerator.new()
	rng.seed = _placed_object_seed(obj)

	var radius := LAVA_POOL_RADIUS_INCHES * INCHES_TO_METERS
	var height := LAVA_POOL_HEIGHT_INCHES * INCHES_TO_METERS

	var root := Node3D.new()

	if _hazard_model_ready(LAVA_CRATER_MODEL):
		# Best: the volumetric 3D crater GLB, scaled to its footprint and sitting on the
		# table, with a targeted molten glow light. Kept craters are few (non-overlapping),
		# so lighting every one keeps each dangerous field lit without flooding the scene.
		var scene: PackedScene = _hazards_library.get_model_scene(LAVA_CRATER_MODEL)
		if scene != null:
			var crater := scene.instantiate() as Node3D
			_fit_to_footprint(crater, LAVA_CRATER_DIAMETER_INCHES * INCHES_TO_METERS)
			root.add_child(crater)
			var light := OmniLight3D.new()
			light.light_color = LAVA_LIGHT_COLOR
			light.light_energy = LAVA_LIGHT_ENERGY
			light.omni_range = LAVA_LIGHT_RANGE_M
			light.shadow_enabled = false
			light.position.y = LAVA_LIGHT_HEIGHT_M
			root.add_child(light)
			root.rotation.y = rng.randf() * TAU
			return root

	if _lava_panel_ready():
		# Textured pool: a flat quad wearing the lava texture as albedo + emission map
		# (alpha-keyed to the round shape), so the molten cracks glow.
		var quad := MeshInstance3D.new()
		var quad_mesh := QuadMesh.new()
		quad_mesh.size = Vector2(radius * 2.0, radius * 2.0)
		quad.mesh = quad_mesh
		quad.material_override = _lava_texture_material()
		quad.rotation.x = -PI / 2.0  # lay the +Z-facing quad flat, facing up
		quad.position.y = height + PROP_SURFACE_LIFT
		quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(quad)
	else:
		# Procedural fallback (until the texture is cached): dark cooled-crust rim disc...
		var crust := MeshInstance3D.new()
		var crust_mesh := CylinderMesh.new()
		crust_mesh.top_radius = radius
		crust_mesh.bottom_radius = radius
		crust_mesh.height = height
		crust_mesh.radial_segments = LAVA_POOL_SIDES
		crust.mesh = crust_mesh
		var crust_mat := StandardMaterial3D.new()
		crust_mat.albedo_color = LAVA_CRUST_COLOR
		crust_mat.roughness = 0.95
		crust.material_override = crust_mat
		crust.position.y = height / 2.0 - Z_FIGHT_OFFSET
		crust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(crust)

		# ...and a brighter emissive molten core sitting just proud of the crust.
		var core := MeshInstance3D.new()
		var core_mesh := CylinderMesh.new()
		core_mesh.top_radius = radius * LAVA_CORE_FRAC
		core_mesh.bottom_radius = radius * LAVA_CORE_FRAC
		core_mesh.height = height
		core_mesh.radial_segments = LAVA_POOL_SIDES
		core.mesh = core_mesh
		var core_mat := StandardMaterial3D.new()
		core_mat.albedo_color = LAVA_EMISSION_COLOR
		core_mat.emission_enabled = true
		core_mat.emission = LAVA_EMISSION_COLOR
		core_mat.emission_energy_multiplier = LAVA_EMISSION_ENERGY
		core.material_override = core_mat
		core.position.y = height + PROP_SURFACE_LIFT
		core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(core)

	root.rotation.y = rng.randf() * TAU  # vary the irregular rim per pool
	return root


## Carnivorous-plant clump: the DANGEROUS-terrain prop in the alien_jungle biome (replaces
## the mine disc). Just the TRELLIS 3D GLB scaled to its footprint — NO glow light (the
## bioluminescence is baked into the model's texture). Returns null until the GLB is cached
## (the field fills in once it downloads). Orientation seeded from the object's identity.
func _create_carnivore_plant(obj: Dictionary) -> Node3D:
	if not _hazard_model_ready(CARNIVORE_MODEL):
		return null
	var scene: PackedScene = _hazards_library.get_model_scene(CARNIVORE_MODEL)
	if scene == null:
		return null
	var rng := RandomNumberGenerator.new()
	rng.seed = _placed_object_seed(obj)
	var root := Node3D.new()
	var plant := scene.instantiate() as Node3D
	_fit_to_footprint(plant, CARNIVORE_DIAMETER_INCHES * INCHES_TO_METERS)
	root.add_child(plant)
	root.rotation.y = rng.randf() * TAU
	return root


## Warning sign fallback: holographic post + plate. Decorative.
func _create_procedural_sign() -> Node3D:
	var root := Node3D.new()
	var post_height := SIGN_POST_HEIGHT_INCHES * INCHES_TO_METERS
	var sign_w := SIGN_WIDTH_INCHES * INCHES_TO_METERS

	var post := MeshInstance3D.new()
	var post_mesh := BoxMesh.new()
	post_mesh.size = Vector3(SIGN_POST_RADIUS_INCHES * 2.0 * INCHES_TO_METERS, post_height,
			SIGN_POST_RADIUS_INCHES * 2.0 * INCHES_TO_METERS)
	post.mesh = post_mesh
	post.material_override = TerrainHologram.make_material()
	post.position.y = post_height / 2.0 - Z_FIGHT_OFFSET
	post.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(post)

	var plate := MeshInstance3D.new()
	var plate_mesh := BoxMesh.new()
	plate_mesh.size = Vector3(sign_w, sign_w * 0.75, 0.002)
	plate.mesh = plate_mesh
	plate.material_override = TerrainHologram.make_material()
	plate.position.y = post_height - sign_w * 0.375
	plate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(plate)

	return root


## Toxic puddle: a flat disc lying on the table. Decorative.
func _create_procedural_puddle() -> Node3D:
	var root := Node3D.new()
	var height := PUDDLE_HEIGHT_INCHES * INCHES_TO_METERS

	var disc := MeshInstance3D.new()
	var disc_mesh := CylinderMesh.new()
	disc_mesh.top_radius = PUDDLE_RADIUS_INCHES * INCHES_TO_METERS
	disc_mesh.bottom_radius = PUDDLE_RADIUS_INCHES * INCHES_TO_METERS
	disc_mesh.height = height
	disc.mesh = disc_mesh
	disc.material_override = TerrainHologram.make_material()
	disc.position.y = height / 2.0 - Z_FIGHT_OFFSET
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(disc)

	return root


## Clear all placed object instances
func _clear_placed_objects() -> void:
	for instance in _object_instances:
		if is_instance_valid(instance):
			instance.queue_free()
	_object_instances.clear()
	_tree_clearance.clear()


## Check if a world-space position is within the table boundaries
func _is_position_within_table(world_x: float, world_z: float, t_size: Vector2) -> bool:
	var table_width_m := t_size.x * 12.0 * INCHES_TO_METERS
	var table_depth_m := t_size.y * 12.0 * INCHES_TO_METERS
	return abs(world_x) <= table_width_m / 2.0 and abs(world_z) <= table_depth_m / 2.0


# ==============================================================================
# SCOUT DEPLOYMENT PHASE OVERLAY (Issue #4645, Part 1/2)
# ==============================================================================

## True while the Scout deployment phase overlay is drawn on the table.
func is_scout_phase_overlay_active() -> bool:
	return bool(_scout_overlay_state.get("active", false))


## Snapshot of the active Scout phase overlay geometry (excluding internal raw shape refs).
func scout_phase_overlay_state() -> Dictionary:
	var out: Dictionary = {}
	for key in _scout_overlay_state:
		if not str(key).begins_with("_"):
			var val: Variant = _scout_overlay_state[key]
			out[key] = val.duplicate(true) if (val is Array or val is Dictionary) else val
	return out


## Remove all Scout phase overlay meshes and reset its active state.
func clear_scout_phase_overlay() -> void:
	clear_placement_layer(PLACEMENT_SCOUT_ZONE)
	clear_placement_layer(PLACEMENT_SCOUT_GAP)
	_scout_overlay_state = {"active": false}


## Draw the Scout deployment phase overlay:
##   1. The deploying player's own zone extended by `band_in` (inches, from NmlCore.scout_band), clamped to the table.
##   2. Red `gap_in` (inches) exclusion zones measured from base edges around `enemy_shapes` (SeparationChecker.BaseShape).
func show_scout_phase_overlay(own_neg_z: bool, band_in: float, gap_in: float, enemy_shapes: Array, axis: String = "z") -> void:
	clear_scout_phase_overlay()
	var table_poly := _table_rect_polygon_m()
	var band_m := maxf(0.0, band_in) * INCHES_TO_METERS
	var gap_m := maxf(0.0, gap_in) * INCHES_TO_METERS

	var zone_geom := union_and_clip_polygons(_scout_extended_zone_polygons(own_neg_z, band_m, table_poly, axis), table_poly)
	show_placement_layer(PLACEMENT_SCOUT_ZONE, zone_geom, "ScoutZone", SCOUT_ZONE_FILL_COLOR, SCOUT_ZONE_RIM_COLOR, PHASE_OVERLAY_RIM_RISE_M, DEPLOYMENT_ZONE_RENDER_PRIORITY)

	var recorded_shapes: Array = []
	var excl_contours: Array = []
	var kept_raw_shapes: Array = []
	if gap_m > 0.0:
		for raw_shape in enemy_shapes:
			var shape := raw_shape as SeparationChecker.BaseShape
			if shape == null:
				continue
			kept_raw_shapes.append(shape)
			var contour := exclusion_contour_for_shape(shape, gap_m, SCOUT_EXCLUSION_SEGMENTS)
			if contour.size() >= 3:
				excl_contours.append(contour)
			var base_r := shape.radius if shape.kind == SeparationChecker.BaseShape.Kind.ROUND else shape.bounding_radius()
			recorded_shapes.append({"center": shape.center, "kind": shape.kind, "radius": shape.radius,
				"semi_x": shape.semi_x, "semi_z": shape.semi_z, "yaw": shape.yaw, "outer_radius": base_r + gap_m})

	var excl_geom := union_and_clip_polygons(excl_contours, table_poly)
	show_placement_layer(PLACEMENT_SCOUT_GAP, excl_geom, "ScoutExcl", SCOUT_EXCLUSION_FILL_COLOR, SCOUT_EXCLUSION_RIM_COLOR, PHASE_OVERLAY_RIM_RISE_M * 2.0, SEIZE_RING_RENDER_PRIORITY)

	_scout_overlay_state = {"active": true, "own_neg_z": own_neg_z, "axis": axis, "band_in": band_in, "gap_in": gap_in,
		"zone_polygons": zone_geom["fills"], "exclusion_shapes": recorded_shapes,
		"exclusion_polygons": excl_geom["fills"], "_raw_shapes": kept_raw_shapes}


## Draw placement layer `layer` (replacing what it held): `geom` = {"fills", "rims"} polygons in world XZ metres
## (`union_and_clip_polygons`), meshes named `<prefix>Fill_<i>` / `<prefix>Rim_<i>`.
func show_placement_layer(layer: StringName, geom: Dictionary, prefix: String, fill_color: Color, rim_color: Color,
		rim_rise_m: float, priority: int) -> void:
	clear_placement_layer(layer)
	var meshes: Array[MeshInstance3D] = []
	var fills: Array = geom["fills"]
	for i in fills.size():
		var fill := _create_phase_overlay_fill(fills[i] as PackedVector2Array, fill_color, priority)
		if fill != null:
			fill.name = "%sFill_%d" % [prefix, i]
			add_child(fill)
			PhotoView.mark(fill)
			meshes.append(fill)
	var rims: Array = geom["rims"]
	for i in rims.size():
		var rim := _create_phase_overlay_rim(rims[i] as PackedVector2Array, rim_color,
			PHASE_OVERLAY_RIM_WIDTH_M, rim_rise_m, priority)
		if rim != null:
			rim.name = "%sRim_%d" % [prefix, i]
			add_child(rim)
			PhotoView.mark(rim)
			meshes.append(rim)
	_placement_layers[layer] = meshes


## Remove placement layer `layer`'s meshes at once (a redraw in the same frame must not see the old ones).
func clear_placement_layer(layer: StringName) -> void:
	for mesh in placement_layer_meshes(layer):
		if is_instance_valid(mesh):
			if mesh.get_parent() == self:
				remove_child(mesh)
			mesh.queue_free()
	_placement_layers.erase(layer)


## Draw the Ambush no-go area (deploy-zone-overlays, the maintainer's look: red tint plus red rim, as the Scout gap):
## the union of `contours` (world XZ metres, AmbushNoGoOverlay builds them from the rules core's rings) clipped to the
## table. Each own Ambush Beacon of `beacons` ({pos: Vector2, radius_m}, the rules core's circles, centre to centre)
## is cut out of it and outlined in `player`'s zone colour. Returns the drawn geometry ({"fills", "rims"}).
func show_ambush_no_go(contours: Array, beacons: Array = [], player := 1) -> Dictionary:
	var table_poly := _table_rect_polygon_m()
	var circles: Array = []
	for b in beacons:
		circles.append(_circle_poly((b as Dictionary)["pos"] as Vector2, float((b as Dictionary)["radius_m"]), SCOUT_EXCLUSION_SEGMENTS))
	var geom := union_and_clip_polygons(contours, table_poly, circles)
	show_placement_layer(PLACEMENT_AMBUSH_NO_GO, geom, "AmbushNoGo", SCOUT_EXCLUSION_FILL_COLOR, SCOUT_EXCLUSION_RIM_COLOR,
		PHASE_OVERLAY_RIM_RISE_M * 2.0, SEIZE_RING_RENDER_PRIORITY)
	var rim := _zone_color("player%d" % player)
	rim.a = SCOUT_EXCLUSION_RIM_COLOR.a
	show_placement_layer(PLACEMENT_AMBUSH_WAIVER, {"fills": [], "rims": union_and_clip_polygons(circles, table_poly)["rims"]},
		"AmbushWaiver", Color.TRANSPARENT, rim, PHASE_OVERLAY_RIM_RISE_M * 3.0, SEIZE_RING_RENDER_PRIORITY + 1)
	return geom


## Placement layer `layer`'s meshes ([] when it is not drawn).
func placement_layer_meshes(layer: StringName) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	out.assign(_placement_layers.get(layer, []))
	return out


## Build the CCW world-XZ contour (metres) lying `gap_m` outside the BASE EDGE of `shape`
## (round, oval, or rectangular regiment tray), matching NmlCore.deploy_break's edge-distance math.
static func exclusion_contour_for_shape(shape: SeparationChecker.BaseShape, gap_m: float,
		segments: int = SCOUT_EXCLUSION_SEGMENTS) -> PackedVector2Array:
	var pts := PackedVector2Array()
	if shape == null:
		return pts
	var segs := maxi(16, segments)
	match shape.kind:
		SeparationChecker.BaseShape.Kind.ROUND:
			return _circle_poly(shape.center, shape.radius + gap_m, segs)
		SeparationChecker.BaseShape.Kind.OVAL:
			var ax := maxf(shape.semi_x, 0.0001)
			var bz := maxf(shape.semi_z, 0.0001)
			for i in segs:
				var angle := TAU * float(i) / float(segs)
				var dir := Vector2(cos(angle), sin(angle))
				var local := dir.rotated(-shape.turn)
				var denom := sqrt(bz * bz * local.x * local.x + ax * ax * local.y * local.y)
				var extent := (ax * bz) / denom if denom > 1e-6 else (ax + bz) * 0.5
				pts.append(shape.center + dir * (extent + gap_m))
		SeparationChecker.BaseShape.Kind.RECT:
			var corner_segs := maxi(4, segs / 4)
			var corners := [
				[Vector2(shape.semi_x, shape.semi_z), 0.0, PI * 0.5],
				[Vector2(-shape.semi_x, shape.semi_z), PI * 0.5, PI],
				[Vector2(-shape.semi_x, -shape.semi_z), PI, PI * 1.5],
				[Vector2(shape.semi_x, -shape.semi_z), PI * 1.5, TAU],
			]
			for corner in corners:
				var base_corner: Vector2 = corner[0]
				for k in range(corner_segs + 1):
					var angle := lerpf(float(corner[1]), float(corner[2]), float(k) / float(corner_segs))
					var local_pt := base_corner + Vector2(cos(angle), sin(angle)) * gap_m
					pts.append(shape.center + local_pt.rotated(shape.turn))
	return _ensure_ccw(pts)


## Union overlapping 2D contours and clip them to `table_poly`.
## Returns {"fills": Array[PackedVector2Array], "rims": Array[PackedVector2Array]} where every fill
## polygon is simple (hole-free, guaranteed triangulatable) and rims include both outer boundaries and holes.
## `cutters` (world XZ polygons) are cut out of the result afterwards (an Ambush Beacon circle out of the no-go area).
static func union_and_clip_polygons(contours: Array, table_poly: PackedVector2Array, cutters: Array = []) -> Dictionary:
	var solids: Array[PackedVector2Array] = []
	var holes: Array[PackedVector2Array] = []
	for raw in contours:
		var contour := _ensure_ccw(raw as PackedVector2Array)
		if contour.size() < 3:
			continue
		for piece in Geometry2D.intersect_polygons(contour, table_poly):
			if piece.size() < 3 or Geometry2D.is_polygon_clockwise(piece):
				continue
			holes = _clip_polygons_ccw(holes, piece)
			var cur := piece
			var merged_any := true
			while merged_any:
				merged_any = false
				for idx in range(solids.size() - 1, -1, -1):
					if not _poly_bbox(cur).grow(0.001).intersects(_poly_bbox(solids[idx])):
						continue
					var split := _partition_winding(Geometry2D.merge_polygons(cur, solids[idx]))
					var res_solids: Array[PackedVector2Array] = split["ccw"]
					if res_solids.size() == 1:
						cur = res_solids[0]
						solids.remove_at(idx)
						for new_hole in (split["cw"] as Array[PackedVector2Array]):
							var hole_pieces: Array[PackedVector2Array] = [new_hole]
							for other_solid in solids:
								hole_pieces = _clip_polygons_ccw(hole_pieces, other_solid)
							holes.append_array(hole_pieces)
						merged_any = true
						break
			solids.append(cur)
	for raw_cut in cutters:
		var cut := _ensure_ccw(raw_cut as PackedVector2Array)
		if cut.size() < 3:
			continue
		holes = _clip_polygons_ccw(holes, cut)
		var kept: Array[PackedVector2Array] = []
		for solid in solids:
			var split := _partition_winding(Geometry2D.clip_polygons(solid, cut))
			kept.append_array(split["ccw"] as Array[PackedVector2Array])
			holes.append_array(split["cw"] as Array[PackedVector2Array])   # the cutter lay wholly inside the solid
		solids = kept

	var rims: Array[PackedVector2Array] = []
	rims.append_array(solids)
	rims.append_array(holes)
	var fills: Array[PackedVector2Array] = []
	for solid in solids:
		fills.append_array(_fill_polygons_for_solid(solid, holes, 0))
	return {"fills": fills, "rims": rims}


static func _partition_winding(polys: Array[PackedVector2Array]) -> Dictionary:
	var ccw: Array[PackedVector2Array] = []
	var cw: Array[PackedVector2Array] = []
	for poly in polys:
		if poly.size() < 3:
			continue
		if Geometry2D.is_polygon_clockwise(poly):
			cw.append(_reversed_poly(poly))
		else:
			ccw.append(poly)
	return {"ccw": ccw, "cw": cw}


static func _clip_polygons_ccw(polys: Array[PackedVector2Array], cutter: PackedVector2Array) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	for poly in polys:
		for rem in Geometry2D.clip_polygons(poly, cutter):
			if rem.size() >= 3 and not Geometry2D.is_polygon_clockwise(rem):
				out.append(rem)
	return out


static func _ensure_ccw(poly: PackedVector2Array) -> PackedVector2Array:
	if poly.size() >= 3 and Geometry2D.is_polygon_clockwise(poly):
		return _reversed_poly(poly)
	return poly


static func _reversed_poly(poly: PackedVector2Array) -> PackedVector2Array:
	var rev := poly.duplicate()
	rev.reverse()
	return rev


static func _rect_poly(x0: float, z0: float, x1: float, z1: float) -> PackedVector2Array:
	return _ensure_ccw(PackedVector2Array([Vector2(x0, z0), Vector2(x1, z0), Vector2(x1, z1), Vector2(x0, z1)]))


static func _circle_poly(centre: Vector2, radius_m: float, segments: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in segments:
		var angle := TAU * float(i) / float(segments)
		pts.append(centre + Vector2(cos(angle), sin(angle)) * radius_m)
	return _ensure_ccw(pts)


static func _dedupe_polygon(poly: PackedVector2Array, min_dist_m: float = 0.001) -> PackedVector2Array:
	var out := PackedVector2Array()
	var min_sq := min_dist_m * min_dist_m
	for pt in poly:
		if out.is_empty() or out[out.size() - 1].distance_squared_to(pt) > min_sq:
			out.append(pt)
	while out.size() >= 2 and out[0].distance_squared_to(out[out.size() - 1]) <= min_sq:
		out.remove_at(out.size() - 1)
	return out


## Expand a simple polygon outward by `dist_m` metres regardless of input winding orientation.
## Scales to millimetres before calling Geometry2D.offset_polygon so Godot's fixed 0.25 arc_tolerance
## stays sub-millimetre (0.25 mm) instead of 0.25 m, then deduplicates sub-millimetre vertices.
static func _offset_polygon_outward(poly: PackedVector2Array, dist_m: float) -> Array[PackedVector2Array]:
	const OFFSET_SCALE := 1000.0
	var scaled := PackedVector2Array()
	for pt in poly:
		scaled.append(pt * OFFSET_SCALE)
	var src_bb := _poly_bbox(poly)
	var src_area := src_bb.size.x * src_bb.size.y
	var candidates: Array[PackedVector2Array] = []
	for attempt in [scaled, _reversed_poly(scaled)]:
		var out: Array[PackedVector2Array] = []
		var max_area := 0.0
		for raw_poly in Geometry2D.offset_polygon(attempt, dist_m * OFFSET_SCALE, Geometry2D.JOIN_ROUND):
			if raw_poly.size() < 3:
				continue
			var unscaled := PackedVector2Array()
			for pt in raw_poly:
				unscaled.append(pt / OFFSET_SCALE)
			var cleaned := _ensure_ccw(_dedupe_polygon(unscaled, 0.002))
			if cleaned.size() >= 3:
				var bb := _poly_bbox(cleaned)
				max_area = maxf(max_area, bb.size.x * bb.size.y)
				out.append(cleaned)
		if not out.is_empty() and max_area > src_area:
			return out
		if candidates.is_empty():
			candidates = out
	return candidates


static func _poly_bbox(poly: PackedVector2Array) -> Rect2:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for pt in poly:
		lo = Vector2(minf(lo.x, pt.x), minf(lo.y, pt.y))
		hi = Vector2(maxf(hi.x, pt.x), maxf(hi.y, pt.y))
	return Rect2(lo, hi - lo)


static func _fill_polygons_for_solid(solid: PackedVector2Array, holes: Array[PackedVector2Array], depth: int) -> Array[PackedVector2Array]:
	var local_holes: Array[PackedVector2Array] = []
	for hole in holes:
		if hole.size() >= 3 and Geometry2D.is_point_in_polygon(hole[0], solid):
			local_holes.append(hole)
	if local_holes.is_empty() or depth >= 8:
		return [solid]
	return _split_polygon_with_holes(solid, local_holes, depth)


## Recursively split a solid polygon containing holes along a vertical line through the first hole's
## centre so every leaf is simple (hole-free) and triangulates cleanly in Godot's Geometry2D.
static func _split_polygon_with_holes(solid: PackedVector2Array, local_holes: Array[PackedVector2Array], depth: int) -> Array[PackedVector2Array]:
	var bb := _poly_bbox(solid).grow(0.5)
	var hb := _poly_bbox(local_holes[0])
	var split_x := hb.position.x + hb.size.x * 0.5
	var out: Array[PackedVector2Array] = []
	for half in [_rect_poly(bb.position.x, bb.position.y, split_x, bb.end.y), _rect_poly(split_x, bb.position.y, bb.end.x, bb.end.y)]:
		var pieces: Array[PackedVector2Array] = _partition_winding(Geometry2D.intersect_polygons(solid, half))["ccw"]
		for hole in local_holes:
			var next_pieces: Array[PackedVector2Array] = []
			var inner_holes: Array[PackedVector2Array] = []
			for piece in pieces:
				var split := _partition_winding(Geometry2D.clip_polygons(piece, hole))
				next_pieces.append_array(split["ccw"])
				inner_holes.append_array(split["cw"])
			if inner_holes.is_empty():
				pieces = next_pieces
			else:
				var resolved: Array[PackedVector2Array] = []
				for next_piece in next_pieces:
					resolved.append_array(_fill_polygons_for_solid(next_piece, inner_holes, depth + 1))
				pieces = resolved
		out.append_array(pieces)
	return out


func _table_rect_polygon_m() -> PackedVector2Array:
	var half_w := table_size_feet.x * 6.0 * INCHES_TO_METERS
	var half_d := table_size_feet.y * 6.0 * INCHES_TO_METERS
	return _rect_poly(-half_w, -half_d, half_w, half_d)


static func _expand_zone_poly(pts: PackedVector2Array, band_m: float) -> Array[PackedVector2Array]:
	var ccw := _ensure_ccw(pts)
	if ccw.size() < 3:
		return []
	return _offset_polygon_outward(ccw, band_m) if band_m > 0.0 else [ccw]


func _scout_extended_zone_polygons(own_neg_z: bool, band_m: float, table_poly: PackedVector2Array, axis: String = "z") -> Array:
	var out: Array = []
	if current_deployment_type == DeploymentType.STYLE and not _style_zones.is_empty():
		var raw_elems: Variant = (_style_zones.get("zones", {}) as Dictionary).get(str(1 if own_neg_z else 2))
		if raw_elems is Array:
			for elem in (raw_elems as Array):
				if elem is Dictionary and (elem as Dictionary).has("disc"):
					var disc_cfg: Dictionary = (elem as Dictionary)["disc"]
					var c: Array = disc_cfg.get("c", [0.0, 0.0])
					var centre_m := Vector2(float(c[0]) * INCHES_TO_METERS, float(c[1]) * INCHES_TO_METERS)
					out.append(_circle_poly(centre_m, float(disc_cfg.get("r_in", 0.0)) * INCHES_TO_METERS + band_m, SCOUT_EXCLUSION_SEGMENTS))
				elif elem is Array:
					var pts := PackedVector2Array()
					for xz in (elem as Array):
						pts.append(Vector2(float(xz[0]) * INCHES_TO_METERS, float(xz[1]) * INCHES_TO_METERS))
					out.append_array(_expand_zone_poly(pts, band_m))
		if not out.is_empty():
			return out

	if current_deployment_type == DeploymentType.CUSTOM:
		var custom_verts: Array[Vector3] = custom_zone_player1 if own_neg_z else custom_zone_player2
		if custom_verts.size() >= 3:
			var pts := PackedVector2Array()
			for vert in custom_verts:
				pts.append(Vector2(vert.x, vert.z))
			out.append_array(_expand_zone_poly(pts, band_m))
			if not out.is_empty():
				return out

	# Standard Front-Line (12" from own table edge) extended forward by band_m.
	var rect := _poly_bbox(table_poly)
	if axis == "x":
		var ext_width := minf(12.0 * INCHES_TO_METERS + band_m, rect.size.x)
		var strip_x := _rect_poly(rect.position.x if own_neg_z else rect.end.x - ext_width,
			rect.position.y, rect.position.x + ext_width if own_neg_z else rect.end.x, rect.end.y)
		out.append_array(_partition_winding(Geometry2D.intersect_polygons(strip_x, table_poly))["ccw"])
		return out
	var ext_depth := minf(12.0 * INCHES_TO_METERS + band_m, rect.size.y)
	var strip := _rect_poly(rect.position.x, rect.position.y if own_neg_z else rect.end.y - ext_depth,
		rect.end.x, rect.position.y + ext_depth if own_neg_z else rect.end.y)
	out.append_array(_partition_winding(Geometry2D.intersect_polygons(strip, table_poly))["ccw"])
	return out


func _create_phase_overlay_fill(poly_2d: PackedVector2Array, color: Color, render_priority: int) -> MeshInstance3D:
	var clean := _dedupe_polygon(poly_2d, 0.001)
	var indices := Geometry2D.triangulate_polygon(clean) if clean.size() >= 3 else PackedInt32Array()
	if indices.is_empty():
		clean = _dedupe_polygon(poly_2d, 0.005)
		indices = Geometry2D.triangulate_polygon(clean) if clean.size() >= 3 else PackedInt32Array()
	if indices.is_empty():
		return null
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var y := _zone_y()
	for idx in indices:
		st.add_vertex(Vector3(clean[idx].x, y, clean[idx].y))
	st.generate_normals()
	return _finish_phase_overlay_mesh(st, color, render_priority, true)


func _create_phase_overlay_rim(outline: PackedVector2Array, color: Color, width_m: float, y_offset: float,
		render_priority: int) -> MeshInstance3D:
	if outline.size() < 2:
		return null
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := width_m * 0.5
	var ry := _zone_y() + y_offset
	for i in outline.size():
		var a := outline[i]
		var b := outline[(i + 1) % outline.size()]
		var delta := b - a
		if delta.length_squared() < 1e-10:
			continue
		var along := delta.normalized() * half
		var side := Vector2(-along.y, along.x)
		var quad := [a - along - side, b + along - side, b + along + side, a - along + side]
		for k in [0, 1, 2, 0, 2, 3]:
			st.add_vertex(Vector3(quad[k].x, ry, quad[k].y))
	return _finish_phase_overlay_mesh(st, color, render_priority + 1, false)


func _finish_phase_overlay_mesh(st: SurfaceTool, color: Color, render_priority: int, apply_ground_tint: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if (apply_ground_tint or color.a < 0.99) else BaseMaterial3D.TRANSPARENCY_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.render_priority = render_priority
	if apply_ground_tint and _ground_lift() > 0.0:
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_MUL
		mat.albedo_color = Color(Color.WHITE.lerp(color, BOARD_ZONE_TINT), minf(color.a, BOARD_ZONE_FILL_ALPHA))
	mi.material_override = mat
	return mi
