extends GdUnitTestSuite
## one-core-deploy: where a unit's models stand when the table puts it down at its spot is the core's
## (`NmlCore.place_models`, `deployment::place_loose_models`; `NmlCore.regiment_hero_spots`,
## `deployment::regiment_hero_models`). `SoloController._place_unit_at` packs the unit (model count, widest base, game
## system, regiment) and the leg ("deploy" from `EPOCH_113_ZONE_LAYOUT`, "arrival" from `EPOCH_114_ARRIVAL_LAYOUT`, else
## the fixed grid) and stands the models on the answer. The parity sweep runs the door against the FROZEN table drop
## over systems x epochs x legs x model counts x base radii x spots; a planted fault proves the sweep can fail.
## Book text: GF / AoF Advanced Rulebook v3.6.0 p.7 Unit Coherency: every model stays within 1" of at
## least one other model and within 9" of all others; AoF: Skirmish v3.6.0 p.7 uses a 6" chain. The
## footprint is shrunk under the unit's book chain so a fresh drop is coherent.

const SYSTEMS := ["gf", "aof", "aofr", "aofs", "gff", ""]
const EPOCHS := [97, 98, 112, 113, 114, 132]
const LEGS := ["", "deploy", "arrival", "other"]
const NS := [0, 1, 2, 3, 5, 6, 9, 10, 11, 12, 15, 16, 20, 21, 25, 30, 40, 60]
const BASE_RS := [0.0125, 0.016, 0.02, 0.025, 0.03, 0.05, 0.0635]
const SPOTS := [Vector2(0.1, -0.4), Vector2(-0.333, 0.271)]
const INCH := 0.0254

var _core: Object
var _t: SkirmishTable


class FakeTray extends Node3D:
	var reforms := 0

	func reform_from_unit(_u) -> void:
		reforms += 1

	func seat_with_heroes(_core: Object, _u, _heroes: Array, _epoch: int) -> bool:
		return false   # the row-behind leg (before the hero front-row epoch)


class FakeRegiment:
	var tray: Node3D


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _has_door() -> bool:
	return _core != null and _core.has_method("place_models") and _core.has_method("regiment_hero_spots")


## FROZEN copy of the table's checked footprint (solo_controller.gd `_deploy_footprint_offsets`, origin/main f310dfcb6)
## over plain inputs: n models, the widest base radius, the book chain in inches. The witness outlives the door.
static func _frozen_footprint(n: int, base_r: float, chain_cap_in: float) -> Array:
	var offsets: Array = []
	if n == 0:
		return offsets
	var spacing: float = maxf(0.04, 2.0 * base_r + 0.006)
	var cols: int = mini(n, 5) if n <= 2 * 5 else int(ceil(sqrt(float(n))))
	var rows: int = int(ceil(float(n) / float(cols)))
	var span_cap: float = (chain_cap_in - 0.5) * INCH
	var grid_diag: float = sqrt(pow(float(cols - 1), 2.0) + pow(float(rows - 1), 2.0))
	if grid_diag > 0.001 and grid_diag * spacing + 2.0 * base_r > span_cap:
		spacing = maxf(2.0 * base_r + 0.002, (span_cap - 2.0 * base_r) / grid_diag)
	for i in range(n):
		offsets.append(Vector2((float(i % cols) - float(cols - 1) * 0.5) * spacing, (float(i / cols) - float(rows - 1) * 0.5) * spacing))
	return offsets


