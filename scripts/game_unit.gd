class_name GameUnit
extends RefCounted
## System-agnostic wrapper for a unit.
## Can wrap OPR units or generic miniatures.
## Provides a unified interface regardless of source.

# ===== Source Data =====

## Original data from import (OPRUnit or generic Dictionary)
var source_data: Variant = null

## Source type identifier: "opr", "generic" (old saves may carry retired types — treated as generic)
var source_type: String = "generic"

## Unique identifier for this unit (for multiplayer sync and save/load)
var unit_id: String = ""

# ===== Model-Level Data =====

## All models belonging to this unit
var models: Array[ModelInstance] = []

# ===== Unit-Level Properties =====
## Extracted from import, example:
## {
##   "name": "Saurian Warriors",
##   "size": 20,
##   "quality": 4,
##   "defense": 4,
##   "cost": 200,
##   "special_rules": ["Tough(3)", "Primal", "Fearless"],
##   "attached_heroes": [],       # Heroes that are "Joined to:" this unit
##   "attached_to": null,         # Unit this hero is "Joined to:"
## }
var unit_properties: Dictionary = {}

## The marks of the round among them: what the unit has done, or what has been rolled or picked for it, in the round they name. They cross
## the wire (`NetworkManager.is_syncable_unit_property`), and Sort Table wipes them.
const ROUND_MARKS: PackedStringArray = [
	"ambush_arrived_round",         # the round a unit arrived from Ambush / Reinforcement (int): the seize lock and the arrival bonuses read it
	"moved_round",                  # the round the unit last moved (int): Entrenched / Artillery read the TARGET's stamp
	"act_moved_round",              # the round the unit last moved in its OWN activation (int): the 3.6.1 not-moved rules read it
	"ravage_round", "regenerative_strength_round", "mind_control_moved_round", "dash_round", "delayed_action_round",   # the round of its last use (int; once per round)
	"reckless_ap_round", "reckless_backfire_round",   # Reckless Piercing: the round its weapons carry AP(+1), and the round enemies carry AP(+1) against it (int)
	"retreating_strike_round",      # The round this unit spent Retreating Strike (int)
	"hit_and_run_round", "strafe_round", "shot_round", "fought_round",
	"fired_round",                  # the round in which this member of a joined unit fired (int): his own step after a shot
	"coordinate_bearer",            # the unit_id of the unit that handed on: its undo takes the mark back, after a load or a rejoin too
	"activated_via_coordinate", "disembarked_round", "exit_move_round", "reanimated_round", "activation_started_round",
	"morale_owed",                  # [round, models, wounds, seat] before the first wounds of `seat`'s open action (CoreActivation.settle_cut)
	"spawn_offered_round", "versatile_pick", "versatile_pick_round",
	"spotted_round", "vs_mark_round", "piercing_spot_round", "reckless_rolled_round",
	"start_landing",                # an Ethereal landing as the activation began, {round, from: [x, z], to: [x, z], who: [unit id]}: the two ends of its jump, in metres; who = which of a joined unit
	"bounding_roll",                # {round, in, rule}: the inches rolled at the unit's activation start this round (in: a number, or {unit id: inches})
	"dangerous_morale_pending",     # M16: {round, before: [alive, wounds], own} for the deferred Dangerous-wound morale
	"dangerous_morale_taken",       # M16: the round the activation's final Dangerous-wound morale was taken (int)
	"reinforcement_due_round",      # the round a sacrificed unit's copy is due (int; null = kept)
]
## What Sort Table leaves on a unit: its army list, and what its player chose in the deployment, for nobody asks for that again. Every other mark
## belongs to the battle and goes (`reset_to_import_state`), also one that is new and that nobody has listed.
const KEPT_BY_A_SORT: PackedStringArray = [
	"name", "custom_name", "display_suffix", "lesson_tag", "size", "quality", "defense", "cost", "special_rules", "rule_descriptions", "item_grants",
	"mount_name", "game_system", "faction_folder", "regiment_mode", "frontage", "player_id", "attached_heroes", "attached_to",
	"base_size_round", "base_size_square", "base_is_oval", "base_is_square", "base_width_mm", "base_depth_mm", "base_from_tough", "base_stock_tough",
	"origin", "origin_round", "recycled",   # a unit that a rule has made
	"command_picks", "aura_picks", "aura_picks_fixed", "aura_granted",
	"ambush_reserve", "waits_off_table", "mission_reserve", "vanguard_from",
]
const SPELL_GRANT := " (spell)"   # behind a rule that a spell lends the unit, among its `special_rules`

