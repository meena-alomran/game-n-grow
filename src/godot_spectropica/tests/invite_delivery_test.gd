extends SceneTree
## Tests for the invite delivery classes. Run through tests/run_auth_tests.ps1 (project A).
## Exit code 0 = all passed.

var _passed := 0
var _failed := 0


func _initialize() -> void:
	_run()


func _ok(condition: bool, label: String) -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: " + label)


func _run() -> void:
	await process_frame

	var printed := []
	var enabled := ConsoleInviteDelivery.new(true, func(line: String) -> void: printed.append(line))
	_ok(enabled.is_available(), "console delivery is available when enabled")
	var result: Dictionary = enabled.deliver("ABCD2345", "2026-12-05T12:00:00+00:00")
	_ok(result["ok"], "deliver reports success")
	_ok(printed.size() == 1 and "ABCD2345" in printed[0], "the code is printed")
	_ok("2026-12-05 12:00 UTC" in printed[0], "the expiry is printed in a readable form")
	_ok(not ("ABCD2345" in result["notice"]), "the notice shown on screen never contains the code")
	_ok("console" in result["notice"].to_lower(), "the notice says where the code went")

	var silent := []
	var disabled := ConsoleInviteDelivery.new(false, func(line: String) -> void: silent.append(line))
	_ok(not disabled.is_available(), "console delivery is unavailable when disabled (exported builds)")
	result = disabled.deliver("ABCD2345", "2026-12-05T12:00:00+00:00")
	_ok(not result["ok"] and silent.is_empty(), "nothing is printed when disabled")
	_ok(not ("ABCD2345" in result["notice"]), "the refusal notice does not contain the code either")

	var base := InviteDelivery.new()
	_ok(not base.is_available() and not base.deliver("X", "y")["ok"], "the base class delivers nothing")

	_ok(InviteDelivery.readable_time("short") == "short", "a short expiry text is left alone")
	_ok(not disabled.unavailable_reason().is_empty() and not base.unavailable_reason().is_empty(),
		"an unavailable delivery explains why")

	# CareTeamServices reaches the real repository, which uses the AuthService autoload; a -s
	# script is compiled before autoloads exist, so it is loaded at run time here.
	var services: GDScript = load("res://CareTeam/care_team_services.gd")
	services.reset()
	_ok(services.repository().get_script().resource_path.ends_with("supabase_care_team_repository.gd"),
		"services default to the real backend")
	_ok(services.invite_delivery() is ConsoleInviteDelivery, "services default to console delivery")
	var fake := FakeCareTeamRepository.new()
	services.override(fake, base)
	_ok(services.repository() == fake and services.invite_delivery() == base, "override swaps both")
	services.reset()
	_ok(services.repository() != fake, "reset puts the defaults back")

	print("invite_delivery_test: %d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
