extends GdUnitTestSuite
## D7 (M4) — the arrival rings door (`NmlCore.arrival_rings`, core `deployment::arrival_rings`) against the table's three
## ring readers: `SoloController._reserve_min_enemy_dist_m` (the arriving unit's own ring), `repel_ambush_dist_m` (Repel
## Ambushers onto enemy arrivals) and `beacon_radius_m` behind the old `unit_carries_rule(.., "Ambush Beacon")` (the waiver circle).
## The parity sweep walks every in-repo rules map (gf, aof, aofr, aofs, gff) and army-book carrier list: per faction every
## rule name that can reach a ring reader (its entry rides Ambush / Infiltrate / Repel Ambushers, or its name does), carried
## as the unit's own rule, as an item grant, and beside a literal Infiltrate; then every unit of the in-repo army lists.
## Book text: GF v3.6 p.13 Ambush "over 9" away from enemy units"; army books 3.6 Infiltrate "over 3" away from enemy
## units", Repel Ambushers "over 12" away from this model's unit", Ambush Beacon "within 6" of this model".

const SYSTEMS := ["gf", "aof", "aofr", "aofs", "gff"]
const CARRIERS := "res://test/fixtures/book_rule_carriers_v36.json"
const LIST_DIRS := ["res://test/fixtures", "res://assets/arena_lists", "res://assets/tutorial"]
const NAME_KEYS := ["ambush", "infiltrat", "repel", "beacon", "surprise"]
const FAMILY := ["Ambush", "Infiltrate", "Repel Ambushers"]
const IN := 0.0254
## EPOCH 132 (`EPOCH_132_INFILTRATE_AURA_RING`, lead ruling gf Infiltrate Aura): the core's own ring reads a unit's Aura
## Channel grants. The frozen table readers keep the old reading, so the parity sweep runs on the epoch below it, and the
## live epoch moves exactly the gf Dwarf Guilds carriers of an un-expanded Infiltrate Aura (own rule or item grant).
const BELOW_AURA_RING := 131
const AURA_MOVES := ["gf/dwarf_guilds rules=[\"Infiltrate Aura\"] grants=[]", "gf/dwarf_guilds rules=[] grants=[\"Infiltrate Aura\"]"]

var _core: Object


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


func _has_door() -> bool:
	return _core != null and _core.has_method("arrival_rings")


