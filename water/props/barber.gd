extends Node3D

const Hairstyles := preload("res://water/player/hairstyles.gd")
const PORTRAIT_FOV := 32.0
const SEATED_BEND := {"UpperLeg": PI / 2.0, "LowerLeg": -PI / 2.0, "LowerArm": 0.65}

@onready var _seat: Node3D = $StylingSeat
@onready var _model: Node3D = $StylingSeat/CharacterModel
@onready var _shop_specular: float = $ShopLight.light_specular

func _ready() -> void:
	var animation: AnimationPlayer = $BarberShop/AnimationPlayer
	animation.get_animation("barber_pole_spin").loop_mode = Animation.LOOP_LINEAR
	animation.play("barber_pole_spin")
	$BarberShop.find_child("BarberChair", true, false).reparent(_seat)
	_pose_customer()
	refresh_appearance()
	for view in [$ApproachView, $PortraitView]:
		view.look_at(to_global(Vector3(0.35, 1.65, -0.5)))


func show_customer() -> void:
	_seat.rotation.y = PI
	_model.show()
	$PortraitLight.show()
	$ShopLight.light_specular = 0.0
	refresh_appearance()


func hide_customer() -> void:
	_model.hide()
	$PortraitLight.hide()
	$ShopLight.light_specular = _shop_specular
	_seat.rotation.y = 0.0


func refresh_appearance() -> void:
	Hairstyles.apply(_model, Settings.hair_style, Settings.hair_color)


func turn_customer(angle: float) -> void:
	_seat.rotate_y(angle)


func _pose_customer() -> void:
	var animation: AnimationPlayer = _model.get_node("AnimationPlayer")
	animation.play("RESET")
	animation.advance(0.0)
	animation.pause()
	var skeleton: Skeleton3D = _model.find_child("Skeleton3D", true, false)
	for side in ["Left", "Right"]:
		for part in SEATED_BEND:
			var bone := skeleton.find_bone(side + part)
			var rotation := skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
			skeleton.set_bone_pose_rotation(bone, rotation * Quaternion(Vector3.RIGHT, SEATED_BEND[part]))
	var hip := skeleton.get_bone_global_pose(skeleton.find_bone("Hips")).origin
	_model.position += Vector3(0, 1.03, 0.1) - _seat.to_local(skeleton.to_global(hip))
