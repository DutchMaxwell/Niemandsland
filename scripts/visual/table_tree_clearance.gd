extends RefCounted
## A model may stand on a decorative grid tree. Toggle its root so a later
## biome swap (including a volcanic pillar) inherits the same visibility.

var _trees: Array[Node3D] = []
var _miniatures: Array[Node] = []
var _bases := PackedVector3Array()  # Table X/Z and clearance radius in metres in Y.
var _trunk_radius_m: float


func _init(trunk_radius_m: float) -> void:
	_trunk_radius_m = trunk_radius_m


func track(tree: Node3D) -> void:
	_trees.append(tree)


func clear() -> void:
	_trees.clear()
	_miniatures.clear()
	_bases.clear()


func update(scene: SceneTree) -> void:
	if _trees.is_empty():
		return
	var rebuilt := _roster_changed(scene)
	if rebuilt:
		_miniatures = scene.get_nodes_in_group("miniature")
		_bases.resize(_miniatures.size())
	var changed := rebuilt
	for i in _miniatures.size():
		var base := _read_base(_miniatures[i], 0.0 if rebuilt else _bases[i].y)
		if base != _bases[i]:
			_bases[i] = base
			changed = true
	if changed:
		for tree in _trees:
			tree.visible = not _occupied(tree.global_position)


func _roster_changed(scene: SceneTree) -> bool:
	if scene.get_node_count_in_group("miniature") != _miniatures.size():
		return true
	# A restore can replace every model without changing the count.
	for node in _miniatures:
		if (
			not is_instance_valid(node)
			or not node.is_inside_tree()
			or not node.is_in_group("miniature")
		):
			return true
	return false


func _read_base(node: Node3D, clearance_m: float) -> Vector3:
	if not node.is_visible_in_tree() or node.is_queued_for_deletion():
		return Vector3.ZERO
	var model := UnitUtils.get_model_instance(node)
	if model != null and not model.is_alive:
		return Vector3.ZERO
	# Resolve the base once when the model appears, including per-model upgrades.
	if clearance_m == 0.0:
		var shape := SeparationChecker.shape_for_model(model)
		var radius := shape.bounding_radius() if shape else SeparationChecker.DEFAULT_BASE_RADIUS_M
		clearance_m = radius + _trunk_radius_m
	return Vector3(node.global_position.x, clearance_m, node.global_position.z)


func _occupied(pos: Vector3) -> bool:
	for base in _bases:
		if Vector2(pos.x - base.x, pos.z - base.z).length_squared() < base.y * base.y:
			return true
	return false
