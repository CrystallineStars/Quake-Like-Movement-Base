extends CharacterBody3D

### constants ###
const CAMERA_CONSTANT := 0.005
const CAMERA_FOV := 75.0
const RUN_FOV := 85.0
const CROUCH_SMOOTH := 2.0

const STAND_HEIGHT := 2.0
const CROUCH_HEIGHT := 1.25

const STOP_SPEED := 0.05
const JUMP_BUFFER_TIME := 0.2
const GROUND_BUFFER := 0.05

const MIN_WALK_SOUND_SPEED := 0.1
const WALK_PITCH := 1.75
const RUN_PITCH := 2.0
const CROUCH_PITCH := 1.5

signal send_player_movement

### player children ###
@onready var player := get_node(".")
@onready var boundingbox := get_node("BoundingBox")
@onready var camera := get_node("Head/CameraSmooth/Camera3D")
@onready var head := get_node("Head")
@onready var camera_smooth := get_node("Head/CameraSmooth")
@onready var model := get_node("MeshInstance3D")
@onready var stair_down_check := get_node("StairsDownCheck") as RayCast3D
@onready var stair_up_check := get_node("StairsUpCheck") as RayCast3D
@onready var jumpSnd := get_node("JumpSound")
@onready var fallSnd := get_node("FallSound")
@onready var landSnd := get_node("LandSound")
@onready var walkSnd := get_node("WalkSound")

### variables ###

#player movement
@export var walk_speed : float = 3
@export var run_speed : float = 6
var cur_speed : float
@export var crouch_speed : float = 2
@export var jump_power : float = 4
@export var trimp_speed : float = 4

#stairs
@export var max_step_height : float = 0.5
var _snapped_to_stairs_last_frame := false
var _last_frame_was_on_floor : int

#camera
@export var camera_sensitivity : float = 0.3
var step_smoothing := 18.0

#player physics variables
@export var fall_acceleration : float = 9.8
@export var move_acceleration : float = 20
@export var air_acceleration : float = 10
@export var slide_friction : float = 0.5
@export var friction : float = 10 # acceleration when movement keys are released
@export var terminal_velocity := -53.64
var long_fall_velocity := -8.0
var default_friction := friction

# movement variables
var wish_dir : Vector3
var old_velocity := Vector3.ZERO
var velocity_before_ground : Vector3

# timers
var grounded_time : float = 0
var jump_input_time : float = JUMP_BUFFER_TIME + 1.0

### flags ###
var sprinting : bool = false
var crouching : bool = false
var intheprocessofcrouching : bool = false
var is_sliding : bool

var on_ground : bool
var was_grounded : bool

func is_surface_too_steep(normal: Vector3) -> bool:
	return normal.angle_to(Vector3.UP) > self.floor_max_angle + self.wall_min_slide_angle

func _run_body_test_motion(from: Transform3D, motion: Vector3, result = null) -> bool:
	if not result: result = PhysicsTestMotionResult3D.new()
	var params := PhysicsTestMotionParameters3D.new()
	params.from = from
	params.motion = motion
	return PhysicsServer3D.body_test_motion(self.get_rid(), params, result)

func plr_jump() -> void:
	self.velocity.y += jump_power
	jump_input_time += JUMP_BUFFER_TIME
	jumpSnd.play()

func apply_friction(delta: float) -> void:
	var ground_vel := Vector3(self.velocity.x, 0, self.velocity.z)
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
	
	self.velocity.x *= new_speed
	self.velocity.z *= new_speed

func accelerate_dot(delta: float) -> void:
	if (self.velocity * Vector3(1, 0, 1)).length() > cur_speed:
		return
	#var current_speed : float = Vector3(self.velocity.x, 0, self.velocity.z).length()
	var current_speed : float = Vector3(self.velocity.x, 0, self.velocity.z).dot(wish_dir)
	var add_speed : float = cur_speed - current_speed
	if (add_speed <= 0):
		return
		
	var accel_speed = move_acceleration*delta*cur_speed
	if (accel_speed > add_speed):
		accel_speed = add_speed
	
	wish_dir.y = 0
	self.velocity += accel_speed*wish_dir

