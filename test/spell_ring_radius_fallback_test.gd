# gdUnit4 tests: the spell range ring radius always comes from the text-free mechanics map's
# range_in for the caster's (system, faction). Army-book effect text is never parsed for the ring;
# a spell the map does not know stays "no ring".
extends GdUnitTestSuite


class RingSpy extends Node:
	var radius := -1

	func show_spell_preview(_model_nodes: Array, range_inches: int) -> void:
		radius = range_inches

	func clear_spell_preview() -> void:
		pass


func before_test() -> void:
	SpellsRegistry.reset_cache()


func test_radius_comes_from_mechanics_map() -> void:
	assert_int(OPRApiClient.spell_radius_for("gf", "battle_brothers", "Protective Dome")).is_equal(12)
	assert_int(OPRApiClient.spell_radius_for("gf", "battle_brothers", "Cerebral Trauma")).is_equal(24)
	assert_int(OPRApiClient.spell_radius_for("gf", "robot_legions", "Gauss Bots")).is_equal(6)


func test_spell_unknown_to_the_map_yields_no_ring() -> void:
	assert_int(OPRApiClient.spell_radius_for("gf", "battle_brothers", "No Such Spell")).is_equal(0)
	assert_int(OPRApiClient.spell_radius_for("gf", "no_such_faction", "Protective Dome")).is_equal(0)
	assert_int(OPRApiClient.spell_radius_for("gf", "", "Protective Dome")).is_equal(0)
	assert_int(OPRApiClient.spell_radius_for("gf", "battle_brothers", "")).is_equal(0)


func test_a_miss_is_quiet_for_the_missing_book_counter() -> void:
	SpellsRegistry.reset_cache()
	OPRApiClient.spell_radius_for("gf", "no_such_faction", "Protective Dome")
	assert_int(SpellsRegistry.missing_faction_warnings).is_equal(0)


func test_army_text_and_map_disagree_ring_uses_map() -> void:
	# Own synthetic wording: the text says 3", the map row for Gauss Bots says 6".
	assert_int(OPRApiClient.spell_radius_inches("Pick one enemy unit within 3\".")).is_equal(3)
	assert_int(OPRApiClient.spell_radius_for("gf", "robot_legions", "Gauss Bots")).is_equal(6)


func test_hover_ring_finds_a_padded_book_spell_name_after_import() -> void:
	var api: OPRApiClient = auto_free(OPRApiClient.new())
	var army := OPRApiClient.OPRArmy.new()
	api._extract_spells(army, {"spells": [
		{"name": " Battle Rune ", "threshold": 2, "effect": "Synthetic effect."},
	]})
	var hovered := str((army.spells[0] as Dictionary).get("name", ""))
	assert_int(OPRApiClient.spell_radius_for("gf", "dwarf_guilds", hovered)) \
		.override_failure_message("padded imported name '%s' has no map radius" % hovered) \
		.is_equal(12)
	var unit := GameUnit.new()
	unit.unit_properties = {
		"name": "Runelord", "game_system": "gf", "faction_folder": "dwarf_guilds"
	}
	var spy: RingSpy = auto_free(RingSpy.new())
	var dock: UnitDock = auto_free(UnitDock.new())
	dock.range_ring_controller = spy
	dock._presented_unit = unit
	dock._show_spell_ring(hovered)
	assert_int(spy.radius).override_failure_message("unit dock hover ring radius").is_equal(12)
	spy.radius = -1
	var card: UnitCard = auto_free(UnitCard.new())
	card.range_ring_controller = spy
	card._current_unit = unit
	card._show_spell_range_preview(hovered)
	assert_int(spy.radius).override_failure_message("unit card hover ring radius").is_equal(12)
