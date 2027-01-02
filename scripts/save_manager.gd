extends Node
class_name SaveManager
## Manages saving and loading of game state
## Supports both local saves and multiplayer sync

signal save_completed(path: String)
signal load_completed(object_count: int)
signal load_failed(error: String)
signal load_ended   # after either of them, also after a load that broke off: no file is loading any more
## A load is about to clear the table it replaces: what belongs to that table and is not saved goes now.
signal table_replacing
## Awaited before a load replaces the table, while the old one still stands.
var before_table_replaced: Callable = Callable()

const SAVE_VERSION = "1.7"  # 1.7: Transport(X) embark state (NML-105) — embarked_in/cargo_unit_ids/embark_return_spots in unit_properties.
# RULE: whoever bumps SAVE_VERSION ships the matching SaveMigrations step + fixture test in the SAME
# change — see scripts/save_migrations.gd for the chain and docs/ARCHITECTURE.md.
## Yield to the main loop every N object spawns during a load/army-receive so heavy GLB
## instantiation never blocks the thread for seconds — a long stall starves the relay
## heartbeat (_poll runs in _process) and the relay drops the client, kicking off a reconnect.
## Yield after EVERY object: a first-time GLB goes through a synchronous GLTFDocument parse
## (~200-800ms each), and yielding every 3 let up to three parses pile into one frame (the
## observed 7.6s freeze on a guest receiving an army). Every-1 caps a frozen frame at a single
## parse so a heartbeat always fires between parses. Tray reveal / hero-attach / regiment-form
## all run AFTER this loop, so finer yielding can't reveal models piecemeal or race attachment.
const DESERIALIZE_YIELD_EVERY := 1
const MapPieceData := preload("res://scripts/map_piece_data.gd")

var object_manager: Node3D
var table: Node3D
var army_manager: OPRArmyManager  # Reference for GameUnit data
var map_layout_editor: Control  # Reference to map layout editor (terrain, zones, objectives)
var terrain_overlay: Node3D  # Reference to 3D terrain overlay
var radial_menu_controller: Node  # Reference for token/marker visualization after load
## Solo AI designation lives on main.gd (solo_ai_slots); the save carries it so a loaded / continued battle
## keeps WHICH army the AI plays (audit S1-16). Both stay unset in a bare SaveManager (unit tests): the key is
## then left out of a save and ignored on load.
var ai_slots_getter: Callable  # () -> Array: sorted slot ids
var ai_slots_setter: Callable  # (slots: Array) -> void: adopts the designation wholesale
## Whether this table is a co-op table (pinned on host room setup, saved beside solo_ai_slots).
var coop_table_getter: Callable  # () -> bool
var coop_table_setter: Callable  # (coop: Variant) -> void (bool when saved, null for legacy saves)
## The Solo mission id lives on main.gd (_solo_mission_id, "" = Duel); the save carries it together with
## SoloController's mission scoring state so a loaded game keeps scoring by its own mission (audit S1-15).
## Both stay unset in a bare SaveManager (unit tests): no id travels and a load hands none back.
var solo_mission_id_getter: Callable  # () -> String
var solo_mission_id_setter: Callable  # (mission_id: String) -> void
## The turn of a table of two players lives on main.gd (TwoHumanTurn.to_save). Read once by the load; [] = the file names none.
var table_turn_getter: Callable  # () -> Array
var table_turn: Array = []
## The finished deployment roll-off (DeploymentRollOffFlow.result) travels the same way; {} = none, or the game has begun.
var roll_off_getter: Callable  # () -> Dictionary
var roll_off: Dictionary = {}
var setup_getter: Callable  # () -> Dictionary, the running guided deployment (`deployment_checkpoint.gd`)
var setup: Variant = null   # what the loaded file carried; null = a file older than the entry
var choosing_getter: Callable  # () -> String: the unit whose player still chooses who acts next (Coordinate), "" = nobody
var choosing := ""             # what the loaded file carried
var match_over_getter: Callable  # () -> String: the shown result of a finished battle, "" while it runs
var match_over := ""             # what the loaded file carried
var loads := 0             # how many files are loading right now
var network_manager: Node  # Session role: a guest never loads a save into a shared game (see load_game)
## P4.0-7 (D5): the unit whose activation a load just rewound ("" = none); game state carries it for the one log line.
var core_restart := ""
var core_restart_id := ""
## P4.0-7 (D5): an activation's start snapshot ({"game_units", "game_state"}) and its unit; set at a Start, cleared at an end.
var activation_start: Dictionary = {}
var activation_unit := ""


func _ready() -> void:
	# Will be set by main.gd
	pass


## Serialize current game state to dictionary
func serialize_game_state() -> Dictionary:
	return with_standing_block(_collect_game_state)


## Run a save, an activation check or a correction synchronously at the confirmed positions: what another table holds in the hand
## counts where it rests, and a walking unit where its walk ends (`ObjectManager.read_at_rest`).
func with_standing_block(action: Callable) -> Variant:
	if is_instance_valid(object_manager) and object_manager.has_method("finish_all_lowering"):
		object_manager.finish_all_lowering()
	var previews := {}
	for tray in object_manager.get_children() if object_manager else []:
		if tray is RegimentTray and not tray.preview.is_empty():
			previews[tray] = {"pose": tray.global_transform, "picker": tray.preview.picker}
			tray.global_transform = tray.stood
	var result: Variant = object_manager.read_at_rest(action, false, true) if is_instance_valid(object_manager) and object_manager.has_method("read_at_rest") else action.call()
	for tray in previews:
		if is_instance_valid(tray) and tray.preview.get("picker") == previews[tray].picker:
			tray.global_transform = previews[tray].pose
	return result


func _collect_game_state() -> Dictionary:
	var state = {
		"version": SAVE_VERSION,
		# The rules the game was played under (0.3.15): load_game refuses a save from other rules. A new key,
		# no SAVE_VERSION bump. GF and AoF play the same rules in this build, so the GF map speaks for both.
		"rules_version": OPRApiClient.rules_core_version("gf"),
		"saved_at": Time.get_datetime_string_from_system(),
		"table": _serialize_table(),
		"objects": _serialize_objects(),
		"game_units": _serialize_game_units(),
		"game_state": _serialize_game_state(),
		"object_counter": object_manager._object_counter if object_manager else 0
	}
	# OPR special-rule descriptions so loaded saves + remote peers can show them
	# (they carry no OPRArmy with the descriptions otherwise).
	if army_manager and army_manager.has_method("get_all_rule_descriptions"):
		state["rule_descriptions"] = army_manager.get_all_rule_descriptions()
	# Faction spell lists (per player) so loaded saves + remote casters can show their spells.
	if army_manager and army_manager.has_method("get_all_player_spells"):
		state["player_spells"] = army_manager.get_all_player_spells()
	# player_id -> army name, so a .nml load / late-joiner can rebuild each army's tray.
	state["army_names"] = _army_names_by_player()
	return state


## player_id -> army name for the loaded/synced armies.
func _army_names_by_player() -> Dictionary:
	var names := {}
	if army_manager:
		for pid in army_manager.armies:
			var a = army_manager.armies[pid]
			if a:
				names[pid] = a.name
		# A CONTINUED game (fresh process) or a remote seat has no parsed list in armies[]; its tray carries the name.
		for pid in army_manager.army_trays:
			var tray = army_manager.army_trays[pid]
			if not names.has(pid) and is_instance_valid(tray) and tray.has_meta("army_name"):
				names[pid] = str(tray.get_meta("army_name"))
	return names


## Recreate each army's TRAY (the platform it stands on) from the just-loaded game units.
## .nml load AND the late-joiner state sync rebuild units + models but NOT the tray, so without
## this an army shows as floating models with no tableau. One tray per distinct player_id.
func restore_army_trays_after_load(army_names: Dictionary) -> void:
	if not army_manager:
		return
	# A JSON save keys the names by STRING ("1"), a live state sync by int: normalise once, accept both.
	var names_by_pid := {}
	for k in army_names:
		names_by_pid[int(k)] = AiLists.display_army_name(str(army_names[k]))   # a save written before the table cleaned AI names
	var seen := {}
	for unit_id in _loaded_game_units:
		var gu = _loaded_game_units[unit_id].get("game_unit")
		if gu == null:
			continue
		var pid := int(gu.unit_properties.get("player_id", 0))
		if pid > 0 and not seen.has(pid):
			seen[pid] = true
			var aname: String = names_by_pid.get(pid, "Army")
			var acol = OPRArmyManager.army_color(pid, Color.GRAY)
			army_manager._create_army_tray(pid, aname, acol)


