extends GdUnitTestSuite
## Snapshot pin from AiDecision.decide_solo on 29607a232 (docs/adr/0005-snapshot-pins.md).
## Bit zero is objective. Each row lists the returned triples for masks 0 through 63.
const FLAGS := ["objective", "in_way", "enemy_in_charge", "shoot_after_advance", "obj_in_rush", "obj_in_advance"]
const ROWS := {
	AiArchetype.Type.MELEE:    "RrRrCrCCRrRrCrCCRrRrCrCCRrRrCrCCRrRrCrCCRrRrCrCCRrRrCrCCRrRrCrCC",
	AiArchetype.Type.SHOOTING: "RrRrRrRrAaAaAaAaRrRrRrRrAaAaAaAaRrRrRrRrAaAaAaAaRrRrRrRrAaAaAaAa",
	AiArchetype.Type.HYBRID:   "RrRrCrCCAaAaCaCCRrRrCrCCArAaCrCCRrRrCrCCAaAaCaCCRrRrCrCCAaAaCaCC",
}
# Uppercase heads for the enemy, lowercase for the objective. Advance includes a shot.
const PICKS := {
	"R": {"action": 2, "toward": 0, "shoot": false},
	"r": {"action": 2, "toward": 1, "shoot": false},
	"C": {"action": 3, "toward": 0, "shoot": false},
	"A": {"action": 1, "toward": 0, "shoot": true},
	"a": {"action": 1, "toward": 1, "shoot": true},
}


func _context(arch: int, mask: int) -> Dictionary:
	var ctx := {"arch": arch}
	for bit in FLAGS.size():
		ctx[FLAGS[bit]] = (mask & (1 << bit)) != 0
	return ctx


func _check(ctx: Dictionary, code: String) -> void:
	var before := ctx.duplicate()
	var actual := AiDecision.decide_solo(ctx)
	assert_dict(actual).override_failure_message("%s expected %s, got %s" % [before, PICKS[code], actual]).is_equal(PICKS[code])
	assert_dict(ctx).is_equal(before)


func test_all_192_tree_choices() -> void:
	assert_int(ROWS.size()).is_equal(3)
	for arch: int in ROWS:
		var row: String = ROWS[arch]
		assert_int(row.length()).is_equal(64)
		for mask in 64:
			_check(_context(arch, mask), row[mask])


func test_missing_keys_and_unknown_archetypes() -> void:
	_check({}, "R")
	for mask in 64:
		var missing := _context(AiArchetype.Type.MELEE, mask)
		missing.erase("arch")
		_check(missing, ROWS[AiArchetype.Type.MELEE][mask])
		for invalid: int in [-1, 99]:
			_check(_context(invalid, mask), ROWS[AiArchetype.Type.HYBRID][mask])
		for arch: int in ROWS:
			var sparse := _context(arch, mask)
			for flag: String in FLAGS:
				if not sparse[flag]:
					sparse.erase(flag)
			_check(sparse, ROWS[arch][mask])


func test_unblocked_charge_probe_then_actual_blocked_choice() -> void:
	# The controller first asks what the corridor veto prevented, then uses the real context.
	var actual := {"arch": AiArchetype.Type.HYBRID, "objective": true, "in_way": true,
		"enemy_in_charge": false, "shoot_after_advance": true, "obj_in_rush": true, "obj_in_advance": false}
	var probe := actual.duplicate()
	probe["enemy_in_charge"] = true
	_check(probe, "C")
	_check(actual, "a")
