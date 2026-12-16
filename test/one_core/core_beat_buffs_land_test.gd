extends GdUnitTestSuite
## U56: the core reconciles repeated end-of-activation beat buffs (GF 3.6.1 p. 2 Caster,
## "on 4+ resolve the spell's effect"; epoch 95 SPELL_NO_STACK). One held record plus three
## requested copies adds two below epoch 95 and none from 95; replay stays quiet and unchanged.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const EFFECT := {
	"modifier":
	{"hit_mod": 0, "casting_mod": 0, "morale_mod": 1, "def_mod": 0, "advance_in": 0, "rush_in": 0},
	"grants_rule": "",
	"scope": "",
	"beneficiary": "",
	"duration": "once"
}
const BEAT := {
	"name": "Courage Buff",
	"hit_mod": 0,
	"casting_mod": 0,
	"morale_mod": 1,
	"def_mod": 0,
	"move_mod": 0,
	"grants_rule": "",
	"scope": "",
	"beneficiary": "",
	"duration": "once"
}
var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	if _main != null:
		SoloHarness.clear_spell_mods(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _run_land(epoch: int, held_n: int, requested_n: int) -> Array:
	AiActRecorder.rules_epoch = epoch
	var unit := E2EBoot.make_unit(_main, 1, "Target", [Vector3.ZERO])
	_main.opr_army_manager.game_units[unit.unit_id] = unit
	var expected := SoloHarness.spell_record(_main, "Courage Buff", EFFECT)
	var held: Array = []
	for _i in held_n:
		held.append(expected.duplicate(true))
	SoloHarness.set_spell_mods(_main, unit, held)
	var delta := {"beat_buffs_left": []}
	for _i in requested_n:
		(delta["beat_buffs_left"] as Array).append(BEAT.duplicate(true))
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	CoreActivation._land_beat_buffs(_main, unit, delta)
	var mods := SoloHarness.spell_mods_of(_main, unit)
	var copies := mods.size()
	CoreActivation._land_beat_buffs(_main, unit, delta)
	var replayed := SoloHarness.spell_mods_of(_main, unit).size()
	_main.battle_log.entry_added.disconnect(tap)
	AiActRecorder.rules_epoch = _epoch_before
	var out := [copies, replayed, lines, mods[0] if copies > 0 else {}, expected]
	SoloHarness.clear_spell_mods(_main)
	Harness._free_units(_main, [unit])
	await _main.get_tree().process_frame
	return out


func test_one_held_three_requested_at_94_and_95_replays_without_extra_copies() -> void:
	for epoch in [94, 95]:
		var run := await _run_land(epoch, 1, 3)
		var want := 3 if epoch == 94 else 1
		assert_int(int(run[0])).override_failure_message("epoch %d copies" % epoch).is_equal(want)
		assert_int(int(run[1])).override_failure_message("epoch %d replay" % epoch).is_equal(want)
		assert_array(run[2]).override_failure_message("epoch %d quiet" % epoch).is_empty()
		assert_dict(run[3]).override_failure_message("epoch %d fields" % epoch).is_equal(run[4])
