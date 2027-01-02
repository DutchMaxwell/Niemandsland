class_name BattleSim
extends RefCounted
## Planner substrate, phase 1: a read-only snapshot of the live game as plain
## data. Static facts (profiles, rules) stay on the referenced GameUnit and are
## never mutated; dynamic facts (positions, wounds, flags, objective owners)
## are copied so expectation rollouts can edit them without touching the scene.
## Positions are metres, world space. Callable seams mirror SoloController's:
## objectives_provider() -> Array[Vector3], objective_owner_of(i) -> int.


const IN2M := 0.0254

## Rules 3.6 hero morale aura (twin of sim.rs
## `hero_aura_quality`): Tough(9)+ and 6" base edge to base edge.
const HERO_AURA_TOUGH := 9
const HERO_AURA_REACH_IN := 6.0


## aifix D1 knob (default OFF, twin of Seams::morale_by_probability, sim.rs `morale_dither`): the
## imagined morale test fails when fail_p exceeds a deterministic low-discrepancy threshold of the
## unit's roster slot and the round, instead of the 50 % cliff. `resolve` stamps `_slot` on the
## units (capture order = the core's roster order) and sets `_morale_round` while it is on.
static var morale_by_probability := false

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

## Wall-clock profile of live-game phases — env-gated NML_PROFILE=1
## (unset = byte-identical: the hot path pays one cached bool check,
## no extra call).
static var _profile_env := -1
static func profile_enabled() -> bool:
	if _profile_env < 0:
		var raw := OS.get_environment("NML_PROFILE")
		_profile_env = 1 if (raw == "1" or raw == "on") else 0
	return _profile_env == 1

static var profile := {"plan": 0, "plan_n": 0, "resolve": 0, "resolve_n": 0,
	"clone": 0, "clone_n": 0, "snapshot": 0, "snapshot_n": 0,
	"spacing": 0, "spacing_n": 0, "cast": 0, "cast_n": 0}


## NML-1134: the vocabulary version THIS build reads. The file is shared with the
## Rust twin (`nml_core::rows::RULE_VOCAB_VERSION`, core/nml-core/src/rows.rs) and
## both sides refuse a file that does not carry exactly this number — a silently
## mis-slotted rule would move every board row without a single loud line.
const RULE_VOCAB_VERSION := 10

const CONTACT_IN := 1.0

## aifix D2 knob (default OFF, twin of Seams::reply_v2): the reply threat also prices a CHARGE
## (melee_threat, inside 12\") and skips Shaken enemies (they only hold).
static var reply_v2 := false
## aifix E5 knob (default OFF, twin of Seams::reply_skip_activated): MID-round an enemy that already
## activated cannot fire again (at a round end everyone is activated and the next round's volley counts).
static var reply_skip_activated := false
## aifix D2c knob (default OFF, twin of Seams::reply_hold_gate): Immobile/Artillery enemies neither
## advance-shoot nor charge in the v2 reply (they may only Hold, p.13).
static var reply_hold_gate := false


static func _centre_of(su: Dictionary) -> Vector3:
	var c := Vector3.ZERO
	var ps: Array = su["positions"]
	if ps.is_empty():
		return c
	for p in ps:
		c += p as Vector3
	return c / ps.size()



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
			if hero.is_hero() and CoreActivation.rules_core().rules_unit_rating(AiEv.rules_view(hero, false), "Tough") >= HERO_AURA_TOUGH and q < best \
					and edge_gap_in(su["positions"], su["radii"], hu["positions"], hu["radii"]) <= HERO_AURA_REACH_IN:
				best = q
		if best < own:
			su["aura_quality"] = best



## Public for the owner's pick door (CommandPicks): the same test the capture and CR3 read.
static func carries_command(u: GameUnit) -> bool:
	return _carries_command(u)


static func _carries_command(u: GameUnit) -> bool:
	return not u.models.is_empty() and CoreActivation.rules_core().carries_command(
		str(u.unit_properties.get("game_system", "")),
		PackedStringArray(u.get_special_rules()), AiActRecorder.rules_epoch)


