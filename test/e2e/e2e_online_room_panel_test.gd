extends GdUnitTestSuite
## E2E - the side menu of an online room offers NACHTMAHR only a seat no human holds (acceptance 0.3.16). In a room of
## two humans the menu listed "AI plays P1/P2" switches (refused when ticked) and NACHTMAHR's options, and pushed Ready
## below the fold. Now a seat a connected human holds gets no switch; with none left the NACHTMAHR part is gone, the
## Mission picker stays. A co-op seat (an army no human holds) keeps its switch. Real: main.tscn and its side menu;
## constructed: the network seam (a network_manager whose seats are set by the test) and two tray armies.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")


class SeatNet extends "res://scripts/network_manager.gd":
	func is_multiplayer_active() -> bool:
		return true


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	for pid: int in [1, 2]:
		var army := OPRApiClient.OPRArmy.new()
		army.name = "Synthetic Army %d" % pid
		_main.opr_army_manager.armies[pid] = army


func after_test() -> void:
	if _main != null:
		_main.network_manager = _real_net
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## An online room in which the peers of `human_slots` sit (peer id = slot).
func _room(human_slots: Array) -> void:
	var net: SeatNet = auto_free(SeatNet.new())
	for s: int in human_slots:
		net.peer_to_slot[s] = s
	_main.network_manager = net
	SoloHarness.refresh_panel(_main)
	await _runner.simulate_frames(2)


func _shown(prefix: String) -> Array:
	var out: Array = []
	for c: Node in _main.solo_panel_box.get_children():
		if (c is Button or c is Label) and c.visible and not c.is_queued_for_deletion() and str(c.text).begins_with(prefix):
			out.append(str(c.text))
	return out


func test_a_room_of_two_humans_shows_no_nachtmahr_switches() -> void:
	await _room([1, 2])
	assert_array(_shown("AI plays")).is_empty()
	assert_array(_shown("NACHTMAHR")).is_empty()
	assert_array(_shown("Fast AI")).is_empty()
	assert_array(_shown("Roll my saves")).is_empty()
	assert_array(_shown("Mission")).override_failure_message("the Mission picker went with NACHTMAHR").is_not_empty()
	assert_bool(_main.solo_panel_box.visible).is_true()


func test_a_coop_seat_keeps_its_switch() -> void:
	await _room([1])   # the host plays P1; P2's army has no human: NACHTMAHR may take it
	assert_array(_shown("AI plays")).is_equal(["AI plays P2 — Synthetic Army 2"])
	assert_array(_shown("NACHTMAHR")).is_not_empty()
