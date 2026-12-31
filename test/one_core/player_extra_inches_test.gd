extends GdUnitTestSuite
## A player's extra inches. Bounding, Wolfborn, Wave-Step, Rapid Blink (army books 3.6.1: "When this unit is activated, you may
## move all models with this rule in it by up to ..."): rolled once at the start of the player's activation, with the AI's own
## roll. Versatile Reach (+2" when charging) and Rapid Charge Mark (+4") on a charge the player drags: its target is the enemy
## the drop touches. RED before: nobody rolled, the drag stopped at the plain band and every longer drop was refused.
## Real: the main scene, NmlCore, the player's own doors (Start, drop check, Fight, Cancel). Constructed: plain units.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 2, "count": 1, "rules": []}
const EDGE_IN := 1.26   # two 32 mm bases: centre distance minus gap
const MARK := {"spell": "Rapid Charge Mark", "hit_mod": 0, "def_mod": 0, "casting_mod": 0, "morale_mod": 0, "range_in": 0,
	"advance_in": 0, "rush_in": 0, "grants_rule": "Rapid Charge", "scope": "", "beneficiary": "attackers", "duration": "once",
	"no_live_grant": true}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _enforce_before: bool
var _lines: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main, true)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main)
	CoreActivation.reset_all(_main)
	_enforce_before = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	CoreActivation.reset_all(_main)
	GraphicsSettings.enforce_movement_limit = _enforce_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


func _said(part: String) -> int:
	return _lines.filter(func(l: String) -> bool: return l.contains(part)).size()


func _unit(player: int, unit_name: String, x_in: float, system: String, faction: String, rules: Array) -> GameUnit:
	return ParityTable._make_unit(_main, {"player": player, "name": unit_name, "models": 1, "x_in": x_in, "z_step_in": 1.3,
		"quality": 4, "defense": 4, "tough": 1, "game_system": system, "faction_folder": faction, "rules": rules}, BLADE)


## Starts `gu`'s activation with a die that shows `d3` (0: whatever the controller's stream gives).
func _start(gu: GameUnit, d3 := 0) -> void:
	var rng := RandomNumberGenerator.new()
	for seed_value in range(1, 200):
		rng.seed = seed_value
		if d3 == 0 or int((CoreActivation.bounding_roll(gu, rng).get("faces", [d3]) as Array)[0]) == d3:
			_main.solo_controller._rng.seed = seed_value
			break
	assert_bool(await _main.core_activation_start(gu)).is_true()


## The core's verdict on a drop of `gu` `d_in` straight ahead by `mode`; the model stays there when `keep`.
func _drop(gu: GameUnit, d_in: float, mode: int, keep := false, dir := Vector3.RIGHT) -> Dictionary:
	var node: Node3D = (gu.models[0] as ModelInstance).node
	var from := node.global_position
	node.global_position = from + dir * d_in * INCH
	var r := CoreActivation.place(_main, gu, mode, {})
	if not keep:
		node.global_position = from
	return r


func test_the_start_rolls_once_and_ring_cap_and_drop_agree() -> void:
	for d3: int in [1, 3]:
		var gu := _unit(1, "Wolf%d" % d3, 0.0, "gff", "wolf_brothers", ["Wolfborn"])
		var node: Node3D = (gu.models[0] as ModelInstance).node
		assert_int(int(_main.movement_range_controller.ui_bands_for_model(node)["advance"])).override_failure_message("before the start: the best roll").is_equal(9)
		await _start(gu, d3)
		var band: float = 6.0 + d3
		assert_float(float(CoreActivation.bands(_main, gu)["advance"])).is_equal(band)
		assert_float(float(CoreActivation.bands(_main, gu)["rush"])).is_equal(12.0 + d3)
		assert_int(int(_main.movement_range_controller.ui_bands_for_model(node)["advance"])).is_equal(int(band))
		assert_bool(bool(_drop(gu, band, CoreActivation.CAP_ADVANCE)["ok"])).override_failure_message("%.0f in" % band).is_true()
		assert_bool(bool(_drop(gu, band + 0.2, CoreActivation.CAP_ADVANCE)["ok"])).is_false()
		assert_int(_said("Wolfborn: %s rolled %d\" of D3\"" % [gu.get_name(), d3])).is_equal(1)
		_main.core_activation_cancel(gu)
		CoreActivation.reset_all(_main)