## Serialize table state including map layout (terrain, deployment, objectives)
func _serialize_table() -> Dictionary:
	if not table:
		return {"size_feet": [6, 4]}

	var data = {
		"size_feet": [table.table_size.x, table.table_size.y],
		"biome": table.biome,
		"paths": TablePaths.of(table).paths,   # worn paths of a table theme (D14)
	}
	# GEN-10: the generated board on the table (main.generated_board(), main = the table's parent): its record, which
	# also reaches a joining peer (this block is the join state). Optional key, no SAVE_VERSION bump: an older save has
	# none and loads flat.
	var board: Dictionary = table.get_parent().generated_board() if table.get_parent().has_method("generated_board") else {}
	if not board.is_empty():
		data["generated_board"] = board

	# Serialize map layout data from map_layout_editor
	if map_layout_editor:
		data["grid_rotation"] = map_layout_editor.grid_rotation_degrees
		data["deployment_type"] = map_layout_editor.deployment_type

		# Grid cells - convert Vector2i keys to strings for JSON
		var cells = {}
		for cell_pos in map_layout_editor.grid_cells:
			var key = "%d,%d" % [cell_pos.x, cell_pos.y]
			cells[key] = map_layout_editor.grid_cells[cell_pos]
		data["grid_cells"] = cells

		# Custom deployment zones (1" coordinates)
		var custom_zones = {"player1": [], "player2": []}
		for v in map_layout_editor.custom_zone_vertices_p1:
			custom_zones["player1"].append({"x": v.x, "y": v.y})
		for v in map_layout_editor.custom_zone_vertices_p2:
			custom_zones["player2"].append({"x": v.x, "y": v.y})
		data["custom_zones"] = custom_zones

		# Mission objectives (1" coordinates) + per-objective owner (capture state)
		var objectives = []
		var obj_owners: Array = []
		if terrain_overlay and terrain_overlay.has_method("get_objective_owners"):
			obj_owners = terrain_overlay.get_objective_owners()
		for i in range(map_layout_editor.mission_objectives.size()):
			var obj: Vector2 = map_layout_editor.table_to_grid_inches(map_layout_editor.mission_objectives[i])
			var owner_id := int(obj_owners[i]) if i < obj_owners.size() else 0
			objectives.append({"x": obj.x, "y": obj.y, "owner": owner_id})
		data["mission_objectives"] = objectives

		# Wall segments (modular terrain). role/taper_dir drive the ruin shell-wall
		# look (crumble taper + panel pick); old saves without them fall back to "full".
		var walls = []
		for wall in map_layout_editor.wall_segments:
			walls.append({
				"edge_cell_x": wall.get("edge_cell", Vector2i.ZERO).x,
				"edge_cell_y": wall.get("edge_cell", Vector2i.ZERO).y,
				"edge_side": wall.get("edge_side", 0),
				"wall_key": wall.get("wall_key", ""),
				"length_inches": wall.get("length_inches", 3.0),
				"sub_position": wall.get("sub_position", 0),
				"role": wall.get("role", "full"),
				"taper_dir": wall.get("taper_dir", -1),
			})
		data["wall_segments"] = walls

		# Placed objects (trees, containers)
		var objects = []
		for obj in map_layout_editor.placed_objects:
			objects.append({
				"object_key": obj.get("object_key", ""),
				"cell_x": obj.get("cell", Vector2i.ZERO).x,
				"cell_y": obj.get("cell", Vector2i.ZERO).y,
				"offset_x": obj.get("offset", Vector2(0.5, 0.5)).x,
				"offset_y": obj.get("offset", Vector2(0.5, 0.5)).y,
				"object_type": obj.get("object_type", "tree"),
				"angle_deg": obj.get("angle_deg", 0.0),
			})
		data["placed_objects"] = objects

		var source_pieces: Variant = map_layout_editor.get("placed_pieces")
		var source_cells: Variant = map_layout_editor.get("free_cells")
		var source_walls: Variant = map_layout_editor.get("free_walls")
		if source_pieces is Array and source_cells is Dictionary and source_walls is Array:
			var loaded: Variant = map_layout_editor.get("loaded_map")
			var loaded_map_data: Dictionary = loaded if loaded is Dictionary else {}
			data["map_model"] = MapPieceData.encode(
				source_pieces, source_cells, source_walls, loaded_map_data)

	# Terrain overlay display mode
	if terrain_overlay:
		data["overlay_mode"] = terrain_overlay.get_overlay_mode() if terrain_overlay.has_method("get_overlay_mode") else 0

	return data


## Serialize all objects on the table
func _serialize_objects() -> Array:
	var objects: Array = []

	if not object_manager:
		return objects

	for child in object_manager.get_children():
		if not child is Node3D or child.is_queued_for_deletion():
			continue
		if not child.is_in_group("selectable"):
			continue

		var obj_data = _serialize_object(child)
		if not obj_data.is_empty():
			objects.append(obj_data)

		# A formed Age of Fantasy: Regiments block parents its models under the RegimentTray. The
		# tray has no record of its own (it is rebuilt from the unit's "regiment" block on load), so
		# its members are saved here or they are missing from every save and full-state sync.
		if child is RegimentTray:
			for member in child.get_children():
				if not member is Node3D or not member.is_in_group("selectable"):
					continue
				var member_data = _serialize_object(member)
				if not member_data.is_empty():
					objects.append(member_data)

	return objects


## Serialize a single object
func _serialize_object(obj: Node3D) -> Dictionary:
	var data: Dictionary = {}

	# Determine object type
	if obj.is_in_group("opr_unit"):
		data["type"] = "opr_unit"
		# Store GameUnit reference info
		var game_unit = obj.get_meta("game_unit", null)
		if game_unit:
			data["game_unit_id"] = game_unit.unit_id
			data["model_index"] = obj.get_meta("model_index", 0)
			# The RESOLVED model key (loadout variant / mount) - restore re-resolves the exact model;
			# absent on pre-0.3.8 saves (falls back to the unit name, the old behavior).
			var stamped_glb: String = str(obj.get_meta("glb_name", ""))
			if not stamped_glb.is_empty():
				data["glb_name"] = stamped_glb
	elif obj.is_in_group("tts_import"):
		data["type"] = "tts_import"
		data["tts_mesh_url"] = obj.get_meta("tts_mesh_url", "")
		data["tts_diffuse_url"] = obj.get_meta("tts_diffuse_url", "")
	elif obj.is_in_group("custom_model"):
		data["type"] = "custom_model"
		data["model_path"] = obj.get_meta("model_path", "")
	elif obj.has_meta("prop_models"):
		data["type"] = "model_prop"
		data["prop_models"] = obj.get_meta("prop_models")
	elif obj.is_in_group("miniature"):
		data["type"] = "miniature"
	elif obj.is_in_group("sandbox_terrain"):
		# Free-placed casual terrain (ruin / forest / hazard cluster). Checked BEFORE the
		# generic "terrain" group, which it also belongs to. Cluster members rebuild
		# from their own seed, defaulting to the saved network ID for older tables.
		data["type"] = "sandbox_terrain"
		data["prop_id"] = obj.get_meta("prop_id", "")
		data["prop_kind"] = obj.get_meta("prop_kind", 0)
		if obj is TerrainGroupBase:
			data["scatter_seed"] = obj.scatter_seed()
	elif obj.is_in_group("terrain"):
		data["type"] = "terrain"
	else:
		# Unknown type, skip
		return {}

	# Common properties
	data["name"] = obj.name
	if obj.get_meta("locked", false):
		data["locked"] = true
	data["network_id"] = obj.get_meta("network_id", 0)
	data["position"] = [obj.global_position.x, obj.global_position.y, obj.global_position.z]
	data["rotation"] = [obj.rotation_degrees.x, obj.rotation_degrees.y, obj.rotation_degrees.z]
	# Persist a deleted (hidden) generic object so it stays deleted after reload.
	data["visible"] = obj.visible

	return data


