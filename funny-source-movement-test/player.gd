extends CharacterBody3D

const CAMERA_CONSTANT := 0.005
const CAMERA_FOV := 90.0
const RUN_FOV := 100.0
const CROUCH_SMOOTH := 2.0

const STAND_HEIGHT := 2.0
const CROUCH_HEIGHT := 1.25

const STOP_SPEED := 0.05
const JUMP_BUFFER_TIME := 0.2
const GROUND_BUFFER := 0.05

signal send_player_movement

### player children ###
@onready var player := get_node(".")
@onready var boundingbox := get_node("BoundingBox")
@onready var camera := get_node("Head/CameraSmooth/Camera3D")
@onready var head := get_node("Head")
@onready var camera_smooth := get_node("Head/CameraSmooth")
@onready var model := get_node("MeshInstance3D")
@onready var uncrouch_cast := get_node("UncrouchCheck") as RayCast3D
@onready var stair_down_check := get_node("StairsDownCheck") as RayCast3D
@onready var stair_up_check := get_node("StairsUpCheck") as RayCast3D
@onready var jumpSnd := get_node("JumpSound")
@onready var fallSnd := get_node("FallSound")
@onready var landSnd := get_node("LandSound")

### variables ###
#player movement
@export var health : int = 100
@export var walk_speed : float = 3
@export var run_speed : float = 6
var cur_speed : float
@export var crouch_speed : float = 2
@export var jump_power : float = 4

#stairs
@export var max_step_height : float = 0.5
var _snapped_to_stairs_last_frame := false
var _last_frame_was_on_floor : int

#camera
@export var camera_sensitivity : float = 0.2
var step_smoothing := 18.0

#player physics variables
@export var fall_acceleration : float = 9.8
@export var move_acceleration : float = 20
@export var air_acceleration : float = 4
@export var friction : float = 10 # acceleration when movement keys are released
@export var terminal_velocity := -53.64
var long_fall_velocity := -8.0

# slide variables
@onready var default_friction := friction
var slide_friction = friction * 0.125
var is_sliding : bool = false

var wish_dir : Vector3

var target_velocity := Vector3.ZERO
var old_velocity := Vector3.ZERO

var on_ground : bool
var was_grounded : bool

var grounded_time : float = 0
var jump_input_time : float = 0

var moving : bool = false
var sprinting : bool = false
var crouching : bool = false
var intheprocessofcrouching : bool = false

var prev_sprinting : bool = false

func is_surface_too_steep(normal: Vector3) -> bool:
	return normal.angle_to(Vector3.UP) > self.floor_max_angle + self.wall_min_slide_angle

func _run_body_test_motion(from: Transform3D, motion: Vector3, result = null) -> bool:
	if not result: result = PhysicsTestMotionResult3D.new()
	var params := PhysicsTestMotionParameters3D.new()
	params.from = from
	params.motion = motion
	return PhysicsServer3D.body_test_motion(self.get_rid(), params, result)

func plr_jump() -> void:
	target_velocity.y += jump_power
	jump_input_time += JUMP_BUFFER_TIME
	jumpSnd.play()

func apply_friction(delta: float) -> void:
	var ground_vel := Vector3(target_velocity.x, 0, target_velocity.z)
	var ground_spd := ground_vel.length()
	#var cur_move_dir := ground_vel.normalized()
	
	if ground_spd == 0:
		return
	
	var control : float
	if (ground_spd < STOP_SPEED): control = STOP_SPEED 
	else: control = ground_spd
	
	var new_speed : float = ground_spd - delta*control*friction
	if (new_speed < 0):
		new_speed = 0
	new_speed /= ground_spd
	
	target_velocity.x *= new_speed
	target_velocity.z *= new_speed

