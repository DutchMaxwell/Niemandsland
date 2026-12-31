extends GdUnitTestSuite
## A player's charge starts where the unit stood when this activation began. Not where it stood before the player set it up
## in deployment (a placement, a Vanguard move, a Re-Deployment), nor before an activation it has finished (Second Wind);
## and it starts there as well when the table takes the board anew for the charge (after a spell, after Reanimation).
## Real: the main scene, the drags with the mouse, the start of the game, the card's Activate, the Fight click on the enemy.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const BASE_IN := 32.0 / 25.4
const REFUSED := "trail does not match"
const SAVE := "user://charge_start_spot.nml"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 24, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 1, "weapon_rules": []}}

var _t: SkirmishTable
var _runner: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A runner at x = -11 in, a friend that still waits, an enemy ahead of it and one far away that has to walk.
func _table(seat: String, system := "gff", rules := [], folder := "robot_legions", models := 1, foe_x := -2.0) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.main.child_entered_tree.connect(_answer)
	_units(system, rules, folder, models, foe_x)


func _units(system := "gff", rules := [], folder := "robot_legions", models := 1, foe_x := -2.0) -> void:
	_runner = _t.unit(system, 1, "Runner", models, 3, -11.0, 0.0, BLADE.merged({"count": models}, true), rules)
	_runner.unit_properties["faction_folder"] = folder
	_t.unit(system, 1, "Friend", 1, 3, -11.0, -10.0)
	_foe = _t.unit(system, 2, "Near", models, 12, foe_x, 0.0)
	_t.unit(system, 2, "Far", 1, 1, 10.0, 20.0, BLADE)


func _answer(node: Node) -> void:
	if node is PromptCard:
		node.call_deferred("resolve", true)


func _log() -> String:
	return "\n".join(_t.lines)


func _count(needle: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(needle)).size()


func _x(u: GameUnit) -> float:
	return (u.models[0] as ModelInstance).node.global_position.x / INCH


func _named(unit_name: String) -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == unit_name)[0]


func _until(done: Callable, seconds := 20) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < seconds * 1000:
		await get_tree().process_frame


## The drag into base contact and the player's click on the enemy.
func _charge() -> void:
	var fought := _count("Runner charges Near")
	await _t.walk(_runner, _x(_foe) - _x(_runner) - BASE_IN, 0.0, CoreActivation.CAP_CHARGE, _runner.get_alive_models_with_attached())
	assert_float(_x(_runner)).override_failure_message("the drag was refused:\n" + _log()).is_equal_approx(_x(_foe) - BASE_IN, 0.05)
	_t.aim(_runner, _foe, true)
	await _until(func() -> bool: return _count(REFUSED) > 0 or (_count("Runner charges Near") > fought and _runner.is_activated))
	assert_int(_count(REFUSED)).override_failure_message(_log()).is_zero()
	assert_int(_count("Runner charges Near")).override_failure_message(_log()).is_equal(fought + 1)


## The runner is set up by hand, `how` it comes to its place, and the game starts.
func _deployed(how: String) -> void:
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	(_runner.models[0] as ModelInstance).node.global_position.x = -15.0 * INCH
	if how == "Vanguard":
		_runner.unit_properties["vanguard_from"] = [[-15.0 * INCH, 0.0]]
	if how == "Re-Deployment":
		SoloHarness.instant(_t.main, false)   # an unattended table starts without a question
		await _t.press_start()   # the start asks; "yes" = a unit is set up again
		assert_bool(_t.main.opr_army_manager.is_deployment_phase()).override_failure_message("the start did not wait:\n" + _log()).is_true()
	await _t.walk(_runner, 4.0, 0.0, CoreActivation.CAP_OFF)
	assert_float(_x(_runner)).override_failure_message("the drag in deployment was refused:\n" + _log()).is_equal_approx(-11.0, 0.05)
	SoloHarness.instant(_t.main)
	_t.main.opr_army_manager.start_game()


