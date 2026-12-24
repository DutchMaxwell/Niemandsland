extends GdUnitTestSuite
## Table-level proof for Instinctive (epoch 199):
## (a) a shot or charge at any non-closest valid target is refused with the reason (player and computer), across
##     solo, hotseat, and online seats; the closest valid target still succeeds with +1 to hit;
## (b) the computer attacks whenever a valid target exists (picking the closest valid target over a higher-EV
##     farther target, without advancing toward the farther target to make it closest);
## (c) a player who ends the activation without attacking although a valid target exists is NOT blocked and gets
##     exactly one battle-log line naming the rule and closest valid target;
## (d) units without Instinctive never capture the table for an Instinctive check, and an Instinctive unit's
##     multi-enemy volley query takes one capture for the whole candidate pool.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const MovedVolley := preload("res://test/support/moved_volley.gd")
const DICE := "user://instinctive_door_dice"

const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5,
	"game_system": "gf", "faction_folder": "goblin_reclaimers", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 3, "rules": []}
const CCW := {"name": "CCW", "range_in": 0, "attacks": 2, "count": 3, "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Variant


class FakeNet extends "res://scripts/network_manager.gd":
	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return 1

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func slot_has_human_peer(slot: int) -> bool:
		return slot == 2

	func send_command(_type: String, _payload: Variant = {}, _target_peer: int = 0) -> bool:
		return true

	func broadcast_log_event(_category: int, _text: String, _ai: bool = false, _detail: String = "") -> void:
		pass


class InstProbeCore extends RefCounted:
	var real: Object
	var capture_calls := 0
	var inst_calls := 0
	var last_targets_len := 0
	func _init(r: Object) -> void: real = r
	func set_repo_root(p: String) -> void: real.set_repo_root(p)
	func set_seams(a: bool, b: bool) -> void: real.set_seams(a, b)
	func set_game_header(h: Dictionary) -> bool: return real.set_game_header(h)
	func set_terrain(t: Dictionary) -> bool: return real.set_terrain(t)
	func set_human_seats(seats: Array) -> void: real.set_human_seats(seats)
	func statics_builds() -> int: return real.statics_builds()
	func header_missing(k: PackedStringArray) -> PackedStringArray: return real.header_missing(k)
	func add_header_profiles(p: Dictionary) -> int: return real.add_header_profiles(p)
	func capture_plain(p: Dictionary) -> int:
		capture_calls += 1
		return real.capture_plain(p)
	func release(h: int) -> void: real.release(h)
	func reach_board_adopt(h: int) -> bool: return real.reach_board_adopt(h)
	func shoot_reach_board(s: String, t: String, r: float, b: bool, e: int) -> Dictionary:
		return real.shoot_reach_board(s, t, r, b, e)
	func charge_vs_board(u: String, t: String, band: float, e: int) -> Dictionary:
		return real.charge_vs_board(u, t, band, e)
	func activation_bands(h: int, unit: String, target: String, bounding_in: float, feat_adv: float, feat_rush: float, vr_in: float, epoch: int) -> Dictionary:
		return real.activation_bands(h, unit, target, bounding_in, feat_adv, feat_rush, vr_in, epoch)
	func fallback_shot_eligible(rows: Array) -> Array: return real.fallback_shot_eligible(rows)
	func instinctive_check(h: int, unit: String, kind: int, targets: PackedStringArray) -> Dictionary:
		inst_calls += 1
		last_targets_len = targets.size()
		return real.instinctive_check(h, unit, kind, targets)


func before_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	RosterSweep.arm(_main, ProjectSettings.globalize_path(DICE))
	SoloHarness.auto_saves(_main, true)


func after_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	RosterSweep.disarm(_main)
	if _main != null:
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.solo_ai_slots = {}
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _seat(seat: String) -> void:
	_main.network_manager = _real_net
	match seat:
		"solo":
			_main.solo_ai_slots = {2: true}
		"hotseat":
			_main.solo_ai_slots = {}
			_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		"online":
			var net: FakeNet = auto_free(FakeNet.new())
			net.army_manager = _main.opr_army_manager
			_main.network_manager = net
			_main.solo_ai_slots = {}
			_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC


func _unit(player: int, name: String, x_in: float, extra := {}, weapons: Array = [RIFLE]) -> GameUnit:
	var w0: Dictionary = weapons[0] if not weapons.is_empty() else {}
	var g := ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": name, "models": 3, "x_in": x_in}, true)
		.merged(extra, true), w0)
	if weapons.size() > 1 and g.source_data is OPRApiClient.OPRUnit:
		var list: Array[OPRApiClient.OPRWeapon] = []
		for wd in weapons:
			var w := OPRApiClient.OPRWeapon.new()
			w.name = str(wd["name"])
			w.range_value = int(wd["range_in"])
			w.attacks = int(wd["attacks"])
			w.count = int(wd["count"])
			w.special_rules.assign(wd["rules"])
			list.append(w)
		(g.source_data as OPRApiClient.OPRUnit).weapons.assign(list)
	return g


