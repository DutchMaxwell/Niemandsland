extends RefCounted
## Confirmed picks drive the card and the library tokens. Multiple bearers can
## supply the same rule, so settle all sources before changing any token.

var sources := {}
var grants := {}
var _previous := {}  # GameUnit -> token name -> whether any source still grants it


func refresh(army: OPRArmyManager, radial: RadialMenuController) -> void:
	sources.clear()
	grants.clear()
	var current := {}
	for bearer: GameUnit in army.game_units.values():
		if bearer == null:
			continue
		var props := bearer.unit_properties
		for aura: String in props.get("aura_picks_fixed", []):
			var rule := aura.trim_suffix(" Aura")
			var grant := rule + AuraPicks.MARK
			var token := rule.get_slice("(", 0).strip_edges()
			var ids: Array = props.get("aura_picks", {}).get(aura, [])
			var kept: Variant = AuraPicks.retained_picks(bearer, aura, ids)
			for id in ids:
				var unit := army.game_units.get(id) as GameUnit
				if unit == null or unit.get_alive_count() == 0:
					continue
				grants.get_or_add(unit, []).append(grant)
				var tokens: Dictionary = current.get_or_add(unit, {})
				if kept != null and not id in kept:
					tokens.get_or_add(token, false)
					continue
				tokens[token] = true
				var line := "◈  %s\nFrom %s" % [grant, AuraPicks.display_name(bearer)]
				if kept == null and not SoloController.unit_in_reserve(unit):
					line += "\nLost if the bearer is killed."
				sources.get_or_add(unit, []).append(line)
	_sync_tokens(army, radial, current)


func _sync_tokens(army: OPRArmyManager, radial: RadialMenuController, current: Dictionary) -> void:
	if radial == null or radial.token_library == null:
		return
	var net := radial.network_manager
	if net != null and net.is_multiplayer_active() and not net.is_host:
		return  # The host's library and marker updates already reach this peer.
	for unit: GameUnit in current:
		var before: Dictionary = _previous.get(unit, {})
		for token: String in current[unit]:
			var active: bool = current[unit][token]
			if before.get(token) == active:
				continue  # Respect a player's manual removal between changes of grant.
			if active:
				if not radial.token_library.has(token):
					_define_buff(army, radial, token)
				# Saves and rejoin snapshots already carry the model markers.
				if not unit.models.all(func(m: ModelInstance): return m.has_marker(token)):
					radial.apply_library_token(unit, token)
			elif unit.models.any(func(m: ModelInstance): return m.has_marker(token)):
				radial.remove_library_token(unit, token)
	_previous = current


func _define_buff(army: OPRArmyManager, radial: RadialMenuController, token: String) -> void:
	var descriptions := army.get_all_rule_descriptions()
	var imported := OPRArmyManager.buff_tokens_from_rules([token], descriptions)
	var effect := str(imported[0].effect if imported else descriptions.get(token, ""))
	if effect.is_empty():
		effect = str(descriptions.get(token + " Aura", "Granted by %s Aura" % token))
	# Deployment picks grant a rule to friendly units. Use the spell buff colour.
	var color := Color(0.35, 0.8, 0.35)
	radial.token_library.define(token, color, false, effect)
	if radial.network_manager != null and radial.network_manager.is_multiplayer_active():
		radial.network_manager.broadcast_token_define(token, color, false, effect)
