extends SceneTree

## Headless test suite. Run with:
##
##   godot --headless --path . --script tests/run_tests.gd
##
## Exits non-zero on the first failed expectation. Keeping this dependency-free
## means CI needs nothing but a Godot binary.

const AirwayTreeScript := preload("res://src/anatomy/airway_tree.gd")
const AirwayMeshBuilderScript := preload("res://src/anatomy/airway_mesh_builder.gd")
const OralAnatomyScript := preload("res://src/anatomy/oral_anatomy.gd")
const EndoscopeScript := preload("res://src/scope/endoscope.gd")
const ProcedureLogScript := preload("res://src/metrics/procedure_log.gd")
const LeverMapperScript := preload("res://src/scope/lever_mapper.gd")
const TrackingSanityScript := preload("res://src/xr/tracking_sanity.gd")
const InsertionRatchetScript := preload("res://src/input/insertion_ratchet.gd")
const TorqueTrackerScript := preload("res://src/input/torque_tracker.gd")
const VRScopeInputScript := preload("res://src/xr/vr_scope_input.gd")
const MainScript := preload("res://src/main.gd")
const DemoRecorderScript := preload("res://src/demo/demo_recorder.gd")
const GameplayCaptureScript := preload("res://src/demo/gameplay_capture.gd")

const TREE_PATH := "res://assets/anatomy/generic_adult.json"

var _checks := 0
var _failures: Array[String] = []
var _current := ""


func _initialize() -> void:
	print("== bronchoscopy simulator: headless tests ==")

	_test_tree_loads()
	_test_tree_laterality_and_depth()
	_test_nearest_point_and_clamp()
	_test_passability()
	_test_scope_insert_and_withdraw()
	_test_scope_blocks_on_narrow_airway()
	_test_metrics_and_export()
	_test_evidence_metrics()
	_test_lever_mapper()
	_test_tracking_sanity()
	_test_wand_insertion_and_torque()
	_test_scripted_run()
	_test_radius_profile_and_mesh()
	_test_endoscopic_visual_setup()
	_test_all_scored_segments_reachable()
	_test_guidance_label()
	_test_schema_contract_and_validation()
	_test_visit_and_coverage_semantics()
	_test_rubric_scoring()
	_test_frame_rate_independent_contacts()
	_test_csv_export_valid()
	_test_session_round_trip()
	_test_endoscope_edge_cases()
	_test_vr_input_defaults()
	_test_ratchet_time_based()
	_test_openxr_action_map()

	print("")
	if _failures.is_empty():
		print("PASS  %d checks" % _checks)
		quit(0)
	else:
		print("FAIL  %d/%d checks failed" % [_failures.size(), _checks])
		for failure in _failures:
			print("  - " + failure)
		quit(1)


# --------------------------------------------------------------------------
# Tests
# --------------------------------------------------------------------------

func _test_tree_loads() -> void:
	_begin("tree loads")
	var tree = _load_tree()
	if tree == null:
		return
	_check(tree.nodes.size() >= 60, "expected at least 60 centreline segments, got %d" % tree.nodes.size())
	_check(tree.has_label("RMB"), "missing right main bronchus")
	_check(tree.has_label("LB10"), "missing left posterior basal segment")
	_check(tree.scored_labels().size() == 26, "expected 26 scored segments, got %d" % tree.scored_labels().size())
	_check(tree.entry_label() == "ENTRY", "entry should be ENTRY, got %s" % tree.entry_label())


func _test_tree_laterality_and_depth() -> void:
	_begin("tree laterality and depth")
	var tree = _load_tree()
	if tree == null:
		return
	# +X is the subject's left, so right-lung branches are negative X.
	_check(tree.end_of("RB10").x < 0.0, "RB10 should lie in the right lung (-X), got %.1f" % tree.end_of("RB10").x)
	_check(tree.end_of("LB10").x > 0.0, "LB10 should lie in the left lung (+X), got %.1f" % tree.end_of("LB10").x)
	_check(tree.depth_of("RB10") > tree.depth_of("TRACH"), "segments must be deeper than the trachea end")
	_check(absf(tree.depth_of("TRACH") - 245.0) < 30.0,
		"carina depth should be near 245 mm, got %.1f" % tree.depth_of("TRACH"))
	_check(tree.descendants_of("RMB").has("RB10"), "RB10 should descend from RMB")
	_check(tree.route_to("RB10").size() >= 4, "route to RB10 should pass several segments")
	_check(tree.max_depth_mm() < 600.0, "tree must fit inside a 600 mm scope")


func _test_nearest_point_and_clamp() -> void:
	_begin("nearest point and lumen clamp")
	var tree = _load_tree()
	if tree == null:
		return

	var on_axis: Vector3 = tree.end_of("RB6")
	var hit: Dictionary = tree.nearest_on_centerline(on_axis)
	_check(float(hit["radial_mm"]) < 1.0, "point on the centreline should have ~0 radial distance")
	_check(str(hit["label"]) == "RB6", "nearest segment should be RB6, got %s" % hit["label"])

	var radius: float = float(hit["radius_mm"])
	var outside: Vector3 = on_axis + Vector3(radius * 4.0, 0.0, 0.0)
	var clamped: Vector3 = tree.clamp_to_lumen(outside, 0.0, 0.0)
	var after: Dictionary = tree.nearest_on_centerline(clamped)
	# Judge against the segment the clamped point actually lands on: near a
	# bifurcation the projection can switch, and the lumen tapers along a segment.
	var allowed_after: float = float(after["radius_mm"])
	_check(float(after["radial_mm"]) <= allowed_after + 0.1,
		"clamped point should sit inside the lumen it lands on (radial %.2f > radius %.2f)" % [
			after["radial_mm"], allowed_after])

	var scope_clamped: Vector3 = tree.clamp_to_lumen(outside, 0.35, 2.9)
	var scope_after: Dictionary = tree.nearest_on_centerline(scope_clamped)
	# Judge against the segment the clamped point actually lands on: near a
	# bifurcation the projection can switch to a narrower child.
	var clearance_after: float = float(scope_after["radius_mm"]) - 0.35 - 2.9
	_check(float(scope_after["radial_mm"]) <= maxf(clearance_after, 0.05) + 0.15,
		"scope radius should be accounted for in the clamp (radial %.2f, allowance %.2f)" % [
			scope_after["radial_mm"], clearance_after])


func _test_passability() -> void:
	_begin("passability by scope diameter")
	var tree = _load_tree()
	if tree == null:
		return
	_check(tree.is_passable("TRACH", 2.9), "therapeutic scope must pass the trachea")
	_check(tree.is_passable("RMB", 2.9), "therapeutic scope must pass the right main bronchus")
	_check(not tree.is_passable("RB6a", 2.9), "subsegmental airway should be too narrow for a 5.8 mm scope")
	_check(tree.is_passable("RB6a", 1.2), "2.4 mm scope should pass subsegmental airways")
	# A 4.9 mm diagnostic scope must be able to enter the 5.5 mm narrow segments.
	for label in ["RB7", "LB4", "LB5"]:
		_check(tree.is_passable(label, 2.45), "%s should accept the default diagnostic scope" % label)
	var reachable: Array[String] = tree.reachable_labels(2.45)
	_check(reachable.has("RB7") and reachable.has("LB4") and reachable.has("LB5"),
		"all narrow scored segments must be listed as reachable")
	_check(not reachable.has("RB6a"), "subsegmental RB6a must not be reachable with a 4.9 mm scope")


func _test_scope_insert_and_withdraw() -> void:
	_begin("scope insert and withdraw")
	var tree = _load_tree()
	if tree == null:
		return
	var scope = _new_scope(tree)

	scope.reset()
	_check(scope.get_tip().distance_to(tree.start_of("ENTRY")) < 0.01,
		"tip should start at the tilted incisors position")

	# Push down the trachea, keeping the lever neutral.
	for i in 120:
		scope.advance(4.0, 0.0, 0.0, 1.0 / 90.0)
	var depth: float = scope.get_insertion_depth_mm()
	_check(depth > 120.0, "expected >120 mm insertion, got %.1f" % depth)
	_check(depth < 460.0, "insertion should stay within scope length, got %.1f" % depth)
	_check(scope.get_body().size() > 4, "scope body should have several nodes")
	_check(scope.get_wall_clearance_mm() > -0.5, "tip should not penetrate the wall")

	var deep_tip: Vector3 = scope.get_tip()
	# Pull back 100 mm and expect the tip to move back up.
	for i in 25:
		scope.advance(-4.0, 0.0, 0.0, 1.0 / 90.0)
	_check(scope.get_insertion_depth_mm() < depth - 50.0,
		"withdrawal should reduce depth (%.1f -> %.1f)" % [depth, scope.get_insertion_depth_mm()])
	_check(scope.get_tip().distance_to(deep_tip) > 10.0, "tip should move when withdrawing")


