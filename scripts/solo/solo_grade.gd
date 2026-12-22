class_name SoloGrade
extends RefCounted
## Solo opponent selection: the solo menu offers only NACHTMAHR at the strongest shipped preset
## (Erlkönig 10/3 where core and brain are up, else the core search's hand leaf), with no difficulty
## grade names anywhere in the picker, start text or labels. Saved lower grades are raised to
## NACHTMAHR on load; tutorial opponents keep their own in-memory Dämmerung preset.

const GRADES := ["nachtmahr"]
const DEFAULT := "nachtmahr"
const NAMES := {"nachtmahr": "NACHTMAHR"}
const CONFIG_PATH := "user://solo.cfg"
const CONFIG_SECTION := "solo"
const CONFIG_KEY := "solo_grade"
const FAST_AI_KEY := "fast_ai"
const CFG_OVERRIDE_SETTING := "niemandsland/solo_cfg_override"   # tests: their own file
const DESCRIPTIONS := {"nachtmahr": "Erlkönig: thinks several moves ahead"}


static func selectable(grade: String) -> bool:
	return GRADES.has(grade)


## A saved or passed grade, or the default when it is unknown or retired (raises saved lower grades to NACHTMAHR).
static func sanitize(grade: String) -> String:
	var g := grade.strip_edges().to_lower()
	return g if selectable(g) else DEFAULT


static func display_name(grade: String) -> String:
	return str(NAMES.get(sanitize(grade), "NACHTMAHR"))


## The picker's one line; stays truthful when Erlkönig's packed brain did not load (one-core-move MV-7).
static func description(grade: String, erlkoenig_missing: bool) -> String:
	var g := sanitize(grade)
	return "Erlkönig did not load; plays the core search" if erlkoenig_missing and g == "nachtmahr" else str(DESCRIPTIONS.get(g, ""))


## Solo, or the host of a co-op room: the AI runs there, so only there is the opponent shown.
static func picker_visible(multiplayer_active: bool, is_host: bool) -> bool:
	return not multiplayer_active or is_host


## True when NACHTMAHR's packed Erlkönig brain did not load (plays the core search's hand leaf).
static func erlkoenig_missing(brain_up: bool) -> bool:
	return not brain_up


## Every ordinary solo grade maps to "nachtmahr", which main resolves to Erlkönig or the core search's hand leaf.
static func base_preset(grade: String) -> String:
	return sanitize(grade)


## The preset a solo grade really plays, pure so the strongest shipped preset is testable.
static func preset_for(grade: String, brain_up: bool = true) -> String:
	var p := base_preset(grade)
	return SoloDifficulty.preset_for_nachtmahr(brain_up) if p == "nachtmahr" else p


## The start line for a resolved opponent (GameRecordCollector.opponent_brain shape); "" = no solo opponent.
## Ordinary solo never prints a grade suffix; tutorial lessons keep their in-memory Dämmerung line.
static func start_line(brain: Dictionary, erlkoenig_missing: bool) -> String:
	var id := str(brain.get("id", ""))
	if str(brain.get("engine", "")) == "erlkoenig":
		if not erlkoenig_missing and bool(brain.get("off_for_system", false)):
			return "NACHTMAHR (core search — Erlkönig is off for this game system)"
		return "NACHTMAHR (core search — Erlkönig did not load)" if id == "hand" or erlkoenig_missing \
			else "NACHTMAHR (Erlkönig)"
	if id == "nachtmahr":
		return "NACHTMAHR (decision tree%s)" % (" — Erlkönig did not load" if erlkoenig_missing else "")
	if id == "daemmerung":
		return "NACHTMAHR — Dämmerung (decision tree)"
	return ""


## The override first; under harness mode without one, "" — a test never touches the player's file.
static func _path() -> String:
	var o := str(ProjectSettings.get_setting(CFG_OVERRIDE_SETTING, ""))
	if not o.is_empty():
		return o
	return "" if bool(ProjectSettings.get_setting("niemandsland/harness_mode", false)) else CONFIG_PATH


static func load_saved() -> String:
	return sanitize(str(_load_setting(CONFIG_KEY, DEFAULT)))


## Persists a selectable opponent choice; retired or unknown grades are refused.
static func save(grade: String) -> void:
	if selectable(grade):
		_save_setting(CONFIG_KEY, grade)


## AI pacing belongs to this player, independent of the battle and the opponent preset.
static func load_fast_ai() -> bool:
	var value: Variant = _load_setting(FAST_AI_KEY, false)
	return value is bool and value


static func save_fast_ai(enabled: bool) -> void:
	_save_setting(FAST_AI_KEY, enabled)


static func _load_setting(key: String, fallback: Variant) -> Variant:
	var path := _path()
	var config := ConfigFile.new()
	if path.is_empty() or config.load(path) != OK:
		return fallback
	return config.get_value(CONFIG_SECTION, key, fallback)


static func _save_setting(key: String, value: Variant) -> void:
	var path := _path()
	if path.is_empty():
		return
	var config := ConfigFile.new()
	var error := config.load(path)
	if error != OK and error != ERR_FILE_NOT_FOUND:
		push_warning("Could not read solo settings: %s" % error_string(error))
		return
	config.set_value(CONFIG_SECTION, key, value)
	error = config.save(path)
	if error != OK:
		push_warning("Could not save solo settings: %s" % error_string(error))
