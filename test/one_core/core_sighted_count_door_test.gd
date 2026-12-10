extends GdUnitTestSuite
## DOOR-S1: Who Can Shoot (`main._solo_sighted_count`, GF v3.5.1 p.8) is the core's answer over a POSITION SNAPSHOT
## (`NmlSight.sighted`): the table packs where the two chains' models stand now (an AI probe's hypothetical spots and a
## preview between commands included) and hands back the core's count and sight pairs.
## Real: the main scene, the units' model nodes, the core binding and the board's sight. Constructed: a host with a joined
## hero, a target, and a view that records the query.
## RED on main: the table counted itself (`sighted_models` over the view's `has_los`), so the view's answer never came back.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Sight := preload("res://test/support/sight_facade.gd")
const INCH := 0.0254


## A blocker view that answers every query with 5 and one pair, and sees everything when asked per pair (main's path).
class RecordingView extends RefCounted:
	var asked: Array = []

	func sighted(shooter, target, reach_in, waive_los, own_only, first_hit, to_air, exclude, epoch) -> PackedFloat64Array:
		asked.append([shooter, target, reach_in, waive_los, own_only, first_hit, to_air, exclude, epoch])
		return PackedFloat64Array([5.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0])

	func has_los(_from, _to, _to_air, _exclude) -> bool:
		return true


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A host of two models with a joined hero (player 1) and a one-model target `target_in` inches up the z axis (player 2).
func _chains(target_in: float) -> Dictionary:
	var host := E2EBoot.make_unit(_main, 1, "Soldiers", [Vector3.ZERO, Vector3(0.1, 0.0, 0.0)])
	var hero := E2EBoot.make_unit(_main, 1, "Leader", [Vector3(0.05, 0.0, 0.05)])
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var target := E2EBoot.make_unit(_main, 2, "Hounds", [Vector3(0.0, 0.0, target_in * INCH)])
	return {"host": host, "hero": hero, "target": target}


func test_the_count_is_the_cores_answer_over_where_the_models_stand() -> void:
	var c := _chains(12.0)
	var view := RecordingView.new()
	var pairs: Array = []
	var n: int = Sight.sighted_count(_main, c["host"], c["target"], 24, false, pairs, false, view, true)
	assert_int(n).override_failure_message("the table counted itself (%d), it did not ask the core" % n).is_equal(5)
	assert_array(pairs).is_equal([[Vector3(1.0, 2.0, 3.0), Vector3(4.0, 5.0, 6.0)]])
	assert_int(view.asked.size()).is_equal(1)
	if view.asked.is_empty():
		return   # the table never asked the core: the reds above say so
	var q: Array = view.asked[0]
	var shooter: PackedFloat64Array = q[0]
	assert_int(shooter.size()).override_failure_message("two host models and the hero, 8 numbers each").is_equal(24)
	assert_array([shooter[7], shooter[15], shooter[23]]).is_equal([0.0, 0.0, 1.0])
	assert_float(shooter[8]).override_failure_message("rows are where the models stand").is_equal_approx(0.1, 1e-6)
	var target: PackedFloat64Array = q[1]
	assert_int(target.size()).is_equal(8)
	assert_float(target[2]).is_equal_approx(12.0 * INCH, 1e-6)
	assert_array(q.slice(2, 7)).is_equal([24.0, false, true, false, false])
	assert_array(Array(q[7])).is_equal(Sight.chain_ids(_main, c["target"]))
	assert_int(q[8]).is_equal(AiActRecorder.rules_epoch)


## Fixture control (green on main too): the real board, no blockers in the line - the reach gates base edge to base edge.
func test_the_real_board_counts_by_reach_and_names_the_pair() -> void:
	var c := _chains(12.0)
	assert_int(Sight.sighted_count(_main, c["host"], c["target"], 10)).is_equal(0)
	var pairs: Array = []
	assert_int(Sight.sighted_count(_main, c["host"], c["target"], 12, false, pairs)).is_equal(2)
	assert_int(pairs.size()).is_equal(2)
	assert_vector((pairs[0] as Array)[1] as Vector3).is_equal_approx(Vector3(0.0, 0.0, 12.0 * INCH), Vector3.ONE * 1e-6)
	assert_int(Sight.sighted_count(_main, c["host"], c["target"], 12, true, null, true)).is_equal(1)
