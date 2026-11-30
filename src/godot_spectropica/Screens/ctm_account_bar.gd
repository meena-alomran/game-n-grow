class_name CtmAccountBar
extends HBoxContainer
## "Signed in as ..." strip with Sign out / Sign out everywhere, added to the top of the
## dashboard. Built in code so the existing scene needs no new nodes.
## Sign out leaves the caregiver on the home screen. If the server can't be reached the
## caregiver is still signed out on this device and is told other devices may not be.

const HOME_SCREEN := "res://Screens/home_screen.tscn"

var _sign_out_button: Button
var _everywhere_button: Button
var _confirm: ConfirmationDialog
var _notice: AcceptDialog


func _ready() -> void:
	add_theme_constant_override("separation", 10)

	var who := Label.new()
	var shown_name := AuthService.get_display_name()
	var email := AuthService.get_email()
	who.text = "Signed in as %s" % (shown_name if not shown_name.is_empty() else email)
	if not shown_name.is_empty() and not email.is_empty():
		who.text += " (%s)" % email
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	who.add_theme_font_size_override("font_size", 18)
	add_child(who)

	_sign_out_button = _make_button("Sign out")
	_sign_out_button.pressed.connect(_on_sign_out_pressed)
	_everywhere_button = _make_button("Sign out everywhere")
	_everywhere_button.pressed.connect(func() -> void: _confirm.popup_centered())

	_confirm = ConfirmationDialog.new()
	_confirm.title = "Sign out everywhere"
	_confirm.dialog_text = "This signs you out on every device where you are signed in, including this one. Continue?"
	_confirm.ok_button_text = "Sign out everywhere"
	_confirm.cancel_button_text = "Cancel"
	_confirm.confirmed.connect(_on_sign_out_everywhere_confirmed)
	add_child(_confirm)

	_notice = AcceptDialog.new()
	_notice.title = "Signed out"
	_notice.ok_button_text = "OK"
	_notice.confirmed.connect(_go_home)
	_notice.canceled.connect(_go_home)
	add_child(_notice)


func _make_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 44)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	add_child(button)
	return button


func _set_busy(busy: bool) -> void:
	_sign_out_button.disabled = busy
	_everywhere_button.disabled = busy


func _on_sign_out_pressed() -> void:
	_set_busy(true)
	var confirmed: bool = await AuthService.sign_out()
	if confirmed:
		_go_home()
	else:
		_notice.dialog_text = "You are signed out on this device. The server couldn't be reached, so other devices may still be signed in."
		_notice.popup_centered()


func _on_sign_out_everywhere_confirmed() -> void:
	_set_busy(true)
	var confirmed: bool = await AuthService.sign_out_everywhere()
	if confirmed:
		_go_home()
	else:
		_notice.dialog_text = "You are signed out on this device, but the server couldn't be reached, so other devices may still be signed in. Try 'Sign out everywhere' again after signing back in."
		_notice.popup_centered()


func _go_home() -> void:
	get_tree().change_scene_to_file(HOME_SCREEN)
