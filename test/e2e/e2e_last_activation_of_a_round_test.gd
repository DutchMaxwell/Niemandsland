extends GdUnitTestSuite
## Two humans: the activation that ends a round is judged by the round it belonged to. Its hand-over ends the round and
## closes its session before the table looks at it again, so the player was told to resolve by hand what the rules core had
## already resolved, and an inch bonus for one move outlived that move.

const ROUND := 2
const FACTION := {"Precision Shooter Buff": "human_defense_force", "Ethereal": "ghostly_undead", "Surprise Attack(2)": "alien_hives"}

var t: SkirmishTable
var bearer: GameUnit
var foe: GameUnit
var _handed_over := false
var _limit := GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _limit
	if t != null:
		t.teardown()


## The bearer (player 1, on turn) is the last unit of the round. `reserve`: the round start asks player 2 for an arrival, so
## the hand-over waits for a person.
func _setup(seat: String, system: String, rule: String, reserve := false) -> void:
	t = await SkirmishTable.boot(self, seat)
	t.main.opr_army_manager.current_round = ROUND
	_handed_over = false
	t.main.radial_menu_controller.unit_activated.connect(func(_u: GameUnit) -> void: _handed_over = true)
	bearer = t.unit(system, 1, "Bearer", 1, 3, 0, 0, {}, [rule] if rule != "" else [])
	bearer.unit_properties["faction_folder"] = FACTION.get(rule, "battle_brothers")
	foe = t.unit(system, 2, "Foe", 1, 18, 20, 0)
	foe.is_activated = true
	if reserve:
		t.unit(system, 2, "Reserve", 1, 3, 40, 0, {}, ["Ambush"]).unit_properties["ambush_reserve"] = true
	t.start(bearer)   # Ethereal asks for its landing right away: "Later"
	await _until(func() -> bool:
		if rule == "Ethereal":
			t.press_button("Later")
		return CoreActivation.session_open(bearer.unit_id))
	assert_bool(CoreActivation.session_open(bearer.unit_id)).override_failure_message("the activation opens").is_true()
	await t.runner.simulate_frames(4)


