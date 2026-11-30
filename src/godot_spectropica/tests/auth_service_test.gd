extends SceneTree
## Tests for AuthService against a fake gateway (no network). Run through
## tests/run_auth_tests.ps1, which builds an isolated project where the SupabaseClient
## autoload is tests/fakes/fake_supabase_client.gd. Do NOT run this in the real project.
## Exit code 0 = all passed.

const UUID_A := "123e4567-e89b-12d3-a456-426614174000"
const PASSWORD := "correct horse battery staple"
const ACCESS := "access-token-AAAA"
const REFRESH := "refresh-token-AAAA"

var _passed := 0
var _failed := 0
var _svc: Node
var _fake: Node


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame # let the tree finish starting before using nodes
	_svc = root.get_node("AuthService")
	_fake = root.get_node("SupabaseClient")
	await _svc.wait_until_ready()

	await _test_sign_in_ok()
	await _test_sign_in_failures()
	await _test_sign_in_profile_states()
	await _test_sign_up()
	await _test_single_flight_refresh()
	await _test_refresh_network_failure_keeps_session()
	await _test_theft_safeguard()
	await _test_sign_out()
	await _test_idle()
	await _test_restore()
	await _test_saved_file_contents()

	_reset()
	print("auth_service_test: %d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


# --- helpers -------------------------------------------------------------------------

func _ok(condition: bool, label: String) -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: " + label)


func _reset() -> void:
	_svc._clear_session("test")
	_svc._pending_revoke_others = false
	_svc._write_file()
	_fake.reset()


func _session_body(expires_in: int = 3600, user_id: String = UUID_A, access: String = ACCESS,
		refresh: String = REFRESH) -> Dictionary:
	return {"access_token": access, "refresh_token": refresh, "expires_in": expires_in,
		"expires_at": Time.get_unix_time_from_system() + expires_in,
		"user": {"id": user_id, "email": "a@example.com"}}


func _profile_row() -> Dictionary:
	return {"id": UUID_A, "display_name": "Sam", "avatar_key": "avatar_1", "terms_version": "v0-draft",
		"terms_accepted_at": "2026-11-29T00:00:00+00:00", "created_at": "2026-11-29T00:00:00+00:00",
		"updated_at": "2026-11-29T00:00:00+00:00"}


func _sign_in_normally() -> void:
	_fake.queue = [_fake.success(_session_body()), _fake.success([_profile_row()])]
	await _svc.sign_in("a@example.com", PASSWORD)
	_fake.calls.clear()


## Signed in, but the access token is about to expire, so the next use must refresh it.
func _sign_in_near_expiry() -> void:
	await _sign_in_normally()
	_svc._expires_at = Time.get_unix_time_from_system() + 30.0


func _paths() -> Array:
	var paths := []
	for call in _fake.calls:
		paths.append(call["path"])
	return paths


func _file_has_flag() -> bool:
	var config := ConfigFile.new()
	if config.load(_svc.SESSION_PATH) != OK:
		return false
	return bool(config.get_value("session", "pending_revoke_others", false))


# --- tests ---------------------------------------------------------------------------

func _test_sign_in_ok() -> void:
	_reset()
	_fake.queue = [_fake.success(_session_body()), _fake.success([_profile_row()])]
	var result: Dictionary = await _svc.sign_in("  a@example.com ", PASSWORD)
	_ok(result["ok"] and result["state"] == "signed_in", "sign-in succeeds")
	_ok(_svc.is_signed_in(), "signed in afterwards")
	_ok(_svc.get_display_name() == "Sam", "profile loaded")
	_ok(_fake.calls.size() == 2, "two requests: token, then profile")
	var first: Dictionary = _fake.calls[0]
	_ok(first["path"] == "/auth/v1/token?grant_type=password", "sign-in uses the password grant")
	_ok(first["token"] == "", "sign-in sends no user token")
	_ok(first["body"]["email"] == "a@example.com", "email is trimmed before sending")
	_ok(first["body"]["password"] == PASSWORD, "password is sent unchanged")
	var second: Dictionary = _fake.calls[1]
	_ok(second["token"] == ACCESS, "profile request carries the access token")
	_ok(second["path"].contains("id=eq." + UUID_A), "profile is requested by the signed-in user's id")
	_ok(not second["path"].contains("*"), "profile request lists explicit columns, no select=*")


func _test_sign_in_failures() -> void:
	_reset()
	_fake.queue = [_fake.failure(400, "invalid_credentials", "Invalid login credentials")]
	var wrong: Dictionary = await _svc.sign_in("a@example.com", PASSWORD)
	_ok(not wrong["ok"] and wrong["state"] == "error", "wrong password fails")
	_ok(not _svc.is_signed_in(), "not signed in after a failure")
	_ok(not wrong["message"].contains("Invalid login credentials"), "server text is not shown to the user")
	_fake.queue = [_fake.failure(400, "user_not_found", "x")]
	var unknown: Dictionary = await _svc.sign_in("zz@example.com", PASSWORD)
	_ok(unknown["message"] == wrong["message"], "unknown email and wrong password look the same")
	_fake.reset()
	var empty: Dictionary = await _svc.sign_in("", "")
	_ok(not empty["ok"] and _fake.calls.is_empty(), "empty form never reaches the network")
	_fake.queue = [_fake.failure(0, "network", "x", true)]
	var offline: Dictionary = await _svc.sign_in("a@example.com", PASSWORD)
	_ok(offline["message"].contains("internet"), "offline sign-in explains the connection")
	# A response that is not a proper session must not sign anyone in.
	_fake.queue = [_fake.success({"access_token": ACCESS, "refresh_token": REFRESH, "user": {"id": "x=1&id=eq.2"}})]
	var bad_id: Dictionary = await _svc.sign_in("a@example.com", PASSWORD)
	_ok(not bad_id["ok"] and not _svc.is_signed_in(), "a non-UUID user id is rejected")
	_fake.queue = [_fake.success({"access_token": "", "refresh_token": "", "user": {"id": UUID_A}})]
	var empty_tokens: Dictionary = await _svc.sign_in("a@example.com", PASSWORD)
	_ok(not empty_tokens["ok"], "empty tokens are rejected")


func _test_sign_in_profile_states() -> void:
	_reset()
	_fake.queue = [_fake.success(_session_body()), _fake.success([])]
	var missing: Dictionary = await _svc.sign_in("a@example.com", PASSWORD)
	_ok(missing["ok"] and missing["state"] == "profile_missing" and _svc.is_signed_in(),
		"signed in without a profile row -> profile_missing")
	_reset()
	_fake.queue = [_fake.success(_session_body()), _fake.failure(0, "network", "x", true)]
	var broken: Dictionary = await _svc.sign_in("a@example.com", PASSWORD)
	_ok(broken["state"] == "profile_error" and _svc.is_signed_in(), "profile load failure -> profile_error")
	# finishing the profile afterwards
	_fake.reset()
	_fake.queue = [_fake.success([_profile_row()], 201)]
	var created: Dictionary = await _svc.create_profile("  Sam ", "avatar_1")
	_ok(created["ok"] and _svc.get_display_name() == "Sam", "create_profile stores the returned row")
	var call: Dictionary = _fake.calls[0]
	_ok(call["method"] == HTTPClient.METHOD_POST and call["path"] == "/rest/v1/ctm_profiles", "profile POST target")
	var keys: Array = call["body"].keys()
	keys.sort()
	_ok(keys == ["avatar_key", "display_name", "id", "terms_version"],
		"profile insert sends only the four writable columns")
	_ok(call["body"]["id"] == UUID_A and call["body"]["display_name"] == "Sam",
		"profile insert uses the session's own id and the trimmed name")
	_fake.reset()
	_fake.queue = [_fake.failure(409, "23505", "duplicate"), _fake.success([_profile_row()])]
	var again: Dictionary = await _svc.create_profile("Sam", "avatar_1")
	_ok(again["ok"], "a duplicate profile is treated as 'already exists' and loaded")
	_fake.reset()
	var invalid: Dictionary = await _svc.create_profile("Sam", "not_an_avatar")
	_ok(not invalid["ok"] and _fake.calls.is_empty(), "invalid avatar never reaches the network")
	_fake.queue = [_fake.success([_profile_row()])]
	var updated: Dictionary = await _svc.update_profile("Sam", "avatar_2")
	_ok(updated["ok"], "update_profile ok")
	var patch: Dictionary = _fake.calls[0]
	_ok(patch["method"] == HTTPClient.METHOD_PATCH and patch["path"] == "/rest/v1/ctm_profiles?id=eq." + UUID_A,
		"update targets only the caller's own row")
	var patch_keys: Array = patch["body"].keys()
	patch_keys.sort()
	_ok(patch_keys == ["avatar_key", "display_name"], "update sends only the two updatable columns")


func _test_sign_up() -> void:
	_reset()
	_fake.queue = [_fake.success(_session_body()), _fake.success([_profile_row()], 201)]
	var result: Dictionary = await _svc.sign_up("a@example.com", PASSWORD, PASSWORD, "Sam", "avatar_1", true)
	_ok(result["ok"] and result["state"] == "signed_in" and _svc.is_signed_in(), "sign-up with a session signs in")
	_ok(_fake.calls[0]["path"] == "/auth/v1/signup", "sign-up endpoint")
	_ok(_fake.calls[0]["body"].keys().size() == 2, "sign-up sends only email and password")
	_ok(_fake.calls[1]["body"]["terms_version"] == AuthValidators.TERMS_VERSION, "terms version recorded")
	_reset()
	_fake.queue = [_fake.success({"id": UUID_A, "email": "a@example.com"})]
	var verify: Dictionary = await _svc.sign_up("a@example.com", PASSWORD, PASSWORD, "Sam", "avatar_1", true)
	_ok(verify["ok"] and verify["state"] == "needs_verification" and not _svc.is_signed_in(),
		"user object without a session -> needs_verification, not signed in")
	_ok(_fake.calls.size() == 1, "no profile request without a session")
	_reset()
	_fake.queue = [_fake.failure(422, "user_already_exists", "User already registered")]
	var dup: Dictionary = await _svc.sign_up("a@example.com", PASSWORD, PASSWORD, "Sam", "avatar_1", true)
	_ok(not dup["ok"] and dup["message"].contains("already an account"), "duplicate email message")
	_reset()
	var bad: Dictionary = await _svc.sign_up("a@example.com", "short", "short", "Sam", "avatar_1", true)
	_ok(not bad["ok"] and _fake.calls.is_empty(), "weak password stopped before the network")
	var no_terms: Dictionary = await _svc.sign_up("a@example.com", PASSWORD, PASSWORD, "Sam", "avatar_1", false)
	_ok(not no_terms["ok"] and _fake.calls.is_empty(), "unchecked terms stopped before the network")
	_reset()
	_fake.queue = [_fake.success(_session_body()), _fake.failure(0, "network", "x", true)]
	var partial: Dictionary = await _svc.sign_up("a@example.com", PASSWORD, PASSWORD, "Sam", "avatar_1", true)
	_ok(partial["ok"] and partial["state"] == "profile_missing" and _svc.is_signed_in(),
		"profile insert failure after sign-up -> profile_missing, still signed in")


func _test_single_flight_refresh() -> void:
	_reset()
	await _sign_in_near_expiry()
	_fake.queue = [_fake.success(_session_body(3600, UUID_A, "access-token-BBBB", "refresh-token-BBBB"))]
	var results := []
	var runner := func() -> void:
		var ok: bool = await _svc.ensure_fresh_token()
		results.append(ok)
	runner.call()
	runner.call()
	runner.call()
	while results.size() < 3:
		await process_frame
	_ok(results == [true, true, true], "all three callers get a fresh token")
	var refresh_calls := 0
	for call in _fake.calls:
		if str(call["path"]).contains("grant_type=refresh_token"):
			refresh_calls += 1
	_ok(refresh_calls == 1, "three simultaneous callers cause exactly ONE refresh (got %d)" % refresh_calls)
	_ok(_fake.calls[0]["body"]["refresh_token"] == REFRESH, "refresh sends the saved refresh token")
	_ok(_svc._access_token == "access-token-BBBB", "new access token is in use")
	_fake.reset()
	var fresh: bool = await _svc.ensure_fresh_token()
	_ok(fresh and _fake.calls.is_empty(), "no refresh while the token is far from expiry")


func _test_refresh_network_failure_keeps_session() -> void:
	_reset()
	await _sign_in_near_expiry()
	_fake.reset()
	_fake.queue = [_fake.failure(0, "network", "x", true)]
	var ok: bool = await _svc.ensure_fresh_token()
	_ok(not ok, "offline refresh reports failure")
	_ok(_svc.is_signed_in(), "an offline refresh does not sign the caregiver out")
	_ok(_svc._refresh_token == REFRESH, "the refresh token is kept for a later retry")


func _test_theft_safeguard() -> void:
	_reset()
	await _sign_in_near_expiry()
	_fake.reset()
	var reasons := []
	var listener := func(reason: String) -> void: reasons.append(reason)
	_svc.signed_out.connect(listener)
	_fake.queue = [_fake.failure(400, "refresh_token_already_used", "Already Used")]
	var ok: bool = await _svc.ensure_fresh_token()
	_svc.signed_out.disconnect(listener)
	_ok(not ok and not _svc.is_signed_in(), "a reused refresh token signs the caregiver out")
	_ok(reasons == ["possible_theft"], "the sign-out reason is possible_theft")
	_ok(_svc.consume_sign_out_notice().contains("safety"), "the sign-in screen gets a notice about it")
	_ok(_svc.consume_sign_out_notice() == "", "the notice is shown only once")
	_ok(_file_has_flag(), "the 'end other sessions' flag is saved")
	var config := ConfigFile.new()
	_ok(config.load(_svc.SESSION_PATH) == OK and str(config.get_value("session", "refresh_token", "x")) == "",
		"no refresh token is kept on disk after suspected theft")

	# The next sign-in must end all other sessions, with the NEW session's token.
	_fake.reset()
	_fake.queue = [_fake.success(_session_body(3600, UUID_A, "access-token-CCCC", "refresh-token-CCCC")),
		_fake.success(null, 204), _fake.success([_profile_row()])]
	await _svc.sign_in("a@example.com", PASSWORD)
	_ok(_paths() == ["/auth/v1/token?grant_type=password", "/auth/v1/logout?scope=others", _fake.calls[2]["path"]],
		"sign-in after suspected theft calls logout?scope=others")
	_ok(_fake.calls[1]["token"] == "access-token-CCCC", "scope=others is called with the NEW session's token")
	_ok(not _file_has_flag(), "the flag is cleared once the server confirmed")

	# If that call fails, the flag stays so it is retried at the next sign-in.
	_reset()
	_svc._pending_revoke_others = true
	_svc._write_file()
	_fake.queue = [_fake.success(_session_body()), _fake.failure(0, "network", "x", true), _fake.success([_profile_row()])]
	await _svc.sign_in("a@example.com", PASSWORD)
	_ok(_file_has_flag(), "the flag survives a failed 'end other sessions' call")


func _test_sign_out() -> void:
	_reset()
	await _sign_in_normally()
	_fake.queue = [_fake.success(null, 204)]
	var confirmed: bool = await _svc.sign_out()
	_ok(confirmed and not _svc.is_signed_in(), "sign-out clears the session and the server confirms")
	_ok(_fake.calls[0]["path"] == "/auth/v1/logout?scope=local" and _fake.calls[0]["token"] == ACCESS,
		"sign-out calls logout?scope=local with the access token")
	_ok(not FileAccess.file_exists(_svc.SESSION_PATH), "the remembered login file is deleted on sign-out")
	_reset()
	await _sign_in_normally()
	_fake.queue = [_fake.failure(0, "network", "x", true)]
	var offline: bool = await _svc.sign_out()
	_ok(not offline and not _svc.is_signed_in(), "sign-out works locally even when the server can't be reached")
	_reset()
	await _sign_in_normally()
	_fake.queue = [_fake.success(null, 204)]
	var everywhere: bool = await _svc.sign_out_everywhere()
	_ok(everywhere and _fake.calls[0]["path"] == "/auth/v1/logout?scope=global", "sign out everywhere uses scope=global")
	_ok(not _svc.is_signed_in(), "signed out after sign out everywhere")


func _test_idle() -> void:
	_reset()
	await _sign_in_normally()
	_fake.queue = [_fake.success(null, 204)]
	_svc._last_activity = Time.get_unix_time_from_system() - 1000.0 # more than 15 minutes ago
	var allowed: bool = await _svc.guard_screen()
	_ok(not allowed and not _svc.is_signed_in(), "a caregiver screen is refused after 15 minutes idle")
	_ok(not _fake.calls.is_empty() and _fake.calls[0]["path"] == "/auth/v1/logout?scope=local",
		"idle expiry also ends the session on the server")
	_reset()
	await _sign_in_normally()
	_svc._last_activity = Time.get_unix_time_from_system() - 60.0
	var recent: bool = await _svc.guard_screen()
	_ok(recent and _svc.is_signed_in(), "a caregiver who was active a minute ago may continue")
	_reset()
	var nobody: bool = await _svc.guard_screen()
	_ok(not nobody, "guard_screen is false when nobody is signed in")


func _test_restore() -> void:
	# Recent activity: the saved login is used.
	_reset()
	_write_saved_login(REFRESH, Time.get_unix_time_from_system() - 60.0, false)
	_fake.queue = [_fake.success(_session_body(3600, UUID_A, "access-token-DDDD", "refresh-token-DDDD")),
		_fake.success([_profile_row()])]
	var restored: Node = await _new_service()
	_ok(restored.is_signed_in() and restored.get_display_name() == "Sam", "recent saved login is restored")
	_ok(_fake.calls[0]["body"]["refresh_token"] == REFRESH, "restore refreshes with the saved token")
	restored.queue_free()

	# Idle too long: restored only to be ended on the server.
	_reset()
	_write_saved_login(REFRESH, Time.get_unix_time_from_system() - 5000.0, false)
	_fake.queue = [_fake.success(_session_body(3600, UUID_A, "access-token-EEEE", "refresh-token-EEEE")),
		_fake.success(null, 204)]
	var stale: Node = await _new_service()
	_ok(not stale.is_signed_in(), "a saved login idle for too long is not restored")
	_ok(str(_fake.calls[1]["path"]) == "/auth/v1/logout?scope=local", "...and its server session is ended")
	stale.queue_free()

	# Reused token at launch: treated as possible theft.
	_reset()
	_write_saved_login(REFRESH, Time.get_unix_time_from_system() - 60.0, false)
	_fake.queue = [_fake.failure(400, "refresh_token_already_used", "x")]
	var theft: Node = await _new_service()
	_ok(not theft.is_signed_in() and theft._pending_revoke_others, "reused token at launch -> signed out and flagged")
	theft.queue_free()

	# Dead token at launch: forgotten quietly.
	_reset()
	_write_saved_login(REFRESH, Time.get_unix_time_from_system() - 60.0, false)
	_fake.queue = [_fake.failure(400, "refresh_token_not_found", "x")]
	var dead: Node = await _new_service()
	_ok(not dead.is_signed_in() and not FileAccess.file_exists(_svc.SESSION_PATH), "dead saved token is deleted")
	dead.queue_free()

	# No network at launch: keep the saved login for later.
	_reset()
	_write_saved_login(REFRESH, Time.get_unix_time_from_system() - 60.0, false)
	_fake.queue = [_fake.failure(0, "network", "x", true)]
	var offline: Node = await _new_service()
	_ok(not offline.is_signed_in() and FileAccess.file_exists(_svc.SESSION_PATH), "offline launch keeps the saved login")
	offline.queue_free()


func _test_saved_file_contents() -> void:
	_reset()
	_fake.queue = [_fake.success(_session_body()), _fake.success([_profile_row()])]
	await _svc.sign_in("a@example.com", PASSWORD)
	var text := FileAccess.get_file_as_string(_svc.SESSION_PATH)
	_ok(text.contains(REFRESH), "the file holds the refresh token")
	_ok(not text.contains(ACCESS), "the file does not hold the access token")
	_ok(not text.contains(PASSWORD), "the file does not hold the password")
	_ok(not text.contains("a@example.com"), "the file does not hold the email address")


func _write_saved_login(refresh_token: String, last_activity: float, pending: bool) -> void:
	var config := ConfigFile.new()
	config.set_value("session", "refresh_token", refresh_token)
	config.set_value("session", "last_activity", last_activity)
	config.set_value("session", "pending_revoke_others", pending)
	config.save(_svc.SESSION_PATH)


## A second AuthService instance, so the launch-time restore path can be exercised.
func _new_service() -> Node:
	var service: Node = load("res://Auth/auth_service.gd").new()
	root.add_child(service)
	await service.wait_until_ready()
	return service
