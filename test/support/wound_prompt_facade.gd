extends RefCounted
## Test facade for the #172 wound-allocation prompt (the private-access gate counts `_main._...` outside
## test/support/ only): the text of the card the prompt shows.


static func prompt_text(main: Node) -> String:
	return main._solo_deploy_ui_label.text if main._solo_deploy_ui_label != null else ""


static func strip_visible(main: Node) -> bool:
	return main._solo_deploy_ui != null and is_instance_valid(main._solo_deploy_ui) and main._solo_deploy_ui.visible


## Screen point a real left click resolves to `unit` through main's pick ray.
static func pick_point(main: Node, unit: GameUnit) -> Vector2:
	var cam: Camera3D = main.get_viewport().get_camera_3d()
	if cam == null:
		return Vector2.INF
	for m in unit.get_alive_models():
		var node: Node3D = (m as ModelInstance).node
		if node == null or not is_instance_valid(node):
			continue
		for dy in [0.016, 0.03, 0.0]:
			var pt: Vector2 = cam.unproject_position(node.global_position + Vector3(0.0, dy, 0.0))
			if main._solo_pick_unit_at(pt) == unit:
				return pt
	return Vector2.INF
