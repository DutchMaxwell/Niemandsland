extends CanvasLayer
## Private human drafts live here until every seat has confirmed. Only the ready signal
## crosses the wire before then. The same confirmation gate protects hot-seat handovers.

signal finished

const Pick := AuraPicks.DeploymentPick
const ROW := preload("res://scenes/aura_picks/row.tscn")
const RESULT := preload("res://scenes/aura_picks/result.tscn")

var _table: Node
var _choices: Array[Pick]
var _seats := {}   # human seat -> its pending choices in shared host and aura order
var _core_picks := {}   # choice -> what the rules core picks when nobody does
var _mine := 0     # local network slot, 0 for offline
var _owner := 0
var _index := 0
var _locked := false
var _peer_locked := false
var _revealed := false


func begin(table: Node, choices: Array[Pick], slot: int, partner_started := false) -> void:
	get_viewport().gui_release_focus()
	_table = table
	_choices = choices
	_mine = slot
	for pick in choices:
		var units: Dictionary = table.opr_army_manager.game_units
		pick.bearer_name = AuraPicks.display_name(units[pick.bearer])
		for id in pick.friends:
			pick.friends[id] = AuraPicks.display_name(units[id])
		if table.solo_ai_slots.has(pick.player):
			pick.choose(pick.picks.duplicate())
		else:
			_core_picks[pick] = pick.picks.duplicate()
			pick.choose([])
			if not pick.friends.is_empty():
				_seats.get_or_add(pick.player, []).append(pick)
	%Slot1.pressed.connect(_remove.bind(0))
	%Slot2.pressed.connect(_remove.bind(1))
	%Clear.pressed.connect(_clear)
	%Back.pressed.connect(func(): _edit(_index - 1))
	%Confirm.pressed.connect(_advance)
	%Handover.pressed.connect(func(): _edit(0))
	%Continue.pressed.connect(_close)
	%Panel.gui_input.connect(_drag)
	%Panel.minimum_size_changed.connect(_place)
	$Shade.resized.connect(_place)
	_owner = slot if slot else int(_seats.keys().front()) if _seats else 0
	_peer_locked = not _seats.has(3 - slot)
	if slot:
		table.network_manager.ready_state_changed.connect(look_who_is_there.unbind(3))
	if not slot and _owner == 2 and table.solo_ai_slots.is_empty():
		_handover()
	elif _seats.has(_owner):
		_edit(0)
	elif slot and not _peer_locked:
		_locked = true
		if not partner_started:
			_send("aura_ready")
		_wait()
	else:
		_reveal()


func _label(player: int) -> String:
	if _table.solo_ai_slots.has(player):
		return "AI"
	return "You" if player == _mine or (not _mine and _table.solo_ai_slots) else "Player %d" % player


## While the host is away no pick can reach the other side. Their table comes again, and a new window with it.
func _host_away() -> bool:
	var why: String = _table.only_to_look_at()
	if why != "":
		%Instructions.text = why
		%Instructions.show()
	return why != ""


func _send(command: String, data := {}) -> void:
	if _table.aura_attempt > 0:
		data["attempt"] = _table.aura_attempt
	_table.network_manager.send_command(command, data)


## At the host: the other player's table stands again, and their window has begun anew. What this side had said is said again.
func begin_again(resend := true) -> void:
	if _revealed or not _seats.has(3 - _mine):
		return
	_peer_locked = false
	if resend and _locked:
		_send("aura_ready")
		_wait()


func _advance() -> void:
	if _host_away():
		return
	var count: int = _seats[_owner].size()
	if count > 1 and _index < count:
		if _index + 1 < count:
			_edit(_index + 1)
		else:
			_index = count
			_summary(_seats[_owner], true)
		return
	if _mine:
		_locked = true
		_send("aura_ready")
		if _peer_locked:
			_send_picks()
		else:
			_wait()
	elif _owner == 1 and _seats.has(2):
		_handover()
	else:
		_reveal()


func _handover() -> void:
	_owner = 2
	var locked := "Player 1’s picks are locked in. " if _seats.has(1) else ""
	_page("Pass to Player 2", locked + "Hand over the screen before continuing.")
	%Handover.text = "I’m Player 2"
	%Handover.show()


