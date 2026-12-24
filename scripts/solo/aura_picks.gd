class_name AuraPicks
extends RefCounted
## Skirmish auras (Grimdark Future: Firefight / AoF: Skirmish army books, 3.6.1): "This model's unit and up to 2 friendly
## units picked before the start of the game get X. If this model is killed, picked models that are deployed lose the rule."
## Which auras pick is the core's (`NmlCore.picked_auras`: the skirmish books, from the skirmish catalogue epoch); here the
## table grants "<X> (aura)" before deployment or at battle start and logs it. The owner's own picks ride `aura_picks` (rule ->
## unit ids, synced); only auras still unfixed at battle start fill vacancies with the nearest living friends.

const MARK := " (aura)"

## The table that started the battle (`at_battle_start`), held WEAKLY: a static must never keep a node or a closure over one
## alive past its scene (engine shutdown frees statics after the objects - a strong reference double-frees there).
static var _army: WeakRef = null
static var _said := {}   # "<unit id>|<rule>" already logged as lost
## Every loss line said since battle start (what the battle log received; the tests read it).
static var said_lines: Array[String] = []


## The battle's table, or null once it is freed.
static func army_ref() -> OPRArmyManager:
	return _army.get_ref() as OPRArmyManager if _army != null else null


## Use the same disambiguating number as the army tray.
static func display_name(unit: GameUnit) -> String:
	return unit.get_name() + str(unit.unit_properties.get("display_suffix", ""))


## A detached choice for one host and aura. The core supplies the default picks and their log
## line. Editing a choice changes neither the units nor their synced properties.
class DeploymentPick:
	# GFF / AoFS 3.6.1 picking auras, as in nml-core unit::battle_aura_picks.
	const LIMIT := 2

	var player: int
	var bearer: String
	var aura: String
	var friends: Dictionary[String, String] = {}   # other friendly host ids -> names, in id order
	var picks: Array[String] = []
	var line: String
	var bearer_name: String

	func _init(side: int, rows: Array, decision: Dictionary) -> void:
		player = side
		bearer = decision.bearer
		aura = decision.aura
		picks.assign(decision.picks)
		line = decision.line
		for row in rows:
			if row[0] == bearer:
				bearer_name = row[1]
			else:
				friends[row[0]] = row[1]

	## Reject the whole edit on a duplicate, a non-friend or an excess pick. Empty is a choice.
	func choose(ids: Array) -> bool:
		if ids.size() > LIMIT:
			return false
		var names: PackedStringArray = []
		for id in ids:
			if not id is String or not friends.has(id) or ids.count(id) != 1:
				return false
			names.append(friends[id])
		picks.assign(ids)
		line = "%s's %s reaches %s" % [bearer_name, aura, "no other unit" if names.is_empty() else " and ".join(names)]
		return true


## Keep the automatic path: read and immediately fix the core's choices.
static func before_deployment(army: OPRArmyManager, core: Object = null) -> Array[String]:
	if army == null:
		return []
	if core == null:
		core = ClassDB.instantiate("NmlCore")
	return apply_deployment(army, deployment_choices(army, core), core)


## Read the pending auras from epoch 197. Use shared state only, including joined heroes'
## costs and rules. The core orders the default picks by cost, then key, without positions or dice.
static func deployment_choices(army: OPRArmyManager, core: Object = null) -> Array[DeploymentPick]:
	var choices: Array[DeploymentPick] = []
	if army == null:
		return choices
	if core == null:
		core = ClassDB.instantiate("NmlCore")
	var sides: Dictionary = {}   # player -> [[key, name, player, cost, rules], ...] of its host units, in key order
	var uids: Array = army.game_units.keys()
	uids.sort()
	for uid in uids:
		var u := army.game_units[uid] as GameUnit
		# A joined hero belongs to its host. A join not yet rebuilt after a load or a transfer is still the other unit's
		# id: read it through the table by that id (every table holds it), so each table builds the same units.
		if u == null:
			continue
		var host: Variant = u.unit_properties.get("attached_to", null)
		if host is GameUnit or (host is String and not (host as String).is_empty()):
			if not host is GameUnit and army.game_units.get(host) == null:
				push_warning("AuraPicks.deployment_choices: %s's host %s is not on the table; the hero picks as no unit" % [u.get_name(), host])
			continue
		var player := int(u.unit_properties.get("player_id", 0))
		var cost := u.get_cost()
		var rules: Array = Array(u.get_special_rules())
		for h in u.get_attached_heroes():
			var hero := h as GameUnit if h is GameUnit else army.game_units.get(str(h)) as GameUnit
			if hero == null:
				push_warning("AuraPicks.deployment_choices: %s's joined hero %s is not on the table; its cost and rules are left out" % [u.get_name(), str(h)])
				continue
			cost += hero.get_cost()
			rules += Array(hero.get_special_rules())
		(sides.get_or_add(player, []) as Array).append([str(uid), u.get_name(), player, cost, PackedStringArray(rules)])
	var players: Array = sides.keys()
	players.sort()
	for player in players:
		var first := army.game_units[sides[player][0][0]] as GameUnit
		for pick in core.deployment_aura_picks(RulesRegistry.system_of_unit(first), RulesRegistry.faction_of_unit(first),
				sides[player], AiActRecorder.rules_epoch):
			var bearer := army.game_units.get(str(pick.bearer)) as GameUnit
			if bearer == null or (bearer.unit_properties.get("aura_picks_fixed", []) as Array).has(str(pick.aura)):
				continue   # picked already: a second call changes nothing
			choices.append(DeploymentPick.new(player, sides[player], pick))
	return choices