## Serialize all GameUnits with model-level data
func _serialize_game_units() -> Array:
	var units: Array = []

	if not army_manager:
		return units

	for game_unit in army_manager.get_all_game_units():
		var unit_data = game_unit.to_dict()

		# Add node positions for each model
		var model_positions: Array = []
		for model in game_unit.models:
			if model.node and is_instance_valid(model.node) and not model.node.is_queued_for_deletion():
				# A parked dead loose model is saved at its REVIVE spot (its original table position),
				# not the tray slot — restore places it there and the post-load hook re-parks it (G4).
				var is_dead: bool = bool(model.node.get_meta("deleted", false))
				var pos: Vector3 = model.node.global_position
				if is_dead and model.node.has_meta("revive_transform"):
					pos = (model.node.get_meta("revive_transform") as Transform3D).origin
				var entry: Dictionary = {
					"position": [pos.x, pos.y, pos.z],
					"rotation": [model.node.rotation_degrees.x, model.node.rotation_degrees.y, model.node.rotation_degrees.z],
					"visible": model.node.visible
				}
				if is_dead:
					entry["deleted"] = true
					entry["dead_slot"] = int(model.node.get_meta("dead_slot", -1))
				model_positions.append(entry)
			else:
				model_positions.append(null)

		unit_data["model_positions"] = model_positions

		# Age of Fantasy: Regiments — persist the movement-tray block (frontage +
		# tray transform). Member models are the unit's own models.
		if army_manager.regiments.has(game_unit.unit_id):
			var reg = army_manager.regiments[game_unit.unit_id]
			if reg and is_instance_valid(reg.tray):
				unit_data["regiment"] = reg.to_dict()
				if reg.tray.get_meta("locked", false):
					unit_data["regiment"]["locked"] = true

		units.append(unit_data)

	return units


## Serialize global game state (round, turn, etc.)
func _serialize_game_state() -> Dictionary:
	var lib: Dictionary = {}
	if radial_menu_controller and radial_menu_controller.token_library:
		lib = radial_menu_controller.token_library.to_dict()
	return {
		"current_round": army_manager.current_round if army_manager else 1,
		# Formal game phase (0 = deployment, 1 = playing). A game saved mid-play reloads in PLAYING;
		# a fresh table saved during setup reloads in DEPLOYMENT. Also carried on the MP full-state
		# push (host -> joining/reconnecting guest) since that path reuses this serializer.
		"game_phase": army_manager.game_phase if army_manager else OPRArmyManager.GamePhase.DEPLOYMENT,
		"current_player": 1,  # No turn-order system yet; players track this themselves
		"table_turn": table_turn_getter.call() if table_turn_getter.is_valid() else [],   # optional key, as rule_state
		"roll_off": roll_off_getter.call() if roll_off_getter.is_valid() else {},   # optional too
		"choosing": str(choosing_getter.call()) if choosing_getter.is_valid() else "",   # optional too
		# The result of a finished battle, so a load does not play it on. Optional key, as rule_state.
		"match_over": str(match_over_getter.call()) if match_over_getter.is_valid() else "",
		"token_library": lib,
		# Seat -> list total, for the points advice after CONTINUE. Optional key, as rule_state: without it, unknown.
		"list_points": army_manager.all_list_points() if army_manager else {},
		# NML-949: match-level rule bookkeeping (once-per-game / per-round counters that are
		# not per-unit). Carried on the MP full-state push too, since that reuses this serializer.
		"rule_state": army_manager.rule_state.duplicate(true) if army_manager else {},
		# Rules-automation level (Manual/Automatic). Optional key, rides the MP full-state push too.
		RulesAutomation.SAVE_KEY: army_manager.rules_automation if army_manager else RulesAutomation.Level.MANUAL,
		# The table's game system (GameSystem.IDS, "" = never set). Optional key, no SAVE_VERSION bump (same reasoning
		# as rule_state); it travels with the MP full-state push too, and a save without it resolves from its lists.
		"game_system": army_manager.table_system if army_manager else "",
		# S1-15: the Solo mission (id + SoloController's live scoring state), so a loaded game keeps scoring
		# by its own mission's rule. Rides the MP full-state push too, since that reuses this serializer.
		"solo_mission": SoloController.mission_state_to_dict(
			str(solo_mission_id_getter.call()) if solo_mission_id_getter.is_valid() else "")
	}


## Scratch file the in-memory snapshot restore (restore_state) round-trips through, so returning to
## the player's own table after a Game School lesson reuses the exact same load path as a save-load.
const SCENARIO_RESTORE_TMP := "user://_scenario_restore.nml"


## P4.0-7 (D5): a Start captures the board as a load consumes it, so the snapshot restores that start exactly.
func note_activation_start(unit_name: String, unit_id := "") -> void:
	if unit_name.is_empty():
		return
	activation_start = {"game_units": with_standing_block(_serialize_game_units), "game_state": _serialize_game_state()}
	if not unit_id.is_empty():
		activation_start.game_state["core_activation_restart_id"] = unit_id
	activation_unit = unit_name


## P4.0-7 (D5): the activation is over (End, Cancel, round end, AI body exit or a load's reset): later saves are ordinary.
func note_activation_end() -> void:
	activation_start = {}
	activation_unit = ""


## Save the current game state to file (serialize + write + save_completed signal).
func save_game(path: String) -> Error:
	if army_manager != null and army_manager.has_method("settle_spawn_drop"):
		army_manager.settle_spawn_drop()
	var state := serialize_game_state()
	# FILE saves only: the multiplayer full-state push reuses serialize_game_state and carries the
	# designation its own way (main._sync_state_to_peer). Optional key, no SAVE_VERSION bump (same
	# reasoning as rule_state in _deserialize_game_state).
	if ai_slots_getter.is_valid():
		state["solo_ai_slots"] = ai_slots_getter.call()
	if coop_table_getter.is_valid():
		state["coop_table"] = bool(coop_table_getter.call())
	if setup_getter.is_valid():   # file saves only, as the designation above
		state["setup"] = setup_getter.call()
	# P4.0-7 (D5): a save mid-activation stores the activation's START snapshot, so a load rewinds instead of resuming
	# a half-run volley. Outside an activation the serializer above stands untouched (byte-identical save).
	if not activation_start.is_empty():
		# Permanent Delete retires the tray but leaves a dead host in the army.
		# Skip that block and keep its released Hero where it stands now.
		var rows: Array = activation_start.game_units
		var live := {}
		for unit in state.game_units:
			live[unit.unit_id] = unit
		var retired := rows.filter(func(u): return u.has("regiment") and not live.get(u.unit_id, {}).has("regiment"))
		var gone := retired.map(func(u): return u.unit_id)
		state.game_units = rows.filter(func(u): return u.unit_id not in gone).map(func(u):
			return live.get(u.unit_id, u) if u.unit_properties.attached_to in gone else u)
		var gs: Dictionary = (activation_start["game_state"] as Dictionary).duplicate(true)
		gs["core_activation_restart"] = activation_unit
		state["game_state"] = gs
	# Lead D15 c: a deleted free terrain piece only waits for an undo, and no undo survives a reload, so a FILE save
	# leaves it out (it would come back as a hidden ghost node). The peer push keeps it: an undo there must find it.
	state["objects"] = state["objects"].filter(func(o: Dictionary) -> bool:
		return not (o.get("type", "") == "sandbox_terrain" and not bool(o.get("visible", true))))
	var err := save_state_to_file(state, path)
	if err == OK:
		save_completed.emit(path)
	return err


## Write an ALREADY-serialized game-state dictionary to `path` as pretty JSON. This is the
## signal-free core of save_game: a captured in-memory snapshot (Game School scenario restore) can
## be persisted with it WITHOUT emitting save_completed (that signal means "the player saved").
func save_state_to_file(state: Dictionary, path: String) -> Error:
	var json_string = JSON.stringify(state, "\t")  # Pretty print with tabs

	# Write a temp sibling, read it back, and only a complete copy replaces the destination. The old in-place write
	# checked nothing after the open, so a write that failed later (disk full, quota) left a truncated file where
	# the previous save had been and still reported OK. A failed write now keeps the previous save and says so.
	# The read-back is the real check: a failure in the final flush only shows on disk, not in a return value.
	var tmp_path := path + ".tmp"
	var file = FileAccess.open(tmp_path, FileAccess.WRITE)
	if not file:
		var error = FileAccess.get_open_error()
		push_error("Failed to open save file: %s (error %d)" % [tmp_path, error])
		return error

	var stored := _store_text(file, json_string)
	file.close()
	var err := OK if stored and FileAccess.get_file_as_string(tmp_path) == json_string else ERR_FILE_CANT_WRITE
	if err == OK:
		err = DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp_path), ProjectSettings.globalize_path(path))
	if err != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_path))
		push_error("Failed to write save file: %s (error %d); the previous file is kept" % [path, err])
		return err

	print("Game saved to: %s (%d objects)" % [path, state.get("objects", []).size()])
	return OK