func _unhandled_key_input(_event: InputEvent) -> void:
	get_viewport().set_input_as_handled()


## A player came, went or stays away, or the room is closed.
func look_who_is_there() -> void:
	if is_inside_tree() and _locked and not _revealed:
		_wait()


## The other player is lost and their time to come back is over, or the room is. One who is there is waited for, however long.
func _peer_is_gone() -> bool:
	var net: Node = _table.network_manager
	if not net.is_multiplayer_active():   # a link that is broken for now still knows its room
		return not net.table_number.known()
	return net.is_host and 3 - _mine not in net.peer_to_slot.values() and not net.seats_away.has(3 - _mine)


func _wait() -> void:
	if _peer_is_gone():
		for pick: Pick in _seats[3 - _mine]:
			pick.choose(_core_picks[pick])
		_table.battle_log.log_event(BattleLog.Category.GENERAL,
			"Player %d is away: the rules core picks the units for their auras." % (3 - _mine))
		_reveal()
		return
	_page("Waiting for Player %d" % (3 - _mine),
		"Your aura picks are locked in.\nBoth armies will reveal their picks when Player %d confirms." % (3 - _mine))
	%Stage.text = "BEFORE DEPLOYMENT  ·  ONLINE"
	%Actions.hide()


func _send_picks() -> void:
	if _seats.has(_mine):
		var picks: Array = _seats[_mine].map(func(p: Pick): return p.picks)
		_send("aura_picks", {"picks": picks})
	if not _seats.has(3 - _mine):
		_reveal()
	else:
		_wait()


func receive(sender: int, command: String, data: Dictionary) -> void:
	if not _mine or sender != 3 - _mine or _revealed or not _seats.has(sender) or _table.only_to_look_at() != "" \
			or int(data.get("attempt", 0)) != _table.aura_attempt:
		return
	if command == "aura_ready" and not _peer_locked:
		_peer_locked = true
		if _locked:
			_send_picks()
	elif command == "aura_picks" and _locked and _peer_locked:
		var remote: Array = _seats[sender]
		if not data.get("picks") is Array or data.picks.size() != remote.size():
			return
		for i in remote.size():
			if not data.picks[i] is Array or not remote[i].choose(data.picks[i]):
				return
		_reveal()


func _reveal() -> void:
	_revealed = true
	var lines := AuraPicks.apply_deployment(_table.opr_army_manager, _choices)
	_table.unit_dock.refresh_aura_picks()
	for i in lines.size():
		_table.battle_log.log_event(BattleLog.Category.GENERAL, "%s · %s" % [_label(_choices[i].player), lines[i]])
	_table._broadcast_coop_room_state()
	_table._send_aura_grants_to_watchers()
	_summary(_choices, false)


func _close() -> void:
	get_parent().remove_child(self)
	finished.emit()
	queue_free()


