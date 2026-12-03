class_name CtmAuthScreen
extends Control
## Caregiver (CTM) sign-in / sign-up screen, plus a "finish your profile" step.
## All account logic lives in AuthService; this screen only collects input, shows
## messages and navigates. The UI below the title is built in code (like the other
## caregiver screens) to keep the scene small.
##
## Other caregiver screens (dashboard, settings, run detail) call CtmAuthScreen.begin(self)
## first thing in _ready(); it sends the caregiver here if they are not signed in.
## NOTE: that is screen gating, not data protection (see AuthService).

const HOME_SCREEN := "res://Screens/home_screen.tscn"
const HUB_SCREEN := "res://Screens/ctm_hub_screen.tscn"
const AUTH_SCREEN := "res://Screens/ctm_auth_screen.tscn"
const PASSWORD_FIELD := preload("res://Screens/password_field.tscn")
## Development shortcut: a git-ignored file with real test accounts (see dev_login.example.cfg).
## Section [dev] is the first button, [dev2] the second.
const DEV_LOGIN_FILE := "res://dev_login.cfg"

## Shown until real terms exist. The screen says so plainly.
const TERMS_PLACEHOLDER := "PLACEHOLDER TEXT. The team will replace this with the real terms of use and privacy notice before anyone outside the team uses Spectropica. Until then this account is for testing only. Do not enter information about a real child."
const AVATAR_COLORS := [
	Color(0.55, 0.78, 0.64), Color(0.96, 0.78, 0.45), Color(0.62, 0.74, 0.92),
	Color(0.92, 0.66, 0.66), Color(0.78, 0.70, 0.90), Color(0.70, 0.84, 0.88),
]
const INK := Color(0.13, 0.24, 0.19)
const ERROR_INK := Color(0.60, 0.12, 0.10)

enum Mode { SIGN_IN, SIGN_UP, FINISH_PROFILE, PROFILE_ERROR }

@onready var title_label: Label = %Title
@onready var status_label: Label = %Status
@onready var page: VBoxContainer = %Page
@onready var back_button: Button = %BackButton
@onready var dev_sign_in_button: Button = %DevSignIn
@onready var dev_sign_in_button_2: Button = %DevSignIn2

var _mode := Mode.SIGN_IN
var _busy := false
var _name_edit: LineEdit
var _email_edit: LineEdit
var _password_edit: LineEdit
var _confirm_edit: LineEdit
var _terms_check: CheckBox
var _avatar_group := ButtonGroup.new()
var _avatar_buttons: Array[Button] = []
var _action_buttons: Array[Button] = [] ## disabled while a request runs


## Called first thing by every caregiver screen. Returns true if the caregiver may
## stay. Otherwise it sends them to the sign-in screen and returns false: the caller
## must stop. Also sends them there if the session ends while the screen is open
## (for example after the idle limit), and tracks activity for the idle limit.
static func begin(screen: Node) -> bool:
	if not await AuthService.guard_screen():
		screen.get_tree().change_scene_to_file.call_deferred(AUTH_SCREEN)
		return false

	AuthService.enter_ctm_area()
	var on_signed_out := func(reason: String) -> void:
		# A sign-out the caregiver asked for is handled by the button that asked.
		if reason != "sign_out" and screen.is_inside_tree():
			screen.get_tree().change_scene_to_file.call_deferred(AUTH_SCREEN)
	AuthService.signed_out.connect(on_signed_out)
	var on_exit := func() -> void:
		AuthService.leave_ctm_area()
		if AuthService.signed_out.is_connected(on_signed_out):
			AuthService.signed_out.disconnect(on_signed_out)
	screen.tree_exiting.connect(on_exit, CONNECT_ONE_SHOT)
	return true


func _ready() -> void:
	page.add_theme_constant_override("separation", 12)
	await AuthService.wait_until_ready()
	var notice := AuthService.consume_sign_out_notice() # read before guard_screen may end an idle session

	if await AuthService.guard_screen():
		if AuthService.profile.is_empty():
			_show(Mode.FINISH_PROFILE)
			_set_status("Your account needs a few more details.", false)
		else:
			get_tree().change_scene_to_file.call_deferred(HUB_SCREEN)
		return

	_show(Mode.SIGN_IN)
	var late_notice := AuthService.consume_sign_out_notice()
	if not late_notice.is_empty():
		notice = late_notice
	if not notice.is_empty():
		_set_status(notice, false)
	elif AuthService.is_signed_in():
		_set_status(AuthValidators.message_for_error("network"), true)


