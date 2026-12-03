extends Control
## CTM Hub: where a caregiver lands after signing in. Rough on purpose (plain controls).
## Shows the Learners the caregiver is on the Care Team of, with a "Primary" badge where
## they are the Primary CTM and the Care Team listed under each name; lets them create a
## Learner profile, join a Care Team with an invite code, and (as Primary) invite another
## CTM. Settings, Account, Help, Templates and Notifications are placeholders for now.
## All data comes from CareTeamServices.repository(); this screen never touches HTTP.
## The dashboard (global runs and settings) is one button away until those become
## per-Learner.

const HOME_SCREEN := "res://Screens/home_screen.tscn"
const DASHBOARD_SCREEN := "res://Screens/dashboard_screen.tscn"
const PLACEHOLDERS := ["Templates", "Settings", "Account", "Help"]

@onready var status_label: Label = %Status
@onready var page: VBoxContainer = %Page
@onready var create_button: Button = %CreateLearner
@onready var join_button: Button = %JoinTeam

var _repository: CareTeamRepository
var _delivery: InviteDelivery
var _learners_box: VBoxContainer
var _empty_label: Label
var _loading := false


func _ready() -> void:
	if not await CtmAuthScreen.begin(self):
		return # not signed in: sent to the sign-in screen
	_repository = CareTeamServices.repository()
	_delivery = CareTeamServices.invite_delivery()
	_add_account_bar()
	_add_toolbar()
	_build_page()
	_load_learners()


## Signed-in info and Sign out buttons, just under the title row (same as the dashboard).
func _add_account_bar() -> void:
	var content: VBoxContainer = $Margin/Card/Content
	var bar := CtmAccountBar.new()
	content.add_child(bar)
	content.move_child(bar, 1)


## Notifications bell (empty for now), placeholders for the screens that do not exist yet,
## and the way to the existing dashboard.
func _add_toolbar() -> void:
	var content: VBoxContainer = $Margin/Card/Content
	var toolbar := HFlowContainer.new()
	toolbar.add_theme_constant_override("h_separation", 10)
	toolbar.add_theme_constant_override("v_separation", 8)

	var bell := MenuButton.new()
	bell.text = "Notifications"
	bell.flat = false
	bell.custom_minimum_size = Vector2(0, 44)
	bell.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	bell.get_popup().add_item("No notifications yet", 0)
	bell.get_popup().set_item_disabled(0, true)
	toolbar.add_child(bell)

	for label in PLACEHOLDERS:
		var button := Button.new()
		button.text = label
		button.disabled = true
		button.tooltip_text = "Coming soon"
		button.custom_minimum_size = Vector2(0, 44)
		toolbar.add_child(button)

	var dashboard := Button.new()
	dashboard.text = "Open Dashboard"
	dashboard.tooltip_text = "Runs and game settings (for all Learners, for now)"
	dashboard.custom_minimum_size = Vector2(0, 44)
	dashboard.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	dashboard.pressed.connect(_on_open_dashboard_pressed)
	toolbar.add_child(dashboard)

	content.add_child(toolbar)
	content.move_child(toolbar, 2)


func _build_page() -> void:
	page.add_theme_constant_override("separation", 14)
	var title := Label.new()
	title.text = "Your Learners"
	title.add_theme_font_size_override("font_size", 24)
	page.add_child(title)

	_empty_label = Label.new()
	_empty_label.text = "You're not on any Care Team yet. Create a Learner profile, or join a Care Team with an invite code."
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.visible = false
	page.add_child(_empty_label)

	_learners_box = VBoxContainer.new()
	_learners_box.add_theme_constant_override("separation", 12)
	page.add_child(_learners_box)


# --- Loading ----------------------------------------------------------------

## Loads the Learners, then each Learner's Care Team (one request each: fine for a handful).
func _load_learners() -> void:
	if _loading:
		return
	_loading = true
	_set_busy(true)
	status_label.text = "Loading your Learners..."

	var result: Dictionary = await _repository.list_learners()
	if not is_inside_tree():
		return
	if not result["ok"]:
		status_label.text = str(result["message"])
		_loading = false
		_set_busy(false)
		return

	var entries := []
	for learner: Dictionary in result["learners"]:
		var team: Dictionary = await _repository.list_care_team(str(learner.get("id", "")))
		if not is_inside_tree():
			return
		entries.append({"learner": learner, "team": team})

	_render(entries)
	status_label.text = ""
	_loading = false
	_set_busy(false)


func _render(entries: Array) -> void:
	for child in _learners_box.get_children():
		_learners_box.remove_child(child)
		child.queue_free()
	_empty_label.visible = entries.is_empty()
	for entry: Dictionary in entries:
		var card := LearnerCard.new()
		card.setup(entry["learner"], entry["team"])
		card.invite_requested.connect(_on_invite_requested)
		_learners_box.add_child(card)


func _set_busy(busy: bool) -> void:
	create_button.disabled = busy
	join_button.disabled = busy


# --- Actions ------------------------------------------------------------------

func _on_create_learner_pressed() -> void:
	var dialog := CreateLearnerDialog.new()
	dialog.setup(_repository)
	dialog.created.connect(_load_learners)
	add_child(dialog)
	dialog.popup_centered()


func _on_join_team_pressed() -> void:
	var dialog := JoinCareTeamDialog.new()
	dialog.setup(_repository)
	dialog.joined.connect(func(_learner_id: String) -> void: _load_learners())
	add_child(dialog)
	dialog.popup_centered()


func _on_invite_requested(learner: Dictionary) -> void:
	var dialog := InviteDialog.new()
	dialog.setup(_repository, _delivery, learner)
	add_child(dialog)
	dialog.popup_centered()


# --- Navigation ---------------------------------------------------------------

func _on_open_dashboard_pressed() -> void:
	get_tree().change_scene_to_file(DASHBOARD_SCREEN)


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file(HOME_SCREEN)
