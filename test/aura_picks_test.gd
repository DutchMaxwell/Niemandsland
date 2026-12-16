extends GdUnitTestSuite
## Skirmish auras at battle start (`AuraPicks.at_battle_start`): each picking aura reaches the owner's picks, else the
## nearest living friendly units, and each picked unit gets "<X> (aura)" once, with one battle-log line per aura. Which
## auras pick is the core's (`NmlCore.picked_auras`, tested in the core); the real core's nearest-picks rule is used, the
## aura answer comes from a stand-in so the table's part is tested before the catalogue carries skirmish aura rows.

const IN2M := 0.0254


class AuraCore:
	extends RefCounted
	var real: Object
	var auras := {}   # unit id -> Array of aura names that pick

	func picked_auras(profile: Dictionary, _epoch: int) -> PackedStringArray:
		return PackedStringArray(auras.get(str(profile.get("unit_id", "")), []))

	func battle_aura_picks(bearer: String, aura: String, chosen: PackedStringArray, player: int,
			at: Vector2, others: Array, has_grant: Callable) -> Dictionary:
		return real.battle_aura_picks(bearer, aura, chosen, player, at, others, has_grant)


func _unit(army: OPRArmyManager, uid: String, player: int, x_in: float, rules: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": player, "name": uid, "quality": 4, "defense": 4, "special_rules": rules, "game_system": "gff"}
	var m := ModelInstance.new()
	m.is_alive = true
	m.unit = u
	m.properties = {"weapons": [], "equipment": []}
	var n := Node3D.new()
	add_child(n)
	n.global_position = Vector3(x_in * IN2M, 0, 0)
	m.node = n
	u.models.append(m)
	army.game_units[uid] = u
	return u


func _board() -> OPRArmyManager:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	_unit(army, "Bearer", 1, 0.0, ["Relentless Aura"])
	_unit(army, "Near", 1, 3.0, [])
	_unit(army, "Mid", 1, 6.0, [])
	_unit(army, "Far", 1, 20.0, [])
	_unit(army, "Foe", 2, 1.0, [])
	return army


func _core() -> AuraCore:
	assert_bool(ClassDB.class_exists("NmlCore")).override_failure_message("NmlCore is not loaded (bash core/install_gdextension.sh, then re-import)").is_true()
	if not ClassDB.class_exists("NmlCore"):
		return null
	var c := AuraCore.new()
	c.real = ClassDB.instantiate("NmlCore")
	c.auras = {"Bearer": ["Relentless Aura"]}
	return c


func test_the_nearest_friends_get_the_aura_and_it_is_said() -> void:
	var core := _core()
	if core == null:
		return   # the nearest rule lives in the core; CI builds the extension
	var army := _board()
	var lines := AuraPicks.at_battle_start(army, core)
	assert_array(army.game_units["Near"].unit_properties["special_rules"]).contains(["Relentless (aura)"])
	assert_array(army.game_units["Mid"].unit_properties["special_rules"]).contains(["Relentless (aura)"])
	assert_array(army.game_units["Far"].unit_properties["special_rules"]).not_contains(["Relentless (aura)"])
	assert_array(army.game_units["Foe"].unit_properties["special_rules"]).not_contains(["Relentless (aura)"])
	assert_dict(army.game_units["Bearer"].unit_properties["aura_picks"]).is_equal({"Relentless Aura": ["Near", "Mid"]})
	assert_array(lines).is_equal(["Relentless: Bearer's Relentless Aura also reaches Near (nearest) and Mid (nearest)"])


func test_the_owners_pick_stands_and_the_rest_is_filled_once() -> void:
	var core := _core()
	if core == null:
		return
	var army := _board()
	army.game_units["Bearer"].unit_properties["aura_picks"] = {"Relentless Aura": ["Far"]}
	AuraPicks.at_battle_start(army, core)
	AuraPicks.at_battle_start(army, core)   # a second start (a reload) grants nothing twice
	assert_array(army.game_units["Bearer"].unit_properties["aura_picks"]["Relentless Aura"]).is_equal(["Far", "Near"])
	assert_int((army.game_units["Far"].unit_properties["special_rules"] as Array).count("Relentless (aura)")).is_equal(1)
	assert_array(army.game_units["Mid"].unit_properties["special_rules"]).not_contains(["Relentless (aura)"])


func test_a_partial_choice_breaks_the_tie_by_key_and_restarts_without_stacking() -> void:
	var army := _board()
	var aura := "Piercing Charge Aura"
	var grant := "Piercing Charge (aura)"
	var bearer: Dictionary = army.game_units["Bearer"].unit_properties
	bearer.merge({"game_system": "aofs", "faction_folder": "beastmen", "special_rules": [aura],
		"aura_picks": {aura: ["Far"]}}, true)
	army.game_units["Far"].unit_properties["special_rules"] = [grant]
	_unit(army, "Alpha", 1, -3.0, [])
	var line := "Piercing Charge: Bearer's Piercing Charge Aura also reaches Far and Alpha"
	var epoch := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 111
	var first := AuraPicks.at_battle_start(army)
	# Restore the saved unit properties on a fresh board, with the same model centres.
	var loaded := _board()
	_unit(loaded, "Alpha", 1, -3.0, [])
	for key in army.game_units:
		var saved := GameUnit.from_dict(JSON.parse_string(JSON.stringify(army.game_units[key].to_dict())))
		loaded.game_units[key].unit_properties = saved.unit_properties
	var again := AuraPicks.at_battle_start(loaded)
	AiActRecorder.rules_epoch = epoch
	assert_array(first).is_equal([line + " (nearest)"])
	assert_array(again).is_equal([line])
	for board in [army, loaded]:
		assert_array(board.game_units["Bearer"].unit_properties["aura_picks"][aura]).is_equal(["Far", "Alpha"])
		assert_array(board.game_units["Far"].unit_properties["special_rules"]).is_equal([grant])
		assert_array(board.game_units["Alpha"].unit_properties["special_rules"]).is_equal([grant])
		assert_array(board.game_units["Near"].unit_properties["special_rules"]).is_empty()


func test_an_aura_the_core_does_not_name_picks_nothing() -> void:
	var core := _core()
	if core == null:
		return
	core.auras = {}
	var army := _board()
	assert_array(AuraPicks.at_battle_start(army, core)).is_empty()
	assert_bool(army.game_units["Bearer"].unit_properties.has("aura_picks")).is_false()


func _kill(u: GameUnit) -> void:
	for m in u.models:
		(m as ModelInstance).is_alive = false


func test_a_fallen_bearer_takes_the_grant_from_its_picks_and_says_so_once() -> void:
	var core := _core()
	if core == null:
		return
	var army := _board()
	AuraPicks.at_battle_start(army, core)
	var near: GameUnit = army.game_units["Near"]
	assert_array(AuraPicks.live_rules(near, near.get_special_rules())).contains(["Relentless (aura)"])   # bearer alive
	_kill(army.game_units["Bearer"])
	assert_array(AuraPicks.live_rules(near, near.get_special_rules())).not_contains(["Relentless (aura)"])
	AuraPicks.live_rules(near, near.get_special_rules())   # read again: said once only
	assert_array(AuraPicks.said_lines).is_equal(["Near loses Relentless - the aura's bearer has fallen"])


## The book: only the PICKED models lose the rule - the bearer's own unit keeps its imported base when the bearer falls.
## RED: the own-unit drop put back -> the host loses "Relentless".
func test_a_fallen_joined_bearer_leaves_its_own_unit_the_imported_base() -> void:
	var core := _core()
	if core == null:
		return
	var army := _board()
	var host: GameUnit = army.game_units["Near"]
	var hero: GameUnit = army.game_units["Bearer"]
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	host.unit_properties["special_rules"] = ["Relentless"]   # the import's expansion of the hero's aura
	host.unit_properties["aura_granted"] = ["Relentless"]
	AuraPicks.at_battle_start(army, core)
	assert_array(AuraPicks.live_rules(host, host.get_special_rules())).contains(["Relentless"])
	_kill(hero)
	assert_array(AuraPicks.live_rules(host, host.get_special_rules())).contains(["Relentless"])


func test_only_the_last_joined_bearer_loses_the_picked_mark_and_keeps_native() -> void:
	var army := _board()
	var host: GameUnit = army.game_units["Bearer"]
	var near: GameUnit = army.game_units["Near"]
	var aura := "Piercing Charge Aura"
	host.unit_properties.merge({"game_system": "aofs", "faction_folder": "beastmen", "special_rules": [aura],
		"aura_picks": {aura: ["Near", "Mid"]}}, true)
	near.unit_properties["special_rules"] = ["Piercing Charge"]
	var heroes := [_unit(army, "A", 1, 0.0, [aura]), _unit(army, "B", 1, 0.0, [aura])]
	host.unit_properties["attached_heroes"] = heroes
	AuraPicks.at_battle_start(army)
	var granted := ["Piercing Charge", "Piercing Charge (aura)"]
	for fallen in [host, heroes[0], heroes[1]]:
		_kill(fallen)
		var expected := ["Piercing Charge"] if fallen == heroes[1] else granted
		assert_array(BattleSim.unit_profile_dyn(near).special_rules).is_equal(expected)
		assert_array(AuraPicks.live_rules(near, near.get_special_rules())).is_equal(expected)
	assert_array(AuraPicks.said_lines).is_equal(["Near loses Piercing Charge - the aura's bearer has fallen"])
	assert_array(near.get_special_rules()).is_equal(granted)


func test_without_picks_nothing_is_lost() -> void:
	var core := _core()
	if core == null:
		return
	core.auras = {}   # an earlier epoch / a mass-battle book: the core names no picking aura
	var army := _board()
	var host: GameUnit = army.game_units["Near"]
	host.unit_properties["special_rules"] = ["Relentless"]
	host.unit_properties["aura_granted"] = ["Relentless"]
	AuraPicks.at_battle_start(army, core)
	_kill(army.game_units["Bearer"])
	assert_array(AuraPicks.live_rules(host, host.get_special_rules())).is_equal(["Relentless"])


## The battle's table freed (a new scene, the next suite): reading a rule list neither errors nor drops anything.
## RED: live_rules without the validity check -> "previously freed" script error.
func test_a_freed_table_takes_nothing() -> void:
	var army: OPRArmyManager = OPRArmyManager.new()
	AuraPicks._army = weakref(army)
	army.free()
	var u := GameUnit.new()
	u.unit_properties = {"special_rules": ["Relentless (aura)"]}
	assert_array(AuraPicks.live_rules(u, u.get_special_rules())).is_equal(["Relentless (aura)"])
	assert_object(AuraPicks.army_ref()).is_null()
