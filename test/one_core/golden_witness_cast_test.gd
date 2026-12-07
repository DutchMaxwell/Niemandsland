extends GdUnitTestSuite
## CC-2 / one-core-cast K2 - the golden witness of AI casts through the rules core (`CoreActivation.run_casts`).
##
## The frozen fixtures `golden_cast_damage.json` (24 cases) and `golden_cast_effects.json` (26 cases) use inline test
## spells and are replayed roll-for-roll and line-for-line in Rust (`nml-core` `activation::tests`). This suite replays
## `golden_cast_more.json` (105 cases of real GF and AoF book spells: Deadly, model target, Blast, two targets, Hazardous,
## Pierce, Smash, Demolish, Scourge, Armor, Shielded, Fortified, Guarded, live debuff, joined-hero caster, two casters,
## Spell Conduit, beat chain, Surprise chain, moved caster, Dangerous first, AoF spells) through `CoreActivation.run_casts`
## and compares every non-`ruled` case against the frozen fixture under D-PAR1 while positively checking the core's rules
## on the four `ruled` rows (`pierce`, `pierce_ward`, `smash`, `demolish`). Each fault the witness must notice is planted
## in a copy of the fixture so the compare is proven to fail, not assumed to.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")

## One capture per family serves the whole suite (static: it outlives the per-test suite instance).
static var _captured: Dictionary = {}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	BattleSim._core_env = 0   # pinned to the GDScript AI: the witness checks the cast resolver, not net picks
	CoreActivation._env = 1
	CoreActivation.cast_sub_refusals = 0
	CoreActivation.cast_sub_reasons = []
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	BattleSim._core_env = -1
	if _main != null:
		CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func after() -> void:
	_captured = {}   # a later run in the same process records again


func _fixture(family: String) -> Dictionary:
	var want := Harness.load_fixture(Harness.fixture_path(family))
	assert_bool(want.is_empty()).override_failure_message(
		"fixture missing: %s" % Harness.fixture_path(family)).is_false()
	return want


func _capture(family: String) -> Dictionary:
	if not _captured.has(family):
		_captured[family] = await Harness.capture(_main, family)
	return _captured[family]


func _case(fixture: Dictionary, scenario: String, seed: int) -> Dictionary:
	for c in fixture.get("cases", []):
		if str(c["scenario"]) == scenario and int(c["seed"]) == seed:
			return c
	return {}


func _cases(fixture: Dictionary, scenario: String) -> Array:
	return (fixture.get("cases", []) as Array).filter(func(c: Variant) -> bool: return str((c as Dictionary)["scenario"]) == scenario)


func _text(c: Dictionary) -> String:
	return "\n".join(c["lines"])


## one-core-cast K2: every case of `golden_cast_more.json` resolves in the rules core (`cast_sub_refusals == 0`); every
## non-`ruled` case matches the frozen table fixture under D-PAR1; the four `ruled` rows (`pierce`, `pierce_ward`,
## `smash`, `demolish`) positively show the rules the table dropped.
func test_the_cast_more_fixture_matches_the_core(timeout := 900000) -> void:
	var want := _fixture(Harness.CAST_MORE_FAMILY)
	var got: Dictionary = await _capture(Harness.CAST_MORE_FAMILY)
	assert_int(CoreActivation.cast_sub_refusals).override_failure_message(
		"core refused cast_more rows: %s" % str(CoreActivation.cast_sub_reasons)).is_equal(0)
	var problems := Harness.compare_cast(want, got)
	assert_array(problems).override_failure_message("cast_more witness differs (%s):\n%s" % [
		Harness.describe_provenance(want, got), "\n".join(problems.slice(0, 10))]).is_empty()
	# The four `ruled` rows: verify the core resolves Pierce, Smash and Demolish per rule data.
	var p0 := _text(_case(got, "pierce", 0))
	assert_str(p0).contains("Pierce +1 AP (over half range)")
	assert_str(p0).contains("Foe saves on 6+ (Def 4+, AP 2)")
	var pw0 := _text(_case(got, "pierce_ward", 0))
	assert_str(pw0).contains("Pierce: Death Bolt ignores Hex +1")
	assert_str(pw0).contains("Foe saves on 5+ (Def 4+, AP 1)")
	assert_str(pw0).not_contains("+1 defense vs spell damage — Hex")
	var sm0 := _text(_case(got, "smash", 0))
	assert_str(sm0).contains("Smash — Bane over half range")
	assert_str(sm0).contains("Smash: Foe re-rolls")
	var dm0 := _text(_case(got, "demolish", 0))
	assert_str(dm0).contains("Cover does not apply to spell damage")
	assert_str(dm0).contains("Demolish +1 AP (near terrain)")
	assert_str(dm0).contains("Foe saves on 5+ (Def 4+, AP 1)")


