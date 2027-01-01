extends GdUnitTestSuite
## Tests ModelLibrary manifest parsing + cache resolution (no network involved).


func _lib() -> ModelLibrary:
	var l := ModelLibrary.new()
	add_child(l)
	return auto_free(l)


func test_make_key_is_case_insensitive() -> void:
	assert_str(ModelLibrary.make_key("Alien_Hives", " Hive Lord ")).is_equal("alien_hives/hive lord")


func test_machine_cults_book_folder_resolves_to_the_published_machine_cult_art() -> void:
	var lib := _lib()
	lib.apply_manifest_text(JSON.stringify({
		"version": 1, "base_url": "",
		"models": {"machine_cult/cult leader": {"url": "c.glb", "sha256": "abc", "size": 1},
			"alien_hives/hive lord": {"url": "h.glb", "sha256": "def", "size": 1}},
	}))
	assert_bool(lib.has_model("machine_cults", "Cult Leader")).is_true()
	assert_bool(lib.has_model("machine_cult", "Cult Leader")).is_true()
	assert_str(ModelLibrary.make_key("machine_cults", "Cult Leader")).is_equal("machine_cult/cult leader")
	# No other folder is touched: a lookalike folder still misses.
	assert_bool(lib.has_model("machine_cultists", "Cult Leader")).is_false()
	assert_str(ModelLibrary.make_key("titan_lords_wars", "War Duke Titan")).is_equal("titan_lords_wars/war duke titan")


func test_titan_lords_disciples_books_resolve_to_the_titan_lords_art() -> void:
	var lib := _lib()
	lib.apply_manifest_text(JSON.stringify({
		"version": 1, "base_url": "",
		"models": {"titan_lords/duke titan": {"url": "d.glb", "sha256": "abc", "size": 1},
			"titan_lords/duke titan#axe": {"url": "da.glb", "sha256": "abd", "size": 1},
			"alien_hives/war duke titan": {"url": "x.glb", "sha256": "def", "size": 1}},
	}))
	assert_bool(lib.has_model("titan_lords_war_disciples", "War Duke Titan")).is_true()
	assert_bool(lib.has_model("titan_lords_war_disciples", "War Duke Titan#axe")).is_true()
	assert_str(ModelLibrary.make_key("titan_lords_war_disciples", "War Duke Titan")).is_equal("titan_lords/duke titan")
	# Each book strips its OWN prefix only; an unprefixed unit, another book's prefix and the plain book are unchanged.
	assert_bool(lib.has_model("titan_lords_change_disciples", "Change Duke Titan")).is_true()
	assert_bool(lib.has_model("titan_lords_war_disciples", "Plague Duke Titan")).is_false()
	assert_bool(lib.has_model("titan_lords_war_disciples", "War Paladin Light Titan")).is_false()
	assert_bool(lib.has_model("titan_lords", "Duke Titan")).is_true()
	assert_bool(lib.has_model("alien_hives", "War Duke Titan")).is_true()
	assert_bool(lib.has_model("alien_hives", "Duke Titan")).is_false()


func test_rift_daemons_books_resolve_to_the_wormhole_daemons_art() -> void:
	var lib := _lib()
	lib.apply_manifest_text(JSON.stringify({
		"version": 1, "base_url": "",
		"models": {"wormhole_daemons_of_war/rageclaw": {"url": "r.glb", "sha256": "abc", "size": 1},
			"wormhole_daemons_of_war/rageclaw#axe": {"url": "ra.glb", "sha256": "abd", "size": 1},
			"wormhole_daemons_of_lust/lithe": {"url": "l.glb", "sha256": "def", "size": 1}},
	}))
	assert_bool(lib.has_model("rift_daemons_of_war", "Rageclaw")).is_true()
	assert_bool(lib.has_model("rift_daemons_of_war", "Rageclaw#axe")).is_true()
	assert_str(ModelLibrary.make_key("rift_daemons_of_war", "Rageclaw")).is_equal("wormhole_daemons_of_war/rageclaw")
	assert_bool(lib.has_model("wormhole_daemons_of_war", "Rageclaw")).is_true()
	# Each Rift book maps to its OWN Wormhole book; a unit the Wormhole book lacks stays a miss.
	assert_bool(lib.has_model("rift_daemons_of_lust", "Lithe")).is_true()
	assert_bool(lib.has_model("rift_daemons_of_war", "Lithe")).is_false()
	assert_bool(lib.has_model("rift_daemons_of_war", "Ironpride")).is_false()
	assert_bool(lib.has_model("rift_daemons", "Rageclaw")).is_false()


