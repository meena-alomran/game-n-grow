extends Node
## Caregiver (CTM) account session for the dashboard: sign up, sign in, sign out,
## remembered login, token refresh, idle timeout and the theft safeguards.
## Talks to Supabase only through SupabaseClient. Learners never log in.
##
## IMPORTANT: this gates the caregiver SCREENS only. Real protection of data is the
## database (RLS), which for game_runs / game_settings is still open on purpose.
##
## Remembered login: only the refresh token, the user id and the time of the last
## caregiver activity are saved, in user://auth_session.cfg (never the password or the
## access token). That file is plain text in the user's profile, not a keychain.
## Phase 2 showed Supabase refuses a stale refresh token but does NOT end the session,
## so these safeguards matter (see BACKEND_CONTEXT.md):
##  * a refresh token reported as already used is treated as possible theft: the saved
##    login is deleted, the caregiver must sign in again, and after that sign-in every
##    OTHER session is ended (logout scope=others);
##  * "sign out everywhere" ends every session (scope=global);
##  * the session is ended after IDLE_LIMIT_SEC without caregiver activity.
## "Activity" counts only while a caregiver screen is open (enter_ctm_area), so a child
## playing a game cannot keep a caregiver session alive.
##
## Result dictionaries returned by sign_up/sign_in: {"ok": bool, "state": String,
## "message": String}. state is one of "signed_in", "profile_missing" (signed in, no
## profile row yet), "profile_error" (signed in, profile could not be loaded),
## "needs_verification" (sign-up done, email must be confirmed first), "error".

signal signed_in
## reason: "sign_out", "idle", "possible_theft", "session_ended"
signal signed_out(reason: String)
signal refresh_finished(ok: bool)
signal restore_finished

const SESSION_PATH := "user://auth_session.cfg"
const IDLE_LIMIT_SEC := 900.0 ## 15 minutes (Hazard SR-2, enforced here only: server timeouts are a paid feature)
const REFRESH_MARGIN_SEC := 60.0
const IDLE_CHECK_INTERVAL_SEC := 10.0
const ACTIVITY_SAVE_INTERVAL_SEC := 30.0
const PROFILE_COLUMNS := "id,display_name,avatar_key,terms_version,terms_accepted_at,created_at,updated_at"

## The caregiver's profile row, or empty if there is none yet.
var profile: Dictionary = {}
## Why the last session ended ("sign_out", "idle", "possible_theft", "session_ended").
## Screens read it once, through consume_sign_out_notice(), to explain what happened.
var last_signed_out_reason := ""

var _access_token := ""
var _refresh_token := ""
var _expires_at := 0.0
var _user_id := ""
var _email := ""
var _last_activity := 0.0
var _last_saved_activity := 0.0
var _pending_revoke_others := false
var _ctm_area_depth := 0
var _refresh_in_flight := false
var _restoring := true
var _idle_timer: Timer


func _ready() -> void:
	_idle_timer = Timer.new()
	_idle_timer.wait_time = IDLE_CHECK_INTERVAL_SEC
	_idle_timer.timeout.connect(_on_idle_timer)
	add_child(_idle_timer)
	_idle_timer.start()
	_restore_session() # not awaited: startup is never blocked


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and is_signed_in():
		_write_file() # keeps the last-activity time current


func _input(event: InputEvent) -> void:
	if _ctm_area_depth <= 0 or not is_signed_in():
		return
	if event is InputEventKey or event is InputEventMouseButton \
			or event is InputEventScreenTouch or event is InputEventScreenDrag:
		_last_activity = _now()


# --- State ----------------------------------------------------------------------

func is_signed_in() -> bool:
	return not _access_token.is_empty() and not _user_id.is_empty()


func get_email() -> String:
	return _email


func get_user_id() -> String:
	return _user_id


func get_display_name() -> String:
	return str(profile.get("display_name", ""))


## A one-time message for the sign-in screen explaining why the caregiver is signed out
## ("" when they signed out themselves or nothing happened).
func consume_sign_out_notice() -> String:
	var notice := AuthValidators.message_for_sign_out_reason(last_signed_out_reason)
	last_signed_out_reason = ""
	return notice


## Screens call this before showing anything: await AuthService.wait_until_ready().
func wait_until_ready() -> void:
	if _restoring:
		await restore_finished


