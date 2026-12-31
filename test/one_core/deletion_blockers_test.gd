extends GdUnitTestSuite
## One core P4.D-12: the deletion blockers of the GDScript table as an executable list. Each row names ONE fact that
## stops a deletion (a caller, a switch, a clause), the file that holds it and the step that retires it. The suite
## asserts the fact is STILL true, so the list cannot rot silently: the step that removes the fact flips its row (the
## row moves to the "gone" assertion or is deleted) in the same diff. A row that fails says which blocker moved.
##
## The last case proves the comparison is not blind: it plants a fault in an in-memory COPY of each source (the needle
## removed, or the whole function removed) and expects the checker to report exactly that blocker and its step.
## The beats rows at the end (BEHAVIOURS) hold by what the code DOES: each runs the behaviour and reads what happened.

const ACTIVATION := "res://scripts/solo/core_activation.gd"
const SLICE := "res://scripts/solo/core_slice.gd"
const MAIN := "res://scripts/main.gd"
const CONTROLLER := "res://scripts/solo/solo_controller.gd"
const GRADE := "res://scripts/solo/solo_grade.gd"
const PARITY_MELEE := "res://test/parity/parity_table_melee.gd"

## name / retire = the step that removes the fact / file / header = the top-level `func` line whose body is searched
## ("" = the whole file) / needles = every one must be present.
const BLOCKERS: Array[Dictionary] = [
	{"name": "non-OPR clause of is_plain (the attacker side; the target side went with P4.D-13b)",
		"retire": "the P4.D-13 follow-up, before P4.D-41", "file": SLICE,
		"header": "static func refusals(", "needles": ["not gu.source_data is OPRApiClient.OPRUnit"]},
	# The move family (OpenSpec change one-core-move): NACHTMAHR's decisions and moves that still run in GDScript. Each
	# needle is the call its step removes, with the guard that makes it live where a guard decides, never a bare name.
	{"name": "every grade but Albtraum plays the decision tree",
		"retire": "one-core-move MV-15 / MV-16 (deferred until the decision tree is replaced)",
		"file": GRADE, "header": "static func preset_for(",
		"needles": ["return SoloDifficulty.preset_for_nachtmahr(brain_up) if p == \"nachtmahr\" else p"]},
	# PLAN H (H-4): the facts the table-remains plan retires.
]


## The text of the top-level function that starts with `header`: up to the next column-0 `func`/`static func`.
## "" header = the whole source. Returns "" when the header is not there.
func _span(src: String, header: String) -> String:
	if header.is_empty():
		return src
	var start := src.find("\n" + header)
	if start < 0:
		return ""
	var rest := src.substr(start + 1 + header.length())
	var ends: Array[int] = []
	for marker in ["\nfunc ", "\nstatic func "]:
		var at := rest.find(marker)
		if at >= 0:
			ends.append(at)
	return src.substr(start, header.length() + 1 + (ends.min() if not ends.is_empty() else rest.length()))


## "" when the blocker's fact holds in `src`, else the sentence that names the blocker and the step that retires it.
func _check(b: Dictionary, src: String) -> String:
	var body := _span(src, b["header"])
	if body.is_empty():
		return "blocker '%s' (retire with %s): %s not found in %s" % [b["name"], b["retire"], b["header"], b["file"]]
	for needle in b["needles"]:
		if not body.contains(needle):
			return "blocker '%s' (retire with %s): `%s` is gone from %s - the fact moved, flip this row" % [
				b["name"], b["retire"], needle, b["file"]]
	return ""


func _source(path: String) -> String:
	var src := FileAccess.get_file_as_string(path)
	assert_str(src).override_failure_message("%s is unreadable" % path).is_not_empty()
	return src


func test_the_registry_delegates_primitive_order_and_rating_to_the_core() -> void:
	var body := _span(_source("res://scripts/solo/rules_registry.gd"), "static func unit_rules_of_primitive(")
	assert_str(body).contains(".rules_primitive_rows(")
	for gone in ["base_rule_name(", "rule_rating(", "seen.has(", "entry.get(\"primitive\")"]:
		assert_str(body).not_contains(gone)


## The source of a file a later deletion may have removed whole ("" once it is gone).
func _kept_source(path: String) -> String:
	return _source(path) if FileAccess.file_exists(path) else ""


func test_the_activation_switch_is_gone() -> void:
	var source := _source(ACTIVATION)
	for needle in ["static var _env ", "func enabled(", "retired_switch_notes", "NML_ONE_CORE_ACTIVATION"]:
		assert_bool(source.contains(needle)).override_failure_message("retired activation switch: %s" % needle).is_false()


## one-core-move MV-6 retired the Aircraft blocker row: the mandatory straight run lands through the move door
## (`CoreActivation.aircraft_move` -> `NmlCore.aircraft_move`, the door's legality checker, `land_move`), not with the
## table's own trails and writer. RED: put `aircraft_trails(` or `_apply_model_positions(` back into `_aircraft_move`.
func test_the_aircraft_run_lands_through_the_move_door() -> void:
	var body := _span(_source(CONTROLLER), "func _aircraft_move(")
	assert_str(body).contains("CoreActivation.aircraft_move(self, unit, dir, move_in)")
	for gone in ["aircraft_trails(", "_apply_model_positions("]:
		assert_bool(body.contains(gone)).override_failure_message("_aircraft_move still lands by itself: %s" % gone).is_false()
	var door := _span(_source(ACTIVATION), "static func aircraft_move(")
	assert_str(door).contains(".aircraft_move(h, unit.unit_id, dir, move_in, sc._table_half_extents(),")
	assert_str(door).contains("land_move(sc, unit, r, move_in, Vector3.ZERO, false, false)")


func test_every_deletion_blocker_still_holds() -> void:
	for b in BLOCKERS:
		var verdict := _check(b, _source(b["file"]))
		assert_str(verdict).override_failure_message(verdict).is_empty()


func test_the_list_is_not_empty_and_names_a_step_per_row() -> void:
	assert_int(BLOCKERS.size()).is_greater_equal(2)   # activation switch removed, the Aircraft run retired (MV-6)
	for b in BLOCKERS:
		assert_bool(_names_a_step(String(b["retire"]))).override_failure_message("%s names no step" % b["name"]).is_true()
	# the check can fail: a change without its task label, or a label without its number, names no step
	for bare in ["one-core-move", "one-core-move ", "one-core-move MV-", "one-core-", "retire later"]:
		assert_bool(_names_a_step(bare)).override_failure_message("'%s' passed as a step" % bare).is_false()


## A door-first plan step (P4.D-n), or a task of an OpenSpec change of the one core: the change, a space and its task
## label (`one-core-move MV-9b`, `one-core-cast D4`), optionally followed by a note.
func _names_a_step(step: String) -> bool:
	return step.contains("P4.D-") \
		or RegEx.create_from_string("^one-core-[a-z]+(-[a-z]+)* [A-Z]+-?[0-9]+[a-z]?( |$)").search(step) != null


## The checker can fail: a copy of each source without the needle (or without the function) is reported by name.
func test_the_checker_names_a_blocker_whose_fact_is_gone() -> void:
	for b in BLOCKERS:
		var src := _source(b["file"])
		for needle in b["needles"]:
			var planted := src.replace(needle, "")
			var verdict := _check(b, planted)
			assert_str(verdict).override_failure_message("planted fault in '%s' not seen" % b["name"]) \
				.contains(b["name"]).contains("retire with " + b["retire"]).contains(needle)
		if not String(b["header"]).is_empty():
			var no_func := src.replace("\n" + String(b["header"]), "\nfunc _renamed_away(")
			assert_str(_check(b, no_func)).contains(b["name"]).contains("not found")
	# and the whole table is green on the untouched sources
	for b in BLOCKERS:
		assert_str(_check(b, _source(b["file"]))).is_empty()


## P4.D-13b retired the TARGET side of the non-OPR clause: both core doors ask `is_plain_target` (C-19: the human door its
## `_human` twin), never `is_plain`, about the target. RED: put `is_plain(target)` back into either door.
## one-core-deploy/roll-off: no table code draws roll-off dice. The guided and the online/hotseat roll-off hand a seed
## to `DeploymentRollOff.from_seed` (door `NmlCore.roll_off_seeded`, the core seeds the stream and names the winner);
## the arena's `SoloController.roll_off` hands `_rng` directly to `NmlCore.roll_off_stream` so the binding owns stream
## advancement (no `DeploymentRollOff.core_roll` wrapper remains); neither has an absent-core branch, the roll-off file
## holds no generator of its own (P-1: the online host mints a seed, no `randomize()`) and the arena keeps no
## scripted-roller copy. The objective layout's roll-off is drawn inside the core's `objectives::generate` (door
## `NmlCore.objectives_generate`).
## RED: put a `randi_range(1, 6)` or a generator back, compare the dice again instead of reading the core's winner, drop
## the door call, bring back `core_roll` or table-side `.state =`, give `from_seed`/`roll_off` a fallback, or give
## `roll_off` a `roller` that compares dice itself.
func test_no_table_code_draws_roll_off_dice() -> void:
	var roll_off_file := _source("res://scripts/deployment_roll_off.gd")
	var flow_file := _source("res://scripts/deployment_roll_off_flow.gd")
	for site: Array in [["res://scripts/deployment_roll_off.gd", "static func from_seed(", ".call(\"roll_off_seeded\""],
			["res://scripts/deployment_roll_off_flow.gd", "func _host_roll(", "from_seed("],
			["res://scripts/main.gd", "func _solo_deploy_roll_off(", "DeploymentRollOff.from_seed("],
			["res://scripts/solo/solo_controller.gd", "func roll_off(", ".call(\"roll_off_stream\", _rng)"]]:
		var body := _span(_source(site[0]), site[1])
		assert_str(body).override_failure_message("%s not found in %s" % [site[1], site[0]]).is_not_empty()
		assert_bool(body.contains("randi_range(")).override_failure_message("%s draws its own dice" % site[1]).is_false()
		assert_bool(body.contains(site[2])).override_failure_message("%s does not ask the core" % site[1]).is_true()
		assert_bool(body.contains("RandomNumberGenerator.new()") or body.contains("is_empty()")) \
			.override_failure_message("%s keeps a generator or a fallback of its own" % site[1]).is_false()
		assert_bool(body.contains("\"a\"] > r[\"b\"]") or body.contains("ai_roll > you_roll")) \
			.override_failure_message("%s compares the dice instead of reading the core's winner" % site[1]).is_false()
		assert_bool(body.contains("roller.call(") or body.contains("roller: Callable")) \
			.override_failure_message("%s keeps a scripted-roller copy" % site[1]).is_false()
	assert_bool(roll_off_file.contains("RandomNumberGenerator.new()") or roll_off_file.contains("randomize()") \
			or flow_file.contains("RandomNumberGenerator.new()") or flow_file.contains("randomize()")) \
		.override_failure_message("the roll-off files hold a generator of their own").is_false()
	assert_bool(roll_off_file.contains("func core_roll(") or flow_file.contains("func core_roll(")) \
		.override_failure_message("the roll-off files must not keep core_roll; the core binding owns stream advancement").is_false()
	var sc_roll := _span(_source("res://scripts/solo/solo_controller.gd"), "func roll_off(")
	assert_bool(sc_roll.contains(".state =") or sc_roll.contains("class_exists(") or sc_roll.contains("== null")) \
		.override_failure_message("SoloController.roll_off must not advance rng.state or keep an absent-core branch").is_false()


## one-core-deploy 2.1: the AI's deployment draws and spots come from the rules core. `deploy_begin` asks
## `deploy_fill` / `deploy_order` and draws nothing itself; `_deploy_place_id` asks `deploy_spot` (`NmlCore.deploy_place`)
## and runs no spot search of its own. RED: put an `AiDeployment.` draw or search, or a `randi_range(` back into either.
func test_no_table_code_draws_or_searches_the_ai_deployment() -> void:
	var src := _source("res://scripts/solo/solo_controller.gd")
	var begin := _span(src, "func deploy_begin(")
	var place := _span(src, "func _deploy_place_id(")
	for body: String in [begin, place]:
		assert_str(body).is_not_empty()
		assert_bool(body.contains("AiDeployment.")).override_failure_message("the table draws or searches: %s" % body.left(40)).is_false()
		assert_bool(body.contains("randi_range(")).override_failure_message("the table draws its own dice: %s" % body.left(40)).is_false()
	assert_bool(begin.contains("\"deploy_fill_seeded\"") and begin.contains("\"deploy_order\"")).override_failure_message(
		"deploy_begin does not ask the core for its draws").is_true()
	assert_bool(begin.contains("RandomNumberGenerator")).override_failure_message(
		"deploy_begin holds a generator of its own (P-2: the core seeds the side's stream)").is_false()
	assert_bool(begin.contains("\"deploy_side_units\"")).override_failure_message(
		"deploy_begin does not ask the core who fills a transport and who drops (P-3)").is_true()
	for needle: String in ["is_attached()", "transport_of(", "get_alive_count()"]:
		assert_bool(begin.contains(needle)).override_failure_message(
			"deploy_begin filters its drop list itself: %s" % needle).is_false()
	assert_bool(place.contains("deploy_spot(")).override_failure_message("_deploy_place_id does not ask the core").is_true()
	var spot := _span(src, "func deploy_spot(")
	assert_bool(spot.contains(".call(\"deploy_place\"")).override_failure_message(
		"deploy_spot does not ask NmlCore.deploy_place").is_true()
	assert_bool(spot.contains("enemy_scouts")).override_failure_message(
		"deploy_spot must pass enemy_scouts flags to NmlCore.deploy_place").is_true()
	assert_bool(spot.contains("enemy_vanguards")).override_failure_message(
		"deploy_spot must pass enemy_vanguards flags to NmlCore.deploy_place").is_true()
	var bases := _span(src, "func bases_of_slot(")
	for needle: String in ["non_scout_only", "non_vanguard_only"]:
		assert_bool(bases.contains(needle)).override_failure_message(
			"bases_of_slot must not pre-filter enemies in GDScript: %s" % needle).is_false()


## P-4 Scout set-aside: which of the player's units wait for the Scout stage is the core's (`deploy_side_units`
## "scouts_aside"); `_solo_deploy_begin_side` filters nothing itself. RED: bring the table filter back.
func test_no_table_code_picks_the_players_scouts_set_aside() -> void:
	var body := _span(_source(MAIN), "func _solo_deploy_begin_side(")
	assert_bool(body.contains("solo_controller.scouts_set_aside(")).override_failure_message(
		"_solo_deploy_begin_side does not ask the core which Scouts wait").is_true()
	for needle: String in ["unit_has_scout(", "unit_in_reserve(", "get_alive_count()", "is_attached()"]:
		assert_bool(body.contains(needle)).override_failure_message(
			"_solo_deploy_begin_side filters the Scouts itself: %s" % needle).is_false()


## The main stage: which units count for the deployment's turn order and the phases' main totals is the core's
## (`deploy_side_units` "main"); `_deployed_count` and `_solo_human_main_units` filter nothing themselves (the off-table
## geometry stays). RED: bring the Scout / reserve / joined-hero filter back.
func test_no_table_code_picks_the_main_stage_units() -> void:
	for header: String in ["func _deployed_count(", "func _solo_human_main_units("]:
		var body := _span(_source(MAIN), header)
		assert_bool(body.contains("SoloController.main_stage_units(")).override_failure_message(
			"%s does not ask the core for the main-stage units" % header).is_true()
		for needle: String in ["unit_has_scout(", "unit_in_reserve(", "ambush_reserve", "get_alive_count()", "is_attached()"]:
			assert_bool(body.contains(needle)).override_failure_message("%s filters the units itself: %s" % [header, needle]).is_false()


func test_rule_families_do_not_repeat_the_startup_core_check() -> void:
	var controller := _source(CONTROLLER)
	var probe := 'class_exists("NmlCore")'
	assert_bool(_span(_source(ACTIVATION), "static func applies(").contains(probe)).is_false()
	assert_bool(_source("res://scripts/solo/battle_sim.gd").contains("func core_enabled(")).is_false()
	assert_bool(_span(controller, "func shipped_brain_ready(").contains("BattleSim.core_enabled")).is_false()
	assert_bool(_span(controller, "static func winner_side(").contains(probe)).is_false()


func test_activation_end_leaves_the_room_check_to_announce() -> void:
	var body := _span(_source(MAIN), "func core_activation_ended(")
	assert_bool(body.contains("CoreActivation.announce(")).is_true()
	assert_bool(body.contains("CoreActivation.applies")).override_failure_message(
		"activation End repeats the room check already made by announce").is_false()


## Startup already requires the rules core. Table state, handles and board records can still be invalid.
func test_round_end_and_board_setup_do_not_repeat_the_startup_check() -> void:
	var source := _source(MAIN)
	for method in ["_solo_core_round_end", "apply_generated_board", "restore_generated_board"]:
		var body := _span(source, "func %s(" % method)
		assert_str(body).override_failure_message("%s not found" % method).is_not_empty()
		assert_bool(body.contains('class_exists("NmlCore")')).override_failure_message(
			"%s checks for the core after startup" % method).is_false()


func test_rules_picks_and_saves_do_not_repeat_the_startup_check() -> void:
	var rules := _source("res://scripts/rules_automation.gd")
	assert_bool(rules.contains("func playable(")).override_failure_message("playable is back").is_false()
	for header in ["static func default_pick(", "static func remember_pick("]:
		var body := _span(rules, header)
		assert_str(body).is_not_empty()
		assert_bool(body.contains("engine_offered")).override_failure_message("%s checks for the core again" % header).is_false()
	assert_bool(_source("res://scripts/save_manager.gd").contains("RulesAutomation.playable")).override_failure_message(
		"save load forces Manual without the core").is_false()


## one-core-deploy: the deployment family keeps no absent-core fallback (the core is mandatory at runtime): the mission
## markers, the command and aura picks ask the core and nothing else.
## RED: put a `class_exists("NmlCore")` branch or a post-instantiate `core == null` / `core != null` guard back into any of these.
func test_the_deployment_family_keeps_no_absent_core_fallback() -> void:
	for site: Array in [["res://scripts/main.gd", "func mission_markers("],
			["res://scripts/solo/command_picks.gd", "static func picking_auras("],
			["res://scripts/solo/command_picks.gd", "static func limit_warning("],
			["res://scripts/solo/aura_picks.gd", "static func at_battle_start("],
			["res://scripts/solo/battle_sim.gd", "static func default_command_picks("]]:
		var body := _span(_source(site[0]), site[1])
		assert_str(body).override_failure_message("%s not found in %s" % [site[1], site[0]]).is_not_empty()
		assert_bool(body.contains("class_exists(\"NmlCore\")")).override_failure_message(
			"%s keeps an absent-core fallback" % site[1]).is_false()
		var at := body.find("ClassDB.instantiate(\"NmlCore\")")
		assert_int(at).override_failure_message("%s does not instantiate NmlCore" % site[1]).is_greater_equal(0)
		var after := body.substr(at)
		assert_bool(after.contains("core == null") or after.contains("core != null")).override_failure_message(
			"%s checks core for null after instantiate" % site[1]).is_false()