func test_rules_3_6_book_names_resolve_to_the_existing_art_folders() -> void:
	var lib := _lib()
	lib.apply_manifest_text(JSON.stringify({
		"version": 1, "base_url": "",
		"models": {"wormhole_daemons_of_war/rageclaw": {"url": "r.glb", "sha256": "abc", "size": 1},
			"wormhole_daemons_of_change/change horrors": {"url": "c.glb", "sha256": "abd", "size": 1},
			"saurian_starhost/saurian warriors": {"url": "s.glb", "sha256": "def", "size": 1}},
	}))
	# The folder an online import derives from the 3.6 book names ("Daemons of War", "Saurian Starhosts").
	assert_str(ModelLibrary.make_key("daemons_of_war", "Rageclaw")).is_equal("wormhole_daemons_of_war/rageclaw")
	assert_bool(lib.has_model("daemons_of_war", "Rageclaw")).is_true()
	assert_bool(lib.has_model("daemons_of_change", "Change Horrors")).is_true()
	assert_str(ModelLibrary.make_key("daemons_of_lust", "Lithe")).is_equal("wormhole_daemons_of_lust/lithe")
	assert_str(ModelLibrary.make_key("daemons_of_plague", "Rotclaw")).is_equal("wormhole_daemons_of_plague/rotclaw")
	assert_bool(lib.has_model("saurian_starhosts", "Saurian Warriors")).is_true()
	# Each book keeps its own art; a unit another book owns stays a miss, and the 3.5 folders are unchanged.
	assert_bool(lib.has_model("daemons_of_change", "Rageclaw")).is_false()
	assert_bool(lib.has_model("wormhole_daemons_of_war", "Rageclaw")).is_true()
	assert_bool(lib.has_model("saurian_starhost", "Saurian Warriors")).is_true()
	assert_bool(lib.has_model("daemons_of", "Rageclaw")).is_false()


func test_manifest_parse_and_has_model() -> void:
	var lib := _lib()
	lib.apply_manifest_text(JSON.stringify({
		"version": 1,
		"base_url": "https://cdn/",
		"models": {"alien_hives/hive lord": {"url": "h.glb", "sha256": "abc", "size": 10}},
	}))
	assert_bool(lib.has_model("alien_hives", "Hive Lord")).is_true()
	assert_bool(lib.has_model("alien_hives", "Nope")).is_false()


func test_no_entry_returns_empty_cached_path() -> void:
	var lib := _lib()
	assert_str(lib.get_cached_path("unknown", "unit")).is_equal("")


func test_get_cached_path_when_file_present() -> void:
	var lib := _lib()
	var sha := "modellib_cachetest_123"
	lib.apply_manifest_text(JSON.stringify({
		"version": 1,
		"base_url": "",
		"models": {"f/u": {"url": "x.glb", "sha256": sha, "size": 1}},
	}))
	# Not downloaded yet → empty.
	assert_str(lib.get_cached_path("f", "u")).is_equal("")

	# Simulate a cached download.
	var path := "user://model_cache/%s.glb" % sha
	DirAccess.make_dir_recursive_absolute("user://model_cache")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("x")
	f.close()

	assert_str(lib.get_cached_path("f", "u")).is_equal(path)
	DirAccess.remove_absolute(path)  # cleanup


# ===== variant_slug: the SHIPPED assets/label_slug_map.json (loaded in _ready) =====
# Mummified Undead go-live: every gain name below must resolve to the slug that names the pre-baked
# variant key `mummified_undead/<unit>#<slug>` in the pilot manifest (AF book uid t-sIke2snonFSL6Q).