func _unit(system: String, faction: String, rules: Array, grants: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "sweep"
	u.unit_properties = {"player_id": 1, "name": "sweep", "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": system, "faction_folder": faction, "item_grants": {"Upgrade": grants} if not grants.is_empty() else {}}
	return u


## FROZEN copy of `RulesRegistry.best_primitive_param` (deleted with the table's reach maths): the largest numeric value of
## `key` across the unit's rules of `primitive`, `fallback` when none carries it.
static func _best_param(unit: GameUnit, primitive: String, key: String, fallback: Variant) -> Variant:
	var best: Variant = null
	for e in RulesRegistry.unit_rules_of_primitive(unit, primitive):
		var v: Variant = ((e as Dictionary).get("params", {}) as Dictionary).get(key)
		if v == null:
			continue
		if best == null or ((v is float or v is int) and float(v) > float(best)):
			best = v
	return best if best != null else fallback


## FROZEN: the deleted `SoloController.unit_carries_rule` (origin/main 4b62fe43b) - the exact base rule on the unit's
## printed rules or an item grant, the witness the door tests compare against.
static func _frozen_carries(gu: GameUnit, rule_name: String) -> bool:
	if gu == null or rule_name.is_empty():
		return false
	for r in gu.get_special_rules():
		var n: String = (str((r as Dictionary).get("name", "")) if r is Dictionary else str(r))
		if RulesRegistry.base_rule_name(n) == rule_name:
			return true
	for granted_list in (gu.unit_properties.get("item_grants", {}) as Dictionary).values():
		for granted in granted_list:
			if RulesRegistry.base_rule_name(str(granted)) == rule_name:
				return true
	return false


## FROZEN copies of the table's three readers (solo_controller.gd `_reserve_min_enemy_dist_m`, `repel_ambush_dist_m`,
## `beacon_points`' `unit_carries_rule` + `beacon_radius_m`; origin/main b2457a8ed), metres: the witness outlives the door.
static func _table(gu: GameUnit) -> Array:
	var ring := 0.2286
	if gu.has_special_rule("Infiltrate") or bool(SoloController.reserve_claim_of(gu)["infiltrate_alias"]):
		ring = float(_best_param(gu, "Infiltrate", "min_enemy_dist_in", 0.0762 / IN)) * IN
	var repel := 0.0
	if RulesRegistry.unit_rule_active(gu, "Repel Ambushers"):
		repel = float(RulesRegistry.unit_param(gu, "Repel Ambushers", "min_dist_in", 12.0)) * IN
	var beacon := 0.0
	if _frozen_carries(gu, "Ambush Beacon"):
		beacon = float(RulesRegistry.unit_param(gu, "Ambush Beacon", "beacon_in", 6.0)) * IN
	return [ring, repel, beacon]


func _door(gu: GameUnit, epoch: int = AiActRecorder.rules_epoch) -> Array:
	var d: Dictionary = _core.call("arrival_rings", BattleSim._unit_profile(gu), epoch)
	return [float(d["ring_m"]), float(d["repel_m"]), float(d["beacon_m"])]


## One case: "" when the door and the table agree to the bit, else the diff line.
func _diff(tag: String, gu: GameUnit, epoch: int = AiActRecorder.rules_epoch) -> String:
	var t := _table(gu)
	var c := _door(gu, epoch)
	if t == c:
		return ""
	return "%s table %s core %s" % [tag, str(t), str(c)]


## The rule names of (system, faction) that can reach a ring reader.
static func _names(system: String, faction: String, carriers: Dictionary) -> Array:
	var m := RulesRegistry.map_for(system)
	var pool: Array = []
	pool.append_array((m.get("common", {}) as Dictionary).keys())
	pool.append_array(((m.get("factions", {}) as Dictionary).get(faction, {}) as Dictionary).keys())
	pool.append_array((carriers.get(system, {}) as Dictionary).get(faction, []))
	var out: Array = []
	for n in pool:
		var name := str(n)
		if out.has(name) or name.begins_with("_"):
			continue
		var prim := str(RulesRegistry.lookup(system, faction, name).get("primitive", ""))
		var hit := FAMILY.has(prim)
		for k in NAME_KEYS:
			hit = hit or name.to_lower().contains(k)
		if hit:
			out.append(name)
	out.sort()
	return out


func _sweep_registry(epoch: int) -> Dictionary:
	var carriers: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CARRIERS))
	var cases := 0
	var diffs: Array = []
	var moved: Array = []
	var kinds := {"infiltrate_alias": 0, "repel": 0, "beacon": 0}
	for system in SYSTEMS:
		var factions: Array = [""]
		factions.append_array(((RulesRegistry.map_for(system).get("factions", {})) as Dictionary).keys())
		for f in (carriers.get(system, {}) as Dictionary).keys():
			if not factions.has(f):
				factions.append(f)
		for faction in factions:
			for n in _names(system, faction, carriers):
				var variants := [[[n], []], [[], [n]]]
				if n != "Infiltrate":
					variants.append([["Infiltrate", n], []])
				for v in variants:
					var gu := _unit(system, faction, v[0], v[1])
					cases += 1
					var tag := "%s/%s rules=%s grants=%s" % [system, faction, str(v[0]), str(v[1])]
					var d := _diff(tag, gu, epoch)
					if not d.is_empty():
						diffs.append(d)
						moved.append(tag)
				var own := _unit(system, faction, [n], [])
				if n != "Infiltrate" and bool(SoloController.reserve_claim_of(own)["infiltrate_alias"]):
					kinds["infiltrate_alias"] += 1
				if float(SoloController.arrival_rings_of(own)["repel_m"]) > 0.0:
					kinds["repel"] += 1
				if _frozen_carries(own, "Ambush Beacon"):
					kinds["beacon"] += 1
	return {"cases": cases, "diffs": diffs, "moved": moved, "kinds": kinds}


func _list_files() -> Array:
	var out: Array = []
	for dir in LIST_DIRS:
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".json"):
				out.append("%s/%s" % [dir, f])
	return out


func _sweep_lists() -> Dictionary:
	var units := 0
	var lists := 0
	var diffs: Array = []
	for path in _list_files():
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not data is Dictionary or not (data as Dictionary).has("units"):
			continue
		var client := OPRApiClient.new()
		var army: OPRApiClient.OPRArmy = client.build_army_offline(data as Dictionary)
		client.free()
		if army == null or army.units.is_empty():
			continue
		lists += 1
		var no_nodes: Array[Node3D] = []
		for u in army.units:
			var gu := EquipmentDistributor.create_from_opr_unit(u, no_nodes, 1)
			gu.unit_properties["faction_folder"] = army.faction_folder
			units += 1
			var d := _diff("%s %s" % [path.get_file(), u.name], gu)
			if not d.is_empty():
				diffs.append(d)
	return {"lists": lists, "units": units, "diffs": diffs}


