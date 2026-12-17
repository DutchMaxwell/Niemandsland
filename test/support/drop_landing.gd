## Waits for a drop to land. `ObjectManager._stop_dragging` lowers each dropped model onto its floor with a 0.2 s
## tween (meta "drop_tween"). A fixed timer after the drop can fire before the tween's last step when one frame is
## slow, and a height read then sees the model mid-descent (the e2e climb flake: 3.13" for a 3.0" floor).
## Await this before reading a dropped model's height or its full 3D position.


## Wait until the drop tween of every node in `nodes` has finished, then one more frame. A node without a running
## drop tween (never dropped, already landed, or its tween killed by a later move) is skipped.
static func landed(tree: SceneTree, nodes: Array) -> void:
	for n in nodes:
		if not is_instance_valid(n) or not (n as Node).has_meta("drop_tween"):
			continue
		var tw: Tween = (n as Node).get_meta("drop_tween") as Tween
		if tw != null and tw.is_valid() and tw.is_running():
			await tw.finished
	await tree.process_frame
