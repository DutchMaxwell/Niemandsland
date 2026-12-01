extends GdUnitTestSuite
## Shipped-base drift guard (lead ORDER 476c3390, step 1). The base an A/B runs
## against MUST equal the game's own shipped header knobs — the block
## tools/shipped_base_dump.gd emits from SoloDifficulty planner_v0 + SoloController
## ._apply_aifix + AiActRecorder._header_line, the same path the live core reads.
##
## RED today: point NML_BATCH_BASE at the hand copy prep_batch built
## (BB.cand.json + leaf_opener_only). It predates #1724 (table_fidelity) and #1728
## (breadth 128), so it is MISSING top_k 128 / horizon 3 and the eight
## table-fidelity keys — the failure message names every missing key. GREEN once
## prep_batch generates the base from the pinned commit's own game files.
##
## Run (heavy.sh, one suite):
##   NML_BATCH_BASE=<base.json> godot --headless --path . \
##     -s -d res://addons/gdUnit4/bin/GdUnitCmdTool.gd --ignoreHeadlessMode \
##     -a res://test/shipped_base_header_test.gd

const Dump := preload("res://tools/shipped_base_dump.gd")


func after_test() -> void:
	# shipped_knobs() stamps the aifix bundle through SoloController._apply_aifix, i.e. six planner
	# STATICS. Pin every one of them back: a shuffled run showed this suite leaving no_end_threat on
	# and act_recorder_mission_stamp_test then reading 'true' where it asserts the default 'false'.
	BattleSim._core_env = -1
	BattleSim.hero_fold = false
	AiMissionEval.eval_variant = 0
	AiPlanner.opener_by_finish = false
	AiPlanner.no_end_threat = false
	BattleSim.morale_by_probability = false
	BattleSim.reply_v2 = false
	BattleSim.reply_skip_activated = false
	BattleSim.reply_hold_gate = false


func _shipped() -> Dictionary:
	return Dump.shipped_knobs()


## The base file prep_batch actually built, compared key-for-key to the header.
func test_the_prep_base_equals_the_game_shipped_header() -> void:
	var path := OS.get_environment("NML_BATCH_BASE")
	if path.is_empty():
		# Lab-only drift check: CI has no prep base to compare; the second case pins the header itself.
		print("[shipped-base drift] skipped: NML_BATCH_BASE is not set (set it to the prep BATCH.base.json)")
		return
	var f := FileAccess.open(path, FileAccess.READ)
	assert_object(f).override_failure_message("cannot open NML_BATCH_BASE=%s" % path).is_not_null()
	if f == null:
		return
	var base: Dictionary = JSON.parse_string(f.get_line())
	f.close()
	var shipped := _shipped()
	var missing := []
	var extra := []
	var mismatch := []
	for k in shipped:
		if not base.has(k):
			missing.append(k)
		elif base[k] != shipped[k]:
			mismatch.append("%s base=%s shipped=%s" % [str(k), str(base[k]), str(shipped[k])])
	for k in base:
		if not shipped.has(k):
			extra.append(k)
	missing.sort()
	extra.sort()
	mismatch.sort()
	assert_bool(missing.is_empty()).override_failure_message(
		"base is MISSING %d shipped key(s): %s" % [missing.size(), str(missing)]).is_true()
	assert_bool(mismatch.is_empty()).override_failure_message(
		"base VALUE mismatch: %s" % str(mismatch)).is_true()
	assert_bool(extra.is_empty()).override_failure_message(
		"base has %d key(s) not in the shipped header: %s" % [extra.size(), str(extra)]).is_true()


## The shipped preset, pinned as ONE named bundle (core/nml-core/tests/fixtures/shipped_preset.json, which
## the Rust pin test reads too): the header a real game stamps equals it key for key. rules_epoch is left
## out (it follows the live epoch); the hero fold is set from the preset the way the game sets it.
func test_the_shipped_header_equals_the_pinned_preset() -> void:
	var f := FileAccess.open("res://core/nml-core/tests/fixtures/shipped_preset.json", FileAccess.READ)
	assert_object(f).override_failure_message("cannot open the pinned shipped preset").is_not_null()
	if f == null:
		return
	var pinned: Dictionary = JSON.parse_string(f.get_as_text())
	f.close()
	BattleSim.hero_fold = SoloDifficulty.for_grade("planner_v0").hero_fold
	var got := _shipped()
	got.erase("rules_epoch")
	var diff := []
	for k in pinned:
		if not got.has(k):
			diff.append("%s missing" % k)
		elif not _same(got[k], pinned[k]):
			diff.append("%s header=%s pinned=%s" % [k, str(got[k]), str(pinned[k])])
	for k in got:
		if not pinned.has(k):
			diff.append("%s not pinned" % k)
	diff.sort()
	assert_array(diff).override_failure_message("shipped header != pinned preset: %s" % str(diff)).is_empty()


