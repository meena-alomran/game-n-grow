class_name AuthValidators
extends RefCounted
## Pure input checks and user-facing error messages for caregiver (CTM) accounts.
## No network, no storage, no state, so it is easy to test (tests/auth_validators_test.gd).
##
## Password policy (Hazard SR-1, NIST SP 800-63B-4 reading): length only. At least 15
## characters, no required character classes, spaces and pasting allowed. The server
## enforces the same minimum (Authentication settings, checked in Phase 2).
## These checks are for a better user experience; the server and the database are the
## real gatekeepers and every rule here is equal to or stricter than theirs.

const MIN_PASSWORD_LENGTH := 15
## bcrypt-based hashing only uses the first 72 bytes. Whether the server rejects longer
## passwords is not verified yet, so the client refuses them rather than silently
## truncating. 64 plain characters (NIST's "allow at least 64") fit.
const MAX_PASSWORD_BYTES := 72
const MAX_EMAIL_LENGTH := 254
## Username length the app accepts. The database CHECK on ctm_profiles.display_name allows
## up to 50; the app is deliberately stricter, so existing longer names stay valid.
const MAX_DISPLAY_NAME_LENGTH := 24
## Must match (or be stricter than) the CHECK constraints on public.ctm_profiles.
const AVATAR_KEYS := ["avatar_1", "avatar_2", "avatar_3", "avatar_4", "avatar_5", "avatar_6"]
## Version of the terms text the caregiver accepted. Placeholder until the team writes them.
const TERMS_VERSION := "v0-draft"


# --- Fields -------------------------------------------------------------------

## Returns "" when fine, otherwise a message for the user.
static func validate_email(email: String) -> String:
	var value := email.strip_edges()
	if value.is_empty():
		return "Enter your email address."
	if value.length() > MAX_EMAIL_LENGTH:
		return "That email address is too long."
	var pattern := RegEx.new()
	pattern.compile("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$")
	if pattern.search(value) == null:
		return "Enter a valid email address, like name@example.com."
	return ""


## The password is never trimmed or changed. Length counts characters; the byte limit
## guards against the hashing limit described above.
static func validate_password(password: String) -> String:
	if password.length() < MIN_PASSWORD_LENGTH:
		return "Use at least %d characters. A few words in a row works well." % MIN_PASSWORD_LENGTH
	if password.strip_edges().is_empty():
		return "The password can't be only spaces."
	if password.to_utf8_buffer().size() > MAX_PASSWORD_BYTES:
		return "That password is too long. Use up to %d letters or digits." % MAX_PASSWORD_BYTES
	return ""


static func validate_password_confirmation(password: String, confirmation: String) -> String:
	if password != confirmation:
		return "The two passwords don't match."
	return ""


## Returns "" when fine. The stored name is normalize_display_name(name).
static func validate_display_name(display_name: String) -> String:
	var value := normalize_display_name(display_name)
	if value.is_empty():
		return "Enter a username."
	if value.length() > MAX_DISPLAY_NAME_LENGTH:
		return "Use %d characters or fewer for your username." % MAX_DISPLAY_NAME_LENGTH
	for i in range(value.length()):
		var code := value.unicode_at(i)
		if code < 32 or (code >= 127 and code <= 159):
			return "Your username contains a character that isn't allowed."
	return ""


static func normalize_display_name(display_name: String) -> String:
	return display_name.strip_edges()


static func validate_avatar_key(avatar_key: String) -> String:
	if not AVATAR_KEYS.has(avatar_key):
		return "Choose an avatar."
	return ""


static func validate_terms_accepted(accepted: bool) -> String:
	if not accepted:
		return "Please accept the terms to create an account."
	return ""


## True for a canonical 36-character UUID. Used before an id coming back from the
## server is placed into a request URL.
static func is_uuid(text: String) -> bool:
	var pattern := RegEx.new()
	pattern.compile("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
	return pattern.search(text) != null


## First problem with a sign-up form, or "". Order matches the form, top to bottom.
static func validate_sign_up(email: String, password: String, confirmation: String,
		display_name: String, avatar_key: String, terms_accepted: bool) -> String:
	var checks := [
		validate_display_name(display_name),
		validate_email(email),
		validate_password(password),
		validate_password_confirmation(password, confirmation),
		validate_avatar_key(avatar_key),
		validate_terms_accepted(terms_accepted),
	]
	for problem: String in checks:
		if not problem.is_empty():
			return problem
	return ""


## Sign-in only checks that something was typed. The password rules are NOT applied
## here, so people with an older or different password are not locked out of trying.
static func validate_sign_in(email: String, password: String) -> String:
	if email.strip_edges().is_empty():
		return "Enter your email address."
	if password.is_empty():
		return "Enter your password."
	return ""


# --- Server error codes -> messages -------------------------------------------

## Codes come from Supabase (error_code for Auth, code for the data API) or from
## SupabaseClient itself ("network", "not_configured"). Sign-in failures always give the
## same message so the screen doesn't reveal whether an email has an account.
static func message_for_error(error_code: String, status: int = 0, signing_in: bool = false) -> String:
	if signing_in and error_code in ["invalid_credentials", "user_not_found", "validation_failed", "bad_json"]:
		return "The email or password is incorrect."
	match error_code:
		"invalid_credentials":
			return "The email or password is incorrect."
		"user_already_exists", "email_exists":
			return "There is already an account with this email. Try signing in instead."
		"weak_password":
			return "That password isn't strong enough. Use at least %d characters." % MIN_PASSWORD_LENGTH
		"over_request_rate_limit", "over_email_send_rate_limit":
			return "Too many attempts. Please wait a few minutes and try again."
		"email_not_confirmed":
			return "Please confirm your email address, then sign in."
		"network", "not_configured":
			return "Can't reach the server. Check your internet connection and try again."
		"session_expired", "refresh_token_not_found", "refresh_token_already_used", "session_not_found":
			return "You were signed out. Please sign in again."
		"23505":
			return "A profile already exists for this account."
		"23514":
			return "Some details weren't accepted. Check your username and avatar."
		"42501":
			return "This account isn't allowed to do that."
	if status == 429:
		return "Too many attempts. Please wait a few minutes and try again."
	if status >= 500:
		return "The server had a problem. Please try again in a moment."
	return "Something went wrong. Please try again."


## Message for the sign-in screen after the session ended without the caregiver asking.
## "" for a normal sign-out or an unknown reason.
static func message_for_sign_out_reason(reason: String) -> String:
	match reason:
		"idle":
			return "You were signed out after a while without activity. Please sign in again."
		"possible_theft":
			return "For your safety you were signed out on this device. Please sign in again."
		"session_ended":
			return "You were signed out. Please sign in again."
	return ""


## A refresh token that was already used is the one signal that a copy of the saved
## login may exist somewhere else (see AuthService).
static func is_possible_theft(error_code: String) -> bool:
	return error_code == "refresh_token_already_used"