func test_the_target_side_of_the_non_opr_clause_is_gone() -> void:
	var src := _source(ACTIVATION)
	for header in ["static func run_ai(", "static func human_shoot("]:
		var body := _span(src, header)
		var asks := "is_plain_target(target)" if header == "static func run_ai(" else "is_plain_target_human(target)"
		assert_str(body).override_failure_message("%s not found" % header).is_not_empty()
		assert_bool(body.contains("is_plain(target)")).override_failure_message("%s asks is_plain(target) again" % header).is_false()
		assert_bool(body.contains(asks)).override_failure_message("%s lost %s" % [header, asks]).is_true()


func test_solo_panel_and_start_question_do_not_repeat_the_startup_check() -> void:
	var src := _source(MAIN)
	for header in ["func _refresh_solo_panel(", "func _rules_start_question_due("]:
		var body := _span(src, header)
		assert_str(body).is_not_empty()
		for needle in ["engine_offered", "ENGINE_OFF_LINE"]:
			assert_bool(body.contains(needle)).override_failure_message("%s still uses %s" % [header, needle]).is_false()


## one-core-melee M1 retired the row "parity_table_melee.gd drives the melee resolver": the table's AI melee (`_run_ai_melee`) is gone,
## nothing drives it, and the melee parity reads its frozen record (test/parity/golden/melee/, melee_frozen_parity_test.gd).
## RED on main: `main._run_ai_melee(` is still in parity_table_melee.gd and `func _run_ai_melee(` in main.gd.
func test_nothing_drives_the_tables_ai_melee() -> void:
	assert_bool(_source(PARITY_MELEE).contains("main._run_ai_melee(")).override_failure_message(
		"parity_table_melee.gd drives the table's AI melee again").is_false()
	assert_bool(_source(MAIN).contains("func _run_ai_melee(")).override_failure_message("the table's AI melee is back in main.gd").is_false()
	assert_bool(_source(ACTIVATION).contains("NML_ONE_CORE_CHARGE")).override_failure_message("the charge door's switch is back").is_false()
	for b in BLOCKERS:
		assert_str(String(b["name"])).override_failure_message("the retired row is still in BLOCKERS").is_not_equal(
			"parity_table_melee.gd drives the melee resolver")


func test_opponent_selection_does_not_repeat_the_startup_check() -> void:
	for path in ["res://scripts/pending_opponent.gd", "res://scripts/table_opponent_layer.gd"]:
		var src := _source(path)
		for needle in ["_engine_refused_without_core", "engine_offered"]:
			assert_bool(src.contains(needle)).override_failure_message("%s still uses %s" % [path, needle]).is_false()


## one-core-reanimation 3.1/3.2: the table's Reanimation at the activation start is gone (the census group `activation_start`
## is 0): no table roll, allocation or spot picker in main.gd, no SoloController helper, and the start-paid leftovers
## (`CoreSlice._start_paid`, `CoreActivation._note_start_twice`) went with it; `begin_activation` asks the core's start.
## RED on main: `func _solo_try_reanimation(` is still in main.gd.
func test_the_tables_reanimation_start_is_gone() -> void:
	var main_src := _source(MAIN)
	for f in ["_solo_try_reanimation", "_solo_resolve_reanimation", "_solo_apply_reanimation", "_solo_reanimation_spot",
			"_solo_prompt_reanimation_allocation", "_solo_apply_reanimation_entry"]:
		assert_bool(main_src.contains("func %s(" % f)).override_failure_message("main.gd: %s is back" % f).is_false()
	for f in ["reanimation_plan", "reanimation_pool", "reanimation_members"]:
		assert_bool(_source(CONTROLLER).contains("func %s(" % f)).override_failure_message("SoloController.%s is back" % f).is_false()
	assert_bool(_source(SLICE).contains("_start_paid")).override_failure_message("CoreSlice._start_paid is back").is_false()
	assert_bool(_source(ACTIVATION).contains("_note_start_twice")).override_failure_message("_note_start_twice is back").is_false()
	for step: Array in [["func begin_activation(", "_run_start_rules"], ["func _run_start_rules(", "CoreActivation.run_start("]]:
		assert_bool(_span(main_src, step[0]).contains(step[1])).override_failure_message(
			"begin_activation no longer asks the core's start").is_true()


func test_only_startup_refuses_a_missing_rules_core() -> void:
	var src := _source(MAIN)
	for header in ["func _run_solo_ai_turn(", "func set_rules_automation(", "func _on_rules_proposal(",
			"func _adopt_saved_ai_slots(", "func _on_opr_army_imported(", "func _on_solo_ai_toggled("]:
		var body := _span(src, header)
		assert_str(body).is_not_empty()
		assert_bool(body.contains("_engine_refused_without_core")).override_failure_message("%s still checks for a missing core" % header).is_false()
	assert_bool(src.contains("_engine_refused_without_core")).override_failure_message("the post-start refusal is back").is_false()
	assert_bool(src.contains("ENGINE_OFF_LINE")).override_failure_message("the post-start warning is back").is_false()
	assert_bool(_source("res://scripts/core_load_notice.gd").contains("ENGINE_OFF_LINE")).override_failure_message(
		"the Manual-only notice is back").is_false()


## P4.D-41 retired the row "the core door shows the table's volley outcome sentence": `_present` asks the door's own
## `volley_outcome` (the table's sentence, moved verbatim); DN-2 removed the table wrapper.
## RED: put `main._solo_volley_outcome(` back into `_present`, or drop either `volley_outcome` call.
func test_the_core_door_owns_the_volley_outcome_sentence() -> void:
	var door := _span(_source(ACTIVATION), "static func _present(")
	assert_str(door).override_failure_message("_present not found").is_not_empty()
	assert_bool(door.contains("main._solo_volley_outcome(")).override_failure_message(
		"_present calls the table's sentence again").is_false()
	assert_bool(door.contains("CoreActivation.volley_outcome(")).override_failure_message(
		"_present lost the door's own sentence").is_true()
	# DN-2: the table's wrapper is gone (and with it the table's AI volley that asked the door's sentence).
	assert_bool(_source(MAIN).contains("func _solo_volley_outcome(")).override_failure_message(
		"the table wrapper is still there").is_false()
	assert_bool(_span(_source(ACTIVATION), "static func volley_outcome(").contains("loses %d model%s")).override_failure_message(
		"the door does not build the sentence itself").is_true()
	for b in BLOCKERS:
		assert_str(String(b["name"])).override_failure_message("the retired row is still in BLOCKERS").is_not_equal(
			"the core door shows the table's volley outcome sentence")


## one-core-beats DOOR-2a retired the row "the table's Mend/Breath beats run only as the core's fallback (the else branch of the
## beats guard)": the AI body and the refused-call fallback hold an unresolved beat (OD-B1) and call no table beat.
## RED: a `_solo_apply_mend(` call back in `_solo_activate_one_ai_body` or `_solo_pay_dangerous`.
func test_the_ai_body_calls_no_table_beat() -> void:
	for header in ["func _solo_activate_one_ai_body(", "func _solo_pay_dangerous("]:
		var body := _span(_source(MAIN), header)
		assert_str(body).override_failure_message("%s not found" % header).is_not_empty()
		for call in ["_solo_apply_mend(", "_solo_apply_breath_attack(", "_solo_apply_utility_buffs(", "_solo_apply_storm_attack(",
				"_solo_apply_strafing(", "_solo_apply_teleport("]:
			assert_bool(body.contains(call)).override_failure_message("%s calls %s again" % [header, call]).is_false()
		assert_bool(body.contains("CoreActivation.hold_beats(")).override_failure_message("%s lost the held line" % header).is_true()
	for b in BLOCKERS:
		assert_str(String(b["name"])).override_failure_message("the retired row is still in BLOCKERS").is_not_equal(
			"the table's Mend/Breath beats run only as the core's fallback (the else branch of the beats guard)")


## one-core-beats DROP: the table's pre-attack beat runners are deleted (the core resolves every beat; an unresolved one is held,
## OD-B1). Surprise Attack's table burst went in DROP-1 (`CoreActivation.run_surprise` is its only door). The player's move-through
## strike moved to `CoreActivation.human_strafing` in S05. The radial Spot asks the core for its candidates and records the pick as
## the core's `spot_target:<bearer>` answer: its table roll `_solo_resolve_spot`, the table's candidate scan and the dice count
## `precision_spot_dice_of` are gone.
## RED: any of the deleted runners back, a kept entry gone without its step, or the Spot pair scanning, rolling or stamping itself.
func test_the_table_beat_runners_are_gone() -> void:
	var src := _source(MAIN)
	assert_bool(src.contains("_solo_has_storm")).override_failure_message("_solo_has_storm is back in main.gd").is_false()
	for name in ["_solo_apply_breath_attack", "_solo_apply_crossing_attack", "_solo_apply_mend", "_solo_apply_mind_control",
			"_solo_apply_piercing_tag", "_solo_apply_precision_tag", "_solo_apply_precision_target", "_solo_apply_reckless_piercing",
			"_solo_apply_storm_attack", "_solo_apply_teleport", "_solo_apply_utility_buffs", "_solo_try_precision_spot",
			"_solo_mend_pick", "_solo_utility_targets", "_solo_log_ebr_refusals", "_solo_apply_surprise_attack", "_solo_resolve_spot"]:
		assert_bool(src.contains("\nfunc %s(" % name)).override_failure_message("main.gd still has %s" % name).is_false()
	for name in ["_solo_human_strafing", "_solo_apply_strafing"]:
		assert_bool(src.contains("\nfunc %s(" % name)).override_failure_message("main.gd still has %s" % name).is_false()
	assert_bool(src.contains("\nfunc solo_begin_spot(")).override_failure_message("solo_begin_spot went without its step").is_true()
	assert_bool(src.contains("_solo_place_spot_marker")).override_failure_message("_solo_place_spot_marker is back in main.gd").is_false()
	var spot := _span(src, "func solo_begin_spot(") + _span(src, "func _solo_spot_click(")
	for needle in ["_solo_sighted_count(", "nearest_melee_gap_in(", "_solo_tray_roll(", "[\"spotted_round\"] ="]:
		assert_bool(spot.contains(needle)).override_failure_message("the radial Spot does %s itself" % needle).is_false()
	assert_bool(spot.contains("CoreActivation.spot_targets(") and spot.contains("CoreActivation.record_spot(")) \
		.override_failure_message("the radial Spot does not ask the core").is_true()
	assert_bool(src.contains("_solo_has_mind_control")).override_failure_message("_solo_has_mind_control is back in main.gd").is_false()
	assert_bool(_source(CONTROLLER).contains("\nfunc forced_straight_move(")).override_failure_message(
		"forced_straight_move (Mind Control's table move) is back").is_false()
	assert_bool(_source(CONTROLLER).contains("func precision_spot_dice_of(")).override_failure_message(
		"the table's Spotter dice count is back").is_false()


## Strafing S05: the table's human Strafing path is gone and `CoreActivation.human_strafing` is its single resolver.
## Eligibility + nearest-crossed-target selection ask the core (`human_strafe_drop_open` / `strafing_pick`), the denied branch
## uses the core receipt, and the player's strike keeps the shared free-roll handoff. RED: either table function back, or a table
## crossing scan, sort, min-move check or AI arm back in the resolver.
func test_the_table_strafe_path_is_gone() -> void:
	var src := _source(MAIN)
	for name in ["_solo_human_strafing", "_solo_apply_strafing"]:
		assert_bool(src.contains("\nfunc %s(" % name)).override_failure_message("main.gd still has %s" % name).is_false()
	assert_bool(src.contains("CoreActivation.human_strafing(self, moves)")).override_failure_message(
		"_on_units_dropped lost its core door").is_true()
	var body := _span(_source(ACTIVATION), "static func human_strafing(")
	assert_str(body).override_failure_message("CoreActivation.human_strafing not found: the scan is blind").is_not_empty()
	for f in ["last_move_paths", "held_strike", "_solo_stamp_unit_shred(", "human_slot",
			"trails_cross_unit_bases(", "sort_custom(", "AiShooting.strafing_profiles("]:
		assert_bool(body.contains(f)).override_failure_message("the table strafe's AI/rule arm is back: %s" % f).is_false()
	assert_bool(body.contains("human_strafe_drop_open(")).override_failure_message("the human strafe lost its core drop gate").is_true()
	assert_bool(body.contains("strafing_pick(")).override_failure_message("the human strafe lost its core resolver").is_true()
	assert_bool(body.contains("strafe_receipt(")).override_failure_message("the denied branch lost its core receipt").is_true()
	assert_bool(body.contains("note_commit(")).override_failure_message("the denied branch lost its Cancel lock").is_true()
	assert_bool(body.contains("_solo_hand_roll(")).override_failure_message("the player's strike lost its free roll").is_true()
	assert_bool(body.contains("<= 0.1")).override_failure_message("the human strafe keeps its own min-move threshold").is_false()


## one-core-melee DROP: the table's melee is deleted (the core resolves every charge at every seat; a player's charge the core
## did not take is held, OD-B1). Task 4.1: the table's defender step is gone too - `_solo_retreating_strike` and the charged
## AI defender's Hit & Run step in `_run_human_attack` (the core takes the step from rules epoch 117).
## RED: any of the deleted functions back in main.gd, or the table fallback back in the attack door.
func test_the_table_melee_is_gone() -> void:
	var src := _source(MAIN)
	assert_bool(src.contains("_solo_log_crossing_strike_melee")).override_failure_message("_solo_log_crossing_strike_melee is back in main.gd").is_false()
	for name in ["_run_human_melee", "_solo_melee_strike_phase", "_solo_charge_impact", "_solo_parry_strike",
			"_solo_consolidate_melee", "_solo_log_melee_result", "_solo_retreating_strike"]:
		assert_bool(src.contains("\nfunc %s(" % name)).override_failure_message("main.gd still has %s" % name).is_false()
		assert_bool(src.contains("%s(" % name)).override_failure_message("main.gd still calls %s" % name).is_false()
	assert_bool(src.contains("CoreActivation.hold_human_charge(self, attacker, target)")).override_failure_message(
		"the attack door no longer holds a charge the core did not take").is_true()
	assert_bool(_span(src, "func _run_human_attack(").contains("hit_and_run_move(")).override_failure_message(
		"the table's defender step is back in the attack door").is_false()


## DROP-0a, hit side: `_solo_hits` and `_solo_apply_vs_marks` are deleted - no production code called them after the volley
## and melee DROPs (the core rolls the hits and lands the marks of every volley and charge).
## RED: either function, or a call to one, back in main.gd.
func test_the_table_hit_roll_and_mark_seam_are_gone() -> void:
	var code: Array = Array(_source(MAIN).split("\n")).filter(func(l: String) -> bool: return not l.strip_edges().begins_with("#"))
	assert_bool(_source(MAIN).contains("_solo_log_hit_mod")).override_failure_message("_solo_log_hit_mod is back in main.gd").is_false()
	for name in ["_solo_hits", "_solo_apply_vs_marks"]:
		var hits: Array = code.filter(func(l: String) -> bool: return l.contains("%s(" % name))
		assert_array(hits).override_failure_message("main.gd still has or calls %s: %s" % [name, hits]).is_empty()


## Helpers DROP 1 (wound landing): the table's Deadly and Takedown landing and its Hazardous self-wounds are deleted - no
## production code called them after the volley and melee DROPs (the core lands Deadly, Takedown and Hazardous of every
## volley and charge). `_solo_resolve_saves` and `_solo_land_wounds` followed in DROP-0b and DROP-1.
## RED: any of these functions, or a call to one, back in main.gd.
const RETIRED_LANDING_HELPERS := [
	"_solo_land_deadly_wounds", "_solo_takedown_pick", "_solo_log_takedown_context", "_solo_land_takedown_wounds",
	"_solo_hazardous_self_wounds", "_solo_hazardous_bearer_wounds", "_solo_hazardous_bearer"]


func test_the_table_wound_landing_helpers_are_gone() -> void:
	var code: Array = Array(_source(MAIN).split("\n")).filter(func(l: String) -> bool: return not l.strip_edges().begins_with("#"))
	for name in RETIRED_LANDING_HELPERS:
		var hits: Array = code.filter(func(l: String) -> bool: return l.contains("%s(" % name))
		assert_array(hits).override_failure_message("main.gd still has or calls %s: %s" % [name, hits]).is_empty()


## DROP-0b: Deathstrike's and Self-Destruct's table hits and the table save step they alone still reached are deleted - the
## two had no production caller after the melee DROP (the core resolves both inside the charge), and with them
## `_solo_resolve_saves` lost its last two. `_solo_save_batch` and `_solo_land_wounds` followed in DROP-1.
## RED: any of the three functions, or a call to one, back in main.gd.
const RETIRED_SAVE_STEP := ["_solo_deathstrike_hits", "_solo_self_destruct_post_melee", "_solo_resolve_saves"]


func test_the_table_save_step_and_its_two_dead_callers_are_gone() -> void:
	var code: Array = Array(_source(MAIN).split("\n")).filter(func(l: String) -> bool: return not l.strip_edges().begins_with("#"))
	for name in RETIRED_SAVE_STEP:
		var hits: Array = code.filter(func(l: String) -> bool: return l.contains("%s(" % name))
		assert_array(hits).override_failure_message("main.gd still has or calls %s: %s" % [name, hits]).is_empty()


## DROP-1: Surprise Attack's table burst is deleted (`CoreActivation.run_surprise` -> `NmlCore.step_surprise` is its only
## door), and with it the table save batch, wound landing and shooting-morale trigger it alone still reached, their
## helpers that lost their last caller, and the dead strike-back gate `_solo_strike_back_block`.
## RED: any of these functions, or a call to one, back in main.gd.
const RETIRED_SURPRISE_BURST := [
	"_solo_apply_surprise_attack", "surprise_attack_pick", "_solo_save_batch", "_solo_land_wounds", "_solo_shooting_morale",
	"_solo_scourge_decides", "_solo_deadly_wounds", "_solo_growth_incoming_ap", "_solo_shred_closest",
	"_solo_shred_enhanced_name", "_solo_shred_boost_widens", "_solo_strike_back_block"]


func test_the_table_surprise_burst_and_its_save_seams_are_gone() -> void:
	var code: Array = Array(_source(MAIN).split("\n")).filter(func(l: String) -> bool: return not l.strip_edges().begins_with("#"))
	for name in RETIRED_SURPRISE_BURST:
		var hits: Array = code.filter(func(l: String) -> bool: return l.contains("%s(" % name))
		assert_array(hits).override_failure_message("main.gd still has or calls %s: %s" % [name, hits]).is_empty()


