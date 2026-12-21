extends GdUnitTestSuite
## Every system shows the edition its rules play. Release 0.3.16 printed "rules 3.6" in the menu while the core
## played the full 3.6 patch edition, and only Grimdark Future was checked. The rule maps' `_meta.core_version` is
## the single source (OPRApiClient.rules_core_version); every label reads it, the labels show the full edition,
## saves and the multiplayer handshake compare major.minor only.
## The menu footer and the lesson card read "gf" by design: the footer stands before any table exists and the
## tutorial is a Grimdark Future game. The HUD line, the citations and the import warning read the system in play.

const StartupScript := preload("res://scripts/startup_menu.gd")
const Card := preload("res://scripts/hud/lesson_card.gd")
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

## The edition each system's rules play. A PR that moves an edition edits this table in the same diff.
const EDITION := {"gf": "3.6.1", "aof": "3.6.1", "gff": "3.6.1", "aofs": "3.6.1", "aofr": "3.6.1"}
## The book label each system's citation starts with (OPRApiClient._rules_system_label).
const LABEL := {"gf": "GF", "aof": "AoF", "gff": "GFF", "aofs": "AoFS", "aofr": "AoF:R"}


func before_test() -> void:
	OPRApiClient._core_versions.clear()   # the reader caches per system; read the maps on disk


func after_test() -> void:
	OPRApiClient._core_versions.clear()


## "1.2.3" -> [1, 2, 3]
static func _parts(version: String) -> Array:
	return Array(version.split(".")).map(func(p: String) -> int: return int(p))


## The edition with its minor moved by `step` and its patch set to `patch`: "1.2.3", -1, 4 -> "1.1.4".
static func _shift(version: String, step: int, patch: int) -> String:
	var p := _parts(version)
	return "%d.%d.%d" % [p[0], p[1] + step, patch]


static func _major_minor(version: String) -> String:
	var p := _parts(version)
	return "%d.%d" % [p[0], p[1]]


func test_every_rule_map_declares_the_edition_in_the_table() -> void:
	for system: String in EDITION:
		var map_edition := OPRApiClient.rules_core_version(system)
		assert_str(map_edition).override_failure_message("%s: the rule map plays %s, the edition table says %s" % [
			system, map_edition, EDITION[system]]).is_equal(EDITION[system])


func test_every_system_cites_its_own_edition() -> void:
	for system: String in EDITION:
		var want := "%s %s" % [LABEL[system], _major_minor(EDITION[system])]
		var cite := OPRApiClient.rules_cite(system)
		assert_str(cite).override_failure_message("%s: cites '%s', its edition says '%s'" % [system, cite, want]) \
			.is_equal(want)


func test_the_menu_footer_names_the_gf_edition() -> void:
	var footer := StartupScript.version_string()
	var want := " · rules %s" % OPRApiClient._display_version(EDITION["gf"])
	assert_str(footer).override_failure_message("the footer '%s' does not name '%s'" % [footer, want]).contains(want)


func test_the_lesson_card_names_the_gf_edition() -> void:
	var card: LessonCard = auto_free(Card.new())
	add_child(card)
	card.show_step(0, 1, {"text": "Read this.", "rule": "p.5", "all": []})
	assert_str((card.get_node("Content/Rule") as Label).text) \
		.is_equal("Rules %s" % OPRApiClient._display_version(EDITION["gf"]))


func test_the_import_warning_names_both_editions_per_system() -> void:
	for system: String in EDITION:
		var core: String = EDITION[system]
		var older := _shift(core, -1, 1)
		var warning := OPRApiClient.rules_version_warning(older, core, system)
		assert_str(warning).override_failure_message("%s: a %s book on %s rules warns '%s'" % [system, older, core, warning]) \
			.contains(older).contains(core)
		var same := _shift(core, 0, 9)
		assert_str(OPRApiClient.rules_version_warning(same, core, system)) \
			.override_failure_message("%s: a %s book on the same rules %s warns" % [system, same, core]).is_empty()
	var aofr_book: String = _shift(EDITION["aofr"], 1, 1)
	assert_str(OPRApiClient.rules_version_warning(aofr_book, EDITION["aofr"], "aofr")).override_failure_message(
		"aofr: a newer book on the 3.6.1 Regiments core rules must get the spin-off sentence") \
		.is_equal("Army Forge serves %s books, this build plays the %s core rules" % [aofr_book, EDITION["aofr"]])


func test_a_book_without_a_version_warns_nothing() -> void:
	for system: String in EDITION:
		assert_str(OPRApiClient.rules_version_warning("", EDITION[system], system)) \
			.override_failure_message("%s: a book without a version string warns" % system).is_empty()


## The reader caches the edition per system, which is why before_test/after_test clear it: a stale cache entry is
## the only way to a wrong label while the maps are right.
func test_a_stale_reader_cache_is_the_only_way_to_a_wrong_label() -> void:
	var stale := _shift(EDITION["gf"], 0, 0)
	OPRApiClient._core_versions["gf"] = stale
	assert_str(StartupScript.version_string()).contains(" · rules %s" % OPRApiClient._display_version(stale)) \
		.not_contains(" · rules %s" % OPRApiClient._display_version(EDITION["gf"]))
	OPRApiClient._core_versions.clear()
	assert_str(StartupScript.version_string()).contains(" · rules %s" % OPRApiClient._display_version(EDITION["gf"]))


func test_saves_load_within_one_major_minor_and_are_refused_across() -> void:
	var build := OPRApiClient.rules_core_version("gf")
	assert_str(build).is_equal(EDITION["gf"])
	for patch in [0, 9]:
		var stamp := _shift(build, 0, patch)
		assert_str(SaveMigrations.rules_version_error({"rules_version": stamp}, build)) \
			.override_failure_message("a save stamped %s is refused under %s" % [stamp, build]).is_empty()
	for step in [-1, 1]:
		var stamp := _shift(build, step, 0)
		assert_str(SaveMigrations.rules_version_error({"rules_version": stamp}, build)) \
			.override_failure_message("a save stamped %s loads under %s" % [stamp, build]).is_not_empty()
	assert_str(SaveMigrations.rules_version_error({}, build)) \
		.override_failure_message("a save without a rules version loads").is_not_empty()


## The HUD line on the real table follows the system set on it: one boot, all five systems.
func test_the_hud_line_names_the_edition_of_the_table_system() -> void:
	E2EBoot.arm_harness_mode()
	var roots_before := E2EBoot.root_children(get_tree())
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	var main := runner.scene()
	await runner.simulate_frames(4)
	var info := main.get_node("UI/HUD/InfoLabel") as Label
	for system: String in EDITION:
		assert_bool(main.set_table_system(system, "test")).override_failure_message(
			"the empty table refused game system %s" % system).is_true()
		await runner.simulate_frames(2)
		var first := info.text.split("\n")[0]
		var want := "rules %s" % OPRApiClient._display_version(EDITION[system])
		assert_str(first).override_failure_message("%s table: the HUD line '%s' does not name '%s'" % [
			system, first, want]).contains(want)
	E2EBoot.free_stray_root_nodes(get_tree(), roots_before)
