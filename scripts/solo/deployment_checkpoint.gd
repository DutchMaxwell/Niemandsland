extends RefCounted
## What a save keeps of a running guided deployment, and how a load puts it back. The picture is the one the co-op room
## state already sends a partner (`main._build_coop_room_state`), plus what only the table that runs the computer needs:
## its queue of units still to drop. That queue goes into the file only, never to a partner.

const _OWN := ["seed", "dice", "human_placed", "human_scouts", "phases", "phase_done", "phase_placed"]
const _RESUMABLE := ["main", "scout", "redeploy", "done"]   # placing, redeploying, or waiting for the shared start; an earlier question is asked again
## What a file may carry for a guide key, by the kind of value (numbers come back from JSON as floats).
const _KINDS := {"phase": "", "ai_edge": "", "wait_reason": "", "seed": 0.0, "dice": [], "winner_is_ai": true, "human_turn": true,
	"human_out": true, "aura_picks": true, "step": 0.0, "phase_i": 0.0, "phase_left": 0.0, "phase_done": 0.0,
	"closes": {}, "human_placed": {}, "phase_placed": {}, "human_scouts": [], "human_scout_ids": [], "phases": []}

var lost := false   # the loaded file cannot say where the guide stood: Start Game makes the roll-off again


## The save's entry: {} when no guide has run on this table, null when what it reached cannot be said.
func capture(main: Node) -> Variant:
	if lost:
		return null   # a save made from that table says no more than the file did
	if not main.opr_army_manager.is_deployment_phase():
		return {}
	if main._solo_deploy_fsm.is_empty():   # no guide: two players without a computer still answer Re-Deployment
		var answers: Array = main._redeploy_setup.snapshot()
		return {"redeploy": answers} if main.solo_ai_slots.is_empty() and not answers.is_empty() else {}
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
	# Re-Deployment holds each of the computer's units to the zone it was set up in; [] = none, as the game records it for
	# some Vanguard drops. A drawn or catalog zone is more than its rectangle.
	var zones := {}
	var shapes := {}
	for unit: GameUnit in _computers_on_table(main):
		var z: Variant = sc._deploy_zone_of.get(unit)
		zones[unit.unit_id] = [z.position.x, z.position.y, z.size.x, z.size.y] if z is Rect2 else []
		if not (sc._deploy_zone_shapes_of.get(unit, []) as Array).is_empty():
			shapes[unit.unit_id] = sc._deploy_zone_shapes_of[unit]
	return {"deploy_fsm": guide, "redeploy": room["redeploy"], "redeploy_done": room["redeploy_done"], "redeploy_coop": room["redeploy_coop"], "zones": zones, "shapes": shapes,
		"queue": _queue_of(sc), "computer_left": sc.deploy_pending() + sc.deploy_scouts_pending()}


## `saved` = the loaded file's entry: null = the file is older than the entry, {} = no guide was running.
func restore(main: Node, saved: Variant) -> void:
	lost = false
	if not main.opr_army_manager.is_deployment_phase() or not main._turn_is_host():
		return
	if main.solo_ai_slots.is_empty():   # no computer: only answers saved without a guide. A guide counts them by side, not by player
		var answers: Variant = saved.get("redeploy") if saved is Dictionary and not saved.has("deploy_fsm") else null
		if answers is Array and _sound_answers(answers):
			main._redeploy_setup.restore(answers)
		return
	if saved is Dictionary and (saved as Dictionary).is_empty():
		return
	var entry: Dictionary = saved if saved is Dictionary and _sound(saved) else {}
	var guide: Dictionary = (entry.get("deploy_fsm", {}) as Dictionary).duplicate(true)
	guide.erase("aura_picks")   # an open card is a state of the screen: `aura_picks_fixed` on the units says what is picked
	if str(guide.get("phase", "")) == "side" and guide.has("winner_is_ai") and guide.has("seed") and guide.has("dice"):
		_go_on_after_the_roll_off(main, guide)
		return
	# Units left to drop and no queue: an earlier save of this kind. The set-up is started again.
	if not str(guide.get("phase", "")) in _RESUMABLE or not guide.has("winner_is_ai") \
			or int(entry.get("computer_left", 1)) > 0 and (entry.get("queue", {}) as Dictionary).is_empty():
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
	var roomless: bool = not main.network_manager.is_multiplayer_active()
	var asked := roomless and str(guide["phase"]) == "redeploy"   # the room's question becomes this table's own
	if roomless and (asked or str(guide["phase"]) == "done"):
		guide["phase"] = "main" if (guide["human_scouts"] as PackedStringArray).is_empty() else "scout"
		guide["human_out"] = false   # no shared start to wait for here: "Done" finishes the guide
	main._solo_deploy_fsm = guide
	main._redeploy_setup.restore(entry.get("redeploy", []) as Array)
	main._redeploy_setup.restore_coop(main, entry.get("redeploy_coop", {}) as Dictionary)
	if asked:
		main._redeploy_setup.coop_drop(main)
	var sc: SoloController = main.solo_controller
	sc._redeploy_done = bool(entry.get("redeploy_done", false))
	sc._deploy_objectives = _markers_of(main)
	sc._deploy_zone_of = {}
	sc._deploy_zone_shapes_of = {}
	for unit_id: String in entry["zones"]:
		var unit: GameUnit = main.opr_army_manager.get_game_unit_by_id(unit_id)
		var z: Array = entry["zones"][unit_id]
		if unit != null and not z.is_empty():
			sc._deploy_zone_of[unit] = Rect2(z[0], z[1], z[2], z[3])
	_queue_back(main, entry.get("queue", {}))
	for unit_id: String in entry["shapes"]:
		var unit: GameUnit = main.opr_army_manager.get_game_unit_by_id(unit_id)
		if unit != null:
			sc._deploy_zone_shapes_of[unit] = entry["shapes"][unit_id]
	_open_phase(main, guide)
	main._coop_bump_deploy_step(true)
	if str(guide["phase"]) == "redeploy":
		main._sync_coop_redeploy_panel()
	elif str(guide["phase"]) != "done":
		main._solo_deploy_show_human_turn()
	if asked:
		main._redeploy_setup.refuses_start(main)   # the solo way: this side is asked again, if it has a turn left
	main.sync_scout_phase_overlay()