## The table's second "who can shoot" list is deleted: the human volley's tracers and the split-fire offer read the
## core's own volley record (`NmlCore.volley_shots` through `CoreActivation.volley_record`). RED: `_solo_attack_groups`,
## or a call to it, back in main.gd or core_activation.gd.
func test_the_table_attack_groups_are_gone() -> void:
	for path in [MAIN, "res://scripts/solo/core_activation.gd"]:
		var code: Array = Array(_source(path).split("\n")).filter(func(l: String) -> bool: return not l.strip_edges().begins_with("#"))
		var hits: Array = code.filter(func(l: String) -> bool: return l.contains("_solo_attack_groups("))
		assert_array(hits).override_failure_message("%s still has or calls _solo_attack_groups: %s" % [path, hits]).is_empty()


## DROP-0c: the table's own Dangerous terrain roll and its once-per-unit Hero morale question are deleted - every
## Dangerous test runs through `CoreActivation.run_dangerous`, and the question is the `hero_morale` choice of the morale
## door. RED: either function, or a call to one, back in main.gd.
func test_the_table_dangerous_roll_and_hero_morale_question_are_gone() -> void:
	var code: Array = Array(_source(MAIN).split("\n")).filter(func(l: String) -> bool: return not l.strip_edges().begins_with("#"))
	for name in ["_run_ai_dangerous", "_solo_ask_hero_morale_once"]:
		var hits: Array = code.filter(func(l: String) -> bool: return l.contains("%s(" % name))
		assert_array(hits).override_failure_message("main.gd still has or calls %s: %s" % [name, hits]).is_empty()


## H-30 (DS-109) retired the row "the human door reads the allow file, not the live slice": `human_path` is `live_path`.
## RED: put `return PATH` back into `human_path`, or drop its `live_path()` call.
func test_the_human_door_reads_the_live_slice() -> void:
	var body := _span(_source(SLICE), "static func human_path() -> String:")
	assert_str(body).override_failure_message("human_path not found").is_not_empty()
	assert_bool(body.contains("return live_path()")).override_failure_message("human_path no longer returns live_path()").is_true()
	assert_bool(body.contains("return PATH")).override_failure_message("human_path reads the allow file again").is_false()
	for b in BLOCKERS:
		assert_str(String(b["name"])).override_failure_message("the retired row is still in BLOCKERS").is_not_equal(
			"the human door reads the allow file, not the live slice")


## P4.D-43 / H-32 retired the row "human_shoot hands an Auto verb's volley back to the table": `if auto:` now guards the
## core's placement of the Auto move (`place`), and the shot itself goes through the core (the next test guards that no
## table resolver is called). RED: drop the `place` from the `if auto:` branch, or put a table volley back into it.
func test_the_auto_verbs_shot_goes_through_the_core() -> void:
	var body := _span(_source(ACTIVATION), "static func human_shoot(")
	assert_str(body).override_failure_message("human_shoot not found").is_not_empty()
	assert_bool(body.contains("if auto:\n\t\tvar p := place(main, attacker, mode, {})")).override_failure_message(
		"the Auto branch no longer places its move through the core").is_true()
	assert_bool(body.contains("_run_human_shooting(")).override_failure_message(
		"human_shoot calls the table volley resolver again").is_false()
	for b in BLOCKERS:
		assert_str(String(b["name"])).override_failure_message("the retired row is still in BLOCKERS").is_not_equal(
			"human_shoot hands an Auto verb's volley back to the table")


## The table resolvers have no production caller left: the AI volley and move-through strike the core refuses are HELD with a
## line (`held`, `held_strike`); a player's Fire! shot, split or strike the core refuses is a free dice roll. A call from inside another
## table resolver (the split calling the volley) is not a production caller: nothing calls the outer one. The Auto
## verbs' shot goes through the core too (its move reaches the core as the placement), so no caller is left.
## RED: call `_run_human_shooting` for the Auto shot in `_run_human_attack`, or the AI resolver from `CoreActivation.human_strafing`.
func test_no_production_caller_reaches_a_table_resolver() -> void:
	var resolvers := ["_solo_resolve_ai_volley", "_run_human_shooting", "_run_human_attack_split"]
	var calls: Array = []
	var fn := ""
	for l in Array(_source(MAIN).split("\n")):
		if l.begins_with("func "):
			fn = l.get_slice("(", 0).trim_prefix("func ")
		elif not resolvers.has(fn) and not l.strip_edges().begins_with("#"):
			for r in resolvers:
				if l.contains(r + "("):
					calls.append("%s -> %s" % [fn, r])
	assert_array(calls).override_failure_message("main.gd calls a table resolver: %s" % [calls]).is_empty()
	for b in BLOCKERS:
		assert_str(String(b["name"])).override_failure_message("the retired row is still in BLOCKERS").is_not_equal(
			"a player's Strafing bearer hands its strike to the AI resolver")


## one-core-cast D4/D5 retired the cast rows: the table's cast resolution is deleted. Neither source names a deleted
## resolver, the switch or its seam, and no row above may bring one back. RED: put any of these back.
const RETIRED_CAST_NAMES := ["_solo_resolve_ai_casts", "_solo_resolve_one_cast", "_solo_resolve_spell_damage",
	"_solo_spell_has_rule", "_solo_prompt_interference", "_solo_remote_interference", "_solo_log_defense_vs_spell",
	"cast_door_enabled", "_cast_env", "refuses_after_cast", "NML_ONE_CORE_CAST"]


func test_the_tables_cast_resolution_is_gone() -> void:
	for name in RETIRED_CAST_NAMES:
		for path in [MAIN, ACTIVATION]:
			assert_bool(_source(path).contains(name)).override_failure_message(
				"%s is back in %s" % [name, path]).is_false()
	assert_bool(CoreActivation.CHOICE_DEFAULT_ON.has("interference")).override_failure_message(
		"the interference choice no longer starts ON").is_true()
	assert_bool(_span(_source(ACTIVATION), "static func probe_casts(").contains("more than one human foe slot")).override_failure_message(
		"the probe refuses two human foe slots again").is_false()
	for b in BLOCKERS:
		assert_bool(String(b["name"]).to_lower().contains("cast")).override_failure_message(
			"a cast row is still in BLOCKERS: %s" % b["name"]).is_false()


## The table's pile-in is deleted: the defender's pile-in of every rules epoch is the core's (`MoveRules::pile_in_state`
## inside the melee resolve: below EPOCH_113_CHARGE_CLOSE_IN the recorded slot pile-in, from it the book close-in with
## 3"). No production code called the table copy or its door. RED: any of these back in the controller or the door file.
const RETIRED_PILE_IN := ["func pile_in(", "_charge_contact_slots(", "_nearest_base_dist(", "_pile_spot_free(",
	"PILE_IN_MAX_IN", "sc.pile_in("]


func test_the_tables_pile_in_is_gone() -> void:
	for path in [CONTROLLER, ACTIVATION]:
		var code: Array = Array(_source(path).split("\n")).filter(func(l: String) -> bool: return not l.strip_edges().begins_with("#"))
		for name in RETIRED_PILE_IN:
			var hits: Array = code.filter(func(l: String) -> bool: return l.contains(name))
			assert_array(hits).override_failure_message("%s still has %s: %s" % [path, name, hits]).is_empty()


## The table's flat coherency check of a planned layout (and its base-shape helper) went with its last caller, the
## legacy pile-in; coherency is the core's (`CoreActivation.unit_coherent` -> `NmlCore.unit_coherency`).
func test_the_tables_coherency_copy_is_gone() -> void:
	var code := _source(CONTROLLER)
	for name in ["func _config_coherent_world(", "func _moving_shapes_at("]:
		assert_bool(code.contains(name)).override_failure_message("%s still has %s" % [CONTROLLER, name]).is_false()

# ---- Rows held by behaviour (the pre-attack beats family, one-core-beats)----------------------------------------------------

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const DENY_COPY := "user://deletion_blockers_deny.json"
## One-model plain gf units: only the rules, faction, toughness and spot differ (ParityTable._make_unit gives them an OPR kit).
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "battle_brothers", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}

## A search string can stay green after its fact moved (two rows of this list once did: the Auto verb's `if auto:` and the
## guarded Breath call). These rows RUN the behaviour instead: `probe(plant)` returns {fact: bool} read off the game (battle-log lines, the
## slice's answer), and the row holds while every fact is true. With plant = true the probe takes the behaviour away at its
## input (the table's own once-stamps, or the deny group cut from a copy of the slice), and the facts in `planted` must then
## read false: the planted-fault case proves each probe can see the behaviour gone. The step that removes a behaviour flips
## its row in the same diff.
## one-core-beats DOOR-2b retired all three rows (RETIRED_BEHAVIOURS): each probe now reads its planted facts false without a plant.
const BEHAVIOURS: Array[Dictionary] = []
const RETIRED_BEHAVIOURS: Array[Dictionary] = [
	{"name": "the human activation door places Utility Buff and Precision Tag on the table", "probe": "_probe_human_activation_door",
		"retire": "one-core-beats/human-door (a human activation the core resolved runs no table beat)",
		"planted": ["the table places the Courage Buff after the End"]},
	{"name": "deny group pre_attack_beat_twice", "probe": "_probe_beat_deny_group",
		"retire": "one-core-beats/deny-lift (the beat names leave assets/solo/core_slice_deny.json)",
		"planted": ["the AI door refuses a Reckless Piercing shooter by its name",
			"the AI door refuses a Precision Shooter Buff shooter by its name"]},
	{"name": "the human attack doors place Utility Buff and Precision Tag on the table", "probe": "_probe_attack_doors",
		"retire": "one-core-beats/attack-doors (solo_begin_targeting / solo_begin_auto leave the beats to the core)",
		"planted": ["solo_begin_targeting places the Courage Buff on the table",
			"solo_begin_auto places the Precision Tag on the table"]},
]

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func after_test() -> void:
	if _main != null:
		CoreActivation.reset_all(_main)
		E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	if FileAccess.file_exists(DENY_COPY):
		DirAccess.remove_absolute(DENY_COPY)
	_main = null
	_runner = null


## "" while every fact the probe saw holds, else the sentence that names the row, its step and the first fact that moved.
func _behaviour_check(b: Dictionary, seen: Dictionary) -> String:
	if seen.is_empty():
		return "blocker '%s' (retire with %s): the probe saw nothing" % [b["name"], b["retire"]]
	for fact in seen:
		if not bool(seen[fact]):
			return "blocker '%s' (retire with %s): `%s` no longer holds - the behaviour moved, flip this row" % [
				b["name"], b["retire"], fact]
	return ""


## The main scene as a hotseat Automatic table (two local human sides, no AI seat: a core room), cleared for one probe:
## no unit, no session, round 1 with P1 on turn, both core switches on, the tray seeded.
func _table() -> void:
	if _main == null:
		E2EBoot.arm_harness_mode()
		_root_before = E2EBoot.root_children(get_tree())
		_runner = scene_runner(E2EBoot.MAIN_SCENE)
		_main = _runner.scene()
		await _runner.simulate_frames(4)
		_main.solo_ai_slots = {}
		_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		SoloHarness.instant(_main)
		SoloHarness.controller(_main)
	CoreActivation.reset_all(_main)
	for u in _main.opr_army_manager.game_units.values():
		for m in (u as GameUnit).models:
			(m as ModelInstance).node.queue_free()
	_main.opr_army_manager.game_units.clear()
	SoloHarness.fresh_hotseat_turn(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.seed_tray_rng(5)
	await E2EBoot.settle(get_tree())


func _unit(pid: int, unit_name: String, x_in: float, rules: Array, faction: String, tough := 1) -> GameUnit:
	return ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": unit_name, "x_in": x_in, "rules": rules,
		"faction_folder": faction, "tough": tough}, true), RIFLE)


## The battle-log lines since entry `from` that start with `head`.
func _said(from: int, head: String) -> int:
	return _main.battle_log.entries().slice(from).filter(func(e: Dictionary) -> bool: return str(e["text"]).begins_with(head)).size()


## A Courage Buff bearer the human slice takes (a lifted Utility Buff name) beside a friend: Start, then End through the radial
## toggle. The core's End resolves the activation (its Utility record stays on the core's copy), and then
## `_on_solo_human_activated` places the buff on the table (its "Courage Buff:" line after the activation line). The beats the
## core lands (Mend, Breath Attack, Storm Attack, Surprise Attack, Reckless Piercing) no longer run there after a core End or
## shot: core_human_beats_door_test. Plant: the table's own once-per-activation stamp `utility_buff_round`.
func _probe_human_activation_door(plant: bool) -> Dictionary:
	await _table()
	var buffer := _unit(1, "Buffer", 0.0, ["Courage Buff"], "blessed_sisters")
	_unit(1, "Friend", 2.0, [], "blessed_sisters")
	_unit(2, "Foe", 30.0, [], "battle_brothers")
	if plant:
		buffer.unit_properties["utility_buff_round"] = _main.opr_army_manager.current_round
	var taken: bool = CoreActivation.is_core_unit(_main, buffer)
	var from: int = _main.battle_log.entries().size()
	var opened: bool = await E2EBoot.start_activation(_main, buffer)
	await _main.radial_menu_controller._toggle_activation({"game_unit": buffer})   # End: the core resolves, then unit_activated
	await E2EBoot.settle(get_tree(), 8)
	var at: int = from + _main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"])) \
		.find("Buffer activated by P1")
	return {"the core takes the Courage Buff bearer and its End ends the activation": taken and opened and buffer.is_activated and at >= from,
		"the table places the Courage Buff after the End": at >= from and _said(at, "Courage Buff: Buffer") == 1}


## An AI shooter carrying Reckless Piercing (aof) or Precision Shooter Buff (gf, a Utility Buff name no probe lifted) is
## refused by the shipped deny slice, by the rule's name. Plant: a copy of the slice without the group.
func _probe_beat_deny_group(plant: bool) -> Dictionary:
	if plant:
		var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CoreSlice.DENY_PATH))
		(cfg["groups"] as Dictionary).erase("pre_attack_beat_twice")
		var f := FileAccess.open(DENY_COPY, FileAccess.WRITE)
		f.store_string(JSON.stringify(cfg))
		f.close()
	CoreSlice.path_override = DENY_COPY if plant else CoreSlice.DENY_PATH
	CoreSlice.reset_cache()
	var seen := {}
	for c in [["aof", "daemons_of_war", "Reckless Piercing"], ["gf", "human_defense_force", "Precision Shooter Buff"]]:
		var gu := GameUnit.new()
		gu.unit_properties = {"special_rules": [c[2], "Tough(3)"], "game_system": c[0], "faction_folder": c[1]}
		var w := OPRApiClient.OPRWeapon.new()
		w.special_rules.assign(["AP(1)"])
		var src := OPRApiClient.OPRUnit.new()
		src.weapons.append(w)
		gu.source_type = "opr"
		gu.source_data = src
		seen["the AI door refuses a %s shooter by its name" % c[2]] = CoreSlice.refusals(gu) == ["unit_rule:" + c[2]]
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	return seen


## The two attack doors of a human unit on the core table: Shoot (`solo_begin_targeting`) for a Courage Buff bearer the core
## takes (a lifted Utility Buff name), Advance (`solo_begin_auto`) for a Precision Tag bearer (the deny group refuses it today).
## Each door runs the table's beat before the pick, and its line names the rule. Plant: the table's own once-stamps
## (`utility_buff_round`, `precision_tag_used`).
func _probe_attack_doors(plant: bool) -> Dictionary:
	await _table()
	var buffer := _unit(1, "Buffer", 0.0, ["Courage Buff"], "blessed_sisters")
	_unit(1, "Friend", 2.0, [], "blessed_sisters")
	var tagger := _unit(1, "Tagger", -3.0, ["Precision Tag"], "jackals")
	_unit(2, "Foe", 12.0, [], "battle_brothers")
	if plant:
		buffer.unit_properties["utility_buff_round"] = _main.opr_army_manager.current_round
		tagger.unit_properties["precision_tag_used"] = true
	var seen := {"the core takes the Courage Buff bearer": CoreActivation.is_core_unit(_main, buffer)}
	var from: int = _main.battle_log.entries().size()
	seen["the Courage Buff bearer's activation opens"] = await E2EBoot.start_activation(_main, buffer)
	await _main.solo_begin_targeting(buffer, false)
	seen["solo_begin_targeting places the Courage Buff on the table"] = _said(from, "Courage Buff: Buffer") == 1
	_main.core_activation_cancel(buffer)   # closes the pick with it
	from = _main.battle_log.entries().size()
	seen["the Precision Tag bearer's activation opens"] = await E2EBoot.start_activation(_main, tagger)
	await _main.solo_begin_auto(tagger, AiDecision.Action.ADVANCE)
	seen["solo_begin_auto places the Precision Tag on the table"] = _said(from, "Precision Tag: Tagger places") == 1
	SoloHarness.end_targeting(_main)   # no Cancel: the table's tag is no journaled door, so the Cancel would report the board changed
	await E2EBoot.settle(get_tree())
	return seen


## one-core-beats DOOR-2b retired the behaviour rows: no table beat at the human activation door or the attack doors, and the
## deny group is gone. Each retired probe, run WITHOUT its plant, now reads exactly its planted facts false (the rest still true).
## RED: a table Utility Buff / Precision Tag call back at a door, or the group back in the deny file.
func test_the_retired_behaviour_rows_read_gone(timeout := 240000) -> void:
	assert_int(BEHAVIOURS.size()).override_failure_message("a behaviour row is back: flip it with its step").is_equal(0)
	for b in RETIRED_BEHAVIOURS:
		var seen: Dictionary = await call(String(b["probe"]), false)
		for fact in b["planted"]:
			assert_bool(seen.has(fact)).override_failure_message("'%s': the probe never reads `%s`" % [b["name"], fact]).is_true()
		for fact in seen:
			assert_bool(bool(seen[fact])).override_failure_message("'%s': `%s` reads %s (%s)" % [b["name"], fact, seen[fact], seen]) \
				.is_equal(not (b["planted"] as Array).has(fact))


## one-core-deploy/legality: the mission distance gates (Attack & Defend phases, mission reserve arrivals) are judged by
## the rules core; `SoloController.gate_violation` only asks `NmlCore.deploy_gate_break` and words the answer.
## RED: measure a distance in `gate_violation` again (`distance_to`, `_gate_edge_gap`), or drop its door call.
func test_the_table_measures_no_deployment_gate_itself() -> void:
	var src := _source("res://scripts/solo/solo_controller.gd")
	var body := _span(src, "static func gate_violation(")
	assert_str(body).override_failure_message("gate_violation not found").is_not_empty()
	assert_bool(body.contains("distance_to(") or body.contains("_gate_edge_gap(")).override_failure_message(
		"gate_violation measures a gate itself").is_false()
	assert_bool(body.contains(".call(\"deploy_gate_break\"")).override_failure_message("gate_violation does not ask the core").is_true()
	assert_bool(src.contains("static func _gate_edge_gap(")).override_failure_message("the table's gate measure is still there").is_false()


