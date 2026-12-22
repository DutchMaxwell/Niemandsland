class_name LessonFacts
extends RefCounted
## Current game state for LessonChecks. Snapshots own their counters so a later bump
## cannot change a step's entry baseline.

const METRES_PER_INCH := 0.0254

var _camera_pivot: Node3D
var _object_manager: Node
var _army_manager: Node
var _table: Node
var _map_layout: Node
var _left_panel: CanvasItem
var _main: Node
var _unit_dock: Node
var _battle_log: Node
var _terrain_overlay: Node
var _range_rings: Node
var _last_score: Dictionary = {}
var _counters: Dictionary = {}
var _placement_turn: Dictionary = {}
var _placements: Dictionary = {}
var _allow_retry := false
var _decision: Dictionary = {}


func setup(refs: Dictionary) -> void:
	_camera_pivot = refs.get("camera_pivot")
	_object_manager = refs.get("object_manager")
	_army_manager = refs.get("army_manager")
	_table = refs.get("table")
	_map_layout = refs.get("map_layout")
	_left_panel = refs.get("left_panel")
	_main = refs.get("main")
	_unit_dock = refs.get("unit_dock")
	_battle_log = refs.get("battle_log")
	_terrain_overlay = refs.get("terrain_overlay")
	_range_rings = refs.get("range_rings")
	if _object_manager != null and _object_manager.has_signal("measurement_finished"):
		if not _object_manager.measurement_finished.is_connected(_on_measurement_finished):
			_object_manager.measurement_finished.connect(_on_measurement_finished)
	# I2: the difficult-terrain cap fires a real drag signal — the S-08 gate reads it.
	if _object_manager != null and _object_manager.has_signal("movement_capped"):
		if not _object_manager.movement_capped.is_connected(_on_movement_capped):
			_object_manager.movement_capped.connect(_on_movement_capped)
	if _battle_log != null and _battle_log.has_signal("entry_added"):
		if not _battle_log.entry_added.is_connected(_on_battle_log_entry):
			_battle_log.entry_added.connect(_on_battle_log_entry)
	if _main != null and _main.has_signal("lesson_round_scored"):
		if not _main.lesson_round_scored.is_connected(_on_lesson_round_scored):
			_main.lesson_round_scored.connect(_on_lesson_round_scored)
	if _main != null and _main.has_signal("human_attack_resolved"):
		if not _main.human_attack_resolved.is_connected(_on_human_attack_resolved):
			_main.human_attack_resolved.connect(_on_human_attack_resolved)
	# The End of an activation is an event, not a state: the round can turn (and reset the flag) before the next poll.
	if _main != null and "radial_menu_controller" in _main and _main.radial_menu_controller != null \
			and _main.radial_menu_controller.has_signal("unit_activated"):
		if not _main.radial_menu_controller.unit_activated.is_connected(_on_unit_activated):
			_main.radial_menu_controller.unit_activated.connect(_on_unit_activated)
	if _main != null and _main.has_signal("human_cast_resolved"):
		if not _main.human_cast_resolved.is_connected(_on_human_cast_resolved):
			_main.human_cast_resolved.connect(_on_human_cast_resolved)
	if refs.get("deployment_practice", false) and _main != null and _main.has_signal("lesson_placement_turn"):
		_allow_retry = refs.get("allow_retry", false)
		if not _main.lesson_placement_turn.is_connected(_on_placement_turn):
			_main.lesson_deploy_turn.connect(_on_deploy_turn)
			_main.lesson_placement_turn.connect(_on_placement_turn)
			_main.lesson_placement_result.connect(_on_placement_result)


