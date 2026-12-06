class_name BattleSim
extends RefCounted
## Planner substrate, phase 1: a read-only snapshot of the live game as plain
## data. Static facts (profiles, rules) stay on the referenced GameUnit and are
## never mutated; dynamic facts (positions, wounds, flags, objective owners)
## are copied so expectation rollouts can edit them without touching the scene.
## Positions are metres, world space. Callable seams mirror SoloController's:
## objectives_provider() -> Array[Vector3], objective_owner_of(i) -> int.


const IN2M := 0.0254

## Rules 3.6 hero morale aura (twin of main.gd `_solo_aura_hero_for_morale` and sim.rs
## `hero_aura_quality`): Tough(9)+ and 6" base edge to base edge.
const HERO_AURA_TOUGH := 9
const HERO_AURA_REACH_IN := 6.0

## CORE track S1: when set, expected wounds round STOCHASTICALLY (mean-
## preserving: the fraction becomes a probability) instead of carrying a
## fractional ledger — full games get outcome variance without per-die
## simulation (that is S4). Set only via resolve_stochastic().
static var stochastic_rng: RandomNumberGenerator = null

## aifix D1 knob (default OFF, twin of Seams::morale_by_probability, sim.rs `morale_dither`): the
## imagined morale test fails when fail_p exceeds a deterministic low-discrepancy threshold of the
## unit's roster slot and the round, instead of the 50 % cliff. `resolve` stamps `_slot` on the
## units (capture order = the core's roster order) and sets `_morale_round` while it is on.
static var morale_by_probability := false
static var _morale_round := 1

## NML-1068/NML-1073 S3: unit spacing is the imagination's DEFAULT (decision
## 26.08.) — resolve() honours the 1" no-go rule (mirrors SoloController.
## _spacing_zones_world, with the S1 charge-target exemption) unless
## NML_SIM_SPACING="0"/"off" (case-insensitive) opts OUT; "1"/"on" still opts
## in explicitly. Rule: GF Advanced Rules v3.5.1 p.7 (no model may end its
## move within 1" of an enemy model). The table (tree grades) never reaches
## resolve() at all, so it is untouched by this default.
static var _spacing_env := -1
static func spacing_enabled() -> bool:
	if _spacing_env < 0:
		var raw := OS.get_environment("NML_SIM_SPACING").to_lower()
		_spacing_env = 0 if (raw == "0" or raw == "off") else 1
	return _spacing_env == 1

## NML-1069 A/B seam: NML_SIM_CAST="1"/"on" makes resolve() run the cast
## SUB-PHASE (before any attack, every activation); unset/anything else falls
## back to the legacy shoot-rider (spell_ev_of folded into the shoot volley,
## verbatim from dabd1da) — byte-identical to today, so the shipped rollouts
## keep their behaviour until a never-worse A/B promotes the sub-phase.
static var _cast_env := -1
static func cast_phase_enabled() -> bool:
	if _cast_env < 0:
		var raw := OS.get_environment("NML_SIM_CAST")
		_cast_env = 1 if (raw == "1" or raw == "on") else 0
	return _cast_env == 1

## NML-1073 M5 BUG-3 (EXPERIMENT, DEFAULT OFF): fold a JOINED HERO into its host inside the
## IMAGINATION, the way the real table already does. `SoloController.can_activate`
## (solo_controller.gd:405-419) ends on `not u.is_attached()` — a joined hero has no activation
## of its own; it moves and fights inside its host. `BattleSim`/`AiPlanner` grant it one anyway
## (ai_planner.gd:27/:131/:645, and resolve() below moves `su["positions"]` alone), so the AI
## plans with an army that has more activations than it really has. With the knob ON four
## things mirror the table, exactly the four halves of the Rust `Seams::hero_attach`
## (core/nml-core/src/io.rs:221): the pool refuses the hero (AiPlanner._can_activate ~ state.rs:414),
## the host's move carries the hero's models (resolve ~ sim.rs:940), the host's activation
## spends the hero (resolve ~ sim.rs:1122), and the charge's ENGAGE test measures BOTH sides with
## their heroes folded in (NML-1129, resolve ~ sim.rs:297 `engage_gap_in`). Set per pick from the
## difficulty preset (SoloDifficulty.hero_fold, like AiPlanner.playout_search); env
## NML_HERO_FOLD=1 turns it on process-wide for headless runs. OFF = byte-identical to the
## shipped planner.
static var hero_fold := false
static var _hero_fold_env := -1
static func hero_fold_enabled() -> bool:
	if _hero_fold_env < 0:
		_hero_fold_env = 1 if OS.get_environment("NML_HERO_FOLD") == "1" else 0
	return hero_fold or _hero_fold_env == 1

## NML-1073 M1-5 seam: NML_CORE="1" routes the rollout node to the Rust core
## (the NmlCore GDExtension, core/nml_core.gdextension — installed from
## core/nml_core.gdextension.in by core/install_gdextension.sh, only when the
## .so is built). Rule R1 — the library is OPTIONAL: if it is missing or failed
## to load the class does not exist and this returns false, so the GDScript
## path runs unchanged. Rule R2 — wanted unless NML_CORE=0 (every build, see core_wanted).
## One warning, once, when the seam was ASKED for and the library is absent; never an
## error, never a warning on a checkout without the built crate when nothing asked.
static var _core_env := -1
static func core_enabled() -> bool:
	if _core_env < 0:
		var want := core_wanted(OS.get_environment("NML_CORE"), OS.is_debug_build())
		var have := ClassDB.class_exists("NmlCore")
		if want and not have:
			push_warning("[CORE] NML_CORE=1 but the NmlCore GDExtension is not loaded — "
				+ "the GDScript BattleSim stays in charge (NML-1073 R1).")
		_core_env = 1 if (want and have) else 0
	return _core_env == 1


## The switch as a pure function (ship path 22.09.): every build wants the core
## unless NML_CORE=0 says otherwise - release builds since 22.09., debug builds and the
## test binary as well, so the tests play the path the player's game plays. "1" asks
## explicitly; any other value is not a switch. `debug_build` stays in the signature for the callers.
static func core_wanted(env: String, _debug_build: bool) -> bool:
	return env.is_empty() or env == "1"

## NML-1072: wall-clock profile of the trainer path — env-gated NML_PROFILE=1
## (unset = byte-identical: the hot path pays exactly one cached bool check,
## no extra call). Buckets NEST (resolve/clone/spacing/cast all run INSIDE
## plan_with_rollout's search) — kept as their own totals anyway so a reader
## sees both "search total" and "how much of it is resolve". core_selfplay
## resets/reads this once per game.
static var _profile_env := -1
static func profile_enabled() -> bool:
	if _profile_env < 0:
		var raw := OS.get_environment("NML_PROFILE")
		_profile_env = 1 if (raw == "1" or raw == "on") else 0
	return _profile_env == 1

static var profile := {"plan": 0, "plan_n": 0, "resolve": 0, "resolve_n": 0,
	"clone": 0, "clone_n": 0, "snapshot": 0, "snapshot_n": 0,
	"spacing": 0, "spacing_n": 0, "cast": 0, "cast_n": 0}

static func profile_reset() -> void:
	for k in profile.keys():
		profile[k] = 0

## NML-1072 (arena/main.gd phases): a start stamp (0 when profiling is off, so
## the call site pays one cached bool check and nothing else) and the matching
## accumulate-into-`profile` call — used by the LIVE-game phases (capture,
## search, move, sight, attack, autosave, round, deploy) that live outside
## BattleSim, in solo_controller.gd/main.gd/arena_match.gd.
static func prof_t0() -> int:
	return Time.get_ticks_usec() if profile_enabled() else 0

static func prof_mark(key: String, t0: int) -> void:
	if profile_enabled():
		profile[key] = int(profile.get(key, 0)) + (Time.get_ticks_usec() - t0)
		profile[key + "_n"] = int(profile.get(key + "_n", 0)) + 1

# === Encoder board rows (v5 schema, NML-995) ==================================
# ONE canonical source for the position-net input, used by BOTH the factory
# (core_selfplay corpus) and the in-game encoder eval — a fork here would let
# training and play drift apart silently. Unit rows:
# [player, x_in, z_in, alive, wounds_left, shaken, fatigued, activated,
#  range_max_in, attacks_total, quality, defense, shoot_ev12, melee_ev,
#  6 flag rules, n_rule_pairs, (slot, value)*n] — objective rows are
# [3, x, z, owner, 0*17]. Rules reach the corpus via the committed append-only
# vocabulary (unit slots 0-199, weapon 200-299); unknown rules are collected
# LOUDLY in `unknown_rules` (slot assignment only ever happens centrally).

const EV_REF_DIST_IN := 12.0
const FLAG_RULES: Array[String] = ["Fearless", "Ambush", "Flying", "Stealth", "Furious", "Regeneration"]
const RULE_VOCAB_PATH := "res://data/encoder_rule_vocab_v1.json"
## NML-1134: the vocabulary version THIS build reads. The file is shared with the
## Rust twin (`nml_core::rows::RULE_VOCAB_VERSION`, core/nml-core/src/rows.rs) and
## both sides refuse a file that does not carry exactly this number — a silently
## mis-slotted rule would move every board row without a single loud line.
const RULE_VOCAB_VERSION := 9
static var _vocab_unit: Dictionary = {}
static var _vocab_weapon: Dictionary = {}
static var _vocab_spell: Dictionary = {}   # v1c: spell book namespace, slots 300+
static var _vocab_loaded := false
static var unknown_rules: Dictionary = {}


static func _load_vocab() -> void:
	if _vocab_loaded:
		return
	_vocab_loaded = true
	var err := _fill_vocab(JSON.parse_string(FileAccess.get_file_as_string(RULE_VOCAB_PATH)))
	if err != "":
		push_error("BattleSim: %s (%s)" % [err, RULE_VOCAB_PATH])


## NML-1134: the vocabulary reading itself, split off `_load_vocab` so a test can
## hand it a file that is NOT the committed one. Returns "" when the three slot
## maps were filled, an error sentence otherwise — and on an error it fills
## NOTHING, so every rule then collects LOUDLY into `unknown_rules` instead of
## landing on a slot the recorder and the Rust twin disagree about.
static func _fill_vocab(data: Variant) -> String:
	if not (data is Dictionary):
		return "rule vocab unreadable"
	var v: int = int((data as Dictionary).get("version", 0))
	if v != RULE_VOCAB_VERSION:
		return "rule vocab version %d, this build reads %d" % [v, RULE_VOCAB_VERSION]
	var ul: Array = (data as Dictionary).get("unit", [])
	for i in ul.size():
		_vocab_unit[str(ul[i])] = i
	var wl: Array = (data as Dictionary).get("weapon", [])
	for i in wl.size():
		_vocab_weapon[str(wl[i])] = 200 + i
	var sl: Array = (data as Dictionary).get("spell", [])
	for i in sl.size():
		_vocab_spell[str(sl[i])] = 300 + i
	return ""


## "Tough(3)" / {name:"Tough", rating:3} -> ["Tough", 3]
static func _parse_rule(r: Variant) -> Array:
	if r is Dictionary:
		return [str(r.get("name", "")).strip_edges(), int(r.get("rating", 0))]
	var s := str(r).strip_edges()
	var m := RegEx.create_from_string("^(.*?)\\s*\\((\\d+)\\)\\s*$").search(s)
	if m != null:
		return [m.get_string(1), int(m.get_string(2))]
	return [s, 0]


static func _rule_pairs(gu: Variant, od: OPRApiClient.OPRUnit) -> Array:
	_load_vocab()
	var vals := {}
	for r in gu.get_special_rules():
		var pr := _parse_rule(r)
		if pr[0] == "":
			continue
		if _vocab_unit.has(pr[0]):
			var slot: int = _vocab_unit[pr[0]]
			vals[slot] = maxi(int(vals.get(slot, 0)), int(pr[1]) if pr[1] > 0 else 1)
		elif not unknown_rules.has(pr[0]):
			unknown_rules[pr[0]] = true
			push_warning("BattleSim: UNKNOWN unit rule '%s' — not in vocab, stamped into result" % pr[0])
	for w in od.weapons:
		for r in w.special_rules:
			var pr := _parse_rule(r)
			if pr[0] == "":
				continue
			if _vocab_weapon.has(pr[0]):
				var slot: int = _vocab_weapon[pr[0]]
				vals[slot] = maxi(int(vals.get(slot, 0)), maxi(int(pr[1]), 1))
			elif not unknown_rules.has(pr[0]):
				unknown_rules[pr[0]] = true
				push_warning("BattleSim: UNKNOWN weapon rule '%s' — not in vocab, stamped into result" % pr[0])
	# v1c (v5.1): a caster's SPELL BOOK enters the row — (slot 300+, threshold)
	# per known spell; unknown spell names loud-collect exactly like rules.
	if gu.has_method("is_caster") and gu.is_caster():
		for sp in SpellsRegistry.spells_for_unit(gu):
			var spd := sp as Dictionary
			var sn := str(spd.get("name", "")).strip_edges()
			if sn == "":
				continue
			if _vocab_spell.has(sn):
				var slot: int = _vocab_spell[sn]
				vals[slot] = maxi(int(vals.get(slot, 0)), maxi(int(spd.get("threshold", 0)), 1))
			elif not unknown_rules.has("spell:" + sn):
				unknown_rules["spell:" + sn] = true
				push_warning("BattleSim: UNKNOWN spell '%s' — not in vocab, stamped into result" % sn)
	var out: Array = []
	var slots := vals.keys()
	slots.sort()
	for s in slots:
		out.append(int(s))
		out.append(int(vals[s]))
	return out


## Judge-bench sidecar: for each LIVING unit — same filter and order as
## board_rows — its index in the units-dict key order (the game's roster
## order). Logged NEXT TO the rows, never inside them: the v5 number format
## stays untouched, tooling maps rows back to roster names via these ints.
static func board_row_indices(state: Dictionary) -> Array:
	var out: Array = []
	var i := 0
	for k in state["units"]:
		if int((state["units"][k] as Dictionary)["alive"]) > 0:
			out.append(i)
		i += 1
	return out


