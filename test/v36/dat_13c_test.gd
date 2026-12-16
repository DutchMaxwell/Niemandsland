extends GdUnitTestSuite
## DAT-13c (rules 3.6.1): all four published spell maps are re-exported from the 3.6.1 books.
## Every book records 3.6.1, five sampled thresholds match the printed books, the four renamed GFF
## spells carry their 3.6.1 names, and the AoF Combat Possession fix carries the restored speed clause.
## Every expected value is written out here, never read back from the map under test.


const SYSTEMS: Array[String] = ["gf", "gff", "aof", "aofs"]
const SAMPLED_THRESHOLDS: Array = [
	["gff", "alien_hives", "Infuse Bloodthirst", 3],
	["gff", "dark_brothers", "Blessed Shroud", 3],
	["gff", "ratmen_clans", "Adrenal Booster", 1],
	["aofs", "eternal_wardens", "Shock Attack", 2],
	["aofs", "eternal_wardens", "Warding Cloud", 1],
]
const GFF_RENAMES: Array = [
	["dark_brothers", "Blessed Ammo", "Blessed Shroud"],
	["dark_prime_brothers", "Blessed Ammo", "Blessed Shroud"],
	["ratmen_clans", "Enhance Serum", "Enhanced Serum"],
	["ratmen_clans", "Weapon Booster", "Adrenal Booster"],
]


func before_test() -> void:
	SpellsRegistry.reset_cache()


func after_test() -> void:
	SpellsRegistry.reset_cache()


func test_all_four_systems_books_are_stamped_3_6_1() -> void:
	for system in SYSTEMS:
		var factions: Dictionary = SpellsRegistry.map_for(system).get("factions", {})
		assert_bool(factions.is_empty()) \
			.override_failure_message("%s map has no factions" % system).is_false()
		for faction in factions:
			var book: Dictionary = factions[faction]
			assert_str(str(book.get("book_version", ""))) \
				.override_failure_message("%s/%s is not stamped 3.6.1" % [system, faction]) \
				.is_equal("3.6.1")


func test_five_sampled_thresholds_match_the_3_6_1_books() -> void:
	for row in SAMPLED_THRESHOLDS:
		var entry: Dictionary = SpellsRegistry.entry_for(row[0], row[1], row[2])
		assert_bool(entry.is_empty()) \
			.override_failure_message("%s/%s has no spell %s" % [row[0], row[1], row[2]]) \
			.is_false()
		assert_int(int(entry.get("threshold", 0))) \
			.override_failure_message("%s/%s %s threshold" % [row[0], row[1], row[2]]) \
			.is_equal(int(row[3]))


func test_the_four_renamed_gff_spells_carry_their_3_6_1_names() -> void:
	for row in GFF_RENAMES:
		assert_bool(SpellsRegistry.entry_for("gff", row[0], row[1]).is_empty()) \
			.override_failure_message("gff/%s still carries the old name %s" % [row[0], row[1]]) \
			.is_true()
		assert_bool(SpellsRegistry.entry_for("gff", row[0], row[2]).is_empty()) \
			.override_failure_message("gff/%s lacks the 3.6.1 name %s" % [row[0], row[2]]) \
			.is_false()


func test_aof_combat_possession_carries_the_3_6_1_speed_clause() -> void:
	var entry: Dictionary = SpellsRegistry.entry_for("aof", "shadow_stalkers", "Combat Possession")
	assert_bool(entry.is_empty()).is_false()
	var effect: Dictionary = entry.get("effect", {})
	assert_str(str(effect.get("kind", ""))).is_equal("buff")
	var modifier: Dictionary = effect.get("modifier", {})
	assert_int(int(modifier.get("advance_in", 0))).is_equal(2)
	assert_int(int(modifier.get("rush_in", 0))).is_equal(4)