## The last Scout may have only a Done button. Sample at every confirmed hand-over,
## including Done, without running the collector that releases Ambush reserves.
func _on_deploy_turn(previous: int, step: Dictionary) -> void:
	if previous > 0 and previous == _placement_turn.get("slot", 0):
		for unit: GameUnit in _army_manager.get_game_units_for_player(previous):
			var tag := str(unit.unit_properties.get("lesson_tag", ""))
			if tag.is_empty() or _placements.has(tag) or unit.is_destroyed():
				continue
			if _main._unit_is_off_table(unit, _main._table_rect()):
				continue
			var stage := str(_placement_turn.stage)
			_main.table_deploy_break(unit, func(ruling: Dictionary) -> void:
				_on_placement_result(stage, unit, ruling))
	_on_placement_turn(str(step.stage), int(step.slot), _army_manager.current_round, [])


func _on_placement_turn(stage: String, slot: int, round_number: int, ready: Array) -> void:
	_placement_turn = {"stage": stage, "slot": slot, "round": round_number, "ready": ready.duplicate()}
	if _allow_retry and not _main._lesson_retry.is_valid():
		_remember_placement()


## Keep the first confirmed result per tagged unit, including a placement allowed with
## a warning. A later hand-over or the end of the phase cannot turn it into a clean one.
func _on_placement_result(stage: String, unit: GameUnit, ruling: Dictionary) -> void:
	var tag := str(unit.unit_properties.get("lesson_tag", ""))
	if tag.is_empty() or _placements.has(tag) or stage != _placement_turn.get("stage", ""):
		return
	if int(unit.unit_properties.get("player_id", 0)) != _placement_turn.slot:
		return
	if stage == "ambush" and not _placement_turn.ready.has(str(unit.get_instance_id())):
		return
	# A clean deploy_break has an empty kind. A clean arrival_warning has no fields.
	var accepted: bool = ruling.get("kind") == ""
	if stage == "ambush":
		accepted = ruling.is_empty() or bool(ruling.get("waived", false))
	_placements[tag] = {"stage": stage, "round": _placement_turn.round, "slot": _placement_turn.slot,
		"unit_id": unit.unit_id, "ruling": ruling.duplicate(true),
		"accepted": accepted}
	if _allow_retry and _decision.get("units", {}).has(tag) and not _main._lesson_retry.is_valid():
		var reason := ""
		if tag == "special" and stage == "main":
			reason = "%s deployed normally. Leave it on the tray to practise its special deployment." % unit.get_name()
		elif not accepted and stage == "ambush":
			reason = "%s landed too close to an enemy." % unit.get_name()
		elif not accepted:
			reason = "%s %s" % [unit.get_name(), _main.table_deploy_break(unit)]
		if not reason.is_empty():
			_main._lesson_retry = _review_placement.bind(reason)


## Keep just this human turn in memory. Reuse the same units, roll-off and opponent.
func _remember_placement() -> void:
	_decision = {}
	if _placement_turn.slot != _main.solo_controller.human_slot:
		return
	var units := {}
	for unit: GameUnit in _army_manager.get_game_units_for_player(_placement_turn.slot):
		var tag := str(unit.unit_properties.get("lesson_tag", ""))
		if tag.is_empty() or _placements.has(tag) or unit.is_destroyed():
			continue
		if _placement_turn.stage == "ambush" and not _placement_turn.ready.has(str(unit.get_instance_id())):
			continue
		var poses := {}
		for model: ModelInstance in unit.get_alive_models():
			poses[model.node] = model.node.global_transform
		units[tag] = {"unit": unit, "poses": poses, "reserve": unit.unit_properties.get("ambush_reserve")}
	_decision = {"turn": _placement_turn, "units": units, "results": _placements.duplicate(),
		"placed": _main._solo_deploy_fsm.get("human_placed", {}).duplicate()}


