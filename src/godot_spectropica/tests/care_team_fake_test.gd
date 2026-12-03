extends SceneTree
## Tests for FakeCareTeamRepository: the in-memory stand-in must follow the same rules as
## the SQL in 002_learners_care_teams.sql / 003_invites.sql (primary-only actions, single-use
## and expiring invite codes, the lockout, limits), otherwise screens developed against it
## would behave differently against the real backend. Run through tests/run_auth_tests.ps1
## (project A). Exit code 0 = all passed.

const A := "123e4567-e89b-12d3-a456-426614174000"
const B := "223e4567-e89b-12d3-a456-426614174001"
const C := "323e4567-e89b-12d3-a456-426614174002"
const D := "423e4567-e89b-12d3-a456-426614174003"
const E := "523e4567-e89b-12d3-a456-426614174004"
const NOBODY := "923e4567-e89b-12d3-a456-426614174009"

var _passed := 0
var _failed := 0
var _time := 1000000.0


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	await _test_signed_out()
	await _test_create_learner()
	await _test_non_member_access()
	await _test_invite_and_join()
	await _test_invite_reuse_and_already_member()
	await _test_lockout()
	await _test_failures_cleared_by_success()
	await _test_expiry_and_cancel()
	await _test_invite_limit()
	await _test_permissions_and_removal()
	await _test_learner_limit()

	print("care_team_fake_test: %d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


# --- helpers -------------------------------------------------------------------------

func _ok(condition: bool, label: String) -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: " + label)


## A fresh fake with accounts A..E, a controllable clock and nobody signed in.
func _world() -> FakeCareTeamRepository:
	var repo := FakeCareTeamRepository.new()
	for pair in [[A, "Alex"], [B, "Bo"], [C, "Cam"], [D, "Dee"], [E, "Eli"]]:
		repo.add_account(pair[0], pair[1])
	_time = 1000000.0
	repo.clock = func() -> float: return _time
	return repo


func _fails(result: Dictionary, code: String) -> bool:
	return not result["ok"] and result["error"] == code


func _status(result: Dictionary) -> String:
	return str(result["status"]) if result["ok"] else "error:" + str(result["error"])


## "ABCD2345" -> "abcd-2345" (what a person might type).
func _typed(code: String) -> String:
	return code.substr(0, 4).to_lower() + "-" + code.substr(4)


func _learner_id(repo: FakeCareTeamRepository, name: String = "Sam") -> String:
	repo.sign_in_as(A)
	var created: Dictionary = await repo.create_learner(name, "legal_guardian")
	return created["learner_id"]


# --- tests ---------------------------------------------------------------------------

func _test_signed_out() -> void:
	var repo := _world()
	_ok(_fails(await repo.list_learners(), "42501"), "signed out: list_learners is refused")
	_ok(_fails(await repo.create_learner("Sam", "legal_guardian"), "42501"), "signed out: create_learner is refused")
	_ok(_fails(await repo.redeem_invite("ABCD2345"), "42501"), "signed out: redeem_invite is refused")
	repo.sign_in_as(NOBODY)
	_ok(_fails(await repo.list_learners(), "42501"), "an account that has no profile is refused")


func _test_create_learner() -> void:
	var repo := _world()
	repo.sign_in_as(A)
	_ok(_fails(await repo.create_learner("  ", "legal_guardian"), "invalid_input"), "create_learner: blank name refused")
	_ok(_fails(await repo.create_learner("Sam", "nope"), "invalid_input"), "create_learner: unknown basis refused")

	var created: Dictionary = await repo.create_learner("  Sam  ", "permission_from_guardian")
	_ok(created["ok"] and AuthValidators.is_uuid(created["learner_id"]), "create_learner: returns a uuid")

	var learners: Array = (await repo.list_learners())["learners"]
	_ok(learners.size() == 1 and learners[0]["display_name"] == "Sam", "the name is trimmed")
	_ok(learners[0]["is_primary"] and learners[0]["can_edit_game_settings"], "the creator is Primary and can edit")

	var team: Array = (await repo.list_care_team(created["learner_id"]))["members"]
	_ok(team.size() == 1 and team[0]["display_name"] == "Alex" and team[0]["is_primary"], "the team is just the creator")


func _test_non_member_access() -> void:
	var repo := _world()
	var learner := await _learner_id(repo)
	repo.sign_in_as(B)
	_ok((await repo.list_learners())["learners"].is_empty(), "a stranger sees no Learners")
	_ok(_fails(await repo.list_care_team(learner), "42501"), "a stranger cannot read the team")
	_ok(_fails(await repo.create_invite(learner, false), "42501"), "a stranger cannot invite")
	_ok((await repo.list_invites(learner))["invites"].is_empty(), "a stranger sees no invites (empty, not an error)")
	_ok(_fails(await repo.set_member_permission(learner, A, false), "42501"), "a stranger cannot change permissions")
	_ok(_fails(await repo.remove_member(learner, A), "42501"), "a stranger cannot remove anyone")


func _test_invite_and_join() -> void:
	var repo := _world()
	var learner := await _learner_id(repo)
	var invite: Dictionary = await repo.create_invite(learner, true)
	_ok(invite["ok"] and invite["code"].length() == 8, "create_invite: an 8 character code")
	var all_in_alphabet := true
	for character in invite["code"]:
		if not FakeCareTeamRepository.ALPHABET.contains(character):
			all_in_alphabet = false
	_ok(all_in_alphabet, "the code uses only the unambiguous alphabet")
	_ok(AuthValidators.is_uuid(invite["invite_id"]), "create_invite: an invite id")

	var listed: Array = (await repo.list_invites(learner))["invites"]
	_ok(listed.size() == 1 and listed[0]["id"] == invite["invite_id"] and not listed[0].has("code"),
		"the Primary sees the pending invite, never its code")

	repo.sign_in_as(B)
	var joined: Dictionary = await repo.redeem_invite(_typed(invite["code"]))
	_ok(joined["ok"] and joined["status"] == "joined" and joined["learner_id"] == learner,
		"B joins with the code typed in lower case with a dash")
	var mine: Array = (await repo.list_learners())["learners"]
	_ok(mine.size() == 1 and not mine[0]["is_primary"] and mine[0]["can_edit_game_settings"],
		"B is a plain member with the permission the invite carried")
	var team: Array = (await repo.list_care_team(learner))["members"]
	_ok(team.size() == 2 and team[0]["display_name"] == "Alex" and team[1]["display_name"] == "Bo",
		"the team lists the Primary first, then B")
	_ok((await repo.list_invites(learner))["invites"].is_empty(), "B sees no invites")

	repo.sign_in_as(A)
	_ok((await repo.list_invites(learner))["invites"].is_empty(), "a used invite leaves the pending list")


func _test_invite_reuse_and_already_member() -> void:
	var repo := _world()
	var learner := await _learner_id(repo)
	var first: Dictionary = await repo.create_invite(learner, false)
	repo.sign_in_as(B)
	await repo.redeem_invite(first["code"])

	repo.sign_in_as(C)
	_ok(_status(await repo.redeem_invite(first["code"])) == "invalid", "a used code is 'invalid' for the next person")

	repo.sign_in_as(A)
	var second: Dictionary = await repo.create_invite(learner, false)
	repo.sign_in_as(B)
	_ok(_status(await repo.redeem_invite(second["code"])) == "already_member", "a member using a code gets 'already_member'")
	repo.sign_in_as(A)
	_ok((await repo.list_invites(learner))["invites"].size() == 1, "'already_member' does not use the code up")
	repo.sign_in_as(C)
	_ok(_status(await repo.redeem_invite(second["code"])) == "joined", "so someone else can still use it")

	repo.sign_in_as(D)
	_ok(_fails(await repo.redeem_invite("   "), "invalid_input"), "a blank code is refused before it counts as an attempt")


func _test_lockout() -> void:
	var repo := _world()
	var learner := await _learner_id(repo)
	var invite: Dictionary = await repo.create_invite(learner, false)
	repo.sign_in_as(D)
	for i in range(5):
		_ok(_status(await repo.redeem_invite("WRONG%03d" % i)) == "invalid", "wrong code %d is 'invalid'" % (i + 1))
	_ok(_status(await repo.redeem_invite(invite["code"])) == "locked", "the 6th try is 'locked' even with the right code")
	_ok((await repo.list_learners())["learners"].is_empty(), "and nothing was joined")

	repo.sign_in_as(E)
	_ok(_status(await repo.redeem_invite(invite["code"])) == "joined", "the lockout is per person: E can still join")

	_time += 901.0
	repo.sign_in_as(D)
	_ok(_status(await repo.redeem_invite("WRONGAGAIN")) == "invalid", "after 15 minutes D can try again (the code was used by E)")


func _test_failures_cleared_by_success() -> void:
	var repo := _world()
	var learner := await _learner_id(repo)
	var invite: Dictionary = await repo.create_invite(learner, false)
	repo.sign_in_as(D)
	for i in range(3):
		await repo.redeem_invite("NOPE%04d" % i)
	_ok(_status(await repo.redeem_invite(invite["code"])) == "joined", "3 wrong codes then the right one joins")
	var all_invalid := true
	for i in range(5):
		if _status(await repo.redeem_invite("LATER%03d" % i)) != "invalid":
			all_invalid = false
	_ok(all_invalid, "a successful join cleared the earlier failures")


func _test_expiry_and_cancel() -> void:
	var repo := _world()
	var learner := await _learner_id(repo)
	var invite: Dictionary = await repo.create_invite(learner, false)
	_time += FakeCareTeamRepository.INVITE_LIFETIME_SEC + 1.0
	_ok((await repo.list_invites(learner))["invites"].is_empty(), "an expired invite leaves the pending list")
	repo.sign_in_as(B)
	_ok(_status(await repo.redeem_invite(invite["code"])) == "invalid", "an expired code is 'invalid'")

	repo.sign_in_as(A)
	var fresh: Dictionary = await repo.create_invite(learner, false)
	repo.sign_in_as(B)
	_ok(_fails(await repo.cancel_invite(fresh["invite_id"]), "42501"), "a non-primary cannot cancel")
	repo.sign_in_as(A)
	_ok((await repo.cancel_invite(fresh["invite_id"]))["ok"], "the Primary can cancel")
	_ok((await repo.list_invites(learner))["invites"].is_empty(), "a cancelled invite leaves the pending list")
	repo.sign_in_as(C)
	_ok(_status(await repo.redeem_invite(fresh["code"])) == "invalid", "a cancelled code is 'invalid'")
	repo.sign_in_as(A)
	_ok(_fails(await repo.cancel_invite(NOBODY), "42501"), "cancelling an unknown invite gives the same answer as a forbidden one")


func _test_invite_limit() -> void:
	var repo := _world()
	var learner := await _learner_id(repo)
	for i in range(5):
		_ok((await repo.create_invite(learner, false))["ok"], "invite %d of 5 is allowed" % (i + 1))
	var sixth: Dictionary = await repo.create_invite(learner, false)
	_ok(_fails(sixth, "54000") and "5 active invites" in sixth["message"], "the 6th live invite is refused with the limit message")
	_time += FakeCareTeamRepository.INVITE_LIFETIME_SEC + 1.0
	_ok((await repo.create_invite(learner, false))["ok"], "expired invites no longer count toward the limit")


func _test_permissions_and_removal() -> void:
	var repo := _world()
	var learner := await _learner_id(repo)
	var invite: Dictionary = await repo.create_invite(learner, true)
	repo.sign_in_as(B)
	await repo.redeem_invite(invite["code"])
	repo.sign_in_as(A)
	invite = await repo.create_invite(learner, false)
	repo.sign_in_as(C)
	await repo.redeem_invite(invite["code"])

	repo.sign_in_as(B)
	_ok(_fails(await repo.set_member_permission(learner, B, false), "42501"), "a member cannot change their own permission")
	_ok(_fails(await repo.remove_member(learner, C), "42501"), "a member cannot remove someone else")

	repo.sign_in_as(A)
	_ok((await repo.set_member_permission(learner, B, false))["ok"], "the Primary can change a permission")
	var team: Array = (await repo.list_care_team(learner))["members"]
	_ok(not team[1]["can_edit_game_settings"], "the change shows in the team list")
	_ok(_fails(await repo.set_member_permission(learner, A, false), "P0002"), "the Primary's own permission cannot be changed")
	_ok(_fails(await repo.set_member_permission(learner, NOBODY, true), "P0002"), "an unknown member is 'not found'")
	_ok(_fails(await repo.remove_member(learner, A), "P0002"), "the Primary cannot be removed")

	_ok((await repo.remove_member(learner, B))["ok"], "the Primary can remove a member")
	repo.sign_in_as(B)
	_ok((await repo.list_learners())["learners"].is_empty(), "the removed member no longer sees the Learner")

	repo.sign_in_as(C)
	_ok((await repo.remove_member(learner, C))["ok"], "a member can leave")
	_ok(_fails(await repo.remove_member(learner, C), "42501"), "and cannot act on a team they have left")


func _test_learner_limit() -> void:
	var repo := _world()
	repo.sign_in_as(A)
	for i in range(FakeCareTeamRepository.MAX_OWNED_LEARNERS):
		await repo.create_learner("L%d" % i, "legal_guardian")
	var over: Dictionary = await repo.create_learner("One too many", "legal_guardian")
	_ok(_fails(over, "54000") and "25 Learners" in over["message"], "the 26th Learner is refused")
	repo.sign_in_as(B)
	_ok((await repo.create_learner("Fine", "legal_guardian"))["ok"], "the limit is per Primary CTM")