# ===== Activation State =====

## Whether this unit has activated this round
var is_activated: bool = false

## Which round this unit activated in
var activation_round: int = 0

# ===== Status Tokens =====

## Whether this unit is fatigued (unit-wide status)
var is_fatigued: bool = false

## Whether this unit is shaken (unit-wide status)
var is_shaken: bool = false

# ===== Caster Points =====

## Maximum caster points cap (OPR rule)
const CASTER_POINTS_CAP: int = 6
## Caster Group table state: the durable bearer sentinel. A bearer is the model's durable `ModelInstance.model_index`,
## never a live slot; -1 means "no choice stored" (the core's ranked default stands).
const CASTER_BEARER_UNSET: int = -1

## Current available caster points
var casts_current: int = 0

## Points granted per round from Caster(X)
var casts_per_round: int = 0

## The accumulator tokens of a model with Caster(X) AND Spell Accumulator(X), as a payer of its own (key "<unit_id>+", the
## rules core's name for it): only other friendly units' casters spend them. null for every other unit.
var pool: GameUnit = null


# ===== Model Access Methods =====

## Gets a model by index (0-based).
func get_model(index: int) -> ModelInstance:
	if index >= 0 and index < models.size():
		return models[index]
	return null


## Finds the ModelInstance for a given Node3D.
func get_model_for_node(node: Node3D) -> ModelInstance:
	for model in models:
		if model.node == node:
			return model
	return null


## Gets all models that are still alive.
func get_alive_models() -> Array[ModelInstance]:
	var alive: Array[ModelInstance] = []
	for model in models:
		if model.is_alive:
			alive.append(model)
	return alive


## Gets all alive models of this unit PLUS those of any joined Heroes.
## Used where a joined Hero should be treated as part of the unit (boundary,
## unit card). Returns just get_alive_models() for units with no attached heroes.
func get_alive_models_with_attached() -> Array[ModelInstance]:
	var result: Array[ModelInstance] = get_alive_models()
	for hero in get_attached_heroes():
		if hero is GameUnit:
			result.append_array(hero.get_alive_models())
	return result


## A casualty shifts the live slot, never the number printed on the model card.
func live_speed_marks(numbers: Array) -> Array:
	var marks: Array = []
	var raw: Variant = unit_properties.get("speed_debuff")
	if not raw is Array:
		return marks
	for pick in raw:
		if pick is Array and pick.size() == 2:
			var slot := numbers.find(int(pick[1]))
			if slot >= 0:
				marks.append([slot, int(pick[1])])
	return marks


## Gets the count of alive models.
func get_alive_count() -> int:
	var count = 0
	for model in models:
		if model.is_alive:
			count += 1
	return count


## Checks if all models are dead.
func is_destroyed() -> bool:
	return get_alive_count() == 0


# ===== Special-Equipment Detection =====

## Extracts a weapon's display name from an OPRWeapon object or a Dictionary.
static func _weapon_name_of(weapon: Variant) -> String:
	if weapon is Dictionary:
		return str(weapon.get("name", ""))
	if weapon is Object and "name" in weapon:
		return str(weapon.name)
	return ""


## The distinct equipment/weapon names a model carries (weapons first, then
## equipment), de-duplicated and order-preserving.
func _model_loadout_names(model: ModelInstance) -> Array[String]:
	var names: Array[String] = []
	var seen: Dictionary = {}
	for weapon in model.get_weapons():
		var wname := _weapon_name_of(weapon)
		if not wname.is_empty() and not seen.has(wname):
			seen[wname] = true
			names.append(wname)
	for equip in model.get_equipment():
		var ename := str(equip)
		if not ename.is_empty() and not seen.has(ename):
			seen[ename] = true
			names.append(ename)
	return names


## Counts how many models carry each distinct weapon/equipment name.
func _loadout_carrier_counts() -> Dictionary:
	var carriers: Dictionary = {}
	for model in models:
		for item_name in _model_loadout_names(model):
			carriers[item_name] = carriers.get(item_name, 0) + 1
	return carriers