func _test_scope_blocks_on_narrow_airway() -> void:
	_begin("scope blocks at a narrowing")
	var tree = _load_tree()
	if tree == null:
		return
	var scope = _new_scope(tree)
	scope.scope_radius_mm = 6.5   # deliberately fatter than most segments
	scope.reset()
	var blocked := false
	for i in 200:
		var report: Dictionary = scope.advance(4.0, 0.0, 0.0, 1.0 / 90.0)
		if bool(report.get("blocked", false)):
			blocked = true
			break
	_check(blocked, "an oversized scope must eventually be blocked")
	_check(scope.get_insertion_depth_mm() < 300.0, "oversized scope should not reach the periphery")


func _test_metrics_and_export() -> void:
	_begin("metrics and export")
	var tree = _load_tree()
	if tree == null:
		return
	var scope = _new_scope(tree)
	var log = ProcedureLogScript.new()
	log.start("test.case", tree.name, "", tree.bronchopulmonary_segments())

	var total := 0.0
	for i in 60:
		var report: Dictionary = scope.advance(3.0, 0.0, 0.0, 1.0 / 90.0)
		log.track_frame(1.0 / 90.0, report)
		total += 1.0 / 90.0
	log.record_tool_use("suction", true)
	log.record_task_completed("inspect_trachea")
	log.finish()

	var metrics: Dictionary = log.compute({"target_segments": ["TRACH"], "tasks_total": 1})
	_check(absf(float(metrics["duration_s"]) - total) < 0.05,
		"duration should be ~%.2f s, got %.2f" % [total, metrics["duration_s"]])
	_check(float(metrics["score"]) >= 0.0 and float(metrics["score"]) <= 100.0,
		"score must be 0-100, got %.1f" % metrics["score"])
	_check(float(metrics["path_economy"]) <= 1.0, "path economy cannot exceed 1")
	_check(not log.events.is_empty(), "events should be recorded")
	_check(log.segments_visited(false).size() >= 1, "at least one segment should be visited")
	_check(log.segments_visited(true).is_empty(),
		"scored-only visits should exclude the oral route and trachea")

	var path := "user://test_session.json"
	_check(log.save_json(path, {"target_segments": ["TRACH"]}) == OK, "session JSON should save")
	var text := FileAccess.get_file_as_string(path)
	_check(text.length() > 100, "session JSON should not be empty")
	var parsed: Variant = JSON.parse_string(text)
	_check(typeof(parsed) == TYPE_DICTIONARY and parsed.get("schema", "") == ProcedureLogScript.SCHEMA,
		"session JSON should round-trip with the expected schema")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_evidence_metrics() -> void:
	_begin("diagnostic completeness and structured progress")
	var tree = _load_tree()
	if tree == null:
		return
	var order: Array[String] = tree.bronchopulmonary_segments()
	_check(order.size() == 18, "there should be 18 numbered bronchopulmonary segments, got %d" % order.size())
	_check(order.has("LB1+2"), "left B1+2 must be fused as apicoposterior")
	_check(not order.has("LB7"), "left B7 must not exist (fused into B8)")
	_check(not order.has("LB2"), "left B2 must not exist as a separate segment")
	_check(order.find("RB10") == 9, "RB10 should be 10th in canonical order")

	var log = ProcedureLogScript.new()
	log.start("test.dc", tree.name, "", order)
	# RB1 -> RB2 -> RB3 (two correct progressions), skip to RB5 -> RB6
	# (one more), then jump to LB1+2 (not consecutive), then re-inspect RB2.
	for label in ["RB1", "RB2", "RB3", "RB5", "RB6", "LB1+2", "RB2"]:
		log.enter_segment(label)
	# four seconds of frame time, mostly mid-lumen
	for i in 4:
		log.track_frame(1.0, {"centrality": 0.9})
	log.track_frame(1.0, {"centrality": 0.1})
	log.finish()

	var metrics: Dictionary = log.compute({"target_segments": order})
	_check(int(metrics["diagnostic_completeness"]) == 6,
		"DC should count 6 distinct segments, got %s" % metrics["diagnostic_completeness"])
	_check(int(metrics["structured_progress"]) == 3,
		"SP should count 3 correct progressions, got %s" % metrics["structured_progress"])
	_check(int(metrics["diagnostic_completeness_max"]) == 18, "DC denominator should be 18")
	_check(int(metrics["segments_revisited"]) == 1, "one segment was revisited, got %s" % metrics["segments_revisited"])
	_check(int(metrics["revisit_events"]) == 1, "one extra entry, got %s" % metrics["revisit_events"])
	# MIT is PT/DC: 5 s over 6 inspected segments.
	_check(absf(float(metrics["mean_intersegmental_time_s"]) - (5.0 / 6.0)) < 0.02,
		"MIT should be PT/DC = 0.83 s, got %.2f" % metrics["mean_intersegmental_time_s"])
	_check(absf(float(metrics["mid_lumen_fraction"]) - 0.8) < 0.02,
		"mid-lumen fraction should be 4/5, got %.2f" % metrics["mid_lumen_fraction"])

	# Some cases accept more than one valid inspection order; scoring only the
	# canonical route produces false negatives for experts (Sun 2026).
	var alt_order: Array[String] = ["RB1", "RB2", "RB3", "RB5", "RB6", "LB1+2"]
	var alt_metrics: Dictionary = log.compute({
		"target_segments": order,
		"inspection_order": alt_order,
	})
	_check(int(alt_metrics["structured_progress"]) == 5,
		"a valid alternative order should score 5 progressions, got %s" % alt_metrics["structured_progress"])
	_check(int(alt_metrics["structured_progress_max"]) == 5,
		"a 6-label alternative order should have a max of 5 progressions, got %s" % alt_metrics["structured_progress_max"])
	var full_alt_metrics: Dictionary = log.compute({
		"target_segments": alt_order,
		"inspection_order": alt_order,
	})
	var perfect_alt_log = ProcedureLogScript.new()
	perfect_alt_log.start("perfect.alt", tree.name, "", order)
	for label in alt_order:
		perfect_alt_log.enter_segment(label)
	perfect_alt_log.finish()
	var perfect_alt: Dictionary = perfect_alt_log.compute({"inspection_order": alt_order})
	_check(float(perfect_alt["score_weights"].get("sp", 0.0)) > 0.0,
		"the sp component should be weighted by default")
	var sp_component: float = float(perfect_alt["structured_progress"]) / float(perfect_alt["structured_progress_max"])
	_check(sp_component >= 1.0, "a complete accepted order should earn full SP credit")
	_check(int(full_alt_metrics["structured_progress_max"]) == 5,
		"the alt-order max should not fall back to 17")


func _test_lever_mapper() -> void:
	_begin("physical lever mapping")
	var mapper = LeverMapperScript.new()
	_check(is_zero_approx(mapper.map_axis(0.0)), "centred lever must read exactly 0")
	_check(is_zero_approx(mapper.map_axis(0.02)), "inside the deadzone must read 0")
	_check(absf(mapper.map_axis(1.0) - 1.0) < 0.001, "full travel must read 1")
	_check(absf(mapper.map_axis(-1.0) + 1.0) < 0.001, "full travel the other way must read -1")
	_check(absf(mapper.map_axis(2.5) - 1.0) < 0.001, "out-of-range input must clamp")
	var mid: float = mapper.map_axis(0.5)
	_check(mid > 0.4 and mid < 0.5, "half travel should stay close to 0.48, got %.3f" % mid)
	mapper.invert = true
	_check(mapper.map_axis(0.5) < 0.0, "invert must flip the sign")
	mapper.invert = false
	mapper.expo = 2.0
	_check(mapper.map_axis(0.5) < mid, "expo > 1 must soften mid travel")
	# calibrated encoder path: 2048 centre, 900 half span (fresh mapper, no expo)
	var flat = LeverMapperScript.new()
	var mapped: float = flat.map_angle(2048 + 450, 2048, 900)
	_check(mapped > 0.4 and mapped < 0.6, "half-deflected encoder should read ~0.48, got %.3f" % mapped)
	_check(is_zero_approx(flat.map_angle(2048, 2048, 900)), "encoder at centre must read 0")
	_check(is_zero_approx(flat.map_angle(2048 + 450, 2048, 0)), "uncalibrated encoder must read 0")


