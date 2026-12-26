extends GdUnitTestSuite
## Unit tests for SpielschuleLessons: S-01's six steps, and the guarantees LessonRunner relies on
## (every step has text and a check, every check name is real, an unknown chapter yields no steps).


func test_aof_ambush_instructions() -> void:
	var steps := SpielschuleLessons.steps_for("P-AOF-AMBUSH")
	var order := steps.map(func(step: Dictionary) -> String: return step.id)
	assert_array(order).is_equal(["reserve", "ordinary", "opening", "offer", "warning", "landing", "arrival", "later", "contest"])
	var cues := [
		["Pterodactyl Riders", "Ambush tray", "Start Deployment", "Roll off"],
		["Geckos", "enemy Geckos", "Retry"],
		["round one", "round two", "before the first activation"],
		["first", "one unit", "enemy Pterodactyl Riders", "keep waiting", "next round"],
		["exactly 9\"", "warning", "Retry"],
		["more than 9\"", "every enemy", "Scouts", "Unit placed"],
		["within 3\"", "cannot seize or contest", "neutral"],
		["next round", "seize"],
		["replay", "moves", "seizes", "next round", "neutral"],
	]
	for i in steps.size():
		for cue in cues[i]:
			assert_str(steps[i].text).contains(cue)


func test_s01_has_six_steps() -> void:
	assert_array(SpielschuleLessons.steps_for("S-01")).has_size(6)


func test_first_camera_drag_starts_on_empty_ground() -> void:
	var first: Dictionary = SpielschuleLessons.steps_for("S-01")[0]
	assert_str(first.id).is_equal("camera_turn")
	assert_str(first.text).contains("empty ground")


func test_movement_prompts_locate_the_controls_in_dice() -> void:
	var modes := {"advance_alpha": "Advance", "rush_bravo": "Rush", "charge": "Charge",
		"move_forest": "Advance", "left_marker": "Rush"}
	for chapter in ["S-04", "S-06", "S-08", "S-09"]:
		for step in SpielschuleLessons.steps_for(chapter):
			if modes.has(step.id):
				assert_str(step.text).contains("Dice")
				assert_str(step.text).contains("Movement")
				assert_str(step.text).contains(modes[step.id])
				modes.erase(step.id)
	assert_dict(modes).is_empty()


func test_prompts_identify_both_squads_by_their_opening_sides() -> void:
	for chapter in Spielschule.chapters():
		var scenario = JSON.parse_string(FileAccess.get_file_as_string(chapter.scenario))
		var tags: Array = scenario.game_units.map(func(unit): return unit.unit_properties.get("lesson_tag", ""))
		if not (tags.has("alpha") and tags.has("bravo")):
			continue
		for step in SpielschuleLessons.steps_for(chapter.id):
			for squad in ["Alpha Squad", "Bravo Squad"]:
				if squad in step.text:
					var side := "left" if squad == "Alpha Squad" else "right"
					assert_str(step.text).override_failure_message("%s %s needs the starting side of %s" % [
						chapter.id, step.id, squad]).contains("%s (starts on the %s)" % [squad, side])


func test_aof_scout_instructions() -> void:
	var steps := SpielschuleLessons.steps_for("P-AOF-SCOUT")
	var order := steps.map(func(step: Dictionary) -> String: return step.id)
	assert_array(order).is_equal(["reserve", "ordinary", "order", "warning", "formation", "enemy", "scoring"])
	var cues := [
		["Chameleons", "Scout tray", "Start Deployment", "Roll off"],
		["Geckos", "enemy Geckos", "Retry"],
		["ordinary deployment", "before the first activation", "roll-off winner", "one unit", "enemy Chameleons"],
		["rear base", "beyond 9\"", "warning", "Retry"],
		["every base", "within 9\"", "deployment zone", "boundary"],
		["more than 9\"", "non-Scout", "enemy Geckos", "enemy Chameleons", "Scouts", "exempt"],
		["Unit placed", "within 3\"", "round one", "seize"],
	]
	for i in steps.size():
		for cue in cues[i]:
			assert_str(steps[i].text).contains(cue)


func test_s02_has_three_steps() -> void:
	var steps := SpielschuleLessons.steps_for("S-02")
	assert_array(steps).has_size(3)
	assert_str(steps[0].id).is_equal("terrain_piece")
	assert_str(steps[0].text).is_equal("Turn on Terrain Mode and add at least three pieces of scenery, including a forest. For each piece, pick it from the shelf, click Place, then drag it into position.")


func test_s03_has_four_steps() -> void:
	assert_array(SpielschuleLessons.steps_for("S-03")).has_size(4)


func test_every_step_has_text_and_at_least_one_check() -> void:
	for chapter_id in ["S-01", "S-02", "S-03", "S-04", "S-05", "S-06", "S-07", "S-08", "S-SPELL", "S-09", "S-10"]:
		for step in SpielschuleLessons.steps_for(chapter_id):
			assert_str(String(step.get("text", ""))).is_not_empty()
			var checks: Array = step.get("all", [])
			assert_bool(checks.size() >= 1).is_true()


