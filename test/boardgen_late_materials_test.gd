extends GdUnitTestSuite
## A material gets its RID on the main thread only (LateMaterials): the engine changes a shader's list of materials without
## a lock, and two threads that do it at once end the game later. Headless never shows that end (the dummy renderer has no
## such list), so these cases hold the rule itself: a worker's meshes carry no material until the job is collected.
## While a job runs here the main thread only answers the rendering server: the dummy renderer is not thread-safe, and a
## job that reads a mesh back waits for the main thread.

const TreePass := preload("res://scripts/visual/table_tree_pass.gd")
const SourceJob := TreePass.SourceJob
const KitScript := preload("res://scripts/boardgen_kit.gd")

## Every place that starts work off the main thread. A new one: give its materials to LateMaterials.put(), build glTF
## scenes with LateMaterials.generate_scene() and pack them with packed(), collect the task with LateMaterials.collect() or
## settle(), and let nothing the task works on belong to a node that a scene can free. Then add it. The list does not see
## what a scene load brings along.
const STARTERS := {
	"res://scripts/boardgen_greybox.gd": ["var task := LateMaterials.start(node.build.bind(layout), \"setup preview board\")"],
	"res://scripts/late_materials.gd": ["var task_id := WorkerThreadPool.add_task(work, false, description)"],   # start() itself
	"res://scripts/setup_layout_step.gd": ["ResourceLoader.load_threaded_request(MAIN_SCRIPT)"],   # main.gd, a script
	# main.tscn behind the loading picture. Its one material is the sky's; nothing else makes or frees a sky meanwhile.
	"res://scripts/startup_menu.gd": ["if ResourceLoader.load_threaded_request(GAME_SCENE) != OK:"],
	"res://scripts/table.gd": ["job.task = WorkerThreadPool.add_task(_battlemap_image_into.bind(path, job.out), false, \"battlemap \" + biome_name)"],   # an image
	"res://scripts/table_preview_stage.gd": ["ResourceLoader.load_threaded_request(MAIN_SCRIPT)"],
	"res://scripts/trees_library.gd": ["job.task_id = LateMaterials.start(job.run, \"tree model \" + theme_prefix + variant)"],
	"res://scripts/visual/reference_biome_forest.gd": ["var task := LateMaterials.start(func() -> void: parsed[\"hero\"] = _parse_hero(path),\"reference forest\")"],
	"res://scripts/visual/reference_props.gd": ["var task := LateMaterials.start(job.run,\"reference oak\")"],
	"res://scripts/visual/table_tree_pass.gd": ["job.task_id = LateMaterials.start(job.run, \"table trees \" + biome)"]}
const START_CALLS := ["LateMaterials.start(", "WorkerThreadPool.add_task(", "WorkerThreadPool.add_group_task(", "load_threaded_request(", "Thread.new("]
## What those tasks run (a script they call that is not listed here is not looked at), and the setters that would give a
## material its RID there.
const WORKER_CODE := ["res://scripts/trees_library.gd", "res://scripts/visual/table_tree_pass.gd",
	"res://scripts/visual/reference_tree_lod.gd", "res://scripts/visual/reference_canopy.gd",
	"res://scripts/visual/reference_biome_forest.gd:_parse_hero"]
const MAIN_THREAD_BOARD := ["boardgen_game_table.gd", "boardgen_ground_bake.gd", "boardgen_mood.gd", "boardgen_setting.gd"]

var _path := ""


func before_test() -> void:
	_path = "user://late_materials_%d.glb" % Time.get_ticks_usec()
	var root := Node3D.new()
	for i in 2:
		var node := MeshInstance3D.new()
		var box := BoxMesh.new()
		var material := StandardMaterial3D.new()
		material.metallic = 1.0
		var image := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		image.fill(Color(0.25, 0.45, 0.2 + i * 0.2))
		material.albedo_texture = ImageTexture.create_from_image(image)
		box.material = material
		node.mesh = box
		root.add_child(node)
		node.owner = root
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_scene(root, state)
	var file := FileAccess.open(_path, FileAccess.WRITE)
	file.store_buffer(doc.generate_buffer(state))
	file.close()
	root.free()