func test_a_charge_after_a_drag_in_deployment(seat: String, how: String, test_parameters := [["H", "tray"], ["S", "tray"],
		["O", "tray"], ["H", "Vanguard"], ["H", "Re-Deployment"]]) -> void:
	await _table(seat, "gff", [] if how == "tray" else [how], "battle_brothers")
	await _deployed(how)
	assert_bool(await _t.start(_runner)).is_true()
	await _charge()


## What the player set up is no move of the first activation.
func test_a_drag_in_deployment_is_no_move_of_the_activation() -> void:
	await _table("H")
	await _deployed("tray")
	assert_bool(await _t.start(_runner)).is_true()
	assert_bool(CoreActivation.has_moved(_t.main, _runner)).is_false()
	await _t.walk(_runner, 0.0, 3.0, CoreActivation.CAP_ADVANCE)
	assert_bool(CoreActivation.has_moved(_t.main, _runner)).is_true()


## A player's press on every figure of `u`, the held pointer carried `dx_in` inches over the table, then let go: the drag
## machine's own door and real pointer events.
func _carry(u: GameUnit, dx_in: float) -> void:
	var om: Node3D = _t.main.object_manager
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	om._deselect_all()
	for m in u.get_alive_models():
		om._add_to_selection((m as ModelInstance).node)
	var a: Vector3 = (u.models[0] as ModelInstance).node.global_position
	var px := cam.unproject_position(Vector3(a.x, 0.0, a.z))
	om._start_dragging(px)
	for i in 8:
		px = cam.unproject_position(Vector3(a.x + dx_in * INCH * (i + 1) / 8.0, 0.0, a.z))
		E2EBoot.motion_canvas(_t.main.get_viewport(), px, Vector2.ZERO, MOUSE_BUTTON_MASK_LEFT)
		await _t.runner.simulate_frames(2)
	E2EBoot.click_canvas(_t.main.get_viewport(), px, false)
	await _t.runner.simulate_frames(4)
	await get_tree().create_timer(0.4).timeout   # the drop tween


## A player's unit is held until its activation begins: a press carried less than half an inch moves and starts nothing and
## no drag stands in the ledger; a longer drag starts the activation once and only then moves. A unit that lacks more than
## its start is held and says so.
func test_no_drag_before_the_start(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat)
	await _carry(_runner, 0.3)
	assert_float(_x(_runner)).override_failure_message("it moved before its Start").is_equal_approx(-11.0, 0.01)
	assert_int(_count("Runner begins its activation.")).override_failure_message(_log()).is_zero()
	assert_array(_t.main.move_trails.ledger.entries_for_unit(_runner.unit_id)).is_empty()
	await _carry(_runner, 3.0)
	assert_int(_count("Runner begins its activation.")).override_failure_message(_log()).is_equal(1)
	assert_float(_x(_runner)).override_failure_message("the drag did not move it:\n" + _log()).is_equal_approx(-8.0, 0.1)
	assert_int(_count("Activate Runner first.")).override_failure_message(_log()).is_zero()
	var friend := _named("Friend")
	var stood := _x(friend)
	await _carry(friend, 3.0)
	assert_float(_x(friend)).override_failure_message("a second unit moved:\n" + _log()).is_equal_approx(stood, 0.01)
	assert_int(_count("Finish Runner's activation first.")).override_failure_message(_log()).is_equal(1)
	await _charge()