## FROZEN copy of the table's loose drop (solo_controller.gd `_place_unit_at`, origin/main f310dfcb6): the checked
## footprint from the leg's epoch (deploy 113, arrival 114; a regiment has none), else the fixed 5-per-rank 4 cm grid.
## `plant` = the arrival leg gated from 113: the planted fault the sweep must see.
static func _frozen_place(spot: Vector2, n: int, base_r: float, chain_in: float, regiment: bool, leg: String, epoch: int,
		plant := false) -> Array:
	var from: int = 113 if leg == "deploy" or plant else 114
	var checked: bool = leg == "deploy" or leg == "arrival"
	var offsets: Array = _frozen_footprint(n, base_r, chain_in) if checked and epoch >= from and not regiment else []
	var out: Array = []
	if offsets.size() == n:
		for o in offsets:
			out.append(Vector2(spot.x + (o as Vector2).x, spot.y + (o as Vector2).y))
		return out
	var cols: int = mini(n, 5)
	var rows: int = int(ceil(float(n) / 5.0))
	for i in range(n):
		out.append(Vector2(spot.x + (float(i % 5) - float(cols - 1) * 0.5) * 0.04, spot.y + (float(i / 5) - float(rows - 1) * 0.5) * 0.04))
	return out


## FROZEN copy of the table's regiment heroes (`_place_unit_at`'s tray branch, origin/main f310dfcb6): one row behind
## the block. `plant` = always behind toward +z.
static func _frozen_heroes(spot: Vector2, n: int, plant := false) -> Array:
	var back := 0.08 if spot.y > 0.0 or plant else -0.08
	var out: Array = []
	for hi in range(n):
		out.append(Vector2(spot.x + float(hi) * 0.04, spot.y + back))
	return out


static func _shrinks(n: int, base_r: float, chain_in: float) -> bool:
	if n < 2:
		return false
	var spacing: float = maxf(0.04, 2.0 * base_r + 0.006)
	var cols: int = mini(n, 5) if n <= 10 else int(ceil(sqrt(float(n))))
	var rows: int = int(ceil(float(n) / float(cols)))
	var diag: float = sqrt(pow(float(cols - 1), 2.0) + pow(float(rows - 1), 2.0))
	return diag * spacing + 2.0 * base_r > (chain_in - 0.5) * INCH


func _sweep(plant: bool) -> Dictionary:
	var cases := 0
	var diffs: Array = []
	var kinds := {"footprint": 0, "fixed_below_epoch": 0, "regiment": 0, "shrink_9": 0, "shrink_6": 0, "wide_base": 0}
	for system in SYSTEMS:
		for e in EPOCHS:
			var chain: float = float(_core.call("book_chain_in", system, e))
			for leg in LEGS:
				for n in NS:
					for br in BASE_RS:
						for regiment in [false, true]:
							for spot in SPOTS:
								cases += 1
								var want: Array = _frozen_place(spot, n, br, chain, regiment, leg, e, plant)
								var got: Array = Array(_core.call("place_models", spot, n, br, system, regiment, leg, e))
								if got != want and diffs.size() < 40:
									diffs.append("%s@%d %s n=%d r=%s reg=%s spot=%s: table %s core %s" % [system, e, leg, n, br,
										regiment, spot, str(want.slice(0, 3)), str(got.slice(0, 3))])
								elif got != want:
									diffs.append("")
							var fixed: Array = _frozen_place(SPOTS[0], n, br, chain, false, "", e)
							var placed: Array = _frozen_place(SPOTS[0], n, br, chain, false, leg, e)
							kinds["footprint"] += 1 if leg in ["deploy", "arrival"] and placed != fixed else 0
							kinds["fixed_below_epoch"] += 1 if leg in ["deploy", "arrival"] and e < 113 and n > 1 else 0
							kinds["regiment"] += 1 if regiment and leg == "deploy" and e >= 113 and n > 1 else 0
							kinds["shrink_9"] += 1 if chain > 6.0 and _shrinks(n, br, chain) else 0
							kinds["shrink_6"] += 1 if chain <= 6.0 and _shrinks(n, br, chain) else 0
							kinds["wide_base"] += 1 if 2.0 * br + 0.006 > 0.04 else 0
	for x in [-0.5, 0.0, 0.271]:
		for y in [-0.5, -0.0001, 0.0, 0.0001, 0.3]:
			for n in range(0, 7):
				cases += 1
				var spot := Vector2(x, y)
				var want: Array = _frozen_heroes(spot, n, plant)
				var got: Array = Array(_core.call("regiment_hero_spots", spot, n))
				if got != want:
					diffs.append("heroes spot=%s n=%d: table %s core %s" % [spot, n, str(want), str(got)])
	return {"cases": cases, "diffs": diffs, "kinds": kinds}


