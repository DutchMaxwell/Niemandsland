extends GdUnitTestSuite
## A figure may bring its own one-channel gloss (roughness) map. With one, the figure keeps that map
## with roughness 1.0 and metallic 0; without one it stays exactly the matt material of today. The
## manifest role is fetched and handed over in both forms, a broken/missing gloss blob never drops the
## figure to the legacy GLB (it stays matt with its colour/normal maps), and a missing blob is logged
## once in a developer build.

const Ctex := preload("res://scripts/ctex_loader.gd")


class LineLogger extends Logger:
	var warnings: Array[String] = []

	func _log_error(_fn: String, _file: String, _line: int, code: String, reason: String, _editor: bool,
			kind: int, _stack: Array) -> void:
		if kind == Logger.ERROR_TYPE_WARNING:
			warnings.append(reason if not reason.is_empty() else code)


class FakeCache extends "res://scripts/asset_download_manager.gd":
	var present: Dictionary = {}

	func is_cached(sha256: String) -> bool:
		return present.has(sha256)

	func cache_path(sha256: String) -> String:
		return "user://ctex_gloss_fake_%s.%s" % [sha256, file_extension]


var _temp: Array[String] = []
var _seq := 0


func after_test() -> void:
	for path in _temp:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_temp.clear()
	_seq = 0


func _copy_ctex(tag: String, skip := 0) -> String:
	var dir := "res://.godot/imported"
	var seen := 0
	for f in DirAccess.get_files_at(dir):
		if not str(f).ends_with(".ctex"):
			continue
		if seen < skip:
			seen += 1
			continue
		var bytes := FileAccess.get_file_as_bytes(dir.path_join(str(f)))
		if bytes.is_empty():
			continue
		_seq += 1
		var path := "user://ctex_gloss_%s_%d_%d.ctex" % [tag, _seq, Time.get_ticks_usec()]
		var out := FileAccess.open(path, FileAccess.WRITE)
		if out == null:
			continue
		out.store_buffer(bytes)
		out.close()
		_temp.append(path)
		return path
	return ""


func _figure(tint := Color.WHITE) -> Node3D:
	var root: Node3D = auto_free(Node3D.new())
	add_child(root)
	var mesh := MeshInstance3D.new()
	mesh.name = "body"
	mesh.mesh = BoxMesh.new()
	var base := StandardMaterial3D.new()
	base.albedo_color = tint
	mesh.mesh.surface_set_material(0, base)
	root.add_child(mesh)
	return root


func _two_surface_figure() -> Node3D:
	var root: Node3D = auto_free(Node3D.new())
	add_child(root)
	for i in 2:
		var mesh := MeshInstance3D.new()
		mesh.name = "body%d" % i
		mesh.mesh = BoxMesh.new()
		mesh.mesh.surface_set_material(0, StandardMaterial3D.new())
		root.add_child(mesh)
	return root


func _apply_gloss(fig: Node3D, albedo_path: String, gloss_path := "") -> void:
	if gloss_path.is_empty():
		Ctex.apply_to_mesh(fig, albedo_path)
	else:
		var loader = Ctex.new()
		loader.call("apply_to_mesh", fig, albedo_path, "", "", false, gloss_path)


func _brighten(fig: Node3D) -> void:
	var mgr: OPRArmyManager = auto_free(OPRArmyManager.new())
	mgr._brighten_ctex_materials(fig)


func _material(fig: Node3D, node_name := "body") -> StandardMaterial3D:
	var mesh := fig.get_node(node_name) as MeshInstance3D
	return mesh.get_active_material(0) as StandardMaterial3D


func _assert_matt(mat: StandardMaterial3D, message: String, albedo: Texture2D = null) -> void:
	if albedo != null:
		assert_bool(mat.albedo_texture == albedo).override_failure_message(message + ": missing colour map").is_true()
	assert_object(mat.roughness_texture).override_failure_message(message + ": kept a roughness map").is_null()
	assert_float(mat.roughness).override_failure_message(message + ": roughness is not today's 0.7").is_equal_approx(0.7, 0.0001)
	assert_float(mat.metallic).override_failure_message(message + ": metallic is not 0").is_equal_approx(0.0, 0.0001)
	assert_object(mat.metallic_texture).override_failure_message(message + ": kept a metallic map").is_null()
	assert_bool(mat.has_meta("ctex_gloss")).override_failure_message(message + ": carries the gloss mark").is_false()