## Planted faults in `cast_more`: a changed line, roll leg, buff spell record, or wound is each reported alone.
func test_planted_faults_in_the_cast_more_fixture_are_each_reported(timeout := 900000) -> void:
	var want := _fixture(Harness.CAST_MORE_FAMILY)
	var got: Dictionary = await _capture(Harness.CAST_MORE_FAMILY)
	assert_array(Harness.compare_cast(want, got)).override_failure_message(
		"a fresh capture must match the fixture before a fault is planted").is_empty()
	# 1. a battle-log line
	var a := want.duplicate(true)
	var c0 := _case(a, "deadly", 0)
	c0["lines"][0] = "%s (planted)" % str(c0["lines"][0])
	var pa := Harness.compare_cast(a, got)
	assert_int(pa.size()).override_failure_message("a changed log line went unnoticed: %s" % str(pa)).is_equal(1)
	assert_str("\n".join(pa)).contains("planted")
	# 2. the leg of the cast die
	var b := want.duplicate(true)
	var c1 := _case(b, "armor", 0)
	c1["extra"]["rolls"][0] = str(c1["extra"]["rolls"][0]).replace("cast|", "spell|")
	var pb := Harness.compare_cast(b, got)
	assert_int(pb.size()).override_failure_message("a changed roll leg went unnoticed: %s" % str(pb)).is_equal(1)
	assert_str("\n".join(pb)).contains("armor:0")
	# 3. a spell record the buff left behind
	var c := want.duplicate(true)
	var buff := _case(c, "aof_buff", 0)
	buff["extra"]["mods"][0][1] = []
	var pc := Harness.compare_cast(c, got)
	assert_int(pc.size()).override_failure_message("a missing spell record went unnoticed: %s" % str(pc)).is_equal(1)
	assert_str("\n".join(pc)).contains("aof_buff:0")
	# 4. a wound count
	var d := want.duplicate(true)
	var hurt := _case(d, "shielded", 0)
	hurt["final"][1]["wounds"] = int(hurt["final"][1]["wounds"]) + 1
	var pd := Harness.compare_cast(d, got)
	assert_int(pd.size()).override_failure_message("a changed wound count went unnoticed: %s" % str(pd)).is_equal(1)
	assert_str("\n".join(pd)).contains("shielded:0")


## The fixtures must show what their scenarios name. A witness whose cast never fails, whose morale test never runs or whose
## buff leaves no record would stay green while the rule it claims to pin changed - these checks read the committed recordings.
func test_the_recordings_exercise_what_the_scenarios_name() -> void:
	var dmg := _fixture(Harness.CAST_DAMAGE_FAMILY)
	var eff := _fixture(Harness.CAST_EFFECTS_FAMILY)
	# The roll stream: the cast die is the first roll and the `cast` leg; everything the effect rolls is the `spell` leg.
	for c in (dmg["cases"] as Array) + (eff["cases"] as Array):
		var rolls: Array = c["extra"]["rolls"]
		var key := "%s:%d" % [str(c["scenario"]), int(c["seed"])]
		if str(c["scenario"]) == "fizzle":
			assert_array(rolls).override_failure_message("%s: a fizzle rolls no die" % key).is_empty()
			continue
		assert_str(str(rolls[0])).override_failure_message("%s: the first roll is the cast die" % key).starts_with("cast|attack|1x")
		for r in rolls.slice(1):
			assert_str(str(r)).override_failure_message("%s: every roll after the die is the spell leg" % key).starts_with("spell|")
	# Damage: saves, a kill, morale held and failed, and a cast that fails before any save.
	var shaken := 0
	var held := 0
	var failed := 0
	var wiped := 0
	for c in dmg["cases"]:
		var text := _text(c)
		if text.contains("FAILED"):
			failed += 1
			assert_str(text).override_failure_message("%s:%d: a failed cast rolls no save" % [c["scenario"], c["seed"]]).not_contains("defends")
		if text.contains("passes morale"):
			held += 1
		if text.contains("fails morale"):
			shaken += 1
		if str(c["scenario"]) == "bolt_kill" and text.contains("destroyed"):
			wiped += 1
			assert_str(text).override_failure_message("a destroyed unit tests no morale").not_contains("morale")
	assert_int(failed).override_failure_message("no failed cast in the damage grid").is_greater(0)
	assert_int(held).override_failure_message("no morale test held after a spell").is_greater(0)
	assert_int(shaken).override_failure_message("no morale test failed after a spell").is_greater(0)
	assert_int(wiped).override_failure_message("bolt_kill never destroyed the foe").is_greater(0)
	# Effects: the buff and debuff leave their records and tokens, a failed cast leaves none, a fizzle is one line, the
	# boosted cast states its spend and needs 3+, the once-mod is stated and spent.
	var low_fail := 0   # a failed 4+ cast whose die was a 2 or a 3 (not only the natural 1)
	for c in eff["cases"]:
		var name := str(c["scenario"])
		var key := "%s:%d" % [name, int(c["seed"])]
		var text := _text(c)
		var ok := text.contains("SUCCESS")
		var mods: Array = c["extra"]["mods"]
		match name:
			"buff_self", "boost_interference", "casting_once":
				assert_int((mods[0][1] as Array).size()).override_failure_message("%s: the buff record" % key).is_equal(1 if ok else 0)
				assert_int((mods[0][2] as Array).size()).override_failure_message("%s: the buff token" % key).is_equal(1 if ok else 0)
			"debuff_foe":
				assert_int((mods[1][1] as Array).size()).override_failure_message("%s: the debuff record" % key).is_equal(1 if ok else 0)
		if name == "boost_interference":
			assert_str(text).override_failure_message(key).contains("needs 3+ (2 tokens, +2 boost, -1 interference)")
		if name == "casting_once":
			assert_str(text).override_failure_message(key).contains("+1 to casting rolls (Focus +1)")
			if ok:
				assert_str(text).override_failure_message(key).contains("\"Focus\" on Mystic is consumed")
		if name == "fizzle":
			assert_int((c["lines"] as Array).size()).override_failure_message(key).is_equal(1)
			assert_str(text).contains("fizzles")
		if name == "buff_self" and not ok:
			var die := int(str(c["extra"]["rolls"][0]).split("|")[-1])
			low_fail += 1 if die in [2, 3] else 0
	assert_int(low_fail).override_failure_message("no failed cast with a die of 2 or 3").is_greater(0)


