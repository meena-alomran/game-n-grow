class_name FakeCareTeamRepository
extends CareTeamRepository
## In-memory stand-in for the backend: used by the offline tests and for developing
## screens without a network. It follows the same rules as the SQL (002/003), so a screen
## that works against it behaves the same against Supabase:
##  * Primary-only: invite, cancel, list invites, change a permission; the Primary can
##    never be removed; a member may remove only themselves.
##  * Invite codes: 8 characters from an unambiguous alphabet, single use, 48 hours.
##    Wrong / expired / used / cancelled codes are all "invalid". A code for a team the
##    caller is already on answers "already_member" and is NOT used up.
##  * 5 wrong codes within 15 minutes lock that CTM out of redeeming (even with a right
##    code); a successful join clears the count.
##  * Limits: 25 Learners owned as Primary, 5 live invites per Learner.
## Several accounts can be simulated: add_account() then sign_in_as().
## NOT security: plaintext codes are kept here because nothing needs protecting.

const ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const CODE_LENGTH := 8
const MAX_FAILURES := 5
const LOCK_WINDOW_SEC := 900.0
const INVITE_LIFETIME_SEC := 172800.0 ## 48 hours
const MAX_LIVE_INVITES := 5
const MAX_OWNED_LEARNERS := 25

## The account the next calls are made as. "" means nobody is signed in.
var current_ctm_id := ""
## Tests set this to control time: func() -> float (unix seconds). Unset = the real clock.
var clock: Callable = Callable()

var _accounts := {} ## ctm_id -> {"display_name": String, "avatar_key": String}
var _learners := {} ## learner_id -> {"display_name": String, "created_at": float}
var _members: Array = [] ## {"learner_id", "ctm_id", "is_primary", "can_edit_game_settings", "joined_at"}
var _invites: Array = [] ## {"id", "learner_id", "code", "can_edit_game_settings", "status", "expires_at", "created_at"}
var _failures := {} ## ctm_id -> Array of float times of wrong codes
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.randomize()


# --- Setting the scene up (not part of the repository interface) ------------------------------

func add_account(ctm_id: String, display_name: String, avatar_key: String = "avatar_1") -> void:
	_accounts[ctm_id] = {"display_name": display_name, "avatar_key": avatar_key}


func sign_in_as(ctm_id: String) -> void:
	current_ctm_id = ctm_id


## Creates a Learner with `primary_ctm_id` as its Primary, without any checks. Returns its id.
func seed_learner(display_name: String, primary_ctm_id: String) -> String:
	return _insert_learner(display_name, primary_ctm_id)


## Adds a plain member without any checks.
func seed_member(learner_id: String, ctm_id: String, can_edit: bool = false) -> void:
	_members.append(_membership(learner_id, ctm_id, false, can_edit))


# --- Learners -----------------------------------------------------------------------------------

func list_learners() -> Dictionary:
	if not _signed_in():
		return _denied()
	var learners := []
	for member in _members:
		if member["ctm_id"] != current_ctm_id:
			continue
		var learner: Dictionary = _learners[member["learner_id"]]
		learners.append({
			"id": member["learner_id"],
			"display_name": learner["display_name"],
			"is_primary": member["is_primary"],
			"can_edit_game_settings": member["can_edit_game_settings"],
			"created_at": _iso(learner["created_at"]),
			"deletion_scheduled_at": null,
		})
	return succeeded({"learners": learners})


func create_learner(display_name: String, guardian_basis: String) -> Dictionary:
	var problem := validate_learner_name(display_name)
	if not problem.is_empty():
		return failed("invalid_input", problem)
	if not is_guardian_basis(guardian_basis):
		return failed("invalid_input", "Choose whether you are the Learner's legal guardian or have the guardian's permission.")
	if not _signed_in():
		return _denied()
	var owned := 0
	for member in _members:
		if member["ctm_id"] == current_ctm_id and member["is_primary"]:
			owned += 1
	if owned >= MAX_OWNED_LEARNERS:
		return _limit(CareTeamMessages.CREATE_LEARNER)
	return succeeded({"learner_id": _insert_learner(normalize_learner_name(display_name), current_ctm_id)})


# --- Care Team ----------------------------------------------------------------------------------