## At game start each command-group unit without picks gets the core's
## default (`NmlCore.default_command_picks`, the two nearest living friendly units) in `unit_properties["command_picks"]`.
## Returns one battle-log line per such unit. `core` is for the tests; null builds one when a unit needs it.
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
		if core == null:
			core = ClassDB.instantiate("NmlCore")
		var rest := others.filter(func(o: Array) -> bool: return o[0] != str(uid) and not chosen.has(o[0]))
		var picks := chosen + Array(core.default_command_picks(
			str(u.unit_properties.get("game_system", "")), PackedStringArray(u.get_special_rules()),
			int(u.unit_properties.get("player_id", 0)), at, rest, AiActRecorder.rules_epoch)).slice(0, 2 - chosen.size())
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
	if SoloController.is_passenger(u):
		return null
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
## Mirror of the core's `PENDING_EPOCH_TURNED_OVAL_BASE`: oval base turns are captured from this epoch on.
const TURNED_OVAL_BASE_EPOCH := 240
const SPEED_DEBUFF_EPOCH := 247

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
## reads the list as the plain state's per-unit `kits` (core/nml-core/src/io.rs PlainKit), an aura's carrier with `auras`.
static func _model_kit(m: ModelInstance) -> Dictionary:
	var names: Array = []
	for w in m.properties.get("weapons", []) as Array:
		names.append(str((w as Dictionary).get("name", "")))
	return AuraPicks.kit_of({"weapons": names, "equipment": (m.properties.get("equipment", []) as Array).size(),
		"wounds_max": int(m.wounds_max)}, m)


## Line-of-sight answers kept across snapshots: one decision takes 4-16 snapshots, mostly of an unchanged board, and
## the opposing-pair matrix was most of its time. A board's answers are reused only under a key holding everything the
## sight check reads (_los_key); the oldest board goes first. Pure cache: an answer is never recomputed differently.
const LOS_CACHE_BOARDS := 8   # boards kept (count)
static var _los_cache := {}


## Stamps each unit's opposing-pair `los` matrix, from the cache when `key` (null = no cache) was seen before.
static func _stamp_los(units: Dictionary, los_of: Callable, key: Variant) -> void:
	var cached: Variant = _los_cache.get(key) if key != null else null
	var fresh := {}
	for k in units:
		var su: Dictionary = units[k]
		if cached is Dictionary:
			su["los"] = ((cached as Dictionary)[k] as Dictionary).duplicate()
			continue
		var matrix := {}
		if not su.get("dormant", false):   # a sleeper neither sees nor is probed
			# Missing sight answers mean clear sight. An empty host may still have a standing Hero.
			var aboard := SoloController.is_passenger(su["unit"])
			for ok in units:
				var other: Dictionary = units[ok]
				if not other.get("dormant", false) and int(other["player"]) != int(su["player"]):
					matrix[ok] = not aboard and not SoloController.is_passenger(other["unit"]) \
						and bool(los_of.call(su["unit"], other["unit"]))
		su["los"] = matrix
		fresh[k] = matrix.duplicate()
	if key == null or cached is Dictionary:
		return
	if _los_cache.size() >= LOS_CACHE_BOARDS:
		_los_cache.erase(_los_cache.keys()[0])
	_los_cache[key] = fresh


## The cache key of one board: the checker itself, the caller's environment (the wired checkers and the terrain
## revision), the rules epoch and EVERY unit - not only a pair's two - because other units' bases block sight
## (GF/AoF v3.5.1 p.5): its reserve and transport state, joins, Aircraft flag and per standing model the node, place, facing and
## base. Compared by value (a Dictionary key), so two different boards never share answers. Plain values only: a
## Callable kept in a static outlives its script at shutdown and corrupts the heap (`los_env` holds ids, no Callables).
static func _los_key(army: OPRArmyManager, los_of: Callable, los_env: Variant, coop: bool = false, ai_slots: Array = []) -> Array:
	var board: Array = [los_of.get_object_id(), los_of.get_method(), los_of.hash(), los_env, AiActRecorder.rules_epoch,
		army.get_instance_id(), coop, ai_slots.duplicate()]
	for uid in army.game_units:
		var u: GameUnit = army.game_units[uid]
		var host: Variant = u.get_attached_to()
		var heroes: Array = []
		for h in u.get_attached_heroes():
			heroes.append(h.get_instance_id() if h != null else 0)
		var models: Array = []
		for m in u.get_alive_models():
			var node: Node3D = (m as ModelInstance).node
			if node != null and is_instance_valid(node):
				models.append_array([node.get_instance_id(), node.global_position, node.global_rotation.y,
					SoloController.model_base_radius_m(m), SoloController.sight_axes_mm(m)])
		board.append([uid, u.get_instance_id(), SoloController.unit_in_reserve(u), SoloController.is_passenger(u),
			SoloController.on_army_tray(u, army), (host as GameUnit).get_instance_id() if host is GameUnit else 0, heroes, SoloController.is_aircraft(u), models])
	return board