func test_the_door_answers_the_table_rings_for_every_registry_name() -> void:
	assert_bool(_has_door()).override_failure_message("NmlCore.arrival_rings is missing").is_true()
	if not _has_door():
		return
	var r := _sweep_registry(BELOW_AURA_RING)
	var diffs: Array = r["diffs"]
	print("ARRIVAL RINGS SWEEP registry @%d: %d cases, %d diffs, carriers %s" % [BELOW_AURA_RING, int(r["cases"]), diffs.size(), str(r["kinds"])])
	for d in diffs:
		print("  RING DIFF ", d)
	# The sweep must be able to fail: it has to see every kind of ring carrier.
	assert_int(int(r["cases"])).is_greater(300)
	for k in ["infiltrate_alias", "repel", "beacon"]:
		assert_int(int((r["kinds"] as Dictionary)[k])).override_failure_message("no %s carrier swept" % k).is_greater(0)
	assert_int(diffs.size()).override_failure_message("ring diffs:\n" + "\n".join(diffs.slice(0, 20))).is_equal(0)


## The live epoch moves exactly the gf Infiltrate Aura carriers the import did not expand: GF Dwarf Guilds 3.5.3 army book,
## Infiltrate Aura "This model and its unit get Infiltrate"; Infiltrate "may be deployed anywhere over 3" away from enemy
## units". The frozen table reader gives them Ambush's 9", the core Infiltrate's 3". Nothing else moves.
func test_the_live_epoch_moves_only_the_gf_infiltrate_aura_rings() -> void:
	assert_bool(_has_door()).override_failure_message("NmlCore.arrival_rings is missing").is_true()
	if not _has_door():
		return
	assert_int(AiActRecorder.rules_epoch).is_greater(BELOW_AURA_RING)
	var r := _sweep_registry(AiActRecorder.rules_epoch)
	var diffs: Array = r["diffs"]
	print("ARRIVAL RINGS SWEEP registry @%d: %d cases, %d diffs" % [AiActRecorder.rules_epoch, int(r["cases"]), diffs.size()])
	for d in diffs:
		print("  RING MOVE ", d)
	assert_array(r["moved"]).is_equal(AURA_MOVES)
	for v: Array in [[["Infiltrate Aura"], []], [[], ["Infiltrate Aura"]]]:
		var gu := _unit("gf", "dwarf_guilds", v[0], v[1])
		assert_array(_table(gu)).is_equal([0.2286, 0.0, 0.0])
		assert_array(_door(gu, BELOW_AURA_RING)).is_equal(_table(gu))
		assert_array(_door(gu, AiActRecorder.rules_epoch)).is_equal([3.0 * IN, 0.0, 0.0])


func test_the_door_answers_the_table_rings_for_every_unit_of_the_in_repo_lists() -> void:
	assert_bool(_has_door()).override_failure_message("NmlCore.arrival_rings is missing").is_true()
	if not _has_door():
		return
	var r := _sweep_lists()
	var diffs: Array = r["diffs"]
	print("ARRIVAL RINGS SWEEP lists: %d lists, %d units, %d diffs" % [int(r["lists"]), int(r["units"]), diffs.size()])
	for d in diffs:
		print("  RING DIFF ", d)
	assert_int(int(r["lists"])).is_greater(5)
	assert_int(diffs.size()).override_failure_message("ring diffs:\n" + "\n".join(diffs.slice(0, 20))).is_equal(0)


## FROZEN copy of the table's breach arithmetic (main.gd `_solo_warn_ambush_proximity`, origin/main b2457a8ed): per
## enemy `[gap_in, repel_in]` the wider ring, the deepest shortfall wins. {} = none.
static func _frozen_breach(own_in: float, enemies: Array) -> Dictionary:
	var worst := INF
	var ring_in := own_in
	var repel := false
	for e in enemies:
		var repel_in: float = float(e[1])
		var need: float = maxf(own_in, repel_in)
		var gap: float = float(e[0])
		if gap < need and (worst == INF or need - gap > ring_in - worst):
			worst = gap
			ring_in = need
			repel = repel_in > own_in
	if worst == INF:
		return {}
	return {"gap_in": worst, "ring_in": ring_in, "repel": repel}


