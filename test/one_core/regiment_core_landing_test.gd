extends GdUnitTestSuite
## A core volley's landing on an AoF:R regiment (`CoreActivation.land_step`) goes on the regiment's wound pool, as the table's
## own `_solo_apply_wounds` does. AoF: Regiments p.9: "For each wound that the unit has taken, the defending player must remove
## one model as a casualty from the back row."
## (a) `regiment.wounds_taken` counts the landed wounds; (b) the dead are the rearmost models (`Regiment.alive_mask_for_wounds`);
## (c) one more pooled wound after the volley revives nobody (the pool rebuilds the alive mask from the counter).
## RED on main: the core's ranked slots died, the counter stayed 0, and the next pooled wound revived the dead.
## Real: the main scene, NmlCore, the AI shooting body, the live regiment tray. Constructed: the two units.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	CoreActivation._env = 1
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _side() -> Dictionary:
	return {"quality": 3, "defense": 5, "tough": 1, "z_step_in": 1.0, "game_system": "aofr",
		"faction_folder": "rift_daemons_of_change", "rules": []}


func _regiment(models: int, tough: int, base_mm: int) -> Array:
	var gu := ParityTable._make_unit(_main, _side().merged({"player": 2, "name": "Block", "models": models, "x_in": 12.0,
		"tough": tough}, true), {})
	gu.unit_properties.merge({"regiment_mode": true, "base_width_mm": base_mm, "base_depth_mm": base_mm}, true)
	return [gu, _main.opr_army_manager.form_regiment(gu)]


## Each model's wounds left (0 = dead), in model order (index 0 = front rank).
func _wounds(gu: GameUnit) -> Array:
	return gu.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)


## The per-model wounds the pool gives `taken` wounds on `gu` (the back row first).
func _pool_wounds(gu: GameUnit, taken: int) -> Array:
	var toughs: Array = gu.models.map(func(m: ModelInstance) -> int: return maxi(m.wounds_max, 1))
	var out: Array = []
	for i in toughs.size():
		out.append(int(toughs[i]) - Regiment.wounds_on_model(toughs, taken, i))
	return out


## One AI volley at the regiment through the core, then one pooled wound through the table. Returns what it measured.
func _volley_then_one_wound(models: int, tough: int, base_mm: int) -> Dictionary:
	var att := ParityTable._make_unit(_main, _side().merged({"player": 1, "name": "Archers", "models": 5, "x_in": 0.0}, true),
		{"name": "Bow", "range_in": 24, "attacks": 2, "count": 5, "rules": []})
	var rr := _regiment(models, tough, base_mm)
	var gu: GameUnit = rr[0]
	var reg: Regiment = rr[1]
	var held0 := int((CoreActivation.legacy.get("held", {}) as Dictionary).get("_all", 0))
	var full := models * tough
	_main.seed_tray_rng(1)
	await SoloHarness.ai_shoot_through_core(_main, {"unit": att, "moved": false, "action": AiDecision.Action.HOLD})
	var after: Array = _wounds(gu)
	var landed: int = full - int(after.reduce(func(a, b): return a + b, 0))
	var got := {"held": int((CoreActivation.legacy.get("held", {}) as Dictionary).get("_all", 0)) - held0, "landed": landed,
		"taken": reg.wounds_taken, "after": after, "want_after": _pool_wounds(gu, landed)}
	await SoloHarness.pooled_wounds(_main, gu, 1)
	got["after_one"] = _wounds(gu)
	got["want_after_one"] = _pool_wounds(gu, landed + 1)
	RosterSweep.free_units(_main, [att, gu])
	return got


func _check(name: String, got: Dictionary, landed_from: int, landed_to: int) -> void:
	var why := "%s: %s" % [name, got]
	assert_int(int(got["held"])).override_failure_message("the volley was held, no core landing: " + why).is_equal(0)
	assert_int(int(got["landed"])).override_failure_message("fixture: " + why).is_between(landed_from, landed_to)
	assert_int(int(got["taken"])).override_failure_message("(a) the counter counts the landed wounds: " + why).is_equal(int(got["landed"]))
	assert_array(got["after"]).override_failure_message("(b) the back row takes them: " + why).is_equal(got["want_after"])
	assert_array(got["after_one"]).override_failure_message("(c) one more pooled wound revives nobody: " + why) \
		.is_equal(got["want_after_one"])


@warning_ignore('unused_parameter')
func test_a_core_volley_at_a_pooled_regiment_lands_on_its_back_row(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	_check("10 x Tough(1)", await _volley_then_one_wound(10, 1, 25), 1, 9)


## A Tough(3) regiment: the pool puts the wounds on the rearmost model until it dies (`Regiment.wounds_on_model`).
@warning_ignore('unused_parameter')
func test_a_core_volley_at_a_tough_regiment_lands_on_its_back_row(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	_check("5 x Tough(3)", await _volley_then_one_wound(5, 3, 40), 1, 14)


## Control: the pool itself (the table's own path) lands n wounds on the rearmost n models and keeps the counter.
func test_the_pool_itself_takes_the_back_row() -> void:
	for n in range(1, 10):
		var rr := _regiment(10, 1, 25)
		var gu: GameUnit = rr[0]
		_main.opr_army_manager.apply_regiment_wounds(rr[1], n)
		assert_int((rr[1] as Regiment).wounds_taken).is_equal(n)
		assert_array(_wounds(gu)).override_failure_message("n=%d" % n).is_equal(_pool_wounds(gu, n))
		RosterSweep.free_units(_main, [gu])