## Reads one development login (section "dev" or "dev2"). Returns {} (so no button is shown)
## unless the game runs from the Godot editor AND the git-ignored file exists with an email
## and a password in that section. Exported games never read it. The password is only ever
## passed to AuthService.sign_in.
static func _read_dev_login(section: String = "dev") -> Dictionary:
	if not OS.has_feature("editor"):
		return {}
	var config := ConfigFile.new()
	if config.load(DEV_LOGIN_FILE) != OK:
		return {}
	var email := str(config.get_value(section, "email", ""))
	var password := str(config.get_value(section, "password", ""))
	if email.is_empty() or password.is_empty():
		return {}
	return {"email": email, "password": password, "label": str(config.get_value(section, "label", "Dev sign-in"))}


func _update_dev_button() -> void:
	_update_one_dev_button(dev_sign_in_button, "dev")
	_update_one_dev_button(dev_sign_in_button_2, "dev2")


func _update_one_dev_button(button: Button, section: String) -> void:
	var login := _read_dev_login(section)
	button.visible = _mode == Mode.SIGN_IN and not login.is_empty()
	if not login.is_empty():
		button.text = str(login["label"])


# --- Building the screen ---------------------------------------------------------------

func _show(mode: Mode) -> void:
	_mode = mode
	for child in page.get_children():
		page.remove_child(child)
		child.queue_free()
	_name_edit = null
	_email_edit = null
	_password_edit = null
	_confirm_edit = null
	_terms_check = null
	_avatar_buttons.clear()
	_avatar_group = ButtonGroup.new()
	_action_buttons.clear()
	status_label.text = ""
	# The other two modes already have their own "Sign out" button.
	back_button.visible = mode == Mode.SIGN_IN or mode == Mode.SIGN_UP
	_update_dev_button()

	match mode:
		Mode.SIGN_IN:
			title_label.text = "Caregiver sign in"
			_build_sign_in()
		Mode.SIGN_UP:
			title_label.text = "Create a caregiver account"
			_build_sign_up()
		Mode.FINISH_PROFILE:
			title_label.text = "Finish setting up your account"
			_build_finish_profile()
		Mode.PROFILE_ERROR:
			title_label.text = "Signed in"
			_build_profile_error()
	_set_busy(false)


func _build_sign_in() -> void:
	_email_edit = _add_field("Email", "name@example.com", false)
	_email_edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS
	_password_edit = _add_field("Password", "Your password", true)
	_add_spacer(10)
	_add_button("Sign in", _on_sign_in_pressed, true)
	_add_button("Create an account", _on_switch_to_sign_up_pressed)
	_email_edit.text_submitted.connect(func(_t: String) -> void: _password_edit.grab_focus())
	_password_edit.text_submitted.connect(func(_t: String) -> void: _on_sign_in_pressed())
	_email_edit.grab_focus.call_deferred()


func _build_sign_up() -> void:
	_name_edit = _add_field("Username", "Pick a username", false)
	_name_edit.max_length = AuthValidators.MAX_DISPLAY_NAME_LENGTH
	_email_edit = _add_field("Email", "name@example.com", false)
	_email_edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS
	_password_edit = _add_field("Password", "At least %d characters" % AuthValidators.MIN_PASSWORD_LENGTH, true)
	_confirm_edit = _add_field("Confirm password", "Type the password again", true)
	_add_avatar_picker()
	_add_terms()
	_add_button("Create account", _on_sign_up_pressed, true)
	_add_button("I already have an account", _on_switch_to_sign_in_pressed)
	_confirm_edit.text_submitted.connect(func(_t: String) -> void: _on_sign_up_pressed())
	_name_edit.grab_focus.call_deferred()


func _build_finish_profile() -> void:
	_name_edit = _add_field("Username", "Pick a username", false)
	_name_edit.max_length = AuthValidators.MAX_DISPLAY_NAME_LENGTH
	_add_avatar_picker()
	_add_terms()
	_add_button("Save and continue", _on_finish_profile_pressed, true)
	_add_button("Sign out", _on_sign_out_pressed)
	_name_edit.grab_focus.call_deferred()


func _build_profile_error() -> void:
	var text := _make_label("You are signed in, but your profile couldn't be loaded.", 20)
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(text)
	_add_button("Try again", _on_retry_profile_pressed, true)
	_add_button("Sign out", _on_sign_out_pressed)


