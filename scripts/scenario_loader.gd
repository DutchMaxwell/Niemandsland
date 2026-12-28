class_name ScenarioLoader
extends RefCounted

## Where bundled lesson scenarios live. _on_load_file_selected uses this marker to tell a lesson
## load from the player loading their OWN battle — which must LEAVE the lesson (autosave pause is
## scoped to lesson state, never to the scene).
const SCENARIO_DIR := "res://assets/tutorial/scenarios/"
## Loads a bundled .nml Game School lesson through the REAL save/load path, isolating it from the
## player's own table:
##   begin_lesson()  captures the current table into memory AND pauses autosave for the lesson.
##   load_scenario() loads the chapter's bundled .nml via save_manager.load_game (migration + signals).
##   end_lesson()    restores the captured table through the real load path AND resumes autosave.
##
## WHY reuse the real path (not a parallel loader): a bundled .nml is stamped at build-time
## SAVE_VERSION, so a chapter authored today must survive a future SAVE_VERSION bump — it only does if
## every load runs through SaveMigrations.migrate, which load_game does. Restoring the player's own
## table via save_manager.restore_state (temp file -> load_game) keeps that direction identical too.
##
## Isolation surface (the adversarial focus of review):
##  - autosave: a lesson table must NEVER hit the player's real save slots — paused for the whole
##    lesson lifetime (the restore lock alone only covers the brief begin/end_restore window).
##  - chalk trails / move ledger are runtime-only (NOT serialized), so a lesson would otherwise leave
##    trails on the player's restored table — cleared on end_lesson.
## The refs are duck-typed (has_method) so the loader is unit-testable with lightweight fakes.

var _save_manager: Node = null
var _autosave: Node = null       # AutosaveController (optional)
var _move_trails: Node = null    # MoveTrails (optional; chalk-trail cleanup)
var _rules: Node = null          # plan 4.1: the army manager (optional; lesson Manual pin)
var _rules_before: int = -1      # the player's level captured at begin_lesson (-1 = none held)
var _snapshot: Dictionary = {}
var _captured: bool = false


## Match the keys the save loader will spawn. A stamped variant replaces the unit's
## default model. Unplaced units and non-miniature objects need no download.
static func model_specs(state: Dictionary) -> Array:
	var units := {}
	for unit: Variant in state.get("game_units", []):
		if not unit is Dictionary:
			continue
		units[unit.get("unit_id", "")] = unit.get("unit_properties", {})
	var specs := {}
	for obj: Variant in state.get("objects", []):
		if not obj is Dictionary:
			continue
		for look in obj.get("prop_models", []):
			if not look is Dictionary:
				continue
			var folder := str(look.get("faction_folder", ""))
			var key := str(look.get("glb_name", ""))
			if not folder.is_empty() and not key.is_empty():
				specs[ModelLibrary.make_key(folder, key)] = {"faction": folder, "unit_name": key}
		var props: Dictionary = units.get(obj.get("game_unit_id", ""), {})
		var faction := str(props.get("faction_folder", ""))
		var model := str(obj.get("glb_name", ""))
		if model.is_empty():
			model = str(props.get("name", ""))
		if not faction.is_empty() and not model.is_empty():
			specs[ModelLibrary.make_key(faction, model)] = {"faction": faction, "unit_name": model}
	return specs.values()


## The loading picture of a saved or lesson table: its biome's photo, as a new table's loading shows it (the
## caption stood over an empty half); none for a generated board, whose photo would be another table.
static func picture_the_table(loading: LoadingOverlay, state: Dictionary) -> void:
	var table: Variant = state.get("table", {})
	if not table is Dictionary or (table as Dictionary).has("generated_board"):
		return
	var picture := TableSizeDialog.preview_path(str(table.get("biome", "")))
	if not picture.is_empty():
		loading.set_backdrop(load(picture) as Texture2D)