func accelerate_dot(delta: float) -> void:
	if (target_velocity * Vector3(1, 0, 1)).length() > cur_speed:
		return
	#var current_speed : float = Vector3(target_velocity.x, 0, target_velocity.z).length()
	var current_speed : float = Vector3(target_velocity.x, 0, target_velocity.z).dot(wish_dir)
	var add_speed : float = cur_speed - current_speed
	if (add_speed <= 0):
		return
		
	var accel_speed = move_acceleration*delta*cur_speed
	if (accel_speed > add_speed):
		accel_speed = add_speed
	
	wish_dir.y = 0
	target_velocity += accel_speed*wish_dir

func air_accelerate(wish_vel: Vector3, delta: float) -> void:
	var wish_spd : float = wish_vel.length()
	wish_vel = wish_vel.normalized()
	
	if wish_spd > 0.5:
		wish_spd = 0.5
	
	var current_speed : float = Vector3(target_velocity.x, 0, target_velocity.z).dot(wish_vel)
	
	var add_speed : float = wish_spd - current_speed
	if add_speed <= 0:
		return
	
	var accel_speed := move_acceleration*delta*cur_speed
	if accel_speed > add_speed:
		accel_speed = add_speed
	
	wish_vel.y = 0
	target_velocity += accel_speed*wish_vel

func player_slide() -> void:
	var ground_velocity := target_velocity * Vector3(1, 0, 1)
	var ground_spd := ground_velocity.length()
	
	if ground_spd > run_speed - (0.667)*(run_speed-walk_speed):
		is_sliding = true
		friction = slide_friction

func unslide() -> void:
	is_sliding = false
	friction = default_friction

func change_camera_fov(A: float, B: float) -> void:
	if camera.fov >= CAMERA_FOV and camera.fov <= RUN_FOV:
		camera.fov = lerp(A, B, 0.125)

func crouch() -> void:
	crouching = true
	if sprinting:
		sprinting = false
	
	save_camera_pos_for_smoothing()
	intheprocessofcrouching = true
	
	boundingbox.shape.height = CROUCH_HEIGHT
	head.position.y = CROUCH_HEIGHT - (STAND_HEIGHT-CROUCH_HEIGHT)/2
	model.mesh.height = CROUCH_HEIGHT
	
	if (is_on_floor() or _snapped_to_stairs_last_frame):
		player.position.y -= (STAND_HEIGHT-CROUCH_HEIGHT)/2
	else:
		player.position.y += (STAND_HEIGHT-CROUCH_HEIGHT)/2
	
	uncrouch_cast.position = Vector3(0, CROUCH_HEIGHT + (STAND_HEIGHT-CROUCH_HEIGHT)/2, 0)
	uncrouch_cast.target_position = Vector3(0, -(STAND_HEIGHT-CROUCH_HEIGHT), 0)

func uncrouch() -> void:
	if uncrouch_cast.get_collider():
		return
	
	crouching = false
	
	save_camera_pos_for_smoothing()
	intheprocessofcrouching = true
	player.position.y += (STAND_HEIGHT-CROUCH_HEIGHT)/2
	boundingbox.shape.height = STAND_HEIGHT
	head.position.y = STAND_HEIGHT - 0.5
	model.mesh.height = STAND_HEIGHT

# NOTE: find a way to make this work with _saved_camera_global_pos as a typed variable
var _saved_camera_global_pos = null
func save_camera_pos_for_smoothing() -> void:
	if _saved_camera_global_pos == null:
		_saved_camera_global_pos = camera_smooth.global_position

func slide_camera_smooth_origin(delta: float) -> void:
	if _saved_camera_global_pos == null:
		return
	camera_smooth.global_position.y = _saved_camera_global_pos.y 
	camera_smooth.position.y = clampf(camera_smooth.position.y, -0.7, 0.7)
	var move_amount : float = max(self.velocity.length() * delta, cur_speed/2 * delta)
	if intheprocessofcrouching:
		move_amount *= CROUCH_SMOOTH
	camera_smooth.position.y = move_toward(camera_smooth.position.y, 0.0, move_amount)
	_saved_camera_global_pos = camera_smooth.global_position
	if camera_smooth.position.y == 0:
		_saved_camera_global_pos = null #stop smoothing
		intheprocessofcrouching = false