func _drag(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		%Panel.position = (%Panel.position + event.relative).clamp(Vector2.ZERO, $Shade.size - %Panel.size)


func _page(title: String, instructions: String, edit := false) -> void:
	%Stage.text = "BEFORE DEPLOYMENT"
	for container in [%Rows, %Report]:
		for child in container.get_children():
			container.remove_child(child)
			child.queue_free()
	for item in [%Back, %Continue, %Handover, %Benefit, %Results]:
		item.hide()
	for item in [%Roster, %Clear, %Space, %Progress, %Confirm]:
		item.visible = edit
	%Actions.show()
	%Title.text = title
	%Instructions.text = instructions
	%Instructions.visible = not instructions.is_empty()
	for label in [%Title, %Instructions, %Stage]:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if edit else HORIZONTAL_ALIGNMENT_CENTER
	_place.call_deferred()


func _place() -> void:
	%Panel.reset_size()
	%Panel.position = ($Shade.size - %Panel.size) * 0.5
	if not %Roster.visible:
		%Panel.position.y = maxf(0, $Shade.size.y - %Panel.size.y - 54)


func _current() -> Pick:
	return _seats[_owner][_index]


func _edit(index: int) -> void:
	_index = index
	var pick := _current()
	var rule := pick.aura.trim_suffix(" Aura")
	_page(pick.aura, "%s’s unit gets %s automatically.\nChoose up to %d other friendly units to get it too." % [
		pick.bearer_name, rule, Pick.LIMIT], true)
	%Progress.text = "Aura %d of %d" % [index + 1, _seats[_owner].size()]
	if not _mine and _table.solo_ai_slots.is_empty():
		%Progress.text = "Player %d  ·  " % _owner + %Progress.text
	%Back.visible = index > 0
	%Scroll.scroll_vertical = 0
	for id in pick.friends:
		var unit: GameUnit = _table.opr_army_manager.game_units[id]
		var row := ROW.instantiate()
		row.set_meta("unit_id", id)
		row.get_node("%UnitName").text = pick.friends[id]
		if unit.source_data is OPRApiClient.OPRUnit and unit.source_data.weapons:
			row.get_node("%Weapon").text = unit.source_data.weapons[0].name
		row.get_node("%Stats").text = "Q %d+         D %d+" % [unit.get_quality(), unit.get_defense()]
		row.get_node("%Cost").text = "%d pts" % unit.get_cost()
		row.tooltip_text = pick.friends[id]
		row.pressed.connect(_toggle.bind(id))
		%Rows.add_child(row)
	_refresh()


func _clear() -> void:
	if not _host_away():
		_current().choose([])
	_refresh()


func _remove(index: int) -> void:
	_toggle(_current().picks[index])


func _toggle(id: String) -> void:
	if _host_away():
		_refresh()   # the row that was pressed shows what is chosen, not the press
		return
	var ids := _current().picks.duplicate()
	if id in ids:
		ids.erase(id)
	else:
		ids.append(id)
	_current().choose(ids)
	_refresh()


func _refresh() -> void:
	var pick := _current()
	var n := pick.picks.size()
	for i in Pick.LIMIT:
		var slot: Button = [%Slot1, %Slot2][i]
		slot.disabled = i >= n
		slot.set_pressed_no_signal(i < n)
		slot.text = "◈   %s    ×" % pick.friends[pick.picks[i]] if i < n else "%d   Empty" % (i + 1)
		slot.tooltip_text = "Remove " + pick.friends[pick.picks[i]] if i < n else ""
	for row in %Rows.get_children():
		var chosen: bool = row.get_meta("unit_id") in pick.picks
		row.set_pressed_no_signal(chosen)
		row.disabled = n == Pick.LIMIT and not chosen
		row.modulate.a = 0.48 if row.disabled else 1.0
		row.get_node("%Tick").text = "☑" if chosen else "☐"
		for label in ["%Tick", "%UnitName"]:
			row.get_node(label).modulate = Color("e2be75") if chosen else Color.WHITE
	%Hint.text = "Remove a pick to choose another unit." if n == Pick.LIMIT else "Empty slots stay empty when you confirm."
	%Count.text = "%d of %d chosen" % [n, Pick.LIMIT]
	%Clear.disabled = n == 0
	%Confirm.text = ["Skip picks", "Confirm 1 pick", "Confirm 2 picks"][n]
	if _seats[_owner].size() > 1:
		%Confirm.text = "Next" if _index + 1 < _seats[_owner].size() else "Review picks"


func _summary(choices: Array, review: bool) -> void:
	_page("Review aura picks" if review else "Aura picks confirmed", "")
	%Results.show()
	%Results.custom_minimum_size.y = minf(425, choices.size() * 73)
	for pick: Pick in choices:
		var row := RESULT.instantiate()
		row.get_node("%Seat").text = _label(pick.player)
		row.get_node("%Seat").modulate = Color("98cfff") if pick.player == 1 else Color("ffc483")
		row.get_node("%Aura").text = "%s · %s" % [pick.bearer_name, pick.aura]
		var names := pick.picks.map(func(id): return pick.friends[id])
		row.get_node("%Recipients").text = "◈  " + (" and ".join(names) if names else "No other unit")
		row.get_node("%Count").text = "%d of %d" % [names.size(), Pick.LIMIT]
		%Report.add_child(row)
	%Benefit.show()
	var aura: String = choices[0].aura
	var same := choices.all(func(p: Pick): return p.aura == aura)
	%Benefit.text = "Each bearer’s unit also gets %s." % (aura.trim_suffix(" Aura") if same else "its own aura")
	%Confirm.text = "Confirm picks"
	%Back.visible = review
	%Confirm.visible = review
	%Continue.visible = not review
