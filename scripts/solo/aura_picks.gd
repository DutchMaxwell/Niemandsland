class_name AuraPicks
extends RefCounted
## Skirmish auras (Grimdark Future: Firefight / AoF: Skirmish army books, 3.6.1): "This model's unit and up to 2 friendly
## units picked before the start of the game get X. If this model is killed, picked models that are deployed lose the rule."
## Which auras pick is the core's (`NmlCore.picked_auras`: the skirmish books, from the skirmish catalogue epoch); here the
## table hands each picked unit "<X> (aura)" at battle start and logs it. The owner's own picks ride `aura_picks` (rule ->
## unit ids, synced); an aura left short is filled with the nearest living friendly units, on every table alike.

const MARK := " (aura)"


## At battle start: every picking aura of every unit reaches its picks (the owner's, then the nearest), each picked unit
## gets "<X> (aura)" once. Returns one battle-log line per aura. `core` is for the tests; null builds one when needed.
static func at_battle_start(army: OPRArmyManager, core: Object = null) -> Array[String]:
	var lines: Array[String] = []
	if core == null and ClassDB.class_exists("NmlCore"):
		core = ClassDB.instantiate("NmlCore")
	if core == null or army == null:
		return lines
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
