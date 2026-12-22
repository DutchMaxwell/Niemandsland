extends RefCounted
## Test facade for the Start button (the private-access gate counts `_main._...` outside test/support/ only).


static func press_start(main: Node) -> void:
	main._on_start_game_pressed()
