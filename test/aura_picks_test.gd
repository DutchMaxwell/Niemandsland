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


## GF: Firefight / AoF: Skirmish 3.6.1 picking auras: "If this model is killed, picked models that are deployed lose the
## rule". The bearer falls while "Mid" waits in reserve: the table settles the picks before Mid arrives (the core's
## `fallen_aura_keeps`); from 194 Mid keeps the grant after it arrives, with one line naming the kept rule, and "Near"
## (deployed) loses it as before. RED: without the keep, Mid loses it too.
func _fall_with_one_pick_in_reserve(epoch: int) -> Array:
	var core := _core()
	if core == null:
		return []
	var before := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var army := _board()
	AuraPicks.at_battle_start(army, core)
	var near: GameUnit = army.game_units["Near"]
	var mid: GameUnit = army.game_units["Mid"]
	mid.unit_properties["ambush_reserve"] = true
	_kill(army.game_units["Bearer"])
	AuraPicks.settle()   # the arrival step's look, before the reserve flag clears
	mid.unit_properties["ambush_reserve"] = false   # Mid arrives
	var out := [AuraPicks.live_rules(near, near.get_special_rules()), AuraPicks.live_rules(mid, mid.get_special_rules()),
		AuraPicks.said_lines.duplicate(), army.game_units["Bearer"].unit_properties.has("aura_kept")]
	AiActRecorder.rules_epoch = before
	return out


func test_from_194_a_pick_in_reserve_keeps_a_fallen_auras_grant_when_it_arrives() -> void:
	var out := _fall_with_one_pick_in_reserve(194)
	if out.is_empty():
		return
	assert_array(out[0]).not_contains(["Relentless (aura)"])   # Near was deployed
	assert_array(out[1]).contains(["Relentless (aura)"])   # Mid was in reserve and arrived with it
	assert_array(out[2]).is_equal(["Mid keeps Relentless - it was not on the table when the aura's bearer fell",
		"Near loses Relentless - the aura's bearer has fallen"])


func test_at_193_every_pick_loses_a_fallen_auras_grant_and_nothing_is_recorded() -> void:
	var out := _fall_with_one_pick_in_reserve(193)
	if out.is_empty():
		return
	assert_array(out[0]).not_contains(["Relentless (aura)"])
	assert_array(out[1]).not_contains(["Relentless (aura)"])
	assert_array(out[2]).is_equal(["Near loses Relentless - the aura's bearer has fallen",
		"Mid loses Relentless - the aura's bearer has fallen"])
	assert_bool(out[3]).is_false()   # the bearer carries no kept list below 194


## A table stand-in for `main._sync_unit_property`: records every write and applies it.
class SyncMain:
	extends Node
	var writes := []

	func _sync_unit_property(gu: GameUnit, key: String, value: Variant) -> void:
		if gu.unit_properties.has(key) and gu.unit_properties[key] == value:
			return   # as main: an unchanged value is not sent
		writes.append([gu.unit_id, key, value])
		gu.unit_properties[key] = value


## The kept picks are rules state per unit, so they cross the wire as aura_picks does: from 194 the decision is written
## once through `_sync_unit_property` under a key the network may carry; at 193 nothing is written. RED: a direct write
## (no sync call) or the key off the allowlist.
func test_the_kept_picks_are_written_through_the_sync_under_an_allowlisted_key() -> void:
	assert_bool(preload("res://scripts/network_manager.gd").SYNCABLE_UNIT_PROPERTIES.has("aura_kept")).is_true()
	var main: SyncMain = auto_free(SyncMain.new())
	main.name = "Main"
	get_tree().root.add_child(main)
	var out := _fall_with_one_pick_in_reserve(194)
	var writes := main.writes.duplicate(true)
	main.writes.clear()
	_fall_with_one_pick_in_reserve(193)
	var old := main.writes.duplicate()
	get_tree().root.remove_child(main)
	if out.is_empty():
		return
	assert_array(writes).is_equal([["Bearer", "aura_kept", {"Relentless Aura": ["Mid"]}]])
	assert_array(old).is_empty()