func test_every_check_name_is_known_to_lesson_checks() -> void:
	for chapter_id in ["S-01", "S-02", "S-03", "S-04", "S-05", "S-06", "S-07", "S-08", "S-SPELL", "S-09", "S-10"]:
		for step in SpielschuleLessons.steps_for(chapter_id):
			for entry in step.get("all", []):
				var check_name := String(entry.get("check", ""))
				assert_bool(LessonChecks.KNOWN.has(check_name)) \
					.override_failure_message("'%s' is not a known LessonChecks check" % check_name) \
					.is_true()


func test_gf_ambush_instructions() -> void:
	var steps := SpielschuleLessons.steps_for("P-GF-AMBUSH")
	var order := steps.map(func(step: Dictionary) -> String: return step.id)
	assert_array(order).is_equal(["reserve", "ordinary", "opening", "offer", "warning", "landing", "arrival", "later", "contest"])
	var cues := [
		["Destroyers", "Ambush tray", "Start Deployment", "Roll off"],
		["Battle Brothers", "enemy Warriors", "Retry"],
		["round one", "round two", "before the first activation"],
		["first", "one unit", "enemy Guardians", "keep waiting", "next round"],
		["exactly 9\"", "warning", "Retry"],
		["more than 9\"", "every enemy", "Scouts", "Unit placed"],
		["within 3\"", "cannot seize or contest", "neutral"],
		["next round", "seize"],
		["replay", "moves", "seizes", "next round", "neutral"],
	]
	for i in steps.size():
		for cue in cues[i]:
			assert_str(steps[i].text).contains(cue)


func test_unknown_chapter_has_no_steps() -> void:
	assert_array(SpielschuleLessons.steps_for("S-99")).is_empty()


func test_step_texts_never_leak_lesson_tags() -> void:
	# The player sees unit names, not lesson tags (chapter 1 sets the tone: "one of your models").
	# A stamped display name like "Alpha Squad" is fine; the bare tag is not. The rule words
	# "Shaken"/"Tough(3)" are capitalised game terms and are allowed — only the bare lowercase tag
	# would be a leak, so the second check is case-sensitive.
	var leak := RegEx.create_from_string("(?i)\\b(?:alpha|bravo|far|target)\\b(?! squad)")
	var bare_tag := RegEx.create_from_string("\\b(?:shaken|tough)\\b")
	for chapter_id in ["S-01", "S-02", "S-03", "S-04", "S-05", "S-06", "S-07", "S-08", "S-SPELL", "S-09", "S-10"]:
		for step in SpielschuleLessons.steps_for(chapter_id):
			var text := String(step.get("text", ""))
			assert_bool(leak.search(text) != null) \
				.override_failure_message("%s step '%s' leaks a lesson tag: %s" % [
					chapter_id, step.get("id", ""), text]) \
				.is_false()
			assert_bool(bare_tag.search(text) != null) \
				.override_failure_message("%s step '%s' leaks a bare tag: %s" % [
					chapter_id, step.get("id", ""), text]) \
				.is_false()


func test_gf_scout_instructions() -> void:
	var steps := SpielschuleLessons.steps_for("P-GF-SCOUT")
	var order := steps.map(func(step: Dictionary) -> String: return step.id)
	assert_array(order).is_equal(["reserve", "ordinary", "order", "warning", "formation", "enemy", "scoring"])
	var cues := [
		["Pathfinders", "Scout tray", "Start Deployment", "Roll off"],
		["Battle Brothers", "enemy Warriors", "Retry"],
		["ordinary deployment", "before the first activation", "roll-off winner", "one unit", "enemy Destroyer Snakes"],
		["rear base", "beyond 9\"", "warning", "Retry"],
		["every base", "within 9\"", "deployment zone", "boundary"],
		["more than 9\"", "non-Scout", "enemy Warriors", "enemy Destroyer Snakes", "Scouts", "exempt"],
		["Unit placed", "within 3\"", "round one", "seize"],
	]
	for i in steps.size():
		for cue in cues[i]:
			assert_str(steps[i].text).contains(cue)


func test_s01_ai_mode_is_none() -> void:
	assert_str(SpielschuleLessons.ai_mode("S-01")).is_equal("none")


func test_s02_ai_mode_is_none() -> void:
	assert_str(SpielschuleLessons.ai_mode("S-02")).is_equal("none")


func test_s03_ai_mode_is_none() -> void:
	assert_str(SpielschuleLessons.ai_mode("S-03")).is_equal("none")


func test_s04_has_eight_steps_and_holds_the_ai() -> void:
	assert_array(SpielschuleLessons.steps_for("S-04")).has_size(8)
	assert_str(SpielschuleLessons.ai_mode("S-04")).is_equal("hold")


func test_s05_has_five_steps_and_holds_the_ai() -> void:
	assert_array(SpielschuleLessons.steps_for("S-05")).has_size(5)
	assert_str(SpielschuleLessons.ai_mode("S-05")).is_equal("hold")


