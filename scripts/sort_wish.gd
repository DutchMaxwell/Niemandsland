class_name SortWish
extends RefCounted
## A guest's Sort Table from the press to the host's answer. The sort takes back places, wounds, markers, casts and activations. What a hand did
## in between would stand at the host, behind the wish, and be gone here. So the hands wait, and `waits` alone says how long: until the host
## has answered the newest wish, sorted or not, for a late answer to an older one says nothing about this one; until another table stands here,
## for the host drops a wish for an older one; until the link ends; and no longer than WAIT_MS.

const WAIT_MS := 5000
const TEXT := "Wait until the host has sorted the table."

var _table: Array = []   # the number of the table it is meant for
var _until := 0
var _nr := 0   # of the newest wish; the host's answer repeats it


## The number of a new wish for the table with this number.
func begin(table: Array) -> int:
	_table = table
	_until = Time.get_ticks_msec() + WAIT_MS
	_nr += 1
	return _nr


func answered(nr: int) -> void:
	if nr == _nr:
		over()


func over() -> void:
	_until = 0


## Only a wish asks the network manager: a table may be asked before it has one.
func waits(net: Node) -> bool:
	return Time.get_ticks_msec() < _until and net.table_number.wire() == _table
