extends GdUnitTestSuite
## E2E — NML-931: the healed aura families measured against the REAL resolution code in main.gd.
##
## test/dead_aura_families_test.gd proves the granted rules resolve and that the pure stampers move.
## The three effects that live inside main.gd itself — the Shred facet, the Regeneration bypass and
## the to-hit modifier — can only be proven against main.gd, so this suite boots the real scene and
## calls the very functions the dice path calls. Each family is asserted in BOTH halves of the game:
## the half it is printed for, and the half it must stay out of.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(rules: Array, system: String, faction: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "aura_%d" % rules.size()
	u.unit_properties = {"player_id": 2, "name": "Aura", "quality": 4, "defense": 4,
		"special_rules": rules, "game_system": system, "faction_folder": faction}
	var m := ModelInstance.new()
	m.is_alive = true
	u.models.append(m)
	return u


## What the import hands the table for a model carrying "<base> Aura".
func _carrier(base: String, system: String, faction: String) -> GameUnit:
	return _unit([base + " Aura", base], system, faction)


func test_shred_facet_lands_on_the_half_the_rule_is_printed_for() -> void:
	# Family 1. main.gd stamps prof["shred"] from the unit's rules; both stamps used to accept ANY
	# Shred-primitive rule, so the shooting half also shredded in melee and the melee half when shooting.
	var shooter := _carrier("Shred when Shooting", "aof", "change_disciples")
	assert_bool(_main._solo_shred_facet_applies(shooter, 24)) \
		.override_failure_message("granted Shred when Shooting never reaches a shooting profile").is_true()
	assert_bool(_main._solo_shred_facet_applies(shooter, 0)) \
		.override_failure_message("Shred when Shooting leaked into melee").is_false()
	var fighter := _unit(["Shred in Melee"], "aof", "change_disciples")
	assert_bool(_main._solo_shred_facet_applies(fighter, 0)).is_true()
	assert_bool(_main._solo_shred_facet_applies(fighter, 24)) \
		.override_failure_message("Shred in Melee leaked into shooting").is_false()