## Called by every caregiver screen in _ready(); returns true if the screen may be
## shown. When false the caller should go to the sign-in screen.
func guard_screen() -> bool:
	await wait_until_ready()
	if not is_signed_in():
		return false
	if _now() - _last_activity > IDLE_LIMIT_SEC:
		await _end_session("idle")
		return false
	if not await ensure_fresh_token():
		return false
	_last_activity = _now()
	return true


## Caregiver screens call enter in _ready() and leave in _exit_tree().
func enter_ctm_area() -> void:
	_ctm_area_depth += 1
	_last_activity = _now()


func leave_ctm_area() -> void:
	_ctm_area_depth = maxi(0, _ctm_area_depth - 1)


# --- Sign up / in / out -----------------------------------------------------------

func sign_up(email: String, password: String, confirmation: String, display_name: String,
		avatar_key: String, terms_accepted: bool) -> Dictionary:
	# The screen checks these too; this is the last line of defence before the network.
	var problem := AuthValidators.validate_sign_up(
		email, password, confirmation, display_name, avatar_key, terms_accepted)
	if not problem.is_empty():
		return _result(false, "error", problem)

	var result: Dictionary = await SupabaseClient.request(HTTPClient.METHOD_POST, "/auth/v1/signup",
		{"email": email.strip_edges(), "password": password})
	if not result["ok"]:
		return _result(false, "error", AuthValidators.message_for_error(result["error_code"], result["status"]))

	if not _is_session_body(result["data"]):
		# Confirm email is ON on the project: no session until the address is verified.
		return _result(true, "needs_verification",
			"Check your email to confirm your account, then sign in.")

	_apply_session(result["data"])
	_last_activity = _now()
	var created: Dictionary = await create_profile(display_name, avatar_key)
	_write_file()
	signed_in.emit()
	if created["ok"]:
		return _result(true, "signed_in", "")
	return _result(true, "profile_missing", created["message"])


func sign_in(email: String, password: String) -> Dictionary:
	var problem := AuthValidators.validate_sign_in(email, password)
	if not problem.is_empty():
		return _result(false, "error", problem)

	var result: Dictionary = await SupabaseClient.request(HTTPClient.METHOD_POST,
		"/auth/v1/token?grant_type=password", {"email": email.strip_edges(), "password": password})
	if not result["ok"] or not _is_session_body(result["data"]):
		return _result(false, "error",
			AuthValidators.message_for_error(result["error_code"], result["status"], true))

	_apply_session(result["data"])
	_last_activity = _now()
	if _pending_revoke_others:
		await _revoke_other_sessions()
	var loaded: Dictionary = await load_profile()
	_write_file()
	signed_in.emit()
	if not loaded["ok"]:
		return _result(true, "profile_error", loaded["message"])
	if profile.is_empty():
		return _result(true, "profile_missing", "")
	return _result(true, "signed_in", "")


## Ends this session on the server (when reachable) and always clears it locally.
## Returns true if the server confirmed.
func sign_out() -> bool:
	return await _end_session("sign_out")


## Ends EVERY session of this account, on every device. Local state is cleared either
## way; the return value says whether the server confirmed.
func sign_out_everywhere() -> bool:
	if not is_signed_in():
		return false
	await ensure_fresh_token()
	var token := _access_token
	_clear_session("sign_out")
	var result: Dictionary = await SupabaseClient.request(HTTPClient.METHOD_POST,
		"/auth/v1/logout?scope=global", null, token)
	return result["ok"]


# --- Profile ------------------------------------------------------------------------

## Loads the signed-in caregiver's profile row into `profile` (empty if none exists).
func load_profile() -> Dictionary:
	var result: Dictionary = await _authed(HTTPClient.METHOD_GET,
		"/rest/v1/ctm_profiles?select=%s&id=eq.%s" % [PROFILE_COLUMNS, _user_id])
	if not result["ok"]:
		return _result(false, "error", AuthValidators.message_for_error(result["error_code"], result["status"]))
	var rows: Variant = result["data"]
	profile = rows[0] if (rows is Array and not rows.is_empty() and rows[0] is Dictionary) else {}
	return _result(true, "signed_in", "")