func test_the_table_morale_resolver_is_gone() -> void:
	var main_src := _source(MAIN)
	assert_str(_span(main_src, "func _solo_test_unit_shaken(")).is_empty()
	assert_str(_span(main_src, "func _solo_morale_bonus(")).is_empty()
	assert_str(_span(main_src, "func _solo_morale_quality(")).is_empty()
	for gone in ["func _solo_morale_test(", "func _solo_core_morale_test(", "func _solo_below_half_strength(",
			"func _solo_unit_wounds_start("]:
		assert_str(_span(main_src, gone)).override_failure_message("%s still in main.gd" % gone).is_empty()
	var math_src := _kept_source("res://scripts/solo/ai_combat_math.gd")
	for gone in ["static func morale_result(", "static func morale_result_shaken(", "static func no_retreat_wounds("]:
		assert_str(_span(math_src, gone)).override_failure_message("%s still in ai_combat_math.gd" % gone).is_empty()


## Code Red d1 (planner family): the AI estimate asks the rules core's `combat_*` doors for its save-side and to-hit
## numbers and its Shrouding reach; the AiCombatMath twins are gone. RED: put any of them back.
func test_the_save_side_combat_math_twins_are_gone() -> void:
	var math_src := _kept_source("res://scripts/solo/ai_combat_math.gd")
	for gone in ["static func success_chance(", "static func shielded_defense(", "static func covered_defense(",
			"static func guarded_defense(", "static func armored_defense(", "static func fortified_ap(",
			"static func save_target(", "static func count_blocks(", "static func at_or_below_half(", "static func _ints(",
			"static func shown_target(", "static func modified_hit_target(", "static func shooting_hit_modifier(",
			"static func melee_hit_modifier(", "static func thrust_to_hit(", "static func pierce_ignores(",
			"static func shrouded_reach("]:
		assert_str(_span(math_src, gone)).override_failure_message("%s still in ai_combat_math.gd" % gone).is_empty()


## Code Red d1 PR 3 (planner family): the AI estimate's conditional AP is the core's stamp and the core's bonus
## (`combat_cond_ap_stamp`, `combat_conditional_ap_bonus`, `combat_cond_met`). RED: put a twin back.
func test_the_conditional_ap_twins_are_gone() -> void:
	var math_src := _kept_source("res://scripts/solo/ai_combat_math.gd")
	for gone in ["static func conditional_ap_bonus(", "static func cond_met("]:
		assert_str(_span(math_src, gone)).override_failure_message("%s still in ai_combat_math.gd" % gone).is_empty()
	assert_str(_span(_source("res://scripts/solo/ai_ev.gd"), "static func stamp_conditional_ap(")) \
		.override_failure_message("stamp_conditional_ap still in ai_ev.gd").is_empty()


## Code Red cover group: Cover Terrain (GF/AoF Advanced Rulebook v3.6.0 p.12) and the joined chain's model holder are the
## core's (`NmlCore.cover_majority_in`, `rules_chain_holder` through CoreActivation.unit_in_cover / chain_holder); the
## table's readers and the AI pick's Tough / Armor(X) twins are gone. RED: put one back, or read cover without the core.
func test_the_table_cover_and_holder_readers_are_gone() -> void:
	var main_src := _source(MAIN)
	for gone in ["func _solo_majority_in_cover(", "func _solo_model_in_cover(", "func _solo_armored_defense(",
			"func _solo_armor_rating(", "func _solo_defense_holder(", "func _solo_unit_tough(", "func _solo_unit_rating(",
			"func _solo_log_armor("]:
		assert_str(_span(main_src, gone)).override_failure_message("%s still in main.gd" % gone).is_empty()
	var sc_src := _source("res://scripts/solo/solo_controller.gd")
	for gone in ["func majority_in_cover(", "func model_in_cover("]:
		assert_str(_span(sc_src, gone)).override_failure_message("%s still in solo_controller.gd" % gone).is_empty()
	assert_str(_span(_source("res://scripts/solo/terrain_rules.gd"), "static func base_fully_in_cover(")) \
		.override_failure_message("the table's fully-inside probe is back").is_empty()
	var ca_src := _source("res://scripts/solo/core_activation.gd")
	assert_bool(_span(ca_src, "static func unit_in_cover(").contains("cover_majority_in(")) \
		.override_failure_message("unit_in_cover must ask the core").is_true()
	assert_bool(_span(ca_src, "static func chain_holder(").contains("rules_chain_holder(")) \
		.override_failure_message("chain_holder must ask the core").is_true()


## Code Red targeting (melee gap): the nearest base-to-base gap between two units, with and without the vertical strike
## reach, is the rules core's measure (`NmlCore.melee_gap` via `CoreActivation.melee_gap`); the controller's own pair walk
## is gone and nothing in scripts/ or tools/ calls it. RED: put the walk back or call it again.
func test_the_table_melee_gap_is_gone() -> void:
	var sc_src := _source(CONTROLLER)
	for gone in ["func nearest_melee_gap_in(", "func nearest_melee_pair_info("]:
		assert_str(_span(sc_src, gone)).override_failure_message("%s still in solo_controller.gd" % gone).is_empty()
	for path in [MAIN, CONTROLLER, ACTIVATION, "res://scripts/lesson_facts.gd", "res://tools/position_parity.gd"]:
		var src := _source(path)
		for call in ["nearest_melee_gap_in(", "nearest_melee_pair_info("]:
			assert_bool(src.contains(call)).override_failure_message("%s still calls %s" % [path, call]).is_false()
	var ca_src := _source(ACTIVATION)
	assert_bool(_span(ca_src, "static func melee_gap(").contains("rules_core().melee_gap(")) \
		.override_failure_message("melee_gap must ask the core").is_true()
	assert_bool(_span(sc_src, "func charge_from_in(").contains("CoreActivation.charge_from_in(")) \
		.override_failure_message("charge_from_in must forward through CoreActivation.charge_from_in").is_true()
	assert_bool(_span(ca_src, "static func charge_from_in(").contains("rules_core().charge_from_in(")) \
		.override_failure_message("CoreActivation.charge_from_in must ask the core").is_true()


## Code Red d3 (planner family): a unit's weapon profiles are the core's (`NmlCore.weapon_profiles`); AiShooting's own
## builder, merge and rule readers are gone. RED: put one back.
func test_the_weapon_profile_builder_twins_are_gone() -> void:
	var src := _source("res://scripts/solo/ai_shooting.gd")
	for gone in ["static func merge_identical(", "static func _merge_signature(", "static func _profile(",
			"static func _rules_of(", "static func _field_s(", "static func is_strafing("]:
		assert_str(_span(src, gone)).override_failure_message("%s still in ai_shooting.gd" % gone).is_empty()
	for reader in ["static func _rating_of(", "static func _has_rule("]:
		assert_bool(_span(src, reader).contains("AiEv.core.")).override_failure_message(
			"%s must ask the core" % reader).is_true()


## wounds lane PR-A: the AI volley's write-only stamps are gone (`_surge_alias`, `_surge_closest`, `_shred_own`,
## `_shred_alias`: no reader since the table save batch left), and the prompt's dead `apply_pick` path with them.
func test_the_write_only_volley_stamps_are_gone() -> void:
	var main_src := _source(MAIN)
	for gone in ["func _solo_stamp_alias_markers(", "func _solo_surge_alias_name(", "func _solo_surge_closest("]:
		assert_str(_span(main_src, gone)).override_failure_message("%s still in main.gd" % gone).is_empty()
	assert_bool(main_src.contains("apply_pick.call(")).override_failure_message("the prompt's dead apply_pick path is back").is_false()
	for key in ["\"_shred_own\"", "\"_shred_alias\"", "\"_surge_alias\"", "\"_surge_closest\""]:
		assert_bool(main_src.contains(key)).override_failure_message("main.gd still writes %s" % key).is_false()


## wounds lane PR-C: the table's own hero morale aura is gone; the core decides where a Hero lends (`hero_morale_available`).
func test_the_table_hero_morale_aura_is_gone() -> void:
	assert_str(_span(_source(MAIN), "func _solo_aura_hero_for_morale(")).override_failure_message("the table's hero aura is back").is_empty()
	var probes := _span(_source("res://scripts/solo/core_activation.gd"), "static func hero_morale_probes(")
	assert_str(probes).override_failure_message("hero_morale_probes not found: the scan is blind").is_not_empty()
	assert_bool(probes.contains("_solo_aura_hero_for_morale(")).is_false()


## wounds lane (self wounds door): the p.10 melee tally "the number of wounds each unit took during this activation" is the
## core's. The table hands over the acting unit's activation-start wounds (`wounds_start`, the fact it snapshots at
## begin_activation) and its Dangerous wounds; the core reads the loss off its own board and keeps the larger. RED: bring
## `_solo_activation_self_wounds(` back, or let a charge door send the table's own count instead of the snapshot.
func test_the_table_activation_self_wounds_tally_is_gone() -> void:
	assert_str(_span(_source(MAIN), "func _solo_activation_self_wounds(")).override_failure_message(
		"the table's activation wound tally is back").is_empty()
	var src := _source(ACTIVATION)
	assert_bool(src.contains("_solo_activation_self_wounds(")).override_failure_message("a door still counts the tally").is_false()
	for door in ["static func run_ai_charge(", "static func human_charge("]:
		var body := _span(src, door)
		assert_str(body).override_failure_message("%s not found: the scan is blind" % door).is_not_empty()
		assert_bool(body.contains("wounds_start(main, ")).override_failure_message(
			"%s must hand the core the activation-start wounds" % door).is_true()


# ---- D7 arrival opener (deploy_arrival): the core names "the player that activates next" -------------------------------

## GF Advanced Rulebook v3.6.0 p.13 Ambush "starting with the player that activates next" (p.7: the player that finished
## activating first). The solo beat hands the FACT (the side that took the last activation) to `NmlCore.arrival_turn`
## (`last_activator`); the core names the opener. RED: put `var opener ... if _solo_ai_took_last_activation` back.
func test_no_table_code_names_the_ambush_opener() -> void:
	var beat := _span(_source(MAIN), "func _solo_alternate_ambush_arrivals(")
	assert_str(beat).override_failure_message("_solo_alternate_ambush_arrivals not found: the scan is blind").is_not_empty()
	assert_bool(beat.contains("var opener")).override_failure_message("the solo beat names the Ambush opener itself").is_false()
	var handover := RegEx.create_from_string(r"_arrival_ask\([^)]*,\s*last_activator\s*[,)]")
	assert_bool(handover.search(beat) != null).override_failure_message("the solo beat does not hand the fact to the core").is_true()
	assert_bool(_span(_source(MAIN), "func _arrival_ask(").contains("\"last_activator\":")) \
		.override_failure_message("_arrival_ask does not pack last_activator for the core").is_true()

# ---- end D7 arrival opener ------------------------------------------------------------------------------------------


## movement lane PR-1: the table's charge snap is gone; a charge lands on the core move door's snap (`NmlCore.unit_move`
## snap_in), the preview and the position-parity tool read that answer. RED: bring the table translation back.
func test_the_table_charge_snap_is_gone() -> void:
	var src := _source(CONTROLLER)
	for gone in ["func snap_charge(", "func last_move_remaining_in("]:
		assert_str(_span(src, gone)).override_failure_message("%s still in solo_controller.gd" % gone).is_empty()
	for path in [CONTROLLER, "res://tools/position_parity.gd"]:
		assert_bool(_source(path).contains("snap_charge(")).override_failure_message("%s calls a table charge snap" % path).is_false()


## movement lane PR-2: the charge declaration gate is the core's (`NmlCore.charge_gate`): the table's p.11 difficult cap and
## its contact-point probe end are gone, `charge_illegal_why` only words the core's clause and `_act` reads the same door.
## RED: bring `_charge_capped_by_difficult(` back or let either caller judge the clauses itself.
func test_the_table_charge_gate_clauses_are_gone() -> void:
	var gate := _span(_source(ACTIVATION), "static func charge_gate(")
	assert_str(gate).contains(".charge_needs_probe(")
	assert_bool(gate.contains("nearest_charge_vector(")).is_false()
	var src := _source(CONTROLLER)
	for gone in ["func _charge_capped_by_difficult(", "static func charge_probe_end("]:
		assert_str(_span(src, gone)).override_failure_message("%s still in solo_controller.gd" % gone).is_empty()
	var why := _span(src, "func charge_illegal_why(")
	assert_str(why).contains("CoreActivation.charge_gate(")
	assert_bool(why.contains("is_aircraft(") or why.contains("charge_path_probe(")).override_failure_message(
		"charge_illegal_why judges a clause itself").is_false()
	var act := _span(src, "func _act(")
	assert_str(act).contains("CoreActivation.charge_gate(")
	assert_bool(act.contains("charge_path_probe(")).override_failure_message("_act probes the corridor itself").is_false()


# ---- planner family: the combat rule numbers (AiCombatMath) are the core's ------------------------------------------

## The range gates, Thrust AP, Battleborn recovery, Shrouding, Banner and Musician numbers and the AI estimate's
## Impact / Reliable / Deadly helpers are read through the typed `NmlCore` doors; scripts/solo/ai_combat_math.gd
## is gone. RED: restore the file, or let a script name AiCombatMath again.
func test_the_table_combat_math_file_is_gone() -> void:
	assert_bool(FileAccess.file_exists("res://scripts/solo/ai_combat_math.gd")) \
		.override_failure_message("scripts/solo/ai_combat_math.gd still exists").is_false()
	for path in ["res://scripts/main.gd", "res://scripts/solo/ai_ev.gd", "res://scripts/solo/ai_spell.gd",
			"res://scripts/solo/act_recorder.gd", CONTROLLER]:
		assert_bool(_source(path).contains("AiCombatMath.")) \
			.override_failure_message("%s still reads AiCombatMath" % path).is_false()
	assert_str(_span(_source("res://scripts/main.gd"), "func _solo_battleborn_recovery(")) \
		.contains("rules_core().battleborn_host(") \
		.contains("rules_core().battleborn_recovered(")


## movement lane PR-3: the move-to-point difficult cap is the core's (`NmlCore.reach_capped`); `_act` and the round plan
## ask `CoreActivation.reach_capped`. RED: bring `reach_capped_by_difficult(` back.
func test_the_table_reach_cap_is_gone() -> void:
	var src := _source(CONTROLLER)
	assert_str(_span(src, "func reach_capped_by_difficult(")).override_failure_message(
		"reach_capped_by_difficult still in solo_controller.gd").is_empty()
	for fn in ["func _act(", "func _plan_for_round("]:
		assert_str(_span(src, fn)).contains("CoreActivation.reach_capped(")


## movement lane PR-4: how many D3 a Bounding-family placement rolls is the core's parse (`NmlCore.bounding_dice`,
## `unit::bounding_dice_count`). RED: bring `bounding_dice_count(` back, or drop the door.
func test_the_table_bounding_dice_parse_is_gone() -> void:
	var src := _source(CONTROLLER)
	assert_str(_span(src, "static func bounding_dice_count(")).override_failure_message(
		"bounding_dice_count still in solo_controller.gd").is_empty()
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	assert_bool(core != null and core.has_method("bounding_dice")).override_failure_message(
		"NmlCore.bounding_dice is missing").is_true()


func test_movement_queries_keep_one_core_fold_without_a_table_loop_or_board_capture() -> void:
	var src := _source("res://scripts/movement_range_controller.gd")
	var raw := _span(src, "static func move_bands_for_props(")
	for query in ["movement_rule_names", "printed_movement", "registry_move_bands"]:
		assert_int(raw.count("." + query + "(")).override_failure_message(query).is_equal(1)
	for old in ["_band_core", "permanent_move_band_key", "ethereal_band_gate", "movement_entry",
			"fold_move_bands", "CoreActivation.capture", "BattleSim.state_to_plain"]:
		assert_str(src).not_contains(old)
	assert_str(_span(src, "static func _with_human_move_rules(")).contains(".human_preview_bands(")
	assert_str(_span(src, "func ui_bands_for_model(")).contains("_with_human_move_rules(")
	assert_str(_span(src, "static func move_band_rule_names_for_props(")).contains("move_bands_for_props(")


## move1 door: the Bounding family's worst-case activation move is the core's member pick (`NmlCore.bounding_place`, read by
## `CoreActivation.bounding_worst_reach_in`); the table's walk is gone, and the human's rings ask the core through
## `CoreActivation.rolled_inches` (the open activation's roll, before its start the worst case).
## RED: bring `static func bounding_worst_reach_in(` back to solo_controller.gd, or read it there.
func test_the_table_bounding_worst_reach_is_gone() -> void:
	var src := _source(CONTROLLER)
	assert_str(_span(src, "static func bounding_worst_reach_in(")).override_failure_message(
		"bounding_worst_reach_in still in solo_controller.gd").is_empty()
	assert_str(_span(_source("res://scripts/movement_range_controller.gd"), "static func _with_human_move_rules(")).contains(
		"CoreActivation.rolled_inches(unit, true)")
	assert_str(_span(_source("res://scripts/solo/core_activation.gd"), "static func rolled_inches(")).contains(
		"bounding_worst_reach_in(gu)")
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	assert_bool(core != null and core.has_method("bounding_place")).override_failure_message(
		"NmlCore.bounding_place is missing").is_true()


## move1 drop: the worst-case activation advance (Bounding + once-per-game Quick + Teleport) fed only the act line's
## `prof` key, which no core function parses; the function, the key and the replay stand-in's check are gone together.
## RED: bring `static func max_activation_advance_bonus_in(` back, or stamp the key in `unit_profile_dyn`.
func test_the_worst_case_advance_bonus_is_gone() -> void:
	assert_str(_span(_source(CONTROLLER), "static func max_activation_advance_bonus_in(")).override_failure_message(
		"max_activation_advance_bonus_in still in solo_controller.gd").is_empty()
	assert_str(_span(_source("res://scripts/solo/battle_sim.gd"), "static func unit_profile_dyn(")).not_contains(
		"max_activation_advance_bonus_in")
	assert_str(_source("res://tools/plain_state_replay.gd")).not_contains("max_activation_advance_bonus_in")