## Nothing is placed yet. The table stands as the file holds it (markers, zone colours, roles, a side already taken) and
## the guide goes on from the roll-off's winner: nothing is laid out or decided again.
func _go_on_after_the_roll_off(main: Node, guide: Dictionary) -> void:
	main._ensure_solo_controller()
	main._solo_deploy_fsm = guide.merged({"objectives": _markers_of(main), "w": main.table.table_size.x * 0.3048,
		"d": main.table.table_size.y * 0.3048, "outcome": []}, true)
	main._coop_bump_deploy_step(true)
	main._solo_after_roll_off()


## The markers that stand on the loaded table, on the plane.
func _markers_of(main: Node) -> Array:
	var standing: Array = main.terrain_overlay.get_objectives() if main.terrain_overlay != null else []
	return standing.map(func(o: Vector3) -> Vector2: return Vector2(o.x, o.z))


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
			and entry.get("computer_left") is float and entry.get("zones") is Dictionary and entry.get("shapes") is Dictionary
			and _sound_queue(entry.get("queue", {}))):   # no queue: an earlier save, good when nobody is left
		return false
	if guide.has("dice") and not _numbers(guide["dice"], 2):
		return false
	for key: String in guide:
		if not _KINDS.has(key) or typeof(guide[key]) != typeof(_KINDS[key]):
			return false
	var phases: Array = guide.get("phases", [])   # the game drops the key once the last phase is over
	if guide.has("phases") and not (guide.get("phase_i") is float and int(guide["phase_i"]) >= 0 \
			and int(guide["phase_i"]) < phases.size() and phases.all(_phase_row)):
		return false
	var rc: Variant = entry.get("redeploy_coop", {})
	if not (rc is Dictionary and ((rc as Dictionary).is_empty() or (rc.get("seat") is float and rc["seat"] > 0 and rc.get("ask") is float \
			and rc.get("last") is float and rc.get("unit") is String and rc.get("start") is Dictionary \
			and rc.get("passed") is Array and (rc["passed"] as Array).all(func(p: Variant) -> bool: return p is float)))) \
			or (rc as Dictionary).is_empty() == (str(guide.get("phase", "")) == "redeploy"):   # the phase and its question go together
		return false
	return _sound_answers(entry["redeploy"]) \
		and (guide.get("phase_placed", {}) as Dictionary).values().all(func(n: Variant) -> bool: return n is float) \
		and (entry["zones"] as Dictionary).values().all(func(z: Variant) -> bool: return _numbers(z, 0) or _numbers(z, 4)) \
		and (entry["shapes"] as Dictionary).values().all(_shape)


## Re-Deployment answers: [player, unit] pairs.
func _sound_answers(answers: Array) -> bool:
	return answers.all(func(a: Variant) -> bool: return a is Array and a.size() == 2 and a[0] is float)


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


