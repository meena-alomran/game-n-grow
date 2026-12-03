class_name CareTeamRepository
extends RefCounted
## The one door the caregiver screens use for Learners, Care Teams and invites. This base
## class IS the interface: SupabaseCareTeamRepository talks to the real backend,
## FakeCareTeamRepository keeps everything in memory (tests and offline development).
## Screens only know this class, so swapping implementations never touches a screen.
##
## Every method is awaited and returns a Dictionary; none of them throws:
##   {"ok": bool, "error": String, "message": String, ...extra fields per method}
## "error" is "" on success, otherwise a machine code (a database code such as "42501",
## or "network", "session_expired", "invalid_input", "bad_response"). "message" is a
## sentence that is safe to show to the user.
##
## What the database enforces (002/003 SQL) is NOT repeated as security here: the checks
## in this layer only give faster, friendlier answers.

## redeem_invite outcomes. A wrong, expired, used or cancelled code is deliberately one
## status ("invalid"), exactly like the database.
const REDEEM_JOINED := "joined"
const REDEEM_ALREADY_MEMBER := "already_member"
const REDEEM_INVALID := "invalid"
const REDEEM_LOCKED := "locked"
const REDEEM_STATUSES := [REDEEM_JOINED, REDEEM_ALREADY_MEMBER, REDEEM_INVALID, REDEEM_LOCKED]

## Must match the CHECK constraint on public.learners.guardian_basis.
const GUARDIAN_LEGAL := "legal_guardian"
const GUARDIAN_PERMISSION := "permission_from_guardian"
const GUARDIAN_BASES := [GUARDIAN_LEGAL, GUARDIAN_PERMISSION]

## Must match (or be stricter than) the CHECK on public.learners.display_name.
const MAX_LEARNER_NAME_LENGTH := 50


# --- The interface ------------------------------------------------------------------------

## -> {"learners": [{id, display_name, is_primary, can_edit_game_settings, created_at,
##                   deletion_scheduled_at}]}, oldest first.
func list_learners() -> Dictionary:
	return _not_implemented()


## Creates a Learner; the caller becomes its Primary CTM. -> {"learner_id": String}
func create_learner(_display_name: String, _guardian_basis: String) -> Dictionary:
	return _not_implemented()


## Members only. Primary first. -> {"members": [{ctm_id, display_name, avatar_key,
##                                  is_primary, can_edit_game_settings, joined_at}]}
func list_care_team(_learner_id: String) -> Dictionary:
	return _not_implemented()


## Primary only; changes a non-primary member's permission.
func set_member_permission(_learner_id: String, _ctm_id: String, _can_edit: bool) -> Dictionary:
	return _not_implemented()


## Primary removes a member, or a non-primary member removes themselves (leaves).
func remove_member(_learner_id: String, _ctm_id: String) -> Dictionary:
	return _not_implemented()


## Primary only. Active, unexpired invites of one Learner (never the code).
## -> {"invites": [{id, can_edit_game_settings, status, expires_at, created_at}]}
func list_invites(_learner_id: String) -> Dictionary:
	return _not_implemented()


## Primary only. The plaintext code is returned ONCE and cannot be read again.
## -> {"invite_id": String, "code": String, "expires_at": String}
func create_invite(_learner_id: String, _can_edit_game_settings: bool) -> Dictionary:
	return _not_implemented()


## Primary only.
func cancel_invite(_invite_id: String) -> Dictionary:
	return _not_implemented()


## Any signed-in CTM. ok is true whenever the call itself worked, including for wrong
## codes: the outcome is in "status" (one of REDEEM_STATUSES).
## -> {"status": String, "learner_id": String ("" unless joined)}
func redeem_invite(_code: String) -> Dictionary:
	return _not_implemented()


# --- Shared helpers -----------------------------------------------------------------------

static func succeeded(extra: Dictionary = {}) -> Dictionary:
	var result := {"ok": true, "error": "", "message": ""}
	result.merge(extra)
	return result


static func failed(error: String, message: String) -> Dictionary:
	return {"ok": false, "error": error, "message": message}


## "" when the name is acceptable, otherwise a message for the user. The stored name is
## normalize_learner_name(name).
static func validate_learner_name(display_name: String) -> String:
	var value := normalize_learner_name(display_name)
	if value.is_empty():
		return "Enter the Learner's name."
	if value.length() > MAX_LEARNER_NAME_LENGTH:
		return "Use %d characters or fewer for the name." % MAX_LEARNER_NAME_LENGTH
	for i in range(value.length()):
		var code := value.unicode_at(i)
		if code < 32 or (code >= 127 and code <= 159):
			return "The name contains a character that isn't allowed."
	return ""


static func normalize_learner_name(display_name: String) -> String:
	return display_name.strip_edges()


static func is_guardian_basis(basis: String) -> bool:
	return GUARDIAN_BASES.has(basis)


func _not_implemented() -> Dictionary:
	push_error("CareTeamRepository: this method is not implemented by %s." % get_script().resource_path)
	return failed("not_implemented", "This isn't available yet.")
