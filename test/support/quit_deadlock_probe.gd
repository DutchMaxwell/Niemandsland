extends SceneTree
## Child process of quit_deadlock_test.gd. Starts as many slow low-priority WorkerThreadPool tasks as the pool has
## low-priority slots at a ratio of 1.0 (threads - 1), then quits while they run. Godot 4.6 deadlocks in
## WorkerThreadPool::exit_languages_threads() when a low-priority task is still QUEUED at quit (more tasks than slots):
## the process never exits. With the project's ratio 1.0 none is queued and the process exits once the tasks finish.

## How long each task runs (ms): long enough that all are still running at quit().
const TASK_MS := 1500


func _initialize() -> void:
	var threads := OS.get_processor_count()   # threading/worker_pool/max_threads = -1 -> one worker per logical core
	var n := maxi(threads - 1, 1)
	for i in n:
		WorkerThreadPool.add_task(_slow, false, "quit probe task %d" % i)
	print("QUIT_PROBE tasks=%d threads=%d ratio=%s" % [n, threads, ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio")])
	quit()


func _slow() -> void:
	OS.delay_msec(TASK_MS)