## The one write of a save's text into its opened temp file. A test overrides it to inject a failed or short write
## after a successful open; save_state_to_file trusts the read-back, not this return value alone.
func _store_text(file: FileAccess, text: String) -> bool:
	return file.store_string(text)


## Restore a captured in-memory snapshot onto the table through the REAL load path: write it to a
## scratch user:// file and load_game() it, so returning the player to their own table after a
## lesson is byte-identical to loading a save they made (same migration + clear + deserialize +
## signal chain). Used by ScenarioLoader.end_lesson(); the round-trip is the isolation invariant.
func restore_state(state: Dictionary) -> Error:
	var err := save_state_to_file(state, SCENARIO_RESTORE_TMP)
	if err != OK:
		return err
	err = await load_game(SCENARIO_RESTORE_TMP)
	if FileAccess.file_exists(SCENARIO_RESTORE_TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SCENARIO_RESTORE_TMP))
	return err


## Load game state from file. The clear-and-rebuild runs under the restore lock like every other restore path, so
## the periodic autosave never snapshots a half-rebuilt table. _load_game releases the lock before load_completed;
## when it stops on a runtime error mid-restore this wrapper releases it instead, because a stranded lock would
## keep every later restore (and the autosave) waiting for good. Here, in one place for every way a load ends, whoever
## waits for the table is let in: after load_completed, whose handlers put back what this file brought.
func load_game(path: String, prepare_models: Callable = Callable()) -> Error:
	loads += 1
	var held: Array = []   # the lock generation while _load_game holds it
	var err: Error = await _load_game(path, held, prepare_models)
	if not held.is_empty():
		end_restore(held.pop_back())
	_putting_back = false
	_restore_unlocked.emit()
	loads -= 1
	if loads == 0:
		load_ended.emit()
	return err


## The menu can refuse a file before leaving the player’s save list. Recheck it at load time
## in case it changed during the transition. Neither path touches the table until these checks pass.
static func read_save(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"code": ERR_FILE_NOT_FOUND, "error": "File not found: %s" % path}

	var file = FileAccess.open(path, FileAccess.READ)
	if not file:
		var error = FileAccess.get_open_error()
		return {"code": error, "error": "Failed to open file: %s" % path}

	var json_string = file.get_as_text()
	file.close()

	var json = JSON.new()
	var parse_error = json.parse(json_string)
	if parse_error != OK:
		return {"code": parse_error, "error": "JSON parse error at line %d" % json.get_error_line()}

	var state = json.data
	if not state is Dictionary:
		return {"code": ERR_INVALID_DATA, "error": "Invalid save file format"}

	# Versioned migration (goal 002): the current format passes through, supported older formats are
	# lifted step by step, pre-alpha or newer-build saves fail with a CLEAR message instead of loading
	# into silent data damage (the old code only push_warning'ed and loaded anyway).
	var migration := SaveMigrations.migrate(state)
	if not bool(migration["ok"]):
		return {"code": ERR_INVALID_DATA, "error": str(migration["error"])}
	state = migration["state"]
	# A save from other rules (or from before saves carried them) is refused BEFORE the table is touched,
	# never replayed on this build's rules. The multiplayer state sync does not come through here.
	var rules_error := SaveMigrations.rules_version_error(state, OPRApiClient.rules_core_version("gf"))
	if not rules_error.is_empty():
		return {"code": ERR_INVALID_DATA, "error": rules_error}
	# A damaged section (missing, or of the wrong shape) is refused here as well, BEFORE the clear below: past
	# that line the old table is gone (on a host: for every guest too), and a restore step that chokes on the
	# section would leave the player with an empty table and no battle.
	var payload_error := SaveMigrations.payload_error(state)
	if not payload_error.is_empty():
		return {"code": ERR_INVALID_DATA, "error": payload_error}
	return {"code": OK, "error": "", "state": state, "migrated_from": migration["migrated_from"]}


func _load_game(path: String, held: Array, prepare_models: Callable) -> Error:
	# The host owns the shared table: every peer mirrors the host's state (_rpc_sync_game_state is authority-only)
	# and only a host re-syncs after a load. A guest load used to broadcast a table clear to everyone and then
	# rebuild only its own screen, wiping the host's table. Offline and host loads are untouched.
	if network_manager != null and network_manager.follows_a_host():
		load_failed.emit("Only the host can load a saved game during a multiplayer session")
		return ERR_UNAUTHORIZED
	var result := read_save(path)
	if result["code"] != OK:
		load_failed.emit(result["error"])
		return result["code"]
	var state: Dictionary = result["state"]
	if not str(result["migrated_from"]).is_empty():
		print("[SaveManager] migrated save from version %s to %s" % [result["migrated_from"], SAVE_VERSION])
	# From the clear to the last rebuild step the load holds the restore lock: the autosave gate reads it, and a
	# running restore (an army arriving from a peer) finishes before this load clears the table. A refused file
	# returned above and never takes it. A lost link stops nothing of a file, so the load keeps its lock then, as an
	# import does: the next file and the table for a returning guest wait until this one stands.
	held.append(await begin_restore())
	_finishing_army = held[0]
	# Only player-initiated loads need downloads. Use the validated, migrated data once,
	# before replacing the old table or resolving any of the new models.
	if prepare_models.is_valid():
		await prepare_models.call(state)
	if network_manager != null and network_manager.follows_a_host():
		load_failed.emit("Only the host can load a saved game during a multiplayer session")
		return ERR_UNAUTHORIZED
	if before_table_replaced.is_valid():
		await before_table_replaced.call()
	if network_manager != null and network_manager.follows_a_host():
		load_failed.emit("Only the host can load a saved game during a multiplayer session")
		return ERR_UNAUTHORIZED

	# Clear current state
	table_replacing.emit()
	if object_manager:
		object_manager.clear_all_objects()

	# Load table
	_deserialize_table(state.get("table", {}))

	# Restore OPR special-rule descriptions so the loaded army shows them.
	if army_manager and army_manager.has_method("merge_rule_descriptions"):
		army_manager.merge_rule_descriptions(state.get("rule_descriptions", {}))
	# ...and the per-player faction spell lists, so the loaded casters show their spells (a loaded
	# save rebuilds no OPRArmy, so this cache is their only source — same as the MP join path).
	if army_manager and army_manager.has_method("merge_player_spells"):
		army_manager.merge_player_spells(state.get("player_spells", {}))

	# Load GameUnits first (they contain model-level state)
	var game_units_loaded = _deserialize_game_units(state.get("game_units", []))

	# Load objects (async for TTS downloads)
	var loaded_count = await _deserialize_objects(state.get("objects", []))

	# clear_all_objects() zeroed the id counter and the OPR models above keep their SAVED network_ids
	# without touching it, so put the saved counter back — otherwise the next id minted after this load
	# (a runtime unit, a second import, regiment forming) is slot*1e6 + 1 again and collides with a
	# loaded model. maxi: the generic spawn_* calls above already bumped it once each.
	if object_manager:
		object_manager._object_counter = maxi(object_manager._object_counter, int(state.get("object_counter", 0)))

	# Rebuild hero attachment (stored as unit_ids) into live GameUnit refs. MUST run before anything
	# that walks the unit graph: dead-parking below reports each dead model through the battle-log
	# seam, which asks SoloController.combined_alive() for the unit — and that iterates
	# get_attached_heroes(). While those entries are still the saved unit_id STRINGS, the cast to
	# GameUnit is a hard runtime error, and loading any save with an attached hero blew up there
	# (maintainer: "beim Laden eines Autosaves stürzt Niemandsland ab").
	_restore_hero_attachments_after_load()

	# The host tray adopts its joined Heroes, so their references must be live first.
	_restore_regiments_after_load()

	# Recreate each army's tray (the platform it stands on) — same gap as the late-joiner sync.
	restore_army_trays_after_load(state.get("army_names", {}))

	# Re-park loose models saved dead (needs the trays above to exist so slots can be claimed).
	_restore_dead_parking_after_load()
	# NML-105: re-park the models of units that LOADED as embarked (state rides unit_properties;
	# node metas + tray slots are runtime and rebuilt here).
	if army_manager:
		army_manager.restore_embarked_after_load()

	# Restore game state
	_deserialize_game_state(state.get("game_state", {}))

	# Which army the AI plays — BEFORE load_completed (the host's re-sync to clients reads it). An absent
	# key (a save from an older build) leaves the live designation alone.
	if ai_slots_setter.is_valid() and state.get("solo_ai_slots") is Array:
		ai_slots_setter.call(state["solo_ai_slots"])
	setup = state.get("setup")
	if coop_table_setter.is_valid():
		coop_table_setter.call(state["coop_table"] if state.get("coop_table") is bool else null)

	# Restore token/marker visualizations for all loaded game units
	_restore_markers_after_load()
	_putting_back = true
	end_restore(held.pop_back())   # before load_completed: its handlers (the host's re-sync) may save or restore

	print("Game loaded from: %s (%d objects, %d game units)" % [path, loaded_count, game_units_loaded])
	load_completed.emit(loaded_count)
	return OK


