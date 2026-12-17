extends GdUnitTestSuite
## The menu's Continue offers only a save this build loads. A player updating from 0.3.14 or older has a newest
## save without "rules_version": the menu said "Welcome back", offered it, the load refused it, and every launch
## offered the same dead save again. RED on main: latest_save_info returned the newest file, loadable or not.

const DIR := "user://continue_skips_refused_save_test"


func before_test() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


func after_test() -> void:
	for file: String in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR.path_join(file))
	DirAccess.remove_absolute(DIR)


func _write(file: String, state: Dictionary) -> String:
	var path := DIR.path_join(file)
	FileAccess.open(path, FileAccess.WRITE).store_string(JSON.stringify(state))
	return path


func _loadable() -> Dictionary:
	return {
		"version": SaveManager.SAVE_VERSION,
		"rules_version": OPRApiClient.rules_core_version("gf"),
		"table": {"size_feet": [6, 4]},
		"objects": [],
		"game_units": []
	}


func test_continue_passes_over_a_newer_save_the_load_refuses() -> void:
	var older := _write("older.nml", _loadable())
	await get_tree().create_timer(1.1).timeout  # mtimes are whole seconds
	var refused := _loadable()
	refused["version"] = "1.7"
	refused.erase("rules_version")  # made before 0.3.15
	_write("newer.nml", refused)
	(
		assert_str(
			SaveMigrations.rules_version_error(refused, OPRApiClient.rules_core_version("gf"))
		)
		. override_failure_message("the fixture is not one the load refuses")
		. is_not_empty()
	)
	(
		assert_str(str(SaveManager.latest_save_info(DIR).get("path", "")))
		. override_failure_message("Continue offered the save the load refuses")
		. is_equal(older)
	)


func test_no_continue_when_every_save_is_refused() -> void:
	var refused := _loadable()
	refused.erase("rules_version")
	_write("only.nml", refused)
	_write("garbage.nml", {"version": "0.9"})
	(
		assert_dict(SaveManager.latest_save_info(DIR))
		. override_failure_message("Continue offered a save the load refuses")
		. is_empty()
	)
