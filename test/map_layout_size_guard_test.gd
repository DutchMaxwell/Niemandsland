extends GdUnitTestSuite
## The map tool's Load refuses a layout file made for another table size, as the table setup's load_file does. Before, the
## in-game editor took the FILE's table size, so a 6 x 4 map loaded on a 4 x 4 table drew its terrain cells and deployment
## zones 6 x 4 wide, hanging off the table (the overlay is sized by layout_updated's table size), while the table stayed 4 x 4.

const SETUP := "res://scripts/setup_layout.gd"
const MAP_6X4 := "res://test/fixtures/setup_layout/three_pieces_6x4.json"


func _editor(feet: Vector2) -> Node:
	var layout: Node = auto_free((load(SETUP) as GDScript).new())
	add_child(layout)
	layout.call("set_table", feet, "gf")
	return layout.get("editor")


func test_a_layout_for_another_table_size_is_refused_and_the_table_size_stays() -> void:
	var editor := _editor(Vector2(4, 4))
	var sizes: Array[Vector2] = []
	editor.layout_updated.connect(func(_c: Dictionary, ts: Vector2, _r: float, _w: Array, _p: Array) -> void: sizes.append(ts))
	assert_bool(editor.load_layout(MAP_6X4)).override_failure_message("a 6 x 4 map loaded onto a 4 x 4 table").is_false()
	assert_object(editor.table_size_feet).is_equal(Vector2(4, 4))
	assert_int((editor.placed_pieces as Array).size()).is_equal(0)
	for ts in sizes:
		assert_object(ts).override_failure_message("the overlay was told a %s table" % ts).is_equal(Vector2(4, 4))


func test_a_layout_for_the_same_table_size_still_loads() -> void:
	var editor := _editor(Vector2(6, 4))
	assert_bool(editor.load_layout(MAP_6X4)).is_true()
	assert_object(editor.table_size_feet).is_equal(Vector2(6, 4))
	assert_int((editor.placed_pieces as Array).size()).is_greater(0)
