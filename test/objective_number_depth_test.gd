extends GdUnitTestSuite
## The objective number is ordinary depth-tested geometry: terrain in front hides it (a platform
## over an objective), and a small lift keeps it clear of the token top it is drawn on.

const TerrainOverlayScript = preload("res://scripts/terrain_overlay.gd")


func _token() -> Node3D:
	var overlay: Node3D = auto_free(TerrainOverlayScript.new())
	add_child(overlay)
	overlay.update_objectives([Vector3.ZERO])
	return overlay.objective_meshes[0] as Node3D


func test_objective_number_is_depth_tested_and_clear_of_the_token_top() -> void:
	var token := _token()
	var label := token.get_node_or_null("Number") as Label3D
	var fill := token.get_node_or_null("Fill") as MeshInstance3D
	assert_object(label).is_not_null()
	assert_object(fill).is_not_null()
	(
		assert_bool(label.no_depth_test)
		. override_failure_message(
			"the objective number must be hidden by terrain like the token, not always visible"
		)
		. is_false()
	)
	var fill_mesh := fill.mesh as CylinderMesh
	var fill_top := fill.position.y + fill_mesh.height / 2.0
	var lift := label.position.y - fill_top
	(
		assert_float(lift)
		. override_failure_message(
			"the number must sit just clear of the token top (lift %s m)" % lift
		)
		. is_greater(0.0005)
	)
	(
		assert_float(lift)
		. override_failure_message(
			"the number must not float far above its token (lift %s m)" % lift
		)
		. is_less(0.004)
	)
