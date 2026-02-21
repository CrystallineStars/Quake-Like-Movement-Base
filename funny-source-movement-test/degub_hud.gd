extends Control

@onready var pos_label := get_node("ColorRect/Values/Position")
@onready var vel_label := get_node("ColorRect/Values/Velocity")
@onready var speed_label := get_node("ColorRect/Values/Speed")
@onready var fps_label := get_node("ColorRect2/FPSLabel")

func _on_player_send_player_movement(pos: Vector3, vel: Vector3, spd: float) -> void:
	pos_label.text = str(pos.snappedf(0.001))
	vel_label.text = str(vel.snappedf(0.001))
	speed_label.text = str(snappedf(spd, 0.001))

func _process(delta: float) -> void:
	fps_label.text = str(Engine.get_frames_per_second()) + " FPS"
