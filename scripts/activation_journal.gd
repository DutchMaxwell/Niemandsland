extends RefCounted
## Scopes owner-request answers and cancellations to the activation occurrence they answer.
## A protected feat test occurrence has its own choice id (`feat:protection:<attack>:<owner>[#n]`),
## so an answer or a cancel kept for one occurrence never matches another when a request id repeats.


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


## M16: the pending Dangerous-terrain wound snapshot and the final morale receipt ride the unit across a load or rejoin.
const DANGEROUS_PENDING := "dangerous_morale_pending"
const DANGEROUS_TAKEN := "dangerous_morale_taken"


## The pending snapshot for `round_no`: {"round", "before": [alive, wounds], "own"}, or {} for another round.
static func dangerous_pending(gu: GameUnit, round_no: int) -> Dictionary:
	if gu == null:
		return {}
	var p: Variant = gu.unit_properties.get(DANGEROUS_PENDING)
	if not (p is Dictionary) or int((p as Dictionary).get("round", -1)) != round_no:
		return {}
	var before: Variant = (p as Dictionary).get("before")
	if not (before is Array) or (before as Array).size() != 2:
		return {}
	return p as Dictionary


## Keep the first snapshot of the round: the unit's own test stands before a later step or Dash.
static func note_dangerous_pending(main, gu: GameUnit, round_no: int, before: Array, own: bool) -> void:
	if gu == null or before.size() != 2 or not dangerous_pending(gu, round_no).is_empty():
		return
	main._sync_unit_property(gu, DANGEROUS_PENDING, {
		"round": round_no, "before": [int(before[0]), int(before[1])], "own": own})


static func note_dangerous_taken(main, gu: GameUnit, round_no: int) -> void:
	if gu != null:
		main._sync_unit_property(gu, DANGEROUS_TAKEN, round_no)


static func clear_dangerous_pending(main, gu: GameUnit) -> void:
	if gu != null:
		main._sync_unit_property(gu, DANGEROUS_PENDING, null)


static func clear_dangerous(main, gu: GameUnit) -> void:
	if gu == null:
		return
	main._sync_unit_property(gu, DANGEROUS_PENDING, null)
	main._sync_unit_property(gu, DANGEROUS_TAKEN, null)


## Put this round's pending snapshot and receipt back into an open session; stale keys are erased.
static func restore_dangerous(main, gu: GameUnit, s: Dictionary, round_no: int) -> void:
	if gu == null:
		return
	var raw: Variant = gu.unit_properties.get(DANGEROUS_PENDING)
	if raw is Dictionary and int((raw as Dictionary).get("round", -1)) != round_no:
		main._sync_unit_property(gu, DANGEROUS_PENDING, null)
	elif raw != null and not (raw is Dictionary):
		main._sync_unit_property(gu, DANGEROUS_PENDING, null)
	if gu.unit_properties.has(DANGEROUS_TAKEN) and int(gu.unit_properties.get(DANGEROUS_TAKEN, -1)) != round_no:
		main._sync_unit_property(gu, DANGEROUS_TAKEN, null)
	var p := dangerous_pending(gu, round_no)
	if not p.is_empty():
		var before: Array = p["before"]
		if bool(p.get("own", false)):
			s["ground_before"] = [int(before[0]), int(before[1])]
		else:
			s["late_before"] = [int(before[0]), int(before[1])]
	if int(gu.unit_properties.get(DANGEROUS_TAKEN, -1)) == round_no:
		s["morale_taken"] = true