func create_profile(display_name: String, avatar_key: String) -> Dictionary:
	var clean_name := AuthValidators.normalize_display_name(display_name)
	var problem := AuthValidators.validate_display_name(clean_name)
	if problem.is_empty():
		problem = AuthValidators.validate_avatar_key(avatar_key)
	if not problem.is_empty():
		return _result(false, "error", problem)
	if not is_signed_in():
		return _result(false, "error", AuthValidators.message_for_error("session_expired"))

	var body := {"id": _user_id, "display_name": clean_name, "avatar_key": avatar_key,
		"terms_version": AuthValidators.TERMS_VERSION}
	var result: Dictionary = await _authed(HTTPClient.METHOD_POST, "/rest/v1/ctm_profiles", body,
		PackedStringArray(["Prefer: return=representation"]))
	if not result["ok"]:
		if result["error_code"] == "23505": # a profile exists already: just load it
			return await load_profile()
		return _result(false, "error", AuthValidators.message_for_error(result["error_code"], result["status"]))
	var rows: Variant = result["data"]
	if rows is Array and not rows.is_empty() and rows[0] is Dictionary:
		profile = rows[0]
	return _result(true, "signed_in", "")


func update_profile(display_name: String, avatar_key: String) -> Dictionary:
	var clean_name := AuthValidators.normalize_display_name(display_name)
	var problem := AuthValidators.validate_display_name(clean_name)
	if problem.is_empty():
		problem = AuthValidators.validate_avatar_key(avatar_key)
	if not problem.is_empty():
		return _result(false, "error", problem)
	if not is_signed_in():
		return _result(false, "error", AuthValidators.message_for_error("session_expired"))

	var result: Dictionary = await _authed(HTTPClient.METHOD_PATCH,
		"/rest/v1/ctm_profiles?id=eq.%s" % _user_id,
		{"display_name": clean_name, "avatar_key": avatar_key},
		PackedStringArray(["Prefer: return=representation"]))
	if not result["ok"]:
		return _result(false, "error", AuthValidators.message_for_error(result["error_code"], result["status"]))
	var rows: Variant = result["data"]
	if rows is Array and not rows.is_empty() and rows[0] is Dictionary:
		profile = rows[0]
	return _result(true, "signed_in", "")


# --- Tokens -------------------------------------------------------------------------

## True if a usable access token is available, refreshing it first when it is about to
## expire. Only ONE refresh runs at a time: refresh tokens are single-use, so two
## simultaneous refreshes would make the server see a reused token.
func ensure_fresh_token() -> bool:
	if not is_signed_in():
		return false
	if _expires_at - _now() > REFRESH_MARGIN_SEC:
		return true
	if _refresh_in_flight:
		var shared_ok: bool = await refresh_finished
		return shared_ok
	return await _refresh()


func _refresh() -> bool:
	_refresh_in_flight = true
	var result: Dictionary = await _refresh_with(_refresh_token)
	var ok: bool = result["ok"] and _is_session_body(result["data"])
	if ok:
		_apply_session(result["data"])
		_write_file()
	else:
		_handle_refresh_failure(result)
	_refresh_in_flight = false
	refresh_finished.emit(ok)
	return ok


func _refresh_with(token: String) -> Dictionary:
	return await SupabaseClient.request(HTTPClient.METHOD_POST,
		"/auth/v1/token?grant_type=refresh_token", {"refresh_token": token})


func _handle_refresh_failure(result: Dictionary) -> void:
	var code: String = result["error_code"]
	if AuthValidators.is_possible_theft(code):
		_pending_revoke_others = true
		_clear_session("possible_theft")
	elif result["network_error"]:
		pass # can't tell: keep the saved login and try again later
	else:
		_clear_session("session_ended")


## A data-API call made as the signed-in caregiver (refreshes the access token first).
## Used by data repositories (for example SupabaseCareTeamRepository) so they never see
## tokens. Same result dictionary as SupabaseClient.request; error_code "session_expired"
## when nobody is signed in.
func request_authed(method: HTTPClient.Method, path: String, body: Variant = null,
		extra_headers: PackedStringArray = PackedStringArray()) -> Dictionary:
	return await _authed(method, path, body, extra_headers)


func _authed(method: HTTPClient.Method, path: String, body: Variant = null,
		extra_headers: PackedStringArray = PackedStringArray()) -> Dictionary:
	if not await ensure_fresh_token():
		return SupabaseClient.failure(401, "session_expired", "No valid session.")
	return await SupabaseClient.request(method, path, body, _access_token, extra_headers)


func _revoke_other_sessions() -> void:
	var result: Dictionary = await SupabaseClient.request(HTTPClient.METHOD_POST,
		"/auth/v1/logout?scope=others", null, _access_token)
	if result["ok"]:
		_pending_revoke_others = false # otherwise it is retried at the next sign-in


# --- Session lifecycle ----------------------------------------------------------------

