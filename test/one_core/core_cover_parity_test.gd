extends GdUnitTestSuite
## Code Red cover group - parity witness. The table's cover and joined-chain readers as they stood before the door, FROZEN
## verbatim below (only renamed `frozen_*`; main.gd's overlay probe is the same board Callable the controller reads),
## against the rules core's answers the call sites now ask: `CoreActivation.unit_in_cover` (`NmlCore.cover_majority_in`,
## GF/AoF Advanced Rulebook v3.6.0 p.12 Cover Terrain) and `CoreActivation.chain_holder` (`NmlCore.rules_chain_holder`),
## plus the AI pick's Tough read (`NmlCore.rules_unit_rating`). Domain: three boards (a straight wood edge, a wood disc
## beside a ruin block, a 3" checker of forest / ruins / open whose cell seams cut through bases) x units built with 1-6
## models on six round base sizes, random spots, some models dead; joined chains of a host and 0-3 heroes, every
## alive/dead mix, at epochs 72 / 73 / the game's; the Tough rule shapes the books and imports carry. The frozen
## main.gd Takedown branch is not here: `_solo_takedown_solo` had no writer, so it never ran. Any difference is red;
## `test_a_planted_difference_turns_the_witness_red` proves the sweep can see one (the frozen strict majority loosened).

const T := TerrainRules.TerrainType
const CELL_M := 3.0 * 0.0254
const BASES_MM := [25, 32, 40, 50, 60, 100]

var _units: Dictionary = {}   # built model count -> GameUnit (its nodes are moved between draws)


func before_test() -> void:
	_units.clear()   # the nodes of the last test's units are auto-freed


# ===== frozen table code (scripts/solo/solo_controller.gd, scripts/solo/terrain_rules.gd, scripts/main.gd) =====

## SoloController.majority_in_cover, verbatim (`terrain_type_at` -> `probe`). `plant` loosens the strict majority.
func frozen_majority_in_cover(unit: GameUnit, probe: Callable, plant := false) -> bool:
	if unit == null or not probe.is_valid():
		return false
	var models := unit.get_alive_models()
	if models.is_empty():
		return false
	var single := unit.models.size() <= 1
	var n := 0
	for m in models:
		var node := (m as ModelInstance).node
		if node != null and is_instance_valid(node) \
				and frozen_base_fully_in_cover((node as Node3D).global_position,
					0.0 if single else SoloController.model_base_radius_m(m as ModelInstance), probe):
			n += 1
	return n * 2 >= models.size() if plant else n * 2 > models.size()


## TerrainRules.base_fully_in_cover, verbatim (BASE_RIM_SAMPLES = 8).
static func frozen_base_fully_in_cover(pos: Vector3, radius_m: float, type_at: Callable) -> bool:
	if not TerrainRules.gives_cover(int(type_at.call(pos))):
		return false
	if radius_m <= 0.0:
		return true
	for i in 8:
		var a := TAU * float(i) / float(8)
		if not TerrainRules.gives_cover(int(type_at.call(pos + Vector3(cos(a), 0.0, sin(a)) * radius_m))):
			return false
	return true


## main._solo_defense_holder, verbatim.
func frozen_defense_holder(unit: GameUnit) -> GameUnit:
	if unit == null:
		return null
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36:
		return unit
	if unit.get_alive_count() > 0:
		return unit
	for hero in unit.get_attached_heroes():
		if hero is GameUnit and (hero as GameUnit).get_alive_count() > 0:
			return hero
	return null


## main._solo_majority_in_cover without its dead Takedown branch, verbatim (the overlay probe -> `probe`).
func frozen_solo_majority_in_cover(unit: GameUnit, probe: Callable) -> bool:
	var holder: GameUnit = frozen_defense_holder(unit)
	if holder != null and holder != unit:
		return frozen_solo_majority_in_cover(holder, probe)
	return frozen_majority_in_cover(unit, probe)


## main._solo_unit_tough, verbatim.
func frozen_unit_tough(unit: GameUnit) -> int:
	for r in unit.get_special_rules():
		var s := str(r).strip_edges()
		if s.begins_with("Tough(") and s.ends_with(")"):
			return maxi(int(s.substr(6, s.length() - 7).replace("+", "")), 1)
	return 1


