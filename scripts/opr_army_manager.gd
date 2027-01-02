extends Node
class_name OPRArmyManager
## Manages OPR armies, players, and spawned unit models
## Handles the relationship between game units and their visual representations

signal army_spawned(army: OPRApiClient.OPRArmy, models: Array[Node3D])
## Per-unit spawn progress so a loading bar can advance during the (synchronous) spawn.
signal spawn_progress(done: int, total: int)
## A loose model was parked (dead=true) or un-parked (dead=false). The single choke point for parked-
## model token cleanup/re-derivation — fired on EVERY path (local, MP receive, save/late-join restore)
## so listeners never have to hook each call site (J9).
signal loose_model_dead_changed(node: Node3D, dead: bool)
## Fired when the round counter advances (single seam for the Battle Log — both the local Next-Round path
## via advance_round() and the remote round-advance apply via set_current_round() go through here).
signal round_advanced(round_number: int)
## Fired when the game phase changes (DEPLOYMENT <-> PLAYING). One seam for every listener that has to
## react to "play has begun": the move-trail chalk gate, the Start-Game / Ready UI, and (host-side) the
## MP both-ready transition. Carries the new GamePhase value.
signal game_phase_changed(phase: int)
## New-table reset seam (Clear Table / save load / remote clear / resize): every game transition in a session passes here.
signal armies_cleared
## Pooled regiment wounds changed (single Battle-Log seam — local radial/card edits AND the remote apply
## both run through apply_regiment_wounds). delta is negative when wounds were healed.
signal regiment_wounds_applied(unit_name: String, delta: int, remaining: int, pool: int)

## Player colors for army identification. Values mirror PlayerPalette (the single source shared with
## presence) so a player's army matches their avatar/cursor; use army_color() below to also WRAP past
## slot 4 like presence does — the bare dict falls back to neutral for unknown/0 (bus 036).
const PLAYER_COLORS = {
	1: Color(0.20, 0.40, 0.90),  # Blue
	2: Color(0.90, 0.20, 0.20),  # Red
	3: Color(0.20, 0.80, 0.30),  # Green
	4: Color(0.90, 0.70, 0.10),  # Yellow
}


## The army-base colour for a player slot: the shared wrapping palette for a real slot (>= 1), else the
## caller's neutral (unowned / player 0). This makes army bases agree with presence at slot >= 5, where
## the old bare dict returned grey while avatars/cursors wrapped (bus 036).
static func army_color(player_id: int, neutral: Color = Color.GRAY) -> Color:
	if player_id < 1:
		return neutral
	return PlayerPalette.color_for_slot(player_id)

## Tray positions relative to table (player_id -> side)
## Player 1: left, Player 2: right, Player 3: front, Player 4: back
const TRAY_SIDES = {
	1: "left",
	2: "right",
	3: "front",
	4: "back",
}

const FEET_TO_METERS: float = 0.3048
const INCHES_TO_METERS: float = 0.0254
## Model fit relative to the base (against scale-creep):
## the largest horizontal extent may be at most 125% of the base's long side.
const FOOTPRINT_MAX_RATIO: float = 1.25
## Oval/rectangular bases: fit the model EXACTLY within both base axes (length AND width), no
## overhang — so a wide/square hull (vehicle) sits cleanly on its base instead of scaling to
## base_long x 1.25 and sticking far over the narrow width. Round bases keep FOOTPRINT_MAX_RATIO
## (organic minis may overhang their round base a little).
const OVAL_FOOTPRINT_RATIO: float = 1.0
## Aircraft (the OPR "Aircraft" rule) sit on a tall flight stand: a fixed ~20cm above the base for ALL
## aircraft (1 unit = 1 m, so 0.2). Flying is NOT Aircraft and no longer hovers — every Flying model
## (and its mount) stands on its base.
const AIRCRAFT_HOVER_M: float = 0.2
## Rider-constant mount scale (QA round 3, HARD RULE): a mounted rider's height must EQUAL the foot
## infantry model's height. Composed mount bakes are rider-normalized (producer contract v1.2: the rider
## `body` node at scale 1 has trooper proportions), so a mounted model scales by the STANDARD 25mm-based
## trooper height target applied to its rider body — independent of the mount's (much larger) base AND of
## the unit's Tough (Tough 3–18 belongs to the mount's stats, not the rider's anatomy). The mount's size
## then follows from the model's own proportions.
const RIDER_ANATOMY_BASE_MM: int = 25
## Geometric rider detection (QA round 6): a `body` node whose bottom sits at least this fraction of its
## own height ABOVE the model's lowest point is a RIDER/CREW (it rides ON something) → the rider-anatomy
## fit engages regardless of the resolution path (hero-mount upgrade, variant key, or a mounted-by-default
## UNIT like the Skeleton Chariot). A body starting at the model's feet is the model's OWN body (giant,
## snakemen, troopers) and keeps the base-driven fit. Calibrated on the staged pilot blobs: self-bodies
## measure 0.00–0.11 (the 0.11 = a below-feet bow tip lowering the combined min), riders 0.39–1.60;
## 0.25 splits noise from signal with >2x margin on both sides.
const RIDER_ELEVATION_MIN_RATIO: float = 0.25
const TRAY_SIZE_INCHES: float = 32.0  # 32x32 inch tray
const TRAY_MARGIN: float = 0.05  # 5cm gap from table edge
const TRAY_DROP_HEIGHT: float = 0.5  # Start 50cm above table
const TRAY_DROP_DURATION: float = 1.5  # Animation duration in seconds

var table_generation := 0   # a build may resume after Clear Table

## Live spawn-drop tweens, so settle_spawn_drop() / cancel_spawn_drop() can finish or abort them cleanly.
var _spawn_drop_tweens: Array[Tween] = []

## One drop per seat, registered before the first yield. A killed tween does not emit finished.
class RegimentDrop:
	signal ended
	var tween: Tween


var _regiment_drops: Dictionary[int, RegimentDrop] = {}

## Ambush/Scout deployment band on the army tray (representation only — no rules enforcement).
## A staging strip across the tray's near (-Z) third, split Ambush-LEFT / Scout-RIGHT by a thin
## divider, with two flat bird's-eye labels. Units carrying the Scout/Ambush rule auto-place into
## their half on import (see _add_ambush_scout_band / _unit_has_rule).
const BAND_DEPTH_FRACTION: float = 1.0 / 3.0  # near third of the tray reserved for the band
const BAND_TINT_Y: float = 0.004  # local y of the translucent tint quads (above the ~0.01 plate)
const BAND_DIVIDER_Y: float = 0.005  # local y of the centre divider (just above the tints)
const BAND_LABEL_Y: float = 0.006  # local y of the flat labels (clears the divider, no z-fight)
## Above the tray plate + border so the tints never z-flip on orbit (mirrors issue #71 precedent
## in terrain_overlay.gd's DEPLOYMENT_ZONE_RENDER_PRIORITY).
const BAND_RENDER_PRIORITY: int = 2
const BAND_DIVIDER_WIDTH: float = 0.01  # 1cm thick divider, matching the tray border width
const BAND_DIVIDER_HEIGHT: float = 0.02  # matches the tray border height
## Translucent tints — amber for Ambush, cyan for Scout (alpha kept low so models stay readable).
const BAND_AMBUSH_TINT: Color = Color(0.85, 0.55, 0.1, 0.28)  # amber
const BAND_SCOUT_TINT: Color = Color(0.1, 0.6, 0.8, 0.28)  # cyan
## Flat labels sized for bird's-eye readability (each half is ~0.4 m wide).
const BAND_LABEL_FONT_SIZE: int = 48
const BAND_LABEL_PIXEL_SIZE: float = 0.0006  # 50% size — small fixed tag, not a big centred plate
const BAND_LABEL_OUTLINE_SIZE: int = 5
const BAND_LABEL_OUTLINE_COLOR: Color = Color(0.03, 0.03, 0.03, 0.95)

## Physics layers (kept in sync with ObjectManager): miniatures sit on layer 2 so the
## placement raycast (which masks ground-only) rests them on terrain, not on each other.
const GROUND_COLLISION_LAYER: int = 1
const MINIATURE_COLLISION_LAYER: int = 2

## OPR-owned objects (army models + regiment trays) namespace their network_id by owner
## SLOT (player_id) so two players' armies never share the 1..N range and a move/delete by
## id can't hit the wrong army — regardless of import order. _object_counter stays a PURE
## low monotonic counter (the slot prefix is applied only at stamp time), so the
## +10000..+50000 non-OPR id offset bands and the receiver's bare-counter reconciliation
## stay collision-free. STRIDE caps the per-slot counter at <1e6 objects/slot (ample).
const OPR_NET_ID_SLOT_STRIDE: int = 1_000_000

## Reference to the object manager for spawning
var object_manager: Node3D

## Reference to the table for positioning
var table: Node3D

## NetworkManager reference (injected by main.gd) — used for regiment frontage sync.
var network_manager: Node = null

## UndoManager reference (injected by main.gd) — used for frontage-cycle undo.
var undo_manager: Node = null

## RadialMenuController reference (injected by main.gd) — used to drive the shared
## unit-boundary wound token for regiments (same visual language as Fatigued/Shaken).
var radial_menu_controller: Node = null

## Loaded armies by player
var armies: Dictionary = {}  # player_id -> OPRArmy
## Seat -> list total the loaded file carried: a load brings back the units, not the parsed lists.
var saved_list_points: Dictionary = {}
## Session-wide special-rule name -> description, populated from save/load and from
## the multiplayer state sync. Lets loaded saves and remote-only armies (which carry no
## OPRArmy) still resolve rule descriptions, not just freshly imported armies.
var rule_descriptions: Dictionary = {}
## Faction spell lists by player_id (for guest/loaded units whose OPRArmy carries no spells —
## the host syncs these alongside rule_descriptions). Each value: Array of spell dicts.
var _session_spells: Dictionary = {}

## Mapping from spawned model to unit data
var model_to_unit: Dictionary = {}  # Node3D -> OPRUnit

## Mapping from unit to spawned models
var unit_to_models: Dictionary = {}  # OPRUnit -> Array[Node3D]

## Mapping from OPRUnit to GameUnit wrapper
var unit_to_game_unit: Dictionary = {}  # OPRUnit -> GameUnit

## All GameUnits by unit_id
var game_units: Dictionary = {}  # unit_id (String) -> GameUnit
var regiments: Dictionary = {}  # unit_id (String) -> Regiment (AoF:R movement-tray blocks)

## Whether the regiment front-arc wedges are currently shown (toggled with KEY_F). The
## facing arrows are always visible; only the wedges toggle. Display only.
var _regiment_arcs_visible: bool = false

## Current game round (OPR rounds start at 1). Bookkeeping only - the players
## decide when a round ends; advance_round() does the standard transition.
var current_round: int = 1

## Formal game-phase gate. DEPLOYMENT = armies are being placed (no proof-of-movement yet — the
## move-trail chalk is suppressed); PLAYING = round 1+ underway. This is the first-class phase state
## that REPLACES the old "deployment zones are visible" proxy: showing/hiding the zones no longer
## drives play. A fresh table is DEPLOYMENT; start_game() (single-player Start-Game button, or the MP
## both-ready gate) flips it to PLAYING. The round counter is unchanged by the flip — it is already 1,
## so round 1 simply begins (no round 0).
enum GamePhase { DEPLOYMENT, PLAYING }
var game_phase: int = GamePhase.DEPLOYMENT

## Rules-automation level (RulesAutomation.Level; stored and saved, not read by gameplay yet).
## Default MANUAL; the "new games start Automatic" default belongs to the table setup.
var rules_automation: int = RulesAutomation.Level.MANUAL

## The table's game system: one of GameSystem.IDS, "" = never set (old saves, harness,
## tutorial, lesson boards). Host-owned in MP. Main._table_system() resolves it; "" falls back to the loaded lists.
var table_system: String = "":
	set(value):
		var changed := value != table_system
		table_system = value
		if changed:
			table_system_changed.emit(value)
signal table_system_changed(system: String)   # (look review 4) the mood follows the system's default

## NML-949 — match-level RULE state that is not per-unit: once-per-game / per-round
## bookkeeping that used to live only in Main or in the SoloController and was therefore
## lost on a load, on an MP rejoin, and on every controller rebuild (AI-slot change,
## a human taking over an AI slot). It lives HERE because OPRArmyManager outlives the
## controller and is already the thing save_manager serializes match state from.
## Keys are Strings and values JSON-safe: this dictionary is written verbatim into the
## save and onto the MP full-state push.
var rule_state: Dictionary = {}

## Army trays by player
var army_trays: Dictionary = {}  # player_id -> Node3D

## OPR API Client
var api_client: OPRApiClient

## On-demand model delivery (manifest + CDN cache); see docs/ASSET_DELIVERY.md
var model_library: ModelLibrary

# E6: per-import ctex-vs-legacy delivery tally (reset each spawn_army, logged at its end).
var _ctex_used_count: int = 0
var _legacy_used_reasons: Dictionary = {}
var _variant_used_count: int = 0   # I2: models resolved to a pre-baked loadout variant (`<unit>#<slug>`)
var _variant_missing_count: int = 0   # I2: a slug was derived but no `<unit>#<slug>` key exists → base
var _mount_fallback_count: int = 0   # detected carrier with a usable base that fell back to the foot model

## Parsed-model cache: model path -> PackedScene. Runtime glTF models (user://) are
## otherwise re-parsed on every spawn, so a unit of N identical models paid N full
## glTF parses; cached, each distinct model is parsed once and instanced cheaply.
var _scene_cache: Dictionary = {}

func _ready() -> void:
	api_client = OPRApiClient.new()
	add_child(api_client)
	api_client.army_loaded.connect(_on_army_loaded)
	api_client.import_failed.connect(_on_import_failed)

	model_library = ModelLibrary.new()
	model_library.name = "ModelLibrary"
	add_child(model_library)


## Spawn all units of an army on an army tray beside the table.
## Awaitable: any on-demand models the army needs are downloaded up front.
func spawn_army(army: OPRApiClient.OPRArmy, _start_position: Vector3 = Vector3.ZERO) -> Array[Node3D]:
	if not object_manager:
		push_error("OPRArmyManager: No object_manager set")
		return []

	_cancel_regiment_drop(army.player_id)
	var drop: RegimentDrop
	if army.game_system_abbrev == "aofr":
		drop = RegimentDrop.new()
		_regiment_drops[army.player_id] = drop

	# Reset the E6 per-import ctex/legacy delivery tally.
	_ctex_used_count = 0
	_legacy_used_reasons = {}
	_variant_used_count = 0
	_variant_missing_count = 0
	_mount_fallback_count = 0

	# Fetch on-demand models this army needs (no-op when the manifest is empty or
	# everything is cached); the spawn loop below then resolves them locally.
	var build_table := table_generation
	await _ensure_army_models_cached(army)
	if build_table != table_generation or (drop != null and _regiment_drops.get(army.player_id) != drop):
		return []

	var all_models: Array[Node3D] = []
	var player_color = OPRArmyManager.army_color(army.player_id, Color.GRAY)

	# Create army tray and get spawn position (starts elevated). The tray + its models stay
	# HIDDEN through the build loop so the player never sees the army assemble stepwise — it
	# is revealed all at once for the drop animation once every unit is built (issue #56).
	var tray = _create_army_tray(army.player_id, army.name, player_color)
	tray.visible = false
	var tray_info = _get_tray_position_and_bounds(army.player_id)
	var tray_pos = tray_info.position
	var tray_bounds = tray_info.bounds  # Vector2 (width, depth)
	# The Ambush/Scout band is now built inside _create_army_tray (issue #76).

	# Default spacing values - will be adjusted per unit based on base size
	var unit_gap = 0.08  # 8cm gap between different units
	var row_height = 0.10  # 10cm between rows for clear separation
	var edge_padding = 0.06  # Padding from tray edge

	# Start position on tray (at elevated height)
	var spawn_height = TRAY_DROP_HEIGHT
	var current_pos = Vector3(
		tray_pos.x - tray_bounds.x / 2 + edge_padding,
		spawn_height,
		tray_pos.z - tray_bounds.y / 2 + edge_padding
	)
	var row_max_x = tray_pos.x + tray_bounds.x / 2 - edge_padding

	# Ambush/Scout band lanes (world space): the near (-Z) third of the tray, split at the tray
	# centre into a LEFT (Ambush) and RIGHT (Scout) half-rect. Each is an independent row-packer
	# scoped to its half, reusing the same gap/row_height/wrap math as the main loop. Units carrying
	# the matching rule are relocated here (representation only — Ambush wins if a unit has both).
	# Band sits at the near (+Z) edge — the "bottom" of the tray — so the main packer (which fills from
	# the -Z edge) keeps the top 2/3 and the two areas don't overlap.
	var band_z_max: float = tray_pos.z + tray_bounds.y / 2
	var band_z_min: float = band_z_max - tray_bounds.y * BAND_DEPTH_FRACTION
	var band_left_x_min: float = tray_pos.x - tray_bounds.x / 2 + edge_padding
	var band_left_x_max: float = tray_pos.x - edge_padding  # stop short of the centre divider
	var band_right_x_min: float = tray_pos.x + edge_padding  # start past the centre divider
	var band_right_x_max: float = tray_pos.x + tray_bounds.x / 2 - edge_padding
	var ambush_cursor := Vector3(band_left_x_min, spawn_height, band_z_min + edge_padding)
	var scout_cursor := Vector3(band_right_x_min, spawn_height, band_z_min + edge_padding)

	# Track unit counts for naming duplicates
	var unit_name_counts: Dictionary = {}
	var unit_name_indices: Dictionary = {}

	# First pass: count units by name
	for unit in army.units:
		var base_name = unit.name
		unit_name_counts[base_name] = unit_name_counts.get(base_name, 0) + 1

	# Optional per-entry manifest base overrides (`base_mm`) — applied BEFORE any spacing/spawn math
	# so every consumer (base mesh, fit, collision, spacing, save/load, MP sync) sees the final base.
	_apply_manifest_base_overrides(army)

	# Order units so each joined Hero spawns right after its host unit (adjacent
	# on the tray), instead of as a separate group elsewhere.
	var ordered_units := _order_units_heroes_after_host(army.units)

	# Second pass: spawn with indices
	var total_units := ordered_units.size()
	var spawned_units := 0
	for unit in ordered_units:
		var base_name = unit.name
		var unit_index = unit_name_indices.get(base_name, 0) + 1
		unit_name_indices[base_name] = unit_index

		# Only add index suffix if there are multiple units with same name
		var display_suffix = ""
		if unit_name_counts[base_name] > 1:
			display_suffix = " (%d)" % unit_index

		# Use unit's actual base size for spacing calculations
		var unit_base_diameter = unit.get_base_diameter_meters()
		var edge_gap = BASE_EDGE_GAP_M
		var model_spacing = unit_base_diameter + edge_gap  # diameter + constant edge gap

		# Calculate unit width before spawning to check if we need a new row
		var unit_width = unit_base_diameter + (unit.size - 1) * model_spacing

		# Lane selection: a unit carrying the Ambush/Scout rule is relocated into its band half
		# (Ambush wins if both). Otherwise it stays in the main top-2/3 packer (unchanged).
		# NML-1115: by rule NAME only. The old free-text scan (`_unit_rule_describes`) read the
		# imported rule DESCRIPTIONS, which the trainer and the Rust core do not have — and it was
		# wrong where it fired: measured over both AI-list pools it flagged 30 unit-instances
		# (12 units) and every one was a false positive ("Repel Ambushers", "Ambush
		# Re-Deployment", "Ambushing Piercing Shot" merely MENTION the word). The AI's real
		# reserve decision never used it (`SoloController.unit_has_ambush` reads names, item
		# grants and the registry's `counts_as`), so the lane now agrees with it.
		# Infiltrate "counts as having Ambush" (Bug 26) — stage together; registry aliases of the
		# family with a reserve claim (Surprise Attack, …) ride the same lane.
		var is_ambush := _tray_stages_as_ambush(unit, army)
		var is_scout := _unit_has_rule(unit, "Scout")
		var spawn_pos: Vector3
		if is_ambush:
			# LEFT band half — row-packer scoped to the Ambush half-rect.
			if ambush_cursor.x + unit_width > band_left_x_max and ambush_cursor.x > band_left_x_min + 0.01:
				ambush_cursor.x = band_left_x_min
				ambush_cursor.z += row_height
			spawn_pos = ambush_cursor
			ambush_cursor.x += unit_width + unit_gap
		elif is_scout:
			# RIGHT band half — row-packer scoped to the Scout half-rect.
			if scout_cursor.x + unit_width > band_right_x_max and scout_cursor.x > band_right_x_min + 0.01:
				scout_cursor.x = band_right_x_min
				scout_cursor.z += row_height
			spawn_pos = scout_cursor
			scout_cursor.x += unit_width + unit_gap
		else:
			# Main top-2/3 packer (unchanged): wrap to a new row when this unit overflows.
			if current_pos.x + unit_width > row_max_x and current_pos.x > tray_pos.x - tray_bounds.x / 2 + edge_padding + 0.01:
				current_pos.x = tray_pos.x - tray_bounds.x / 2 + edge_padding
				current_pos.z += row_height
			spawn_pos = current_pos

		var unit_models = _spawn_unit(unit, spawn_pos, player_color, display_suffix, army.player_id, army)
		# Keep each model hidden until the whole army is built (revealed for the drop below).
		for model in unit_models:
			model.visible = false
		all_models.append_array(unit_models)

		# Store mappings
		unit_to_models[unit] = unit_models
		for model in unit_models:
			model_to_unit[model] = unit
			model.set_meta("unit_suffix", display_suffix)

		# Move to next position with gap between units. Only the main lane advances current_pos —
		# band units advanced their own (ambush_/scout_) cursor above.
		if not is_ambush and not is_scout:
			current_pos.x += unit_width + unit_gap

		# Report progress and yield so the loading bar animates instead of the whole
		# spawn blocking the main thread in one frozen frame.
		spawned_units += 1
		spawn_progress.emit(spawned_units, total_units)
		await get_tree().process_frame
		if build_table != table_generation or (drop != null and _regiment_drops.get(army.player_id) != drop):
			return []

	# Every unit is built: reveal the whole army at once, then drop it in as one clean
	# deployment (no piecemeal pop-in during the build).
	tray.visible = true
	for model in all_models:
		model.visible = true
	_animate_tray_drop(tray, all_models, spawn_height, drop)

	# Wire up joined Heroes (OPR: a Hero "joined to" a unit belongs to it).
	_attach_joined_heroes(army)

	# Aura expansion (army-book "X Aura" = "this model and its unit get X"): grant the base rule to the
	# whole unit so every downstream rule check sees it. Runs after heroes are attached.
	_expand_auras(army)

	# Arena deployment, the import broadcast and army_spawned all read these poses.
	if drop != null:
		await drop.ended
		if _regiment_drops.get(army.player_id) != drop:
			return []
		_regiment_drops.erase(army.player_id)
		if armies.get(army.player_id) != army:
			return []
		form_all_regiments(army)

	print("OPRArmyManager: Spawned %d models for army '%s' on tray" % [all_models.size(), army.name])
	army_spawned.emit(army, all_models)

	# E6: log which delivery path each model resolved to (Output + session log; QA observability).
	var legacy_total: int = 0
	for r in _legacy_used_reasons:
		legacy_total += int(_legacy_used_reasons[r])
	# I2: variant hits + slug-derived-but-unknown-key fallbacks to base.
	var variant_note: String = ""
	if _variant_used_count > 0 or _variant_missing_count > 0:
		variant_note = "  (%d via loadout variant" % _variant_used_count
		if _variant_missing_count > 0:
			variant_note += ", %d slug→base fallback(s)" % _variant_missing_count
		variant_note += ")"
	print("[Ctex] army '%s': %d model(s) via ctex, %d via legacy fallback%s%s" % [
		army.name, _ctex_used_count, legacy_total,
		("  (reasons: %s)" % str(_legacy_used_reasons)) if legacy_total > 0 else "",
		variant_note])

	return all_models


