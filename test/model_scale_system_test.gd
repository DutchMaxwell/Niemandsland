extends GdUnitTestSuite
## The same sculpt has the same size in every game system. The skirmish books (Grimdark Future: Firefight, Age of
## Fantasy: Skirmish) rate a model's Tough three times its Grimdark Future / Age of Fantasy rating, so the model fit's
## Tough growth (1.05^(Tough/3)) drew the same shared model about 20 % taller in Firefight than in Grimdark Future.
## The fit now uses the system-independent visual Tough. Made-up fixture units only: no army-book data.

const FACTION := "fixture_sculpts"
const SCULPT := "fixture walker"
const SHA := "fixture_scale_same_sculpt_every_system"

var _lib: ModelLibrary
var _manager: OPRArmyManager
var _api: OPRApiClient
var _glb := ""


func before_test() -> void:
	_lib = ModelLibrary.new()
	add_child(_lib)
	auto_free(_lib)
	_lib.apply_manifest_text(JSON.stringify({"version": 1, "base_url": "",
		"models": {"%s/%s" % [FACTION, SCULPT]: {"url": "w.glb", "sha256": SHA, "size": 1}}}))
	_glb = _lib._downloader.cache_path(SHA)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_glb.get_base_dir()))
	# A plain 20 x 40 x 20 mm block standing on its feet: tall enough that the height target, not the footprint
	# cap, decides the scale on a 60 mm base.
	var root := Node3D.new()
	root.name = "FixtureSculpt"
	var hull := MeshInstance3D.new()
	hull.name = "Hull"
	var box := BoxMesh.new()
	box.size = Vector3(0.02, 0.04, 0.02)
	hull.mesh = box
	hull.position.y = 0.02
	root.add_child(hull)
	hull.owner = root
	var state := GLTFState.new()
	var doc := GLTFDocument.new()
	doc.append_from_scene(root, state)
	doc.write_to_filesystem(state, _glb)
	root.free()
	_manager = auto_free(OPRArmyManager.new())
	_manager.model_library = _lib
	_api = auto_free(OPRApiClient.new())


func after_test() -> void:
	if FileAccess.file_exists(_glb):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_glb))


func _height_mm(tough: int, system: String, respawn := false) -> float:
	var rules: Array = ["Tough(%d)" % tough] if tough > 0 else []
	var unit := _api._parse_tts_unit({"name": "Fixture Walker", "size": 1, "rules": rules,
		"bases": {"round": "60"}}, system)
	var model: Node3D
	if respawn:
		# The save / multiplayer path: rebuilt from the game unit's properties, as save_manager does.
		var props: Dictionary = EquipmentDistributor.create_from_opr_unit(unit, [] as Array[Node3D], 1).unit_properties
		props["faction_folder"] = FACTION
		model = _manager.create_model_from_properties(props, 0, SCULPT)
	else:
		model = _manager._create_unit_model(unit, Color.WHITE, "", FACTION)
	add_child(model)
	auto_free(model)
	var hull := model.find_child("Hull", true, false) as MeshInstance3D
	assert_object(hull).override_failure_message("no sculpt spawned for %s Tough(%d)" % [system, tough]).is_not_null()
	if hull == null:
		return 0.0
	return (hull.global_transform * hull.mesh.get_aabb()).size.y * 1000.0


func _assert_same_height(parent_tough: int, parent_system: String, small_tough: int, small_system: String, respawn := false) -> void:
	var parent := _height_mm(parent_tough, parent_system, respawn)
	var small := _height_mm(small_tough, small_system, respawn)
	assert_float(parent).is_greater(0.0)
	assert_float(small).override_failure_message("%s Tough(%d) is %.2f mm tall, %s Tough(%d) %.2f mm (ratio %.4f)" % [
		small_system, small_tough, small, parent_system, parent_tough, parent, small / maxf(parent, 0.001)]) \
		.is_equal_approx(parent, 0.01)


func test_grimdark_tough_6_and_firefight_tough_18_draw_the_same_height() -> void:
	_assert_same_height(6, "gf", 18, "gff")


func test_grimdark_tough_3_and_firefight_tough_9_draw_the_same_height() -> void:
	_assert_same_height(3, "gf", 9, "gff")


func test_no_tough_and_firefight_tough_3_draw_the_same_height() -> void:
	_assert_same_height(0, "gf", 3, "gff")


func test_age_of_fantasy_and_skirmish_draw_the_same_height() -> void:
	_assert_same_height(6, "aof", 18, "aofs")
	_assert_same_height(3, "aof", 9, "aofs")


func test_a_saved_or_synced_model_is_rebuilt_at_the_same_height() -> void:
	_assert_same_height(6, "gf", 18, "gff", true)
	_assert_same_height(6, "aof", 18, "aofs", true)
	assert_float(_height_mm(18, "gff", true)).is_equal_approx(_height_mm(18, "gff"), 0.01)


func test_the_parent_systems_keep_their_tough_growth() -> void:
	# Grimdark Future Tough(6) stays 1.05^2 taller than no Tough: only the skirmish ratings are converted.
	assert_float(_height_mm(6, "gf") / _height_mm(0, "gf")).is_equal_approx(1.1025, 0.0005)
	assert_float(_height_mm(6, "aof") / _height_mm(0, "aof")).is_equal_approx(1.1025, 0.0005)


func test_visual_tough_converts_only_the_skirmish_ratings() -> void:
	# Called by name so that a tree without visual_tough fails this case alone instead of the whole suite's parse.
	var cases := [[18, "gff", 6], [9, "aofs", 3], [3, "gff", 0], [12, "gf", 12], [6, "aofr", 6], [6, "", 6]]
	assert_bool(_manager.has_method("visual_tough")).override_failure_message("OPRArmyManager has no visual_tough").is_true()
	if not _manager.has_method("visual_tough"):
		return
	for c: Array in cases:
		assert_int(int(_manager.call("visual_tough", c[0], c[1]))) \
			.override_failure_message("visual_tough(%d, '%s')" % [c[0], c[1]]).is_equal(c[2])
