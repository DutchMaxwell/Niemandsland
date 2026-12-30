class_name SortWish
extends RefCounted
## A guest's Sort Table from the press to the host's answer. The sort takes back places, wounds, markers, casts and activations. What a hand did
## in between would stand at the host, behind the wish, and be gone here. So the hands wait, and `waits` alone says how long: until the host
## has answered this wish, sorted or not; until another table stands here, for the host drops a wish for an older one; until the link ends; and
## no longer than WAIT_MS.

const WAIT_MS := 5000
const TEXT := "Wait until the host has sorted the table."

var _table: Array = []   # the number of the table it is meant for
var _until := 0


func sent(table: Array) -> void:
	_table = table
	_until = Time.get_ticks_msec() + WAIT_MS


func over() -> void:
	_until = 0


func waits(table: Array) -> bool:
	return Time.get_ticks_msec() < _until and table == _table