func air_accelerate(wish_vel: Vector3, delta: float) -> void:
	var wish_spd : float = wish_vel.length()
	wish_vel = wish_vel.normalized()
	
	if wish_spd > 0.5:
		wish_spd = 0.5
	
	var current_speed : float = Vector3(self.velocity.x, 0, self.velocity.z).dot(wish_vel)
	
	var add_speed : float = wish_spd - current_speed
	if add_speed <= 0:
		return
	
	var accel_speed := move_acceleration*delta*cur_speed
	if accel_speed > add_speed:
		accel_speed = add_speed
	
	wish_vel.y = 0
	self.velocity += accel_speed*wish_vel

func player_slide() -> void:
	var ground_velocity := self.velocity * Vector3(1, 0, 1)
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

func start_sprint() -> void:
	sprinting = true
	walkSnd.pitch_scale = RUN_PITCH

func end_sprint() -> void:
	sprinting = false
	walkSnd.pitch_scale = WALK_PITCH

func uncrouch_test_above(uncrouch_pos: Transform3D, uncrouch_result: PhysicsTestMotionResult3D) -> bool:
	return _run_body_test_motion(uncrouch_pos, Vector3(0, (STAND_HEIGHT-CROUCH_HEIGHT), 0), uncrouch_result) and uncrouch_result.get_collider()

func uncrouch_test_below(uncrouch_pos: Transform3D, uncrouch_result: PhysicsTestMotionResult3D) -> bool:
	return _run_body_test_motion(uncrouch_pos, Vector3(0, -(STAND_HEIGHT-CROUCH_HEIGHT), 0), uncrouch_result) and uncrouch_result.get_collider()

func crouch() -> void:
	crouching = true
	if sprinting:
		end_sprint()
	
	save_camera_pos_for_smoothing()
	intheprocessofcrouching = true
	
	boundingbox.shape.height = CROUCH_HEIGHT
	head.position.y = CROUCH_HEIGHT - (STAND_HEIGHT-CROUCH_HEIGHT)/2
	model.mesh.height = CROUCH_HEIGHT
	
	if (is_on_floor() or _snapped_to_stairs_last_frame):
		player.position.y -= (STAND_HEIGHT-CROUCH_HEIGHT)/2
	else:
		player.position.y += (STAND_HEIGHT-CROUCH_HEIGHT)/2
	
	walkSnd.pitch_scale = CROUCH_PITCH

func uncrouch() -> void:
	var uncrouch_above: bool
	var uncrouch_pos := self.global_transform
	var uncrouch_result := PhysicsTestMotionResult3D.new()
	# check above and below player for room to uncrouch
	if is_on_floor() or _snapped_to_stairs_last_frame:
		# player on floor, prioritize uncrouching above
		if uncrouch_test_above(uncrouch_pos, uncrouch_result):
			if uncrouch_test_below(uncrouch_pos, uncrouch_result):
				return
			uncrouch_above = false
		else:
			# else statement to make sure you don't uncrouch above if you can't
			uncrouch_above = true
	else:
		# player in air, prioritize uncrouching below
		if uncrouch_test_below(uncrouch_pos, uncrouch_result):
			if uncrouch_test_above(uncrouch_pos, uncrouch_result):
				return
			uncrouch_above = true
		else:
			# else statement to make sure you don't uncrouch below if you can't
			uncrouch_above = false
	
	crouching = false
	
	save_camera_pos_for_smoothing()
	intheprocessofcrouching = true
	
	if uncrouch_above:
		player.position.y += (STAND_HEIGHT-CROUCH_HEIGHT)/2
	else:
		player.position.y -= (STAND_HEIGHT-CROUCH_HEIGHT)/2
	boundingbox.shape.height = STAND_HEIGHT
	head.position.y = STAND_HEIGHT - 0.5
	model.mesh.height = STAND_HEIGHT
	
	walkSnd.pitch_scale = WALK_PITCH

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
	var move_amount : float = max(self.velocity.length() * delta, run_speed/2 * delta)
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
			#print("Moving to ", step_pos_with_clearance.origin + down_check_result.get_travel())
			self.global_position = step_pos_with_clearance.origin + down_check_result.get_travel()
			apply_floor_snap()
			_snapped_to_stairs_last_frame = true
			return true
	return false