func _add_field(label_text: String, placeholder: String, secret: bool) -> LineEdit:
	page.add_child(_make_label(label_text, 20))
	var edit: LineEdit
	if secret:
		edit = PASSWORD_FIELD.instantiate() # has its own eye button; pasting is allowed
	else:
		edit = LineEdit.new()
		edit.max_length = 254
		edit.custom_minimum_size = Vector2(0, 50)
		edit.select_all_on_focus = true
		edit.context_menu_enabled = true
	edit.placeholder_text = placeholder
	page.add_child(edit)
	return edit


func _add_spacer(height: float) -> void:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, height)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.add_child(spacer)


func _add_avatar_picker() -> void:
	page.add_child(_make_label("Choose an avatar", 20))
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 8)
	row.add_theme_constant_override("v_separation", 8)
	page.add_child(row)
	for index in range(AuthValidators.AVATAR_KEYS.size()):
		var button := Button.new()
		button.toggle_mode = true
		button.button_group = _avatar_group
		button.text = "Avatar %d" % (index + 1)
		button.custom_minimum_size = Vector2(86, 56) # six fit in one row of the card
		button.add_theme_font_size_override("font_size", 16)
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.set_meta("avatar_key", AuthValidators.AVATAR_KEYS[index])
		var base: Color = AVATAR_COLORS[index % AVATAR_COLORS.size()]
		button.add_theme_stylebox_override("normal", _avatar_style(base, 0))
		button.add_theme_stylebox_override("hover", _avatar_style(base.lightened(0.15), 0))
		button.add_theme_stylebox_override("pressed", _avatar_style(base, 5)) # thick border = selected
		button.add_theme_stylebox_override("hover_pressed", _avatar_style(base, 5))
		button.add_theme_color_override("font_color", INK)
		button.add_theme_color_override("font_pressed_color", INK)
		button.add_theme_color_override("font_hover_color", INK)
		button.add_theme_color_override("font_hover_pressed_color", INK)
		row.add_child(button)
		_avatar_buttons.append(button)
	_avatar_buttons[0].set_pressed_no_signal(true) # a default, so the form can't be stuck


func _avatar_style(color: Color, border: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(14)
	style.set_border_width_all(border)
	style.border_color = INK
	style.set_content_margin_all(8)
	return style


func _add_terms() -> void:
	# One padded panel (theme variation "TermsPanel") holds the whole terms block.
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TermsPanel"
	page.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)
	var toggle := Button.new()
	toggle.text = "Show the terms (placeholder)"
	toggle.toggle_mode = true
	toggle.custom_minimum_size = Vector2(0, 46)
	toggle.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	box.add_child(toggle)
	var terms := _make_label(TERMS_PLACEHOLDER, 16)
	terms.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	terms.visible = false
	box.add_child(terms)
	toggle.toggled.connect(func(shown: bool) -> void:
		terms.visible = shown
		toggle.text = "Hide the terms" if shown else "Show the terms (placeholder)")
	_terms_check = CheckBox.new()
	_terms_check.text = "I accept the terms and privacy notice (version %s, placeholder)" % AuthValidators.TERMS_VERSION
	_terms_check.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_terms_check.theme_type_variation = &"TermsCheckBox" # padding comes from the theme
	_terms_check.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	box.add_child(_terms_check)


func _add_button(text: String, handler: Callable, primary: bool = false) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 56)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if primary:
		button.add_theme_stylebox_override("normal", _primary_style(Color(0.17, 0.35, 0.28)))
		button.add_theme_stylebox_override("hover", _primary_style(Color(0.22, 0.42, 0.34)))
		button.add_theme_stylebox_override("pressed", _primary_style(Color(0.22, 0.42, 0.34)))
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			button.add_theme_color_override(state, Color.WHITE)
	button.pressed.connect(handler)
	page.add_child(button)
	_action_buttons.append(button)
	return button