## (b) Computer: an Instinctive AI unit with a low-EV closer target (Near, Def 2+ Tough 3 at 10") and a
## higher-EV farther target (Far, Def 6+ Tough 1 at 14") must attack Near, never advancing toward Far.
func test_computer_instinctive_attacks_closest_valid_target() -> void:
	_seat("solo")
	var ai := _unit(2, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE, CCW])
	var near := _unit(1, "Near", 10.0, {"defense": 2, "tough": 3}, [])
	var far := _unit(1, "Far", 0.0, {"defense": 6, "tough": 1}, [])
	E2EBoot.place_unit_at(far, Vector3(0.0, 0.0, -14.0 * 0.0254))
	var sc: SoloController = _main.solo_controller
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	_main.seed_tray_rng(3)
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	var rep: Dictionary = sc.last_report
	var attacked: bool = int(rep.get("action", -1)) == AiDecision.Action.CHARGE or bool(rep.get("volley_fired", false)) or bool(rep.get("shoot", false))
	assert_bool(attacked).override_failure_message("Instinctive AI must attack when a valid target exists (report=%s, lines=%s)" % [rep, lines]).is_true()
	assert_object(rep.get("target")).override_failure_message("Instinctive AI must pick Near, not Far (report=%s, lines=%s)" % [rep, lines]).is_equal(near)
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("Near"))).override_failure_message("battle log should name Near: %s" % [lines]).is_true()
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("fires") and l.contains("Far"))).override_failure_message("AI must not fire at Far: %s" % [lines]).is_false()
	Harness._free_units(_main, [ai, near, far])


## (b2) A second weapon whose targeting overlay prefers the farther unit (Deadly likes Tough) must not split the
## volley there: the core refuses such a volley as a whole, and the computer would lose every shot.
func test_computer_instinctive_second_weapon_does_not_lose_the_volley() -> void:
	_seat("solo")
	var deadly := {"name": "Lance", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Deadly(3)"]}
	var ai := _unit(2, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE, deadly, CCW])
	var near := _unit(1, "Near", 18.0, {}, [])   # beyond the charge, in range of both weapons
	var far := _unit(1, "Far", 0.0, {"tough": 3}, [])
	E2EBoot.place_unit_at(far, Vector3(0.0, 0.0, -21.0 * 0.0254))
	var sc: SoloController = _main.solo_controller
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	_main.seed_tray_rng(3)
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("no volley") or l.contains("refused"))) \
		.override_failure_message("the volley was lost: %s" % [lines]).is_false()
	for weapon: String in ["Rifle", "Lance"]:
		assert_bool(lines.any(func(l: String) -> bool: return l.contains("fires " + weapon + " at Near"))) \
			.override_failure_message("%s did not fire at Near: %s" % [weapon, lines]).is_true()
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("fires") and l.contains("Far"))) \
		.override_failure_message("Far was shot: %s" % [lines]).is_false()
	Harness._free_units(_main, [ai, near, far])


## (b3) "Closest" is fixed where the computer's move STARTED: after an advance that leaves the other unit nearer, the
## question to the core still answers for the board before the move.
func test_computer_instinctive_judges_from_the_start_of_its_move() -> void:
	_seat("solo")
	var ai := _unit(2, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE])
	var near := _unit(1, "Near", 10.0, {}, [])
	var far := _unit(1, "Far", 0.0, {}, [])
	E2EBoot.place_unit_at(far, Vector3(0.0, 0.0, -12.0 * 0.0254))
	var sc: SoloController = _main.solo_controller
	var from: Array = ai.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	E2EBoot.place_unit_at(ai, Vector3(0.0, 0.0, -6.0 * 0.0254))   # advanced towards Far, which is now the nearer one
	sc.last_move_paths = []
	for i in from.size():
		var m: ModelInstance = ai.get_alive_models()[i]
		sc.last_move_paths.append({"model": m, "path": [from[i], m.node.global_position], "end": m.node.global_position})
	var refused: Dictionary = CoreActivation.instinctive_check(sc, ai, AiDecision.Action.HOLD,
		PackedStringArray([near.unit_id, far.unit_id])).get("refused", {})
	assert_array(refused.keys()).override_failure_message("judged after the move: %s" % [refused]).contains_exactly([far.unit_id])
	sc.last_move_paths = []
	Harness._free_units(_main, [ai, near, far])


