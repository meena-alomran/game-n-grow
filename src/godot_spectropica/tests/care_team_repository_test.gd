extends SceneTree
## Tests for SupabaseCareTeamRepository against a fake gateway (no network): which requests
## it sends (path, body, token), how it reads the replies, how it words errors, and that
## bad input is stopped BEFORE any request. Run through tests/run_auth_tests.ps1 (project A).
## It cannot prove the real PostgREST reply shapes; the manual two-account test does that.
## Exit code 0 = all passed.

const UUID_A := "123e4567-e89b-12d3-a456-426614174000"
const UUID_L := "5f9c2d4e-1a2b-4c3d-8e4f-0123456789ab"
const UUID_X := "6a9c2d4e-1a2b-4c3d-8e4f-0123456789cd"
const UUID_I := "7b9c2d4e-1a2b-4c3d-8e4f-0123456789ef"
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
	await process_frame
	_svc = root.get_node("AuthService")
	_fake = root.get_node("SupabaseClient")
	await _svc.wait_until_ready()

	await _test_list_learners()
	await _test_create_learner()
	await _test_list_care_team()
	await _test_permission_and_removal()
	await _test_list_invites()
	await _test_create_invite()
	await _test_cancel_invite()
	await _test_redeem_invite()
	await _test_signed_out()
	await _test_injected_requester()

	_reset()
	print("care_team_repository_test: %d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


# --- helpers -------------------------------------------------------------------------

func _ok(condition: bool, label: String) -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: " + label)


## The repository is loaded at run time on purpose: it uses the AuthService autoload, and a
## script started with -s is compiled before the autoloads exist, so naming the class
## here would not compile. (The game itself loads it after the autoloads, like the screens.)
func _repo(requester: Callable = Callable()) -> CareTeamRepository:
	return load("res://CareTeam/supabase_care_team_repository.gd").new(requester)


func _reset() -> void:
	_svc._clear_session("test")
	_svc._pending_revoke_others = false
	_svc._write_file()
	_fake.reset()


func _sign_in() -> void:
	_reset()
	var session := {"access_token": ACCESS, "refresh_token": REFRESH, "expires_in": 3600,
		"expires_at": Time.get_unix_time_from_system() + 3600,
		"user": {"id": UUID_A, "email": "a@example.com"}}
	var profile := {"id": UUID_A, "display_name": "Sam", "avatar_key": "avatar_1", "terms_version": "v0-draft",
		"terms_accepted_at": "x", "created_at": "x", "updated_at": "x"}
	_fake.queue = [_fake.success(session), _fake.success([profile])]
	await _svc.sign_in("a@example.com", PASSWORD)
	_fake.reset()


## Asserts the repository sent exactly one request: method, path (exact or prefix), body, token.
func _sent_one(method: int, path: String, body: Variant, label: String, path_is_prefix: bool = false) -> void:
	_ok(_fake.calls.size() == 1, label + ": exactly one request (got %d)" % _fake.calls.size())
	if _fake.calls.is_empty():
		return
	var sent: Dictionary = _fake.calls[0]
	_ok(sent["method"] == method, label + ": method")
	var path_matches: bool = String(sent["path"]).begins_with(path) if path_is_prefix else sent["path"] == path
	_ok(path_matches, label + ": path (" + str(sent["path"]) + ")")
	_ok(sent["body"] == body, label + ": body (" + str(sent["body"]) + ")")
	_ok(sent["token"] == ACCESS, label + ": carries the signed-in caregiver's token")


func _no_requests(label: String) -> void:
	_ok(_fake.calls.is_empty(), label + ": no request was sent")


# --- tests ---------------------------------------------------------------------------

func _test_list_learners() -> void:
	await _sign_in()
	var repo := _repo()

	_fake.queue = [_fake.success([
		{"id": UUID_L, "display_name": "DEV Noor", "is_primary": true, "can_edit_game_settings": true},
		"not a row"])]
	var result: Dictionary = await repo.list_learners()
	_ok(result["ok"] and result["error"] == "", "list_learners: ok")
	_ok(result["learners"].size() == 1 and result["learners"][0]["display_name"] == "DEV Noor",
		"list_learners: rows parsed, junk dropped")
	_sent_one(HTTPClient.METHOD_GET, "/rest/v1/my_learners?select=", null, "list_learners", true)
	var path: String = _fake.calls[0]["path"]
	_ok(not path.contains("select=*"), "list_learners: explicit columns, no select=*")
	_ok(path.contains("order=created_at.asc"), "list_learners: stable order")

	_fake.reset()
	_fake.queue = [_fake.failure(0, "network", "x", true)]
	result = await repo.list_learners()
	_ok(not result["ok"] and result["error"] == "network", "list_learners: network error code")
	_ok("reach the server" in result["message"], "list_learners: network message")

	_fake.reset()
	_fake.queue = [_fake.failure(500, "", "boom")]
	result = await repo.list_learners()
	_ok(not result["ok"] and result["error"] == "unknown" and "problem" in result["message"],
		"list_learners: a 500 without a code becomes 'unknown' with a friendly message")

	_fake.reset()
	_fake.queue = [_fake.success({"not": "an array"})]
	result = await repo.list_learners()
	_ok(not result["ok"] and result["error"] == "bad_response", "list_learners: wrong reply shape")


func _test_create_learner() -> void:
	await _sign_in()
	var repo := _repo()

	var result: Dictionary = await repo.create_learner("   ", "legal_guardian")
	_ok(not result["ok"] and result["error"] == "invalid_input", "create_learner: blank name refused")
	result = await repo.create_learner("x".repeat(51), "legal_guardian")
	_ok(not result["ok"] and result["error"] == "invalid_input", "create_learner: 51 characters refused")
	# In the middle: String.strip_edges() also removes control characters at either END.
	result = await repo.create_learner("Sa\u0007m", "legal_guardian")
	_ok(not result["ok"] and result["error"] == "invalid_input", "create_learner: control character refused")
	result = await repo.create_learner("Sam", "something_else")
	_ok(not result["ok"] and result["error"] == "invalid_input", "create_learner: unknown guardian basis refused")
	result = await repo.create_learner("Sam", "")
	_ok(not result["ok"] and result["error"] == "invalid_input", "create_learner: no guardian basis refused")
	_no_requests("create_learner validation")

	_fake.queue = [_fake.success(UUID_L)]
	result = await repo.create_learner("  Sam  ", "permission_from_guardian")
	_ok(result["ok"] and result["learner_id"] == UUID_L, "create_learner: returns the new id")
	_sent_one(HTTPClient.METHOD_POST, "/rest/v1/rpc/create_learner",
		{"p_display_name": "Sam", "p_guardian_basis": "permission_from_guardian"}, "create_learner")

	_fake.reset()
	_fake.queue = [_fake.failure(400, "54000", "learner limit reached")]
	result = await repo.create_learner("Sam", "legal_guardian")
	_ok(not result["ok"] and result["error"] == "54000" and "25 Learners" in result["message"],
		"create_learner: the limit has its own message")

	_fake.reset()
	_fake.queue = [_fake.success("not-a-uuid")]
	result = await repo.create_learner("Sam", "legal_guardian")
	_ok(not result["ok"] and result["error"] == "bad_response", "create_learner: a non-uuid reply is refused")


func _test_list_care_team() -> void:
	await _sign_in()
	var repo := _repo()

	var result: Dictionary = await repo.list_care_team("not-a-uuid")
	_ok(not result["ok"] and result["error"] == "invalid_input", "list_care_team: bad id refused")
	_no_requests("list_care_team validation")

	_fake.queue = [_fake.success([
		{"ctm_id": UUID_A, "display_name": "Sam", "is_primary": true, "can_edit_game_settings": true},
		{"ctm_id": UUID_X, "display_name": "Noor", "is_primary": false, "can_edit_game_settings": false}])]
	result = await repo.list_care_team(UUID_L)
	_ok(result["ok"] and result["members"].size() == 2 and result["members"][1]["display_name"] == "Noor",
		"list_care_team: members parsed in order")
	_sent_one(HTTPClient.METHOD_POST, "/rest/v1/rpc/list_care_team", {"p_learner": UUID_L}, "list_care_team")

	_fake.reset()
	_fake.queue = [_fake.failure(403, "42501", "not allowed")]
	result = await repo.list_care_team(UUID_L)
	_ok(not result["ok"] and result["error"] == "42501" and "isn't allowed" in result["message"],
		"list_care_team: 'not allowed' is worded for the user")


func _test_permission_and_removal() -> void:
	await _sign_in()
	var repo := _repo()

	var result: Dictionary = await repo.set_member_permission(UUID_L, "bad", true)
	_ok(not result["ok"] and result["error"] == "invalid_input", "set_member_permission: bad id refused")
	result = await repo.remove_member("bad", UUID_X)
	_ok(not result["ok"] and result["error"] == "invalid_input", "remove_member: bad id refused")
	_no_requests("permission/removal validation")

	_fake.queue = [_fake.success(null, 204)]
	result = await repo.set_member_permission(UUID_L, UUID_X, true)
	_ok(result["ok"], "set_member_permission: ok on 204")
	_sent_one(HTTPClient.METHOD_POST, "/rest/v1/rpc/set_member_permission",
		{"p_learner": UUID_L, "p_ctm": UUID_X, "p_can_edit": true}, "set_member_permission")

	_fake.reset()
	_fake.queue = [_fake.failure(403, "42501", "not allowed")]
	result = await repo.set_member_permission(UUID_L, UUID_X, false)
	_ok(not result["ok"] and "Primary CTM" in result["message"], "set_member_permission: refusal names the Primary CTM")

	_fake.reset()
	_fake.queue = [_fake.success(null, 204)]
	result = await repo.remove_member(UUID_L, UUID_X)
	_ok(result["ok"], "remove_member: ok on 204")
	_sent_one(HTTPClient.METHOD_POST, "/rest/v1/rpc/remove_member",
		{"p_learner": UUID_L, "p_ctm": UUID_X}, "remove_member")

	_fake.reset()
	_fake.queue = [_fake.failure(400, "P0002", "not found")]
	result = await repo.remove_member(UUID_L, UUID_X)
	_ok(not result["ok"] and result["error"] == "P0002" and "can't be removed" in result["message"],
		"remove_member: 'not found' explains the Primary rule")


func _test_list_invites() -> void:
	await _sign_in()
	var repo := _repo()

	var result: Dictionary = await repo.list_invites("nope")
	_ok(not result["ok"] and result["error"] == "invalid_input", "list_invites: bad id refused")
	_no_requests("list_invites validation")

	_fake.queue = [_fake.success([{"id": UUID_I, "status": "active", "expires_at": "2026-12-05T12:00:00+00:00",
		"can_edit_game_settings": true, "created_at": "2026-12-03T12:00:00+00:00"}])]
	result = await repo.list_invites(UUID_L)
	_ok(result["ok"] and result["invites"].size() == 1 and result["invites"][0]["id"] == UUID_I, "list_invites: parsed")
	_sent_one(HTTPClient.METHOD_GET, "/rest/v1/care_team_invites?select=id,", null, "list_invites", true)
	var path: String = _fake.calls[0]["path"]
	_ok(path.contains("learner_id=eq." + UUID_L), "list_invites: filtered by Learner")
	_ok(path.contains("status=eq.active"), "list_invites: only active invites")
	_ok(path.contains("expires_at=gt.") and path.contains("Z&"), "list_invites: expired ones are filtered out (UTC time)")
	_ok(not path.contains("code"), "list_invites: never asks for a code or hash")


func _test_create_invite() -> void:
	await _sign_in()
	var repo := _repo()

	var result: Dictionary = await repo.create_invite("x", false)
	_ok(not result["ok"] and result["error"] == "invalid_input", "create_invite: bad id refused")
	_no_requests("create_invite validation")

	_fake.queue = [_fake.success([{"invite_id": UUID_I, "code": "ABCD2345", "expires_at": "2026-12-05T12:00:00+00:00"}])]
	result = await repo.create_invite(UUID_L, true)
	_ok(result["ok"] and result["invite_id"] == UUID_I and result["code"] == "ABCD2345"
		and result["expires_at"] == "2026-12-05T12:00:00+00:00", "create_invite: fields parsed")
	_sent_one(HTTPClient.METHOD_POST, "/rest/v1/rpc/create_invite",
		{"p_learner": UUID_L, "p_can_edit": true}, "create_invite")

	_fake.reset()
	_fake.queue = [_fake.failure(400, "54000", "too many active invites")]
	result = await repo.create_invite(UUID_L, false)
	_ok(not result["ok"] and "5 active invites" in result["message"], "create_invite: the invite limit has its own message")

	_fake.reset()
	_fake.queue = [_fake.failure(403, "42501", "not allowed")]
	result = await repo.create_invite(UUID_L, false)
	_ok(not result["ok"] and "Primary CTM" in result["message"], "create_invite: a non-primary is told why")

	_fake.reset()
	_fake.queue = [_fake.success([])]
	result = await repo.create_invite(UUID_L, false)
	_ok(not result["ok"] and result["error"] == "bad_response", "create_invite: an empty reply is refused")

	_fake.reset()
	_fake.queue = [_fake.success([{"invite_id": UUID_I, "code": "", "expires_at": "x"}])]
	result = await repo.create_invite(UUID_L, false)
	_ok(not result["ok"] and result["error"] == "bad_response", "create_invite: a reply without a code is refused")


func _test_cancel_invite() -> void:
	await _sign_in()
	var repo := _repo()

	var result: Dictionary = await repo.cancel_invite("x")
	_ok(not result["ok"] and result["error"] == "invalid_input", "cancel_invite: bad id refused")
	_no_requests("cancel_invite validation")

	_fake.queue = [_fake.success(null, 204)]
	result = await repo.cancel_invite(UUID_I)
	_ok(result["ok"], "cancel_invite: ok on 204")
	_sent_one(HTTPClient.METHOD_POST, "/rest/v1/rpc/cancel_invite", {"p_invite": UUID_I}, "cancel_invite")


func _test_redeem_invite() -> void:
	await _sign_in()
	var repo := _repo()

	var result: Dictionary = await repo.redeem_invite("   ")
	_ok(not result["ok"] and result["error"] == "invalid_input", "redeem_invite: blank code refused")
	result = await repo.redeem_invite("A".repeat(65))
	_ok(not result["ok"] and result["error"] == "invalid_input", "redeem_invite: an absurdly long code is refused")
	_no_requests("redeem_invite validation")

	_fake.queue = [_fake.success([{"status": "joined", "learner_id": UUID_L}])]
	result = await repo.redeem_invite("  abcd-2345 ")
	_ok(result["ok"] and result["status"] == "joined" and result["learner_id"] == UUID_L, "redeem_invite: joined")
	_sent_one(HTTPClient.METHOD_POST, "/rest/v1/rpc/redeem_invite", {"p_code": "abcd-2345"},
		"redeem_invite (code is trimmed, otherwise sent as typed)")

	for status in ["already_member", "invalid", "locked"]:
		_fake.reset()
		_fake.queue = [_fake.success([{"status": status, "learner_id": null}])]
		result = await repo.redeem_invite("ABCD2345")
		_ok(result["ok"] and result["status"] == status and result["learner_id"] == "",
			"redeem_invite: '%s' is a status, not an error, with an empty learner id" % status)

	_fake.reset()
	_fake.queue = [_fake.success([{"status": "mystery", "learner_id": null}])]
	result = await repo.redeem_invite("ABCD2345")
	_ok(not result["ok"] and result["error"] == "bad_response", "redeem_invite: an unknown status is refused")

	_fake.reset()
	_fake.queue = [_fake.success([{"status": "joined", "learner_id": null}])]
	result = await repo.redeem_invite("ABCD2345")
	_ok(not result["ok"] and result["error"] == "bad_response", "redeem_invite: 'joined' without a Learner id is refused")

	_fake.reset()
	_fake.queue = [_fake.failure(403, "42501", "profile required")]
	result = await repo.redeem_invite("ABCD2345")
	_ok(not result["ok"] and result["error"] == "42501", "redeem_invite: a database refusal is an error")


func _test_signed_out() -> void:
	_reset() # nobody is signed in
	var repo := _repo()
	var result: Dictionary = await repo.list_learners()
	_ok(not result["ok"] and result["error"] == "session_expired", "signed out: session_expired")
	_ok("signed out" in result["message"].to_lower(), "signed out: the message says so")
	_no_requests("signed out")


func _test_injected_requester() -> void:
	await _sign_in()
	var seen := []
	var requester := func(method: int, path: String, body: Variant) -> Dictionary:
		seen.append([method, path, body])
		return {"ok": true, "status": 200, "data": [], "error_code": "", "message": "", "network_error": false}
	var repo := _repo(requester)
	var result: Dictionary = await repo.list_learners()
	_ok(result["ok"] and seen.size() == 1, "injected requester is used")
	_no_requests("injected requester (the gateway is bypassed)")