func apply_gravity(delta: float) -> void:
	if self.velocity.y > terminal_velocity:
		self.velocity.y = self.velocity.y - (fall_acceleration*delta)
	elif self.velocity.y < terminal_velocity:
		self.velocity.y = terminal_velocity

func on_floor_check_no_bhop() -> bool:
	if is_on_floor() or _snapped_to_stairs_last_frame:
		self.velocity.y = 0
		
		if get_real_velocity().y > trimp_speed:
			self.velocity = get_real_velocity()
			return false
		
		_last_frame_was_on_floor = Engine.get_physics_frames()
		return true
	else:
		if is_on_ceiling():
			self.velocity.y = 0
		return false

func on_floor_check(delta: float) -> bool:
	if is_on_floor() or _snapped_to_stairs_last_frame:
		self.velocity.y = 0
		grounded_time += delta
		
		if grounded_time > GROUND_BUFFER:
			_last_frame_was_on_floor = Engine.get_physics_frames()
			return true
		
		if get_real_velocity().y > trimp_speed:
			self.velocity = get_real_velocity()
			grounded_time = 0
		return false
	else:
		if is_on_ceiling():
			self.velocity.y = 0
		grounded_time = 0
		
		return false

func can_jump_check() -> bool:
	if is_on_floor():
		return true
	else:
		return false

func iterate_frame_variables(delta: float) -> void:
	old_velocity = velocity
	was_grounded = on_ground
	jump_input_time += delta

func roblox_movement_sounds() -> void:
	if self.velocity == Vector3.ZERO:
		if walkSnd.playing:
			walkSnd.stop()
		return
	
	if on_ground:
		if walkSnd.playing:
			if self.velocity.length() < MIN_WALK_SOUND_SPEED:
				walkSnd.stop()
		else:
			walkSnd.play()
	else:
		if walkSnd.playing:
			walkSnd.stop()
		
		if self.velocity.y < long_fall_velocity and !fallSnd.playing:
			fallSnd.play()
		
		if old_velocity.y < long_fall_velocity and self.velocity.y >= long_fall_velocity:
			if fallSnd.playing:
				fallSnd.stop()
			landSnd.play()

func _ready() -> void:
	camera.fov = CAMERA_FOV
	
	stair_up_check.target_position = Vector3(0, -max_step_height - 0.05, 0)
	stair_down_check.target_position = Vector3(0, -max_step_height - 0.25, 0)
	walkSnd.pitch_scale = WALK_PITCH

func _physics_process(delta: float) -> void:
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	wish_dir = self.global_transform.basis * Vector3(input_dir.x, 0, input_dir.y)
	var can_jump := false
	
	iterate_frame_variables(delta)
	
	on_ground = on_floor_check(delta)
	can_jump = can_jump_check()
	
	if !on_ground:
		apply_gravity(delta)
	
	# detect jump input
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
			if crouching:
				uncrouch()
				if !crouching:
					start_sprint()
			else:
				start_sprint()
		else:
			end_sprint()
	
	if Input.is_action_just_pressed("crouch"):
		if !crouching:
			crouch()
		else:
			uncrouch()
	
	if sprinting:
		if Vector3(wish_dir.x, 0, wish_dir.z) != Vector3.ZERO:
			cur_speed = run_speed
		
	elif crouching:
		cur_speed = crouch_speed
	else:
		if wish_dir != Vector3.ZERO:
			cur_speed = walk_speed
	
	if on_ground:
		apply_friction(delta)
		accelerate_dot(delta)
	else:
		air_accelerate(wish_dir*cur_speed, delta)
	
	if !snap_up_steps(delta):
		move_and_slide()
		
		snap_down_steps()
	slide_camera_smooth_origin(delta)
	
	roblox_movement_sounds()
	
	send_player_movement.emit(self.global_position, self.velocity, self.velocity.length(), self.get_real_velocity())

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if event is InputEventMouseMotion:
			rotate_y(-event.relative.x * (camera_sensitivity*CAMERA_CONSTANT))
			camera.rotate_x(-event.relative.y * (camera_sensitivity*CAMERA_CONSTANT))
			camera.rotation.x = clamp(camera.rotation.x, deg_to_rad(-90), deg_to_rad(90))
