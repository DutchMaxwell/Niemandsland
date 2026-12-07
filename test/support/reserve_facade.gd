extends RefCounted
## Test facade for the mission reserve round-start beat (the private-access gate counts `_main._...` outside
## test/support/ only): tests ask here instead of calling main.gd's privates.


static func reserves_lost(main: Node, round_number: int) -> void:
	main._solo_recycle_reserves_lost(round_number)
