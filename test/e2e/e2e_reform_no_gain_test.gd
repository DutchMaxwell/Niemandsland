extends GdUnitTestSuite
## Reforming counts as movement against the computer and on shared Automatic tables.
## Online, both players see a gain in the log. Local Manual play stays free.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A P1 unit spread along X (one trailing model) + a P2 foe ahead at +X, selection armed.
func _spread_unit_vs_foe() -> Array:
	var u := E2EBoot.make_unit(_main, 1, "Reformers",
		[Vector3.ZERO, Vector3(0.05, 0, 0), Vector3(0.30, 0, 0)])
	for m in u.models:
		(m as ModelInstance).node.set_meta("model_instance", m)
	var foe := E2EBoot.make_unit(_main, 2, "Foe", [Vector3(0.60, 0, 0)])
	for x in [u, foe]:
		_main.opr_army_manager.game_units[x.unit_id] = x
	for m in u.models:
		_main.object_manager._selected_objects.append((m as ModelInstance).node)
	return [u, foe]


func _gap_to_foe(node: Node3D, foe: GameUnit) -> float:
	return node.global_position.distance_to((foe.models[0] as ModelInstance).node.global_position)


func test_solo_reform_never_gains_ground(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var uf := _spread_unit_vs_foe()
	var rear := ((uf[0] as GameUnit).models[0] as ModelInstance).node as Node3D
	var gap_before := _gap_to_foe(rear, uf[1])
	assert_bool(await E2EBoot.start_activation(_main, uf[0])).is_true()   # the explicit activation a player opens first (the formation tools are gated)
	_main.object_manager.arrange_selected_in_rows(1)
	assert_float(_gap_to_foe(rear, uf[1])) \
		.override_failure_message("#192 — the reform pulled the rear model %.3f m closer to the enemy: free inches" % (gap_before - _gap_to_foe(rear, uf[1]))) \
		.is_greater_equal(gap_before - 0.002)
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	assert_str(text).contains("no free inches")


func test_sandbox_reform_stays_free(timeout := 120000) -> void:
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var uf := _spread_unit_vs_foe()
	var rear := ((uf[0] as GameUnit).models[0] as ModelInstance).node as Node3D
	var gap_before := _gap_to_foe(rear, uf[1])
	_main.object_manager.arrange_selected_in_rows(1)
	# The centred single row legitimately pulls the trailing anchor forward — sandbox is free.
	assert_float(_gap_to_foe(rear, uf[1])).is_less(gap_before)


## Use the same shortcuts in both modes. Positions and gaps are in metres.
func test_automatic_reform(arrow: bool, online: bool, test_parameters := [
		[false, false], [true, false], [false, true], [true, true]]) -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.turn_to(_main, 1)
	var uf := _spread_unit_vs_foe()
	var rear := ((uf[0] as GameUnit).models[0] as ModelInstance).node as Node3D
	var gap_before := _gap_to_foe(rear, uf[1])
	assert_bool(await E2EBoot.start_activation(_main, uf[0])).is_true()
	var real_net: Node = _main.network_manager
	var net := SkirmishTable.WireNet.new()
	if online:
		net.is_host = true
		net.army_manager = _main.opr_army_manager
		_main.network_manager = net
		_main.object_manager._network_manager = net
	var applied := []
	_main.object_manager.arrangement_applied.connect(func(shape: String) -> void: applied.append(shape))
	var key := InputEventKey.new()
	key.keycode = KEY_A if arrow else KEY_1
	key.physical_keycode = key.keycode
	key.pressed = true
	key.shift_pressed = arrow
	_main.get_viewport().push_input(key)
	await _runner.simulate_frames(2)
	_main.object_manager._network_manager = real_net
	_main.network_manager = real_net
	var wire := net.wire
	net.free()
	assert_array(applied).contains_exactly(["arrow" if arrow else "rows"])
	var entries: Array = _main.battle_log.entries()
	if online:
		assert_float(_gap_to_foe(rear, uf[1])).is_less(gap_before - 0.0127)   # Over half an inch in metres triggers the warning.
		assert_bool(wire.any(func(f: Dictionary) -> bool:
			return f.t == "rpc" and f.p.m == "sync_log_event" and "Reform gains up to" in f.p.a[1])).is_true()
		assert_bool(entries.any(func(e: Dictionary) -> bool: return str(e.text).contains("Reform gains up to"))).is_true()
	else:
		assert_float(_gap_to_foe(rear, uf[1])).is_greater_equal(gap_before - 0.002)
		assert_bool(entries.any(func(e: Dictionary) -> bool: return str(e.text).contains("no free inches"))).is_true()
