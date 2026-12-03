class_name CreateLearnerDialog
extends ConfirmationDialog
## "Create New Learner Profile": the Learner's name plus a required confirmation of why the
## caregiver may create the profile (the SRS asks for a guardian confirmation; the database
## stores it). Nothing is preselected, so choosing is a deliberate act. The caller becomes
## the Learner's Primary CTM. Created per use and freed when closed.

signal created

const ERROR_INK := Color(0.60, 0.12, 0.10)

var _repository: CareTeamRepository
var _name_edit: LineEdit
var _legal_check: CheckBox
var _permission_check: CheckBox
var _message: Label
var _busy := false


func setup(repository: CareTeamRepository) -> void:
	_repository = repository


func _ready() -> void:
	title = "Create New Learner Profile"
	ok_button_text = "Create"
	cancel_button_text = "Cancel"
	dialog_hide_on_ok = false # stay open to show an error; closed by hand on success
	confirmed.connect(_on_confirmed)
	visibility_changed.connect(_on_visibility_changed)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.custom_minimum_size = Vector2(460, 0)
	add_child(box)

	box.add_child(_label("Learner's name"))
	_name_edit = LineEdit.new()
	_name_edit.max_length = CareTeamRepository.MAX_LEARNER_NAME_LENGTH
	_name_edit.placeholder_text = "Name"
	_name_edit.text_changed.connect(func(_text: String) -> void: _update_ok())
	box.add_child(_name_edit)

	box.add_child(_label("Your relationship to this Learner"))
	var group := ButtonGroup.new()
	_legal_check = _choice("I'm this Learner's legal guardian", group)
	_permission_check = _choice("I have permission from the Learner's guardian", group)
	box.add_child(_legal_check)
	box.add_child(_permission_check)

	_message = _label("")
	box.add_child(_message)
	_update_ok()
	_name_edit.grab_focus.call_deferred()

## Dialogs are created per use: once hidden (OK, Cancel, Escape) they are freed.
func _on_visibility_changed() -> void:
	if not visible:
		queue_free()


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


func _choice(text: String, group: ButtonGroup) -> CheckBox:
	var check := CheckBox.new()
	check.text = text
	check.button_group = group # one group = radio behaviour
	check.toggled.connect(func(_pressed: bool) -> void: _update_ok())
	return check


func _selected_basis() -> String:
	if _legal_check.button_pressed:
		return CareTeamRepository.GUARDIAN_LEGAL
	if _permission_check.button_pressed:
		return CareTeamRepository.GUARDIAN_PERMISSION
	return ""


func _update_ok() -> void:
	var name_ok := CareTeamRepository.validate_learner_name(_name_edit.text).is_empty()
	get_ok_button().disabled = _busy or not name_ok or _selected_basis().is_empty()


func _show_message(text: String, is_error: bool) -> void:
	_message.text = text
	_message.add_theme_color_override("font_color", ERROR_INK if is_error else Color(0.13, 0.24, 0.19))


func _on_confirmed() -> void:
	if _busy or get_ok_button().disabled:
		return
	_busy = true
	_update_ok()
	_show_message("Creating...", false)
	var result: Dictionary = await _repository.create_learner(_name_edit.text, _selected_basis())
	if not is_inside_tree():
		return
	_busy = false
	if result["ok"]:
		hide()
		created.emit()
	else:
		_show_message(str(result["message"]), true)
		_update_ok()