func after_test() -> void:
	DirAccess.remove_absolute(_path)


func _run_on_worker(work: Callable) -> int:
	var task := WorkerThreadPool.add_task(work)
	while not WorkerThreadPool.is_task_completed(task):
		RenderingServer.force_sync()
	WorkerThreadPool.wait_for_task_completion(task)
	return task


func _meshes(scene: PackedScene) -> Array[Mesh]:
	var root: Node = auto_free(scene.instantiate())
	var out: Array[Mesh] = []
	for node: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		out.append(node.mesh)
	return out


## RIDs carry a rising number, so a material's RID tells whether it was made before or after a marker's.
static func _made_after(marker: RID, material: Material) -> bool:
	return (material.get_rid().get_id() >> 32) > (marker.get_id() >> 32)


func test_a_tree_job_hands_back_bare_meshes_and_settle_dresses_them() -> void:
	var job := TreesLibrary.ModelJob.new(_path)
	var task := _run_on_worker(job.run)
	var marker := RenderingServer.material_create()
	assert_object(job.scene).is_not_null()
	assert_int(LateMaterials._kept[task].size()).override_failure_message("the GLB's own materials died on the worker").is_equal(4)
	var meshes := _meshes(job.scene)
	assert_int(meshes.size()).is_equal(2)
	for mesh in meshes:
		assert_object(mesh.surface_get_material(0)).override_failure_message("the worker put a material on a surface").is_null()
	LateMaterials.settle(task)
	for mesh in meshes:
		var material := mesh.surface_get_material(0) as StandardMaterial3D
		assert_object(material).is_not_null()
		assert_float(material.metallic).is_equal(0.0)
		assert_bool(material.albedo_texture.get_image().has_mipmaps()).is_true()
		assert_bool(_made_after(marker, material)).override_failure_message("the material's RID is the worker's").is_true()
	RenderingServer.free_rid(marker)
	assert_bool(LateMaterials._waiting.has(task) or LateMaterials._kept.has(task)).is_false()


func test_the_table_tree_job_keeps_the_rule_for_hero_natives_and_lods() -> void:
	var job := SourceJob.new()
	job.biome = "frozen_tundra"
	job.hero_path = _path
	job.natives = {"a": [_path, null]}
	var task := _run_on_worker(job.run)
	var marker := RenderingServer.material_create()
	var meshes := _meshes(job.result["hero"]) + _meshes(job.result["natives"]["a"])
	assert_int(meshes.size()).is_equal(4)
	for mesh in meshes:
		assert_object(mesh.surface_get_material(0)).is_null()
	LateMaterials.settle(task)
	for mesh in meshes:
		assert_object(mesh.surface_get_material(0)).is_not_null()
		assert_bool(_made_after(marker, mesh.surface_get_material(0))).is_true()
	assert_float((meshes[2].surface_get_material(0) as StandardMaterial3D).metallic).is_equal(0.0)
	RenderingServer.free_rid(marker)


func test_the_library_and_the_tree_pass_dress_what_they_collect() -> void:
	var tree := TreesLibrary.ModelJob.new(_path)
	tree.task_id = WorkerThreadPool.add_task(tree.run)
	TreesLibrary._model_jobs[_path] = tree
	TreesLibrary._finish_model_job(_path)
	var scene: PackedScene = TreesLibrary._model_scene_cache[_path]
	TreesLibrary._model_scene_cache.erase(_path)
	assert_object(_meshes(scene)[0].surface_get_material(0)).is_not_null()
	var table := SourceJob.new()
	table.biome = "late_materials"
	table.hero_path = _path
	table.task_id = WorkerThreadPool.add_task(table.run)
	while not WorkerThreadPool.is_task_completed(table.task_id):
		RenderingServer.force_sync()
	TreePass._jobs["late_materials"] = table
	TreePass._collect("late_materials")
	assert_object(_meshes(TreePass._sources["late_materials"]["hero"])[0].surface_get_material(0)).is_not_null()
	TreePass._sources.erase("late_materials")


