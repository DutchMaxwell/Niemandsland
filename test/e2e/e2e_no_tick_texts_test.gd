extends GdUnitTestSuite
## "No AI without its tick" (#1719), the player-visible texts. On a table with no AI seat — (a) a local
## Automatic table, (b) a ticked game whose tick came off — three texts still spoke "you vs NACHTMAHR":
## the game-over verdict ("You win — NACHTMAHR yields."), the morale roll of a human attack ("AI (X)")
## and the cast step ("NACHTMAHR interferes" — its calculus spent the other player's tokens).
## Real: scenes/main.tscn, the real hotseat round end, _run_human_shooting / _run_human_melee and
## _run_human_cast with the real InterferenceDialog card.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _saved: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_saved = [SoloController.mission_scoring, SoloController.mission_vp.duplicate(),
		SoloController.mission_markers.duplicate(true)]
	SoloController.mission_scoring = ""
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC


func after_test() -> void:
	CoreActivation.reset_all(_main)
	SoloController.mission_scoring = _saved[0]
	SoloController.mission_vp = _saved[1]
	SoloController.mission_markers = _saved[2]
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _reg(pid: int, unit_name: String, x_in: float, models: int = 1, rules: Array = []) -> GameUnit:
	var at: Array = []
	for i in models:
		at.append(Vector3(x_in * INCH, 0.0, 0.02 * i))
	var u := E2EBoot.make_unit(_main, pid, unit_name, at)
	u.unit_properties["special_rules"] = rules
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## Quality 2+ with 8 attacks — a melee weapon at range 0.
func _armed(unit_name: String, range_in: int) -> GameUnit:
	var u := _reg(1, unit_name, 0.0)
	u.unit_properties["quality"] = 2
	var opr := OPRApiClient.OPRUnit.new()
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rifle" if range_in > 0 else "Blade"
	w.range_value = range_in
	w.attacks = 8
	var ws: Array[OPRApiClient.OPRWeapon] = [w]
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	return u


## The player's own volley through the core door: the activation is opened first (the Fire! button's path), then the
## door shoots; false from the door would mean the table is left to resolve it.
func _door_fire(attacker: GameUnit, target: GameUnit) -> void:
	assert_bool(CoreActivation.open_session(_main, attacker)).override_failure_message("no activation session for the attacker").is_true()
	var took: bool = await CoreActivation.human_shoot(_main, attacker, target)
	assert_bool(took).override_failure_message("the core door did not take the volley (the table would resolve it)").is_true()
	CoreActivation.close_session(_main, attacker.unit_id)


func _log_from(start: int) -> String:
	var t := ""
	for e in _main.battle_log.entries().slice(start):
		t += str((e as Dictionary)["text"]) + "\n"
	return t


func _assert_no_ai(text: String, what: String) -> void:
	var leak := RegEx.create_from_string("\\bAI\\b|NACHTMAHR|\\bYou\\b|\\byour\\b").search(text)
	assert_object(leak).override_failure_message("%s speaks 'you vs NACHTMAHR' without a tick ('%s'):\n%s" % [
		what, leak.get_string() if leak != null else "", text]).is_null()


func _activate(unit: GameUnit) -> void:
	await _main.radial_menu_controller._toggle_activation({"game_unit": unit})
	await _runner.simulate_frames(4)
	if not unit.is_activated and CoreActivation.session_open(unit.unit_id):
		await _main.radial_menu_controller._toggle_activation({"game_unit": unit})   # a core activation is Start then End
		await _runner.simulate_frames(4)
	await E2EBoot.settle(get_tree())


func _untick_after_a_ticked_game() -> void:
	_main._on_solo_ai_toggled(true, 2)   # a ticked game earlier in the session builds its controller…
	SoloHarness.controller(_main)
	_main._on_solo_ai_toggled(false, 2)  # …then the tick comes off


# --- 2. The morale roll of a human attack ---

# --- 3. The cast step: the opponent decides its own interference ---

func _interference_card() -> PromptCard:
	for n in _main.get_children():
		if n is InterferenceDialog:
			for c in n.get_children():
				if c is PromptCard and (c as PromptCard).title == "Enemy spell!":
					return c
	return null


## The door's own boost prompt ("Boost your cast?"), answered "no boost".
func _boost_card() -> PromptCard:
	for n in _main.get_children():
		if n is InterferenceDialog:
			for c in n.get_children():
				if c is PromptCard and (c as PromptCard).title == "Boost your cast?":
					return c
	return null