## Returns a model's SPECIAL loadout: every piece of non-weapon EQUIPMENT it carries,
## plus the WEAPONS carried by only a strict MINORITY of the unit (carriers * 2 <= unit
## size). The minority test exists to keep a base weapon whose count was merely reduced
## by a swap (e.g. 9-of-10) off the ring — a weapons-only concern. Equipment only ever
## reaches a model as a BOUGHT upgrade (a subset loadout item), so it is always special;
## gating it by the same minority test hid a 3-of-5 Spotting Laser from its carriers
## (NML-969). Order/dedup preserved (weapons first, then equipment). Single-model units
## return [].
func get_special_equipment_names(model: ModelInstance) -> Array[String]:
	var result: Array[String] = []
	var n := models.size()
	if n <= 1:
		return result

	var is_equipment: Dictionary = {}
	for e in model.get_equipment():
		is_equipment[str(e)] = true
	var carriers := _loadout_carrier_counts()
	for item_name in _model_loadout_names(model):
		if is_equipment.has(item_name) or carriers.get(item_name, 0) * 2 <= n:
			result.append(item_name)
	return result


# ===== Unit-Level Properties Access =====

## Gets the unit name.
func get_name() -> String:
	var custom_name = unit_properties.get("custom_name", "")
	if not custom_name.is_empty():
		return custom_name
	return unit_properties.get("name", "Unknown Unit")


## Gets the unit size (number of models).
func get_size() -> int:
	return unit_properties.get("size", models.size())


## Gets the quality value (for OPR).
func get_quality() -> int:
	return unit_properties.get("quality", 0)


## Gets the defense value (for OPR).
func get_defense() -> int:
	return unit_properties.get("defense", 0)


## Gets the point cost.
func get_cost() -> int:
	return unit_properties.get("cost", 0)


## Gets all special rules for this unit.
func get_special_rules() -> Array:
	return unit_properties.get("special_rules", [])


## Whether the rule string `candidate` names `rule` — NML-1112, the single truth for every
## special-rule lookup. A match is the EXACT name, or the name followed by a parenthesised
## qualifier: the rating form "Tough(3)" and the " (spell)" grant mark of main.gd. A bare prefix
## is NOT a match, so "Fearless" is not "Fear", "Ambush Beacon" is not "Ambush" and
## "Caster Group" is not "Caster" — each of those is a rule of its own.
static func rule_name_matches(candidate: String, rule: String) -> bool:
	var s := candidate.strip_edges()
	if s == rule:
		return true
	return s.begins_with(rule) and s.substr(rule.length()).strip_edges().begins_with("(")


## Checks if this unit has a specific special rule (exact name or its parametrised form).
func has_special_rule(rule: String) -> bool:
	var rules = get_special_rules()
	for r in rules:
		if r is String and rule_name_matches(r, rule):
			return true
		elif r is Dictionary and rule_name_matches(str(r.get("name", "")), rule):
			return true
	return false


## Checks if this unit is a hero. Rules 3.6 named heroes carry "Unique Hero" in place of "Hero", and it
## counts as Hero for every purpose (join, hero morale, solo sims); the core's twin is unit.rs `is_hero`.
func is_hero() -> bool:
	return has_special_rule("Hero") or has_special_rule("Unique Hero")


# ===== Hero Attachment =====

## Gets heroes attached to this unit: live GameUnits. A save load or network restore parks their unit_id Strings here (all
## of them, as in get_attached_to) until SaveManager resolves them; a String is no Hero, so until then there is none.
func get_attached_heroes() -> Array:
	var heroes: Array = unit_properties.get("attached_heroes", [])
	return [] if not heroes.is_empty() and heroes[0] is String else heroes


## Gets the unit this hero is attached to: a live GameUnit, or null. A save load or network restore parks the host's
## unit_id String here ("" = not joined) until SaveManager._restore_hero_attachments_after_load resolves it, and the
## spawned models draw their tokens in between; that String is not a join (it reached a GameUnit variable in
## RadialMenuController._hero_marker_suppressed on every save load).
func get_attached_to() -> Variant:
	var host = unit_properties.get("attached_to", null)
	return host if host is GameUnit else null