static func capture(army: OPRArmyManager, objectives_provider: Callable = Callable(),
		objective_owner_of: Callable = Callable(), round_no: int = 1,
		rounds_total: int = 4, cover_of: Callable = Callable(),
		los_of: Callable = Callable(), terrain_at: Callable = Callable(), viewer: int = 0,
		los_env: Variant = null, coop: bool = false, ai_slots: Array = []) -> Dictionary:
	var units := {}
	for uid in army.game_units:
		var u: GameUnit = army.game_units[uid]
		var positions: Array = []
		var wounds: Array = []
		var radii: Array = []
		var base_turns: Array = []
		var model_numbers: Array = []   # Card numbers (from 1), slot-aligned with wounds
		var track_models := AiActRecorder.rules_epoch >= SPEED_DEBUFF_EPOCH
		var collect_numbers := track_models or u.caster_group_eligible()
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
		if not dormant:
			dormant = SoloController.on_army_tray(u, army)
		var aboard := SoloController.is_passenger(u)
		var dormant_wounds: Array = []
		for m in u.models:
			if dormant:
				if m.is_alive:
					dormant_wounds.append(m.wounds_current)
				continue
			if m.is_alive and m.node != null:
				if not aboard:
					positions.append(m.node.global_position)
				wounds.append(m.wounds_current)
				# BASE RADIUS per living model, aligned with positions: the book
				# measures a marker from the closest point of the BASE, not from
				# the model's centre (a 25mm model whose centre is at 3.4" still
				# holds the marker). Without this the sim's ring is a base
				# radius too tight and it scores a rule the game does not have.
				radii.append(SoloController.model_base_radius_m(m as ModelInstance))
				if bool(u.unit_properties.get("base_is_oval", false)) and AiActRecorder.rules_epoch >= TURNED_OVAL_BASE_EPOCH:
					base_turns.append(m.node.global_rotation.y)
				if collect_numbers:
					model_numbers.append(int((m as ModelInstance).model_index) + 1)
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
		var owner_slot := int(u.unit_properties.get("player_id", 0))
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
			"player": TeamSides.side_for(owner_slot, coop, ai_slots),
			"owner": owner_slot,
			"positions": positions,
			"alive": wounds.size(),
			"wounds": wounds,
			"in_cover": bool(cover_of.call(u)) if not aboard and cover_of.is_valid() else false,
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
		}.merged({"lends": u.pool.casts_current} if u.pool != null else {}).merged(AuraPicks.carried_entry(u)).merged({"base_turns": base_turns} if not base_turns.is_empty() else {})   # each only if held
		# AoF: Regiments pose from the tray's layout (`RegimentTray.core_pose`).
		if not dormant and not positions.is_empty() and str(u.unit_properties.get("game_system", "")) == "aofr":
			var raw_reg: Variant = army.regiments.get(u.unit_id) if army.regiments is Dictionary else null
			if raw_reg is Regiment and is_instance_valid((raw_reg as Regiment).tray):
				(units[uid] as Dictionary).merge((raw_reg as Regiment).tray.core_pose())
		# Ruling D16 (CMD-ROUNDTRIP): the command-group bearer as the core counts it (io.rs `cmd_bearer`):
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
		if not dormant and not model_numbers.is_empty() and (track_models or u.caster_group_eligible()):
			units[uid]["model_numbers"] = model_numbers
			if track_models and u.unit_properties.has("speed_debuff"):
				units[uid]["speed_debuff"] = u.live_speed_marks(model_numbers)
		if not dormant and u.caster_group_eligible():
			var bearer := CasterGroupPick.bearer_slot(u)
			if bearer >= 0:
				units[uid]["caster_bearer"] = bearer
			if u.caster_group_committed():
				units[uid]["caster_committed"] = true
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
			by_sel["%d|%s" % [int(units[k]["owner"]), (od as OPRApiClient.OPRUnit).selection_id]] = k
	for k in units:
		var su: Dictionary = units[k]
		if not String(su["attached_to"]).is_empty():
			continue
		var od: Variant = (su["unit"] as GameUnit).source_data
		var join_to: String = (od as OPRApiClient.OPRUnit).join_to_unit if od is OPRApiClient.OPRUnit else ""
		var key := "%d|%s" % [int(su["owner"]), join_to]
		if join_to.is_empty() or not by_sel.has(key):
			continue
		su["attached_to"] = by_sel[key]
		(units[by_sel[key]]["attached"] as Array).append(k)
	_stamp_hero_aura(units)
	if los_of.is_valid():
		_stamp_los(units, los_of, null if los_env == null else _los_key(army, los_of, los_env, coop, ai_slots))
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
	if army.rule_state.has("second_wind_start"):
		state["second_wind_start"] = army.rule_state["second_wind_start"]
		state["second_wind_uses"] = AiActRecorder.second_wind_counts(army.rule_state, round_no, viewer)
	if SoloController.mission_scoring == "round_vp":
		state["vp"] = [int(SoloController.mission_vp[0]), int(SoloController.mission_vp[1])]
		state["vp_flavour"] = SoloController.mission_vp_flavour
		state["vp_memo"] = SoloController.mission_vp_memo.duplicate()
	if not SoloController.mission_markers.is_empty():
		# W3: playouts must know owned/destructible markers AND the live
		# destruction state, or they optimise a mission that no longer exists.
		var mm: Array = []
		for mk in SoloController.mission_markers:
			mm.append(mask_secret_for((mk as Dictionary).duplicate(), viewer, coop, ai_slots))
		state["markers_meta"] = mm
		state["destroy_seq"] = [int(SoloController.mission_destroy_seq[0])]
	if not SoloController.mission_roles.is_empty():   # D2a: absent for every roles-less mission
		state["attacker"] = TeamSides.side_for(int(SoloController.mission_roles["attacker"]), coop, ai_slots)
	if terrain_at.is_valid():   # absent key = pre-T2b snapshot, byte-identical
		state["terrain_at"] = terrain_at
	return state


