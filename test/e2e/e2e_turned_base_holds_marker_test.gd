extends GdUnitTestSuite
## AoF: Regiments from epoch 279: at the round's end a block holds a marker its real, turned base reaches within 3", a corner included
## (AoF: Regiments Advanced Rules v3.6.1 p.5 and p.7), and a marker it carries is as near to the table edge as that base. Solo, hotseat and
## online host. Real: the main scene, an imported block on its tray, the table's round end and its verdict. Constructed: where tray and marker stand.

const Rounds := preload("res://test/support/round_harness.gd")
const REACH_M := 3.0 * 0.0254
const CORNER_M := 0.0125 * sqrt(2.0)
const HAIR_M := 0.00001   # scene places are f32

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		await _t.teardown()
	SoloController.mission_reset("end", {})
	_t = null


## Five Guards of player 1 in one rank on 25 mm squares, their tray turned by 45 degrees.
func _rank(seat: String) -> GameUnit:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	var row := {"id": "guards", "selectionId": "guards", "name": "Guards", "size": 5, "bases": {"square": "25"}, "rules": [],
		"loadout": [{"name": "Rifle", "range": 24, "attacks": 1, "count": 5}]}
	var army := await _t.import_data({"gameSystem": "aofr", "name": "Army 1", "units": [row]}, 1)
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	var deadline := Time.get_ticks_msec() + 5000
	while get_tree().root.get_children().any(loading) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	var guards: GameUnit = _t.main.opr_army_manager.get_game_unit(army.units[0])
	var tray: RegimentTray = _t.main.opr_army_manager.regiments[guards.unit_id].tray
	tray.global_position = Vector3.ZERO
	tray.global_rotation.y = PI / 4
	return guards


## The round ends with one marker of nobody `beyond_m` past 3" from the corner that points furthest along x. Who holds it then?
func _holder(guards: GameUnit, beyond_m: float, epoch: int) -> int:
	_t.need_epoch(epoch)
	if _t.main.solo_controller != null:
		_t.main.solo_controller._core_header_done = false   # the core is told the rules version once a game
	var spots := guards.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	spots.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.x > b.x)
	_t.main.terrain_overlay.update_objectives([spots[0] + Vector3(CORNER_M + REACH_M + beyond_m, 0.0, 0.0)], [0])
	var handle: int = Rounds.core_round_end(_t.main)
	assert_int(handle).override_failure_message("the round end was refused").is_not_equal(0)
	Rounds.release_core_handle(_t.main, handle)
	return _t.main.terrain_overlay.get_objective_owner(0)


func test_a_turned_corner_holds_the_marker(seat: String, test_parameters := [["S"], ["H"], ["O"]]) -> void:
	var guards := await _rank(seat)
	assert_int(_holder(guards, 0.0001, 279)).override_failure_message("a tenth of a millimetre too far").is_equal(0)
	assert_int(_holder(guards, -HAIR_M, 278)).override_failure_message("below the epoch the base is a circle").is_equal(0)
	assert_int(_t.count("Objective 1 seized")).is_equal(0)
	assert_int(_holder(guards, -HAIR_M, 279)).override_failure_message("the corner reaches the marker").is_equal(1)
	assert_int(_t.count("Objective 1 seized by")).override_failure_message("\n".join(_t.lines)).is_equal(1)


## The Guards attack and carry the relic. The turned corner of the model that stands nearest to the edge ends `short_m` before the last 6" of the
## table. Who wins?
func _winner(guards: GameUnit, short_m: float, epoch: int) -> String:
	_t.need_epoch(epoch)
	var sc: SoloController = _t.main.solo_controller
	sc._core_header_done = false
	var nearest: float = guards.models.map(func(m: ModelInstance) -> float: return m.node.global_position.x).max()
	var tray: RegimentTray = _t.main.opr_army_manager.regiments[guards.unit_id].tray
	tray.global_position.x += 30.0 * 0.0254 - CORNER_M - short_m - nearest   # half of a 72" table less 6"
	SoloController.mission_reset("extract", {}, [{"carry": true, "carried_by": guards.unit_id}])
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	return sc.end_verdict([1], guards.models.size(), 1)


func test_a_carried_marker_reaches_the_edge_from_the_turned_corner(seat: String, test_parameters := [["S"], ["H"], ["O"]]) -> void:
	var guards := await _rank(seat)
	assert_str(_winner(guards, 0.0001, 279)).override_failure_message("a tenth of a millimetre short").is_equal("p2")
	assert_str(_winner(guards, 0.0, 278)).override_failure_message("below the epoch the base is a circle").is_equal("p2")
	assert_str(_winner(guards, 0.0, 279)).override_failure_message("the corner is within 6 inches").is_equal("p1")
