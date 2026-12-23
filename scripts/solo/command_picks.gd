class_name CommandPicks
extends RefCounted
## PICK-CHOICE (D-PICK, maintainer 27.11.): during deployment the owner of a Firefight or Skirmish command-group unit picks the
## two friendly units its Banner / Musician reaches. A pick lands through the unit-property sync (the other table sees it)
## with one log line; battle start locks it (CR3 then fills only units the owner left without picks). Which units the
## command reaches in play is the core's (`command_picks` rides the profile); here are only the owner's two clicks.

## The rule being picked for: "" = the command group's Banner / Musician (`command_picks`), else a skirmish aura's own name
## (its list in `aura_picks`; each aura picks its own two units).
static var picking_rule := ""
static var _core: Object = null


## The skirmish auras of `unit` that pick (the core's `picked_auras`).
static func picking_auras(unit: GameUnit) -> Array:
	if _core == null:
		_core = ClassDB.instantiate("NmlCore")
	return [] if unit == null else Array(_core.picked_auras(BattleSim._unit_profile(unit), AiActRecorder.rules_epoch))


## `unit`'s current picks for `rule` ("" = the command group).
static func list_of(unit: GameUnit, rule: String) -> Array:
	if rule.is_empty():
		return (unit.unit_properties.get("command_picks", []) as Array).duplicate()
	return ((unit.unit_properties.get("aura_picks", {}) as Dictionary).get(rule, []) as Array).duplicate()


static func _store(main, unit: GameUnit, rule: String, picks: Array) -> void:
	if rule.is_empty():
		main._sync_unit_property(unit, "command_picks", picks if not picks.is_empty() else null)
		return
	var all: Dictionary = (unit.unit_properties.get("aura_picks", {}) as Dictionary).duplicate(true)
	if picks.is_empty():
		all.erase(rule)
	else:
		all[rule] = picks
	main._sync_unit_property(unit, "aura_picks", all if not all.is_empty() else null)


## Why `owner_unit` may not pick now ("" = it may): not a command group / picking aura, not the deployment, or not this
## player's unit.
static func refusal(main, owner_unit: GameUnit, rule := "") -> String:
	if owner_unit != null and (owner_unit.unit_properties.get("aura_picks_fixed", []) as Array).has(rule):
		return "%s picked its units before deployment and keeps them for the battle" % rule
	var aura: Variant = null
	if owner_unit != null and not rule.is_empty():
		aura = picking_auras(owner_unit).has(rule)
	var deploying: bool = main != null and main.opr_army_manager != null and main.opr_army_manager.is_deployment_phase()
	var present := deploying and owner_unit != null
	if present and aura == true and main.has_method("_online_turn_room") and CoreActivation.applies(main):
		for pending in AuraPicks.deployment_choices(main.opr_army_manager):
			if pending.bearer == owner_unit.unit_id and pending.aura == rule:
				return "Choose %s in the roster before deployment" % rule
	var why: String = CoreActivation.rules_core().command_pick_refusal(
			owner_unit != null and rule.is_empty() and BattleSim.carries_command(owner_unit), aura, deploying,
			present and main._solo_is_ai_unit(owner_unit), present and main._solo_i_own_unit(owner_unit))
	match why:
		"command": return "only a Firefight or Skirmish command group can pick friendly units"
		"aura": return "%s does not pick the units it reaches" % rule
		"phase": return "command picks are chosen at deployment and stay for the battle"
		"owner": return "only %s's owner picks its command" % owner_unit.get_name()
	return ""


## Picks `pick` for `owner_unit`, or takes it back when it is already picked. Returns the battle-log line it said, or the
## refusal (toasted, nothing changes): another player's unit, the unit itself, a destroyed unit, or a third pick.
static func toggle(main, owner_unit: GameUnit, pick: GameUnit, rule := "") -> String:
	var why := refusal(main, owner_unit, rule)
	var verdict := {}
	if why.is_empty():
		verdict = CoreActivation.rules_core().command_recipients(
				PackedStringArray(list_of(owner_unit, rule)), int(owner_unit.unit_properties.get("player_id", 0)),
				pick.unit_id if pick != null else "", int(pick.unit_properties.get("player_id", 0)) if pick != null else 0,
				pick.get_alive_count() if pick != null else 0, pick == owner_unit)
		match verdict.get("reason", ""):
			"target": why = "%s's command reaches only another living friendly unit" % owner_unit.get_name()
			"full": why = "%s already reaches two units - take one back first" % owner_unit.get_name()
	if not why.is_empty():
		main._show_toast(why)
		return why
	var picks: Array = verdict["picks"]
	_store(main, owner_unit, rule, picks)
	var names := PackedStringArray(picks.map(func(k: String) -> String:
		var u: GameUnit = main.opr_army_manager.game_units.get(k)
		return u.get_name() if u != null else k))
	var what := "Command group: %s's command" % owner_unit.get_name() if rule.is_empty() else "%s: %s's aura" % [rule, owner_unit.get_name()]
	var cleared := "Command group: %s's picks cleared" % owner_unit.get_name() if rule.is_empty() \
		else "%s: %s's aura picks cleared" % [rule, owner_unit.get_name()]
	var line := "%s will reach %s (chosen)" % [what, " and ".join(names)] \
		if not names.is_empty() else "%s - the two nearest at battle start" % cleared
	main._log_rule_event(BattleLog.Category.GENERAL, line)
	return line


