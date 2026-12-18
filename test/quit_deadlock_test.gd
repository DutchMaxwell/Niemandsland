extends GdUnitTestSuite
## The game must exit while low-priority worker tasks run. Godot 4.6 deadlocks at quit when a low-priority task is still
## queued (WorkerThreadPool::exit_languages_threads waits for workers that were never woken again); on a first start the
## engine's own pipeline compiles fill the default 30 % of low-priority slots, so closing the window early left a window
## that never closed. project.godot sets threading/worker_pool/low_priority_thread_ratio = 1.0 (threads - 1 slots).
## The probe runs in its own Godot process, because a hang in this one would hang the test runner.

const PROBE := "res://test/support/quit_deadlock_probe.gd"
## The probe's tasks take 1.5 s and a headless start a few seconds; a hang never ends, so 60 s is the verdict.
const DEADLINE_MS := 60000


func test_the_game_exits_while_low_priority_tasks_fill_every_slot() -> void:
	if OS.get_processor_count() < 3:
		# Below three cores threads - 1 equals the default ratio's single slot: nothing to tell apart.
		push_warning("quit_deadlock_test: fewer than 3 cores, the quit deadlock cannot be told apart here; skipped")
		return
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"), "-s", PROBE])
	var pid := OS.create_process(OS.get_executable_path(), args)
	assert_int(pid).override_failure_message("the probe process did not start").is_greater(0)
	var end := Time.get_ticks_msec() + DEADLINE_MS
	while OS.is_process_running(pid) and Time.get_ticks_msec() < end:
		await get_tree().create_timer(0.25).timeout
	var hung := OS.is_process_running(pid)
	if hung:
		OS.kill(pid)
	assert_bool(hung).override_failure_message(
		"the probe did not exit within %d s after quit(): the WorkerThreadPool quit deadlock" % (DEADLINE_MS / 1000)).is_false()
