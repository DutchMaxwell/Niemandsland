extends SceneTree
## The core-load gate's probe. The name is historical: until 06.12.2026 CI also ran it with the
## extension moved away to prove the game byte-identical without the core; the rules core is
## mandatory at runtime. Both JSON fields report class presence for existing readers.
## Keep the BattleSim and difficulty dependencies in this standalone script's compile check.
var _compile_reach: Array = [BattleSim, SoloDifficulty]


func _init() -> void:
	var present := ClassDB.class_exists("NmlCore")
	print(
		(
			"NML_DORMANT_CHECK "
			+ JSON.stringify(
				{
					"class_present": present,
					"core_enabled": present
				}
			)
		)
	)
	quit(0)
