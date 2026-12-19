extends GdUnitTestSuite
## The main-menu footer names the exact build whenever the project config carries a build id.
## CI stamps `application/config/build_hash`; an unset or empty value keeps the footer text
## exactly as it was before the build id was shown.

const StartupScript := preload("res://scripts/startup_menu.gd")
const BUILD_HASH_KEY := "application/config/build_hash"


func _rules_mm() -> String:
	return OPRApiClient._display_version(OPRApiClient.rules_core_version("gf"))


func _game_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "?"))


func test_footer_shows_the_build_id_when_build_hash_is_set() -> void:
	var had: bool = ProjectSettings.has_setting(BUILD_HASH_KEY)
	var previous: Variant = ProjectSettings.get_setting(BUILD_HASH_KEY)
	ProjectSettings.set_setting(BUILD_HASH_KEY, "640bfa5")
	var footer := StartupScript.version_string()
	ProjectSettings.set_setting(BUILD_HASH_KEY, previous if had else null)
	assert_str(footer).is_equal("v%s · rules %s · build 640bfa5" % [_game_version(), _rules_mm()])


func test_footer_is_unchanged_when_build_hash_is_empty() -> void:
	var had: bool = ProjectSettings.has_setting(BUILD_HASH_KEY)
	var previous: Variant = ProjectSettings.get_setting(BUILD_HASH_KEY)
	ProjectSettings.set_setting(BUILD_HASH_KEY, "")
	var footer := StartupScript.version_string()
	ProjectSettings.set_setting(BUILD_HASH_KEY, previous if had else null)
	assert_str(footer).is_equal("v%s · rules %s" % [_game_version(), _rules_mm()])
