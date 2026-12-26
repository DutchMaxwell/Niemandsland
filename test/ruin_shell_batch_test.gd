extends GdUnitTestSuite
## A ruin shell wall draws one mesh per material, not one MeshInstance3D per face (a wall with window reveals
## had 36 faces = 36 draw calls), and the batched faces keep their exact place and texels: each face is the
## QuadMesh it used to be, moved by the transform its node had, with the panel's UV transform baked into UV.
## The batch class is loaded at run time so the draw-call test also runs (red) on a tree without it.

const OverlayScript = preload("res://scripts/terrain_overlay.gd")
const BATCH_PATH := "res://scripts/ruin_shell_batch.gd"


## A RuinsLibrary with every panel "cached" and one small opaque texture per panel name (no network, no cache).
class StubRuins extends RuinsLibrary:
	var textures := {}

	func all_panels_cached(_theme_prefix: String = "") -> bool:
		return true

	func get_texture(panel: String) -> Texture2D:
		if not textures.has(panel):
			var image := Image.create(16, 16, false, Image.FORMAT_RGBA8)
			image.fill(Color(0.5, 0.45, 0.4, 1.0))
			textures[panel] = ImageTexture.create_from_image(image)
		return textures[panel]


func _shell_wall() -> StaticBody3D:
	var overlay: Node3D = auto_free(OverlayScript.new())   # never in the tree: _ready() would build a real library
	var lib := StubRuins.new()
	overlay._ruins_library = lib
	auto_free(lib)
	var seg := {"edge_cell": Vector2i(4, 4), "edge_side": 0, "role": "crumble_a", "length_inches": 3.0}
	var body: StaticBody3D = overlay._create_shell_wall(seg, 3.0, true, true)
	auto_free(body)
	return body


func _meshes(body: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for child in body.get_children():
		if child is MeshInstance3D:
			out.append(child)
	return out


func test_a_shell_wall_draws_one_mesh_per_material() -> void:
	var meshes := _meshes(_shell_wall())
	var materials := {}
	var faces := 0
	for mi in meshes:
		materials[mi.material_override] = true
		faces += (mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 4
	# Two front faces in the crumble panel; the top cap and both free end faces in the solid cap stone.
	assert_int(faces).is_equal(5)
	assert_int(materials.size()).is_equal(2)
	assert_int(meshes.size()).is_equal(materials.size())


func test_a_panel_face_keeps_its_place_and_bakes_its_uv_transform() -> void:
	var batch_script: GDScript = load(BATCH_PATH)
	assert_object(batch_script).is_not_null()
	var base := StandardMaterial3D.new()
	var mat := StandardMaterial3D.new()
	mat.uv1_scale = Vector3(-0.25, 1.0, 1.0)   # a mirrored quarter slice of the panel
	mat.uv1_offset = Vector3(0.75, 0.0, 0.0)
	mat.set_meta(batch_script.BASE_META, base)
	var size := Vector2(0.0762, 0.0102)
	var pos := Vector3(0.012, 0.031, -0.004)
	var rot := Vector3(-PI / 2.0, 0.3, 0.0)
	var batch = batch_script.new()
	batch.add_quad(size, pos, rot, mat)
	var parent: Node3D = auto_free(Node3D.new())
	batch.build(parent)
	var meshes := _meshes(parent)
	assert_int(meshes.size()).is_equal(1)
	assert_object(meshes[0].material_override).is_same(base)
	assert_bool(meshes[0].mesh.has_meta(batch_script.FACE_UV2_META)).is_true()
	# The reference: the face as its own node, as the wall built it before.
	var node: Node3D = auto_free(Node3D.new())
	node.position = pos
	node.rotation = rot
	var quad := QuadMesh.new()
	quad.size = size
	var want := quad.get_mesh_arrays()
	var got: Array = meshes[0].mesh.surface_get_arrays(0)
	assert_int((got[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()).is_equal((want[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
	assert_array(got[Mesh.ARRAY_INDEX]).is_equal(want[Mesh.ARRAY_INDEX])
	for i in (want[Mesh.ARRAY_VERTEX] as PackedVector3Array).size():
		var uv: Vector2 = want[Mesh.ARRAY_TEX_UV][i]
		assert_vector(got[Mesh.ARRAY_VERTEX][i]).is_equal_approx(node.transform * want[Mesh.ARRAY_VERTEX][i], Vector3.ONE * 1e-7)
		# A mesh stores normals compressed (16-bit octahedral), the face's own QuadMesh too: compare at that step.
		assert_vector(got[Mesh.ARRAY_NORMAL][i]).is_equal_approx(node.transform.basis * want[Mesh.ARRAY_NORMAL][i], Vector3.ONE * 1e-4)
		assert_vector(got[Mesh.ARRAY_TEX_UV][i]).is_equal_approx(Vector2(0.75 - 0.25 * uv.x, uv.y), Vector2.ONE * 1e-7)
		assert_vector(got[Mesh.ARRAY_TEX_UV2][i]).is_equal(uv)
		assert_float(got[Mesh.ARRAY_TANGENT][i * 4 + 3]).is_equal(want[Mesh.ARRAY_TANGENT][i * 4 + 3])


func test_a_face_without_a_base_keeps_its_material_and_uv() -> void:
	var batch_script: GDScript = load(BATCH_PATH)
	assert_object(batch_script).is_not_null()
	var mat := StandardMaterial3D.new()   # e.g. the triplanar fallback stone: no base, nothing to bake
	mat.uv1_scale = Vector3(2.0, 2.0, 2.0)
	var batch = batch_script.new()
	batch.add_quad(Vector2(0.05, 0.05), Vector3.ZERO, Vector3.ZERO, mat)
	batch.add_quad(Vector2(0.05, 0.05), Vector3(0.0, 0.0, 0.01), Vector3.ZERO, mat)
	var parent: Node3D = auto_free(Node3D.new())
	batch.build(parent)
	var meshes := _meshes(parent)
	assert_int(meshes.size()).is_equal(1)
	assert_object(meshes[0].material_override).is_same(mat)
	var got: Array = meshes[0].mesh.surface_get_arrays(0)
	assert_array(got[Mesh.ARRAY_TEX_UV]).is_equal(got[Mesh.ARRAY_TEX_UV2])
	assert_int((got[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()).is_equal(8)


## A mesh answers from the graphics card, and beside another program that keeps the card busy each answer waits. The faces
## of a wall are plain rectangles: nothing here may ask a mesh for its own points. (Headless has no card to wait for, so
## this reads the source; that the faces are the engine's own rectangles is the test above.)
func test_a_face_is_laid_without_asking_a_mesh_for_its_points() -> void:
	var source := (load(BATCH_PATH) as GDScript).source_code
	for call_name in ["get_mesh_arrays", "surface_get_arrays", "get_faces", "create_trimesh_shape"]:
		assert_str(source).not_contains(call_name)