# ===== boards =====

func _edge(p: Vector3) -> int:
	return int(T.FOREST) if p.x < 0.0 else int(T.NONE)


func _patches(p: Vector3) -> int:
	if Vector2(p.x + 0.2, p.z).length() < 0.25:
		return int(T.FOREST)
	return int(T.RUINS) if absf(p.x - 0.25) < 0.15 and absf(p.z - 0.05) < 0.2 else int(T.NONE)


func _checker(p: Vector3) -> int:
	var c := Vector2i(floori(p.x / CELL_M), floori(p.z / CELL_M))
	return [int(T.FOREST), int(T.RUINS), int(T.NONE)][posmod(c.x + 2 * c.y, 3)]


# ===== fixtures =====

func _unit(built: int) -> GameUnit:
	if _units.has(built):
		return _units[built]
	var u := GameUnit.new()
	u.unit_id = "c%d" % built
	u.unit_properties = {"player_id": 2, "name": "C%d" % built, "quality": 4, "defense": 4}
	for i in built:
		var m := ModelInstance.new()
		m.unit = u
		var n: Node3D = auto_free(Node3D.new())
		add_child(n)
		m.node = n
		u.models.append(m)
	_units[built] = u
	return u


func _solo(probe: Callable) -> SoloController:
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(auto_free(OPRArmyManager.new()), null, null, 1, 2)
	solo.terrain_type_at = probe
	return solo


## One random draw: a unit built with 1-6 models on one base size, clustered within 0.3 m of a random spot, every
## model alive or dead at random (at least one alive in two draws of three).
func _draw(rng: RandomNumberGenerator) -> GameUnit:
	var u := _unit(rng.randi_range(1, 6))
	u.unit_properties["base_size_round"] = BASES_MM[rng.randi_range(0, BASES_MM.size() - 1)]
	var at := Vector3(rng.randf_range(-0.6, 0.6), 0.0, rng.randf_range(-0.4, 0.4))
	for m in u.models:
		(m as ModelInstance).is_alive = rng.randf() < 0.75
		(m as ModelInstance).node.global_position = at + Vector3(rng.randf_range(-0.15, 0.15), 0.0, rng.randf_range(-0.15, 0.15))
	return u


## Differences between the frozen majority and the core's over `draws` random units on every board, and how many
## draws read "in cover" (so a sweep that never sees cover cannot pass).
func _cover_sweep(draws: int, plant: bool) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261211
	var out := {"diff": [], "covered": 0, "draws": 0}
	for board in [Callable(self, "_edge"), Callable(self, "_patches"), Callable(self, "_checker")]:
		var solo := _solo(board)
		for i in draws:
			var u := _draw(rng)
			var table := frozen_majority_in_cover(u, board, plant)
			var core := CoreActivation.unit_in_cover(u, solo)
			out["draws"] += 1
			out["covered"] += int(core)
			if table != core and (out["diff"] as Array).size() < 5:
				(out["diff"] as Array).append("%s draw %d (%d built, %d alive): table %s core %s" % [
					board.get_method(), i, u.models.size(), u.get_alive_count(), table, core])
	return out


# ===== the witness =====

func test_the_cores_cover_read_is_the_tables() -> void:
	var r := _cover_sweep(1500, false)
	print("COVER-SWEEP draws %d covered %d differ %d" % [r["draws"], r["covered"], (r["diff"] as Array).size()])
	assert_array(r["diff"]).override_failure_message("cover differs: %s" % [r["diff"]]).is_empty()
	assert_int(int(r["covered"])).override_failure_message("the sweep never saw cover: blind").is_greater(int(r["draws"]) / 10)
	assert_int(int(r["draws"]) - int(r["covered"])).override_failure_message("the sweep never saw the open").is_greater(int(r["draws"]) / 10)


func test_a_planted_difference_turns_the_witness_red() -> void:
	var r := _cover_sweep(300, true)
	print("COVER-SWEEP planted: differ %d (first: %s)" % [(r["diff"] as Array).size(), r["diff"].slice(0, 1)])
	assert_array(r["diff"]).override_failure_message("a loosened majority went unseen: the witness is blind").is_not_empty()