func _test_tracking_sanity() -> void:
	_begin("3-DoF headset detection")
	_check(TrackingSanityScript.classify(5.0, 40.0) == "3dof_suspected",
		"rotation without translation must be flagged as 3-DoF")
	_check(TrackingSanityScript.classify(300.0, 3.0) == "insufficient_motion",
		"a still head cannot be judged")
	_check(TrackingSanityScript.classify(180.0, 35.0) == "6dof_ok",
		"a normal session must pass")
	_check(TrackingSanityScript.classify(0.0, 0.0) == "insufficient_motion",
		"no motion at all must not raise a false alarm")
	_check(TrackingSanityScript.advice("3dof_suspected").contains("Monado"),
		"the 3-DoF advice should name the Monado build flags")


func _test_wand_insertion_and_torque() -> void:
	_begin("wand-only insertion ratchet and torque")
	var ratchet = InsertionRatchetScript.new()
	var axis := Vector3(0, 0, -1)          # wand forward
	var p := Vector3.ZERO

	ratchet.reset(p)
	_check(is_zero_approx(ratchet.step(p, axis, false)),
		"pushing without the clutch must not insert")
	p += axis * 0.02                       # 2 cm forward
	_check(is_zero_approx(ratchet.step(p, axis, false)),
		"repositioning with the clutch released must not insert")

	# engage and push 2 cm over ten frames => 50 mm at scale 2.5
	_check(is_zero_approx(ratchet.step(p, axis, true)),
		"engaging the clutch must not jump")
	var pushed := 0.0
	for i in 10:
		p += axis * 0.002
		pushed += ratchet.step(p, axis, true)
	_check(absf(pushed - 50.0) < 0.5, "2 cm push at 2.5x should insert 50 mm, got %.2f" % pushed)

	# a big flick is clamped per frame
	p += axis * 0.5
	var flick: float = ratchet.step(p, axis, true)
	_check(absf(flick - ratchet.max_step_mm) < 0.01, "a flick must be clamped to max_step_mm")
	_check(ratchet.step(p, axis, false) == 0.0, "releasing must immediately stop insertion")

	# pulling back inserts negative (withdrawal)
	ratchet.reset(Vector3.ZERO)
	var pulled: float = ratchet.step(axis * -0.01, axis, true)
	_check(pulled < 0.0, "pulling the controller back should withdraw")

	# torque: 30 degrees of wrist roll reads as 30 degrees
	var ref := Basis.IDENTITY
	var rolled := Basis(Vector3(0, 0, 1), deg_to_rad(30.0))
	var torque: float = TorqueTrackerScript.roll_degrees(rolled, ref, axis)
	_check(absf(absf(torque) - 30.0) < 0.5, "30 deg of roll should read 30 deg, got %.2f" % torque)
	_check(is_zero_approx(TorqueTrackerScript.roll_degrees(ref, ref, axis)),
		"no rotation must read 0")
	_check(is_zero_approx(TorqueTrackerScript.roll_degrees(ref, ref, Vector3.ZERO)),
		"a degenerate axis must not crash or invent torque")
	# opposite roll has opposite sign
	var back: float = TorqueTrackerScript.roll_degrees(
		Basis(Vector3(0, 0, 1), deg_to_rad(-30.0)), ref, axis)
	_check(torque * back < 0.0, "opposite rolls must have opposite signs")


func _test_scripted_run() -> void:
	_begin("scripted run reaches the right lower lobe")
	var tree = _load_tree()
	if tree == null:
		return
	var scope = _new_scope(tree)
	var log = ProcedureLogScript.new()
	log.start("test.scripted", tree.name, "", tree.bronchopulmonary_segments())

	# A simple autopilot: steer the tip toward the lumen direction of the
	# segment we want, and push. This exercises the whole stack end to end.
	var target := "RB6"
	var reached := false
	var stuck := 0
	# Advance at a realistic hand speed: ~1.2 mm per 90 Hz frame is 108 mm/s,
	# still brisk, but slow enough for the tip to articulate into a branch.
	for i in 1800:
		var command := _autopilot_command(tree, scope, target)
		var report: Dictionary = scope.advance(command["insert"], command["lever"], command["roll"], 1.0 / 90.0)
		log.track_frame(1.0 / 90.0, report)
		if tree.is_descendant_of(scope.get_current_label(), target):
			reached = true
			log.record_task_completed("reach_rb6")
			break
		var current: String = scope.get_current_label()
		if not current.is_empty() and current != target \
				and not tree.is_descendant_of(target, current):
			# Wandered into a branch that cannot lead to the target: back out
			# rather than pressing on. (RUL is the easy way to do this.)
			var back_out: Dictionary = scope.advance(-20.0, 0.0, 0.0, 1.0 / 90.0)
			log.track_frame(0.0, back_out)
			continue
		if bool(report.get("blocked", false)):
			stuck += 1
			if stuck >= 3:
				# overshot the ostium: back up and line up again
				var back: Dictionary = scope.advance(-15.0, 0.0, 0.0, 1.0 / 90.0)
				log.track_frame(0.0, back)
				stuck = 0
		else:
			stuck = 0
	log.finish()

	_check(reached, "autopilot should reach RB6; ended at %s (depth %.0f mm)" % [
		scope.get_current_label(), scope.get_insertion_depth_mm()])
	_check(log.max_depth_mm() > 280.0, "RB6 should be deeper than 280 mm, got %.0f" % log.max_depth_mm())


# --------------------------------------------------------------------------
# Autopilot used by the scripted test
# --------------------------------------------------------------------------

## Pure-pursuit steering for the scripted test: follow the centreline route
## toward the target with a fixed lookahead, rolling the bending plane onto it.
func _autopilot_command(tree, scope, target: String) -> Dictionary:
	var poly := PackedVector3Array()
	for label in tree.route_to(target):
		poly.append(tree.start_of(label))
	poly.append(tree.end_of(target))

	# A shorter lookahead keeps the tip centred in the parent until it reaches
	# the carina instead of steering into the parent wall far in advance.
	var look := _lookahead_point(poly, scope.get_tip(), 20.0)
	var forward: Vector3 = scope.get_tip_direction()
	var to_look: Vector3 = (look - scope.get_tip()).normalized()
	if to_look.dot(forward) > 0.9995:
		return {"insert": 1.2, "lever": 0.0, "roll": 0.0}

	var desired_axis: Vector3 = forward.cross(to_look).normalized()
	var sign := 1.0
	if desired_axis.dot(scope.bend_axis) < 0.0:
		sign = -1.0
	var target_axis: Vector3 = desired_axis * sign
	var roll_err: float = rad_to_deg(scope.bend_axis.signed_angle_to(target_axis, forward))
	var lever: float = sign * clampf(forward.angle_to(to_look) / deg_to_rad(scope.max_deflection_deg), -1.0, 1.0)
	# Keep pushing at a steady hand speed; the steering loop plus wrong-branch
	# recovery is enough on this anatomy. (Gating insertion on alignment made
	# the tip dwell at the carina and drift into the upper lobe instead.)
	var insert := 1.2
	return {
		"insert": insert,
		"lever": lever,
		"roll": clampf(roll_err, -25.0, 25.0),
	}