func test_melee_wrap_up_explains_separation_and_the_optional_survivor_move() -> void:
	var last: Dictionary = SpielschuleLessons.steps_for("S-06").back()
	assert_str(last.id).is_equal("consolidate")
	assert_str(last.text).contains("chargers move back until the squads are 1\" apart, if possible")
	assert_str(last.text).contains("survivor may move up to 3\"")
	assert_str(last.text).contains("Battle Log")


func test_melee_fight_step_names_the_last_move_keys() -> void:
	var text := ""
	for step in SpielschuleLessons.steps_for("S-06"):
		if str(step.get("id", "")) == "fight":
			text = str(step.get("text", ""))
	assert_str(text).contains("Enter")
	assert_str(text).contains("Esc")


func test_s03_deploy_step_names_the_blue_strip() -> void:
	var text := ""
	for step in SpielschuleLessons.steps_for("S-03"):
		if str(step.get("id", "")) == "deploy":
			text = str(step.get("text", ""))
	assert_str(text).contains("blue")
	assert_str(text).not_contains("your side")


func test_spell_cast_step_names_advanced_sight_and_the_archivist_has_two_tokens() -> void:
	var text := ""
	for step in SpielschuleLessons.steps_for("S-SPELL"):
		if str(step.get("id", "")) == "cast":
			text = str(step.get("text", ""))
	assert_str(text).contains("Advanced Sight")
	var scenario: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
		Spielschule.chapter("S-SPELL").scenario))
	var archivist: GameUnit = null
	for entry in scenario.get("game_units", []):
		if str((entry as Dictionary).get("unit_properties", {}).get("lesson_tag", "")) == "alpha":
			archivist = GameUnit.from_dict(entry)
	assert_object(archivist).is_not_null()
	assert_int(archivist.casts_current).is_equal(2)
	var sight := {}
	for sp in SpellsRegistry.spells_for_unit(archivist):
		if str((sp as Dictionary).get("name", "")) == "Advanced Sight":
			sight = sp
	assert_dict(sight).is_not_empty()
	assert_int(int(sight.get("threshold", 0))).is_equal(2)


func test_s06_has_six_steps_and_holds_the_ai() -> void:
	assert_array(SpielschuleLessons.steps_for("S-06")).has_size(6)
	assert_str(SpielschuleLessons.ai_mode("S-06")).is_equal("hold")


func test_s07_has_five_steps_and_holds_the_ai() -> void:
	assert_array(SpielschuleLessons.steps_for("S-07")).has_size(5)
	assert_str(SpielschuleLessons.ai_mode("S-07")).is_equal("hold")


func test_s08_has_seven_steps_and_holds_the_ai() -> void:
	assert_array(SpielschuleLessons.steps_for("S-08")).has_size(7)
	assert_str(SpielschuleLessons.ai_mode("S-08")).is_equal("hold")


func test_s09_has_four_steps_and_holds_the_ai() -> void:
	assert_array(SpielschuleLessons.steps_for("S-09")).has_size(4)
	assert_str(SpielschuleLessons.ai_mode("S-09")).is_equal("hold")


func test_s_spell_has_five_steps_and_holds_the_ai() -> void:
	assert_array(SpielschuleLessons.steps_for("S-SPELL")).has_size(5)
	assert_str(SpielschuleLessons.ai_mode("S-SPELL")).is_equal("hold")


# The explained token step must state the real Caster(X) rule (X tokens per round, capped, pay the
# spell's value), not "gain one, spend one" -- the same screen shows spells costing 1-3.
func test_s_spell_tokens_step_states_the_caster_x_rule() -> void:
	var text := ""
	for step in SpielschuleLessons.steps_for("S-SPELL"):
		if str(step.get("id", "")) == "tokens":
			text = str(step.get("text", ""))
	assert_str(text).is_not_empty()
	assert_str(text).not_contains("spend one")
	assert_str(text).contains("Caster(X)")
	assert_str(text).contains(str(GameUnit.CASTER_POINTS_CAP))


func test_s10_has_one_step_and_plays_live() -> void:
	assert_array(SpielschuleLessons.steps_for("S-10")).has_size(1)
	assert_str(SpielschuleLessons.ai_mode("S-10")).is_equal("live")


func test_only_named_units_get_pulse_tags_and_each_tag_exists_on_the_table() -> void:
	var names := {"Alpha Squad": "alpha", "Bravo Squad": "bravo", "Charlie Squad": "shaken",
		"Nachtmahr Leader": "tough", "Archivist": "alpha", "nearer Warriors": "target", "Guardians": "blocked"}
	for chapter in Spielschule.chapters():
		var scenario = JSON.parse_string(FileAccess.get_file_as_string(chapter.scenario))
		var tags: Array = scenario.game_units.map(func(unit): return unit.unit_properties.get("lesson_tag", ""))
		for step in SpielschuleLessons.steps_for(chapter.id):
			var expected := []
			for label in names:
				if label in step.text:
					expected.append(names[label])
					assert_int(tags.count(names[label])).is_equal(1)
			assert_array(step.get("pulse", [])).override_failure_message("%s %s" % [
				chapter.id, step.id]).is_equal(expected)