func _restore_session() -> void:
	var saved := _read_file()
	_pending_revoke_others = bool(saved.get("pending_revoke_others", false))
	var token: String = str(saved.get("refresh_token", ""))
	if token.is_empty() or not GameSettings.is_remote_configured():
		_finish_restore()
		return

	var last_activity := float(saved.get("last_activity", 0.0))
	var result: Dictionary = await _refresh_with(token)
	if result["ok"] and _is_session_body(result["data"]):
		_apply_session(result["data"])
		if _now() - last_activity > IDLE_LIMIT_SEC:
			# Too long since the caregiver last used a caregiver screen: end it for real on
			# the server too, so the saved token is dead and not just forgotten.
			await _end_session("idle")
		else:
			_last_activity = last_activity
			await load_profile()
			_write_file()
			signed_in.emit()
	else:
		_handle_refresh_failure(result)
	_finish_restore()


func _finish_restore() -> void:
	_restoring = false
	restore_finished.emit()


func _on_idle_timer() -> void:
	if _ctm_area_depth > 0 and is_signed_in() and _now() - _last_activity > IDLE_LIMIT_SEC:
		_end_session("idle") # not awaited
	elif is_signed_in() and _last_activity - _last_saved_activity >= ACTIVITY_SAVE_INTERVAL_SEC:
		_write_file()


## Clears the local session first (so the UI is never stuck), then tells the server.
## Returns true if the server confirmed.
func _end_session(reason: String) -> bool:
	if not is_signed_in():
		_clear_session(reason)
		return false
	await ensure_fresh_token() # an expired access token cannot sign itself out
	if not is_signed_in():
		return false # the refresh itself ended the session (already cleared and announced)
	var token := _access_token
	_clear_session(reason)
	if token.is_empty():
		return false
	var result: Dictionary = await SupabaseClient.request(HTTPClient.METHOD_POST,
		"/auth/v1/logout?scope=local", null, token)
	return result["ok"]


func _clear_session(reason: String) -> void:
	_access_token = ""
	_refresh_token = ""
	_expires_at = 0.0
	_user_id = ""
	_email = ""
	_last_activity = 0.0
	profile = {}
	last_signed_out_reason = reason
	_write_file()
	signed_out.emit(reason)


func _is_session_body(data: Variant) -> bool:
	if not (data is Dictionary):
		return false
	var dict: Dictionary = data
	var user: Variant = dict.get("user")
	return dict.get("access_token") is String and not str(dict["access_token"]).is_empty() \
		and dict.get("refresh_token") is String and not str(dict["refresh_token"]).is_empty() \
		and user is Dictionary and AuthValidators.is_uuid(str(user.get("id", "")))


## Only call after _is_session_body() returned true.
func _apply_session(data: Dictionary) -> void:
	_access_token = str(data["access_token"])
	_refresh_token = str(data["refresh_token"])
	if data.has("expires_at"):
		_expires_at = float(data["expires_at"])
	else:
		_expires_at = _now() + float(data.get("expires_in", 3600))
	var user: Dictionary = data["user"]
	_user_id = str(user["id"])
	_email = str(user.get("email", ""))


# --- Saved login ------------------------------------------------------------------------

func _read_file() -> Dictionary:
	var config := ConfigFile.new()
	if config.load(SESSION_PATH) != OK:
		return {}
	return {
		"refresh_token": config.get_value("session", "refresh_token", ""),
		"last_activity": config.get_value("session", "last_activity", 0.0),
		"pending_revoke_others": config.get_value("session", "pending_revoke_others", false),
	}


## Writes the remembered login, or the "end other sessions at next sign-in" flag alone,
## or deletes the file when there is nothing to keep.
func _write_file() -> void:
	if _refresh_token.is_empty() and not _pending_revoke_others:
		if FileAccess.file_exists(SESSION_PATH):
			DirAccess.remove_absolute(SESSION_PATH)
		return
	var config := ConfigFile.new()
	config.set_value("session", "refresh_token", _refresh_token)
	config.set_value("session", "last_activity", _last_activity)
	config.set_value("session", "pending_revoke_others", _pending_revoke_others)
	if config.save(SESSION_PATH) == OK:
		_last_saved_activity = _last_activity
	else:
		push_warning("AuthService: could not save the remembered login.") # no secrets in this message


# --- Helpers -----------------------------------------------------------------------------

static func _now() -> float:
	return Time.get_unix_time_from_system()


static func _result(ok: bool, state: String, message: String) -> Dictionary:
	return {"ok": ok, "state": state, "message": message}
