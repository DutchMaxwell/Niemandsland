extends Node
## Repeats ObjectManager.note_move_preview once a second for single-table tests that hold a
## synthetic remote preview across multi-second awaits, matching a live partner's keepalive.
## Attached as a child of ObjectManager so it is freed with the table (or earlier via stop()).

const INTERVAL_S := 1.0

var _om: Node
var _entries: Array = []   # [{id, node, owner}]
var _elapsed := 0.0


static func start(om: Node, pieces: Array, owner_peer: int) -> Node:
	var hold := new()
	hold._om = om
	for p in pieces:
		if p is Node3D and is_instance_valid(p) and p.has_meta("network_id"):
			hold._entries.append({"id": int(p.get_meta("network_id")), "node": p, "owner": owner_peer})
	om.add_child(hold)
	return hold


func _process(delta: float) -> void:
	if _om == null or not is_instance_valid(_om):
		queue_free()
		return
	_elapsed += delta
	if _elapsed < INTERVAL_S:
		return
	_elapsed = 0.0
	for e: Dictionary in _entries:
		var node: Variant = e["node"]
		if is_instance_valid(node):
			_om.note_move_preview(int(e["id"]), node, int(e["owner"]))


func stop() -> void:
	set_process(false)
	queue_free()
