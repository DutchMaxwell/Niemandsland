extends RefCounted
## Static pick/trace comparators shared by tools/act_core_check.gd and
## test/ai_planner_act_recorder_test.gd. The GDScript replay driver went with
## the retired GDScript search (one-core-move MV-12).

const EPS := 1e-4


static func _los_blocked_from_recorded(state: Dictionary, plain_state: Dictionary) -> Callable:
	var keys: Array = (plain_state["units"] as Dictionary).keys()
	keys.sort()
	var rows: Array = plain_state["los_pairs"]
	var centres: Array = []
	for k in keys:
		centres.append(BattleSim._centre_of(state["units"][str(k)]))
	return func(pa: Vector3, pb: Vector3) -> bool:
		var bi := 0
		var bj := 0
		var da := INF
		var db := INF
		for i in range(centres.size()):
			var da2 := (centres[i] as Vector3).distance_squared_to(pa)
			var db2 := (centres[i] as Vector3).distance_squared_to(pb)
			if da2 < da:
				da = da2
				bi = i
			if db2 < db:
				db = db2
				bj = i
		var row := str(rows[bi]) if bi < rows.size() else ""
		return bj < row.length() and row[bj] == "0"


static func _stamps_charge_gate(act: Dictionary) -> bool:
	return bool(act.get("charge_gate", true))


static func _compare_pick(rec: Dictionary, got: Dictionary, mism: Array) -> void:
	_eq(mism, "pick.used", rec.get("used", false), got.get("used", false), "b")
	if not bool(rec.get("used", false)):
		return
	_eq(mism, "pick.unit_key", rec.get("unit_key", ""), got.get("unit_key", ""), "s")
	_compare_action(rec.get("action", {}), got.get("action", {}), mism, "pick.action")
	var re: Dictionary = rec.get("expectation", {})
	var ge: Dictionary = got.get("expectation", {})
	_eq(mism, "pick.expectation.before", re.get("before", 0.0), ge.get("before", 0.0), "f")
	_eq(mism, "pick.expectation.after", re.get("after", 0.0), ge.get("after", 0.0), "f")
	_eq(mism, "pick.waits", rec.get("waits", 0), got.get("waits", 0), "i")
	var rs := {}
	for u in (rec.get("rolled_units", []) as Array):
		rs[str(u)] = true
	var gs := {}
	for u in (got.get("rolled_units", []) as Array):
		gs[str(u)] = true
	var eq := rs.size() == gs.size()
	if eq:
		for kk in rs:
			if not gs.has(kk):
				eq = false
				break
	if not eq:
		mism.append({"field": "pick.rolled_units", "recorded": rec.get("rolled_units"), "got": got.get("rolled_units")})


static func _compare_action(rec: Dictionary, got: Dictionary, mism: Array, prefix: String) -> void:
	_eq(mism, prefix + ".kind", rec.get("kind", -1), got.get("kind", -1), "i")
	_eq(mism, prefix + ".unit", rec.get("unit", ""), got.get("unit", ""), "s")
	if rec.has("dest") or got.has("dest"):
		var rd: Array = rec.get("dest", [])
		var gd: Vector3 = got.get("dest", Vector3.ZERO)
		if rd.size() != 3 or absf(float(rd[0]) - gd.x) > EPS \
				or absf(float(rd[1]) - gd.y) > EPS or absf(float(rd[2]) - gd.z) > EPS:
			mism.append({"field": prefix + ".dest", "recorded": rd, "got": [gd.x, gd.y, gd.z]})
	for k in ["shoot", "charge", "wave"]:
		_eq(mism, prefix + "." + k, rec.get(k, ""), got.get(k, ""), "s")
	_eq(mism, prefix + ".patient", rec.get("patient", false), got.get("patient", false), "b")


static func _compare_trace(rec: Dictionary, got: Dictionary, mism: Array) -> void:
	if rec.is_empty() and got.is_empty():
		return
	var rsc: Array = rec.get("scored", [])
	var gsc: Array = got.get("scored", [])
	if rsc.size() != gsc.size():
		mism.append({"field": "trace.scored.size", "recorded": rsc.size(), "got": gsc.size()})
	else:
		for i in rsc.size():
			var r: Dictionary = rsc[i]
			var g: Dictionary = gsc[i]
			_eq(mism, "trace.scored[%d].idx" % i, r.get("idx", -1), g.get("idx", -1), "i")
			_eq(mism, "trace.scored[%d].unit" % i, r.get("unit", ""), g.get("unit", ""), "s")
			_eq(mism, "trace.scored[%d].kind" % i, r.get("kind", -1), g.get("kind", -1), "i")
			_eq(mism, "trace.scored[%d].score" % i, r.get("score", 0.0), g.get("score", 0.0), "f")
	var rpi: Array = rec.get("pool_idx", [])
	var gpi: Array = got.get("pool_idx", [])
	var pool_eq := rpi.size() == gpi.size()
	for i in range(min(rpi.size(), gpi.size())):
		if int(rpi[i]) != int(gpi[i]):
			pool_eq = false
	if not pool_eq:
		mism.append({"field": "trace.pool_idx", "recorded": rpi, "got": gpi})
	var rrs: Array = rec.get("rs", [])
	var grs: Array = got.get("rs", [])
	if rrs.size() != grs.size():
		mism.append({"field": "trace.rs.size", "recorded": rrs.size(), "got": grs.size()})
	else:
		for i in rrs.size():
			var r: Dictionary = rrs[i]
			var g: Dictionary = grs[i]
			_eq(mism, "trace.rs[%d].idx" % i, r.get("idx", -1), g.get("idx", -1), "i")
			_eq(mism, "trace.rs[%d].value" % i, r.get("rs", 0.0), g.get("rs", 0.0), "f")
	_eq(mism, "trace.best_idx", rec.get("best_idx", -1), got.get("best_idx", -1), "i")
	_eq(mism, "trace.runner_idx", rec.get("runner_idx", -1), got.get("runner_idx", -1), "i")
	var ra: Variant = rec.get("arbitration")
	var ga: Variant = got.get("arbitration")
	if (ra == null) != (ga == null):
		mism.append({"field": "trace.arbitration.null", "recorded": ra, "got": ga})
	elif ra != null:
		var rad: Dictionary = ra
		var gad: Dictionary = ga
		_eq(mism, "trace.arbitration.sig", rad.get("sig", 0), gad.get("sig", 0), "i")
		_eq(mism, "trace.arbitration.n", rad.get("n", 0), gad.get("n", 0), "i")
		_eq(mism, "trace.arbitration.sum_b", rad.get("sum_b", 0.0), gad.get("sum_b", 0.0), "f")
		_eq(mism, "trace.arbitration.sum_r", rad.get("sum_r", 0.0), gad.get("sum_r", 0.0), "f")
		_eq(mism, "trace.arbitration.swapped", rad.get("swapped", false), gad.get("swapped", false), "b")


static func _eq(mism: Array, field: String, rec: Variant, got: Variant, kind: String) -> void:
	var bad := true
	match kind:
		"i": bad = int(rec) != int(got)
		"s": bad = str(rec) != str(got)
		"b": bad = bool(rec) != bool(got)
		_: bad = absf(float(rec) - float(got)) > EPS
	if bad:
		mism.append({"field": field, "recorded": rec, "got": got})