# (a) entry with gloss ends with that texture, roughness 1.0, metallic 0
func test_a_gloss_map_is_kept_with_roughness_one_and_no_metal() -> void:
	var albedo_path := _copy_ctex("alb")
	var gloss_path := _copy_ctex("gloss", 1)
	assert_str(albedo_path).override_failure_message("fixture: no imported .ctex for albedo").is_not_empty()
	assert_str(gloss_path).override_failure_message("fixture: no imported .ctex for gloss").is_not_empty()
	var albedo := Ctex.load_ctex(albedo_path)
	var gloss := Ctex.load_ctex(gloss_path)
	assert_object(albedo).is_not_null()
	assert_object(gloss).is_not_null()
	var fig := _figure()
	_apply_gloss(fig, albedo_path, gloss_path)
	_brighten(fig)
	var mat := _material(fig)
	assert_bool(mat.albedo_texture == albedo).is_true()
	assert_bool(mat.roughness_texture == gloss).override_failure_message("the gloss texture was not kept").is_true()
	assert_float(mat.roughness).override_failure_message("gloss must drive roughness at factor 1.0").is_equal_approx(1.0, 0.0001)
	assert_float(mat.metallic).override_failure_message("gloss must stay non-metallic").is_equal_approx(0.0, 0.0001)
	assert_object(mat.metallic_texture).is_null()
	assert_int(mat.roughness_texture_channel).is_equal(BaseMaterial3D.TEXTURE_CHANNEL_RED)


# (b) the same entry without gloss is byte for byte today's matt material
func test_an_entry_without_gloss_is_the_same_matt_material_as_today() -> void:
	var albedo_path := _copy_ctex("matt")
	var albedo := Ctex.load_ctex(albedo_path)
	assert_object(albedo).is_not_null()
	var fig := _figure()
	_apply_gloss(fig, albedo_path)
	_brighten(fig)
	var mat := _material(fig)
	_assert_matt(mat, "matt entry", albedo)
	assert_int(mat.texture_filter).is_equal(BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC)


# (c) per-surface form: one surface with gloss, one without
func test_per_surface_gloss_marks_only_its_own_surface() -> void:
	var albedo_path := _copy_ctex("multi_alb")
	var gloss_path := _copy_ctex("multi_gloss", 1)
	var gloss := Ctex.load_ctex(gloss_path)
	assert_object(gloss).is_not_null()
	var fig := _two_surface_figure()
	Ctex.apply_materials_to_mesh(fig, [
		{"surface": 0, "albedo": albedo_path, "gloss": gloss_path},
		{"surface": 1, "albedo": albedo_path},
	])
	_brighten(fig)
	var with_gloss := _material(fig, "body0")
	var matt := _material(fig, "body1")
	assert_bool(with_gloss.roughness_texture == gloss).override_failure_message("surface 0 lost its gloss").is_true()
	assert_float(with_gloss.roughness).is_equal_approx(1.0, 0.0001)
	assert_float(with_gloss.metallic).is_equal_approx(0.0, 0.0001)
	_assert_matt(matt, "surface 1 without gloss")


# (d) two figures with the same colour texture keep two materials (gloss mark not lost/leaked)
func test_gloss_and_matt_figures_sharing_a_colour_texture_get_two_materials() -> void:
	var albedo_path := _copy_ctex("share_alb")
	var gloss_path := _copy_ctex("share_gloss", 1)
	var gloss := Ctex.load_ctex(gloss_path)
	assert_object(gloss).is_not_null()
	var matt_first := _figure()
	var gloss_second := _figure()
	var matt_again := _figure()
	var gloss_again := _figure()
	_apply_gloss(matt_first, albedo_path)
	_apply_gloss(gloss_second, albedo_path, gloss_path)
	_apply_gloss(matt_again, albedo_path)
	_apply_gloss(gloss_again, albedo_path, gloss_path)
	_brighten(matt_first)
	_brighten(gloss_second)
	_brighten(matt_again)
	_brighten(gloss_again)
	var matt := _material(matt_first)
	var gloss_mat := _material(gloss_second)
	assert_bool(matt != gloss_mat).override_failure_message("a gloss and a matt figure shared one material").is_true()
	_assert_matt(matt, "matt figure")
	assert_bool(gloss_mat.roughness_texture == gloss).override_failure_message("gloss figure lost its map").is_true()
	assert_float(gloss_mat.roughness).is_equal_approx(1.0, 0.0001)
	assert_bool(_material(matt_again) == matt).override_failure_message("two matt figures did not share").is_true()
	assert_bool(_material(gloss_again) == gloss_mat).override_failure_message("two gloss figures did not share").is_true()