## Checks if this unit has attached heroes.
func has_attached_heroes() -> bool:
	return not get_attached_heroes().is_empty()


## Checks if this hero is attached to another unit.
func is_attached() -> bool:
	return get_attached_to() != null


# ===== Activation =====

## Activates this unit for the current round. `via_coordinate` stamps the Coordinate hand-off
## marker (Coordinate: an activated-by-Coordinate unit cannot use it again) —
## see mark_activated_via_coordinate() for why the stamp may also land BEFORE the activation.
func activate(round_number: int, via_coordinate: bool = false) -> void:
	is_activated = true
	activation_round = round_number
	unit_properties.erase("exit_move_round")   # the exit counted for this activation only (Second Wind moves again)
	if via_coordinate:
		mark_activated_via_coordinate()

	# Attached heroes activate together
	for hero in get_attached_heroes():
		if hero is GameUnit:
			hero.unit_properties.erase("exit_move_round")   # they got out with the unit (every member is stamped)
			hero.is_activated = true
			hero.activation_round = round_number


## Coordinate (army-book upgrade): this unit's next activation IS the hand-off from another unit's
## Coordinate, so it may not hand off again ("May not be used if this unit was activated via
## Coordinate"). The stamp is set at HAND-OFF time, not at activation time, because the two sides
## reach the activation differently: the AI activates the receiver immediately inside the same
## beat, while a human receiver activates later by their own click. One marker, one truth; the
## round reset clears it.
func mark_activated_via_coordinate() -> void:
	unit_properties["activated_via_coordinate"] = true


## Whether this unit's current activation came from another unit's Coordinate (chain guard).
func was_activated_via_coordinate() -> bool:
	return bool(unit_properties.get("activated_via_coordinate", false))


## The exact inverse of activate(), attached heroes included. It lives next to activate() on purpose:
## an undo that clears LESS than activate() set leaves a unit half-spent. That is exactly what
## happened — the deployment gate's refused activation cleared only the host's flag, so a joined hero
## stayed marked and the unit entered round 1 already spent. Caught by the e2e gate test, not by any
## unit test, because only the real flow joins a hero.
func deactivate() -> void:
	is_activated = false
	activation_round = 0
	unit_properties.erase("activated_via_coordinate")   # the inverse of activate(via_coordinate)
	for hero in get_attached_heroes():
		if hero is GameUnit:
			hero.is_activated = false
			hero.activation_round = 0


## Takes the activation state another table states for this unit, attached heroes included: they act with it (activate())
## and are taken back with it (deactivate()). The host counts a hero as a unit of its own when it looks for the round's end.
func take_activation(activated: bool, round_number: int) -> void:
	if not activated and round_number == 0:
		deactivate()
		return
	for unit in [self] + get_attached_heroes():
		if unit is GameUnit:
			if activated:
				unit.unit_properties.erase("exit_move_round")   # as activate() does at the table that acts
			unit.is_activated = activated
			unit.activation_round = round_number


## Resets activation state for a new round. The Coordinate hand-off marker is a PER-ROUND stamp
## (a unit coordinated in round 2 may hand off again in round 3), so it dies with the round.
func reset_activation() -> void:
	is_activated = false
	unit_properties.erase("activated_via_coordinate")


## Whether a rule put this unit on the table during the battle (Reinforcement, Split, Spawn, the copy of a mission): it stands in no army list.
func made_by_a_rule() -> bool:
	return str(unit_properties.get("origin", "")) != ""


## Whether a mark of the round (`ROUND_MARKS`) that was written or wiped in round `told_in` counts here: not after a later round has written or
## wiped it. Asked at every table where the mark goes out or comes in, so the unit knows the round of each; a Sort Table forgets them with the rest.
func takes_mark(key: String, told_in: int) -> bool:
	if told_in < 0 or not ROUND_MARKS.has(key):
		return true
	var since: Dictionary = get_meta("marks_since", {})
	if told_in < since.get(key, told_in):
		return false
	since[key] = told_in
	set_meta("marks_since", since)
	return true