## Fix the chosen recipients before placement, granting deployment rules immediately. A
## repeated call (even with the same choices) leaves the units and battle log alone.
static func apply_deployment(army: OPRArmyManager, choices: Array[DeploymentPick], core: Object = null) -> Array[String]:
	var lines: Array[String] = []
	if army == null or choices.is_empty():
		return lines
	if core == null:
		core = ClassDB.instantiate("NmlCore")
	var has_grant := func(key: String, grant: String) -> bool:
		var target := army.game_units.get(key) as GameUnit
		return target != null and target.unit_properties.get("special_rules", []).has(grant)
	for pick in choices:
		var bearer := army.game_units.get(pick.bearer) as GameUnit
		if bearer == null or bearer.unit_properties.get("aura_picks_fixed", []).has(pick.aura):
			continue
		# No candidates: the core's plan keeps the picks as given and names the grant each new recipient gets.
		var plan: Dictionary = core.battle_aura_picks(pick.bearer, pick.aura, PackedStringArray(pick.picks),
			pick.player, Vector2.ZERO, [], has_grant)
		for key in plan.add:
			var target := army.game_units.get(key) as GameUnit
			if target != null:
				target.unit_properties["special_rules"] = (target.unit_properties.get("special_rules", []) as Array) + [plan.grant]
		var by_rule: Dictionary = (bearer.unit_properties.get("aura_picks", {}) as Dictionary).duplicate(true)
		by_rule[pick.aura] = plan.picks
		bearer.unit_properties["aura_picks"] = by_rule
		bearer.unit_properties["aura_picks_fixed"] = (bearer.unit_properties.get("aura_picks_fixed", []) as Array) + [pick.aura]
		lines.append(pick.line)
		for note in plan.get("log", []):
			lines.append(str(note))   # a pick beyond the cap is dropped and said
	return lines


## At battle start: every picking aura of every unit reaches its picks (the owner's, then the nearest), each picked unit
## gets "<X> (aura)" once. Returns one battle-log line per aura. `core` is for the tests; null builds one when needed.
## An aura whose picks were fixed before deployment (`before_deployment`) keeps them as they are, said already.
static func at_battle_start(army: OPRArmyManager, core: Object = null) -> Array[String]:
	var lines: Array[String] = []
	if core == null:
		core = ClassDB.instantiate("NmlCore")
	if army == null:
		return lines
	_army = weakref(army)
	_said.clear()
	said_lines.clear()
	var others: Array = []
	for uid in army.game_units:
		var c: Variant = BattleSim._living_centre(army.game_units[uid])
		if c != null:
			others.append([str(uid), int((army.game_units[uid] as GameUnit).unit_properties.get("player_id", 0)), true, c])
	var uids: Array = army.game_units.keys()
	uids.sort()
	var has_grant := func(key: String, grant: String) -> bool:
		var target := army.game_units.get(key) as GameUnit
		return target != null and target.unit_properties.get("special_rules", []).has(grant)
	for uid in uids:
		var u := army.game_units[uid] as GameUnit
		var at: Variant = BattleSim._living_centre(u)
		if at == null:
			continue
		var picks_by_rule: Dictionary = (u.unit_properties.get("aura_picks", {}) as Dictionary).duplicate(true)
		var fixed: Array = u.unit_properties.get("aura_picks_fixed", [])
		for aura in core.picked_auras(BattleSim._unit_profile(u), AiActRecorder.rules_epoch):
			if fixed.has(aura):
				continue
			var chosen: Array = picks_by_rule.get(aura, [])
			var plan: Dictionary = core.battle_aura_picks(str(uid), aura, PackedStringArray(chosen),
				int(u.unit_properties.get("player_id", 0)), at, others, has_grant)
			picks_by_rule[aura] = plan.picks
			for key in plan.add:
				var target := army.game_units.get(key) as GameUnit
				if target != null:
					target.unit_properties["special_rules"] = (target.unit_properties.get("special_rules", []) as Array) + [plan.grant]
			var base := str(aura).trim_suffix(" Aura")
			var names := PackedStringArray()
			for k in plan.picks:
				var t := army.game_units.get(k) as GameUnit
				if t == null:
					continue
				names.append(t.get_name() + ("" if chosen.has(k) else " (nearest)"))
			lines.append("%s: %s's %s also reaches %s" % [base, u.get_name(), aura, " and ".join(names)] if not names.is_empty()
				else "%s: %s's %s reaches no other unit" % [base, u.get_name(), aura])
			for note in plan.get("log", []):
				lines.append(str(note))
		if not picks_by_rule.is_empty():
			u.unit_properties["aura_picks"] = picks_by_rule
	return lines


