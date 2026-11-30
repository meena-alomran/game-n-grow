extends SceneTree
## Tests for AuthValidators (pure functions, no network).
## Run through tests/run_auth_tests.ps1 (an isolated copy of the project, so the real
## autoloads and the network are never touched). Do not run it with -s in the real project.
## Exit code 0 = all passed, 1 = something failed (details printed).

var _passed := 0
var _failed := 0


func _init() -> void:
	_test_email()
	_test_password()
	_test_display_name()
	_test_avatar_terms_uuid()
	_test_sign_up_and_sign_in()
	_test_messages()
	print("auth_validators_test: %d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


func _ok(condition: bool, label: String) -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: " + label)


func _is_ok(problem: String, label: String) -> void:
	_ok(problem.is_empty(), label + " (got: '" + problem + "')")


func _is_rejected(problem: String, label: String) -> void:
	_ok(not problem.is_empty(), label + " should be rejected")


func _test_email() -> void:
	_is_ok(AuthValidators.validate_email("name@example.com"), "plain email")
	_is_ok(AuthValidators.validate_email("  name@example.com  "), "email with surrounding spaces is trimmed")
	_is_ok(AuthValidators.validate_email("first.last+tag@sub.example.co"), "email with plus and subdomain")
	_is_rejected(AuthValidators.validate_email(""), "empty email")
	_is_rejected(AuthValidators.validate_email("   "), "blank email")
	_is_rejected(AuthValidators.validate_email("name"), "no @")
	_is_rejected(AuthValidators.validate_email("name@"), "no domain")
	_is_rejected(AuthValidators.validate_email("@example.com"), "no local part")
	_is_rejected(AuthValidators.validate_email("name@example"), "no dot in domain")
	_is_rejected(AuthValidators.validate_email("na me@example.com"), "space inside")
	_is_rejected(AuthValidators.validate_email("a@b@example.com"), "two @")
	_is_rejected(AuthValidators.validate_email("a".repeat(250) + "@example.com"), "longer than 254")


func _test_password() -> void:
	_is_rejected(AuthValidators.validate_password(""), "empty password")
	_is_rejected(AuthValidators.validate_password("a".repeat(14)), "14 characters")
	_is_ok(AuthValidators.validate_password("a".repeat(15)), "exactly 15 characters")
	_is_ok(AuthValidators.validate_password("correct horse battery"), "passphrase with spaces")
	_is_ok(AuthValidators.validate_password("a".repeat(64)), "64 characters (NIST: allow at least 64)")
	_is_ok(AuthValidators.validate_password("a".repeat(72)), "exactly 72 bytes")
	_is_rejected(AuthValidators.validate_password("a".repeat(73)), "73 bytes")
	_is_rejected(AuthValidators.validate_password(" ".repeat(20)), "only spaces")
	# No composition rules: all lowercase letters are fine.
	_is_ok(AuthValidators.validate_password("abcdefghijklmno"), "15 lowercase letters, no digits or symbols")
	# Multi-byte characters: 15 emoji = 15 characters but 60 bytes; 19 emoji = 76 bytes.
	_is_ok(AuthValidators.validate_password("😀".repeat(15)), "15 emoji (60 bytes)")
	_is_rejected(AuthValidators.validate_password("😀".repeat(19)), "19 emoji (76 bytes)")
	_is_rejected(AuthValidators.validate_password("é".repeat(14)), "14 accented characters")
	_is_ok(AuthValidators.validate_password("é".repeat(15)), "15 accented characters")
	# Leading/trailing spaces are part of the password and must not be trimmed away.
	_is_ok(AuthValidators.validate_password(" " + "a".repeat(14)), "14 letters plus a leading space counts 15")
	_ok(AuthValidators.validate_password_confirmation("abc", "abc").is_empty(), "matching confirmation")
	_ok(not AuthValidators.validate_password_confirmation("abc", "abd").is_empty(), "different confirmation")
	_ok(not AuthValidators.validate_password_confirmation("abc", "abc ").is_empty(), "confirmation differs by a trailing space")


func _test_display_name() -> void:
	_is_ok(AuthValidators.validate_display_name("Sam"), "simple name")
	_is_ok(AuthValidators.validate_display_name("  Sam  "), "name trimmed before checking")
	_ok(AuthValidators.normalize_display_name("  Sam  ") == "Sam", "normalize trims")
	_is_ok(AuthValidators.validate_display_name("Zoë Núñez-O'Brien"), "accents, hyphen, apostrophe")
	_ok(AuthValidators.MAX_DISPLAY_NAME_LENGTH == 24, "app username limit is 24")
	_is_ok(AuthValidators.validate_display_name("x".repeat(24)), "24 characters")
	_is_rejected(AuthValidators.validate_display_name("x".repeat(25)), "25 characters")
	_is_rejected(AuthValidators.validate_display_name(""), "empty name")
	_is_rejected(AuthValidators.validate_display_name("   "), "blank name")
	_is_rejected(AuthValidators.validate_display_name("bad" + char(7) + "name"), "control character inside")
	_is_rejected(AuthValidators.validate_display_name("bad" + char(127) + "name"), "DEL character inside")
	_is_rejected(AuthValidators.validate_display_name("a\nb"), "newline inside")


func _test_avatar_terms_uuid() -> void:
	for key in AuthValidators.AVATAR_KEYS:
		_is_ok(AuthValidators.validate_avatar_key(key), "avatar " + key)
	_is_rejected(AuthValidators.validate_avatar_key(""), "empty avatar")
	_is_rejected(AuthValidators.validate_avatar_key("Avatar_1"), "wrong case avatar")
	_is_rejected(AuthValidators.validate_avatar_key("avatar_9"), "unknown avatar")
	_ok(AuthValidators.validate_terms_accepted(true).is_empty(), "terms accepted")
	_ok(not AuthValidators.validate_terms_accepted(false).is_empty(), "terms not accepted")
	_ok(AuthValidators.is_uuid("123e4567-e89b-12d3-a456-426614174000"), "valid uuid")
	_ok(not AuthValidators.is_uuid("123e4567-e89b-12d3-a456-42661417400"), "short uuid")
	_ok(not AuthValidators.is_uuid("123e4567-e89b-12d3-a456-42661417400g"), "non-hex uuid")
	_ok(not AuthValidators.is_uuid("x=1&id=eq.2"), "query-string injection attempt")
	_ok(not AuthValidators.is_uuid(""), "empty uuid")
	# Avatar keys must satisfy the database CHECK  ^[a-z0-9_]{1,32}$
	var db_pattern := RegEx.new()
	db_pattern.compile("^[a-z0-9_]{1,32}$")
	for key in AuthValidators.AVATAR_KEYS:
		_ok(db_pattern.search(key) != null, "avatar key matches the database CHECK: " + key)
	_ok(AuthValidators.TERMS_VERSION.length() >= 1 and AuthValidators.TERMS_VERSION.length() <= 32,
		"terms version fits the database CHECK (1..32)")


func _test_sign_up_and_sign_in() -> void:
	var good_pw := "correct horse battery"
	_is_ok(AuthValidators.validate_sign_up("a@b.co", good_pw, good_pw, "Sam", "avatar_1", true), "valid sign-up")
	_is_rejected(AuthValidators.validate_sign_up("a@b.co", good_pw, good_pw, "", "avatar_1", true), "sign-up without name")
	_is_rejected(AuthValidators.validate_sign_up("nope", good_pw, good_pw, "Sam", "avatar_1", true), "sign-up bad email")
	_is_rejected(AuthValidators.validate_sign_up("a@b.co", "short", "short", "Sam", "avatar_1", true), "sign-up short password")
	_is_rejected(AuthValidators.validate_sign_up("a@b.co", good_pw, good_pw + "x", "Sam", "avatar_1", true), "sign-up mismatch")
	_is_rejected(AuthValidators.validate_sign_up("a@b.co", good_pw, good_pw, "Sam", "", true), "sign-up no avatar")
	_is_rejected(AuthValidators.validate_sign_up("a@b.co", good_pw, good_pw, "Sam", "avatar_1", false), "sign-up terms unchecked")
	# Sign-in must NOT apply the password rules (older/different passwords must be able to try).
	_is_ok(AuthValidators.validate_sign_in("a@b.co", "short"), "sign-in accepts a short password for the attempt")
	_is_rejected(AuthValidators.validate_sign_in("", "x"), "sign-in empty email")
	_is_rejected(AuthValidators.validate_sign_in("a@b.co", ""), "sign-in empty password")


func _test_messages() -> void:
	var wrong := AuthValidators.message_for_error("invalid_credentials", 400, true)
	_ok(wrong == AuthValidators.message_for_error("user_not_found", 400, true),
		"sign-in failures give one identical message")
	_ok(wrong == AuthValidators.message_for_error("invalid_credentials", 400, false), "same wording outside sign-in")
	_ok("already an account" in AuthValidators.message_for_error("user_already_exists", 422), "duplicate email")
	_ok("15" in AuthValidators.message_for_error("weak_password", 422), "weak password mentions the minimum")
	_ok("Too many" in AuthValidators.message_for_error("over_request_rate_limit", 429), "rate limit")
	_ok("Too many" in AuthValidators.message_for_error("", 429), "429 without a code")
	_ok("internet" in AuthValidators.message_for_error("network", 0), "network error")
	_ok("signed out" in AuthValidators.message_for_error("refresh_token_already_used", 400), "reused token")
	_ok("Something went wrong" in AuthValidators.message_for_error("", 418), "unknown error")
	_ok("server" in AuthValidators.message_for_error("", 503), "server error")
	# No message may echo a server string or contain a token-like value.
	for code in ["invalid_credentials", "weak_password", "network", "42501", "23514", "23505", "zzz"]:
		_ok(AuthValidators.message_for_error(code, 400).length() < 120, "message is short for " + code)
	_ok("without activity" in AuthValidators.message_for_sign_out_reason("idle"), "idle notice")
	_ok("safety" in AuthValidators.message_for_sign_out_reason("possible_theft"), "possible-theft notice")
	_ok(AuthValidators.message_for_sign_out_reason("sign_out").is_empty(), "no notice after a normal sign-out")
	_ok(AuthValidators.message_for_sign_out_reason("").is_empty(), "no notice for an empty reason")
	_ok(AuthValidators.is_possible_theft("refresh_token_already_used"), "reuse is flagged")
	_ok(not AuthValidators.is_possible_theft("refresh_token_not_found"), "not-found is not flagged")
	_ok(not AuthValidators.is_possible_theft(""), "empty code is not flagged")