static func board_rows(state: Dictionary) -> Array:
	var rows: Array = []
	for k in state["units"]:
		var su: Dictionary = state["units"][k]
		if int(su["alive"]) <= 0:
			continue
		var c := Vector3.ZERO
		for p in su["positions"]:
			c += p as Vector3
		c /= float((su["positions"] as Array).size())
		var wl := 0
		for w in su["wounds"]:
			wl += int(w)
		var rmax := 0
		var atk := 0
		var q := 0
		var d := 0
		var sev := 0.0
		var mev := 0.0
		var flags := [0, 0, 0, 0, 0, 0]
		var pairs: Array = []
		var gu: Variant = su.get("unit")
		if gu != null and gu.get("source_data") is OPRApiClient.OPRUnit:
			var od: OPRApiClient.OPRUnit = gu.source_data
			q = od.quality
			d = od.defense
			for w in od.weapons:
				rmax = maxi(rmax, w.range_value)
				atk += w.attacks * maxi(w.count, 1)
			var att: Dictionary = AiEv.ctx_for(gu)
			sev = snappedf(AiEv.shoot_ev(AiShooting.profiles_in_range(od.weapons, EV_REF_DIST_IN),
				att, AiEv.NEUTRAL_DEFENDER.duplicate(), EV_REF_DIST_IN), 0.01)
			mev = snappedf(AiEv.melee_ev(AiShooting.melee_profiles(od.weapons),
				att, AiEv.NEUTRAL_DEFENDER.duplicate(), true), 0.01)
			for i in FLAG_RULES.size():
				if gu.has_special_rule(FLAG_RULES[i]):
					flags[i] = 1
			pairs = _rule_pairs(gu, od)
		var row: Array = [int(su["player"]), snappedf(c.x / IN2M, 0.1),
			snappedf(c.z / IN2M, 0.1), int(su["alive"]), wl,
			1 if bool(su.get("shaken", false)) else 0,
			1 if bool(su.get("fatigued", false)) else 0,
			1 if bool(su.get("activated", false)) else 0,
			rmax, atk, q, d, sev, mev,
			flags[0], flags[1], flags[2], flags[3], flags[4], flags[5],
			pairs.size() / 2]
		row.append_array(pairs)
		rows.append(row)
	for o in state.get("objectives", []):
		var op: Vector3 = (o as Dictionary)["pos"]
		rows.append([3, snappedf(op.x / IN2M, 0.1), snappedf(op.z / IN2M, 0.1),
			int((o as Dictionary).get("owner", 0)),
			0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	# NML-1012 input v1 — the GAME-STATE row (type 4): round, rounds left,
	# the VP standing and the scoring semantics. The unit stats were already
	# rich; THIS was the net's real blindfold — no endgame sense, no idea
	# whether it is ahead, no clue which currency the mission pays.
	var fl: Dictionary = state.get("vp_flavour", {})
	var sc := str(state.get("scoring", "end"))
	var sc_code := 0
	if sc == "round_vp":
		sc_code = 1
	elif sc == "sabotage":
		sc_code = 2
	var mj := str(fl.get("majority", "end"))
	var mj_code := 0 if mj == "none" else (1 if mj == "end" else 2)
	var vp_live: Array = state.get("vp", [0, 0])
	rows.append([4, int(state.get("round", 1)), int(state.get("rounds_total", 4)),
		int(vp_live[0]) if vp_live.size() == 2 else 0,
		int(vp_live[1]) if vp_live.size() == 2 else 0,
		sc_code, mj_code, 1 if bool(fl.get("first_seize", false)) else 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	return rows


## Round-end marker seize on a SIM STATE — THE BOOK'S RULE, identical to
## SoloController.seize_objectives: one side inside the 3" ring seizes it,
## BOTH sides near makes it NEUTRAL, nobody near leaves the owner alone.
## Shaken units neither seize nor contest.
## Corrected 16.08. It used to award the marker to the MAJORITY of units,
## which is not a rule this game has, and the old docstring said "both sides
## near = neutral" when the code only did that on an exact TIE. Anything
## scored with the old rule — including the factory's fork labels — was
## scored against a game that does not exist.
## Measured the book's way since 16.08.: from the BASE EDGE and HORIZONTALLY
## (MoveIntent.distance_inches ignores height), excluding AIRCRAFT and units
## that arrived from AMBUSH in the current round. capture() carries the base
## radii, the aircraft flag and the ambush arrival ROUND for it — the round
## rather than a precomputed boolean, because a playout advances rounds and
## the lock has to expire with them.
## Mutates `owners` AND writes ownership back into the state's objective
## dicts (eval/features read them).
static func playout_seize(state: Dictionary, owners: Array) -> void:
	var objs: Array = state.get("objectives", [])
	var markers: Array = state.get("markers_meta", [])
	var units: Dictionary = state.get("units", {})
	for i in range(objs.size()):
		var op: Vector3 = (objs[i] as Dictionary)["pos"]
		# NML-1010 wave C, R1a: a CARRIED marker is owned by the carrier's side
		# for as long as the carrier is alive and unshaken — no ring test, the
		# carrier can stand anywhere. Only once it drops (drop_carried) does the
		# ring test below resume deciding the marker.
		if i < markers.size():
			var mk: Dictionary = markers[i]
			var carrier := String(mk.get("carried_by", ""))
			if bool(mk.get("carry", false)) and not carrier.is_empty():
				var cu: Dictionary = units.get(carrier, {})
				if int(cu.get("alive", 0)) > 0 and not bool(cu.get("shaken", false)):
					owners[i] = int(cu.get("player", 0))
					(objs[i] as Dictionary)["owner"] = int(owners[i])
					continue
		# SIDES PRESENT, NOT BODIES PRESENT. Until 16.08. this counted units and
		# gave the marker to the majority — a rule the game does not have. The
		# book (and SoloController.seize_objectives) says: one side near seizes
		# it, BOTH sides near makes it NEUTRAL, nobody near leaves the owner as
		# it was. The old version paid for crowding a contested marker, which
		# scores exactly nothing on the table, so a policy trained in here would
		# have learned to do the worthless thing well. The simulator follows the
		# rulebook; deviations are not permitted (maintainer, 16.08.).
		var sides := {}
		for k in state["units"]:
			var su: Dictionary = state["units"][k]
			if not can_hold_marker(su, int(state.get("round", 1))):
				continue
			var pid := int(su["player"])
			if sides.has(pid):
				continue
			if control_gap_in(su, op) <= SoloController.OBJECTIVE_CONTROL_IN + CONTROL_EPS:
				sides[pid] = true
		if sides.size() == 1:
			owners[i] = int(sides.keys()[0])
		elif sides.size() > 1:
			owners[i] = 0
		(objs[i] as Dictionary)["owner"] = int(owners[i])


## NML-1010 wave C (Relic Hunt/Capture & Hold): a `carry` marker just seized
## (owners[i] in (1,2)) and not yet carried is picked up by the seizing side's
## eligible unit (can_hold_marker) with the smallest control_gap_in; a tie goes
## to whichever unit `state["units"]` iterates first (capture order — R1/R4
## GRILL). From then on the marker's position tracks the carrier's first
## living model, so every clone_state/capture snapshot moves it for free.
static func apply_carry_step(state: Dictionary, markers: Array, owners: Array) -> void:
	var objs: Array = state.get("objectives", [])
	var units: Dictionary = state.get("units", {})
	var round_no := int(state.get("round", 1))
	for i in range(markers.size()):
		var mk: Dictionary = markers[i]
		if not bool(mk.get("carry", false)) or not String(mk.get("carried_by", "")).is_empty():
			continue
		if i >= owners.size() or i >= objs.size():
			continue
		var side := int(owners[i])
		if side != 1 and side != 2:
			continue
		if bool(mk.get("attacker_only", false)) and side != int(state.get("attacker", 0)):
			continue   # D14.5d: Rescue — only an attacking unit picks the relic up
		var op: Vector3 = (objs[i] as Dictionary)["pos"]
		var best_key := ""
		var best_gap := INF
		for k in units:
			var su: Dictionary = units[k]
			if int(su.get("player", 0)) != side or not can_hold_marker(su, round_no):
				continue
			var gap := control_gap_in(su, op)
			if gap < best_gap:
				best_gap = gap
				best_key = k
		if not best_key.is_empty():
			mk["carried_by"] = best_key
			var ps: Array = (units[best_key] as Dictionary).get("positions", [])
			if not ps.is_empty():
				(objs[i] as Dictionary)["pos"] = ps[0]


## HEAD_QUEUE #12/#13 (rebuilt 23.08.): ONE marker measure for referee AND
## planner. The nearest BASE EDGE gap in inches, measured HORIZONTALLY — the
## same way MoveIntent.distance_inches measures for the real check. A 3D
## centre-to-centre measure is a tighter ring than the book's, and on elevated
## terrain it is a different ring altogether: a model 2" out on a 5" roof read
## 5.4" and silently stopped counting as a holder.
static func control_gap_in(su: Dictionary, obj_pos: Vector3) -> float:
	var ps: Array = su.get("positions", [])
	if ps.is_empty():
		return INF
	var radii: Array = su.get("radii", [])
	var best := INF
	for pi in range(ps.size()):
		var dp: Vector3 = (ps[pi] as Vector3) - obj_pos
		var d_in := Vector3(dp.x, 0.0, dp.z).length() / IN2M
		var r_in: float = (float(radii[pi]) / IN2M) if pi < radii.size() else 0.0
		best = minf(best, d_in - r_in)
	return best


## The referee's eligibility set — who may hold a marker at a round end at all:
## alive, not Shaken, not an Aircraft, and not a unit that arrived from Ambush
## THIS round (GF/AoF v3.5.1 p.13: it may act, it may not seize).
static func can_hold_marker(su: Dictionary, round_no: int) -> bool:
	if int(su.get("alive", 0)) <= 0 or bool(su.get("shaken", false)):
		return false
	if bool(su.get("aircraft", false)):
		return false
	return int(su.get("ambush_arrived_round", -1)) != round_no


## NML-1008 (GF Advanced v3.5.1): cumulative VICTORY POINTS — at the end of
## each round 1 VP per controlled marker; at game end +1 VP for controlling
## more markers. The maintainer's D2 curve ("markers gain value steadily")
## is this rule; every scoring consumer switches to this currency.
static func vp_round_add(owners: Array, vp: Array) -> void:
	for o in owners:
		if int(o) == 1:
			vp[0] += 1
		elif int(o) == 2:
			vp[1] += 1


static func vp_end_bonus(owners: Array, vp: Array) -> void:
	var m1 := 0
	var m2 := 0
	for o in owners:
		if int(o) == 1:
			m1 += 1
		elif int(o) == 2:
			m2 += 1
	if m1 > m2:
		vp[0] += 1
	elif m2 > m1:
		vp[1] += 1


## NML-1010 W2 — one entry point for every round_vp mission flavour, so the
## live game, the arena and the planner playout all speak the same book:
## flavour.majority = "end" (default; Pitched Battle/Capture&Hold/HQ pay the
## majority bonus once at game end), "round" (Domination pays it EVERY
## round), or "none" (Mosh Pit). flavour.first_seize pays 1 VP the FIRST
## time either side controls a marker (Mosh Pit); memo carries that flag
## across rounds (memo.first_seizer = 0 until claimed).
static func vp_score_round(owners: Array, vp: Array, flavour: Dictionary, memo: Dictionary, markers: Array = []) -> void:
	if str(flavour.get("mode", "")) == "demolition":
		# Demolition (book + maintainer 17.08.): 1 VP per round while the OWN
		# marker stands; once BOTH are gone, the side whose marker fell FIRST
		# collects the revenge VP from the event round onward — destroying
		# first and losing later earns nothing.
		for side in [1, 2]:
			var own_alive := false
			var own_seq := 0
			var enemy_destroyed := false
			var enemy_seq := 0
			for mk in markers:
				var mo: Dictionary = mk
				var ob := int(mo.get("owned_by", 0))
				if ob == side:
					own_alive = not bool(mo.get("destroyed", false))
					own_seq = int(mo.get("destroyed_seq", 0))
				elif ob == 3 - side:
					enemy_destroyed = bool(mo.get("destroyed", false))
					enemy_seq = int(mo.get("destroyed_seq", 0))
			if own_alive:
				vp[side - 1] += 1
			elif enemy_destroyed and own_seq < enemy_seq:
				vp[side - 1] += 1
		return
	vp_round_add(owners, vp)
	if str(flavour.get("majority", "end")) == "round":
		vp_end_bonus(owners, vp)
	if bool(flavour.get("first_seize", false)) and int(memo.get("first_seizer", 0)) == 0:
		for o in owners:
			if int(o) == 1 or int(o) == 2:
				memo["first_seizer"] = int(o)
				vp[int(o) - 1] += 1
				break


static func vp_score_end(owners: Array, vp: Array, flavour: Dictionary) -> void:
	if str(flavour.get("majority", "end")) == "end":
		vp_end_bonus(owners, vp)


## NML-1010 W3 — destructible OWNED markers (Sabotage, Demolition). An owned
## marker that the ENEMY alone holds at round end is destroyed on the spot
## and never scores again; the sequence counter orders same-round losses
## (the maintainer's Demolition tiebreak). markers entries: {owned_by:int,
## destructible:bool, destroyed:bool, destroyed_seq:int}. owners[i] is
## zeroed for a destroyed marker so no later scorer counts a ghost.
static func apply_destroy_step(markers: Array, owners: Array, seq: Array) -> Array:
	var events: Array = []
	for i in range(markers.size()):
		var mk: Dictionary = markers[i]
		if not bool(mk.get("destructible", false)) or bool(mk.get("destroyed", false)):
			continue
		var owner_side := int(mk.get("owned_by", 0))
		if owner_side <= 0 or i >= owners.size():
			continue
		if int(owners[i]) == 3 - owner_side:
			mk["destroyed"] = true
			seq[0] = int(seq[0]) + 1
			mk["destroyed_seq"] = int(seq[0])
			owners[i] = 0
			events.append({"index": i, "destroyed_by": 3 - owner_side})
	return events


## Sabotage end verdict (book): you win by destroying the enemy's marker
## WHILST keeping your own intact — anything else is a draw.
static func sabotage_winner(markers: Array) -> String:
	var alive := {1: false, 2: false}
	for mk in markers:
		var mo: Dictionary = mk
		var side := int(mo.get("owned_by", 0))
		if side == 1 or side == 2:
			alive[side] = not bool(mo.get("destroyed", false))
	if alive[1] and not alive[2]:
		return "p1"
	if alive[2] and not alive[1]:
		return "p2"
	return "draw"


## NML-1048 — THE end-of-game referee, so the verdict the player reads in the
## summary can never disagree with the one the arena writes into its result:
## a progressive mission is decided by the round_vp ledger (booked every round
## by main._solo_book_mission_vp), sabotage by its own destroy verdict, every
## other mission by the markers held at the end, and a board with no markers
## at all by surviving models. Returns "p1" / "p2" / "draw". Lifted from
## tools/arena_match.gd with the branch order intact — re-deciding the 633
## measured self-play games through it reproduces all 633 recorded winners.
static func mission_winner(scoring: String, owners: Array, vp: Array,
		markers: Array, alive1: int, alive2: int) -> String:
	if scoring == "sabotage":
		return sabotage_winner(markers)
	if scoring == "round_vp":
		var v1: int = int(vp[0]) if vp.size() > 0 else 0
		var v2: int = int(vp[1]) if vp.size() > 1 else 0
		return ("p1" if v1 > v2 else "p2") if v1 != v2 else "draw"
	var p1 := 0
	var p2 := 0
	for o in owners:
		if int(o) == 1:
			p1 += 1
		elif int(o) == 2:
			p2 += 1
	if p1 != p2:
		return "p1" if p1 > p2 else "p2"
	if owners.is_empty() and alive1 != alive2:
		return "p1" if alive1 > alive2 else "p2"
	return "draw"


## D9 (R11a): a marker's horizontal point in inches — a CARRIED marker sits at its
## carrier's first model less that model's base radius (the carrier's nearest base
## edge, as control_gap_in measures), a free one at its spot. [] = destroyed/none.
static func marker_point_in(state: Dictionary, i: int) -> Array:
	var markers: Array = state.get("markers_meta", [])
	var objs: Array = state.get("objectives", [])
	if i >= markers.size() or i >= objs.size() or bool((markers[i] as Dictionary).get("destroyed", false)):
		return []
	var mk: Dictionary = markers[i]
	var carrier := String(mk.get("carried_by", ""))
	if bool(mk.get("carry", false)) and not carrier.is_empty():
		var cu: Dictionary = (state.get("units", {}) as Dictionary).get(carrier, {})
		var ps: Array = cu.get("positions", [])
		if ps.is_empty():
			return []
		var rs: Array = cu.get("radii", [])
		var r_in: float = (float(rs[0]) / IN2M) if not rs.is_empty() else 0.0
		return [(ps[0] as Vector3).x / IN2M, (ps[0] as Vector3).z / IN2M, r_in]
	var op: Vector3 = (objs[i] as Dictionary)["pos"]
	return [op.x / IN2M, op.z / IN2M, 0.0]


## D9 VIP verdict: a marker within 6" of the edge OPPOSITE the one the defender
## deployed on (deploy_edge = that edge's z sign, +1/-1) = defender, else attacker.
static func escort_winner(state: Dictionary, deploy_edge: int, table_d_in: float) -> String:
	var att := int(state.get("attacker", 0))
	if (att != 1 and att != 2) or deploy_edge == 0:
		return "draw"
	var target := -float(signi(deploy_edge))
	var home := false
	for i in range(state.get("objectives", []).size()):
		var pt := marker_point_in(state, i)
		if not pt.is_empty() and table_d_in / 2.0 - target * float(pt[1]) - float(pt[2]) <= 6.0 + CONTROL_EPS:
			home = true
	var defender := 3 - att
	return "p%d" % (defender if home else att)


## D9 Smash & Grab / Rescue verdict: a marker within 6" of ANY table edge = attacker.
static func extract_winner(state: Dictionary, table_w_in: float, table_d_in: float) -> String:
	var att := int(state.get("attacker", 0))
	if att != 1 and att != 2:
		return "draw"
	var out := false
	for i in range(state.get("objectives", []).size()):
		var pt := marker_point_in(state, i)
		if pt.is_empty():
			continue
		var gap := minf(table_w_in / 2.0 - absf(float(pt[0])), table_d_in / 2.0 - absf(float(pt[1]))) - float(pt[2])
		if gap <= 6.0 + CONTROL_EPS:
			out = true
	return "p%d" % (att if out else 3 - att)


## The `escort` / `extract` scoring ids of mission_winner; "" for any other id.
static func role_winner(scoring: String, state: Dictionary, deploy_edge: int,
		table_w_in: float, table_d_in: float) -> String:
	if scoring == "escort":
		return escort_winner(state, deploy_edge, table_d_in)
	if scoring == "extract":
		return extract_winner(state, table_w_in, table_d_in)
	return ""


## One activation with stochastic rounding (core self-play games).
static func resolve_stochastic(state: Dictionary, action: Dictionary,
		rng: RandomNumberGenerator) -> Dictionary:
	stochastic_rng = rng
	var out := resolve(state, action)
	stochastic_rng = null
	return out



## Deep-copies the DYNAMIC layers (positions/wounds/flags/objective owners);
## GameUnit refs stay shared — they are read-only by contract.
static func clone_state(state: Dictionary) -> Dictionary:
	var _prof_t0 := Time.get_ticks_usec() if profile_enabled() else 0
	var units := {}
	for key in state["units"]:
		var su: Dictionary = (state["units"][key] as Dictionary).duplicate()
		su["positions"] = (su["positions"] as Array).duplicate()
		su["wounds"] = (su["wounds"] as Array).duplicate()
		# radii are mutated alongside positions when a model dies, so they must
		# be copied like them — a shared array would let one rollout edit another
		su["radii"] = (su.get("radii", []) as Array).duplicate()
		# A1b-1: "mods" is a snapshot dict, not shared state — a clone owns its own copy.
		# ("mods_base" is the capture-time reading and is NEVER written after capture,
		# so the shallow ref the duplicate above carries over is safe to share.
		# "attached"/"attached_to" are the same kind of shared read-only reference.)
		su["mods"] = (su.get("mods", {}) as Dictionary).duplicate()
		units[key] = su
	var objectives: Array = []
	for o in state["objectives"]:
		objectives.append((o as Dictionary).duplicate())
	# W3: marker mission state must be COPIED per rollout — shared dicts would
	# let one playout's destructions leak into its siblings and the live game.
	var markers_meta: Array = []
	for mk in state.get("markers_meta", []):
		markers_meta.append((mk as Dictionary).duplicate())
	var out := {"round": state["round"], "rounds_total": state["rounds_total"],
		"units": units, "objectives": objectives}
	# NML-1069: the round's cast log rides the state and must be COPIED, not shared —
	# a rollout that casts would otherwise stamp its imagined spells into the real game.
	if state.has("cast_events"):
		out["cast_events"] = (state["cast_events"] as Array).duplicate()
	if state.has("terrain_at"):
		out["terrain_at"] = state["terrain_at"]
	if state.has("charge_illegal"):   # head wave 1: legality rides every imagined step
		out["charge_illegal"] = state["charge_illegal"]
	if state.has("los_at"):   # sight feature for net-guided playout tuples
		out["los_at"] = state["los_at"]
	if state.has("los_blocked"):
		out["los_blocked"] = state["los_blocked"]
	if state.has("markers_meta"):
		out["markers_meta"] = markers_meta
		out["destroy_seq"] = [int((state.get("destroy_seq", [0]) as Array)[0])]
	for kf in ["scoring", "vp", "vp_flavour", "vp_memo"]:
		if state.has(kf):
			out[kf] = state[kf]
	if profile_enabled():
		profile["clone"] += Time.get_ticks_usec() - _prof_t0
		profile["clone_n"] += 1
	return out


## A unit's own key + its attached heroes' keys, plus (when include_host)
## its host's key. Only the attached-heroes half mirrors SoloController.
## _spacing_zones_world's exemption — host inclusion is a SIM-ONLY necessity
## for the MOVER group, since a joined hero can activate apart from its host
## here (unlike the table, solo_controller.gd:~397). The CHARGE TARGET group
## always passes include_host = false to match the table's target zone.
static func _unit_group(next: Dictionary, key: String, include_host: bool = true) -> Dictionary:
	var group := {key: true}
	if not next["units"].has(key):
		return group
	var su: Dictionary = next["units"][key]
	for hk in su.get("attached", []):
		group[str(hk)] = true
	if include_host:
		var host_key := str(su.get("attached_to", ""))
		if host_key != "":
			group[host_key] = true
	return group


## NML-1068: the largest fraction t in [0,1] of `delta` that leaves every mover
## model clear of every OTHER alive unit's alive models (no-go disc radius =
## other model radius + UNIT_SPACING_IN + mover model radius, horizontal
## distance only — the control_gap_in convention). The engine forbids ENDING
## inside a no-go disc, never merely leaving one — deployment in the trainer
## has no spacing rule, so a captured state may legally start with units
## overlapping. (1) t=1 legal -> 1.0, regardless of the start. (2) else, start
## (t=0) legal -> an 8-step binary search (monotone: legality can only lapse
## as t grows away from a clear start). (3) else (start AND full move both
## illegal, no monotone guarantee — the path may cross clear ground) -> a
## descending 8-point sample t=1.0,0.875,...,0.125, largest legal wins, 0.0 if
## none are. Radii come from the snapshot, falling back to the shared default
## base radius when absent.
## NML-1073 S1: `charge_key` (the CHARGE victim, if any) mirrors the table's
## no-go zones — the mover and its attached heroes are exempt entirely (no
## obstacle at all), reserve (dormant) and Aircraft units are skipped, and the
## charge target (plus ITS attached heroes) gets a body-only (buffer 0.0) disc
## so a charge may end in base contact — every other unit keeps the full
## UNIT_SPACING_IN buffer. GF Advanced Rules v3.5.1 p.7: models may never be
## within 1" of models from other units unless taking a Charge action, which
## may ignore that restriction toward base contact with ONE enemy unit.
## Fixup2 review (doc-only): the seam-ON exemption above applies to EVERY
## move kind, not only charges — mover_group already swallows attached heroes
## + host regardless of `charge_key`, and dormant/aircraft are never obstacles.
static func _spacing_fraction(next: Dictionary, mover_key: String, positions: Array,
		mover_radii: Array, delta: Vector3, charge_key: String = "") -> float:
	if delta.length_squared() <= 0.0:
		return 1.0
	var buffer_m := SoloController.UNIT_SPACING_IN * IN2M
	var mover_group := _unit_group(next, mover_key)
	# NML-1068 S1 review (a): the target group is body-only for the target ITSELF
	# and ITS heroes — never its host. Without include_host = false here, charging
	# a joined hero would make its whole host regiment go body-only too.
	var target_group := _unit_group(next, charge_key, false) if charge_key != "" else {}
	var obstacles: Array = []   # {"c": Vector3, "r": float} per other alive model
	for key in next["units"]:
		if mover_group.has(key):
			continue
		var ou: Dictionary = next["units"][key]
		if bool(ou.get("dormant", false)) or bool(ou.get("aircraft", false)):
			continue
		var o_buffer := 0.0 if target_group.has(key) else buffer_m
		var o_positions: Array = ou.get("positions", [])
		var o_radii: Array = ou.get("radii", [])
		for oi in range(o_positions.size()):
			var o_r: float = float(o_radii[oi]) if oi < o_radii.size() else SeparationChecker.DEFAULT_BASE_RADIUS_M
			obstacles.append({"c": o_positions[oi], "r": o_r + o_buffer})
	if obstacles.is_empty():
		return 1.0
	var legal := func(t: float) -> bool:
		for i in range(positions.size()):
			var own_r: float = float(mover_radii[i]) if i < mover_radii.size() else SeparationChecker.DEFAULT_BASE_RADIUS_M
			var p: Vector3 = (positions[i] as Vector3) + delta * t
			for ob in obstacles:
				var oc: Vector3 = ob["c"]
				if Vector3(p.x - oc.x, 0.0, p.z - oc.z).length() < float(ob["r"]) + own_r:
					return false
		return true
	if legal.call(1.0):
		return 1.0
	if legal.call(0.0):
		var lo := 0.0
		var hi := 1.0
		for _i in range(8):
			var mid := (lo + hi) * 0.5
			if legal.call(mid):
				lo = mid
			else:
				hi = mid
		return lo
	for i in range(8):
		var t: float = 1.0 - float(i) * 0.125
		if legal.call(t):
			return t
	return 0.0


## Resolves one activation IN EXPECTATION on a cloned state and returns it.
## action: {"unit": key, "kind": AiDecision.Action, "dest": Vector3 (optional
## move goal for the unit centre)}. Movement v0 (plan D4): the whole unit
## translates toward dest, clamped by the official move band — no pathfinding.
static func resolve(state: Dictionary, action: Dictionary) -> Dictionary:
	var _prof_t0 := Time.get_ticks_usec() if profile_enabled() else 0
	var next := clone_state(state)
	if morale_by_probability:
		_morale_round = int(next["round"])
		var slot := 0
		for k in next["units"]:
			(next["units"][k] as Dictionary)["_slot"] = slot
			slot += 1
	var su: Dictionary = next["units"][action["unit"]]
	var was_shaken := bool(su.get("shaken", false))
	var kind: int = int(action.get("kind", AiDecision.Action.HOLD))
	var charge_dist := 0.0
	var charge_target := str(action.get("charge", ""))
	if kind == AiDecision.Action.CHARGE and next["units"].has(charge_target):
		charge_dist = maxf(_engage_gap_in(next, su, su["positions"], next["units"][charge_target]), 0.0)
	var bands := SoloController.sim_move_bands(su["unit"])
	var band_in := 0.0
	if kind == AiDecision.Action.ADVANCE:
		band_in = float(bands.get("advance", 6))
	elif kind == AiDecision.Action.RUSH:
		band_in = float(bands.get("rush", 12))
	elif kind == AiDecision.Action.CHARGE:
		band_in = float(bands.get("charge", bands.get("rush", 12)))
	var positions: Array = su["positions"]
	if band_in > 0.0 and action.has("dest") and not positions.is_empty():
		var centre := Vector3.ZERO
		for p in positions:
			centre += p as Vector3
		centre /= positions.size()
		var delta: Vector3 = (action["dest"] as Vector3) - centre
		var reach_m := band_in * IN2M
		if delta.length() > reach_m:
			delta = delta.normalized() * reach_m
		# NML-1068: RUSH and CHARGE share this same translation — one clamp covers both.
		if spacing_enabled():
			var _prof_sp_t0 := Time.get_ticks_usec() if profile_enabled() else 0
			delta *= _spacing_fraction(next, action["unit"], positions, su.get("radii", []), delta,
				str(action.get("charge", "")))
			if profile_enabled():
				profile["spacing"] += Time.get_ticks_usec() - _prof_sp_t0
				profile["spacing_n"] += 1
		for i in range(positions.size()):
			positions[i] = (positions[i] as Vector3) + delta
		# BUG-3 fold, half 2 (mirrors sim.rs:940): a joined hero's models ride the HOST's
		# rigid delta — the table plans the host's move over ONE model list that already
		# contains them (SoloController._moving_models -> get_alive_models_with_attached()).
		# After both clamps, so the hero lands inside the host's footprint.
		if hero_fold_enabled():
			for hk in su.get("attached", []):
				if not next["units"].has(hk):
					continue
				var hp: Array = (next["units"][hk] as Dictionary)["positions"]
				for i in range(hp.size()):
					hp[i] = (hp[i] as Vector3) + delta
		# FAB-A5 fix: the sim's own move stamp. `moved_round` lives on the LIVE unit and the
		# simulation never writes it, so the Hold read has to come from THIS resolution: any
		# move arm marks the snapshot entry, a HOLD leaves it absent (the live fallback stays
		# for a unit that really moved on the table before the snapshot).
		su["_moved_round"] = int(next["round"])
		var terrain_at: Callable = next.get("terrain_at", Callable())
		if terrain_at.is_valid():   # T2b: the mover's cover follows it (unit-centre probe, v0)
			su["in_cover"] = TerrainRules.gives_cover(int(terrain_at.call(centre + delta)))
	# NML-1069 — the CAST SUB-PHASE: after the move, before ANY attack, for every
	# activation (the old cast site was a rider inside the shoot branch below, so a
	# melee caster never cast at all). stochastic_rng null = expectation path.
	# A/B seam (cast_phase_enabled): OFF restores the legacy shoot-rider below
	# instead, so shipped rollouts stay byte-identical until the never-worse A/B.
	if cast_phase_enabled():
		var _prof_c_t0 := Time.get_ticks_usec() if profile_enabled() else 0
		var cast_event := _cast_phase(next, str(action["unit"]), stochastic_rng)
		if profile_enabled():
			profile["cast"] += Time.get_ticks_usec() - _prof_c_t0
			profile["cast_n"] += 1
		if not cast_event.is_empty():
			if not next.has("cast_events"):
				next["cast_events"] = []
			(next["cast_events"] as Array).append(cast_event)
	var shoot_key := str(action.get("shoot", ""))
	if shoot_key != "" and next["units"].has(shoot_key) and sees(su, shoot_key) \
			and (kind == AiDecision.Action.HOLD or kind == AiDecision.Action.ADVANCE):
		var tu: Dictionary = next["units"][shoot_key]
		if _los_clear(next, su, tu):
			var round_now := int(next["round"])
			# NML-1132: measured over the TABLE's own two model sets — host + attached
			# heroes on both sides (_fold_dist_in below), because the table's reach test
			# runs from the FIRING MEMBER's models to the target unit AND its heroes
			# (main.gd:4086-4103). Fold off: the same single dist_in call as before.
			var d := _fold_dist_in(next, su, positions, tu)
			var alive_before := int(tu["alive"])
			var wounds_before := _wounds_left(tu)
			var profiles := _profiles_of(su, false, d, next)
			# FAB-A5 fix: the ATTACKER's Hold is the SIMULATED ACTION (plus the sim's own move
			# stamp) — the old read fell back to a live `moved_round` the sim never wrote, so an
			# ADVANCE+shoot still priced the Artillery +1 (Fable F5).
			var att_held := kind == AiDecision.Action.HOLD and _held_for(su, round_now)
			var att := _ctx_of(su, false, att_held)
			var phantom := 0
			if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
				# AI-06: the Shred-vs-plain EV gap is hits x SIX_P, each 1 worth the map's
				# phantom_wounds_per_save_one; Regeneration is neutralised on both clones.
				var phantom_def: Dictionary = _ctx_of(tu, false, _held_for(tu, round_now))
				phantom_def["regeneration"] = false
				var per := int(RulesRegistry.unit_param(su["unit"] as GameUnit, "Scourge",
					"phantom_wounds_per_save_one", 2))
				for p in profiles:
					if not ((p as Dictionary).get("rules", []) as Array).has("Scourge"):
						continue
					var plain: Dictionary = (p as Dictionary).duplicate()
					plain["shred"] = false
					var probe: Dictionary = (p as Dictionary).duplicate()
					probe["shred"] = true
					var with_shred := AiEv.profile_ev(probe, att, phantom_def, d, false)
					var without := AiEv.profile_ev(plain, att, phantom_def, d, false)
					phantom += int(round((with_shred - without) * per))
			# EPOCH_93_DANGER_RULES_RIDER (core twin `sim::resolve`): from 93 the legacy rider is off on every path, the
			# volley is the weapons only and spends no spell token — the table has no such rider, its casts are the planned ones.
			if cast_phase_enabled() or AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_93_DANGER_RULES_RIDER:
				_apply_expected_wounds(tu, AiEv.shoot_ev(profiles, att,
					_ctx_of(tu, false, _held_for(tu, round_now)), d))
			else:
				# Seam OFF below 93: the legacy spell rider, verbatim from dabd1da — the
				# sub-phase above never ran, so casting only happens inside a shoot pick.
				var volley := AiEv.shoot_ev(profiles, att,
					_ctx_of(tu, false, _held_for(tu, round_now)), d)
				var sp := spell_ev_of(su, tu, d)
				if float(sp["ev"]) > 0.0:
					volley += float(sp["ev"])
					su["casts"] = int(su.get("casts", 0)) - int(sp["cost"])
				_apply_expected_wounds(tu, volley)
			_expected_shooting_morale(tu, alive_before, wounds_before, phantom)
	var charge_key := str(action.get("charge", ""))
	if kind == AiDecision.Action.CHARGE and charge_key != "" and next["units"].has(charge_key):
		var tu: Dictionary = next["units"][charge_key]
		# NML-1073 S1b: melee resolves once the charge reaches BASE CONTACT (GF
		# Advanced Rules v3.5.1 p.7/p.9 — charging models move into base contact,
		# melee follows), so the trigger is the EDGE gap, not the centre distance:
		# two 32 mm bases (radius 0.016 m) meet at a 1.26" centre distance, past
		# the old CONTACT_IN=1.0" gate, so a landed 32 mm+ charge never fought.
		# NML-1073 S1d: the tolerance is the TABLE's engage distance,
		# SoloController.MELEE_ENGAGE_IN (1"), not the 0.25" contact epsilon S1b
		# used. main.gd:7971-7986 is the truth — within 1" of base edge the charge
		# SNAPS into clean contact and fights, only beyond it does it fall short.
		# S1b's 0.25" left the imagination 0.75" stricter than the table: in the
		# 400-game A/B all 30 "move budget spent" fall-shorts sat at a 0.1-1.0"
		# gap — charges the table would have connected. 1" also swallows both
		# spacing-clamp shortfalls (bisection <= delta/256, 1/8th fallback sweep).
		# NML-1129: measured over the TABLE's own two model lists — with the hero fold on
		# that is host + attached heroes on BOTH sides (_engage_gap_in below), not the two
		# hosts alone. Fold off: the same single edge_gap_in call as before, byte for byte.
		if _engage_gap_in(next, su, positions, tu) <= SoloController.MELEE_ENGAGE_IN:
			var tu_before := _wounds_left(tu)
			var su_before := _wounds_left(su)
			# NML-1132: both strike phases are built the way the table builds them —
			# the host's melee set PLUS every alive attached hero's (main.gd:4284-4290),
			# on the charger and on the striking-back defender alike.
			var su_profiles := _profiles_of(su, true, 0.0, next)
			var phantom_on_tu := _scourge_phantom_ev(su_profiles, _ctx_of(su, true), _ctx_of(tu),
				charge_dist, true, su["unit"] as GameUnit)
			_apply_expected_wounds(tu, AiEv.melee_ev(su_profiles, _ctx_of(su, true), _ctx_of(tu),
				true, charge_dist))
			su["fatigued"] = true
			var phantom_on_su := 0
			if int(tu["alive"]) > 0:   # survivors strike back, already survivor-scaled
				var tu_profiles := _profiles_of(tu, true, 0.0, next)
				phantom_on_su = _scourge_phantom_ev(tu_profiles, _ctx_of(tu, true), _ctx_of(su), 0.0,
					false, tu["unit"] as GameUnit)
				_apply_expected_wounds(su, AiEv.melee_ev(tu_profiles, _ctx_of(tu, true),
					_ctx_of(su), false))
				# W-P1 parity (p.9): striking back fatigues the DEFENDER too — the
				# game stamps both sides, the sim only ever stamped the charger.
				tu["fatigued"] = true
			# MEL-10e: the sim's charge move rolls no Dangerous test, so the charge-move
			# self-wound term is 0; the argument keeps the call shaped like the table twin.
			_expected_melee_morale(su, su_before, tu, tu_before, 0, phantom_on_su, phantom_on_tu)
	# Shaken recovery (p.10): the idle activation clears Shaken — the recovery
	# hold plan()/the rollout policy hand a shaken unit buys next round back.
	if was_shaken and kind == AiDecision.Action.HOLD and shoot_key == "":
		su["shaken"] = false
	su["activated"] = true
	# BUG-3 fold, half 3 (mirrors sim.rs:1122): the host's activation SPENDS its joined
	# heroes too — what keeps the "un-activated" readings honest (AiMissionEval moves_left
	# :611, board_rows :252) once the host has gone. The pool filter alone would leave the
	# hero looking fresh to every feature that counts activations left.
	if hero_fold_enabled():
		for hk in su.get("attached", []):
			if next["units"].has(hk):
				(next["units"][hk] as Dictionary)["activated"] = true
	if profile_enabled():
		profile["resolve"] += Time.get_ticks_usec() - _prof_t0
		profile["resolve_n"] += 1
	return next


const CONTACT_IN := 1.0
const CONTROL_EPS := 0.001   # float guard on the inclusive 3" ring

## Snapshot LOS: no matrix (no los_of wired at capture) = everyone sees
## everyone, byte-identical to pre-T2. V0 approximation, documented: the
## matrix is CAPTURE-TIME — a unit moved during a rollout keeps its captured
## sight lines (exact for hold+shoot, approximate after moves).
## Dynamic LOS: a state-level `los_blocked` callable probes CURRENT unit
## centres — needed by the core runner, where resolve moves units across whole
## games and a capture-time matrix would go stale. Engine snapshots do not
## carry the callable, so their behaviour is unchanged.
static func _los_clear(state: Dictionary, su: Dictionary, tu: Dictionary) -> bool:
	var lb: Callable = state.get("los_blocked", Callable())
	if not lb.is_valid():
		return true
	return not bool(lb.call(_centre_of(su), _centre_of(tu)))


static func _centre_of(su: Dictionary) -> Vector3:
	var c := Vector3.ZERO
	var ps: Array = su["positions"]
	if ps.is_empty():
		return c
	for p in ps:
		c += p as Vector3
	return c / ps.size()


static func sees(su: Dictionary, other_key: String) -> bool:
	if not su.has("los"):
		return true
	return bool((su["los"] as Dictionary).get(other_key, true))

## Nearest-model gap between two snapshot position arrays, inches.
static func dist_in(a: Array, b: Array) -> float:
	var best := INF
	for pa in a:
		for pb in b:
			best = minf(best, ((pa as Vector3) - (pb as Vector3)).length())
	return best / IN2M


## Nearest BASE-EDGE gap between two snapshot position arrays, inches: min over
## all model pairs of (horizontal centre distance - r_a - r_b); a radii array
## shorter than its positions falls back to SeparationChecker.DEFAULT_BASE_
## RADIUS_M per missing entry (same convention as _spacing_fraction). Negative
## = bases already overlapping. Horizontal (x/z), not 3D — mirrors the spacing
## clamp's own probe (Vector3(p.x-oc.x, 0.0, p.z-oc.z).length()), since model
## height never gates a tabletop contact measurement. Either array empty -> INF,
## same as dist_in.
static func edge_gap_in(a_pos: Array, a_radii: Array, b_pos: Array, b_radii: Array) -> float:
	var best := INF
	for ai in range(a_pos.size()):
		var pa: Vector3 = a_pos[ai]
		var ra: float = float(a_radii[ai]) if ai < a_radii.size() else SeparationChecker.DEFAULT_BASE_RADIUS_M
		for bi in range(b_pos.size()):
			var pb: Vector3 = b_pos[bi]
			var rb: float = float(b_radii[bi]) if bi < b_radii.size() else SeparationChecker.DEFAULT_BASE_RADIUS_M
			best = minf(best, Vector3(pa.x - pb.x, 0.0, pa.z - pb.z).length() - ra - rb)
	return best / IN2M


## NML-1129 — BUG-3 fold, HALF 4 (mirrors sim.rs:297-320 `engage_gap_in`): the landed charge's
## ENGAGE test asks the TABLE's own question. The table's AI melee (deleted by one-core-melee M1) measured with
## `SoloController.nearest_melee_gap_in` (solo_controller.gd:8536), which runs over
## `_moving_models` (:5385 -> `get_alive_models_with_attached()`) on BOTH sides — so an attached
## hero standing at the front of its host, or on the target, closes the gap. Half 2 above already
## MOVES those hero models with the host, so measuring the two HOSTS alone left the imagination
## calling a charge short that the table fights (NML-1128 bisect: act 26 of qbf_ref
## alien_hives_1000_vs_battle_brothers_1000_s27, a 3-model host with one attached hero).
## `edge_gap_in` is itself a minimum over model pairs, so the minimum over the
## (host + heroes) x (host + heroes) cross product IS the one number `nearest_melee_gap_in`
## returns; a hero with no models left has an empty position array and contributes INF, exactly
## the way an empty `b_shapes` does there.
## SEAM-GATED on `hero_fold_enabled()` alone — no new seam: without the fold nothing else is
## folded either (the pool, the move, the activation), so folding HERE would measure a unit the
## rest of resolve() does not believe in. Fold off = the single `edge_gap_in` call, byte for byte.
## NML-1148 corpus-vintage pin: a replay of a corpus recorded BEFORE the engage fold
## (NML-1129) and the weapon fold (NML-1132) must run those two halves OFF while the fold's
## pool/move/spend halves were live (the header's hero_attach is true) — the recorded rollouts
## measured host-only engage gaps (qbg_ref s27, nodes.jsonl node 965). GDScript gates all four
## halves on hero_fold_enabled() alone, so the replay tool pins the late halves here; -1 =
## unread = today's behaviour, so no live game or other caller changes unless the pin is set.
static var engage_fold_vintage := -1
static func _engage_gap_in(next: Dictionary, su: Dictionary, su_positions: Array,
		tu: Dictionary) -> float:
	if not hero_fold_enabled() or engage_fold_vintage == 1:
		return edge_gap_in(su_positions, su.get("radii", []), tu["positions"], tu.get("radii", []))
	var a_side: Array = [[su_positions, su.get("radii", [])]]
	_append_attached_models(next, su, a_side)
	var b_side: Array = [[tu["positions"], tu.get("radii", [])]]
	_append_attached_models(next, tu, b_side)
	var best := INF
	for a in a_side:
		for b in b_side:
			best = minf(best, edge_gap_in(a[0], a[1], b[0], b[1]))
	return best


## The [positions, radii] pairs of a snapshot unit's attached heroes, appended to `out` — the
## same `next["units"].has(hk)` guard halves 2 and 3 use, so a hero the snapshot does not carry
## is skipped rather than faked. A dead hero's position array is empty (_apply_expected_wounds
## trims it), which edge_gap_in answers with INF.
static func _append_attached_models(next: Dictionary, u: Dictionary, out: Array) -> void:
	for hk in u.get("attached", []):
		if not next["units"].has(hk):
			continue
		var hu: Dictionary = next["units"][hk]
		out.append([hu["positions"], hu.get("radii", [])])


## AiEv context sourced from the SNAPSHOT's dynamic layer, not the live models.
## `melee`: a FATIGUED unit hits only on unmodified 6s in melee (GF v3.5.1
## p.9) — approximated as Quality 6 for the EV; shooting is unaffected. The
## EV layer itself is fatigue-blind, so the snapshot flag must be priced here.
## `held` (rules 3.6 SHO-05 / SHO-06e): the table's Hold read — not moved this round. Stamped
## through `ctx_for` so the Artillery shooter +1 and target -1 gates can see it.
static func _ctx_of(su: Dictionary, melee := false, held := true) -> Dictionary:
	var ctx := AiEv.ctx_for(su["unit"], bool(su.get("in_cover", false)), 0, held)
	ctx["held"] = held
	ctx["models"] = int(su["alive"])
	# Rules 3.6 (SHO-09s): the two TARGET-STATE facts the conditional-AP arms read, off the same
	# snapshot `_below_half` already measures for morale.
	ctx["above_half_strength"] = not _below_half(su)
	ctx["shaken_or_fatigued"] = bool(su.get("shaken", false)) or bool(su.get("fatigued", false))
	# Rules 3.6 (SHO-09b): the snapshot carries no board, so the EV is blind (0) — the same honest
	# false the core's EV seams read; the live dice path stamps it from the terrain sampler.
	ctx["near_terrain"] = false
	# W-P1 parity: the flag rides the ctx — profile_ev hard-sets the natural-6
	# target itself (the old quality=6 approximation still let modifiers move it).
	# S1-02 (GF/AoF v3.5.1 p.10): a Shaken unit strikes back counting as fatigued.
	if melee and (bool(su.get("fatigued", false)) or bool(su.get("shaken", false))):
		ctx["fatigued"] = true
	return ctx


## Rules 3.6 (SHO-05 / SHO-06e): the table's Hold read for a snapshot unit — `moved_round` against
## the round the sim is resolving, the SAME expression main.gd's `_solo_unit_held` uses. Since
## FAB-A5 the sim writes its OWN stamp (`su["_moved_round"]`, set by `resolve`'s move arms); the
## live unit is only the fallback for a snapshot unit that never moved inside the resolution.
## No stamp and no unit reference means held, the old default.
static func _held_for(su: Dictionary, round_no: int) -> bool:
	if su.has("_moved_round"):
		return int(su["_moved_round"]) != round_no
	var unit := su.get("unit") as GameUnit
	if unit == null:
		return true
	return int(unit.unit_properties.get("moved_round", -1)) != round_no


## Weapon profiles with attacks scaled to the snapshot's survivors (dead models
## stop attacking — mirrors effective_attacks in the real path). Limited-weapon
## usage tracking is NOT modelled yet (v0; noted for the parity wave).
## NML-1132: `state` is the SNAPSHOT the caller is resolving in, and it is what lets the
## fold reach a joined hero's imagined row (`su["attached"]` carries keys, not units). Absent
## — the menu-side probes in `AiPlanner`, `melee_threat` — the host's own profile comes back,
## which is what this function always returned; the Rust twin folds at exactly the same two
## sites (`sim::member_profiles_of`, called from `resolve`'s shoot and charge branches only),
## so the two imaginations still answer the same number everywhere.
static func _profiles_of(su: Dictionary, melee: bool, d := 0.0, state := {}) -> Array:
	var u: GameUnit = su["unit"]
	var weapons: Array = []
	if u.source_type == "opr" and u.source_data is OPRApiClient.OPRUnit:
		weapons = (u.source_data as OPRApiClient.OPRUnit).weapons
	var profiles: Array = AiShooting.melee_profiles(weapons) if melee \
		else AiShooting.profiles_in_range(weapons, d)
	# W-P1 parity: UNIT-level striker rules reach the dice in the game
	# (main.gd:6396/6852/6880 weapon-OR-unit fallback) but the profile flags
	# only ever read the weapon. Same DOOR as the game: prefix scan of the
	# unit's special_rules (the registry gate would demand faction data the
	# game's own fallback never asks for).
	var u_bane := false
	var u_bypass := false   # A1: the Regeneration-bypass half, its own flag (unit.rs `u_bypass`)
	var u_rending := false
	var u_unstop := false
	var exact_labels: bool = AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_94_PARITY_BATCH
	for r in u.get_special_rules():
		var rs := str(r).strip_edges()
		if exact_labels and GameUnit.is_unlisted_striker_label(rs):
			continue   # the core twin: unit.rs stamp_unit_strikers (a Mark / Buff / Aura label is no bearer)
		if rs.begins_with("Bane") or rs.begins_with("Lacerate"):
			u_bane = true
			# A1 (EPOCH_72_PLAYTEST_RULES, the table's #1911): a unit-level Lacerate re-rolls the sixes only.
			u_bypass = u_bypass or not (rs.begins_with("Lacerate") \
				and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_72_PLAYTEST_RULES)
		elif rs.begins_with("Rending"):
			u_rending = true
		elif rs.begins_with("Unstoppable"):
			if not rs.contains(" in ") and not rs.contains(" when "):
				u_unstop = true
			elif melee and rs == "Unstoppable in Melee" \
					and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_35_UNSTOPPABLE_MELEE:
				# Sweep C 2026-09-14, row `Unstoppable in Melee` — the clamp
				# half. The profile set above is already the MELEE imagination
				# (`melee` built it), so the clamp rides the same flag the
				# melee EV fold reads; the shooting imagination stays silent.
				u_unstop = true
	var out: Array = []
	# NML-1103: the conditional-AP family (Shatter / Tear / Disintegrate / Crack / Melee Slayer /
	# Piercing Assault / Piercing Hunter) is AP that exists only against a target property. The
	# table RESOLVES it (main.gd:6319-6326 via `_solo_conditional_ap_parts`) but the imagination
	# never stamped it, so the planner valued those weapons at their printed AP and mis-targeted.
	# `profile_ev` already reads both keys the stamp writes — `cond_ap` (ai_ev.gd:415) and the
	# on-6 `on6_ap` (:387). Stamped AFTER Sergeant, the order main.gd:2947/4336 uses.
	for p in AiEv.stamp_conditional_ap(AiEv.stamp_sergeant(profiles, u), u):
		var q := (p as Dictionary).duplicate()
		q["attacks"] = SoloController.effective_attacks(int(q.get("attacks", 0)),
			int(su["alive"]), u.models.size())
		if u_bane:
			if u_bypass:
				q["bypass_regen"] = true
			elif not bool(q.get("bane", false)):
				q["bypass_regen"] = false   # A1: the unit's Lacerate brings the re-roll, not the bypass
			q["bane"] = true
		if u_rending:
			q["rending"] = true
		if u_unstop:
			q["unstoppable"] = true
		out.append(q)
	_fold_hero_profiles(state, su, melee, d, out)
	return out


## NML-1132 — the fold itself: every ALIVE attached hero's OWN profile set appended to its
## host's, in capture order. The live table has always fought that way — `main._run_ai_shooting`
## (:2910-2941) builds "a shot per ranged weapon of the unit + attached heroes", each member with
## its own weapons and its own survivor scaling, and `_solo_attack_groups` (main.gd:4284-4290)
## builds a melee strike phase the same way — but the IMAGINATION read the host's OPR weapons
## alone (:944 above). Both imaginations did, so they agreed with each other and no parity gate
## could see it: a rifle squad carrying a fusion-pistol hero was valued, targeted and charged as
## if the pistol did not exist. `hero_ev_gate.py` is the gate that can, on the recorded table.
##
## SEAM-GATED on `hero_fold_enabled()` alone, exactly like `_engage_gap_in`: without the fold
## neither the pool nor the move nor the activation folds, so folding the WEAPONS would price a
## unit the rest of resolve() does not believe in. Fold off = the host's array, untouched.
##
## THE APPROXIMATION, named and not hidden: `AiEv.shoot_ev`/`melee_ev` price a volley with ONE
## attacker context, so a hero's weapons roll at the HOST's Quality here. The real resolution
## paths already carry the per-member context (main.gd:2941, the twin's `melee_parts`); only the
## expected-value layer does not.
static func _fold_hero_profiles(state: Dictionary, su: Dictionary, melee: bool, d: float,
		out: Array) -> void:
	if not hero_fold_enabled() or engage_fold_vintage == 1 or not state.has("units"):
		return
	for hk in su.get("attached", []):
		if not (state["units"] as Dictionary).has(hk):
			continue
		var hu: Dictionary = state["units"][hk]
		if int(hu.get("alive", 0)) <= 0:
			continue   # main.gd:2915 — a member with no living model brings no shot
		out.append_array(_profiles_of(hu, melee, d))


## NML-1132 — `dist_in` over the TABLE's two model sets: host plus every attached hero the
## snapshot still carries, on BOTH sides. The table measures a shot's reach from the FIRING
## MEMBER's models (`main._solo_sighted_count` :4103, `SoloController.sighted_models` :7764) to
## the target unit AND its attached heroes (:4086-4092), so the host-to-host distance the
## imagination used is neither end of that. `dist_in` is itself a minimum over model pairs, so
## the minimum over the (host + heroes) x (host + heroes) cross product IS the number the table
## would measure; a dead hero has an empty position array and contributes INF, exactly as an
## empty side does there. Fold off = the single `dist_in` call, byte for byte.
static func _fold_dist_in(state: Dictionary, su: Dictionary, su_positions: Array,
		tu: Dictionary) -> float:
	if not hero_fold_enabled():
		return dist_in(su_positions, tu["positions"])
	var a_side: Array = [su_positions]
	_append_attached_positions(state, su, a_side)
	var b_side: Array = [tu["positions"]]
	_append_attached_positions(state, tu, b_side)
	var best := INF
	for a in a_side:
		for b in b_side:
			best = minf(best, dist_in(a, b))
	return best


## The position arrays of a snapshot unit's attached heroes, appended to `out` — the same
## `state["units"].has(hk)` guard `_append_attached_models` uses, so a hero the snapshot does
## not carry is skipped rather than faked.
static func _append_attached_positions(state: Dictionary, u: Dictionary, out: Array) -> void:
	if not state.has("units"):
		return
	for hk in u.get("attached", []):
		if (state["units"] as Dictionary).has(hk):
			out.append((state["units"][hk] as Dictionary)["positions"])


## Expected melee damage `tu` would take from `su` charging RIGHT NOW —
## survivor-scaled profiles, fatigue/cover contexts. The feature wave's
## magnitude signal: a grot mob and an ogre block threaten very differently,
## which the binary charge-exposure count cannot see.
static func melee_threat(su: Dictionary, tu: Dictionary) -> float:
	var gap := maxf(edge_gap_in(su["positions"], su.get("radii", []), tu["positions"], tu.get("radii", [])), 0.0)
	return AiEv.melee_ev(_profiles_of(su, true), _ctx_of(su, true), _ctx_of(tu), true, gap)


## Spell EV (parity wave; ladder-v3 evidence: the caster faction scored
## 19-27%): the best affordable DAMAGE spell of `su` against `tu` at
## distance d — cast-success chance x damage EV. v0 scope, documented:
## damage spells only (buffs/debuffs later), unit-level tokens (attached-
## hero tokens not yet visible to the snapshot), no boost/interference.
## Returns {"ev": float, "cost": int}; zeros when nothing castable.
static func spell_ev_of(su: Dictionary, tu: Dictionary, d: float) -> Dictionary:
	var tokens := int(su.get("casts", 0))
	if tokens <= 0:
		return {"ev": 0.0, "cost": 0}
	var u: GameUnit = su["unit"]
	if u == null or not u.has_method("is_caster") or not u.is_caster():
		return {"ev": 0.0, "cost": 0}
	return _spell_ev_from(SpellsRegistry.spells_for_unit(u), tokens, _ctx_of(tu), d)


## Pure core (unit-independent, testable): best damage-spell EV from a spell
## list given tokens, defender context and distance in inches.
static func _spell_ev_from(spells: Array, tokens: int, def_ctx: Dictionary, d: float) -> Dictionary:
	var best_ev := 0.0
	var best_cost := 0
	for e in spells:
		var entry := e as Dictionary
		if str(entry.get("status", "unmodeled")) == "unmodeled":
			continue
		var eff: Dictionary = entry.get("effect", {})
		if str(eff.get("kind", "")) != "damage":
			continue
		var threshold := int(entry.get("threshold", 1))
		if threshold > tokens or d > float(entry.get("range_in", 0)) + 0.001:
			continue
		var ev := AiSpell.cast_success_chance(0, 0) * _spell_damage_ev_of(entry, def_ctx)
		if ev > best_ev:
			best_ev = ev
			best_cost = threshold
	return {"ev": best_ev, "cost": best_cost}


## Expected wounds ONE spell entry's damage effect puts on a defender context —
## hits x target count through AiSpell's facet math, no cast chance folded in.
## The single home of that arithmetic: the EV pricing (_spell_ev_from) and the
## cast sub-phase both call it, so the two can never drift apart.
static func _spell_damage_ev_of(entry: Dictionary, def_ctx: Dictionary) -> float:
	var eff: Dictionary = entry.get("effect", {})
	if str(eff.get("kind", "")) != "damage":
		return 0.0
	var hits := int(eff.get("hits", 0)) \
		* maxi(int((entry.get("target", {}) as Dictionary).get("count", 1)), 1)
	return AiSpell.spell_damage_ev(hits, def_ctx, AiSpell.spell_facets(eff.get("weapon_rules", []), AiActRecorder.rules_epoch))


# ===== NML-1069 — the cast sub-phase =========================================

## ONE cast attempt for `actor_key`, resolved on `next` after the move and
## BEFORE any attack (GF v3.5.1 Caster(X): "at any point before attacking,
## spend as many tokens as the spell's value to try casting one or more spells
## ... roll one die, on 4+ resolve the effect on a target in line of sight").
## Mirrors the engine's official Solo & Co-Op procedure through the SAME helper
## (solo_controller.gd:3664-3666 -> AiSpell.official_pick_order): D3 + X indexes
## the faction's BOOK-ORDERED list (start = (D3 + X - 1) % size), then the cycle
## walks on to the first VALID spell; the tokens are spent ON THE ATTEMPT, the
## 4+ die decides the effect. The engine's DIFFICULTY LADDER on top of that cycle
## (Veteran skips 0-EV spells, Kriegsherr/Albtraum replace the die with the
## EV-best spell) is NOT modelled here — the sim plays the base procedure, the
## same one the default/Rekrut difficulty plays.
##
## `rng` null = the EXPECTATION path (planner rollouts through resolve());
## non-null = the stochastic path (resolve_stochastic, core self-play).
##
## APPROXIMATIONS — all deliberate, all v0, all named here:
##   * D3 EXPECTATION. With no rng every D3 face is played at weight 1/3 and
##     its effect applied scaled by that weight (x the 4+ chance). The three
##     faces may pick three DIFFERENT spells; then all three land, each at a
##     third of its strength. With an rng exactly the rolled face is played.
##   * INTEGER TOKEN LEDGER. The trainer counts token DELTAS, so a fractional
##     spend is not representable. The attempt therefore costs the threshold of
##     the D3=1 face (the first of three equally likely faces), and the stamped
##     event names that same spell. With an rng the rolled face pays, exactly.
##   * BOOST / INTERFERENCE IN. The token economy prices the attempt exactly
##     like the table (solo_controller.gd:4336-4390) and the core (sim.rs
##     plan_caster_boost / interference_pool): the caster's own leftover
##     tokens are the FIRST boost source, friendly casters within 18" in LoS
##     lend next (nearest-first draw), and the opposing casters' pool
##     counters at the cast's own EV (plan_interference — an unpriced cast
##     draws no counter). Planned ONCE at the first face that produces a
##     pick, the face that names the attempt; the spend rides the payment
##     block below in the table's order (threshold -> own -> helpers ->
##     enemies, all before the roll). The sim has no modifier-EV chain, so a
##     buff/debuff prices at 0.0 EV — boost_value_of's unpriced stand-in buys
##     exactly the one coin-flip token, the table's own unpriced-cast clause.
##     The Spell Accumulator battery is not modeled in the imagination
##     (casters only).
##   * EFFECT COVERAGE. Damage lands as expected wounds; buff/debuff land as
##     the six modifier fields the snapshot's "mods" dict carries (hit, def,
##     morale, range_in, advance, rush — the mapping of main.gd:3652
##     _solo_record_spell_mod -> SoloController.active_mod_net_of). A spell's
##     casting_mod and grants_rule have NO snapshot slot: those spells are cast
##     and paid for, but nothing in the sim feels them yet.
##   * TARGETS. Damage/debuff pick the living enemy in range with line of sight
##     whose damage EV is highest (nearest on a tie); a buff always lands on the
##     CASTER ITSELF — the friendly-unit choice the procedure leaves open, and
##     multi-target spells (target.count > 1) still resolve on one unit.
##   * The attempt is not gated on the ACTION KIND — the engine plans a cast for
##     every activation it runs, Advance/Rush/Charge alike. Shaken IS gated (see
##     the p.10 check below); that is the one activation the engine skips.
## Returns the cast event {spell, kind, cost, target, p_success, boost,
## interference}, or {} on a HOLD (Shaken, no tokens, no caster, no book, no
## valid spell) — a hold spends nothing.
static func _cast_phase(next: Dictionary, actor_key: String,
		rng: RandomNumberGenerator) -> Dictionary:
	var units: Dictionary = next["units"]
	if not units.has(actor_key):
		return {}
	var su: Dictionary = units[actor_key]
	# GF v3.5.1 p.10: a Shaken unit spends its activation IDLE and never casts. Same gate the
	# engine puts at the activation entry (solo_controller.gd:505, which builds the idle report
	# without ever reaching _plan_casts; the aircraft variant returns at :2311 for the same reason).
	if bool(su.get("shaken", false)):
		return {}
	var tokens := int(su.get("casts", 0))
	if tokens <= 0 or int(su.get("alive", 0)) <= 0:
		return {}
	var u: GameUnit = su["unit"]
	if u == null or not u.has_method("is_caster") or not u.is_caster():
		return {}
	var spells := SpellsRegistry.spells_for_unit(u)
	if spells.is_empty():
		return {}
	# Spell Conduit (design #824 §4 PR 1): the engine's origin walk
	# (solo_controller.gd:4405-4414) — [caster] + eligible conduits — built ONCE
	# per cast phase; range and LOS below are evaluated at the CHOSEN origin,
	# the same walk spell_candidates runs on the real engine side.
	var origins := _cast_origins(next, su)
	var faces: Array = [1, 2, 3] if rng == null else [rng.randi_range(1, 3)]
	var weight := 1.0 / float(faces.size())
	var event := {}
	var plan := {}
	for d3 in faces:
		var pick := _pick_cast(next, su, actor_key, spells, tokens, int(d3), u.get_caster_value(), origins)
		if pick.is_empty():
			continue
		var entry: Dictionary = pick["entry"]
		var origin: Dictionary = pick["origin"]
		# The +1 rides the origin: the rule's casting_mod folds into the cast
		# chance only when the cast is made THROUGH the conduit (design #824 §3).
		var conduit_mod := int(origin.get("mod", 0))
		# The boost/interference plan lands at the FIRST pick (the face that
		# names the attempt and pays for it, like the threshold); the purse
		# was read once before the loop, so later faces shop with — and roll
		# with — the attempt's one token decision.
		if plan.is_empty():
			plan = _plan_cast_tokens(next, su, pick, tokens)
		var boost := int(plan["boost"])
		var interference := int(plan["interference"])
		var p_success := AiSpell.cast_success_chance(boost, interference) if conduit_mod == 0 else \
			AiSpell.cast_success_chance(boost, interference, AiSpell.CAST_BASE_TARGET - conduit_mod)
		_apply_cast_effect(next, str(pick["target"]), entry, weight * p_success, rng)
		if event.is_empty():   # the FIRST face pays and names the attempt (see above)
			event = {"spell": str(entry.get("name", "?")),
				"kind": str((entry.get("effect", {}) as Dictionary).get("kind", "")),
				"cost": int(entry.get("threshold", 0)), "target": str(pick["target"]),
				"p_success": p_success, "boost": boost, "interference": interference}
			# The recorder: the chosen origin rides the cast act (PR 2 replays it).
			# Absent key = the caster's own position (every legacy byte unchanged).
			if not bool(origin.get("is_caster", true)):
				event["origin"] = {"unit": str(((origin["su"] as Dictionary)["unit"] as GameUnit).unit_id),
					"position": _centre_of(origin["su"])}
	if event.is_empty():
		return {}
	# SPEND (v3.5.1: the attempt's cost is paid before the roll — one try per
	# spell), the table's order (solo_controller.gd:4387-4395): the caster's
	# threshold + own boost draw, then the helpers' and the enemies' draws,
	# each source paying exactly what the plan drew from it.
	su["casts"] = maxi(tokens - int(event["cost"]) - int(plan.get("own_draw", 0)), 0)
	for src in (plan.get("helpers", []) as Array) + (plan.get("enemies", []) as Array):
		var src_su: Dictionary = (src as Dictionary)["su"]
		src_su["casts"] = maxi(int(src_su.get("casts", 0)) - int((src as Dictionary)["tokens"]), 0)
	return event


## The token-economy plan for ONE picked cast (the table's planning block,
## solo_controller.gd:4332-4386): the boost the caster side buys, split into
## the caster's own draw and the helpers' nearest-first draw, plus the
## interference the OPPOSING casters' pool buys against the committed boost.
## Both economies price the attempt at the cast's own EV — the damage EV the
## sim can compute, 0.0 for everything else (no modifier-EV chain here, so
## boost_value_of's unpriced stand-in prices a buff/debuff: the one coin-flip
## token and no more; and plan_interference draws NO counter on an unpriced
## cast, ai_spell.gd:518-527).
static func _plan_cast_tokens(state: Dictionary, su: Dictionary, pick: Dictionary,
		tokens: int) -> Dictionary:
	var entry: Dictionary = pick["entry"]
	var kind := str((entry.get("effect", {}) as Dictionary).get("kind", ""))
	var ev := _spell_damage_ev_of(entry, _ctx_of(state["units"][str(pick["target"])])) \
		if kind == "damage" else 0.0
	# Own leftover FIRST (Caster(X) v3.5.1: "may spend any number of spell
	# tokens" — solo_controller.gd:4336-4342), then the 18" LoS helpers.
	var own_left := maxi(tokens - int(entry.get("threshold", 0)), 0)
	var helpers := _cast_token_pool(state, su, true)
	var helper_pool := 0
	for h in helpers:
		helper_pool += int((h as Dictionary)["tokens"])
	var conduit_mod := int((pick.get("origin", {}) as Dictionary).get("mod", 0))
	var cast_target := SoloController.planned_cast_target(su["unit"] as GameUnit, conduit_mod)
	var boost := AiSpell.plan_boost(AiSpell.boost_value_of(ev), own_left + helper_pool, 0, cast_target)
	var own_draw := mini(boost, own_left)
	# The interference pool reads ONCE with the boost purse (the both-AI
	# auto-plan, solo_controller.gd:4378-4386).
	var enemies := _cast_token_pool(state, su, false)
	var enemy_pool := 0
	for e in enemies:
		enemy_pool += int((e as Dictionary)["tokens"])
	var interference := AiSpell.plan_interference(ev, enemy_pool, boost, cast_target)
	return {"boost": boost, "own_draw": own_draw,
		"helpers": _draw_cast_tokens(helpers, boost - own_draw),
		"enemies": _draw_cast_tokens(enemies, interference),
		"interference": interference}


## The boost/interference aura pool of ONE side: casters holding tokens within
## the Caster rule's 18" in line of sight of the caster's unit, nearest-first
## — the table's _aura_casters walk (solo_controller.gd:4685-4729), mirrored
## for the opposing side as the interference pool (sim.rs interference_pool).
## The imagination keeps it to real casters (no Spell Accumulator battery) and
## skips no Shaken gate — a Shaken real caster still lends its own tokens, the
## table's own reading (NML-936 blocks only the BATTERY's lending).
static func _cast_token_pool(state: Dictionary, su: Dictionary, same_side: bool) -> Array:
	var own := int(su.get("player", 0))
	var out: Array = []
	for k in state["units"]:
		var cu: Dictionary = state["units"][k]
		if cu == su or int(cu.get("alive", 0)) <= 0 or int(cu.get("casts", 0)) <= 0:
			continue
		if (int(cu.get("player", 0)) == own) != same_side:
			continue
		var gu: GameUnit = cu.get("unit")
		if gu == null or not gu.is_caster():
			continue
		var d := dist_in(su["positions"], cu["positions"])
		if d > AiSpell.AURA_RANGE_IN + CONTROL_EPS:
			continue
		if not sees(su, str(k)) or not _los_clear(state, su, cu):
			continue
		out.append({"su": cu, "tokens": int(cu.get("casts", 0)), "d": d})
	out.sort_custom(func(a, b) -> bool:
		return float((a as Dictionary)["d"]) < float((b as Dictionary)["d"]))
	return out


## Distribute a total token draw across a pool nearest-first — the sim twin of
## the table's _draw_aura_tokens (solo_controller.gd:4774-4785). Returns
## [{su, tokens}] for the units that actually pay.
static func _draw_cast_tokens(pool: Array, total: int) -> Array:
	var out: Array = []
	var left := total
	for h in pool:
		if left <= 0:
			break
		var take: int = mini(int((h as Dictionary)["tokens"]), left)
		if take > 0:
			out.append({"su": (h as Dictionary)["su"], "tokens": take})
			left -= take
	return out


## The official cycle for ONE D3 face: walk official_pick_order and return the
## first VALID spell as {entry, target}, or {} when the caster must hold.
## Valid = status not "unmodeled", threshold affordable, and a legal target —
## a buff takes the caster itself, damage/debuff need a living enemy in range
## with line of sight (the same sees()/_los_clear seam the shoot branch uses).
static func _pick_cast(state: Dictionary, su: Dictionary, actor_key: String, spells: Array,
		tokens: int, d3: int, caster_x: int, origins: Array) -> Dictionary:
	for idx in AiSpell.official_pick_order(spells.size(), d3, caster_x):
		var entry := spells[int(idx)] as Dictionary
		if str(entry.get("status", "unmodeled")) == "unmodeled":
			continue
		if int(entry.get("threshold", 0)) > tokens:
			continue
		var kind := str((entry.get("effect", {}) as Dictionary).get("kind", ""))
		if kind == "buff":
			return {"entry": entry, "target": actor_key, "origin": origins[0]}
		if kind != "damage" and kind != "debuff":
			continue   # an effect kind the sim has no arithmetic for is not castable here
		var found := _best_spell_target(state, su, entry, origins)
		if str(found["target"]) != "":
			return {"entry": entry, "target": str(found["target"]), "origin": found["origin"]}
	return {}


## The enemy unit a damage/debuff spell should land on: living, on the other
## side, within range_in of the caster with line of sight, best damage EV first
## and nearest on a tie (a debuff prices at 0, so it simply takes the nearest).
static func _best_spell_target(state: Dictionary, su: Dictionary, entry: Dictionary,
		origins: Array) -> Dictionary:
	var range_in := float(entry.get("range_in", 0))
	var player := int(su.get("player", 0))
	# Rules 3.6 (D-SPELL-LOS): from EPOCH_73_V36 sight binds only when the entry
	# says so; below the epoch every spell still needs it.
	var sight_required: bool = bool(entry.get("needs_los", false)) \
			or AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36
	var best_key := ""
	var best_ev := -1.0
	var best_d := INF
	var best_origin: Dictionary = origins[0]
	for k in state["units"]:
		var tu: Dictionary = state["units"][k]
		if int(tu.get("player", 0)) == player or int(tu.get("alive", 0)) <= 0:
			continue
		# The official walk (spell_candidates, solo_controller.gd:4424-4432): a
		# target is legal when the FIRST origin in walk order reaches it — and
		# that first reachable origin is the cast's origin for this target.
		for o in origins:
			var osu: Dictionary = (o as Dictionary)["su"]
			if sight_required and (not sees(osu, str(k)) or not _los_clear(state, osu, tu)):
				continue
			var d := dist_in(osu["positions"], tu["positions"])
			if d > range_in + CONTROL_EPS:
				continue
			var ev := _spell_damage_ev_of(entry, _ctx_of(tu))
			if ev > best_ev + CONTROL_EPS or (absf(ev - best_ev) <= CONTROL_EPS and d < best_d):
				best_ev = ev
				best_d = d
				best_key = str(k)
				best_origin = o as Dictionary
			break
	return {"target": best_key, "origin": best_origin}


## The Spell Conduit origin walk (design #824 §4 PR 1) — the same walk the
## engine's spell_candidates runs (solo_controller.gd:4405-4414): [caster] plus
## every friendly conduit bearer within the rule's OWN range_in of the caster,
## gated on the rule's requires_not_shaken param (the gate binds the CONDUIT).
## Distances on the sim's positions (dist_in, the sim's own range seam); the
## name is read BY NAME through the registry (#782). With no conduit in range
## the set is [caster] and every downstream path is byte-identical. Entries are
## {su, mod, is_caster}: `mod` is the rule's casting_mod, folded into the cast
## chance only when this origin is the chosen one.
static func _cast_origins(state: Dictionary, su: Dictionary) -> Array:
	var origins: Array = [{"su": su, "mod": 0, "is_caster": true}]
	var player := int(su.get("player", 0))
	for k in state["units"]:
		var cu: Dictionary = state["units"][k]
		if cu == su or int(cu.get("player", 0)) != player or int(cu.get("alive", 0)) <= 0:
			continue
		var entries := RulesRegistry.unit_rules_of_primitive(cu.get("unit") as GameUnit,
			"Spell Conduit")
		if entries.is_empty():
			continue
		var sp: Dictionary = (entries[0] as Dictionary).get("params", {})
		if bool(sp.get("requires_not_shaken", true)) and bool(cu.get("shaken", false)):
			continue
		if dist_in(su["positions"], cu["positions"]) \
				> float(sp.get("range_in", 12.0)) + CONTROL_EPS:
			continue
		origins.append({"su": cu, "mod": int(sp.get("casting_mod", 1)), "is_caster": false})
	return origins


## Land one spell's effect. `scale` is the D3 weight x the 4+ cast chance:
## damage is applied as that scaled expectation either way (mean-preserving,
## exactly what _apply_expected_wounds is for), while a modifier is a discrete
## stamp — the rng path ROLLS it (`scale` is the probability it lands whole),
## the expectation path adds it scaled. A modifier-less buff/debuff (the
## grants_rule-only "castable" spells) is cast but leaves no snapshot trace.
static func _apply_cast_effect(state: Dictionary, target_key: String, entry: Dictionary,
		scale: float, rng: RandomNumberGenerator) -> void:
	var tu: Dictionary = (state["units"] as Dictionary).get(target_key, {})
	if tu.is_empty():
		return
	var eff: Dictionary = entry.get("effect", {})
	if str(eff.get("kind", "")) == "damage":
		_apply_expected_wounds(tu, scale * _spell_damage_ev_of(entry, _ctx_of(tu)))
		return
	var modifier: Dictionary = eff.get("modifier", {})
	if modifier.is_empty():
		return
	var landed := scale
	if rng != null:
		landed = 1.0 if rng.randf() < scale else 0.0
	if landed <= 0.0:
		return
	var mods: Dictionary = tu.get("mods", {})
	if mods.is_empty():
		mods = {"hit": 0, "def": 0, "morale": 0, "range_in": 0.0, "advance": 0.0, "rush": 0.0}
		tu["mods"] = mods
	# Mirrors main.gd:3652 _solo_record_spell_mod as active_mod_net_of reads it back:
	# a "beneficiary: attackers" record is the ATTACKER's hit/def modifier against this
	# unit (role "vs_target"), never part of the bearer's own net — the other four
	# fields carry no beneficiary split there and none here.
	if str(eff.get("beneficiary", "")) != "attackers":
		mods["hit"] = float(mods.get("hit", 0)) + landed * float(modifier.get("hit_mod", 0))
		mods["def"] = float(mods.get("def", 0)) + landed * float(modifier.get("def_mod", 0))
	mods["morale"] = float(mods.get("morale", 0)) + landed * float(modifier.get("morale_mod", 0))
	mods["range_in"] = float(mods.get("range_in", 0.0)) + landed * float(modifier.get("range_in", 0))
	mods["advance"] = float(mods.get("advance", 0.0)) + landed * float(modifier.get("advance_in", 0))
	mods["rush"] = float(mods.get("rush", 0.0)) + landed * float(modifier.get("rush_in", 0))


## Spell modifiers are ROUND-SCOPED ("until the end of the round" — the arena
## clears them with the tokens in main.gd). Puts every unit back on its
## CAPTURE-TIME reading, so a new round never inherits the last one's buffs.
## Called by the trainer's round loop (tools/core_selfplay.gd:_play_one) where
## `activated`/`fatigued` are cleared.
static func reset_round_mods(state: Dictionary) -> void:
	for k in state["units"]:
		var su: Dictionary = state["units"][k]
		su["mods"] = (su.get("mods_base", {}) as Dictionary).duplicate()


## Expected wounds the enemy's shooting REPLY takes off `player`'s units:
## every living enemy activates once and shoots its best-EV visible target.
## Returns my_unit_key -> expected incoming wounds. V0 simplifications,
## documented: shooting only (no charge reply), capture-time sight lines,
## already-activated enemies still count (they reply next round).
## aifix D2 knob (default OFF, twin of Seams::reply_v2): the reply threat also prices a CHARGE
## (melee_threat, inside 12\") and skips Shaken enemies (they only hold).
static var reply_v2 := false
## aifix E5 knob (default OFF, twin of Seams::reply_skip_activated): MID-round an enemy that already
## activated cannot fire again (at a round end everyone is activated and the next round's volley counts).
static var reply_skip_activated := false
## aifix D2c knob (default OFF, twin of Seams::reply_hold_gate): Immobile/Artillery enemies neither
## advance-shoot nor charge in the v2 reply (they may only Hold, p.13).
static var reply_hold_gate := false
const REPLY_CHARGE_IN := 12.0
const REPLY_ADVANCE_IN := 6.0


## E[max(0, w - X)], X ~ Poisson(lambda): the survival tail (twin of sim.rs `expected_remaining`).
static func _expected_remaining(w: float, lambda: float) -> float:
	var p := exp(-lambda)
	var total := 0.0
	for k in range(int(floor(w))):
		total += p * (w - k)
		p *= lambda / (k + 1.0)
	return total


static func reply_threat(state: Dictionary, player: int) -> Dictionary:
	var incoming := {}
	var mid_round := false
	if reply_skip_activated:
		for k in state["units"]:
			var u: Dictionary = state["units"][k]
			if int(u["alive"]) > 0 and not bool(u.get("activated", false)):
				mid_round = true
				break
	for ek in state["units"]:
		var eu: Dictionary = state["units"][ek]
		if int(eu["player"]) == player or int(eu["alive"]) <= 0 \
				or (reply_v2 and bool(eu.get("shaken", false))) \
				or (mid_round and bool(eu.get("activated", false))):
			continue
		var movable := true
		if eu.get("unit") != null:
			# Rules 3.6 (SHO-16): a Cumbersome enemy may neither charge nor advance-and-shoot,
			# so it is not `movable` for those two legs; its standing volley above stays.
			movable = not SoloController.cumbersome_active(eu["unit"] as GameUnit)
			if reply_hold_gate:
				movable = movable and not SoloController.forces_hold((eu["unit"] as GameUnit).get_special_rules())
		var best_key := ""
		var best_ev := 0.0
		for mk in state["units"]:
			var mu: Dictionary = state["units"][mk]
			if int(mu["player"]) != player or int(mu["alive"]) <= 0:
				continue
			var d := dist_in(eu["positions"], mu["positions"])
			var ev := 0.0
			if sees(eu, str(mk)) and _los_clear(state, eu, mu):
				ev = AiEv.shoot_ev(_profiles_of(eu, false, d), _ctx_of(eu), _ctx_of(mu), d) \
					+ float(spell_ev_of(eu, mu, d)["ev"])   # magic is part of the reply
			if reply_v2 and movable and d <= REPLY_CHARGE_IN:
				ev = maxf(ev, melee_threat(eu, mu))
			if reply_v2 and movable and d > REPLY_ADVANCE_IN and sees(eu, str(mk)) and _los_clear(state, eu, mu):
				var d2 := d - REPLY_ADVANCE_IN
				ev = maxf(ev, AiEv.shoot_ev(_profiles_of(eu, false, d2), _ctx_of(eu), _ctx_of(mu), d2) \
					+ float(spell_ev_of(eu, mu, d2)["ev"]))
			if ev > best_ev:
				best_ev = ev
				best_key = str(mk)
		if best_key != "":
			incoming[best_key] = float(incoming.get(best_key, 0.0)) + best_ev
	if reply_v2:
		# hand `presence` the Poisson tail: max(0, W - incoming) is then the expected wounds left
		for k in incoming.keys():
			var w := 0.0
			for x in (state["units"][k] as Dictionary)["wounds"]:
				w += float(x)
			incoming[k] = w - _expected_remaining(w, float(incoming[k]))
	return incoming


## Expected unsaved wounds land on the snapshot, filled model by model in array
## order (v0 — casualty_order parity is a later step). Fractional carry (parity
## wave step 4): the sub-wound remainder stays on the TARGET and joins the next
## volley instead of being floored away per hit — a rollout's aggregate damage
## now matches the sum of expectations, not the sum of floors (the sim killed
## systematically less than reality; calib meter step 3 ranked this suspect #1).
static func _apply_expected_wounds(tu: Dictionary, ev: float) -> void:
	var pool := float(tu.get("wound_frac", 0.0)) + ev
	var left := int(floor(pool))
	if stochastic_rng != null:
		if stochastic_rng.randf() < pool - left:
			left += 1
		tu["wound_frac"] = 0.0
	else:
		tu["wound_frac"] = pool - left
	var wounds: Array = tu["wounds"]
	var positions: Array = tu["positions"]
	while left > 0 and not wounds.is_empty():
		var take: int = mini(left, int(wounds[0]))
		wounds[0] = int(wounds[0]) - take
		left -= take
		if int(wounds[0]) <= 0:
			wounds.remove_at(0)
			positions.remove_at(0)
			var rr: Array = tu.get("radii", [])
			if not rr.is_empty():
				rr.remove_at(0)   # stays aligned with positions or the base-edge measure lies
	tu["alive"] = positions.size()


## Wounds left across the snapshot's alive models (the p.10 tough-wounds scale).
static func _wounds_left(su: Dictionary) -> int:
	var total := 0
	for w in su["wounds"]:
		total += int(w)
	return total


## At-or-below-half ON THE SNAPSHOT (GF v3.5.1 p.10): single-model units measure
## tough WOUNDS against the model's max, multi-model units measure alive models
## against starting size. Joined-hero chains are separate snapshot units (v0 gap).
static func _below_half(su: Dictionary) -> bool:
	var u: GameUnit = su["unit"]
	if u.models.size() == 1:
		return AiCombatMath.at_or_below_half(_wounds_left(su),
			(u.models[0] as ModelInstance).wounds_max)
	return AiCombatMath.at_or_below_half(int(su["alive"]), u.models.size())


## Rules 3.6 (EPOCH_73_V36): stamp the best qualifying friendly Tough(9)+ Hero's Quality on the unit's snapshot as "aura_quality"; absent = no aura (hand-built snapshots stay byte-identical).
static func _stamp_hero_aura(units: Dictionary) -> void:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36:
		return
	for k in units:
		var su: Dictionary = units[k]
		if int(su["alive"]) <= 0 or bool(su.get("shaken", false)):
			continue
		var own := int((su["unit"] as GameUnit).get_quality())
		var best := own
		for hk in units:
			var hu: Dictionary = units[hk]
			if hk == k or int(hu["player"]) != int(su["player"]) or int(hu["alive"]) <= 0 \
					or bool(hu.get("shaken", false)) or bool(hu.get("dormant", false)) or (su["attached"] as Array).has(hk):
				continue
			var hero := hu["unit"] as GameUnit
			var q := int(hero.get_quality())
			if hero.is_hero() and AiEv.unit_rating(hero, "Tough") >= HERO_AURA_TOUGH and q < best \
					and edge_gap_in(su["positions"], su["radii"], hu["positions"], hu["radii"]) <= HERO_AURA_REACH_IN:
				best = q
		if best < own:
			su["aura_quality"] = best


## The EXPECTED morale outcome, deterministically: Shaken always fails (p.10);
## otherwise the quality target's fail chance, halved by the Fearless re-roll
## (advanced p.13), fails when it reaches 50% — Q4+ crowds break, Q3 elites and
## Fearless hold. Gap 18a: the Banner/attached-hero bonus rides in on the snapshot
## (capture stamps it) — the default 0 keeps hand-built states byte-identical. Spell
## mods are still a v0 gap, noted for the parity wave.
static func _morale_fails_expected(su: Dictionary) -> bool:
	if bool(su.get("shaken", false)):
		return true
	var u: GameUnit = su["unit"]
	var quality: int = u.get_quality()
	# Rules 3.6 (EPOCH_73_V36): capture() stamps the better Quality of a qualifying Tough(9)+ Hero
	# within 6" (base edge to base edge), the same aura the table's morale test and the core's live
	# resolver apply. Hand-built snapshots carry no stamp, so they stay byte-identical.
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		var aura := int(su.get("aura_quality", 0))
		if aura > 0 and aura < quality:
			quality = aura
	var fail_p := float(AiCombatMath.morale_target(quality,
		int(su.get("morale_bonus", 0))) - 1) / 6.0
	# Rules 3.6 (EPOCH_73_V36): most living models are enough (sim.rs `morale_fearless`).
	if (AiEv.rule_on_most_models(u, "Fearless") if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36
			else AiEv.rule_on_all_models(u, "Fearless")):
		fail_p *= 0.5
	if morale_by_probability:
		return fail_p > _morale_dither(int(su.get("_slot", 0)), _morale_round)
	return fail_p >= 0.5


## The die stand-in: golden-ratio sequence over the roster slot, shifted per round (sim.rs `morale_dither`).
static func _morale_dither(slot: int, round_no: int) -> float:
	return fposmod((slot + 1.0) * 0.6180339887498949 + round_no * 0.7548776662466927, 1.0)


## AI-06 (SHO-15b, EPOCH_73_V36): a Scourge striker's expected phantom wounds — the
## Shred-vs-plain EV gap is hits × SIX_P, each such 1 worth phantom_wounds_per_save_one.
static func _scourge_phantom_ev(profiles: Array, att: Dictionary, def_ctx: Dictionary,
		dist_in: float, charging: bool, unit: GameUnit) -> int:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36:
		return 0
	var per := int(RulesRegistry.unit_param(unit, "Scourge", "phantom_wounds_per_save_one", 2))
	var def: Dictionary = def_ctx.duplicate()
	def["regeneration"] = false
	var total := 0.0
	for p in profiles:
		if not ((p as Dictionary).get("rules", []) as Array).has("Scourge"):
			continue
		var plain: Dictionary = (p as Dictionary).duplicate()
		plain["shred"] = false
		var probe: Dictionary = (p as Dictionary).duplicate()
		probe["shred"] = true
		total += AiEv.profile_ev(probe, att, def, dist_in, charging) \
			- AiEv.profile_ev(plain, att, def, dist_in, charging)
	return int(round(total * per))


## Post-volley morale (parity wave step 2, mirrors main.gd's PDF-verified flow):
## casualties this volley AND now at/below half => test; a shooting fail is
## SHAKEN, never a Rout (Rout exists only in melee — playtest bug 9).
static func _expected_shooting_morale(tu: Dictionary, alive_before: int, wounds_before: int,
		phantom: int = 0) -> void:
	var u: GameUnit = tu["unit"]
	# AI-06 (EPOCH_73_V36): the Scourge phantom wounds tip the trigger on a scratch copy (nothing
	# is removed) with the stochastic draw suspended, so no rollout stream moves.
	if phantom > 0 and int(tu["alive"]) > 0 and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		var v: Dictionary = tu.duplicate(true)
		v["wound_frac"] = 0.0
		var saved_rng := stochastic_rng
		stochastic_rng = null
		_apply_expected_wounds(v, float(phantom))
		stochastic_rng = saved_rng
		if int(v["alive"]) <= 0 or _below_half(v):
			if _morale_fails_expected(tu):
				tu["shaken"] = true
			return
	if u.models.size() == 1:
		if int(tu["alive"]) > 0 and _wounds_left(tu) < wounds_before and _below_half(tu) \
				and _morale_fails_expected(tu):
			tu["shaken"] = true
		return
	# A2 (EPOCH_72_PLAYTEST_RULES, the table's #1912): WOUNDS that leave the unit at half or less test too.
	var wounded: bool = AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_72_PLAYTEST_RULES \
		and int(tu["alive"]) > 0 and _wounds_left(tu) < wounds_before \
		and AiCombatMath.at_or_below_half(int(tu["alive"]), u.models.size())
	if (AiCombatMath.should_test_shooting_morale(alive_before, int(tu["alive"]), u.models.size()) or wounded) \
			and _morale_fails_expected(tu):
		tu["shaken"] = true


## Melee morale (p.10 via main.gd's flow): a destroyed side loses first; otherwise the side that
## TOOK more wounds over the activation tests (tie = nobody). A fail at/below half is a ROUT — the
## loser leaves the board. Rules 3.6 (EPOCH_73_V36) reads the tally as wounds TAKEN: the enemy's
## strikes, the enemy's Fear(X) (which rides the ENEMY's tally) and the charger's own charge-move
## self-wounds. Below 73 the side that dealt FEWER wounds loses and self-wounds never count. The
## same AiCombatMath.fear_adjusted_wounds the table path uses.
static func _expected_melee_morale(su: Dictionary, su_before: int, tu: Dictionary, tu_before: int,
		self_wounds: int = 0, phantom_on_su: int = 0, phantom_on_tu: int = 0) -> void:
	var taken_by_su := su_before - _wounds_left(su) + phantom_on_su
	var taken_by_tu := tu_before - _wounds_left(tu) + phantom_on_tu
	if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
		taken_by_su += maxi(self_wounds, 0)
	var score_su := AiCombatMath.fear_adjusted_wounds(taken_by_tu,
		AiEv.unit_rating(su["unit"], "Fear"))
	var score_tu := AiCombatMath.fear_adjusted_wounds(taken_by_su,
		AiEv.unit_rating(tu["unit"], "Fear"))
	var loser: Dictionary
	if int(su["alive"]) <= 0 and int(tu["alive"]) <= 0:
		return
	elif int(su["alive"]) <= 0:
		loser = su
	elif int(tu["alive"]) <= 0:
		loser = tu
	elif score_su == score_tu:
		return
	else:
		loser = tu if score_su > score_tu else su
	if int(loser["alive"]) <= 0 or not _morale_fails_expected(loser):
		return
	if _below_half(loser):
		(loser["wounds"] as Array).clear()
		(loser["positions"] as Array).clear()
		(loser.get("radii", []) as Array).clear()
		loser["alive"] = 0
	else:
		loser["shaken"] = true


## Ruling D16: the twin of the core's `rules::carries_command` - the AoF: Skirmish book limits command groups
## (`Book::one_command_upgrade_each`) and the unit has a Banner or a Musician.
## Public for the owner's pick door (CommandPicks): the same test the capture and CR3 read.
static func carries_command(u: GameUnit) -> bool:
	return _carries_command(u)


static func _carries_command(u: GameUnit) -> bool:
	if str(u.unit_properties.get("game_system", "")) != "aofs" or u.models.is_empty():
		return false
	var rules: Array = u.get_special_rules()
	return rules.has("Banner") or rules.has("Musician")


## Ruling D16, CMD-ROUNDTRIP step CR3: at game start each AoF: Skirmish command-group unit without picks gets the core's
## default (`NmlCore.default_command_picks`, the two nearest living friendly units) in `unit_properties["command_picks"]`.
## Returns one battle-log line per such unit. The rule lives in the core only: without the extension no unit gets picks
## and its line says so. `core` is for the tests; null builds one when a unit needs it.
static func default_command_picks(army: OPRArmyManager, core: Object = null) -> Array[String]:
	var lines: Array[String] = []
	var others: Array = []
	for uid in army.game_units:
		var c: Variant = _living_centre(army.game_units[uid])
		if c != null:
			others.append([str(uid), int((army.game_units[uid] as GameUnit).unit_properties.get("player_id", 0)), true, c])
	for uid in army.game_units:
		var u := army.game_units[uid] as GameUnit
		var at: Variant = _living_centre(u)
		var chosen: Array = u.unit_properties.get("command_picks", [])   # D-PICK-2: the owner's single pick stands, CR3 adds one
		if not _carries_command(u) or at == null or chosen.size() >= 2:
			continue
		var kit := " and ".join(PackedStringArray(["Banner", "Musician"].filter(func(r: String) -> bool: return u.get_special_rules().has(r))))
		if core == null and ClassDB.class_exists("NmlCore"):
			core = ClassDB.instantiate("NmlCore")
		if core == null:
			lines.append("Command group: %s's %s reaches no other unit - the rules core is not loaded" % [u.get_name(), kit])
			continue
		var rest := others.filter(func(o: Array) -> bool: return o[0] != str(uid) and not chosen.has(o[0]))
		var picks := chosen + Array(core.default_command_picks("aofs", PackedStringArray(u.get_special_rules()),
			int(u.unit_properties.get("player_id", 0)), at, rest)).slice(0, 2 - chosen.size())
		u.unit_properties["command_picks"] = picks
		var names := PackedStringArray()
		for k in picks:
			var tag := "" if chosen.is_empty() else (" (chosen)" if chosen.has(k) else " (nearest)")
			names.append((army.game_units[k] as GameUnit).get_name() + tag)
		lines.append("Command group: %s's %s reaches %s" % [u.get_name(), kit, " and ".join(names)] if not names.is_empty()
			else "Command group: %s's %s reaches no other unit - no living friendly unit" % [u.get_name(), kit])
	return lines


## The centre (world XZ) of a unit's living models on the table, the core's `geom::centre`; null when none stands.
static func _living_centre(u: GameUnit) -> Variant:
	var sum := Vector2.ZERO
	var n := 0
	for m in u.models:
		var mi := m as ModelInstance
		if mi.is_alive and mi.node != null:
			sum += Vector2(mi.node.global_position.x, mi.node.global_position.z)
			n += 1
	return sum / n if n > 0 else null


## The core's `EPOCH_104_TWO_BEARERS` (acts.rs): from it the capture names the models that carry the Banner and the
## Musician; below it both ride the last model, as every record before it.
const TWO_BEARERS_EPOCH := 104


## KIT-BEARER-NAME: the index in `u.models` of the model carrying `rule` (Banner or Musician) - the first whose equipment
## holds it, else the last model.
static func _command_bearer(u: GameUnit, rule: String) -> int:
	for k in u.models.size():
		if ((u.models[k] as ModelInstance).properties.get("equipment", []) as Array).has(rule):
			return k
	return u.models.size() - 1


## The slot of model `k` among the unit's living models on the table (the core's slot order), -1 once it is killed.
static func _bearer_slot(u: GameUnit, k: int) -> int:
	var m := u.models[k] as ModelInstance
	if not m.is_alive or m.node == null:
		return -1
	var slot := 0
	for i in k:
		var o := u.models[i] as ModelInstance
		slot += 1 if o.is_alive and o.node != null else 0
	return slot


## Tray-exact S2 — what SoloController.casualty_order (solo_controller.gd:9151-9220) ranks ONE model by:
## its weapon entries by name (duplicates kept), its equipment count and its own Tough. The Rust core
## reads the list as the plain state's per-unit `kits` (core/nml-core/src/io.rs PlainKit).
static func _model_kit(m: ModelInstance) -> Dictionary:
	var names: Array = []
	for w in m.properties.get("weapons", []) as Array:
		names.append(str((w as Dictionary).get("name", "")))
	return {"weapons": names, "equipment": (m.properties.get("equipment", []) as Array).size(),
		"wounds_max": int(m.wounds_max)}


static func capture(army: OPRArmyManager, objectives_provider: Callable = Callable(),
		objective_owner_of: Callable = Callable(), round_no: int = 1,
		rounds_total: int = 4, cover_of: Callable = Callable(),
		los_of: Callable = Callable(), terrain_at: Callable = Callable(), viewer: int = 0) -> Dictionary:
	var units := {}
	for uid in army.game_units:
		var u: GameUnit = army.game_units[uid]
		var positions: Array = []
		var wounds: Array = []
		var radii: Array = []
		var kits: Array = []   # tray-exact S2: one _model_kit per living model, aligned with positions
		# Arrivals S1: a unit still on the tray (Ambush reserve) enters the
		# snapshot DORMANT — zero table presence (alive=0, so every existing
		# dead-unit guard already excludes it from eligibility, targeting and
		# scoring) while its strength survives in dormant_* for the arrival
		# step. A tray node's position must never leak into the board picture.
		var dormant := SoloController.unit_in_reserve(u)
		# G4R5 R8c (EPOCH_73_V36): a hero joined to a reserved host waits in the tray with it - a hero is no reserve unit
		# of its own, so without this it stood on the board as a live lone hero the table refuses to target.
		if not dormant and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
			var host_gu: Variant = u.get_attached_to()
			dormant = host_gu is GameUnit and SoloController.unit_in_reserve(host_gu as GameUnit)
		var dormant_wounds: Array = []
		for m in u.models:
			if dormant:
				if m.is_alive:
					dormant_wounds.append(m.wounds_current)
				continue
			if m.is_alive and m.node != null:
				positions.append(m.node.global_position)
				wounds.append(m.wounds_current)
				# BASE RADIUS per living model, aligned with positions: the book
				# measures a marker from the closest point of the BASE, not from
				# the model's centre (a 25mm model whose centre is at 3.4" still
				# holds the marker). Without this the sim's ring is a base
				# radius too tight and it scores a rule the game does not have.
				radii.append(SoloController.model_base_radius_m(m as ModelInstance))
				kits.append(_model_kit(m as ModelInstance))
		# NML-1073 S1: attachment as snapshot KEYS (not GameUnit refs — the plain-state
		# encoder can't carry object references) — lets _spacing_fraction exempt a
		# mover's own attached heroes the same way SoloController._spacing_zones_world
		# already does on the table.
		var attached: Array = []
		for hero in u.get_attached_heroes():
			if hero is GameUnit:
				attached.append((hero as GameUnit).unit_id)
		var attached_to_u: Variant = u.get_attached_to()
		var attached_to: String = (attached_to_u as GameUnit).unit_id if attached_to_u is GameUnit else ""
		units[uid] = {
			"unit": u,
			"radii": radii,
			"kits": kits,
			"attached": attached,
			"attached_to": attached_to,
			# Neither can seize or contest: an Aircraft ever, a unit that
			# arrived from Ambush in the CURRENT round (GF/AoF v3.5.1 p.13).
			# The arrival ROUND is captured, not a precomputed boolean, because
			# a playout advances rounds and the lock has to expire with them.
			"aircraft": SoloController.is_aircraft(u),
			"ambush_arrived_round": int(u.unit_properties.get("ambush_arrived_round", -1)),
			"player": int(u.unit_properties.get("player_id", 0)),
			"positions": positions,
			"alive": positions.size(),
			"wounds": wounds,
			"in_cover": bool(cover_of.call(u)) if cover_of.is_valid() else false,
			# Gap 18a: Banner/attached-hero morale bonus, stamped ONCE — the rollout
			# must never walk the rules registry per activation.
			"morale_bonus": SoloController.morale_bonus_of(u),
			# A1b-1: the NET active spell/token hit/def/morale/range/speed deltas, stamped once —
			# the planner substrate carries the numbers the dice path already applies (not wired
			# to a consumer yet; that reads the "mods" dict in a later diff).
			"mods": SoloController.active_mod_net_of(u),
			# NML-1069: the same reading kept UNTOUCHED as the round-scope floor —
			# reset_round_mods restores "mods" to it when a new round starts.
			"mods_base": SoloController.active_mod_net_of(u),
			"shaken": u.is_shaken,
			"fatigued": u.is_fatigued,
			"activated": u.is_activated,
			"casts": u.casts_current,
		}
		# Ruling D16 (CMD-ROUNDTRIP): an AoF: Skirmish command group's bearer as the core counts it (io.rs `cmd_bearer`):
		# its slot among the living models while it lives, -1 once it is killed. KIT-BEARER-NAME: the bearer is the model
		# the import gave the Banner or Musician (opr_api_client `_apply_selected_upgrade_rules` -> its equipment, the base
		# ring); a list that names none falls back to the LAST model. No key for every other unit or one off the table.
		# Lead ruling 26.11.: the Musician on another model than the Banner's dies with its own model - `cmd_musician`,
		# written only then (absent = it rides with `cmd_bearer`).
		# The named models ride the core's EPOCH_104_TWO_BEARERS (lead 26.11.): below it the last model, as recorded.
		if not dormant and _carries_command(u):
			var kit: Array = u.get_special_rules()
			var named := AiActRecorder.rules_epoch >= TWO_BEARERS_EPOCH
			var bearer := _command_bearer(u, "Banner" if kit.has("Banner") else "Musician") if named else u.models.size() - 1
			units[uid]["cmd_bearer"] = _bearer_slot(u, bearer)
			var musician := _command_bearer(u, "Musician") if named else bearer
			if kit.has("Banner") and kit.has("Musician") and musician != bearer:
				units[uid]["cmd_musician"] = _bearer_slot(u, musician)
		if dormant:
			var du: Dictionary = units[uid]
			du["dormant"] = true
			du["dormant_models"] = dormant_wounds.size()
			du["dormant_wounds"] = dormant_wounds
			du["earliest_arrival_round"] = SoloController.ambush_earliest_round(u)
	# NML-1081: an imported/AI army never calls EquipmentDistributor.attach_hero_to_unit
	# (MP-only), so runtime attachment above is always empty — derive it from the list's
	# join_to_unit/selectionId instead. Runtime attachment, when present, always wins.
	# G8: selectionIds are only unique WITHIN an army (a mirror match brings two lists
	# of one faction), so the index and the hero's lookup are scoped by player — the
	# same per-army scope the table's attach_joined_heroes_of uses.
	var by_sel := {}
	for k in units:
		var od: Variant = (units[k]["unit"] as GameUnit).source_data
		if od is OPRApiClient.OPRUnit and not (od as OPRApiClient.OPRUnit).selection_id.is_empty():
			by_sel["%d|%s" % [int(units[k]["player"]), (od as OPRApiClient.OPRUnit).selection_id]] = k
	for k in units:
		var su: Dictionary = units[k]
		if not String(su["attached_to"]).is_empty():
			continue
		var od: Variant = (su["unit"] as GameUnit).source_data
		var join_to: String = (od as OPRApiClient.OPRUnit).join_to_unit if od is OPRApiClient.OPRUnit else ""
		var key := "%d|%s" % [int(su["player"]), join_to]
		if join_to.is_empty() or not by_sel.has(key):
			continue
		su["attached_to"] = by_sel[key]
		(units[by_sel[key]]["attached"] as Array).append(k)
	_stamp_hero_aura(units)
	if los_of.is_valid():
		for k in units:
			var su: Dictionary = units[k]
			var matrix := {}
			if su.get("dormant", false):
				su["los"] = matrix   # a sleeper neither sees nor is probed
				continue
			for ok in units:
				var other: Dictionary = units[ok]
				if other.get("dormant", false):
					continue
				if int(other["player"]) != int(su["player"]):
					matrix[ok] = bool(los_of.call(su["unit"], other["unit"]))
			su["los"] = matrix
	var objectives: Array = []
	if objectives_provider.is_valid():
		var objs: Variant = objectives_provider.call()
		for i in range(objs.size()):
			objectives.append({
				"pos": objs[i],
				"owner": int(objective_owner_of.call(i)) if objective_owner_of.is_valid() else 0,
			})
	var state := {
		"round": round_no,
		"rounds_total": rounds_total,
		"units": units,
		"objectives": objectives,
		# NML-1010 W2: the planner's playout must speak the mission's currency
		# AND start from the LIVE ledger — a playout that counts only the
		# remaining rounds' VP can call a game "lost" that is already won.
		"scoring": SoloController.mission_scoring,
	}
	if SoloController.mission_scoring == "round_vp":
		state["vp"] = [int(SoloController.mission_vp[0]), int(SoloController.mission_vp[1])]
		state["vp_flavour"] = SoloController.mission_vp_flavour
		state["vp_memo"] = SoloController.mission_vp_memo.duplicate()
	if not SoloController.mission_markers.is_empty():
		# W3: playouts must know owned/destructible markers AND the live
		# destruction state, or they optimise a mission that no longer exists.
		var mm: Array = []
		for mk in SoloController.mission_markers:
			mm.append(mask_secret_for((mk as Dictionary).duplicate(), viewer))
		state["markers_meta"] = mm
		state["destroy_seq"] = [int(SoloController.mission_destroy_seq[0])]
	if not SoloController.mission_roles.is_empty():   # D2a: absent for every roles-less mission
		state["attacker"] = int(SoloController.mission_roles["attacker"])
	if terrain_at.is_valid():   # absent key = pre-T2b snapshot, byte-identical
		state["terrain_at"] = terrain_at
	return state


## D12c (R9a, fog of war): an unrevealed secret marker is hidden from the ATTACKER's view. The
## `secret` kind goes, and so do `carry` / `carried_by`, which only the relic carries and would give
## it away. `revealed: false` stays, so a viewer can still tell "a marker I know nothing about".
## `viewer` 0 (the default) = no viewing seat, nothing is masked.
static func mask_secret_for(mk: Dictionary, viewer: int) -> Dictionary:
	if viewer == 0 or int(SoloController.mission_roles.get("attacker", 0)) != viewer:
		return mk
	if mk.has("secret") and not bool(mk.get("revealed", false)):
		mk.erase("secret")
		mk.erase("carry")
		mk.erase("carried_by")
		mk["secret_hidden"] = true   # D12c-2: the eval prices it at 1/n relic, 1/n trap
	return mk


## NML-1073 M1-0: `state` as plain (JSON-safe) data — the node corpus contract
## the Rust port replays against. Every DYNAMIC field of capture() verbatim
## (positions as [x,y,z] full precision), plus one flattened STATIC "profile"
## per unit — the GameUnit-read data resolve()/score() close over (enumerated
## at _unit_profile below). One read per unit per call; no cache needed.
const _UNIT_DYNAMIC := ["alive", "wounds", "radii", "in_cover", "shaken", "fatigued",
	"activated", "casts", "mods", "mods_base", "aircraft", "ambush_arrived_round",
	"player", "morale_bonus", "dormant", "dormant_models", "dormant_wounds",
	"earliest_arrival_round", "wound_frac",   # wound_frac: _apply_expected_wounds :1039/:1041
	"attached", "attached_to",   # NML-1073 S1: capture()'s attachment keys, verbatim
	"kits",   # tray-exact S2: casualty_order's per-model read, aligned with positions (io.rs PlainKit)
	"cmd_bearer",   # ruling D16: the command-group bearer's slot, -1 = killed (io.rs `cmd_bearer`)
	"cmd_musician"]   # KIT-BEARER-NAME: the Musician's own bearer slot when another model carries it (io.rs `cmd_musician`)
## `with_profile` false skips the per-unit STATIC profile (identical on every
## node of one game — a recorder that already wrote it once, e.g. NML-1073's
## nodes.jsonl header line, passes false to save the recompute AND the bytes).
static func state_to_plain(state: Dictionary, with_profile := true) -> Dictionary:
	var units := {}
	for uid in state["units"]:
		var su: Dictionary = state["units"][uid]
		var pu := {}
		for k in _UNIT_DYNAMIC:
			if su.has(k):
				pu[k] = su[k]
		pu["positions"] = _plain_vec3s(su.get("positions", []))
		# NML-1073 M2-0c: the MOVE BANDS belong to the dynamic layer, not to the
		# once-written static profile. move_bands_for_props (movement_range_
		# controller.gd:80) derives them from unit_properties["rule_descriptions"],
		# and that dict GROWS during a live game — a unit with an attached aura
		# hero picks up the hero's texts (incl. "Slow"), so the same GameUnit
		# answered rush 12 at the first activation and rush 8 three activations
		# later. AiMissionEval._presence (:602) reads them on every score, so a
		# replay off a stale profile drifts the whole eval. Recorder-only call
		# (state_to_plain has no game-path caller); one read per unit per line.
		pu["bands"] = SoloController.sim_move_bands(su["unit"])
		if su.has("los"):
			pu["los"] = su["los"]
		elif (state.get("los_at", Callable()) as Callable).is_valid():
			var m := {}
			for ok in state["units"]:
				if ok != uid:
					m[ok] = bool(state["los_at"].call(su["unit"], state["units"][ok]["unit"]))
			pu["los"] = m
		if with_profile:
			pu["profile"] = _unit_profile(su["unit"])
		units[uid] = pu
	var out := {"round": state["round"], "rounds_total": state["rounds_total"],
		# NML-1073 M3-0c: the live Dictionary's key INSERTION order. A live
		# state["units"] preserves insertion order (Godot 4 Dictionary), but
		# the recorded corpus round-trips through JSON.stringify(sort_keys=
		# true), which comes back key-sorted — a reader that rebuilds "units"
		# off that sorted order hands the root search
		# (ai_planner.gd "for key in state[\"units\"]") a DIFFERENT unit order
		# than the one that produced the recorded pick, so best_idx/runner_idx
		# and the final (unit, action) choice can diverge. `units.keys()` here
		# is the SAME order the loop above just inserted, i.e. the order
		# `state["units"]` had at record time.
		"unit_order": units.keys(),
		"units": units, "scoring": state["scoring"]}
	var obj: Array = []
	for o in state.get("objectives", []):
		obj.append({"pos": _plain_vec3((o as Dictionary)["pos"]), "owner": (o as Dictionary)["owner"]})
	out["objectives"] = obj
	for k in ["vp", "vp_flavour", "vp_memo", "markers_meta", "destroy_seq", "attacker"]:
		if state.has(k):
			out[k] = state[k]
	# The round's cast-attempt log, only when non-empty (the Rust plain_of's rule, io.rs
	# `cast_events`): cast-off corpora stay byte-identical. A conduit event's origin
	# position is a Vector3 in the live state and an [x,y,z] array in plain.
	var cast_log: Array = state.get("cast_events", [])
	if not cast_log.is_empty():
		var plain_events: Array = []
		for e in cast_log:
			var pe: Dictionary = (e as Dictionary).duplicate(true)
			if pe.has("origin"):
				(pe["origin"] as Dictionary)["position"] = _plain_vec3(pe["origin"]["position"])
			plain_events.append(pe)
		out["cast_events"] = plain_events
	# NML-1073 M1-2: the DYNAMIC sight answers. `_los_clear` (:666) probes the
	# los_blocked Callable with the CURRENT unit centres, so a plain state that
	# carries only positions cannot reproduce it — the Rust port would have to
	# own the terrain grid. Recorded instead as the answers themselves: row i is
	# one character per unit KEY-SORTED (NML-1073 M3-0b — a live Dictionary's
	# iteration order is insertion order, but JSON.stringify's sort_keys writes
	# "units" back out key-sorted; a reader keyed off the round-tripped dict
	# then read row/col i against the WRONG unit past ~10 units, e.g. "p1_10"
	# sorts before "p1_2"), "1" = `_los_clear(state, i, j)` is true (line of
	# fire is clear), "0" = blocked. Absent when the state has no los_blocked
	# seam (then `_los_clear` returns true for every pair).
	var lb: Callable = state.get("los_blocked", Callable())
	if lb.is_valid():
		var los_keys: Array = (state["units"] as Dictionary).keys()
		los_keys.sort()
		var centres: Array = []
		for uid in los_keys:
			centres.append(_centre_of(state["units"][uid]))
		var rows: Array = []
		for i in range(centres.size()):
			var row := ""
			for j in range(centres.size()):
				row += "0" if bool(lb.call(centres[i], centres[j])) else "1"
			rows.append(row)
		out["los_pairs"] = rows
	return out


## NML-1073 M2-5: the inverse of state_to_plain(state, false) — a plain state
## (the Rust core's `leaf_state`) back as a LIVE BattleSim state, every unit key
## resolved to the GameUnit the army manager holds. Its ONE consumer is the leaf
## DECISION RECORD (solo_controller.gd:3049-3057): AiMissionEval.features and
## BattleSim.reply_threat both reach the unit through su["unit"], which is the
## whole reason a plain dictionary cannot serve as the leaf on its own.
## Keys the plain form does not carry stay absent here too — the Callables
## (los_blocked is never stamped by capture(), so _los_clear answers "clear" on
## both paths) and dormant_models/dormant_wounds, which nothing on this path
## reads (capture() writes them, no consumer in scripts/solo does).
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
		obj.append({"pos": _vec3_of((o as Dictionary).get("pos", [])),
			"owner": int((o as Dictionary).get("owner", 0))})
	out["objectives"] = obj
	for k in ["vp", "vp_flavour", "vp_memo", "markers_meta", "destroy_seq", "attacker"]:
		if plain.has(k):
			out[k] = plain[k]
	return out


static func _vec3_of(a: Variant) -> Vector3:
	var arr: Array = a as Array if a is Array else []
	return Vector3(float(arr[0]) if arr.size() > 0 else 0.0,
		float(arr[1]) if arr.size() > 1 else 0.0,
		float(arr[2]) if arr.size() > 2 else 0.0)


static func _vec3s_of(a: Array) -> Array:
	var out: Array = []
	for v in a:
		out.append(_vec3_of(v))
	return out


static func _plain_vec3(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func _plain_vec3s(a: Array) -> Array:
	var out: Array = []
	for v in a:
		out.append(_plain_vec3(v))
	return out


## The flattened STATIC data resolve/score read off a live GameUnit:
## _profiles_of :714 (weapons, OPR-only gate mirrored here), _ctx_of/
## AiEv.ctx_for :701/ai_ev.gd:135 + _below_half :1068 (quality/defense/tough/
## wounds_max/special_rules), SoloController.sim_move_bands (move_bands),
## RulesRegistry rules_registry.gd:113/:120 (game_system/faction_folder key
## its lookups — not in the field-list wording, but read by every rule check).
static func _unit_profile(u: GameUnit) -> Dictionary:
	var weapons: Array = []
	if u.source_type == "opr" and u.source_data is OPRApiClient.OPRUnit:
		for w in (u.source_data as OPRApiClient.OPRUnit).weapons:
			weapons.append({"name": w.name, "range": w.range_value, "attacks": w.attacks,
				"count": w.count, "ap": AiShooting._ap_of(w), "rules": w.special_rules})
	var wounds_max: Array = []
	for m in u.models:
		wounds_max.append((m as ModelInstance).wounds_max)
	var bands := SoloController.sim_move_bands(u)
	var profile := {
		"unit_id": u.unit_id, "name": u.get_name(), "quality": u.get_quality(),
		"defense": u.get_defense(), "tough": maxi(AiEv.unit_rating(u, "Tough"), 1),
		# The army list's own points cost (base + selected upgrades), read the
		# way the table reads every unit cost (GameUnit.get_cost, game_unit.gd:240).
		# Carried so the `strength_by_points` eval arm can weight presence by price.
		"cost": u.get_cost(),
		"wounds_max": wounds_max, "model_count": u.models.size(), "weapons": weapons,
		"special_rules": u.get_special_rules(), "caster_value": u.get_caster_value(),
		"move_bands": {"advance": float(bands.get("advance", 6)),
			"rush": float(bands.get("rush", 12)), "charge": float(bands.get("charge", bands.get("rush", 12)))},
		"base_radius": SoloController.model_base_radius_m(u.models[0]) \
			if not u.models.is_empty() else SeparationChecker.DEFAULT_BASE_RADIUS_M,
		# NML-1073 M5 D5-4b: the base SHAPE, which `base_radius` above cannot carry.
		# That scalar is `BaseShape.bounding_radius()`, i.e. the CIRCUMSCRIBING circle,
		# while SeparationChecker._edge_distance_meters (separation_checker.gd:290)
		# measures the exact SUPPORT EXTENT of an oval. A reader with the radius alone
		# therefore mis-measures every oval base (vehicles, cavalry, monsters) by the
		# difference between the two. The three keys here are the unit's UNSCALED list
		# reading, exactly the props shape_for_model (:267-278) reads; the per-MODEL
		# Tough scale is already in state["radii"], so a consumer recovers each model's
		# semi-axes as radius * (axis_mm / max(base_w_mm, base_d_mm)).
		# "rect" is accepted by the readers and never written here: shape_for_model has
		# no RECT branch — a `base_is_square` unit gets a ROUND shape off base_size_round
		# — so writing it would claim a geometry the table does not use.
		"base_shape": "oval" if u.unit_properties.get("base_is_oval", false) else "round",
		"base_w_mm": int(u.unit_properties.get("base_width_mm", SeparationChecker.DEFAULT_BASE_MM)) \
			if u.unit_properties.get("base_is_oval", false) \
			else int(u.unit_properties.get("base_size_round", SeparationChecker.DEFAULT_BASE_MM)),
		"base_d_mm": int(u.unit_properties.get("base_depth_mm", SeparationChecker.DEFAULT_BASE_MM)) \
			if u.unit_properties.get("base_is_oval", false) \
			else int(u.unit_properties.get("base_size_round", SeparationChecker.DEFAULT_BASE_MM)),
		"game_system": str(u.unit_properties.get("game_system", "")),
		"faction_folder": str(u.unit_properties.get("faction_folder", "")),
		# NML-1073 M1-2: the two remaining registry INPUTS the flat rule list
		# does not carry. `item_grants` feeds RulesRegistry.unit_rules_of_
		# primitive (rules_registry.gd:167-170, item-granted rules count as the
		# unit's own); `attached_hero_rules` feeds AiEv.rule_on_all_models
		# (ai_ev.gd:79-83), which withholds a rule when an ALIVE attached hero
		# lacks it. M2-5b: both are read at PROFILE time, i.e. once per game —
		# a hero that dies later would keep voting here, so `unit_profile_dyn`
		# below re-reads them (and every other live-read field) per activation
		# and the act line carries THAT. The copies here are the deployment
		# reading the node corpus still replays off.
		"item_grants": _granted_rules(u),
		"attached_hero_rules": _attached_hero_rules(u),
	}
	# Ruling D16: the units a command group's Banner and Musician reach, as unit ids; absent = none, as the core reads it.
	var picks: Array = u.unit_properties.get("command_picks", [])
	if not picks.is_empty():
		profile["command_picks"] = picks.duplicate()
	# Each skirmish aura rule's picks (rule -> unit ids), as the core reads them.
	var aura_picks: Dictionary = u.unit_properties.get("aura_picks", {})
	if not aura_picks.is_empty():
		profile["aura_picks"] = aura_picks.duplicate(true)
	return profile


## NML-1073 M2-5b: the DYNAMIC half of the profile above — every field whose
## value a LIVE game rewrites between two activations. The header writes the
## whole profile ONCE (at the first activation of a game), so a replay that
## reads any of these off the header answers with a deployment-time reading:
##   special_rules   main.gd:3761/:3775 add and remove a " (spell)"-suffixed
##                   rule per cast (_solo_apply_grant / _solo_revoke_grant).
##   tough           AiEv.unit_rating over special_rules — same source, derived.
##   caster_value    get_caster_value() (game_unit.gd:382-414) answers a Caster
##                   Group unit with its ALIVE model count.
##   item_grants     unit_properties["item_grants"], the registry input of
##                   RulesRegistry.unit_rules_of_primitive (rules_registry.gd:167).
##   attached_hero_rules
##                   ALIVE heroes only (_attached_hero_rules below) — a hero that
##                   falls stops voting in AiEv.rule_on_all_models (ai_ev.gd:79-83)
##                   and the host GAINS every unit-wide rule that hero lacked.
##   shooting_range_bonus / max_activation_advance_bonus_in
##                   SoloController :5218 / :5322 — both walk special_rules and
##                   item_grants, and the first sums unit_properties
##                   ["spell_range_mod"] verbatim.
## AiActRecorder stamps this per ACTIVATION (act line, unit key "prof"); the
## port and the stand-in read it there and never off the header.
static func unit_profile_dyn(u: GameUnit) -> Dictionary:
	return {
		"special_rules": AuraPicks.live_rules(u, u.get_special_rules()),   # a skirmish aura's grant ends with its bearer
		"tough": maxi(AiEv.unit_rating(u, "Tough"), 1),
		"caster_value": u.get_caster_value(),
		"item_grants": _granted_rules(u),
		"attached_hero_rules": _attached_hero_rules(u),
		"shooting_range_bonus": SoloController.shooting_range_bonus(u),
		"max_activation_advance_bonus_in": SoloController.max_activation_advance_bonus_in(u),
	}


## Flattened item-granted rule names, in the iteration order rules_registry.gd:167
## walks them (`item_grants.values()` then each list in order).
static func _granted_rules(u: GameUnit) -> Array:
	var out: Array = []
	for granted_list in (u.unit_properties.get("item_grants", {}) as Dictionary).values():
		for granted in granted_list:
			out.append(str(granted))
	return out


## Special rules of every ALIVE attached hero — the quantifier AiEv.rule_on_all_models
## (ai_ev.gd:79-83) evaluates before it lets a unit-wide rule fire.
static func _attached_hero_rules(u: GameUnit) -> Array:
	var out: Array = []
	for h in u.get_attached_heroes():
		var hero := h as GameUnit
		if hero != null and hero.get_alive_count() > 0:
			out.append(hero.get_special_rules())
	return out


# === NML-1073 M2-0d: the CHARGE GATE as a pure function of the capture ======================
#
# SoloController.charge_candidate_illegal (solo_controller.gd:1434-1447) is the one menu-side
# rule gate the planner calls with IMAGINED geometry: ai_planner.gd:970-990 (candidates_wide)
# and :1254-1262 (_best_charge) hand it a gap derived from the CURRENT — possibly rollout-
# imagined — positions, so a recorded root pair matrix cannot answer it (M2-0c: 22 of 25 acts
# mismatched in the rollout leaf for exactly this reason). The corpus records the gate's INPUTS
# instead and this mirrors the live decision line by line, in the live ORDER, with the live
# arithmetic. What the live gate reads and where it comes from here:
#   is_aircraft(tgt)                          -> state.units[victim]["aircraft"]
#                                                (capture :1181, already in _UNIT_DYNAMIC)
#   sim_move_bands(unit)["rush"]              -> state.units[attacker]["bands"]
#                                                (state_to_plain :1292, DYNAMIC per M2-0c)
#   melee_shroud_charge_in(band, tgt)         -> state.units[victim]["shroud"] = [pen, floor]
#                                                (act_recorder._melee_shroud_params, M2-0d)
#   has_special_rule("Strider"/"Flying")      -> state.units[attacker]["charge_no_difficult"]
#                                                (act_recorder, M2-0d)
#   _move_base_radius_m(_moving_models(unit)) -> state.units[attacker]["charge_probe_r"]
#                                                (act_recorder, M2-0d — NOT state["radii"]:
#                                                 capture writes the unit's OWN alive models,
#                                                 the gate measures unit + attached heroes)
#   terrain_type_at (the live overlay)        -> header["terrain_at"], the Callable
#                                                node_recheck.terrain_at_from_plain builds
#                                                from the corpus header's cells/sandbox
# All five per-unit reads ask the REAL GameUnit, which the search never mutates (BattleSim
# edits the state dict, not the unit) — they are ROOT reads, constant across one activation's
# whole search. Only gap_in / from / to are imagined.
#
# `from`/`to` default to the state's own unit centres (AiPlanner._centre :930); a caller that
# already holds the imagined centres passes them, exactly as the live 5-arg signature does.
static func charge_illegal_plain(state: Dictionary, header: Dictionary,
		attacker_key: String, victim_key: String, gap_in: float,
		from := Vector3.INF, to := Vector3.INF) -> bool:
	var units: Dictionary = state["units"]
	if not units.has(attacker_key) or not units.has(victim_key):
		return false
	var au: Dictionary = units[attacker_key]
	var vu: Dictionary = units[victim_key]
	if bool(vu.get("aircraft", false)):
		return true
	var bands: Dictionary = au.get("bands", {})
	var band := float(bands.get("charge", bands.get("rush", 12)))
	if gap_in > _melee_shroud_charge_in_plain(band, vu):
		return true
	# _charge_capped_by_difficult (solo_controller.gd:2746-2757)
	if gap_in <= SoloController.DIFFICULT_MOVE_CAP_IN or gap_in == INF:
		return false
	if bool(au.get("charge_no_difficult", false)):
		return false
	var probe_r := float(au.get("charge_probe_r", SeparationChecker.DEFAULT_BASE_RADIUS_M))
	var terrain_at: Callable = header.get("terrain_at", Callable())
	var from_p: Vector3 = from if from != Vector3.INF else _plain_centre(au)
	var to_p: Vector3 = to if to != Vector3.INF else _plain_centre(vu)
	return _corridor_forced_through_plain(from_p, SoloController.charge_probe_end(from_p, to_p, gap_in), probe_r, terrain_at)


## SoloController.melee_shroud_charge_in (:5150) off the recorded [penalty_in, floor_in] pair —
## the rule walk (rule_on_all_models + the Ranged-Shrouding alias half) happens ONCE at record
## time; absent key = the victim carries no rule of the family, so the reach is the raw band.
static func _melee_shroud_charge_in_plain(rush_in: float, vu: Dictionary) -> float:
	var s: Array = vu.get("shroud", [])
	if s.size() < 2:
		return rush_in
	return AiCombatMath.shrouded_reach(rush_in, float(s[0]), float(s[1]))


## SoloController._corridor_forced_through (:2761), verbatim: the straight line AND both
## 4"-offset detours cross difficult ground -> the charge cannot skirt it.
static func _corridor_forced_through_plain(from: Vector3, to: Vector3, probe_r: float,
		terrain_at: Callable) -> bool:
	if not _crosses_difficult_plain(from, to, probe_r, terrain_at):
		return false
	var dirv := Vector2(to.x - from.x, to.z - from.z)
	if dirv.length() < 0.001:
		return false
	var perp := Vector2(-dirv.y, dirv.x).normalized()
	var mid := (from + to) * 0.5
	for side in [1.0, -1.0]:
		var off := perp * (4.0 * SoloController.INCHES_TO_METERS) * float(side)
		var m2 := Vector3(mid.x + off.x, mid.y, mid.z + off.y)
		if not _crosses_difficult_plain(from, m2, probe_r, terrain_at) \
				and not _crosses_difficult_plain(m2, to, probe_r, terrain_at):
			return false
	return true


## SoloController._path_crosses_terrain (:6481) for PathCheck.DIFFICULT, verbatim — same step
## count (half a 3" cell), same edge-aware base probe, same "no terrain seam = never crosses".
static func _crosses_difficult_plain(a: Vector3, b: Vector3, radius_m: float,
		terrain_at: Callable) -> bool:
	if not terrain_at.is_valid():
		return false
	var span := Vector2(b.x - a.x, b.z - a.z).length()
	var cell_m := TerrainRules.CELL_IN * SoloController.INCHES_TO_METERS
	var steps := maxi(1, int(ceil(span / (cell_m * 0.5))))
	for i in range(steps + 1):
		var p := a.lerp(b, float(i) / float(steps))
		if radius_m > 0.0:
			if TerrainRules.base_in_terrain(p, radius_m, terrain_at, TerrainRules.is_difficult):
				return true
		elif TerrainRules.is_difficult(int(terrain_at.call(p))):
			return true
	return false


## AiPlanner._centre (:930) over a PLAIN unit dict — positions may be [x,y,z] arrays (as
## recorded) or Vector3 (a rebuilt state), so one helper serves both sides of the replay.
static func _plain_centre(su: Dictionary) -> Vector3:
	var c := Vector3.ZERO
	var ps: Array = su.get("positions", [])
	for p in ps:
		c += (p as Vector3) if p is Vector3 else Vector3(float(p[0]), float(p[1]), float(p[2]))
	return c / maxi(ps.size(), 1)
