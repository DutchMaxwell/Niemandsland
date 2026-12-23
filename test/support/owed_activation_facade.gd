extends RefCounted
## Test facade: the replies the computer owes, reached through main.gd.


## Saved with the game.
static func set_pending_replies(main: Node, count: int) -> void:
	main._solo_pending_replies = count
