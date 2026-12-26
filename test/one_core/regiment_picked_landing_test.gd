extends GdUnitTestSuite
## A core landing that picks one model of an AoF:R regiment (Takedown: "may pick any model in the target unit as its
## individual target", AoF: Regiments 3.5.1 p.16) kills or wounds THAT model on the table, not a back-row model. The
## regiment's pool keeps the picked model's wounds next to its counter (`Regiment.picked`), so a later pooled wound still
## takes the back row and revives nobody, and a peer that receives the counter broadcast shows the same models.
## RED before the change: the pool put the picked wound on the rearmost model.
## Real: the main scene, `CoreActivation.land_step`, the live regiment tray, `NetworkManager.sync_regiment_wounds`.
## Constructed: the units, the landing entries (as the core reports a Takedown pick) and the transport.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _nets: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	_real_net = _main.network_manager


func after_test() -> void:
	_main.network_manager = _real_net
	_main.opr_army_manager.network_manager = _real_net
	for n in _nets:
		(n as Object).free()
	_nets.clear()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _regiment(unit_name: String, x_in: float, models: int, tough: int) -> Array:
	var gu := ParityTable._make_unit(_main, {"quality": 3, "defense": 5, "tough": tough, "z_step_in": 1.0,
		"game_system": "aofr", "faction_folder": "rift_daemons_of_change", "rules": [], "player": 2, "name": unit_name,
		"models": models, "x_in": x_in}, {})
	gu.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	return [gu, _main.opr_army_manager.form_regiment(gu)]


## Each model's wounds left (0 = dead), in model order (index 0 = front rank).
func _wounds(gu: GameUnit) -> Array:
	return gu.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)


## The core's landing of a pick: capture slot `slot` of `gu` keeps `left` wounds (0 = dead).
func _pick_landing(gu: GameUnit, slot: int, left: int) -> Dictionary:
	var m: ModelInstance = gu.get_alive_models()[slot]
	return {"unit": gu.unit_id, "loss_line": true, "moved_to": [],
		"models": [{"at": m.node.global_position, "slot": slot, "wounds_left": left, "dead": left <= 0}]}


func _land(landings: Array) -> void:
	await CoreActivation.land_step(_main, null, landings, CoreActivation._start_models(_main), {})


func test_a_picked_front_model_dies_in_its_place_and_a_later_pooled_wound_takes_the_back_row() -> void:
	var rr := _regiment("Block", 12.0, 5, 1)
	var gu: GameUnit = rr[0]
	await _land([_pick_landing(gu, 0, 0)])
	assert_array(_wounds(gu)).override_failure_message("the picked front model dies: %s" % [_wounds(gu)]).is_equal([0, 1, 1, 1, 1])
	assert_int((rr[1] as Regiment).wounds_taken).override_failure_message("the counter counts it").is_equal(1)
	SoloHarness.pooled_wounds(_main, gu, 1)
	assert_array(_wounds(gu)).override_failure_message("then the back row, nobody revives: %s" % [_wounds(gu)]) \
		.is_equal([0, 1, 1, 1, 0])
	RosterSweep.free_units(_main, [gu])


func test_a_picked_tough_champion_keeps_its_own_wounds() -> void:
	var rr := _regiment("Ogres", 12.0, 4, 3)
	var gu: GameUnit = rr[0]
	await _land([_pick_landing(gu, 0, 1)])
	assert_array(_wounds(gu)).override_failure_message("the picked champion keeps 1 of 3: %s" % [_wounds(gu)]).is_equal([1, 3, 3, 3])
	SoloHarness.pooled_wounds(_main, gu, 4)
	assert_array(_wounds(gu)).override_failure_message("pooled wounds still take the back row: %s" % [_wounds(gu)]) \
		.is_equal([1, 3, 2, 0])
	RosterSweep.free_units(_main, [gu])


## Two managers: the host lands the pick and broadcasts its counter; a peer manager holding the same regiment (a twin
## block, keyed by the host's unit id) applies the broadcast and shows the same models dead.
func test_a_peer_shows_the_same_picked_model_dead() -> void:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func _remote_call(method: String, args: Array, _target_peer: int = 0) -> void:\n\tsent.append([method, args])\n" \
		+ "func send_command(_type: String, _payload: Variant = {}, _target_peer: int = 0) -> bool:\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	var host_net: Node = src.new()
	_nets.append(host_net)
	host_net.army_manager = _main.opr_army_manager
	_main.network_manager = host_net
	_main.opr_army_manager.network_manager = host_net
	var host := _regiment("Block", 12.0, 5, 1)
	var twin := _regiment("Twin", 30.0, 5, 1)
	var peer := OPRArmyManager.new()
	_nets.append(peer)
	peer.object_manager = _main.opr_army_manager.object_manager
	peer.regiments[(host[0] as GameUnit).unit_id] = twin[1]
	var peer_net: Node = src.new()
	_nets.append(peer_net)
	peer_net.army_manager = peer
	var logged := []   # each one is a loss line in the peer's own words
	peer.regiment_wounds_applied.connect(func(_n: String, delta: int, _left: int, _pool: int) -> void: logged.append(delta))
	await _land([_pick_landing(host[0], 1, 0)])
	var syncs: Array = host_net.sent.filter(func(s: Array) -> bool: return s[0] == "sync_regiment_wounds")
	assert_int(syncs.size()).override_failure_message("the host broadcast its counter").is_greater(0)
	peer_net.callv("sync_regiment_wounds", syncs[-1][1])
	assert_array(_wounds(twin[0])).override_failure_message("the peer: %s, the host: %s" % [_wounds(twin[0]), _wounds(host[0])]) \
		.is_equal(_wounds(host[0]))
	assert_array(_wounds(host[0])).is_equal([1, 0, 1, 1, 1])
	assert_array(logged).override_failure_message("the core's line of this loss travels, the peer writes a second one").is_empty()
	SoloHarness.pooled_wounds(_main, host[0], 1)   # by hand: the core says nothing, so each table writes its own line
	syncs = host_net.sent.filter(func(s: Array) -> bool: return s[0] == "sync_regiment_wounds")
	peer_net.callv("sync_regiment_wounds", syncs[-1][1])
	assert_array(logged).is_equal([1])
	RosterSweep.free_units(_main, [host[0], twin[0]])
	_main.network_manager = _real_net
	_main.opr_army_manager.network_manager = _real_net
	for n in _nets:
		(n as Object).free()
	_nets.clear()