func list_care_team(learner_id: String) -> Dictionary:
	if not AuthValidators.is_uuid(learner_id):
		return _invalid_input()
	if not _is_member(learner_id):
		return _denied()
	var members := []
	for want_primary in [true, false]: # the Primary first, then in the order people joined
		for member in _members:
			if member["learner_id"] != learner_id or member["is_primary"] != want_primary:
				continue
			var account: Dictionary = _accounts.get(member["ctm_id"], {"display_name": "Unknown", "avatar_key": "avatar_1"})
			members.append({
				"ctm_id": member["ctm_id"],
				"display_name": account["display_name"],
				"avatar_key": account["avatar_key"],
				"is_primary": member["is_primary"],
				"can_edit_game_settings": member["can_edit_game_settings"],
				"joined_at": _iso(member["joined_at"]),
			})
	return succeeded({"members": members})


func set_member_permission(learner_id: String, ctm_id: String, can_edit: bool) -> Dictionary:
	if not AuthValidators.is_uuid(learner_id) or not AuthValidators.is_uuid(ctm_id):
		return _invalid_input()
	if not _is_primary(learner_id):
		return _denied(CareTeamMessages.CHANGE_PERMISSION)
	var target := _find_member(learner_id, ctm_id)
	if target.is_empty() or target["is_primary"]:
		return _not_found()
	target["can_edit_game_settings"] = can_edit
	return succeeded()


func remove_member(learner_id: String, ctm_id: String) -> Dictionary:
	if not AuthValidators.is_uuid(learner_id) or not AuthValidators.is_uuid(ctm_id):
		return _invalid_input()
	var allowed := _is_primary(learner_id) or (ctm_id == current_ctm_id and _is_member(learner_id))
	if not allowed:
		return _denied()
	var target := _find_member(learner_id, ctm_id)
	if target.is_empty() or target["is_primary"]:
		return _not_found(CareTeamMessages.REMOVE_MEMBER)
	_members.erase(target)
	return succeeded()


# --- Invites ------------------------------------------------------------------------------------

func list_invites(learner_id: String) -> Dictionary:
	if not AuthValidators.is_uuid(learner_id):
		return _invalid_input()
	var invites := []
	# Like the database policy: anyone but the Primary simply sees nothing.
	if _is_primary(learner_id):
		for invite in _invites:
			if invite["learner_id"] == learner_id and _is_live(invite):
				invites.append({
					"id": invite["id"],
					"can_edit_game_settings": invite["can_edit_game_settings"],
					"status": invite["status"],
					"expires_at": _iso(invite["expires_at"]),
					"created_at": _iso(invite["created_at"]),
				})
	invites.reverse() # newest first
	return succeeded({"invites": invites})


func create_invite(learner_id: String, can_edit_game_settings: bool) -> Dictionary:
	if not AuthValidators.is_uuid(learner_id):
		return _invalid_input()
	if not _is_primary(learner_id):
		return _denied(CareTeamMessages.CREATE_INVITE)
	var live := 0
	for invite in _invites:
		if invite["learner_id"] == learner_id and _is_live(invite):
			live += 1
	if live >= MAX_LIVE_INVITES:
		return _limit(CareTeamMessages.CREATE_INVITE)

	var code := _new_code()
	var invite := {
		"id": _new_uuid(), "learner_id": learner_id, "code": code,
		"can_edit_game_settings": can_edit_game_settings, "status": "active",
		"expires_at": _now() + INVITE_LIFETIME_SEC, "created_at": _now(),
	}
	_invites.append(invite)
	return succeeded({"invite_id": invite["id"], "code": code, "expires_at": _iso(invite["expires_at"])})


func cancel_invite(invite_id: String) -> Dictionary:
	if not AuthValidators.is_uuid(invite_id):
		return _invalid_input()
	for invite in _invites:
		if invite["id"] == invite_id:
			if not _is_primary(invite["learner_id"]):
				break
			if invite["status"] == "active":
				invite["status"] = "cancelled"
			return succeeded()
	return _denied() # same answer whether it exists or not, like the database


