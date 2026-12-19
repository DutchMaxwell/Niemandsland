extends GdUnitTestSuite
## Release 0.3.16: the menu footer read "rules 3.6" while the core plays the 3.6.1 edition for Grimdark Future
## and Age of Fantasy. Two causes: the gf/aof rule maps still declared 3.6.0 in `_meta.core_version`, and the
## footer and the lesson card cut the version to major.minor. The labels now show the full edition; saves and
## the multiplayer handshake keep comparing major.minor, so a 0.3.15 save (stamped 3.6.0) still loads.

const StartupScript := preload("res://scripts/startup_menu.gd")
const Card := preload("res://scripts/hud/lesson_card.gd")


func before_test() -> void:
	OPRApiClient._core_versions.clear()   # the reader caches per system; read the maps on disk


func after_test() -> void:
	OPRApiClient._core_versions.clear()


func test_the_menu_footer_names_rules_3_6_1() -> void:
	var footer := StartupScript.version_string()
	assert_str(footer).override_failure_message("the footer names the wrong rules edition: '%s'" % footer) \
		.contains(" · rules 3.6.1")


func test_the_lesson_card_names_rules_3_6_1() -> void:
	var card: LessonCard = auto_free(Card.new())
	add_child(card)
	card.show_step(0, 1, {"text": "Read this.", "rule": "p.5", "all": []})
	assert_str((card.get_node("Content/Rule") as Label).text).is_equal("Rules 3.6.1")


func test_a_save_stamped_3_6_0_still_loads_under_3_6_1() -> void:
	var build := OPRApiClient.rules_core_version("gf")
	assert_str(build).is_equal("3.6.1")
	assert_str(SaveMigrations.rules_version_error({"rules_version": "3.6.0"}, build)) \
		.override_failure_message("a 0.3.15 save (rules 3.6.0) is refused under rules 3.6.1").is_empty()
	assert_str(SaveMigrations.rules_version_error({"rules_version": "3.5.1"}, build)) \
		.override_failure_message("a save on other rules (3.5.1) loads under 3.6.1").is_not_empty()
