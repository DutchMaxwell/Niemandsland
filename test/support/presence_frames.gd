extends RefCounted
## The frames main._broadcast_presence sends: cursor and camera traffic from a live table,
## never game state. A quiet-wire check allows exactly these methods and nothing else,
## whatever shape its recorder stores.

const METHODS: Array[String] = [
	"sync_cursor_position", "sync_camera_direction", "sync_camera_position"
]


## The wire method a recorded frame names, across the recorders in the suites: a command-frame
## dictionary, a direct {"m", "a"} record, a [type, payload, target] array, or a direct
## [method, args] array.
static func method_of(frame: Variant) -> String:
	if frame is Dictionary:
		var d: Dictionary = frame
		if d.has("m"):
			return str(d["m"])
		if d.has("cmd"):
			var args: Variant = d.get("a", [])
			if (
				str(d["cmd"]) == "rpc"
				and args is Array
				and not (args as Array).is_empty()
				and (args as Array)[0] is Dictionary
			):
				return str(((args as Array)[0] as Dictionary).get("m", ""))
			return str(d["cmd"])
		var payload: Variant = d.get("p", null)
		if payload is Dictionary:
			return str((payload as Dictionary).get("m", ""))
		return str(d.get("t", ""))
	if frame is Array:
		var a: Array = frame
		if a.is_empty():
			return ""
		if str(a[0]) == "rpc" and a.size() > 1 and a[1] is Dictionary:
			return str((a[1] as Dictionary).get("m", ""))
		return str(a[0])
	return ""


static func is_presence(frame: Variant) -> bool:
	return METHODS.has(method_of(frame))


## Every frame that is not presence traffic: exactly what a quiet-wire assertion must keep.
static func without_presence(frames: Array) -> Array:
	return frames.filter(func(frame: Variant) -> bool: return not is_presence(frame))
