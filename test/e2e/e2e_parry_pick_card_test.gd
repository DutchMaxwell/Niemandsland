extends GdUnitTestSuite
## ParryPickCard (Parry choice): the card closes without an error when the table leaves, and closing the
## second of two hit cards keeps the core's suggestion for both hits.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 245
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0
	CoreActivation._choice_on = {}
	if _main != null:
		CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _weapon(wname: String, attacks: int, rules: Array) -> OPRApiClient.OPRWeapon:
	var w := OPRApiClient.OPRWeapon.new()
	w.name = wname
	w.range_value = 0
	w.attacks = attacks
	w.count = 1
	w.special_rules.assign(rules)
	return w


func _unit(
	pid: int,
	unit_name: String,
	x_in: float,
	models: int,
	weapon: OPRApiClient.OPRWeapon,
	rules: Array,
	defense: int = 4
) -> GameUnit:
	var positions: Array = []
	for i in range(models):
		positions.append(Vector3(x_in * INCH, 0.0, 0.02 * i))
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	var opr := OPRApiClient.OPRUnit.new()
	opr.weapons = [weapon]
	u.source_type = "opr"
	u.source_data = opr
	u.unit_properties["special_rules"] = rules
	u.unit_properties["defense"] = defense
	u.unit_properties["quality"] = 4
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _card() -> PromptCard:
	for c in _main.get_children():
		if c is PromptCard and not c.is_queued_for_deletion() and c.name == "ParryPickCard":
			return c
	return null


func test_the_table_leaving_while_the_card_is_up_returns_empty_without_an_error() -> void:
	var parry := {
		"groups":
		[
			{"sources": ["Blade"], "ap": 1, "deadly": 0, "on6": false, "count": 1},
			{"sources": ["Axe"], "ap": 0, "deadly": 0, "on6": false, "count": 1}
		],
		"blocked": 1,
		"recommendation": [1, 0],
		"mark": "mark"
	}
	var done := {}
	var live := {"card": null, "over": false}
	(func() -> void: done["r"] = await ParryPickCard.ask(_main, "Striker", parry, live)).call()
	var card := _card()
	assert_object(card).is_not_null()
	(card.rows.get_child(0) as Button).pressed.emit()
	var root := _main.get_parent()
	root.remove_child(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_str(str(done.get("r", "missing"))).is_equal("")
	root.add_child(_main)
	await get_tree().process_frame


func test_two_cards_closed_at_the_second_keeps_the_suggestion_for_both_hits() -> void:
	AiActRecorder.rules_epoch = 245
	CoreActivation._choice_on = {"parry_pick": true}
	SoloHarness.instant(_main, false)
	var attacker := _unit(2, "Striker", 0.0, 1, _weapon("Blade", 3, ["Rending"]), [])
	var defender := _unit(1, "Guard", 2.0, 1, _weapon("Hand", 1, []), ["Parry(2)"])
	var transcript: Array = [
		{"t": "begin"},
		{"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": defender.unit_id},
		{"t": "faces", "faces": [6, 4, 4]},
		{"t": "faces", "faces": [6, 6]},
		{"t": "faces", "faces": [1]}
	]
	var done := {}
	(
		(func() -> void:
			done["r"] = await CoreActivation.drive(
				_main, CoreActivation.capture(_main), attacker, transcript, false
			))
		. call()
	)
	var cards := 0
	var deadline := Time.get_ticks_msec() + 15000
	while not done.has("r") and Time.get_ticks_msec() < deadline:
		var card := _card()
		if card != null:
			card.animate = false
			if cards == 0:
				cards += 1
				(card.rows.get_child(0) as Button).pressed.emit()
			elif cards == 1:
				cards += 1
				card.cancel_button.pressed.emit()
		await get_tree().process_frame
	assert_bool(done.has("r")).is_true()
	assert_int(cards).is_equal(2)
	assert_str(str((done.get("r", {}) as Dictionary).get("step", ""))).is_equal("done")
	var lines: Array = _main.battle_log.entries().filter(
		func(e: Dictionary) -> bool:
			return (
				str(e.get("text", "")).contains("Parry:")
				and str(e.get("text", "")).ends_with(" (suggested)")
			)
	)
	assert_int(lines.size()).is_equal(1)
