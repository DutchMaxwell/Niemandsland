extends RefCounted
## Test facade for wounds by hand. The private-access gate counts every `main._x` a test writes; keep those accesses here.


## The table hands `attacker`'s shot at `target` back to the players.
static func hand_roll(main: Node, attacker: GameUnit, target: GameUnit) -> void:
	main._solo_hand_roll(attacker, target, "test reason")


## The wheel of one model, as a right click opens it: its items by id.
static func wheel(main: Node, node: Node3D) -> Dictionary:
	main.radial_menu_controller.open_menu(Vector2.ZERO, [node])
	var out := {}
	var menu: RadialMenu = main.radial_menu_controller.radial_menu
	for item in menu._items + menu._tier:   # a crowded wheel keeps the rest under "More"
		out[item.id] = item
	return out


## The wheel's Remove on the model it was opened on.
static func remove(main: Node, model: ModelInstance) -> void:
	main.radial_menu_controller._delete_model({"model_instance": model})


static func end_round(main) -> void:
	await main._solo_end_round()


static func game_over(main) -> bool:
	return main._solo_game_finished