## The handover waits for this choice. A kept warning stands without earning lesson credit.
func _review_placement(reason: String) -> bool:
	# Keep the current decision visible to the runner while the next side waits.
	var next_turn := _placement_turn
	_placement_turn = _decision.turn
	var choice: int = await _main._solo_board_prompt(reason, "Retry placement", "Keep placement")
	_main._lesson_retry = Callable()
	if not _main._scenario_mode or not _main.is_inside_tree():
		return false
	if choice != 0:
		_placement_turn = next_turn
		_remember_placement()
		return false
	for entry: Dictionary in _decision.units.values():
		var unit: GameUnit = entry.unit
		for node: Node3D in entry.poses:
			node.global_transform = entry.poses[node]
		_main._sync_unit_property(unit, "ambush_reserve", entry.reserve)
		if _decision.turn.stage == "ambush":
			_main._sync_unit_property(unit, "ambush_arrived_round", null)
	_placements = _decision.results.duplicate()
	if _placement_turn.stage != "ambush":
		_main._solo_deploy_fsm["human_out"] = false
		_main._solo_deploy_fsm["human_placed"] = _decision.placed.duplicate()
	_main._log_rule_event(BattleLog.Category.GENERAL, "Practice retry: placement undone. " + reason, false)
	return true


func snapshot() -> Dictionary:
	var facts := {"yaw": 0.0, "cam_dist": 0.0, "pivot": Vector3.ZERO,
		"counters": _counters.duplicate(), "tags": {},
		"placement_turn": _placement_turn, "placements": _placements.duplicate(),
		"table_size": Vector2.ZERO, "biome": "", "terrain_pieces": 0, "forest_pieces": 0,
		"layout_pieces": 0, "deploy_type": 0, "menu_open": false,
		"units_p1": 0, "p1_all_in_zone": false, "phase": 0,
		"bands": false, "round": 0, "last_score": _last_score, "card_presented": false, "spell_preview": false,
		"game_finished": false, "verdict": "", "move_mode": 0}
	if _range_rings != null and _range_rings.has_method("has_spell_preview"):
		facts.spell_preview = bool(_range_rings.has_spell_preview())
	if _object_manager != null and "_movement_cap" in _object_manager:
		facts.move_mode = int(_object_manager._movement_cap)   # ObjectManager.MovementCap: 0 Off, 1 Advance, 2 Rush, 3 Charge
	if _main != null and "_solo_game_finished" in _main:
		facts.game_finished = bool(_main._solo_game_finished)
	if _main != null and _main.has_method("_solo_lesson_verdict"):
		facts.verdict = String(_main._solo_lesson_verdict())
	if _table != null and "table_size" in _table:
		facts.table_size = _table.table_size
	if _table != null and "biome" in _table:
		facts.biome = String(_table.biome)
	facts.terrain_pieces = _count_terrain()
	facts.forest_pieces = _count_forest_pieces()
	if _map_layout != null and "placed_pieces" in _map_layout:
		facts.layout_pieces = (_map_layout.placed_pieces as Array).size()
	if _map_layout != null and "deployment_type" in _map_layout:
		facts.deploy_type = int(_map_layout.deployment_type)
	if is_instance_valid(_left_panel):
		facts.menu_open = _left_panel.visible
	var p1_units := _p1_units()
	facts.units_p1 = p1_units.size()
	facts.p1_all_in_zone = _p1_all_in_zone(p1_units)
	if _army_manager != null and "game_phase" in _army_manager:
		facts.phase = int(_army_manager.game_phase)
	if _army_manager != null and "current_round" in _army_manager:
		facts.round = int(_army_manager.current_round)
	if _object_manager != null and "movement_range_controller" in _object_manager:
		var mr: Node = _object_manager.movement_range_controller
		if mr != null and mr.has_method("active_count"):
			facts.bands = mr.active_count() > 0
	if _unit_dock != null and _unit_dock.has_method("get_presented_unit"):
		facts.card_presented = _unit_dock.get_presented_unit() != null
	if is_instance_valid(_camera_pivot):
		facts.yaw = _camera_pivot.rotation.y
		facts.pivot = _camera_pivot.global_position
		var camera := _camera_pivot.get_node_or_null("Camera3D") as Camera3D
		if camera != null:
			facts.cam_dist = camera.position.length()
	if _army_manager != null and _army_manager.has_method("get_all_game_units"):
		var selected: Array = []
		if _object_manager != null and _object_manager.has_method("get_selected_objects"):
			selected = _object_manager.get_selected_objects()
		var all_units: Array = _army_manager.get_all_game_units()
		var objectives := _objectives()
		for i in range(objectives.size()):
			facts["objective_owner_%d" % i] = _objective_owner(i)
		for unit in all_units:
			if not unit is GameUnit:
				continue
			var tag := String(unit.unit_properties.get("lesson_tag", ""))
			if tag.is_empty():
				continue
			var alive: Array[ModelInstance] = unit.get_alive_models()
			var whole := not alive.is_empty()
			var sum := Vector2.ZERO
			var positioned := 0
			for model in alive:
				if not is_instance_valid(model.node):
					whole = false
					continue
				whole = whole and selected.has(model.node)
				sum += Vector2(model.node.global_position.x, model.node.global_position.z)
				positioned += 1
			facts.tags[tag] = {"selected_whole": whole,
				"centroid_in": sum / float(positioned) / METRES_PER_INCH if positioned > 0 else Vector2.ZERO,
				"arrival_round": int(unit.unit_properties.get("ambush_arrived_round", 0)),
				"alive": alive.size(), "activated": unit.is_activated, "open": CoreActivation.session_open(unit.unit_id),
				"shaken": unit.is_shaken, "fatigued": unit.is_fatigued,
				"card_presented": _is_card_presented(unit),
				"terrain": _terrain_mode(alive),
				"obj_dist_in": _obj_dists(alive, objectives),
				"enemy_gap_in": _enemy_gap_in(unit, all_units)}
			if tag == "special" and not _placement_turn.is_empty():
				facts.tags[tag].on_tray = _main._unit_is_off_table(unit, _main._table_rect())
				facts.tags[tag].reserve = bool(unit.unit_properties.get("ambush_reserve", false))
				facts.tags[tag].ready = _placement_turn.ready.has(str(unit.get_instance_id()))
				facts.tags[tag].scout = SoloController.unit_has_scout(unit)
				# Preview the whole formation after Retry. Only a confirmed result earns credit.
				if _placement_turn.stage == "scout" and _placement_turn.slot == 1 \
						and not _placements.has(tag) and not facts.tags[tag].on_tray:
					_main.table_deploy_break(unit, func(ruling: Dictionary) -> void:
						facts.tags[tag].scout_clear = ruling.get("kind") == "")
	return facts


