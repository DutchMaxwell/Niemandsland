extends GdUnitTestSuite
## #172 — wound allocation (grilled): the owner's prompt appears ONLY when the choice matters (Tough model or mixed
## loadouts), never for the AI / batch / overkill wipes. The prompt itself (collect mode, the core lands the wounds) is
## driven in test/one_core/choice_wound_alloc_test.gd.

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
	_main.solo_ai_slots = {2: true}


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## Three models: two plain with DIFFERENT weapons + one Tough(3) — the choice matters.
func _mixed_unit(pid: int, unit_name: String) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name,
		[Vector3(0, 0, 0), Vector3(0.05, 0, 0), Vector3(0.1, 0, 0)])
	for i in range(u.models.size()):
		(u.models[i] as ModelInstance).model_index = i
	(u.models[0] as ModelInstance).properties = {"weapons": [{"name": "Rifle"}]}
	(u.models[1] as ModelInstance).properties = {"weapons": [{"name": "Melta Rifle"}]}
	var tough := u.models[2] as ModelInstance
	tough.properties = {"weapons": [{"name": "Rifle"}]}
	tough.wounds_max = 3
	tough.wounds_current = 3
	return u


func test_choice_matters_exactly_when_it_can_matter() -> void:
	SoloHarness.instant(_main, false)
	var mixed := _mixed_unit(1, "Mixed")
	assert_bool(_main._solo_wound_choice_matters(mixed, 2)).is_true()
	# Overkill wipe (pool = 1+1+3): nothing to choose.
	assert_bool(_main._solo_wound_choice_matters(mixed, 5)).is_false()
	# The AI's own unit never prompts (its casualty_order already protects value).
	var ai := _mixed_unit(2, "AiMixed")
	assert_bool(_main._solo_wound_choice_matters(ai, 2)).is_false()
	# Batch/harness never prompts (headless would deadlock on a click).
	SoloHarness.instant(_main)
	assert_bool(_main._solo_wound_choice_matters(mixed, 2)).is_false()
	SoloHarness.instant(_main, false)
	# Uniform non-Tough unit: allocation cannot change anything — stays automatic.
	var uniform := E2EBoot.make_unit(_main, 1, "Uniform", [Vector3.ZERO, Vector3(0.05, 0, 0)])
	for i in range(uniform.models.size()):
		(uniform.models[i] as ModelInstance).model_index = i
	assert_bool(_main._solo_wound_choice_matters(uniform, 1)).is_false()

