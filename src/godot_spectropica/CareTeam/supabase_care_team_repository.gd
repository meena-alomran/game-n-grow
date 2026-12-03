class_name SupabaseCareTeamRepository
extends CareTeamRepository
## The real backend (Supabase). Reads go through the my_learners view and the invites
## table (column-level SELECT, row-level security); every change goes through the
## database functions from 002_learners_care_teams.sql / 003_invites.sql, because the
## tables accept no direct writes. All calls are made as the signed-in caregiver through
## AuthService.request_authed, so this class never sees a token.
##
## Request and reply shapes follow PostgREST conventions and are confirmed only by the
## manual two-account test (BACKEND_CONTEXT.md), not by the offline tests.

const LEARNER_COLUMNS := "id,display_name,is_primary,can_edit_game_settings,created_at,deletion_scheduled_at"
const INVITE_COLUMNS := "id,can_edit_game_settings,status,expires_at,created_at"

## func(method: HTTPClient.Method, path: String, body: Variant) -> Dictionary (awaitable).
## Unset in the app (AuthService is used); tests may pass their own.
var _requester: Callable


func _init(requester: Callable = Callable()) -> void:
	_requester = requester


# --- Learners -------------------------------------------------------------------------------

func list_learners() -> Dictionary:
	var result: Dictionary = await _call(HTTPClient.METHOD_GET,
		"/rest/v1/my_learners?select=%s&order=created_at.asc,id.asc" % LEARNER_COLUMNS)
	if not result["ok"]:
		return _failure(result)
	if not (result["data"] is Array):
		return _bad_response()
	return succeeded({"learners": _dictionaries(result["data"])})


func create_learner(display_name: String, guardian_basis: String) -> Dictionary:
	var problem := validate_learner_name(display_name)
	if not problem.is_empty():
		return failed("invalid_input", problem)
	if not is_guardian_basis(guardian_basis):
		return failed("invalid_input", "Choose whether you are the Learner's legal guardian or have the guardian's permission.")

	var result: Dictionary = await _rpc("create_learner",
		{"p_display_name": normalize_learner_name(display_name), "p_guardian_basis": guardian_basis})
	if not result["ok"]:
		return _failure(result, CareTeamMessages.CREATE_LEARNER)
	var new_id: Variant = result["data"]
	if not (new_id is String) or not AuthValidators.is_uuid(new_id):
		return _bad_response()
	return succeeded({"learner_id": new_id})


# --- Care Team --------------------------------------------------------------------------------

func list_care_team(learner_id: String) -> Dictionary:
	if not AuthValidators.is_uuid(learner_id):
		return _invalid_input()
	var result: Dictionary = await _rpc("list_care_team", {"p_learner": learner_id})
	if not result["ok"]:
		return _failure(result)
	if not (result["data"] is Array):
		return _bad_response()
	return succeeded({"members": _dictionaries(result["data"])})


func set_member_permission(learner_id: String, ctm_id: String, can_edit: bool) -> Dictionary:
	if not AuthValidators.is_uuid(learner_id) or not AuthValidators.is_uuid(ctm_id):
		return _invalid_input()
	var result: Dictionary = await _rpc("set_member_permission",
		{"p_learner": learner_id, "p_ctm": ctm_id, "p_can_edit": can_edit})
	if not result["ok"]:
		return _failure(result, CareTeamMessages.CHANGE_PERMISSION)
	return succeeded()


func remove_member(learner_id: String, ctm_id: String) -> Dictionary:
	if not AuthValidators.is_uuid(learner_id) or not AuthValidators.is_uuid(ctm_id):
		return _invalid_input()
	var result: Dictionary = await _rpc("remove_member", {"p_learner": learner_id, "p_ctm": ctm_id})
	if not result["ok"]:
		return _failure(result, CareTeamMessages.REMOVE_MEMBER)
	return succeeded()


# --- Invites ----------------------------------------------------------------------------------