func test_the_door_lays_out_every_drop_as_the_frozen_table_did(timeout := 600000) -> void:
	assert_bool(_has_door()).override_failure_message("NmlCore has no place_models / regiment_hero_spots").is_true()
	if not _has_door():
		return
	var r := _sweep(false)
	var diffs: Array = r["diffs"]
	print("PLACE MODELS SWEEP: %d cases, %d diffs, kinds %s" % [int(r["cases"]), diffs.size(), str(r["kinds"])])
	assert_int(int(r["cases"])).is_greater(50000)
	for k in (r["kinds"] as Dictionary).keys():
		assert_int(int((r["kinds"] as Dictionary)[k])).override_failure_message("no %s case swept" % k).is_greater(0)
	assert_int(diffs.size()).override_failure_message("layout diffs:\n" + "\n".join(diffs.slice(0, 20))).is_equal(0)


## The sweep can fail: the frozen copy with a planted fault (the arrival leg gated from 113, the heroes always toward +z).
func test_a_planted_fault_in_the_frozen_drop_is_seen() -> void:
	assert_bool(_has_door()).is_true()
	if not _has_door():
		return
	var diffs: Array = _sweep(true)["diffs"]
	assert_int(diffs.size()).override_failure_message("the planted fault went unseen").is_greater(0)
	assert_bool(diffs.any(func(d: String) -> bool: return d.begins_with("heroes"))).is_true()
	assert_bool(diffs.any(func(d: String) -> bool: return d.contains("@113 arrival"))).is_true()


func _xz(models: Array) -> Array:
	return models.map(func(m: ModelInstance) -> Vector2: return Vector2(m.node.global_position.x, m.node.global_position.z))


## The controller's drop stands the models on the door's answer: a loose 16-model unit per leg and system, and a
## regiment's joined heroes behind its tray. RED: put the table's own grid back.
func test_the_controller_stands_the_models_where_the_door_says() -> void:
	assert_bool(_has_door()).is_true()
	if not _has_door():
		return
	_t = await SkirmishTable.boot(self, "H")
	var sc: SoloController = SoloHarness.start(_t.main)
	var spot := Vector2(0.1, -0.4)
	for system in ["gf", "aofs"]:
		var u := _t.unit(system, 2, "Mob", 20, 1, 0.0, 0.0)
		for leg in ["", "deploy", "arrival"]:
			sc._place_unit_at(u, spot, leg)
			var want: Array = Array(_core.call("place_models", spot, 20, sc._deploy_base_radius(sc._deploy_models(u)), system, false,
				leg, AiActRecorder.rules_epoch))
			assert_array(_xz(u.get_alive_models())).override_failure_message("%s %s" % [system, leg]).is_equal(want)
	var reg := _t.unit("aofr", 2, "Block", 10, 1, 0.0, 0.0)
	var tray := FakeTray.new()
	_t.main.add_child(tray)
	var entry := FakeRegiment.new()
	entry.tray = tray
	sc.army_manager.regiments[reg.unit_id] = entry
	var riders: Array = []
	for size in [1, 3]:
		var h := _t.unit("aofr", 2, "Hero", size, 3, 0.0, 0.0)
		EquipmentDistributor.attach_hero_to_unit(h, reg)
		riders.append_array(h.get_alive_models())
	var at := Vector2(-0.2, 0.35)
	sc._place_unit_at(reg, at, "deploy")
	assert_int(tray.reforms).is_equal(1)
	assert_float(tray.global_position.x).is_equal(at.x)
	assert_float(tray.global_position.z).is_equal(at.y)
	assert_array(_xz(riders)).is_equal(Array(_core.call("regiment_hero_spots", at, 4)))
	tray.queue_free()


