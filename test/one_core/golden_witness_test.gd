extends GdUnitTestSuite
## P4.0-10 — the golden witness must notice when the OLD table path changes.
##
## CI half of test/one_core/golden_witness.gd: boots the real main.tscn with the one-core kill switch OFF and compares
## the shooting-volley, melee and morale grids against their committed fixtures. Each family also plants one changed
## line in a copy of its fixture and asserts the comparator reports it — the fixture set can fail, it is not a
## snapshot that would accept anything.
##
## Regenerate the fixture ONLY after an intended, owned table change: --capture (see the CLI header), then review
## the diff line by line. A red here means the table's volley result moved without its replacement being recorded.
##
## PLAN_FIRST_DELETION 34 FT-C6: the AI-volley families (shoot, Dangerous, mixed kit, move-through, the AI split)
## are no longer captured from the table (its AI resolver retires at step 31); their fixtures stay as the core's
## goldens; the human_split witness stays until step 36.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _saved_flag: String


func before_test() -> void:
	BattleSim._core_env = 0   # P4.D-66: pinned to the GDScript AI; with the core up the shipped brain and the Rust search decide
	# The kill switch is process-wide (and CoreActivation caches it once): remember the value so every later suite
	# runs under the setting it expects.
	_saved_flag = OS.get_environment("NML_ONE_CORE_ACTIVATION")
	OS.set_environment("NML_ONE_CORE_ACTIVATION", "0")
	CoreActivation._env = -1
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	assert_bool(Harness.configure(_main)).override_failure_message(
		"the kill switch is on: this suite must run the old table path").is_true()


func after_test() -> void:
	BattleSim._core_env = -1
	OS.set_environment("NML_ONE_CORE_ACTIVATION", _saved_flag)
	CoreActivation._env = -1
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
		"the old table path no longer matches its morale golden witness (%s):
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


## The melee shapes: the table runners still in main.gd compare strictly; the AI charge case runs through the door and compares by D-PAR1.
func test_the_melee_shapes_fixture_matches_the_old_table_path() -> void:
	var want := Harness.load_fixture(Harness.fixture_path(Harness.MELEE_SHAPES_FAMILY))
	assert_bool(want.is_empty()).override_failure_message(
		"fixture missing: %s - capture it with --family melee_shapes" % Harness.MELEE_SHAPES_FIXTURE_PATH).is_false()
	var got: Dictionary = await Harness.capture(_main, Harness.MELEE_SHAPES_FAMILY)
	var problems := Harness.compare(want, got)
	assert_array(problems).override_failure_message("melee-shapes witness differs (%s):\n%s" % [
		Harness.describe_provenance(want, got), "\n".join(problems)]).is_empty()


func test_a_planted_melee_shapes_fixture_line_is_reported() -> void:
	var want := Harness.load_fixture(Harness.fixture_path(Harness.MELEE_SHAPES_FAMILY))
	assert_bool(want.is_empty()).override_failure_message("melee-shapes fixture missing").is_false()
	var got: Dictionary = await Harness.capture(_main, Harness.MELEE_SHAPES_FAMILY)
	want["cases"][0]["lines"][0] = "%s (planted)" % str(want["cases"][0]["lines"][0])
	var problems := Harness.compare(want, got)
	assert_int(problems.size()).override_failure_message(
		"a changed melee-shapes line went unnoticed - the witness cannot fail").is_equal(1)
	assert_str("\n".join(problems)).contains("planted")
