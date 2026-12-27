extends RefCounted
## Scopes owner-request answers and cancellations to the activation occurrence they answer.
## A protected feat test occurrence has its own choice id (`feat:protection:<attack>:<owner>`, or
## `feat:protection:<attack>#<n>:<owner>` on a repeat), so an answer or a cancel kept for one
## occurrence never matches another when a request id repeats.


static func occurrence_of(request: Dictionary) -> String:
	var ask: Variant = request.get("ask", {})
	if ask is Dictionary:
		var choice: Variant = (ask as Dictionary).get("choice", {})
		if choice is Dictionary:
			return str((choice as Dictionary).get("id", ""))
	return ""


static func request_key(rs: String, req: int, occurrence: String = "") -> String:
	var base := "%s:%d" % [rs, req]
	return base if occurrence.is_empty() else "%s:%s" % [base, occurrence]


static func matching_keys(keys: Array, rs: String, req: int, occurrence: String = "") -> Array:
	if not occurrence.is_empty():
		var exact := request_key(rs, req, occurrence)
		return [exact] if keys.has(exact) else []
	var base := "%s:%d" % [rs, req]
	var prefix := base + ":"
	return keys.filter(
		func(k: Variant) -> bool: return str(k) == base or str(k).begins_with(prefix)
	)
