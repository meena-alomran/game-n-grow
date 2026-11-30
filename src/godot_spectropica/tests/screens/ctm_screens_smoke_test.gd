extends SceneTree
## Loads the REAL caregiver screens in an isolated copy of the project (fake gateway,
## no network) and drives them: sign-up, redirect gate, sign-out, idle logout.
## Run through tests/run_auth_tests.ps1 (project C). It cannot judge how the screens
## look; it checks that they build, behave and navigate.

const UUID_A := "123e4567-e89b-12d3-a456-426614174000"
const PASSWORD := "correct horse battery staple"
const AUTH := "res://Screens/ctm_auth_screen.tscn"
const DASH := "res://Screens/dashboard_screen.tscn"
const SETTINGS := "res://Screens/ctm_settings_screen.tscn"
const DETAIL := "res://Screens/run_detail_screen.tscn"
const HOME := "res://Screens/home_screen.tscn"

var _passed := 0
var _failed := 0
var _svc: Node
var _fake: Node


func _initialize() -> void:
	_run()


func _ok(condition: bool, label: String) -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: " + label)


func _session_body() -> Dictionary:
	return {"access_token": "access-AAAA", "refresh_token": "refresh-AAAA", "expires_in": 3600,
		"expires_at": Time.get_unix_time_from_system() + 3600,
		"user": {"id": UUID_A, "email": "a@example.com"}}


func _profile_row() -> Dictionary:
	return {"id": UUID_A, "display_name": "Sam", "avatar_key": "avatar_1", "terms_version": "v0-draft",
		"terms_accepted_at": "x", "created_at": "x", "updated_at": "x"}


func _goto(path: String) -> void:
	change_scene_to_file(path)
	await _settle(path)


## Waits until the current scene is `path` and has had a few frames to run its _ready.
func _settle(path: String) -> void:
	var tries := 0
	while (current_scene == null or current_scene.scene_file_path != path) and tries < 180:
		await process_frame
		tries += 1
	for i in range(8):
		await process_frame


func _all(node: Node, type_name: String) -> Array:
	var found := []
	for child in node.find_children("*", type_name, true, false):
		found.append(child)
	return found


func _button(node: Node, text: String) -> Button:
	for b in _all(node, "Button"):
		if b.text == text:
			return b
	return null


func _reset() -> void:
	_svc._clear_session("test")
	_svc._pending_revoke_others = false
	_svc._write_file()
	_svc.last_signed_out_reason = ""
	_fake.reset()