func test_cancel_and_a_new_start_keep_the_roll_and_the_next_round_rolls_again() -> void:
	var gu := _unit(1, "Wolf", 0.0, "gff", "wolf_brothers", ["Wolfborn"])
	await _start(gu, 1)
	await _main.core_activation_cancel(gu)
	assert_bool(CoreActivation.session_open(gu.unit_id)).is_false()
	await _start(gu, 3)   # a second roll would show 3
	assert_float(CoreActivation.rolled_inches(gu)).is_equal(1.0)
	assert_int(_said("Wolf rolled")).is_equal(1)
	await _main.core_activation_cancel(gu)
	_main.opr_army_manager.current_round = 2
	await _start(gu, 3)
	assert_float(CoreActivation.rolled_inches(gu)).is_equal(3.0)
	assert_int(_said("Wolf rolled")).is_equal(2)


## Second Wind activates a unit a second time in the round, and the inches are rolled "when this unit is activated". RED before:
## the roll was kept for the round, so the second activation moved by the first one's inches.
func test_second_wind_rolls_again_and_a_cancel_there_does_not() -> void:
	var gu := _unit(1, "Agent", 0.0, "gff", "human_inquisition", ["Bounding", "Inquisitorial Agent"])
	await _start(gu, 1)
	var first := CoreActivation.rolled_inches(gu)
	assert_float(first).is_greater(0.0)
	await _main.core_activation_cancel(gu)
	gu.is_activated = true
	assert_str(_main.solo_controller.spend_second_wind(gu)).is_equal("Inquisitorial Agent")
	await _start(gu, 3)
	assert_float(CoreActivation.rolled_inches(gu)).is_equal(first + 2.0)
	assert_int(_said("Agent rolled")).is_equal(2)
	await _main.core_activation_cancel(gu)
	await _start(gu, 1)
	assert_float(CoreActivation.rolled_inches(gu)).override_failure_message("a Cancel rolls nothing new").is_equal(first + 2.0)
	assert_int(_said("Agent rolled")).is_equal(2)


func test_a_unit_without_the_rule_draws_no_die_and_keeps_its_bands() -> void:
	var gu := _unit(1, "Plain", 0.0, "gff", "wolf_brothers", [])
	_main.solo_controller._rng.seed = 7
	var before: int = _main.solo_controller._rng.state
	assert_bool(await _main.core_activation_start(gu)).is_true()
	assert_int(_main.solo_controller._rng.state).is_equal(before)
	assert_float(float(CoreActivation.bands(_main, gu)["advance"])).is_equal(6.0)
	assert_bool(gu.unit_properties.has("bounding_roll")).is_false()