## Allocate a globally-unique, slot-namespaced network_id for an OPR-owned object.
## Advances the shared low counter (kept pure) and applies slot*STRIDE only here.
func _next_owned_net_id(slot: int) -> int:
	object_manager._object_counter += 1
	return maxi(slot, 1) * OPR_NET_ID_SLOT_STRIDE + object_manager._object_counter


## The width a block of `count` models is formed with at import; Sort Table goes back to it.
func import_frontage(count: int) -> int:
	var core: Object = CoreActivation.rules_core()
	if core != null and core.has_method("regiment_frontage"):
		return int(core.call("regiment_frontage", count))
	return RegimentFormation.default_frontage(count)


## Form a single Age of Fantasy: Regiments unit into a movement-tray block. Collects
## the unit's live model nodes, creates a RegimentTray under ObjectManager and ranks
## them. Returns the Regiment, or null if the unit is not a regiment / has no models.
## Representation only — no rules are enforced.
func form_regiment(game_unit) -> Regiment:
	if game_unit == null:
		return null
	var props: Dictionary = game_unit.unit_properties
	if not props.get("regiment_mode", false) or game_unit.is_attached():
		return null
	var members := RegimentTray.collect_members(game_unit)
	var nodes: Array = members.nodes
	var footprints: Array = members.footprints
	if nodes.is_empty():
		return null

	var tray := RegimentTray.new()
	tray.name = "Regiment_%s" % game_unit.unit_id
	tray.set_meta("network_id", _next_owned_net_id(int(game_unit.unit_properties.get("player_id", 1))))
	object_manager.add_child(tray)

	# A loss during the drop must leave the same files as a loss after forming.
	var start_models: int = game_unit.models.size()
	var frontage := import_frontage(start_models)
	tray.form(nodes, footprints, frontage, start_models)
	# Attachments are resolved before formation, in either list order. Only the host owns a tray.
	tray.seat_with_heroes(CoreActivation.rules_core(), game_unit, game_unit.get_attached_heroes(), AiActRecorder.rules_epoch, members)

	var regiment := Regiment.new(game_unit, tray, frontage)
	tray.set_meta("regiment", regiment)
	game_unit.unit_properties["frontage"] = frontage
	regiments[game_unit.unit_id] = regiment
	# A landing can precede the end of the army tray drop. Seed the pool and
	# picked indices from those same instances, including any partial wounds.
	# A casualty parked before formation belongs to this tray, without a live slot.
	for model: ModelInstance in game_unit.models:
		if not model.is_alive and is_instance_valid(model.node):
			_unpark_model(model.node, int(props.get("player_id", 1)))
			set_model_alive_state(model.node, false)
			model.node.reparent(tray)
	refresh_regiment_pool(game_unit.unit_id, true)
	return regiment


## Formation and Reanimation already know which models survived. Count the host
## without redistributing the wounds or including an attached Hero.
func refresh_regiment_pool(unit_id: String, forming := false) -> void:
	var regiment := regiments.get(unit_id) as Regiment
	if regiment != null and not forming:   # the last wound of a figure on its tray, which nobody parks (`set_loose_model_dead`)
		_spill_destroyed_transport(regiment.game_unit)
	if regiment == null or (not forming and AiActRecorder.rules_epoch < AiActRecorder.EPOCH_AOFR_BLOCK_MOVE):
		return
	var game_unit := regiment.game_unit as GameUnit
	var alive: Array = game_unit.get_alive_models()
	var left := alive.map(func(m: ModelInstance) -> int: return m.wounds_current)
	regiment.wounds_taken = Regiment.pool_max(_regiment_toughs(game_unit))
	for wounds in left:
		regiment.wounds_taken -= int(wounds)
	regiment.picked = CoreActivation._regiment_picks(game_unit, alive, left, regiment.picked)
	game_unit.unit_properties["regiment_wounds_taken"] = regiment.wounds_taken
	if radial_menu_controller != null and radial_menu_controller.has_method("update_regiment_wound_token"):
		radial_menu_controller.update_regiment_wound_token(game_unit, regiment.wounds_taken)


## Rebuild a regiment movement-tray block on load: create the tray at the saved
## transform and adopt the unit's already-restored model nodes (no re-layout — the
## exact saved arrangement, including casualty gaps, is preserved).
func restore_regiment(game_unit, frontage: int, pos: Vector3, rot_y: float, wounds_taken: int = 0, saved_net_id: int = -1,
		picked := {}, saved: Dictionary = {}) -> Regiment:
	# Older saves can have an extra tray record for a joined Hero. Only the host owns a tray.
	if game_unit == null or game_unit.is_attached():
		return null
	var tray := RegimentTray.new()
	tray.name = "Regiment_%s" % game_unit.unit_id
	# Keep the tray's serialized MP identity so it survives save/load; only mint a fresh id for older
	# saves that never stored one (bus 036 — trays previously lost identity across load in MP).
	if saved_net_id >= 0:
		tray.set_meta("network_id", saved_net_id)
	else:
		tray.set_meta("network_id", _next_owned_net_id(int(game_unit.unit_properties.get("player_id", 1))))
	object_manager.add_child(tray)
	tray.frontage = maxi(frontage, 1)
	tray.global_position = pos
	tray.rotation.y = rot_y

	var regiment := Regiment.new(game_unit, tray, tray.frontage)
	tray.set_meta("regiment", regiment)
	game_unit.unit_properties["frontage"] = tray.frontage
	regiments[game_unit.unit_id] = regiment
	# Restore the host's pool without re-ranking saved slots or sending a wound edit.
	_set_regiment_pool(regiment, wounds_taken, picked)

	# Dead host models stay on the tray for revives. Joined Heroes keep their own cards and wounds.
	var models: Array = game_unit.models.duplicate()
	if game_unit.get_alive_count() > 0:
		for hero in game_unit.get_attached_heroes():
			models.append_array(hero.get_alive_models())
	var nodes: Array = []
	for m in models:
		if m.node and is_instance_valid(m.node):
			# model_positions stores world positions and tray-local rotations.
			m.node.global_basis = tray.global_basis * m.node.basis
			nodes.append(m.node)
	tray.restore_saved_slots(game_unit, saved)
	tray.adopt_existing(nodes, game_unit.unit_properties, game_unit.get_alive_count())
	tray.release_absent_members()
	return regiment


## Toggle the 45° arc quadrants on the SELECTED regiment tray(s) only (display only).
## AoF:R v3.5.1 p.5 — the arcs are a per-unit facing aid, so showing them on every
## regiment at once clutters the table; F now toggles only the selection. Returns
## the new visibility state, or -1 if no regiment is selected.
func toggle_selected_regiment_arcs(selected: Array) -> int:
	var any_tray := false
	var visible := false
	for obj in selected:
		if obj is RegimentTray and is_instance_valid(obj):
			any_tray = true
			visible = (obj as RegimentTray).is_arc_visible()
			break
	if not any_tray:
		return -1
	# Toggle: invert the current state and apply to all selected trays.
	var new_state := not visible
	for obj in selected:
		if obj is RegimentTray and is_instance_valid(obj):
			(obj as RegimentTray).set_arc_visible(new_state)
	return 1 if new_state else 0


## Toggle the front-arc wedges on every regiment block (display only). Returns the new
## visibility state; the facing arrows stay visible regardless. The F key falls back
## to this when the selection holds no regiment tray (NML-1033).
func toggle_all_regiment_arcs() -> bool:
	_regiment_arcs_visible = not _regiment_arcs_visible
	set_all_regiment_arcs_visible(_regiment_arcs_visible)
	return _regiment_arcs_visible


## Show or hide the front-arc wedge on every regiment block.
func set_all_regiment_arcs_visible(p_visible: bool) -> void:
	_regiment_arcs_visible = p_visible
	for unit_id in regiments:
		var regiment = regiments[unit_id]
		if regiment and is_instance_valid(regiment.tray):
			regiment.tray.set_arc_visible(p_visible)


## Form every regiment-mode unit of an army into a movement-tray block.
func form_all_regiments(army) -> void:
	for unit in army.units:
		var gu = unit_to_game_unit.get(unit, null)
		if gu:
			form_regiment(gu)


## Cycle the frontage (models per rank) of every selected regiment tray to the next
## value in RegimentFormation.next_frontage's cycle (5 -> 4 -> 3 -> 2 -> 1 -> 5).
## AoF:R v3.5.1 p.6 "Unit Formations" allows a player to reform to any width 1..N.
## Keeps the facing and, from epoch 200, the front edge. Earlier epochs keep the centre.
## Pushes one undoable action per regiment and broadcasts the new frontage to multiplayer peers.
## `selected` is the ObjectManager's current selection (Array[Node3D]); non-regiment
## entries are ignored. Returns the number of regiments cycled.
func cycle_selected_regiment_frontage(selected: Array) -> int:
	var cycled: int = 0
	var move_peer: int = network_manager.get_my_peer_id() if network_manager else 0
	for obj in selected:
		if not (obj is RegimentTray) or not is_instance_valid(obj):
			continue
		var tray := obj as RegimentTray
		var regiment: Regiment = tray.get_meta("regiment") if tray.has_meta("regiment") else null
		if regiment == null or regiment.game_unit == null:
			continue
		var gu := regiment.game_unit as GameUnit
		var live_count := gu.get_alive_count()
		var from_frontage: int = tray.frontage
		var to_frontage: int = RegimentFormation.next_frontage(from_frontage, live_count)
		if to_frontage == from_frontage:
			continue
		# Capture from-state for undo before mutating.
		var members := RegimentTray.collect_members(gu)
		tray.reform(members.nodes, members.footprints, to_frontage)
		regiment.frontage = to_frontage
		gu.unit_properties["frontage"] = to_frontage
		cycled += 1
		# Undo (one action per regiment — mirrors how rotate captures per-object).
		if undo_manager != null:
			undo_manager.push(UndoManager.FrontageAction.new(tray, gu, from_frontage, to_frontage, network_manager, move_peer))
		# MP broadcast so peers re-rank to the same frontage.
		if network_manager != null and network_manager.is_multiplayer_active():
			network_manager.broadcast_regiment_frontage(gu.unit_id, to_frontage)
	return cycled


## The per-model Tough values (wounds_max) of a regiment's models, in front-to-back
## order (index 0 = front rank). Used by the pooled-wound counter.
func _regiment_toughs(gu: GameUnit) -> Array[int]:
	var toughs: Array[int] = []
	for m in gu.models:
		toughs.append(maxi(m.wounds_max, 1))
	return toughs


## Apply `wounds_taken` to a regiment: recompute each model's alive/wounds state from
## Show/hide a model node on death/revival AND toggle its collision, so a hidden (dead) model is
## no longer hit by measuring, selection, or any other raycast-based action — a dead base left at
## its spot (e.g. under an oil stain) must not be detected. Mirrors the visible + "deleted" meta
## the per-model/regiment/restore paths already set, plus the collision layer. Static so every
## hide site can share it.
static func set_model_alive_state(node: Node3D, alive: bool) -> void:
	if node == null or not is_instance_valid(node):
		return
	node.visible = alive
	node.set_meta("deleted", not alive)
	if node is CollisionObject3D:
		node.collision_layer = MINIATURE_COLLISION_LAYER if alive else 0


# === Loose-unit casualty → army tray (desaturated, revive-only) =============================
# A dead LOOSE model is not hidden: it is desaturated and parked on its owner's army tray, still
# raycastable so it can be right-clicked to revive (the "deleted" meta blocks every other action).
# Regiment models never use this — they keep AoF:R rank-removal in the block.

## Constant gap between adjacent model base edges — the same value the army-spawn layout uses so a
## parked casualty sits at the standard tight spacing, not spread out (J7). Shared by both paths.
const BASE_EDGE_GAP_M := 0.008
## Parked-model grid spacing = a ~1" base + the standard edge gap (matches a spawned unit's spacing).
const DEAD_SLOT_STEP := INCHES_TO_METERS + BASE_EDGE_GAP_M
const DEAD_SLOT_EDGE := 0.06          # padding from the tray edge (m)
## Rest exactly on the tray surface like a spawned model (_animate_tray_drop settles models at y=0.0),
## not floating above it (J7).
const DEAD_SLOT_Y := 0.0

static var _dead_shader: Shader = null   # shared greyscale shader for dead models

## Desaturate every surface of a model (dead look), keeping texture detail via a greyscale shader.
## The pre-death surface overrides are stashed under a meta so revive can restore them exactly.
func _desaturate_model(node: Node3D) -> void:
	preload("res://scripts/visual/bone_texture_idle.gd").set_dead(node, true)
	for child in node.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if mi.mesh == null or mi.has_meta("dead_orig_override"):
			continue
		# A material_override (BaseDecor rim/top/ring) hides surface materials anyway, and Godot never
		# tracks a surface material an override shadows: freeing the node then prints four 'Parameter
		# "material" is null' engine errors per mesh. Skipping it changes nothing on screen.
		if mi.material_override != null:
			continue
		var origs: Array = []
		for s in range(mi.mesh.get_surface_count()):
			origs.append(mi.get_surface_override_material(s))
			var base := mi.get_active_material(s)
			var sm := ShaderMaterial.new()
			sm.shader = _get_dead_shader()
			if base is BaseMaterial3D and (base as BaseMaterial3D).albedo_texture != null:
				sm.set_shader_parameter("albedo_tex", (base as BaseMaterial3D).albedo_texture)
			mi.set_surface_override_material(s, sm)
		mi.set_meta("dead_orig_override", origs)


## Restore a revived model's original per-surface materials.
func _restore_model_material(node: Node3D) -> void:
	preload("res://scripts/visual/bone_texture_idle.gd").set_dead(node, false)
	for child in node.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if not mi.has_meta("dead_orig_override"):
			continue
		var origs: Array = mi.get_meta("dead_orig_override")
		for s in range(mi.mesh.get_surface_count()):
			mi.set_surface_override_material(s, origs[s] if s < origs.size() else null)
		mi.remove_meta("dead_orig_override")


static func _get_dead_shader() -> Shader:
	if _dead_shader == null:
		_dead_shader = Shader.new()
		_dead_shader.code = "shader_type spatial;\n" \
			+ "uniform sampler2D albedo_tex : source_color, hint_default_white;\n" \
			+ "uniform float strength = 0.85;\n" \
			+ "void fragment() {\n" \
			+ "  vec3 c = texture(albedo_tex, UV).rgb;\n" \
			+ "  float g = dot(c, vec3(0.299, 0.587, 0.114));\n" \
			+ "  ALBEDO = mix(c, vec3(g), strength) * 0.65;\n" \
			+ "  ROUGHNESS = 0.95; METALLIC = 0.0;\n" \
			+ "}\n"
	return _dead_shader


func _unpark_model(node: Node3D, player_id: int) -> void:
	_restore_model_material(node)
	_release_dead_slot(player_id, node)
	if node.has_meta("revive_transform"):
		node.global_transform = node.get_meta("revive_transform")
		node.remove_meta("revive_transform")


## Park a dead loose model on its owner's tray (dead=true) or return it to its stored table spot
## (dead=false). Keeps the node visible + raycastable; the "deleted" meta gates it to revive-only.
## `unit_id` groups a unit's dead models into one contiguous block on the tray (G2); "" falls back to
## the node's own identity (each model its own block). `forced_slot` >= 0 pins the parking slot (remote
## peers replaying the host's choice in MP); -1 picks the slot locally from the unit's block.
func set_loose_model_dead(node: Node3D, player_id: int, dead: bool, unit_id: String = "", forced_slot: int = -1) -> void:
	if node == null or not is_instance_valid(node):
		return
	node.set_meta("deleted", dead)
	node.visible = true
	if node is CollisionObject3D:
		node.collision_layer = MINIATURE_COLLISION_LAYER  # stays clickable for revive
	if object_manager != null and object_manager.has_method("end_glide"):
		object_manager.end_glide(node)
	if dead:
		if not node.has_meta("revive_transform"):
			node.set_meta("revive_transform", Transform3D(node.global_basis, object_manager.rest_of(node)) if object_manager != null and object_manager.has_method("rest_of") else node.global_transform)
		_desaturate_model(node)
		var slot := _claim_dead_slot(player_id, node, unit_id, forced_slot)
		if slot != Vector3.ZERO:
			node.global_position = slot
	else:
		_unpark_model(node, player_id)
	# Rejoin after un-parking. A save already restored its exact slots before parking the dead.
	if not dead or node.has_meta(RegimentTray.MEMBER_META):
		var unit := UnitUtils.get_game_unit(node)
		var host := unit.get_attached_to() as GameUnit if unit != null else null
		var reg := regiments.get(host.unit_id) as Regiment if host != null else null
		if reg != null and is_instance_valid(reg.tray):
			reg.tray.reform_from_unit(host)
	# Choke point (J9): every path that parks/un-parks a loose model runs through here, so token
	# cleanup/re-derivation is driven once from this signal instead of at each call site.
	loose_model_dead_changed.emit(node, dead)
	# NML-105: the death that DESTROYS a transport spills its cargo (GF v3.5.1: dangerous test,
	# Shaken, placed fully within 6" before removal) — state here, visuals/log ride the signal.
	if dead and node.has_meta("model_instance"):
		var dmi := node.get_meta("model_instance") as ModelInstance
		if dmi != null and dmi.unit is GameUnit:
			_spill_destroyed_transport(dmi.unit as GameUnit)


## The slot a parked model occupies (set by the last set_loose_model_dead call), or -1. Lets the MP
## sender tell peers which slot to reuse so both sides park identically.
func dead_slot_of(node: Node3D) -> int:
	return int(node.get_meta("dead_slot", -1)) if node != null and is_instance_valid(node) else -1


## Claim a parking slot on the player's tray for `node` and return its world position (ZERO if the
## tray is gone). Reveals the tray. `forced_index` >= 0 pins the slot; else the lowest free one. The
## slot is recorded on the node ("dead_slot") and marked occupied on the tray so revive can free it.
func _claim_dead_slot(player_id: int, node: Node3D, unit_id: String, forced_index: int = -1) -> Vector3:
	if not army_trays.has(player_id) or not is_instance_valid(army_trays[player_id]):
		push_warning("[DeadTray] no army tray for player %d — dead model stays in place" % player_id)
		return Vector3.ZERO
	var tray: Node3D = army_trays[player_id]
	tray.visible = true
	var info := _get_tray_position_and_bounds(player_id)
	var bounds: Vector2 = info.bounds
	var cols: int = maxi(1, int((bounds.x - 2.0 * DEAD_SLOT_EDGE) / DEAD_SLOT_STEP))
	var rows: int = maxi(1, int((bounds.y - 2.0 * DEAD_SLOT_EDGE) / DEAD_SLOT_STEP))
	var key: String = _dead_group_key(unit_id, node)
	var occupied: Dictionary = tray.get_meta("dead_slots", {})
	var anchors: Dictionary = tray.get_meta("dead_unit_anchors", {})
	var idx := _alloc_unit_slot(occupied, anchors, key, cols, cols * rows, forced_index)
	tray.set_meta("dead_slots", occupied)
	tray.set_meta("dead_unit_anchors", anchors)
	node.set_meta("dead_slot", idx)
	node.set_meta("dead_unit_key", key)
	var col: int = idx % cols
	var row: int = idx / cols
	# G1: fill from the FAR (−Z) edge toward the near-third Ambush/Scout band. Rows 0..(safe) sit
	# behind the band; only a nearly full grid (rows past ~2/3 of the depth) overflows into it — the
	# lesser evil vs. parking off the tray. See _first_free_row_start / DEAD_SLOT_* constants.
	return Vector3(
		info.position.x - bounds.x / 2.0 + DEAD_SLOT_EDGE + float(col) * DEAD_SLOT_STEP,
		DEAD_SLOT_Y,
		info.position.z - bounds.y / 2.0 + DEAD_SLOT_EDGE + float(row) * DEAD_SLOT_STEP)


## Free the slot a revived model held so it can be reused (fixes the kill→revive→kill creep). When the
## model's unit has no dead models left, releases the unit's anchor so the block can be re-packed.
func _release_dead_slot(player_id: int, node: Node3D) -> void:
	if node == null or not node.has_meta("dead_slot"):
		return
	var idx: int = int(node.get_meta("dead_slot"))
	var key: String = str(node.get_meta("dead_unit_key", ""))
	node.remove_meta("dead_slot")
	if node.has_meta("dead_unit_key"):
		node.remove_meta("dead_unit_key")
	if army_trays.has(player_id) and is_instance_valid(army_trays[player_id]):
		var tray: Node3D = army_trays[player_id]
		var occupied: Dictionary = tray.get_meta("dead_slots", {})
		_free_slot_index(occupied, idx)
		tray.set_meta("dead_slots", occupied)
		var anchors: Dictionary = tray.get_meta("dead_unit_anchors", {})
		_release_unit_anchor(occupied, anchors, key)   # unit fully revived → free its block
		tray.set_meta("dead_unit_anchors", anchors)


## Allocate a slot for `unit_key`, grouping a unit's dead models into a contiguous block (G2). A new
## unit anchors at the first fully-free row; further deaths take the lowest free index at/after the
## anchor (row-major), so two units never interleave. `forced` >= 0 pins the slot (MP replay). Wraps to
## the lowest free index when the unit's rows are exhausted. `occupied` maps index → owning unit_key.
## Pure/static → unit-testable.
static func _alloc_unit_slot(occupied: Dictionary, anchors: Dictionary, unit_key: String, cols: int, capacity: int, forced: int = -1) -> int:
	var cap: int = maxi(capacity, 1)
	var idx: int
	if forced >= 0:
		idx = forced % cap
		if not anchors.has(unit_key):
			anchors[unit_key] = idx   # first pinned slot anchors the block (MP replay / save restore)
	else:
		var anchor: int
		if anchors.has(unit_key):
			anchor = int(anchors[unit_key])
		else:
			anchor = _first_free_row_start(occupied, cols, cap)
			anchors[unit_key] = anchor
		idx = anchor
		while idx < cap and occupied.has(idx):
			idx += 1
		if idx >= cap:   # unit's rows exhausted → lowest free anywhere (overflow)
			idx = 0
			while idx < cap and occupied.has(idx):
				idx += 1
			idx = idx % cap
	occupied[idx] = unit_key
	return idx


## First col-0 index of a fully-free row (so a new unit's block never overlaps another's), or the
## lowest free index when no whole row is free (overflow toward the band). Pure/static.
static func _first_free_row_start(occupied: Dictionary, cols: int, capacity: int) -> int:
	var c: int = maxi(cols, 1)
	var cap: int = maxi(capacity, 1)
	var row: int = 0
	while row * c < cap:
		var start: int = row * c
		var free: bool = true
		for k in range(start, mini(start + c, cap)):
			if occupied.has(k):
				free = false
				break
		if free:
			return start
		row += 1
	var i: int = 0
	while i < cap and occupied.has(i):
		i += 1
	return i % cap


## Release a slot index (mirror of _alloc_unit_slot). Pure/static → unit-testable.
static func _free_slot_index(occupied: Dictionary, idx: int) -> void:
	occupied.erase(idx)


## The block key a dead model groups under: the caller's unit_id when given, else the model's OWN unit
## (from its game_unit meta) so a whole unit always parks as one contiguous block regardless of the
## call site (J2), else the node's instance id (a lone block). Pure/static → unit-testable.
static func _dead_group_key(unit_id: String, node: Node3D) -> String:
	if not unit_id.is_empty():
		return unit_id
	var gu := UnitUtils.get_game_unit(node)
	if gu != null and not gu.unit_id.is_empty():
		return gu.unit_id
	return str(node.get_instance_id())