## CC-2b / K2: an edit planted in ANY non-ruled case of the widened grid is reported alone and by that case's name. The planted
## fact rotates over a battle-log line, a unit's wounds and the cast die's leg, so every compared field is shown to fail somewhere.
func test_a_planted_edit_in_any_widened_case_is_reported(timeout := 900000) -> void:
	var want := _fixture(Harness.CAST_MORE_FAMILY)
	var got: Dictionary = await _capture(Harness.CAST_MORE_FAMILY)
	assert_array(Harness.compare_cast(want, got)).override_failure_message("a fresh capture must match first").is_empty()
	var missed: Array = []
	for i in (want["cases"] as Array).size():
		if (want["cases"][i] as Dictionary).has("ruled"):
			continue
		var bad := want.duplicate(true)
		var c: Dictionary = bad["cases"][i]
		var key := "%s:%d:" % [str(c["scenario"]), int(c["seed"])]
		match i % 3:
			0:
				c["lines"][-1] = "%s (planted)" % str(c["lines"][-1])
			1:
				c["final"][-1]["wounds"] = int(c["final"][-1]["wounds"]) + 1
			2:
				c["extra"]["rolls"][0] = str(c["extra"]["rolls"][0]).replace("cast|", "spell|")
		var p := Harness.compare_cast(bad, got)
		if p.size() != 1 or not str(p[0]).begins_with(key):
			missed.append("%s plant %d -> %s" % [key, i % 3, str(p)])
	assert_array(missed).override_failure_message("planted edits not reported alone:\n%s" % "\n".join(missed)).is_empty()


