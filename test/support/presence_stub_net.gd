extends Node
## The network seam's presence calls as no-ops, for test FakeNets that stand in for NetworkManager. main._broadcast_presence
## (15 Hz, whenever a room is active) calls them; a FakeNet without them crashed a suite that ran long enough for the timer
## to fire. A FakeNet extends this file instead of Node.
## It also answers what main asks every network part while an army or a table goes out: the numbers of the imports, the seat
## of a peer, the end of an import, and the number of the table.

var army_numbers: Dictionary = {}
var armies_here: Dictionary = {}
var armies_on_their_way: Dictionary = {}
var peer_to_slot: Dictionary = {}
var seat_is_watcher := Callable()
var table_number := TableNumber.new()


func slot_for_peer(_peer_id: int) -> int:
	return 0


func army_is_over(_slot: int, _came: bool) -> void:
	pass


func follows_a_host() -> bool:
	return false


func ask_for_the_table() -> void:
	pass


func _retry_ready_start() -> void:
	pass


func clear_waiting() -> bool:
	return false


func broadcast_clear(_stays_empty := false) -> void:
	pass


func send_command(_type: String, _payload: Variant = {}, _target_peer: int = 0) -> bool:
	return true


func _get_sender() -> int:
	return 1


func broadcast_cursor_position(_pos: Vector3) -> void:
	pass


func broadcast_camera_direction(_yaw: float, _pitch: float, _zoom: float) -> void:
	pass


func broadcast_camera_position(_pos: Vector3) -> void:
	pass


func broadcast_rotation_batch(_batch: Array) -> void:
	pass
