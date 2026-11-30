class_name AuraPicks
extends RefCounted
## Skirmish auras (Grimdark Future: Firefight / AoF: Skirmish army books, 3.6.1): "This model's unit and up to 2 friendly
## units picked before the start of the game get X. If this model is killed, picked models that are deployed lose the rule."
## Which auras pick is the core's (`NmlCore.picked_auras`: the skirmish books, from the skirmish catalogue epoch); here the
## table hands each picked unit "<X> (aura)" at battle start and logs it. The owner's own picks ride `aura_picks` (rule ->
## unit ids, synced); an aura left short is filled with the nearest living friendly units, on every table alike.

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


## At battle start: every picking aura of every unit reaches its picks (the owner's, then the nearest), each picked unit
## gets "<X> (aura)" once. Returns one battle-log line per aura. `core` is for the tests; null builds one when needed.
static func at_battle_start(army: OPRArmyManager, core: Object = null) -> Array[String]:
	var lines: Array[String] = []
	if core == null and ClassDB.class_exists("NmlCore"):
		core = ClassDB.instantiate("NmlCore")
	if core == null or army == null:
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
	for uid in uids:
		var u := army.game_units[uid] as GameUnit
		var at: Variant = BattleSim._living_centre(u)
		if at == null:
			continue
		var picks_by_rule: Dictionary = (u.unit_properties.get("aura_picks", {}) as Dictionary).duplicate(true)
		for aura in core.picked_auras(BattleSim._unit_profile(u), AiActRecorder.rules_epoch):
			var chosen: Array = picks_by_rule.get(aura, [])
			var rest := others.filter(func(o: Array) -> bool: return o[0] != str(uid) and not chosen.has(o[0]))
			var picks: Array = chosen + Array(core.nearest_friendly_picks(int(u.unit_properties.get("player_id", 0)), at, rest)) \
				.slice(0, maxi(2 - chosen.size(), 0))
			picks_by_rule[aura] = picks
			var base := str(aura).trim_suffix(" Aura")
			var names := PackedStringArray()
			for k in picks:
				var t := army.game_units.get(k) as GameUnit
				if t == null:
					continue
				var rules: Array = (t.unit_properties.get("special_rules", []) as Array).duplicate()
				if not rules.has(base + MARK):
					rules.append(base + MARK)
					t.unit_properties["special_rules"] = rules
				names.append(t.get_name() + ("" if chosen.has(k) else " (nearest)"))
			lines.append("%s: %s's %s also reaches %s" % [base, u.get_name(), aura, " and ".join(names)] if not names.is_empty()
				else "%s: %s's %s reaches no other unit" % [base, u.get_name(), aura])
		if not picks_by_rule.is_empty():
			u.unit_properties["aura_picks"] = picks_by_rule
	return lines


## The aura grants `u` has lost because the aura's bearer fell ("If this model is killed, picked models that are deployed
## lose the rule"): every "<X> (aura)" a picking aura handed it, and - on the bearer's own unit - the import's granted base
## <X> (provenance `aura_granted`), once no living member of the bearer's chain carries "<X> Aura". Only auras that picked
## (an `aura_picks` entry, written from the skirmish catalogue epoch on) count, so earlier records read as before.
static func lost_grants(u: GameUnit, army: OPRArmyManager) -> Array:
	var lost: Array = []
	if u == null or army == null:
		return lost
	for b in army.game_units.values():
		var bearer := b as GameUnit
		if bearer == null:
			continue
		for aura in (bearer.unit_properties.get("aura_picks", {}) as Dictionary):
			if _bearer_alive(bearer, str(aura)):
				continue
			var base := str(aura).trim_suffix(" Aura")
			var picks: Array = (bearer.unit_properties["aura_picks"] as Dictionary)[aura]
			if picks.has(u.unit_id) and u.get_special_rules().has(base + MARK) and not lost.has(base + MARK):
				lost.append(base + MARK)
			if (bearer == u or bearer.get_attached_to() == u) and (u.unit_properties.get("aura_granted", []) as Array).has(base) \
					and not lost.has(base):
				lost.append(base)
	return lost


## `rules` (a unit's rule list) without the aura grants `u` has lost; the first time each loss is read it is logged.
static func live_rules(u: GameUnit, rules: Array) -> Array:
	# The table that started the battle may be gone (a new scene, a test): a freed table grants and takes nothing.
	var army := army_ref()
	if army == null:
		return rules
	var lost := lost_grants(u, army)
	if lost.is_empty():
		return rules
	for r in lost:
		var key := "%s|%s" % [u.unit_id, r]
		if not _said.has(key):
			_said[key] = true
			var line := "%s loses %s - the aura's bearer has fallen" % [u.get_name(), str(r).trim_suffix(MARK)]
			said_lines.append(line)
			var main = (Engine.get_main_loop() as SceneTree).root.get_node_or_null("Main") if Engine.get_main_loop() is SceneTree else null
			if main != null and main.get("battle_log") != null:
				main.battle_log.log_event(BattleLog.Category.GENERAL, line)
	return rules.filter(func(r) -> bool: return not lost.has(r))


## A living member of `bearer`'s chain (the unit itself, or a living hero joined to it) still carries `aura`.
static func _bearer_alive(bearer: GameUnit, aura: String) -> bool:
	if bearer.get_alive_count() > 0 and bearer.get_special_rules().has(aura):
		return true
	if bearer.has_method("get_attached_heroes"):
		for h in bearer.get_attached_heroes():
			var hero := h as GameUnit
			if hero != null and hero.get_alive_count() > 0 and hero.get_special_rules().has(aura):
				return true
	return false
