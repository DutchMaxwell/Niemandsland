class_name SaveGameDialog
extends ConfirmationDialog
## Save by name in the saves folder. Only an explicit Browse opens the filesystem.

signal file_selected(path: String)

const CONTENT_WIDTH := 480  # table UI pixels

var browse_button: Button
var _warning: Label
var _hint: Label
var _replace_name: Label
var _pending_path := ""

@onready var file_dialog: FileDialog = $SaveFileDialog
@onready var name_field := LineEdit.new()
@onready var _replace := ConfirmationDialog.new()


func _ready() -> void:
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = CONTENT_WIDTH
	box.add_theme_constant_override(&"separation", HouseStyle.GAP_SECTION)
	add_child(box)
	MenuDialog.add_header(self, box)
	box.add_child(HouseStyle.label("Save name", HouseStyle.BODY))
	name_field.custom_minimum_size.y = HouseStyle.H_ACTION
	box.add_child(name_field)
	_hint = HouseStyle.label("", HouseStyle.CAPTION)
	box.add_child(_hint)
	_warning = HouseStyle.label(
		(
			"Loading this save restarts the entire activation.\n"
			+ "All moves, attacks and spells from this activation will be undone."
		),
		HouseStyle.BODY
	)
	_warning.name = "ActivationWarning"
	_warning.add_theme_color_override(&"font_color", HouseStyle.WARN)
	box.add_child(_warning)
	browse_button = add_button("Browse files…", true, "browse")
	custom_action.connect(_browse)
	register_text_enter(name_field)
	name_field.text_changed.connect(_validate)
	confirmed.connect(_save)
	MenuDialog.style(self, false, true)

	file_dialog.theme = HouseStyle.theme()
	file_dialog.file_selected.connect(_choose_path.bind(true))
	_replace.name = "ReplaceSave"
	_replace.title = "Replace saved game?"
	_replace.ok_button_text = "Replace"
	_replace.cancel_button_text = "Cancel"
	var message := VBoxContainer.new()
	message.add_theme_constant_override(&"separation", HouseStyle.GAP_SECTION)
	_replace.add_child(message)
	MenuDialog.add_header(_replace, message)
	_replace_name = HouseStyle.label("", HouseStyle.BODY)
	_replace_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	message.add_child(_replace_name)
	message.add_child(
		HouseStyle.label("Replacing this save will overwrite the previous game.", HouseStyle.BODY)
	)
	MenuDialog.style(_replace, false, true)
	add_child(_replace)
	_replace.confirmed.connect(_finish)


func open(during_activation: bool) -> void:
	_warning.visible = during_activation
	name_field.text = "game_%s.nml" % Time.get_datetime_string_from_system().replace(":", "-")
	_validate(name_field.text)
	reset_size()
	popup_centered()
	name_field.grab_focus()
	name_field.select(0, name_field.text.get_basename().length())


func _validate(value: String) -> void:
	var stem := value.strip_edges().trim_suffix(".nml")
	var valid := not stem.is_empty() and stem.is_valid_filename() and stem != "." and stem != ".."
	get_ok_button().disabled = not valid
	_hint.text = (
		"Find this save under Load Game."
		if valid
		else "Enter a valid file name without a folder path."
	)


func _browse(_action: StringName) -> void:
	file_dialog.current_dir = SaveManager.get_default_save_dir()
	file_dialog.current_file = "" if get_ok_button().disabled else name_field.text.strip_edges()
	file_dialog.popup_centered()


func _save() -> void:
	if not get_ok_button().disabled:
		_choose_path(SaveManager.get_default_save_dir().path_join(name_field.text.strip_edges()))


func _choose_path(path: String, from_browser := false) -> void:
	_pending_path = path if path.ends_with(".nml") else path + ".nml"
	# FileDialog confirms overwrites only for the exact path it returns.
	var checked_by_browser := from_browser and path == _pending_path
	if not checked_by_browser and FileAccess.file_exists(_pending_path):
		_replace_name.text = _pending_path.get_file()
		_replace.popup_centered(size)
		_replace.get_cancel_button().grab_focus()
	else:
		_finish()


func _finish() -> void:
	hide()
	file_selected.emit(_pending_path)
