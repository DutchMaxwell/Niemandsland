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


static func send_wish(main: Node, on: bool) -> void:
	main._send_room_wish(on)


static func receive_state(main: Node, level: int, wants: Array, line := "", line_number := 0) -> void:
	main._on_rules_state({"level": level, "wants": wants, "line": line, "line_number": line_number})


static func agree_only(main: Node, tokens: Array) -> void:
	main._rules_room.yes.clear()
	for token: Variant in tokens:
		main._rules_room.yes[str(token)] = true


static func set_room_wants(main: Node, slots: Array) -> void:
	main._room_wants = slots.duplicate()


static func apply_state(main: Node, level: int, wants: Array, line := "") -> void:
	main._apply_rules_state(level, wants, line)