## Continue, a new table or another biome frees the menu's stage while a worker still parses its tree. This tree is tiny: a
## busy computer may finish and collect it before the first look here, so the job is held at its pack() until the stage is gone.
func test_a_menu_stage_freed_while_its_worker_runs_leaves_nothing_behind() -> void:
	var starts := {"res://scripts/visual/reference_biome_forest.gd": "_load_hero", "res://scripts/visual/reference_props.gd": "_oak_on_worker"}
	for script: String in starts:
		assert_dict(LateMaterials._kept).is_empty()
		var stage: Node3D = load(script).new()
		add_child(stage)
		LateMaterials._packing.lock()
		stage.call(starts[script], _path)
		var until := Time.get_ticks_msec() + 10000
		while LateMaterials._kept.is_empty() and Time.get_ticks_msec() < until:
			RenderingServer.force_sync()
		assert_dict(LateMaterials._kept).override_failure_message("the worker gave no material").is_not_empty()
		stage.free()
		LateMaterials._packing.unlock()
		for frame in 300:
			if LateMaterials._kept.is_empty():
				break
			await get_tree().process_frame
		assert_dict(LateMaterials._kept).override_failure_message(script + ": the task of a freed stage is never collected").is_empty()
		assert_dict(LateMaterials._waiting).is_empty()


class UnpackedJob extends SourceJob:
	func _parse(_from: String) -> Node:
		var root := Node3D.new()
		var trunk := MeshInstance3D.new()
		trunk.mesh = BoxMesh.new()
		root.add_child(trunk)
		return root

	func _pack(root: Node) -> PackedScene:
		root.free()
		return null


## A tree the engine refuses to pack: no oaks, so the old trees stay, and nobody instantiates a null.
func test_an_oak_that_does_not_pack_is_no_oak() -> void:
	assert_dict(UnpackedJob.new()._oak_sources()).is_empty()


## The worker runs no method of a node: the node can be gone before the method ends.
func test_the_menu_jobs_need_no_living_node() -> void:
	for entry: Array in [["reference_biome_forest", ["_load_hero", "_parse_hero", "_own"]], ["reference_props", ["_oak_on_worker"]]]:
		var fixed: Array = (load("res://scripts/visual/%s.gd" % entry[0]) as GDScript).get_script_method_list().filter(func(m: Dictionary) -> bool: return m.name in entry[1] and m.flags & METHOD_FLAG_STATIC != 0)
		assert_int(fixed.size()).override_failure_message("%s: one of %s is not static" % entry).is_equal(entry[1].size())


func test_a_kit_module_built_by_a_worker_waits_too() -> void:
	var got := []
	var task := _run_on_worker(func() -> void: got.append(KitScript._parse(_path)); got.append(KitScript._parse(_path, false)))
	assert_object((got[0] as Mesh).surface_get_material(0)).is_null()
	assert_object((got[1] as Mesh).surface_get_material(0)).is_null()
	LateMaterials.settle(task)
	assert_object((got[0] as Mesh).surface_get_material(0)).is_same(BoardgenKit.material())
	assert_float(((got[1] as Mesh).surface_get_material(0) as StandardMaterial3D).metallic).is_equal(1.0)


## A preview that went stale builds on while the real board, or the next preview, takes the same meshes from the kit.
func test_a_kit_mesh_whose_task_is_not_settled_is_dressed_for_the_next_who_takes_it() -> void:
	var kit: BoardgenKit = auto_free(BoardgenKit.new())
	kit.local_dir = _path.get_base_dir()
	var module := _path.get_file().get_basename()
	var stale := _run_on_worker(func() -> void: kit.mesh_or(module))
	var held: Mesh = BoardgenKit._meshes.fetch(_path, func() -> Mesh: return null)
	assert_object(held.surface_get_material(0)).is_null()
	var next := _run_on_worker(func() -> void: kit.mesh_or(module))
	LateMaterials.settle(next)
	assert_object(held.surface_get_material(0)).override_failure_message("the next preview's board is bare").is_same(BoardgenKit.material())
	held.surface_set_material(0, null)
	assert_object(kit.mesh_or(module)).is_same(held)
	assert_object(held.surface_get_material(0)).override_failure_message("the real board is bare").is_same(BoardgenKit.material())
	LateMaterials.settle(stale)
	assert_object(held.surface_get_material(0)).is_same(BoardgenKit.material())
	BoardgenKit._meshes.forget(_path)