## The player brings the runner in from its tray at the start of round 2; it acts and charges in that round. (Reinforcement has no
## drag: the player clicks a spot and a new unit stands there.)
func test_a_charge_in_the_round_of_the_arrival(seat: String, rule: String, test_parameters := [["H", "Ambush"], ["S", "Ambush"],
		["O", "Ambush"], ["H", "Mission Reserve"], ["S", "Mission Reserve"], ["O", "Mission Reserve"]]) -> void:
	await _table(seat, "gff", ["Ambush"] if rule == "Ambush" else [], "battle_brothers", 1, 2.0)
	if seat == "O":
		_t.seat_guest(5.0)
		Reserve.connect_drag_owner(_t.main, _t.net)
	(_runner.models[0] as ModelInstance).node.global_position.x = -60.0 * INCH
	_runner.unit_properties["ambush_reserve"] = true
	if rule == "Mission Reserve":
		_runner.unit_properties.merge({"mission_reserve": true, "mission_arrival_round": 2}, true)
	_t.main.opr_army_manager.current_round = 2
	if seat == "S":
		Reserve.solo_round_start(_t.main, 2)
	else:
		Reserve.start_round(_t.main, 1)
	await _t.runner.simulate_frames(5)
	assert_bool(Reserve.prompt_open(_t.main)).override_failure_message("nobody asks for the arrival:\n" + _log()).is_true()
	await _t.walk(_runner, 49.0, 0.0, CoreActivation.CAP_OFF)
	Reserve.confirm_placed(_t.main)
	await _t.runner.simulate_frames(6)
	assert_bool(SoloController.unit_in_reserve(_runner)).override_failure_message("still in reserve:\n" + _log()).is_false()
	assert_float(_x(_runner)).is_equal_approx(-11.0, 0.05)
	assert_bool(await _t.start(_runner)).override_failure_message("it cannot start:\n" + _log()).is_true()
	assert_bool(CoreActivation.has_moved(_t.main, _runner)).is_false()
	await _charge()


## The first activation of a unit with Second Wind walks `first_in` and ends, the second one is open.
func _second_activation(seat: String, first_in: float, rules := ["Inquisitorial Agent"]) -> void:
	await _table(seat, "gff", rules, "human_inquisition")
	for u: GameUnit in _t.main.opr_army_manager.get_game_units_for_player(2):
		u.is_activated = true   # so the runner's side stays on turn
	assert_bool(await _t.start(_runner)).is_true()
	await _t.walk(_runner, first_in, 0.0, CoreActivation.CAP_ADVANCE)
	await _t.end(_runner)
	await _until(func() -> bool: return _runner.is_activated)
	await _t.runner.simulate_frames(60)
	_t.main.solo_begin_second_wind(_runner)
	await _until(func() -> bool: return not _runner.is_activated)
	assert_bool(_runner.is_activated).override_failure_message("no second activation:\n" + _log()).is_false()
	_runner.casts_current = 2
	assert_bool(await _t.start(_runner)).is_true()


func test_a_charge_in_the_second_activation(seat: String, casts: bool, test_parameters := [["H", false], ["S", false], ["H", true]]) -> void:
	await _second_activation(seat, 3.0, ["Inquisitorial Agent"] + (["Caster(2)"] if casts else []))
	if casts:
		await SoloHarness.cast(_t.main, _runner, TEMPEST, [_foe])
		assert_int(_runner.casts_current).override_failure_message("no spell:\n" + _log()).is_less(2)
	await _charge()


## Taking the second activation back puts the unit where that one began.
func test_a_cancelled_second_activation_goes_back_to_its_own_start() -> void:
	await _second_activation("H", 3.0)
	assert_bool(CoreActivation.has_moved(_t.main, _runner)).is_false()
	await _t.walk(_runner, 0.0, 3.0, CoreActivation.CAP_ADVANCE)
	assert_bool(await _t.press(_runner, "Cancel")).is_true()
	await _t.runner.simulate_frames(10)
	assert_float(_x(_runner)).override_failure_message(_log()).is_equal_approx(-8.0, 0.05)


## The computer has had a turn and moved; the runner's side is on turn again.
func _the_computer_moves() -> void:
	_foe.is_activated = true
	assert_bool(await _t.start(_named("Friend"))).is_true()
	await _t.end(_named("Friend"))
	var far := _named("Far")
	await _until(func() -> bool: return far.is_activated, 60)   # it thinks first
	await _t.runner.simulate_frames(120)
	# It may have chosen to hold: the mover of its turn walks it 2", so its paths are there in every run.
	var goal: Vector3 = (far.models[0] as ModelInstance).node.global_position - Vector3(5.0 * INCH, 0.0, 0.0)
	CoreActivation.unit_move(_t.main.solo_controller, far, AiDecision.Action.ADVANCE, goal, null, 2.0)
	assert_array(_t.main.solo_controller.last_move_paths).override_failure_message("the computer did not move:\n" + _log()).is_not_empty()