## A charge by drag with `rules` at an enemy `gap_in` away: the drag cap, the drop into contact, the fight.
func _charge(faction: String, rules: Array, gap_in: float, foe_rules: Array = [], marked := false, d3 := 0) -> Dictionary:
	_lines.clear()
	var gu := _unit(1, "Charger", 0.0, "aofs", faction, rules)
	var foe := _unit(2, "Foe", gap_in + EDGE_IN, "aofs", "dark_elves", foe_rules)
	if marked:
		foe.unit_properties["spell_records"] = [MARK]
	await _start(gu, d3)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	var out := {"cap": float(CoreActivation.bands(_main, gu)["charge"]), "aside": bool(_drop(gu, gap_in, CoreActivation.CAP_CHARGE, false, Vector3.BACK)["ok"])}
	var intent: Dictionary = _main.solo_controller.player_intent(gu, AiDecision.Action.CHARGE, foe)
	out["target"] = str(intent.get("refused", ""))
	var suggested: GameUnit = _main.solo_controller.suggest_target(gu, AiDecision.Action.CHARGE)
	assert_bool(suggested == foe).override_failure_message("charge suggestion at %.1f inches" % gap_in).is_equal(out["target"] == "")
	var r := _drop(gu, gap_in, CoreActivation.CAP_CHARGE, true)
	out["drop"] = bool(r["ok"]) and bool(_drop(gu, 0.0, CoreActivation.CAP_CHARGE, true)["ok"])   # dropped twice, said once
	if out["drop"]:
		var fought := CoreActivation.human_charges
		await CoreActivation.human_charge(_main, gu, foe)
		out["fought"] = CoreActivation.human_charges - fought
	CoreActivation.reset_all(_main)
	for u in [gu, foe]:
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		if is_instance_valid((u as GameUnit).models[0].node):
			(u as GameUnit).models[0].node.free()
	return out


func test_versatile_reach_charges_two_inches_farther_by_drag_and_by_target() -> void:
	assert_dict(await _charge("sky_city_dwarves", ["Versatile Reach"], 13.0)).is_equal({"cap": 14.0, "aside": false, "target": "", "drop": true, "fought": 1})
	assert_int(_said("Versatile Reach: Charger picks +2\" when charging")).is_equal(1)
	var far := await _charge("sky_city_dwarves", ["Versatile Reach"], 14.5)
	assert_array([far["cap"], far["drop"], far["target"] != ""]).is_equal([12.0, false, true])
	var near := await _charge("sky_city_dwarves", ["Versatile Reach"], 11.0)
	assert_array([near["cap"], near["drop"], near["fought"]]).is_equal([12.0, true, 1])
	assert_int(_said("Versatile Reach: Charger picks")).override_failure_message("a charge within the band picks nothing").is_equal(0)


## The two inches are measured from where the models stand now. An enemy asked at 17" who then stands at 13.5", with nothing else
## changed, is charged; back at 17" he is not. RED before: the answer came from the board of the first question.
func test_versatile_reach_is_measured_from_where_the_models_stand_now() -> void:
	var gu := _unit(1, "Charger", 0.0, "aofs", "sky_city_dwarves", ["Versatile Reach"])
	var foe := _unit(2, "Foe", 17.0 + EDGE_IN, "aofs", "dark_elves", [])
	await _start(gu)
	for step: Array in [[0.0, false], [-3.5, true], [3.5, false], [-3.5, true]]:
		foe.models[0].node.global_position.x += float(step[0]) * INCH
		_asked(gu, foe, step[1])
	await SoloHarness.auto_verb(_main, gu, AiDecision.Action.CHARGE, foe)
	assert_int(_said("Versatile Reach: Charger picks +2\" when charging")).override_failure_message("\n".join(_lines)).is_equal(1)
	assert_int(_said("Charger charges Foe")).override_failure_message("\n".join(_lines)).is_equal(1)


## The same with the player's own hand: he picks the unit up, asks, picks it up again in the same activation and asks again.
func test_versatile_reach_after_a_second_pick_up() -> void:
	await _picked_up_twice()


## A board taken to replay the unit's move has it back on its start. It never answers for where the unit stands now.
func test_versatile_reach_never_reads_a_board_of_the_start() -> void:
	var pair := await _picked_up_twice()
	pair[1].unit_properties["act_moved_round"] = 1   # something else has changed: the next board taken would be stored
	_main.solo_controller._core_node_ready().release(CoreActivation.capture(_main, false, pair[0]))
	_after_drop(pair[0], pair[1], true)