func test_a_two_human_cast_asks_the_opponent_never_nachtmahr(timeout := 120000) -> void:
	var seer := _reg(1, "Seer", 0.0, 1, ["Caster(2)"])
	seer.unit_properties["game_system"] = "aof"
	seer.unit_properties["faction_folder"] = "dwarves"   # a book with spell data (Rune of Spite)
	seer.casts_current = 2
	var foe := _reg(2, "Raiders", 10.0)
	var witch := _reg(2, "Witch", -6.0, 1, ["Caster(2)"])   # behind the seer: nothing blocks its sight
	witch.casts_current = 2
	SoloHarness.controller(_main)
	assert_bool(CoreActivation.open_session(_main, seer)).override_failure_message("no activation session for the caster").is_true()
	var start: int = _main.battle_log.entries().size()
	var done := [false]
	(func() -> void:
		await _main._run_human_cast(seer, seer, {"name": "Rune of Spite", "threshold": 1}, [foe])
		done[0] = true).call()
	var card: PromptCard = null
	for _i in 300:
		var boost := _boost_card()
		if boost != null:
			boost.resolve(0)   # the caster's own pool prompt: no boost
		card = _interference_card()
		if card != null or done[0]:
			break
		await get_tree().process_frame
	assert_object(card).override_failure_message("P2 was never asked to interfere:\n%s" % _log_from(start)).is_not_null()
	if card != null:
		card.resolve(1)   # P2 spends ONE token — the player's own choice
	for _i in 300:
		if done[0]:
			break
		await get_tree().process_frame
	var text := _log_from(start)
	_assert_no_ai(text, "the two-human cast")
	CoreActivation.close_session(_main, seer.unit_id)
	assert_int(witch.casts_current).override_failure_message("P2's tokens were not spent by P2's choice:\n%s" % text).is_equal(1)
	await E2EBoot.settle(get_tree())


func _picker() -> SpellPickerDialog:
	for n in _main.get_children():
		if n is SpellPickerDialog and not n.is_queued_for_deletion():
			return n
	return null


## The legal targets follow the CASTER: P2's friendly spell offers P2's units, its enemy spell P1's.
func test_a_p2_cast_offers_targets_from_its_own_sides(timeout := 120000) -> void:
	var shaman := _reg(2, "Shaman", 0.0, 1, ["Caster(2)"])
	shaman.unit_properties["game_system"] = "aof"
	shaman.unit_properties["faction_folder"] = "orcs"   # a book with spell data
	shaman.casts_current = 2
	_reg(2, "Boyz", -6.0, 3)
	_reg(1, "Rifles", 6.0, 3)
	SoloHarness.controller(_main)
	assert_bool(CoreActivation.open_session(_main, shaman)).override_failure_message("no activation session for the caster").is_true()
	_main._hotseat_turn = TwoHumanTurn.new()
	_main._hotseat_turn.side_on_turn = 2   # P2 is on turn
	var start: int = _main.battle_log.entries().size()
	_main.solo_begin_cast(shaman)   # not awaited: the picker waits for its click
	var picker: SpellPickerDialog = null
	for _i in 120:
		picker = _picker()
		if picker != null:
			break
		await get_tree().process_frame
	assert_object(picker).override_failure_message("no spell picker for P2's caster:\n%s" % _log_from(start)).is_not_null()
	if picker == null:
		return
	for b in picker.find_children("*", "Button", true, false):
		if not (b as Button).disabled and (b as Button).text.contains("token"):   # the first affordable spell
			(b as Button).pressed.emit()
			break
	for _i in 60:
		if _main._solo_target_mode.has("cast_valid"):
			break
		await get_tree().process_frame
	var spec: Dictionary = (_main._solo_target_mode.get("cast_entry", {}) as Dictionary).get("target", {})
	var want := 2 if str(spec.get("side", "enemy")) == "friendly" else 1
	var cands: Array = _main._solo_target_mode.get("cast_valid", [])
	assert_bool(cands.is_empty()).override_failure_message("P2's spell offered no target:\n%s" % _log_from(start)).is_false()
	for c in cands:
		assert_int(int((c as GameUnit).unit_properties["player_id"])).override_failure_message(
			"P2's %s spell offers %s (P%d)" % [spec.get("side", "enemy"), (c as GameUnit).get_name(),
			int((c as GameUnit).unit_properties["player_id"])]).is_equal(want)
	_main._solo_end_targeting()


