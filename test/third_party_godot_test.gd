extends GdUnitTestSuite
## THIRD_PARTY_GODOT.txt ships in every release zip as the notice of the embedded Godot runtime. It must be
## exactly what the engine the tests run on reports, so an engine upgrade cannot leave a stale notice behind.

const Licences := preload("res://tools/godot_licences.gd")
const FILE := "res://THIRD_PARTY_GODOT.txt"


func test_the_committed_godot_notice_matches_the_running_engine() -> void:
	assert_bool(FileAccess.file_exists(FILE)).override_failure_message(
		"%s is missing; run tools/godot_licences.gd (see its header)" % FILE).is_true()
	var committed := FileAccess.get_file_as_string(FILE)
	assert_str(committed).override_failure_message(
		"%s is stale for this engine; regenerate it with tools/godot_licences.gd" % FILE).is_equal(Licences.render())


func test_the_notice_names_the_engine_licence_and_its_third_party_texts() -> void:
	var text := Licences.render()
	assert_str(text).contains("== Godot Engine licence ==")
	assert_str(text).contains(Engine.get_license_text().strip_edges())
	for id in Engine.get_license_info().keys():
		assert_str(text).contains("--- %s ---" % str(id))
