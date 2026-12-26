extends GdUnitTestSuite
## The setup preview's board (openspec/specs/table-setup/layout-preview/spec.md, ticket 5): main.preview_board builds a generated board
## on a worker thread. Red before: there is no BoardgenKit.graphics() and no BoardgenGreybox.attach_built().


## Ticket 5: a board is built on a worker thread - the graphics autoload a build reads comes from the main thread's
## lookup, not from the tree (which a worker thread may not ask). Red before: there is no BoardgenKit.graphics().
func test_a_worker_thread_reads_the_graphics_settings_the_main_thread_found() -> void:
	var kit: GDScript = load("res://scripts/boardgen_kit.gd")
	var has_it := (kit.get_script_method_list() as Array).any(func(m: Dictionary) -> bool: return m.name == "graphics")
	assert_bool(has_it).override_failure_message("no BoardgenKit.graphics()").is_true()
	if not has_it:
		return
	var on_main: Node = kit.call("graphics")
	assert_object(on_main).is_same(get_node_or_null("/root/GraphicsSettings"))
	var seen := []
	var task := WorkerThreadPool.add_task(func() -> void: seen.append(kit.call("graphics")))
	WorkerThreadPool.wait_for_task_completion(task)
	assert_object(seen[0]).is_same(on_main)


## Ticket 5: a Tiefwerk board built on a worker thread is laid like one built on the main thread.
func test_a_board_built_on_a_worker_thread_is_laid_on_the_table() -> void:
	var greybox: GDScript = load("res://scripts/boardgen_greybox.gd")
	var has_it := (greybox.get_script_method_list() as Array).any(func(m: Dictionary) -> bool: return m.name == "attach_built")
	assert_bool(has_it).override_failure_message("no attach_built()").is_true()
	assert_bool(ClassDB.class_exists("NmlCore")).override_failure_message("NmlCore is not loaded (bash core/install_gdextension.sh, then re-import)").is_true()
	if not ClassDB.class_exists("NmlCore") or not has_it:
		return
	var layout: Dictionary = ClassDB.instantiate("NmlCore").call("boardgen_layout_themed", 1234, "deepworks")
	load("res://scripts/boardgen_kit.gd").call("graphics")
	var node: Node3D = greybox.new()
	var task := WorkerThreadPool.add_task(node.build.bind(layout))
	var waited := 0
	while not WorkerThreadPool.is_task_completed(task) and waited < 1800:   # as the stage waits: the main thread keeps running
		await get_tree().process_frame
		waited += 1
	WorkerThreadPool.wait_for_task_completion(task)
	LateMaterials.settle(task)
	var table: Node3D = auto_free(Node3D.new())
	add_child(table)
	var laid: Node = greybox.call("attach_built", table, node)
	assert_object(laid).is_same(node)
	var surfaces := table.get_node_or_null("BoardgenGreybox/Surfaces") as GeometryInstance3D
	assert_object(surfaces).is_not_null()
	assert_object(surfaces.material_override if surfaces != null else null).override_failure_message("the laid board is bare").is_not_null()