## JSON reads every number back as a float; the header stamps ints and floats.
func _same(a: Variant, b: Variant) -> bool:
	if typeof(a) in [TYPE_INT, TYPE_FLOAT] and typeof(b) in [TYPE_INT, TYPE_FLOAT]:
		return float(a) == float(b)
	return a == b


## Documents the exact defect the hand copy carried (#1724/#1728): the shipped
## header stamps these keys and the hand copy never did. Fails loudly if the game
## ever stops stamping one, so a promotion can't silently run on a thinner base.
func test_the_shipped_header_carries_the_1724_1728_keys() -> void:
	var k := _shipped()
	assert_int(int(k.get("top_k", 0))).is_equal(128)
	assert_int(int(k.get("horizon", 0))).is_equal(3)
	assert_int(int(k.get("eval_variant", 0))).is_equal(4)
	for key in ["table_fidelity", "range_by_base_edge", "fire_in_range_only",
			"casualties_bearers_last", "hero_counts_in_size", "reply_threat_by_speed",
			"charge_needs_path", "fearless_roll_when_shaken"]:
		assert_bool(bool(k.get(key, false))).override_failure_message(
			"shipped header lost table-fidelity key %s" % key).is_true()


## Second mode (lead ORDER b16a8cbc): the base the eval actually RUNS is the shipped
## header MINUS a fixed allow-list of dropped keys, so guard the FILTERED base, not just
## the raw header. NML_BATCH_BASE_FILTERED=<prep base> is compared to header-minus-list;
## any OTHER missing/extra key = RED (a 7th drop fails). The 6 allowed drops, by reason:
const DROPPED_ALLOWLIST := {
	"brain_breadth": "class A: the core never reads it; redundant with top_k/horizon",
	"cond_ap": "class A: the core never reads it; a Godot-only constant",
	"table_fidelity": "class A: the core never reads it; it reads the individual fidelity keys",
	"dice": "harness-wins: the A/B harness sets the dice itself",
	"seat_mode": "harness-wins: the A/B harness sets the seat mode itself",
	"route_root": "harness-wins: the A/B harness sets route_root itself",
}


func test_the_filtered_base_equals_the_header_minus_the_allowlist() -> void:
	var path := OS.get_environment("NML_BATCH_BASE_FILTERED")
	if path.is_empty():
		print("[shipped-base drift] skipped: NML_BATCH_BASE_FILTERED is not set (set it to the prep base)")
		return
	var f := FileAccess.open(path, FileAccess.READ)
	assert_object(f).override_failure_message("cannot open NML_BATCH_BASE_FILTERED=%s" % path).is_not_null()
	if f == null:
		return
	var base: Dictionary = JSON.parse_string(f.get_line())
	f.close()
	var want := _shipped()
	for k in DROPPED_ALLOWLIST:
		want.erase(k)
	var missing := []
	var extra := []
	var mismatch := []
	for k in want:
		if not base.has(k):
			missing.append(k)
		elif base[k] != want[k]:
			mismatch.append("%s base=%s header=%s" % [str(k), str(base[k]), str(want[k])])
	for k in base:
		if not want.has(k):
			extra.append(k)
	missing.sort()
	extra.sort()
	mismatch.sort()
	assert_bool(missing.is_empty()).override_failure_message(
		"filtered base is MISSING %d non-allow-listed key(s): %s" % [missing.size(), str(missing)]).is_true()
	assert_bool(mismatch.is_empty()).override_failure_message(
		"filtered base VALUE mismatch: %s" % str(mismatch)).is_true()
	assert_bool(extra.is_empty()).override_failure_message(
		"filtered base has %d key(s) the header does not: %s" % [extra.size(), str(extra)]).is_true()


## Control (must be able to fail): a 7th dropped key is NOT allow-listed, so the diff
## must flag it. If this ever passes silently, the guard is blind to a real drift.
func test_a_seventh_dropped_key_is_flagged() -> void:
	var want := _shipped()
	for k in DROPPED_ALLOWLIST:
		want.erase(k)
	var base := want.duplicate()
	base.erase("top_k")
	var missing := []
	for k in want:
		if not base.has(k):
			missing.append(k)
	assert_bool(missing.has("top_k")).override_failure_message(
		"the guard would NOT flag a 7th dropped key (top_k)").is_true()
