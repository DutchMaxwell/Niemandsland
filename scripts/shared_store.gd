class_name SharedStore
extends RefCounted
## A table of things made once and used by every thread, such as the parsed meshes of a board kit.
##
## A Dictionary may not grow in one thread while another reads it, and the setup preview builds its board on a worker while
## the main thread may lay the real one. So every look and every entry happens under the store's lock. Making a thing takes
## long and happens outside it: two threads that miss the same key at once both make it, the first one to enter stays and
## both get that one; the other thing goes in the thread that made it.

var _lock := Mutex.new()
var _held := {}


## What the store holds under `key`; what `make` returns when there is nothing yet, null too (a file that does not parse is
## not parsed again).
func fetch(key: Variant, make: Callable) -> Variant:
	_lock.lock()
	var there := _held.has(key)
	var thing: Variant = _held.get(key)
	_lock.unlock()
	if there:
		return thing
	thing = make.call()
	_lock.lock()
	thing = _held.get_or_add(key, thing)
	_lock.unlock()
	return thing


func forget(key: Variant) -> void:
	_lock.lock()
	_held.erase(key)
	_lock.unlock()


func clear() -> void:
	_lock.lock()
	_held.clear()
	_lock.unlock()
