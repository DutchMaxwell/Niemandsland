extends GdUnitTestSuite
## table.set_biome with the biome already on the table rebuilds nothing (REPORT_mp_drops New A): every
## guest state sync pushed the biome again, and each push re-decoded the battlemap (~2 s on the main
## thread) and rebuilt the presentation. Only a battlemap that never arrived is fetched again (a flaky
## link must not leave the table on the fallback surface), still without the rebuild. Force re-applies.

const TableScript := preload("res://scripts/table.gd")
const MAP := "user://table_same_biome_test.png"


## Serves a battlemap file (or "" = the download failed) and counts the requests.
class FakeLibrary extends BiomeLibrary:
	var path := ""
	var requests := 0

	func ensure_biome(_biome_key: String) -> String:
		requests += 1
		return path


func after() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(MAP))


func _map() -> String:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.4, 0.5, 0.3))
	img.save_png(MAP)
	return MAP


## The real set_biome/_apply_biome, outside the tree: a bare mesh and the fake library, no download.
func _table(library: FakeLibrary) -> Node:
	var table: Node = auto_free(TableScript.new())
	table.mesh_instance = auto_free(MeshInstance3D.new())
	table._biome_library = library
	return table


func test_same_biome_with_its_battlemap_in_place_is_a_no_op() -> void:
	var library: FakeLibrary = auto_free(FakeLibrary.new())
	library.path = _map()
	var table := _table(library)
	var changed: Array = []
	table.biome_changed.connect(func(b: String) -> void: changed.append(b))
	table.set_biome("arid_desert")   # a real change: fetched, decoded, applied
	table.set_biome("arid_desert")   # what each sync pushed: nothing to do
	assert_int(library.requests).is_equal(1)
	assert_array(changed).is_equal(["arid_desert"])


func test_same_biome_after_a_failed_battlemap_fetches_it_again_without_a_rebuild() -> void:
	var library: FakeLibrary = auto_free(FakeLibrary.new())   # path "" = the download failed
	var table := _table(library)
	var changed: Array = []
	table.biome_changed.connect(func(b: String) -> void: changed.append(b))
	table.set_biome("arid_desert")
	library.path = _map()            # the link is back
	table.set_biome("arid_desert")   # retried ...
	assert_int(library.requests).is_equal(2)
	assert_array(changed).is_equal(["arid_desert"])   # ... but not rebuilt
	table.set_biome("arid_desert")   # in place now: a no-op again
	assert_int(library.requests).is_equal(2)


func test_forced_same_biome_rebuilds() -> void:
	var library: FakeLibrary = auto_free(FakeLibrary.new())
	library.path = _map()
	var table := _table(library)
	table.set_biome("arid_desert")
	table.set_biome("arid_desert", true)
	assert_int(library.requests).is_equal(2)


## The menu's hand-over waits for the battlemap (MENU step 31): battlemap_settled once per settled biome - applied
## after a decode, not applied when no battlemap comes, applied at once for a biome already on the table
## (red on main: no such signal).
func test_battlemap_settled_tells_when_the_surface_is_final() -> void:
	var library: FakeLibrary = auto_free(FakeLibrary.new())
	library.path = _map()
	var table := _table(library)
	assert_bool(table.has_signal("battlemap_settled")).override_failure_message("no battlemap_settled signal").is_true()
	if not table.has_signal("battlemap_settled"):
		return
	var heard: Array = []
	table.connect("battlemap_settled", func(b: String, applied: bool) -> void: heard.append([b, applied]))
	table.set_biome("arid_desert")
	await get_tree().process_frame
	table.set_biome("arid_desert")   # already on the table
	library.path = ""                # the next biome has no battlemap
	table.set_biome("frozen_tundra")
	await get_tree().process_frame
	assert_array(heard).is_equal([["arid_desert", true], ["arid_desert", true], ["frozen_tundra", false]])