## The hold-only (Immobile; Artillery before rules 3.6) and Cumbersome limits on the AI's action in `_act` ask the core
## (`NmlCore.action_gate`) at all three sites (the tree's pick, the adopted plan, the settled action); the table's own
## reads of those rules and its settle helper are gone from `_act`.
func test_the_ai_action_limits_are_the_cores() -> void:
	var src := _source(CONTROLLER)
	var act := _span(src, "func _act(")
	assert_int(act.count("CoreActivation.action_gate(")).override_failure_message(
		"_act must ask the core at the tree pick, the adopted plan and the settled action").is_equal(3)
	for gone in ["forces_hold(", "hold_only_param(", "hold_only_rule(", "cumbersome_active(", "cumbersome_settle("]:
		assert_str(act).override_failure_message("%s is still in _act" % gone).not_contains(gone)
	assert_str(_span(src, "func cumbersome_settle(")).override_failure_message("cumbersome_settle is still there").is_empty()
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	assert_bool(core != null and core.has_method("action_gate")).override_failure_message(
		"NmlCore.action_gate is missing").is_true()
	if core == null or not core.has_method("action_gate"):
		return
	var v36 := AiActRecorder.EPOCH_73_V36
	var prof := func(rules: Array) -> Dictionary:
		return {"special_rules": rules, "item_grants": [], "game_system": "gf", "faction_folder": ""}
	var held: Dictionary = core.call("action_gate", prof.call(["Immobile"]), v36, AiDecision.Action.RUSH, false, true, true, false)
	assert_array([int(held["action"]), bool(held["shoot"]), str(held["rule"])]).is_equal(
		[AiDecision.Action.HOLD, true, "Immobile"])
	var adv: Dictionary = core.call("action_gate", prof.call(["Cumbersome"]), v36, AiDecision.Action.ADVANCE, true, true, true, false)
	assert_array([int(adv["action"]), bool(adv["shoot"]), str(adv["rule"])]).is_equal(
		[AiDecision.Action.ADVANCE, false, "Cumbersome"])
	var free: Dictionary = core.call("action_gate", prof.call(["Immobile"]), v36, AiDecision.Action.RUSH, true, true, false, false)
	assert_str(str(free["rule"])).override_failure_message("without with_hold only Cumbersome is asked").is_empty()


## The AI's Bounding roll asks the core: `_act` takes it from `_start_roll`, which asks for the members' own rolls
## (`NmlCore.roll_start_inches`) and else for the unit's one (`NmlCore.bounding_roll`): the core picks the family member
## (Enhanced Wave-Step's 2D3 over Wave-Step's D3) and draws one D3 per die on the caller's stream, handing back the state the
## table's own per-die draws would have left. The table's member scan and its die loop are gone.
func test_the_ai_bounding_roll_is_the_cores() -> void:
	var src := _source(CONTROLLER)
	var act := _span(src, "func _act(")
	var roll := _span(src, "func _start_roll(")
	assert_str(act).override_failure_message("_act does not ask for its start roll").contains("_start_roll(board, unit, report)")
	for door in [".roll_start_inches(", "CoreActivation.bounding_roll("]:
		assert_str(roll).override_failure_message("_start_roll does not ask the core: %s" % door).contains(door)
	for gone in ["unit_rules_of_primitive(unit, \"Bounding\")", "_draw_traced(1, 3, \"bounding_d3\")"]:
		assert_str(act + roll).override_failure_message("%s is still there" % gone).not_contains(gone)
	assert_str(roll).override_failure_message("_start_roll draws a die itself").not_contains("_rng.rand")
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	assert_bool(core != null and core.has_method("bounding_roll")).override_failure_message(
		"NmlCore.bounding_roll is missing").is_true()
	if core == null or not core.has_method("bounding_roll"):
		return
	var profile := {"special_rules": ["Wave-Step", "Enhanced Wave-Step"], "item_grants": [], "game_system": "aof",
		"faction_folder": "deep_sea_elves"}
	for rng_seed in [7, 27, 1234]:
		var table := RandomNumberGenerator.new()
		table.seed = rng_seed
		var want := [table.randi_range(1, 3), table.randi_range(1, 3)]
		var stream := RandomNumberGenerator.new()
		stream.seed = rng_seed
		var d: Dictionary = core.call("bounding_roll", profile, AiActRecorder.rules_epoch, stream.state)
		assert_str(str(d.get("rule", ""))).is_equal("Enhanced Wave-Step")
		assert_int(int(d.get("dice", 0))).is_equal(2)
		assert_array(Array(d.get("faces", []))).is_equal(want)
		assert_float(float(d.get("inches", -1.0))).is_equal(float(int(d.get("plus", 0)) + want[0] + want[1]))
		assert_int(int(d.get("state", 0))).override_failure_message("seed %d: the stream must end where the table's did" % rng_seed).is_equal(table.state)
	assert_bool((core.call("bounding_roll", {"special_rules": ["Fearless"], "item_grants": [], "game_system": "aof",
		"faction_folder": "deep_sea_elves"}, AiActRecorder.rules_epoch, 1) as Dictionary).is_empty()).override_failure_message(
		"a unit without the family rolls nothing").is_true()


## The AI activation's working bands in `_act` are the core's (`NmlCore.activation_bands`) on ONE board per activation,
## which the Speed Feat door and the charge gate share and `_act` frees; the table's own band reads and inch adds are gone.
## Only a unit whose Start rolled inches has its charge judged on a new board, one that knows those inches.
func test_the_ai_activation_bands_are_the_cores() -> void:
	var act := _span(_source(CONTROLLER), "func _act(")
	assert_int(act.count("CoreActivation.capture_sc(self)")).override_failure_message("_act must capture ONE board").is_equal(1)
	assert_str(act).override_failure_message("_act does not ask the core for its bands").contains("CoreActivation.activation_bands(self, board,")
	for shared in ["CoreActivation.speed_feat_spend(self, unit, board)", "charge_gap, 0 if report.has(\"bounding_in\") else board)", ".release(board)", "bands.get(\"lines\""]:
		assert_str(act).override_failure_message("_act does not share its board: %s" % shared).contains(shared)
	for gone in ["move_bands_for_unit(", "musician_move_bonus_in(", "rapid_charge_reach_bonus_in(", "melee_shroud_charge_in(",
			"advance += ", "rush += ", "charge_reach += "]:
		assert_str(act).override_failure_message("%s is still in _act" % gone).not_contains(gone)
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	assert_bool(core != null and core.has_method("activation_bands")).override_failure_message(
		"NmlCore.activation_bands is missing").is_true()


## The charge band against a target outside `_act` is the core's (`NmlCore.charge_vs_board`): the target's Rapid Charge grant
## as the core's charge reads it and its Melee Shrouding. The table's twins are gone and every table charge read asks the door.
## RED: bring `rapid_charge_reach_bonus_in(` or `melee_shroud_charge_in(` back, or let a caller fold either itself.
func test_the_table_charge_band_against_a_target_is_the_cores() -> void:
	var src := _source(CONTROLLER)
	for gone in ["static func rapid_charge_reach_bonus_in(", "static func melee_shroud_charge_in(", "static func _shroud_gone(",
			"func _round_now("]:
		assert_str(_span(src, gone)).override_failure_message("%s still in solo_controller.gd" % gone).is_empty()
	for caller in ["func activation_payoff(", "func charge_illegal_why(", "func player_intent(", "func _commander_close_order("]:
		var body := _span(src, caller)
		assert_str(body).override_failure_message("%s does not ask the core's charge band" % caller).contains(
			"CoreActivation.charge_band_vs(self, unit, ")
		for fold in ["rapid_charge", "shroud", "spell_records"]:
			assert_str(body).override_failure_message("%s folds %s itself" % [caller, fold]).not_contains(fold)
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	assert_bool(core != null and core.has_method("charge_vs_board")).override_failure_message(
		"NmlCore.charge_vs_board is missing").is_true()


## P4.D-27 retired: the interim wound-prompt guard is deleted. With the wound_alloc choice switch OFF it kept a volley, a cast
## or a split whose human target had a casualty choice off the core (`_solo_wound_choice_matters` through
## `_cast_wound_chooser`); the core decides where an owner has a choice (sim.rs `open_alloc_id`), and with the switch OFF it
## lands its automatic order. RED: either function, a call to one, or the guard's hold reason back in the table.
func test_the_interim_wound_prompt_guard_is_gone() -> void:
	for path in [MAIN, ACTIVATION]:
		var code: Array = Array(_source(path).split("\n")).filter(func(l: String) -> bool: return not l.strip_edges().begins_with("#"))
		for name in ["_solo_wound_choice_matters(", "_cast_wound_chooser(", "\"wound_alloc_off\""]:
			var hits: Array = code.filter(func(l: String) -> bool: return l.contains(name))
			assert_array(hits).override_failure_message("%s still has or calls %s: %s" % [path, name, hits]).is_empty()


## Roll-off winner and the first Re-Deployment side (deploy_sequence): the online guest's check of the host's
## roll-off asks the core who won those two dice (`NmlCore.roll_off_winner`), and the Re-Deployment pass starts with the
## side the core names from the roll-off winner (`NmlCore.redeploy_first_side`). RED: compare the dice in `_valid`
## again, or pick the first side (or the hint's "the AI" / "you") from `winner_is_ai` in `_solo_run_redeployment`.
func test_no_table_code_names_a_roll_off_winner_or_the_first_re_deployment_side() -> void:
	var valid := _span(_source("res://scripts/deployment_roll_off.gd"), "static func _valid(")
	assert_str(valid).override_failure_message("_valid not found: the scan is blind").is_not_empty()
	assert_str(valid).override_failure_message("_valid does not ask the core who won").contains(".call(\"roll_off_winner\"")
	for gone in ["a > b", "a != b", "clampi(", "1 if "]:
		assert_str(valid).override_failure_message("_valid judges the dice itself: %s" % gone).not_contains(gone)
	var redeploy := _span(_source(MAIN), "func _solo_run_redeployment(")
	assert_str(redeploy).override_failure_message("_solo_run_redeployment not found: the scan is blind").is_not_empty()
	assert_str(redeploy).override_failure_message("Re-Deployment does not ask the core for its first side") \
		.contains(".call(\"redeploy_first_side\", winner)")
	assert_str(redeploy).override_failure_message("the pass does not start from the core's side").contains("redeployment_pass(first)")
	for gone in ["var winner_is_ai", "if winner_is_ai", "var first: int = opener"]:
		assert_str(redeploy).override_failure_message("_solo_run_redeployment names the first side itself: %s" % gone).not_contains(gone)
	var core: Object = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null
	for door in ["roll_off_winner", "redeploy_first_side"]:
		assert_bool(core != null and core.has_method(door)).override_failure_message("NmlCore.%s is missing" % door).is_true()


## one-core-deploy (deploy_placement): where a unit's models stand when the table puts it down is the core's
## (`NmlCore.place_models`, `NmlCore.regiment_hero_spots`); the table's checked footprint, its fixed grid and the heroes'
## row behind a regiment are gone, and the dump tools read the core's footprint. RED: put the table's own layout back.
func test_the_drop_layout_is_the_cores() -> void:
	var sc := _source(CONTROLLER)
	assert_bool(sc.contains("func _deploy_footprint_offsets(")).override_failure_message(
		"solo_controller.gd still holds _deploy_footprint_offsets").is_false()
	var place := _span(sc, "func _place_unit_at(")
	assert_str(place).override_failure_message("_place_unit_at is gone").is_not_empty()
	for token in [".place_models(", ".regiment_hero_spots("]:
		assert_bool(place.contains(token)).override_failure_message("_place_unit_at does not ask the core: %s" % token).is_true()
	for token in ["DEPLOY_COLS", "DEPLOY_SPACING_M", "EPOCH_113", "EPOCH_114", "book_chain_in", "0.08"]:
		assert_bool(place.contains(token)).override_failure_message("_place_unit_at lays the models out itself: %s" % token).is_false()
	for path in ["res://tools/pregame_dump.gd", "res://tools/ambush_arrival_dump.gd"]:
		assert_bool(_source(path).contains("_deploy_footprint_offsets(")).override_failure_message(
			"%s reads the table's footprint" % path).is_false()
func test_the_table_round_end_and_winner_resolvers_are_gone() -> void:
	var main_src := _source(MAIN)
	for gone in ["func _solo_auto_seize(", "func _solo_secret_reveals(", "func _solo_book_mission_vp(", "func _solo_alive_radii("]:
		assert_str(_span(main_src, gone)).override_failure_message("%s still in main.gd" % gone).is_empty()
	var sc_src := _source("res://scripts/solo/solo_controller.gd")
	for gone in ["static func seize_objectives(", "static func _live_carrier(", "static func objective_info_in_range(", "static func carry_step(", "static func secret_reveal_step(", "static func objective_gap_in("]:
		assert_str(_span(sc_src, gone)).override_failure_message("%s still in solo_controller.gd" % gone).is_empty()
	var bs_src := _source("res://scripts/solo/battle_sim.gd")
	for gone in ["static func mission_winner(", "static func escort_winner(", "static func extract_winner(", "static func role_winner("]:
		assert_str(_span(bs_src, gone)).override_failure_message("%s still in battle_sim.gd" % gone).is_empty()


## one-core-move MV-9b / MV-9c (flipped rows (e) and (f)): the charge declaration gate asks `CoreActivation.charge_reach`
## (`NmlCore.charge_reach`), and the GDScript corridor probe (`_charge_path_probe_impl` + its budget/clause helpers) is gone.
## RED: re-add `_charge_path_probe_impl(` or drop `CoreActivation.charge_reach(` in `charge_path_probe`.
func test_the_charge_declaration_gate_runs_on_the_core_and_the_table_probe_is_gone() -> void:
	var sc_src := _source(CONTROLLER)
	for gone in ["func _charge_path_probe_impl(", "static func charge_snap_fits_unit_budget(",
			"static func charge_snap_failed_clauses("]:
		assert_str(_span(sc_src, gone)).override_failure_message("%s still in solo_controller.gd" % gone).is_empty()
	var probe := _span(sc_src, "func charge_path_probe(")
	assert_str(probe).override_failure_message("charge_path_probe not found").is_not_empty()
	assert_bool(probe.contains("CoreActivation.charge_reach(")) \
		.override_failure_message("charge_path_probe does not ask CoreActivation.charge_reach").is_true()
	assert_bool(probe.contains("_charge_path_probe_impl") or probe.contains("_plan_move(")) \
		.override_failure_message("charge_path_probe still calls the table corridor probe").is_false()
	var door := _span(_source(ACTIVATION), "static func charge_reach(")
	assert_str(door).override_failure_message("CoreActivation.charge_reach not found").is_not_empty()
	assert_bool(door.contains(".charge_reach(")).override_failure_message("CoreActivation.charge_reach does not ask NmlCore").is_true()
	for b in BLOCKERS:
		assert_str(String(b["name"])).is_not_equal("the GDScript corridor probe plans the charge corridor with _plan_move")
		assert_str(String(b["name"])).is_not_equal("the charge declaration gate runs the GDScript corridor probe")


## one-core-move MV-11 / MV-14 (flipped rows (a) and (b)): the GDScript move executor (`_execute_move`,
## `_plan_positions`, `_plan_move`, `_core_move_plan`, `_danger_detour`, `through_toll_verdict`, plan cache,
## terrain-grid builders), the retired `NML_CORE_MOVE` switch, `movement_planner.gd` and `move_recorder.gd` are
## gone; `_move_toward` and `_move_away` call `_door_move` directly.
## RED: re-add `_execute_move(` in `_move_toward`, restore `movement_planner.gd` / `move_recorder.gd`, or re-add `NML_CORE_MOVE`.
func test_the_gdscript_move_executor_and_movement_planner_are_gone() -> void:
	assert_bool(FileAccess.file_exists("res://scripts/solo/movement_planner.gd")) \
		.override_failure_message("scripts/solo/movement_planner.gd still exists").is_false()
	assert_bool(FileAccess.file_exists("res://scripts/solo/move_recorder.gd")) \
		.override_failure_message("scripts/solo/move_recorder.gd still exists").is_false()
	var sc_src := _source(CONTROLLER)
	for gone in ["func _execute_move(", "func _plan_positions(", "func _plan_move(",
			"func _core_move_plan(", "func _core_move_step(", "func _core_move_diff(",
			"func _danger_detour(", "func through_toll_verdict(", "func _terrain_grid_in(",
			"func _plan_signature(", "func _plan_cache_store(",
			"static func _move_seam_on(", "static func move_seam_wanted(", "static func _move_check_on("]:
		assert_str(_span(sc_src, gone)).override_failure_message("%s still in solo_controller.gd" % gone).is_empty()
	for entry in ["func _move_toward(", "func _move_away("]:
		var body := _span(sc_src, entry)
		assert_str(body).override_failure_message("%s not found" % entry).is_not_empty()
		assert_bool(body.contains("_door_move(")) \
			.override_failure_message("%s does not call _door_move directly" % entry).is_true()
		assert_bool(body.contains("_execute_move(")) \
			.override_failure_message("%s still calls _execute_move" % entry).is_false()
	assert_bool(sc_src.contains("NML_CORE_MOVE")).override_failure_message("NML_CORE_MOVE still read in solo_controller.gd").is_false()
	assert_bool(sc_src.contains("MovementPlanner.")).override_failure_message("MovementPlanner still referenced in solo_controller.gd").is_false()
	assert_bool(sc_src.contains("MoveRecorder.")).override_failure_message("MoveRecorder still referenced in solo_controller.gd").is_false()
	for b in BLOCKERS:
		assert_str(String(b["name"])).is_not_equal("a move the core declines falls back to MovementPlanner.plan_unit_step")
		assert_str(String(b["name"])).is_not_equal("a core-absent game or a fixture without a board runs the GDScript move executor")


func test_the_table_decides_no_spell_record_expiry_at_round_change() -> void:
	var main_src := _source(MAIN)
	var exp_body := _span(main_src, "func _solo_expire_spell_tokens(")
	assert_str(exp_body).is_not_empty()
	assert_str(exp_body).not_contains("\"duration\"")
	assert_str(exp_body).not_contains("== \"once\"")
	assert_str(exp_body).not_contains("== \"game\"")
	assert_str(exp_body).contains("_solo_core_expire_round_buffs(")
	var rb_body := _span(main_src, "func _solo_core_round_begin(")
	assert_str(rb_body).contains("expired_buffs")
	assert_str(rb_body).contains("_solo_expire_spell_tokens(")
	var both_ai_body := _span(main_src, "func _solo_run_both_ai_game(")
	assert_str(both_ai_body).not_contains("_solo_expire_spell_tokens(")


## One-core-beats 3.5a: the AI door takes every Hold, Advance, and Rush (no move-through or casting gate on Rush), and
## casting activations with pre-attack beat bearers are no longer excluded (`cast_chain_clear` / `beat_primitive` gone).
func test_the_ai_door_takes_every_rush_and_beat_bearing_casters() -> void:
	var src := _source(ACTIVATION)
	var body := _span(src, "static func takes_action(")
	assert_str(body).override_failure_message("takes_action not found").is_not_empty()
	assert_bool(body.contains("moves_through(") or body.contains("casting or")).override_failure_message(
		"takes_action still gates Rush on move-through or casting").is_false()
	assert_bool(body.contains("AiDecision.Action.RUSH")).override_failure_message(
		"takes_action does not list RUSH").is_true()
	var plain := GameUnit.new()
	assert_bool(CoreActivation.takes_action(plain, AiDecision.Action.RUSH)).override_failure_message(
		"plain Rush must be taken by takes_action").is_true()
	assert_bool(CoreActivation.takes_action(plain, AiDecision.Action.CHARGE)).override_failure_message(
		"Charge uses the charge door, not takes_action").is_false()
	assert_str(_span(src, "static func cast_chain_clear(")).override_failure_message(
		"cast_chain_clear is still in core_activation.gd").is_empty()
	assert_bool(src.contains("CAST_BEAT_PRIMITIVES") or src.contains("beat_primitive")).override_failure_message(
		"CAST_BEAT_PRIMITIVES / beat_primitive still in core_activation.gd").is_false()
	for b in BLOCKERS:
		assert_str(String(b["name"])).override_failure_message("retired Rush blocker row still in BLOCKERS").is_not_equal(
			"the AI door takes a Rush only for a move-through bearer or a caster")


