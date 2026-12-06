extends SceneTree
## The core-load gate's probe. The name is historical: until 06.12.2026 CI also ran it with the
## extension moved away to prove the game byte-identical without the core; the rules core is
## mandatory at runtime since then and that diff is retired. Prints ONE canonical JSON line -
## whether the NmlCore class loaded and BattleSim's view of it - which the test lane and the
## multiplayer job parse and FAIL on when the class is absent. As a `-s` script it also proves
## the BattleSim chain compiles before the autoloads exist (the -s tools: tools/arena_match.gd
## and the box fleet).

## The classes the retired stamps reached and the BattleSim chain does not: kept in this
## script's compile reach, so a bare autoload name in their chain still dies here (a planted
## one in objective_layout.gd is red with this line only).
var _compile_reach: Array = [ObjectiveLayout, SoloDifficulty]


func _init() -> void:
	print(
		(
			"NML_DORMANT_CHECK "
			+ JSON.stringify(
				{
					"class_present": ClassDB.class_exists("NmlCore"),
					"core_enabled": BattleSim.core_enabled()
				}
			)
		)
	)
	quit(0)