## Drop a unit's block anchor once none of its slots remain occupied (called on revive, so the block
## can be re-packed from scratch next time). Pure/static → unit-testable.
static func _release_unit_anchor(occupied: Dictionary, anchors: Dictionary, unit_key: String) -> void:
	if not unit_key.is_empty() and anchors.has(unit_key) and not occupied.values().has(unit_key):
		anchors.erase(unit_key)


## Clamp wounds to the pool, apply casualties (back rank first, AoF:R v3.5.1 p.9),
## re-rank the block and refresh the counter. Callers handle undo.
## Local edits broadcast once. Receiving a peer's
## counter and picks must pass false to avoid sending the state back.
## `said`: the rules core has logged this loss, and that line travels. The table that receives the counter logs none of its own.
## `keep_slots`: the survivors keep their places (the core has resolved the rank), and their poses travel after the counter.
func apply_regiment_wounds(regiment: Regiment, wounds_taken: int, picked = null, broadcast: bool = true, said := false,
		keep_slots := false) -> void:
	if regiment == null or regiment.game_unit == null or not is_instance_valid(regiment.tray):
		return
	var gu := regiment.game_unit as GameUnit
	var taken_before := regiment.wounds_taken
	var pool := _set_regiment_pool(regiment, wounds_taken, picked)
	var taken := regiment.wounds_taken
	if keep_slots:
		regiment.tray.release_absent_members()
		var members := RegimentTray.collect_members(gu)
		regiment.tray.measure_saved_slots(gu, members, true)
		regiment.tray.refresh_facing(members.nodes.size(), members.footprints)
	else:
		regiment.tray.reform_from_unit(gu)
	if broadcast and network_manager != null and network_manager.is_multiplayer_active():
		network_manager.broadcast_regiment_wounds(gu.unit_id, taken, regiment.picked, said)
		if keep_slots:
			RegimentTray.broadcast_poses(network_manager, gu.get_alive_models())
	if taken != taken_before and (broadcast or not said):
		regiment_wounds_applied.emit(gu.get_name(), taken - taken_before, pool - taken, pool)
	_spill_destroyed_transport(gu)


## Apply the host's casualty mask and counter. A snapshot already carries the exact formation.
func _set_regiment_pool(regiment: Regiment, wounds_taken: int, picked) -> int:
	var gu := regiment.game_unit as GameUnit
	var toughs := _regiment_toughs(gu)
	var pool := Regiment.pool_max(toughs)
	var taken := clampi(wounds_taken, 0, pool)
	if picked != null:   # `picked`: the core's picked models (`Regiment.picked`); null keeps the ones the regiment has
		regiment.picked = Regiment.picks_of(picked)
	var on_picks := 0
	for k in regiment.picked:
		on_picks += int(regiment.picked[k])
	if taken < on_picks:   # a revive below the picks: every wound is the pool's again
		regiment.picked = {}
	regiment.wounds_taken = taken
	gu.unit_properties["regiment_wounds_taken"] = taken
	var mask := Regiment.alive_mask_for_wounds(toughs, taken, regiment.picked)
	for i in range(gu.models.size()):
		var m := gu.models[i]
		var alive: bool = mask[i] if i < mask.size() else false
		var on_model: int = Regiment.wounds_on_model(toughs, taken, i, regiment.picked)
		m.is_alive = alive
		# wounds_current = tough - wounds_taken_on_this (0 when dead).
		m.wounds_current = maxi(maxi(int(toughs[i]), 1) - on_model, 0) if alive else 0
		set_model_alive_state(m.node, alive)  # visible + "deleted" meta + collision off when dead
	# Drive the wound token via the shared unit-boundary system (same visual language
	# as Fatigued/Shaken): the token sits on the Einheitenrand and shows the
	# wounds_taken count (counting UP). Hidden when taken == 0.
	if radial_menu_controller != null and radial_menu_controller.has_method("update_regiment_wound_token"):
		radial_menu_controller.update_regiment_wound_token(gu, taken)
	return pool


## Take one casualty on the selected regiment (wounds_taken += 1). Clamped to the
## pool; no-op at full casualties. Pushes an undoable RegimentWoundAction. Called from
## the regiment radial menu's "Casualty -" item. Returns the new wounds_taken.
func regiment_take_casualty(tray: RegimentTray) -> int:
	var regiment: Regiment = tray.get_meta("regiment") if tray.has_meta("regiment") else null
	if regiment == null or regiment.game_unit == null:
		return 0
	var gu := regiment.game_unit as GameUnit
	var pool := Regiment.pool_max(_regiment_toughs(gu))
	var from_taken: int = regiment.wounds_taken
	var to_taken: int = mini(from_taken + 1, pool)
	if to_taken == from_taken:
		return from_taken
	apply_regiment_wounds(regiment, to_taken)
	if undo_manager != null:
		var move_peer: int = network_manager.get_my_peer_id() if network_manager else 0
		undo_manager.push(UndoManager.RegimentWoundAction.new(regiment, from_taken, to_taken, self, network_manager, move_peer))
	return to_taken


## Revive one model on the selected regiment (wounds_taken -= 1). Clamped to 0;
## no-op at full strength. Pushes an undoable RegimentWoundAction. Called from the
## regiment radial menu's "Casualty +" item. Returns the new wounds_taken.
func regiment_revive_casualty(tray: RegimentTray) -> int:
	var regiment: Regiment = tray.get_meta("regiment") if tray.has_meta("regiment") else null
	if regiment == null or regiment.game_unit == null:
		return 0
	var from_taken: int = regiment.wounds_taken
	var to_taken: int = maxi(from_taken - 1, 0)
	if to_taken == from_taken:
		return from_taken
	apply_regiment_wounds(regiment, to_taken)
	if undo_manager != null:
		var move_peer: int = network_manager.get_my_peer_id() if network_manager else 0
		undo_manager.push(UndoManager.RegimentWoundAction.new(regiment, from_taken, to_taken, self, network_manager, move_peer))
	return to_taken


## The wound-pool readout for a regiment tray (remaining, pool_max), for menu labels.
func regiment_wound_readout(tray: RegimentTray) -> Dictionary:
	var regiment: Regiment = tray.get_meta("regiment") if tray.has_meta("regiment") else null
	if regiment == null or regiment.game_unit == null:
		return {"remaining": 0, "pool_max": 0}
	var gu := regiment.game_unit as GameUnit
	var pool := Regiment.pool_max(_regiment_toughs(gu))
	return {"remaining": pool - regiment.wounds_taken, "pool_max": pool}


## Before deployment or play, finish a visible drop synchronously. A build still fetching or
## assembling models cannot be fast-forwarded. Its caller must wait for the import to finish.
func settle_regiment_drops() -> bool:
	for drop: RegimentDrop in _regiment_drops.values():
		if drop.tween != null and drop.tween.is_valid():
			drop.tween.custom_step(TRAY_DROP_DURATION + 1.0)
			drop.tween.kill()
	return _regiment_drops.is_empty()


func _cancel_regiment_drop(player_id: int) -> void:
	var drop: RegimentDrop = _regiment_drops.get(player_id)
	if drop == null:
		return
	_regiment_drops.erase(player_id)
	if drop.tween != null:
		drop.tween.kill()
		drop.ended.emit()


## Animate tray and models dropping from above - smooth deceleration
func _animate_tray_drop(tray: Node3D, models: Array[Node3D], start_height: float, drop: RegimentDrop) -> void:
	if not is_instance_valid(tray):
		return
	# Position tray at elevated height
	tray.position.y = start_height

	# Create tween for smooth drop animation (fast start, gradual slowdown), bound to the tray so
	# freeing the tray (table clear/load/re-import) immediately invalidates it.
	var tween = create_tween()
	tween.bind_node(tray)
	tween.set_ease(Tween.EASE_OUT)
	tween.set_trans(Tween.TRANS_CUBIC)  # Smooth deceleration, no bounce

	# Animate tray dropping
	tween.tween_property(tray, "position:y", 0.0, TRAY_DROP_DURATION)
	if drop != null:
		# One parallel step finishes every descent before we reparent any model into its block.
		drop.tween = tween
		for model in models:
			if is_instance_valid(model):
				tween.parallel().tween_property(model, "global_position:y", 0.0, TRAY_DROP_DURATION)
		tween.finished.connect(drop.ended.emit)
		return
	_spawn_drop_tweens.append(tween)

	# Animate all models dropping together, each tween bound to its model node and validity-guarded.
	for model in models:
		if not is_instance_valid(model):
			continue
		var model_tween = create_tween()
		model_tween.bind_node(model)
		model_tween.set_ease(Tween.EASE_OUT)
		model_tween.set_trans(Tween.TRANS_CUBIC)  # Smooth deceleration, no bounce
		var target_y = 0.0
		model_tween.tween_property(model, "global_position:y", target_y, TRAY_DROP_DURATION)
		# Ensure final position is exactly at table surface (only if the model still exists)
		model_tween.tween_callback(func() -> void:
			if is_instance_valid(model):
				model.global_position.y = 0.0
		)
		_spawn_drop_tweens.append(model_tween)


## NML-1073 M0-4: run the spawn drop to its end RIGHT NOW. _animate_tray_drop lowers every model's
## global_position.y from TRAY_DROP_HEIGHT to 0 over TRAY_DROP_DURATION of WALL-CLOCK time, and the
## rules read that very y: SoloController.alive_positions feeds it into the core sight query's eye, whose
## sight line clears a blocker a millimetre earlier from a higher eye. A both-AI game opens well
## inside those 1.5 s, so two runs of the SAME seed found their models at different heights (golden
## row 83, measured on one machine: 12.2 mm in one run, 14.0 mm in the next) and the Heavy Exo-Suit
## shot a different unit — the first divergence of the golden corpus. state_digest() fingerprints
## only x/z, so nothing caught it. Settling first makes the standing height STATE, identical in every
## replica, instead of a sample of how fast the box got here. The drop still plays for a human game;
## only a caller that is about to READ positions as rules input settles it.
func settle_spawn_drop() -> void:
	settle_regiment_drops()
	for t in _spawn_drop_tweens:
		var tw := t as Tween
		if tw != null and tw.is_valid():
			tw.custom_step(TRAY_DROP_DURATION + 1.0)   # runs the final callback: y == exactly 0.0
			tw.kill()
	_spawn_drop_tweens.clear()


## Abort both building and dropping before clearing or reloading.
func cancel_spawn_drop() -> void:
	table_generation += 1
	if network_manager != null:
		network_manager.call_off_builds()
	for player_id in _regiment_drops.keys():
		_cancel_regiment_drop(player_id)
	for t in _spawn_drop_tweens:
		var tw := t as Tween
		if tw != null and tw.is_valid():
			tw.kill()
	_spawn_drop_tweens.clear()


## Create an army tray beside the table for a player
func _create_army_tray(player_id: int, army_name: String, player_color: Color) -> Node3D:
	# Remove existing tray for this player
	if army_trays.has(player_id) and is_instance_valid(army_trays[player_id]):
		army_trays[player_id].queue_free()

	var tray_info = _get_tray_position_and_bounds(player_id)
	var tray_pos = tray_info.position
	var tray_size = tray_info.bounds

	# Create tray container
	var tray = StaticBody3D.new()
	tray.name = "ArmyTray_Player%d" % player_id

	# Tray surface (slightly raised platform)
	var tray_mesh = BoxMesh.new()
	tray_mesh.size = Vector3(tray_size.x, 0.01, tray_size.y)

	var tray_instance = MeshInstance3D.new()
	tray_instance.mesh = tray_mesh
	tray_instance.position.y = -0.005

	var tray_material = StandardMaterial3D.new()
	tray_material.albedo_color = player_color.darkened(0.6)
	tray_material.roughness = 0.8
	tray_instance.material_override = tray_material

	tray.add_child(tray_instance)

	# Tray border
	var border_color = player_color.darkened(0.3)
	_add_tray_border(tray, tray_size, border_color)

	# Ambush/Scout staging band (representation only). Built here — intrinsic to every tray —
	# so it survives ALL reconstruction paths (live MP receive, late-joiner state-sync, .nml
	# load), not just the importer's spawn_army (issue #76). Parented under the tray, so it
	# inherits the build-time hide and rides the _animate_tray_drop tween.
	_add_ambush_scout_band(tray, tray_size, border_color)

	# The tray's name tag on the far (-Z) edge, outside the plate so it never sits under the staged
	# minis (maintainer test f-trays, 26.10.2026). Parented under the tray: every reconstruction path
	# (import, .nml load, late join) gets it, and it rides the drop tween and the build-time hide.
	var name_tag := build_tray_group_header(tray, army_name)
	name_tag.name = "ArmyNameLabel"
	name_tag.font_size = int(BAND_LABEL_FONT_SIZE * 1.5)
	name_tag.position = Vector3(-tray_size.x / 2.0 + 0.012, BAND_LABEL_Y, -tray_size.y / 2.0 - 0.012)

	# Army name label (as 3D text or just metadata for now)
	tray.set_meta("army_name", army_name)
	tray.set_meta("player_id", player_id)
	tray.set_meta("tray_size", tray_size)
	# Right-clickable (a dedicated group, NOT "selectable" so it isn't drag-selected) so the tray
	# menu can offer "Return destroyed units" — a fully-wiped unit has no clickable model of its own.
	tray.add_to_group("army_tray")

	# Collision for tray surface
	var collision = CollisionShape3D.new()
	var shape = BoxShape3D.new()
	shape.size = Vector3(tray_size.x, 0.02, tray_size.y)
	collision.shape = shape
	collision.position.y = -0.01
	tray.add_child(collision)

	# Add to scene tree BEFORE setting global_position
	object_manager.get_parent().add_child(tray)
	tray.global_position = tray_pos
	var style := preload("res://scripts/visual/army_tray_style.gd").new()
	style.name = "ArmyTrayStyle"
	tray.add_child(style)
	style.setup(tray_size, player_color)

	army_trays[player_id] = tray
	return tray


## Add border around tray
func _add_tray_border(tray: Node3D, tray_size: Vector2, border_color: Color) -> void:
	var border_height = 0.02
	var border_width = 0.01

	var border_material = StandardMaterial3D.new()
	border_material.albedo_color = border_color
	border_material.roughness = 0.7

	# Four sides
	var positions = [
		Vector3(0, border_height / 2, -tray_size.y / 2),  # Front
		Vector3(0, border_height / 2, tray_size.y / 2),   # Back
		Vector3(-tray_size.x / 2, border_height / 2, 0),  # Left
		Vector3(tray_size.x / 2, border_height / 2, 0),   # Right
	]

	var sizes = [
		Vector3(tray_size.x, border_height, border_width),
		Vector3(tray_size.x, border_height, border_width),
		Vector3(border_width, border_height, tray_size.y),
		Vector3(border_width, border_height, tray_size.y),
	]

	for i in range(4):
		var border_mesh = BoxMesh.new()
		border_mesh.size = sizes[i]

		var border_instance = MeshInstance3D.new()
		border_instance.mesh = border_mesh
		border_instance.material_override = border_material
		border_instance.position = positions[i]
		tray.add_child(border_instance)
		PhotoView.mark(border_instance)


## Add the Ambush/Scout deployment band to a tray. Reserves the tray's near (-Z) third, split at
## the centre into Ambush-LEFT / Scout-RIGHT by a thin divider, with two translucent tint quads
## and two flat, bird's-eye-readable labels. All nodes are parented UNDER `tray` so they inherit
## its build-time hide and ride the _animate_tray_drop tween. Representation only — no rules.
## `bounds` is the tray's (width, depth) in metres; the tray is an axis-aligned square at origin.
func _add_ambush_scout_band(tray: Node3D, bounds: Vector2, divider_color: Color) -> void:
	if tray == null or not is_instance_valid(tray):
		return

	# Tray-local band geometry. Band sits at the NEAR (+Z) edge — the "bottom" of the tray — so it
	# doesn't overlap the main packer, which fills from the -Z edge.
	var band_depth: float = bounds.y * BAND_DEPTH_FRACTION
	var band_z_min: float = bounds.y / 2.0 - band_depth
	var band_z_mid: float = band_z_min + band_depth / 2.0
	var half_w: float = bounds.x / 2.0
	var ambush_center_x: float = -bounds.x / 4.0  # LEFT half centre
	var scout_center_x: float = bounds.x / 4.0  # RIGHT half centre

	# (a) Two translucent half-quads (PlaneMesh + unshaded alpha), one tint per half.
	_add_band_tint_quad(tray, Vector2(half_w, band_depth),
		Vector3(ambush_center_x, BAND_TINT_Y, band_z_mid), BAND_AMBUSH_TINT)
	_add_band_tint_quad(tray, Vector2(half_w, band_depth),
		Vector3(scout_center_x, BAND_TINT_Y, band_z_mid), BAND_SCOUT_TINT)

	# (b) Thin centre divider spanning the band depth (matches the tray-border box style).
	var divider_mesh := BoxMesh.new()
	divider_mesh.size = Vector3(BAND_DIVIDER_WIDTH, BAND_DIVIDER_HEIGHT, band_depth)
	var divider_material := StandardMaterial3D.new()
	divider_material.albedo_color = divider_color
	divider_material.roughness = 0.7
	var divider_instance := MeshInstance3D.new()
	divider_instance.name = "AmbushScoutDivider"
	divider_instance.mesh = divider_mesh
	divider_instance.material_override = divider_material
	divider_instance.position = Vector3(0.0, BAND_DIVIDER_Y, band_z_mid)
	tray.add_child(divider_instance)
	PhotoView.mark(divider_instance)

	# (c) Two small flat labels anchored BOTTOM-LEFT in each half (fixed orientation, no camera-follow).
	# Bottom (the near +Z edge) so they clear the minis, which fill the band from the inner (-Z) edge.
	# "Left" = each half's -X edge (Scout's left edge is the centre divider).
	var label_pad: float = 0.012
	var band_z_max: float = bounds.y / 2.0
	var label_z: float = band_z_max - label_pad
	_add_band_label(tray, "Ambush", Vector3(-bounds.x / 2.0 + label_pad, BAND_LABEL_Y, label_z))
	_add_band_label(tray, "Scout", Vector3(label_pad, BAND_LABEL_Y, label_z))


## One translucent, unshaded, double-sided band tint quad parented under `tray` (tray-local pos).
## render_priority keeps it above the tray plate/border so it never z-flips on orbit (issue #71).
func _add_band_tint_quad(tray: Node3D, size: Vector2, local_pos: Vector3, color: Color) -> void:
	var plane_mesh := PlaneMesh.new()
	plane_mesh.size = size

	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.render_priority = BAND_RENDER_PRIORITY

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "AmbushScoutTint"
	mesh_instance.mesh = plane_mesh
	mesh_instance.material_override = material
	mesh_instance.position = local_pos
	tray.add_child(mesh_instance)
	PhotoView.mark(mesh_instance)


## One small flat band label parented under `tray` (tray-local pos). Lies flat (billboard off, -90°
## about X) with a FIXED orientation (no camera-follow), anchored at its bottom-left, with a dark outline.
func _add_band_label(tray: Node3D, text: String, local_pos: Vector3) -> Label3D:
	var label := build_tray_group_header(tray, text)   # the shared flat-tag language (issue #340)
	label.name = "AmbushScoutLabel_%s" % text
	label.position = local_pos
	return label


## True if `unit` carries the literal special rule `rule` (e.g. "Scout"/"Ambush"). These rules are
## unrated, but may import with a trailing "(...)", so compare the base name only — mirroring the
## buff_tokens_from_rules normalization. Static so callers can probe without an instance.
static func _unit_has_rule(unit, rule: String) -> bool:
	if unit == null:
		return false
	for raw in unit.special_rules:
		if str(raw).split("(")[0].strip_edges() == rule:
			return true
	return false


## D7: whether the tray stages `unit` in its Ambush lane, before any GameUnit exists: the rules core's reserve claim
## (`NmlCore.reserve_claim`) over the unit's rule names, its imported game system and the army's faction. Rapid Ambush
## ("Counts as having Ambush") is held in reserve, so it stages there too.
static func _tray_stages_as_ambush(unit: OPRApiClient.OPRUnit, army: OPRApiClient.OPRArmy) -> bool:
	if unit == null:
		return false
	return bool(SoloController.reserve_claim_of_profile({"special_rules": Array(unit.special_rules),
		"game_system": RulesRegistry.normalize_system(unit.game_system),
		"faction_folder": army.faction_folder if army != null else ""})["reserve"])


# === Issue #340: the off-table tray grouped by arrival class (pure presentation) ===

## The tray's staged units group by arrival class in this FIXED order, one live-count header per
## class. Every rebuild re-reads the classes from the per-row flags the game already keeps
## (ambush_reserve / embarked_in / reinforcement_due_round / the Scout rule) — no persistent
## grouping state, so a unit whose class changes mid-game re-slots on the next rebuild. Headers
## are plain flat Label3Ds (the band-label language): no collider, never selectable, so selection,
## drag and ghost flows keep targeting unit rows only and MP replays + the AI twin never see the
## grouping. The sort is the tray LIST (plan order drives the header slots); parked block slots
## are untouched — their indices are MP-replay state (forced parking), a pure presentation must
## not re-pack them.
const TRAY_GROUP_CLASSES: Array[String] = ["Ambush", "Scout", "Transport cargo", "Reinforcement"]


## The arrival class of `gu` by its per-row flags — "" when it is not staged off-table. `gu` must
## be a live GameUnit (the tray's resident loop filters before this). First match wins:
## Reinforcement (a due copy outranks all), Transport cargo (S1.5: cargo is never an independent
## reserve), Ambush reserve, then a Scout carrier. Pure/static → unit-testable.
static func arrival_class_of(gu: GameUnit) -> String:
	if int(gu.unit_properties.get("reinforcement_due_round", -1)) > 0:
		return "Reinforcement"
	if gu.unit_properties.has("embarked_in"):
		return "Transport cargo"
	if SoloController.unit_in_reserve(gu):
		return "Ambush"
	if gu.has_special_rule("Scout"):
		return "Scout"
	return ""


## The grouped tray plan for `units`: one entry per NON-EMPTY class, in the fixed class order,
## each class's rows in a stable secondary sort on the existing row key (the unit_id the parking
## grid already groups blocks by). Pure/static → unit-testable.
static func tray_group_plan(units: Array) -> Array:
	var grouped := {}
	for cls in TRAY_GROUP_CLASSES:
		grouped[cls] = []
	for u in units:
		var cls := arrival_class_of(u as GameUnit)
		if not cls.is_empty():
			(grouped[cls] as Array).append(u)
	var plan: Array = []
	for cls in TRAY_GROUP_CLASSES:
		var rows: Array = grouped[cls]
		if rows.is_empty():
			continue
		rows.sort_custom(func(a, b): return (a as GameUnit).unit_id < (b as GameUnit).unit_id)
		plan.append({"class": cls, "count": rows.size(), "rows": rows})
	return plan


## One group header's plain label with its live count ("Ambush — 3"). Static → unit-testable.
static func tray_group_label(cls: String, count: int) -> String:
	return "%s — %d" % [cls, count]


## The flat tray tag the band labels and the group headers share (issue #340): flat, fixed
## orientation, dark outline — and NO collider, in NO group, so a header is never selectable and
## a click can only ever land on a unit row. Static → unit-testable.
static func build_tray_group_header(tray: Node3D, text: String) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.billboard = BaseMaterial3D.BILLBOARD_DISABLED  # lie flat on the tray
	label.font_size = BAND_LABEL_FONT_SIZE
	label.outline_size = BAND_LABEL_OUTLINE_SIZE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	label.outline_modulate = BAND_LABEL_OUTLINE_COLOR
	label.pixel_size = BAND_LABEL_PIXEL_SIZE
	label.rotation_degrees = Vector3(-90.0, 0.0, 0.0)  # flat, fixed orientation (no camera-follow)
	tray.add_child(label)
	PhotoView.mark(label)
	return label


