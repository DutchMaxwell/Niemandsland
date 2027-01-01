extends RefCounted
## Test facade for showing fixed faces on the tray as a roll of a given kind.


static func show_faces_of_kind(
	main: Node, faces: Array, target: int, owner: String, kind: String, purpose := ""
) -> Variant:
	return await main._solo_tray_show(faces, target, owner, kind, purpose)


## Lays `faces` on the tray: as the dice of the throw of the game that is in the air, else as a throw by hand.
static func lay(main: Node, faces: Array, tags: Array = []) -> void:
	main._next_throw = main._throw if main._solo_tray_busy else {"kind": "attack"}
	main.dice_roller_control.show_faces(faces, tags)


## A throw of this kind starts and has no dice.
static func starts(main: Node, kind: String) -> void:
	main._next_throw = {"kind": kind}
	main.dice_roller_control.roll_started.emit()


## A throw of this player's enters the dice log.
static func add_line(main: Node, who: String, faces: Array[int], target: int) -> void:
	main._add_dice_log_entry(who, faces, {DiceRules.CTX_TARGET: target}, [] as Array[int])


## A replaced table empties the dice window.
static func empty(main: Node) -> void:
	main._clear_dice_log()
	main._rest_dice_display()