## one-core-move MV-10 / MV-12 / MV-13 (flipped row (c)): the GDScript search (`AiPlanner.plan_with_rollout`,
## `BattleSim.resolve` and friends), the GDScript leaf evaluator (`ai_mission_eval.gd`), and the research arms
## (`ai_clone.gd`, `policy_order.gd`, `move_research`) are gone; `_planner_pick_unit` runs only the core seam.
## RED: re-add `AiPlanner.plan_with_rollout` or `_gd_search_allowed` to `_planner_pick_unit`, or restore any retired file.
func test_the_gdscript_search_leaf_evaluator_and_research_arms_are_gone() -> void:
	for retired in ["res://scripts/solo/ai_mission_eval.gd", "res://scripts/solo/ai_clone.gd",
			"res://scripts/solo/policy_order.gd"]:
		assert_bool(FileAccess.file_exists(retired)).override_failure_message("%s still exists" % retired).is_false()
	var sc_src := _source(CONTROLLER)
	var pick := _span(sc_src, "func _planner_pick_unit(")
	assert_str(pick).override_failure_message("_planner_pick_unit not found").is_not_empty()
	assert_bool(pick.contains("_core_plan(")).override_failure_message("_planner_pick_unit does not ask _core_plan").is_true()
	for gone_needle in ["plan_with_rollout", "_gd_search_allowed", "BattleSim.core_enabled", "AiMissionEval",
			"AiClone", "state[\"charge_illegal\"]", "_pick_features_wanted"]:
		assert_bool(pick.contains(gone_needle)).override_failure_message(
			"_planner_pick_unit still references %s" % gone_needle).is_false()
	for gone_fn in ["func _gd_search_allowed(", "func _clone_active(", "func _solve_clone(",
			"func _teacher_rows_on(", "func _teacher_row(", "func _flush_teacher_row(",
			"static func _nearest_menu_entry(", "func _playout_net_gate(", "func _pick_features_wanted(",
			"func _core_selfcheck(", "func _menu_probe("]:
		assert_str(_span(sc_src, gone_fn)).override_failure_message("%s still in solo_controller.gd" % gone_fn).is_empty()
	assert_bool(sc_src.contains("NML_CLONE") or sc_src.contains("NML_PLAYOUT_NET")) \
		.override_failure_message("retired research env switch still in solo_controller.gd").is_false()
	var planner_src := _source("res://scripts/solo/ai_planner.gd")
	for gone_fn in ["static func plan_with_rollout(", "static func plan(", "static func candidates(",
			"static func candidates_wide(", "static func full_playout(", "static func rollout_boundaries(",
			"static func take_last_leaf("]:
		assert_str(_span(planner_src, gone_fn)).override_failure_message("%s still in ai_planner.gd" % gone_fn).is_empty()
	var sim_src := _source("res://scripts/solo/battle_sim.gd")
	for gone_fn in ["static func resolve(", "static func resolve_stochastic(", "static func reply_threat(",
			"static func board_rows(", "static func playout_seize(", "static func charge_illegal_plain("]:
		assert_str(_span(sim_src, gone_fn)).override_failure_message("%s still in battle_sim.gd" % gone_fn).is_empty()
	assert_bool(_span(_source("res://scripts/solo/solo_difficulty.gd"), "static func preset_for_nachtmahr(").contains("core_up")) \
		.override_failure_message("preset_for_nachtmahr still carries core_up").is_false()
	assert_bool(_span(_source(GRADE), "static func preset_for(").contains("core_up")) \
		.override_failure_message("SoloGrade.preset_for still carries core_up").is_false()
	for b in BLOCKERS:
		assert_str(String(b["retire"])).is_not_equal("one-core-move MV-12")


## Uncalled and test-only planner helpers, the legacy solo_field_test harness, and the dead position_parity
## _has_lateral_room override are gone.
## RED: restore tools/solo_field_test.gd, the position_parity override, or any of the retired planner helpers.
func test_uncalled_planner_helpers_and_legacy_field_harness_are_gone() -> void:
	assert_bool(FileAccess.file_exists("res://tools/solo_field_test.gd")) \
		.override_failure_message("tools/solo_field_test.gd still exists").is_false()
	assert_bool(_source("res://tools/position_parity.gd").contains("func _has_lateral_room(")) \
		.override_failure_message("dead _has_lateral_room override still in tools/position_parity.gd").is_false()
	var retired_by_file: Dictionary = {
		"res://scripts/solo/ai_planner.gd": [
			"static func _tail_cap_for(", "static func imagined_round_end_enabled(",
			"static func leaf_opener_stamp(", "static func points_knob_stamp("],
		"res://scripts/solo/battle_sim.gd": [
			"static func state_from_plain(", "static func _vec3s_of("],
		"res://scripts/solo/ai_shooting.gd": [
			"static func total_attacks("],
		"res://scripts/solo/solo_difficulty.gd": [
			"static func grade_names("],
		"res://scripts/solo/ai_archetype.gd": [
			"static func has_ranged(", "static func classify(",
			"static func _weapon_strength(", "static func _ap(", "static func _attacks("],
		"res://scripts/solo/ai_decision.gd": [
			"static func decide("],
		CONTROLLER: [
			"static func bracket_at_or_above(", "static func charge_cap_on(",
			"static func label_shoot_for(", "static func bearer_scaled_attacks(",
			"func run_ai_turn(", "func charge_candidate_illegal(",
			"func _has_lateral_room(", "func _eval_variant_for(",
			"static func planned_cast_target(", "static func wounds_to_destroy(",
			"static func _forces_hold_and_shoot(", "static func apply_deadly_wounds(",
			"static func pace_next(", "static func charge_snap_pick(",
			"func snap_charge_per_model(", "func arrive_ambush_reserve(",
			"static func should_prompt_human_ambush("],
	}
	for path in retired_by_file:
		var src := _source(path)
		for gone_fn in retired_by_file[path]:
			assert_str(_span(src, gone_fn)).override_failure_message("%s still in %s" % [gone_fn, path]).is_empty()
## one-core-deploy 3.2: a unit the table creates mid-game (Reinforcement's copy, Spawn, Split) lands on the rules core's
## spots (`_core_arrival_spots` -> `NmlCore.arrive_one`). RED: call the table's lattice search
## (`reinforcement_spots(` / `_solo_rule_unit_spots(`) from either placement again.
func test_no_table_code_searches_a_created_units_spot() -> void:
	var mn := _source("res://scripts/main.gd")
	var pick := _span(mn, "func _reinforcement_pick_spots(")
	var create := _span(mn, "func _solo_create_rule_unit(")
	assert_bool(pick.contains("reinforcement_spots(")).override_failure_message("Reinforcement searches itself").is_false()
	assert_bool(create.contains("_solo_rule_unit_spots(")).override_failure_message("Spawn/Split searches itself").is_false()
	assert_bool(pick.contains("_core_arrival_spots(") and create.contains("_core_arrival_spots(")).is_true()
	assert_bool(create.contains(".rule_unit_creation(")).is_true()
	assert_bool(create.contains("_solo_stamp_rule_unit_arrival(")).is_false()
	assert_bool(_span(mn, "func _core_arrival_spots(").contains(".call(\"arrive_one\"")).is_true()
	assert_str(_span(_source(CONTROLLER), "static func reinforcement_spots(")).override_failure_message("the table's lattice search is still there").is_empty()


## The deployment dead drop: the table's own placement order (with its shuffle) and its edge-strip test have no caller
## since the rules core draws the order (`NmlCore.deploy_order`) and finds the arrival spot (`NmlCore.arrive_one`).
## RED: bring any of the three back.
func test_the_uncalled_deployment_helpers_are_gone() -> void:
	var dep := FileAccess.get_file_as_string("res://scripts/solo/ai_deployment.gd")   # "" once the file is gone
	assert_str(_span(dep, "static func placement_order(")).override_failure_message("the table's placement order is back").is_empty()
	assert_str(_span(dep, "static func _shuffle(")).override_failure_message("the table's deployment shuffle is back").is_empty()
	assert_str(_span(_source(CONTROLLER), "static func reinforcement_spot_in_strip(")) \
		.override_failure_message("the table's edge-strip test is back").is_empty()


## The deployment zone drop: the table's own zone probe (`DeploymentCatalog.in_zone` / `zone_test`) and the
## controller's stored probe are gone; every zone question asks the rules core (`point_in_deploy_zone`,
## `base_in_deploy_zone`). RED: bring the probe back.
func test_the_table_zone_probe_is_gone() -> void:
	var cat := _source("res://scripts/solo/deployment_catalog.gd")
	assert_str(_span(cat, "static func in_zone(")).override_failure_message("the table's zone test is back").is_empty()
	assert_str(_span(cat, "static func zone_test(")).override_failure_message("the table's zone probe is back").is_empty()
	assert_bool(_source(CONTROLLER).contains("_deploy_zone_test")) \
		.override_failure_message("the controller keeps a zone probe").is_false()


## D5 DROP-SETTLE-A: the deployment finish's coherency repair is the core's (`NmlCore.deploy_settle`). The table's repair
## family and the held units' table path are gone. RED: put `_repair_deploy_coherency`, `_deploy_ring_spot` or a
## `_repair_deploy_coherency(` call in deploy_finish back.
func test_the_table_no_longer_repairs_the_deployment_finish() -> void:
	var src := _source(CONTROLLER)
	for f in ["func _repair_deploy_coherency(", "func _deploy_ring_spot(", "func _repair_once_toward_forward(",
			"func _repair_spot_in_zone(", "func _deploy_footprint_boxed(", "func _deploy_spot_free(", "static var repair_in_zone"]:
		assert_bool(src.contains(f)).override_failure_message("the table's deployment repair is back: %s" % f).is_false()
	var finish := _span(src, "func deploy_finish(")
	assert_str(finish).override_failure_message("deploy_finish not found: the scan is blind").is_not_empty()
	assert_bool(finish.contains("_resolve_deploy_overlaps(")).override_failure_message("deploy_finish runs the table's overlap pass").is_false()


## D5 DROP-SETTLE-B: the table's deployment overlap pass and its zone containment are gone with no caller left (the core's
## `NmlCore.deploy_settle` separates and contains the finish). RED: put one of the three functions back.
func test_the_table_no_longer_separates_the_deployment_finish() -> void:
	var src := _source(CONTROLLER)
	for f in ["func _resolve_deploy_overlaps(", "func _deploy_cfg_in_zone(", "func _deploy_zone_reshift("]:
		assert_bool(src.contains(f)).override_failure_message("the table's deployment overlap pass is back: %s" % f).is_false()


## one-core-deploy 3.2 (D4 door): the Reinforcement round start is the core's (`NmlCore.reinforcement_round_start`, rules
## epoch 121). Both round starts call the door's beat; neither runs the table's own arrival search or AI offer any more.
## RED: put `_reinforcement_arrivals(` or `_solo_reinforcement_ai_offers(` back into a round start.
func test_the_reinforcement_round_start_asks_the_core() -> void:
	var mn := _source("res://scripts/main.gd")
	assert_bool(_span(mn, "func _reinforcement_round_start(").contains("\"reinforcement_round_start\"")) \
		.override_failure_message("the beat does not ask the core").is_true()
	for fn in ["func _solo_round_start("]:   # the both-AI round start runs _solo_round_start too (one-core-beats 11.1)
		var body := _span(mn, fn)
		assert_bool(body.contains("_reinforcement_round_start(")).override_failure_message("%s skips the door" % fn).is_true()
		assert_bool(body.contains("_reinforcement_arrivals(") or body.contains("_solo_reinforcement_ai_offers(")) \
			.override_failure_message("%s still runs the table's own Reinforcement beat" % fn).is_false()


## D3 DROP: Re-Deployment is the core's (`NmlCore.deploy_redeploy`). The table's spot search (`AiDeployment.best_spot` and
## its helpers) and the gain rule are gone. RED: put `best_spot`, `_nearest_objective_dist_m` or `REDEPLOY_MIN_GAIN_IN` back.
func test_the_table_no_longer_searches_a_re_deployment_spot() -> void:
	var dep := FileAccess.get_file_as_string("res://scripts/solo/ai_deployment.gd")   # "" once the file is gone
	for f in ["static func best_spot(", "static func _blocked_at(", "static func footprint_margins(", "static func _spot_free(",
			"static func _disc_sample_offsets(", "static func _base_edge_offsets(", "static func _nearest_objective_distance("]:
		assert_bool(dep.contains(f)).override_failure_message("the table's spot search is back: %s" % f).is_false()
	var src := _source(CONTROLLER)
	assert_bool(src.contains("func _nearest_objective_dist_m(")).override_failure_message("the table's gain rule is back").is_false()
	assert_bool(src.contains("const REDEPLOY_MIN_GAIN_IN")).override_failure_message("the table's 3 in gain is back").is_false()
	var pass_body := _span(src, "func redeployment_pass(")
	assert_str(pass_body).override_failure_message("redeployment_pass not found: the scan is blind").is_not_empty()
	assert_bool(pass_body.contains("\"deploy_redeploy\"")).override_failure_message("Re-Deployment does not ask the core").is_true()


## A carrier and its receiver can both have Coordinate. Keep the chain veto and reach in the core.
func test_coordinate_offers_use_the_core_before_ranking() -> void:
	var solo := _source("res://scripts/solo/solo_controller.gd")
	var offer := _span(solo, "func coordinate_candidates(")
	assert_str(offer).contains(".coordinate_receivers(")
	assert_str(offer).not_contains("<= range_in")
	var refusal := _span(solo, "static func coordinate_refusal(")
	assert_str(refusal).contains(".coordinate_refusal(")
	assert_str(refusal).not_contains("if bearer_via_coordinate")


## Round flow: the game length, the side on turn at a round start and the walking mission markers are the rules core's
## (`NmlCore.final_round`, `first_turn`, `marker_walks`); the table only asks. RED: the table's own `current_round >=`
## game-end compare, its `opener if ... else NONE` start, or its mobile/edge/defender marker filter back.
func test_the_round_flow_asks_the_core() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	for door in ["final_round", "first_turn", "marker_walks"]:
		assert_bool(core.has_method(door)).override_failure_message("the core has no %s door" % door).is_true()
	var mn := _source("res://scripts/main.gd")
	for fn in ["func _solo_end_round(", "func _hotseat_end_round(", "func _solo_final_round_active(", "func _solo_run_both_ai_game("]:
		var body := _span(mn, fn)
		assert_bool(body.contains("\"final_round\"")).override_failure_message("%s does not ask final_round" % fn).is_true()
		assert_bool(body.contains("current_round >=") or body.contains("round_no >= _solo_total_rounds()")) \
			.override_failure_message("%s keeps its own game end" % fn).is_false()
	for caller in ["func _solo_end_round(", "func _on_load_completed("]:
		assert_bool(_span(mn, caller).contains("await TableLeaving.counted(self, _solo_start_round_and_open")) \
			.override_failure_message("%s bypasses the awaited solo round start" % caller).is_true()
	assert_bool(_span(mn, "func _solo_start_round_and_open(").contains("\"first_turn\"")) \
		.override_failure_message("the solo round start does not ask first_turn").is_true()
	assert_bool(_span(mn, "func _solo_round_start(").contains("round_number >=")) \
		.override_failure_message("the dead round gate is back").is_false()
	var walk := _span(mn, "func _solo_mobile_marker_round_start(")
	assert_bool(walk.contains("\"marker_walks\"")).override_failure_message("the marker walk does not ask the core").is_true()
	assert_bool(walk.contains("!= defender")).override_failure_message("the table's own marker filter is back").is_false()
	var turns := _source("res://scripts/two_human_turn.gd")
	assert_bool(_span(turns, "func start_round(").contains("name_side(")).override_failure_message("the hot-seat start names the side itself").is_true()
	var turn := _span(turns, "func name_side(")   # also asked when a running game becomes Automatic
	assert_bool(turn.contains("\"first_turn\"")).override_failure_message("the hot-seat start does not ask the core").is_true()
	assert_bool(turn.contains("> 0 else NONE")).override_failure_message("the table's own first turn is back").is_false()
	assert_bool(bool(core.call("final_round", 4, 4)) and not bool(core.call("final_round", 3, 4))).is_true()


## Round flow: the dormant turn engine is gone. `TurnManager.start_game` never ran, so its alternation never decided a
## turn; the round opener is the core's (`round_begin`). RED: put scripts/solo/turn_manager.gd or its wiring back.
func test_the_table_has_no_dormant_turn_engine() -> void:
	assert_bool(FileAccess.file_exists("res://scripts/solo/turn_manager.gd")).override_failure_message("turn_manager.gd is back").is_false()
	var src := _source(CONTROLLER)
	for f in ["TurnManager", "turn_manager", "func _on_activation_required(", "func slot_of(", "func reset_round("]:
		assert_bool(src.contains(f)).override_failure_message("the turn engine's wiring is back: %s" % f).is_false()


## one-core-deploy 2.3: the mission reserve rules are the core's. The arrival die, the reserves a side loses with
## nothing on the table, the one recycled copy and a phase's unit count are asked of NmlCore; the table only throws the
## tray dice and lands the outcome. RED: put a `>= arrive_on`, an `on_table > 0` or a `match share` back into the table.
func test_no_table_code_decides_the_mission_reserve_rules() -> void:
	var sc := _source("res://scripts/solo/solo_controller.gd")
	var mn := _source("res://scripts/main.gd")
	var rolls := _span(sc, "func mission_arrival_rolls(")
	var quota := _span(sc, "static func phase_quota(")
	var lost := _span(sc, "func mission_reserve_round(")
	var due := _span(mn, "func _solo_recycle_if_due(")
	for pair: Array in [[rolls, "\"mission_arrivals\"", ">= arrive_on"], [quota, "\"deploy_phase_quota\"", "match share"],
			[lost, "\"mission_reserve_round\"", "on_table > 0"], [due, "\"mission_recycle_due\"", "or bool(gu.get_meta(\"recycle_copy_made\""]]:
		var body: String = pair[0]
		assert_str(body).is_not_empty()
		assert_bool(body.contains(pair[1])).override_failure_message("the table does not ask %s" % pair[1]).is_true()
		assert_bool(body.contains(pair[2])).override_failure_message("the table decides itself: %s" % pair[2]).is_false()