## Rebuild the tray's arrival-class grouping for `player_id`: re-classify every staged unit from
## its flags and refresh the flat group headers along the tray's near edge, one slot per class in
## the fixed order. Safe to call any time; a no-op without a tray.
func rebuild_tray_groups(player_id: int) -> void:
	if not army_trays.has(player_id) or not is_instance_valid(army_trays[player_id]):
		return
	var residents: Array = []
	for u in get_game_units_for_player(player_id):
		if SoloController.combined_alive(u as GameUnit) <= 0:
			continue
		var cls := arrival_class_of(u as GameUnit)
		if cls.is_empty() or (cls == "Scout" and not _anchor_off_table(u as GameUnit)):
			continue   # a deployed Scout carrier stands ON the table — never a tray resident
		residents.append(u)
	var plan: Array = tray_group_plan(residents)
	var tray: Node3D = army_trays[player_id]
	for child in tray.get_children():
		if str(child.name).begins_with("TrayGroupHeader"):
			tray.remove_child(child)
			child.queue_free()
	var bounds: Vector2 = _get_tray_position_and_bounds(player_id).bounds
	var gi := 0
	for g in plan:
		var label := _add_band_label(tray, tray_group_label(str(g["class"]), int(g["count"])),
			Vector3(-bounds.x / 2.0 + 0.024 + (bounds.x - 0.024) / 4.0 * float(gi),
				BAND_LABEL_Y, bounds.y / 2.0 - 0.012))
		label.name = "TrayGroupHeader_%s" % str(g["class"])
		gi += 1


## Does `gu`'s alive anchor stand OFF the table (i.e. on its tray)? Same standard as main.gd's
## deployment gate, table-rect based. A destroyed unit has no anchor and reads as off-table.
func _anchor_off_table(gu: GameUnit) -> bool:
	if table == null:
		return true
	var pts: Array = []
	for m in gu.get_alive_models():
		var node: Node3D = (m as ModelInstance).node
		if node != null and is_instance_valid(node):
			pts.append(node.global_position)
	if pts.is_empty():
		return true
	var c: Vector3 = MoveIntent.anchor_of(pts)
	var half: Vector2 = Vector2(table.table_size.x, table.table_size.y) * (0.3048 / 2.0)
	return not Rect2(-half, half * 2.0).has_point(Vector2(c.x, c.z))


## Get tray position and bounds based on player ID and table size
func _get_tray_position_and_bounds(player_id: int) -> Dictionary:
	# Get table size (default 4x4 feet)
	var table_size_feet = Vector2(4, 4)
	if table and table.get("table_size"):
		table_size_feet = table.table_size

	var table_size_m = table_size_feet * FEET_TO_METERS

	# Fixed tray size: 32x32 inches
	var tray_size_m = TRAY_SIZE_INCHES * INCHES_TO_METERS  # ~0.81m

	var pos = Vector3.ZERO
	var bounds = Vector2(tray_size_m, tray_size_m)  # Square tray

	var side = TRAY_SIDES.get(player_id, "left")

	match side:
		"left":
			pos.x = -table_size_m.x / 2 - TRAY_MARGIN - tray_size_m / 2
			pos.z = 0
		"right":
			pos.x = table_size_m.x / 2 + TRAY_MARGIN + tray_size_m / 2
			pos.z = 0
		"front":
			pos.x = 0
			pos.z = -table_size_m.y / 2 - TRAY_MARGIN - tray_size_m / 2
		"back":
			pos.x = 0
			pos.z = table_size_m.y / 2 + TRAY_MARGIN + tray_size_m / 2

	return {"position": pos, "bounds": bounds}


## The unit's OPR-suggested base long axis in mm — the baseline a per-model Tough upgrade enlarges.
func _unit_base_long_mm(unit: OPRApiClient.OPRUnit) -> int:
	return int(max(unit.base_width_mm, unit.base_depth_mm)) if (unit.base_is_oval or unit.base_is_square) else unit.base_size_round


## Long axis in mm per slot. The equipment distribution also supplies the explicit
## dimensions of individual carriers for spawning, keyed by zero-based model index.
func _model_base_longs(unit: OPRApiClient.OPRUnit, item_bases: Dictionary = {}) -> Array:
	var loadout := EquipmentDistributor.build_loadout(unit)
	var toughs := EquipmentDistributor.per_model_toughs(unit.size, loadout, unit.special_rules, item_bases, str(unit.game_system))
	var unit_base_long := _unit_base_long_mm(unit)
	var out: Array = []
	for i in range(unit.size):
		if item_bases.has(i):
			out.append(item_bases[i]["base_size_round"])
		else:
			out.append(model_base_long_mm(unit_base_long, int(toughs[i]), unit.base_stock_tough))
	return out


## The army-import row layout: one model per position, left to right from `spawn_pos`. Plain units keep
## the original fixed diameter spacing (byte-for-byte unchanged); a unit with a different carrier base
## switches to edge-to-edge spacing so the bigger model sits clear.
func _row_layout_positions(unit: OPRApiClient.OPRUnit, spawn_pos: Vector3) -> Array:
	var edge_gap := BASE_EDGE_GAP_M
	var spacing := unit.get_base_diameter_meters() + edge_gap
	var unit_base_long := _unit_base_long_mm(unit)
	var model_longs := _model_base_longs(unit)
	var mixed_bases := false
	for ml in model_longs:
		if int(ml) != unit_base_long:
			mixed_bases = true
	var out: Array = []
	var cursor_x := spawn_pos.x
	for i in range(unit.size):
		if mixed_bases:
			if i > 0:
				cursor_x += (int(model_longs[i - 1]) * 0.5 + int(model_longs[i]) * 0.5) * 0.001 + edge_gap
			out.append(Vector3(cursor_x, spawn_pos.y, spawn_pos.z))
		else:
			out.append(Vector3(spawn_pos.x + i * spacing, spawn_pos.y, spawn_pos.z))
	return out


## Build one unit's model NODES at the given world positions and hang them under object_manager with
## the full contract every downstream system reads: slot-namespaced network_id, the four groups
## (selectable / miniature / opr_unit / unit), and the opr_unit / opr_player_id metas. Shared by the
## army-import spawner and the runtime factory, so a runtime-created unit can never drift from an
## imported one. Stops at the shorter of `unit.size` and `positions.size()`.
func _build_unit_model_nodes(unit: OPRApiClient.OPRUnit, faction_folder: String, player_color: Color,
		name_suffix: String, player_id: int, positions: Array) -> Array[Node3D]:
	var models: Array[Node3D] = []
	if object_manager == null:
		push_warning("OPRArmyManager: no object_manager — cannot build unit models")
		return models
	# Per-model loadout labels → pre-baked variant model resolution (I2). The mount upgrade is folded
	# into the carrier (model 0) so it contributes a variant slug like any weapon (a composed mount bake
	# resolves as `<hero>#<weapon>+<mountslug>`); mountless units are byte-unchanged.
	var labels_per_model := _model_labels_for_unit(unit, faction_folder)
	var item_bases := {}
	var model_longs := _model_base_longs(unit, item_bases)

	# Mount/vehicle upgrade (Combat Bike, ...): fuzzy-pick a faction mount GLB once for the leader
	# model (model 0). "" when the unit has no mount or no matching faction GLB (keeps the foot model).
	var mount_glb: String = _find_mount_glb_name(unit.mount_name, faction_folder)
	for i in range(mini(unit.size, positions.size())):
		var model_pos: Vector3 = positions[i]
		var carrier := unit
		if item_bases.has(i):
			carrier = unit.duplicate_unit()
			for field in item_bases[i]:
				carrier.set(field, item_bases[i][field])
		# Model resolution order (go-live): pre-baked loadout VARIANT first — a composed mount bake
		# (`<hero>#<weapon>+<mountslug>`) resolves here because the mount folds a slug into the carrier's
		# labels — then, ONLY for the mount carrier (model 0) when no variant key matched, the OLD fuzzy
		# faction-mount GLB (keeps GF bikes + factions without composed mount bakes on their mount).
		var is_mount: bool = i == 0 and not unit.mount_name.is_empty()
		var mglb: String = _spawn_model_name(unit, labels_per_model, i, faction_folder, mount_glb if is_mount else "")
		# A slug was derived but neither a variant bake nor a mount replaced it → base fallback (rare; E6).
		if mglb.is_empty() and model_library != null and not model_library.variant_slug(labels_per_model[i], faction_folder).is_empty():
			_variant_missing_count += 1
		if is_mount and mglb.is_empty() and model_library != null and not unit.mount_base.is_empty():
			_mount_fallback_count += 1
			push_warning("OPRArmyManager: mount '%s' on '%s' (%s) has no mounted model; keeping foot model" % [
				unit.mount_name, unit.name, faction_folder])
		var model = _create_unit_model(carrier, player_color, name_suffix, faction_folder, model_longs[i], mglb, is_mount)
		if model:
			# Assign a slot-namespaced network_id for multiplayer position sync (no
			# cross-army collision regardless of import order).
			model.set_meta("network_id", _next_owned_net_id(player_id))

			object_manager.add_child(model)
			model.global_position = model_pos

			# Add to groups
			model.add_to_group("selectable")
			model.add_to_group("miniature")  # Required for measurement
			model.add_to_group("opr_unit")
			model.add_to_group("unit")

			# Store the OPRUnit on the model — still read by save_manager.gd for .nml restore
			model.set_meta("opr_unit", unit)
			model.set_meta("opr_player_id", player_id)

			models.append(model)
	return models


## Spawn a single unit with all its models
func _spawn_unit(unit: OPRApiClient.OPRUnit, spawn_pos: Vector3, player_color: Color, name_suffix: String = "", player_id: int = 1, army: OPRApiClient.OPRArmy = null) -> Array[Node3D]:
	# Get faction folder for GLB model lookup
	var faction_folder = army.faction_folder if army else ""
	var models: Array[Node3D] = _build_unit_model_nodes(unit, faction_folder, player_color, name_suffix,
		player_id, _row_layout_positions(unit, spawn_pos))

	# NEW: Create GameUnit wrapper with ModelInstances
	if not models.is_empty():
		var typed_models: Array[Node3D] = []
		typed_models.assign(models)
		var rule_descriptions: Dictionary = army.rule_descriptions if army else {}
		var game_unit = EquipmentDistributor.create_from_opr_unit(unit, typed_models, player_id, rule_descriptions)

		# Store mappings
		unit_to_game_unit[unit] = game_unit
		game_units[game_unit.unit_id] = game_unit

		# Store name suffix and faction folder on GameUnit (needed for save/load)
		game_unit.unit_properties["display_suffix"] = name_suffix
		game_unit.unit_properties["faction_folder"] = faction_folder

		# Store import positions on ModelInstances (for Sort Table reset).
		# Capture the resting height (table surface, y=0), NOT the elevated
		# TRAY_DROP_HEIGHT the models currently sit at before _animate_tray_drop
		# lowers them - otherwise Sort Table would restore them in mid-air.
		for i in range(game_unit.models.size()):
			var model_instance = game_unit.models[i]
			if model_instance and model_instance.node and is_instance_valid(model_instance.node):
				var resting_pos: Vector3 = model_instance.node.global_position
				resting_pos.y = 0.0
				model_instance.import_position = resting_pos
				model_instance.import_rotation = model_instance.node.rotation

	return models


# === Runtime unit factory =====================================================================
# Until now a unit could only come into existence during army IMPORT (_spawn_unit, reachable only
# with a parsed OPRApiClient.OPRUnit and an OPRArmy) or be rebuilt from a save
# (create_model_from_properties, visuals only — no GameUnit, no mappings). Rules that CREATE a unit
# mid-game (Reinforcement, and the Spawn/Split family behind it) had nowhere to go. This is that
# door: one call, everything registered, no half-built unit anywhere.

## A unit created mid-game landed in the world. Emitted AFTER every mapping is in place, so a
## listener may immediately look the unit up by id. main.gd hangs the HUD work off this (the unit
## dock only ever rebuilt on army_spawned, so a runtime unit was invisible without it).
signal runtime_unit_created(game_unit: GameUnit, origin: String)

## Create a fully-fledged unit at runtime and put it on the table.
##
## `profile` describes WHAT to build:
##   "opr_unit"          OPRApiClient.OPRUnit — required. The caller owns it; pass an INDEPENDENT
##                       instance (OPRUnit.duplicate_unit()) whenever it derives from a live unit,
##                       or the two share special_rules/weapons and mutating one mutates the other.
##   "faction_folder"    String — drives GLB/ctex resolution. "" falls back to the player's army.
##   "rule_descriptions" Dictionary — army-level rule texts; "" / missing falls back to the session map.
##   "display_suffix"    String — the " (2)" disambiguator shown on the card and in node names.
##   "player_color"      Color — optional; defaults to the player's army colour.
##   "origin_round", "activated" — initial state approved for Spawn and Split before publishing the unit.
## `positions` are world positions, one per model, in model order. Fewer positions than the unit's
## size builds a SMALLER unit (the caller decides what to do about the difference — Reinforcement
## forfeits the rest with a log line). `origin` is a provenance stamp ("reinforcement" / "split" /
## "spawn") that rides in unit_properties together with the round it was created in.
##
## Returns the new GameUnit, or null when nothing could be built.
func create_runtime_unit(profile: Dictionary, player_id: int, positions: Array, origin: String) -> GameUnit:
	var unit: OPRApiClient.OPRUnit = profile.get("opr_unit") as OPRApiClient.OPRUnit
	if unit == null:
		push_warning("OPRArmyManager.create_runtime_unit: profile has no opr_unit")
		return null
	if positions.is_empty():
		push_warning("OPRArmyManager.create_runtime_unit: no positions for '%s'" % unit.name)
		return null
	if object_manager == null:
		push_warning("OPRArmyManager.create_runtime_unit: no object_manager")
		return null

	var army: OPRApiClient.OPRArmy = armies.get(player_id)
	var faction_folder: String = str(profile.get("faction_folder", ""))
	if faction_folder.is_empty() and army != null:
		faction_folder = army.faction_folder
	var descriptions: Dictionary = profile.get("rule_descriptions", {}) as Dictionary
	if descriptions.is_empty():
		descriptions = (army.rule_descriptions if army != null else rule_descriptions)
	var name_suffix: String = str(profile.get("display_suffix", ""))
	var player_color: Color = profile.get("player_color", army_color(player_id, Color.GRAY))

	# The model nodes go through the SAME builder the army import uses: identical variant/ctex/mount
	# resolution, identical network_id namespacing, identical groups + metas. That sameness is the
	# whole point — save/load and MP read those and cannot tell the two paths apart.
	var models: Array[Node3D] = _build_unit_model_nodes(unit, faction_folder, player_color,
		name_suffix, player_id, positions)
	if models.is_empty():
		push_warning("OPRArmyManager.create_runtime_unit: no models built for '%s'" % unit.name)
		return null

	var game_unit: GameUnit = EquipmentDistributor.create_from_opr_unit(unit, models, player_id, descriptions)
	game_unit.unit_properties["display_suffix"] = name_suffix
	game_unit.unit_properties["faction_folder"] = faction_folder
	# Provenance: which rule put this unit on the table, and when. Rides in unit_properties, so it
	# survives save/load and the MP unit payload without a schema of its own.
	game_unit.unit_properties["origin"] = origin
	game_unit.unit_properties["origin_round"] = profile.get("origin_round", current_round)
	game_unit.is_activated = profile.get("activated", game_unit.is_activated)

	# Every mapping the import path fills — _spawn_unit fills two of them, spawn_army() the other
	# three. A runtime unit that misses any of these is a half-citizen: invisible to the dock,
	# dropped by the save, or leaked when the army is cleared.
	unit_to_game_unit[unit] = game_unit
	game_units[game_unit.unit_id] = game_unit
	var typed_models: Array[Node3D] = []
	typed_models.assign(models)
	unit_to_models[unit] = typed_models
	for model in models:
		model_to_unit[model] = unit
		model.set_meta("unit_suffix", name_suffix)
	# Join the owner's army so the unit is listed with it. The table-reset teardown is clear_all(),
	# which frees the models through unit_to_models.
	if army != null and not army.units.has(unit):
		army.units.append(unit)

	# Where "Sort Table" puts it back: its arrival spot, at table height.
	for model_instance in game_unit.models:
		if model_instance != null and model_instance.node != null and is_instance_valid(model_instance.node):
			var resting_pos: Vector3 = model_instance.node.global_position
			resting_pos.y = 0.0
			model_instance.import_position = resting_pos
			model_instance.import_rotation = model_instance.node.rotation

	# Multiplayer: the peer-side channel is built separately — call it only when it exists, so this
	# path stays usable (and testable) without it.
	if network_manager != null and network_manager.has_method("broadcast_unit_created"):
		network_manager.call("broadcast_unit_created", game_unit, origin)

	runtime_unit_created.emit(game_unit, origin)
	return game_unit


## Use the Tough estimate only for missing recommendations or an unbased carrier
## whose wounds exceed the stock rating covered by the book. Dimensions in mm.
static func model_base_long_mm(unit_base_long_mm: int, model_tough: int, stock_tough: int = 0) -> int:
	if model_tough <= stock_tough:
		return unit_base_long_mm
	return maxi(unit_base_long_mm, OPRApiClient._base_size_from_tough(model_tough))


## MEAN base radius (metres) of a model for its LOOK (aura rings, pips, a town's clear zone): round bases their real
## radius, ovals their mean semi-axis, half a 32 mm base without unit data. Not a rules shape: sight and distance read
## the circumscribing `SoloController.model_base_radius_m` and the core's heights.
static func mean_base_radius_m(model: ModelInstance) -> float:
	if model == null or model.unit == null:
		return 0.016
	var game_unit = model.unit
	if game_unit.unit_properties == null:
		return 0.016
	var props := model_base_props(game_unit.unit_properties, model)
	if props.get("base_is_oval", false):
		var width_mm: float = props.get("base_width_mm", 32)
		var depth_mm: float = props.get("base_depth_mm", 32)
		return (width_mm + depth_mm) / 4.0 * 0.001
	return float(props.get("base_size_round", 32)) / 2.0 * 0.001


## Resolve the same carrier dimensions used for spawn, including an item's own shape.
static func model_base_props(props: Dictionary, model: ModelInstance) -> Dictionary:
	if model == null or not model.properties:
		return props
	if model.properties.has("item_base"):
		return props.merged(model.properties["item_base"], true)
	return effective_base_props(props, int(model.properties.get("tough", 0)))


## Returns a copy of `props` with the base dimensions scaled up to the per-model Tough-enlarged
## base (never shrinks). Tokens / measuring / range rings call this so they anchor to a model's
## ACTUAL (enlarged) base, not the unit-suggested one — while the model MESH stays natural-sized.
## Returns the same dict unchanged when no enlargement applies.
static func effective_base_props(props: Dictionary, model_tough: int) -> Dictionary:
	if model_tough <= 0 or props.is_empty():
		return props
	var is_oval: bool = props.get("base_is_oval", false) or props.get("base_is_square", false)
	var natural_long: int = int(maxi(int(props.get("base_width_mm", 0)), int(props.get("base_depth_mm", 0)))) if is_oval else int(props.get("base_size_round", 0))
	if natural_long <= 0:
		return props
	var effective: int = model_base_long_mm(natural_long, model_tough, int(props.get("base_stock_tough", 0)))
	if effective <= natural_long:
		return props
	var copy: Dictionary = props.duplicate()
	if is_oval:
		var ratio := float(effective) / float(natural_long)
		copy["base_width_mm"] = float(props.get("base_width_mm", 0)) * ratio
		copy["base_depth_mm"] = float(props.get("base_depth_mm", 0)) * ratio
	copy["base_size_round"] = effective
	return copy


## Build and attach a model's "perfectly based" base: a terrain-projected top (a live window onto
## the battlefield ground under the model), a black slightly-beveled rim, and — for SOLO models only
## (units of one / loose single models) — a player-coloured affiliation ring (the one-model
## equivalent of a multi-model unit's boundary rubberband). The terrain-top material is the table's
## shared one (kept current across biome/size changes); the rim/ring materials are shared/cached in
## BaseDecor. Shared by both the import path and the save/load restore path.
func _build_model_base(wrapper: Node3D, base_is_oval: bool, base_is_square: bool, base_width: float,
		base_depth: float, base_radius: float, player_color: Color, is_solo: bool) -> void:
	var top_material: Material = null
	if table != null and table.has_method("get_base_top_material"):
		top_material = table.get_base_top_material()
	var base_node := BaseDecor.build_base(base_is_oval, base_is_square, base_width, base_depth,
		base_radius, player_color, is_solo, top_material)
	wrapper.add_child(base_node)


