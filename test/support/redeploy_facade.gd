extends RefCounted
## Test facade for the Start button (the private-access gate counts `_main._...` outside test/support/ only).


static func press_start(main: Node) -> void:
	main._on_start_game_pressed()


## What a load does before it replaces the table.
static func load_replaces_table(main: Node) -> void:
	main._on_load_replacing_table()


static func press_next_round(main: Node) -> void:
	main._on_next_round()


## The side that activates next, as the two-human turn holds it.
static func turn_to(main: Node, slot: int) -> void:
	main._apply_turn_token(slot)
