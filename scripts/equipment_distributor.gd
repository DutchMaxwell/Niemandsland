class_name EquipmentDistributor
extends RefCounted
## Distributes equipment from API data to ModelInstances.
## Uses only the API data structure - no hardcoded roles or equipment names.

# ===== Main Distribution Method =====

## Distributes loadout and special rules to all models in a GameUnit.
## @param game_unit: The GameUnit to populate
## @param loadout: Array of weapon/equipment items from API
## @param special_rules: Array of special rules from API (can be strings or dicts)
static func distribute(game_unit: GameUnit, loadout: Array, special_rules: Array, system: String = "") -> void:
	var unit_size = game_unit.models.size()
	if unit_size == 0:
		return

	# Step 1: Set the BASE Tough(X) wounds shared by the whole squad.
	# OPR Core Rules — Tough(X): "models with this rule are only killed once they have
	# taken X or more wounds." Tough is a PER-MODEL stat, not a unit-wide one. The unit's
	# special_rules carry the squad's base value; an upgraded model (weapon-team / special
	# weapon / joined model) overrides this with its own elevated Tough in Step 3b. Without
	# that split, a single upgraded model's Tough would wrongly buff every base model.
	var base_wounds = _parse_tough_rating(special_rules)
	for model in game_unit.models:
		model.wounds_max = base_wounds
		model.wounds_current = base_wounds
		model.properties["tough"] = base_wounds

	# Step 2: Copy special rules to ALL models
	# API gives unit-wide rules, not model-specific
	var rule_strings = _normalize_rules(special_rules)
	for model in game_unit.models:
		model.properties["special_rules"] = rule_strings.duplicate()

	# Step 3: Distribute weapons AND tools/equipment by count.
	# - Universal entries (count >= unit_size) go on ALL models.
	# - Limited entries (count < unit_size) fill DISTINCT models via a sequential
	#   cursor instead of all stacking on model 0. So a special weapon (e.g. a Flamer,
	#   count 1) lands on the model the base weapon's reduced count never reached -
	#   i.e. it REPLACES the base there; an add-on on a full-count base still stacks.
	#   A subset tool (e.g. a 1-of-10 "Synaptic Relay") lands on one model the same way.
	# Weapons go to the model's weapon list, non-weapon items (attacks == 0) to its
	# equipment list, so the base ring can label per-model specials.
	var universal: Array = []
	var limited: Array = []
	for item in loadout:
		if _get_count(item, unit_size) >= unit_size:
			universal.append(item)
		else:
			limited.append(item)

	for item in universal:
		for model in game_unit.models:
			_add_loadout_item_to_model(model, item)
			_apply_item_tough_to_model(model, item)

	# Limited items: slot-grouped per-model assignment (see _assign_limited_to_models). Shared with
	# per_model_toughs() so a weapon-team model's enlarged base + its special-weapon ring agree.
	for a in _assign_limited_to_models(limited, unit_size, system):
		var model: ModelInstance = game_unit.models[a["model"]]
		_add_loadout_item_to_model(model, a["item"])
		_apply_item_tough_to_model(model, a["item"])


## The slot a loadout item occupies for per-model distribution: ranged / melee / equipment get
## SEPARATE cursors so a leader model keeps its distinct ranged + melee weapons together.
static func _loadout_slot_key(item: Dictionary) -> String:
	var target: String = item.get("replacement_target", "")
	if not target.is_empty():
		return "replace:" + target
	var replacement: String = item.get("replacement_slot", "")
	if replacement in ["melee", "ranged"]:
		return replacement
	if int(item.get("attacks", 0)) <= 0:
		return "equip"
	return "ranged" if int(item.get("range", 0)) > 0 else "melee"