## Resets unit status, wounds, markers and model visibility to import state.
## Used by Sort Table. Note: model positions/rotations are NOT changed here -
## the caller animates models back to their import positions (see
## ObjectManager.sort_table) so the movement can be watched on the table.
func reset_to_import_state() -> void:
	# Reset unit-level status
	is_activated = false
	is_fatigued = false
	is_shaken = false
	activation_round = 0
	if unit_properties.get("ambush_redeploy_used", false):
		unit_properties.erase("ambush_reserve")   # the rule took it off the table in the battle, its player did not in the deployment
		unit_properties.erase("waits_off_table")
	for mark: String in unit_properties.keys():
		if not KEPT_BY_A_SORT.has(mark):
			unit_properties.erase(mark)
	for mark: StringName in get_meta_list():
		remove_meta(mark)   # what the battle wrote on the object itself; no save keeps it either
	unit_properties["special_rules"] = get_special_rules().filter(func(rule: Variant) -> bool: return not str(rule).ends_with(SPELL_GRANT))

	# Reset each model
	for model in models:
		# Reset wounds
		model.reset_wounds()

		# Clear markers
		model.clear_markers()

		# Revive hidden/removed models so they animate back into formation
		if model.node and is_instance_valid(model.node):
			model.node.visible = true
			model.node.set_meta("deleted", false)
	initialize_caster_points()   # last, and as at the import: a Caster Group's income counts its living models


# ===== Caster Points Methods =====

## The stored Caster Group pick `[model_index, locked]`: the owner's choice (a durable model index) and the first cast
## die's lock; `[-1, false]` when no pick is stored.
func caster_group_pick() -> Array:
	var pick: Variant = unit_properties.get("caster_pick")
	if pick is Array and (pick as Array).size() == 2:
		return [int(pick[0]), bool(pick[1])]
	return [CASTER_BEARER_UNSET, false]


## The durable bearer model index: >= 0 a model, -1 no choice stored (the core default stands).
func caster_group_bearer() -> int:
	return int(caster_group_pick()[0])


## Whether this group's first cast attempt has locked its bearer.
func caster_group_committed() -> bool:
	return bool(caster_group_pick()[1])


## Checks if this unit has the Caster special rule.
func is_caster() -> bool:
	# NML-216 wave B: Caster Group makes the unit a caster too ("pick one model with this
	# rule to have Caster(X)" — in our unit-level token model the unit carries the pool).
	return AuraPicks.has_rule(self, "Caster", false) or AuraPicks.has_rule(self, "Caster Group", false)


## The rules core's answer whether this unit is a Caster Group unit at the current rules epoch (`gf`, `aof` or `aofr`).
func caster_group_eligible() -> bool:
	return CoreActivation.rules_core().caster_group_eligible(AiEv.rules_view(self, false), AiActRecorder.rules_epoch)


## The rules core's answer for this unit's spell tokens (`NmlCore.caster_tokens`, Caster(X) / Caster Group / Spell
## Accumulator(X)): {value: Caster rating, income: tokens per round and at the start, group: a Caster Group, refill:
## the tokens after the round start's refill}. The table holds the numbers; the core decides them.
func _caster_tokens() -> Dictionary:
	return CoreActivation.rules_core().caster_tokens(AiEv.rules_view(self, false), casts_current, casts_per_round, AiActRecorder.rules_epoch)


## The unit's Caster rating (0 = no caster), the rules core's number.
func get_caster_value() -> int:
	return int(_caster_tokens()["value"])


## The unit's spell tokens per round and at the start (0 = no caster), the rules core's number.
func get_caster_income() -> int:
	return int(_caster_tokens()["income"])


## Initializes caster points based on Caster(X) rule.
## Should be called when unit is created or game starts.
func initialize_caster_points() -> void:
	casts_per_round = get_caster_income()
	if casts_per_round > 0:
		casts_current = casts_per_round
	_open_pool(-1)


## Opens the second pool when the rules core gives this unit one (`NmlCore.caster_tokens`: lends). `held` < 0: a full round's income.
## Asked with the rules as bought: a game saved after the caster model fell still has both pools.
func _open_pool(held: int) -> void:
	var bought := AiEv.rules_view(self, false).merged({"special_rules": get_special_rules()}, true)
	var income := int(CoreActivation.rules_core().caster_tokens(bought, 0, 0, AiActRecorder.rules_epoch)["lends"])
	if income > 0:
		pool = GameUnit.from_dict({"unit_id": unit_id + "+", "unit_properties": {"name": get_name()},
			"casts_per_round": income, "casts_current": income if held < 0 else held})


