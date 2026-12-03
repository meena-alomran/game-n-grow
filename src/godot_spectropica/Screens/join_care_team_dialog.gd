class_name JoinCareTeamDialog
extends ConfirmationDialog
## "Join Care Team": the caregiver types an invite code. The database answers with a status
## (joined / already_member / invalid / locked); only "joined" closes the dialog. Created
## per use and freed when closed.

## learner_id: the Learner whose Care Team was joined.
signal joined(learner_id: String)

const ERROR_INK := Color(0.60, 0.12, 0.10)
const INK := Color(0.13, 0.24, 0.19)

var _repository: CareTeamRepository
var _code_edit: LineEdit
var _message: Label
var _busy := false


func setup(repository: CareTeamRepository) -> void:
	_repository = repository


func _ready() -> void:
	title = "Join Care Team"
	ok_button_text = "Join"
	cancel_button_text = "Cancel"
	dialog_hide_on_ok = false
	confirmed.connect(_on_confirmed)
	visibility_changed.connect(_on_visibility_changed)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.custom_minimum_size = Vector2(420, 0)
	add_child(box)

	var prompt := Label.new()
	prompt.text = "Enter the invite code you were given."
	prompt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(prompt)

	_code_edit = LineEdit.new()
	_code_edit.max_length = 32 # a code is 8 characters; room for spaces or dashes
	_code_edit.placeholder_text = "Invite code"
	_code_edit.text_changed.connect(func(_text: String) -> void: _update_ok())
	_code_edit.text_submitted.connect(func(_text: String) -> void: _on_confirmed())
	box.add_child(_code_edit)

	_message = Label.new()
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_message)
	_update_ok()
	_code_edit.grab_focus.call_deferred()

## Dialogs are created per use: once hidden (OK, Cancel, Escape) they are freed.
func _on_visibility_changed() -> void:
	if not visible:
		queue_free()


func _update_ok() -> void:
	get_ok_button().disabled = _busy or _code_edit.text.strip_edges().is_empty()


func _show_message(text: String, is_error: bool) -> void:
	_message.text = text
	_message.add_theme_color_override("font_color", ERROR_INK if is_error else INK)


func _on_confirmed() -> void:
	if _busy or get_ok_button().disabled:
		return
	_busy = true
	_update_ok()
	_show_message("Checking the code...", false)
	var result: Dictionary = await _repository.redeem_invite(_code_edit.text)
	if not is_inside_tree():
		return
	_busy = false
	if not result["ok"]:
		_show_message(str(result["message"]), true)
		_update_ok()
		return

	var status := str(result["status"])
	if status == CareTeamRepository.REDEEM_JOINED:
		hide()
		joined.emit(str(result["learner_id"]))
		return
	# invalid / locked / already_member: explain and stay open (already_member is not an error)
	_show_message(CareTeamMessages.for_redeem_status(status), status != CareTeamRepository.REDEEM_ALREADY_MEMBER)
	_update_ok()
