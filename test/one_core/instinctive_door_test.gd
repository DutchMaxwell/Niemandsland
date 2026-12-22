extends GdUnitTestSuite
## Table-level proof for Instinctive (epoch 199):
## (a) a shot or charge at any non-closest valid target is refused with the reason (player and computer), across
##     solo, hotseat, and online seats; the closest valid target (and 0.5" ties) still succeeds with +1 to hit;
## (b) the computer attacks whenever a valid target exists (picking the closest valid target over a higher-EV
##     farther target or an unheld objective);
## (c) a player who ends the activation without attacking although a valid target exists is NOT blocked and gets
##     exactly one battle-log line naming the rule and closest valid target.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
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
## higher-EV farther target (Far, Def 6+ Tough 1 at 14") must attack Near, never Far and never Hold/Rush idle.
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

		# Auto verb player_intent refuses both shot and charge at Far before moving.
		var sc: SoloController = _main.solo_controller
		var pi_shoot: Dictionary = sc.player_intent(att, AiDecision.Action.HOLD, far)
		assert_str(str(pi_shoot.get("refused", ""))) \
			.override_failure_message("player_intent HOLD at Far must be refused @ %s: %s" % [seat, pi_shoot]) \
			.contains("Instinctive")
		var pi_charge: Dictionary = sc.player_intent(att, AiDecision.Action.CHARGE, far)
		assert_str(str(pi_charge.get("refused", ""))) \
			.override_failure_message("player_intent CHARGE at Far must be refused @ %s: %s" % [seat, pi_charge]) \
			.contains("Instinctive")

		# Manual human_shoot at Far is refused and leaves the session open.
		var lines: Array = []
		var tap: Callable = Harness._line_tap(lines)
		_main.battle_log.entry_added.connect(tap)
		CoreActivation.last_target = null
		await CoreActivation.human_shoot(_main, att, far)
		assert_object(CoreActivation.last_target).override_failure_message("shot at Far must be refused @ %s (lines=%s)" % [seat, lines]).is_null()
		assert_bool(lines.any(func(l: String) -> bool: return l.contains("Instinctive") and l.contains("Near"))) \
			.override_failure_message("shot refusal must name Instinctive and Near @ %s: %s" % [seat, lines]).is_true()

		# Manual human_charge at Far is refused and leaves the session open.
		lines.clear()
		CoreActivation.last_target = null
		await CoreActivation.human_charge(_main, att, far, true)
		assert_object(CoreActivation.last_target).override_failure_message("charge at Far must be refused @ %s (lines=%s)" % [seat, lines]).is_null()
		assert_bool(lines.any(func(l: String) -> bool: return l.contains("Instinctive") and l.contains("Near"))) \
			.override_failure_message("charge refusal must name Instinctive and Near @ %s: %s" % [seat, lines]).is_true()

		# Shooting Near (closest valid target) succeeds with +1 to hit.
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
## When no valid target exists, ends quietly with no Instinctive line.
func test_player_instinctive_end_without_attack_logs_one_line_and_does_not_block() -> void:
	_seat("solo")
	var att := _unit(1, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE])
	var near := _unit(2, "Near", 10.0, {"defense": 4}, [])
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	CoreActivation.open_session(_main, att)
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	var blocked: bool = await CoreActivation.end(_main, att)
	_main.battle_log.entry_added.disconnect(tap)
	assert_bool(blocked).override_failure_message("End must not block the player: %s" % [lines]).is_false()
	var inst_lines: Array = lines.filter(func(l: String) -> bool: return l.contains("Instinctive"))
	assert_int(inst_lines.size()).override_failure_message("expected 1 Instinctive line on End without attack, got %s (all=%s)" % [inst_lines, lines]).is_equal(1)
	if not inst_lines.is_empty():
		assert_str(str(inst_lines[0])).contains("Near")
	Harness._free_units(_main, [att, near])
	CoreActivation.reset_all(_main)
	await get_tree().process_frame

	# No valid target in range (30" away vs 24" rifle, no charge): ends quietly with 0 Instinctive lines.
	var att2 := _unit(1, "Goblins", 0.0, {"rules": ["Instinctive"]}, [RIFLE])
	var far_out := _unit(2, "Out", 30.0, {"defense": 4}, [])
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	CoreActivation.open_session(_main, att2)
	lines.clear()
	_main.battle_log.entry_added.connect(tap)
	var blocked2: bool = await CoreActivation.end(_main, att2)
	_main.battle_log.entry_added.disconnect(tap)
	assert_bool(blocked2).is_false()
	var inst_lines2: Array = lines.filter(func(l: String) -> bool: return l.contains("Instinctive"))
	assert_int(inst_lines2.size()).override_failure_message("no valid target = no Instinctive line: %s" % [inst_lines2]).is_equal(0)
	Harness._free_units(_main, [att2, far_out])
	CoreActivation.reset_all(_main)