func _create_unit_model(unit: OPRApiClient.OPRUnit, player_color: Color, name_suffix: String = "", faction_folder: String = "", base_long_override_mm: int = 0, model_name_override: String = "", is_mount: bool = false) -> StaticBody3D:
	var wrapper = StaticBody3D.new()
	wrapper.collision_layer = MINIATURE_COLLISION_LAYER
	wrapper.collision_mask = GROUND_COLLISION_LAYER
	var display_name = unit.name + name_suffix
	wrapper.name = "OPR_%s" % display_name.replace(" ", "_")

	# Get base dimensions from Army Forge
	var base_is_oval = unit.base_is_oval
	var base_width = unit.base_width_mm * 0.001  # mm to meters (perpendicular to facing)
	var base_depth = unit.base_depth_mm * 0.001  # mm to meters (in facing direction / "north")
	var base_radius = unit.get_base_radius_meters()  # For body scaling

	# Per-model base: a weapon-team / Tough upgrade enlarges THIS model's base (never shrinks).
	# Computed before the mesh so mesh/GLB-fit/collision all read the corrected dims.
	# Natural base = the unit's OPR-suggested size. The model mesh is fitted to THIS, never to the
	# Tough-enlarged base — otherwise enlarging the base scale-creeps the character (the base grows,
	# the model should not). The enlarged base only drives the ring/collision (and tokens/measuring,
	# which re-derive it from Tough).
	var natural_base_long_mm: int = int(max(unit.base_width_mm, unit.base_depth_mm)) if (base_is_oval or unit.base_is_square) else unit.base_size_round
	var natural_base_short_mm: int = int(min(unit.base_width_mm, unit.base_depth_mm)) if (base_is_oval or unit.base_is_square) else unit.base_size_round
	var fit_to_base: bool = unit.base_from_tough
	var base_long_mm: int = natural_base_long_mm
	if base_long_override_mm > base_long_mm:
		var ratio := float(base_long_override_mm) / float(maxi(1, base_long_mm))
		base_long_mm = base_long_override_mm
		if base_is_oval or unit.base_is_square:
			base_width = clampf(unit.base_width_mm * ratio, 20.0, 150.0) * 0.001
			base_depth = clampf(unit.base_depth_mm * ratio, 20.0, 150.0) * 0.001
		else:
			base_radius = (base_long_override_mm / 2.0) * 0.001
			base_width = base_long_override_mm * 0.001
			base_depth = base_long_override_mm * 0.001

	# Create the base: terrain-projected top (a live window onto the battlefield ground) + a black
	# beveled rim + — for SOLO models only — a player-coloured affiliation ring. A multi-model unit
	# keeps a clean black rim; its affiliation is the boundary rubberband (see BaseDecor).
	_build_model_base(wrapper, base_is_oval, unit.base_is_square, base_width, base_depth, base_radius,
		player_color, BaseDecor.should_ring(unit.size))

	# Visual hover: ONLY Aircraft (the OPR "Aircraft" rule) sit on a tall flight stand. Flying models
	# (and their mounts) stand on their base — the Flying float was removed at go-live.
	var hover_lift: float = _hover_lift_m(unit.special_rules)

	# Try to load GLB model for this unit (mount upgrades pick a faction mount/bike GLB instead).
	var glb_name: String = model_name_override if not model_name_override.is_empty() else unit.name
	# Prefer the ctex path (decimated mesh + BC7 material) when its blobs are cached (the army prefetch
	# fetches them for a compatible engine); otherwise fall back to the legacy raw-GLB path.
	var ctex_paths: Dictionary = model_library.ctex_cached_paths(faction_folder, glb_name) if model_library != null else {}
	var use_ctex: bool = not ctex_paths.is_empty()
	var model_path: String = str(ctex_paths.get("mesh", "")) if use_ctex else _find_model_for_unit(glb_name, faction_folder)
	if glb_name.contains("#"):
		_variant_used_count += 1   # I2: a pre-baked loadout variant was resolved for this model
	# E6: tally the delivery path (ctex vs legacy fallback + reason) — summarised at spawn_army end.
	if use_ctex:
		_ctex_used_count += 1
	else:
		var reason: String = "not-cached" if (model_library != null and not model_library.get_ctex_entry(faction_folder, glb_name).is_empty()) else "no-compatible-ctex"
		_legacy_used_reasons[reason] = int(_legacy_used_reasons.get(reason, 0)) + 1
	var model_height: float = 0.032  # Default 32mm height for collision calculation
	var use_glb_model = false

	if not model_path.is_empty():
		# Bundled res:// GLBs load via ResourceLoader; downloaded user:// GLBs via glTF.
		var glb_instance = _instantiate_model(model_path)
		if glb_instance:
			# Fit the model to its base (footprint cap against scale-creep). A MOUNT scales by its rider
			# (the named `body` node) like infantry but grounds on the mount's own feet (see _compute_model_fit).
			var aabb = _get_model_aabb(glb_instance)
			var tough := visual_tough(_get_tough_value(unit), unit.game_system)
			var entry_fit_scale: float = model_library.fit_scale(faction_folder, glb_name) if model_library != null else 1.0
			var true_size := model_library != null and model_library.true_size(faction_folder, glb_name)
			var fit = _compute_model_fit(aabb, natural_base_long_mm, tough, hover_lift, natural_base_short_mm, fit_to_base, _get_body_aabb(glb_instance), is_mount, entry_fit_scale, true_size)
			var final_scale = fit.scale

			glb_instance.scale = Vector3(final_scale, final_scale, final_scale)
			glb_instance.position.y = fit.y_offset
			# Orient on an oval base: walkers crosswise (quer), vehicles AND mounts along the long axis
			# (rotation is driven ONLY by the per-entry manifest `long_axis` marker; no marker = no turn).
			var axis_override: String = model_library.long_axis_override(faction_folder, glb_name) if model_library != null else ""
			_align_to_oval_long_axis(glb_instance, aabb, base_is_oval, base_width, base_depth, _model_faces_crosswise(unit.name, is_mount), axis_override)
			apply_visual_centre(glb_instance, model_library, faction_folder, glb_name, float(fit.height))

			if use_ctex:
				# Apply the offline-baked BC7 albedo onto the (texture-stripped) ctex mesh, then match
				# the legacy display treatment so ctex and legacy render identically (see
				# _brighten_ctex_materials): flat non-metallic diffuse + anisotropic filtering. The
				# multi-material form (I1) assigns per-surface albedo by index; both share the brighten.
				if ctex_paths.has("materials"):
					CtexLoader.apply_materials_to_mesh(glb_instance, ctex_paths["materials"])
				else:
					CtexLoader.apply_to_mesh(glb_instance, str(ctex_paths.get("albedo", "")),
						str(ctex_paths.get("normal", "")), str(ctex_paths.get("orm", "")), false,
						str(ctex_paths.get("gloss", "")))
				_brighten_ctex_materials(glb_instance)
			else:
				_brighten_trellis_materials(glb_instance)
			wrapper.add_child(glb_instance)
			use_glb_model = true
			model_height = fit.height
			if model_library != null:
				preload("res://scripts/visual/bone_texture_idle.gd").attach(glb_instance,
					model_library.idle_cached_paths(faction_folder, glb_name),
					model_library.get_idle_entry(faction_folder, glb_name),
					"%s/%s" % [glb_name, wrapper.get_instance_id()])

	# Fallback: Create placeholder body if no GLB model found
	if not use_glb_model:
		# Create placeholder body (cylinder) - moderately scaled to base size
		# Use sqrt for gentler scaling: 60mm base gets ~1.37x height, not 1.875x
		var scale_factor = sqrt(base_radius / 0.016)  # Gentler scaling
		var body_height = (0.025 + randf() * 0.005) * scale_factor
		wrapper.set_meta("stand_in_height", body_height)
		var body_mesh = CylinderMesh.new()
		# Body width relative to base - slightly narrower for larger bases
		var body_width_ratio = lerp(0.5, 0.35, clampf((base_radius - 0.016) / 0.03, 0.0, 1.0))
		body_mesh.top_radius = base_radius * body_width_ratio
		body_mesh.bottom_radius = base_radius * (body_width_ratio + 0.1)
		body_mesh.height = body_height

		var body_instance = MeshInstance3D.new()
		body_instance.mesh = body_mesh
		body_instance.position.y = 0.003 + body_height / 2 + hover_lift

		var body_material = StandardMaterial3D.new()
		body_material.albedo_color = player_color.lightened(0.3)
		body_material.roughness = 0.8
		body_instance.material_override = body_material
		body_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

		wrapper.add_child(body_instance)

		# Create head (sphere) - scaled to base size
		var head_radius = base_radius * 0.375
		var head_mesh = SphereMesh.new()
		head_mesh.radius = head_radius
		head_mesh.height = head_radius * 2

		var head_instance = MeshInstance3D.new()
		head_instance.mesh = head_mesh
		head_instance.position.y = 0.003 + body_height + head_radius + hover_lift

		var head_material = StandardMaterial3D.new()
		head_material.albedo_color = Color(0.9, 0.75, 0.6)  # Skin tone
		head_material.roughness = 0.9
		head_instance.material_override = head_material
		head_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

		wrapper.add_child(head_instance)

		model_height = body_height + head_radius * 2 + hover_lift

	# Add collision shape - scaled to base size (box for square/rectangular regiment
	# bases so they sit edge-to-edge without overlap-reject; cylinder otherwise).
	var total_height = 0.003 + model_height
	var collision = CollisionShape3D.new()
	if unit.base_is_square:
		var box_shape = BoxShape3D.new()
		box_shape.size = Vector3(base_width, total_height, base_depth)
		collision.shape = box_shape
	else:
		var collision_radius = max(base_width, base_depth) / 2.0 if base_is_oval else base_radius
		var shape = CylinderShape3D.new()
		shape.radius = collision_radius
		shape.height = total_height
		collision.shape = shape
	collision.position.y = total_height / 2
	wrapper.add_child(collision)

	# Add script for selection
	wrapper.set_script(load("res://scripts/selectable_object.gd"))

	# Record the RESOLVED model key (loadout variant / mount): save + MP sync carry it so the
	# restore path re-resolves the exact same model instead of guessing from the unit name.
	wrapper.set_meta("glb_name", glb_name)

	return wrapper


## Create a visual model from saved unit_properties dictionary (for save/load)
## Uses the same visual logic as _create_unit_model() but reads from Dictionary instead of OPRUnit
func create_model_from_properties(props: Dictionary, model_tough: int = 0, glb_name_override: String = "") -> StaticBody3D:
	var wrapper = StaticBody3D.new()
	wrapper.collision_layer = MINIATURE_COLLISION_LAYER
	wrapper.collision_mask = GROUND_COLLISION_LAYER
	var unit_name = props.get("name", "Unknown")
	var display_suffix = props.get("display_suffix", "")
	var display_name = unit_name + display_suffix
	wrapper.name = "OPR_%s" % display_name.replace(" ", "_")

	# Get base dimensions from saved properties
	var base_is_oval: bool = props.get("base_is_oval", false)
	var base_is_square: bool = bool(props.get("base_is_square", false))
	var base_width: float = props.get("base_width_mm", 32) * 0.001
	var base_depth: float = props.get("base_depth_mm", 32) * 0.001
	var base_size_round: int = props.get("base_size_round", 32)
	var base_radius: float = (base_size_round / 2.0) * 0.001

	# Per-model base: re-derive the carrier model's bigger base from its synced per-model Tough
	# (never shrink). model_tough travels via model.properties["tough"] over save/load + MP sync.
	# Natural base = the saved OPR-suggested size; the model mesh is fitted to THIS, not to the
	# Tough-enlarged base (no scale creep). The enlarged base drives only ring/collision (+ tokens
	# and measuring, which re-derive it from Tough).
	var natural_base_long_mm: int = max(int(props.get("base_width_mm", 32)), int(props.get("base_depth_mm", 32))) if base_is_oval or base_is_square else base_size_round
	var natural_base_short_mm: int = min(int(props.get("base_width_mm", 32)), int(props.get("base_depth_mm", 32))) if base_is_oval or base_is_square else base_size_round
	var fit_to_base: bool = bool(props.get("base_from_tough", false))
	var base_long_mm: int = natural_base_long_mm
	var per_model_override_mm: int = model_base_long_mm(base_long_mm, model_tough, int(props.get("base_stock_tough", 0)))
	if per_model_override_mm > base_long_mm:
		var ratio := float(per_model_override_mm) / float(maxi(1, base_long_mm))
		base_long_mm = per_model_override_mm
		if base_is_oval or base_is_square:
			base_width = clampf(int(props.get("base_width_mm", 32)) * ratio, 20.0, 150.0) * 0.001
			base_depth = clampf(int(props.get("base_depth_mm", 32)) * ratio, 20.0, 150.0) * 0.001
		else:
			base_radius = (per_model_override_mm / 2.0) * 0.001
			base_width = per_model_override_mm * 0.001
			base_depth = per_model_override_mm * 0.001

	# Get player color
	var player_id: int = props.get("player_id", 1)
	var player_color: Color = OPRArmyManager.army_color(player_id, Color.GRAY)

	# Create the base (save/load + MP restore path): same treatment as the import path — terrain top +
	# black beveled rim + (solo only) affiliation ring. Unit size travels in unit_properties["size"].
	var unit_size: int = int(props.get("size", 1))
	_build_model_base(wrapper, base_is_oval, base_is_square, base_width, base_depth, base_radius,
		player_color, BaseDecor.should_ring(unit_size))

	# Visual hover: ONLY Aircraft (the OPR "Aircraft" rule) sit on a tall flight stand; Flying models
	# (and their mounts) stand on their base (matches the import path).
	var hover_lift: float = _hover_lift_m(props.get("special_rules", []))

	# Try to load GLB model for this unit (a mounted unit re-resolves its faction mount GLB so a
	# saved/synced Combat Bike hero keeps the bike model, matching the import path).
	var faction_folder: String = props.get("faction_folder", "")
	var glb_name: String = unit_name
	var saved_mount: String = str(props.get("mount_name", ""))
	var is_mount: bool = not saved_mount.is_empty()
	if not saved_mount.is_empty():
		var mount_glb: String = _find_mount_glb_name(saved_mount, faction_folder)
		if not mount_glb.is_empty():
			glb_name = mount_glb
	# The serialized RESOLVED key (loadout variant / mount) wins: the unit name alone cannot find
	# variant-only manifest entries (reworked factions), which meeple'd synced + loaded armies.
	if not glb_name_override.is_empty():
		glb_name = glb_name_override
	# Mirror the import path: prefer the ctex delivery (decimated mesh + BC7 materials) when cached.
	var ctex_paths: Dictionary = model_library.ctex_cached_paths(faction_folder, glb_name) if model_library != null else {}
	var use_ctex: bool = not ctex_paths.is_empty()
	var model_path: String = str(ctex_paths.get("mesh", "")) if use_ctex else _find_model_for_unit(glb_name, faction_folder)
	var model_height: float = 0.032

	var use_glb_model = false
	if not model_path.is_empty():
		# Bundled res:// GLBs load via ResourceLoader; downloaded user:// GLBs via glTF.
		var glb_instance = _instantiate_model(model_path)
		if glb_instance:
			var aabb = _get_model_aabb(glb_instance)
			var tough := visual_tough(_get_tough_value_from_rules(props.get("special_rules", [])), str(props.get("game_system", "")))
			var entry_fit_scale: float = model_library.fit_scale(faction_folder, glb_name) if model_library != null else 1.0
			var true_size := model_library != null and model_library.true_size(faction_folder, glb_name)
			var fit = _compute_model_fit(aabb, natural_base_long_mm, tough, hover_lift, natural_base_short_mm, fit_to_base, _get_body_aabb(glb_instance), is_mount, entry_fit_scale, true_size)
			var final_scale = fit.scale

			glb_instance.scale = Vector3(final_scale, final_scale, final_scale)
			glb_instance.position.y = fit.y_offset
			# Orient on an oval base: walkers crosswise (quer), vehicles AND mounts along the long axis
			# (rotation is driven ONLY by the per-entry manifest `long_axis` marker; matches the import path).
			var axis_override: String = model_library.long_axis_override(faction_folder, glb_name) if model_library != null else ""
			_align_to_oval_long_axis(glb_instance, aabb, base_is_oval, base_width, base_depth, _model_faces_crosswise(unit_name, is_mount), axis_override)
			apply_visual_centre(glb_instance, model_library, faction_folder, glb_name, float(fit.height))

			if use_ctex:
				# Same treatment as the import path so ctex and legacy render identically.
				if ctex_paths.has("materials"):
					CtexLoader.apply_materials_to_mesh(glb_instance, ctex_paths["materials"])
				else:
					CtexLoader.apply_to_mesh(glb_instance, str(ctex_paths.get("albedo", "")),
						str(ctex_paths.get("normal", "")), str(ctex_paths.get("orm", "")), false,
						str(ctex_paths.get("gloss", "")))
				_brighten_ctex_materials(glb_instance)
			else:
				_brighten_trellis_materials(glb_instance)
			wrapper.add_child(glb_instance)
			use_glb_model = true
			model_height = fit.height
			if model_library != null:
				preload("res://scripts/visual/bone_texture_idle.gd").attach(glb_instance,
					model_library.idle_cached_paths(faction_folder, glb_name),
					model_library.get_idle_entry(faction_folder, glb_name),
					"%s/%s" % [glb_name, wrapper.get_instance_id()])

	# Fallback: Create placeholder body if no GLB model found
	if not use_glb_model:
		var scale_factor = sqrt(base_radius / 0.016)
		var body_height = float(props["stand_in_height"]) if props.has("stand_in_height") else (0.025 + randf() * 0.005) * scale_factor
		wrapper.set_meta("stand_in_height", body_height)
		var body_mesh = CylinderMesh.new()
		var body_width_ratio = lerp(0.5, 0.35, clampf((base_radius - 0.016) / 0.03, 0.0, 1.0))
		body_mesh.top_radius = base_radius * body_width_ratio
		body_mesh.bottom_radius = base_radius * (body_width_ratio + 0.1)
		body_mesh.height = body_height

		var body_instance = MeshInstance3D.new()
		body_instance.mesh = body_mesh
		body_instance.position.y = 0.003 + body_height / 2 + hover_lift

		var body_material = StandardMaterial3D.new()
		body_material.albedo_color = player_color.lightened(0.3)
		body_material.roughness = 0.8
		body_instance.material_override = body_material
		body_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

		wrapper.add_child(body_instance)

		var head_radius = base_radius * 0.375
		var head_mesh = SphereMesh.new()
		head_mesh.radius = head_radius
		head_mesh.height = head_radius * 2

		var head_instance = MeshInstance3D.new()
		head_instance.mesh = head_mesh
		head_instance.position.y = 0.003 + body_height + head_radius + hover_lift

		var head_material = StandardMaterial3D.new()
		head_material.albedo_color = Color(0.9, 0.75, 0.6)
		head_material.roughness = 0.9
		head_instance.material_override = head_material
		head_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

		wrapper.add_child(head_instance)

		model_height = body_height + head_radius * 2 + hover_lift

	var total_height = 0.003 + model_height
	var collision = CollisionShape3D.new()
	if base_is_square:
		var box_shape = BoxShape3D.new()
		box_shape.size = Vector3(base_width, total_height, base_depth)
		collision.shape = box_shape
	else:
		var collision_radius = max(base_width, base_depth) / 2.0 if base_is_oval else base_radius
		var shape = CylinderShape3D.new()
		shape.radius = collision_radius
		shape.height = total_height
		collision.shape = shape
	collision.position.y = total_height / 2
	wrapper.add_child(collision)

	# Add script for selection and groups
	wrapper.set_script(load("res://scripts/selectable_object.gd"))

	# Record the RESOLVED model key (loadout variant / mount): save + MP sync carry it so the
	# restore path re-resolves the exact same model instead of guessing from the unit name.
	wrapper.set_meta("glb_name", glb_name)
	wrapper.add_to_group("selectable")
	wrapper.add_to_group("miniature")
	wrapper.add_to_group("opr_unit")
	wrapper.add_to_group("unit")

	# Stamp the owner slot so the movement gate's fast key (opr_player_id meta) and slow
	# key (game_unit.player_id) agree for restored/remote-synced models too. ONLY when the
	# source actually specifies player_id: defaulting a missing key to the host (1) would
	# fail CLOSED — silently making a synced model host-owned and unselectable for its real
	# owner. Absent -> leave unstamped (gate falls back to the slow key / fails open).
	if props.has("player_id"):
		wrapper.set_meta("opr_player_id", player_id)

	return wrapper


## Extract Tough value from a special_rules array (for save/load)
func _get_tough_value_from_rules(rules: Array) -> int:
	for rule in rules:
		var rule_str = ""
		if rule is String:
			rule_str = rule
		elif rule is Dictionary:
			rule_str = rule.get("name", "")
		if rule_str.begins_with("Tough("):
			var value_str = rule_str.trim_prefix("Tough(").trim_suffix(")")
			if value_str.is_valid_int():
				return value_str.to_int()
	return 0


## Get unit data for a model
## The map is filled only when a unit is SPAWNED here. A model that arrived through a save-load or an
## MP sync never was, so fall back to the GameUnit it carries as meta (save_manager
## restore_game_unit_state) — without it hovering a loaded model showed no stats tooltip at all.
func get_unit_for_model(model: Node3D) -> OPRApiClient.OPRUnit:
	var unit: OPRApiClient.OPRUnit = model_to_unit.get(model, null)
	if unit == null and model != null and model.has_meta("game_unit"):
		var game_unit := model.get_meta("game_unit") as GameUnit
		if game_unit != null and game_unit.source_data is OPRApiClient.OPRUnit:
			unit = game_unit.source_data
	return unit


## Look up an OPR special-rule description. Checks the session cache first (populated
## from save/load + multiplayer sync), then the in-memory imported armies. Handles
## parameterised rules ("Tough(3)" -> "Tough"). Returns "" if unknown.
func get_rule_description(rule_name: String) -> String:
	if rule_descriptions.has(rule_name):
		return rule_descriptions[rule_name]
	var paren := rule_name.find("(")
	if paren > 0:
		var base := rule_name.substr(0, paren).strip_edges()
		if rule_descriptions.has(base):
			return rule_descriptions[base]
	for army in armies.values():
		if army == null:
			continue
		var desc := OPRApiClient.get_rule_description(rule_name, army)
		if not desc.is_empty():
			return desc
	return ""


## All known rule descriptions (imported armies + session cache), for serialization
## into a save / the multiplayer state sync.
func get_all_rule_descriptions() -> Dictionary:
	var out: Dictionary = rule_descriptions.duplicate()
	for army in armies.values():
		if army and army.rule_descriptions is Dictionary:
			for k in army.rule_descriptions:
				out[k] = army.rule_descriptions[k]
	return out


## The faction's spell list for a caster unit (from its army), or [] if none. Falls back to the
## synced session cache keyed by player_id (guest/loaded units whose OPRArmy carries no spells).
func get_spells_for_unit(game_unit) -> Array:
	if game_unit == null or not (game_unit.unit_properties is Dictionary):
		return []
	var pid: int = int(game_unit.unit_properties.get("player_id", 0))
	var army = armies.get(pid, null)
	if army and "spells" in army and army.spells is Array and not army.spells.is_empty():
		return army.spells
	return _session_spells.get(pid, [])


## Special-rule names known this session that appear as a whole word in `text` — e.g. a spell
## whose effect grants "Shred". Lets a spell tooltip append the granted rule's full description
## after the spell text. Case-sensitive (rule names are capitalised); names < 4 chars are skipped
## to avoid noise (AP, etc.).
func rules_referenced_in(text: String) -> Array:
	var out: Array = []
	for name in get_all_rule_descriptions():
		var n: String = str(name)
		if n.length() < 4 or out.has(n):
			continue
		if _word_in(text, n):
			out.append(n)
	return out


func _word_in(haystack: String, needle: String) -> bool:
	var idx: int = haystack.find(needle)
	while idx >= 0:
		var before_ok: bool = idx == 0 or not _is_word_char(haystack[idx - 1])
		var after: int = idx + needle.length()
		var after_ok: bool = after >= haystack.length() or not _is_word_char(haystack[after])
		if before_ok and after_ok:
			return true
		idx = haystack.find(needle, idx + 1)
	return false


func _is_word_char(c: String) -> bool:
	return c.to_upper() != c.to_lower() or (c >= "0" and c <= "9")


## The list total of a seat: the imported list's, else the loaded file's; 0 = unknown.
func list_points(slot: int) -> int:
	var army = armies.get(slot)
	return int(army.points) if army != null else int(saved_list_points.get(slot, 0))


## Seat -> list total, for the save.
func all_list_points() -> Dictionary:
	var out := saved_list_points.duplicate()
	for slot in armies:
		if armies[slot] != null:
			out[slot] = int(armies[slot].points)
	return out


## All players' spell lists, for the host's full-state sync to peers.
func get_all_player_spells() -> Dictionary:
	var out: Dictionary = _session_spells.duplicate(true)
	for pid in armies:
		var army = armies[pid]
		if army and "spells" in army and army.spells is Array and not army.spells.is_empty():
			out[pid] = army.spells
	return out


## Merge incoming per-player spell lists (from a save or a peer's state sync).
func merge_player_spells(incoming: Dictionary) -> void:
	for pid in incoming:
		if incoming[pid] is Array and not incoming[pid].is_empty():
			_session_spells[int(pid)] = incoming[pid]


## Merge incoming rule descriptions (from a loaded save or a peer's state sync) into
## the session cache, so loaded/remote units can resolve descriptions too.
func merge_rule_descriptions(incoming: Dictionary) -> void:
	for k in incoming:
		rule_descriptions[k] = incoming[k]


# ===== Auto buff-tokens from special rules =====

## Curated OPR special-rule -> buff-token map. Only rules a player wants to TRACK on the table
## (auras / situational / re-rolls). hex = token colour; counter = tracked number vs on/off.
## The effect falls back to this text when the synced rule_description is missing.
const BUFF_TOKEN_RULES := {
	"Furious":    {"hex": "e81828", "counter": false, "effect": "Extra hits on charge"},
	"Relentless": {"hex": "d4af37", "counter": false, "effect": "Keep shooting after activating"},
	"Stealth":    {"hex": "1a7d4d", "counter": false, "effect": "-1 to be hit from over 12\""},
	"Poison":     {"hex": "7030a0", "counter": false, "effect": "Re-roll wound rolls"},
	"Resilient":  {"hex": "70ad47", "counter": false, "effect": "Re-roll failed defense"},
	"Bloodborn":  {"hex": "8b0000", "counter": false, "effect": "Heals after kills"},
	"Fear":       {"hex": "5b2c8a", "counter": true,  "effect": "Counts as extra models for morale"},
}