func test_variant_slug_mummified_weapon_lines() -> void:
	var lib := _lib()
	assert_str(lib.variant_slug(["Lance"])).is_equal("lance")
	assert_str(lib.variant_slug(["Heavy Lance"])).is_equal("heavylance")
	assert_str(lib.variant_slug(["Heavy Halberd"])).is_equal("heavyhalberd")
	assert_str(lib.variant_slug(["Heavy Spear"])).is_equal("heavyspear")
	assert_str(lib.variant_slug(["Great Weapon"])).is_equal("greatweapon")
	assert_str(lib.variant_slug(["Heavy Great Weapon"])).is_equal("sword")
	assert_str(lib.variant_slug(["Heavy Hand Weapon"])).is_equal("heavy")
	assert_str(lib.variant_slug(["Dual Hand Weapons"])).is_equal("dual")
	assert_str(lib.variant_slug(["Dual Heavy Hand Weapons"])).is_equal("dual")


func test_variant_slug_mummified_bow_and_caster_lines() -> void:
	var lib := _lib()
	# Giant/Guardian/Chariot bows all normalise onto the shared bow / royalbow slugs.
	assert_str(lib.variant_slug(["Great Bow"])).is_equal("bow")
	assert_str(lib.variant_slug(["Giant Bow"])).is_equal("bow")
	assert_str(lib.variant_slug(["Bow Crew"])).is_equal("bow")
	assert_str(lib.variant_slug(["Great Royal Bow"])).is_equal("royalbow")
	assert_str(lib.variant_slug(["Giant Royal Bow"])).is_equal("royalbow")
	assert_str(lib.variant_slug(["Royal Bow Crew"])).is_equal("royalbow")
	# Caster items grant the staff variant.
	assert_str(lib.variant_slug(["Priest"])).is_equal("staff")
	assert_str(lib.variant_slug(["Master Priest"])).is_equal("staff")


func test_variant_slug_is_case_insensitive_and_sorted_combo() -> void:
	var lib := _lib()
	# Gain names are matched case-insensitively (they arrive as parsed loadout item names).
	assert_str(lib.variant_slug(["heavy halberd"])).is_equal("heavyhalberd")
	# Role + weapon on one model → sorted, de-duplicated, "+"-joined (matches the baked key ordering,
	# e.g. beast riders#crest+heavylance, royal guard#banner+sword).
	assert_str(lib.variant_slug(["Sergeant", "Heavy Lance"])).is_equal("crest+heavylance")
	assert_str(lib.variant_slug(["Heavy Great Weapon", "Banner"])).is_equal("banner+sword")


func test_variant_slug_default_weapon_yields_no_slug() -> void:
	var lib := _lib()
	# The default hand weapon (and any unmapped item) produces no slug → caller uses the base model.
	assert_str(lib.variant_slug(["Hand Weapon"])).is_equal("")
	assert_str(lib.variant_slug([])).is_equal("")


func test_variant_slug_mummified_mount_lines() -> void:
	# Mount GAIN names (AF book uid t-sIke2snonFSL6Q v3.5.3) each contribute a mount slug, so a mounted
	# hero resolves to a composed bake `<hero>#<weapon>+<mountslug>` via the same variant path as a weapon.
	var lib := _lib()
	assert_str(lib.variant_slug(["Royal Beast"])).is_equal("beast")
	assert_str(lib.variant_slug(["Skeletal Steed"])).is_equal("steed")
	assert_str(lib.variant_slug(["Royal Snake"])).is_equal("snake")
	assert_str(lib.variant_slug(["Royal Chariot"])).is_equal("chariot")
	assert_str(lib.variant_slug(["War Sphinx"])).is_equal("sphinx")
	assert_str(lib.variant_slug(["Skeleton Beast"])).is_equal("flyingbeast")
	# Weapon + mount fold into one sorted key (matches the composed bake naming).
	assert_str(lib.variant_slug(["Great Weapon", "Skeletal Steed"])).is_equal("greatweapon+steed")


# ===== find_faction_model_matching: mount-model specificity (synthetic manifests) =====

