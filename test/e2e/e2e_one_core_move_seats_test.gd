extends GdUnitTestSuite
## E2E - one-core-move B1: every automatic move lands where the core's move door says, at every seat type.
##
## The controller's core is a WRAPPER around the real core (`Door`): it forwards every call and moves the door's answer
## (`NmlCore.unit_move`) one inch along +x. On a door branch the table lands that answer, so each unit ends one inch
## beside where the GDScript executor would have put it; on main the table executor lands its own move and every case
## is red. What the real door answers is core_unit_move_door_test.gd's subject (the core's own executor, to 1e-9).
## Seats: a solo AI Advance, an AI charge, a both-AI (arena) move, the AI seat of an online room (the frame the other machine
## applies lands it identically there), and a hotseat table set to automatic consolidating a human unit after a melee win.
## A refusing door holds the unit and writes one battle-log line; the table's executor never moves it.
##
## Real: scenes/main.tscn, its overlay, SoloController, CoreActivation, NetworkManager's receiver. Constructed: units.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const IN := 0.0254
const SHIFT := Vector3(IN, 0, 0)


## The real core with the move door's answer moved by SHIFT (or refused). Every other call is forwarded.
class Door extends RefCounted:
	var real: Object = ClassDB.instantiate("NmlCore")
	var refuse := false
	var detour := Vector3.ZERO
	var asked := 0
	var last_unshifted: Dictionary = {}
	func set_repo_root(p: String) -> void: real.set_repo_root(p)
	func set_seams(a: bool, b: bool) -> void: real.set_seams(a, b)
	func set_game_header(h: Dictionary) -> bool: return real.set_game_header(h)
	func set_terrain(t: Dictionary) -> bool: return real.set_terrain(t)
	func set_human_seats(seats: Array) -> void: real.set_human_seats(seats)
	func statics_builds() -> int: return real.statics_builds()
	func header_missing(k: PackedStringArray) -> PackedStringArray: return real.header_missing(k)
	func add_header_profiles(p: Dictionary) -> int: return real.add_header_profiles(p)
	func capture_plain(p: Dictionary) -> int: return real.capture_plain(p)
	func release(h: int) -> void: real.release(h)
	func activation_bands(h: int, unit: String, target: String, bounding_in: float, feat_adv: float, feat_rush: float, vr_in: float,
			epoch: int) -> Dictionary:
		return real.activation_bands(h, unit, target, bounding_in, feat_adv, feat_rush, vr_in, epoch)
	func roll_start_inches(h: int, unit: String, state: int, epoch: int) -> Dictionary:
		return real.roll_start_inches(h, unit, state, epoch)
	func reach_board_adopt(h: int) -> bool: return real.reach_board_adopt(h)
	func shoot_reach_board(s: String, t: String, r: float, b: bool, e: int) -> Dictionary:
		return real.shoot_reach_board(s, t, r, b, e)
	func charge_vs_board(u: String, t: String, band: float, e: int) -> Dictionary:
		return real.charge_vs_board(u, t, band, e)
	func last_error() -> String: return real.last_error()
	func plan_unit_step(c: Dictionary, fast: bool, guard: int) -> Dictionary: return real.plan_unit_step(c, fast, guard)
	func move_difficult(h: int, unit: String, drop: Dictionary) -> Dictionary:
		return real.move_difficult(h, unit, drop)
	func unit_move(h: int, unit: String, kind: int, dest: Vector3, target: String, band: float, fast: bool, guard: int,
			epoch: int, player := false) -> Dictionary:
		asked += 1
		if refuse:
			return {"ok": false, "reason": "the landing breaks a rule", "illegal": [{"kind": "overlap", "unit": unit}]}
		var r: Dictionary = real.unit_move(h, unit, kind, dest, target, band, fast, guard, epoch, player)
		if detour != Vector3.ZERO:
			if band > 6.0:
				# The final route takes the last model through a forest off the straight line.
				var path: PackedVector3Array = r.trails[-1]
				r.trails[-1] = PackedVector3Array([path[0], detour, path[-1]])
			return r
		last_unshifted = (r.get("units", {}) as Dictionary).duplicate(true)
		for key in r.get("units", {}):
			r["units"][key] = (r["units"][key] as Array).map(func(p: Vector3) -> Vector3: return p + SHIFT)
		return r


## NetworkManager with the transport recorded (e2e_mp_ai_door_latch_wire_test.gd's WireNet).
class WireNet extends "res://scripts/network_manager.gd":
	var wire: Array = []
	func is_multiplayer_active() -> bool:
		return true
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "to": target_peer})
		return true


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _door: Door


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_door = null
	_main = null
	_runner = null