## Passive / always-on rules that should NOT spawn a token (avoid palette spam). Caster has its
## own dedicated marker, so it is excluded here too.
const PASSIVE_BUFF_RULES := ["Tough", "Fearless", "Fast", "Slow", "Strider", "Hero", "Unique Hero", "Flying",
	"Hover", "Impact", "Parry", "Regeneration", "Caster", "Scout", "Ambush", "Mobile Artillery",
	"Hold the Line"]

## Pure: derive the buff tokens to auto-create from a unit/army's special_rules. A rule qualifies
## when it is in the curated map, OR its name reads like an aura/buff, OR its description grants a
## +1/-1/re-roll — and it is not passive. Numbered rules ("Fear(2)") collapse to their base name.
## rule_desc supplies effect text (the synced OPR rule descriptions). Deduped by base name.
static func buff_tokens_from_rules(special_rules: Array, rule_desc: Dictionary = {}) -> Array:
	var out: Array = []
	var seen := {}
	for raw in special_rules:
		var name := str(raw)
		var base := name
		var paren := base.find("(")
		if paren > 0:
			base = base.substr(0, paren)
		base = base.strip_edges()
		if base.is_empty() or seen.has(base) or base in PASSIVE_BUFF_RULES:
			continue
		var desc := str(rule_desc.get(base, rule_desc.get(name, "")))
		var dlow := desc.to_lower()
		var blow := base.to_lower()
		var mapped: Dictionary = BUFF_TOKEN_RULES.get(base, {})
		var qualifies := not mapped.is_empty() \
			or "aura" in blow or "buff" in blow \
			or "+1" in desc or "-1" in desc or "re-roll" in dlow or "reroll" in dlow
		if not qualifies:
			continue
		seen[base] = true
		var hex := str(mapped.get("hex", "c8a02a" if "aura" in blow else "8aa0b8"))
		var effect := desc if not desc.is_empty() else str(mapped.get("effect", ""))
		out.append({
			"name": base,
			"color": Color.html(hex),
			"is_counter": bool(mapped.get("counter", false)),
			"effect": effect,
		})
	return out


# ===== NEW: GameUnit Access Methods =====

## Get GameUnit for an OPRUnit
func get_game_unit(opr_unit: OPRApiClient.OPRUnit) -> GameUnit:
	return unit_to_game_unit.get(opr_unit, null)


## Get GameUnit by unit_id
func get_game_unit_by_id(unit_id: String) -> GameUnit:
	if unit_id.ends_with("+") and game_units.has(unit_id.trim_suffix("+")):
		return (game_units[unit_id.trim_suffix("+")] as GameUnit).pool   # a caster's accumulator tokens
	return game_units.get(unit_id, null)


## Get all GameUnits for a player
func get_game_units_for_player(player_id: int) -> Array[GameUnit]:
	var result: Array[GameUnit] = []
	for game_unit in game_units.values():
		if game_unit.unit_properties.get("player_id", 0) == player_id:
			result.append(game_unit)
	return result


## Get all GameUnits
func get_all_game_units() -> Array[GameUnit]:
	var result: Array[GameUnit] = []
	for game_unit in game_units.values():
		result.append(game_unit)
	return result


# ===== Hero Attachment =====

## Returns the units ordered so each joined Hero comes right after its host unit
## (matched by selectionId). Heroes whose host is missing keep their place.
func _order_units_heroes_after_host(units: Array) -> Array:
	var heroes_by_host: Dictionary = {}
	for unit in units:
		if not unit.join_to_unit.is_empty():
			if not heroes_by_host.has(unit.join_to_unit):
				heroes_by_host[unit.join_to_unit] = []
			heroes_by_host[unit.join_to_unit].append(unit)

	var ordered: Array = []
	for unit in units:
		if not unit.join_to_unit.is_empty():
			continue  # placed right after its host below
		ordered.append(unit)
		if heroes_by_host.has(unit.selection_id):
			for hero in heroes_by_host[unit.selection_id]:
				ordered.append(hero)

	# Heroes whose host was not found must not be dropped - append them.
	for unit in units:
		if not unit.join_to_unit.is_empty() and unit not in ordered:
			ordered.append(unit)

	return ordered


## Attaches joined Heroes to their host units after spawning.
## OPR: a Hero unit can be "joined to" another unit (Army Forge sets the Hero's
## joinToUnit to the host's selectionId). Combined-unit halves were already merged
## away during parsing, so the remaining units carrying join_to_unit are Heroes.
## Aura expansion (see NmlCore.ev_aura_grants, the core's read): for every unit, if any member (the unit or an attached
## Hero) carries "X Aura", add the base rule X to the unit AND every attached Hero (so the "all models"
## checks see it too). Purely additive + deduped; grants regardless of whether X is modelled (an unmodelled
## base is simply inert — data refines, never breaks).
func _expand_auras(army: OPRApiClient.OPRArmy) -> void:
	expand_auras_of(army.units, unit_to_game_unit)


## The aura pass with its GameUnit lookup handed IN (OPRUnit -> GameUnit), so a
## headless builder that keeps no manager can run the very same pass
## (tools/core_selfplay.gd, NML-1105).
static func expand_auras_of(units: Array, by_unit: Dictionary) -> void:
	for unit in units:
		var gu: GameUnit = by_unit.get(unit)
		if gu == null:
			continue
		var members: Array = [gu]
		if gu.has_method("get_attached_heroes"):
			members += gu.get_attached_heroes()
		var hero_rules: Array = []
		for i in range(1, members.size()):
			var h := members[i] as GameUnit
			if h != null:
				hero_rules.append(h.get_special_rules())
		var view := {
			"game_system": RulesRegistry.system_of_unit(gu),
			"faction_folder": RulesRegistry.faction_of_unit(gu),
			"special_rules": gu.get_special_rules(),
			"attached_hero_rules": hero_rules,
		}
		var granted: Array = []
		for base in AiEv.core.ev_aura_grants(view, AiActRecorder.rules_epoch):
			granted.append(str(base))
		if granted.is_empty():
			continue
		for m in members:
			var target := m as GameUnit
			if target == null:
				continue
			var rules: Array = (target.get_special_rules() as Array).duplicate()
			# PROVENANCE (Reanimation wave): remember which names arrived via an aura, so a rule that
			# only exists while its carrier lives can end when he falls. Rules the unit owns itself
			# are never listed here, even when an aura would have granted the same name.
			var from_aura: Array = (target.unit_properties.get("aura_granted", []) as Array).duplicate()
			for g in granted:
				if not rules.has(g):
					rules.append(g)
					if not from_aura.has(g):
						from_aura.append(g)
			target.unit_properties["special_rules"] = rules
			target.unit_properties["aura_granted"] = from_aura


## Which carried "<X> Aura" rules grant which base, asked of the core per carrier (`NmlCore.ev_aura_grants`, the
## read the aura pass above uses): {granted base name: [carrier, ...]} over the unit, its host and its attached heroes. The solo
## note asks it, so a name that a modeled aura grants is not reported as unautomated. {} without the core.
static func aura_grant_carriers(gu: GameUnit) -> Dictionary:
	var out := {}
	if gu == null or AiEv.core == null:
		return out
	var host: Variant = gu.get_attached_to()   # a joined Hero has rules from the auras of the unit it stands in, too
	var members: Array = [gu if host == null else host]
	members += (members[0] as GameUnit).get_attached_heroes()
	for m in members:
		var member := m as GameUnit
		if member == null:
			continue
		for r in member.get_special_rules():
			var carrier := str(r).strip_edges()
			if not carrier.ends_with(" Aura"):
				continue
			var view := {"game_system": RulesRegistry.system_of_unit(member), "faction_folder": RulesRegistry.faction_of_unit(member),
				"special_rules": [carrier], "attached_hero_rules": []}
			for base in AiEv.core.ev_aura_grants(view, AiActRecorder.rules_epoch):
				var b := RulesRegistry.base_rule_name(str(base))
				if not out.has(b):
					out[b] = []
				(out[b] as Array).append(carrier)
	return out


func _attach_joined_heroes(army: OPRApiClient.OPRArmy) -> void:
	last_hero_join_refusals = attach_joined_heroes_of(army.units, unit_to_game_unit)


## The battle-log lines of the last army's refused Hero joins (main logs them once the army stands).
var last_hero_join_refusals: Array = []


## The joined-Hero pass with its GameUnit lookup handed IN — same split as
## expand_auras_of above (NML-1105). The rules core judges every join (GF / AoF Advanced 3.6.0 p.14, AoF: Regiments
## p.16: a Hero with up to Tough(6) may deploy as part of one multi-model unit without another Hero; the Skirmish
## books never join):
## a refused Hero stays its own unit, its list link is cleared, and the returned lines say why.
static func attach_joined_heroes_of(units: Array, by_unit: Dictionary) -> Array:
	var refusals: Array = []
	# Index every unit's GameUnit by its selectionId.
	var by_selection: Dictionary = {}
	for unit in units:
		var game_unit: GameUnit = by_unit.get(unit)
		if game_unit and not unit.selection_id.is_empty():
			by_selection[unit.selection_id] = game_unit

	for unit in units:
		if unit.join_to_unit.is_empty():
			continue
		var hero_unit: GameUnit = by_unit.get(unit)
		var host_unit: GameUnit = by_selection.get(unit.join_to_unit)
		if hero_unit and host_unit and hero_unit != host_unit:
			var why := str((ClassDB.instantiate("NmlCore") as Object).call("hero_join_refusal",
				RulesRegistry.system_of_unit(hero_unit), AiActRecorder.rules_epoch,
				OPRApiClient._tough_from_rules(unit.special_rules), host_unit.models.size(),
				host_unit.get_attached_heroes().size(), host_unit.has_special_rule("Hero")))
			if why.is_empty():
				EquipmentDistributor.attach_hero_to_unit(hero_unit, host_unit)
				continue
			unit.join_to_unit = ""   # the capture derives joins from the list link: it must not re-join him
			refusals.append("%s does not join %s - %s (%s)" % [hero_unit.get_name(), host_unit.get_name(), why,
				OPRApiClient.rules_cite(RulesRegistry.system_of_unit(hero_unit))])
	return refusals


# ===== Round Management =====

## Advances to the next game round (OPR round transition - pure bookkeeping):
## every unit may activate again and casters gain their per-round points (capped).
## The players, not the app, decide when to call this.
## `gives` false: a Sort Table has overtaken this round, so its units keep what the sort gave them.
func advance_round(gives := true) -> void:
	CoreActivation.note_round_end(self)   # one-core P3 step 52c: the ending round's result for a late digest check (flag on)
	current_round += 1
	for game_unit in game_units.values():
		if game_unit and gives:
			game_unit.reset_activation()
			game_unit.takes_mark("activated_via_coordinate", current_round)   # wiped with it: a hand-off of the round before that arrives late counts no more
			game_unit.add_round_caster_points()
	round_advanced.emit(current_round)


## Sets the current round (used by save/load restore).
func set_current_round(value: int) -> void:
	current_round = maxi(1, value)


# ===== Game Phase (deployment -> playing) =====

## True while armies are still being deployed (nothing on the table is movement-proof yet).
## The move-trail chalk gate keys off this, NOT the deployment-zone visibility.
func is_deployment_phase() -> bool:
	return game_phase == GamePhase.DEPLOYMENT


## Set the game phase (idempotent). Emits game_phase_changed only on a real change so listeners
## (trail gate, Start-Game/Ready UI) refresh exactly once. Used by the local transition, the MP
## host-authoritative apply, and save/load restore.
func set_game_phase(phase: int) -> void:
	phase = clampi(phase, GamePhase.DEPLOYMENT, GamePhase.PLAYING)
	if game_phase == phase:
		return
	if phase == GamePhase.PLAYING and not settle_regiment_drops():
		return
	if phase == GamePhase.PLAYING and object_manager != null and object_manager.has_method("put_down"):
		object_manager.put_down(object_manager.is_dragging())
		object_manager.restore_remote_previews()
	if phase == GamePhase.PLAYING and CoreActivation.rules_core().tracks_second_wind_start(AiActRecorder.rules_epoch):
		SoloController.capture_second_wind_start(self)
	game_phase = phase
	game_phase_changed.emit(phase)


## Begin play: DEPLOYMENT -> PLAYING. Round 1 is already the current round (the counter is never
## touched here — there is no round 0), so this just opens the round. No-op if already playing.
func start_game() -> void:
	set_game_phase(GamePhase.PLAYING)


## Permanent Delete removes the host alone. Unlike a last casualty there is
## no tray to rejoin on revival. Release the Hero at its current world pose.
func retire_regiment(host: GameUnit) -> void:
	var regiment := regiments.get(host.unit_id) as Regiment
	if regiment == null:
		return
	regiments.erase(host.unit_id)
	if is_instance_valid(regiment.tray):
		var tray := regiment.tray as RegimentTray
		tray.release_absent_members()
		if object_manager != null:
			object_manager.deselect_object(tray)
		tray.queue_free()
	for hero in host.get_attached_heroes():
		hero.unit_properties["attached_to"] = null
	host.unit_properties["attached_heroes"] = []


## A confirmed replacement retires just this seat. Models live under the
## object manager, so replacing the army tray alone leaves them in play.
func retire_army(player_id: int) -> void:
	_cancel_regiment_drop(player_id)
	# Loaded and remote models are registered by GameUnit, without import mappings.
	for gu in get_game_units_for_player(player_id):
		_retire_unit(gu)
	var army: OPRApiClient.OPRArmy = armies.get(player_id)
	if army != null:
		for unit in army.units:
			unit_to_models.erase(unit)
			unit_to_game_unit.erase(unit)
	_session_spells.erase(player_id)
	if undo_manager != null: undo_manager.drop_gone_actions()


func _retire_unit(gu: GameUnit) -> void:
	game_units.erase(gu.unit_id)
	var regiment: Regiment = regiments.get(gu.unit_id)
	if regiment != null and is_instance_valid(regiment.tray):
		object_manager.deselect_object(regiment.tray)
		regiment.tray.queue_free()
	regiments.erase(gu.unit_id)
	for model in gu.models:
		if is_instance_valid(model.node):
			model_to_unit.erase(model.node)
			object_manager.deselect_object(model.node)
			model.node.queue_free()


## Sort Table brings the imported armies back: a unit that a rule made during the battle goes for good, out of its army's roster too.
func retire_made_unit(gu: GameUnit) -> void:
	_retire_unit(gu)
	unit_to_models.erase(gu.source_data)
	unit_to_game_unit.erase(gu.source_data)
	var army: OPRApiClient.OPRArmy = armies.get(int(gu.unit_properties.get("player_id", 0)))
	if army != null:
		army.units.erase(gu.source_data)


## Clear all armies and spawned models
func clear_all() -> void:
	cancel_spawn_drop()
	# Remove all spawned models. Guard against double-free: ObjectManager.
	# clear_all_objects() may have already queued these (the models are its
	# children) before delegating here.
	for unit in unit_to_models:
		var models = unit_to_models[unit]
		for model in models:
			if is_instance_valid(model) and not model.is_queued_for_deletion():
				model.queue_free()

	# Remove all army trays
	for player_id in army_trays:
		if is_instance_valid(army_trays[player_id]) and not army_trays[player_id].is_queued_for_deletion():
			army_trays[player_id].queue_free()

	armies.clear()
	saved_list_points.clear()
	_session_spells.clear()  # the lists belong to the cleared armies; a load / join refills them
	model_to_unit.clear()
	unit_to_models.clear()
	unit_to_game_unit.clear()
	game_units.clear()
	regiments.clear()   # their trays go with the table's objects
	army_trays.clear()
	armies_cleared.emit()
	_scene_cache.clear()  # release parsed PackedScenes; rebuilt lazily on next spawn
	current_round = 1
	game_phase = GamePhase.DEPLOYMENT  # a fresh/cleared table is back in deployment
	rule_state.clear()   # a fresh table owes every once-per-game rule again


# ===== GLB Model Loading Functions =====

## Downloads any on-demand models the army needs (manifest + CDN) so the spawn
## loop can resolve them from the local cache. No-op without a populated manifest.
func _ensure_army_models_cached(army: OPRApiClient.OPRArmy) -> void:
	if model_library == null or army == null:
		return
	var faction_folder: String = army.faction_folder
	if faction_folder.is_empty():
		return
	var specs: Array = []
	var seen: Dictionary = {}   # unit_name -> true; dedup across units (3 identical squads share keys)
	for unit: OPRApiClient.OPRUnit in army.units:
		# Base + each model's loadout variant (009: variants MUST be prefetched, else they are derived
		# at spawn but never downloaded → "No model found" pegs) + the mount GLB.
		var mount_glb: String = _find_mount_glb_name(unit.mount_name, faction_folder) if not unit.mount_name.is_empty() else ""
		for n in _collect_prefetch_names(unit.name, _unit_model_variant_names(unit, faction_folder), mount_glb):
			if not seen.has(n):
				seen[n] = true
				specs.append({"faction": faction_folder, "unit_name": n})
	await model_library.ensure_models(specs)


## Instantiates a model from a local path, reusing a per-path PackedScene so each
## distinct model is parsed once. Bundled res:// GLBs load via ResourceLoader;
## downloaded user:// GLBs are parsed once via runtime glTF (GLTFDocument) and packed.
func _instantiate_model(path: String) -> Node3D:
	var packed: PackedScene = _scene_cache.get(path, null)
	if packed == null:
		packed = _load_model_scene(path)
		if packed == null:
			return null
		_scene_cache[path] = packed
	return packed.instantiate() as Node3D


## Loads a model path into a reusable PackedScene (no caching/instancing here).
func _load_model_scene(path: String) -> PackedScene:
	if path.begins_with("res://"):
		return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE) as PackedScene

	# Runtime glTF for downloaded user:// GLBs: parse once, then pack so subsequent
	# spawns instance instead of re-parsing.
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return null
	var scene_root := doc.generate_scene(state)
	if scene_root == null:
		return null
	# pack() only stores descendants whose owner is the packed root.
	_set_owner_recursive(scene_root, scene_root)
	return LateMaterials.packed(scene_root)


func _set_owner_recursive(node: Node, scene_owner: Node) -> void:
	for child: Node in node.get_children():
		child.owner = scene_owner
		_set_owner_recursive(child, scene_owner)


## Resolve a model's pre-baked loadout variant name `<base>#<slug>` from its distributed loadout
## labels (I2), or "" to use the base model. Returns the variant ONLY when the manifest actually has
## that key — otherwise "" so the caller falls back to the base unit model (never a missing lookup).
func _resolve_model_variant_name(base_name: String, labels: Array, faction_folder: String) -> String:
	if model_library == null:
		return ""
	var slug: String = model_library.variant_slug(labels, faction_folder)
	if slug.is_empty():
		return ""
	var variant: String = "%s#%s" % [base_name, slug]
	if model_library.has_model(faction_folder, variant):
		return variant
	# The combined key is not shipped. A default weapon that maps to a slug (Heavy Hand Weapon -> heavy) joins every
	# model's slug although the book only ships the role / mount bake (`#banner`, `#beast`): retry without ONE label,
	# earliest first (weapons precede role and mount in the labels), so the role or mount still shows.
	var tried: Dictionary = {slug: true}
	for skip in range(labels.size() - 1):
		var rest: Array = labels.duplicate()
		rest.remove_at(skip)
		var rest_slug: String = model_library.variant_slug(rest, faction_folder)
		if rest_slug.is_empty() or tried.has(rest_slug):
			continue
		tried[rest_slug] = true
		var rest_variant: String = "%s#%s" % [base_name, rest_slug]
		if model_library.has_model(faction_folder, rest_variant):
			return rest_variant
	return ""


## Shared visual labels for spawn and prefetch. Universal equipment contributes
## only when its complete composed model is present in the manifest.
func _model_labels_for_unit(unit, faction_folder: String) -> Array:
	var loadout := EquipmentDistributor.build_loadout(unit)
	var labels := _labels_with_mount(EquipmentDistributor.per_model_labels(unit.size, loadout, str(unit.game_system)), unit.mount_name)
	if model_library != null:
		var items := EquipmentDistributor.universal_item_labels(unit)
		for i in range(labels.size()):
			labels[i] = model_library.labels_with_available_items(faction_folder, unit.name, labels[i], items)
	return labels


## Per-model loadout labels with the mount upgrade folded into the MOUNT CARRIER (model 0), so the
## mount contributes a variant slug like any weapon and a composed mount bake resolves as
## `<hero>#<weapon>+<mountslug>`. Non-carrier models and mountless units are byte-unchanged (the input
## array is not mutated). Shared by the spawn loop AND the prefetch spec builder, so the composed
## variant is both resolved AND downloaded.
static func _labels_with_mount(labels_per_model: Array, mount_name: String) -> Array:
	if mount_name.strip_edges().is_empty() or labels_per_model.is_empty():
		return labels_per_model
	var out: Array = labels_per_model.duplicate()  # shallow: only model 0 is replaced with a new array
	var carrier: Array = (out[0] as Array).duplicate()
	carrier.append(mount_name)
	out[0] = carrier
	return out


## The resolved model name for a unit's model, applying the go-live ordering: the pre-baked loadout
## VARIANT first (a composed mount bake `<hero>#<weapon>+<mountslug>` resolves here because the mount
## folds a slug into the carrier's labels), then — ONLY for the mount carrier, when no variant key
## matched — the OLD fuzzy faction-mount GLB (keeps GF bikes + factions without composed mount bakes on
## their mount). "" → the caller uses the base unit model. `carrier_mount_glb` is "" for non-carrier
## models / mountless units, so a matched variant always wins over the fuzzy mount, and the fuzzy mount
## only ever replaces a base fallback.
func _resolve_carrier_model(base_name: String, labels: Array, faction_folder: String, carrier_mount_glb: String, mount_name: String = "") -> String:
	var variant: String = _resolve_model_variant_name(base_name, labels, faction_folder)
	if not variant.is_empty():
		if carrier_mount_glb.is_empty() or _variant_includes_mount(variant, mount_name, faction_folder):
			return variant
	return carrier_mount_glb


## True when a resolved `<base>#<slug>` variant incorporates the unit's mount slug (or no mount_name
## was supplied). Prevents a foot-only weapon bake from shadowing a faction's mounted model.
func _variant_includes_mount(variant: String, mount_name: String, faction_folder: String) -> bool:
	if mount_name.strip_edges().is_empty() or model_library == null:
		return true
	var mount_slug: String = model_library.variant_slug([mount_name], faction_folder)
	if mount_slug.is_empty():
		return false
	var hash_pos: int = variant.find("#")
	if hash_pos < 0:
		return false
	return mount_slug in variant.substr(hash_pos + 1).split("+")


## Per-model variety: a model that resolves to the BASE model (no shipped variant bake - also when its weapon word
## has no bake of its own, e.g. the VU Ghoul Beast Riders' Lance, whose base key IS the lance form) shows the second
## sculpt `<unit>#var2` on every odd model index when the manifest holds it (VU Bat Horrors: two accepted designs).
## By index, so both multiplayer clients agree. Variant bakes, the mount carrier's fuzzy mount and units without
## `#var2` are unchanged. The ONE per-model name used by the spawn loop AND the prefetch, so the second sculpt is
## downloaded before it is spawned.
const VARIETY_SLUG := "var2"