## Deserialize table state including map layout (terrain, deployment, objectives)
func _deserialize_table(table_data: Dictionary) -> void:
	if not table:
		return

	var size = table_data.get("size_feet", [6, 4])
	var table_size = Vector2(6, 4)
	if size is Array and size.size() >= 2:
		table_size = Vector2(size[0], size[1])
		table.setup_table(table_size)

	if table_data.has("biome") and table.has_method("set_biome"):
		table.set_biome(table_data["biome"])
	TablePaths.of(table).set_paths(table_data.get("paths", []))   # an older save has none: clear them
	if table.get_parent().has_method("restore_generated_board"):   # GEN-10: the saved board, or none (a standing one leaves)
		table.get_parent().restore_generated_board(table_data.get("generated_board", {}))

	# Restore map layout data
	_deserialize_map_layout(table_data, table_size)


func _guest_view() -> bool:
	if network_manager == null:
		return false
	return network_manager.is_multiplayer_active() and not network_manager.is_host


## Deserialize map layout data (terrain grid, deployment zones, objectives)
func _deserialize_map_layout(table_data: Dictionary, table_size: Vector2) -> void:
	var grid_rotation = float(table_data.get("grid_rotation", 0.0))
	var deployment_type = int(table_data.get("deployment_type", 0))

	# Parse grid cells (string keys -> Vector2i)
	var grid_cells = {}
	var cells_data = table_data.get("grid_cells", {})
	if cells_data is Dictionary:
		for key in cells_data:
			var coords = str(key).split(",")
			if coords.size() == 2:
				var cell_pos = Vector2i(int(coords[0]), int(coords[1]))
				grid_cells[cell_pos] = int(cells_data[key])

	# Parse custom deployment zones (1" coordinates)
	var custom_p1: Array[Vector2] = []
	var custom_p2: Array[Vector2] = []
	var custom_zones = table_data.get("custom_zones", {})
	if custom_zones is Dictionary:
		for v in custom_zones.get("player1", []):
			if v is Dictionary:
				custom_p1.append(Vector2(float(v.get("x", 0)), float(v.get("y", 0))))
		for v in custom_zones.get("player2", []):
			if v is Dictionary:
				custom_p2.append(Vector2(float(v.get("x", 0)), float(v.get("y", 0))))

	# Parse mission objectives (1" coordinates) + owners (default neutral)
	var objectives: Array[Vector2] = []
	var objective_owners: Array[int] = []
	for obj in table_data.get("mission_objectives", []):
		if obj is Dictionary:
			objectives.append(Vector2(float(obj.get("x", 0)), float(obj.get("y", 0))))
			objective_owners.append(int(obj.get("owner", 0)))

	# Parse wall segments (role/taper_dir default for saves from before the shell walls)
	var wall_segments: Array[Dictionary] = []
	for w in table_data.get("wall_segments", []):
		if w is Dictionary:
			wall_segments.append({
				"edge_cell": Vector2i(int(w.get("edge_cell_x", 0)), int(w.get("edge_cell_y", 0))),
				"edge_side": int(w.get("edge_side", 0)),
				"wall_key": str(w.get("wall_key", "")),
				"length_inches": float(w.get("length_inches", 3.0)),
				"sub_position": int(w.get("sub_position", 0)),
				"role": str(w.get("role", "full")),
				"taper_dir": int(w.get("taper_dir", -1)),
			})

	# Parse placed objects
	var placed_objects: Array[Dictionary] = []
	for o in table_data.get("placed_objects", []):
		if o is Dictionary:
			placed_objects.append({
				"object_key": str(o.get("object_key", "")),
				"cell": Vector2i(int(o.get("cell_x", 0)), int(o.get("cell_y", 0))),
				"offset": Vector2(float(o.get("offset_x", 0.5)), float(o.get("offset_y", 0.5))),
				"object_type": str(o.get("object_type", "tree")),
				"angle_deg": float(o.get("angle_deg", 0.0)),
			})

	var model: Dictionary = {}
	if not _guest_view() and table_data.has("map_model"):
		model = MapPieceData.decode(table_data["map_model"])

	# Apply to map_layout_editor (stores raw data in 1" / cell coordinates)
	if map_layout_editor:
		if not model.is_empty() and map_layout_editor.has_method("apply_map_model"):
			var derived := {}
			# A battle saved before the winner rule keeps the flattened walls/objects it was saved with;
			# the source model stays editable, and those saved walls and objects are kept as they were.
			if table_data.has("wall_segments"):
				derived["wall_segments"] = wall_segments
			if table_data.has("placed_objects"):
				derived["placed_objects"] = placed_objects
			map_layout_editor.apply_map_model(model, grid_rotation, table_size, derived)
		else:
			map_layout_editor.apply_synced_layout(
				grid_cells, wall_segments, placed_objects, grid_rotation, table_size)
		map_layout_editor.deployment_type = deployment_type
		map_layout_editor.custom_zone_vertices_p1 = custom_p1
		map_layout_editor.custom_zone_vertices_p2 = custom_p2
		for i in range(objectives.size()):
			objectives[i] = map_layout_editor.grid_to_table_inches(objectives[i])
		map_layout_editor.mission_objectives = objectives

	# Apply to 3D terrain overlay
	if terrain_overlay:
		# Update terrain cells
		if terrain_overlay.has_method("update_overlay"):
			terrain_overlay.update_overlay(grid_cells, table_size, grid_rotation)

		# Set deployment zones
		if terrain_overlay.has_method("set_deployment_zones"):
			# For custom zones, set zone vertices first
			if deployment_type == 2 and map_layout_editor:
				var zone_data = map_layout_editor.get_custom_zone_data()
				if terrain_overlay.has_method("set_custom_zones"):
					terrain_overlay.set_custom_zones(zone_data.player1_world, zone_data.player2_world)
			terrain_overlay.set_deployment_zones(deployment_type)

		# Show deployment zones if a type is set
		if deployment_type > 0 and terrain_overlay.has_method("set_deployment_zones_visible"):
			terrain_overlay.set_deployment_zones_visible(true)

		# Update mission objectives (convert 1" to world coords), restoring owners. The three overlay
		# updates below run for EMPTY lists too: each one clears its own instances first (and the
		# clear_overlay above only clears terrain), so skipping an empty list left the previous table's
		# objectives, walls and trees on the overlay — and gameplay reads the overlay.
		if map_layout_editor:
			if map_layout_editor.has_method("get_objectives_for_overlay"):
				var world_objectives = map_layout_editor.get_objectives_for_overlay()
				if terrain_overlay.has_method("update_objectives"):
					terrain_overlay.update_objectives(world_objectives, objective_owners)

		# Restore wall models in 3D
		if terrain_overlay.has_method("update_wall_models"):
			terrain_overlay.update_wall_models(wall_segments, table_size, grid_rotation)

		# Restore placed objects (trees, containers) in 3D
		if terrain_overlay.has_method("update_placed_objects"):
			terrain_overlay.update_placed_objects(placed_objects, table_size, grid_rotation)

	# Restore terrain overlay display mode
	if terrain_overlay:
		var overlay_mode_val: int = int(table_data.get("overlay_mode", 0))
		if terrain_overlay.has_method("set_overlay_mode"):
			terrain_overlay.set_overlay_mode(overlay_mode_val)

	print("Map layout restored: %d cells, rotation=%.1f, deployment=%d, walls=%d, objects=%d" % [
		grid_cells.size(), grid_rotation, deployment_type,
		wall_segments.size(), placed_objects.size()
	])