## The controller of `ai_slots` (empty = hotseat) with the wrapped core.
func _controller(ai_slots: Array[int]) -> SoloController:
	var sc: SoloController = SoloHarness.start(_main, ai_slots) if not ai_slots.is_empty() else SoloHarness.controller(_main)
	_door = Door.new()
	sc._core_node = _door
	return sc


## `n` models of player `pid` in a row from (x, z) inches, under the ObjectManager with a network id (the receiver's lookup).
func _unit(pid: int, unit_name: String, x_in: float, z_in: float, n := 3) -> GameUnit:
	var pos: Array = []
	for i in n:
		pos.append(Vector3((x_in + 1.5 * i) * IN, 0, z_in * IN))
	var u := E2EBoot.make_unit(_main.object_manager, pid, unit_name, pos)
	for i in n:
		u.models[i].node.set_meta("network_id", 9000 + pid * 100 + i)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _at(u: GameUnit) -> Array:
	return u.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)


## Every model one inch (+x) beside the real core's unshifted answer: the wrapped door's answer, landed.
func _assert_door_landing(u: GameUnit, seat: String) -> void:
	assert_int(_door.asked).override_failure_message("%s: the move door was never asked" % seat).is_greater(0)
	var base: Array = _door.last_unshifted.get(u.unit_id, [])
	var now := _at(u)
	assert_int(base.size()).override_failure_message("%s: no door landing recorded" % seat).is_equal(now.size())
	for i in now.size():
		var off: float = ((now[i] as Vector3) - (base[i] as Vector3) - SHIFT).length() / IN
		assert_float(off).override_failure_message("%s: model %d is %.3f in from the door's landing (base %s, now %s)" % [
			seat, i, off, str(base[i]), str(now[i])]).is_less(0.001)


## The real door's answer for `u` on the board as it stands, moved by SHIFT (what the wrapper hands the table); [] without a door.
func _door_landing(u: GameUnit, kind: int, target: GameUnit, band: float) -> Array:
	if not _door.real.has_method("unit_move"):
		return []
	var h := CoreActivation.capture(_main)
	var r: Dictionary = _door.real.unit_move(h, u.unit_id, kind, Vector3.ZERO, target.unit_id, band,
		SoloController.fast_planner, SoloController.fast_planner_guard, AiActRecorder.rules_epoch, false)
	_door.real.release(h)
	return (r.get("units", {}).get(u.unit_id, []) as Array).map(func(p: Vector3) -> Vector3: return p + SHIFT)


## The charge door is off by default, so an AI charge's move is the table's `_charge_move`, which asks the move door with the
## charge kind: the charger lands on the core's charge (`charge_move` + the snap). RED on main: the table's own charge move.
func test_an_ai_charge_lands_the_doors_charge(timeout := 120000) -> void:
	var sc := _controller([2])
	var ai := _unit(2, "Raiders", 0.0, 8.0)
	var foe := _unit(1, "Guards", 0.0, 1.0)
	var want := _door_landing(ai, CoreActivation.CAP_CHARGE, foe, 12.0)
	assert_int(want.size()).override_failure_message("the core has no move door").is_equal(3)
	sc._charge_move(ai, foe, 12.0)
	assert_int(_door.asked).override_failure_message("AI charge: the move door was never asked").is_greater(0)
	var now := _at(ai)
	for i in mini(now.size(), want.size()):
		var off: float = ((now[i] as Vector3) - (want[i] as Vector3)).length() / IN
		assert_float(off).override_failure_message("AI charge: model %d is %.3f in from the door's charge" % [i, off]).is_less(0.001)


func test_a_solo_ai_advance_lands_the_doors_answer(timeout := 120000) -> void:
	var sc := _controller([2])
	var ai := _unit(2, "Raiders", -10.0, 8.0)
	_unit(1, "Guards", -10.0, -12.0)
	var goal := Vector3(-8.5 * IN, 0, 0)
	sc._move_toward(ai, goal, 6.0, false)
	_assert_door_landing(ai, "solo AI Advance")
	var rec: Dictionary = sc.decision_log.back()
	assert_str(str((rec.get("data", {}) as Dictionary).get("door", ""))).is_equal("core")


func test_a_both_ai_arena_move_lands_the_doors_answer(timeout := 120000) -> void:
	var sc := _controller([1, 2])
	var p1 := _unit(1, "Vanguard", 10.0, -8.0)
	_unit(2, "Raiders", 10.0, 12.0)
	sc.ai_slot = 1   # the arena hands the controller to the side whose unit activates
	sc.human_slot = 2
	var goal := Vector3(11.5 * IN, 0, 2.0 * IN)
	sc._move_toward(p1, goal, 12.0, false)
	_assert_door_landing(p1, "both-AI arena Rush")