func snap_down_steps() -> void:
	var did_snap := false
	var floor_below : bool = stair_down_check.is_colliding() and not is_surface_too_steep(stair_down_check.get_collision_normal())
	var was_on_floor_last_frame = Engine.get_physics_frames() - _last_frame_was_on_floor == 1
	if not on_ground and velocity.y <= 0 and (was_on_floor_last_frame or _snapped_to_stairs_last_frame) and floor_below:
		var body_test_result := PhysicsTestMotionResult3D.new()
		if _run_body_test_motion(self.global_transform, Vector3(0, -max_step_height, 0), body_test_result):
			save_camera_pos_for_smoothing()
			var translate_y : float = body_test_result.get_travel().y
			self.position.y += translate_y
			apply_floor_snap()
			did_snap = true
	_snapped_to_stairs_last_frame = did_snap

func snap_up_steps(delta : float) -> bool:
	if not on_ground and not _snapped_to_stairs_last_frame:
		return false
	# Don't snap stairs if trying to jump, also no need to check for stairs ahead if not moving
	if self.velocity.y > 0 or (self.velocity * Vector3(1,0,1)).length() == 0: return false
	var expected_move_motion := self.velocity * Vector3(1, 0, 1) * delta
	var step_pos_with_clearance := self.global_transform.translated(expected_move_motion + Vector3(0, max_step_height + 0.05, 0))
	# Run a body_test_motion slightly above the pos we expect to move to, towards the floor.
	#  We give some clearance above to ensure there's ample room for the player.
	#  If it hits a step <= MAX_STEP_HEIGHT, we can teleport the player on top of the step
	#  along with their intended motion forward.
	var down_check_result := PhysicsTestMotionResult3D.new()
	if (_run_body_test_motion(step_pos_with_clearance, Vector3(0, -(max_step_height + 0.05), 0), down_check_result)
	and (down_check_result.get_collider().is_class("StaticBody3D") or down_check_result.get_collider().is_class("CSGShape3D"))):
		#print("steppable object")
		var step_height := ((step_pos_with_clearance.origin + down_check_result.get_travel()) - self.global_position).y
		# Note I put the step_height <= 0.01 in just because I noticed it prevented some physics glitchiness
		# 0.02 was found with trial and error. Too much and sometimes get stuck on a stair. Too little and can jitter if running into a ceiling.
		# The normal character controller (both jolt & default) seems to be able to handled steps up of 0.1 anyway
		if step_height > max_step_height or step_height <= 0.01 or (down_check_result.get_collision_point() - self.global_position).y > max_step_height:
			return false
		stair_up_check.global_position = Vector3(down_check_result.get_collision_point().x, self.global_position.y, down_check_result.get_collision_point().z) + Vector3(0, max_step_height, 0) + expected_move_motion.normalized() * 0.1
		stair_up_check.force_raycast_update()
		if stair_up_check.is_colliding() and not is_surface_too_steep(stair_up_check.get_collision_normal()):
			save_camera_pos_for_smoothing()
			#print("Position prior to step: ", self.global_position)
			print("Moving to ", step_pos_with_clearance.origin + down_check_result.get_travel())
			self.global_position = step_pos_with_clearance.origin + down_check_result.get_travel()
			apply_floor_snap()
			_snapped_to_stairs_last_frame = true
			return true
	return false



func on_floor_check(delta: float) -> void:
	if !is_on_floor():
		if is_on_ceiling():
			target_velocity.y = 0
		
		if target_velocity.y > terminal_velocity:
			target_velocity.y = target_velocity.y - (fall_acceleration*delta)
		grounded_time = 0
		on_ground = false
	else:
		target_velocity.y = 0
		grounded_time += delta
		
		if grounded_time > GROUND_BUFFER or _snapped_to_stairs_last_frame:
			if get_real_velocity().y > 3:
				on_ground = false
				target_velocity = get_real_velocity()
			else:
				on_ground = true
				_last_frame_was_on_floor = Engine.get_physics_frames()
		else:
			on_ground = false

