extends GdUnitTestSuite
## The owner of a unit places the wounds of its Dangerous terrain test (GF / AoF Core Rules v3.6.1 p. 1). A right click or
## "Auto-allocate the rest" leaves them to the game. That is an answer as well: the question does not come back, whichever move of
## the activation owed the test, and a second test of the same activation asks again.
## Real: the main scene, the terrain overlay, the drag, the shot or the fight, End and Enter, the prompt with the mouse.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const BASE_IN := 32.0 / 25.4
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 3, "rules": []}
const TWO_WOUNDS := [1, 1, 0, 0, 0, 0, 0, 0, 0]
const ASKED := "CLICK a model per wound"

var _t: SkirmishTable
var _runner: GameUnit
var _guard: GameUnit
var _epoch: int
var _auto_verbs: bool


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	_auto_verbs = GraphicsSettings.auto_action_verbs


func after_test() -> void:
	CoreActivation.finish_replace_pick(false)
	if _t != null:
		_t.teardown()
	_t = null
	GraphicsSettings.auto_action_verbs = _auto_verbs
	AiActRecorder.rules_epoch = _epoch


## `seat`: "H" two players at one table, "S" against the computer, "O" online as the host. Three Tough(3) Runners, so a wound has
## a real choice, and the Guard `away` inches off.
func _table(seat: String, weapon: Dictionary, away: float, rules := ["Hit & Run"]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(199)
	_t.main.child_entered_tree.connect(func(node: Node) -> void:
		if node is PromptCard:   # the questions of other rules are answered with no
			node.call_deferred("resolve", false))
	_t.main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:   # the seeded dice lie, now the table asks
		if str(entry["text"]).ends_with("(each 1)") or str(entry["text"]).begins_with("Melee result:"):
			SoloHarness.instant(_t.main, false))
	_runner = _t.unit("gf", 1, "Runner", 3, 3, 0.0, 0.0, weapon, rules)
	for i in 3:   # 0.1" between the bases, all of them short of the strips
		_runner.models[i].node.global_position.z = (1.36 * i - 1.8) * INCH
	_guard = _t.unit("gf", 2, "Guard", 1, 18, away, 0.0)
	for u: GameUnit in [_runner, _guard]:
		u.unit_properties["faction_folder"] = "custodian_brothers"
	_t.unit("gf", 1, "Spare", 1, 3, -16.0, 14.0)
	_t.unit("gf", 2, "Far", 1, 1, 16.0, 20.0, {})
	if seat == "S":
		RoundHarness.hold_ai_reply_from(_t.main, _t.main.radial_menu_controller.activation_committed)   # each case ends with the activation: no computer's turn into the teardown


func _mine(x_in: float, z_in: float) -> void:
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(x_in * INCH, 0, z_in * INCH))] = TerrainRules.TerrainType.DANGEROUS


## Dangerous ground beside the way of the advance or the charge: only the drag of the step touches it.
func _mines_beside_the_way() -> void:
	for x in range(-6, 15, 3):
		_mine(x + 1.5, 4.5)
		_mine(x + 1.5, 7.5)


## Dangerous ground across the way of a charge: the unit tests for it, and again for the 1" it moves back.
func _mines_across_the_way() -> void:
	for z in [-1.5, 1.5]:
		_mine(4.5, z)


func _said() -> String:
	return "\n".join(_t.lines)


func _asked() -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(ASKED)).size()


func _wounds_taken(gu: GameUnit) -> int:
	return gu.models.reduce(func(sum: int, m: ModelInstance) -> int: return sum + m.wounds_max - (m.wounds_current if m.is_alive else 0), 0)


