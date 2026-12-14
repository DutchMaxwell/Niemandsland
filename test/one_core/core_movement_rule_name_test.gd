extends GdUnitTestSuite


class NameProbe extends RefCounted:
	var seen: Array = []
	var passes: Array = []
	var folds: Array = []
	var real := CoreActivation.rules_core()

	func movement_rule_names(rules: PackedStringArray) -> PackedStringArray:
		seen.append(Array(rules))
		return PackedStringArray(["Swift", "Slow", "Quick", "Unrelated"])

	func base_move_bands() -> Vector2i:
		return real.base_move_bands()

	func printed_movement(system: String, names: PackedStringArray) -> Dictionary:
		passes.append(Array(names))
		return real.printed_movement(system, names)

	func fold_move_bands_with_rules(a, r, c, sa, sr, printed, registry, widened, prior) -> Dictionary:
		folds.append([Array(printed), Array(registry), Array(widened), prior.duplicate()])
		return {"bands": real.fold_move_bands(a, r, c, sa, sr), "applied": PackedStringArray(["From fold"])}

	func printed_move_delta(system: String, rule: String, swift: bool) -> Variant:
		return real.printed_move_delta(system, rule, swift)

	func permanent_move_band_key(base_name: String, entry: Dictionary, applied_keys: PackedStringArray) -> Variant:
		return real.permanent_move_band_key(base_name, entry, applied_keys)

	func fold_move_bands(advance: int, rush: int, charge_extra: int, spell_advance: int, spell_rush: int) -> PackedInt64Array:
		return real.fold_move_bands(advance, rush, charge_extra, spell_advance, spell_rush)


func test_the_name_list_preserves_empty_slots_case_and_repeated_rules() -> void:
	var core := CoreActivation.rules_core()
	if not core.has_method("movement_rule_names"):
		fail("Missing movement name query")
		return
	var raw := PackedStringArray(["", " (2)", " Fast (3)", "Fast (spell)", "fast", "Fast Aura(3)"])
	var names: PackedStringArray = core.movement_rule_names(raw)
	assert_array(Array(names)).is_equal(["", "", "Fast", "Fast", "fast", "Fast Aura"])


func test_the_core_names_feed_swift_printed_and_registry_passes_once() -> void:
	var probe := NameProbe.new()
	AiEv.core = probe
	var raw := ["One (2)", "Slow", "Three", "Rapid Charge Aura"]
	var applied := []
	var bands := MovementRangeController.move_bands_for_props({
		"game_system": "gf", "faction_folder": "daemons_of_war", "special_rules": raw}, applied)
	AiEv.core = probe.real
	assert_array(probe.seen).is_equal([raw])
	assert_array(probe.passes).is_equal([["Swift", "Slow", "Quick", "Unrelated"]])
	assert_dict(bands).is_equal({"advance": 8, "rush": 14, "charge": 14})
	assert_array(probe.folds).is_equal([[["Quick"], [], [], []]])
	assert_array(applied).is_equal(["From fold"])


func test_ratings_suffixes_and_duplicates_keep_exact_names_and_applied_order() -> void:
	var props := {"game_system": "gf", "faction_folder": "daemons_of_war", "special_rules": [
		" Rapid Charge Aura (2) ", "", "(3)", "fast", "FAST", "Fastest", "Rapid Rush (spell)",
		" Quick (3) (spell) ", "Quick", "Rapid Rush(3)", "Swift (1)", "Slow", "Rapid Charge Aura"]}
	var applied := []
	var bands := MovementRangeController.move_bands_for_props(props, applied)
	assert_dict(bands).is_equal({"advance": 8, "rush": 20, "charge": 18})
	assert_array(applied).is_equal(["Rapid Rush", "Quick", "Rapid Charge Aura"])
	assert_array(MovementRangeController.move_band_rule_names_for_props(props)).is_equal(applied)


func test_unexpanded_swift_aura_does_not_cancel_slow() -> void:
	var applied := []
	var bands := MovementRangeController.move_bands_for_props({
		"special_rules": [" Swift Aura (spell)", " Slow (2)", "swift", "Fast\u00a0(2)"]}, applied)
	assert_dict(bands).is_equal({"advance": 4, "rush": 8, "charge": 8})
	assert_array(applied).is_empty()


func test_table_control_characters_are_trimmed_before_the_rating() -> void:
	var applied := []
	var bands := MovementRangeController.move_bands_for_props({"special_rules": ["\u001fQuick\u001f(2)"]}, applied)
	assert_dict(bands).is_equal({"advance": 8, "rush": 14, "charge": 14})
	assert_array(applied).is_equal(["Quick"])


func test_existing_entries_keep_their_types_duplicates_and_exact_spelling() -> void:
	var props := {"game_system": "gf", "faction_folder": "dark_elf_raiders",
		"special_rules": ["Agile", "Quick", "Slow", "Rapid Rush", "Quick", "Agile"]}
	var prior := [null, 4, "quick", "Agile", "", "Agile"]
	MovementRangeController.move_bands_for_props(props, prior)
	assert_array(prior).is_equal([null, 4, "quick", "Agile", "", "Agile", "Quick", "Rapid Rush"])
	var typed: Array[String] = ["Rapid Rush"]
	MovementRangeController.move_bands_for_props(props, typed)
	assert_array(typed).is_equal(["Rapid Rush", "Quick", "Agile"])
