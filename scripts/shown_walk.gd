class_name ShownWalk
extends RefCounted
## The move of a unit is made and sent, and this table still shows its walk. Each leg (an entry of `SoloController.last_move_paths`) remembers
## where the walk has put its figure last. Before it puts it anywhere again it looks: a figure that somebody else has placed since (it fell,
## boarded, was moved, its ranks closed) stays there, and the walk has let go of it for good.

const NEAR_M := 0.0005   # what a place may lose on its way through the transform of a tray

var _legs: Array = []   # of every walk that is shown now


## The figures of `legs` are on their way from now on. A figure is on one walk at a time, the newest.
func start(legs: Array) -> void:
	for leg: Dictionary in legs:
		var model := leg.get("model") as ModelInstance
		var path: Array = leg.get("path", [])
		if leg.has("goal") or model == null or not is_instance_valid(model.node) or path.size() < 2 or leg.has("shown") and not _untouched(leg):
			continue
		finish(model.node)
		leg["goal"] = [leg.get("end", path.back()), model.node.rotation.y]
		leg["shown"] = [model.node.global_position, model.node.rotation.y]
		_legs.append(leg)


## Does the walk still have the figure of `leg`?
func holds(leg: Dictionary) -> bool:
	if leg.has("goal") and not _untouched(leg):
		leg["shown"] = []
	return leg.has("goal") and not (leg["shown"] as Array).is_empty()


## The height stays with whoever seats the figure. (The value comes first: a tween hands it over.)
func place(at: Vector3, leg: Dictionary, yaw: Variant = null) -> void:
	if holds(leg):
		var node: Node3D = leg["model"].node
		node.global_position = Vector3(at.x, node.global_position.y, at.z)
		if yaw != null:
			node.rotation.y = float(yaw)
		leg["shown"] = [node.global_position, node.rotation.y]


func turn(yaw: float, leg: Dictionary) -> void:
	if holds(leg):
		place(leg["shown"][0], leg, yaw)


func arrive(leg: Dictionary) -> void:
	if holds(leg):
		place(leg["goal"][0], leg, leg["goal"][1])


## Who falls, boards or is taken in hand does so from the end of its walk. A tray: all its figures. `taken_back`: the move itself is undone,
## so no trail of it is left either.
func finish(piece: Node3D, taken_back := false) -> void:
	for leg: Dictionary in _legs:
		var node: Variant = leg["model"].node
		if is_instance_valid(node) and (node == piece or node.get_parent() == piece):
			arrive(leg)
			leg["shown"] = []
			if taken_back:
				leg["path"] = []


func over(legs: Array) -> void:
	for leg: Dictionary in legs:
		leg.erase("goal")
	_legs = _legs.filter(func(leg: Dictionary) -> bool: return leg.has("goal"))


## What `read` finds while everybody stands at the end of its walk. Whom it places itself, stays there.
func read_at_ends(read: Callable) -> Variant:
	var on_their_way := _legs.filter(holds)
	var shown := on_their_way.map(func(leg: Dictionary) -> Array: return leg["shown"])
	on_their_way.map(arrive)
	var found: Variant = read.call()
	for i in shown.size():
		place(shown[i][0], on_their_way[i], shown[i][1])
	return found


## A mere turn is not asked for: the figure would stay behind on its way. Whoever turns one in the hand ends its walk first (`finish`).
func _untouched(leg: Dictionary) -> bool:
	var node: Variant = leg["model"].node
	var shown: Array = leg["shown"]
	return not shown.is_empty() and is_instance_valid(node) \
			and Vector2(node.global_position.x - shown[0].x, node.global_position.z - shown[0].z).length() < NEAR_M