const _MOUNT_MANIFEST: String = """{
	"version": 1, "base_url": "",
	"models": {
		"mummified_undead/skeleton beast": {"url": "a.glb", "sha256": "a", "size": 1},
		"mummified_undead/beast riders": {"url": "b.glb", "sha256": "b", "size": 1},
		"mummified_undead/hunting beasts": {"url": "c.glb", "sha256": "c", "size": 1},
		"mummified_undead/war sphinx": {"url": "d.glb", "sha256": "d", "size": 1},
		"mummified_undead/war sphinx mount": {"url": "e.glb", "sha256": "e", "size": 1},
		"mummified_undead/sphinx champion": {"url": "f.glb", "sha256": "f", "size": 1},
		"mummified_undead/skeleton warriors": {"url": "g.glb", "sha256": "g", "size": 1}
	}
}"""


func test_find_faction_model_matching_beast_collision() -> void:
	var lib := _lib()
	lib.apply_manifest_text(_MOUNT_MANIFEST)
	# "Skeleton Beast" shares 2 whole tokens with `skeleton beast`, only 1 with the collision hits
	# (`beast riders`, `hunting beasts`) → the flying mount wins even though it is not the shortest.
	assert_str(lib.find_faction_model_matching("mummified_undead", ["beast"], "Skeleton Beast")) \
		.is_equal("skeleton beast")


func test_find_faction_model_matching_exact_name_wins() -> void:
	var lib := _lib()
	lib.apply_manifest_text(_MOUNT_MANIFEST)
	# Exact-name match ("War Sphinx" == `war sphinx`) beats the single-keyword `sphinx champion`
	# and, on equal token overlap, the longer `war sphinx mount`.
	assert_str(lib.find_faction_model_matching("mummified_undead", ["sphinx"], "War Sphinx")) \
		.is_equal("war sphinx")


func test_find_faction_model_matching_no_hit_returns_empty() -> void:
	var lib := _lib()
	lib.apply_manifest_text(_MOUNT_MANIFEST)
	assert_str(lib.find_faction_model_matching("mummified_undead", ["griffon"], "War Griffon")) \
		.is_equal("")


func test_find_faction_model_matching_legacy_no_full_name_is_shortest() -> void:
	var lib := _lib()
	lib.apply_manifest_text(_MOUNT_MANIFEST)
	# Without a full name the token set is the keywords, so all "beast" hits tie on overlap and the
	# shortest wins (documents the legacy tie-break the specificity layer builds on).
	assert_str(lib.find_faction_model_matching("mummified_undead", ["beast"])).is_equal("beast riders")


# ===== fit_scale + base_mm: optional per-entry corrections (unknown-field-tolerant) =====

const _CORRECTIONS_MANIFEST: String = """{
	"version": 1, "base_url": "",
	"models": {
		"mummified_undead/scarab swarms": {"url": "a.glb", "sha256": "a", "size": 1, "fit_scale": 0.5},
		"mummified_undead/skeleton giant": {"url": "b.glb", "sha256": "b", "size": 1, "base_mm": {"round": 80}},
		"mummified_undead/skeleton warriors": {"url": "c.glb", "sha256": "c", "size": 1},
		"mummified_undead/broken": {"url": "d.glb", "sha256": "d", "size": 1, "fit_scale": -2.0, "base_mm": 60}
	}
}"""


func test_fit_scale_reads_entry_default_and_invalid() -> void:
	var lib := _lib()
	lib.apply_manifest_text(_CORRECTIONS_MANIFEST)
	assert_float(lib.fit_scale("mummified_undead", "Scarab Swarms")).is_equal_approx(0.5, 0.0001)
	# Missing field -> 1.0 (old manifests / entries unaffected by construction).
	assert_float(lib.fit_scale("mummified_undead", "Skeleton Warriors")).is_equal_approx(1.0, 0.0001)
	# Invalid (<= 0) -> 1.0; unknown entry -> 1.0.
	assert_float(lib.fit_scale("mummified_undead", "Broken")).is_equal_approx(1.0, 0.0001)
	assert_float(lib.fit_scale("mummified_undead", "Nope")).is_equal_approx(1.0, 0.0001)