## The (item, model-index) assignment for LIMITED (count < size) loadout items: grouped by SLOT
## (ranged / melee / equipment), each slot filled from its OWN cursor at 0 with base (high-count)
## weapons first, so a leader model's distinct ranged + melee weapons land on the SAME model.
## SINGLE SOURCE OF TRUTH for both distribute() (weapons) AND per_model_toughs() (base sizing) —
## they MUST agree, else a weapon-team model's enlarged base and its special-weapon ring split
## onto different models. Universal across units/factions. Returns Array of { "item", "model" }.
static func _assign_limited_to_models(limited: Array, unit_size: int, system: String = "") -> Array:
	var out: Array = []
	var by_slot: Dictionary = {}
	for item in limited:
		var key := _loadout_slot_key(item)
		if not by_slot.has(key):
			by_slot[key] = []
		by_slot[key].append(item)
	for key in by_slot:
		var slot_items: Array = by_slot[key]
		slot_items.sort_custom(func(a, b): return _get_count(a, unit_size) > _get_count(b, unit_size))
		var cursor := 0
		for item in slot_items:
			var count = _get_count(item, unit_size)
			for _k in range(count):
				if cursor >= unit_size:
					cursor = 0  # safety wrap if a slot's counts exceed the unit size
				out.append({"item": item, "model": cursor})
				cursor += 1
	if system != "aofr" or unit_size <= 1:
		return out
	var order := _aofr_model_order(unit_size, out)
	if order.is_empty():
		return out
	var remap: Dictionary = {}
	for i in range(order.size()):
		remap[int(order[i])] = i
	for a in out:
		a["model"] = int(remap.get(int(a["model"]), int(a["model"])))
	return out


## AoF: Regiments start order (RG-17c): command group first, then models carrying another
## weapon than the unit's own (the weapon set most models carry; a tie goes to the list's
## first model), then the rest; stable inside each group. Who carries what does not change.
static func _aofr_model_order(unit_size: int, assignments: Array) -> Array:
	var weapon_sets: Array = []
	for _i in range(unit_size):
		weapon_sets.append({})
	var command: Dictionary = {}
	for a in assignments:
		var model := int(a["model"])
		var item: Variant = a["item"]
		for name in _weapon_names_of_item(item):
			(weapon_sets[model] as Dictionary)[name] = true
		if item is Dictionary and bool(item.get("command_group", false)):
			command[model] = true
	var keys: Array = []
	var counts: Dictionary = {}
	for i in range(unit_size):
		var names: Array = (weapon_sets[i] as Dictionary).keys()
		names.sort()
		var key := ""
		for name in names:
			key += str(name) + "\u001f"
		keys.append(key)
		counts[key] = int(counts.get(key, 0)) + 1
	var best_count := 0
	var own_key := ""
	for i in range(unit_size):
		var count := int(counts.get(keys[i], 0))
		if count > best_count:
			best_count = count
			own_key = str(keys[i])
	var groups: Array = [[], [], []]
	for i in range(unit_size):
		var group := 2
		if command.has(i):
			group = 0
		elif str(keys[i]) != own_key:
			group = 1
		(groups[group] as Array).append(i)
	var order: Array = []
	for group in groups:
		order.append_array(group)
	return order


static func _weapon_names_of_item(item: Variant) -> Array:
	var names: Array = []
	if _get_attacks(item) > 0:
		var name := ""
		if item is Dictionary:
			name = str(item.get("name", item.get("label", "")))
		elif "name" in item:
			name = str(item.name)
		name = name.strip_edges()
		if not name.is_empty():
			names.append(name)
		return names
	if item is Dictionary:
		for field in ["weapons", "item_weapons"]:
			var profiles: Variant = item.get(field, [])
			if profiles is Array:
				for profile in profiles:
					if profile is Dictionary:
						var name := str(profile.get("name", profile.get("label", ""))).strip_edges()
						if not name.is_empty():
							names.append(name)
	return names


