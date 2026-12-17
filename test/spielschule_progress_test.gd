extends GdUnitTestSuite
## Unit tests for the Game School progress store (SpielschuleProgress): cfg round-trip via an
## isolated test path (never the player's real user://spielschule.cfg), chapter completion, the
## first-start hint flag, and — the mission's HARD rule — a fresh id space with NO W-/T-track bleed.

const Progress := preload("res://scripts/spielschule_progress.gd")
const TEST_PATH := "user://test_spielschule_progress.cfg"
const CHAPTER_IDS: Array[String] = ["S-01", "S-02", "S-03", "S-04", "S-05", "S-06", "S-07", "S-08", "S-09", "S-10"]


func before_test() -> void:
	_delete_test_file()


func after_test() -> void:
	_delete_test_file()


func _delete_test_file() -> void:
	if FileAccess.file_exists(TEST_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_PATH))


func _new_progress() -> SpielschuleProgress:
	var progress := Progress.new(TEST_PATH) as SpielschuleProgress
	progress.load_from_disk()
	return progress


# ===== Fresh state =====

func test_fresh_state_is_empty() -> void:
	var progress := _new_progress()
	assert_bool(progress.hint_seen()).is_false()
	assert_bool(progress.any_completed(CHAPTER_IDS)).is_false()
	assert_int(progress.completed_count(CHAPTER_IDS)).is_equal(0)


# ===== Chapter completion round-trip =====

func test_completion_round_trip() -> void:
	var progress := _new_progress()
	progress.mark_completed("S-01")
	progress.mark_completed("S-03")
	assert_int(progress.save_to_disk()).is_equal(OK)

	var reloaded := _new_progress()
	assert_bool(reloaded.is_completed("S-01")).is_true()
	assert_bool(reloaded.is_completed("S-02")).is_false()
	assert_bool(reloaded.is_completed("S-03")).is_true()
	assert_bool(reloaded.any_completed(CHAPTER_IDS)).is_true()
	assert_int(reloaded.completed_count(CHAPTER_IDS)).is_equal(2)


func test_mark_empty_id_is_ignored() -> void:
	var progress := _new_progress()
	progress.mark_completed("")
	assert_bool(progress.any_completed(CHAPTER_IDS)).is_false()


# ===== First-start hint flag =====

func test_hint_flag_round_trip() -> void:
	var progress := _new_progress()
	assert_bool(progress.hint_seen()).is_false()
	progress.set_hint_seen(true)
	assert_int(progress.save_to_disk()).is_equal(OK)

	var reloaded := _new_progress()
	assert_bool(reloaded.hint_seen()).is_true()


# ===== No W-/T-track bleed (fresh namespace) =====

func test_does_not_read_old_tutorial_completions() -> void:
	# A cfg carrying old W-/T-track flags (as tutorial.cfg would) must NOT surface as a completed
	# Game School chapter — the two files are independent id spaces.
	var cfg := ConfigFile.new()
	cfg.set_value("lessons", "T-01", true)   # tutorial.cfg section/id
	cfg.set_value("chapters", "W1", true)    # a stray W id in our section must not match any S-*
	cfg.save(TEST_PATH)

	var progress := _new_progress()
	assert_bool(progress.any_completed(CHAPTER_IDS)).is_false()
	assert_bool(progress.is_completed("S-01")).is_false()


# ===== Reset =====

func test_reset_clears_completions_and_hint() -> void:
	var progress := _new_progress()
	progress.mark_completed("S-01")
	progress.set_hint_seen(true)
	progress.save_to_disk()
	progress.reset()

	var reloaded := _new_progress()
	assert_bool(reloaded.any_completed(CHAPTER_IDS)).is_false()
	assert_bool(reloaded.hint_seen()).is_false()


func test_optional_deployment_results_survive_leave_and_replay_outside_the_track() -> void:
	var old := ConfigFile.new()
	old.set_value("meta", "version", 1)
	old.set_value("meta", "hint_seen", true)
	old.set_value("chapters", "S-01", true)
	old.set_value("skipped", "S-02", true)
	assert_int(old.save(TEST_PATH)).is_equal(OK)
	var progress := _new_progress()
	var ids := ["P-GF-AMBUSH", "P-GF-SCOUT", "P-AOF-AMBUSH", "P-AOF-SCOUT"]
	for id in ids:
		var exercise := Spielschule.chapter(id)
		assert_str(exercise.get("id", "")).is_equal(id)
		assert_bool(id in Spielschule.ids()).is_false()
		assert_bool(progress.is_completed(id) or progress.is_skipped(id)).is_false()
	# Leave one untouched, skip GF Scout, complete AoF Scout and replay GF Ambush.
	progress.mark_skipped("P-GF-SCOUT")
	progress.mark_completed("P-AOF-SCOUT")
	progress.mark_skipped("P-GF-AMBUSH")
	assert_int(progress.save_to_disk()).is_equal(OK)
	progress = _new_progress()
	assert_bool(progress.is_skipped("P-GF-AMBUSH")).is_true()
	progress.mark_completed("P-GF-AMBUSH")
	progress.mark_skipped("P-AOF-SCOUT")
	assert_int(progress.save_to_disk()).is_equal(OK)
	progress = _new_progress()
	for id in ids:
		assert_bool(progress.is_skipped(id)).is_equal(id == "P-GF-SCOUT")
		assert_bool(progress.is_completed(id)).is_equal(id in ["P-GF-AMBUSH", "P-AOF-SCOUT"])
	assert_bool(progress.hint_seen()).is_true()
	assert_bool(progress.is_skipped("S-02")).is_true()
	assert_bool(progress.is_completed("S-01")).is_true()
	assert_int(progress.completed_count(Spielschule.ids())).is_equal(1)
	assert_int(Spielschule.ids().size()).is_equal(11)
	assert_str(Spielschule.ids().back()).is_equal("S-10")
