extends RefCounted
## Test access to main.gd's Extended Buff Range note at the cast door (`_solo_log_ebr_spell_exclusion`, which asks the rules
## core who the relay reaches), so suites do not reach main's privates themselves.


static func log_spell_exclusion(main: Node, caster: GameUnit, spell_name: String, range_in: float, cands: Array) -> void:
	main._solo_log_ebr_spell_exclusion(caster, spell_name, range_in, cands)