# (e) missing gloss blob: matt as today, colour stays, one developer log line
func test_a_missing_gloss_blob_stays_matt_with_colour_and_logs_once() -> void:
	var albedo_path := _copy_ctex("missing_alb")
	var albedo := Ctex.load_ctex(albedo_path)
	assert_object(albedo).is_not_null()
	var missing := "user://ctex_gloss_missing_%d.ctex" % Time.get_ticks_usec()
	var logger := LineLogger.new()
	OS.add_logger(logger)
	var first := _figure()
	var second := _figure()
	_apply_gloss(first, albedo_path, missing)
	_apply_gloss(second, albedo_path, missing)
	OS.remove_logger(logger)
	_brighten(first)
	_brighten(second)
	_assert_matt(_material(first), "missing gloss figure 1", albedo)
	_assert_matt(_material(second), "missing gloss figure 2", albedo)
	var mentions := logger.warnings.filter(func(line: String) -> bool: return line.contains(missing))
	if OS.is_debug_build():
		assert_int(mentions.size()).override_failure_message("developer log lines for one missing gloss: %s" % [mentions]).is_equal(1)
	else:
		assert_int(mentions.size()).override_failure_message("a release build logged the missing gloss").is_equal(0)


# manifest role + optional missing gloss must not drop the ctex block to the legacy GLB
func test_manifest_fetches_and_returns_gloss_and_a_missing_gloss_keeps_ctex_paths() -> void:
	assert_bool(ModelLibrary.CTEX_ACTIVE_TEXTURE_ROLES.has("gloss")).override_failure_message("gloss is not an active ctex role").is_true()
	var single := {"mesh": {"sha256": "m"}, "textures": {
		"albedo": {"sha256": "a", "url": "a.ctex"},
		"gloss": {"sha256": "g", "url": "g.ctex"},
	}}
	assert_int(ModelLibrary._ctex_texture_blobs(single).size()).override_failure_message("the single form did not queue its gloss blob").is_equal(2)
	var multi := {"mesh": {"sha256": "m"}, "materials": [
		{"surface": 0, "albedo": {"sha256": "a0"}, "gloss": {"sha256": "g0"}},
		{"surface": 1, "albedo": {"sha256": "a1"}, "normal": {"sha256": "n1"}},
	]}
	assert_int(ModelLibrary._ctex_texture_blobs(multi).size()).override_failure_message("the per-surface form did not queue its gloss blob").is_equal(4)
	var lib: ModelLibrary = auto_free(ModelLibrary.new())
	var mesh_cache: FakeCache = auto_free(FakeCache.new())
	var tex_cache: FakeCache = auto_free(FakeCache.new())
	mesh_cache.present["m"] = true
	for sha in ["a", "g", "a0", "g0", "a1", "n1"]:
		tex_cache.present[sha] = true
	lib._downloader = mesh_cache
	lib._ctex_tex = tex_cache
	var paths := lib._ctex_paths_if_cached(single)
	assert_bool(paths.has("gloss")).override_failure_message("a cached gloss path was not handed over").is_true()
	tex_cache.present.erase("g")
	tex_cache.present.erase("g0")
	paths = lib._ctex_paths_if_cached(single)
	assert_str(str(paths.get("albedo", ""))).override_failure_message("missing gloss dropped the ctex albedo path").is_not_empty()
	assert_bool(paths.has("gloss")).override_failure_message("an uncached gloss path leaked out").is_false()
	var multi_paths := lib._ctex_paths_if_cached(multi)
	var surfaces: Array = multi_paths.get("materials", [])
	assert_int(surfaces.size()).is_equal(2)
	assert_str(str((surfaces[0] as Dictionary).get("albedo", ""))).override_failure_message("missing surface gloss dropped that surface").is_not_empty()
	assert_bool((surfaces[0] as Dictionary).has("gloss")).is_false()
	assert_bool((surfaces[1] as Dictionary).has("normal")).is_true()