# ---- From rules epoch 197 the auras pick before deployment (the real core: Firefight Dwarf Guilds' Infiltrate Aura) ----

func _deployment_board() -> OPRArmyManager:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for row in [["Bearer", 1, ["Infiltrate Aura"], 50], ["Veteran", 1, [], 60], ["Warrior", 1, [], 35], ["Elite", 1, [], 55],
			["Foe", 2, [], 90]]:
		var u := _unit(army, row[0], row[1], 0.0, row[2])
		u.unit_properties["faction_folder"] = "dwarf_guilds"
		u.unit_properties["cost"] = row[3]
	return army


func _before_deployment_at(epoch: int) -> Dictionary:
	assert_bool(ClassDB.class_exists("NmlCore")).override_failure_message("NmlCore is not loaded").is_true()
	if not ClassDB.class_exists("NmlCore"):
		return {}
	var before := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var army := _deployment_board()
	var core: Object = ClassDB.instantiate("NmlCore")
	var lines := AuraPicks.before_deployment(army, core)
	var claims := {}
	for uid in ["Veteran", "Warrior", "Elite"]:
		claims[uid] = bool(SoloController.reserve_claim_of(army.game_units[uid])["reserve"])
	var battle := AuraPicks.at_battle_start(army, core)
	var out := {"lines": lines, "claims": claims, "battle": battle, "army": army,
		"refusal": CommandPicks.refusal(null, army.game_units["Bearer"], "Infiltrate Aura")}
	AiActRecorder.rules_epoch = before
	return out


func test_from_197_a_pick_with_infiltrate_aura_may_deploy_by_infiltrate() -> void:
	var r := _before_deployment_at(197)
	if r.is_empty():
		return
	var army: OPRArmyManager = r["army"]
	assert_array(army.game_units["Veteran"].unit_properties["special_rules"]).contains(["Infiltrate (aura)"])
	assert_array(army.game_units["Elite"].unit_properties["special_rules"]).contains(["Infiltrate (aura)"])
	assert_array(army.game_units["Warrior"].unit_properties["special_rules"]).not_contains(["Infiltrate (aura)"])
	assert_array(army.game_units["Foe"].unit_properties["special_rules"]).not_contains(["Infiltrate (aura)"])
	assert_dict(r["claims"]).override_failure_message("the dearest two picks deploy by Infiltrate, the third unit does not") \
		.is_equal({"Veteran": true, "Warrior": false, "Elite": true})
	assert_array(r["lines"]).is_equal(["Infiltrate: Bearer's Infiltrate Aura also reaches Veteran and Elite (picked before deployment)"])
	# Battle start keeps the fixed picks, fills no slot and says nothing again; a later click is refused.
	assert_dict(army.game_units["Bearer"].unit_properties["aura_picks"]).is_equal({"Infiltrate Aura": ["Veteran", "Elite"]})
	assert_array(r["battle"]).is_empty()
	assert_str(r["refusal"]).is_equal("Infiltrate Aura picked its units before deployment and keeps them for the battle")


func test_at_196_no_aura_picks_before_deployment() -> void:
	var r := _before_deployment_at(196)
	if r.is_empty():
		return
	var army: OPRArmyManager = r["army"]
	assert_array(r["lines"]).is_empty()
	assert_dict(r["claims"]).override_failure_message("no unit deploys by a picked Infiltrate below 197") \
		.is_equal({"Veteran": false, "Warrior": false, "Elite": false})
	assert_bool(army.game_units["Bearer"].unit_properties.has("aura_picks_fixed")).is_false()
	assert_str(r["refusal"]).is_not_equal("Infiltrate Aura picked its units before deployment and keeps them for the battle")