## (b4) Sight is part of "closest" too: it is the sight from where the move STARTED. Near is hidden only after the move;
## the computer must not then take Far, which the core (judging from the start) refuses with the whole volley.
func test_computer_instinctive_judges_sight_from_the_start_of_its_move() -> void:
	_seat("solo")
	var ai := _unit(2, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE])
	var near := _unit(1, "Near", 18.0, {"models": 1}, [])
	var far := _unit(1, "Far", 0.0, {"models": 1}, [])
	E2EBoot.place_unit_at(far, Vector3(0.0, 0.0, -21.0 * 0.0254))
	var sc: SoloController = _main.solo_controller
	var o: Node3D = _main.terrain_overlay
	var sees := func(at: GameUnit) -> bool: return bool(sc.unit_los_checker.call(ai, at))
	var painted := {}
	var from: Array = ai.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var move := func() -> void:
		assert_bool(sees.call(near)).override_failure_message("premise: Near is in sight at the start").is_true()
		sc.last_move_paths = []
		for i in from.size():
			var m: ModelInstance = ai.get_alive_models()[i]
			m.node.global_position += Vector3(0.0, 0.0, -6.0 * 0.0254)   # the Advance, to the inch
			sc.last_move_paths.append({"model": m, "path": [from[i], m.node.global_position], "end": m.node.global_position})
		var cell: Vector2i = o.world_to_cell(Vector3(13.5 * 0.0254, 0.0, -1.5 * 0.0254))
		painted[cell] = o.grid_cells.get(cell)
		o.grid_cells[cell] = o.TerrainType.CONTAINER
		assert_bool(sees.call(near)).override_failure_message("premise: Near is hidden after the move").is_false()
		assert_bool(sees.call(far)).override_failure_message("premise: Far is in sight after the move").is_true()
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await MovedVolley.shoot(_main,
		{"unit": ai, "target": near, "action": AiDecision.Action.ADVANCE, "shoot": true, "can_shoot": true}, move)
	_main.battle_log.entry_added.disconnect(tap)
	for cell in painted:
		if painted[cell] == null:
			o.grid_cells.erase(cell)
		else:
			o.grid_cells[cell] = painted[cell]
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("cannot resolve") or l.contains("refused"))) \
		.override_failure_message("the core was asked for a shot it refuses: %s" % [lines]).is_false()
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("at Far"))) \
		.override_failure_message("Far was shot: %s" % [lines]).is_false()
	sc.last_move_paths = []
	Harness._free_units(_main, [ai, near, far])


## The move of the two rest cases: every model of `ai` by `by` (table metres), Near then hidden by a container at `wall`.
func _move_and_hide(ai: GameUnit, near: GameUnit, by: Vector3, wall: Vector3, painted: Dictionary) -> void:
	var sc: SoloController = _main.solo_controller
	var o: Node3D = _main.terrain_overlay
	assert_bool(bool(sc.unit_los_checker.call(ai, near))).override_failure_message("premise: Near in sight at the start").is_true()
	sc.last_move_paths = []
	for m: ModelInstance in ai.get_alive_models():
		var from: Vector3 = m.node.global_position
		m.node.global_position += by
		sc.last_move_paths.append({"model": m, "path": [from, m.node.global_position], "end": m.node.global_position})
	var cell: Vector2i = o.world_to_cell(wall)
	painted[cell] = o.grid_cells.get(cell)
	o.grid_cells[cell] = o.TerrainType.CONTAINER
	assert_bool(bool(sc.unit_los_checker.call(ai, near))).override_failure_message("premise: Near hidden after the move").is_false()


