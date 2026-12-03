class_name CareTeamMessages
extends RefCounted
## User-facing text for Care Team results. Pure functions, no state, easy to test.
## Error codes come from the database (the SQL functions raise 42501 "not allowed",
## P0002 "not found", 54000 for limits) or from the gateway ("network", ...).

## Per-call wording, shared by every repository implementation so they answer alike.
## 54000 means "too many invites" for create_invite but "too many Learners" for
## create_learner, so the generic text is not good enough there.
const CREATE_LEARNER := {
	"54000": "You've reached the limit of 25 Learners.",
}
const CREATE_INVITE := {
	"54000": "This Learner already has 5 active invites. Cancel one or wait for them to expire.",
	"42501": "Only the Primary CTM can invite people to this Care Team.",
}
const CHANGE_PERMISSION := {
	"42501": "Only the Primary CTM can change permissions.",
}
const REMOVE_MEMBER := {
	"P0002": "That person can't be removed. The Primary CTM can't be removed, and they may already have left.",
}


## `overrides` maps an error code to a message that fits the call better than the generic
## one (see the constants above).
static func for_error(error_code: String, status: int = 0, overrides: Dictionary = {}) -> String:
	if overrides.has(error_code):
		return str(overrides[error_code])
	match error_code:
		"P0002":
			return "That person or Learner wasn't found. It may have changed; refresh and try again."
		"54000":
			return "You've reached a limit. Please try again later."
		"invalid_input":
			return "Something about that request isn't valid."
		"bad_response":
			return "The server sent a reply the app didn't expect. Please try again."
		"not_implemented":
			return "This isn't available yet."
	# 42501 "not allowed", network, session and rate-limit codes are worded by the auth messages.
	return AuthValidators.message_for_error(error_code, status)


static func for_redeem_status(status: String) -> String:
	match status:
		CareTeamRepository.REDEEM_JOINED:
			return "You've joined the Care Team."
		CareTeamRepository.REDEEM_ALREADY_MEMBER:
			return "You're already on this Care Team."
		CareTeamRepository.REDEEM_INVALID:
			return "That code isn't valid, or it has expired. Check it and try again."
		CareTeamRepository.REDEEM_LOCKED:
			return "Too many wrong codes. Please wait about 15 minutes and try again."
	return "Something went wrong. Please try again."
