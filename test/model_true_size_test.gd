extends GdUnitTestSuite
## A figure whose manifest entry says `true_size` was built in real millimetres (rider, crew and beast in one mesh):
## it is drawn 1:1 on every base and in every game system. Without the field the base fit stays as it was.
## Made-up fixture units only: no army-book data.

const FACTION := "fixture_true"
const BUILT := "fixture cannon"
const FITTED := "fixture wagon"
const SHA := "fixture_true_size_cannon"
const RIDER_MM := 32.0

var _lib: ModelLibrary
var _manager: OPRArmyManager
var _api: OPRApiClient
var _glb := ""


func before_test() -> void:
	_lib = ModelLibrary.new()
	add_child(_lib)
	auto_free(_lib)
	var entry := {"url": "c.glb", "sha256": SHA, "size": 1}
	_lib.apply_manifest_text(JSON.stringify({"version": 1, "base_url": "", "models": {
		"%s/%s" % [FACTION, BUILT]: entry.merged({"true_size": true}),
		"%s/%s" % [FACTION, FITTED]: entry}}))
	_glb = _lib._downloader.cache_path(SHA)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_glb.get_base_dir()))
	# One `body` 40 x 36 x 90 mm: a 36 mm long hull and, on it, a 10 x 32 x 10 mm crew figure of foot size.
	var root := Node3D.new()
	root.name = "FixtureCannon"
	var body := Node3D.new()
	body.name = "body"
	root.add_child(body)
	body.owner = root
	for part: Array in [["Hull", Vector3(0.04, 0.004, 0.09), 0.002], ["Crew", Vector3(0.01, RIDER_MM * 0.001, 0.01), 0.02]]:
		var mesh := MeshInstance3D.new()
		mesh.name = part[0]
		var box := BoxMesh.new()
		box.size = part[1]
		mesh.mesh = box
		mesh.position.y = part[2]
		body.add_child(mesh)
		mesh.owner = root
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


## The crew figure's height on the table in mm, imported or rebuilt from the unit's properties (save, join, copy).
func _crew_mm(unit_name: String, base: String, system: String, respawn: bool) -> float:
	var unit := _api._parse_tts_unit({"name": unit_name.capitalize(), "size": 1, "rules": ["Tough(12)"],
		"bases": {"round": base, "square": base}}, system)
	var model: Node3D
	if respawn:
		var props: Dictionary = EquipmentDistributor.create_from_opr_unit(unit, [] as Array[Node3D], 1).unit_properties
		props["faction_folder"] = FACTION
		model = _manager.create_model_from_properties(props, 0, unit_name)
	else:
		model = _manager._create_unit_model(unit, Color.WHITE, "", FACTION)
	add_child(model)
	auto_free(model)
	var crew := model.find_child("Crew", true, false) as MeshInstance3D
	assert_object(crew).override_failure_message("no figure spawned for %s on %s" % [unit_name, base]).is_not_null()
	if crew == null:
		return 0.0
	return (crew.global_transform * crew.mesh.get_aabb()).size.y * 1000.0


func test_a_true_size_figure_is_drawn_as_built(
	base: String, system: String,
	# gdlint: ignore=unused-argument
	test_parameters := [["120x92", "aof"], ["150x100", "aofr"], ["60x35", "gf"], ["50x25", "aofr"]]
) -> void:
	for respawn: bool in [false, true]:
		assert_float(_crew_mm(BUILT, base, system, respawn)) \
			.override_failure_message("%s on %s, rebuilt %s: %.3f mm" % [system, base, respawn, _crew_mm(BUILT, base, system, respawn)]) \
			.is_equal_approx(RIDER_MM, 0.01)


## The crew heights in mm this fixture had before the field existed (Tough and the base stretch included).
func test_a_figure_without_the_field_is_fitted_as_before(
	base: String, system: String, crew_mm: float,
	# gdlint: ignore=unused-argument
	test_parameters := [["120x92", "aof", 42.667], ["150x100", "aofr", 53.333], ["60x35", "gf", 21.333], ["50x25", "aofr", 17.778]]
) -> void:
	assert_float(_crew_mm(FITTED, base, system, false)).is_equal_approx(crew_mm, 0.001)


func test_fit_scale_still_multiplies_a_true_size_figure() -> void:
	_lib.apply_manifest_text(JSON.stringify({"version": 1, "base_url": "", "models": {
		"%s/%s" % [FACTION, BUILT]: {"url": "c.glb", "sha256": SHA, "size": 1, "true_size": true, "fit_scale": 0.5}}}))
	assert_float(_crew_mm(BUILT, "120x92", "aof", false)).is_equal_approx(RIDER_MM * 0.5, 0.01)


func test_only_a_true_boolean_marks_a_figure() -> void:
	# Called by name so that a tree without true_size fails this case alone instead of the whole suite's parse.
	assert_bool(_lib.has_method("true_size")).override_failure_message("ModelLibrary has no true_size").is_true()
	if not _lib.has_method("true_size"):
		return
	for value: Variant in ["true", 1, 0.0, null, {}, false]:
		_lib.apply_manifest_text(JSON.stringify({"version": 1, "base_url": "", "models": {
			"%s/%s" % [FACTION, BUILT]: {"url": "c.glb", "sha256": SHA, "size": 1, "true_size": value}}}))
		assert_bool(_lib.call("true_size", FACTION, BUILT)).override_failure_message("true_size: %s" % [value]).is_false()
