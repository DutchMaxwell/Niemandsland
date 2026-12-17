extends GdUnitTestSuite
## Model lookup must be separator-insensitive on the UNIT NAME: the canonical OPR name
## ("Heavy Exo-Suit") has to match a manifest key generated from a slug-derived name
## ("Heavy Exo Suit"), or the R2 model would never resolve at spawn time. The faction
## part (faction_folder, e.g. "battle_brothers") is already consistent and kept as-is.

const ModelLibraryScript := preload("res://scripts/model_library.gd")


func test_make_key_normalizes_unit_separators_and_case() -> void:
	var a := ModelLibraryScript.make_key("battle_brothers", "Heavy Exo-Suit")
	var b := ModelLibraryScript.make_key("battle_brothers", "Heavy_Exo_Suit")
	var c := ModelLibraryScript.make_key("battle_brothers", "  heavy   exo   suit ")
	assert_str(a).is_equal("battle_brothers/heavy exo suit")
	assert_str(b).is_equal(a)
	assert_str(c).is_equal(a)


func test_has_model_matches_unit_across_separators() -> void:
	var lib = auto_free(ModelLibraryScript.new())
	lib.apply_manifest_text(
		'{"base_url":"https://x/","models":{"battle_brothers/heavy exo suit":{"url":"a.glb","sha256":"a"}}}')
	# OPR import requests the hyphenated name — must still resolve.
	assert_bool(lib.has_model("battle_brothers", "Heavy Exo-Suit")).is_true()
	assert_bool(lib.has_model("battle_brothers", "heavy exo-suit")).is_true()
	assert_bool(lib.has_model("battle_brothers", "Totally Different Unit")).is_false()


func test_make_key_drops_apostrophes_like_the_manifest_generator() -> void:
	# Manifest keys come from slugs that drop apostrophes ("Foo'bar Baz" -> "foobar baz").
	assert_str(ModelLibraryScript.make_key("some_faction", "Foo'bar Baz")).is_equal("some_faction/foobar baz")
	assert_str(ModelLibraryScript.make_key("some_faction", "Foo’bar Baz")).is_equal("some_faction/foobar baz")


func test_has_model_matches_unit_name_with_apostrophe() -> void:
	var lib = auto_free(ModelLibraryScript.new())
	lib.apply_manifest_text(
		'{"base_url":"https://x/","models":{"some_faction/foobar baz":{"url":"a.glb","sha256":"a"}}}')
	assert_bool(lib.has_model("some_faction", "Foo'bar Baz")).is_true()


func test_plural_lookup_works_in_both_directions_with_punctuation() -> void:
	var lib = auto_free(ModelLibraryScript.new())
	lib.apply_manifest_text(JSON.stringify({"models": {
		"vale/moon-oxer": {"fit_scale": 1.5},
		"vale/Kai’lis": {"fit_scale": 2.0},
	}}))
	assert_bool(lib.has_model("vale", "Moon Oxers")).is_true()
	assert_float(lib.fit_scale("vale", "moon_oxers")).is_equal(1.5)
	assert_float(lib.fit_scale("vale", "KAI'LI")).is_equal(2.0)


func test_irregular_plurals_keep_the_requested_variant() -> void:
	var lib = auto_free(ModelLibraryScript.new())
	lib.apply_manifest_text(JSON.stringify({"models": {
		"vale/mist sentries": {}, "vale/ash foxes": {}, "vale/frost wolves": {},
		"vale/fen watchmen#bow": {"fit_scale": 1.3},
	}}))
	assert_bool(lib.has_model("vale", "Mist Sentry")).is_true()
	assert_bool(lib.has_model("vale", "Ash Fox")).is_true()
	assert_bool(lib.has_model("vale", "Frost Wolf")).is_true()
	assert_float(lib.fit_scale("vale", "Fen Watchman#bow")).is_equal(1.3)
	assert_bool(lib.has_model("vale", "Fen Watchman#bows")).is_false()
	assert_bool(lib.has_model("vale", "Fen Watchman")).is_false()


func test_plural_lookup_never_substitutes_a_different_unit_or_faction() -> void:
	var lib = auto_free(ModelLibraryScript.new())
	lib.apply_manifest_text(JSON.stringify({"models": {
		"vale/moon oxers": {}, "vale/moon oxer scouts": {}, "hill/moon oxer guards": {},
	}}))
	assert_bool(lib.has_model("vale", "Moon Oxer Guard")).is_false()
	assert_bool(lib.has_model("vale", "Moon Boxer")).is_false()
	assert_bool(lib.has_model("vale", "Oxer")).is_false()


func test_exact_names_win_and_refresh_discards_old_matches() -> void:
	var lib = auto_free(ModelLibraryScript.new())
	lib.apply_manifest_text(JSON.stringify({"models": {
		"vale/rook": {"fit_scale": 1.1}, "vale/rooks": {"fit_scale": 1.2},
		"vale/rooks#bow": {}, "vale/embers": {},
	}}))
	assert_float(lib.fit_scale("vale", "Rook")).is_equal(1.1)
	assert_float(lib.fit_scale("vale", "Rooks")).is_equal(1.2)
	assert_bool(lib.has_model("vale", "Rook#bow")).is_false()
	assert_bool(lib.has_model("vale", "Ember")).is_true()
	lib.apply_manifest_text('{"models":{}}')
	assert_bool(lib.has_model("vale", "Ember")).is_false()


func test_missing_variant_uses_the_only_family_default() -> void:
	var lib = auto_free(ModelLibraryScript.new())
	lib.apply_manifest_text(JSON.stringify({"models": {
		"vale/mist sentries#dual": {"fit_scale": 1.4},
		"vale/mist sentries#bow": {"fit_scale": 1.2},
		"vale/mist sentries#hammer+wings": {},
		"hill/mist sentries#hammer": {},
	}}))
	lib._label_slug = {"pike": "pike", "bow": "bow"}
	var manager = auto_free(OPRArmyManager.new())
	manager.model_library = lib
	var unit := {"name": "Mist Sentry"}
	var selected: String = manager._spawn_model_name(unit, [["Pike"]], 0, "vale", "")
	assert_str(selected).is_empty()
	assert_bool(lib.has_model("vale", "Mist Sentry#pike")).is_false()
	assert_float(lib.fit_scale("vale", unit.name)).is_equal(1.4)
	assert_str(manager._spawn_model_name(unit, [["Bow"]], 0, "vale", "")).is_equal("Mist Sentry#bow")
	assert_float(lib.fit_scale("vale", "Mist Sentry#bow")).is_equal(1.2)


func test_family_default_requires_one_unit_and_one_candidate() -> void:
	var lib = auto_free(ModelLibraryScript.new())
	lib.apply_manifest_text(JSON.stringify({"models": {
		"vale/rook#dual": {}, "vale/rook#hammer": {},
		"vale/ember#hammer": {}, "vale/embers#bow": {},
		"vale/ox": {"fit_scale": 1.1}, "vale/ox#dual": {"fit_scale": 1.5},
	}}))
	assert_bool(lib.has_model("vale", "Rook")).is_false()
	assert_bool(lib.has_model("vale", "Ember")).is_false()
	assert_float(lib.fit_scale("vale", "Ox")).is_equal(1.1)
	lib.apply_manifest_text('{"models":{"vale/rook#hammer":{}}}')
	assert_bool(lib.has_model("vale", "Rook")).is_true()