func _run() -> void:
	await process_frame
	_svc = root.get_node("AuthService")
	_fake = root.get_node("SupabaseClient")
	await _svc.wait_until_ready()

	# ---- the sign-in screen builds
	await _goto(AUTH)
	var screen := current_scene
	_ok(screen.get_node("%Title").text == "Caregiver sign in", "sign-in title")
	var edits := _all(screen, "LineEdit")
	_ok(edits.size() == 2, "sign-in has two fields (got %d)" % edits.size())
	_ok(edits.size() == 2 and edits[1].secret, "the password field hides what is typed")
	_ok(_button(screen, "Sign in") != null and _button(screen, "Create an account") != null, "sign-in buttons exist")

	# ---- wrong password shows one generic message and clears the password
	_fake.queue = [_fake.failure(400, "invalid_credentials", "Invalid login credentials")]
	edits[0].text = "a@example.com"
	edits[1].text = "not the password"
	screen._on_sign_in_pressed()
	for i in range(12):
		await process_frame
	_ok(screen.get_node("%Status").text == "The email or password is incorrect.", "wrong password message")
	_ok(edits[1].text == "", "password field is cleared after an attempt")
	_ok(not _svc.is_signed_in(), "still signed out")

	_ok(screen.get_node("%BackButton").visible, "back arrow is shown on sign-in")

	# ---- sign-up form
	_button(screen, "Create an account").pressed.emit()
	await process_frame
	await process_frame
	_ok(screen.get_node("%Title").text == "Create a caregiver account", "sign-up title")
	edits = _all(screen, "LineEdit")
	_ok(edits.size() == 4, "sign-up has four fields (got %d)" % edits.size())
	var avatars := []
	for b in _all(screen, "Button"):
		if b.has_meta("avatar_key"):
			avatars.append(b)
	_ok(avatars.size() == 6, "six avatars (got %d)" % avatars.size())
	var checks := _all(screen, "CheckBox")
	_ok(checks.size() == 1, "only the terms check box (got %d)" % checks.size())
	_ok(_button(screen, "Back") == null and _button(screen, "Show password") == null, "no text Back button or Show-password button")
	_ok(screen.get_node("%BackButton").visible, "back arrow is shown on sign-up")
	_ok(screen.get_node("%BackButton").theme_type_variation == &"BackPill", "back button uses the shared Back pill")
	_ok(checks[0].theme_type_variation == &"TermsCheckBox", "terms check box uses the padded variation")
	_ok(edits[0].max_length == 24, "username box stops at 24 characters")
	var password_boxes := _all(screen, "LineEdit").filter(func(e: Node) -> bool: return e is PasswordField)
	_ok(password_boxes.size() == 2, "both password boxes are PasswordFields")

	# validation happens before any network call
	_fake.reset()
	screen._on_sign_up_pressed()
	await process_frame
	_ok(not screen.get_node("%Status").text.is_empty() and _fake.calls.is_empty(), "empty sign-up is stopped locally")

	var terms_box: CheckBox = checks[0]
	var eye_a: Button = edits[2].get_node("%EyeButton")
	var eye_b: Button = edits[3].get_node("%EyeButton")
	_ok(edits[2].secret and edits[3].secret, "password boxes start hidden")
	eye_a.button_pressed = true
	await process_frame
	_ok(not edits[2].secret and edits[3].secret, "each eye opens only its own box")
	eye_b.button_pressed = true
	await process_frame
	_ok(not edits[3].secret, "second eye opens the confirm box")
	eye_a.button_pressed = false
	eye_b.button_pressed = false
	await process_frame
	_ok(edits[2].secret and edits[3].secret, "closing the eyes hides them again")
	edits[2].text = "abc"
	edits[2].hide_password()
	_ok(edits[2].secret and not eye_a.button_pressed, "hide_password resets the box and its eye")
	edits[2].text = ""

	edits[0].text = "  Sam  "
	edits[1].text = "a@example.com"
	edits[2].text = PASSWORD
	edits[3].text = PASSWORD
	screen._on_sign_up_pressed()
	await process_frame
	_ok(_fake.calls.is_empty() and "terms" in screen.get_node("%Status").text.to_lower(), "terms must be accepted")

	terms_box.button_pressed = true
	_fake.queue = [_fake.success(_session_body()), _fake.success([_profile_row()], 201)]
	screen._on_sign_up_pressed()
	await _settle(DASH)
	_ok(current_scene.scene_file_path == DASH, "sign-up lands on the dashboard")
	_ok(_svc.is_signed_in() and _svc.get_display_name() == "Sam", "signed in with a profile")
	_ok(_fake.calls.size() >= 2 and _fake.calls[1]["body"]["avatar_key"] == "avatar_1", "default avatar was sent")

	# ---- dashboard shows the account bar
	var bars := current_scene.find_children("*", "CtmAccountBar", true, false)
	_ok(bars.size() == 1, "dashboard has the account bar")
	var who: Node = bars[0].get_child(0) if bars.size() == 1 else null # the bar's own "Signed in as" label
	_ok(who is Label and "Sam" in who.text and "a@example.com" in who.text,
		"the bar names the signed-in caregiver")

	# ---- sign out leaves for home and the caregiver area is closed again
	_fake.queue = [_fake.success(null, 204)]
	_button(bars[0], "Sign out").pressed.emit()
	await _settle(HOME)
	_ok(current_scene.scene_file_path == HOME and not _svc.is_signed_in(), "sign-out goes home and signs out")
	_ok(_svc._ctm_area_depth == 0, "leaving the caregiver area was recorded")

	# ---- gate: every caregiver screen redirects when signed out
	for path in [DASH, SETTINGS, DETAIL]:
		await _goto(path)
		await _settle(AUTH)
		_ok(current_scene.scene_file_path == AUTH, "signed out: %s redirects to sign-in" % path.get_file())
	_ok(_svc._ctm_area_depth == 0, "no caregiver area left open after redirects")

	# ---- home button: signed out -> sign-in screen
	await _goto(HOME)
	var modes: Node = current_scene.get_node("Center/Card/Menu/Modes")
	_ok(modes.get_child_count() == 2 and modes.get_node("LearnerMode/Text/Title").text == "Learner Mode"
		and modes.get_node("CtmMode/Text/Title").text == "CTM Mode", "home shows the Learner Mode and CTM Mode tiles")
	_ok(not current_scene.has_node("ProgressDialog"), "old Progress dialog is gone from home")
	modes.get_node("CtmMode").pressed.emit()
	await _settle(AUTH)
	_ok(current_scene.scene_file_path == AUTH, "home 'CTM Mode' goes to sign-in when signed out")
	_ok(not current_scene.get_node("%DevSignIn").visible, "no dev sign-in button without a dev_login.cfg")

	# ---- settings and run detail open when signed in
	_fake.queue = [_fake.success(_session_body()), _fake.success([_profile_row()])]
	await _svc.sign_in("a@example.com", PASSWORD)
	for path in [SETTINGS, DETAIL, DASH]:
		await _goto(path)
		_ok(current_scene.scene_file_path == path, "signed in: %s opens" % path.get_file())
	_ok(_svc._ctm_area_depth == 1, "exactly one caregiver area is open")
	_ok(current_scene.get_node("%BackButton").theme_type_variation == &"BackPill", "dashboard has the Back pill")
	_ok(_button(current_scene, "Back") == null, "dashboard no longer has a text Back button")
	current_scene.get_node("%BackButton").pressed.emit()
	await _settle(HOME)
	_ok(current_scene.scene_file_path == HOME, "dashboard arrow goes to the home screen")
	await _goto(DASH) # back in the caregiver area for the idle-logout check below
	_ok(_svc._ctm_area_depth == 1, "caregiver area reopened")

	# ---- idle logout while a caregiver screen is open
	_fake.queue = [_fake.success(null, 204)]
	_svc._last_activity = Time.get_unix_time_from_system() - 2000.0
	_svc._on_idle_timer()
	await _settle(AUTH)
	_ok(current_scene.scene_file_path == AUTH, "idle timeout sends the caregiver to sign-in")
	_ok("without activity" in current_scene.get_node("%Status").text, "and explains why")
	_ok(not _svc.is_signed_in(), "signed out after idle")

	_reset()
	print("ctm_screens_smoke_test: %d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