## GF / AoF 3.6.1 p.2, Difficult Terrain. A clean endpoint does not excuse a crossing by one model.
func test_ai_rush_replans_the_whole_unit_before_landing_a_difficult_trail(rules: Array, budget: float,
		test_parameters := [[[], 6.0], [["Strider"], 12.0], [["Flying"], 12.0]]) -> void:
	var sc := _controller([2])
	var unit := _unit(2, "Archers", -3.0, 0.0)
	unit.unit_properties["special_rules"] = rules
	_unit(1, "Guards", 0.0, 20.0)
	var overlay = _main.terrain_overlay
	overlay.grid_cells.clear()
	_door.detour = Vector3(4.0, 0, 4.0) * IN
	overlay.grid_cells[overlay.world_to_cell(_door.detour)] = overlay.TerrainType.FOREST
	var goal := Vector3(-1.5, 0, 8.0) * IN
	sc.execute_intent({"unit": unit, "action": AiDecision.Action.RUSH, "goal": goal, "band_in": 12.0}, {"rule_notes": []})
	assert_int(_door.asked).is_equal(2 if rules.is_empty() else 1)
	assert_float(sc.last_move_budget_in).is_equal(budget)
	for pos: Vector3 in _at(unit):
		assert_float(pos.z / IN).is_equal_approx(minf(8.0, budget), 0.01)
	var moves := sc.decision_log.filter(func(entry: Dictionary) -> bool: return entry.kind == "move")
	assert_int(moves.size()).is_equal(1)
	assert_str(moves[0].why).is_equal("difficult cap" if rules.is_empty() else "core move door")


func test_the_ai_seat_of_an_online_room_lands_the_same_on_both_machines(timeout := 120000) -> void:
	var sc := _controller([2])
	var real_net: Node = _main.network_manager
	var net: WireNet = auto_free(WireNet.new())
	sc.network_manager = net
	var ai := _unit(2, "Raiders", -20.0, 8.0)
	_unit(1, "Guards", -20.0, -12.0)
	var goal := Vector3(-18.5 * IN, 0, 0)
	var start := _at(ai)
	net.wire.clear()
	sc._move_toward(ai, goal, 6.0, false)
	_assert_door_landing(ai, "online AI seat (host)")
	var here := _at(ai)
	var batch: Array = []
	for w in net.wire:
		var p: Dictionary = (w as Dictionary)["p"]
		if str(p.get("m", "")) == "move_objects_batch_networked":
			batch = (p["a"] as Array)[0]
	assert_int(batch.size()).override_failure_message("the move was not sent to the other machine").is_equal(4 * here.size())
	# The other machine: the unit where it stood, the frame through the real receiver -> the same spots.
	sc._apply_model_positions(ai.get_alive_models(), start)
	real_net.move_objects_batch_networked(batch)
	var there := _at(ai)
	for i in here.size():
		assert_float(((there[i] as Vector3) - (here[i] as Vector3)).length()).is_less(1e-6)


func test_a_hotseat_auto_table_consolidates_a_human_unit_through_the_door(timeout := 120000) -> void:
	_main.solo_ai_slots = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var sc := _controller([])
	var human := _unit(1, "Wardens", 20.0, -6.0)
	var foe := _unit(2, "Raiders", 20.0, 6.0)
	sc._move_toward(human, sc.unit_centre(foe), 3.0, false)   # the winner's 3" consolidation, as a move of a human unit
	_assert_door_landing(human, "hotseat auto consolidation")


func test_a_refusing_door_holds_the_unit_with_one_line(timeout := 120000) -> void:
	var sc := _controller([2])
	var ai := _unit(2, "Raiders", 0.0, 8.0)
	_unit(1, "Guards", 0.0, -12.0)
	_door.refuse = true
	var start := _at(ai)
	var n0: int = _main.battle_log.entries().size()
	sc._move_toward(ai, Vector3(1.5 * IN, 0, 0), 6.0, false)
	assert_int(_door.asked).override_failure_message("the move door was never asked").is_equal(1)
	var now := _at(ai)
	for i in now.size():
		assert_float(((now[i] as Vector3) - (start[i] as Vector3)).length()).override_failure_message(
			"model %d moved although the core refused" % i).is_less(1e-6)
	var lines: Array = _main.battle_log.entries().slice(n0).filter(func(e: Dictionary) -> bool:
		return str(e["text"]).contains("holds: the rules core refused the move"))
	assert_int(lines.size()).is_equal(1)
	assert_str(str(lines[0]["text"])).contains("illegal overlap")
	assert_dict(sc.get("core_move_holds")).is_equal({"illegal overlap": 1})
	assert_array(sc.last_move_paths).is_empty()