## Point `lookahead_mm` further along the polyline, measured by arc length
## from the tip's projection (not from the nearest vertex, which makes the
## controller cut corners through the airway wall).
func _lookahead_point(poly: PackedVector3Array, tip: Vector3, lookahead_mm: float) -> Vector3:
	if poly.size() < 2:
		return tip

	var best_s := 0.0
	var best_dist := INF
	var arc := 0.0
	var total := 0.0
	for i in range(1, poly.size()):
		var a := poly[i - 1]
		var b := poly[i]
		var seg := a.distance_to(b)
		if seg < 0.0001:
			continue
		var t := clampf((tip - a).dot(b - a) / (seg * seg), 0.0, 1.0)
		var proj := a.lerp(b, t)
		var dist := tip.distance_to(proj)
		if dist < best_dist:
			best_dist = dist
			best_s = arc + seg * t
		arc += seg
		total = arc

	var s := minf(best_s + lookahead_mm, total)
	arc = 0.0
	for i in range(1, poly.size()):
		var a := poly[i - 1]
		var b := poly[i]
		var seg := a.distance_to(b)
		if seg < 0.0001:
			continue
		if arc + seg >= s:
			return a.lerp(b, (s - arc) / seg)
		arc += seg
	return poly[poly.size() - 1]


# --------------------------------------------------------------------------
# Review regression tests
# --------------------------------------------------------------------------

func _test_radius_profile_and_mesh() -> void:
	_begin("unified radius profile and mesh")
	var tree = _load_tree()
	if tree == null:
		return
	_check(absf(tree.radius_of("RB6") - 3.25) < 0.001,
		"RB6 mouth radius should be the data value 3.25, got %.2f" % tree.radius_of("RB6"))
	var max_child := 0.0
	for child in tree.child_labels.get("RB6", []):
		max_child = maxf(max_child, tree.radius_of(str(child)))
	_check(absf(tree.radius_end_of("RB6") - max_child) < 0.001,
		"RB6 distal radius should derive from its widest child (%.2f), got %.2f" % [
			max_child, tree.radius_end_of("RB6")])
	for label in ["TRACH", "RMB", "RB6", "LB1+2", "LING"]:
		var mid: Vector3 = tree.start_of(label).lerp(tree.end_of(label), 0.5)
		var hit: Dictionary = tree.nearest_on_centerline(mid)
		_check(str(hit["label"]) == label,
			"nearest_centerline at the midpoint of %s should report that segment, got %s" % [
				label, hit["label"]])
		var expected: float = tree.radius_at(label, float(hit["t"]))
		_check(absf(float(hit["radius_mm"]) - expected) < 0.01,
			"collision radius at %s midpoint should match radius_at (%.2f vs %.2f)" % [
				label, hit["radius_mm"], expected])
	var mesh: ArrayMesh = AirwayMeshBuilderScript.build(
		tree, AirwayMeshBuilderScript.default_material())
	_check(mesh != null and mesh.get_surface_count() == 1, "mesh builder should produce one surface")
	if mesh != null:
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		_check(verts.size() > 5000, "mesh should contain a full airway, got %d vertices" % verts.size())
	_check(absf(tree.radius_end_of("RB6a") - tree.radius_of("RB6a") * 0.92) < 0.001,
		"a leaf segment should taper by 8%")