## Builds the loadout dictionaries (weapons + equipment items) that distribute() walks.
## Shared by create_from_opr_unit AND the spawner, so per-model base sizing can derive the
## SAME per-model Tough distribute() will later apply (one source of truth, no drift).
static func build_loadout(opr_unit: Variant) -> Array:
	var loadout: Array = []
	var replacement_targets: Array = []
	for weapon in opr_unit.weapons:
		if not weapon.replacement_target.is_empty() and weapon.replacement_target not in replacement_targets:
			replacement_targets.append(weapon.replacement_target)
	for weapon in opr_unit.weapons:
		if not weapon.from_item.is_empty():
			continue  # item-granted: carried by their item's entry below (weapons / item_weapons) or, unit-wide, by _carry_item_printed_weapons
		var target: String = weapon.replacement_target
		# A combined half may contain only unchanged base weapons and thus no
		# selected-upgrade metadata. Its target still joins the other half's group.
		var normalized := OPRApiClient._equipment_target_name(weapon.name)
		if target.is_empty() and normalized in replacement_targets:
			target = normalized
		var entry := {
			"name": weapon.name,
			"range": weapon.range_value,
			"attacks": weapon.attacks,
			"count": weapon.count,
			"specialRules": weapon.special_rules.duplicate()
		}
		# Bundle metadata only when present: this dict lands verbatim in the model's weapons.
		if not target.is_empty():
			entry["replacement_target"] = target
		loadout.append(entry)
	for equip_item in opr_unit.equipment_items:
		var entry := {
			"name": equip_item.get("name", ""),
			"attacks": 0,
			"count": equip_item.get("count", 1),
			"specialRules": equip_item.get("rules", [])
		}
		for field in ["item_base", "weapons", "item_weapons", "replacement_slot", "replacement_target", "bundle_only", "command_group"]:
			if equip_item.has(field):
				entry[field] = equip_item[field].duplicate(true) if equip_item[field] is Array else equip_item[field]
		loadout.append(entry)
	return loadout


## Returns the final per-model Tough(X) for EVERY model index (index i = model i), replicating
## distribute()'s universal/limited cursor walk exactly. Lets the spawner pick a per-model base
## BEFORE the GameUnit (and thus model.properties["tough"]) exists. Keep in sync with distribute().
## item_bases receives any explicit base keyed by the same zero-based carrier index.
static func per_model_toughs(unit_size: int, loadout: Array, special_rules: Array, item_bases: Dictionary = {}, system: String = "") -> Array:
	var base_tough := _parse_tough_rating(special_rules)
	var toughs: Array = []
	for _i in range(maxi(0, unit_size)):
		toughs.append(base_tough)
	if unit_size <= 0:
		return toughs
	var universal: Array = []
	var limited: Array = []
	for item in loadout:
		if _get_count(item, unit_size) >= unit_size:
			universal.append(item)
		else:
			limited.append(item)
	for item in universal:
		var it := _parse_tough_rating(_item_special_rules(item))
		for i in range(unit_size):
			toughs[i] = maxi(toughs[i], it)
	# SAME slot-grouped assignment distribute() uses, so the model that gets a weapon-team item's
	# elevated Tough (→ enlarged base) is the SAME model that gets the special weapon (→ its ring).
	for a in _assign_limited_to_models(limited, unit_size, system):
		if a["item"] is Dictionary and a["item"].has("item_base"):
			item_bases[a["model"]] = a["item"]["item_base"]
		var it := _parse_tough_rating(_item_special_rules(a["item"]))
		toughs[a["model"]] = maxi(toughs[a["model"]], it)
	return toughs


## Item names applying to every model. Limited items already ride on their
## assigned model via per_model_labels(), so never spread those across a squad.
static func universal_item_labels(opr_unit: Variant) -> Array:
	var distributed: Dictionary = {}
	for item in opr_unit.equipment_items:
		distributed[str(item.get("name", ""))] = true
	var names: Array = []
	for item_name in opr_unit.item_grants:
		if not distributed.has(str(item_name)):
			names.append(str(item_name))
	return names


## Per-model loadout LABELS (option/weapon names), distributed EXACTLY as per_model_toughs distributes
## Tough — universal items on every model, limited items slot-cursor-assigned — so a model's variant
## slug is derived from the same parts that land on it (I2). Returns an Array (one entry per model) of
## Array[String] labels.
static func per_model_labels(unit_size: int, loadout: Array, system: String = "") -> Array:
	var labels: Array = []
	for _i in range(maxi(0, unit_size)):
		labels.append([])
	if unit_size <= 0:
		return labels
	var universal: Array = []
	var limited: Array = []
	for item in loadout:
		if _get_count(item, unit_size) >= unit_size:
			universal.append(item)
		else:
			limited.append(item)
	for item in universal:
		for i in range(unit_size):
			(labels[i] as Array).append_array(_loadout_labels(item))
	for a in _assign_limited_to_models(limited, unit_size, system):
		(labels[a["model"]] as Array).append_array(_loadout_labels(a["item"]))
	return labels


