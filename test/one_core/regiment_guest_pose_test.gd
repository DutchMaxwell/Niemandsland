extends GdUnitTestSuite
## Online, a core landing of an AoF:R regiment reaches the other table as the tray's pose and the members' tray-local
## offsets (`sync_regiment_pose`, reliable). The unreliable member batch (`move_objects_batch_networked`) cannot place
## them: its receiver searches the ObjectManager's direct children, and the members are children of their tray. Here the
## batch is never replayed (the "dropped packet"), so the peer's block can only move through the pose.
## Real: the main scene, NmlCore, the move door (`ask_move` + `land_move`), the trays, `NetworkManager`'s RPC bodies,
## `apply_regiment_wounds`, `restore_regiment`. Constructed: the units, a capturing network (no sockets) and the peer's
## army manager holding a twin block under the host's unit id.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const IN2M := 0.0254
const ADVANCE_IN := 4.0   # the goal ahead of the block, inches (Advance 6" in AoF:R v3.5.1 p.7)
const NET0 := 9800        # the members' network ids, alike on both tables
const TOL_M := 0.001      # 1 mm

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch0: int
var _real_net: Node
var _nets: Array = []


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	SoloHarness.instant(_main)
	_real_net = _main.network_manager


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests
	_free_nets()
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## Puts the real network back and frees the capturing nets and peer managers (inside the test, so gdUnit sees no orphan).
func _free_nets() -> void:
	_main.network_manager = _real_net
	_main.opr_army_manager.network_manager = _real_net
	_main.solo_controller.network_manager = _real_net
	for n in _nets:
		(n as Object).free()
	_nets.clear()


