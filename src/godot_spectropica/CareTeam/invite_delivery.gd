class_name InviteDelivery
extends RefCounted
## How a freshly created invite code reaches the person who will type it. The database
## does not care: it only returns the code once. Today's only implementation prints it to
## the Godot console (ConsoleInviteDelivery); sharing or emailing it later is another
## subclass, with no database or screen changes.

## False when this build cannot deliver codes. Screens check it BEFORE creating an invite,
## so a code is never created that nobody can see.
func is_available() -> bool:
	return false


## Shown instead of the Create button when is_available() is false.
func unavailable_reason() -> String:
	return "This build can't deliver invite codes."


## -> {"ok": bool, "notice": String}. `notice` is shown to the caregiver and never
## contains the code itself.
func deliver(_code: String, _expires_at: String) -> Dictionary:
	return {"ok": false, "notice": unavailable_reason()}


## "2026-12-05T12:00:00+00:00" -> "2026-12-05 12:00 UTC". Plain text work, no date parsing
## (the server sends UTC), so there is no time-zone or format risk.
static func readable_time(iso: String) -> String:
	if iso.length() < 16:
		return iso
	return iso.substr(0, 16).replace("T", " ") + " UTC"