## D7-M (mission reserve door): who a reserve rule covers, which units are held, roll, are lost, and what a human mission
## reserve placement breaks are the core's (mission_reserve_sides, mission_reserve_round, mission_reserve_judge); the
## table packs facts, throws the tray dice and words the answer. RED: put a role match, a held/on-table filter, a
## round gate or a zone/gate judge back into these functions.
func test_no_table_code_filters_or_judges_the_mission_reserves() -> void:
	var sc := _source("res://scripts/solo/solo_controller.gd")
	var mn := _source("res://scripts/main.gd")
	var slots := _span(mn, "func _solo_reserve_slots(")
	var lost := _span(mn, "func _solo_recycle_reserves_lost(")
	var rolls := _span(mn, "func _solo_mission_reserve_rolls(")
	var judge := _span(mn, "func _solo_reserve_arrival_violation(")
	var stamp := _span(sc, "func mission_arrival_rolls(")
	for pair: Array in [[slots, "\"mission_reserve_sides\"", "who == role"],
			[lost, "mission_reserve_round(", "on_table += 1"], [lost, "mission_reserve_round(", "get_game_units_for_player"],
			[rolls, "mission_reserve_round(", "get_game_units_for_player"], [rolls, "mission_reserve_round(", "round_number < "],
			[rolls, "_solo_tray_show(", "_solo_tray_roll("],
			[judge, "\"mission_reserve_judge\"", "point_in_deploy_zone("], [judge, "\"mission_reserve_judge\"", "gate_violation("],
			[stamp, "\"mission_arrivals\"", "get_game_units_for_player"], [stamp, "\"mission_arrivals\"", "round_number < from_round"]]:
		var body: String = pair[0]
		assert_str(body).is_not_empty()
		assert_bool(body.contains(pair[1])).override_failure_message("the table does not ask %s" % pair[1]).is_true()
		assert_bool(body.contains(pair[2])).override_failure_message("the table decides itself: %s" % pair[2]).is_false()


## one-core-deploy 4.1: a human placement pick is judged by the rules core. `PlacementGhost.validate` asks
## `NmlCore.ghost_legal`; the deployment phase's zone check asks `deploy_break` (every base fully within the phase zone).
## RED: put a `distance_to(` / `has_point(` judge back into validate, or `DeploymentCatalog.in_zone` into the phase check.
func test_no_table_code_judges_a_hand_placed_pick() -> void:
	var validate := _span(_source("res://scripts/placement_ghost.gd"), "static func validate(")
	assert_bool(validate.contains(".call(\"ghost_legal\"")).override_failure_message("validate does not ask the core").is_true()
	assert_bool(validate.contains("distance_to(") or validate.contains("has_point(") or validate.contains("zone_contains(")) \
		.override_failure_message("validate judges the pick itself").is_false()
	var phase := _span(_source("res://scripts/main.gd"), "func _solo_phase_zone_violation(")
	assert_bool(phase.contains("\"deploy_break\"")).override_failure_message("the phase zone check does not ask the core").is_true()
	assert_bool(phase.contains("unit_centre(")).override_failure_message("the phase zone check judges the centre point itself").is_false()
	assert_bool(phase.contains("DeploymentCatalog.in_zone(")).override_failure_message("the phase zone check judges itself").is_false()


## one-core-deploy 6.2: the start gate is the core's. main._units_still_on_tray packs each unit's facts and asks
## NmlCore.deploy_start_refusal which of them hold the start. RED: put the exemption filter back into the table.
func test_no_table_code_decides_which_units_hold_the_start() -> void:
	var tray := _span(_source("res://scripts/main.gd"), "func _units_still_on_tray(")
	assert_bool(tray.contains("\"deploy_start_refusal\"")).override_failure_message("the start gate does not ask the core").is_true()
	assert_bool(tray.contains("continue\n\t\tif ")).override_failure_message("the start gate filters the units itself").is_false()


## one-core-deploy 3.2 (D4 DROP): the table's own Reinforcement beat is gone - the round-start search (`_reinforcement_arrivals`
## with `SoloController.reinforcement_due`, which kept a missed copy's date) and the AI's own offer loop
## (`_solo_reinforcement_ai_offers`); every round start asks `NmlCore.reinforcement_round_start`. RED: bring one back.
func test_the_table_reinforcement_beat_is_gone() -> void:
	var mn := _source("res://scripts/main.gd")
	assert_str(_span(mn, "func _reinforcement_arrivals(")).override_failure_message("the table's arrival beat is back").is_empty()
	assert_str(_span(mn, "func _solo_reinforcement_ai_offers(")).override_failure_message("the table's AI offer loop is back").is_empty()
	assert_str(_span(_source(CONTROLLER), "static func reinforcement_due(")).override_failure_message("the table's due list is back").is_empty()


## The guided deployment's blocked-terrain callables were stored and never read: the AI's spots come from the core door
## deploy_place, which carries its own terrain. The fields, the dict keys and the main.gd plumbing are gone. RED: bring one back.
func test_the_unread_deploy_blocked_callables_are_gone() -> void:
	var sc := _source(CONTROLLER)
	for gone in ["_deploy_blocked_normal", "_deploy_blocked_flying", "\"blocked_normal\"", "\"blocked_flying\""]:
		assert_bool(sc.contains(gone)).override_failure_message("solo_controller.gd still holds %s" % gone).is_false()
	var mn := _source(MAIN)
	for gone in ["make_blocked_tests(", "\"blocked_normal\"", "\"blocked_flying\""]:
		assert_bool(mn.contains(gone)).override_failure_message("main.gd still holds %s" % gone).is_false()


## The blocked-terrain tests themselves (`AiDeployment.make_blocked_tests`, its wall clearance and the arena's
## `probe_hits` counter) had no reader left: the game, the arena and the harness discarded the callables, and the
## rules core places by its own terrain. RED: bring ai_deployment.gd or a make_blocked_tests call back.
func test_the_deploy_blocked_tests_are_gone() -> void:
	assert_bool(FileAccess.file_exists("res://scripts/solo/ai_deployment.gd")) \
		.override_failure_message("scripts/solo/ai_deployment.gd is back").is_false()
	for path in ["res://tools/arena_match.gd", "res://tools/pregame_dump.gd", "res://test/support/solo_harness.gd"]:
		var src := _source(path)
		for gone in ["make_blocked_tests(", "probe_hits"]:
			assert_bool(src.contains(gone)).override_failure_message("%s still holds %s" % [path, gone]).is_false()


## P-4: the side's strip and the owned markers' owners are the core's (`NmlCore.deploy_side_setup`); neither the game
## nor the arena computes the strip or names the owned-marker missions itself. RED: bring a copy back.
func test_no_table_code_sets_a_side_up_itself() -> void:
	var sides := {MAIN: "func _solo_deploy_begin_side(", "res://tools/arena_match.gd": "func _deploy_side("}
	for path in sides:
		var body := _span(_source(path), sides[path])
		assert_bool(body.contains("SoloController.deploy_side_setup(")) \
			.override_failure_message("%s does not ask the core for the side's setup" % path).is_true()
		for gone in ["d / 2.0 - depth", "-d / 2.0", "\"sabotage\"", "\"demolition\"", "owned_by"]:
			assert_bool(body.contains(gone)).override_failure_message("%s sets the side up itself: %s" % [path, gone]).is_false()
	# The strip's 12" depth is the core's too: the deploy button, the side setup and the arena name no depth.
	var bodies := {MAIN: ["func _on_solo_deploy_pressed(", "func _solo_deploy_begin_side("],
		"res://tools/arena_match.gd": ["func _deploy_side("], CONTROLLER: ["static func deploy_side_setup("]}
	for path in bodies:
		for header: String in bodies[path]:
			var body := _span(_source(path), header)
			assert_str(body).is_not_empty()
			for gone in ["12.0 * 0.0254", "12.0 * IN2M", "\"depth\"", "depth_m"]:
				assert_bool(body.contains(gone)).override_failure_message("%s %s names the strip depth: %s" % [path, header, gone]).is_false()


## D7 (M4): the Ambush arrival rings are the rules core's. The own ring, Repel Ambushers and the beacon circle ask
## `NmlCore.arrival_rings` through `arrival_rings_of` (one registry reading, the Infiltrate alias set included).
## RED: put the registry ring reading (`best_primitive_param`, `unit_rule_active`, `beacon_radius_m`) back into the table.
func test_no_table_code_decides_the_arrival_rings() -> void:
	var sc := _source("res://scripts/solo/solo_controller.gd")
	assert_bool(_span(sc, "static func arrival_rings_of(").contains(".arrival_rings(")) \
		.override_failure_message("arrival_rings_of does not ask the core").is_true()
	for pair: Array in [[_span(sc, "func _try_place_reserve_unit("), "best_primitive_param("],
			[_span(sc, "func _repel_ambush_note("), "unit_rule_active("], [_span(sc, "func arrival_projection_of("), "beacon_radius_m("]]:
		var body: String = pair[0]
		assert_str(body).is_not_empty()
		assert_bool(body.contains("arrival_rings_of(")).override_failure_message("%s does not ask the core" % body.get_slice("\n", 1)).is_true()
		assert_bool(body.contains(pair[1])).override_failure_message("the table decides itself: %s" % pair[1]).is_false()


## D7 (M5): the human arrival warning is judged by the rules core: the breach and the waiver by `NmlCore.arrival_warning`, the Ambush
## Beacon cover and nearest beacon by `NmlCore.beacon_reads`. RED: put the shortfall loop or a distance_to read back.
func test_no_table_code_judges_the_arrival_warning() -> void:
	var mn := _source("res://scripts/main.gd")
	var warn := _span(mn, "func _solo_warn_ambush_proximity(")
	assert_bool(warn.contains("\"arrival_warning\"")).override_failure_message("the warning does not ask the core").is_true()
	assert_bool(warn.contains("need - gap")).override_failure_message("the warning judges the shortfall itself").is_false()
	assert_bool(_span(mn, "func _solo_beacon_reads_of(").contains("beacon_reads_of(")) \
		.override_failure_message("the beacon reads do not ask the core").is_true()
	var place := _span(_source("res://scripts/solo/solo_controller.gd"), "func _try_place_reserve_unit(")
	assert_bool(place.contains("beacon_reads_of(")).override_failure_message("the AI landing's beacon note does not ask the core").is_true()
	assert_bool(place.contains("distance_to(")).override_failure_message("the AI landing measures the beacon itself").is_false()


## D7 (M4/M5): who casts an Ambush arrival ring or a beacon circle is the rules core's (`NmlCore.arrival_projection`
## through `arrival_projection_of`), and so are the beacon waiver of the human warning and the 12" beacon notice
## (`NmlCore.arrival_warning`, `beacon_reads`' notice). RED: bring the table's enemy builder, its reserve / alive filter
## or the notice constant back.
func test_no_table_code_decides_who_casts_an_arrival_ring() -> void:
	var sc := _source(CONTROLLER)
	var mn := _source("res://scripts/main.gd")
	assert_bool(mn.contains("func _solo_ambush_enemy_positions(")).override_failure_message("main.gd still builds the enemy rings").is_false()
	assert_bool(_span(sc, "func arrival_projection_of(").contains(".arrival_projection(")) \
		.override_failure_message("arrival_projection_of does not ask the core").is_true()
	assert_bool(_span(sc, "func beacon_points(").contains("arrival_projection_of(")) \
		.override_failure_message("beacon_points does not ask the core").is_true()
	for body: String in [_span(sc, "func beacon_points("), _span(sc, "func arrival_projection_of("),
			_span(mn, "func _solo_warn_ambush_proximity(")]:
		assert_str(body).is_not_empty()
		for rule in ["continue", "\"cover\"].is_empty()", "not cover.is_empty():"]:
			assert_bool(body.contains(rule)).override_failure_message("the table decides itself: %s in %s" % [rule, body.get_slice("\n", 0)]).is_false()
	for src in [sc, mn]:
		assert_bool(src.contains("AMBUSH_BEACON_NOTICE_IN")).override_failure_message("the table keeps the beacon notice distance").is_false()


## D7 (D4): the human Reinforcement judge and the Ambush Re-Deployment return round are the rules core's
## (`NmlCore.reinforcement_refusal`, `NmlCore.ambush_redeploy_return_round`). RED: put the table's own checks back.
func test_no_table_code_judges_reinforcement_or_the_redeploy_return() -> void:
	var sc := _source(CONTROLLER)
	var judge := _span(sc, "static func reinforcement_refusal(")
	assert_bool(judge.contains(".reinforcement_refusal(")).override_failure_message("the judge does not ask the core").is_true()
	for gone in ["has_exact_rule(", "reinforcement_chain(", "not unit.is_shaken"]:
		assert_bool(judge.contains(gone)).override_failure_message("the table judges itself: %s" % gone).is_false()
	var withdraw := _span(sc, "func ambush_redeploy_withdraw(")
	assert_bool(withdraw.contains("\"ambush_redeploy_return_round\"")) \
		.override_failure_message("the withdrawal does not ask the core").is_true()
	assert_bool(withdraw.contains("round_no + 1")).override_failure_message("the table dates the return itself").is_false()


## D7 (M4/M5) drop: the table's thin ring and beacon wrappers forwarded one key of the core's answer; their readers ask
## `arrival_rings_of` / `beacon_reads_of` (or `_solo_beacon_reads_of`) directly. RED: bring a wrapper back.
func test_the_arrival_ring_wrappers_are_gone() -> void:
	var sc := _source(CONTROLLER)
	for gone in ["func _reserve_min_enemy_dist_m(", "func repel_ambush_dist_m(", "func beacon_cover(", "const AMBUSH_BEACON_RADIUS_IN"]:
		assert_bool(sc.contains(gone)).override_failure_message("solo_controller.gd still holds %s" % gone).is_false()
	var mn := _source("res://scripts/main.gd")
	for gone in ["func _solo_beacon_cover_of(", "func _solo_nearest_beacon_of("]:
		assert_bool(mn.contains(gone)).override_failure_message("main.gd still holds %s" % gone).is_false()


## D7 (M4) drop: once the rings ask the core, the table's own ring numbers had no reader left (the Infiltrate 3", the
## Repel Ambushers 12", the beacon slack, the beacon radius reader and two unread rule-name constants). RED: bring one back.
func test_the_unread_arrival_ring_constants_are_gone() -> void:
	var sc := _source(CONTROLLER)
	for gone in ["INFILTRATE_MIN_ENEMY_DIST_M", "REPEL_AMBUSHERS_DIST_IN", "BEACON_EPS_M", "func beacon_radius_m(",
			"const RULE_AMBUSH :=", "RULE_AMBUSH_REDEPLOY"]:
		assert_bool(sc.contains(gone)).override_failure_message("solo_controller.gd still holds %s" % gone).is_false()


## D7 drop: the Ambush Beacon rule-name constant lost its last reader with the table's beacon radius reader; the beacon
## circle is the core's (`arrival_rings_of` / `beacon_reads_of`). RED: bring the constant back.
func test_the_ambush_beacon_rule_constant_is_gone() -> void:
	assert_bool(_source(CONTROLLER).contains("RULE_AMBUSH_BEACON")) \
		.override_failure_message("solo_controller.gd still holds RULE_AMBUSH_BEACON").is_false()


## DROP-S1: Who Can Shoot is the core's (`NmlSight.sighted` over a position snapshot, asked by `main._solo_sighted_count`);
## the table's own count is deleted: the per-model loop, the per-pair sight callable and the oval gap gate with its helpers.
## RED: any of them back, or the door no longer asking the core.
func test_the_table_sighted_count_is_gone() -> void:
	var src := _source(MAIN)
	for name in ["_solo_true_los_callable", "_solo_shoot_gap_in", "_solo_nearest_model_gap_in", "_solo_unit_has_oval"]:
		assert_bool(src.contains("\nfunc %s(" % name)).override_failure_message("main.gd still has %s" % name).is_false()
	assert_bool(_source(CONTROLLER).contains("\nstatic func sighted_models(")).override_failure_message(
		"the table's per-model sighted count is back").is_false()
	assert_bool(_span(src, "func _solo_sighted_count(").contains(".sighted(")).override_failure_message(
		"_solo_sighted_count does not ask the core").is_true()


func test_melee_hover_reads_centre_sight_without_deciding_it() -> void:
	var src := _source(MAIN)
	var query := _span(src, "func _solo_has_los(")
	var hover := _span(src, "func _solo_update_los_line(")
	assert_bool(query.contains(".unit_terrain_los(")).override_failure_message("centre sight bypasses the core").is_true()
	assert_bool(query.contains("return false") or query.contains("return true")).is_false()
	assert_bool(hover.contains("_solo_has_los(")).is_true()
	assert_bool(hover.contains("is_aircraft(") or hover.contains(".terrain_los(")).is_false()


## D7 drop: once the judge asked the core, the table's member list for it had no caller left. RED: bring it back.
func test_the_reinforcement_chain_is_gone() -> void:
	assert_bool(_source(CONTROLLER).contains("func reinforcement_chain(")) \
		.override_failure_message("solo_controller.gd still holds reinforcement_chain").is_false()


## D7-R12/R10 + R8 (door + twin drop): the Reinforcement landing band, the enemy ring and the arrival round are the rules
## core's (`NmlCore.reinforcement_zone` via `SoloController.reinforcement_zone_of`, asked for the ORIGINAL unit), and so
## is the whole-copy judge (`NmlCore.reinforcement_place_outcome`). RED: bring a table twin back, or let a reader decide.
func test_the_reinforcement_zone_is_the_cores() -> void:
	var sc := _source(CONTROLLER)
	for gone in ["const REINFORCEMENT_EDGE_IN", "func reinforcement_edge_m(", "func reinforcement_enemy_ring_m(",
			"func reinforcement_arrival_round(", "const AMBUSH_MIN_ENEMY_DIST_M"]:
		assert_bool(sc.contains(gone)).override_failure_message("solo_controller.gd still holds %s" % gone).is_false()
	assert_bool(_span(sc, "static func reinforcement_zone_of(").contains(".reinforcement_zone(")) \
		.override_failure_message("reinforcement_zone_of does not ask the core").is_true()
	assert_bool(_span(sc, "static func reinforcement_place_outcome(").contains(".reinforcement_place_outcome(")) \
		.override_failure_message("reinforcement_place_outcome does not ask the core").is_true()
	var mn := _source(MAIN)
	var arrive := _span(mn, "func _reinforcement_arrive_one(")
	assert_bool(arrive.contains("SoloController.reinforcement_place_outcome(spots.size(), profile_unit.size)")) \
		.override_failure_message("the arrival does not ask the core whether the whole copy arrives").is_true()
	assert_bool(arrive.contains("spots.size() <")).override_failure_message("the arrival judges the whole copy itself").is_false()
	# The copy no longer carries the rule (`reinforcement_copy_rules`): every reader asks for the original's zone.
	for fn in ["func _reinforcement_arrive_one(", "func _reinforcement_lost(", "func _reinforcement_pick_spots(",
			"func _reinforcement_blockers("]:
		assert_bool(_span(mn, fn).contains("reinforcement_zone_of(original)")) \
			.override_failure_message("%s does not ask the core for the original's zone" % fn).is_true()
	assert_bool(_span(mn, "func _reinforcement_sacrifice(").contains("reinforcement_zone_of(unit, round_no)")) \
		.override_failure_message("the removal does not date the copy through the core").is_true()


