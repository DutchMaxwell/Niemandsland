extends RefCounted


static func compare(table: Array, core: Array, tol_m: float) -> Dictionary:
	if table.size() != core.size():
		return {"same_count": false, "ok": false, "worst": {}, "matched": 0}
	var pairs: Array = []
	for ti in table.size():
		var tp: Vector2 = table[ti]
		for ci in core.size():
			var cp: Vector2 = core[ci]
			pairs.append({"table_index": ti, "core_index": ci, "distance": tp.distance_to(cp)})
	pairs.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool:
			var ad := float(a["distance"])
			var bd := float(b["distance"])
			if ad != bd:
				return ad < bd
			if int(a["table_index"]) != int(b["table_index"]):
				return int(a["table_index"]) < int(b["table_index"])
			return int(a["core_index"]) < int(b["core_index"])
	)
	var used_table := {}
	var used_core := {}
	var matched: Array = []
	var worst: Dictionary = {}
	for pair in pairs:
		var ti := int(pair["table_index"])
		var ci := int(pair["core_index"])
		if used_table.has(ti) or used_core.has(ci):
			continue
		used_table[ti] = true
		used_core[ci] = true
		var row: Dictionary = {
			"table": table[ti],
			"core": core[ci],
			"distance": float(pair["distance"]),
			"table_index": ti,
			"core_index": ci,
		}
		matched.append(row)
		if worst.is_empty() or float(row["distance"]) > float(worst["distance"]):
			worst = row
		if matched.size() == table.size():
			break
	var ok := (
		matched.size() == table.size() and (table.is_empty() or float(worst["distance"]) <= tol_m)
	)
	return {"same_count": true, "ok": ok, "worst": worst, "matched": matched.size()}
