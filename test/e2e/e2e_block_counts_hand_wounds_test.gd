extends GdUnitTestSuite
## AoF: Regiments with Tough figures: the wounds card writes one figure, the block keeps a count of its own, and an attack, a save file and
## a player who comes back rebuild the figures from that count. A wound by hand has to be in it, or the next hit takes it back.
## Real: main.tscn, the wounds card, the wheel's Revive, the shot with its dice, the Save and the Load dialog.

const Import := preload("res://test/support/army_import_flow.gd")
const Save := preload("res://test/support/save_facade.gd")
const SAVE := "user://block_counts_hand_wounds_test.nml"
const TWO_WOUNDS := [6, 6, 1, 1]   # two hits, two failed saves

var t: SkirmishTable
var shooter: GameUnit
var block: GameUnit
var hero: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()
	t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(SAVE)


## Player 2's block of four Tough(3) figures, a Hero of Tough(3) with it on request, and player 1's shooter.
func _table(with_hero := false) -> void:
	t = await SkirmishTable.boot(self, "H")
	t.need_epoch(201)
	SoloHarness.instant(t.main)
	SoloHarness.auto_saves(t.main)
	t.main.opr_army_manager.current_round = 2
	shooter = t.unit("aofr", 1, "Shooter", 1, 18, -6, 0, {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 1, "rules": []})
	block = t.unit("aofr", 2, "Block", 4, 3, 8, 0)
	if with_hero:
		hero = t.unit("aofr", 2, "Chief", 1, 3, 8, 6, {}, ["Hero"])
		EquipmentDistributor.attach_hero_to_unit(hero, block)
	for unit: GameUnit in [block, hero] if with_hero else [block]:
		unit.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	t.main.opr_army_manager.form_regiment(block)
	t.unit("aofr", 1, "Second", 1, 1, -6, 8)
	await t.runner.simulate_frames(3)


func _count() -> Regiment:
	return t.main.opr_army_manager.regiments[block.unit_id]


func _wounds(unit := block) -> Array:
	return unit.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)


## The wounds card on the first living figure of `unit`, and its `buttons` one after the other.
func _card(buttons: Array, unit := block) -> void:
	t.main.radial_menu_controller.card_open_wounds(unit)
	for button: String in buttons:
		(t.main.radial_menu_controller.wounds_dialog.get(button) as Button).pressed.emit()
	t.main.radial_menu_controller.wounds_dialog.close()


func _earlier_attack(wounds: int, picked := {}) -> void:
	t.main.opr_army_manager.apply_regiment_wounds(_count(), wounds, picked)


func _shoot() -> void:
	assert_bool(await t.start(shooter)).override_failure_message("fixture: no activation: %s" % [t.lines]).is_true()
	assert_bool(SkirmishTable.next_dice(t.main, TWO_WOUNDS)).is_true()
	var said := t.count("Block takes 2 wounds")
	await SoloHarness.fire(t.main, shooter, block)
	assert_int(t.count("Block takes 2 wounds")).override_failure_message("fixture: not two wounds: %s" % [t.lines]).is_equal(said + 1)


## The hand's change stays, and the two wounds of the shot go on the last figures behind it, as without a hand.
func test_an_attack_leaves_what_a_hand_has_changed(hand: String, before: Array, after: Array, test_parameters := [
		["nothing", [3, 3, 3, 3], [3, 3, 3, 1]],
		["a wound", [2, 3, 3, 3], [2, 3, 3, 1]],
		["a figure", [0, 3, 3, 3], [0, 3, 3, 1]],
		["a figure back with one wound left", [1, 3, 3, 3], [1, 3, 3, 1]],
		["a wound, the last figure had lost two", [2, 3, 3, 1], [2, 3, 2, 0]],
		["a wound, a picked figure had lost one", [2, 2, 3, 3], [2, 2, 3, 1]],
		["the fallen block brought back", [3, 3, 3, 3], [3, 3, 3, 1]],
		["a wound on the Hero", [3, 3, 3, 3], [3, 3, 3, 1]]]) -> void:
	await _table(hand.ends_with("Hero"))
	match hand:
		"a wound": _card(["minus_button"])
		"a figure": _card(["kill_button"])
		"a figure back with one wound left": _card(["kill_button", "plus_button"])
		"a wound, the last figure had lost two":
			_earlier_attack(2)
			_card(["minus_button"])
		"a wound, a picked figure had lost one":
			_earlier_attack(1, {1: 1})
			_card(["minus_button"])
		"the fallen block brought back":
			_earlier_attack(12)
			t.main.radial_menu_controller.radial_menu.action_selected.emit("return_unit_%s" % block.unit_id, {})
		"a wound on the Hero": _card(["minus_button"], hero)
	assert_array(_wounds()).override_failure_message("fixture").is_equal(before)
	assert_int(_count().wounds_taken).override_failure_message("the block's count is wrong already").is_equal(12 - before.reduce(func(a: int, b: int) -> int: return a + b))
	await _shoot()
	assert_array(_wounds()).override_failure_message("%s" % [t.lines]).is_equal(after)
	if hero != null and hand.ends_with("Hero"):
		assert_array(_wounds(hero)).is_equal([2])


## A game that is saved and opened again has the same figures.
func test_a_saved_game_keeps_what_a_hand_has_changed(buttons: Array, wounds: Array, test_parameters := [
		[["minus_button"], [2, 3, 3, 3]], [["kill_button"], [0, 3, 3, 3]]]) -> void:
	await _table()
	_card(buttons)
	assert_array(_wounds()).override_failure_message("fixture").is_equal(wounds)
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():   # where the save looks for them
		for m: ModelInstance in unit.models:
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")
			if unit != block:
				m.node.reparent(t.main.object_manager)
	Save.save_file(t.main, SAVE)
	assert_int(await Import.load_save(t.main, SAVE)).is_equal(OK)
	block = t.main.opr_army_manager.get_game_unit_by_id(block.unit_id)
	assert_array(_wounds()).is_equal(wounds)


## A figure that Reanimation gives back with one wound left keeps the two it has lost, and the wound of the hand stays where it is: the block
## says of each which figure carries it.
func test_a_figure_that_reanimation_gives_back_keeps_its_own_wounds() -> void:
	await _table()
	_card(["minus_button"])
	_earlier_attack(4, {0: 1, 3: 3})
	assert_array(_wounds()).override_failure_message("fixture").is_equal([2, 3, 3, 0])
	var alive := {}
	var dead := {}
	CoreActivation.reanimation_models(block, alive, dead)
	CoreActivation._land_reanimation(t.main, block, [{"unit": block.unit_id, "dead": 0, "wounds": 1, "at": Vector3.ZERO}], [], alive, dead)
	assert_array(_wounds()).is_equal([2, 3, 3, 1])
	assert_int(_count().wounds_taken).is_equal(3)
	assert_dict(_count().picked).is_equal({0: 1, 3: 2})
