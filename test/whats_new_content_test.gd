extends GdUnitTestSuite

const SCRIPT := "res://scripts/whats_new_content.gd"
const STATE := "user://whats_new_test.cfg"
var _version: String

func before_test() -> void:
	_version = str(ProjectSettings.get_setting("application/config/version"))
	DirAccess.remove_absolute(STATE)

func after_test() -> void:
	ProjectSettings.set_setting("application/config/version", _version)
	DirAccess.remove_absolute(STATE)

func test_seen_version_survives_restart_and_new_version_is_unseen() -> void:
	assert_bool(FileAccess.file_exists(SCRIPT)).is_true()
	if not FileAccess.file_exists(SCRIPT):
		return
	var content = load(SCRIPT).new()
	assert_bool(content.should_show(STATE)).is_true()
	assert_int(content.mark_seen(STATE)).is_equal(OK)
	var restarted = load(SCRIPT).new()
	assert_bool(restarted.should_show(STATE)).is_false()
	ProjectSettings.set_setting("application/config/version", _version + ".next")
	assert_bool(restarted.should_show(STATE)).is_true()
	assert_int(restarted.mark_seen(STATE)).is_equal(OK)
	assert_bool(content.should_show(STATE)).is_false()

## The game is English only: no German block, and the chrome ignores the OS locale
## (red on main: a "de" block).
func test_english_cards_have_two_sentences_and_no_german_block() -> void:
	assert_bool(FileAccess.file_exists(SCRIPT)).is_true()
	if not FileAccess.file_exists(SCRIPT):
		return
	var content = load(SCRIPT).new()
	assert_int(content.cards().size()).is_equal(5)
	for card: Dictionary in content.cards():
		# A card may ship without a picture; a named picture must exist.
		if not str(card.image).is_empty():
			assert_str(card.image).starts_with("res://assets/whats_new/")
			assert_bool(ResourceLoader.exists(card.image)).is_true()
		assert_str(card.en.title).is_not_empty()
		assert_int(card.en.body.split(". ").size()).is_equal(2)
		assert_bool(card.has("de")).is_false()
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(content.DATA_PATH))
	assert_bool(data.has("de")).is_false()
	var before := TranslationServer.get_locale()
	TranslationServer.set_locale("de_DE")
	assert_str(content.text_for("menu")).is_equal("What's new?")
	TranslationServer.set_locale(before)
