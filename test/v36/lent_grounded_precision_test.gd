extends GdUnitTestSuite
## A caster lends itself Grounded Precision and shoots in the same activation (Union Propaganda, GFF Worker Unions 3.6.1: once,
## the next time the effect would apply). Beside a wood it hits on 3+, in the open it does not; one attack uses the spell up.
## Real: the main scene, the card's Activate, the table's cast, the player's shot, the shipped spell entry.
## RED before: cast and shot of one activation resolve on the core's own record, and the lent rule had no reader there.

const SYSTEM := "gff"
const BOOK := "worker_unions"
const PLUS := "Grounded Precision +1"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func test_a_spell_lends_the_rule_to_the_shot_of_the_same_activation(seat: String, in_wood: bool, cast: bool,
		test_parameters := [["H", true, true], ["S", true, true], ["O", true, true], ["H", false, true], ["H", true, false]]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	var foe := _t.unit(SYSTEM, 2, "Guard", 5, 1, 12.0, 0.0)
	var seer := _t.unit(SYSTEM, 1, "Seer", 1, 3, 0.0, 0.0, {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []}, ["Caster(2)"])
	seer.unit_properties["faction_folder"] = BOOK
	seer.casts_current = 1   # the spell's cost: no token left, so no boost question
	if in_wood:
		var o: Node3D = _t.main.terrain_overlay
		o.grid_cells[o.world_to_cell(seer.models[0].node.global_position)] = TerrainRules.TerrainType.FOREST
	assert_bool(await _t.start(seer)).is_true()
	_t.main.seed_tray_rng(1)
	if cast:
		await SoloHarness.cast(_t.main, seer, SpellsRegistry.entry_for(SYSTEM, BOOK, "Union Propaganda"), [seer])
	await _t.shoot(seer, foe)
	var said := "\n".join(_t.lines)
	if cast:
		assert_str(said).override_failure_message("the spell:\n" + said).contains("grants Grounded Precision")
	assert_str(said).override_failure_message("the shot:\n" + said).contains("Seer fires at Guard")
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains(PLUS) and l.contains("3+")).size()) \
		.override_failure_message("the lent rule:\n" + said).is_equal(1 if in_wood and cast else 0)
