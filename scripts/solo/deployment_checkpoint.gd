extends RefCounted
## What a save keeps of a running guided deployment, and how a load puts it back. The picture is the one the co-op room
## state already sends a partner (`main._build_coop_room_state`), plus what only the table that runs the computer needs.

const _OWN := ["human_placed", "human_scouts", "phases", "phase_done", "phase_placed"]
const _RESUMABLE := ["main", "scout", "done"]   # placing, or waiting for the shared start; an earlier question is asked again
## What a file may carry for a guide key, by the kind of value (numbers come back from JSON as floats).
const _KINDS := {"phase": "", "ai_edge": "", "wait_reason": "", "winner_is_ai": true, "human_turn": true,
	"human_out": true, "aura_picks": true, "step": 0.0, "phase_i": 0.0, "phase_left": 0.0, "phase_done": 0.0,
	"closes": {}, "human_placed": {}, "phase_placed": {}, "human_scouts": [], "human_scout_ids": [], "phases": []}

var lost := false   # the loaded file cannot say where the guide stood: Start Game makes the roll-off again


## The save's entry: {} when no guide has run on this table, null when what it reached cannot be said.
func capture(main: Node) -> Variant:
	if lost:
		return null   # a save made from that table says no more than the file did
	if not main.opr_army_manager.is_deployment_phase() or main._solo_deploy_fsm.is_empty():
		return {}
	if main.solo_controller == null:
		return null
	var room: Dictionary = main._build_coop_room_state()
	var guide := {}   # what a load knows: a key the room state gains later never makes a file unreadable
	for key: String in room["deploy_fsm"]:
		if _KINDS.has(key):
			guide[key] = room["deploy_fsm"][key]
	for key: String in _OWN:
		if main._solo_deploy_fsm.has(key):
			guide[key] = main._solo_deploy_fsm[key]
	var sc: SoloController = main.solo_controller
	var zones := {}   # Re-Deployment holds each of the computer's units to the zone it was set up in; [] = none, as the
	var shapes := {}   # game records it for some Vanguard drops. A drawn or catalog zone is more than its rectangle.
	for unit: GameUnit in _computers_on_table(main):
		var z: Variant = sc._deploy_zone_of.get(unit)
		zones[unit.unit_id] = [z.position.x, z.position.y, z.size.x, z.size.y] if z is Rect2 else []
		if not (sc._deploy_zone_shapes_of.get(unit, []) as Array).is_empty():
			shapes[unit.unit_id] = sc._deploy_zone_shapes_of[unit]
	return {"deploy_fsm": guide, "redeploy": room["redeploy"], "redeploy_done": room["redeploy_done"], "zones": zones, "shapes": shapes,
		"computer_left": sc.deploy_pending() + sc.deploy_scouts_pending()}


## `saved` = the loaded file's entry: null = the file is older than the entry, {} = no guide was running.
func restore(main: Node, saved: Variant) -> void:
	lost = false
	if main.solo_ai_slots.is_empty() or not main.opr_army_manager.is_deployment_phase() or not main._turn_is_host():
		return
	if saved is Dictionary and (saved as Dictionary).is_empty():
		return
	var entry: Dictionary = saved if saved is Dictionary and _sound(saved) else {}
	var guide: Dictionary = (entry.get("deploy_fsm", {}) as Dictionary).duplicate(true)
	# The computer's queue of units still to place is not saved: with units left the set-up is started again.
	if not str(guide.get("phase", "")) in _RESUMABLE or not guide.has("winner_is_ai") or int(entry.get("computer_left", 1)) > 0:
		lost = true
		return
	# A unit that can still be re-deployed without its zone would be free to take the whole table: never that.
	if not bool(entry["redeploy_done"]) and not _computers_on_table(main).all(func(u: GameUnit) -> bool: return entry["zones"].has(u.unit_id)):
		lost = true
		return
	main._ensure_solo_controller()
	for key: String in ["human_scout_ids", "human_scouts"]:   # JSON gives plain arrays back
		guide[key] = PackedStringArray(guide.get(key, []) as Array)
	var placed := {}   # and text for the seat numbers
	for slot: String in (guide.get("phase_placed", {}) as Dictionary):
		placed[int(slot)] = int(guide["phase_placed"][slot])
	guide["phase_placed"] = placed
	guide["human_placed"] = guide.get("human_placed", {})
	guide.erase("wait_reason")   # the closes are gone too; a wait is said again when it is true again
	if str(guide["phase"]) == "done" and not main.network_manager.is_multiplayer_active():
		guide["phase"] = "main" if (guide["human_scouts"] as PackedStringArray).is_empty() else "scout"
		guide["human_out"] = false   # no shared start to wait for here: "Done" finishes the guide
	main._solo_deploy_fsm = guide
	main._redeploy_setup.restore(entry.get("redeploy", []) as Array)
	var sc: SoloController = main.solo_controller
	sc._redeploy_done = bool(entry.get("redeploy_done", false))
	sc._deploy_objectives = []   # the markers of the loaded map, as the guide's start reads them
	for o: Vector3 in (main.terrain_overlay.get_objectives() if main.terrain_overlay != null else []):
		sc._deploy_objectives.append(Vector2(o.x, o.z))
	sc._deploy_zone_of = {}
	sc._deploy_zone_shapes_of = {}
	for unit_id: String in entry["zones"]:
		var unit: GameUnit = main.opr_army_manager.get_game_unit_by_id(unit_id)
		var z: Array = entry["zones"][unit_id]
		if unit != null and not z.is_empty():
			sc._deploy_zone_of[unit] = Rect2(z[0], z[1], z[2], z[3])
	for unit_id: String in entry["shapes"]:
		var unit: GameUnit = main.opr_army_manager.get_game_unit_by_id(unit_id)
		if unit != null:
			sc._deploy_zone_shapes_of[unit] = entry["shapes"][unit_id]
	_open_phase(main, guide)
	main._coop_bump_deploy_step(true)
	if str(guide["phase"]) != "done":
		main._solo_deploy_show_human_turn()
	main.sync_scout_phase_overlay()