func _primary_style(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(14)
	style.set_content_margin_all(10)
	return style


func _make_label(text: String, size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	return label


func _set_status(text: String, is_error: bool = true) -> void:
	status_label.text = text
	status_label.add_theme_color_override("font_color", ERROR_INK if is_error else INK)


func _set_busy(busy: bool) -> void:
	_busy = busy
	back_button.disabled = busy
	dev_sign_in_button.disabled = busy
	dev_sign_in_button_2.disabled = busy
	for button in _action_buttons:
		if is_instance_valid(button):
			button.disabled = busy


func _selected_avatar() -> String:
	var pressed := _avatar_group.get_pressed_button()
	return str(pressed.get_meta("avatar_key", "")) if pressed != null else ""


func _clear_passwords() -> void:
	for edit in [_password_edit, _confirm_edit]:
		if edit != null:
			edit.clear()
			if edit is PasswordField:
				edit.hide_password()


# --- Actions -----------------------------------------------------------------------------

func _on_sign_in_pressed() -> void:
	if _busy:
		return
	var problem := AuthValidators.validate_sign_in(_email_edit.text, _password_edit.text)
	if not problem.is_empty():
		_set_status(problem)
		return
	_set_busy(true)
	_set_status("Signing in...", false)
	var result: Dictionary = await AuthService.sign_in(_email_edit.text, _password_edit.text)
	_clear_passwords()
	_after_auth(result)


func _on_dev_sign_in_pressed() -> void:
	_dev_sign_in("dev")


func _on_dev_sign_in_2_pressed() -> void:
	_dev_sign_in("dev2")


func _dev_sign_in(section: String) -> void:
	if _busy:
		return
	var login := _read_dev_login(section)
	if login.is_empty():
		return
	_set_busy(true)
	_set_status("Signing in...", false)
	var result: Dictionary = await AuthService.sign_in(str(login["email"]), str(login["password"]))
	_after_auth(result)


func _on_sign_up_pressed() -> void:
	if _busy:
		return
	var problem := AuthValidators.validate_sign_up(_email_edit.text, _password_edit.text,
		_confirm_edit.text, _name_edit.text, _selected_avatar(), _terms_check.button_pressed)
	if not problem.is_empty():
		_set_status(problem)
		return
	_set_busy(true)
	_set_status("Creating your account...", false)
	var email := _email_edit.text
	var result: Dictionary = await AuthService.sign_up(email, _password_edit.text,
		_confirm_edit.text, _name_edit.text, _selected_avatar(), _terms_check.button_pressed)
	_clear_passwords()
	_after_auth(result, email)


func _on_finish_profile_pressed() -> void:
	if _busy:
		return
	var problem := AuthValidators.validate_display_name(_name_edit.text)
	if problem.is_empty():
		problem = AuthValidators.validate_avatar_key(_selected_avatar())
	if problem.is_empty():
		problem = AuthValidators.validate_terms_accepted(_terms_check.button_pressed)
	if not problem.is_empty():
		_set_status(problem)
		return
	_set_busy(true)
	_set_status("Saving...", false)
	var result: Dictionary = await AuthService.create_profile(_name_edit.text, _selected_avatar())
	if result["ok"]:
		get_tree().change_scene_to_file(HUB_SCREEN)
	else:
		_set_busy(false)
		_set_status(result["message"])


func _on_retry_profile_pressed() -> void:
	if _busy:
		return
	_set_busy(true)
	_set_status("Loading your profile...", false)
	var result: Dictionary = await AuthService.load_profile()
	if not result["ok"]:
		_set_busy(false)
		_set_status(result["message"])
	elif AuthService.profile.is_empty():
		_show(Mode.FINISH_PROFILE)
		_set_status("Your account needs a few more details.", false)
	else:
		get_tree().change_scene_to_file(HUB_SCREEN)


func _on_sign_out_pressed() -> void:
	if _busy:
		return
	_set_busy(true)
	await AuthService.sign_out()
	_show(Mode.SIGN_IN)


## Decides where to go after sign_in / sign_up came back.
func _after_auth(result: Dictionary, email_for_next_screen: String = "") -> void:
	match str(result.get("state", "error")):
		"signed_in":
			get_tree().change_scene_to_file(HUB_SCREEN)
		"profile_missing":
			_show(Mode.FINISH_PROFILE)
			var extra := str(result.get("message", ""))
			_set_status(extra if not extra.is_empty() else "Your account needs a few more details.", not extra.is_empty())
		"profile_error":
			_show(Mode.PROFILE_ERROR)
			_set_status(str(result.get("message", "")))
		"needs_verification":
			_show(Mode.SIGN_IN)
			_email_edit.text = email_for_next_screen
			_set_status(str(result.get("message", "")), false)
		_:
			_set_busy(false)
			_set_status(str(result.get("message", "Something went wrong. Please try again.")))


func _on_switch_to_sign_up_pressed() -> void:
	if not _busy:
		_show(Mode.SIGN_UP)


func _on_switch_to_sign_in_pressed() -> void:
	if not _busy:
		_show(Mode.SIGN_IN)


func _on_back_pressed() -> void:
	if not _busy:
		get_tree().change_scene_to_file(HOME_SCREEN)
