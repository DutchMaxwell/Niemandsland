extends RefCounted
## Test facade for the host-owned rules room: open it, add wishes, settle it, and deliver a guest state.

static func open(main: Node, host_wants: bool = true, yes_tokens: Array = []) -> void:
	main._rules_room.open_room("tok-1", host_wants)
	for token: Variant in yes_tokens:
		main._rules_room.yes[str(token)] = true


static func agree(main: Node, token: String) -> void:
	main._rules_room.yes[token] = true


static func settle(main: Node, line := "") -> void:
	main._settle_rules_room(line)


static func receive_state(main: Node, level: int, wants: Array, line := "", line_number := 0) -> void:
	main._on_rules_state({"level": level, "wants": wants, "line": line, "line_number": line_number})
