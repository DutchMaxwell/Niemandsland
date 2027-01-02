extends GdUnitTestSuite
## Every window that scrolls down keeps the space of its bar free. A bar that takes its space only while it shows changes the width of the
## lines beside it: a line wraps, the lines no longer fit, without the bar they fit again, and so on within one frame, until the engine's
## message queue is full and the game ends. Code says it with `HouseStyle.scroll_down`, a scene with `vertical_scroll_mode = 4`.

const RESERVE := "vertical_scroll_mode = %d" % ScrollContainer.SCROLL_MODE_RESERVE
## The helper's own script builds no window.
const HELPER := "HouseStyle.scroll_down("


## Every file below `dir` with the ending `ending`.
func _files(dir: String, ending: String) -> Array[String]:
	var found: Array[String] = []
	for file: String in DirAccess.get_files_at(dir):
		if file.ends_with(ending):
			found.append(dir.path_join(file))
	for below: String in DirAccess.get_directories_at(dir):
		found.append_array(_files(dir.path_join(below), ending))
	return found


## The windows of a script that do not keep the bar's space: each one built has to go through the helper.
static func open_in_script(text: String) -> int:
	return text.count("ScrollContainer.new()") - text.count(HELPER)


## The names of a scene's scrolling windows that do not keep the bar's space.
static func open_in_scene(text: String) -> Array[String]:
	var open: Array[String] = []
	for block: String in text.split("\n[").slice(1):
		if block.contains('type="ScrollContainer"') and not block.contains("\n" + RESERVE + "\n"):
			open.append(block.get_slice('"', 1))
	return open


func test_every_scrolling_window_keeps_the_space_of_its_bar() -> void:
	var windows := 0
	var open := []
	for path: String in _files("res://scripts", ".gd"):
		var text := FileAccess.get_file_as_string(path)
		windows += text.count("ScrollContainer.new()")
		if open_in_script(text) > 0:
			open.append(path)
	for path: String in _files("res://scenes", ".tscn"):
		var text := FileAccess.get_file_as_string(path)
		windows += text.count('type="ScrollContainer"')
		for window: String in open_in_scene(text):
			open.append("%s: %s" % [path, window])
	assert_int(windows).override_failure_message("the walk found no windows, so it proves nothing").is_greater(20)
	assert_array(open).override_failure_message("these windows scroll beside a bar that comes and goes (HouseStyle.scroll_down): %s"
		% [open]).is_empty()


func test_the_walk_sees_a_window_that_forgets_the_bar() -> void:
	assert_int(open_in_script("	var list := ScrollContainer.new()\n	add_child(list)\n")).is_equal(1)
	assert_int(open_in_script("	var list := ScrollContainer.new()\n	HouseStyle.scroll_down(list)\n")).is_equal(0)
	var scene := '[gd_scene format=3]\n\n[node name="List" type="ScrollContainer"]\nhorizontal_scroll_mode = 0\n%s\n[node name="Rows" type="VBoxContainer" parent="."]\n'
	assert_array(open_in_scene(scene % "")).is_equal(["List"])
	assert_array(open_in_scene(scene % (RESERVE + "\n"))).is_empty()