func _test_endoscopic_visual_setup() -> void:
	_begin("endoscopic lumen lighting, inward-facing wall winding and opposite steering")
	var tree = _load_tree()
	if tree == null:
		return

	# The wall must be front-facing from inside the lumen, otherwise Godot flips
	# the supplied inward normals and the scope light cannot illuminate it.
	var mesh: ArrayMesh = AirwayMeshBuilderScript.build(tree)
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var index_data: PackedInt32Array
	if arrays[Mesh.ARRAY_INDEX] != null:
		index_data = arrays[Mesh.ARRAY_INDEX]
	else:
		index_data = PackedInt32Array()
		index_data.resize(verts.size())
		for i in verts.size():
			index_data[i] = i
	var triangle_count := index_data.size() / 3
	_check(verts.size() > 0 and verts.size() % 3 == 0,
		"the union mesh should have triangle-aligned vertices")
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
	_check(uvs.size() == verts.size() and uv2s.size() == verts.size()
			and tangents.size() == verts.size() * 4,
		"ring/vessel metadata arrays should match the vertex count")
	var trachea_ring_found := false
	for i in uvs.size():
		if uvs[i].y > 0.99:
			trachea_ring_found = true
			break
	_check(trachea_ring_found,
		"trachea vertices should carry full cartilage-ring weight (UV.y = 1)")
	var winding_checked := false
	for t in triangle_count:
		var i0 := index_data[t * 3]
		var i1 := index_data[t * 3 + 1]
		var i2 := index_data[t * 3 + 2]
		var v0 := verts[i0]
		var v1 := verts[i1]
		var v2 := verts[i2]
		var centroid := (v0 + v1 + v2) / 3.0
		if centroid.y < -160.0 and centroid.y > -240.0 and centroid.z > 0.0 \
				and absf(centroid.x) < 5.0:
			var face_normal := (v1 - v0).cross(v2 - v0).normalized()
			var supplied := (normals[i0] + normals[i1] + normals[i2]).normalized()
			var radial := Vector3(centroid.x, 0.0, centroid.z).normalized()
			_check(supplied.dot(radial) < -0.5,
				"the wall normal should point into the lumen")
			_check(face_normal.dot(supplied) < -0.5,
				"triangle winding must put the interior camera on the front face")
			winding_checked = true
			break
	_check(winding_checked, "a trachea wall triangle should be found for the winding check")

	# The mesh must be the boundary of the capsule union: no triangle may sit
	# wholly inside another segment's lumen (which would render as an internal
	# flap/ring), and each junction must still have a wall around it (no hole).
	for junction_parent in ["TRACH", "RMB", "RLL", "LB_TRUNK"]:
		var center: Vector3 = tree.end_of(junction_parent)
		var near_triangles := 0
		var internal_triangles := 0
		for t in triangle_count:
			var i0 := index_data[t * 3]
			var i1 := index_data[t * 3 + 1]
			var i2 := index_data[t * 3 + 2]
			var v0 := verts[i0]
			var v1 := verts[i1]
			var v2 := verts[i2]
			var centroid := (v0 + v1 + v2) / 3.0
			if centroid.distance_to(center) > 14.0:
				continue
			near_triangles += 1
			if _inside_any_segment_lumen(tree, v0, 0.5) \
					and _inside_any_segment_lumen(tree, v1, 0.5) \
					and _inside_any_segment_lumen(tree, v2, 0.5):
				internal_triangles += 1
		_check(near_triangles > 0,
			"%s junction should have wall triangles to inspect" % junction_parent)
		_check(internal_triangles == 0,
			"%s junction should have no wall triangle wholly inside another lumen, got %d" % [
				junction_parent, internal_triangles])

	# Rings should be strongest in the trachea, weaker in main bronchi and absent
	# from distal airways; that gradient is what makes the trachea identifiable.
	_check(AirwayMeshBuilderScript._ring_params("TRACH", "conducting") == Vector2(1.0, 5.5),
		"the trachea should carry full-strength cartilage rings every 5.5 mm")
	_check(AirwayMeshBuilderScript._ring_params("RMB", "lobar").x > 0.5,
		"main bronchi should carry visible but weaker cartilage rings")
	_check(AirwayMeshBuilderScript._ring_params("RB6", "segmental").x < 0.2,
		"segmental bronchi should have only faint ring relief")

	var main_node = MainScript.new()
	main_node.tree = tree
	main_node._build_scene()
	_check(main_node._airway_mesh.material_override is ShaderMaterial,
		"the airway should use the shared procedural mucosa shader")

	# The oral/laryngeal passage: teeth, tongue, palate, uvula, epiglottis and
	# false/true vocal folds must exist, with the glottic opening wider than the
	# 4.9 mm scope so a centred insertion can actually pass through.
	_check(main_node._oral_anatomy != null,
		"the airway scene should include the oral/laryngeal passage anatomy")
	if main_node._oral_anatomy != null:
		for node_name in ["Tongue", "Palate", "Uvula", "Epiglottis",
				"VestibularFoldRight", "VestibularFoldLeft",
				"VocalFoldRight", "VocalFoldLeft", "UpperTooth0", "LowerTooth0",
				"Lips", "OralLining"]:
			_check(main_node._oral_anatomy.get_node_or_null(node_name) != null,
				"oral anatomy should include %s" % node_name)
		# The oral anatomy must be sculpted parametric geometry, not primitive
		# ellipsoids: check vertex density and that the front-face winding is
		# paired with lumen-facing normals (the cull-disabled lit front faces).
		var tongue_node: MeshInstance3D = main_node._oral_anatomy.get_node_or_null("Tongue")
		if tongue_node != null:
			var tongue_arrays := tongue_node.mesh.surface_get_arrays(0)
			var tongue_verts: PackedVector3Array = tongue_arrays[Mesh.ARRAY_VERTEX]
			var tongue_norms: PackedVector3Array = tongue_arrays[Mesh.ARRAY_NORMAL]
			var tongue_idx: PackedInt32Array = tongue_arrays[Mesh.ARRAY_INDEX]
			_check(tongue_verts.size() >= 800,
				"tongue should be a dense lofted surface, got %d vertices" % tongue_verts.size())
			if tongue_idx.size() >= 3:
				var face_n := (tongue_verts[tongue_idx[1]] - tongue_verts[tongue_idx[0]]).cross(
					tongue_verts[tongue_idx[2]] - tongue_verts[tongue_idx[0]])
				var vert_n := (tongue_norms[tongue_idx[0]] + tongue_norms[tongue_idx[1]]
					+ tongue_norms[tongue_idx[2]]).normalized()
				_check(face_n.dot(vert_n) < 0.0,
					"sculpted tongue front winding should light from lumen normals")
		var palate_node: MeshInstance3D = main_node._oral_anatomy.get_node_or_null("Palate")
		if palate_node != null:
			var palate_arrays := palate_node.mesh.surface_get_arrays(0)
			var palate_verts: PackedVector3Array = palate_arrays[Mesh.ARRAY_VERTEX]
			_check(palate_verts.size() >= 700,
				"palate should be a dense vaulted surface, got %d vertices" % palate_verts.size())
		var epiglottis_node: MeshInstance3D = main_node._oral_anatomy.get_node_or_null("Epiglottis")
		if epiglottis_node != null:
			var epi_arrays := epiglottis_node.mesh.surface_get_arrays(0)
			var epi_verts: PackedVector3Array = epi_arrays[Mesh.ARRAY_VERTEX]
			_check(epi_verts.size() >= 500,
				"epiglottis should be a curved leaf surface, got %d vertices" % epi_verts.size())
		var tooth_node: MeshInstance3D = main_node._oral_anatomy.get_node_or_null("UpperTooth4")
		if tooth_node != null:
			var tooth_arrays := tooth_node.mesh.surface_get_arrays(0)
			var tooth_verts: PackedVector3Array = tooth_arrays[Mesh.ARRAY_VERTEX]
			_check(tooth_verts.size() >= 100,
				"teeth should be shaped crown meshes, got %d vertices" % tooth_verts.size())
		_check(OralAnatomyScript.GLOTTIC_OPENING_MM > 4.9 + 0.2,
			"glottic opening %.2f mm should pass the 4.9 mm scope" % OralAnatomyScript.GLOTTIC_OPENING_MM)

		# A real head with a face/hair/lips and a neck attached to the tilted
		# oral route; depth 130 still maps exactly onto the vocal-cord point.
		_check(tree.start_of("ENTRY").z > 50.0 and tree.start_of("ENTRY").y < -20.0,
			"the mouth should sit in front of and below the eyes on the head")
		_check(tree.end_of("ENTRY").distance_to(Vector3(0.0, -130.0, 0.0)) < 0.01,
			"the tilted oral route must still end at the vocal-cord point")
		var frame := OralAnatomyScript.entry_transform(tree)
		_check(frame.origin.distance_to(tree.start_of("ENTRY")) < 0.01,
			"oral frame origin should be the incisors/mouth")
		_check((frame * Vector3(0.0, -130.0, 0.0)).distance_to(tree.end_of("ENTRY")) < 0.01,
			"oral frame depth 130 should land on the vocal-cord point")
		_check(main_node._head_anatomy != null,
			"the scene should include an external head/neck attached to the airway")
		if main_node._head_anatomy != null:
			for head_name in ["HeadSkin", "Hair", "EyeRight", "EyebrowRight0"]:
				_check(main_node._head_anatomy.get_node_or_null(head_name) != null,
					"head anatomy should include %s" % head_name)
	_check(main_node._entry_stage(20.0) == "oral cavity",
		"early ENTRY should read as the oral cavity")
	_check(main_node._entry_stage(70.0) == "oropharynx",
		"mid ENTRY should read as the oropharynx")
	_check(main_node._entry_stage(110.0).begins_with("larynx"),
		"late ENTRY should read as the larynx")
	_check(main_node._entry_stage(128.0).contains("vocal"),
		"the final ENTRY stage should name the vocal cords")
	_check(main_node._scope_camera.get_node_or_null("ScopeLight") is SpotLight3D,
		"the scope camera should carry a tip spot light")
	if main_node._scope_camera.get_node_or_null("ScopeLight") != null:
		var torch: SpotLight3D = main_node._scope_camera.get_node("ScopeLight")
		_check(torch.spot_range > 0.05 and torch.spot_range < 1.0,
			"the scope light should be a short-range local light")
		_check(torch.position.length() < 0.0001,
			"the scope light must sit at the lens so close walls do not overexpose")
		_check(torch.light_energy <= 0.2,
			"the scope light should be subtle, got %.2f" % torch.light_energy)

	# The lungs receive no external/key/ambient lighting: only the tip spot.
	var external_light := false
	var env_found := false
	var env_ambient := 1.0
	for child in main_node.get_children():
		if child is DirectionalLight3D:
			external_light = true
		if child is WorldEnvironment:
			env_found = true
			env_ambient = child.environment.ambient_light_energy
	_check(not external_light,
		"no directional/key light should illuminate the lungs from outside")
	_check(env_found and env_ambient <= 0.001,
		"ambient fill should be off so the lumen falls off into darkness")
	_check(main_node._preview_light is OmniLight3D,
		"the external teaching preview should carry its own light")
	if main_node._preview_light != null:
		_check(main_node._preview_light.visible,
			"the preview light should be available for the external view")
		main_node._scope_view = true
		main_node._update_scope_visuals()
		_check(not main_node._preview_light.visible,
			"the preview light must be hidden in the endoscopic view")
	_check(main_node._scope_light_energy(0.1) > 0.005,
		"the tip light must stay on near the wall because it is the only light")
	_check(main_node._scope_light_energy(0.1) <= 0.02,
		"the tip light must dim at 0.1 mm clearance to avoid white blowout")
	_check(main_node._scope_light_energy(2.8) > 0.03,
		"the tip light should ramp up as the lens pulls away from the wall")
	_check(main_node._scope_light_energy(2.8) <= 0.06,
		"the 2.8 mm tip light should stay below the blowout range")
	_check(main_node._scope_light_energy(6.0) >= 0.10,
		"the tip light should be at full strength in the centre of a wide lumen")
	var mucosa_shader: Shader = load("res://src/anatomy/airway_tissue.gdshader")
	_check(mucosa_shader != null and not mucosa_shader.code.contains("EMISSION"),
		"the mucosa shader must not fake self-illumination while the scope is the only light")
	main_node.scope = EndoscopeScript.new()
	main_node.scope.bend_axis = Vector3.RIGHT
	var scope_up: Vector3 = main_node._scope_up(Vector3.DOWN)
	_check(scope_up.dot(-Vector3.RIGHT) > 0.99,
		"the endoscopic camera up should follow the shaft bend axis")
	_check(absf(scope_up.dot(Vector3.DOWN)) < 0.001,
		"the endoscopic camera up must stay perpendicular to the heading")
	main_node.free()

	# A and D are opposite signs of the same lever request. Measure the deflection
	# relative to a straight (no-lever) run: the tilted entry turns the bending
	# plane, so the old absolute Z-sign test no longer describes "opposite".
	var neg = EndoscopeScript.new()
	neg.tree = tree
	neg.reset()
	for i in 170:
		neg.advance(1.0, 0.0, 0.0, 1.0 / 90.0)
	for i in 15:
		neg.advance(0.5, -1.0, 0.0, 1.0 / 90.0)
	var pos = EndoscopeScript.new()
	pos.tree = tree
	pos.reset()
	for i in 170:
		pos.advance(1.0, 0.0, 0.0, 1.0 / 90.0)
	# Equal-insertion baseline (same 15 advance calls, neutral lever).
	var straight = EndoscopeScript.new()
	straight.tree = tree
	straight.reset()
	for i in 170:
		straight.advance(1.0, 0.0, 0.0, 1.0 / 90.0)
	for i in 15:
		straight.advance(0.5, 0.0, 0.0, 1.0 / 90.0)
	var base_tip: Vector3 = straight.get_tip()
	var base_dir: Vector3 = straight.get_tip_direction()
	for i in 15:
		pos.advance(0.5, 1.0, 0.0, 1.0 / 90.0)
	var neg_disp := neg.get_tip() - base_tip
	var pos_disp := pos.get_tip() - base_tip
	_check(neg_disp.length() > 0.2 and pos_disp.length() > 0.2,
		"both lever signs should actually deflect the tip")
	_check(neg_disp.dot(pos_disp) < 0.0,
		"opposite lever signs must move the tip to opposite sides")
	var neg_turn := neg.get_tip_direction() - base_dir
	var pos_turn := pos.get_tip_direction() - base_dir
	_check(neg_turn.dot(pos_turn) < 0.0,
		"opposite lever signs must point the tip in opposite directions")
	var input_main = MainScript.new()
	input_main._register_desktop_actions()
	var left_events := InputMap.action_get_events("sim_deflect_left")
	var right_events := InputMap.action_get_events("sim_deflect_right")
	_check(not left_events.is_empty() and not right_events.is_empty(),
		"A and D deflection actions should be registered")
	if not left_events.is_empty() and not right_events.is_empty():
		var left_key: int = (left_events[0] as InputEventKey).physical_keycode
		var right_key: int = (right_events[0] as InputEventKey).physical_keycode
		_check(left_key == KEY_A and right_key == KEY_D,
			"A should trigger the left action and D the right action")
	input_main.free()


