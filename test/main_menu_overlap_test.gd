extends GdUnitTestSuite
## The main menu's panel parts never lie on each other (menu/ui-scale-fit), in every window and at every UI scale the
## menu clip audit measures: the "What's new" card never covers the list, and the scene caption never runs into the
## version line, the footer links, the list or the card. The clip audit only finds cut borders, so these pairs are measured
## here. Red before: at UI scale 2.0 the card stood on the list's right side and the caption's text began inside the
## version line.

const Clip := preload("res://test/support/menu_border_clip.gd")

class MenuTransitionProbe extends "res://scripts/startup_menu.gd":
	func _transition_to_game() -> void:
		pass

var _kept := {}


func before_test() -> void:
	_kept = Clip.pin(get_tree())


func after_test() -> void:
	Clip.unpin(get_tree(), _kept)


## A label's text as drawn: its minimum width at its alignment's side of the label's box.
func _text_rect(label: Label) -> Rect2:
	var box := label.get_global_rect()
	var text := label.get_minimum_size() * label.get_global_transform().get_scale()
	var x := box.end.x - text.x if label.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT else box.position.x
	return Rect2(Vector2(x, box.position.y), Vector2(text.x, box.size.y))


func test_the_news_card_and_the_captions_keep_clear_of_each_other(timeout := 600000) -> void:
	var overlaps: Array[String] = []
	for window: Vector2i in Clip.WINDOWS:
		get_tree().root.size = window
		for scale: float in Clip.SCALES:
			get_tree().root.content_scale_factor = scale
			GraphicsSettings.ui_scale = scale
			var menu: Control = load("res://scenes/startup_menu.tscn").instantiate()
			menu.set_script(MenuTransitionProbe)
			add_child(menu)
			menu.setup_lists = false
			menu.online_hub_lists = false
			await get_tree().create_timer(1.0).timeout
			await get_tree().process_frame
			var view: Control = menu.get("view")
			assert_bool(view.get("_news_shown")).override_failure_message("no release-note cards: the card check proves nothing").is_true()
			var tag := "%dx%d at UI scale %.1f" % [window.x, window.y, scale]
			var card := view.get("news_card") as Control
			var list := view.get("_scroll") as Control
			if card.is_visible_in_tree() and card.get_global_rect().intersects(list.get_global_rect()):
				overlaps.append("%s: the What's new card %s covers the list %s" % [tag, card.get_global_rect(), list.get_global_rect()])
			var version := _text_rect(view.get("version") as Label)
			var caption := _text_rect(view.get("status") as Label)
			if version.intersects(caption):
				overlaps.append("%s: the version line %s runs into the scene caption %s" % [tag, version, caption])
			var footer := (view.get("_footer") as Control).get_global_rect()
			if caption.intersects(footer):
				overlaps.append("%s: the scene caption %s runs into the footer links %s" % [tag, caption, footer])
			if caption.intersects(list.get_global_rect()):
				overlaps.append("%s: the scene caption %s runs into the list %s" % [tag, caption, list.get_global_rect()])
			if card.is_visible_in_tree() and caption.intersects(card.get_global_rect()):
				overlaps.append("%s: the scene caption %s runs into the What's new card %s" % [tag, caption, card.get_global_rect()])
			menu.queue_free()
			await get_tree().process_frame
	assert_array(overlaps).override_failure_message("overlapping menu parts:\n" + "\n".join(overlaps)).is_empty()