func _until(done: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < 12000:
		await get_tree().process_frame


## Lets the table run until the last activation has gone all the way through its hand-over; `answer` = the button the
## player presses on the way ("" = nothing is asked).
func _until_handed_over(answer: String) -> void:
	var asked := [answer == ""]
	await _until(func() -> bool:
		asked[0] = asked[0] or t.press_button(answer)
		return asked[0] and _handed_over)
	assert_bool(asked[0]).override_failure_message("the question '%s' never came: %s" % [answer, t.lines.slice(-6)]).is_true()
	await t.runner.simulate_frames(6)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the round ended with it").is_equal(ROUND + 1)


func _by_hand() -> Array:
	return t.lines.filter(func(l: String) -> bool: return l.begins_with("Bearer: resolve"))


## A shot closes its activation while the round start still waits for the other player's arrival.
func test_a_shot_that_ends_the_round_leaves_nothing_to_do_by_hand(system: String, test_parameters := [["gf"], ["gff"]]) -> void:
	await _setup("H", system, "Precision Shooter Buff", true)
	t.shoot(bearer, foe)
	await _until_handed_over("None this round — keep waiting")
	assert_int(t.count("Precision Shooter Buff: Bearer")).override_failure_message("the core ran the buff: %s" % [t.lines]).is_equal(1)
	assert_array(_by_hand()).is_empty()


## Nor does its once-per-game burst go off in the round after: an enemy that arrives next to it is not hit.
func test_a_shot_that_ends_the_round_sets_off_no_burst_in_the_next_one(timeout := 120000) -> void:
	await _setup("H", "gf", "Surprise Attack(2)", true)
	var dice: Array = []
	t.main.dice_roller_control.roll_finnished.connect(func(_sum: int) -> void: dice.append(t.main.opr_army_manager.current_round))
	t.main.opr_army_manager.round_advanced.connect(func(_round: int) -> void:
		(foe.models[0] as ModelInstance).node.global_position = Vector3(4 * SkirmishTable.INCH, 0, 0))
	t.shoot(bearer, foe)
	await _until_handed_over("None this round — keep waiting")
	assert_array(dice.filter(func(round_no: int) -> bool: return round_no > ROUND)) \
		.override_failure_message("dice rolled after the round ended: %s" % [t.lines.slice(-8)]).is_empty()
	assert_int(t.count("Surprise Attack")).is_zero()


## The landing window of Ethereal hears the round end in the frame it was answered in, and closes the activation with it.
func test_a_declined_landing_that_ends_the_round_leaves_nothing_to_do_by_hand(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _setup(seat, "aofs", "Ethereal")
	t.end(bearer)
	await _until_handed_over("Skip")
	assert_int(t.count("Ethereal: Bearer stays in place")).is_equal(1)
	assert_array(_by_hand()).is_empty()


## The control: an End the core did not take still names its rule, once.
func test_an_end_the_core_did_not_take_is_still_named(timeout := 120000) -> void:
	await _setup("H", "gff", "Mend")
	await _walk_too_far()
	t.end(bearer)
	await _until_handed_over("")
	assert_array(_by_hand()).is_equal(["Bearer: resolve Mend by hand (activation)"])


## An inch bonus "applied once" goes with the move of its round, also when that move was the round's last one.
func test_the_rounds_last_move_uses_up_its_inch_bonus(drag: bool, test_parameters := [[true], [false]]) -> void:
	await _setup("H", "gff", "")
	t.main._solo_record_spell_mod(bearer, "Great Musician", {"modifier": {"advance_in": 1, "rush_in": 1}, "duration": "once"})
	GraphicsSettings.enforce_movement_limit = true
	var model: Node3D = (bearer.models[0] as ModelInstance).node
	model.add_to_group("miniature")  # The movement limit measures the selected miniatures.
	var start := model.global_position
	if drag:
		await t.walk(bearer, 0.0, -3.0, CoreActivation.CAP_ADVANCE)
	assert_float(model.global_position.distance_to(start) / SkirmishTable.INCH).is_equal_approx(3.0 if drag else 0.0, 0.1)
	t.end(bearer)
	await _until_handed_over("")
	var left: Dictionary = {} if drag else {"advance": 1, "rush": 1}
	assert_dict(bearer.unit_properties.get("spell_move_mod", {})).is_equal(left)


## An activation whose hand-over never ends (the round moves on under its withdrawal question) leaves its note behind. The
## unit's next activation is judged by its own note: `core_first` = the core resolved the dropped one, and not the next.
func test_a_dropped_activation_does_not_answer_for_the_next_one(core_first: bool, test_parameters := [[true], [false]]) -> void:
	await _setup("O", "gff", "Ambush Re-Deployment")
	bearer.unit_properties["faction_folder"] = "elven_jesters"
	bearer.unit_properties["special_rules"] = ["Ambush Re-Deployment", "Precision Spotter"]
	t.unit("gff", 1, "Second", 1, 3, 0, 8)   # the round goes on after the bearer
	SoloHarness.instant(t.main, false)   # the withdrawal is asked
	t.net.is_host = false
	await _end_with_card(core_first)
	assert_object(_card()).override_failure_message("the withdrawal is asked: %s" % [t.lines.slice(-6)]).is_not_null()
	t.net.sync_round_advance()   # the host pressed Next Round: the card closes, the hand-over is dropped
	await t.runner.simulate_frames(6)
	assert_bool(_handed_over).override_failure_message("the old End reaches the new round").is_false()
	assert_array(_by_hand()).override_failure_message("the dropped End names nothing any more").is_empty()
	await t.start(bearer)
	await _end_with_card(not core_first)
	_card().resolve(false)
	await _until_handed_over("")
	assert_array(_by_hand()).is_equal(["Bearer: resolve Precision Spotter by hand (activation)"] if core_first else [])


## A move under Charge that makes no charge and goes farther than a Rush, ended while the table enforces the move limit: the
## core refuses this End and the table ends the activation beside it.
func _walk_too_far() -> void:
	GraphicsSettings.enforce_movement_limit = false
	await t.walk(bearer, 0.0, -15.0, CoreActivation.CAP_CHARGE)
	GraphicsSettings.enforce_movement_limit = true


## Ends the bearer's activation up to its withdrawal card, taken by the core or not (`_walk_too_far`).
func _end_with_card(core: bool) -> void:
	if core:
		t.main.object_manager.set_movement_cap(CoreActivation.CAP_ADVANCE)
	else:
		await _walk_too_far()
	t.end(bearer)
	await _until(func() -> bool: return _card() != null)
	assert_bool(CoreActivation.resolved_by_core(t.main, bearer)).override_failure_message("whether the core took this End").is_equal(core)


func _card() -> PromptCard:
	for c in t.main.get_children():
		if c is PromptCard and not c.is_queued_for_deletion():
			return c
	return null