func _test_all_scored_segments_reachable() -> void:
	_begin("all scored segments reachable with the default scope")
	var tree = _load_tree()
	if tree == null:
		return
	var labels: Array[String] = tree.bronchopulmonary_segments()
	_check(labels.size() == 18, "canonical order should have 18 segments, got %d" % labels.size())
	for label in labels:
		var scope = _new_scope(tree)
		scope.path = PackedVector3Array([tree.start_of(label)])
		scope.tip_dir = tree.direction_of(label).normalized()
		scope.bend_axis = scope._orthogonalise(Vector3.RIGHT, scope.tip_dir)
		var report: Dictionary = scope.advance(5.0, 0.0, 0.0, 1.0 / 90.0)
		var current: String = scope.get_current_label()
		_check(tree.is_descendant_of(current, label),
			"the default 4.9 mm scope should enter %s (inserted %.2f mm, ended in %s)" % [
				label, float(report["inserted_mm"]), current])


func _test_guidance_label() -> void:
	_begin("guidance label uses the segment depth bracket")
	var tree = _load_tree()
	if tree == null:
		return
	_check(tree.guidance_label(50.0, "RB6") == "ENTRY",
		"depth 50 should guide to ENTRY, got %s" % tree.guidance_label(50.0, "RB6"))
	_check(tree.guidance_label(220.0, "RB6") == "TRACH",
		"depth 220 should guide to TRACH, got %s" % tree.guidance_label(220.0, "RB6"))
	_check(tree.guidance_label(244.0, "RB6") == "TRACH",
		"depth 244 should guide to TRACH, got %s" % tree.guidance_label(244.0, "RB6"))
	_check(tree.guidance_label(250.0, "RB6") == "RMB",
		"depth 250 should guide to RMB, got %s" % tree.guidance_label(250.0, "RB6"))
	_check(tree.guidance_label(260.0, "RB6") == "RMB",
		"depth 260 should guide to RMB, got %s" % tree.guidance_label(260.0, "RB6"))
	_check(tree.guidance_label(1000.0, "RB6") == "RB6",
		"depth past the target should guide to the target, got %s" % tree.guidance_label(1000.0, "RB6"))
	_check(tree.guidance_label(100.0, "NOPE") == tree.entry_label(),
		"an unknown target should fall back to the entry")


func _unit_tree() -> Dictionary:
	return {
		"schema": "bronchsim.airway_tree/1",
		"name": "unit_tree",
		"display_name": "Unit tree",
		"units": "mm",
		"tree": [
			{"label": "R", "parent": null, "start_mm": [0, 0, 0],
				"position_mm": [0, -10, 0], "radius_mm": 5.0, "depth_mm": 10.0},
			{"label": "C", "parent": "R", "start_mm": [0, -10, 0],
				"position_mm": [0, -20, 0], "radius_mm": 4.0, "depth_mm": 20.0},
		],
	}


func _test_schema_contract_and_validation() -> void:
	_begin("schema contract and anatomy validation")
	var tree = _load_tree()
	if tree == null:
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(TREE_PATH))
	if typeof(data) != TYPE_DICTIONARY:
		_check(false, "could not reparse anatomy JSON")
		return
	for node in data["tree"]:
		node.erase("length_mm")
		node.erase("direction")
	var minimal = AirwayTreeScript.new()
	_check(minimal.load_from_dict(data) == OK,
		"a schema-minimal tree without length_mm/direction should load")
	_check(minimal.name == "generic_adult" and minimal.display_name == "Generic adult airway",
		"load_from_dict should populate name/display_name, got '%s'/'%s'" % [
			minimal.name, minimal.display_name])
	var mid: Vector3 = minimal.start_of("RMB").lerp(minimal.end_of("RMB"), 0.5)
	var mid_depth := float(minimal.nearest_on_centerline(mid)["depth_mm"])
	_check(absf(mid_depth - 256.0) < 1.0,
		"RMB midpoint depth should be 256 mm without length_mm metadata, got %.1f" % mid_depth)
	var minimal_scope = EndoscopeScript.new()
	minimal_scope.tree = minimal
	minimal_scope.reset()
	_check(minimal_scope.tip_dir.distance_to(minimal.direction_of("ENTRY")) < 0.01,
		"entry heading should derive from the tilted geometry when direction is absent")
	_check(minimal_scope.tip_dir.z < -0.5,
		"the tilted oral entry should head posteriorly/down toward the vocal cords")

	var bad_units := _unit_tree()
	bad_units["units"] = "cm"
	var bad_units_tree = AirwayTreeScript.new()
	_check(bad_units_tree.load_from_dict(bad_units) != OK, "non-mm units should be rejected")

	var dup := _unit_tree()
	dup["tree"].append(dup["tree"][1])
	var dup_tree = AirwayTreeScript.new()
	_check(dup_tree.load_from_dict(dup) != OK, "duplicate labels should be rejected")

	var two_roots := _unit_tree()
	two_roots["tree"].append({"label": "S", "parent": null, "start_mm": [5, 0, 0],
		"position_mm": [5, -10, 0], "radius_mm": 3.0, "depth_mm": 10.0})
	var two_root_tree = AirwayTreeScript.new()
	_check(two_root_tree.load_from_dict(two_roots) != OK, "multiple roots should be rejected")

	var missing_geometry := _unit_tree()
	missing_geometry["tree"][1].erase("start_mm")
	var missing_tree = AirwayTreeScript.new()
	_check(missing_tree.load_from_dict(missing_geometry) != OK,
		"missing required start_mm should be rejected")

	# One valid root plus a parent cycle must not hang descendants_of().
	var cyclic := _unit_tree()
	cyclic["tree"].append({"label": "A", "parent": "B", "start_mm": [0, -20, 0],
		"position_mm": [0, -30, 0], "radius_mm": 3.0, "depth_mm": 30.0})
	cyclic["tree"].append({"label": "B", "parent": "A", "start_mm": [0, -30, 0],
		"position_mm": [0, -40, 0], "radius_mm": 3.0, "depth_mm": 30.0})
	var cycle_tree = AirwayTreeScript.new()
	_check(cycle_tree.load_from_dict(cyclic) != OK, "a parent cycle should be rejected")