## D12c (R9a, fog of war): an unrevealed secret marker is hidden from the ATTACKER's view. The
## `secret` kind goes, and so do `carry` / `carried_by`, which only the relic carries and would give
## it away. `revealed: false` stays, so a viewer can still tell "a marker I know nothing about".
## `viewer` 0 (the default) = no viewing seat, nothing is masked.
static func mask_secret_for(mk: Dictionary, viewer: int, coop: bool = false, ai_slots: Array = []) -> Dictionary:
	if viewer == 0 or TeamSides.side_for(int(SoloController.mission_roles.get("attacker", 0)), coop, ai_slots) != TeamSides.side_for(viewer, coop, ai_slots):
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
const _UNIT_DYNAMIC := ["alive", "wounds", "radii", "base_turns", "in_cover", "shaken", "fatigued",
	"activated", "casts", "lends", "mods", "mods_base", "aircraft", "ambush_arrived_round",
	"player", "morale_bonus", "dormant", "dormant_models", "dormant_wounds",
	"earliest_arrival_round", "wound_frac",   # wound_frac: _apply_expected_wounds :1039/:1041
	"attached", "attached_to",   # NML-1073 S1: capture()'s attachment keys, verbatim
	"kits",   # tray-exact S2: casualty_order's per-model read, aligned with positions (io.rs PlainKit)
	"cmd_bearer",   # ruling D16: the command-group bearer's slot, -1 = killed (io.rs `cmd_bearer`)
	"cmd_musician", "carried_rules",   # KIT-BEARER-NAME: the Musician's own slot; rule -> item carriers at the start (io.rs)
	"caster_bearer", "caster_committed",   # the Caster Group bearer's live slot (-1 cleared) and first-cast lock
	"speed_debuff", "model_numbers"]   # Live slots and stable card numbers
