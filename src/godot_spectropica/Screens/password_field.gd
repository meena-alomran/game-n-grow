class_name PasswordField
extends LineEdit
## A password box with an eye button inside it. The text is hidden until the eye is
## opened. Each box has its own eye. Styling comes from the caretaker theme
## (type variations "PasswordLineEdit" and "IconButton").

const ICON_HIDDEN := preload("res://Arts/icons/eye.svg") ## shown while the password is hidden: click to reveal
const ICON_SHOWN := preload("res://Arts/icons/eye_off.svg") ## shown while the password is visible: click to hide

@onready var _eye: Button = %EyeButton


func _ready() -> void:
	_eye.toggled.connect(_on_eye_toggled)
	_apply(false)


## Hides the text again (used after a sign-in attempt clears the box).
func hide_password() -> void:
	_eye.set_pressed_no_signal(false)
	_apply(false)


func _on_eye_toggled(revealed: bool) -> void:
	_apply(revealed)


func _apply(revealed: bool) -> void:
	secret = not revealed
	_eye.icon = ICON_SHOWN if revealed else ICON_HIDDEN
	_eye.tooltip_text = "Hide password" if revealed else "Show password"
