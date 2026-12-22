extends GdUnitTestSuite
## The shipped value brain never saw an AoF: Regiments block, so a Regiments game searches without it: the core loads no
## brain for its leaves, and the table's brain search knobs (breadth, header knobs, leaf opener) stay off. Every other
## game system keeps the brain. Real: NmlCore and the packed brain.
## RED on main: an aofr table stamps the brain's breadth 128 and the core reads the brain for an aofr game.

const BRAIN := "res://assets/solo/brains/erlkoenig.onnx"


func after_test() -> void:
	auto_free(SoloController.new())._apply_aifix(null)   # resets the per-pick planner statics


## A solo controller with the real core node and the packed brain wired, on a table set to `system`.
func _wired_solo(system: String) -> SoloController:
	var solo: SoloController = auto_free(SoloController.new())
	solo.army_manager = auto_free(OPRArmyManager.new())
	solo.army_manager.table_system = system
	assert_bool(solo.shipped_brain_ready()).override_failure_message("the packed brain is wired").is_true()
	return solo


@warning_ignore('unused_parameter')
func test_an_aofr_table_searches_without_the_brain_and_the_others_keep_it(
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var diff := SoloDifficulty.for_grade("planner_v0")
	assert_int(diff.brain_breadth).is_greater(0)
	for system in ["gf", "gff", "aof", "aofs"]:
		var keep := _wired_solo(system)
		assert_int(keep._brain_breadth(diff)).override_failure_message(system + " keeps the brain").is_equal(diff.brain_breadth)
		assert_bool(keep._brain_knobs_on(diff)).is_true()
	var solo := _wired_solo("aofr")
	assert_int(solo._brain_breadth(diff)).override_failure_message("no brain breadth for aofr").is_equal(0)
	assert_bool(solo._brain_knobs_on(diff)).override_failure_message("no brain header knobs for aofr").is_false()
	assert_bool(solo._leaf_opener_on(diff)).override_failure_message("no leaf opener for aofr").is_false()


@warning_ignore('unused_parameter')
func test_an_aofr_unit_on_an_unset_table_also_routes_the_brain_off(
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var solo := _wired_solo("")
	assert_bool(solo.brain_in_play()).is_true()
	var unit := GameUnit.new()
	unit.unit_id = "r0"
	unit.unit_properties = {"game_system": "aofr"}
	solo.army_manager.game_units["r0"] = unit
	assert_bool(solo.brain_in_play()).override_failure_message("a Regiments unit on the table").is_false()


func _profile(system: String) -> Dictionary:
	return {"unit_id": "u0", "name": "u0", "quality": 4, "defense": 4, "model_count": 1, "wounds_max": [1],
		"base_shape": "square", "base_w_mm": 25, "base_d_mm": 25, "game_system": system, "special_rules": [], "weapons": []}


@warning_ignore('unused_parameter')
func test_the_core_reads_no_brain_for_an_aofr_game(
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var core: Object = auto_free(ClassDB.instantiate("NmlCore"))
	core.set_repo_root(CoreAssets.root())
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(BRAIN.get_basename() + ".json"))
	assert_bool(bool(core.set_brain_onnx(FileAccess.get_file_as_bytes(BRAIN), str(meta.get("sha256", ""))))).is_true()
	for system in ["gf", "aofr", "aof"]:
		var head := {"profiles": {"u0": _profile(system)}, "knobs": {"rules_epoch": AiActRecorder.rules_epoch}}
		assert_bool(bool(core.set_game_header(head))).override_failure_message(str(core.last_error())).is_true()
		assert_str(str(core.header_digest().get("brain"))).override_failure_message(system + " game") \
			.is_equal("none" if system == "aofr" else "onnx")



## The record names the opponent the game ran, from the same routing: the shipped brain with its hash on a gf table, the
## hand leaf with no hash on an aofr table, marked as routed off (the start line reads the mark).
@warning_ignore('unused_parameter')
func test_an_aofr_record_names_the_hand_leaf_routed_off(
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var gf := _wired_solo("gf")
	assert_dict(gf.opponent_record("planner_v0", false)).is_equal({"engine": "erlkoenig", "id": "onnx", "hash": gf.shipped_brain_sha})
	assert_dict(_wired_solo("aofr").opponent_record("planner_v0", false)) \
		.is_equal({"engine": "erlkoenig", "id": "hand", "hash": "", "off_for_system": true})
