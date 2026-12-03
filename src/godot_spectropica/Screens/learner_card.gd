class_name LearnerCard
extends PanelContainer
## One Learner on the CTM Hub: the name, a "Primary" or "Member" badge, the Care Team
## listed underneath, and (only for the Primary CTM) an "Invite CTM" button. Rough on
## purpose: plain controls, no per-Learner screen yet. Built in code from the rows the
## repository returns; it makes no requests itself.

signal invite_requested(learner: Dictionary)

const BADGE_PRIMARY := "★ Primary"
const BADGE_MEMBER := "Member"
const INK := Color(0.13, 0.24, 0.19)
const MUTED := Color(0.32, 0.42, 0.37)
const ERROR_INK := Color(0.60, 0.12, 0.10)

var learner: Dictionary = {}


## learner: a row from list_learners(). team_result: the result of list_care_team() for it
## (a failed result shows a short note instead of the member lines).
func setup(learner_row: Dictionary, team_result: Dictionary) -> void:
	learner = learner_row
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.93, 0.96, 0.92)
	style.set_corner_radius_all(14)
	style.set_content_margin_all(14)
	add_theme_stylebox_override("panel", style)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	box.add_child(head)

	var name_label := Label.new()
	name_label.text = str(learner_row.get("display_name", ""))
	name_label.add_theme_font_size_override("font_size", 24)
	name_label.add_theme_color_override("font_color", INK)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(name_label)

	var is_primary := bool(learner_row.get("is_primary", false))
	var badge := Label.new()
	badge.text = BADGE_PRIMARY if is_primary else BADGE_MEMBER
	badge.add_theme_font_size_override("font_size", 18)
	badge.add_theme_color_override("font_color", INK if is_primary else MUTED)
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(badge)

	if is_primary:
		var invite := Button.new()
		invite.text = "Invite CTM"
		invite.custom_minimum_size = Vector2(0, 42)
		invite.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		invite.pressed.connect(func() -> void: invite_requested.emit(learner))
		head.add_child(invite)

	box.add_child(_small_label("Care Team", MUTED))
	if team_result.get("ok", false):
		for member in team_result.get("members", []):
			box.add_child(_small_label(team_line(member), INK))
	else:
		box.add_child(_small_label("Couldn't load the Care Team. %s" % str(team_result.get("message", "")), ERROR_INK))


## "Alex  ·  Primary" or "Bo  ·  Member  ·  can edit game settings".
static func team_line(member: Dictionary) -> String:
	var is_primary := bool(member.get("is_primary", false))
	var text := "%s  ·  %s" % [str(member.get("display_name", "")), "Primary" if is_primary else "Member"]
	if not is_primary and bool(member.get("can_edit_game_settings", false)):
		text += "  ·  can edit game settings"
	return text


func _small_label(text: String, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label