## FROZEN copy of `SoloController.beacon_cover` (solo_controller.gd, origin/main b2457a8ed).
static func _frozen_beacon_cover(pos: Vector2, beacons: Array) -> Dictionary:
	var best: Dictionary = {}
	var best_d := INF
	for b in beacons:
		var bd := b as Dictionary
		var d: float = pos.distance_to(bd["pos"] as Vector2)
		if d >= best_d:
			continue
		best_d = d
		var r := float(bd.get("radius_m", 6.0 * IN))
		best = {"name": str(bd.get("unit", "beacon")), "dist_in": d / IN, "radius_in": r / IN, "covered": d <= r + 0.0005}
	return best


## FROZEN copy of main.gd `_solo_beacon_cover_of` / `_solo_nearest_beacon_of` over `_solo_beacon_reads_of`'s reads.
static func _frozen_reads(models: Array, beacons: Array) -> Dictionary:
	var cover: Dictionary = {}
	var near: Dictionary = {}
	for p in models:
		var c := _frozen_beacon_cover(p, beacons)
		if c.is_empty():
			continue
		if cover.is_empty() and bool(c["covered"]):
			cover = c
		if near.is_empty() or float(c["dist_in"]) < float(near["dist_in"]):
			near = c
	return {"cover": cover, "nearest": near}


## The door's read with the beacon index turned back into the table's name.
static func _named(read: Dictionary, beacons: Array) -> Dictionary:
	if read.is_empty():
		return {}
	return {"name": str((beacons[int(read["beacon"])] as Dictionary)["unit"]), "dist_in": float(read["dist_in"]),
		"radius_in": float(read["radius_in"]), "covered": bool(read["covered"])}


func test_arrival_warning_includes_the_ring_after_converting_from_metres() -> void:
	# The table passes the ring in metres divided by IN. Repel can arrive one float below twelve.
	for pair in [[9.0, 0.0], [3.0, 9.0], [9.0, 12.0], [3.0, 0.0]]:
		var own: float = pair[0] * IN / IN
		var repel: float = pair[1] * IN / IN
		var limit := maxf(pair[0], pair[1])
		for delta in [-0.1, 0.0, 0.1]:
			var warning: Dictionary = _core.call("arrival_warning", own, [[limit + delta, repel]], false)
			assert_bool(warning.is_empty()).override_failure_message("limit=%s gap=%s" % [limit, limit + delta]) \
				.is_equal(delta > 0.0)


func test_the_breach_judge_answers_the_table_warning() -> void:
	assert_bool(_core != null and _core.has_method("arrival_breach")).override_failure_message("NmlCore.arrival_breach is missing").is_true()
	if _core == null or not _core.has_method("arrival_breach"):
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 4711
	var diffs: Array = []
	var warned := 0
	for i in 3000:
		var own_in: float = [9.0, 3.0, 1.0, 3.0000000000000004][rng.randi() % 4]
		var enemies: Array = []
		for j in rng.randi() % 5:
			var gap: float = INF if rng.randf() < 0.1 else snappedf(rng.randf_range(0.0, 15.0), 0.25 if i % 2 == 0 else 0.0)
			# The table's repel_in is repel_m / INCHES_TO_METERS: 12.0 * IN / IN, one ulp under 12.
			enemies.append([gap, ([12.0, 12.0 * IN / IN][rng.randi() % 2]) if rng.randf() < 0.3 else 0.0])
		# Use the book value for the 12-inch fixtures. The old table omitted exact ties.
		var book_enemies: Array = []
		for enemy in enemies:
			book_enemies.append([enemy[0], 12.0 if enemy[1] > 0 else 0.0])
		var want := _frozen_breach(own_in, book_enemies)
		if want.is_empty():
			for enemy in book_enemies:
				if enemy[0] == maxf(own_in, enemy[1]):
					want = {"gap_in": enemy[0], "ring_in": enemy[0], "repel": enemy[1] > own_in}
					break
		var got: Dictionary = _core.call("arrival_breach", own_in, enemies)
		if not want.is_empty():
			warned += 1
		if want != got:
			diffs.append("own %s enemies %s table %s core %s" % [own_in, str(enemies), str(want), str(got)])
	print("ARRIVAL BREACH SWEEP: 3000 cases, %d warned, %d diffs" % [warned, diffs.size()])
	assert_int(warned).is_greater(500)
	assert_int(diffs.size()).override_failure_message("\n".join(diffs.slice(0, 10))).is_equal(0)
	# Book: an Infiltrate arrival 5" from a plain enemy stands (over 3"); beside a Repel Ambushers unit 10" off it
	# breaches the enemy's 12" ring.
	assert_dict(_core.call("arrival_breach", 3.0, [[5.0, 0.0]])).is_empty()
	assert_dict(_core.call("arrival_breach", 9.0, [[10.0, 12.0]])).is_equal({"gap_in": 10.0, "ring_in": 12.0, "repel": true})