static func _loadout_labels(item: Dictionary) -> Array:
	var names: Array = [str(item.get("name", ""))]
	for weapon in item.get("weapons", []):
		var name := str(weapon.get("name", ""))
		if not name.is_empty() and name not in names:
			names.append(name)
	return names


# ===== Tough Parsing =====

## Minimum wound count: every model takes at least 1 wound to be killed (OPR core).
const BASE_WOUNDS: int = 1

## Applies a per-model elevated Tough(X) to ONE model when its OWN loadout item
## (a weapon-team / special weapon / joined-model upgrade) grants a higher Tough than
## the squad's base. OPR Core Rules — Tough(X) is a per-model stat, so an upgraded
## model's extra wounds must NOT spill onto the base squad models. Never lowers a model
## below its current (base) value; only the carrier of the item is elevated.
static func _apply_item_tough_to_model(model: ModelInstance, item: Variant) -> void:
	if item is Dictionary and item.has("item_base"):
		model.properties["item_base"] = item["item_base"]
	var item_tough: int = _parse_tough_rating(_item_special_rules(item))
	if item_tough <= model.wounds_max:
		return
	model.wounds_max = item_tough
	model.wounds_current = item_tough
	model.properties["tough"] = item_tough


## Reads a loadout item's own special-rule list (e.g. a weapon's "specialRules" array).
## Returns an empty array when the item carries none.
static func _item_special_rules(item: Variant) -> Array:
	if item is Dictionary:
		var rules: Variant = item.get("specialRules", [])
		return rules if rules is Array else []
	if "specialRules" in item:
		var rules: Variant = item.specialRules
		return rules if rules is Array else []
	return []


## Parses Tough(X) from special rules array.
## Returns the wound count, or 1 if no Tough rule found.
static func _parse_tough_rating(rules: Array) -> int:
	# Take the LARGEST Tough granted, not the first listed: a Tough(3) hero on a Tough(12) mount
	# (dinosaur, large vehicle, ...) must size its base + wounds from Tough 12, not Tough 3.
	var best: int = 0
	for rule in rules:
		var rating: int = 0
		if rule is String:
			var name: String = rule
			# Parse "Tough(3)" format
			if name.begins_with("Tough(") and name.ends_with(")"):
				rating = name.substr(6, name.length() - 7).to_int()
		elif rule is Dictionary:
			if rule.get("name", "") == "Tough":
				rating = int(rule.get("rating", 0))
		if rating > best:
			best = rating
	return best if best > 0 else BASE_WOUNDS  # Default: at least 1 wound to be killed


## Converts special rules to a normalized string array.
static func _normalize_rules(rules: Array) -> Array:
	var result: Array = []
	for rule in rules:
		if rule is String:
			result.append(rule)
		elif rule is Dictionary:
			var name = rule.get("name", "")
			var rating = rule.get("rating", 0)
			if rating > 0:
				result.append("%s(%d)" % [name, rating])
			else:
				result.append(name)
	return result


# ===== Weapon/Equipment Access =====

## Gets the attacks value from a loadout item.
static func _get_attacks(item: Variant) -> int:
	if item is Dictionary:
		return item.get("attacks", 0)
	elif item.has_method("get") or "attacks" in item:
		return item.attacks if "attacks" in item else 0
	return 0


## Gets the count value from a loadout item.
## Returns unit_size if count is not specified (all models have it).
static func _get_count(item: Variant, unit_size: int) -> int:
	var count = 0
	if item is Dictionary:
		count = item.get("count", 0)
	elif "count" in item:
		count = item.count

	# If count is 0 or not specified, assume all models have it
	return count if count > 0 else unit_size


## Gets the name from a loadout item.
static func _get_name(item: Variant) -> String:
	if item is Dictionary:
		return item.get("name", "Unknown")
	elif "name" in item:
		return item.name
	return "Unknown"


# ===== Assignment Methods =====

## Adds a weapon to a model's weapons list.
static func _add_weapon_to_model(model: ModelInstance, weapon: Variant) -> void:
	var weapons = model.properties.get("weapons", [])
	weapons.append(weapon)
	model.properties["weapons"] = weapons