## A phased mission: neither the file nor the table keeps the open phase's gates and its drawn zone.
func _open_phase(main: Node, guide: Dictionary) -> void:
	if not guide.has("phases"):
		return
	var row: Array = guide["phases"][int(guide["phase_i"])]
	var slot := int(SoloController.mission_roles[row[0]])
	if slot != main.solo_controller.ai_slot:
		guide["phase_gates"] = main._solo_phase_gates(row, slot)
	if main.terrain_overlay != null:
		var zone: Dictionary = main._solo_phase_zone(row, slot)
		main.terrain_overlay.set_style_zones(zone["style"], int(zone["player"]) if str(row[2]) == "own" else 0)


## True when Start Game has nothing to resume on a loaded deployment: the roll-off is made again, never a guessed winner.
func roll_again(main: Node) -> bool:
	if not lost or main._deploy_guide_runs() or not main.opr_army_manager.is_deployment_phase() \
			or main.solo_ai_slots.is_empty() or not main._turn_is_host():
		return false
	lost = false
	main._log_rule_event(BattleLog.Category.GENERAL,
		"This save does not say where the deployment stood, so the deployment roll-off is made again", true)
	main._on_solo_deploy_pressed()
	return true


## A damaged or hand-edited entry is no entry: every part a load reads has the kind of value the game wrote there.
func _sound(entry: Dictionary) -> bool:
	var guide: Variant = entry.get("deploy_fsm")
	if not (guide is Dictionary and entry.get("redeploy") is Array and entry.get("redeploy_done") is bool
			and entry.get("computer_left") is float and entry.get("zones") is Dictionary and entry.get("shapes") is Dictionary):
		return false
	for key: String in guide:
		if not _KINDS.has(key) or typeof(guide[key]) != typeof(_KINDS[key]):
			return false
	var phases: Array = guide.get("phases", [])   # the game drops the key once the last phase is over
	if guide.has("phases") and not (guide.get("phase_i") is float and int(guide["phase_i"]) >= 0 \
			and int(guide["phase_i"]) < phases.size() and phases.all(_phase_row)):
		return false
	return (entry["redeploy"] as Array).all(func(a: Variant) -> bool: return a is Array and a.size() == 2 and a[0] is float) \
		and (guide.get("phase_placed", {}) as Dictionary).values().all(func(n: Variant) -> bool: return n is float) \
		and (entry["zones"] as Dictionary).values().all(func(z: Variant) -> bool: return _numbers(z, 0) or _numbers(z, 4)) \
		and (entry["shapes"] as Dictionary).values().all(_shape)


## A phase row as the mission data writes it: role, share, zone style, and gates where the phase has its own.
func _phase_row(row: Variant) -> bool:
	return row is Array and (row.size() == 3 or row.size() == 4) \
		and row.slice(0, 3).all(func(s: Variant) -> bool: return s is String) and SoloController.mission_roles.has(row[0]) \
		and (row.size() == 3 or row[3] is Dictionary and row[3].values().all(func(n: Variant) -> bool: return n is float))


## A zone shape: polygons of x/y corners and discs (`DeploymentCatalog.zone_shapes`).
func _shape(shape: Variant) -> bool:
	return shape is Array and shape.all(func(p: Variant) -> bool:
		return p.all(_numbers.bind(2)) if p is Array \
			else p is Dictionary and p.get("disc") is Dictionary and _numbers(p["disc"].get("c"), 2) and p["disc"].get("r_in") is float)


func _numbers(value: Variant, count: int) -> bool:
	return value is Array and value.size() == count and value.all(func(n: Variant) -> bool: return n is float)


## The computer's units that stand on the table as units of their own (no passenger, joined Hero or reserve).
func _computers_on_table(main: Node) -> Array:
	var am: OPRArmyManager = main.opr_army_manager
	return am.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return main.solo_ai_slots.has(int(u.unit_properties.get("player_id", 0))) and u.get_alive_count() > 0 \
			and not u.is_attached() and am.transport_of(u) == null and not SoloController.unit_in_reserve(u))
