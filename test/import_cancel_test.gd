extends GdUnitTestSuite
## Hold the first reply across Cancel. Even a second request for the same link is a new load.


class Delayed extends OPRApiClient:
	signal first
	signal second
	var requests := 0

	func import_from_share_link(_link: String) -> OPRArmy:
		requests += 1
		var army := OPRArmy.new()
		army.units.append(OPRUnit.new())
		army.game_system_abbrev = "gf"
		if requests == 1:
			await first
			army.name = "Old"
		else:
			await second
			army.name = "Current"
		return army


func test_cancel_releases_the_connections_and_no_late_reply_can_take_over(release_old_first: bool,
		test_parameters := [[true], [false]]) -> void:
	var dlg := OPRImportDialog.new()
	add_child(dlg)
	var client := Delayed.new()
	dlg.add_child(client)
	dlg.api_client = client
	dlg.show()
	dlg.share_link_input.text = "SameLink"
	var previous := client.get_children().filter(func(node): return node is HTTPRequest)
	assert_int(previous.size()).is_equal(2)
	dlg.fetch_btn.pressed.emit()
	assert_bool(dlg.fetch_btn.disabled).is_true()
	dlg.cancel_btn.pressed.emit()
	await get_tree().process_frame
	dlg.show()
	dlg.share_link_input.text = "SameLink"
	assert_bool(dlg.fetch_btn.disabled).is_false()
	for request in previous:
		assert_bool(is_instance_valid(request)).is_false()
	dlg.fetch_btn.pressed.emit()
	assert_int(client.requests).is_equal(2)
	if release_old_first:
		client.first.emit()
		assert_bool(dlg.fetch_btn.disabled).is_true()
		assert_bool(dlg.import_btn.disabled).is_true()
		assert_bool(dlg.army_preview.visible).is_false()
	client.second.emit()
	if not release_old_first:
		client.first.emit()
	assert_bool(dlg.fetch_btn.disabled).is_false()
	assert_bool(dlg.import_btn.disabled).is_false()
	assert_bool(dlg.army_preview.visible).is_true()
	assert_str(dlg._preview_army.name).is_equal("Current")
	dlg.queue_free()


func test_edit_during_a_load_discards_the_reply_and_allows_the_new_link() -> void:
	var dlg := OPRImportDialog.new()
	add_child(dlg)
	var client := Delayed.new()
	dlg.add_child(client)
	dlg.api_client = client
	dlg.show()
	dlg.share_link_input.text = "First"
	dlg.fetch_btn.pressed.emit()
	dlg.share_link_input.text = "Second"
	dlg.share_link_input.text_changed.emit("Second")
	client.first.emit()
	assert_bool(dlg.fetch_btn.disabled).is_false()
	assert_bool(dlg.import_btn.disabled).is_true()
	assert_bool(dlg.army_preview.visible).is_false()
	assert_str(dlg.link_status_label.text).is_empty()
	assert_str(dlg.share_link_input.text).is_equal("Second")
	dlg.fetch_btn.pressed.emit()
	client.second.emit()
	assert_bool(dlg.import_btn.disabled).is_false()
	assert_bool(dlg.army_preview.visible).is_true()
	dlg.queue_free()