## Hold model keys stable until the board has finished spawning or this attempt fails.
static func prepare_models(library: ModelLibrary, specs: Array, loading: LoadingOverlay, state := {}) -> bool:
	loading.set_title("Preparing the table")
	picture_the_table(loading, state)
	loading.set_indeterminate()
	# Live-only keys need the initial refresh before we freeze the catalogue. Bound the
	# wait even for a trickling response that never trips the download stall guard.
	if library.initial_refresh_pending and specs.any(func(spec: Dictionary) -> bool:
		return not library.has_model(spec.faction, spec.unit_name)):
		loading.set_label("CHECKING MINIATURE CATALOGUE")
		var deadline := Time.get_ticks_msec() + int(AssetDownloadManager.STALL_TIMEOUT_SEC * 1000)
		var tree := loading.get_tree()
		while library.initial_refresh_pending:
			if Time.get_ticks_msec() >= deadline:
				return false
			await tree.process_frame
			if not is_instance_valid(loading) or not is_instance_valid(library):
				return false
	loading.set_label("LOADING MINIATURES")
	library.defer_refresh_until = loading.tree_exiting
	loading.tree_exiting.connect(func() -> void: library.defer_refresh_until = Signal(), CONNECT_ONE_SHOT)
	await library.ensure_models(specs)
	for spec: Dictionary in specs:
		if not library.ctex_cached_paths(spec.faction, spec.unit_name).is_empty():
			continue
		# A partially downloaded texture set can still use the original model.
		if library.get_cached_path(spec.faction, spec.unit_name).is_empty():
			var path := await library.ensure_model(spec.faction, spec.unit_name)
			# A unit the live catalogue does not know has nothing to fetch: its stand-in is the normal picture,
			# and "check your connection" would be wrong advice.
			if path.is_empty() and (not library.live_catalogue or library.has_model(spec.faction, spec.unit_name)):
				return false
	loading.set_label("PLACING MINIATURES")
	loading.set_indeterminate()
	return true


func setup(save_manager: Node, autosave: Node = null, move_trails: Node = null,
		army_manager: Node = null) -> void:
	_save_manager = save_manager
	_autosave = autosave
	_move_trails = move_trails
	_rules = army_manager


## Capture the player's current in-memory table and pause autosave. Call BEFORE load_scenario.
func begin_lesson() -> void:
	if _save_manager != null and _save_manager.has_method("serialize_game_state"):
		_snapshot = _save_manager.serialize_game_state()
		_captured = true
	# Plan 4.1: a lesson teaches the dice tray and manual wounds, so it runs MANUAL whatever the
	# player's own level was; end_lesson (or an external load) hands the level back.
	_pin_manual()
	_set_autosave_paused(true)


## Load a bundled .nml scenario through the REAL load path (clear + migration + deserialize +
## load_completed/load_failed signals). Returns ERR_FILE_NOT_FOUND for an unbundled chapter without
## touching the table, so a "scenario coming soon" chapter can never wipe the board.
func load_scenario(scenario_path: String) -> Error:
	if _save_manager == null or not _save_manager.has_method("load_game"):
		return ERR_UNCONFIGURED
	if scenario_path.is_empty() or not FileAccess.file_exists(scenario_path):
		return ERR_FILE_NOT_FOUND
	return await _save_manager.load_game(scenario_path)


## Restore the captured table through the real load path and resume autosave. Idempotent: a second
## call (finish AND abort both fire it) is a no-op once the snapshot is consumed.
func end_lesson() -> Error:
	_clear_trails()
	var err := OK
	if _captured and _save_manager != null and _save_manager.has_method("restore_state"):
		err = await _save_manager.restore_state(_snapshot)
	_captured = false
	_snapshot = {}
	_restore_rules()
	_set_autosave_paused(false)
	return err


## Whether a table snapshot is currently held (captured, not yet restored).
func has_snapshot() -> bool:
	return _captured


## The captured snapshot (empty when none is held) — exposed for tests + a future in-scene restore.
func snapshot() -> Dictionary:
	return _snapshot


## The player loads a REAL save from inside a lesson: the lesson is over. The external load
## replaces the whole board anyway, so the captured snapshot is dropped WITHOUT a restore (restoring
## first would double-load), and the autosave pause lifts so the player's own game keeps its safety
## net. Review finding: without this, begin_lesson()'s pause outlived the lesson for the entire
## scene, and an in-scene "Load Game" left the real battle without periodic or round autosaves.
func leave_lesson_for_external_load() -> void:
	_clear_trails()
	_captured = false
	_snapshot = {}
	_restore_rules()
	_set_autosave_paused(false)


## Plan 4.1: capture the player's level and force MANUAL for the lesson lifetime.
func _pin_manual() -> void:
	if _rules != null and "rules_automation" in _rules:
		_rules_before = int(_rules.rules_automation)
		_rules.rules_automation = RulesAutomation.Level.MANUAL


## Plan 4.1: hand the captured level back (idempotent; a second call is a no-op).
func _restore_rules() -> void:
	if _rules_before >= 0 and _rules != null and "rules_automation" in _rules:
		_rules.rules_automation = _rules_before
	_rules_before = -1


func _set_autosave_paused(paused: bool) -> void:
	if _autosave != null and _autosave.has_method("set_lesson_paused"):
		_autosave.set_lesson_paused(paused)


func _clear_trails() -> void:
	if _move_trails == null:
		return
	if _move_trails.has_method("on_table_reset"):
		_move_trails.on_table_reset()
	elif _move_trails.has_method("clear_all"):
		_move_trails.clear_all()