## Whether this unit has a second pool and the model that lends from it stands.
func lends_tokens() -> bool:
	return pool != null and AuraPicks.has_rule(self, "Spell Accumulator", false)


## The round-start refill, the rules core's number: a Caster Group resets to its living models, any other caster adds
## its income up to 6, unless the model that carried the rule has fallen.
func add_round_caster_points() -> void:
	var t := _caster_tokens()
	if bool(t["group"]):
		casts_per_round = int(t["income"])
	if (int(t["value"]) > 0 or AuraPicks.gone_rules(self).is_empty()) and (pool == null or is_caster()):
		casts_current = int(t["refill"])
	if lends_tokens():
		pool.add_round_caster_points()
	# Rules-must-log (DAT-16a): the refill is a rule effect, so it names the rule and the new
	# token count. GameUnit is a RefCounted, so it writes through the live collector.
	if bool(t["group"]) and BattleLog.live != null and casts_current > 0:
		BattleLog.live.log_event(BattleLog.Category.GENERAL,
			"Caster Group: %s refills to %d spell token(s)" % [get_name(), casts_current])


## Spends caster points. Returns true if successful, false if not enough points.
func spend_caster_points(amount: int) -> bool:
	if casts_current >= amount:
		casts_current -= amount
		return true
	return false


## Resets caster points to the per-round value (for game reset). From the Caster Group epoch an eligible group
## is also bounded by the core's income, so an older stored income cannot refill the pool above its cap.
func reset_caster_points() -> void:
	if caster_group_eligible():
		casts_current = mini(casts_per_round, get_caster_income())
	else:
		casts_current = casts_per_round
	_open_pool(-1)


## Takes over a saved or joined Caster Group at the Caster Group epoch: an old pool above the cap or income
## above the core's income is cut once, smaller values stay, and only a lost excess is reported.
func _adopt_caster_points() -> void:
	if not caster_group_eligible():
		return
	var was := casts_current
	casts_per_round = mini(casts_per_round, get_caster_income())
	casts_current = mini(casts_current, CASTER_POINTS_CAP)
	if was > casts_current and BattleLog.live != null:
		BattleLog.live.log_event(BattleLog.Category.GENERAL,
			"Caster Group: %s - %d spell token(s) above the cap are lost (%d to %d)" % [
				get_name(), was - casts_current, was, casts_current])


## Sets caster points to a specific value (for manual adjustment).
func set_caster_points(value: int) -> void:
	casts_current = clampi(value, 0, CASTER_POINTS_CAP)


# ===== Markers (Unit-Level) =====

## Adds a marker to all models.
func add_marker_to_all(marker_name: String) -> void:
	for model in models:
		model.add_marker(marker_name)


## Removes a marker from all models.
func remove_marker_from_all(marker_name: String) -> void:
	for model in models:
		model.remove_marker(marker_name)


## Sets a counter marker's value on all models (keeps the unit-wide token in sync).
func set_marker_value_on_all(marker_name: String, value: int) -> void:
	for model in models:
		model.set_marker_value(marker_name, value)


## Gets a counter marker's value (read from the first model as representative).
func get_marker_value(marker_name: String) -> int:
	if models.is_empty():
		return 0
	return models[0].get_marker_value(marker_name)


# ===== Serialization =====