func test_a_board_built_by_a_worker_wears_the_same_materials_as_one_built_here() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	for layout: Dictionary in [core.boardgen_layout(7), core.boardgen_layout_themed(7, "ruintown")]:
		var here: BoardgenGreybox = auto_free(BoardgenGreybox.new())
		here.build(layout)
		var there: BoardgenGreybox = auto_free(BoardgenGreybox.new())
		var task := _run_on_worker(there.build.bind(layout))
		var wanted := _materials_of(here)
		assert_int(wanted.size()).is_greater(1)
		assert_array(_materials_of(there)).is_not_equal(wanted)   # they still wait
		LateMaterials.settle(task)
		assert_array(_materials_of(there)).is_equal(wanted)


## One line per drawn node of `board`: its name, and the shader (or class) of its override and of every surface.
static func _materials_of(board: Node) -> Array[String]:
	var out: Array[String] = []
	for node: GeometryInstance3D in board.find_children("*", "GeometryInstance3D", true, false):
		var line := "%s: %s" % [node.name, _look(node.material_override)]
		var mesh: Mesh = node.mesh if node is MeshInstance3D else ((node as MultiMeshInstance3D).multimesh.mesh if node is MultiMeshInstance3D else null)
		for s in mesh.get_surface_count() if mesh != null else 0:
			line += " " + _look(mesh.surface_get_material(s))
		out.append(line)
	return out


static func _look(material: Material) -> String:
	if material is ShaderMaterial:
		return (material as ShaderMaterial).shader.resource_path
	return material.get_class() if material != null else "none"


func test_put_on_the_main_thread_sets_at_once_and_two_tasks_stay_apart() -> void:
	var node: MeshInstance3D = auto_free(MeshInstance3D.new())
	var other: MeshInstance3D = auto_free(MeshInstance3D.new())
	var a := StandardMaterial3D.new()
	var b := StandardMaterial3D.new()
	LateMaterials.put(node, &"material_override", a)
	assert_object(node.material_override).is_same(a)
	var first := _run_on_worker(func() -> void: LateMaterials.put(node, &"material_override", b))
	var second := _run_on_worker(func() -> void: LateMaterials.put(other, &"material_override", b))
	assert_object(node.material_override).is_same(a)
	LateMaterials.settle(second)
	assert_object(node.material_override).is_same(a)
	assert_object(other.material_override).is_same(b)
	LateMaterials.settle(first)
	assert_object(node.material_override).is_same(b)


## PackedScene.pack() reads and fills an engine table that has no lock: every scene goes through LateMaterials.packed().
func test_no_script_packs_a_scene_past_the_lock() -> void:
	var past: Array[String] = []
	for path in _scripts("res://scripts"):
		if path != "res://scripts/late_materials.gd" and ".pack(" in FileAccess.get_file_as_string(path):
			past.append(path)
	assert_array(past).override_failure_message("pack() outside LateMaterials.packed(): %s" % [past]).is_empty()


func test_two_threads_never_pack_at_once() -> void:
	var out := {}
	var begun := Semaphore.new()
	LateMaterials._packing.lock()
	var task := WorkerThreadPool.add_task(func() -> void:
		begun.post()
		out["scene"] = LateMaterials.packed(Node3D.new()))
	var started := _within(5000, begun.try_wait)
	var packed_meanwhile := _within(500, WorkerThreadPool.is_task_completed.bind(task))
	LateMaterials._packing.unlock()
	WorkerThreadPool.wait_for_task_completion(task)
	assert_bool(started).override_failure_message("the worker never started, nothing was tried").is_true()
	assert_bool(packed_meanwhile).override_failure_message("a worker packed while another thread held the lock").is_false()
	assert_object(out.scene).is_instanceof(PackedScene)