## Deserialize all objects (async for TTS downloads). `wanted` is for an army or a unit that finishes over a broken line: it stops when this says no.
func _deserialize_objects(objects_data: Array, generation: int = -1, wanted := Callable()) -> int:
	if not object_manager:
		return 0

	if wanted.is_valid():
		_finishing_army = generation
	var loaded_count = 0
	var since_yield := 0

	for obj_data in objects_data:
		if generation >= 0 and restore_superseded(generation):
			break   # a connection drop or a newer table took this one's place — stop spawning into it
		if not obj_data is Dictionary:
			continue

		if wanted.is_valid() and not wanted.call():
			break
		var success = await _deserialize_object(obj_data, generation, wanted)
		if success:
			loaded_count += 1

		# Keep the main loop (and the relay heartbeat) alive during a big synchronous spawn.
		since_yield += 1
		if since_yield >= DESERIALIZE_YIELD_EVERY:
			since_yield = 0
			if is_inside_tree():
				await get_tree().process_frame

	return loaded_count


## Deserialize and spawn a single object (async for TTS downloads)
func _deserialize_object(data: Dictionary, generation: int = -1, wanted := Callable()) -> bool:
	var obj_type = data.get("type", "")
	var position = _array_to_vector3(data.get("position", [0, 0, 0]))
	var rotation = _array_to_vector3(data.get("rotation", [0, 0, 0]))

	var spawned_obj: Node3D = null

	# Preserve network_id from serialized data (broadcast=false to avoid re-broadcasting)
	var net_id = int(data.get("network_id", -1))

	match obj_type:
		"opr_unit":
			var game_unit_id = data.get("game_unit_id", "")
			var model_idx = data.get("model_index", 0)
			if army_manager and _loaded_game_units.has(game_unit_id):
				# Idempotency: the host army is delivered via BOTH state-sync and broadcast, so a
				# model can arrive twice. If one with this network_id already exists, rebind it
				# instead of spawning a duplicate (restore_game_unit_state only sets metas/pos).
				if net_id >= 0 and object_manager.has_method("find_by_network_id"):
					var existing: Node3D = object_manager.find_by_network_id(net_id)
					# ...but ONLY onto a node that is going to survive. load_game() empties the table
					# with queue_free(), so for the rest of that frame the OLD models are still
					# children AND still is_instance_valid — rebinding onto one of those hands the
					# restored unit a node that dies at the end of the frame. Found by the runtime
					# unit's save/load test: every model came back "valid" and was freed a frame later.
					if is_instance_valid(existing) and not existing.is_queued_for_deletion():
						restore_game_unit_state(existing, game_unit_id, model_idx)
						object_manager.set_object_locked(existing, data.get("locked", false))
						return true
				var loaded = _loaded_game_units[game_unit_id]
				var game_unit = loaded.game_unit as GameUnit
				var props = game_unit.unit_properties
				# Per-model base: pass this model's Tough so an upgraded model (weapon team) re-derives
				# its bigger base on the remote/save side (no schema change — tough is already synced).
				var model_tough := 0
				if model_idx < game_unit.models.size():
					var model: ModelInstance = game_unit.models[model_idx]
					if model.properties.has("item_base"):
						props = OPRArmyManager.model_base_props(props, model)
					else:
						model_tough = int(model.properties.get("tough", 0))
				# Heartbeat tick right before a possibly first-time synchronous GLTF parse.
				if is_inside_tree():
					await get_tree().process_frame
				if generation >= 0 and restore_superseded(generation):
					return false   # overtaken in this very frame: the figure belongs to the table that is gone
				if wanted.is_valid() and not wanted.call():
					return false
				spawned_obj = army_manager.create_model_from_properties(props, model_tough, str(data.get("glb_name", "")))
				if spawned_obj:
					object_manager.add_child(spawned_obj)
					spawned_obj.global_position = position
					spawned_obj.rotation_degrees = rotation
					if net_id >= 0:
						spawned_obj.set_meta("network_id", net_id)
					restore_game_unit_state(spawned_obj, game_unit_id, model_idx)
					object_manager.set_object_locked(spawned_obj, data.get("locked", false))
					return true
			else:
				push_warning("Could not restore OPR unit: game_unit_id=%s" % game_unit_id)
			return false
		"tts_import":
			# Retain the latest lock on this paste alone, even if a new table reuses the ID.
			data = data.duplicate()
			object_manager.pending_imports[net_id] = data
			spawned_obj = await _spawn_tts_object(data, position)
			var current := is_same(object_manager.pending_imports.get(net_id), data)
			if current:
				object_manager.pending_imports.erase(net_id)
			if spawned_obj != null and (not current or (generation >= 0 and restore_superseded(generation))):
				spawned_obj.queue_free()
				return false
		"custom_model":
			var model_path = data.get("model_path", "")
			if not model_path.is_empty():
				spawned_obj = object_manager.spawn_custom_model(model_path, position)
		"model_prop":
			var models: Array = data.get("prop_models", [])
			if not army_manager or models.is_empty() or not models.all(func(m): return m is Dictionary):
				return false
			spawned_obj = object_manager.detached_prop(models, army_manager)
			object_manager.add_child(spawned_obj)
			spawned_obj.global_position = position
		"miniature":
			spawned_obj = object_manager.spawn_miniature(position, false, net_id)
		"terrain":
			spawned_obj = object_manager.spawn_terrain(position, false, net_id)
		"sandbox_terrain":
			var prop_id = data.get("prop_id", "")
			var prop_kind = int(data.get("prop_kind", 0))
			spawned_obj = object_manager.spawn_sandbox_terrain(prop_id, prop_kind, position, false, net_id, int(data.get("scatter_seed", -1)))
		_:
			push_warning("Unknown object type: %s" % obj_type)
			return false

	if spawned_obj:
		# Shelf placement starts on the floor. A saved or copied cluster already has a height.
		if spawned_obj is TerrainGroupBase:
			spawned_obj.global_position.y = position.y
		spawned_obj.rotation_degrees = rotation
		# Preserve serialized network_id for all object types (TTS, custom models, etc.)
		if net_id >= 0:
			spawned_obj.set_meta("network_id", net_id)
		# Restore a persisted delete (hidden) state for generic objects. A hidden/deleted object
		# also drops its collision so it isn't measured/selected at its old spot (dead-base bug).
		object_manager.set_object_locked(spawned_obj, data.get("locked", false))
		DeletedState.apply(spawned_obj, not bool(data.get("visible", true)))
		return true

	return false


var _models_missed := {}   # the addresses already warned about


## Spawn a TTS object from saved data
func _spawn_tts_object(data: Dictionary, position: Vector3) -> Node3D:
	var mesh_url = data.get("tts_mesh_url", "")
	var diffuse_url = data.get("tts_diffuse_url", "")

	# Check if we have this in cache already
	var dm = TTSDownloadManager.new()
	add_child(dm)

	var mesh_path = dm.find_cached_file(mesh_url, true)
	var texture_path = ""
	if not diffuse_url.is_empty():
		texture_path = dm.find_cached_file(diffuse_url, false)

	dm.queue_free()

	# Load the model. Nothing fetches one that is not in the cache: then the bare base stands, so that every table and the next
	# save hold the same piece.
	var model: Node3D = null
	if not mesh_path.is_empty():
		model = object_manager._load_obj_model(mesh_path, texture_path, true)
	if model == null and not _models_missed.has(mesh_url):
		_models_missed[mesh_url] = true
		push_warning("No model in the cache for '%s': its bare base stands" % mesh_url)

	# Create wrapper
	object_manager._object_counter += 1
	var wrapper = StaticBody3D.new()
	wrapper.name = "TTS_Loaded_%d" % object_manager._object_counter
	wrapper.set_meta("network_id", object_manager._object_counter + 30000)
	wrapper.set_meta("tts_mesh_url", mesh_url)
	wrapper.set_meta("tts_diffuse_url", diffuse_url)
	wrapper.add_to_group("selectable")
	wrapper.add_to_group("tts_import")

	# Position model on base
	if model != null:
		var tts_scale = 0.0254   # TTS units to meters
		model.scale = Vector3(tts_scale, tts_scale, tts_scale)
		model.position.y = 0.003
		wrapper.add_child(model)

	# Add base
	var base = object_manager._create_miniature_base()
	wrapper.add_child(base)

	# Add collision
	var collision = CollisionShape3D.new()
	var shape = BoxShape3D.new()
	shape.size = Vector3(0.032, 0.05, 0.032)
	collision.shape = shape
	collision.position = Vector3(0, 0.025, 0)
	wrapper.add_child(collision)

	# Add selection script
	wrapper.set_script(preload("res://scripts/selectable_object.gd"))

	object_manager.add_child(wrapper)
	wrapper.global_position = position

	return wrapper