## PC2 (D-PICK Q1/Q2): the card's "Command picks" arms a pick on the table for `owner_unit`: every friendly living unit
## wears a pulse ring, the picked ones a solid ring; a click on one picks it or takes it back (the card stays on the
## owner). The card's "Done picking", a second press, or the battle start ends it.
static var picking: GameUnit = null
static var _rings: Array = []


static func begin(main, owner_unit: GameUnit, rule := "") -> void:
	var why := refusal(main, owner_unit, rule)
	if not why.is_empty():
		main._show_toast(why)
		return
	finish(main)
	picking = owner_unit
	picking_rule = rule
	_draw(main)
	main._show_toast("Click up to two friendly units for %s's command; click one again to take it back" % owner_unit.get_name())


static func finish(main) -> void:
	_clear_rings()
	var was := picking
	picking = null
	picking_rule = ""
	if was != null and main != null and main.unit_dock != null:
		main.unit_dock.refresh_presented()


## A table click while a pick is armed: a friendly candidate is picked or taken back and true comes back (the caller keeps
## the owner's card); anything else ends the pick (false: the click selects as usual). Battle start ends it too.
static func take_click(main, clicked: GameUnit) -> bool:
	if picking == null:
		return false
	var slot: Variant = int(clicked.unit_properties.get("player_id", 0)) if clicked != null else null
	if not CoreActivation.rules_core().command_pick_click(refusal(main, picking, picking_rule).is_empty(),
			int(picking.unit_properties.get("player_id", 0)), slot, clicked == picking):
		finish(main)
		return false
	toggle(main, picking, clicked, picking_rule)
	_draw(main)
	main.unit_dock.present_unit(picking)
	return true


static func _clear_rings() -> void:
	for r in _rings:
		if is_instance_valid(r):
			(r as Node).queue_free()
	_rings.clear()


static func _draw(main) -> void:
	_clear_rings()
	var picks: Array = list_of(picking, picking_rule)
	for u in main.opr_army_manager.game_units.values():
		var gu := u as GameUnit
		if gu == picking or gu.get_alive_count() <= 0 \
				or int(gu.unit_properties.get("player_id", 0)) != int(picking.unit_properties.get("player_id", 0)):
			continue
		var at := Vector3.ZERO
		var n := 0
		for m in gu.get_alive_models():
			if (m as ModelInstance).node != null:
				at += (m as ModelInstance).node.global_position
				n += 1
		if n > 0:
			_rings.append(main._solo_spawn_picked_ring(at / n) if picks.has(gu.unit_id)
				else main._solo_spawn_pulse_ring(at / n, Color(1.0, 0.75, 0.2, 0.8)))


## #3862 (O-FT-1): the core's `rules::command_limit` over an imported list (`NmlCore.command_limit`): "" when the list's
## book accepts its command upgrades, else one warning line naming the second unit and its upgrade (AoF: Skirmish p.13: one
## model per army with each command upgrade). A warning, never a refusal: the book calls force organisation optional. A
## unit's labels are its rules and upgrades, each once.
static func limit_warning(army: OPRApiClient.OPRArmy, core: Object = null) -> String:
	var units: Array = []
	for u in army.units:
		var labels := PackedStringArray()
		for l in Array(u.special_rules) + Array(u.upgrades):
			if not labels.has(str(l).strip_edges()):
				labels.append(str(l).strip_edges())
		units.append([u.custom_name if not u.custom_name.is_empty() else u.name, labels])
	if core == null:
		core = ClassDB.instantiate("NmlCore")
	var reason := str(core.command_limit(str(army.game_system_abbrev), units))
	if reason.is_empty():
		return ""
	# Only the AoF: Skirmish book has the limit (`Book::one_command_upgrade_each`), so the line cites that book.
	return "Warning: %s (AoF: Skirmish p.13: one model per army with each command upgrade) - the list plays on" % reason


## "Same units as above": `rule`'s picks become the picks of the rule listed before it on the card (the command group first,
## then the auras in the core's order). Returns the battle-log line, or the refusal.
static func copy_previous(main, owner_unit: GameUnit, rule: String) -> String:
	var why := refusal(main, owner_unit, rule)
	var order: Array = ([""] if BattleSim.carries_command(owner_unit) else []) + picking_auras(owner_unit)
	var at := order.find(rule)
	if why.is_empty() and at <= 0:
		why = "%s has no picks above it to copy" % rule
	if not why.is_empty():
		main._show_toast(why)
		return why
	_store(main, owner_unit, rule, list_of(owner_unit, str(order[at - 1])))
	var line := "%s: %s's aura reaches the same units as above" % [rule, owner_unit.get_name()]
	main._log_rule_event(BattleLog.Category.GENERAL, line)
	return line