## The rules `u` has now, as every reader of the core takes them: a picked skirmish aura ends with its bearer, and a member of
## a joined unit reads what a living member's aura gives it (GF / AoF; `NmlCore.joined_aura_rules`).
static func live_rules(u: GameUnit, rules: Array) -> Array:
	var live := _picked_rules(u, rules)
	if u == null or not (u.is_attached() or u.get_attached_heroes().size() > 0):
		return live
	return CoreActivation.rules_core().joined_aura_rules(RulesRegistry.system_of_unit(u), RulesRegistry.faction_of_unit(u), live,
		_members(u.get_attached_to() if u.is_attached() else u), AiActRecorder.rules_epoch)


## The live table only packs the source chains and reports each loss once.
static func _picked_rules(u: GameUnit, rules: Array) -> Array:
	var army := army_ref()
	if army == null or u == null:
		return rules
	var sources := []
	for value in army.game_units.values():
		var bearer := value as GameUnit
		if bearer == null:
			continue
		var picks: Dictionary = bearer.unit_properties.get("aura_picks", {})
		if picks.is_empty():
			continue
		var members := _members(bearer)
		for aura in picks:
			var kept := _fallen_keeps(bearer, str(aura), picks[aura], members)
			sources.append([str(aura), picks[aura] if kept.is_empty() else (picks[aura] as Array).filter(func(k): return not kept.has(k)), members])
	if sources.is_empty():
		return rules
	var plan: Dictionary = CoreActivation.rules_core().live_aura_rules(u.unit_id, u.get_special_rules(), rules, sources)
	if plan.is_empty():
		return rules
	for r in plan.lost:
		var key := "%s|%s" % [u.unit_id, r]
		if not _said.has(key):
			_said[key] = true
			_say("%s loses %s - the aura's bearer has fallen" % [u.get_name(), str(r).trim_suffix(MARK)])
	return plan.rules


## Before a reserve unit arrives: settle every fallen aura's picks while the arriving pick is still off the table.
static func settle() -> void:
	var army := army_ref()
	if army == null:
		return
	for value in army.game_units.values():
		var bearer := value as GameUnit
		if bearer == null:
			continue
		var picks: Dictionary = bearer.unit_properties.get("aura_picks", {})
		for aura in picks:
			_fallen_keeps(bearer, str(aura), picks[aura], _members(bearer))


## From rules epoch 194 a pick that is not on the table when its bearer's chain falls keeps the grant: the core decides
## once, at the first look after the fall, and the bearer keeps the answer (saved with the unit).
static func _fallen_keeps(bearer: GameUnit, aura: String, ids: Array, members: Array) -> Array:
	var stored: Dictionary = bearer.unit_properties.get("aura_kept", {})
	if stored.has(aura):
		return stored[aura]
	var decided := stored.duplicate(true)   # a fresh value, or the sync below sees no change and sends nothing
	var plan := _keep_plan(aura, ids, members)
	if plan.is_empty():
		return []
	decided[aura] = Array(plan.keep)
	var main = _main()
	if main != null and main.has_method("_sync_unit_property"):
		main._sync_unit_property(bearer, "aura_kept", decided)   # rules state: it rides the wire, like aura_picks
	else:
		bearer.unit_properties["aura_kept"] = decided
	for line in plan.lines:
		_say(str(line))
	return decided[aura]