# --- 1. The game-over verdict ---

func _assert_game_over_by_name(path: String) -> void:
	var p1 := _reg(1, "Rifles", -10.0, 3)
	var p2 := _reg(2, "Raiders", 10.0, 2)
	_main.opr_army_manager.current_round = _main._solo_total_rounds()
	_main._solo_game_finished = false
	var start: int = _main.battle_log.entries().size()
	await _activate(p1)
	await _activate(p2)   # both spent in the final round -> the summary
	var text := _log_from(start)
	assert_str(text).override_failure_message("%s: the game did not end:\n%s" % [path, text]).contains("=== GAME OVER")
	assert_str(text).override_failure_message("%s: the verdict names no player:\n%s" % [path, text]).contains("P1 wins")
	_assert_no_ai(text, path + ": the game-over summary")


func test_automatic_table_game_over_names_the_players(timeout := 120000) -> void:
	await _assert_game_over_by_name("(a) Automatic table")


func test_a_removed_tick_game_over_names_the_players(timeout := 120000) -> void:
	_untick_after_a_ticked_game()
	await _assert_game_over_by_name("(b) tick removed")


# --- 4. The activation line ---

## The radial activation's battle-log line names the unit's player the way the other player lines do
## ("Objective 1 seized by P1 (Alpha Company)"): "Rifles activated by P1 (Alpha Company)" — never
## "(you)" (a table without an AI seat has no "you" at its shared screen), never nested parentheses.
func _assert_activation_by_name(path: String) -> void:
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Alpha Company"
	_main.opr_army_manager.armies[1] = army
	var p1 := _reg(1, "Rifles", -10.0, 3)
	var start: int = _main.battle_log.entries().size()
	await _activate(p1)
	var text := _log_from(start)
	var lines: PackedStringArray = text.split("\n")
	assert_bool(lines.has("Rifles activated by P1 (Alpha Company)")).override_failure_message(
		"%s: the activation line is not 'Rifles activated by P1 (Alpha Company)':\n%s" % [path, text]).is_true()
	assert_str(text).override_failure_message("%s: the activation line says 'you' without a tick:\n%s" % [path, text]) \
		.not_contains("(you)")
	assert_bool(text.contains("((") or text.contains("))")).override_failure_message(
		"%s: nested parentheses in the log:\n%s" % [path, text]).is_false()


func test_automatic_table_activation_names_the_player(timeout := 120000) -> void:
	await _assert_activation_by_name("(a) Automatic table")


func test_a_removed_tick_activation_names_the_player(timeout := 120000) -> void:
	_untick_after_a_ticked_game()
	await _assert_activation_by_name("(b) tick removed")


## The tray's dice seed for the morale fixtures: a free stream once let all of the defender's saves come up 6 at
## Defense 6+, so no wound, no morale roll and no line to check. Seeded, the strike always wounds.
const MORALE_DICE_SEED := 1


## 11 of 20 models stand, Defense 6+: any wound drops the unit to half, 8 wounds cannot wipe it.
func _assert_morale_by_name(melee: bool) -> void:
	_main.seed_tray_rng(MORALE_DICE_SEED)
	var attacker := _armed("Rifles", 0 if melee else 24)
	var foe := _reg(2, "Raiders", 0.6 if melee else 8.0, 20)
	foe.unit_properties["defense"] = 6
	for i in range(11, 20):
		(foe.models[i] as ModelInstance).is_alive = false   # the far end of the line
	SoloHarness.controller(_main)
	var start: int = _main.battle_log.entries().size()
	if melee:
		CoreActivation.open_session(_main, attacker)   # the Charge button opens the activation
		await SoloHarness.human_charge(_main, attacker, foe, true)
	else:
		await _door_fire(attacker, foe)
	var text := _log_from(start)
	assert_bool(text.contains("Raiders passes morale") or text.contains("Raiders fails morale")) \
		.override_failure_message("fixture: no morale result:\n%s" % text).is_true()
	_assert_no_ai(text, "the %s morale roll" % ("melee" if melee else "shooting"))


func test_a_volley_morale_roll_names_the_defending_player(timeout := 120000) -> void:
	await _assert_morale_by_name(false)


func test_a_melee_morale_roll_names_the_losing_player(timeout := 120000) -> void:
	await _assert_morale_by_name(true)