func redeem_invite(code: String) -> Dictionary:
	if code.strip_edges().is_empty():
		return failed("invalid_input", "Enter the invite code.")
	if not _signed_in():
		return _denied()

	var typed := normalize_code(code)
	var recent: Array = _failures.get(current_ctm_id, []).filter(
		func(t: float) -> bool: return _now() - t < LOCK_WINDOW_SEC)
	_failures[current_ctm_id] = recent
	if recent.size() >= MAX_FAILURES:
		return succeeded({"status": REDEEM_LOCKED, "learner_id": ""})

	var already_member := false
	for invite in _invites:
		if invite["code"] != typed or not _is_live(invite):
			continue
		if _is_member(invite["learner_id"]):
			already_member = true # keep looking: the code stays unused
			continue
		invite["status"] = "used"
		_members.append(_membership(invite["learner_id"], current_ctm_id, false, invite["can_edit_game_settings"]))
		_failures.erase(current_ctm_id)
		return succeeded({"status": REDEEM_JOINED, "learner_id": invite["learner_id"]})

	if already_member:
		return succeeded({"status": REDEEM_ALREADY_MEMBER, "learner_id": ""})
	recent.append(_now())
	return succeeded({"status": REDEEM_INVALID, "learner_id": ""})


## "abcd-efgh " -> "ABCDEFGH", the same normalisation as the database.
static func normalize_code(code: String) -> String:
	var normalized := ""
	for character in code.to_upper():
		if character != "-" and not character.strip_edges().is_empty():
			normalized += character
	return normalized


# --- Internals ------------------------------------------------------------------------------------

func _now() -> float:
	return float(clock.call()) if clock.is_valid() else Time.get_unix_time_from_system()


func _signed_in() -> bool:
	return not current_ctm_id.is_empty() and _accounts.has(current_ctm_id)


func _find_member(learner_id: String, ctm_id: String) -> Dictionary:
	for member in _members:
		if member["learner_id"] == learner_id and member["ctm_id"] == ctm_id:
			return member
	return {}


func _is_member(learner_id: String) -> bool:
	return _signed_in() and not _find_member(learner_id, current_ctm_id).is_empty()


func _is_primary(learner_id: String) -> bool:
	var member := _find_member(learner_id, current_ctm_id) if _signed_in() else {}
	return not member.is_empty() and member["is_primary"]


func _is_live(invite: Dictionary) -> bool:
	return invite["status"] == "active" and invite["expires_at"] > _now()


func _membership(learner_id: String, ctm_id: String, is_primary: bool, can_edit: bool) -> Dictionary:
	return {"learner_id": learner_id, "ctm_id": ctm_id, "is_primary": is_primary,
		"can_edit_game_settings": can_edit or is_primary, "joined_at": _now()}


func _insert_learner(display_name: String, primary_ctm_id: String) -> String:
	var learner_id := _new_uuid()
	_learners[learner_id] = {"display_name": display_name, "created_at": _now()}
	_members.append(_membership(learner_id, primary_ctm_id, true, true))
	return learner_id


func _new_code() -> String:
	while true:
		var code := ""
		for i in range(CODE_LENGTH):
			code += ALPHABET[_rng.randi() % ALPHABET.length()]
		var taken := false
		for invite in _invites:
			if invite["code"] == code:
				taken = true
		if not taken:
			return code
	return "" # unreachable


func _new_uuid() -> String:
	var hex := ""
	for i in range(32):
		hex += "0123456789abcdef"[_rng.randi() % 16]
	hex = hex.substr(0, 12) + "4" + hex.substr(13, 3) + "89ab"[_rng.randi() % 4] + hex.substr(17, 15)
	return "%s-%s-%s-%s-%s" % [hex.substr(0, 8), hex.substr(8, 4), hex.substr(12, 4), hex.substr(16, 4), hex.substr(20, 12)]


static func _iso(unix_time: float) -> String:
	return Time.get_datetime_string_from_unix_time(int(unix_time)) + "+00:00"


func _denied(overrides: Dictionary = {}) -> Dictionary:
	return failed("42501", CareTeamMessages.for_error("42501", 0, overrides))


func _not_found(overrides: Dictionary = {}) -> Dictionary:
	return failed("P0002", CareTeamMessages.for_error("P0002", 0, overrides))


func _limit(overrides: Dictionary) -> Dictionary:
	return failed("54000", CareTeamMessages.for_error("54000", 0, overrides))


func _invalid_input() -> Dictionary:
	return failed("invalid_input", CareTeamMessages.for_error("invalid_input"))