## A network that records every remote call instead of sending it (the regiment_picked_landing_test pattern).
func _capture_net(army: Node) -> Node:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func _remote_call(method: String, args: Array, _target_peer: int = 0) -> void:\n\tsent.append([method, args])\n" \
		+ "func send_command(_type: String, _payload: Variant = {}, _target_peer: int = 0) -> bool:\n\treturn true\n" \
		+ "func _validate_rpc_ready(_context: String = \"\") -> bool:\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	var net: Node = src.new()
	net.army_manager = army
	_nets.append(net)
	return net


## A 10-model AoF:R regiment of the AI at `x_in`, formed on its tray (frontage 5, 25 mm bases), members NET0.. .
func _regiment(unit_name: String, x_in: float) -> Regiment:
	var gu := ParityTable._make_unit(_main, {"game_system": "aofr", "faction_folder": "vampiric_undead", "defense": 5,
		"tough": 1, "z_step_in": 1.0, "player": 2, "name": unit_name, "quality": 5, "models": 10, "x_in": x_in, "rules": []}, {})
	gu.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	for i in gu.models.size():
		(gu.models[i] as ModelInstance).node.set_meta("network_id", NET0 + i)
	return _main.opr_army_manager.form_regiment(gu)


## Host: a capturing network on every holder; the host's block and the peer's twin (keyed by the host's unit id).
func _tables() -> Dictionary:
	var host_net := _capture_net(_main.opr_army_manager)
	_main.network_manager = host_net
	_main.opr_army_manager.network_manager = host_net
	_main.solo_controller.network_manager = host_net
	var host := _regiment("Block", 0.0)
	var twin := _regiment("Twin", 30.0)
	_main.opr_army_manager.regiments.erase(twin.game_unit.unit_id)
	var peer := OPRArmyManager.new()
	_nets.append(peer)
	peer.object_manager = _main.opr_army_manager.object_manager
	peer.regiments[host.game_unit.unit_id] = twin
	return {"host": host, "twin": twin, "host_net": host_net, "peer_net": _capture_net(peer)}


## The host's core Advance of its block, through the production move door.
func _land(reg: Regiment) -> void:
	var sc: SoloController = _main.solo_controller
	var goal: Vector3 = sc.unit_centre(reg.game_unit) + reg.tray.facing_dir() * ADVANCE_IN * IN2M
	var h := CoreActivation.move_board(sc)
	var r := CoreActivation.ask_move(sc, h, reg.game_unit, CoreActivation.CAP_ADVANCE, goal, null, 6.0)
	sc._core_node_ready().release(h)
	assert_bool(bool(r.get("ok", false)) and bool(r.get("moved", false))) \
		.override_failure_message("the core refused or held the Advance: %s" % r).is_true()
	CoreActivation.land_move(sc, reg.game_unit, r, 6.0, goal)


## Replays the host's captured `method` calls on the peer (through has_method: before the fix there is no pose RPC, and
## the test must fail on the positions, not on a script error). Returns how many were replayed.
func _replay(t: Dictionary, method: String) -> int:
	var n := 0
	for s: Array in (t["host_net"] as Node).get("sent"):
		if s[0] == method and (t["peer_net"] as Node).has_method(method):
			(t["peer_net"] as Node).callv(method, s[1])
			n += 1
	(t["host_net"] as Node).set("sent", [])
	return n


## The largest distance in metres between the two blocks: tray (x, z), every member (x, z) by network id; yaw in metres
## at the tray's 0.1 m radius, so a turned block cannot hide behind a matching centre.
static func _gap(a: Regiment, b: Regiment) -> float:
	var g := Vector2(a.tray.global_position.x, a.tray.global_position.z).distance_to(
		Vector2(b.tray.global_position.x, b.tray.global_position.z))
	g = maxf(g, absf(angle_difference(a.tray.global_rotation.y, b.tray.global_rotation.y)) * 0.1)
	var at := {}
	for m: ModelInstance in b.game_unit.models:
		at[int(m.node.get_meta("network_id"))] = m.node.global_position
	for m: ModelInstance in a.game_unit.models:
		var p: Vector3 = m.node.global_position
		var q: Vector3 = at.get(int(m.node.get_meta("network_id")), Vector3.INF)
		g = maxf(g, Vector2(p.x, p.z).distance_to(Vector2(q.x, q.z)))
	return g


func test_a_core_landing_reaches_the_peer_without_the_unreliable_batch(timeout := 120000) -> void:
	var t := _tables()
	var host: Regiment = t["host"]
	var tray0 := host.tray.global_position
	_land(host)
	assert_float(host.tray.global_position.distance_to(tray0) / IN2M).override_failure_message("the host's block moved") \
		.is_greater(1.0)
	var batches: Array = ((t["host_net"] as Node).get("sent") as Array).filter(
		func(s: Array) -> bool: return s[0] == "move_objects_batch_networked")
	assert_int(batches.size()).override_failure_message("the host still sends the unreliable batch (never replayed here)") \
		.is_greater(0)
	var poses := _replay(t, "sync_regiment_pose")
	var gap := _gap(host, t["twin"])
	assert_float(gap).override_failure_message("the peer's block is %.1f mm off the host's (%d pose syncs)" % [
		gap * 1000.0, poses]).is_less_equal(TOL_M)
	RosterSweep.free_units(_main, [host.game_unit, (t["twin"] as Regiment).game_unit])
	_free_nets()


func test_a_wound_after_the_landing_keeps_both_blocks_alike(timeout := 120000) -> void:
	var t := _tables()
	var host: Regiment = t["host"]
	_land(host)
	_replay(t, "sync_regiment_pose")
	SoloHarness.pooled_wounds(_main, host.game_unit, 1)   # the back rank closes up (AoF:R v3.5.1 p.9) and the count is sent
	var wounds := _replay(t, "sync_regiment_wounds")
	assert_int(wounds).override_failure_message("the host sent its wound count").is_greater(0)
	var gap := _gap(host, t["twin"])
	assert_float(gap).override_failure_message("after the wound the peer's block is %.1f mm off" % [gap * 1000.0]) \
		.is_less_equal(TOL_M)
	RosterSweep.free_units(_main, [host.game_unit, (t["twin"] as Regiment).game_unit])
	_free_nets()


## A save taken after the landing (`Regiment.to_dict`, what the save writes) restores the tray where the core put it.
func test_a_save_after_the_landing_restores_the_tray_pose(timeout := 120000) -> void:
	var t := _tables()
	var host: Regiment = t["host"]
	_land(host)
	var saved := host.to_dict()
	var loaded := OPRArmyManager.new()
	_nets.append(loaded)
	loaded.object_manager = _main.opr_army_manager.object_manager
	var twin: Regiment = t["twin"]
	var reg := loaded.restore_regiment(twin.game_unit, int(saved["frontage"]), Vector3(saved["tray_pos"][0],
		saved["tray_pos"][1], saved["tray_pos"][2]), float(saved["tray_rot_y"]), int(saved["wounds_taken"]))
	var d := reg.tray.global_position.distance_to(host.tray.global_position)
	assert_float(d).override_failure_message("the loaded tray is %.1f mm off the landed one" % [d * 1000.0]) \
		.is_less_equal(TOL_M)
	assert_float(absf(angle_difference(reg.tray.global_rotation.y, host.tray.global_rotation.y))).is_less(0.001)
	twin.tray.queue_free()
	RosterSweep.free_units(_main, [host.game_unit, twin.game_unit])
	_free_nets()