func _ready() -> void:
	stair_up_check.target_position = Vector3(0, -max_step_height - 0.05, 0)
	stair_down_check.target_position = Vector3(0, -max_step_height - 0.25, 0)

func _physics_process(delta: float) -> void:
	var camera_dir : Vector3 = camera.get_global_transform().basis.z * -1
	var forward_dir := Vector3(camera_dir.x, 0, camera_dir.z).normalized()
	wish_dir = Vector3.ZERO
	var perp_dir := camera_dir.rotated(Vector3.UP, PI/2)
	var can_jump := false
	
	old_velocity = velocity
	was_grounded = on_ground
	
	on_floor_check(delta)
	
	if is_on_floor():
		can_jump = true
	else:
		can_jump = false
	
	# detect base input
	if Input.is_action_pressed("move_forward"):
		wish_dir += forward_dir
	if Input.is_action_pressed("move_back"):
		wish_dir -= forward_dir
	if Input.is_action_pressed("move_left"):
		wish_dir += perp_dir
	if Input.is_action_pressed("move_right"):
		wish_dir -= perp_dir
	if Input.is_action_just_pressed("jump"):
		jump_input_time = 0
	if jump_input_time < JUMP_BUFFER_TIME and can_jump:
		plr_jump()
		can_jump = false
	
	if wish_dir == Vector3.ZERO:
		cur_speed = 0.0
	else:
		wish_dir = wish_dir.normalized()
	
	# detect input for movement changing
	if Input.is_action_just_pressed("sprint"):
		if !sprinting:
			if !(uncrouch_cast.get_collider()):
				sprinting = true
				if crouching:
					uncrouch()
		else:
			sprinting = false
	
	if Input.is_action_just_pressed("crouch"):
		if !crouching:
			crouch()
		else:
			uncrouch()
	
	if sprinting:
		if Vector3(wish_dir.x, 0, wish_dir.z) != Vector3.ZERO:
			
			if camera.fov < RUN_FOV:
				change_camera_fov(camera.fov, RUN_FOV)
			
			cur_speed = run_speed
		
		else:
			change_camera_fov(camera.fov, CAMERA_FOV)
	elif crouching:
		cur_speed = crouch_speed
		
		if camera.fov > CAMERA_FOV:
			change_camera_fov(camera.fov, CAMERA_FOV)
	else:
		if wish_dir != Vector3.ZERO:
			cur_speed = walk_speed
		
		if camera.fov > CAMERA_FOV:
			change_camera_fov(camera.fov, CAMERA_FOV)
	
	#var floor_angle := get_floor_angle()
	if on_ground:
		apply_friction(delta)
		accelerate_dot(delta)
	else:
		air_accelerate(wish_dir*cur_speed, delta)
	
	prev_sprinting = sprinting
	jump_input_time += delta
	
	velocity = target_velocity
	if not snap_up_steps(delta):
		move_and_slide()
		
		snap_down_steps()
	slide_camera_smooth_origin(delta)
	
	if self.velocity.y < long_fall_velocity and !fallSnd.playing:
		fallSnd.play()
	
	if old_velocity.y < long_fall_velocity and self.velocity.y >= long_fall_velocity:
		if fallSnd.playing:
			fallSnd.stop()
		landSnd.play()
	
	send_player_movement.emit(self.global_position, self.velocity, self.velocity.length())
	#print(str(cur_speed) + " " + str(Vector3(velocity.x, 0, velocity.z).length()) + " " + str(target_velocity))

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if event is InputEventMouseMotion:
			head.rotate_y(-event.relative.x * (camera_sensitivity*CAMERA_CONSTANT))
			camera.rotate_x(-event.relative.y * (camera_sensitivity*CAMERA_CONSTANT))
			camera.rotation.x = clamp(camera.rotation.x, deg_to_rad(-89), deg_to_rad(89))
