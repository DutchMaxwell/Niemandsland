extends GdUnitTestSuite
## Compare live melee and morale runs with the committed table records.
## Faults planted in copies of the records must still fail the comparison.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	assert_bool(Harness.configure(_main)).override_failure_message(
		"the golden witness needs a live core activation table").is_true()


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func test_v2_keys_are_compared_and_a_v1_fixture_ignores_them() -> void:
	var got: Dictionary = await Harness.capture(_main, Harness.MELEE_FAMILY)   # the AI volley family has no runner left
	for c in got["cases"]:
		(c as Dictionary).erase("door")   # the strict compare's own mechanics (a door case is read by D-PAR1)
	var want: Dictionary = got.duplicate(true)
	want["schema"] = Harness.SCHEMA
	assert_array(Harness.compare(want, got)).override_failure_message(
		"a fresh capture must match its own copy").is_empty()
	# One slot of one model flips alive: exactly one difference, and it names the slots.
	var slot: Array = want["cases"][0]["final"][1]["slots"][0]
	slot[1] = not bool(slot[1])
	var slot_problems := Harness.compare(want, got)
	assert_int(slot_problems.size()).override_failure_message(
		"a changed slot went unnoticed or was reported more than once: %s" % str(slot_problems)).is_equal(1)
	assert_str("\n".join(slot_problems)).contains("model slots")
	slot[1] = not bool(slot[1])
	# The tray rng state after the exchange is part of the record.
	want["cases"][0]["rng"] = "1"
	var rng_problems := Harness.compare(want, got)
	assert_int(rng_problems.size()).override_failure_message(
		"a changed rng state went unnoticed: %s" % str(rng_problems)).is_equal(1)
	assert_str("\n".join(rng_problems)).contains("rng")
	# A changed registry provenance names the repin tool in the failure.
	var stale_registry: Dictionary = got.duplicate(true)
	stale_registry["provenance"]["registry_sha256"] = "0".repeat(64)
	var registry_problems := Harness.compare(stale_registry, got)
	assert_int(registry_problems.size()).override_failure_message(
		"a changed registry hash must be one difference: %s" % str(registry_problems)).is_equal(1)
	assert_str(str(registry_problems[0])).contains("tools/repin_goldens.py")
	# A v1 fixture has neither key: the same capture still matches it, and a changed count is still reported.
	var old: Dictionary = got.duplicate(true)
	old["schema"] = Harness.SCHEMA_V1
	for c in old["cases"]:
		(c as Dictionary).erase("rng")
		for row in c["final"]:
			(row as Dictionary).erase("slots")
	assert_array(Harness.compare(old, got)).override_failure_message(
		"a v1 fixture must compare on the v1 keys only").is_empty()
	old["cases"][0]["final"][1]["alive"] = int(old["cases"][0]["final"][1]["alive"]) + 1
	assert_int(Harness.compare(old, got).size()).is_equal(1)


func test_an_unknown_runner_is_an_error_case_not_a_crash() -> void:
	var rec: Dictionary = await Harness._run_case(_main, {"name": "x", "runner": "nope"}, 0)
	assert_str(str(rec.get("error", ""))).contains("unknown runner")


## M1 (one-core-melee): the melee grid runs through the AI charge door (the table's `_run_ai_melee` it was captured from is gone) and
## matches the frozen table record by D-PAR1: the dice, survivors, wounds and Shaken, and every rule name a fixture line says.
func test_the_melee_door_matches_the_frozen_table_record() -> void:
	var path := Harness.fixture_path(Harness.MELEE_FAMILY)
	var want := Harness.load_fixture(path)
	assert_bool(want.is_empty()).override_failure_message(
		"fixture missing: %s — capture it with --family melee" % path).is_false()
	var got: Dictionary = await Harness.capture(_main, Harness.MELEE_FAMILY)
	assert_bool((got["cases"] as Array).all(func(c: Dictionary) -> bool: return bool(c.get("door", false)))).is_true()
	var problems := Harness.compare(want, got)
	assert_array(problems).override_failure_message(
		"the door differs from the melee golden witness by D-PAR1 (%s):\n%s" % [
			Harness.describe_provenance(want, got), "\n".join(problems)]).is_empty()