## one-core-deploy (deploy_sequence): the Scout band, the Scout gap, the zone a placed AI unit is held to and the
## enemies the Scout gap counts are the core's (NmlCore.scout_band, deploy_place "contain", deploy_break
## "enemy_facts"). RED: bring back the epoch copy, the table's band rectangle, or the Scout filter before the door.
func test_no_table_code_keeps_the_scout_band_or_the_scout_gap_filter() -> void:
	var sc := _source("res://scripts/solo/solo_controller.gd")
	assert_str(_span(sc, "static func scout_extended_zone(")).override_failure_message("the table's Scout band zone is back").is_empty()
	for f in ["static func scout_band_in(", "static func scout_gap_in("]:
		var body := _span(sc, f)
		assert_bool(body.contains("\"scout_band\"")).override_failure_message("%s does not ask the core" % f).is_true()
		assert_bool(body.contains("AiActRecorder.EPOCH_73_V36")).override_failure_message("%s keeps its own epoch copy" % f).is_false()
	var place := _span(sc, "func _deploy_place_id(")
	assert_bool(place.contains("res[\"contain\"]")).override_failure_message("_deploy_place_id does not land the core's zone").is_true()
	assert_bool(place.contains("EPOCH_16_FREE_PLACEMENT") or place.contains("scout_extended_zone(")) \
		.override_failure_message("_deploy_place_id decides the held zone itself").is_false()
	var brk := _span(_source("res://scripts/main.gd"), "func table_deploy_break(")
	assert_bool(brk.contains("\"enemy_facts\"")).override_failure_message("table_deploy_break does not hand the enemy facts").is_true()
	assert_bool(brk.contains("or SoloController.unit_has_scout(eu)")).override_failure_message("table_deploy_break filters the Scout enemies itself").is_false()


## one-core-deploy (deploy_sequence): how the deployment doors treat a unit (Strider / Flying, Vanguard and its reach,
## a book chain of 6" or less) is the core's (NmlCore.deploy_unit_kind). RED: let deploy_spot or deploy_finish read a
## rule name, the registry or the book chain itself again.
func test_the_deploy_doors_take_the_unit_kind_from_the_core() -> void:
	var sc := _source("res://scripts/solo/solo_controller.gd")
	for f in ["func deploy_spot(", "func deploy_finish("]:
		var body := _span(sc, f)
		assert_str(body).override_failure_message("%s is gone" % f).is_not_empty()
		assert_bool(body.contains("deploy_unit_kind(")).override_failure_message("%s does not ask the core" % f).is_true()
		for token in ["has_special_rule(", "RulesRegistry.", "<= 6.0"]:
			assert_bool(body.contains(token)).override_failure_message("%s judges the unit itself: %s" % [f, token]).is_false()
	assert_bool(_span(sc, "static func deploy_unit_kind(").contains("\"deploy_unit_kind\"") or _span(sc, "static func deploy_unit_kind(").contains(".deploy_unit_kind(")) \
		.override_failure_message("SoloController.deploy_unit_kind does not ask the core door").is_true()


## one-core-deploy (deploy_reinforcement): the Reinforcement copy's landing flag (Strider / Flying -> the arrival search
## may ignore terrain) is the core's (`NmlCore.deploy_unit_kind` via `SoloController.deploy_unit_kind`), read for the
## ORIGINAL unit; the max base radius the table hands on is measuring, not a rule. RED: let `_reinforcement_pick_spots`
## name the rules itself again.
func test_the_reinforcement_landing_flag_is_the_cores() -> void:
	var pick := _span(_source(MAIN), "func _reinforcement_pick_spots(")
	assert_str(pick).override_failure_message("_reinforcement_pick_spots is gone").is_not_empty()
	assert_bool(pick.contains("SoloController.deploy_unit_kind(original)")) \
		.override_failure_message("_reinforcement_pick_spots does not ask the core for the landing flag").is_true()
	for token in ["has_special_rule(", "Strider", "Flying"]:
		assert_bool(pick.contains(token)).override_failure_message("_reinforcement_pick_spots names the rule itself: %s" % token).is_false()


## Code Red d2 (planner family): the rule facts of the AI estimate's unit context are the core's (`NmlCore.ev_estimate_ctx`,
## `unit::table_estimate_ctx`); `AiEv.ctx_for` reads the unit into the door's view and asks. RED: put a twin back.
func test_the_estimate_unit_facts_are_the_cores() -> void:
	var src := _source("res://scripts/solo/ai_ev.gd")
	assert_bool(_span(src, "static func ctx_for(").contains("core.ev_estimate_ctx(")).override_failure_message("ctx_for must ask the core").is_true()
	for gone in ["static func regen_family_on(", "static func rule_on_defence_family(", "static func guarded_family_on(",
			"static func melee_evasion_on(", "static func _brace_cut(", "static func _parry_dice(", "static func _parry_carrier_dice(",
			"static func aircraft_hit_penalty(", "static func _fortified_over_in(", "static func _regen_target(",
			"const REGEN_MOST_MODELS", "const MOST_MODELS_DEFENCE", "const MOST_MODELS_GUARDED", "const SELF_REPAIR_TARGET"]:
		assert_bool(src.contains(gone)).override_failure_message("ai_ev.gd still holds %s" % gone).is_false()


## Code Red d4 (planner family): the spell record reads and the cast numbers are the core's (`NmlCore.spell_mods_for`,
## `spell_bridge_flag`, `spell_grants_vs`, `spell_grant_source`, `spell_granted_rules`, `spell_cast_target`,
## `spell_cast_success_chance`, `spell_plan_interference`); AiSpell keeps the signatures and asks. RED: put a twin back.
func test_the_spell_record_role_filter_is_the_cores() -> void:
	var src := _source("res://scripts/solo/ai_spell.gd")
	for pair in [["mods_for", "spell_mods_for"], ["bridge_flag_for", "spell_bridge_flag"],
			["attacker_grant_source", "spell_grant_source"], ["attacker_grants_from_target", "spell_grants_vs"],
			["granted_rules_of", "spell_granted_rules"], ["cast_target", "spell_cast_target"],
			["cast_success_chance", "spell_cast_success_chance"], ["plan_interference", "spell_plan_interference"]]:
		var body := _span(src, "static func %s(" % pair[0])
		assert_bool(body.contains("AiEv.core.%s(" % pair[1])).override_failure_message("%s must ask the core" % pair[0]).is_true()
		for gone in ["match role", "for rd in", "for base in", "clampi(", "while inter <"]:
			assert_bool(body.contains(gone)).override_failure_message("%s still holds %s" % [pair[0], gone]).is_false()
	for gone in ["static func _granted_rules_into(", "const BRIDGE_FLAGS", "const CAST_BASE_TARGET", "const AURA_RANGE_IN"]:
		assert_bool(src.contains(gone)).override_failure_message("ai_spell.gd still holds %s" % gone).is_false()


func test_solo_takes_the_core_hold_instruction_before_movement_limits() -> void:
	var src := _source(CONTROLLER)
	var act := _span(src, "func _act(")
	var mission := act.find("_ai_mission_overlay(")
	var instruction := act.find("CoreActivation.solo_hold_instruction(")
	var limits := act.find("CoreActivation.action_gate(")
	assert_bool(mission >= 0 and mission < instruction and instruction < limits and limits < act.find("_solve_planner(")) \
		.override_failure_message("_act must ask the core for Hold after the mission choice and before movement limits").is_true()
	assert_bool(src.contains("hold_and_shoot_rule(")).override_failure_message("_act still has a local Hold rule").is_false()
	var door := _span(_source(ACTIVATION), "static func solo_hold_instruction(")
	assert_str(door).contains("rules_core().solo_hold_instruction(")


## DOOR-I: the AI planner, the previews, the AI volley's shot rows and the tracers ask the rules core whether a shooter
## may fire without line of sight (`CoreActivation.indirect_waives` / `indirect_granted`), so the table's Indirect reads
## are deleted. RED: bring one back.
func test_the_table_indirect_reads_are_gone() -> void:
	var sc := _source(CONTROLLER)
	for gone in ["func has_indirect_ranged(", "func indirect_ignores_los(", "func indirect_needs_hold(",
			"func granted_indirect_of(", "func grants_indirect_to_attackers("]:
		assert_bool(sc.contains(gone)).override_failure_message("solo_controller.gd still holds %s" % gone).is_false()
	var mn := _source(MAIN)
	for gone in ["func _solo_target_grants_indirect(", "func _solo_mods_of_chain("]:
		assert_bool(mn.contains(gone)).override_failure_message("main.gd still holds %s" % gone).is_false()
	assert_bool(_span(_source(ACTIVATION), "static func indirect_waives(").contains(".indirect_waiver(")) \
		.override_failure_message("CoreActivation.indirect_waives must ask NmlCore.indirect_waiver").is_true()


## DROP-R: the AI, the previews, the recorder and the tools read the shooting reach from the core (`NmlCore.shoot_reach`,
## `NmlCore.royal_legion_range_in` through `CoreActivation`), so the table's reach maths is deleted. RED: bring one back.
func test_the_table_reach_maths_is_gone() -> void:
	var sc := _source(CONTROLLER)
	for gone in ["func effective_shoot_reach_in(", "func ranged_shroud_reach_in(", "func ranged_shroud_spec(",
			"func target_range_penalty_in(", "func shooting_range_bonus(", "const ROYAL_LEGION_RANGE_BONUS_IN",
			"const AIRCRAFT_TARGET_RANGE_PENALTY_IN"]:
		assert_bool(sc.contains(gone)).override_failure_message("solo_controller.gd still holds %s" % gone).is_false()
	assert_bool(_source("res://scripts/solo/rules_registry.gd").contains("func best_primitive_param(")) \
		.override_failure_message("rules_registry.gd still holds best_primitive_param").is_false()


## D7 (Rapid Ambush round 1 + set-aside door): the Ambush set-aside and the Rapid Ambush flag are the rules core's
## (`deploy_side_units` "ambush_aside", `reserve_claim` "rapid"); the round-1 beats ask the arrival window. RED: bring the
## table's name constant or a set-aside filter back.
func test_the_ambush_set_aside_and_the_rapid_flag_are_the_cores() -> void:
	var sc := _source(CONTROLLER)
	assert_bool(sc.contains("const RULE_RAPID_AMBUSH")).override_failure_message("solo_controller.gd still holds RULE_RAPID_AMBUSH").is_false()
	assert_bool(_span(sc, "static func set_aside_ambush(").contains("\"ambush_aside\"")) \
		.override_failure_message("set_aside_ambush does not take the core's answer").is_true()
	assert_bool(_span(sc, "func set_aside_human_ambush(").contains("set_aside_ambush(")) \
		.override_failure_message("the guided set-aside does not ask the core").is_true()
	assert_bool(_span(sc, "static func held_reserve_row(").contains("reserve_claim_of(gu)[\"rapid\"]")) \
		.override_failure_message("the held row does not take the core's Rapid Ambush flag").is_true()
	var mn := _source(MAIN)
	assert_bool(_span(mn, "func _set_aside_offtable_ambush(").contains("SoloController.set_aside_ambush(")) \
		.override_failure_message("the Start-Game set-aside does not ask the core").is_true()
	assert_bool(_span(mn, "func _set_aside_offtable_ambush(").contains("reserve_claim_of")) \
		.override_failure_message("the Start-Game set-aside reads the claim itself").is_false()
	for fn in ["func _solo_rapid_ambush_round_one(", "func _hotseat_rapid_ambush_round_one("]:
		assert_bool(_span(mn, fn).contains("arrival_window_of(gu, 1)")) \
			.override_failure_message("%s does not ask the arrival window" % fn).is_true()
		assert_bool(_span(mn, fn).contains("unit_carries_rule")).override_failure_message("%s reads the rule name" % fn).is_false()


## PR-4 (act doors B6 range leg, B9): Quick Shot and the Versatile Reach range inches are the core's
## (`CoreActivation.quick_shot` / `shoot_flags` over `NmlCore.shoot_flags`); the table's four inline Quick Shot reads and
## its Versatile Reach `range_bonus_in` read are gone. RED: bring one back.
func test_the_table_quick_shot_and_versatile_range_reads_are_gone() -> void:
	for path in [CONTROLLER, MAIN]:
		var src := _source(path)
		for gone in ['RulesRegistry.unit_rule_active(unit, "Quick Shot")', '"Versatile Reach", "range_bonus_in"']:
			assert_bool(src.contains(gone)).override_failure_message("%s still holds %s" % [path, gone]).is_false()


## Code Red d2b (planner family): the table's rule reads - the all / most / MOR-06 family quantifiers, the exact-name
## check, the Name(X) rating and the melee/shooting facet gate - are the core's (`NmlCore.ev_rule_on_all` / `_most` /
## `_family`, `rules_has_exact`, `rules_unit_rating`, `rules_facet_applies`). RED: put a twin back.
func test_the_rule_reads_are_the_cores() -> void:
	var ev := _source("res://scripts/solo/ai_ev.gd")
	for gone in ["static func rule_on_all_models(", "static func rule_on_most_models(", "static func most_models_of(",
			"static func most_models_family_on(", "const MOST_MODELS_MOR06", "static func has_exact_rule(",
			"static func unit_rating(", "static func facet_applies("]:
		assert_bool(ev.contains(gone)).override_failure_message("ai_ev.gd still holds %s" % gone).is_false()
	assert_bool(_source(CONTROLLER).contains("static func has_exact_rule(")) \
		.override_failure_message("solo_controller.gd still reads the exact rule name itself").is_false()
	var ctx := _span(ev, "static func ctx_for(")
	assert_bool(ctx.contains("core.ev_estimate_ctx(")).override_failure_message("ctx_for must ask the one estimate-ctx door").is_true()
	for gone_call in ["core.ev_unit_facts(", "core.ev_rule_on_all(", "core.ev_rule_on_most(", "core.ev_rule_on_family(",
			"core.rules_unit_rating(", "core.combat_armored_defense(", "core.combat_charge_over_in(",
			"CoreActivation.counter_facts(", "SoloController.morale_bonus_of(", "RulesRegistry."]:
		assert_bool(ctx.contains(gone_call)).override_failure_message("ctx_for still reads %s" % gone_call).is_false()
	assert_bool(_span(_source(MAIN), "func _solo_rule_on_all_models(").contains(".ev_rule_on_all(")) \
		.override_failure_message("the dice path's all-models read does not ask the core").is_true()
	assert_bool(_span(_source(CONTROLLER), "static func reinforcement_offered(").contains(".rules_has_exact(")) \
		.override_failure_message("the Reinforcement entry does not ask the core").is_true()


## one-core-beats 11.1: the order of the round-start beats is the rules core's (`NmlCore.round_start_beats`); both the solo
## and the both-AI round start run `_solo_round_start`, which takes its beats from the door. RED: the both-AI copy of the
## sequence back, or a beat call in `_solo_round_start` outside the core's list.
func test_the_round_start_beat_order_asks_the_core() -> void:
	assert_bool((ClassDB.instantiate("NmlCore") as Object).has_method("round_start_beats")) \
		.override_failure_message("the core has no round_start_beats door").is_true()
	var mn := _source("res://scripts/main.gd")
	assert_bool(mn.contains("func _solo_both_ai_round_start(")).override_failure_message("the both-AI copy of the round start is back").is_false()
	var body := _span(mn, "func _solo_round_start(")
	assert_bool(body.contains("SoloController.round_start_beats(")).override_failure_message("the round start does not ask the core").is_true()
	assert_bool(_span(mn, "func _solo_run_both_ai_game(").contains("_solo_round_start(")) \
		.override_failure_message("the both-AI game does not run the one round start").is_true()
	var ctl := _span(_source(CONTROLLER), "static func round_start_beats(")
	assert_bool(ctl.contains("\"round_start_beats\"")).override_failure_message("the controller does not ask the core door").is_true()


## Code Red (deploy_arrival): _try_place_reserve_unit passes raw arrival facts to NmlCore.arrive_one and decides none
## of the three arrival rules in GDScript: (1) mission reserve Ambush Beacon waiver, (2) mission distances / zone vs
## unit arrival ring, (3) Strider / Flying terrain class. RED: put any of the three decisions back on the table.
func test_try_place_reserve_unit_hands_raw_arrival_facts_to_the_core() -> void:
	var body := _span(_source(CONTROLLER), "func _try_place_reserve_unit(")
	assert_str(body).is_not_empty()
	for fact in ["\"mission_reserve\"", "\"mission_arrival\"", "\"arrival_rings\"", "\"special_rules\""]:
		assert_bool(body.contains(fact)).override_failure_message("_try_place_reserve_unit must pass raw fact %s" % fact).is_true()
	for gone in ["active_beacons", "mission_land", "min_from_enemy_in", "min_from_marker_in",
			"has_special_rule(\"Strider\")", "has_special_rule(\"Flying\")", "\"flying\""]:
		assert_bool(body.contains(gone)).override_failure_message("_try_place_reserve_unit still decides in GDScript: %s" % gone).is_false()


## Where a move may go (GF/AoF Core Rules v3.6.1 p.1 Movement and Dangerous Terrain): the AI's rest-spot filters, its
## Dangerous corridor, the table clamp and the crossed-bases test ask the rules core (`CoreActivation.rest_spot_legal`,
## `dangerous_corridor_forced`, `clamp_to_table`, `trails_cross_bases`); the spacing packer only packs.
## RED: a table twin is back, or a caller measures the space itself.
func test_the_tables_move_space_answers_are_gone() -> void:
	var src := _source(CONTROLLER)
	for f in ["func _world_forbidden(", "func _path_crosses_terrain(", "func _terrain_matches(", "func _corridor_forced_through(",
			"func trails_cross_unit_bases(", "func _clamp_to_bounds(", "UNIT_SPACING_IN * INCHES_TO_METERS"]:
		assert_bool(src.contains(f)).override_failure_message("the table's move-space answer is back: %s" % f).is_false()
	for header in ["func _objective_fire_anchor(", "func _flank_goal(", "func _solve_position("]:
		var body := _span(src, header)
		assert_bool(body.contains("CoreActivation.rest_spot_legal(")).override_failure_message(
			"%s does not ask the core where a base may rest" % header).is_true()
		assert_bool(body.contains("distance_to(pt) < float(") or body.contains("BOUNDS_MARGIN_M")).override_failure_message(
			"%s measures the rest space itself" % header).is_false()
	assert_bool(_span(src, "func charge_dangerous_toll(").contains("CoreActivation.dangerous_corridor_forced(")) \
		.override_failure_message("the Dangerous toll does not ask the core for its corridor").is_true()
	assert_bool(_span(src, "func teleport_decision(").contains(".rest_spots_legal(")).override_failure_message(
		"Teleport does not ask the core where it may land").is_true()
	assert_bool(_span(_source("res://scripts/solo/core_activation.gd"), "static func crossed_plain(").contains(
		"trails_cross_bases(")).override_failure_message("the door's crossing test does not ask the core").is_true()
