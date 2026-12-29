extends RefCounted
## Test facade for the host-only terrain rule: room role, Terrain Mode button, shelf/ghost and undo shortcuts without
## suites reaching into main's private members.

const MapHost := preload("res://test/support/map_host_facade.gd")


static func install(main: Node, net: Node) -> void:
	MapHost.install(main, net)
	main.object_manager._network_manager = net


static func apply_room_role(main: Node, host: bool) -> void:
	main._update_network_ui(true, host)


static func leave_room(main: Node) -> void:
	main._update_network_ui(false, false)


static func terrain_button(main: Node) -> Button:
	return main._terrain_mode_btn


static func shelf(main: Node) -> Control:
	return main._sandbox_shelf


static func terrain_mode(main: Node) -> bool:
	return main.object_manager.is_terrain_edit_mode()


static func open_shelf(main: Node) -> void:
	shelf(main).call("open")


static func arm_ghost(main: Node) -> bool:
	var s := shelf(main)
	s._list.select(0)
	s._on_item_selected(0)
	return ghost_armed(main)


static func ghost_armed(main: Node) -> bool:
	var ghost: SandboxPlacementGhost = shelf(main).placement_ghost()
	return ghost != null and ghost.is_armed()


static func undo(main: Node) -> void:
	main._undo()


static func redo(main: Node) -> void:
	main._redo()


static func toast(main: Node) -> String:
	return MapHost.toast(main)


static func clipboard(main: Node) -> Array:
	return main.object_manager._clipboard.duplicate()


static func place_first_piece(main: Node) -> void:
	var s := shelf(main)
	s._list.select(0)
	s._place(0)


static func movable_selection(main: Node) -> Array[Node3D]:
	return main.object_manager._movable_selection(true)