## Returns a dictionary representation for saving.
func to_dict() -> Dictionary:
	# attached_to / attached_heroes hold GameUnit refs, which are not JSON-
	# serializable. Store their unit_ids instead so attachment can be rebuilt
	# after load (see SaveManager._restore_hero_attachments_after_load).
	var props := unit_properties.duplicate(true)
	if props.has("speed_debuff"):
		var numbers := get_alive_models().map(func(m: ModelInstance): return m.model_index + 1)
		props.speed_debuff = live_speed_marks(numbers)
	var attached_to = props.get("attached_to")
	props["attached_to"] = attached_to.unit_id if attached_to is GameUnit else (attached_to if attached_to is String else "")
	var hero_ids: Array = []
	for hero in props.get("attached_heroes", []):
		if hero is GameUnit:
			hero_ids.append(hero.unit_id)
		elif hero is String:
			hero_ids.append(hero)
	props["attached_heroes"] = hero_ids

	var data = {
		"unit_id": unit_id,
		"source_type": source_type,
		"unit_properties": props,
		"is_activated": is_activated,
		"activation_round": activation_round,
		"is_fatigued": is_fatigued,
		"is_shaken": is_shaken,
		"casts_current": casts_current,
		"casts_per_round": casts_per_round,
		"lends": pool.casts_current if pool != null else 0,
		"models": []
	}

	# OPR units carry a derived OPRUnit profile in source_data (the full weapon / equipment / base
	# info the unit card shows). It is an object, not JSON-serializable, so serialize its display
	# fields — otherwise a peer's card falls back to model 0's basic weapons and loses the special
	# loadout (issue #73). Both the per-army broadcast and the join snapshot funnel through here.
	if source_type == "opr" and source_data is OPRApiClient.OPRUnit:
		data["source_data"] = (source_data as OPRApiClient.OPRUnit).to_dict()
		if unit_properties.get("game_system", "") == "aofr":
			# Preserve the block's identity in the board digest after sync or load.
			data["source_data"]["selection_id"] = source_data.selection_id

	for model in models:
		data.models.append(model.to_dict())

	return data


## Creates a GameUnit from a dictionary (for loading).
## Note: source_data and node references must be restored separately.
static func from_dict(data: Dictionary) -> GameUnit:
	var unit = GameUnit.new()
	unit.unit_id = data.get("unit_id", "")
	unit.source_type = data.get("source_type", "generic")
	# Restore the OPR display profile so a synced/loaded unit's card shows the full loadout (#73);
	# absent for old saves / non-OPR units, in which case source_data stays null (card uses the
	# leaner per-model fallback, exactly as before).
	if unit.source_type == "opr" and data.get("source_data") is Dictionary:
		unit.source_data = OPRApiClient.OPRUnit.from_dict(data["source_data"])
	unit.unit_properties = data.get("unit_properties", {}).duplicate(true)
	# OPRUnit.to_dict carries the loadout only; name, size, points and the Quality/Defense statline live
	# in unit_properties (EquipmentDistributor.create_from_opr_unit). Put them back, or the restored
	# profile reads the class defaults — the hover tooltip showed Q4+/D4+ and no name for a Q3+/D3+ unit.
	if unit.source_data is OPRApiClient.OPRUnit:
		var profile := unit.source_data as OPRApiClient.OPRUnit
		var props: Dictionary = unit.unit_properties
		if props.get("game_system", "") == "aofr":
			profile.selection_id = str(data["source_data"].get("selection_id", ""))
		profile.name = str(props.get("name", profile.name))
		profile.custom_name = str(props.get("custom_name", profile.custom_name))
		profile.size = int(props.get("size", profile.size))
		profile.cost = int(props.get("cost", profile.cost))
		profile.quality = int(props.get("quality", profile.quality))
		profile.defense = int(props.get("defense", profile.defense))
		if props.get("item_grants") is Dictionary:
			profile.item_grants = (props["item_grants"] as Dictionary).duplicate(true)
	unit.is_activated = data.get("is_activated", false)
	unit.activation_round = data.get("activation_round", 0)
	unit.is_fatigued = data.get("is_fatigued", false)
	unit.is_shaken = data.get("is_shaken", false)
	unit.casts_current = data.get("casts_current", 0)
	unit.casts_per_round = data.get("casts_per_round", 0)

	var saved_models = data.get("models", [])
	for model_data in saved_models:
		var model = ModelInstance.from_dict(model_data)
		model.unit = unit
		unit.models.append(model)

	# Initialize caster points for old saves that don't have them
	if unit.casts_per_round == 0 and unit.casts_current == 0:
		unit.initialize_caster_points()
	unit._adopt_caster_points()
	unit._open_pool(int(data.get("lends", -1)))

	return unit


## Generates a unique ID for this unit.
static func generate_unit_id() -> String:
	return str(Time.get_unix_time_from_system()) + "_" + str(randi())