func bump(key: String) -> void:
	_counters[key] = int(_counters.get(key, 0)) + 1


func _on_measurement_finished(_distance_inches: float) -> void:
	bump("measure")


## I2: a drag past the cap fired (ObjectManager.movement_capped) — the difficult-terrain cap fired.
func _on_movement_capped(_consumed_inches: float, _cap_inches: float, _dry: bool, _reason: String = "") -> void:
	bump("move_capped")


## Capture the unit positions before cleanup and the next turn can move them.
func _on_lesson_round_scored(round_number: int, previous: Array, owners: Array) -> void:
	_last_score = {"round": round_number, "previous": previous.duplicate(),
		"owners": owners.duplicate(), "tags": snapshot().tags}


func _on_human_attack_resolved(attacker: GameUnit, melee: bool) -> void:
	_bump_tag("melee" if melee else "shoot", attacker)


func _on_unit_activated(unit: GameUnit) -> void:
	_bump_tag("activated", unit)


func _on_human_cast_resolved(unit: GameUnit) -> void:
	_bump_tag("cast", unit)


## Pile-in and consolidation have no lasting state to read — they are one-shot resolver events. Mark
## them by their battle-log lines so a lesson step can gate on "the event happened" (counter_grew).
func _on_battle_log_entry(entry: Dictionary) -> void:
	var text := String(entry.get("text", ""))
	var low := text.to_lower()
	# "N models pile in …" or, when every model already touches, "… no pile-in needed …" — the
	# pile-in phase happened either way (#1935: the hyphen form stalled the S-06 pile-in step).
	if low.contains("pile in") or low.contains("pile-in"):
		bump("log:pile_in")
	if low.contains("consolidat"):
		bump("log:consolidate")
	# The explicit activation's Cancel writes "<unit name> cancelled its activation - back at its start.".
	if low.contains("cancelled its activation"):
		bump("log:cancel")
	# Dangerous-terrain test line ("<name> takes N Dangerous terrain test dice", rolled before the dice
	# so it fires on the ROLL being made, whatever it shows) — I2 dice-safe gate.
	if low.contains("dangerous terrain"):
		bump("log:dangerous")
	# A refused shot reads "<target>: no model has line of sight…" — the marker fires when the player
	# picks a target the terrain truly hides (the S-05 blocked-LOS step).
	if low.contains("no model has line of sight"):
		bump("log:nolos")
	# Morale outcome lines read "<name> passes morale" / "<name> fails morale …". Bump a counter for
	# the TESTED unit's lesson tag so a lesson can gate "the volley forced a morale test"
	# (log:morale:target).
	for suffix in [" passes morale", " fails morale"]:
		var mi := text.find(suffix)
		if mi > 0:
			var mtag := _tag_for_name(text.substr(0, mi))
			if not mtag.is_empty():
				bump("log:morale:%s" % mtag)
			break
	# Melee strike lines read "<unit name> strikes with <weapon> at <target> …". Bump a counter for
	# the STRIKER's lesson tag, so a lesson can gate "the defender struck back" (strike:target).
	var marker := " strikes with "
	var at := text.find(marker)
	if at > 0:
		var tag := _tag_for_name(text.substr(0, at))
		if not tag.is_empty():
			bump("strike:%s" % tag)