## Reanimation brings a model back as the unit activates; the board is taken anew for the charge.
func test_a_charge_after_reanimation(seat: String, after_a_reply: bool, test_parameters := [["H", false], ["S", false], ["O", false],
		["S", true]]) -> void:
	await _table(seat, "gf", ["Reanimation"], "robot_legions", 4)
	if after_a_reply:
		await _the_computer_moves()
	var fallen := _runner.models[3] as ModelInstance
	fallen.wounds_current = 0
	fallen.is_alive = false
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6])).is_true()
	assert_bool(await _t.start(_runner)).is_true()
	assert_bool(fallen.is_alive).override_failure_message("nobody came back:\n" + _log()).is_true()
	await _charge()


## A caster casts, walks and charges; `walks_first`: it walks a little before the spell too.
func test_a_charge_after_a_spell(seat: String, walks_first: bool, after_a_reply: bool, test_parameters := [["H", false, false],
		["S", false, false], ["O", false, false], ["H", true, false], ["S", false, true]]) -> void:
	await _table(seat, "gff", ["Caster(2)"], "human_inquisition")
	if after_a_reply:
		await _the_computer_moves()
	_runner.casts_current = 2
	assert_bool(await _t.start(_runner)).is_true()
	if walks_first:
		await _t.walk(_runner, 2.0, 0.0, CoreActivation.CAP_CHARGE)
	await SoloHarness.cast(_t.main, _runner, TEMPEST, [_foe])
	assert_int(_runner.casts_current).override_failure_message("no spell:\n" + _log()).is_less(2)
	await _charge()


## A player who comes back has lost the open activation, not the move: the unit is started again where it stands, with its Hero.
func test_a_charge_of_an_activation_opened_again(with_hero: bool, test_parameters := [[false], [true]]) -> void:
	await _table("O", "gf")
	if with_hero:
		EquipmentDistributor.attach_hero_to_unit(_t.unit("gf", 1, "Captain", 1, 3, -11.0, 1.5, BLADE), _runner)
	assert_bool(await _t.start(_runner)).is_true()
	await _t.walk(_runner, 2.0, 0.0, CoreActivation.CAP_CHARGE, _runner.get_alive_models_with_attached())
	CoreActivation.reset_all(_t.main)
	assert_bool(await _t.start(_runner)).is_true()
	await _charge()


## Clear Table in a running game: the new armies are set up by hand like the first ones.
func test_a_charge_on_a_cleared_and_newly_set_table(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _table(seat)
	await _deployed("tray")
	assert_bool(await _t.start(_runner)).is_true()
	await _t.walk(_runner, 0.0, 3.0, CoreActivation.CAP_ADVANCE)
	var old: Array = _t.main.opr_army_manager.get_all_game_units().map(func(u: GameUnit) -> Node3D: return (u.models[0] as ModelInstance).node)
	ReplacedTable.clear_table(_t.main)
	for node: Node3D in old:
		if is_instance_valid(node):
			node.queue_free()
	await _t.runner.simulate_frames(5)
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_true()
	_t.lines.clear()
	_units()
	var units: Dictionary = _t.main.opr_army_manager.game_units
	for u: GameUnit in units.values():   # an army set up anew has new ids; the test table names them after the unit
		units.erase(u.unit_id)
		u.unit_id = GameUnit.generate_unit_id()
		units[u.unit_id] = u
	await _deployed("tray")
	assert_bool(await _t.start(_runner)).override_failure_message("it cannot start:\n" + _log()).is_true()
	assert_bool(CoreActivation.has_moved(_t.main, _runner)).override_failure_message("the set up counts as a move").is_false()
	await _charge()


## Control: a file loaded into the running game starts with an empty move ledger.
func test_a_charge_after_a_load(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _table(seat)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # as spawned models stand: only these are saved
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	await _deployed("tray")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_bool(await _t.start(_runner)).is_true()
	await _t.walk(_runner, 0.0, 3.0, CoreActivation.CAP_ADVANCE)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(10)
	_runner = _named("Runner")
	_foe = _named("Near")
	assert_bool(await _t.start(_runner)).override_failure_message("the loaded unit cannot start:\n" + _log()).is_true()
	assert_bool(CoreActivation.has_moved(_t.main, _runner)).is_false()
	await _charge()