func test_the_beacon_reads_answer_the_table_cover_and_nearest() -> void:
	assert_bool(_core != null and _core.has_method("beacon_reads")).override_failure_message("NmlCore.beacon_reads is missing").is_true()
	if _core == null or not _core.has_method("beacon_reads"):
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 815
	var diffs: Array = []
	var covered := 0
	for i in 3000:
		var beacons: Array = []
		var door_beacons: Array = []
		for j in rng.randi() % 4:
			var bp := Vector2(rng.randf_range(-1.2, 1.2), rng.randf_range(-0.9, 0.9))
			var r: float = [6.0 * IN, 4.0 * IN, 8.0 * IN][rng.randi() % 3]
			beacons.append({"pos": bp, "radius_m": r, "unit": "B%d" % j})
			door_beacons.append([bp, r])
		var models: Array = []
		var packed := PackedVector2Array()
		for k in 1 + rng.randi() % 5:
			var p := Vector2(rng.randf_range(-1.2, 1.2), rng.randf_range(-0.9, 0.9))
			if not beacons.is_empty() and rng.randf() < 0.3:   # on the ruler's edge: exactly r, r + 0.5 mm, just beyond
				var b: Dictionary = beacons[rng.randi() % beacons.size()]
				var edge: float = float(b["radius_m"]) + [0.0, 0.0005, 0.0006, -0.0001][rng.randi() % 4]
				p = (b["pos"] as Vector2) + Vector2(edge, 0.0).rotated(rng.randf_range(0.0, TAU))
			models.append(p)
			packed.append(p)
		var want := _frozen_reads(models, beacons)
		var got: Dictionary = _core.call("beacon_reads", packed, door_beacons)
		var have := {"cover": _named(got["cover"], beacons), "nearest": _named(got["nearest"], beacons)}
		if not (want["cover"] as Dictionary).is_empty():
			covered += 1
		if want != have:
			diffs.append("models %s beacons %s table %s core %s" % [str(models), str(door_beacons), str(want), str(have)])
	print("BEACON READS SWEEP: 3000 cases, %d covered, %d diffs" % [covered, diffs.size()])
	assert_int(covered).is_greater(300)
	assert_int(diffs.size()).override_failure_message("\n".join(diffs.slice(0, 10))).is_equal(0)


## The book's numbers, so the sweep cannot agree on a shared wrong value.
func test_the_rings_are_the_book_distances() -> void:
	assert_bool(_has_door()).override_failure_message("NmlCore.arrival_rings is missing").is_true()
	if not _has_door():
		return
	# Ambush: over 9"; nothing projected.
	assert_array(_door(_unit("gf", "dark_brothers", ["Ambush"], []))).is_equal([9 * IN, 0.0, 0.0])
	# Infiltrate: over 3" (the registry's min_enemy_dist_in).
	assert_float(_door(_unit("gf", "alien_hives", ["Infiltrate"], []))[0]).is_equal_approx(3 * IN, 1e-9)
	# Surprise Attack in Regiments: its own entry's 1".
	assert_float(_door(_unit("aofr", "goblins", ["Surprise Attack"], []))[0]).is_equal_approx(1 * IN, 1e-9)
	# Repel Ambushers: 12" onto enemy arrivals; the carrier's own ring stays 9".
	assert_array(_door(_unit("gf", "robot_legions", ["Repel Ambushers"], []))).is_equal([9 * IN, 12.0 * IN, 0.0])
	# Ambush Beacon: a 6" waiver per model, item-granted too.
	assert_float(_door(_unit("gf", "dao_union", ["Ambush Beacon"], []))[2]).is_equal_approx(6 * IN, 1e-9)
	assert_float(_door(_unit("gf", "dao_union", [], ["Ambush Beacon"]))[2]).is_equal_approx(6 * IN, 1e-9)