func _spawn_model_name(unit, labels_per_model: Array, i: int, faction_folder: String, carrier_mount_glb: String) -> String:
	var mount_name: String = ""
	if not carrier_mount_glb.is_empty() and unit != null:
		var raw_mount: Variant = unit.get("mount_name")
		if raw_mount != null:
			mount_name = str(raw_mount)
	var name: String = _resolve_carrier_model(unit.name, labels_per_model[i], faction_folder, carrier_mount_glb, mount_name)
	if not name.is_empty() or i % 2 == 0 or model_library == null:
		return name
	var second: String = "%s#%s" % [unit.name, VARIETY_SLUG]
	return second if model_library.has_model(faction_folder, second) else name


## Per-model resolved variant model name ("" = base) for a unit — the SINGLE derivation shared by the
## prefetch spec builder AND the spawn loop, so every variant a unit needs is DOWNLOADED, not just
## derived at spawn (009). Length == unit.size.
func _unit_model_variant_names(unit, faction_folder: String) -> Array:
	# Same mount folding as the spawn loop, so a composed mount variant `<hero>#<weapon>+<mountslug>` is
	# PREFETCHED (else it resolves at spawn but was never downloaded → "No model found").
	var labels := _model_labels_for_unit(unit, faction_folder)
	var out: Array = []
	for i in range(unit.size):
		out.append(_spawn_model_name(unit, labels, i, faction_folder, ""))
	return out


## Deduplicated prefetch names for a unit: the base model + each distinct NON-EMPTY variant + the
## mount. Pure/static → unit-testable (009: variants MUST be prefetched, deduped so N identical variant
## models don't queue the same key N×). Empty entries (base-fallback models) are dropped.
static func _collect_prefetch_names(base_name: String, variant_names: Array, mount_name: String) -> Array:
	var candidates: Array = [base_name]
	candidates.append_array(variant_names)
	if not mount_name.is_empty():
		candidates.append(mount_name)
	var out: Array = []
	var seen: Dictionary = {}
	for n in candidates:
		var s: String = str(n)
		if not s.is_empty() and not seen.has(s):
			seen[s] = true
			out.append(s)
	return out


## Find the GLB model for a unit. Prefers an on-demand model already cached locally
## (manifest + CDN), then falls back to a bundled GLB probed by name. OPR unit data
## (incl. names) comes exclusively from the API at runtime.
func _find_model_for_unit(unit_name: String, faction_folder: String) -> String:
	if faction_folder.is_empty():
		return ""

	# On-demand model already downloaded? (manifest-driven, content-addressed cache)
	if model_library != null:
		var cached: String = model_library.get_cached_path(faction_folder, unit_name)
		if not cached.is_empty():
			return cached

	# Probe bundled GLBs by name with ResourceLoader.exists() (works in exports).
	var glb_base_path = "res://assets/miniatures/%s/glb/" % faction_folder

	# Try numbered prefixes 01-99
	for i in range(1, 100):
		var prefix = "%02d" % i
		var glb_filename = "%s_%s.glb" % [prefix, unit_name]
		var full_path = glb_base_path + glb_filename

		if ResourceLoader.exists(full_path):
			print("OPRArmyManager: Found model for '%s' -> %s (fallback)" % [unit_name, full_path])
			return full_path

	# Also try without prefix (in case naming convention changes)
	var direct_path = glb_base_path + unit_name + ".glb"
	if ResourceLoader.exists(direct_path):
		print("OPRArmyManager: Found model for '%s' -> %s (direct)" % [unit_name, direct_path])
		return direct_path

	print("OPRArmyManager: No model found for '%s' in %s" % [unit_name, faction_folder])
	return ""


## OPR mount/vehicle upgrades whose name carries one of these words map to a faction GLB containing
## that word (fuzzy). Dedicated per-mount models are a Model Forge follow-up.
const MOUNT_KEYWORDS: Array[String] = ["bike", "jetbike", "mount", "steed", "horse", "chariot",
	"cavalry", "disc", "drake", "wyvern", "hover", "speeder", "beast", "sled", "raptor", "carnosaur",
	"dino", "dinosaur", "lizard", "saurus", "serpent", "snake", "sphinx", "dragon", "monster"]


## The faction GLB name for a unit's mount/vehicle upgrade: consults per-faction mount aliases first,
## then fuzzy keyword matching, then unambiguous same-faction mounted-model fallback. "" -> foot model.
func _find_mount_glb_name(mount_name: String, faction_folder: String) -> String:
	if model_library == null or mount_name.is_empty() or faction_folder.is_empty():
		return ""
	var kws: Array = []
	for w in mount_name.to_lower().split(" ", false):
		if w in MOUNT_KEYWORDS:
			kws.append(w)
	return model_library.resolve_mount_model(faction_folder, mount_name, kws)


## Extract Tough value from unit's special rules
## Returns 0 if no Tough rule found
func _get_tough_value(unit: OPRApiClient.OPRUnit) -> int:
	return _get_tough_value_from_rules(unit.special_rules)


## The skirmish game systems whose Tough ratings are three times their parent system's (Grimdark Future: Firefight
## over Grimdark Future, Age of Fantasy: Skirmish over Age of Fantasy).
const SKIRMISH_SYSTEMS: Array[String] = ["gff", "aofs"]
## Skirmish Tough = 3 x the parent's Tough, and Tough(3) for a parent model without Tough. Source: the 3.6.1 army books,
## every unit present in both a skirmish book and its parent book (448 of 448: skirmish 3 / 9 / 18 = parent 0 / 3 / 6).
const SKIRMISH_TOUGH_RATIO := 3


## The Tough a model's VISUAL size grows with: the same sculpt must have the same size in every game system, so a
## skirmish rating is converted back to its parent system's rating. Gameplay Tough is untouched. A skirmish rating
## outside that conversion gets no Tough growth (warned). Other systems keep their own rating.
static func visual_tough(tough: int, system: String) -> int:
	if not SKIRMISH_SYSTEMS.has(system.strip_edges().to_lower()):
		return tough
	if tough <= SKIRMISH_TOUGH_RATIO:
		return 0
	if tough % SKIRMISH_TOUGH_RATIO != 0:
		push_warning("OPRArmyManager.visual_tough: skirmish Tough(%d) has no parent rating; drawn without Tough growth" % tough)
		return 0
	return tough / SKIRMISH_TOUGH_RATIO


## Calculate model scale based on Tough value
## Formula: scale = 1.05^(tough/3)
## Tough(0)=1.0, Tough(3)=1.05, Tough(6)=1.10, Tough(12)=1.22
func _calculate_model_scale(tough: int) -> float:
	return pow(1.05, tough / 3.0)


## The base-driven height target (mm, before the Tough factor): 25mm bases get +3mm, otherwise = the
## base long side. Single source for the infantry fit AND the rider-constant mount fit (which applies it
## to RIDER_ANATOMY_BASE_MM so a mounted rider matches a foot trooper).
static func _height_target_mm(base_long_mm: int) -> float:
	return float(base_long_mm + 3 if base_long_mm <= 25 else base_long_mm)


## True if a unit has the OPR "Aircraft" rule. Aircraft sit on a tall flight stand (they must move
## every turn, can't be charged, etc.). Flying is a DIFFERENT rule and does NOT hover — a Flying model
## stands on its base like everything else.
func _is_aircraft_from_rules(rules: Array) -> bool:
	for r in rules:
		if String(r).strip_edges().to_lower().begins_with("aircraft"):
			return true
	return false


## Visual hover height (m): a fixed tall flight stand for Aircraft, else 0 (on the table). Single source
## of truth for the GLB fit, the procedural fallback and the save/load rebuild. Flying no longer floats:
## every Flying model (and its mount) stands on its base.
func _hover_lift_m(rules: Array) -> float:
	return AIRCRAFT_HOVER_M if _is_aircraft_from_rules(rules) else 0.0


## Orients AND centres a GLB on its base. On an OVAL base it rotates the model's long axis relative
## to the base's long axis (depth/Z when base_depth >= base_width — the AF oval parse always puts the
## long side into depth, so in-game oval bases are Z-long); on every base shape it translates the
## mesh footprint centre onto the base centre (translation only, no scale change). Y-only rotation,
## so it leaves the uniform scale and y-offset intact.
##
## Vehicles AND mounts (cross_align=false): the MODEL's long axis runs ALONG the base's long axis (a
## tank — or a snake / chariot — sits front-to-back down its oval). The model's long axis comes ONLY
## from the per-entry manifest `long_axis` marker ("x"/"z", authoring truth); without a marker the
## legacy +Z convention holds (model long axis = Z → no turn on the standard Z-long oval), keeping
## every live model byte-identical.
##
## The AABB is used ONLY to centre the footprint; it never drives rotation. An earlier
## decisive-aspect inference (QA r4–r7) was removed: an XZ footprint cannot distinguish body LENGTH
## from WINGSPAN — a 43-faction blob sweep found live wide/winged models (avatars, greater mutated:
## shoulders/wings spread in X, facing +Z) that the aspect gate would have turned sideways, and the
## coiled great-snakes blob (X-wide, +Z-facing) already proved geometry cannot express intent. Only
## the producer knows the authored facing, so rotation is opt-in per manifest entry.
##
## Walkers (cross_align=true): sit CROSSWISE ("quer") — DETERMINISTICALLY, ignoring the AABB. A
## biped's footprint is near-square (e.g. 0.672 x 0.642), so the AABB "long axis" is just noise
## that rotated identical walkers inconsistently. Instead we orient the model's default forward
## (+Z) ACROSS the base's long axis purely from the base geometry, so every walker is consistent.
## (Near-square means the exact facing barely shows; if it ever reads 90° off, flip the rotate.)
func _align_to_oval_long_axis(glb: Node3D, aabb: AABB, base_is_oval: bool,
		base_width: float, base_depth: float, cross_align: bool = false,
		long_axis_override: String = "") -> void:
	if glb == null:
		return
	if base_is_oval:
		var base_long_is_z: bool = base_depth >= base_width
		if cross_align:
			# WALKER: faces ACROSS the base's long axis (its +Z onto the SHORT side), deterministic.
			if base_long_is_z:
				glb.rotate_y(PI / 2.0)
		else:
			# VEHICLE / MOUNT: the model's long axis onto the base's long axis, driven ONLY by the
			# manifest marker; without one the legacy Z-long assumption holds (no turn on the
			# standard Z-long oval).
			var model_long_is_x: bool = long_axis_override == "x"
			if model_long_is_x == base_long_is_z:
				glb.rotate_y(PI / 2.0)
	_center_model_footprint(glb, aabb)


## Translates the model horizontally so its mesh footprint centre lands on the base centre (the
## wrapper origin); rotation, scale and the y-offset are untouched. Some GLBs (the havoc bike)
## author their mesh off the origin, which hung the model over one side of its base.
func _center_model_footprint(glb: Node3D, aabb: AABB) -> void:
	var footprint: AABB = glb.transform * aabb
	var centre: Vector3 = footprint.get_center()
	glb.position.x -= centre.x
	glb.position.z -= centre.z


## A walker unit (named "… Walker") sits crosswise ("quer") on its oval base instead of aligned
## to the long axis, so a biped faces forward rather than lying down the length of the base.
func _is_walker(unit_name: String) -> bool:
	return "walker" in unit_name.to_lower()


## Whether a model faces CROSSWISE on its oval base (a walker's quer facing) vs runs lengthwise like a
## vehicle. A MOUNT is never crosswise — a snake / chariot / beast sits lengthwise down its oval like a
## vehicle (go-live) — so the mount flag overrides the walker-name heuristic.
func _model_faces_crosswise(unit_name: String, is_mount: bool) -> bool:
	return _is_walker(unit_name) and not is_mount


## A manifest base can replace a fallback when the book supplied no usable dimensions.
func _apply_manifest_base_overrides(army: OPRApiClient.OPRArmy) -> void:
	if model_library == null or army == null or army.faction_folder.is_empty():
		return
	for unit in army.units:
		if unit.base_stock_tough > 0:
			continue
		var spec: Dictionary = model_library.base_override_mm(army.faction_folder, unit.name)
		if spec.is_empty():
			continue
		var square_val: Variant = spec.get("square", "")
		var round_val: Variant = spec.get("round", "")
		if unit.base_is_square and OPRApiClient._is_usable_base_value(square_val):
			# AoF:R square/rectangular base — same WIDTHxDEPTH convention as the AF parse.
			var pq: Array = OPRApiClient._parse_base_size(square_val, unit.base_size_round)
			unit.base_width_mm = int(pq[1])
			unit.base_depth_mm = int(pq[2])
			unit.base_size_round = maxi(int(pq[1]), int(pq[2]))
			unit.base_size_square = unit.base_size_round
			unit.base_from_tough = false
		elif OPRApiClient._is_usable_base_value(round_val):
			var pr: Array = OPRApiClient._parse_base_size(round_val, unit.base_size_round)
			unit.base_is_oval = bool(pr[0])
			unit.base_is_square = false
			unit.base_width_mm = int(pr[1])
			unit.base_depth_mm = int(pr[2])
			unit.base_size_round = maxi(int(pr[1]), int(pr[2]))
			unit.base_from_tough = false


## Computes scale + vertical offset so a GLB fits its base nicely.
##
## Rule against scale-creep:
##   - height target ~ base size (Tough makes it slightly taller) -> slim bipeds.
##   - footprint cap: largest horizontal extent <= 125% of the base long side
##     (oval: the long axis) -> wide vehicles/drones don't spill over.
##   - the SMALLER of the two factors wins (min), so both constraints hold.
## Aircraft additionally sit on a caller-supplied flight-stand lift; every other model stands on its base.
## base_long_mm = base long side in mm (round: diameter; oval: longer axis).
## RIDER-CONSTANT fit: a model with a rider `body` node gets the rider-anatomy scale — exactly the
## standard 25mm-trooper height target applied to the rider body (RIDER_ANATOMY_BASE_MM), independent of
## the mount's base AND of Tough, and NOT footprint-capped (the mount's size follows the model's own
## proportions; the >2.5x warning below guards mis-authored comps). It engages for is_mount (hero-mount
## upgrades) AND — regardless of the resolution path — whenever the body is geometrically a RIDER: its
## bottom sits >= RIDER_ELEVATION_MIN_RATIO of its height above the model's lowest point (a mounted-by-
## default UNIT like the Skeleton Chariot has no mount_name, but its crew rides just the same). Grounding
## is on the whole model's lowest point (the mount's feet / wheels, BELOW the rider) so the mount stands
## on its base instead of the rider being buried onto it. is_mount WITHOUT a body node (legacy fuzzy
## mount GLBs, e.g. GF bikes) keeps the base-driven fit unchanged.
## fit_scale: optional per-entry manifest multiplier (default 1.0) applied MULTIPLICATIVELY to the
## computed scale on every path (grounding recomputed after) — a deliberate artistic size correction
## (first user: scarab swarms at 0.5, whose base-fitted mound reads too large).
## true_size: the manifest says the figure was built in real millimetres: scale 1 before fit_scale, so neither the height
## target (Tough), the base stretch nor the footprint cap applies; it may overhang its base.
## Returns { "scale": float, "y_offset": float, "height": float }.
## #1891: moves the visible figure (`glb`, the wrapper's child) by the `ModelLibrary.VISUAL_CENTRE_OFFSET_MM` row of the
## key it resolves to, turned with the figure's own yaw; the wrapper (the model's position for every rule) does not move.
static func apply_visual_centre(glb: Node3D, library: ModelLibrary, faction: String, glb_name: String, fitted_height_m: float) -> void:
	if glb == null or library == null:
		return
	var off := library.visual_centre_offset_m(faction, glb_name, fitted_height_m)
	if off != Vector3.ZERO:
		glb.position += Basis(Vector3.UP, glb.rotation.y) * off


func _compute_model_fit(aabb: AABB, base_long_mm: int, tough: int, hover_lift_m: float, base_short_mm: int = -1, fit_to_base: bool = false, body_aabb: AABB = AABB(), is_mount: bool = false, fit_scale: float = 1.0, true_size: bool = false) -> Dictionary:
	# Contract v1.2: when the GLB carries a named `body` node, the BODY box drives HEIGHT **and the
	# horizontal footprint cap** — composed parts (a banner pole, a raised great weapon, a protruding
	# bow) can neither shrink the body nor change the model's scale. Measuring the cap on the COMBINED
	# box made weapon VARIANTS of one unit render at different sizes (snakemen #greatweapon 1.15x larger,
	# giant #bow/#royalbow smaller — identical bodies, different weapon overhang). Parts may overhang the
	# base like any mini's weapon does. Empty body_aabb (legacy single-mesh models) → combined, unchanged.
	var has_body: bool = body_aabb.size.y > 0.0
	# Geometric rider detection: the body floats well above the model's lowest point → it rides on
	# something (steed / chariot deck / beast). A small offset is below-feet-part noise (a bow tip
	# lowers the combined min by up to ~0.11 body heights on the real blobs), NOT a rider.
	var body_elevated: bool = has_body \
		and (body_aabb.position.y - aabb.position.y) >= body_aabb.size.y * RIDER_ELEVATION_MIN_RATIO
	var rider_mode: bool = has_body and (is_mount or body_elevated)
	var height_aabb: AABB = body_aabb if has_body else aabb
	# GROUNDING: infantry ground on the body's feet (a below-feet bow must not float the model). A MOUNT
	# (either flavour: hero-mount or geometrically detected rider) grounds on the COMBINED lowest point
	# (the mount's feet / wheels sit below the rider `body`), so the mount stands on the base rather
	# than being pushed down until the rider touches it.
	var ground_aabb: AABB = aabb if (is_mount or rider_mode or not has_body) else body_aabb
	var raw_height: float = height_aabb.size.y
	var raw_footprint: float = max(height_aabb.size.x, height_aabb.size.z)
	if raw_height <= 0.0 or raw_footprint <= 0.0:
		return {"scale": 0.001, "y_offset": 0.003, "height": 0.03}

	# Height target. Rider mode (HARD RULE, QA r3): the mounted rider's height must EQUAL the foot
	# infantry model's — the standard 25mm-trooper target on the rider body, NO Tough factor (Tough 3–18
	# is the mount's stat, not the rider's anatomy) and NO base-size influence (the mount's 60–160mm base
	# must not inflate the rider). Otherwise: 25mm bases get +3mm, else = base; Tough scales it mildly.
	var height_scale: float
	if rider_mode:
		height_scale = _height_target_mm(RIDER_ANATOMY_BASE_MM) * 0.001 / raw_height
	else:
		var target_height_m: float = _height_target_mm(base_long_mm) * 0.001 * _calculate_model_scale(tough)
		height_scale = target_height_m / raw_height

	# Footprint cap (on the BODY box when present — see above). Round base: cap to base_long x
	# FOOTPRINT_MAX_RATIO (organic overhang ok). Oval/rectangular base (base_short < base_long): fit
	# WITHIN BOTH axes at OVAL_FOOTPRINT_RATIO, so a wide/square hull can't overhang the narrow side
	# (the vehicle scale-creep). Uniform scale, so the tighter axis wins; raw_footprint = the measured
	# box's longer horizontal side, raw_short the shorter.
	var short_mm: int = base_short_mm if base_short_mm > 0 else base_long_mm
	var footprint_scale: float
	if short_mm < base_long_mm:
		var raw_short: float = max(0.001, min(height_aabb.size.x, height_aabb.size.z))
		footprint_scale = min(
			base_long_mm * OVAL_FOOTPRINT_RATIO * 0.001 / raw_footprint,
			short_mm * OVAL_FOOTPRINT_RATIO * 0.001 / raw_short)
	else:
		# Round base: organic infantry may overhang (FOOTPRINT_MAX_RATIO). A Tough-derived
		# vehicle/monster base (fit_to_base, no Army Forge recommendation) IS the intended footprint,
		# so fill it exactly — no overhang.
		var round_ratio: float = 1.0 if fit_to_base else FOOTPRINT_MAX_RATIO
		footprint_scale = base_long_mm * round_ratio * 0.001 / raw_footprint

	# Rider mode: the rider-constant scale is EXACT — the footprint never caps it (the mount's size
	# follows the model's own proportions); the >2.5x warning below is the only footprint guard.
	var final_scale: float = height_scale if rider_mode else min(height_scale, footprint_scale)
	if true_size:
		final_scale = 1.0
	# Optional per-entry manifest correction (default 1.0): multiplicative, AFTER the normal fit, so
	# grounding and heights below are recomputed from the corrected scale.
	if fit_scale > 0.0 and fit_scale != 1.0:
		final_scale *= fit_scale

	# Defensive: a composed mount is rider-normalized, so its footprint should land near its base. If
	# the scale still spills the COMBINED footprint far over the base (a mis-authored / non-normalized
	# comp), warn rather than silently ship a table-filling regression.
	if not true_size and (is_mount or rider_mode) and max(aabb.size.x, aabb.size.z) * final_scale > base_long_mm * 0.001 * 2.5:
		push_warning("OPRArmyManager: mounted model footprint %.3fm exceeds base %dmm by >2.5x (rider-constant fit)" % [max(aabb.size.x, aabb.size.z) * final_scale, base_long_mm])

	# Feet on the base top (the base is 3mm tall); Aircraft additionally sit on a flight stand (lift).
	# Ground on ground_aabb's minimum-y: the body's feet for infantry, the mount's feet for a mount.
	var lift: float = hover_lift_m
	var y_offset: float = -ground_aabb.position.y * final_scale + 0.003 + lift

	# Collision/visual height: the whole model for a mount (rider + beast/cart), the body otherwise.
	var visible_height: float = (aabb.size.y if (is_mount or rider_mode) else raw_height) * final_scale + lift
	return {
		"scale": final_scale,
		"y_offset": y_offset,
		"height": visible_height,
	}


## Calculate the combined AABB (bounding box) of a 3D model and all its children, expressed in
## `node`'s local space. Each mesh's box is composed through EVERY ancestor transform up to `node`
## (via _relative_transform) — NOT just the mesh's own local transform. A composed / re-exported GLB
## can carry its scale on an ANCESTOR node instead of the mesh node (e.g. the mummified "skeleton
## beast" mount: mesh accessor ~1u, a parent node scales it ~5.8x); reading only the mesh's local
## transform under-measures the model and the base-fit then scales it grossly too large (the
## table-filling-mount bug). Flat single-mesh models (the mesh is a direct child of `node`) are
## unaffected — the composed transform equals the mesh's own transform there.
func _get_model_aabb(node: Node3D) -> AABB:
	var combined_aabb = AABB()
	var first = true

	# Recursively collect AABBs from all MeshInstance3D children
	var nodes_to_check: Array[Node] = [node]
	while not nodes_to_check.is_empty():
		var current = nodes_to_check.pop_back()
		nodes_to_check.append_array(current.get_children())

		if current is MeshInstance3D:
			var mesh_instance = current as MeshInstance3D
			if mesh_instance.mesh:
				var mesh_aabb = mesh_instance.mesh.get_aabb()
				# Express the mesh box in `node`'s space via the full ancestor chain, not just the
				# mesh's own transform, so scale carried on a parent node is not dropped.
				var transformed_aabb = _relative_transform(mesh_instance, node) * mesh_aabb
				if first:
					combined_aabb = transformed_aabb
					first = false
				else:
					combined_aabb = combined_aabb.merge(transformed_aabb)

	return combined_aabb


## The AABB of the named `body` node (contract v1.2), in `node`'s local space, or an EMPTY AABB when the
## GLB has no body node (the 1014 legacy single-mesh models — caller then measures the combined aabb).
## Model Forge re-bakes composed units with a `body` node so height + grounding ignore attached parts.
func _get_body_aabb(node: Node3D) -> AABB:
	var body := _find_body_node(node)
	if body == null:
		return AABB()
	var combined := AABB()
	var first := true
	var stack: Array[Node] = [body]
	while not stack.is_empty():
		var current = stack.pop_back()
		stack.append_array(current.get_children())
		if current is MeshInstance3D and (current as MeshInstance3D).mesh:
			var mi := current as MeshInstance3D
			var box: AABB = _relative_transform(mi, node) * mi.mesh.get_aabb()
			if first:
				combined = box
				first = false
			else:
				combined = combined.merge(box)
	return combined


