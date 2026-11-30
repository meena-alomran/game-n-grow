extends Control

@export_file("*.tscn") var shop_scene_path: String = "res://Screens/shop.tscn"
@export_file("*.tscn") var cashier_game_path: String = "res://games/cashier/CashierGame.tscn"
@export_file("*.tscn") var home_scene_path: String = "res://Screens/home_screen.tscn"

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function body.


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass


func _on_shop_pressed() -> void:
	var destination := shop_scene_path
	get_tree().change_scene_to_file(destination)


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file(home_scene_path)


func _on_cashier_play_button_pressed() -> void:
	var destination := cashier_game_path
	get_tree().change_scene_to_file(destination)
