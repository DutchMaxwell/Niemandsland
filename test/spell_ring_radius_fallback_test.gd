# gdUnit4 tests: the spell range ring radius always comes from the text-free mechanics map's
# range_in for the caster's (system, faction). Army-book effect text is never parsed for the ring;
# a spell the map does not know stays "no ring".
extends GdUnitTestSuite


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
