class_name MoraleHarness
## Test facade for shared morale tests across seat types and rule cases, keeping direct accesses
## to main.gd privates inside test/support/.


static func clear_controller(main: Node) -> void:
	if main.solo_controller != null:
		main.remove_child(main.solo_controller)
		main.solo_controller.free()
		main.solo_controller = null


const OWN_CHARGE_CAUSE := "its own charge"


## Test-only entry onto core step_morale; production goes through the core activation step / run_wound_morale.
## It decides no rule itself: the core answers the trigger, the target and the outcome. `cause` names the rule that
## forced the test ("" = shooting or melee, Rules 3.6 Banner, MOR-08). The one outcome the core cannot give (an owner
## roll that came back empty) is the caller's explicit `empty_roll_routs`, never a strength count made here.
static func morale_test(main: Node, unit: GameUnit, owner: String, melee := false, cause := "",
		over_in := -1.0, charge_from_in := -1.0, empty_roll_routs := false) -> bool:
	if not ClassDB.class_exists("NmlCore") or main.opr_army_manager == null or unit == null:
		return false
	if main.solo_controller == null:
		var was_finished: bool = main._solo_game_finished
		main._ensure_solo_controller()
		main._solo_game_finished = was_finished
	var cap: Dictionary = main._solo_capture_for_morale(unit)
	var core: Object = cap["core"]
	var h := int(cap["h"])
	if core == null or h == 0:
		return false
	var own_charge: bool = cause == OWN_CHARGE_CAUSE
	var opts := {
		"melee": melee, "own_charge": own_charge, "cause": "" if own_charge else cause,
		"over_in": over_in, "charge_from_in": charge_from_in, "rules_epoch": AiActRecorder.rules_epoch,
		"use_hero": main._solo_is_ai_unit(unit) or bool(unit.unit_properties.get("hero_tests_morale", true)),
		"ask_hero_morale": not CoreActivation.hero_morale_probes(main, unit, []).is_empty(),
		"land": not main.opr_army_manager.regiments.has(unit.unit_id), "human_owner": not CoreActivation.morale_wound_probes(main, unit).is_empty(),
	}
	var start_models: Array = CoreActivation._start_models(main) if bool(opts["land"]) else []   # as `CoreActivation._step_effect`
	var cite := OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))
	var supplied: Array = []
	var printed := 0
	var r: Dictionary = {}
	for _step in 8:
		r = core.step_morale(h, unit.unit_id, opts, supplied)
		var lines: Array = r.get("lines", [])
		for i in range(printed, lines.size()):
			var line: Dictionary = lines[i]
			var text := str(line["text"]).replace("{cite}", cite)
			if str(line.get("rule", "")) in ["banner", "wound_alloc"] or text.contains("is already Shaken"):
				main._log_rule_event(int(line["category"]), text, true, str(line.get("detail", "")))
			elif main.battle_log != null:
				main.battle_log.log_event(int(line["category"]), text, true)
		printed = maxi(printed, lines.size())
		if str(r.get("step", "")) == "need_choice":
			var id := str(r["id"])
			var opt: String = await main._owner_choice(unit, id, r.get("options", []), CoreActivation.choice_purpose(id), int(r.get("wounds", 0)))
			if id.begins_with("wound_alloc:"):
				opts["morale_alloc"] = opt if CoreActivation.answer_fits(id, r.get("options", []), opt) else "auto"
				continue
			var use_hero: bool = (opt != "unit")
			unit.unit_properties["hero_tests_morale"] = use_hero
			opts["use_hero"] = use_hero
			opts["ask_hero_morale"] = false
			continue
		if str(r.get("step", "")) != "need_roll":
			break
		var kind := str(r["kind"])
		var tgt := int(r["target"])
		var meta: Array = ["Morale recovery die — Fearless (%d+)" % tgt, "Fearless recovery die"] if kind == "fearless" else (
			["No Retreat self-wounds (1-%d = wound)" % (tgt - 1), "No Retreat self-wound dice"] if kind == "no_retreat"
			else ["Morale test: %s (%d+)" % [unit.get_name(), tgt], "morale test"])
		var faces: Array = await main._owner_roll(unit, int(r["faces"]), tgt, kind, str(meta[0]), {"what": str(meta[1]), "label": owner})
		if kind == "morale":
			main._solo_spend_once_kind(unit, ["morale"], "Great Banner" if bool(r.get("skip_great_banner", false)) else "")
		if faces.is_empty():
			core.release(h)
			if kind == "morale":
				return true
			return await main._solo_apply_morale_outcome(unit, "routed" if (melee and empty_roll_routs) else "shaken", false)
		supplied.append(faces)
	core.release(h)
	if str(r.get("step", "")) != "done":
		push_error("one core: morale step refused (%s)" % r)
		return false
	if bool(opts["land"]):   # the door landed the self-wounds / the rout on the chain and said the outcome line
		await CoreActivation.land_step(main, unit, r.get("landings", []), start_models, {})
	elif int(r.get("self_wounds", 0)) > 0:
		await main._solo_apply_wounds(unit, int(r["self_wounds"]))
	if bool(opts["land"]) and str(r.get("outcome", "")) == "routed":
		return false   # the door's landing took the routed chain off the table, as `CoreActivation._step_effect`
	return await main._solo_apply_morale_outcome(unit, str(r.get("outcome", "passed")), bool(r.get("already_shaken", false)), bool(opts["land"]))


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