func _until(what: String, done: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	assert_bool(done.call()).override_failure_message("%s:\n%s" % [what, _said()]).is_true()


## Answers the prompts of `act` until `done`: "right" = a right click, "button" = the strip's button. The question that comes back
## is answered again, eight times at most.
func _play(act: Callable, how: String, done: Callable) -> void:
	assert_bool(SkirmishTable.next_dice(_t.main, TWO_WOUNDS)).is_true()
	SoloHarness.instant(_t.main, true)
	act.call()
	var until := Time.get_ticks_msec() + 30000
	var answers := 0
	while not done.call() and answers < 8 and Time.get_ticks_msec() < until:
		if SoloHarness.wound_prompt_unit(_t.main) != null:
			answers += 1
			if how == "right":
				_mouse(MOUSE_BUTTON_RIGHT, Vector2(900, 500))
			else:
				assert_bool(_click_button("Auto-allocate the rest")).override_failure_message("no button").is_true()
			await _t.runner.simulate_frames(4)
		await get_tree().process_frame
	assert_bool(done.call()).override_failure_message("it does not end, %d answers given:\n%s" % [answers, _said()]).is_true()


func _mouse(button: MouseButton, at: Vector2) -> void:
	for down: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = button
		click.pressed = down
		click.position = at
		click.global_position = at
		_t.main.get_viewport().push_input(click, true)


func _click_button(text: String) -> bool:
	for b: Button in _t.main.find_children("*", "Button", true, false):
		if b.text == text and b.is_visible_in_tree():
			_mouse(MOUSE_BUTTON_LEFT, b.get_global_rect().get_center())
			return true
	return false


func _key(code: Key) -> void:
	for down: bool in [true, false]:
		var key := InputEventKey.new()
		key.keycode = code
		key.pressed = down
		_t.main.get_viewport().push_input(key)


func _ended() -> bool:
	return _runner.is_activated


func _start() -> void:
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()


func _step() -> void:
	var from: Vector3 = _runner.models[0].node.global_position
	await _t.walk(_runner, -0.5, 2.5, int(_t.main.object_manager._movement_cap))
	assert_float(_runner.models[0].node.global_position.distance_to(from) / INCH).override_failure_message("no step:\n" + _said()).is_greater(2.0)


func test_the_step_after_a_shot(seat: String, how: String, test_parameters := [["H", "right"], ["S", "button"], ["O", "right"]]) -> void:
	await _table(seat, RIFLE, 12.0)
	_mines_beside_the_way()
	await _start()
	await _t.shoot(_runner, _guard)
	await _step()
	await _play(func() -> void: await _t.press(_runner, "End activation"), how, _ended)
	assert_int(_asked()).override_failure_message(_said()).is_equal(1)
	assert_int(_wounds_taken(_runner)).override_failure_message(_said()).is_equal(2)


func test_the_step_after_a_charge(seat: String, how: String, test_parameters := [["H", "button"], ["S", "right"]]) -> void:
	await _table(seat, BLADE, 6.0 + BASE_IN)
	_mines_beside_the_way()
	await _start()
	await _t.walk(_runner, 6.0, 0.0, CoreActivation.CAP_CHARGE)
	_t.main.seed_tray_rng(1)
	_t.aim(_runner, _guard, true)
	await _until("no move back", func() -> bool: return CoreActivation.replacing(_runner) and _t.card_open("After melee"))
	_key(KEY_ESCAPE)
	await _until("no step", func() -> bool: return CoreActivation.replacing(_runner) and _t.card_says("Hit & Run: Runner may step out of the melee."))
	await _step()
	await _play(_key.bind(KEY_ENTER), how, _ended)
	assert_int(_asked()).override_failure_message(_said()).is_equal(1)
	assert_int(_wounds_taken(_runner)).override_failure_message(_said()).is_equal(2)


## Two tests in one activation: the advance ends in Dangerous ground and the step leaves it. Each asks once.
func test_two_tests_ask_twice(how: String, test_parameters := [["right"], ["button"]]) -> void:
	await _table("H", RIFLE, 12.0)
	_mines_beside_the_way()
	await _start()
	await _t.walk(_runner, 0.0, 4.0, CoreActivation.CAP_ADVANCE)
	await _play(func() -> void: await _t.shoot(_runner, _guard), how,
		func() -> bool: return _t.toast_shows("Hit & Run") or _said().contains("may step after its shot"))
	assert_int(_asked()).override_failure_message("the test of the advance:\n" + _said()).is_equal(1)
	await _step()
	await _play(func() -> void: await _t.press(_runner, "End activation"), how, _ended)
	assert_int(_asked()).override_failure_message("the test of the step:\n" + _said()).is_equal(2)
	assert_int(_wounds_taken(_runner)).override_failure_message(_said()).is_equal(4)


## The charge crosses Dangerous ground and so does the 1" back: two tests in one go of the core, each asks once.
func test_the_charge_and_its_way_back(seat: String, how: String, test_parameters := [["H", "right"], ["S", "button"], ["O", "button"]]) -> void:
	await _table(seat, BLADE, 6.0 + BASE_IN, [])
	_mines_across_the_way()
	await _start()
	await _t.walk(_runner, 6.0, 0.0, CoreActivation.CAP_CHARGE)
	await _play(func() -> void: _t.aim(_runner, _guard, true), how,
		func() -> bool: return CoreActivation.replacing(_runner) and _t.card_open("After melee"))
	assert_int(_asked()).override_failure_message("the test of the charge:\n" + _said()).is_equal(1)
	await _play(_key.bind(KEY_ESCAPE), how, _ended)
	assert_int(_asked()).override_failure_message("the test of the way back:\n" + _said()).is_equal(2)
	assert_int(_wounds_taken(_runner)).override_failure_message(_said()).is_equal(4)


## The same by the Auto verb: one click walks, fights and moves back, without a question for the way back.
func test_an_auto_charge_and_its_way_back(how: String, test_parameters := [["right"], ["button"]]) -> void:
	GraphicsSettings.auto_action_verbs = true
	await _table("H", BLADE, 6.0 + BASE_IN, [])
	_mines_across_the_way()
	await _start()
	_t.main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:   # seeded dice for the second test as well
		if str(entry["text"]).begins_with("Consolidation: Runner pulls back"):
			SoloHarness.instant(_t.main, true)
			SkirmishTable.next_dice(_t.main, TWO_WOUNDS))
	await _play(func() -> void: SoloHarness.auto_verb(_t.main, _runner, AiDecision.Action.CHARGE, _guard), how, _ended)
	assert_int(_asked()).override_failure_message(_said()).is_equal(2)
	assert_int(_wounds_taken(_runner)).override_failure_message(_said()).is_equal(4)