## One answer holds the slots and the depth they stand on: ten models and a fitting hero on 25 mm bases, five
## wide, take three ranks, and without him two. A hero four files wide fits a unit that started with ten
## models and not one that started with three. Before the epoch the answer is empty.
func test_the_seats_come_with_the_depth_of_all_occupied_ranks() -> void:
	assert_bool(_has_door() and _core.has_method("regiment_block_seats")).is_true()
	if not (_has_door() and _core.has_method("regiment_block_seats")):
		return
	var base := Vector2(0.025, 0.025)
	var with_hero: Dictionary = _core.call("regiment_block_seats", base, 10, 10, PackedVector2Array([base]), 5, 200)
	assert_float(with_hero["depth"]).is_equal_approx(0.075, 1e-6)
	assert_array(with_hero["slots"]).is_equal(
		_core.call("regiment_block_slots", base, 10, PackedVector2Array([base]), 5, 200))
	var alone: Dictionary = _core.call("regiment_block_seats", base, 10, 10, PackedVector2Array(), 5, 200)
	assert_float(alone["depth"]).is_equal_approx(0.05, 1e-6)
	var wide := PackedVector2Array([Vector2(0.1, 0.025)])
	for start: Array in [[10, 0.05], [3, 0.025]]:
		var three: Dictionary = _core.call("regiment_block_seats", base, 3, start[0], wide, 5, 200)
		assert_float(three["depth"]).is_equal_approx(start[1], 1e-6)
	assert_dict(_core.call("regiment_block_seats", base, 10, 10, PackedVector2Array([base]), 5, 199)).is_empty()


## From the hero front-row epoch the drop seats a fitting joined hero first in the block's front rank, where the door's
## `regiment_block_slots` puts it in the tray's frame, and the block's models in the slots behind it; before the epoch
## the hero keeps `regiment_hero_spots`' row. RED: the row behind at the epoch (the tray never asks the door).
func test_from_its_epoch_a_fitting_hero_stands_in_the_front_rank() -> void:
	assert_bool(_has_door() and _core.has_method("regiment_block_slots")).is_true()
	if not (_has_door() and _core.has_method("regiment_block_slots")):
		return
	_t = await SkirmishTable.boot(self, "H")
	var sc: SoloController = SoloHarness.start(_t.main)
	var reg := _t.unit("aofr", 2, "Block", 10, 1, 0.0, 0.0)
	var tray: RegimentTray = RegimentTray.new()
	tray.frontage = 5
	_t.main.add_child(tray)
	var entry := FakeRegiment.new()
	entry.tray = tray
	sc.army_manager.regiments[reg.unit_id] = entry
	var hero := _t.unit("aofr", 2, "Hero", 1, 3, 0.0, 0.0)
	EquipmentDistributor.attach_hero_to_unit(hero, reg)
	var node: Node3D = (hero.models[0] as ModelInstance).node
	var at := Vector2(-0.2, 0.35)
	var was := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 199
	sc._place_unit_at(reg, at, "deploy")
	var behind := Vector2(node.global_position.x, node.global_position.z)
	AiActRecorder.rules_epoch = 200
	sc._place_unit_at(reg, at, "deploy")
	AiActRecorder.rules_epoch = was
	var slots: PackedVector2Array = _core.call("regiment_block_slots", Vector2(0.025, 0.025), 10,
		PackedVector2Array([Vector2(0.025, 0.025)]), 5, 200)
	assert_vector(behind).is_equal(Array(_core.call("regiment_hero_spots", at, 1))[0])
	var local := tray.to_local(node.global_position)
	assert_vector(Vector2(local.x, local.z)).is_equal_approx(slots[10], Vector2(1e-5, 1e-5))
	var front: float = reg.get_alive_models().map(func(m: ModelInstance) -> float: return m.node.position.z).max()
	assert_float(local.z).override_failure_message("the hero is not in the front rank").is_equal_approx(front, 1e-5)
	for i in 10:
		var m := (reg.get_alive_models()[i] as ModelInstance).node
		assert_vector(Vector2(m.position.x, m.position.z)).is_equal_approx(slots[i], Vector2(1e-5, 1e-5))
	tray.queue_free()