## The real table script inside the tree, without its _ready: no BiomeLibrary of its own, no download.
class QuietTable extends "res://scripts/table.gd":
	func _ready() -> void:
		pass


## A table of a running game whose library delivers `path` for every biome, with what it says about its ground in `heard`.
func _standing(path: String, heard: Array) -> Node:
	var table := QuietTable.new()
	var mesh := MeshInstance3D.new()
	mesh.name = "TableMesh"
	table.add_child(mesh)
	var collision := CollisionShape3D.new()
	collision.name = "TableCollision"
	table.add_child(collision)
	var library := FakeLibrary.new()
	library.path = path
	table._biome_library = library
	table.add_child(library)
	add_child(table)
	table.battlemap_settled.connect(func(b: String, applied: bool) -> void: heard.append([b, applied]))
	return auto_free(table)


## A delivered battlemap under a name of its own, so that no earlier case has left it with the table.
func _delivered(called: String, colour := Color(0.4, 0.5, 0.3)) -> String:
	var path := "user://table_same_biome_%s.png" % called
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(colour)
	img.save_png(path)
	return path


func _gone(path: String) -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _until_told(heard: Array, answers: int) -> void:
	var end := Time.get_ticks_msec() + 10000
	while heard.size() < answers and Time.get_ticks_msec() < end:
		await get_tree().process_frame


## The colour of the ground the table wears; null while it has none.
func _ground(table: Node) -> Variant:
	var worn := table.mesh_instance.material_override as ShaderMaterial
	return null if worn == null else (worn.get_shader_parameter("albedo_tex") as Texture2D).get_image().get_pixel(4, 4)


## The next table on the same ground wears the battlemap the last one left, and prepares nothing: the file is gone here, a
## second decode would find none. The last table ended with the map on it, or before its map was ready.
func test_the_next_table_wears_the_map_the_last_one_left(ended: String, test_parameters := [["standing"], ["preparing"]]) -> void:
	var path := _delivered("left_" + ended, Color.RED)
	var heard: Array = []
	var last := _standing(path, heard)
	last.set_biome("arid_desert")
	if ended == "standing":
		await _until_told(heard, 1)
	last.free()
	_gone(path)
	heard.clear()
	var next := _standing(path, heard)
	next.set_biome("arid_desert")
	# Whoever listens connects after the table's _ready (the reveal gate): the answer comes with the next frame.
	assert_array(heard).is_empty()
	await _until_told(heard, 1)
	assert_array(heard).is_equal([["arid_desert", true]])
	assert_that(_ground(next)).is_equal(Color.RED)


## Once the last table is gone nobody else holds the bundled surface: the next one finds it loaded all the same.
func test_the_next_table_finds_the_bundled_surface_loaded() -> void:
	var last := _table(auto_free(FakeLibrary.new()))
	last._load_fallback_texture()
	var surface: String = last.default_texture_path
	last.free()
	await get_tree().process_frame
	assert_bool(ResourceLoader.has_cached(surface)).is_true()


## Another ground gets its own map, and a map that came too late (the player chose again) takes no place from the one on
## the table.
func test_another_ground_gets_its_own_map() -> void:
	var sand := _delivered("sand", Color.YELLOW)
	var snow := _delivered("snow", Color.BLUE)
	var heard: Array = []
	var table := _standing(sand, heard)
	table.set_biome("arid_desert")
	await _until_told(heard, 1)
	table._biome_library.path = snow
	table.set_biome("frozen_tundra")
	table._biome_library.path = sand
	table.set_biome("arid_desert")   # chosen again before the snow is ready
	await _until_told(heard, 2)
	while not table._battlemap_jobs.is_empty():
		await get_tree().process_frame
	assert_array(heard).is_equal([["arid_desert", true], ["arid_desert", true]])
	assert_that(_ground(table)).is_equal(Color.YELLOW)
	_gone(sand)
	var next := _standing(sand, heard)
	next.set_biome("arid_desert")
	await _until_told(heard, 3)
	assert_array(heard.slice(2)).is_equal([["arid_desert", true]])
	next._biome_library.path = snow
	next.set_biome("frozen_tundra")
	await _until_told(heard, 4)
	assert_that(_ground(next)).is_equal(Color.BLUE)
	_gone(snow)


