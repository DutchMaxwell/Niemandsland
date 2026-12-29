class_name ArmyLoadingPanel
extends RefCounted
## The one small "loading an army" panel in the middle of the screen, shared by everything that loads at once: the
## player's own import, an army arriving from another player and a join. It closes when the last of them is done.

enum Build { IMPORT, RECEIVE, JOIN, PLACING }

var overlay: LoadingOverlay = null
var _wanted: Dictionary = {}   # headers by seat, army builds by number and the current join
var _serial := 0
var _builds: Dictionary = {}   # holder -> kind, including builds waiting for the restore lock


## A second load can begin on the same seat while the previous one is still returning.
func begin(tree: SceneTree, kind: Build) -> String:
	_serial += 1
	# A newer full table replaces the previous one. Only the newest join returns this holder.
	var holder := "join" if kind == Build.JOIN else "build:%d" % _serial
	_builds[holder] = kind
	open(tree, holder, "JOINING — LOADING TABLE" if kind == Build.JOIN else "LOADING ARMY")
	return holder


func placing(holder: String) -> void:
	_builds[holder] = Build.PLACING


## On a lost link only incoming armies still waiting or downloading are abandoned.
## Local imports and a received army already placing models keep their restore lock.
func connection_lost() -> void:
	for holder: String in _builds.keys():
		if _builds[holder] == Build.RECEIVE:
			done(holder)


func receiving() -> bool:
	return _builds.values().has(Build.RECEIVE) or _builds.values().has(Build.PLACING)


func building_army() -> bool:
	return receiving() or _builds.values().has(Build.IMPORT)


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
	if who != "join" and not overlay.is_in_group(PromptCard.COVERING):
		overlay.add_to_group(PromptCard.COVERING)


## `who` is done, in whatever way it ended. A name that does not load is ignored.
## Only the last build releases the busy banner. A buffered header holds just the panel.
func done(who: String) -> bool:
	var last := _builds.erase(who) and _builds.is_empty()
	_wanted.erase(who)
	if _wanted.is_empty() and is_instance_valid(overlay):
		overlay.complete_and_free()
		overlay = null
	elif _wanted.size() == 1 and _wanted.has("join") and is_instance_valid(overlay) and overlay.is_in_group(PromptCard.COVERING):
		overlay.remove_from_group(PromptCard.COVERING)
	return last


## Leaving the table abandons every holder.
func drop() -> void:
	_wanted.clear()
	_builds.clear()
	if is_instance_valid(overlay):
		overlay.queue_free()
	overlay = null
