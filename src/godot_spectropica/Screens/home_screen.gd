extends Control

const GAME_SUITE := "res://Screens/game_suite.tscn"
const CTM_SCREEN := "res://Screens/dashboard_screen.tscn"
const CTM_AUTH_SCREEN := "res://Screens/ctm_auth_screen.tscn"

func _ready() -> void:
	# Pick up any changes a caretaker made since the app launched.
	GameSettings.refresh_from_remote()

func _on_learner_pressed() -> void:
	get_tree().change_scene_to_file(GAME_SUITE)

func _on_ctm_pressed() -> void:
	# Caregiver area: straight in if already signed in (the dashboard checks again),
	# otherwise the sign-in screen.
	var destination := CTM_SCREEN if AuthService.is_signed_in() else CTM_AUTH_SCREEN
	get_tree().change_scene_to_file(destination)