func test_base_override_reads_entry_and_tolerates_malformed() -> void:
	var lib := _lib()
	lib.apply_manifest_text(_CORRECTIONS_MANIFEST)
	assert_int(int(lib.base_override_mm("mummified_undead", "Skeleton Giant").get("round", 0))).is_equal(80)
	# Missing field -> {}; malformed (non-dict) -> {}; unknown entry -> {}.
	assert_bool(lib.base_override_mm("mummified_undead", "Skeleton Warriors").is_empty()).is_true()
	assert_bool(lib.base_override_mm("mummified_undead", "Broken").is_empty()).is_true()
	assert_bool(lib.base_override_mm("mummified_undead", "Nope").is_empty()).is_true()


func test_long_axis_override_reads_valid_values_only() -> void:
	var lib := _lib()
	lib.apply_manifest_text(JSON.stringify({
		"version": 1, "base_url": "",
		"models": {
			"mummified_undead/great snakes": {"url": "a.glb", "sha256": "a", "size": 1, "long_axis": "z"},
			"mummified_undead/odd": {"url": "b.glb", "sha256": "b", "size": 1, "long_axis": "diagonal"},
			"mummified_undead/plain": {"url": "c.glb", "sha256": "c", "size": 1},
		},
	}))
	assert_str(lib.long_axis_override("mummified_undead", "Great Snakes")).is_equal("z")
	# Invalid value / missing field / unknown entry -> "" (the game infers from the AABB).
	assert_str(lib.long_axis_override("mummified_undead", "Odd")).is_equal("")
	assert_str(lib.long_axis_override("mummified_undead", "Plain")).is_equal("")
	assert_str(lib.long_axis_override("mummified_undead", "Nope")).is_equal("")


## A library that counts how often it builds an index from a parsed list.
class CountingLibrary extends ModelLibrary:
	var built := 0

	func _index_list(data: Variant) -> void:
		built += 1
		super(data)


## What the next table gets: the bundled list, without a second build.
func _next_library() -> CountingLibrary:
	var lib: CountingLibrary = auto_free(CountingLibrary.new())
	lib._load_bundled_manifest()
	return lib


func test_the_next_table_does_not_build_the_bundled_list_again() -> void:
	var first := _next_library()
	var next := _next_library()
	assert_int(next.built).is_equal(0)
	assert_str(next._resolve_url(next._entry("battle_brothers", "Battle Brothers"))).is_not_empty() \
		.is_equal(first._resolve_url(first._entry("battle_brothers", "Battle Brothers")))


## Every table has a list of its own: what one does with it, the whole list or a single entry, does not reach the next.
func test_a_table_that_changes_its_list_leaves_the_next_one_alone() -> void:
	var first := _next_library()
	var url: String = first._entry("battle_brothers", "Battle Brothers").url
	first._entry("battle_brothers", "Battle Brothers").url = "changed"
	assert_str(_next_library()._entry("battle_brothers", "Battle Brothers").url).is_equal(url)
	first.apply_manifest_text('{"models":{}}')
	assert_bool(first.has_model("battle_brothers", "Battle Brother")).is_false()
	assert_bool(_next_library().has_model("battle_brothers", "Battle Brother")) \
		.override_failure_message("the next table does not find a unit by its singular").is_true()


## The bundled list is there with the army manager, before the first frame and before any download answers.
func test_the_army_manager_stands_with_the_bundled_list() -> void:
	var skip := OS.get_environment("NML_SKIP_REMOTE_MANIFEST")
	OS.set_environment("NML_SKIP_REMOTE_MANIFEST", "1")
	var manager: OPRArmyManager = auto_free(OPRArmyManager.new())
	add_child(manager)
	OS.set_environment("NML_SKIP_REMOTE_MANIFEST", skip)
	assert_bool(manager.model_library.has_model("battle_brothers", "Battle Brothers")).is_true()
	assert_bool(manager.model_library.live_catalogue).is_false()