func _volley_lines(ai: GameUnit, near: GameUnit, extra: Dictionary, move: Callable, painted: Dictionary) -> Array:
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await MovedVolley.shoot(_main,
		{"unit": ai, "target": near, "action": AiDecision.Action.ADVANCE, "shoot": true, "can_shoot": true}.merged(extra), move)
	_main.battle_log.entry_added.disconnect(tap)
	var o: Node3D = _main.terrain_overlay
	for cell in painted:
		if painted[cell] == null:
			o.grid_cells.erase(cell)
		else:
			o.grid_cells[cell] = painted[cell]
	_main.solo_controller.last_move_paths = []
	return lines


## (b5) The table paid the activation's start, so the core rebuilds its board before the volley: "closest" is still what
## it was before the move. Near is hidden afterwards, so there is no legal shot - Far must not be fired at.
func test_computer_instinctive_keeps_the_start_sight_when_the_board_is_rebuilt() -> void:
	_seat("solo")
	var ai := _unit(2, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE])
	var near := _unit(1, "Near", 18.0, {"models": 1}, [])
	var far := _unit(1, "Far", 0.0, {"models": 1}, [])
	E2EBoot.place_unit_at(far, Vector3(0.0, 0.0, -21.0 * 0.0254))
	var painted := {}
	var by := Vector3(0.0, 0.0, -6.0 * 0.0254)
	var spots := func() -> Array: return ai.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var arrived: Array = spots.call().map(func(at: Vector3) -> Vector3: return at + by)
	var move := _move_and_hide.bind(ai, near, by, Vector3(13.5 * 0.0254, 0.0, -1.5 * 0.0254), painted)
	var lines := await _volley_lines(ai, near, {"table_paid": true}, move, painted)
	var stand: Array = spots.call()
	for i in arrived.size():
		assert_vector(stand[i]).override_failure_message("the read left a model off its spot: %s" % [stand]) \
			.is_equal_approx(arrived[i], Vector3.ONE * 0.001)
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("at Far"))) \
		.override_failure_message("Far is not the closest target of the start board: %s" % [lines]).is_false()
	Harness._free_units(_main, [ai, near, far])


## (a) Player across solo, hotseat, and online: shooting or charging a non-closest valid target (Far) is refused
## with an Instinctive reason naming Near; shooting Near succeeds with +1 to hit.
func test_player_instinctive_refuses_non_closest_shot_and_charge_across_seats() -> void:
	for seat in ["solo", "hotseat", "online"]:
		_seat(str(seat))
		var att := _unit(1, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE, CCW])
		var near := _unit(2, "Near", 8.0, {"defense": 4}, [])
		var far := _unit(2, "Far", 0.0, {"defense": 6}, [])
		E2EBoot.place_unit_at(far, Vector3(0.0, 0.0, -11.0 * 0.0254))
		_main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
		CoreActivation.open_session(_main, att)

		var sc: SoloController = _main.solo_controller
		var pi_shoot: Dictionary = sc.player_intent(att, AiDecision.Action.HOLD, far)
		assert_str(str(pi_shoot.get("refused", ""))) \
			.override_failure_message("player_intent HOLD at Far must be refused @ %s: %s" % [seat, pi_shoot]) \
			.contains("Instinctive")
		var pi_charge: Dictionary = sc.player_intent(att, AiDecision.Action.CHARGE, far)
		assert_str(str(pi_charge.get("refused", ""))) \
			.override_failure_message("player_intent CHARGE at Far must be refused @ %s: %s" % [seat, pi_charge]) \
			.contains("Instinctive")

		var lines: Array = []
		var tap: Callable = Harness._line_tap(lines)
		_main.battle_log.entry_added.connect(tap)
		CoreActivation.last_target = null
		await CoreActivation.human_shoot(_main, att, far)
		assert_object(CoreActivation.last_target).override_failure_message("shot at Far must be refused @ %s (lines=%s)" % [seat, lines]).is_null()
		assert_bool(lines.any(func(l: String) -> bool: return l.contains("Instinctive") and l.contains("Near"))) \
			.override_failure_message("shot refusal must name Instinctive and Near @ %s: %s" % [seat, lines]).is_true()

		lines.clear()
		CoreActivation.last_target = null
		await CoreActivation.human_charge(_main, att, far, true)
		assert_object(CoreActivation.last_target).override_failure_message("charge at Far must be refused @ %s (lines=%s)" % [seat, lines]).is_null()
		assert_bool(lines.any(func(l: String) -> bool: return l.contains("Instinctive") and l.contains("Near"))) \
			.override_failure_message("charge refusal must name Instinctive and Near @ %s: %s" % [seat, lines]).is_true()

		lines.clear()
		_main.seed_tray_rng(5)
		await CoreActivation.human_shoot(_main, att, near)
		_main.battle_log.entry_added.disconnect(tap)
		assert_object(CoreActivation.last_target).override_failure_message("shot at Near must succeed @ %s (lines=%s)" % [seat, lines]).is_equal(near)
		assert_bool(lines.any(func(l: String) -> bool: return l.contains("Instinctive +1"))) \
			.override_failure_message("shot at Near must log Instinctive +1 @ %s: %s" % [seat, lines]).is_true()

		Harness._free_units(_main, [att, near, far])
		CoreActivation.reset_all(_main)
		await get_tree().process_frame