## A ground whose battlemap does not come shows the bundled surface, not the last ground's map. A table whose own map fails to come a second
## time keeps the one it wears.
func test_a_ground_without_a_map_wears_the_bundled_surface() -> void:
	var path := _delivered("worn", Color.RED)
	var heard: Array = []
	var table := _standing(path, heard)
	table.set_biome("arid_desert")
	await _until_told(heard, 1)
	assert_that(_ground(table)).is_equal(Color.RED)
	table._biome_library.path = ""
	table.set_biome("frozen_tundra")
	await _until_told(heard, 2)
	_gone(path)
	assert_array(heard).is_equal([["arid_desert", true], ["frozen_tundra", false]])
	var worn: Texture2D = (table.mesh_instance.material_override as ShaderMaterial).get_shader_parameter("albedo_tex")
	assert_str(worn.resource_path).is_equal(table.default_texture_path)

	path = _delivered("kept_on", Color.BLUE)
	table._biome_library.path = path
	table.set_biome("arid_desert")
	await _until_told(heard, 3)
	table._biome_library.path = ""
	table.set_biome("arid_desert", true)
	await _until_told(heard, 4)
	_gone(path)
	assert_array(heard.slice(2)).is_equal([["arid_desert", true], ["arid_desert", false]])
	assert_that(_ground(table)).is_equal(Color.BLUE)


## Every request waits for its own answer.
class AskedLibrary extends BiomeLibrary:
	signal answered(nr: int, path: String)
	var asked := 0

	func ensure_biome(_biome_key: String) -> String:
		asked += 1
		var mine := asked
		while true:
			var answer: Array = await answered
			if answer[0] == mine:
				return answer[1]
		return ""


## The ground is chosen, another one, and the first one again. Whatever the first request answers, before or after the new choice, says
## nothing about the last one: the ground is settled when the last one is answered, and wears that one's map.
func test_an_old_answer_does_not_settle_the_ground_chosen_again(
	old: String, in_time: bool, test_parameters := [["", false], ["unreadable", false], ["unreadable", true], ["map", false], ["map", true]]
) -> void:
	var path := _delivered("again", Color.RED)
	var first := _delivered("first_answer_%s" % in_time, Color.GREEN) if old == "map" else old
	if old == "unreadable":
		first = "user://table_same_biome_unreadable.png"
		FileAccess.open(first, FileAccess.WRITE).store_string("no picture")
	var heard: Array = []
	var table := _standing("", heard)
	var library := AskedLibrary.new()
	table.add_child(library)
	table._biome_library = library
	table.set_biome("temperate_grassland")
	if in_time:   # its picture is being prepared when the player chooses again
		library.answered.emit(1, first)
	table.set_biome("arid_desert")
	table.set_biome("temperate_grassland")
	assert_int(library.asked).is_equal(3)
	library.answered.emit(1, first)
	library.answered.emit(2, "")
	while not table._battlemap_jobs.is_empty():
		await get_tree().process_frame
	await get_tree().process_frame
	assert_array(heard).is_empty()
	assert_bool(table.ground_settled()).is_false()
	table.set_biome("temperate_grassland")   # what each sync pushes: it is being fetched already
	assert_int(library.asked).is_equal(3)
	library.answered.emit(3, path)
	await _until_told(heard, 1)
	_gone(path)
	if first != "":
		_gone(first)
	assert_array(heard).is_equal([["temperate_grassland", true]])
	assert_bool(table.ground_settled()).is_true()
	assert_that(_ground(table)).is_equal(Color.RED)
