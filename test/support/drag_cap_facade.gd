extends RefCounted
## Test facade for the movement-cap readout of a human drag (charge hint, acceptance 0.3.16). The private-access gate counts
## every `main._x` a test writes; keep those accesses here so an extraction out of main.gd moves this one file.


var _main: Node


func _init(main: Node) -> void:
	_main = main


## The plain toast Label the table shows now (null or a freed node when none).
func plain_toast() -> Variant:
	return _main._plain_toast


## The drag's movement controller reports a cap: `consumed_in` walked of `cap_in` (inches), `dry` when nothing is left.
func movement_capped(consumed_in: float, cap_in: float, dry: bool, reason: String) -> void:
	_main._on_movement_capped(consumed_in, cap_in, dry, reason)


## The mouse button is released: the drag is over.
func drag_ended() -> void:
	_main._on_drag_ended()
