class_name LateMaterials
extends RefCounted
## Materials of what a worker thread builds, put on by the main thread.
##
## The engine (4.6) keeps a list per shader of the materials that use it and changes that list without a lock. A material
## enters it when it gets its RID: on a mesh surface, as a material_override, inside GLTFDocument.generate_scene(). Two
## threads that do so at once break the list, and the game dies later, without a log line, when the shader is freed. So a
## worker job gives its materials to put(), and whoever collects the job calls settle() on the main thread. They are kept
## until then: a material that dies on a worker leaves the engine's list of changed materials, which has no lock either.

static var _lock := Mutex.new()
static var _waiting := {}   # task id -> {Object -> {surface index or property name -> Material}}
static var _kept := {}   # task id -> Array of every material the task gave
static var _running := {}   # task id -> the object its callable belongs to; a Callable alone does not keep a RefCounted
static var _packing := Mutex.new()


## Main thread: `work` on the worker pool, its task id back; collect() or settle() ends the task. A worker that reads a
## mesh back (Mesh.surface_get_arrays) waits until the main thread works off the renderer's queue. The engine (4.6) no
## longer does so at the end of the program and waits for the worker: neither would ever end. So the tasks started here
## end while the scene tree goes (_finish_all).
static func start(work: Callable, description: String) -> int:
	var root := (Engine.get_main_loop() as SceneTree).root
	if not root.tree_exiting.is_connected(_finish_all):
		root.tree_exiting.connect(_finish_all)
	var task_id := WorkerThreadPool.add_task(work, false, description)
	_running[task_id] = work.get_object()
	return task_id


## `material` on surface `key` of the mesh `on`, or on the property `key` (material, material_override) of `on`: at once
## on the main thread, in settle() when a worker task calls.
static func put(on: Object, key: Variant, material: Material) -> void:
	if _on_main_thread():
		_set_now(on, key, material)
		return
	var id := WorkerThreadPool.get_caller_task_id()
	_lock.lock()
	_waiting.get_or_add(id, {}).get_or_add(on, {})[key] = material
	_kept.get_or_add(id, []).append(material)
	_lock.unlock()


## The material of a mesh surface as the calling thread put it: a worker reads its waiting ones back.
static func surface(mesh: Mesh, index: int) -> Material:
	if not _on_main_thread():
		_lock.lock()
		var mine: Dictionary = _waiting.get(WorkerThreadPool.get_caller_task_id(), {}).get(mesh, {})
		_lock.unlock()
		if mine.has(index):
			return mine[index]
	return mesh.surface_get_material(index)


## `importer`'s mesh, its materials through put().
static func built(importer: ImporterMesh) -> ArrayMesh:
	var held: Array[Material] = []
	for s in importer.get_surface_count():
		held.append(importer.get_surface_material(s))
		importer.set_surface_material(s, null)
	var mesh := importer.get_mesh()
	for s in held.size():
		put(mesh, s, held[s])
	return mesh


## GLTFDocument.generate_scene() for any thread: the meshes are built here first, so it finds no material on them.
static func generate_scene(document: GLTFDocument, state: GLTFState) -> Node:
	for entry: GLTFMesh in state.get_meshes():
		built(entry.mesh)
	return document.generate_scene(state)


## `root` and the children it owns as a scene, for any thread; `root` is freed. Null when the engine refuses it.
## One thread at a time, the main thread too: PackedScene.pack() reads the engine's table of default values, and the first
## node of a class writes it, without a lock (4.6, 4.7). Two threads there at once end the game without a log line. A worker
## never packs a node whose shader has an `instance uniform`: the engine would write into that worker's stack later.
static func packed(root: Node) -> PackedScene:
	var scene := PackedScene.new()
	_packing.lock()
	var result := scene.pack(root)
	_packing.unlock()
	root.free()
	return scene if result == OK else null


## Main thread: puts on what the finished worker task `task_id` left.
static func settle(task_id: int) -> void:
	_running.erase(task_id)   # first: whatever stops this function, _finish_all never waits for a task that is gone
	_lock.lock()
	var task: Dictionary = _waiting.get(task_id, {})
	var kept: Array = _kept.get(task_id, [])
	_waiting.erase(task_id)
	_kept.erase(task_id)
	_lock.unlock()
	for on: Variant in task:
		if is_instance_valid(on):
			for key: Variant in task[on]:
				_set_now(on, key, task[on][key])
	kept.clear()


## Main thread: waits for the pool task `task_id` while the game runs on, then settles it. A caller that a scene can free
## meanwhile (the menu's stage) awaits it in a static function: what the task works on lives there and not on a node.
static func collect(task_id: int) -> void:
	while not WorkerThreadPool.is_task_completed(task_id):
		await (Engine.get_main_loop() as SceneTree).process_frame
	WorkerThreadPool.wait_for_task_completion(task_id)
	settle(task_id)


## The end of the program: lets every running task end, the renderer's queue is worked off meanwhile. A node a task built
## belongs to nobody yet, and whoever waited for it does not go on: it is freed here, while the renderer still stands.
static func _finish_all() -> void:
	for task_id: int in _running.keys():
		while not WorkerThreadPool.is_task_completed(task_id):
			RenderingServer.force_sync()
			OS.delay_msec(1)
		WorkerThreadPool.wait_for_task_completion(task_id)
		var worked_on: Variant = _running[task_id]
		settle(task_id)
		if is_instance_valid(worked_on) and worked_on is Node and worked_on.get_parent() == null:
			worked_on.free()


static func _set_now(on: Object, key: Variant, material: Material) -> void:
	if key is int:
		(on as Mesh).surface_set_material(key, material)
	else:
		on.set(key, material)


static func _on_main_thread() -> bool:
	return OS.get_thread_caller_id() == OS.get_main_thread_id()