## CC-2b: what each widened row records (one-core-cast K1.5 adds eight rows: four AI-body shapes and four AoF spells; the
## dangerous_first row must show the test's wound on its Tough(3) caster). Thirteen rows show the rule they name on at least one seed (in their lines or roll
## stream). Five rows cannot, because the table has no step for their rule on the spell path, so the check names what they
## do record, in a way that can fail:
## - pierce, pierce_ward, smash, demolish (`ruled`): the table drops the rule, so each row shows the dropped effect where
##   the rule would change the result (the save stays at the spell's own AP(1) at 10" of 12"; the foe's +1 Defense record
##   still counts and no Pierce line is written; a save 6 stands without a re-roll; the save in a forest stays 4+), and its
##   book spell must carry the rule (dropping the rule from the spell leaves the recording unchanged; this check sees it).
## - model_target: without Blast the table resolves a model target exactly like a unit target, so the row records the
##   result's shape (two AP(1) hits) and the check is only that its book spell targets a model.
## Also: the Hazardous row wipes its caster at least once, the conduit row passes a cast die of 3 (the 4+ base fails it),
## and exactly the four ruled rows carry the overlay.
func test_the_widened_rows_exercise_what_they_name() -> void:
	var more := _fixture(Harness.CAST_MORE_FAMILY)
	var needs := {"deadly": "Deadly(3): ", "blast": "spell|defense|6x4+",
		"two_targets": "AI (Foe2) defends", "hazardous": "trigger roll", "scourge": "phantom wounds",
		"armor": "has Armor(4): counts as Defense 4+", "shielded": "Shielded does not apply to spell damage",
		"fortified": "Fortified: Foe takes the hits at AP(1)", "guarded": "Guarded does not apply to spell damage",
		"hexed": "-1 defense vs spell damage — Hex", "hero_caster": "cast|attack|1x2+|AI (Seer)",
		"two_casters": "Seer casts Terror Seeker", "conduit": "Mystic casts on 3+ (base 4+)",
		# one-core-cast K1.5: the AI-body rows (the cast leg is the plain one) and the AoF family
		"beat_chain": "spell|defense|6x6+", "surprise_chain": "spell|defense|6x6+", "moved": "spell|defense|6x6+",
		"dangerous_first": "spell|defense|6x6+", "aof_blast": "spell|defense|6x4+", "aof_bane": "spell|defense|3x4+",
		"aof_debuff": "attackers get +1 to hit against it", "aof_buff": "grants Counter in Melee"}
	# The rule the recording cannot show, which the row's book spell must carry (the target kind for the model target).
	var carries := {"pierce": "Pierce", "pierce_ward": "Pierce", "smash": "Smash", "demolish": "Demolish", "model_target": "model"}
	var shown := {}
	var ruled := {}
	var wiped := 0
	var hurt := 0   # K1.5: the Dangerous test before the cast wounded the Tough(3) caster
	var flipped := 0
	for c in more["cases"]:
		var name := str(c["scenario"])
		var text := _text(c)
		var rolls: Array = c["extra"]["rolls"]
		if needs.has(name) and (text + "\n" + "\n".join(rolls)).contains(str(needs[name])):
			shown[name] = true
		if carries.has(name) and _records_the_drop(name, text, rolls):
			shown[name] = true
		if c.has("ruled"):
			ruled[name] = true
		if name == "hazardous" and int(c["final"][0]["alive"]) == 0:
			wiped += 1
		if name == "dangerous_first" and int(c["final"][0]["wounds"]) < 3:
			hurt += 1
		if name == "conduit" and str(rolls[0]).ends_with("|3") and text.contains("cast roll 3 vs 3+ — SUCCESS"):
			flipped += 1
	var unshown: Array = (needs.keys() + carries.keys()).filter(func(k: Variant) -> bool: return not shown.has(k))
	assert_array(unshown).override_failure_message("rows that never show what they record: %s" % str(unshown)).is_empty()
	var missing: Array = []
	for sc in Harness.cast_more_scenarios():
		var row := str(sc["name"])
		if not carries.has(row):
			continue
		var entry := SpellsRegistry.entry_for(Harness.REGISTRY_SYSTEM, str(sc["caster"]["faction_folder"]), str(sc["spell_name"]))
		var has_it := false
		if row == "model_target":
			has_it = str((entry.get("target", {}) as Dictionary).get("kind", "")) == "model"
		else:
			has_it = ((entry.get("effect", {}) as Dictionary).get("weapon_rules", []) as Array).has(carries[row])
		if not has_it:
			missing.append("%s: %s lacks %s" % [row, str(sc["spell_name"]), carries[row]])
	assert_array(missing).override_failure_message("book spells without the row's rule:\n%s" % "\n".join(missing)).is_empty()
	assert_array(ruled.keys()).contains_exactly_in_any_order(["pierce", "pierce_ward", "smash", "demolish"])
	assert_int(wiped).override_failure_message("the Hazardous row never wiped its caster").is_greater(0)
	assert_int(hurt).override_failure_message("the dangerous_first row never paid a wounding test").is_greater(0)
	assert_int(flipped).override_failure_message("the conduit row never passed a cast die of 3").is_greater(0)


## One case of a row whose rule the table's spell path cannot show: true when it records the effect the table leaves out.
func _records_the_drop(row: String, text: String, rolls: Array) -> bool:
	var saves := rolls.filter(func(x: Variant) -> bool: return str(x).begins_with("spell|defense|"))
	match row:
		"pierce":   # at 10" of 12" Pierce's AP+1 is not added: the save stays at the spell's own AP(1)
			return text.contains("Foe saves on 5+ (Def 4+, AP 1)") and not text.contains("Pierce")
		"pierce_ward":   # the foe's +1 Defense record still counts, though Pierce ignores positive modifiers
			return text.contains("+1 defense vs spell damage — Hex") and not text.contains("Pierce")
		"smash":   # a save 6 stands without the re-roll Smash asks for over half range
			return saves.size() == 1 and str(saves[0]).split("|")[-1].split(",").has("6")
		"demolish":   # in a forest the save stays 4+ without Demolish's AP+1
			return text.contains("Cover does not apply to spell damage") and ("\n%s\n" % text).contains("\nCOMBAT|Foe saves on 4+\n")
		"model_target":   # the result's shape only: two AP(1) hits saved at 5+, the same as at a unit
			return saves.size() == 1 and str(saves[0]).begins_with("spell|defense|2x5+")
	return false