## Helper: Convert array to Vector3
func _array_to_vector3(arr: Array) -> Vector3:
	if arr.size() >= 3:
		return Vector3(arr[0], arr[1], arr[2])
	return Vector3.ZERO


## Get save file path with dialog (called from main.gd)
static func get_default_save_dir() -> String:
	var dir = OS.get_user_data_dir().path_join("saves")
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	return dir


## Continue offers the newest save the loader accepts, or no card if every save is refused.
static func latest_save_info(dir_path: String = "") -> Dictionary:
	for info: Dictionary in list_saves(dir_path):
		var result := read_save(info["path"])
		if result["code"] == OK:
			info.merge(_save_facts_from_state(result["state"]))
			return info
	return {}


## Every .nml save of a directory (default: the standard save dir), newest first, for the menu's
## save list: [{ "path", "name", "modified_unix" }]. The files are not read - the list fills the
## facts later, one file at a time.
static func list_saves(dir_path: String = "") -> Array[Dictionary]:
	var dir := dir_path if not dir_path.is_empty() else get_default_save_dir()
	var saves: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(dir):
		return saves
	for file in DirAccess.get_files_at(dir):
		if file.to_lower().ends_with(".nml"):
			var path := dir.path_join(file)
			var modified := FileAccess.get_modified_time(path)
			saves.append({"path": path, "name": file.get_basename(), "modified_unix": modified})
	saves.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["modified_unix"] != b["modified_unix"]:
			return a["modified_unix"] > b["modified_unix"]
		return a["name"] < b["name"])
	return saves


## What the save browser tells about a save, read from its plain JSON: { "system", "round", "biome",
## "size_feet", "board" (a generated board's id) }, each only when the save holds it. A file above `max_bytes` or one that does not parse
## leaves them all out.
static func save_facts(path: String, max_bytes: int = 8 * 1024 * 1024) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > max_bytes:
		return {}
	var state: Variant = JSON.parse_string(file.get_as_text())
	return _save_facts_from_state(state) if state is Dictionary else {}


static func _save_facts_from_state(state: Dictionary) -> Dictionary:
	var facts := {}
	var game_state: Variant = state.get("game_state", {})
	if game_state is Dictionary:
		if not str(game_state.get("game_system", "")).is_empty():
			facts["system"] = str(game_state["game_system"])
		if game_state.has("current_round"):
			facts["round"] = int(game_state["current_round"])
	var table: Variant = state.get("table", {})
	if table is Dictionary:
		if not str(table.get("biome", "")).is_empty():
			facts["biome"] = str(table["biome"])
		var size: Variant = table.get("size_feet", [])
		if size is Array and size.size() == 2:
			facts["size_feet"] = [float(size[0]), float(size[1])]
		var board: Variant = table.get("generated_board", {})
		if board is Dictionary and not str(board.get("id", "")).is_empty():
			facts["board"] = str(board["id"])   # the table is that board; its biome is only the ground under it
	return facts


# ===== GameUnit Deserialization =====

## Temporary storage for loaded game units (used during load)
var _loaded_game_units: Dictionary = {}  # unit_id -> GameUnit

# === Restore lock (serializes concurrent network restores) ===
## Two receive paths deserialize armies — the full state-sync on join AND the per-army broadcast
## — and both call _deserialize_game_units() which clears _loaded_game_units. If they interleave
## (host imports an army while a guest is joining), one path's clear() wipes the dict mid-restore
## of the other → "Could not restore OPR unit" + missing/duplicate models. This async mutex
## serializes them. GDScript coroutines are cooperative on the main thread, so the while/await is
## a correct lock; each waiter re-checks the flag after the unlock signal fires.
signal _restore_unlocked
var _restore_in_flight: bool = false
var _restore_generation: int = 0   # bumped by reset_restore_lock; an older holder is superseded
var _putting_back := false   # the lock is free, but load_completed is still being heard: the next restore waits for its end

enum Restore { TABLE, IMPORT, RECEIVE }
var _restore_kind := Restore.TABLE
# Local imports, fully downloaded armies and loaded files keep placing models after a loss.
# Keep their lock so a returning guest sees the last model and markers.
var _finishing_army := -1


# For a receive that was given up while it waited: always superseded, so it builds nothing and frees nobody's lock. The number
# it came with may still belong to a file or a list that goes on building.
const NOT_HELD := -2


func building_army() -> bool:
	return _restore_in_flight and _restore_kind != Restore.TABLE


## Acquire the restore lock — await until any in-flight restore finishes, then claim it.
## Returns the lock GENERATION the caller now holds (see restore_superseded), or NOT_HELD.
func begin_restore(kind := Restore.TABLE) -> int:
	var connection := _restore_generation
	while _restore_in_flight or _putting_back:
		await _restore_unlocked
		if kind == Restore.RECEIVE and connection != _restore_generation:
			return NOT_HELD   # a stale receive cannot claim the new connection
	_restore_kind = kind
	if kind == Restore.IMPORT:
		_finishing_army = _restore_generation
	_restore_in_flight = true
	return _restore_generation

## Release the restore lock. Idempotent: safe to call on any exit path / more than once. A holder
## whose `generation` was superseded by a connection drop does NOT release — the re-sync holds it now.
func end_restore(generation: int = -1) -> void:
	if generation != -1 and restore_superseded(generation):
		return
	_finishing_army = -1
	_restore_in_flight = false
	_restore_unlocked.emit()

## Force-release on a connection drop, so a restore stranded on a dead await (its coroutine
## abandoned by the disconnect) can't block the post-reconnect re-sync forever. It also starts a new
## generation: a restore that was NOT stranded (it only awaited frames/downloads and resumes) is now
## superseded and must stop spawning — otherwise it keeps building after the re-sync cleared the
## table (the nightly soak's blip: guest minis 16 for the host's 10).
func reset_restore_lock() -> void:
	_restore_generation += 1
	if _finishing_army >= 0:
		return
	_restore_in_flight = false
	_restore_unlocked.emit()

## Whether the restore that began in `generation` was superseded by a connection drop.
func restore_superseded(generation: int) -> bool:
	return generation != _restore_generation and (_finishing_army < 0 or generation != _finishing_army)


## Whether a save/load restore is currently running — the autosave gate reads this so a periodic
## snapshot never fires mid-restore (it would serialize a half-rebuilt table).
func is_restore_in_flight() -> bool:
	return _restore_in_flight


## Returns once no restore is building the table any more (at once when none is).
func restore_settled() -> void:
	while is_restore_in_flight():
		await get_tree().process_frame


## Deserialize GameUnits from saved data
func _deserialize_game_units(units_data: Array) -> int:
	_loaded_game_units.clear()

	if units_data.is_empty():
		return 0

	var count = 0
	for unit_data in units_data:
		if not unit_data is Dictionary:
			continue

		var game_unit = GameUnit.from_dict(unit_data)
		if game_unit:
			_loaded_game_units[game_unit.unit_id] = {
				"game_unit": game_unit,
				"model_positions": unit_data.get("model_positions", []),
				"regiment": unit_data.get("regiment", null)
			}
			count += 1

	return count


## Rebuild Age of Fantasy: Regiments movement-tray blocks for loaded units that had
## one. Runs after the model nodes exist and are wired to their loaded GameUnits.
func _restore_regiments_after_load() -> void:
	if not army_manager:
		return
	for unit_id in _loaded_game_units:
		var entry = _loaded_game_units[unit_id]
		var reg_data = entry.get("regiment", null)
		if reg_data == null:
			continue
		var game_unit = entry.game_unit as GameUnit
		if game_unit == null:
			continue
		var frontage = int(reg_data.get("frontage", 5))
		var pos = _array_to_vector3(reg_data.get("tray_pos", [0, 0, 0]))
		var rot_y = float(reg_data.get("tray_rot_y", 0.0))
		var wounds_taken = int(reg_data.get("wounds_taken", 0))
		var saved_net_id = int(reg_data.get("network_id", -1))   # keep tray MP identity (bus 036)
		var restored: Regiment = army_manager.restore_regiment(game_unit, frontage, pos, rot_y, wounds_taken, saved_net_id,
			reg_data.get("picked", {}), reg_data)
		if restored:
			object_manager.set_object_locked(restored.tray, reg_data.get("locked", false))


