class_name ArmyLoadingPanel
extends RefCounted
## The one small "loading an army" panel in the middle of the screen, shared by everything that loads at once: the
## player's own import, an army arriving from another player and a join. It closes when the last of them is done.

var overlay: LoadingOverlay = null
var _wanted: Dictionary = {}   # who still loads: "import:<army>", "stream:<seat>", "join"


func building_army() -> bool:
	return _wanted.keys().any(func(holder: String) -> bool: return holder != "join")


## `who` starts loading: the panel opens with `label`, or stays as it is when another one already has it open.
func open(tree: SceneTree, who: String, label: String) -> void:
	_wanted[who] = true
	if not is_instance_valid(overlay):
		overlay = LoadingOverlay.new()
		overlay.compact = true   # a small centred window, not a full-screen black
		tree.root.add_child(overlay)
		overlay.set_label(label)
		overlay.set_indeterminate()
	# An army loading holds a new question back. A join does not: the guest answers while its table is still being built.
	if who != "join":
		overlay.add_to_group(PromptCard.COVERING)


## `who` is done, in whatever way it ended. A name that does not load is ignored.
func done(who: String) -> void:
	_wanted.erase(who)
	if _wanted.is_empty() and is_instance_valid(overlay):
		overlay.complete_and_free()
		overlay = null


## The table is left: nobody will report back, and the panel hangs under the root, not under the table.
func drop() -> void:
	_wanted.clear()
	if is_instance_valid(overlay):
		overlay.queue_free()
	overlay = null
