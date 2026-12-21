extends GdUnitTestSuite
## E2E — a spell whose army-book name carries a stray space must still find its spell data.
## A fixture army imports one padded spell name; the human cast picker, the solo battle-log
## announcement, the hover ring, the card tooltips and the casts dialog all read it.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const PADDED_NAME := " Battle Rune "
const EFFECT_TEXT := "Synthetic effect: a friendly unit within 12\" gets a bonus."

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _caster() -> GameUnit:
	var u := E2EBoot.make_unit(_main, 1, "Runelord", [Vector3.ZERO])
	u.unit_properties["special_rules"] = ["Caster(2)"]
	u.unit_properties["game_system"] = "gf"
	u.unit_properties["faction_folder"] = "dwarf_guilds"
	u.casts_current = 2
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _fixture_army(caster: GameUnit) -> Array:
	var api: OPRApiClient = auto_free(OPRApiClient.new())
	var army := OPRApiClient.OPRArmy.new()
	api._extract_spells(army, {"spells": [
		{"name": PADDED_NAME, "threshold": 2, "effect": EFFECT_TEXT},
	]})
	_main.opr_army_manager._session_spells[1] = army.spells
	return _main.opr_army_manager.get_spells_for_unit(caster)


func _picker() -> SpellPickerDialog:
	for n in _main.get_children():
		if n is SpellPickerDialog and not n.is_queued_for_deletion():
			return n
	return null


func _picker_text(p: Node) -> String:
	var t := ""
	for n: Node in p.find_children("*", "Label", true, false):
		if (n as Label).is_visible_in_tree() and not n.is_queued_for_deletion():
			t += (n as Label).text + "\n"
	for n: Node in p.find_children("*", "Button", true, false):
		if (n as Button).is_visible_in_tree() and not n.is_queued_for_deletion():
			t += (n as Button).tooltip_text + "\n"
	return t


func _cancel_picker(p: Node) -> void:
	for n: Node in p.find_children("*", "Button", true, false):
		if (n as Button).text == "Cancel":
			(n as Button).pressed.emit()
			break
	await _runner.simulate_frames(3)


func _log_text() -> String:
	var t := ""
	for e in _main.battle_log.entries():
		t += str((e as Dictionary)["text"]) + "\n"
	return t


func test_padded_book_spell_name_reaches_picker_announcement_and_ring() -> void:
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var caster := _caster()
	var spells := _fixture_army(caster)
	assert_int(spells.size()).is_equal(1)
	var hovered_name := str((spells[0] as Dictionary).get("name", ""))
	assert_bool(CoreActivation.open_session(_main, caster)).is_true()
	assert_int(OPRApiClient.spell_radius_for("gf", "dwarf_guilds", hovered_name)) \
		.override_failure_message("hover ring radius for imported name '%s'" % hovered_name) \
		.is_equal(12)
	_main.solo_begin_cast(caster)
	var picker: SpellPickerDialog = null
	for _i in 120:
		picker = _picker()
		if picker != null:
			break
		await get_tree().process_frame
	assert_object(picker).override_failure_message("no spell picker").is_not_null()
	if picker != null:
		var shown := _picker_text(picker)
		assert_str(shown).override_failure_message("picker row lacks effect: %s" % shown) \
			.contains(EFFECT_TEXT)
		await _cancel_picker(picker)
	var entry := SpellsRegistry.entry_for("gf", "dwarf_guilds", "Battle Rune")
	var effect_map: Dictionary = entry.get("effect", {})
	SoloHarness.announce_spell_effect(_main, caster, "Battle Rune", effect_map, [caster], true)
	var logged := _log_text()
	assert_str(logged).override_failure_message("announcement fell back:\n%s" % logged) \
		.contains(EFFECT_TEXT)
	assert_str(logged).not_contains("see the faction's spell list")
	_main.unit_dock.army_manager = _main.opr_army_manager
	_main.unit_dock._presented_unit = caster
	assert_str(_main.unit_dock._spell_effect(hovered_name, caster)).is_equal(EFFECT_TEXT)
	var card: UnitCard = auto_free(UnitCard.new())
	card.army_manager = _main.opr_army_manager
	card._current_unit = caster
	assert_str(card._spell_effect(hovered_name)).is_equal(EFFECT_TEXT)
	_main.radial_menu_controller._on_action_selected("casts", {"game_unit": caster})
	await _runner.simulate_frames(3)
	var casts_text := ""
	var casts: CastsDialog = _main.radial_menu_controller.casts_dialog
	for n: Node in casts.find_children("*", "RichTextLabel", true, false):
		casts_text += (n as RichTextLabel).get_parsed_text() + "\n"
	assert_str(casts_text).override_failure_message("casts dialog lacks text: %s" % casts_text) \
		.contains(EFFECT_TEXT)
	_main.radial_menu_controller.casts_dialog.close()
	CoreActivation.close_session(_main, caster.unit_id)