func _test_visit_and_coverage_semantics() -> void:
	_begin("visit accounting and coverage")
	var tree = _load_tree()
	if tree == null:
		return
	var log = ProcedureLogScript.new()
	log.start("visit", tree.name, "", tree.bronchopulmonary_segments())
	log.enter_segment("RB1")
	log.enter_segment("RB2")
	log.enter_segment("RB2")   # duplicate hook call must be ignored
	log.enter_segment("ENTRY")
	var metrics: Dictionary = log.compute({"target_segments": ["RB1", "RB2"], "tasks_total": 0})
	_check(int(metrics["diagnostic_completeness"]) == 2,
		"DC should count 2 scripted segments, got %s" % metrics["diagnostic_completeness"])
	_check(absf(float(metrics["coverage"]) - 1.0) < 0.001,
		"scripted entered targets should count as coverage, got %s" % metrics["coverage"])
	_check(not metrics["segments_visited"].has("ENTRY"),
		"scored-only segments_visited must exclude ENTRY, got %s" % [metrics["segments_visited"]])
	_check(metrics["segments_visited_all"].has("ENTRY"),
		"segments_visited_all should include ENTRY, got %s" % [metrics["segments_visited_all"]])
	_check(int(metrics["segments_revisited"]) == 0 and int(metrics["revisit_events"]) == 0,
		"duplicate enter_segment must not inflate revisits")
	_check(absf(log.scope_radius_mm - 2.45) < 0.001,
		"default session scope radius should match the diagnostic scope")


func _test_rubric_scoring() -> void:
	_begin("rubric weights, errors and tool results")
	var tree = _load_tree()
	if tree == null:
		return
	var log = ProcedureLogScript.new()
	log.start("rubric", tree.name, "", tree.bronchopulmonary_segments())
	log.record_task_completed("t1", 0.8)
	log.enter_segment("RB1")
	log.finish()
	var normal: Dictionary = log.compute({"tasks_total": 1, "target_segments": ["RB1"]})
	_check(float(normal["score"]) >= 0.0 and float(normal["score"]) <= 100.0,
		"default score must be 0-100, got %.1f" % normal["score"])
	_check(absf(float(normal["score_weights"].get("tasks", 0.0)) - 0.30) < 0.001,
		"default task weight should be 0.30, got %s" % normal["score_weights"].get("tasks", 0.0))

	var inflated: Dictionary = log.compute({
		"tasks_total": 1,
		"weights": {"tasks": 1.0, "sp": 1.0, "coverage": 1.0, "safety": 1.0, "efficiency": 1.0},
	})
	_check(float(inflated["score"]) <= 100.0,
		"weights must be normalized so score cannot exceed 100, got %.1f" % inflated["score"])
	var weight_sum := 0.0
	for value in inflated["score_weights"].values():
		weight_sum += float(value)
	_check(absf(weight_sum - 1.0) < 0.001,
		"score weights should sum to 1, got %.3f" % weight_sum)

	var eff_log = ProcedureLogScript.new()
	eff_log.start("eff", tree.name, "", tree.bronchopulmonary_segments())
	eff_log.track_frame(1.0, {"inserted_mm": 100.0, "depth_mm": 100.0, "centrality": 1.0})
	eff_log.finish()
	var eff: Dictionary = eff_log.compute({"weights": {"efficiency": 1.0}})
	_check(absf(float(eff["score"]) - 100.0) < 0.1,
		"an efficiency-only rubric should score path economy, got %.1f" % eff["score"])

	var free = ProcedureLogScript.new()
	free.start("free", tree.name, "", tree.bronchopulmonary_segments())
	free.finish()
	var free_metrics: Dictionary = free.compute({})
	_check(int(free_metrics["tasks_total"]) == 0,
		"a session with no tasks should report tasks_total 0, got %s" % free_metrics["tasks_total"])
	_check(not free_metrics["score_weights"].has("tasks"),
		"a no-task session should omit the tasks weight")

	var minor = ProcedureLogScript.new()
	minor.start("minor", tree.name, "", tree.bronchopulmonary_segments())
	minor.record_error("e1", "minor")
	minor.finish()
	var critical = ProcedureLogScript.new()
	critical.start("critical", tree.name, "", tree.bronchopulmonary_segments())
	critical.record_error("e1", "critical")
	critical.finish()
	_check(float(critical.compute({})["score"]) < float(minor.compute({})["score"]),
		"a critical error should penalize more than a minor one")

	var tools = ProcedureLogScript.new()
	tools.start("tools", tree.name, "", tree.bronchopulmonary_segments())
	tools.record_tool_use("suction", true)
	tools.record_tool_use("suction", false)
	tools.finish()
	var tool_metrics: Dictionary = tools.compute({})
	_check(int(tool_metrics["tools_used"].get("suction", 0)) == 1
		and int(tool_metrics["tool_failures"].get("suction", 0)) == 1,
		"tool successes and failures should be counted separately")


func _test_frame_rate_independent_contacts() -> void:
	_begin("contact episodes are frame-rate independent")
	var tree = _load_tree()
	if tree == null:
		return
	var contacts := {}
	var travels := {}
	for hz in [90, 30]:
		var scope = _new_scope(tree)
		var log = ProcedureLogScript.new()
		log.start("rate%d" % hz, tree.name, "", tree.bronchopulmonary_segments())
		var frames: int = hz * 2
		for i in frames:
			var report: Dictionary = scope.advance(60.0 / float(hz), 1.0, 0.0, 1.0 / float(hz))
			log.track_frame(1.0 / float(hz), report)
		log.finish()
		var metrics: Dictionary = log.compute({"tasks_total": 0, "target_segments": ["TRACH"]})
		contacts[hz] = int(metrics["wall_contacts"])
		travels[hz] = float(metrics["travel_mm"])
		print("  frame-rate probe hz=%d contacts=%d travel=%.1f" % [hz, contacts[hz], travels[hz]])
	_check(absi(int(contacts[90]) - int(contacts[30])) <= 1,
		"the same motion at 90 Hz and 30 Hz should give the same contact episodes (%d vs %d)" % [
			contacts[90], contacts[30]])
	_check(absf(float(travels[90]) - float(travels[30])) < 10.0,
		"travel should be ~frame-rate independent (%.1f vs %.1f mm)" % [travels[90], travels[30]])