func test_no_terrain_wired_reads_no_cover_on_both_sides() -> void:
	var u := _unit(3)
	for m in u.models:
		(m as ModelInstance).is_alive = true
	var solo := _solo(Callable())
	assert_bool(frozen_majority_in_cover(u, Callable())).is_false()
	assert_bool(CoreActivation.unit_in_cover(u, solo)).is_false()
	assert_bool(CoreActivation.unit_in_cover(null, solo)).is_false()


func test_the_cores_holder_and_the_ai_picks_cover_are_the_tables() -> void:
	var before := AiActRecorder.rules_epoch
	var host := GameUnit.new()
	host.unit_id = "host"
	host.unit_properties = {"player_id": 2, "name": "Host", "defense": 6}
	for i in 3:
		var m := ModelInstance.new()
		m.unit = host
		m.node = auto_free(Node3D.new())
		add_child(m.node)
		m.node.global_position = Vector3(0.3 + 0.05 * i, 0, 0)   # the open
		host.models.append(m)
	var heroes: Array = []
	for k in 3:
		var h := GameUnit.new()
		h.unit_id = "hero%d" % k
		h.unit_properties = {"player_id": 2, "name": "Hero%d" % k, "defense": 5, "attached_to": host}
		var m := ModelInstance.new()
		m.unit = h
		m.node = auto_free(Node3D.new())
		add_child(m.node)
		m.node.global_position = Vector3(-0.2 * (k + 1), 0, 0)   # in the wood
		h.models.append(m)
		heroes.append(h)
	var solo := _solo(Callable(self, "_edge"))
	var diff: Array = []
	var cases := 0
	for epoch in [AiActRecorder.EPOCH_73_V36 - 1, AiActRecorder.EPOCH_73_V36, before]:
		AiActRecorder.rules_epoch = epoch
		for n_heroes in 4:
			host.unit_properties["attached_heroes"] = heroes.slice(0, n_heroes)
			for mask in 1 << (n_heroes + 1):
				for i in 3:
					(host.models[i] as ModelInstance).is_alive = mask & 1 != 0 and i < 2
				for k in n_heroes:
					((heroes[k] as GameUnit).models[0] as ModelInstance).is_alive = mask & (2 << k) != 0
				cases += 1
				var table: GameUnit = frozen_defense_holder(host)
				var core: GameUnit = CoreActivation.chain_holder(host)
				var core_cover: bool = core != null and CoreActivation.unit_in_cover(core, solo)
				if table != core or frozen_solo_majority_in_cover(host, Callable(self, "_edge")) != core_cover:
					diff.append("epoch %d heroes %d mask %d: table %s core %s" % [epoch, n_heroes, mask,
						table.unit_id if table else "null", core.unit_id if core else "null"])
	AiActRecorder.rules_epoch = before
	assert_array(diff).override_failure_message("holder differs: %s" % [diff]).is_empty()
	assert_int(cases).is_equal(3 * (2 + 4 + 8 + 16))


func test_the_ai_picks_tough_read_is_the_tables() -> void:
	var u := _unit(1)
	var diff: Array = []
	for rules in [[], ["Tough(3)"], ["Tough(+3)"], [" Tough(6) "], ["Tough"], ["Tough()"], ["Tough(x)"], ["Tough(3"],
			["Toughness(3)"], ["Fearless", "Tough(12)"], ["Tough(3)", "Tough(6)"], ["Tough(0)"], ["Tough(-2)"],
			[{"name": "Tough(3)"}], ["Hero", "Tough(3)", "Armor(2)"]]:
		u.unit_properties["special_rules"] = rules
		var core := maxi(int(CoreActivation.rules_core().rules_unit_rating(AiEv.rules_view(u, false), "Tough")), 1)
		if core != frozen_unit_tough(u):
			diff.append("%s: table %d core %d" % [rules, frozen_unit_tough(u), core])
	assert_array(diff).override_failure_message("Tough differs: %s" % [diff]).is_empty()