func list_invites(learner_id: String) -> Dictionary:
	if not AuthValidators.is_uuid(learner_id):
		return _invalid_input()
	# Expired invites keep status 'active' in the table (expiry is derived from expires_at),
	# so they are filtered here with this device's clock (UTC). A few seconds of skew only
	# changes when an invite disappears from the list; the database decides what can be redeemed.
	var now := Time.get_datetime_string_from_system(true) + "Z"
	var result: Dictionary = await _call(HTTPClient.METHOD_GET,
		"/rest/v1/care_team_invites?select=%s&learner_id=eq.%s&status=eq.active&expires_at=gt.%s&order=created_at.desc"
		% [INVITE_COLUMNS, learner_id, now])
	if not result["ok"]:
		return _failure(result)
	if not (result["data"] is Array):
		return _bad_response()
	return succeeded({"invites": _dictionaries(result["data"])})


func create_invite(learner_id: String, can_edit_game_settings: bool) -> Dictionary:
	if not AuthValidators.is_uuid(learner_id):
		return _invalid_input()
	var result: Dictionary = await _rpc("create_invite",
		{"p_learner": learner_id, "p_can_edit": can_edit_game_settings})
	if not result["ok"]:
		return _failure(result, CareTeamMessages.CREATE_INVITE)
	var row := _first_row(result["data"])
	var invite_id: Variant = row.get("invite_id")
	var code: Variant = row.get("code")
	var expires_at: Variant = row.get("expires_at")
	if not (invite_id is String) or not AuthValidators.is_uuid(invite_id) \
			or not (code is String) or str(code).is_empty() or not (expires_at is String):
		return _bad_response()
	return succeeded({"invite_id": invite_id, "code": code, "expires_at": expires_at})


func cancel_invite(invite_id: String) -> Dictionary:
	if not AuthValidators.is_uuid(invite_id):
		return _invalid_input()
	var result: Dictionary = await _rpc("cancel_invite", {"p_invite": invite_id})
	if not result["ok"]:
		return _failure(result)
	return succeeded()


func redeem_invite(code: String) -> Dictionary:
	var typed := code.strip_edges()
	if typed.is_empty():
		return failed("invalid_input", "Enter the invite code.")
	if typed.length() > 64:
		# Never a real code; not worth a request (and it would not count as an attempt).
		return failed("invalid_input", CareTeamMessages.for_redeem_status(REDEEM_INVALID))

	var result: Dictionary = await _rpc("redeem_invite", {"p_code": typed})
	if not result["ok"]:
		return _failure(result)
	var row := _first_row(result["data"])
	var status: Variant = row.get("status")
	if not (status is String) or not REDEEM_STATUSES.has(status):
		return _bad_response()
	var learner_id := ""
	var raw_learner: Variant = row.get("learner_id") # JSON null for every status but 'joined'
	if raw_learner is String:
		learner_id = raw_learner
	if status == REDEEM_JOINED and not AuthValidators.is_uuid(learner_id):
		return _bad_response()
	return succeeded({"status": status, "learner_id": learner_id})


# --- Internals --------------------------------------------------------------------------------

func _rpc(function_name: String, body: Dictionary) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, "/rest/v1/rpc/" + function_name, body)


func _call(method: HTTPClient.Method, path: String, body: Variant = null) -> Dictionary:
	if _requester.is_valid():
		return await _requester.call(method, path, body)
	return await AuthService.request_authed(method, path, body)


func _failure(result: Dictionary, overrides: Dictionary = {}) -> Dictionary:
	var code: String = result["error_code"]
	if code.is_empty():
		code = "unknown"
	return failed(code, CareTeamMessages.for_error(code, int(result["status"]), overrides))


func _invalid_input() -> Dictionary:
	return failed("invalid_input", CareTeamMessages.for_error("invalid_input"))


func _bad_response() -> Dictionary:
	return failed("bad_response", CareTeamMessages.for_error("bad_response"))


## The Dictionary rows of a reply (anything else in the array is dropped).
static func _dictionaries(rows: Array) -> Array:
	var kept := []
	for row in rows:
		if row is Dictionary:
			kept.append(row)
	return kept


## First row of a table-returning RPC reply, or {} when the reply has another shape.
static func _first_row(data: Variant) -> Dictionary:
	if data is Array and not data.is_empty() and data[0] is Dictionary:
		return data[0]
	return {}