## First descendant Node3D named "body" (case-insensitive), or null.
func _find_body_node(node: Node) -> Node3D:
	if node is Node3D and node.name.to_lower() == "body":
		return node
	for child in node.get_children():
		var found := _find_body_node(child)
		if found != null:
			return found
	return null


## Transform composing local transforms from `from_node` up to (excluding) `ancestor`, so a mesh nested
## under the body node is expressed in the model root's space without needing valid global transforms.
func _relative_transform(from_node: Node3D, ancestor: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n: Node = from_node
	while n != null and n != ancestor:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf


## Adjust Trellis-generated GLB materials for better visibility
## Trellis bakes very dark textures — subtle emission + roughness fix compensates
func _brighten_trellis_materials(node: Node) -> void:
	var nodes_to_check: Array[Node] = [node]
	while not nodes_to_check.is_empty():
		var current = nodes_to_check.pop_back()
		nodes_to_check.append_array(current.get_children())

		if current is MeshInstance3D:
			var mesh_instance = current as MeshInstance3D
			if not mesh_instance.mesh:
				continue
			for surface_idx in range(mesh_instance.mesh.get_surface_count()):
				var mat = mesh_instance.mesh.surface_get_material(surface_idx)
				if mat is StandardMaterial3D:
					var adjusted_mat = mat.duplicate() as StandardMaterial3D
					# Force non-metallic so ambient/fill light works as diffuse
					adjusted_mat.metallic = 0.0
					adjusted_mat.roughness = 0.7
					# Crisp models up close: anisotropic mipmap filtering, and
					# regenerate mipmaps for runtime GLTF textures, which Godot loads
					# without a mip chain (godotengine/godot#100481) so they shimmer
					# and alias on small minis.
					adjusted_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
					adjusted_mat.albedo_texture = _ensure_texture_mipmaps(adjusted_mat.albedo_texture)
					adjusted_mat.normal_texture = _ensure_texture_mipmaps(adjusted_mat.normal_texture)
					adjusted_mat.roughness_texture = _ensure_texture_mipmaps(adjusted_mat.roughness_texture)
					adjusted_mat.emission_texture = _ensure_texture_mipmaps(adjusted_mat.emission_texture)
					adjusted_mat.ao_texture = _ensure_texture_mipmaps(adjusted_mat.ao_texture)
					mesh_instance.mesh.surface_set_material(surface_idx, adjusted_mat)


## Match the legacy _brighten_trellis_materials look on a ctex model (E1/E2). The game renders the
## TRELLIS-baked albedo as FLAT DIFFUSE (metallic 0, roughness 0.7) — there are no reflection probes,
## so an ORM-driven metallic surface renders dark, and this batch's ORM metal channel additionally
## produced black hull blotches on vehicles. So we force the same non-metallic diffuse the legacy path
## uses and drop the ORM metallic/roughness textures, plus anisotropic filtering for crisp small minis.
## Operates only on the surface OVERRIDE materials CtexLoader.apply_to_mesh set — never the .ctex data.
func _brighten_ctex_materials(node: Node) -> void:
	for child in node.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if mi.mesh == null:
			continue
		for surface_idx in range(mi.mesh.get_surface_count()):
			var mat := mi.get_surface_override_material(surface_idx) as StandardMaterial3D
			if mat == null:
				continue
			CtexLoader.brighten_once(mat)


## Returns a copy of [param tex] with a generated mipmap chain, for runtime GLTF
## textures that Godot loads without mipmaps (godotengine/godot#100481). Returns the
## texture unchanged when it already has mipmaps, is empty, or is GPU-compressed
## (mipmaps cannot be generated on compressed data).
func _ensure_texture_mipmaps(tex: Texture2D) -> Texture2D:
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.has_mipmaps() or img.is_compressed():
		return tex
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _on_army_loaded(army: OPRApiClient.OPRArmy) -> void:
	print("Army loaded: %s (faction: %s)" % [army.name, army.faction_name])


func _on_import_failed(error: String) -> void:
	push_error("OPR Import failed: %s" % error)


# === Transport(X) — embark state + tray parking (NML-105 S1) ================================
# Design decisions settled with the maintainer (2026-07-22). The embark STATE lives in
# unit_properties (save-stable unit ids, never node refs); the embarked models park on their
# owner's army tray through the SAME slot books as dead parking (one tray, contiguous per-unit
# blocks, so dead and embarked models can never collide on a slot) — but WITHOUT the dead
# desaturation and WITHOUT the "deleted" meta: an embarked model keeps its colours and carries
# meta "embarked" instead. The interaction gates, the radial intents, the 6" disembark placer,
# the targeting locks, destruction, MP sync and the save bump are the follow-up commits of
# this branch (see the plan's S1 list).

## A unit's embark state changed (embarked=true: it went inside `transport`). UI badges, unit
## cards and the MP sync layer all hang off this one choke point.
signal unit_embark_changed(unit: GameUnit, transport: GameUnit, embarked: bool)


## Transport(X) capacity of a unit's rules; 0 = not a transport.
func transport_capacity(unit: GameUnit) -> int:
	if unit == null:
		return 0
	return TransportState.capacity_of_rules(unit.get_special_rules())


## The transport a unit currently sits in (resolved over the save-stable unit id), or null.
func transport_of(unit: GameUnit) -> GameUnit:
	if unit == null:
		return null
	var tid := str(unit.unit_properties.get("embarked_in", ""))
	return get_game_unit_by_id(tid) if not tid.is_empty() else null


## The transport `unit` sits in, by itself or as the Hero of the unit that boarded, or null.
func ride_of(unit: GameUnit) -> GameUnit:
	var own := transport_of(unit)
	return own if own != null or unit == null else transport_of(unit.get_attached_to())


## The LIVE units embarked in `transport` (stale/destroyed ids are skipped, not repaired here).
func cargo_units(transport: GameUnit) -> Array:
	var out: Array = []
	if transport == null:
		return out
	for tid in transport.unit_properties.get("cargo_unit_ids", []):
		var u := get_game_unit_by_id(str(tid))
		if u != null and not SoloController.unit_gone(u):
			out.append(u)
	return out


## Spaces the whole JOINED unit (unit + attached heroes, alive models only) occupies —
## TransportState.UNTRANSPORTABLE if any model can never embark (the unit embarks whole).
func unit_embark_spaces(unit: GameUnit) -> int:
	if unit == null:
		return TransportState.UNTRANSPORTABLE
	var descs: Array = []
	var chain: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		chain.append_array(unit.get_attached_heroes())
	for c in chain:
		var member := c as GameUnit
		if member == null:
			continue
		var hero := member.is_hero()
		var tough := TransportState.tough_of_rules(member.get_special_rules())
		for _m in member.get_alive_models():
			descs.append({"hero": hero, "tough": tough})
	return TransportState.spaces_of_models(descs)


## Spaces already taken inside `transport` by its current cargo.
func transport_used_spaces(transport: GameUnit) -> int:
	var used := 0
	for u in cargo_units(transport):
		var s := unit_embark_spaces(u as GameUnit)
		if s > 0:
			used += s
	return used


## Embark reach (metres, base edge to base edge): one alive model of the joined unit standing this
## close to a friendly transport model may climb in. Rules 3.6 (EPOCH_73_V36) widens it to 2", the
## epoch-72 leg keeps the table's old 1". The one selector; the radial's Embark offer reads it.
static func embark_reach_m() -> float:
	return 2.0 * 0.0254 if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 else 0.0254


## Embark gate — {ok: bool, reason: String}. The legality verdict comes from the rules core
## (`NmlCore.transport_can_embark`); this adapter only formats the English UI/battle-log text.
func can_embark(unit: GameUnit, transport: GameUnit) -> Dictionary:
	if unit == null or transport == null:
		return {"ok": false, "reason": "no unit/transport"}
	var cap := transport_capacity(transport)
	var need := unit_embark_spaces(unit)
	var used := transport_used_spaces(transport)
	var verdict: Dictionary = CoreActivation.rules_core().transport_can_embark({
		"capacity": cap,
		"destroyed": transport.is_destroyed(),
		"same_unit": unit == transport,
		"friendly": int(unit.unit_properties.get("player_id", 0)) == int(transport.unit_properties.get("player_id", 0)),
		"unit_riding": transport_of(unit) != null,
		"transport_riding": transport_of(transport) != null,
		"unit_spaces": need,
		"used_spaces": used,
	})
	if bool(verdict.get("ok", false)):
		return {"ok": true, "reason": ""}
	match str(verdict.get("code", "")):
		"not_a_transport":
			return {"ok": false, "reason": "%s is not a transport" % transport.get_name()}
		"transport_destroyed":
			return {"ok": false, "reason": "%s is destroyed" % transport.get_name()}
		"self_embark":
			return {"ok": false, "reason": "a transport cannot embark itself"}
		"enemy_transport":
			return {"ok": false, "reason": "%s belongs to the other player" % transport.get_name()}
		"already_embarked":
			return {"ok": false, "reason": "%s is already embarked" % unit.get_name()}
		"transport_embarked":
			return {"ok": false, "reason": "%s is itself embarked" % transport.get_name()}
		"untransportable":
			return {"ok": false, "reason": "%s cannot be transported (Tough too high — %s Transport(X))" % [unit.get_name(), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))]}
		"no_space":
			return {"ok": false, "reason": "not enough space in %s (needs %d, %d free of Transport(%d))" % [transport.get_name(), int(verdict.get("need", need)), int(verdict.get("free", 0)), int(verdict.get("capacity", cap))]}
	return {"ok": false, "reason": "cannot embark"}


## Flip a unit's embark state and park/return its models (joined heroes included). Embark runs
## the can_embark gate; disembark places the unit through the 6" auto-formation placer (grill
## decision 3 — the player adjusts afterwards) and falls back to the stashed pre-embark
## transforms only when the placer finds no full-unit spot. `exit_toward` opens the formation
## toward a world point (Vector3.INF = the transport's facing). Returns whether state changed.
func set_unit_embarked(unit: GameUnit, transport: GameUnit, embarked: bool,
		exit_toward: Vector3 = Vector3.INF, override_spots: Array = []) -> bool:
	if unit == null:
		return false
	var exit_spots: Array = []
	if embarked:
		if not bool(can_embark(unit, transport).get("ok", false)):
			return false
		unit.unit_properties["embarked_in"] = transport.unit_id
		# S1.5 (community #160): embarked cargo is CARGO, never an independent Ambush reserve —
		# its passengers ride the transport's own reserve and arrive INSIDE it. Without this,
		# both arrival loops would ALSO place the cargo on the table (double arrival).
		unit.unit_properties["ambush_reserve"] = false
		unit.unit_properties.erase("waits_off_table")
		var cargo: Array = transport.unit_properties.get("cargo_unit_ids", [])
		if not cargo.has(unit.unit_id):
			cargo.append(unit.unit_id)
		transport.unit_properties["cargo_unit_ids"] = cargo
	else:
		var t := transport_of(unit)
		if t == null:
			return false
		if transport == null:
			transport = t
		# #210: the cursor-placement ghost hands PLAYER-CHOSEN spots in (already validated
		# against the fully-within-6" zone + overlap); without them the auto-placer decides.
		exit_spots = override_spots
		if exit_spots.is_empty() and RegimentExitTable.is_block(self, unit):   # without room it takes `return_spots`, where its tray still is
			exit_spots = RegimentExitTable.stand(_exit_main(), unit, transport, exit_toward)
		elif exit_spots.is_empty():
			exit_spots = disembark_positions(transport, unit, exit_toward)
		unit.unit_properties.erase("embarked_in")
		var cargo2: Array = transport.unit_properties.get("cargo_unit_ids", [])
		cargo2.erase(unit.unit_id)
		transport.unit_properties["cargo_unit_ids"] = cargo2
	var exit_i := 0
	# Pre-embark spots ride unit_properties ("embark_return_spots", [[x,y,z,yaw],...]) so they
	# SURVIVE a save (node metas do not) — the placer's formation wins on exit, the spots are
	# only the no-full-spot fallback.
	var return_spots: Array = [] if embarked else unit.unit_properties.get("embark_return_spots", [])
	var collect_spots: Array = []
	var pid: int = int(unit.unit_properties.get("player_id", 1))
	var chain: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		chain.append_array(unit.get_attached_heroes())
	for c in chain:
		var member := c as GameUnit
		if member == null:
			continue
		for m in member.get_alive_models():
			var node: Node3D = (m as ModelInstance).node
			if node == null or not is_instance_valid(node):
				continue
			if embarked:
				if object_manager != null and object_manager.has_method("end_glide"):
					object_manager.end_glide(node)
				collect_spots.append([node.global_position.x, node.global_position.y,
					node.global_position.z, node.rotation.y])
				node.set_meta("embarked", true)
				var slot := _claim_dead_slot(pid, node, "embark:%s" % member.unit_id)
				if slot != Vector3.ZERO:
					node.global_position = slot
			else:
				_release_dead_slot(pid, node)
				if node.has_meta("embarked"):
					node.remove_meta("embarked")
				if exit_i < exit_spots.size():
					node.global_position = exit_spots[exit_i]
				elif exit_i < return_spots.size():
					var sp: Array = return_spots[exit_i]
					node.global_position = Vector3(float(sp[0]), float(sp[1]), float(sp[2]))
					node.rotation.y = float(sp[3])
				exit_i += 1
	if embarked:
		unit.unit_properties["embark_return_spots"] = collect_spots
	else:
		unit.unit_properties.erase("embark_return_spots")
	unit_embark_changed.emit(unit, transport, embarked)
	rebuild_tray_groups(pid)
	return true


## NML-105 — the 6" auto-formation disembark placer (grill decision 3: one click gives the
## DIRECTION, the engine places legally, the player may adjust afterwards). Deterministic
## concentric arcs around the transport, opened toward `exit_toward`: ring by ring, angles
## fanning out from the exit bearing, each candidate checked against (a) the rule's zone —
## the model base FULLY within 6" of the transport's base edge (GF v3.5.1: "must stay fully
## within 6\" of it when exiting") — and (b) overlap against every other live base and the
## already-placed models (bounding-circle test, the adjust pass owns exactness). Terrain
## legality is deliberately NOT gated here yet (sandbox tables are hand-built; the player
## adjusts) — noted in the plan. Returns [] when not every model finds a spot (caller falls
## back to the stashed pre-embark transforms rather than placing a half unit).
const DISEMBARK_ZONE_IN := 6.0
const DISEMBARK_GAP_M := 0.012   # base-edge gap inside the formation (< 1", keeps the chain linked)
func disembark_positions(transport: GameUnit, unit: GameUnit, exit_toward: Vector3 = Vector3.INF) -> Array:
	return _exit_positions(transport, unit, exit_toward, false)


func _exit_main() -> Node:
	return get_parent() if get_parent() != null and "object_manager" in get_parent() else get_node_or_null("/root/Main")


## Solo uses the complete core formation or stays aboard. Manual exits and spills keep their placer.
func solo_disembark_positions(transport: GameUnit, unit: GameUnit, exit_toward: Vector3) -> Array:
	if transport != null and unit != null and RegimentExitTable.is_block(self, unit):
		return RegimentExitTable.leave(_exit_main(), unit, transport, exit_toward)
	return _exit_positions(transport, unit, exit_toward, true)


func _exit_positions(transport: GameUnit, unit: GameUnit, exit_toward: Vector3, solo: bool) -> Array:
	if transport == null or unit == null:
		return []
	var t_model: ModelInstance = null
	for tm in transport.models:
		var cmi := tm as ModelInstance
		if cmi.node != null and is_instance_valid(cmi.node):
			t_model = cmi
			if cmi.is_alive:
				break   # alive model preferred; a dead one is the DESTROYED-spill fallback
	if t_model == null:
		return []
	var t_shape := SeparationChecker.shape_for_model(t_model)
	var t_r: float = t_shape.bounding_radius() if t_shape != null else SeparationChecker.DEFAULT_BASE_RADIUS_M
	var main_node := _exit_main()
	var om: Node = main_node.object_manager if main_node != null else null
	var rest: Array = om.enter_rest(true) if om != null else []
	var t_pos := RegimentExitTable.carrier_place(transport, main_node)
	var t_xf: Transform3D = t_model.node.global_transform
	if not t_model.is_alive and t_model.node.has_meta("revive_transform"):
		t_xf = t_model.node.get_meta("revive_transform")
	var dir: Vector3 = exit_toward - t_pos if exit_toward != Vector3.INF else -t_xf.basis.z
	dir.y = 0.0
	if dir.length_squared() < 0.000001:
		dir = Vector3(0, 0, -1)
	var dir_angle := atan2(dir.normalized().z, dir.normalized().x)
	# The moving chain (unit + attached heroes) and every OTHER live base as blockers.
	var chain: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		chain.append_array(unit.get_attached_heroes())
	var radii := PackedFloat64Array()
	for c in chain:
		var member := c as GameUnit
		if member == null:
			continue
		for m in member.get_alive_models():
			var mi := m as ModelInstance
			if mi.node == null or not is_instance_valid(mi.node):
				continue
			var sh := SeparationChecker.shape_for_model(mi)
			radii.append(sh.bounding_radius() if sh != null else SeparationChecker.DEFAULT_BASE_RADIUS_M)
	if radii.is_empty():
		if om != null:
			om.leave_rest(rest)
		return []
	var blockers: Array = []   # [{p: Vector3, r: float}] — every live base not in the moving chain
	for g in game_units.values():
		var gu := g as GameUnit
		if gu == null or chain.has(gu):
			continue
		for om_m in gu.get_alive_models():
			var oi := om_m as ModelInstance
			if oi.node == null or not is_instance_valid(oi.node) or bool(oi.node.get_meta("embarked", false)) \
					or bool(oi.node.get_meta("deleted", false)):
				continue
			var osh := SeparationChecker.shape_for_model(oi)
			blockers.append({"p": oi.node.global_position,
				"r": (osh.bounding_radius() if osh != null else SeparationChecker.DEFAULT_BASE_RADIUS_M)})
	if om != null:
		om.leave_rest(rest)
	if solo:
		var discs := PackedFloat64Array()
		for blocker in blockers:
			var p: Vector3 = blocker.p
			discs.append_array(PackedFloat64Array([p.x, p.y, p.z, blocker.r]))
		return Array(CoreActivation.rules_core().passenger_exit(t_pos, t_r, dir_angle, radii, discs))
	var zone_m := DISEMBARK_ZONE_IN * INCHES_TO_METERS
	var out: Array = []
	var placed: Array = []   # [{p, r}]
	for m_r: float in radii:
		var found := Vector3.INF
		var ring := 0
		while found == Vector3.INF and ring < 6:
			var ring_dist: float = t_r + m_r + DISEMBARK_GAP_M + float(ring) * (2.0 * m_r + DISEMBARK_GAP_M)
			# Rule zone: the base's FARTHEST point stays within 6" of the transport's base edge.
			if (ring_dist - t_r) + m_r > zone_m:
				break
			var step: float = 2.0 * asin(clampf((m_r + DISEMBARK_GAP_M * 0.5) / ring_dist, 0.05, 0.95))
			var k := 0
			while found == Vector3.INF and float(k) * step < PI + step:
				for side in ([0] if k == 0 else [1, -1]):
					var ang: float = dir_angle + float(side) * float(k) * step
					var cand := t_pos + Vector3(cos(ang), 0.0, sin(ang)) * ring_dist
					cand.y = t_pos.y
					var clear := true
					for b in blockers:
						if cand.distance_to((b as Dictionary)["p"]) < m_r + float((b as Dictionary)["r"]) + 0.001:
							clear = false
							break
					if clear:
						for pl in placed:
							if cand.distance_to((pl as Dictionary)["p"]) < m_r + float((pl as Dictionary)["r"]) + 0.001:
								clear = false
								break
					if clear:
						found = cand
						break
				k += 1
			ring += 1
		if found == Vector3.INF:
			return []   # not every model fits — caller falls back, never a half-placed unit
		placed.append({"p": found, "r": m_r})
		out.append(found)
	return out


## NML-105 destruction spill — the STATE half (GF v3.5.1 Transport: if a transport is
## destroyed, its cargo takes a dangerous terrain test, becomes Shaken, and must sit
## wholly within 6\" of the transport before removal). Every cargo unit disembarks at the
## transport's last TABLE spot (the placer reads the parked model's revive_transform) and its
## is_shaken flag is set; the radial controller rides transport_cargo_spilled for the marker,
## the MP broadcast and the battle-log line. The dangerous-terrain DICE stay YOUR hand in sandbox
## play (the log line asks for the roll) — NML-954: for an AI-owned unit nobody was asking, so main
## now rolls that side on the real tray off this same signal.
signal transport_cargo_spilled(transport: GameUnit, spilled: Array)
func _spill_destroyed_transport(tr: GameUnit) -> void:
	if tr == null or transport_capacity(tr) <= 0 or not tr.is_destroyed():
		return
	var cargo: Array = cargo_units(tr)
	if cargo.is_empty():
		return
	var spilled: Array = []
	for u in cargo:
		var unit := u as GameUnit
		if set_unit_embarked(unit, null, false):
			unit.is_shaken = true
			spilled.append(unit)
	if not spilled.is_empty():
		transport_cargo_spilled.emit(tr, spilled)


## NML-954 — how many dice a unit's dangerous terrain test rolls (GF v3.5.1 p.12: one test per
## affected model, and a Tough(X) model "rolls as many dice as its Tough value"). Same count the
## movement path builds into report["dangerous_dice"] (SoloController.last_dangerous_dice), pulled
## out here so the destroyed-transport spill asks the rule the same question the move does.
## Below EPOCH_73_V36 the unit's OWN alive models only — a joined hero is its own GameUnit and takes its own
## test, and each model adds its full Tough value. UX-20 (rules 3.6): from 73 the whole joined unit takes ONE
## test, so its heroes' models count too. UX-21 (rules 3.6): from 73 the test rolls one die per WOUND THE WHOLE
## JOINED UNIT HAS LEFT — the sum of every living model's wounds_current — not per model's full Tough value.
static func dangerous_dice_for(unit: GameUnit) -> int:
	if unit == null:
		return 0
	var dice := 0
	var whole: bool = AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36
	for m in (unit.get_alive_models_with_attached() if whole else unit.get_alive_models()):
		var mi := m as ModelInstance
		dice += maxi(1, int(mi.wounds_current if whole else mi.wounds_max))
	return dice


## NML-105 save restore: re-park the models of every unit that LOADED as embarked. The STATE
## (embarked_in / cargo_unit_ids / embark_return_spots) rides unit_properties and survives the
## save; the node metas and tray slots are runtime and rebuilt here — the exact mirror of
## _restore_dead_parking_after_load's shape (called by SaveManager after unit restore).
func restore_embarked_after_load() -> void:
	for g in game_units.values():
		var unit := g as GameUnit
		if unit == null or transport_of(unit) == null:
			continue
		var pid: int = int(unit.unit_properties.get("player_id", 1))
		var chain: Array = [unit]
		if unit.has_method("get_attached_heroes"):
			chain.append_array(unit.get_attached_heroes())
		for c in chain:
			var member := c as GameUnit
			if member == null:
				continue
			for m in member.get_alive_models():
				var node: Node3D = (m as ModelInstance).node
				if node == null or not is_instance_valid(node) or bool(node.get_meta("embarked", false)):
					continue
				node.set_meta("embarked", true)
				var slot := _claim_dead_slot(pid, node, "embark:%s" % member.unit_id)
				if slot != Vector3.ZERO:
					node.global_position = slot
