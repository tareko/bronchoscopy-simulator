class_name VRScopeInput
extends RefCounted

## Wand-only control of the scope, with the printed prop as an optional upgrade.
##
## This is the default input path: two Vive wands are enough to train.
##
##   scope hand (right)   push/pull while holding grip  -> insertion (ratcheted)
##                        wrist roll about the wand axis -> shaft torque
##   lever hand (left)    trackpad Y                     -> deflection lever
##
## If a joystick is connected *and* looks like the printed prop's HID device,
## it takes over the deflection lever; everything else is unchanged. A generic
## gamepad is ignored so it cannot hijack the trackpad lever.
##
## Action names match the committed OpenXR action map (`res://openxr_action_map.tres`)
## and Godot's default action set: "primary" is the trackpad/thumbstick,
## "grip_click" is the Vive squeeze click, "grip" is the float grip on
## controllers that expose squeeze/value. Missing actions simply read zero.

const PAD_ACTION := "primary"
const GRIP_FLOAT_ACTION := "grip"
const GRIP_CLICK_ACTION := "grip_click"
const WARN_AFTER_S := 8.0
const PROP_NAME_HINTS := [
	"pico", "rp2040", "as5600", "prop", "bronchoscopy", "arduino",
]

var scope_hand: XRController3D
var lever_hand: XRController3D
var joystick_device := -1          ## >= 0 when a prop controller is present
var joystick_axis := JOY_AXIS_LEFT_X
var pad_action := PAD_ACTION
var grip_float_action := GRIP_FLOAT_ACTION
var grip_click_action := GRIP_CLICK_ACTION

var ratchet := InsertionRatchet.new()
var lever_mapper := LeverMapper.new()

var _torque_ref := Basis.IDENTITY
var _roll_last := 0.0
var _engaged := false
var _warned := false
var _elapsed := 0.0
var _input_seen := false
var _scan_timer := 0.0


## Does this joystick name look like the printed prop's controller?
static func looks_like_prop(device_name: String) -> bool:
	var lower := device_name.to_lower()
	for hint in PROP_NAME_HINTS:
		if lower.find(hint) >= 0:
			return true
	return false


func setup(scope: XRController3D, lever: XRController3D) -> void:
	scope_hand = scope
	lever_hand = lever
	joystick_device = _find_prop_joystick()
	if joystick_device >= 0:
		print("input: prop joystick '%s' (device %d), axis %d" % [
			Input.get_joy_name(joystick_device), joystick_device, joystick_axis])
	else:
		var pads := Input.get_connected_joypads()
		if not pads.is_empty():
			print("input: ignoring %d non-prop joystick(s); using VR controllers" % pads.size())


func _find_prop_joystick() -> int:
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		return -1
	# Explicit override for hardware whose HID name does not contain a hint.
	var override := OS.get_environment("BRONCHSIM_JOYSTICK")
	if not override.is_empty() and override.is_valid_int():
		var wanted := int(override)
		if pads.has(wanted):
			return wanted
	for device in pads:
		if looks_like_prop(Input.get_joy_name(device)):
			return device
	return -1


## One frame of input. Returns {insert_mm, lever, roll_deg, mode}.
func update(delta: float) -> Dictionary:
	var out := {"insert_mm": 0.0, "lever": 0.0, "roll_deg": 0.0, "mode": "wand"}
	if scope_hand == null:
		return out

	# Re-scan occasionally so a prop connected after launch is picked up.
	if joystick_device < 0:
		_scan_timer += delta
		if _scan_timer >= 1.0:
			_scan_timer = 0.0
			joystick_device = _find_prop_joystick()
			if joystick_device >= 0:
				print("input: prop joystick connected: '%s' (device %d)" % [
					Input.get_joy_name(joystick_device), joystick_device])

	# ---- deflection -------------------------------------------------------
	if joystick_device >= 0:
		out["lever"] = lever_mapper.map_axis(Input.get_joy_axis(joystick_device, joystick_axis))
		out["mode"] = "prop"
		if absf(float(out["lever"])) > 0.0001:
			_input_seen = true
	elif lever_hand != null:
		var pad: Vector2 = lever_hand.get_vector2(pad_action)
		# Godot reports "up" on the pad as negative Y; pushing the thumb forward
		# should deflect the tip up, so negate.
		out["lever"] = lever_mapper.map_axis(-pad.y)
		if pad.length_squared() > 0.000001:
			_input_seen = true

	# ---- insertion and torque --------------------------------------------
	var grip_value: float = scope_hand.get_float(grip_float_action)
	var grip_click: bool = scope_hand.is_button_pressed(grip_click_action)
	var clutch: bool = grip_value > 0.5 or grip_click
	if clutch:
		_input_seen = true
	var basis: Basis = scope_hand.global_basis
	var forward: Vector3 = -basis.z          # Godot forward

	if clutch and not _engaged:
		# capture the reference orientation when the trainee takes hold
		_engaged = true
		_torque_ref = basis
		_roll_last = 0.0
		ratchet.reset(scope_hand.global_position)
	elif not clutch and _engaged:
		_engaged = false

	out["insert_mm"] = ratchet.step(scope_hand.global_position, forward, clutch, delta)

	if _engaged:
		var roll: float = TorqueTracker.roll_degrees(basis, _torque_ref, forward)
		# Rotation is modulo 360 degrees, so a roll wrap at +/-180 still applies
		# the correct incremental twist to the bending plane.
		out["roll_deg"] = roll - _roll_last
		_roll_last = roll

	if _elapsed >= WARN_AFTER_S and not _warned and not _input_seen:
		_warned = true
		_elapsed = WARN_AFTER_S
		push_warning("input: no controller gesture received yet. Check that the "
			+ "OpenXR action map binds /interaction_profiles/htc/vive_controller "
			+ "and that SteamVR/Monado is tracking the controllers.")
	_elapsed += delta
	return out