static func _within(msec: int, condition: Callable) -> bool:
	var end := Time.get_ticks_msec() + msec
	while Time.get_ticks_msec() < end:
		if condition.call():
			return true
		OS.delay_msec(1)
	return false


class UnownedBoard extends Node3D:
	var mesh := ArrayMesh.new()
	var read := 0

	func build() -> void:
		for i in 3:
			OS.delay_msec(20)
			read += mesh.surface_get_arrays(0).size()   # waits for the main thread
		add_child(MeshInstance3D.new())


func test_the_end_of_the_program_lets_a_job_end_and_frees_the_board_nobody_takes() -> void:
	var board := UnownedBoard.new()
	board.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	var material := StandardMaterial3D.new()
	var mesh := board.mesh
	var held := RefCounted.new()
	var kept: WeakRef = weakref(held)
	LateMaterials.start(board.build, "test board")
	LateMaterials.start(func() -> void: LateMaterials.put(mesh, 0, material), "test material")
	LateMaterials.start(held.get_class, "test job that nothing else holds")
	held = null
	assert_bool(_lives(kept)).is_true()
	LateMaterials._finish_all()
	assert_bool(is_instance_valid(board)).is_false()
	assert_object(mesh.surface_get_material(0)).is_same(material)
	assert_bool(_lives(kept)).is_false()
	assert_dict(LateMaterials._running).is_empty()


## Asks without holding the object, as an assert on it would.
func _lives(object: WeakRef) -> bool:
	return object.get_ref() != null


func test_no_work_starts_off_the_main_thread_that_this_list_does_not_know() -> void:
	var found := {}
	for path in _scripts("res://scripts"):
		for line in FileAccess.get_file_as_string(path).split("\n"):
			var code := line.get_slice("#", 0).strip_edges()
			if START_CALLS.any(func(c: String) -> bool: return code.contains(c)):
				found.get_or_add(path, []).append(code)
	assert_dict(found).is_equal(STARTERS)
	for path: String in STARTERS:
		if not "LateMaterials.start(" in STARTERS[path][0]:
			continue
		var collected := 0
		for line in FileAccess.get_file_as_string(path).split("\n"):
			var code := line.get_slice("#", 0)
			collected += code.count("LateMaterials.settle(") + code.count("LateMaterials.collect(")
		assert_int(collected).override_failure_message(path + " starts a task and does not settle it").is_equal(1)


func test_the_code_that_workers_run_sets_no_material_past_the_helper() -> void:
	var raw := RegEx.create_from_string("\\.surface_set_material\\(|set_surface_override_material\\(|\\.set_material\\([a-z]|(^|[\\s.])(material|material_override|material_overlay|sky_material) ?= ?[^=]|\\.get_rid\\(|[a-z]\\.generate_scene\\(")
	var files: Array = WORKER_CODE.duplicate()
	for path in _scripts("res://scripts"):
		if path.get_file().begins_with("boardgen_") and not path.get_file() in MAIN_THREAD_BOARD:
			files.append(path)
	var bad: Array[String] = []
	for entry: String in files:
		var path := "res://" + entry.trim_prefix("res://").get_slice(":", 0)
		var text := FileAccess.get_file_as_string(path)
		if entry.count(":") > 1:   # only this function of the file runs on a worker
			text = text.get_slice("func " + entry.get_slice(":", 2), 1).get_slice("\nfunc ", 0)
			assert_str(text).contains("LateMaterials.generate_scene(")
		for line in text.split("\n"):
			var code := line.get_slice("#", 0).replace("LateMaterials.generate_scene(", "").replace("lib.set_material(", "")
			if raw.search(code) != null:
				bad.append(path.get_file() + ": " + line.strip_edges())
	assert_array(bad).is_empty()


static func _scripts(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for file in DirAccess.get_files_at(dir):
		if file.ends_with(".gd"):
			out.append(dir + "/" + file)
	for sub in DirAccess.get_directories_at(dir):
		out.append_array(_scripts(dir + "/" + sub))
	return out