## A unit drawn by hand from 17" to 13.5" in two pick-ups of one activation, asked after each.
func _picked_up_twice() -> Array:
	var gu := _unit(1, "Charger", 0.0, "aofs", "sky_city_dwarves", ["Versatile Reach"])
	var foe := _unit(2, "Foe", 17.0 + EDGE_IN, "aofs", "dark_elves", [])
	var hand := SkirmishTable.over(self, _main, _runner)
	await _start(gu)
	for step: Array in [[1.0, false], [2.5, true]]:
		var was := CoreActivation.melee_gap_in(gu, foe)
		await hand.walk(gu, step[0], 0.0, CoreActivation.CAP_CHARGE)
		assert_float(was - CoreActivation.melee_gap_in(gu, foe)).override_failure_message("the drag").is_equal_approx(step[0], 0.05)
		_after_drop(gu, foe, step[1])
	return [gu, foe]


## The current gap still decides the extra inches, even though a drag rules out an automatic charge.
func _after_drop(gu: GameUnit, foe: GameUnit, reaches: bool) -> void:
	var sc: SoloController = _main.solo_controller
	var band := CoreActivation.charge_band_vs(sc, gu, foe, 12.0)
	var extra := float(band["versatile_in"])
	assert_float(extra).is_equal(2.0 if reaches else 0.0)
	assert_bool(sc.charge_illegal_why(gu, foe, 12.0 + extra).is_empty()).is_equal(reaches)
	var intent := sc.player_intent(gu, AiDecision.Action.CHARGE, foe)
	assert_str(str(intent.get("refused", ""))).is_equal("already moved this activation")


## The table is read again only after somebody moved: with the core's stored board taken away a second question finds none.
func test_a_question_nobody_moved_for_reads_the_table_once() -> void:
	var gu := _unit(1, "Charger", 0.0, "aofs", "sky_city_dwarves", ["Versatile Reach"])
	var foe := _unit(2, "Foe", 13.5 + EDGE_IN, "aofs", "dark_elves", [])
	var other := _unit(2, "Other", -30.0, "aofs", "dark_elves", [])
	var picks := func(target: GameUnit) -> float: return float(CoreActivation.charge_band_vs(_main.solo_controller, gu, target, 12.0)["versatile_in"])
	assert_array([picks.call(foe), picks.call(other)]).is_equal([2.0, 0.0])
	_main.solo_controller._core_node_ready().reach_board_clear()
	assert_array([picks.call(foe), picks.call(other)]).is_equal([0.0, 0.0])
	other.models[0].node.global_position.x += INCH
	assert_array([picks.call(foe), picks.call(other)]).is_equal([2.0, 0.0])


## May `gu` charge `foe` from where both stand? Asked for the player's automatic charge.
func _asked(gu: GameUnit, foe: GameUnit, reaches: bool) -> void:
	var why := str(_main.solo_controller.player_intent(gu, AiDecision.Action.CHARGE, foe).get("refused", ""))
	assert_bool(why.is_empty()).override_failure_message("%.1f in: %s" % [CoreActivation.melee_gap_in(gu, foe), why]).is_equal(reaches)


func test_a_marked_enemy_is_charged_four_inches_farther_by_drag() -> void:
	assert_dict(await _charge("dark_elves", [], 15.0, [], true)).is_equal({"cap": 16.0, "aside": false, "target": "", "drop": true, "fought": 1})
	assert_bool(bool((await _charge("dark_elves", [], 15.0))["drop"])).override_failure_message("no mark").is_false()


func test_melee_shrouding_cuts_a_charge_by_drag() -> void:
	var cut := await _charge("sky_city_dwarves", [], 11.0, ["Melee Shrouding"])   # 12" - 2"
	assert_array([cut["drop"], cut["target"] != ""]).is_equal([false, true])
	assert_bool(bool((await _charge("sky_city_dwarves", [], 9.5, ["Melee Shrouding"]))["drop"])).is_true()


## Gives `gu`'s model a body the mouse can hit; the plain units of this suite have none.
func _clickable(gu: GameUnit) -> void:
	var body := StaticBody3D.new()
	body.set_meta("game_unit", gu)
	var shape := CollisionShape3D.new()
	shape.shape = CylinderShape3D.new()
	(shape.shape as CylinderShape3D).radius = 0.016
	(shape.shape as CylinderShape3D).height = 0.032
	shape.position.y = 0.016
	body.add_child(shape)
	(gu.models[0] as ModelInstance).node.add_child(body)


