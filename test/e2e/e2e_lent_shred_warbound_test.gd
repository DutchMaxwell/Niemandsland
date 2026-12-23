extends GdUnitTestSuite
## A lent Shred (a real spell cast on the real table) beside a unit rule of the same effect under another name
## (Warbound) is two different rules: both pay one extra wound per unmodified Defense roll of 1, as the weapon's
## printed Shred beside Warbound already does (EPOCH_124_SHRED_STACKS). From epoch 199; below it the old table stays.

var _t: SkirmishTable
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0
	if _t != null:
		_t.teardown()
	_t = null


func _face(face: int) -> void:
	for s in range(1, 1000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if rng.randi_range(1, 6) == face:
			_t.main.seed_tray_rng(s)
			return


## One table: a Battle Brothers caster with Blessed Ammo (threshold 3) on a War Disciples shooter with Warbound,
## a 60-attack Quality 2 rifle, a single enemy 14" away with Defense 6 and 99 wounds. Returns the wounds and the
## Shred/Warbound lines of the battle log.
func _run(cast: bool, warbound: bool, printed: bool, epoch: int) -> Dictionary:
	AiActRecorder.rules_epoch = epoch
	_t = await SkirmishTable.boot(self, "H")
	var caster := _t.unit("gf", 1, "Caster", 1, 1, 0.0, 6.0,
		{"name": "Staff", "range_in": 0, "attacks": 0, "count": 1, "rules": []}, ["Caster(3)"])
	caster.unit_properties["faction_folder"] = "battle_brothers"
	caster.casts_current = 3
	var shooter := _t.unit("gf", 1, "Shooter", 1, 1, 0.0, 0.0,
		{"name": "Rifle", "range_in": 24, "attacks": 60, "count": 1,
			"rules": ["Shred"] if printed else []},
		["Warbound"] if warbound else [])
	shooter.unit_properties["faction_folder"] = "war_disciples"
	shooter.unit_properties["quality"] = 2
	var target := _t.unit("gf", 2, "Target", 1, 1, 14.0, 0.0,
		{"name": "Club", "range_in": 0, "attacks": 0, "count": 1, "rules": []}, [])
	target.unit_properties["defense"] = 6
	var tm := target.models[0] as ModelInstance
	tm.wounds_max = 99
	tm.wounds_current = 99
	if cast:
		assert_bool(await _t.start(caster)).override_failure_message("caster starts: %s" % [_t.lines]).is_true()
		var entry := SpellsRegistry.entry_for("gf", "battle_brothers", "Blessed Ammo")
		assert_bool(not entry.is_empty()).is_true()
		_face(6)
		await SoloHarness.cast(_t.main, caster, entry, [shooter], caster)
		await _t.end(caster)
		assert_bool(await _t.start(target)).override_failure_message("target turn starts: %s" % [_t.lines]).is_true()
		await _t.end(target)
	assert_bool(await _t.start(shooter)).override_failure_message("shooter starts: %s" % [_t.lines]).is_true()
	_t.main.seed_tray_rng(7)
	await _t.shoot(shooter, target)
	var shred: Array = []
	for l in _t.lines:
		var s := str(l)
		if s.find("Defense roll") != -1 and (s.find("Shred") != -1 or s.find("Warbound") != -1):
			shred.append(s)
	var out := {"wounds": 99 - tm.wounds_current, "shred": shred, "lines": _t.lines.duplicate()}
	_t.teardown()
	_t = null
	return out


func _table(rows: Array) -> String:
	return "\n".join(rows)


func test_a_lent_shred_counts_beside_warbound(timeout := 240000) -> void:
	var rows: Array = []
	var at := {}
	for c in [
		["bare", false, false, false],
		["Warbound", false, true, false],
		["lent Shred", true, false, false],
		["Warbound + printed", false, true, true],
		["Warbound + lent", true, true, false],
		["Warbound + printed + lent", true, true, true],
	]:
		var r: Dictionary = await _run(bool(c[1]), bool(c[2]), bool(c[3]), 199)
		at[str(c[0])] = r
		rows.append("E199 %s: wounds=%d | %s" % [str(c[0]), int(r["wounds"]), " || ".join(r["shred"])])
	var old_printed: Dictionary = await _run(false, true, true, 198)
	var old_lent: Dictionary = await _run(true, true, false, 198)
	rows.append("E198 Warbound + printed: wounds=%d | %s" % [int(old_printed["wounds"]), " || ".join(old_printed["shred"])])
	rows.append("E198 Warbound + lent: wounds=%d | %s" % [int(old_lent["wounds"]), " || ".join(old_lent["shred"])])
	var table := _table(rows)
	print(table)
	var bare: int = int(at["bare"]["wounds"])
	var one: int = int(at["Warbound"]["wounds"]) - bare
	var two: int = int(at["Warbound + printed"]["wounds"]) - bare
	assert_int(one).override_failure_message(table).is_greater(0)
	assert_int(two).override_failure_message(table).is_equal(2 * one)
	assert_int(int(at["lent Shred"]["wounds"])).override_failure_message(table).is_equal(bare + one)
	assert_int(int(at["Warbound + lent"]["wounds"])).override_failure_message(table).is_equal(bare + two)
	assert_int(int(at["Warbound + printed + lent"]["wounds"])).override_failure_message(table).is_equal(bare + two)
	assert_int(int(old_lent["wounds"])).override_failure_message(table).is_equal(int(old_printed["wounds"]) - one)