## Presentation must reflect a death immediately, without settling or logging game state.
## Null means the bearer is still active, an empty array means no one kept the grant.
static func retained_picks(bearer: GameUnit, aura: String, ids: Array) -> Variant:
	var stored: Dictionary = bearer.unit_properties.get("aura_kept", {})
	if stored.has(aura) or army_ref() == null:
		return stored.get(aura)
	return _keep_plan(aura, ids, _members(bearer)).get("keep")


static func _keep_plan(aura: String, ids: Array, members: Array) -> Dictionary:
	var army := army_ref()
	var rows := []
	for k in ids:
		var t := army.game_units.get(k) as GameUnit
		if t != null:
			rows.append([str(k), t.get_name(), SoloController.unit_in_reserve(t)])
	return CoreActivation.rules_core().fallen_aura_keeps(AiActRecorder.rules_epoch, aura, rows, members)


static func _members(bearer: GameUnit) -> Array:
	var members := []
	for item in [bearer] + bearer.get_attached_heroes():
		var member := item as GameUnit
		if member != null:
			members.append([member.get_alive_count(), member.get_special_rules()])
	return members


static func _main() -> Node:
	return (Engine.get_main_loop() as SceneTree).root.get_node_or_null("Main") if Engine.get_main_loop() is SceneTree else null


static func _say(line: String) -> void:
	said_lines.append(line)
	var main = _main()
	if main != null and main.get("battle_log") != null:
		main.battle_log.log_event(BattleLog.Category.GENERAL, line)


## `kit` (`BattleSim._model_kit`) with what the items of model `m` give: `auras`, which the automatic casualty order reads,
## and `carries`, the other rules (from 199); no key on a model that gives none.
static func kit_of(kit: Dictionary, m: ModelInstance) -> Dictionary:
	var lent := lent_by(m)
	var out := kit if lent.is_empty() else kit.merged({"auras": lent})
	var carries := carried_by(m)
	return out if carries.is_empty() else out.merged({"carries": carries})


## Geometry for measurement only. Keep the actual models, including fallen ones so a lost item has no living base.
static func origin(u: GameUnit, rule: String) -> GameUnit:
	if not u.unit_properties.get("game_system", "") in ["gf", "gff", "aof", "aofs"] or not u.unit_properties.has("item_grants"):
		return u
	var models := u.models.filter(func(m: ModelInstance) -> bool: return rule in carried_by(m))
	if models.is_empty() or models.size() == u.models.size():
		return u
	var view := GameUnit.new()
	view.models.assign(models)
	view.set_meta(&"sight_source", u)
	view.unit_properties = u.unit_properties.merged({"attached_heroes": []}, true)
	return view


## The rules other than auras the items of model `m` give, without their ratings, read live off `item_grants` and the
## model's equipment (a game saved earlier has both). An item no model carries by name says nothing.
static func carried_by(m: ModelInstance) -> Array:
	var u := m.unit as GameUnit
	var items: Dictionary = u.unit_properties.get("item_grants", {}) if u != null and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_199_MARK_GRANTS else {}
	var carried := []
	for item in m.properties.get("equipment", []) if not items.is_empty() else []:
		for rule in items.get(item, []):
			if not str(rule).ends_with(" Aura"):
				carried.append(str(rule).get_slice("(", 0).strip_edges())
	return carried


## `carried_rules` of a unit's state entry: rule -> how many of its models, fallen ones included, have it from their items.
static func carried_start(u: GameUnit) -> Dictionary:
	var start := {}
	for m: ModelInstance in u.models:
		for rule in carried_by(m):
			start[rule] = int(start.get(rule, 0)) + 1
	return start


## The auras the items of model `m` lend its unit (`NmlCore.lent_auras` judges; here only what it carries is packed).
static func lent_by(m: ModelInstance) -> Array:
	var u := m.unit as GameUnit
	var granted: Variant = u.unit_properties.get("aura_granted", []) if u != null else []
	var items: Dictionary = u.unit_properties.get("item_grants", {}) if u != null else {}
	var carried := []
	for item in m.properties.get("equipment", []) if not items.is_empty() and not granted.is_empty() else []:
		carried += (items.get(item, []) as Array).filter(func(r: Variant) -> bool: return str(r).ends_with(" Aura"))
	if carried.is_empty():
		return carried
	var heroes := []
	for h: GameUnit in u.get_attached_heroes():
		heroes += h.get_special_rules() if h.get_alive_count() > 0 else []
	return CoreActivation.rules_core().lent_auras(RulesRegistry.system_of_unit(u), RulesRegistry.faction_of_unit(u), carried, granted,
		heroes, AiActRecorder.rules_epoch)
