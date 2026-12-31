extends RefCounted
## Test facade for the transport doors (the private-access gate counts `_main._...` outside test/support/ only).


## The wheel's Disembark entry.
static func disembark(main: Node, unit: GameUnit) -> void:
	main.radial_menu_controller._disembark_unit(unit)


## The wheel's Delete entry on a whole unit.
static func remove(main: Node, unit: GameUnit) -> void:
	main.radial_menu_controller._delete_unit({"game_unit": unit})


## The wheel's Kill entry on every model of a loose unit; a unit on a tray takes all the wounds its count can hold.
static func destroy(main: Node, unit: GameUnit) -> void:
	if main.opr_army_manager.regiments.has(unit.unit_id):
		SoloHarness.pooled_wounds(main, unit, 99)
		return
	for m: ModelInstance in unit.get_alive_models():
		main.radial_menu_controller._kill_loose_to_tray(m, unit)


static func select(main: Node, unit: GameUnit) -> void:
	main.object_manager._deselect_all()
	for m in unit.get_alive_models_with_attached():
		main.object_manager._add_to_selection((m as ModelInstance).node)


## Press a movement-mode button; the card it may open is answered by the caller.
static func press_mode(main: Node, mode: int) -> void:
	main._on_movement_cap_pressed(mode)