## The D-PAR1 witness can fail: a planted dice difference (the record's tray RNG) and a planted rule name the door never says are each
## reported once; a reworded fixture line is not (wording is free).
func test_planted_melee_faults_are_reported_by_dpar1() -> void:
	var want := Harness.load_fixture(Harness.fixture_path(Harness.MELEE_FAMILY))
	assert_bool(want.is_empty()).override_failure_message("melee fixture missing").is_false()
	var got: Dictionary = await Harness.capture(_main, Harness.MELEE_FAMILY)
	var base := Harness.compare(want, got).size()
	want["cases"][0]["lines"][0] = "%s (reworded)" % str(want["cases"][0]["lines"][0])
	assert_int(Harness.compare(want, got).size()).override_failure_message("wording is free under D-PAR1").is_equal(base)
	want["cases"][0]["rng"] = "1"
	var dice := Harness.compare(want, got)
	assert_int(dice.size()).override_failure_message("a changed dice record went unnoticed").is_equal(base + 1)
	assert_str("\n".join(dice)).contains("RULE-UNEQUAL dice")
	(want["cases"][1]["lines"] as Array).append("COMBAT|Furious: planted")
	var named := Harness.compare(want, got)
	assert_str("\n".join(named)).override_failure_message("a fixture-only rule name went unnoticed").contains("LOG-MISSING Furious")

func test_the_morale_fixture_matches_the_old_table_path() -> void:
	var path := Harness.fixture_path(Harness.MORALE_FAMILY)
	var want := Harness.load_fixture(path)
	assert_bool(want.is_empty()).override_failure_message(
		"fixture missing: %s — capture it with --family morale" % path).is_false()
	var got: Dictionary = await Harness.capture(_main, Harness.MORALE_FAMILY)
	var problems := Harness.compare(want, got)
	assert_array(problems).override_failure_message(
		"morale differs from its frozen table record (%s):
%s" % [
			Harness.describe_provenance(want, got), "
".join(problems)]).is_empty()


func test_a_planted_morale_fixture_line_is_reported() -> void:
	var want := Harness.load_fixture(Harness.fixture_path(Harness.MORALE_FAMILY))
	assert_bool(want.is_empty()).override_failure_message("morale fixture missing").is_false()
	var got: Dictionary = await Harness.capture(_main, Harness.MORALE_FAMILY)
	want["cases"][0]["lines"][0] = "%s (planted)" % str(want["cases"][0]["lines"][0])
	var problems := Harness.compare(want, got)
	assert_int(problems.size()).override_failure_message(
		"a changed morale fixture line went unnoticed — the witness cannot fail").is_equal(1)
	assert_str(str(problems[0])).contains("planted")


## The melee shapes: the player's charge replays through the human charge door and compares by D-PAR1; the single-function rows are frozen.
func test_the_melee_shapes_fixture_matches_the_human_charge_door() -> void:
	var want := Harness.load_fixture(Harness.fixture_path(Harness.MELEE_SHAPES_FAMILY))
	assert_bool(want.is_empty()).override_failure_message(
		"fixture missing: %s" % Harness.MELEE_SHAPES_FIXTURE_PATH).is_false()
	var got: Dictionary = await Harness.capture(_main, Harness.MELEE_SHAPES_FAMILY)
	assert_int((got["cases"] as Array).size()).is_equal(Harness.SEEDS.size())
	var problems := Harness.compare(want, got, true)
	assert_array(problems).override_failure_message("melee-shapes witness differs (%s):\n%s" % [
		Harness.describe_provenance(want, got), "\n".join(problems)]).is_empty()
	# planted: one recorded wound of the defender in a copy of the fixture, and the compare names exactly that case
	var planted := want.duplicate(true)
	for c in planted["cases"]:
		if str(c["scenario"]) == "human_charge" and int(c["seed"]) == int(Harness.SEEDS[0]):
			c["final"][0]["wounds"] = int(c["final"][0]["wounds"]) - 1
	var found := Harness.compare(planted, got, true)
	assert_int(found.size()).override_failure_message("a changed wound went unnoticed - the witness cannot fail: %s" % str(found)).is_equal(1)
	assert_str("\n".join(found)).contains("human_charge:%d" % int(Harness.SEEDS[0]))

