class_name ConsoleInviteDelivery
extends InviteDelivery
## Development stand-in: prints the invite code to Godot's Output panel. Works only when
## the game runs from the Godot editor, never in an exported build (same rule as the dev
## sign-in shortcut). Redeem the code by signing in as a second account.

var _enabled: bool
var _printer: Callable


## `enabled` and `printer` are for tests; the app uses the defaults.
func _init(enabled: bool = OS.has_feature("editor"), printer: Callable = Callable()) -> void:
	_enabled = enabled
	_printer = printer


func is_available() -> bool:
	return _enabled


func unavailable_reason() -> String:
	return "Invite codes can only be shown in the Godot editor for now."


func deliver(code: String, expires_at: String) -> Dictionary:
	if not _enabled:
		return {"ok": false, "notice": unavailable_reason()}
	var line := "[Invite code] %s   (expires %s)" % [code, readable_time(expires_at)]
	if _printer.is_valid():
		_printer.call(line)
	else:
		print(line)
	return {"ok": true, "notice": "Invite created. The code was printed to the Godot console (development only)."}
