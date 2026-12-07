class_name CoreResolve
## One shared helper for the resolve tests that stop calling the GDScript search: one planner action through
## NmlCore. The game header goes in FIRST — without it the core runs at rules_epoch 0 and silently pins the
## legacy epoch — then the seams, the capture, the resolve, and the answer back as a live state. Same order as
## CoreActivation.capture and SoloController._core_plan; precedent test/one_core/round_binding_test.gd.
## `seams` = {"spacing": bool, "cast": bool}; an absent key reads the table's own switch.
## A core WITH a header takes its seams from the header's own knobs (resolve asks for the
## header epoch's seams), so the dict is stamped there; set_seams alone only reaches a
## headerless core.

static func resolve(state: Dictionary, action: Dictionary, seams := {}) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	if core == null:
		return {}
	var head := AiActRecorder._header_line(state, state.get("terrain_at", Callable()))
	if seams.has("spacing"):
		head["knobs"]["seam_spacing"] = bool(seams["spacing"])
	if seams.has("cast"):
		head["knobs"]["seam_cast"] = bool(seams["cast"])
	if not bool(core.set_game_header(head)):
		return {}
	core.set_seams(bool(seams.get("spacing", BattleSim.spacing_enabled())),
		bool(seams.get("cast", BattleSim.cast_phase_enabled())))
	var h := int(core.capture_plain(BattleSim.state_to_plain(state)))
	var out := int(core.resolve(h, action))
	var plain: Dictionary = core.plain_of(out)
	core.release(h)
	core.release(out)
	var army: OPRArmyManager = OPRArmyManager.new()
	for key in state["units"]:
		var gu: Variant = (state["units"][key] as Dictionary).get("unit")
		if gu is GameUnit:
			army.game_units[str(key)] = gu
	var next := state_from_plain(plain, army)
	army.free()
	return next


## Inverse of BattleSim.state_to_plain(state, false) — a plain state back as a live
## BattleSim state, every unit key resolved to the GameUnit the army manager holds.
static func state_from_plain(plain: Dictionary, army: OPRArmyManager) -> Dictionary:
	var units := {}
	for uid in (plain.get("units", {}) as Dictionary):
		var pu: Dictionary = (plain["units"] as Dictionary)[uid]
		var su: Dictionary = pu.duplicate(true)
		su["positions"] = _vec3s_of(pu.get("positions", []))
		su["unit"] = (army.game_units as Dictionary).get(str(uid)) if army != null else null
		units[str(uid)] = su
	var out := {"round": int(plain.get("round", 0)),
		"rounds_total": int(plain.get("rounds_total", 0)),
		"units": units, "scoring": str(plain.get("scoring", ""))}
	var obj: Array = []
	for o in (plain.get("objectives", []) as Array):
		obj.append({"pos": BattleSim._vec3_of((o as Dictionary).get("pos", [])),
			"owner": int((o as Dictionary).get("owner", 0))})
	out["objectives"] = obj
	for k in ["vp", "vp_flavour", "vp_memo", "markers_meta", "destroy_seq", "attacker"]:
		if plain.has(k):
			out[k] = plain[k]
	return out


static func _vec3s_of(a: Array) -> Array:
	var out: Array = []
	for v in a:
		out.append(BattleSim._vec3_of(v))
	return out
