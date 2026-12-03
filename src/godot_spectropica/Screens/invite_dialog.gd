class_name InviteDialog
extends AcceptDialog
## "Invite CTM" for one Learner (Primary CTM only; the database enforces that). Creates an
## invite, hands the one-time code to the InviteDelivery (the Godot console for now), and
## lists the Learner's pending invites with a Cancel button each. The code itself is never
## shown in this dialog. Created per use and freed when closed.

const ERROR_INK := Color(0.60, 0.12, 0.10)
const INK := Color(0.13, 0.24, 0.19)

var _repository: CareTeamRepository
var _delivery: InviteDelivery
var _learner: Dictionary = {}
var _edit_check: CheckBox
var _create_button: Button
var _notice: Label
var _pending_box: VBoxContainer
var _busy := false


func setup(repository: CareTeamRepository, delivery: InviteDelivery, learner: Dictionary) -> void:
	_repository = repository
	_delivery = delivery
	_learner = learner


func _ready() -> void:
	title = "Invite CTM"
	ok_button_text = "Done"
	visibility_changed.connect(_on_visibility_changed)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.custom_minimum_size = Vector2(520, 0)
	add_child(box)

	var intro := Label.new()
	intro.text = "Invite someone to the Care Team of %s." % str(_learner.get("display_name", ""))
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(intro)

	_edit_check = CheckBox.new()
	_edit_check.text = "They can edit game settings"
	box.add_child(_edit_check)

	_create_button = Button.new()
	_create_button.text = "Create invite"
	_create_button.custom_minimum_size = Vector2(0, 44)
	_create_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_create_button.pressed.connect(_on_create_pressed)
	box.add_child(_create_button)

	_notice = Label.new()
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_notice)

	var pending_title := Label.new()
	pending_title.text = "Pending invites"
	pending_title.add_theme_font_size_override("font_size", 20)
	box.add_child(pending_title)

	_pending_box = VBoxContainer.new()
	_pending_box.add_theme_constant_override("separation", 6)
	box.add_child(_pending_box)

	# Never create an invite whose code nobody can see (for example in an exported build).
	if not _delivery.is_available():
		_create_button.disabled = true
		_edit_check.disabled = true
		_show_notice(_delivery.unavailable_reason(), true)

	_refresh_pending()

## Dialogs are created per use: once hidden (OK, Cancel, Escape) they are freed.
func _on_visibility_changed() -> void:
	if not visible:
		queue_free()


func _show_notice(text: String, is_error: bool) -> void:
	_notice.text = text
	_notice.add_theme_color_override("font_color", ERROR_INK if is_error else INK)


func _set_busy(busy: bool) -> void:
	_busy = busy
	_create_button.disabled = busy or not _delivery.is_available()


func _on_create_pressed() -> void:
	if _busy or not _delivery.is_available():
		return # never create an invite whose code cannot be delivered
	_set_busy(true)
	_show_notice("Creating the invite...", false)
	var created: Dictionary = await _repository.create_invite(str(_learner["id"]), _edit_check.button_pressed)
	if not is_inside_tree():
		return
	if not created["ok"]:
		_set_busy(false)
		_show_notice(str(created["message"]), true)
		return

	var delivered: Dictionary = _delivery.deliver(str(created["code"]), str(created["expires_at"]))
	if delivered["ok"]:
		_show_notice(str(delivered["notice"]), false)
	else:
		# The code could not be shown, so nobody can ever use this invite: take it back.
		await _repository.cancel_invite(str(created["invite_id"]))
		if not is_inside_tree():
			return
		_show_notice(str(delivered["notice"]), true)
	_set_busy(false)
	_refresh_pending()


func _refresh_pending() -> void:
	var result: Dictionary = await _repository.list_invites(str(_learner["id"]))
	if not is_inside_tree():
		return
	for child in _pending_box.get_children():
		_pending_box.remove_child(child)
		child.queue_free()

	if not result["ok"]:
		_pending_box.add_child(_row_label("Couldn't load the pending invites. %s" % str(result["message"]), ERROR_INK))
		return
	if result["invites"].is_empty():
		_pending_box.add_child(_row_label("No pending invites.", INK))
		return
	for invite in result["invites"]:
		_pending_box.add_child(_pending_row(invite))


func _pending_row(invite: Dictionary) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var text := "Expires %s" % InviteDelivery.readable_time(str(invite.get("expires_at", "")))
	if bool(invite.get("can_edit_game_settings", false)):
		text += "  ·  can edit game settings"
	var label := _row_label(text, INK)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	cancel.pressed.connect(_on_cancel_pressed.bind(str(invite.get("id", ""))))
	row.add_child(cancel)
	return row


func _row_label(text: String, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


func _on_cancel_pressed(invite_id: String) -> void:
	if _busy:
		return
	_set_busy(true)
	var result: Dictionary = await _repository.cancel_invite(invite_id)
	if not is_inside_tree():
		return
	_set_busy(false)
	if not result["ok"]:
		_show_notice(str(result["message"]), true)
	_refresh_pending()
