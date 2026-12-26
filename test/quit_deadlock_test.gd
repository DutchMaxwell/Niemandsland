extends GdUnitTestSuite
## The game must exit while low-priority worker tasks run. Godot 4.6 deadlocks at quit when a low-priority task is still
## queued (WorkerThreadPool::exit_languages_threads waits for workers that were never woken again); on a first start the
## engine's own pipeline compiles fill the default 30 % of low-priority slots, so closing the window early left a window
## that never closed. project.godot sets threading/worker_pool/low_priority_thread_ratio = 1.0 (threads - 1 slots).
## The probe runs in its own Godot process, because a hang in this one would hang the test runner.

const PROBE := "res://test/support/quit_deadlock_probe.gd"
## The probe's tasks take 1.5 s and a headless start a few seconds; a hang never ends, so 60 s is the verdict.
const DEADLINE_MS := 60000
## Quits while a worker still has meshes to read back.
const READ_BACK_PROBE := "res://test/support/quit_read_back_probe.gd"
## The bare probe ends its work in under a second and hangs for ever; a start takes a few seconds.
const BARE_MS := 20000


func test_the_game_exits_while_low_priority_tasks_fill_every_slot() -> void:
	if OS.get_processor_count() < 3:
		# Below three cores threads - 1 equals the default ratio's single slot: nothing to tell apart.
		push_warning("quit_deadlock_test: fewer than 3 cores, the quit deadlock cannot be told apart here; skipped")
		return
	assert_bool(await _hangs(PROBE, [], DEADLINE_MS)).override_failure_message(
		"the probe did not exit within %d s after quit(): the WorkerThreadPool quit deadlock" % (DEADLINE_MS / 1000)).is_false()


func test_the_game_exits_while_a_worker_reads_a_mesh_back() -> void:
	# What LateMaterials.start() started ends before the engine waits for the workers.
	assert_bool(await _hangs(READ_BACK_PROBE, [], DEADLINE_MS)).override_failure_message(
		"the probe did not exit after quit(): its worker waits for the renderer's queue").is_false()


func test_the_read_back_probe_can_hang() -> void:
	# The same task given to the pool directly: if this one ends, the engine no longer hangs there and the case above proves nothing.
	assert_bool(await _hangs(READ_BACK_PROBE, ["--", "bare"], BARE_MS)).is_true()


## Runs `probe` in its own headless Godot process. True when it still runs after `deadline_ms`; it is stopped then.
func _hangs(probe: String, extra: Array, deadline_ms: int) -> bool:
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"), "-s", probe] + extra)
	var pid := OS.create_process(OS.get_executable_path(), args)
	assert_int(pid).override_failure_message("the probe process did not start").is_greater(0)
	var end := Time.get_ticks_msec() + deadline_ms
	while OS.is_process_running(pid) and Time.get_ticks_msec() < end:
		await get_tree().create_timer(0.25).timeout
	var hung := OS.is_process_running(pid)
	if hung:
		OS.kill(pid)
	return hung
