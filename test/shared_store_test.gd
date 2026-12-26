extends GdUnitTestSuite
## SharedStore: a table the main thread and a worker use at once.


func test_a_thing_is_made_once_and_nothing_counts_as_made() -> void:
	var store := SharedStore.new()
	var made: Array[String] = []
	var make := func(what: Variant, key: String) -> Variant: made.append(key); return what
	assert_str(store.fetch("a", make.bind("A", "a"))).is_equal("A")
	assert_str(store.fetch("a", make.bind("B", "a"))).is_equal("A")
	assert_object(store.fetch("broken", make.bind(null, "broken"))).is_null()
	assert_object(store.fetch("broken", make.bind(null, "broken"))).is_null()
	assert_array(made).is_equal(["a", "broken"])
	store.forget("a")
	assert_str(store.fetch("a", make.bind("C", "a"))).is_equal("C")
	store.clear()
	assert_str(store.fetch("a", make.bind("D", "a"))).is_equal("D")


## The rule itself: while another thread holds the table nobody looks into it, and nobody enters a thing.
func test_nobody_reads_or_writes_while_another_thread_is_at_it() -> void:
	var store := SharedStore.new()
	store.fetch("held", func() -> String: return "yes")
	for job: Callable in [store.fetch.bind("held", func() -> String: return "no"), store.fetch.bind("new", func() -> String: return "made"),
			store.forget.bind("held"), store.clear]:
		var begun := Semaphore.new()
		store._lock.lock()
		var task := WorkerThreadPool.add_task(func() -> void: begun.post(); job.call())
		var started := _within(5000, begun.try_wait)
		var done_meanwhile := _within(200, WorkerThreadPool.is_task_completed.bind(task))
		store._lock.unlock()
		WorkerThreadPool.wait_for_task_completion(task)
		assert_bool(started).override_failure_message("the worker never started, nothing was tried").is_true()
		assert_bool(done_meanwhile).override_failure_message("%s went past the lock" % job).is_false()


## Making takes long (a mesh is parsed): nobody waits for it who wants another thing.
func test_a_thing_being_made_holds_nobody_up() -> void:
	var store := SharedStore.new()
	store.fetch("ready", func() -> String: return "yes")
	var begun := Semaphore.new()
	var go := Semaphore.new()
	var task := WorkerThreadPool.add_task(func() -> void: store.fetch("slow", func() -> String: begun.post(); go.wait(); return "late"))
	assert_bool(_within(5000, begun.try_wait)).is_true()
	var free := store._lock.try_lock()
	if free:
		store._lock.unlock()
	go.post()
	WorkerThreadPool.wait_for_task_completion(task)
	assert_bool(free).override_failure_message("the table is locked while a thing is made").is_true()
	assert_str(store.fetch("slow", func() -> String: return "again")).is_equal("late")


## Two threads that both found nothing: the first thing entered stays, and who comes second gets it too. Here the second
## one is still making its own when the first one enters.
func test_who_enters_second_gets_the_thing_that_is_there() -> void:
	var store := SharedStore.new()
	var second := func() -> String: store.fetch("a", func() -> String: return "first"); return "second"
	assert_str(store.fetch("a", second)).is_equal("first")
	assert_str(store.fetch("a", func() -> String: return "third")).is_equal("first")


func _within(msec: int, done: Callable) -> bool:
	var until := Time.get_ticks_msec() + msec
	while Time.get_ticks_msec() < until:
		if done.call():
			return true
		OS.delay_msec(5)
	return false