## An 11" drop touches a plain enemy (12") and one with Melee Shrouding (10"). The click on the shrouded one is refused and
## the pick stays open; the plain one is fought. RED before: the click asked for contact only and the shrouded one was fought.
func test_a_drop_that_touches_two_enemies_fights_only_the_one_its_band_reaches() -> void:
	var gu := _unit(1, "Charger", 0.0, "aofs", "sky_city_dwarves", [])
	var plain := _unit(2, "Plain", 11.0 + EDGE_IN, "aofs", "dark_elves", [])
	var veiled := _unit(2, "Veiled", 11.0, "aofs", "dark_elves", ["Melee Shrouding"])
	(veiled.models[0] as ModelInstance).node.global_position += Vector3.BACK * EDGE_IN * INCH
	for foe: GameUnit in [plain, veiled]:
		_clickable(foe)
	await _start(gu)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	assert_bool(bool(_drop(gu, 11.0, CoreActivation.CAP_CHARGE, true)["ok"])).is_true()
	var fought := CoreActivation.human_charges
	await _main.solo_begin_targeting(gu, true)
	for _i in 2:
		await get_tree().physics_frame
	assert_bool(await SoloHarness.click_target(_main, veiled)).is_true()
	assert_int(CoreActivation.human_charges - fought).is_equal(0)
	assert_int(_said("the Charge allowance is 10.0\" against Veiled")).is_equal(1)
	assert_object(SoloHarness.targeting_unit(_main)).is_same(gu)
	assert_bool(await SoloHarness.click_target(_main, plain)).is_true()
	assert_int(CoreActivation.human_charges - fought).is_equal(1)
	assert_int(_said("against Plain")).is_equal(0)


func test_the_rolled_inches_count_for_a_charge_and_its_snap() -> void:
	var r := await _charge("eternal_wardens", ["Bounding"], 15.5, [], false, 3)   # 12" + D3+1" = 16"
	assert_dict(r).is_equal({"cap": 16.0, "aside": true, "target": "", "drop": true, "fought": 1})


func test_versatile_reach_drag_to_an_oval(epoch: int, yaw: float, cap: float, test_parameters := [
	[239, PI / 2, 12.0], [240, 0.0, 12.0], [240, PI / 2, 14.0],
]) -> void:
	var saved := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var gu := _unit(1, "Charger", 0.0, "aofs", "sky_city_dwarves", ["Versatile Reach"])
	var foe := _unit(2, "Foe", 0.0, "aofs", "dark_elves", [])
	foe.unit_properties.merge({"base_is_oval": true, "base_width_mm": 70, "base_depth_mm": 105}, true)
	var node: Node3D = foe.models[0].node
	node.global_rotation.y = yaw
	node.global_position = gu.models[0].node.global_position + Vector3.BACK * (12.6 * INCH + 0.016 + 0.035)
	if epoch == 240 and yaw == 0.0:
		var bonus := func() -> float: return float(CoreActivation.charge_band_vs(_main.solo_controller, gu, foe, 12.0)["versatile_in"])
		assert_float(bonus.call()).is_equal(0.0)
		node.global_rotation.y = PI / 2
		assert_float(bonus.call()).is_equal(2.0)
		node.global_rotation.y = yaw
		assert_float(bonus.call()).is_equal(0.0)
	await _start(gu)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	assert_float(float(CoreActivation.bands(_main, gu)["charge"])).is_equal(cap)
	if epoch == 240:
		var gap := 12.6 if yaw != 0.0 else 12.6 - 0.0175 / INCH
		assert_bool(bool(_drop(gu, gap, CoreActivation.CAP_CHARGE, false, Vector3.BACK)["ok"])).is_true()
	AiActRecorder.rules_epoch = saved