## Re-park loose models that were saved dead (G4). Their nodes were restored at their revive spot
## (see _serialize_game_units), so routing through set_loose_model_dead rebuilds the greyscale look,
## the "deleted" interaction gate, and the exact tray slot (forced from the save). Runs after
## regiments so regiment casualties (handled by the regiment restore) are skipped here. Older saves
## without the "deleted" field leave the model alive — backwards-compatible.
func _restore_dead_parking_after_load() -> void:
	if not army_manager:
		return
	for unit_id in _loaded_game_units:
		var entry = _loaded_game_units[unit_id]
		var game_unit = entry.game_unit as GameUnit
		if game_unit == null:
			continue
		var model_positions: Array = entry.get("model_positions", [])
		var pid: int = int(game_unit.unit_properties.get("player_id", 1))
		for i in range(game_unit.models.size()):
			if i >= model_positions.size() or model_positions[i] == null:
				continue
			if not bool((model_positions[i] as Dictionary).get("deleted", false)):
				continue
			var model = game_unit.models[i]
			if model.node == null or not is_instance_valid(model.node):
				continue
			if RegimentTray.host_tray(model.node) != null:
				continue   # regiment casualties are restored by the regiment path, not parked loose
			model.is_alive = false
			var forced_slot: int = int((model_positions[i] as Dictionary).get("dead_slot", -1))
			army_manager.set_loose_model_dead(model.node, pid, true, game_unit.unit_id, forced_slot)


## Deserialize game state (round, turn, etc.)
func _deserialize_game_state(state_data: Dictionary) -> void:
	# P4.0-7 (D5): the optional restart marker rides the game state (a save without it is an ordinary load).
	core_restart = str(state_data.get("core_activation_restart", ""))
	core_restart_id = str(state_data.get("core_activation_restart_id", ""))
	table_turn = state_data.get("table_turn", [])
	roll_off = state_data["roll_off"] if state_data.get("roll_off") is Dictionary else {}
	choosing = str(state_data.get("choosing", ""))
	if army_manager:
		army_manager.set_current_round(int(state_data.get("current_round", 1)))
		# Restore the game phase. Older saves without the key predate the phase gate; a loaded battle
		# with units on the table is a game in progress, so default those to PLAYING (not DEPLOYMENT,
		# which would wrongly suppress the move-trail chalk on a resumed game).
		army_manager.set_game_phase(int(state_data.get("game_phase", OPRArmyManager.GamePhase.PLAYING)))
		# NML-949: restore the match-level rule bookkeeping. The key is OPTIONAL and deliberately
		# owes no SAVE_VERSION bump: a save written before this change simply has no "rule_state",
		# and an empty store IS the old all-fresh behaviour, so there is nothing to migrate. An
		# older build reading a newer save ignores the key for the same reason.
		var rs: Variant = state_data.get("rule_state", {})
		army_manager.rule_state = (rs as Dictionary).duplicate(true) if rs is Dictionary else {}
		# Rules-automation level: optional key, no SAVE_VERSION bump (same reasoning as rule_state);
		# a save without it loads as Manual.
		army_manager.rules_automation = RulesAutomation.from_game_state(state_data)
		# Game system: a load REPLACES the table's system; no key (every older save) or a value that is no system = "never
		# set", which resolves from the loaded lists (Main._table_system).
		var gs := str(state_data.get("game_system", "")).strip_edges().to_lower()
		if not gs.is_empty() and not RulesRegistry.SYSTEMS.has(gs):
			push_warning("[SAVE] game_system \"%s\" is not a game system - the table keeps none" % gs)
			gs = ""
		army_manager.table_system = gs
		if terrain_overlay and terrain_overlay.has_method("refresh_blocker_look"):
			terrain_overlay.refresh_blocker_look()
	match_over = str(state_data.get("match_over", ""))
	# S1-15: a load REPLACES the Solo mission state whole (before load_completed fires). Optional key, no
	# SAVE_VERSION bump (the rule_state reasoning above): a save without it carried no mission, and "no
	# mission" with the default scoring is how such a save has always played.
	var sm: Variant = state_data.get("solo_mission", {})
	var mission_id := SoloController.mission_state_from_dict(sm if sm is Dictionary else {})
	if solo_mission_id_setter.is_valid():
		solo_mission_id_setter.call(mission_id)
	if army_manager != null:
		army_manager.saved_list_points.clear()
		var totals: Variant = state_data.get("list_points", {})
		for seat: Variant in (totals if totals is Dictionary else {}):
			var total: Variant = totals[seat]   # each entry by itself: a bad one is skipped, the others stay
			if str(seat).is_valid_int() and (total is int or total is float):
				army_manager.saved_list_points[int(str(seat))] = int(total)
	# current_player is not restored: there is no turn-order system yet.
	# Restore the custom-token library before markers re-render so colors/effects resolve.
	if radial_menu_controller and radial_menu_controller.token_library:
		radial_menu_controller.token_library.from_dict(state_data.get("token_library", {}))


## Restore GameUnit data to a spawned model node
## Called after OPR units are re-spawned
func restore_game_unit_state(node: Node3D, unit_id: String, model_index: int) -> bool:
	if not _loaded_game_units.has(unit_id):
		return false

	var loaded_data = _loaded_game_units[unit_id]
	var game_unit = loaded_data.game_unit as GameUnit
	var model_positions = loaded_data.model_positions as Array

	if model_index >= game_unit.models.size():
		return false

	# Restore model instance reference
	var model = game_unit.models[model_index]
	model.node = node

	# Set metadata on node
	node.set_meta("game_unit", game_unit)
	node.set_meta("model_instance", model)
	node.set_meta("model_index", model_index)

	# Restore position if available
	if model_index < model_positions.size() and model_positions[model_index] != null:
		var pos_data = model_positions[model_index]
		node.global_position = _array_to_vector3(pos_data.get("position", [0, 0, 0]))
		node.rotation_degrees = _array_to_vector3(pos_data.get("rotation", [0, 0, 0]))
		node.visible = pos_data.get("visible", true)

	# Register with army manager if available. Always map the unit_id to the
	# freshly loaded GameUnit (within one load every model of a unit resolves to
	# the same object, so this is a no-op for them); this also defends against a
	# stale entry from a prior session lingering in game_units.
	if army_manager:
		army_manager.game_units[game_unit.unit_id] = game_unit

	return true


## Rebuilds hero attachment after load: to_dict() stored attached_to /
## attached_heroes as unit_ids (GameUnit refs are not serializable); resolve
## them back to live GameUnit refs now that every unit is registered.
func _restore_hero_attachments_after_load() -> void:
	if not army_manager:
		return

	for game_unit in army_manager.get_all_game_units():
		var props: Dictionary = game_unit.unit_properties

		# NML-949: the spell grants and the speed/range stamps are no longer scrubbed here.
		# The mechanical records now persist with the unit (main.gd SOLO_SPELL_RECORDS_KEY), so
		# the round-end expiry gets its work set back after a load and removes them properly —
		# scrubbing would instead have deleted the "persists until it applies" effects the book
		# explicitly keeps across rounds.

		var attached_to_id = props.get("attached_to", "")
		if attached_to_id is String:
			props["attached_to"] = army_manager.get_game_unit_by_id(attached_to_id) if not attached_to_id.is_empty() else null

		var resolved_heroes: Array = []
		for hero_ref in props.get("attached_heroes", []):
			if hero_ref is String:
				var hero = army_manager.get_game_unit_by_id(hero_ref)
				if hero:
					resolved_heroes.append(hero)
			elif hero_ref is GameUnit:
				resolved_heroes.append(hero_ref)
		props["attached_heroes"] = resolved_heroes


## Restore token/marker visualizations after loading game units
func _restore_markers_after_load() -> void:
	if not radial_menu_controller or not army_manager:
		return

	for game_unit in army_manager.get_all_game_units():
		# Status markers (fatigued, shaken, activated)
		radial_menu_controller.initialize_status_markers_for_unit(game_unit)
		# Caster markers
		radial_menu_controller.initialize_caster_marker_for_unit(game_unit)
		# Wound markers for models with damage
		radial_menu_controller.initialize_wound_markers_for_unit(game_unit)
		# Dialog markers (Pinned, Stunned, custom, ...) re-created as orbit tokens
		radial_menu_controller.initialize_marker_tokens_for_unit(game_unit)
		# Special-weapon rings (derived from loadout)
		radial_menu_controller.initialize_special_weapon_rings_for_unit(game_unit)
