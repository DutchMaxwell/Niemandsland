class_name MoraleHarness
## Test facade for shared morale tests across seat types and rule cases, keeping direct accesses
## to main.gd privates inside test/support/.


static func clear_controller(main: Node) -> void:
	if main.solo_controller != null:
		main.remove_child(main.solo_controller)
		main.solo_controller.free()
		main.solo_controller = null


static func morale_test(main: Node, unit: GameUnit, owner: String, melee := false, cause := "",
		over_in := -1.0, charge_from_in := -1.0) -> bool:
	return await main._solo_morale_test(unit, owner, melee, cause, over_in, charge_from_in)


static func set_spell_mods(main: Node, unit: GameUnit, mods: Array) -> void:
	if mods.is_empty():
		main._solo_spell_mods.erase(unit.get_instance_id())
	else:
		main._solo_spell_mods[unit.get_instance_id()] = mods


static func clear_spell_mods(main: Node, unit: GameUnit) -> void:
	main._solo_spell_mods.erase(unit.get_instance_id())


static func has_spell_mods(main: Node, unit: GameUnit) -> bool:
	return not (main._solo_spell_mods.get(unit.get_instance_id(), []) as Array).is_empty()


static func core_header_done(main: Node) -> bool:
	return main.solo_controller != null and bool(main.solo_controller._core_header_done)


static func core_live_handles(main: Node) -> int:
	if main.solo_controller == null:
		return -1
	var core: Object = main.solo_controller._core_node_ready()
	return int(core.live_handles()) if core != null else -1


static func morale_target(main: Node, unit: GameUnit) -> int:
	var cap: Dictionary = main._solo_capture_for_morale(unit)
	var core: Object = cap["core"]
	var h := int(cap["h"])
	if core == null or h == 0:
		return 0
	var opts := {"use_hero": main._solo_is_ai_unit(unit) or bool(unit.unit_properties.get("hero_tests_morale", true))}
	var r: Dictionary = core.step_morale(h, unit.unit_id, opts, [])
	core.release(h)
	for line in r.get("lines", []):
		if main.battle_log != null:
			main.battle_log.log_event(int(line["category"]), str(line["text"]), true)
	return int(r.get("target", 0))


## Whether the core's standalone morale step asks the owner's `hero_morale:<unit>` choice for `unit` (the table probes it
## unseen; the core opens it only where a living joined Hero or a Hero's morale aura can lend its Quality).
static func core_asks_hero_choice(main: Node, unit: GameUnit) -> bool:
	var cap: Dictionary = main._solo_capture_for_morale(unit)
	var core: Object = cap["core"]
	var h := int(cap["h"])
	if core == null or h == 0:
		return false
	var r: Dictionary = core.step_morale(h, unit.unit_id, {"use_hero": true, "ask_hero_morale": true}, [])
	core.release(h)
	return str(r.get("step", "")) == "need_choice" and str(r.get("id", "")) == "hero_morale:%s" % unit.unit_id
