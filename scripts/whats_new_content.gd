class_name WhatsNewContent
extends RefCounted
## Release copy and acknowledgement; the installed version has one source in project.godot.

const STATE_PATH := "user://whats_new.cfg"
const DATA_PATH := "res://data/whats_new.json"
var _data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))

## The same version displayed by the startup menu and update checker.
static func version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", ""))

## Missing preferences (including an existing installation's first update) count as unseen.
static func should_show(path: String = STATE_PATH) -> bool:
	var config := ConfigFile.new()
	config.load(path)
	return not version().is_empty() and str(config.get_value("news", "last_seen_version", "")) != version()

## A profile with no recorded version, no table prepared (menu.cfg), no player name (player_identity.cfg) and no
## save is a first launch: the menu opens on itself and the notes wait for the next update.
static func is_fresh_profile(menu_path: String = GameSystem.MENU_CFG, identity_path: String = PlayerIdentity.CONFIG_PATH, save_dir: String = "", state_path: String = STATE_PATH) -> bool:
	if FileAccess.file_exists(menu_path) or FileAccess.file_exists(identity_path):
		return false
	var config := ConfigFile.new()
	config.load(state_path)
	if not str(config.get_value("news", "last_seen_version", "")).is_empty():
		return false
	return SaveManager.list_saves(save_dir).is_empty()   # any save, loadable or not: a player has been here

## Save only after the screen has actually been opened; callers can retry a failed write.
static func mark_seen(path: String = STATE_PATH) -> Error:
	var config := ConfigFile.new()
	config.load(path)
	config.set_value("news", "last_seen_version", version())
	return config.save(path)

## The sheet's chrome lives beside the card copy, never in the view code. English only, whatever
## the OS locale (maintainer decision 01.12.: the game maintains English only).
func text_for(key: String) -> String:
	return str(_data.en[key])

## Ordered release highlights, with optional screenshots and render-lane capture instructions.
func cards() -> Array:
	return _data.cards