## (c) Player ending an activation without attacking when a valid target exists: never blocked, logs one line.
## Covers both the core step path (OFF/default declaration) and the early-return table branch (picked CHARGE,
## declared_mode == 3). When no valid target exists, ends quietly with no Instinctive line.
func test_player_instinctive_end_without_attack_logs_one_line_and_does_not_block() -> void:
	_seat("solo")
	for cap in [ObjectManager.MovementCap.OFF, ObjectManager.MovementCap.CHARGE]:
		var att := _unit(1, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE])
		var near := _unit(2, "Near", 10.0, {"defense": 4}, [])
		_main.object_manager.set_movement_cap(cap)
		if cap == ObjectManager.MovementCap.CHARGE:
			_main.set("_movement_cap_picked_for", att.unit_id)
		CoreActivation.open_session(_main, att)
		if cap == ObjectManager.MovementCap.CHARGE:
			assert_int(CoreActivation.declared_mode(_main)) \
				.override_failure_message("CHARGE End case must reach declared_mode == 3").is_equal(3)
		var lines: Array = []
		var tap: Callable = Harness._line_tap(lines)
		_main.battle_log.entry_added.connect(tap)
		var blocked: bool = await CoreActivation.end(_main, att)
		_main.battle_log.entry_added.disconnect(tap)
		assert_bool(blocked).override_failure_message("End must not block the player (cap=%d): %s" % [cap, lines]).is_false()
		var inst_lines: Array = lines.filter(func(l: String) -> bool: return l.contains("Instinctive"))
		assert_int(inst_lines.size()).override_failure_message("expected 1 Instinctive line on End without attack (cap=%d), got %s" % [cap, inst_lines]).is_equal(1)
		if not inst_lines.is_empty():
			assert_str(str(inst_lines[0])).contains("Near")
		Harness._free_units(_main, [att, near])
		CoreActivation.reset_all(_main)
		await get_tree().process_frame

	var att2 := _unit(1, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE])
	var far_out := _unit(2, "Out", 30.0, {"defense": 4}, [])
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	CoreActivation.open_session(_main, att2)
	var lines2: Array = []
	var tap2: Callable = Harness._line_tap(lines2)
	_main.battle_log.entry_added.connect(tap2)
	var blocked2: bool = await CoreActivation.end(_main, att2)
	_main.battle_log.entry_added.disconnect(tap2)
	assert_bool(blocked2).is_false()
	var inst_lines2: Array = lines2.filter(func(l: String) -> bool: return l.contains("Instinctive"))
	assert_int(inst_lines2.size()).override_failure_message("no valid target = no Instinctive line: %s" % [inst_lines2]).is_equal(0)
	Harness._free_units(_main, [att2, far_out])
	CoreActivation.reset_all(_main)