## Whether this unit's card is the one currently presented in the unit dock (S-07 Tough read).
func _is_card_presented(unit: GameUnit) -> bool:
	if _unit_dock == null or not _unit_dock.has_method("get_presented_unit"):
		return false
	return _unit_dock.get_presented_unit() == unit


## The overlay's mission markers (world metres), or [] when there is no overlay.
func _objectives() -> Array:
	if _terrain_overlay == null or not _terrain_overlay.has_method("get_objectives"):
		return []
	return _terrain_overlay.get_objectives()


## Owner (0 neutral, else player_id) of marker `i`, or 0 when there is no overlay.
func _objective_owner(i: int) -> int:
	if _terrain_overlay == null or not _terrain_overlay.has_method("get_objective_owner"):
		return 0
	return int(_terrain_overlay.get_objective_owner(i))


## Per-marker distance (inches) from a unit's NEAREST alive model to each objective, index-aligned to
## the overlay's markers (S-09 obj_within). Measured base EDGE to the marker, the SAME measure the
## core's round-end seize uses, so the step can
## never demand more than the real rule grants. INF for a marker when the unit has no placed model.
func _obj_dists(alive: Array[ModelInstance], objectives: Array) -> Array:
	var out: Array = []
	for pos in objectives:
		var best := INF
		for model in alive:
			if not is_instance_valid(model.node):
				continue
			var centre := Vector2(model.node.global_position.x - (pos as Vector3).x,
				model.node.global_position.z - (pos as Vector3).z).length() / METRES_PER_INCH
			best = minf(best, centre - SoloController.model_base_radius_m(model) / METRES_PER_INCH)
		out.append(best)
	return out


