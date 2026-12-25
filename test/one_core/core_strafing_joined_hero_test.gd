extends GdUnitTestSuite
## GF and AoF Core Rules v3.6.1 p. 2, Hero: a joined Hero is part of its unit, and from rules version 199 the Hero left
## alone IS the unit. A player's real drag of a Crossing Strike / Strafing bearer over the Hero's base strikes at both
## doors (open activation: the core; no session: the table), also while the unit's own models stand elsewhere; below
## 199 and for a unit really gone nothing strikes.

const Hand := preload("res://test/support/hand_wounds_facade.gd")
const INCH := 0.0254
const ARMY_ID := {"gf": "ewbra8nv3nq3k27p", "aof": "TciwNI3AOMXAM-dr"}

var _t: SkirmishTable


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = true
	if _t != null:
		_t.teardown()
	_t = null


func _gun(sys: String) -> Dictionary:
	var rule := "Crossing Strike" if sys == "gf" else "Strafing"
	return {"name": "Strafe Gun", "type": "ArmyBookWeapon", "range": 24, "attacks": 2, "count": 1,
		"specialRules": [{"name": rule, "type": "ArmyBookRule"}], "label": "Strafe Gun"}


func _row(id: String, name: String, size: int, sys: String, rules: Array = [], loadout: Array = [], join: Variant = null) -> Dictionary:
	return {"id": id, "selectionId": id, "name": name, "size": size, "cost": 10, "quality": 4, "defense": 4,
		"rules": rules, "weapons": loadout, "loadout": loadout, "combined": false, "joinToUnit": join,
		"armyId": ARMY_ID[sys]}


## The list goes through the table's real import door: build_army_offline, _on_opr_army_imported and spawn_army.
func _import(sys: String, kind: String, player: int, ai: bool) -> void:
	var units: Array = []
	if kind == "bearer":
		units = [_row("fx_bearer_%s" % sys, "Bearer", 1, sys, [], [_gun(sys)])]
	else:
		var host_id := "fx_host_%s" % sys
		units = [_row(host_id, "Host", 3, sys),
			_row("fx_hero_%s" % sys, "Hero", 1, sys, [{"name": "Hero", "label": "Hero"}], [], host_id)]
	var data := {"id": "fx_%s_%s" % [sys, kind], "name": "Fixture %s %s" % [sys, kind], "gameSystem": sys,
		"listPoints": 100, "pointsLimit": 1000, "units": units}
	var army := await _t.import_data(data, player, ai)
	assert_object(army).override_failure_message("the list did not build").is_not_null()


func _named(n: String) -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		if u.get_name() == n:
			return u
	return null


func _place(u: GameUnit, x_in: float, z_in: float) -> void:
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.global_position = Vector3(x_in * INCH, 0.0, (z_in + i * 1.6) * INCH)


func _setup(sys: String, host_alive: bool, hero_alive: bool, epoch: int) -> Dictionary:
	_t = await SkirmishTable.boot(self, "S")
	assert_bool(_t.main.set_table_system(sys, "P1")).override_failure_message("the table took %s" % sys).is_true()
	await _import(sys, "bearer", 1, false)
	await _import(sys, "host", 2, true)
	_t.main.seed_tray_rng(1)
	var bearer := _named("Bearer")
	var host := _named("Host")
	var hero := _named("Hero")
	assert_object(bearer).override_failure_message("no imported Bearer").is_not_null()
	assert_object(host).override_failure_message("no imported Host").is_not_null()
	assert_object(hero).override_failure_message("no imported Hero").is_not_null()
	assert_bool(hero.get_attached_to() == host).override_failure_message("the imported Hero did not join Host").is_true()
	_place(bearer, 0.0, 0.0)
	_place(host, 12.0, 12.0)
	_place(hero, 3.0, 0.0)
	if not host_alive:
		for m in host.models:
			(m as ModelInstance).is_alive = false
	if not hero_alive:
		for m in hero.models:
			(m as ModelInstance).is_alive = false
	_t.need_epoch(epoch)
	return {"bearer": bearer, "host": host, "hero": hero}