## A joined hero belongs to its host: its cost counts for the host (Warrior 35 + Hero 30 = 65, the dearest). Online a
## guest may still hold the join as unit ids, not yet rebuilt; it reads them through the table and picks as the host
## does. RED: skipping an id-held hero (Warrior stays 35, the Hero picks as its own unit).
func _joined_board(as_ids: bool) -> OPRArmyManager:
	var army := _deployment_board()
	var hero := _unit(army, "Hero", 1, 0.0, [])
	hero.unit_properties["faction_folder"] = "dwarf_guilds"
	hero.unit_properties["cost"] = 30
	var host: GameUnit = army.game_units["Warrior"]
	hero.unit_properties["attached_to"] = "Warrior" if as_ids else host
	host.unit_properties["attached_heroes"] = ["Hero"] if as_ids else [hero]
	return army


func test_a_joined_hero_held_as_ids_picks_as_the_rebuilt_join() -> void:
	assert_bool(ClassDB.class_exists("NmlCore")).is_true()
	if not ClassDB.class_exists("NmlCore"):
		return
	var before := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 197
	var core: Object = ClassDB.instantiate("NmlCore")
	var picks := []
	for as_ids in [false, true]:
		var army := _joined_board(as_ids)
		AuraPicks.before_deployment(army, core)
		picks.append(army.game_units["Bearer"].unit_properties.get("aura_picks", {}))
	AiActRecorder.rules_epoch = before
	assert_dict(picks[0]).is_equal({"Infiltrate Aura": ["Warrior", "Veteran"]})
	assert_dict(picks[1]).override_failure_message("the id-held join picked otherwise: %s" % [picks]).is_equal(picks[0])


func test_reading_a_deployment_choice_leaves_every_unit_untouched() -> void:
	var army := _joined_board(true)
	var before := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 197
	var saved := {}
	for key in army.game_units:
		saved[key] = army.game_units[key].unit_properties.duplicate(true)
	var pending := AuraPicks.deployment_choices(army)
	AiActRecorder.rules_epoch = before
	assert_int(pending.size()).is_equal(1)
	if pending.is_empty():
		return
	var choice := pending[0]
	assert_int(choice.player).is_equal(1)
	assert_str(choice.bearer).is_equal("Bearer")
	assert_str(choice.aura).is_equal("Infiltrate Aura")
	assert_array(choice.friends.keys()).is_equal(["Elite", "Veteran", "Warrior"])
	assert_array(choice.picks).is_equal(["Warrior", "Veteran"])
	for invalid in [["Hero"], ["Foe"], ["Bearer"], ["Elite", "Elite"], ["Veteran", "Warrior", "Elite"]]:
		assert_bool(choice.choose(invalid)).is_false()
		assert_array(choice.picks).is_equal(["Warrior", "Veteran"])
	assert_bool(choice.choose(["Elite"])).is_true()
	for key in saved:
		assert_dict(army.game_units[key].unit_properties).is_equal(saved[key])


func test_an_explicit_deployment_choice_is_fixed_exactly_once_even_when_empty() -> void:
	var before := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 197
	for ids in [[], ["Warrior"]]:
		var army := _deployment_board()
		var pending := AuraPicks.deployment_choices(army)
		assert_int(pending.size()).is_equal(1)
		if pending.is_empty():
			continue
		assert_bool(pending[0].choose(ids)).is_true()
		var lines := AuraPicks.apply_deployment(army, pending)
		var recipients := "no other unit" if ids.is_empty() else "Warrior"
		assert_array(lines).is_equal(["Bearer's Infiltrate Aura reaches " + recipients])
		assert_array(AuraPicks.apply_deployment(army, pending)).is_empty()
		assert_array(AuraPicks.deployment_choices(army)).is_empty()
		assert_array(AuraPicks.at_battle_start(army)).is_empty()
		assert_dict(army.game_units["Bearer"].unit_properties["aura_picks"]).is_equal({"Infiltrate Aura": ids})
		for key in ["Veteran", "Elite", "Warrior", "Foe"]:
			assert_bool(army.game_units[key].unit_properties.special_rules.has("Infiltrate (aura)")).is_equal(ids.has(key))
	AiActRecorder.rules_epoch = before