## The terrain type MOST of a unit's alive models stand on (S-08), or 0 (NONE) when there is no
## overlay. Ties resolve to the last type that took the lead.
func _terrain_mode(alive: Array[ModelInstance]) -> int:
	if _terrain_overlay == null or not _terrain_overlay.has_method("get_terrain_at_world_position"):
		return 0
	var counts: Dictionary = {}
	var best := 0
	var best_n := 0
	for model in alive:
		if not is_instance_valid(model.node):
			continue
		var t := int(_terrain_overlay.get_terrain_at_world_position(model.node.global_position))
		var n := int(counts.get(t, 0)) + 1
		counts[t] = n
		if n > best_n:
			best_n = n
			best = t
	return best


## The lesson tag of the tagged unit whose on-screen name is `unit_name`, or "" (untagged units are
## not the lesson's business). Names are unique in a lesson table.
func _tag_for_name(unit_name: String) -> String:
	if _army_manager == null or not _army_manager.has_method("get_all_game_units"):
		return ""
	for unit in _army_manager.get_all_game_units():
		if unit is GameUnit and unit.get_name() == unit_name:
			return String(unit.unit_properties.get("lesson_tag", ""))
	return ""


## Base-to-base gap (inches) from `unit` to its nearest enemy, the rules core's melee measure
## (CoreActivation.melee_gap_in). INF when there is no solo controller or no enemy, so a gap gate can never fake
## completion.
func _enemy_gap_in(unit: GameUnit, all_units: Array) -> float:
	if _main == null or not ("solo_controller" in _main) or _main.solo_controller == null:
		return INF
	var pid := int(unit.unit_properties.get("player_id", 0))
	var best := INF
	for other in all_units:
		if other == unit or not other is GameUnit:
			continue
		if int(other.unit_properties.get("player_id", 0)) == pid:
			continue
		best = minf(best, CoreActivation.melee_gap_in(unit, other))
	return best


## Count an event against a lesson unit's tag. Untagged (non-lesson) units are not the lesson's business.
func _bump_tag(prefix: String, unit: GameUnit) -> void:
	if unit == null:
		return
	var tag := String(unit.unit_properties.get("lesson_tag", ""))
	if tag.is_empty():
		return
	bump("%s:%s" % [prefix, tag])


## Free-placed and grid terrain pieces the object manager is responsible for, each counted once.
func _count_terrain() -> int:
	if _object_manager == null or not _object_manager.is_inside_tree():
		return 0
	var count := 0
	for obj in _object_manager.get_tree().get_nodes_in_group("terrain"):
		if obj is Node3D and UnitUtils.is_terrain(obj):
			count += 1
	return count


## S-02 draft gate: of the placed scenery, how many are FOREST pieces. A shelf/terrain node records
## its kind in the "prop_kind" meta (ObjectManager.SandboxPropKind).
func _count_forest_pieces() -> int:
	if _object_manager == null or not _object_manager.is_inside_tree():
		return 0
	var count := 0
	for obj in _object_manager.get_tree().get_nodes_in_group("terrain"):
		if obj is Node3D and UnitUtils.is_terrain(obj) \
				and int(obj.get_meta("prop_kind", -1)) == ObjectManager.SandboxPropKind.FOREST:
			count += 1
	return count


func _p1_units() -> Array:
	if _army_manager != null and _army_manager.has_method("get_game_units_for_player"):
		return _army_manager.get_game_units_for_player(1)
	return []


## True when there is at least one deployed player-1 model and every one of them stands inside the
## standard Front Line deployment zone (p.6). No units -> false, so the step cannot fake completion.
func _p1_all_in_zone(units: Array) -> bool:
	var shapes := DeploymentCatalog.zone_shapes("front_line", 1)
	var models := 0
	for unit in units:
		if not unit is GameUnit:
			continue
		for model in unit.get_alive_models():
			if not is_instance_valid(model.node):
				continue
			models += 1
			var at := Vector2(model.node.global_position.x, model.node.global_position.z)
			if not SoloController.base_in_deploy_zone(shapes, at, SoloController.model_base_radius_m(model)):
				return false
	return models > 0