## Keep the per-model keys in CoreActivation._refresh_figures in sync with this form.
## `with_profile` false skips the per-unit STATIC profile (identical on every
## node of one game — a recorder that already wrote it once, e.g. NML-1073's
## nodes.jsonl header line, passes false to save the recompute AND the bytes).
static func state_to_plain(state: Dictionary, with_profile := true, gather: GameUnit = null,
		movement: MovementRangeController = null) -> Dictionary:
	var units := {}
	for uid in state["units"]:
		var su: Dictionary = state["units"][uid]
		var pu := {}
		for k in _UNIT_DYNAMIC:
			if su.has(k):
				pu[k] = su[k]
		if su.has("owner") and int(su["owner"]) != int(su.get("player", 0)):
			pu["owner"] = int(su["owner"])
		for k in ["facing", "anchor", "frontage", "start_models"]:
			if su.has(k):
				pu[k] = _plain_vec3(su[k]) if k == "anchor" else su[k]
		pu["positions"] = _plain_vec3s(su.get("positions", []))
		# NML-1073 M2-0c: move bands are dynamic. An attached aura can change the same unit's
		# Rush from 12 to 8. The presence evaluator reads these bands at every score.
		# Only the gathering unit needs the board sample and verdict in this pass, before
		# the spell floor and the single Musician bonus.
		pu["bands"] = SoloController.sim_move_bands(su["unit"], movement if su["unit"] == gather else null)
		if su.has("los"):
			pu["los"] = su["los"]
		elif (state.get("los_at", Callable()) as Callable).is_valid():
			var m := {}
			for ok in state["units"]:
				if ok != uid:
					m[ok] = bool(state["los_at"].call(su["unit"], state["units"][ok]["unit"]))
			pu["los"] = m
		if with_profile:
			pu["profile"] = _unit_profile(su["unit"]).merged({"special_rules": AuraPicks.live_rules(su["unit"], su["unit"].get_special_rules())}, true)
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