## Routes a loadout entry to the right per-model list: weapons (attacks > 0) to the
## model's weapon list, everything else (tools/equipment) to its equipment list.
static func _add_loadout_item_to_model(model: ModelInstance, item: Variant) -> void:
	if _get_attacks(item) > 0:
		_add_weapon_to_model(model, item)
	else:
		if not (item is Dictionary and item.get("bundle_only", false)):
			_add_equipment_to_model(model, _get_name(item))
		if item is Dictionary:
			for weapon in item.get("weapons", []):
				for _copy in range(maxi(1, int(weapon.get("count", 1)))):
					var profile: Dictionary = weapon.duplicate(true)
					profile["count"] = 1
					_add_weapon_to_model(model, profile)
			for weapon in item.get("item_weapons", []):   # printed once per item (3.6.1 books: 568 of 568): one copy per carrier
				var printed: Dictionary = weapon.duplicate(true)
				printed["count"] = 1
				_add_weapon_to_model(model, printed)


## Adds an equipment/tool name to a model's equipment list (deduped per model).
static func _add_equipment_to_model(model: ModelInstance, equipment_name: String) -> void:
	if equipment_name.is_empty():
		return
	var equip = model.properties.get("equipment", [])
	if equipment_name not in equip:
		equip.append(equipment_name)
	model.properties["equipment"] = equip


# ===== Hero Attachment =====

## Attaches a hero to a target unit.
static func attach_hero_to_unit(hero: GameUnit, target: GameUnit) -> void:
	# Hero remembers target
	hero.unit_properties["attached_to"] = target

	# Target remembers hero
	var heroes = target.unit_properties.get("attached_heroes", [])
	if hero not in heroes:
		heroes.append(hero)
	target.unit_properties["attached_heroes"] = heroes


# ===== Factory Method =====

## Creates a GameUnit with ModelInstances from an OPRUnit object.
## @param opr_unit: OPRApiClient.OPRUnit object
## @param nodes: Array of Node3D for the spawned models
## @param player_id: Player ID for this unit
## @returns: Configured GameUnit
static func create_from_opr_unit(opr_unit: Variant, nodes: Array[Node3D], player_id: int = 1, rule_descriptions: Dictionary = {}) -> GameUnit:
	var game_unit = GameUnit.new()
	game_unit.source_data = opr_unit
	game_unit.source_type = "opr"
	game_unit.unit_id = GameUnit.generate_unit_id()

	# Extract unit-level properties from OPRUnit
	game_unit.unit_properties = {
		"name": opr_unit.name,
		"custom_name": opr_unit.custom_name,
		"size": opr_unit.size,
		"quality": opr_unit.quality,
		"defense": opr_unit.defense,
		"cost": opr_unit.cost,
		"special_rules": opr_unit.special_rules.duplicate(),
		# Descriptions of THIS unit's effective rules (direct + item-granted + free-text-granted),
		# so the movement-reach indicator can parse the Advance/Rush modifier of a movement rule
		# (Swift, Fast, …) even when it's granted indirectly (issue #79).
		"rule_descriptions": _effective_rule_descriptions(opr_unit, rule_descriptions),
		"item_grants": opr_unit.item_grants.duplicate(true),  # item -> granted rules (unit-card cascade)
		"mount_name": opr_unit.mount_name,  # mount/vehicle upgrade -> re-fuzzy-match its GLB on load
		"game_system": opr_unit.game_system,
		"regiment_mode": opr_unit.game_system == "aofr",
		"player_id": player_id,
		"attached_heroes": [],
		"attached_to": null,
	}

	game_unit.unit_properties.merge(opr_unit.base_properties())

	# Create ModelInstances for each node
	for i in range(nodes.size()):
		var model = ModelInstance.new()
		model.unit = game_unit
		model.node = nodes[i]
		model.model_index = i
		game_unit.models.append(model)

		# Set metadata on the node
		nodes[i].set_meta("model_instance", model)
		nodes[i].set_meta("game_unit", game_unit)
		nodes[i].set_meta("model_index", i)

	# Build the loadout (weapons + equipment) and distribute. build_loadout() is shared with the
	# spawner's per-model base sizing, so the carrier model's elevated Tough matches its bigger base.
	var loadout: Array = build_loadout(opr_unit)
	distribute(game_unit, loadout, opr_unit.special_rules, str(opr_unit.game_system))
	_carry_item_printed_weapons(game_unit, opr_unit)

	# Initialize caster points if unit has Caster rule
	game_unit.initialize_caster_points()

	return game_unit


