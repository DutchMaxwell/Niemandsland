extends GdUnitTestSuite
## Reference vegetation must remain visual: saved forest members and selection colliders
## survive dressing, while replacement trees and young growth travel with their movable base.

const Forest = preload("res://scripts/visual/reference_biome_forest.gd")
const Overlay = preload("res://scripts/terrain_overlay.gd")

class Library extends RefCounted:
	var scene: PackedScene
	var requested: Array[String] = []
	func get_model_scene(key: String) -> PackedScene:
		requested.append(key)
		return scene

class OverlayFixture extends Node3D:
	var _trees_library: Library
	func _model_space_aabb(node: Node3D) -> AABB:
		return Overlay._model_space_aabb(node)

class MainFixture extends Node:
	var terrain_overlay: OverlayFixture

class PresentationFixture extends Node3D:
	var _ground := ShaderMaterial.new()


func test_movable_forest_keeps_saved_members_and_colliders() -> void:
	for biome in ["frozen_tundra", "arid_desert", "volcanic_ash", "alien_jungle"]:
		var main: MainFixture = auto_free(MainFixture.new())
		var overlay: OverlayFixture = auto_free(OverlayFixture.new())
		main.terrain_overlay = overlay
		overlay._trees_library = Library.new()
		var source := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		if biome == "volcanic_ash":
			mesh.size = Vector3(0.13, 1.0, 0.12)  # Proportions of the first volcanic model.
		source.mesh = mesh
		var source_material := StandardMaterial3D.new()
		var image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
		image.fill(Color.DARK_GREEN)
		source_material.albedo_texture = ImageTexture.create_from_image(image)
		source.mesh.material = source_material
		var packed := PackedScene.new()
		packed.pack(source)
		source.free()
		overlay._trees_library.scene = packed
		var presentation: PresentationFixture = auto_free(PresentationFixture.new())
		presentation._ground.shader = preload("res://shaders/visual/reference_ground.gdshader")
		var forest: Node3D = auto_free(Forest.new())
		add_child(forest)
		forest._main = main
		forest._presentation = presentation
		forest._biome = biome
		forest._rng.seed = 210921
		var group: TerrainGroupBase = auto_free(TerrainGroupBase.new())
		group.configure("forest_large", TerrainGroupBase.KIND_FOREST, Vector2(12, 10))
		add_child(group)
		group.build(12345, null)
		group.biome_prefix = forest._native_prefix()
		group.position = Vector3(0.4, 0.02, -0.3)
		group.rotation.y = 0.7
		var saved := group.member_states().duplicate(true)
		var original_children := group.get_children()
		var collider: CollisionShape3D = group.find_children("*", "CollisionShape3D", true, false)[0]
		var shape := collider.shape
		var collider_transform := collider.transform
		assert_int(forest._dress_groups()).is_equal(saved.size())
		if biome == "alien_jungle":
			for key: String in overlay._trees_library.requested:
				assert_bool(key.begins_with("jungle_")).is_true()
		if biome == "volcanic_ash":
			assert_int(forest._young_growth()).is_equal(0)
		else:
			assert_int(forest._young_growth()).is_greater(0)
		assert_array(group.member_states()).is_equal(saved)
		assert_object(collider.shape).is_same(shape)
		assert_bool(collider.transform == collider_transform).is_true()
		assert_int(group.collision_layer).is_equal(TerrainGroupBase.MOVABLE_TERRAIN_COLLISION_LAYER)
		assert_int(group.find_children("*", "CollisionShape3D", true, false).size()).is_equal(1)
		var replacements: Array[Node3D] = []
		var local_transforms: Array[Transform3D] = []
		for child in group.get_children():
			if child is Node3D and not original_children.has(child):
				replacements.append(child)
				local_transforms.append(child.transform)
				assert_bool(child.has_meta(TerrainGroupBase.MEMBER_META)).is_false()
		if biome == "volcanic_ash":
			assert_int(replacements.size()).is_equal(saved.size())
			var members := original_children.filter(func(n: Node) -> bool: return n.has_meta(TerrainGroupBase.MEMBER_META))
			for i in replacements.size():
				var replacement := replacements[i]
				assert_bool(replacement.is_in_group("reference_volcanic_monolith")).is_true()
				var bounds := Overlay._model_space_aabb(replacement)
				var original := Overlay._model_space_aabb(members[i])
				assert_float(bounds.position.y).is_equal_approx(original.position.y, 0.0001)
				assert_float(bounds.size.y).is_equal_approx(original.size.y, 0.0001)
				assert_float(minf(bounds.size.x, bounds.size.z)).is_greater(0.020)
				assert_float(maxf(bounds.size.x, bounds.size.z)).is_less(0.050)
				assert_int(replacement.get_child_count()).is_greater(1)
			# The hills beyond the table use the same source, at its own proportions.
			var ridge: Node3D = auto_free(forest._instance(0, 0, 1.0, 0.0))
			assert_vector(Overlay._model_space_aabb(ridge).size).is_equal_approx(mesh.size, Vector3.ONE * 0.0001)
			assert_int(ridge.get_child_count()).is_equal(1)
		else:
			assert_int(replacements.size()).is_greater(saved.size())
		group.position += Vector3(0.2, 0.0, 0.1)
		group.rotation.y += 0.5
		for i in replacements.size():
			assert_bool(replacements[i].global_transform.is_equal_approx(group.global_transform * local_transforms[i])).is_true()
		assert_array(group.member_states()).is_equal(saved)
		var unchanged: MeshInstance3D = auto_free(packed.instantiate())
		assert_object(unchanged.mesh.material).is_same(source_material)
		assert_object(unchanged.get_surface_override_material(0)).is_null()
		# Remove from the tree now so the next biome fixture is independent.
		remove_child(group)
		remove_child(forest)
