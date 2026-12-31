extends RefCounted
## Test facade for the cast show on the table (nml-yffw.572): the human cast's live announce nodes, the action toast and the
## dice tray's last result, read without direct accesses to main.gd privates from the suites.


## The nodes of the human cast's current announce (two rings and the line); empty once swept.
static func human_announce(main: Node) -> Array:
	return main._solo_live_announce_human


## True while the action toast is on screen.
static func toast_showing(main: Node) -> bool:
	return is_instance_valid(main._solo_toast) and (main._solo_toast as Label).visible


## The text of the action toast ("" when none exists).
static func toast_text(main: Node) -> String:
	return str(main._solo_toast.text) if is_instance_valid(main._solo_toast) else ""


## How many dice the tray shows from its last roll (0 = nothing rolled yet).
static func dice_shown(main: Node) -> int:
	return main.dice_roller_control.per_dice_result().size()
