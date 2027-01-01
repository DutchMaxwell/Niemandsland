extends RefCounted
## Where the units an arrival question offered stood when it opened. A unit that did not arrive goes back there on the
## table of the player who was asked, and the other tables hear it: one unit arrives per turn, and every table shows
## the same places.


## Adds {unit_id: [[node, place]]} for every unit of `units` that `spots` does not hold yet: each living figure,
## joined Heroes and a block's tray included. A question asked again keeps the first spots.
static func remember(units: Array, spots: Dictionary) -> void:
	for unit: GameUnit in units:
		if spots.has(unit.unit_id):
			continue
		var places: Array = []
		for member: GameUnit in [unit] + unit.get_attached_heroes():
			for model: ModelInstance in member.get_alive_models():
				if model.node == null:
					continue
				var tray: Variant = model.node.get_meta(RegimentTray.MEMBER_META, null)
				if tray is Node3D and not places.any(func(p: Array) -> bool: return p[0] == tray):
					places.append([tray, (tray as Node3D).global_transform])   # a block's tray before its figures
				places.append([model.node, model.node.global_transform])
		spots[unit.unit_id] = places


## Puts every unit of `spots` that is still in reserve back where it stood, tells the other tables, and returns the
## units it moved.
static func send_back(spots: Dictionary, army: Node, net: Node) -> Array:
	var units: Array = []
	var moves: Array = []
	var turns: Array = []
	var figures: Array = []
	for unit_id: String in spots:
		var unit: GameUnit = army.get_game_unit_by_id(unit_id)
		if unit == null or not SoloController.unit_in_reserve(unit):
			continue
		for place: Array in spots[unit_id]:
			var node: Variant = place[0]
			if not is_instance_valid(node) or (node as Node3D).global_transform.is_equal_approx(place[1]):
				continue
			(node as Node3D).global_transform = place[1]
			if not units.has(unit):
				units.append(unit)
				figures.append_array(unit.get_alive_models_with_attached())
			if (node as Node3D).has_meta("network_id"):
				var id := int((node as Node3D).get_meta("network_id"))
				moves.append_array([id, node.global_position.x, node.global_position.y, node.global_position.z])
				turns.append_array([id, node.rotation.y])
	if not moves.is_empty():
		net.broadcast_move_batch(moves)
		net.broadcast_rotation_batch(turns)
	RegimentTray.broadcast_poses(net, figures)
	return units
