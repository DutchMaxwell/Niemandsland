extends GdUnitTestSuite
## Grid blockers share a rule box. Only their appearance depends on the system and biome.

const OverlayScript := preload("res://scripts/terrain_overlay.gd")
const IN2M := 0.0254
const BOX_M := Vector3(6, 2.5, 3) * IN2M
const THEMES := {
	"temperate_grassland": ["", "urban/battered-concrete"],
	"arid_desert": ["desert_", "desert/cracked-earth"],
	"frozen_tundra": ["tundra_", "tundra/wind-snow"],
	"volcanic_ash": ["volcanic_", "volcanic/fine-ash"],
	"alien_jungle": ["jungle_", "jungle/velvet-moss"],
	"urban_ruins": ["urban_", "urban/battered-concrete"],
}


class LocalRuins extends RuinsLibrary:
	var panels := {}

	func get_texture(panel: String) -> Texture2D:
		return panels.get(panel)


class RecordingContainers extends ContainersLibrary:
	var asked := 0

	func all_panels_cached(_theme_prefix: String = "") -> bool:
		return false

	func ensure_all_panels(_theme_prefix: String = "") -> bool:
		asked += 1
		return false


## A stand-in for /root/Main that only knows the table's system (what the overlay asks for).
class FakeMain extends Node:
	var system := "gf"

	func _table_system() -> String:
		return system


var _fake: FakeMain


func after_test() -> void:
	if is_instance_valid(_fake):
		_fake.get_parent().remove_child(_fake)
		_fake.free()
	_fake = null


func _table(system: String) -> void:
	_fake = FakeMain.new()
	_fake.name = "Main"
	_fake.system = system
	get_tree().root.add_child(_fake)


func _overlay() -> Node3D:
	var overlay: Node3D = auto_free(OverlayScript.new())
	add_child(overlay)
	overlay._containers_library.queue_free()
	overlay._containers_library = RecordingContainers.new()
	overlay.add_child(overlay._containers_library)
	return overlay


func _blockers() -> Array:
	return [{"object_type": "container", "cell": Vector2i(18, 17), "offset": Vector2(0.5, 0.5)}]


func _meshes(body: Node) -> Array:
	return body.find_children("*", "MeshInstance3D", true, false)


func test_a_fantasy_table_draws_the_blocker_as_a_stone_solid_without_container_panels() -> void:
	for system in ["aof", "aofs", "aofr"]:
		_table(system)
		var overlay := _overlay()
		overlay.update_placed_objects(_blockers(), Vector2(6, 4), 0.0)
		assert_int(overlay._object_instances.size()).is_equal(1)
		var body: Node = overlay._object_instances[0]
		assert_bool(body is StaticBody3D).is_true()
		var meshes := _meshes(body)
		assert_int(meshes.size()).override_failure_message("%s: no stone solid" % system).is_equal(1)
		var visual: MeshInstance3D = meshes[0]
		assert_bool(visual.mesh is ArrayMesh).is_true()
		var bounds := visual.transform * visual.get_aabb()
		assert_vector(bounds.size).is_equal_approx(BOX_M, Vector3.ONE * 0.000001)
		assert_int((overlay._containers_library as RecordingContainers).asked).override_failure_message("%s asked for container panels" % system).is_equal(0)
		var collider: CollisionShape3D = body.find_children("*", "CollisionShape3D", true, false)[0]
		assert_vector(collider.shape.size).is_equal_approx(BOX_M, Vector3.ONE * 0.000001)
		assert_vector(bounds.get_center()).is_equal_approx(collider.position, Vector3.ONE * 0.000001)
		_fake.get_parent().remove_child(_fake)
		_fake.free()
		_fake = null


func test_a_peer_without_wall_panels_gets_the_same_blocker_in_every_biome() -> void:
	_table("aof")
	var layout := _blockers()
	layout[0]["angle_deg"] = 37
	layout.append({"object_type": "container", "cell": Vector2i(12, 14)})
	var saved := layout.duplicate(true)
	var cold := _overlay()
	var warm := _overlay()
	var cached := LocalRuins.new()
	for overlay in [cold, warm]:
		overlay._ruins_library.queue_free()
		overlay._ruins_library = cached if overlay == warm else LocalRuins.new()
		overlay.add_child(overlay._ruins_library)
	var wall := GradientTexture2D.new()
	var normal := GradientTexture2D.new()
	for biome in THEMES:
		var prefix: String = THEMES[biome][0]
		cached.panels = {prefix + "solid_a": wall, prefix + "normal": normal}
		for overlay in [cold, warm]:
			overlay.set_biome(biome)
			overlay.update_placed_objects(layout, Vector2(6, 4), 15.0)
			var body: StaticBody3D = overlay._object_instances[0]
			var visual: MeshInstance3D = _meshes(body)[0]
			var mesh := visual.mesh
			assert_bool(mesh == _meshes(overlay._object_instances[1])[0].mesh).is_true()
			assert_int(mesh.get_surface_count()).override_failure_message(biome).is_equal(4)
			if mesh.get_surface_count() != 4:
				continue
			var shape: CollisionShape3D = body.find_children("*", "CollisionShape3D", true, false)[0]
			var bounds := visual.transform * visual.get_aabb()
			assert_bool(bounds.size.is_equal_approx(BOX_M)).is_true()
			assert_bool(bounds.get_center().is_equal_approx(shape.position)).is_true()
			var center := Vector2(body.position.x, body.position.z)
			assert_bool(is_equal_approx(overlay.surface_y_at(center), BOX_M.y)).is_true()
			var masonry: StandardMaterial3D = mesh.surface_get_material(0)
			var roof: StandardMaterial3D = mesh.surface_get_material(2)
			assert_str(roof.albedo_texture.resource_path).ends_with(THEMES[biome][1] + ".webp")
			if overlay == warm:
				assert_bool(masonry.albedo_texture == wall).is_true()
				assert_bool(masonry.normal_texture == normal).is_true()
			else:
				assert_str(masonry.albedo_texture.resource_path).ends_with("ruins_wall.webp")
		assert_bool(cold.get_blocker_edges_world() == warm.get_blocker_edges_world()).is_true()
		assert_bool(layout == saved).is_true()


func test_a_grimdark_table_still_asks_for_the_container_panels() -> void:
	for system in ["gf", "gff"]:
		_table(system)
		var overlay := _overlay()
		overlay.update_placed_objects(_blockers(), Vector2(6, 4), 0.0)
		assert_int((overlay._containers_library as RecordingContainers).asked).override_failure_message("%s did not ask for panels" % system).is_greater_equal(1)
		_fake.get_parent().remove_child(_fake)
		_fake.free()
		_fake = null


func test_without_a_main_the_look_is_the_grimdark_one() -> void:
	var overlay := _overlay()
	overlay.update_placed_objects(_blockers(), Vector2(6, 4), 0.0)
	assert_int((overlay._containers_library as RecordingContainers).asked).is_greater_equal(1)


func test_the_free_blocker_keeps_its_look_after_the_refactor() -> void:
	var prop: SandboxSolidProp = auto_free(SandboxSolidProp.new())
	prop.configure("blocker_6x3", ObjectManager.SandboxPropKind.BLOCKER, Vector2(6, 3), "plain")
	var boxes := prop.get_children().filter(func(c: Node) -> bool: return c is MeshInstance3D and (c as MeshInstance3D).mesh is BoxMesh)
	assert_int(boxes.size()).is_greater_equal(1)
	assert_vector((boxes[0].mesh as BoxMesh).size).is_equal_approx(Vector3(6.0, 2.5, 3.0) * IN2M, Vector3.ONE * 0.0001)