## Weapons printed inside an item the WHOLE unit takes (Army Forge carries them only in the item's "content": a hero's mount, a song,
## the mounts of a squad) ride on every model, one copy each, with the weapon's own rules (Limited included): GF / AoF 3.6.1 army
## books print each such weapon once per item (568 of 568). An item only part of the unit carries has a per-model entry whose
## "weapons" (bundle factions) or "item_weapons" (every other faction) arm its own carriers in distribute(), so it is skipped here,
## like the bundle-swap markers. Two entries of one unit-wide item add nothing twice (one copy per distinct profile).
## After distribute(), so labels, per-model Tough and bases stay as build_loadout derives them.
static func _carry_item_printed_weapons(game_unit: GameUnit, opr_unit: Variant) -> void:
	var per_model: Dictionary = {}   # item name -> true when per-model entries pin it to their own carriers
	for entry in opr_unit.equipment_items:
		per_model[str(entry.get("name", ""))] = true
	var added: Dictionary = {}       # item name + profile -> true once every model carries it
	for weapon in opr_unit.weapons:
		var item_name: String = weapon.from_item
		if item_name.is_empty() or item_name.begins_with("__weapon_bundle__:") or per_model.has(item_name):
			continue
		var profile := {"name": weapon.name, "range": weapon.range_value, "attacks": weapon.attacks,
			"count": 1, "specialRules": weapon.special_rules.duplicate()}
		var key := item_name + "|" + JSON.stringify(profile)
		if added.has(key):
			continue
		added[key] = true
		for model in game_unit.models:
			_add_weapon_to_model(model, profile.duplicate(true))


## The descriptions of the unit's EFFECTIVE rules — direct special rules, item/upgrade-granted
## rules, AND rules named inside another included rule's description (e.g. an ability whose text
## grants "Swift") — keyed by rule base name. This lets the movement-reach indicator pick up a
## modifier even when the rule that carries it is granted indirectly (issue #79). Kept to the
## unit's own effective rules since it rides in unit_properties (and the .nml save).
static func _effective_rule_descriptions(opr_unit: Variant, all_descriptions: Dictionary) -> Dictionary:
	var subset: Dictionary = {}
	if all_descriptions.is_empty():
		return subset
	# Seed the wanted set with the unit's direct rules + any item/upgrade-granted rules.
	var wanted: Dictionary = {}
	for r in opr_unit.special_rules:
		wanted[_rule_base_name(str(r))] = true
	for item_name in opr_unit.item_grants:
		for granted in opr_unit.item_grants[item_name]:
			wanted[_rule_base_name(str(granted))] = true
	# Pull in descriptions, then transitively add any rule NAMED inside an included description
	# (bounded passes; the set only grows). A rule with no description is simply skipped.
	for _pass in range(4):
		var added := false
		for name: String in wanted.keys():
			if not subset.has(name) and all_descriptions.has(name):
				subset[name] = str(all_descriptions[name])
				added = true
		for name: String in subset.keys():
			var desc: String = subset[name]
			for other in all_descriptions.keys():
				var other_name := str(other)
				if not wanted.has(other_name) and _rule_word_in(desc, other_name):
					wanted[other_name] = true
					added = true
		if not added:
			break
	return subset


## A rule's base name without its rating parenthetical: "Swift(3)" -> "Swift".
static func _rule_base_name(rule: String) -> String:
	return rule.split("(")[0].strip_edges()


## Whole-word, case-sensitive search for a rule name inside description text (rule names are
## capitalised, so case-sensitive avoids matching common words). Mirrors OPRArmyManager._word_in.
static func _rule_word_in(haystack: String, needle: String) -> bool:
	if needle.is_empty():
		return false
	var idx: int = haystack.find(needle)
	while idx >= 0:
		var before_ok: bool = idx == 0 or not _is_word_char(haystack[idx - 1])
		var after: int = idx + needle.length()
		var after_ok: bool = after >= haystack.length() or not _is_word_char(haystack[after])
		if before_ok and after_ok:
			return true
		idx = haystack.find(needle, idx + 1)
	return false


static func _is_word_char(c: String) -> bool:
	return c.to_upper() != c.to_lower() or (c >= "0" and c <= "9")