func _test_csv_export_valid() -> void:
	_begin("CSV payload stays valid JSON")
	var tree = _load_tree()
	if tree == null:
		return
	var log = ProcedureLogScript.new()
	log.start("csv", tree.name, "", tree.bronchopulmonary_segments())
	log.enter_segment("RB1")
	log.record_note("a \"quoted\", note with a newline\nsecond line")
	log.finish()
	var path := "user://test_events.csv"
	_check(log.save_events_csv(path) == OK, "event CSV should save")
	var text := FileAccess.get_file_as_string(path)
	var lines := text.split("\n", false)
	_check(lines.size() >= 2 and lines[0] == "t_s,kind,payload_json", "CSV header should be present")
	var found := false
	for line in lines:
		if line.contains(",note,"):
			var first_quote := line.find("\"")
			var last_quote := line.rfind("\"")
			var payload := line.substr(first_quote + 1, last_quote - first_quote - 1).replace("\"\"", "\"")
			var parsed: Variant = JSON.parse_string(payload)
			_check(typeof(parsed) == TYPE_DICTIONARY and str(parsed.get("text", "")).contains("quoted"),
				"unquoted CSV payload should be valid JSON, got %s" % payload)
			found = true
	_check(found, "CSV should contain the note event")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_session_round_trip() -> void:
	_begin("session JSON can be loaded and re-scored")
	var tree = _load_tree()
	if tree == null:
		return
	var log = ProcedureLogScript.new()
	log.start("roundtrip", tree.name, "learner-42", tree.bronchopulmonary_segments())
	var scope = _new_scope(tree)
	for i in 200:
		var report: Dictionary = scope.advance(2.0, 0.4, 0.0, 1.0 / 90.0)
		log.track_frame(1.0 / 90.0, report)
	log.record_task_completed("reach_trachea", 0.8)
	log.record_tool_use("suction", true)
	log.record_tool_use("suction", false)
	log.record_error("wall_strike", "major")
	log.record_finding("carina_ok", "TRACH", "carina normal")
	log.record_note("hello")
	log.finish()
	var rubric := {
		"target_segments": ["TRACH", "RMB", "RB6"],
		"tasks_total": 1,
		"mastery_score": 80.0,
	}
	var before: Dictionary = log.compute(rubric)
	var path := "user://test_roundtrip.json"
	_check(log.save_json(path, rubric) == OK, "session JSON should save")
	var loaded = ProcedureLogScript.new()
	_check(loaded.load_json(path) == OK, "session JSON should load")
	var after: Dictionary = loaded.compute(rubric)
	for key in [
		"duration_s", "max_depth_mm", "travel_mm", "path_economy",
		"diagnostic_completeness", "diagnostic_completeness_max",
		"structured_progress", "structured_progress_max",
		"segments_revisited", "revisit_events", "mid_lumen_fraction",
		"wall_contacts", "wall_contact_mm", "coverage",
		"tasks_completed", "tasks_total", "task_quality_mean", "score",
		"segments_visited", "segments_visited_all", "errors",
		"tools_used", "tool_failures", "score_weights",
	]:
		if key in ["segments_visited", "segments_visited_all"]:
			# Derived from a dictionary, whose key order JSON may change; the
			# set of visited segments is what matters.
			var before_sorted: Array = before[key].duplicate()
			var after_sorted: Array = after[key].duplicate()
			before_sorted.sort()
			after_sorted.sort()
			_check(before_sorted == after_sorted,
				"round-trip metric %s changed: before=%s after=%s" % [
					key, before_sorted, after_sorted])
		else:
			_check(str(before[key]) == str(after[key]),
				"round-trip metric %s changed: before=%s after=%s" % [
					key, before[key], after[key]])
	_check(loaded.events.size() == log.events.size(), "round-trip event count should match")
	_check(loaded.events.size() > 1 and str(loaded.events[0]["kind"]) == "session_start",
		"round-trip events should start with session_start")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_endoscope_edge_cases() -> void:
	_begin("endoscope edge cases")
	var tree = _load_tree()
	if tree == null:
		return
	var bare = EndoscopeScript.new()
	var bare_report: Dictionary = bare.advance(5.0, 0.0, 0.0, 1.0 / 90.0)
	_check(float(bare_report["inserted_mm"]) == 0.0 and not bool(bare_report["blocked"]),
		"advance() with no tree should return a safe zero report")

	var scope = _new_scope(tree)
	var from := Vector3(0, -1, 0)
	var to := Vector3(0, 1, 0)
	var turned: Vector3 = scope._rotate_toward(from, to, deg_to_rad(10.0))
	_check(absf(rad_to_deg(from.angle_to(turned)) - 10.0) < 0.5,
		"an antiparallel target must still respect the rotation-rate limit, turned %.1f deg" %
			rad_to_deg(from.angle_to(turned)))

	scope.reset()
	for i in 50:
		scope.advance(1.0, 0.0, 0.0, 1.0 / 90.0)
	var body: PackedVector3Array = scope.get_body()
	_check(body.size() >= 2, "the body should be resampled while inserted")
	_check(body[0].distance_to(tree.start_of("ENTRY")) <= scope.node_spacing_mm + 0.01,
		"the body should begin within one sample spacing of the entry")
	_check(body[body.size() - 1].distance_to(scope.get_tip()) < 0.5,
		"the body should end at the tip")
	scope.advance(-1000.0, 0.0, 0.0, 1.0 / 90.0)
	_check(scope.get_tip().distance_to(tree.start_of("ENTRY")) < 0.01,
		"full withdrawal should return to the entry")
	_check(scope.tip_dir.distance_to(tree.direction_of(tree.entry_label())) < 0.01,
		"full withdrawal should restore the entry heading")


func _test_vr_input_defaults() -> void:
	_begin("VR input adapter defaults")
	var input = VRScopeInputScript.new()
	_check(input.joystick_axis == JOY_AXIS_LEFT_X,
		"the prop HID axis should be X (firmware Joystick.x), got %d" % input.joystick_axis)
	_check(input.pad_action == "primary", "the pad action should be 'primary'")
	_check(input.grip_click_action == "grip_click", "the Vive squeeze action should be 'grip_click'")
	_check(VRScopeInputScript.looks_like_prop("Pico 2 W"), "a Pico device should be recognised as a prop")
	_check(not VRScopeInputScript.looks_like_prop("Xbox Series Controller"),
		"a generic gamepad must not be treated as the prop")
	_check(not VRScopeInputScript.looks_like_prop("Generic USB Joystick"),
		"a generic USB joystick must not hijack the lever")
	var out: Dictionary = input.update(0.016)
	_check(float(out["insert_mm"]) == 0.0 and float(out["lever"]) == 0.0,
		"update without controllers should return neutral input")
	_check(not input._warned, "first frame must not emit a false bindings warning")
	var main_node = MainScript.new()
	_check(main_node.scene_offset.y > 0.5 and main_node.scene_offset.z < 0.0,
		"the VR/desktop scene must be anchored above the floor and in front of the user")
	main_node.free()
	_check(GameplayCaptureScript != null, "the desktop gameplay capture script must parse")


func _test_ratchet_time_based() -> void:
	_begin("insertion ratchet is time-based")
	var ratchet = InsertionRatchetScript.new()
	var axis := Vector3(0, 0, -1)
	ratchet.reset(Vector3.ZERO)
	var fast90: float = ratchet.step(Vector3(0, 0, -0.5), axis, true, 1.0 / 90.0)
	_check(absf(fast90 - ratchet.max_step_mm) < 0.01,
		"a 90 Hz flick should clamp to max_step_mm, got %.2f" % fast90)
	ratchet.reset(Vector3.ZERO)
	var fast30: float = ratchet.step(Vector3(0, 0, -0.5), axis, true, 1.0 / 30.0)
	_check(absf(fast30 - ratchet.max_step_mm * 3.0) < 0.1,
		"a 30 Hz frame should allow 3x the per-tick clamp, got %.2f" % fast30)


func _test_openxr_action_map() -> void:
	_begin("committed OpenXR action map binds the Vive wands")
	var resource: Resource = ResourceLoader.load("res://openxr_action_map.tres")
	_check(resource != null and resource is OpenXRActionMap,
		"res://openxr_action_map.tres should load as an OpenXRActionMap")
	if resource == null or not (resource is OpenXRActionMap):
		return
	var map: OpenXRActionMap = resource
	_check(map.find_action_set("godot") != null, "the Godot action set should exist")
	var profile = map.find_interaction_profile("/interaction_profiles/htc/vive_controller")
	_check(profile != null, "the Vive controller interaction profile should be present")
	if profile == null:
		return
	var bound := {}
	for binding in profile.get_bindings():
		if binding.action != null and str(binding.action.get_name()) != "":
			bound[str(binding.action.get_name())] = str(binding.binding_path)
	_check(bound.has("primary") and str(bound["primary"]).contains("trackpad"),
		"primary should bind the Vive trackpad")
	_check(bound.has("grip_click") and str(bound["grip_click"]).contains("squeeze/click"),
		"grip_click should bind the Vive squeeze click")
	_check(bound.has("trigger") and str(bound["trigger"]).contains("trigger/value"),
		"trigger should bind the Vive trigger value")
	_check(bound.has("default_pose") and str(bound["default_pose"]).contains("aim/pose"),
		"default_pose should bind the Vive aim pose")
	_check(bound.has("aim_pose") and str(bound["aim_pose"]).contains("aim/pose"),
		"aim_pose should bind the Vive aim pose")
	_check(bound.has("haptic") and str(bound["haptic"]).contains("output/haptic"),
		"haptic should bind the Vive haptic output")


func _inside_any_segment_lumen(tree, point: Vector3, margin: float = 0.1) -> bool:
	for node in tree.nodes:
		var label := str(node.get("label", ""))
		if not tree.has_label(label):
			continue
		var a: Vector3 = tree.start_of(label)
		var b: Vector3 = tree.end_of(label)
		var ab: Vector3 = b - a
		var len_sq: float = ab.length_squared()
		var t: float = 0.0
		if len_sq > 0.0001:
			t = clampf((point - a).dot(ab) / len_sq, 0.0, 1.0)
		var proj: Vector3 = a + ab * t
		var radius: float = lerpf(tree.radius_of(label), tree.radius_end_of(label), t)
		if point.distance_to(proj) < radius - margin:
			return true
	return false


# --------------------------------------------------------------------------
# Harness
# --------------------------------------------------------------------------

func _load_tree():
	var tree = AirwayTreeScript.new()
	var err: Error = tree.load_from_file(TREE_PATH)
	if err != OK:
		_failures.append("could not load %s (error %d)" % [TREE_PATH, err])
		return null
	return tree


func _new_scope(tree):
	var scope = EndoscopeScript.new()
	scope.tree = tree
	scope.reset()
	return scope


func _begin(name: String) -> void:
	_current = name
	print("-- " + name)


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append("[%s] %s" % [_current, message])
