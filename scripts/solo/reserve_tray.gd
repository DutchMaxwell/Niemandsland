class_name ReserveTray
extends RefCounted
## A player's unit that leaves the table during the game waits on its army tray, where the units set aside before deployment
## wait too: its player sees it there and places it from there. Left where it stood, it would count as placed again.

const STEP_M := SoloController.INCHES_TO_METERS   # the grid the tray is searched on: 1"
const GAP_M := 0.25 * STEP_M                       # kept to the rim and to the next unit
const LABEL_M := 1.5 * STEP_M                      # the near edge carries the fields' names


## Puts `gu` (joined heroes and a regiment's own tray with it) on the first free place of its owner's army tray, its Ambush
## field first, and sends the positions to the other table.
static func park(sc: SoloController, gu: GameUnit) -> void:
	var models: Array = gu.get_alive_models_with_attached()
	for m: ModelInstance in models:
		m.node.global_position.y = 0.0   # down from a roof or a hill: the tray lies on the ground
	sc._place_unit_at(gu, _free_spot(sc, models, int(gu.unit_properties.get("player_id", 1)), sc._deploy_footprint_radius(gu) + GAP_M))


## The first centre on the tray of `slot` where a circle of `room` metres touches no other model, from the near edge on: in
## the Ambush field (the near third, left half), else anywhere; the tray's middle when it is full.
static func _free_spot(sc: SoloController, models: Array, slot: int, room: float) -> Vector2:
	var tray: Dictionary = sc.army_manager._get_tray_position_and_bounds(slot)
	var centre := Vector2(tray["position"].x, tray["position"].z)
	var size: Vector2 = tray["bounds"]
	var taken: Array = []
	for other: GameUnit in sc.army_manager.get_all_game_units():
		for m: ModelInstance in other.models:
			if not models.has(m) and is_instance_valid(m.node):
				taken.append([Vector2(m.node.global_position.x, m.node.global_position.z), room + SoloController.model_base_radius_m(m)])
	var band: float = size.y * OPRArmyManager.BAND_DEPTH_FRACTION
	for field: Rect2 in [Rect2(0.0, size.y - band, size.x / 2.0, band - LABEL_M), Rect2(0.0, 0.0, size.x, size.y - LABEL_M)]:
		var inner := field.grow(-room)   # negative when the unit is wider than the field: no step fits
		for row in floori(inner.size.y / STEP_M) + 1:
			for column in floori(inner.size.x / STEP_M) + 1:
				var spot := centre - size / 2.0 + inner.position + Vector2(column * STEP_M, inner.size.y - row * STEP_M)
				if taken.all(func(t: Array) -> bool: return spot.distance_to(t[0]) >= float(t[1])):
					return spot
	return centre