## (d) Cost guard (Point 3): non-Instinctive units make ZERO instinctive_check calls/captures;
## an Instinctive unit's multi-enemy best_shoot_target_now takes ONE capture for all enemies.
func test_instinctive_cost_guard_zero_for_plain_and_one_capture_for_pool() -> void:
	_seat("solo")
	var plain := _unit(2, "Plain", -10.0, {"rules": []}, [RIFLE])
	var inst := _unit(2, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE])
	var e1 := _unit(1, "E1", 8.0, {"defense": 2}, [])
	var e2 := _unit(1, "E2", 0.0, {"defense": 6}, [])
	var e3 := _unit(1, "E3", 11.0, {"defense": 6}, [])
	E2EBoot.place_unit_at(e2, Vector3(0.0, 0.0, -12.0 * 0.0254))
	E2EBoot.place_unit_at(e3, Vector3(11.0 * 0.0254, 0.0, -11.0 * 0.0254))
	var sc: SoloController = _main.solo_controller
	var real_core: Object = sc._core_node_ready()
	var probe := InstProbeCore.new(real_core)
	sc._core_node = probe

	# Non-Instinctive unit: zero instinctive_check calls across best_shoot_target_now and player_intent.
	sc.best_shoot_target_now(plain)
	sc.player_intent(plain, AiDecision.Action.HOLD, e3)
	assert_int(probe.inst_calls).override_failure_message("non-Instinctive unit must never call instinctive_check").is_equal(0)

	# Instinctive unit against 3 enemies: ONE instinctive_check call with all 3 targets, picking E1 (closest).
	probe.inst_calls = 0
	probe.last_targets_len = 0
	var pick := sc.best_shoot_target_now(inst)
	assert_object(pick).override_failure_message(
		"Instinctive best_shoot_target_now must pick E1 (pick=%s has_inst=%s reach=%d cap=%d inst=%d)"
		% [pick, CoreActivation.has_instinctive(inst), CoreActivation.joined_reach_in(sc, inst), probe.capture_calls, probe.inst_calls]
	).is_equal(e1)
	assert_int(probe.inst_calls).override_failure_message("3-enemy pool must take 1 instinctive_check, not 3").is_equal(1)
	assert_int(probe.last_targets_len).is_equal(3)

	sc._core_node = real_core
	Harness._free_units(_main, [plain, inst, e1, e2, e3])


## (e) Real player drag past the middle: pre-move Near (8") stays the fixed target after dragging 6" toward Far (11").
## Near shoots with Instinctive +1, Far is refused (both player_intent and human_shoot), best_shoot_target_now picks Near.
func test_player_instinctive_drag_past_middle_keeps_pre_move_near_and_refuses_far() -> void:
	_seat("solo")
	var att := _unit(1, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE])
	var near := _unit(2, "Near", 8.0, {"defense": 4}, [])
	var far := _unit(2, "Far", -11.0, {"defense": 6}, [])
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	CoreActivation.open_session(_main, att)

	# Drag every model 6" toward Far (-X): Far is now 5" away and Near is 14" away, but Near was closest pre-move.
	for m in att.get_alive_models():
		(m as ModelInstance).node.global_position.x -= 6.0 * 0.0254
	var placed := CoreActivation.place(_main, att, ObjectManager.MovementCap.ADVANCE, {})
	assert_bool(bool(placed.get("ok", false))).override_failure_message("advance drag must be legal: %s" % [placed]).is_true()

	var sc: SoloController = _main.solo_controller
	var pi_near: Dictionary = sc.player_intent(att, AiDecision.Action.HOLD, near)
	assert_str(str(pi_near.get("refused", ""))).override_failure_message("player_intent at pre-move Near must not be refused: %s" % [pi_near]).is_empty()
	var pi_far: Dictionary = sc.player_intent(att, AiDecision.Action.HOLD, far)
	assert_str(str(pi_far.get("refused", ""))).override_failure_message("player_intent at Far must be refused naming Near: %s" % [pi_far]).contains("Near")
	assert_object(sc.best_shoot_target_now(att, false)).override_failure_message("post-drag best_shoot_target_now must pick pre-move Near").is_equal(near)

	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	CoreActivation.last_target = null
	await CoreActivation.human_shoot(_main, att, far)
	assert_object(CoreActivation.last_target).override_failure_message("human_shoot at Far after drag must be refused: %s" % [lines]).is_null()
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("Instinctive") and l.contains("Near"))) \
		.override_failure_message("refusal must name Near: %s" % [lines]).is_true()

	lines.clear()
	_main.seed_tray_rng(5)
	await CoreActivation.human_shoot(_main, att, near)
	_main.battle_log.entry_added.disconnect(tap)
	assert_object(CoreActivation.last_target).override_failure_message("human_shoot at Near after drag must succeed: %s" % [lines]).is_equal(near)
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("Instinctive +1"))) \
		.override_failure_message("human_shoot at Near after drag must log Instinctive +1: %s" % [lines]).is_true()

	Harness._free_units(_main, [att, near, far])
	CoreActivation.reset_all(_main)
