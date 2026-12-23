extends RefCounted
## Test facade for the transport doors (the private-access gate counts `_main._...` outside test/support/ only).


## The wheel's Disembark entry.
static func disembark(main: Node, unit: GameUnit) -> void:
	main.radial_menu_controller._disembark_unit(unit)


static func select(main: Node, unit: GameUnit) -> void:
	main.object_manager._deselect_all()
	for m in unit.get_alive_models_with_attached():
		main.object_manager._add_to_selection((m as ModelInstance).node)


## Press a movement-mode button; the card it may open is answered by the caller.
static func press_mode(main: Node, mode: int) -> void:
	main._on_movement_cap_pressed(mode)