func _drag(units: Dictionary, core_door: bool) -> Array:
	var bearer: GameUnit = units["bearer"]
	var start := _t.lines.size()
	if core_door:
		assert_bool(await _t.start(bearer)).override_failure_message("no Start").is_true()
	else:
		GraphicsSettings.enforce_movement_limit = false
		bearer.is_activated = true
	await _t.walk(bearer, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	if core_door:
		await _t.end(bearer)
	return _t.lines.slice(start)


func _text(lines: Array, needle := "") -> String:
	var picked: Array = lines if needle.is_empty() else lines.filter(func(l: String) -> bool: return l.contains(needle))
	return "\n".join(PackedStringArray(picked))


func test_gf_table_door_strikes_the_lone_hero_under_his_name_and_opens_hand_wounds() -> void:
	var u := await _setup("gf", false, true, AiActRecorder.EPOCH_199_MARK_GRANTS)
	var lines := await _drag(u, false)
	var why := _text(lines)
	assert_str(why).contains("passes over Hero")
	assert_str(why).contains("Bearer fires at Hero: the rules core cannot resolve this shot")
	assert_str(why).contains("free roll: roll it in the dice tray and apply the wounds by hand")
	assert_bool(HandWounds.is_open(_t.main, u["hero"])).override_failure_message(why).is_true()
	var hero: GameUnit = u["hero"]
	assert_bool(Hand.wheel(_t.main, (hero.models[0] as ModelInstance).node).get("delete_model").enabled) \
		.override_failure_message("the Hero can be wounded by hand: %s" % why).is_true()
	Hand.remove(_t.main, hero.models[0] as ModelInstance)
	assert_int(hero.get_alive_count()).is_equal(0)
	assert_str(_text(_t.lines, "removed by hand")).contains("Hero")


func test_aof_table_door_strikes_the_lone_hero_under_his_name() -> void:
	var u := await _setup("aof", false, true, AiActRecorder.EPOCH_199_MARK_GRANTS)
	var lines := await _drag(u, false)
	var why := _text(lines)
	assert_str(why).contains("passes over Hero")
	assert_str(why).contains("Bearer fires at Hero: the rules core cannot resolve this shot")
	assert_str(why).contains("free roll: roll it in the dice tray and apply the wounds by hand")
	assert_bool(HandWounds.is_open(_t.main, u["hero"])).override_failure_message(why).is_true()


func test_gf_table_door_strikes_the_unit_when_only_the_heros_base_is_crossed() -> void:
	var u := await _setup("gf", true, true, AiActRecorder.EPOCH_199_MARK_GRANTS)
	var lines := await _drag(u, false)
	var why := _text(lines)
	assert_str(why).contains("passes over Host")
	assert_str(why).contains("Bearer fires at Host: the rules core cannot resolve this shot")
	assert_str(why).not_contains("passes over Hero")
	assert_bool(HandWounds.is_open(_t.main, u["host"])).override_failure_message(why).is_true()


func test_aof_table_door_strikes_the_unit_when_only_the_heros_base_is_crossed() -> void:
	var u := await _setup("aof", true, true, AiActRecorder.EPOCH_199_MARK_GRANTS)
	var lines := await _drag(u, false)
	var why := _text(lines)
	assert_str(why).contains("passes over Host")
	assert_str(why).contains("Bearer fires at Host: the rules core cannot resolve this shot")
	assert_str(why).not_contains("passes over Hero")


func test_gf_core_door_strikes_the_unit_when_only_the_heros_base_is_crossed() -> void:
	var u := await _setup("gf", true, true, AiActRecorder.EPOCH_199_MARK_GRANTS)
	var lines := await _drag(u, true)
	var why := _text(lines)
	assert_str(why).contains("passes over Host")
	assert_str(why).not_contains("passes over Hero")


func test_aof_core_door_strikes_the_unit_when_only_the_heros_base_is_crossed() -> void:
	var u := await _setup("aof", true, true, AiActRecorder.EPOCH_199_MARK_GRANTS)
	var lines := await _drag(u, true)
	var why := _text(lines)
	assert_str(why).contains("passes over Host")
	assert_str(why).not_contains("passes over Hero")


func test_at_198_the_heros_base_still_does_not_strike() -> void:
	var u := await _setup("gf", true, true, 198)
	var lines := await _drag(u, false)
	var why := _text(lines)
	assert_str(why).not_contains("passes over")
	assert_str(why).not_contains("fires at")


func test_a_unit_really_gone_is_no_target() -> void:
	var u := await _setup("gf", false, false, AiActRecorder.EPOCH_199_MARK_GRANTS)
	var lines := await _drag(u, false)
	var why := _text(lines)
	assert_str(why).not_contains("passes over")
	assert_str(why).not_contains("fires at")