static func _vec3_of(a: Variant) -> Vector3:
	var arr: Array = a as Array if a is Array else []
	return Vector3(float(arr[0]) if arr.size() > 0 else 0.0,
		float(arr[1]) if arr.size() > 1 else 0.0,
		float(arr[2]) if arr.size() > 2 else 0.0)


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
	# An AoF: Regiments square or rectangular base carries its own width and depth from the block epochs (the block's
	# outline reads them); older games keep the longer side for both.
	var sized: bool = u.unit_properties.get("base_is_oval", false) \
		or (u.unit_properties.get("base_is_square", false) and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	var profile := {
		"unit_id": u.unit_id, "name": u.get_name(), "quality": u.get_quality(),
		"defense": u.get_defense(), "tough": maxi(CoreActivation.rules_core().rules_unit_rating(AiEv.rules_view(u, false), "Tough"), 1),
		# The army list's own points cost (base + selected upgrades), read the
		# way the table reads every unit cost (GameUnit.get_cost, game_unit.gd:240).
		# Carried so the `strength_by_points` eval arm can weight presence by price.
		"cost": u.get_cost(),
		"wounds_max": wounds_max, "model_count": u.models.size(), "weapons": weapons,
		"special_rules": AuraPicks.kept_rules(u), "caster_value": u.get_caster_value(),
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
		"base_w_mm": int(u.unit_properties.get("base_width_mm", SeparationChecker.DEFAULT_BASE_MM)) if sized \
			else int(u.unit_properties.get("base_size_round", SeparationChecker.DEFAULT_BASE_MM)),
		"base_d_mm": int(u.unit_properties.get("base_depth_mm", SeparationChecker.DEFAULT_BASE_MM)) if sized \
			else int(u.unit_properties.get("base_size_round", SeparationChecker.DEFAULT_BASE_MM)),
		"game_system": str(u.unit_properties.get("game_system", "")),
		"faction_folder": str(u.unit_properties.get("faction_folder", "")),
		# NML-1073 M1-2: the two remaining registry INPUTS the flat rule list
		# does not carry. `item_grants` feeds RulesRegistry.unit_rules_of_
		# primitive (rules_registry.gd:167-170, item-granted rules count as the
		# unit's own); `attached_hero_rules` feeds the core's ev_rule_on_all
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


## A joined Hero brings its host's profile: Repel Ambushers runs from the whole unit.
static func arrival_profile(u: GameUnit) -> Dictionary:
	var host := u.get_attached_to() as GameUnit
	var led := host != null and host.get_alive_count() > 0
	return _unit_profile(u).merged({"host": _unit_profile(host)} if led else {})


## NML-1073 M2-5b: the DYNAMIC half of the profile above — every field whose
## value a LIVE game rewrites between two activations. The header writes the
## whole profile ONCE (at the first activation of a game), so a replay that
## reads any of these off the header answers with a deployment-time reading:
##   special_rules   main.gd:3761/:3775 add and remove a " (spell)"-suffixed
##                   rule per cast (_solo_apply_grant / _solo_revoke_grant).
##   tough           the core's rules_unit_rating over special_rules — same source, derived.
##   caster_value    get_caster_value() (game_unit.gd:382-414) answers a Caster
##                   Group unit with its ALIVE model count.
##   item_grants     unit_properties["item_grants"], the registry input of
##                   RulesRegistry.unit_rules_of_primitive (rules_registry.gd:167).
##   attached_hero_rules
##                   ALIVE heroes only (_attached_hero_rules below) — a hero that
##                   falls stops voting in the core's ev_rule_on_all (unit.rs table_on_all)
##                   and the host GAINS every unit-wide rule that hero lacked.
##   shooting_range_bonus
##                   the core's boardless read (CoreActivation.boardless_range_bonus_in) of
##                   special_rules and item_grants, plus unit_properties["spell_range_mod"].
## AiActRecorder stamps this per ACTIVATION (act line, unit key "prof"); the
## port and the stand-in read it there and never off the header.
static func unit_profile_dyn(u: GameUnit) -> Dictionary:
	return {
		"special_rules": AuraPicks.live_rules(u, u.get_special_rules()),   # a skirmish aura's grant ends with its bearer
		"tough": maxi(CoreActivation.rules_core().rules_unit_rating(AiEv.rules_view(u, false), "Tough"), 1),
		"caster_value": u.get_caster_value(),
		"item_grants": _granted_rules(u),
		"attached_hero_rules": _attached_hero_rules(u),
		"shooting_range_bonus": CoreActivation.boardless_range_bonus_in(u),
	}.merged(_bearer_rows(u))


## From rules epoch 199: who of the unit bears an aura or an item, the unit first (`losses::Row`), so a rule ends with its bearer at once.
static func _bearer_rows(u: GameUnit) -> Dictionary:
	var rows := [] if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_199_MARK_GRANTS or u.is_attached() else AuraPicks._members(u, true)
	if rows.all(func(row: Array) -> bool: return row[2].is_empty() and row[3].is_empty()):
		return {}
	for i in rows.size():
		rows[i].push_front(([u] + u.get_attached_heroes())[i].unit_id)
	return {"joined": rows}


## Flattened item-granted rule names, in the iteration order rules_registry.gd:167
## walks them (`item_grants.values()` then each list in order).
static func _granted_rules(u: GameUnit) -> Array:
	return AuraPicks.item_rules(u)


## Special rules of every ALIVE attached hero — the quantifier the core's ev_rule_on_all
## (ai_ev.gd:79-83) evaluates before it lets a unit-wide rule fire.
static func _attached_hero_rules(u: GameUnit) -> Array:
	var out: Array = []
	for h in u.get_attached_heroes():
		var hero := h as GameUnit
		if hero != null and hero.get_alive_count() > 0:
			out.append(AuraPicks.kept_rules(hero))
	return out