## The computer's queue as the file carries it, units by id; {} before it was drawn.
func _queue_of(sc: SoloController) -> Dictionary:
	var drawn: Dictionary = sc._deploy_alt
	if not drawn.has("all_units"):
		return {}
	var id_of := func(u: GameUnit) -> String: return u.unit_id
	var live: Rect2 = drawn["zone"]   # the zone of the step under way: a phase's own one outlives the phases
	return {"zone": [live.position.x, live.position.y, live.size.x, live.size.y], "shapes": sc._deploy_zone_shapes,
		"gates": sc._deploy_gates, "all": (drawn["all_units"] as Array).map(id_of), "main": drawn["queue"], "scouts": drawn["scout_queue"],
		"sections": drawn["section_of"], "seed": drawn["seed"], "total": sc.deploy_main_total(),
		"occupied": (drawn["occupied"] as Array).map(func(o: Dictionary) -> Array: return [o["pos"].x, o["pos"].y, o["radius"]]),
		"placed": (drawn.get("placed", []) as Array).map(id_of)}


## The queue back on the controller. Who is still to be dropped is the table's own question, as at a fresh start (alive,
## waiting off the table, not aboard, joined or in reserve); the file only gives the order of those it names, each once.
func _queue_back(main: Node, saved: Dictionary) -> void:
	var sc: SoloController = main.solo_controller
	sc._deploy_alt = {}
	if saved.is_empty():
		return
	var am: OPRArmyManager = main.opr_army_manager
	var side: Array = am.get_game_units_for_player(sc.ai_slot)
	var table: Rect2 = main._table_rect()
	var waiting := func(u: GameUnit) -> bool: return am.transport_of(u) == null and main._unit_is_off_table(u, table)
	var ordered := func(saved_list: Array, now: Array) -> Array:
		var out: Array = []
		for i: float in saved_list:
			var id: String = saved["all"][int(i)]
			var unit: GameUnit = am.get_game_unit_by_id(id)
			if not unit in now:
				main._log_rule_event(BattleLog.Category.GENERAL, "A unit of the saved deployment queue is not waiting to be set up (%s): it is skipped" % (id if unit == null else unit.get_name()), true)
			elif not unit in out:
				out.append(unit)
		return out + now.filter(func(u: GameUnit) -> bool: return not u in out)
	var first: Array = ordered.call(saved["main"], SoloController.main_stage_units(am, side).filter(waiting))
	var scouts: Array = ordered.call(saved["scouts"], sc.scouts_set_aside(side).filter(waiting))
	var all_units: Array = first + scouts
	var sections := {}
	var scout_ids := {}
	for i in all_units.size():
		sections[i] = int(saved["sections"].get(str((saved["all"] as Array).find(all_units[i].unit_id)), 2))
		if i >= first.size():
			scout_ids[i] = true
	sc._deploy_alt = {"queue": range(first.size()), "scout_queue": range(first.size(), all_units.size()), "scout_ids": scout_ids,
		"all_units": all_units, "section_of": sections, "seed": int(saved["seed"]),
		"main_total": int(saved["total"]) - ((saved["main"] as Array).size() - first.size()),
		"occupied": (saved["occupied"] as Array).map(func(o: Array) -> Dictionary: return {"pos": Vector2(o[0], o[1]), "radius": o[2]}),
		"placed": (saved["placed"] as Array).map(func(id: String) -> GameUnit: return am.get_game_unit_by_id(id)).filter(func(u: GameUnit) -> bool: return u != null)}
	var z: Array = saved["zone"]
	sc.deploy_set_zone(Rect2(z[0], z[1], z[2], z[3]), saved["shapes"])
	sc.deploy_set_gates(saved["gates"])


func _sound_queue(queue: Variant) -> bool:
	if not queue is Dictionary:
		return false
	if (queue as Dictionary).is_empty():
		return true
	for key: String in ["all", "main", "scouts", "occupied", "placed"]:
		if not queue.get(key) is Array:
			return false
	var size: int = (queue["all"] as Array).size()
	var in_range := func(i: Variant) -> bool: return i is float and i >= 0 and i < size
	return _numbers(queue.get("zone"), 4) and _shape(queue.get("shapes")) and queue.get("gates") is Dictionary \
		and (queue["gates"] as Dictionary).values().all(func(n: Variant) -> bool: return n is float) \
		and queue.get("sections") is Dictionary and queue.get("seed") is float \
		and queue.get("total") is float and (queue["main"] + queue["scouts"]).all(in_range) \
		and (queue["all"] + queue["placed"]).all(func(id: Variant) -> bool: return id is String) \
		and (queue["occupied"] as Array).all(func(o: Variant) -> bool: return _numbers(o, 3)) \
		and (queue["sections"] as Dictionary).values().all(func(n: Variant) -> bool: return n is float)


## The computer's units that stand on their own, on the table or their tray (no passenger, joined Hero or reserve).
func _computers_on_table(main: Node) -> Array:
	var am: OPRArmyManager = main.opr_army_manager
	return am.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return main.solo_ai_slots.has(int(u.unit_properties.get("player_id", 0))) and u.get_alive_count() > 0 \
			and not u.is_attached() and am.transport_of(u) == null and not SoloController.unit_in_reserve(u))
