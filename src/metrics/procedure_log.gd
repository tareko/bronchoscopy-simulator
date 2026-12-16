class_name ProcedureLog
extends RefCounted

## Event-sourced record of a training session, plus derived metrics.
##
## Everything the learner does is appended as a timestamped event. The
## session's derived state is exported alongside the events so a saved session
## can be loaded again and re-scored with a different rubric without re-running
## the case.
##
## Scoring model follows the deliberate-practice / proficiency-based
## progression literature (see docs/01-clinical-evidence.md): a trainee is
## judged on task completion and safety first, efficiency second. Thresholds
## live in the case resources, not in code.
##
## Units: seconds, millimetres.

const SCHEMA := "bronchsim.session/1"
const VERSION := 2

const DEFAULT_WEIGHTS := {
	"tasks": 0.30, "sp": 0.25, "coverage": 0.25, "safety": 0.20,
}
const ERROR_PENALTY := {
	"minor": 0.1, "major": 0.25, "critical": 0.5,
}

var case_id := ""
var airway_name := ""
var scope_radius_mm := 2.45
var learner_id := ""
var started_unix := 0
var events: Array[Dictionary] = []

var _sim_time_s := 0.0
var _max_depth_mm := 0.0
var _insert_travel_mm := 0.0
var _contact_events := 0            # contact episodes, not frames
var _contact_mm := 0.0
var _segments: Dictionary = {}      # label -> dwell seconds
var _tasks: Dictionary = {}         # task id -> {done: bool, time_s, quality}
var _tools: Dictionary = {}         # tool id -> successful uses
var _tool_failures: Dictionary = {} # tool id -> failed uses
var _errors: Array[String] = []
var _error_penalty := 0.0
var _last_label := ""
var _label_entered_at := 0.0
var _finished := false
## Canonical 18-segment inspection order (supplied by the anatomy tree).
var segment_order: Array[String] = []
## Scored segments entered, in order, one entry per transition.
var _segment_sequence: Array[String] = []
var _segment_first_s: Dictionary = {}   # label -> first entry time
var _segment_visits: Dictionary = {}    # label -> number of entries
var _mid_lumen_s := 0.0
var _timed_s := 0.0

# Open wall-contact episode. Aggregating an episode makes the contact count
# independent of the frame rate at which the simulation runs.
var _in_contact := false
var _contact_episode_mm := 0.0
var _contact_episode_start_s := 0.0
var _contact_episode_label := ""


func start(p_case_id: String, p_airway: String, p_learner := "",
		p_segment_order: Array[String] = []) -> void:
	case_id = p_case_id
	airway_name = p_airway
	learner_id = p_learner
	segment_order = p_segment_order.duplicate()
	started_unix = int(Time.get_unix_time_from_system())
	events.clear()
	_sim_time_s = 0.0
	_max_depth_mm = 0.0
	_insert_travel_mm = 0.0
	_contact_events = 0
	_contact_mm = 0.0
	_segments.clear()
	_tasks.clear()
	_tools.clear()
	_tool_failures.clear()
	_errors.clear()
	_error_penalty = 0.0
	_last_label = ""
	_label_entered_at = 0.0
	_finished = false
	_segment_sequence.clear()
	_segment_first_s.clear()
	_segment_visits.clear()
	_mid_lumen_s = 0.0
	_timed_s = 0.0
	_in_contact = false
	_contact_episode_mm = 0.0
	_contact_episode_start_s = 0.0
	_contact_episode_label = ""
	_append("session_start", {"case_id": case_id, "airway": airway_name, "learner": learner_id})


# --------------------------------------------------------------------------
# Event intake
# --------------------------------------------------------------------------

## Feed one endoscope frame report (see Endoscope.advance).
func track_frame(delta_s: float, report: Dictionary) -> void:
	if _finished:
		return
	_sim_time_s += maxf(delta_s, 0.0)

	var inserted := float(report.get("inserted_mm", 0.0))
	_insert_travel_mm += absf(inserted)
	_max_depth_mm = maxf(_max_depth_mm, float(report.get("depth_mm", 0.0)))

	var contact := float(report.get("contact_mm", 0.0))
	if contact > 0.05:
		if not _in_contact:
			_in_contact = true
			_contact_events += 1
			_contact_episode_mm = 0.0
			_contact_episode_start_s = _sim_time_s
			_contact_episode_label = str(report.get("label", ""))
		_contact_mm += contact
		_contact_episode_mm += contact
	elif _in_contact:
		_flush_contact_episode()

	if bool(report.get("blocked", false)):
		_append("blocked", {"label": report.get("label", "")})

	var label := str(report.get("label", ""))
	if not label.is_empty() and label != _last_label:
		_on_segment_change(label)

	if not label.is_empty():
		_segments[label] = float(_segments.get(label, 0.0)) + maxf(delta_s, 0.0)

	# Mid-lumen time: proportion of the procedure with the tip in the central
	# half of the lumen. Cheap proxy for scope control used in the BRONCH
	# Mentor validity work (Pastis) and available on every frame.
	if report.has("centrality"):
		_timed_s += maxf(delta_s, 0.0)
		if float(report["centrality"]) >= 0.5:
			_mid_lumen_s += maxf(delta_s, 0.0)


func _flush_contact_episode() -> void:
	if not _in_contact:
		return
	_append("wall_contact", {
		"mm": snappedf(_contact_episode_mm, 0.01),
		"label": _contact_episode_label,
		"duration_s": snappedf(maxf(_sim_time_s - _contact_episode_start_s, 0.0), 0.001),
	})
	_in_contact = false
	_contact_episode_mm = 0.0
	_contact_episode_start_s = 0.0
	_contact_episode_label = ""


func _on_segment_change(label: String) -> void:
	if label.is_empty() or label == _last_label:
		return
	# Diagnostic completeness counts named bronchopulmonary segments only.
	if segment_order.has(label):
		_segment_sequence.append(label)
		_segment_visits[label] = int(_segment_visits.get(label, 0)) + 1
		if not _segment_first_s.has(label):
			_segment_first_s[label] = _sim_time_s
	var dwell := _sim_time_s - _label_entered_at
	if not _last_label.is_empty():
		_append("segment_exit", {"label": _last_label, "dwell_s": dwell})
	# Ensure the segment is visible to coverage/segments_visited even when it
	# was entered through the scripted enter_segment() hook rather than a frame.
	if not _segments.has(label):
		_segments[label] = 0.0
	_append("segment_enter", {"label": label})
	_last_label = label
	_label_entered_at = _sim_time_s


func enter_segment(label: String) -> void:
	## Explicit hook for scoring scripts / scripted demos.
	_on_segment_change(label)


func record_tool_use(tool: String, success := true) -> void:
	if success:
		_tools[tool] = int(_tools.get(tool, 0)) + 1
	else:
		_tool_failures[tool] = int(_tool_failures.get(tool, 0)) + 1
	_append("tool_use", {"tool": tool, "success": success})


func record_finding(finding_id: String, label: String, note := "") -> void:
	_append("finding", {"id": finding_id, "label": label, "note": note})


func record_task_completed(task_id: String, quality := 1.0) -> void:
	if _tasks.has(task_id) and bool(_tasks[task_id].get("done", false)):
		return
	_tasks[task_id] = {"done": true, "time_s": _sim_time_s, "quality": quality}
	_append("task_complete", {"task": task_id, "quality": quality})


func record_error(error_id: String, severity := "minor") -> void:
	_errors.append(error_id)
	var key := severity if ERROR_PENALTY.has(severity) else "minor"
	_error_penalty += float(ERROR_PENALTY[key])
	_append("error", {"id": error_id, "severity": key})


func record_note(note: String) -> void:
	_append("note", {"text": note})


func finish() -> void:
	if _finished:
		return
	_flush_contact_episode()
	_finished = true
	if not _last_label.is_empty():
		_append("segment_exit", {"label": _last_label, "dwell_s": _sim_time_s - _label_entered_at})
	_append("session_end", {"duration_s": _sim_time_s})


func _append(kind: String, payload: Dictionary) -> void:
	events.append({
		"t_s": snappedf(_sim_time_s, 0.001),
		"kind": kind,
		"data": payload,
	})


# --------------------------------------------------------------------------
# Metrics
# --------------------------------------------------------------------------

func elapsed_s() -> float:
	return _sim_time_s


func max_depth_mm() -> float:
	return _max_depth_mm


func total_travel_mm() -> float:
	return _insert_travel_mm


## 1.0 means the scope travelled only as far as it needed to; lower values
## mean wasted back-and-forth movement.
func path_economy() -> float:
	if _insert_travel_mm <= 0.001:
		return 0.0
	return clampf(_max_depth_mm / _insert_travel_mm, 0.0, 1.0)


## Labels visited during the session. `scored_only` limits the result to the
## named bronchopulmonary segments in `segment_order` (the ones DC scores).
## Includes scripted enter_segment() entries and frame-driven entries alike.
func segments_visited(scored_only := true) -> Array[String]:
	var out: Array[String] = []
	for label in _segments.keys():
		var text := str(label)
		if text.is_empty():
			continue
		if scored_only and not segment_order.has(text):
			continue
		out.append(text)
	return out


## Fraction of `targets` the scope actually entered.
func coverage(targets: Array) -> float:
	if targets.is_empty():
		return 0.0
	var seen := 0
	for target in targets:
		if _segments.has(str(target)):
			seen += 1
	return float(seen) / float(targets.size())


## Diagnostic completeness: distinct numbered segments inspected.
func diagnostic_completeness() -> int:
	return _segment_first_s.size()


func segment_total() -> int:
	return maxi(segment_order.size(), 1)


## Structured progress: how many times inspection advanced to the *next*
## segment in the given order. Rewards a systematic sweep, not random poking.
##
## Pass a case-specific `order` when more than one inspection sequence is
## clinically valid. Scoring only one canonical route produces false negatives
## for experts who take an equally valid path (Sun 2026) — cases should declare
## their accepted orders rather than rely on Boyden order alone.
func structured_progress(order: Array[String] = []) -> int:
	var sequence := order if not order.is_empty() else segment_order
	var progressions := 0
	var previous := -1
	for label in _segment_sequence:
		var index := sequence.find(label)
		if index < 0:
			continue
		if previous >= 0 and index == previous + 1:
			progressions += 1
		previous = index
	return progressions


## Mean intersegmental time as validated: procedure time divided by diagnostic
## completeness (PT / DC). This is the definition used in the simulator
## literature, and it is what should be reported as AIT/MIT.
func mean_intersegmental_time_s() -> float:
	var dc := diagnostic_completeness()
	if dc <= 0:
		return 0.0
	return _sim_time_s / float(dc)


## Segments entered more than once: wasted motion, or legitimate re-inspection.
## Reported, not punished — some cases require returning to a bleeding site.
func segments_revisited() -> int:
	var revisited := 0
	for count in _segment_visits.values():
		if int(count) > 1:
			revisited += 1
	return revisited


func revisit_events() -> int:
	var extra := 0
	for count in _segment_visits.values():
		extra += maxi(int(count) - 1, 0)
	return extra


## Fraction of procedure time with the tip in the central half of the lumen.
func mid_lumen_fraction() -> float:
	if _timed_s <= 0.0001:
		return 0.0
	return clampf(_mid_lumen_s / _timed_s, 0.0, 1.0)


## Timestamp-based intersegmental time: mean seconds between first entries of
## distinct segments. Kept alongside the PT/DC definition for fluency analysis.
func average_intersegmental_time_s() -> float:
	if _segment_first_s.size() < 2:
		return 0.0
	var times: Array = _segment_first_s.values()
	times.sort()
	var first := float(times[0])
	var last := float(times[times.size() - 1])
	return (last - first) / float(times.size() - 1)


func tasks_completed() -> int:
	var count := 0
	for task in _tasks.values():
		if bool(task.get("done", false)):
			count += 1
	return count


func _task_quality_mean() -> float:
	var total := 0.0
	var count := 0
	for task in _tasks.values():
		if bool(task.get("done", false)):
			total += float(task.get("quality", 1.0))
			count += 1
	if count == 0:
		return 0.0
	return total / float(count)


func errors() -> Array[String]:
	return _errors.duplicate()


## Normalise rubric weights over the applicable components. Unknown keys are
## ignored; a supplied `weights` dictionary is treated as the complete set.
## The returned dictionary sums to 1.0 (or is empty if nothing is applicable).
func _resolve_weights(rubric: Dictionary, tasks_applicable: bool) -> Dictionary:
	var raw := DEFAULT_WEIGHTS
	if rubric.has("weights") and typeof(rubric["weights"]) == TYPE_DICTIONARY:
		raw = rubric["weights"]
	var out := {}
	for key in ["tasks", "sp", "coverage", "safety", "efficiency"]:
		if key == "tasks" and not tasks_applicable:
			continue
		if not raw.has(key):
			continue
		var value := float(raw[key])
		if is_finite(value) and value > 0.0:
			out[key] = value
	if out.is_empty():
		for key in ["tasks", "sp", "coverage", "safety"]:
			if key == "tasks" and not tasks_applicable:
				continue
			out[key] = float(DEFAULT_WEIGHTS[key])
	var total := 0.0
	for value in out.values():
		total += float(value)
	if total <= 0.0:
		return {}
	for key in out.keys():
		out[key] = float(out[key]) / total
	return out


## Aggregate metrics plus a 0-100 score.
##
## `rubric` (all optional):
##   tasks_total         how many tasks the case defines; absent means
##                       "no task component" when none were completed
##   target_segments     Array of segment labels that count for coverage
##   inspection_order    Array of accepted segment labels for SP
##   weights             {tasks, sp, coverage, safety, efficiency}; normalized
##   mastery_score       pass threshold for "proficient" (default 75)
func compute(rubric: Dictionary = {}) -> Dictionary:
	var targets: Array = []
	if rubric.get("target_segments") is Array:
		targets = rubric["target_segments"]
	var completed := tasks_completed()
	var tasks_total: int = int(_finite(rubric.get("tasks_total", completed), float(completed)))
	var tasks_applicable := tasks_total > 0
	var task_rate := 0.0
	if tasks_applicable:
		task_rate = clampf(float(completed) / float(maxi(tasks_total, 1)), 0.0, 1.0)

	var dc := diagnostic_completeness()
	var dc_max := segment_total()
	var coverage_rate := coverage(targets) if not targets.is_empty() else float(dc) / float(dc_max)

	var sp_order: Array[String] = []
	if rubric.get("inspection_order") is Array:
		for entry in rubric["inspection_order"]:
			sp_order.append(str(entry))
	if sp_order.is_empty():
		sp_order = segment_order.duplicate()
	var sp := structured_progress(sp_order)
	var sp_max := maxi(sp_order.size() - 1, 1)
	var sp_rate := 0.0
	if sp_max > 0:
		sp_rate = clampf(float(sp) / float(sp_max), 0.0, 1.0)

	var efficiency := path_economy()
	var contact_rate := 0.0
	if _insert_travel_mm > 1.0:
		contact_rate = clampf(float(_contact_events) / (_insert_travel_mm / 100.0) / 40.0, 0.0, 1.0)
	var safety := clampf(1.0 - contact_rate - _error_penalty, 0.0, 1.0)

	var weights := _resolve_weights(rubric, tasks_applicable)
	var components := {
		"tasks": task_rate,
		"sp": sp_rate,
		"coverage": coverage_rate,
		"safety": safety,
		"efficiency": efficiency,
	}
	var score := 0.0
	for key in weights:
		score += float(components.get(key, 0.0)) * float(weights[key])
	score = clampf(score * 100.0, 0.0, 100.0)
	var mastery: float = float(rubric.get("mastery_score", 75.0))

	return {
		"case_id": case_id,
		"airway": airway_name,
		"duration_s": snappedf(_sim_time_s, 0.01),
		"max_depth_mm": snappedf(_max_depth_mm, 0.1),
		"travel_mm": snappedf(_insert_travel_mm, 0.1),
		"path_economy": snappedf(efficiency, 0.001),
		"diagnostic_completeness": dc,
		"diagnostic_completeness_max": dc_max,
		"structured_progress": sp,
		"structured_progress_max": sp_max,
		"average_intersegmental_time_s": snappedf(average_intersegmental_time_s(), 0.01),
		"mean_intersegmental_time_s": snappedf(mean_intersegmental_time_s(), 0.01),
		"segments_revisited": segments_revisited(),
		"revisit_events": revisit_events(),
		"mid_lumen_fraction": snappedf(mid_lumen_fraction(), 0.001),
		"wall_contacts": _contact_events,
		"wall_contact_mm": snappedf(_contact_mm, 0.1),
		"segments_visited": segments_visited(true),
		"segments_visited_all": segments_visited(false),
		"coverage": snappedf(coverage_rate, 0.001),
		"tasks_completed": completed,
		"tasks_total": tasks_total if tasks_applicable else 0,
		"task_quality_mean": snappedf(_task_quality_mean(), 0.001),
		"errors": _errors.duplicate(),
		"tools_used": _tools.duplicate(),
		"tool_failures": _tool_failures.duplicate(),
		"score": snappedf(score, 0.1),
		"score_weights": weights.duplicate(),
		"mastery_threshold": mastery,
		"passed": score >= mastery,
	}


func _finite(value: Variant, fallback: float) -> float:
	if value == null:
		return fallback
	var number := float(value)
	return number if is_finite(number) else fallback


# --------------------------------------------------------------------------
# Export / import
# --------------------------------------------------------------------------

func _state_to_dict() -> Dictionary:
	return {
		"sim_time_s": _sim_time_s,
		"max_depth_mm": _max_depth_mm,
		"insert_travel_mm": _insert_travel_mm,
		"contact_events": _contact_events,
		"contact_mm": _contact_mm,
		"segments": _segments.duplicate(true),
		"tasks": _tasks.duplicate(true),
		"tools": _tools.duplicate(true),
		"tool_failures": _tool_failures.duplicate(true),
		"errors": _errors.duplicate(),
		"error_penalty": _error_penalty,
		"last_label": _last_label,
		"label_entered_at": _label_entered_at,
		"finished": _finished,
		"segment_order": segment_order.duplicate(),
		"segment_sequence": _segment_sequence.duplicate(),
		"segment_first_s": _segment_first_s.duplicate(true),
		"segment_visits": _segment_visits.duplicate(true),
		"mid_lumen_s": _mid_lumen_s,
		"timed_s": _timed_s,
		"in_contact": _in_contact,
		"contact_episode_mm": _contact_episode_mm,
		"contact_episode_start_s": _contact_episode_start_s,
		"contact_episode_label": _contact_episode_label,
	}


func to_dict(rubric: Dictionary = {}) -> Dictionary:
	return {
		"schema": SCHEMA,
		"version": VERSION,
		"case_id": case_id,
		"airway": airway_name,
		"learner_id": learner_id,
		"scope_radius_mm": scope_radius_mm,
		"started_unix": started_unix,
		"rubric": rubric.duplicate(true),
		"metrics": compute(rubric),
		"events": events.duplicate(true),
		"state": _state_to_dict(),
	}


func save_json(path: String, rubric: Dictionary = {}) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(to_dict(rubric), "  "))
	file.close()
	return OK


## Restore a session previously written by save_json(). The stored state is
## needed to re-score metrics that are not derivable from events alone
## (max depth, travel, mid-lumen time).
func load_from_dict(data: Dictionary) -> Error:
	if str(data.get("schema", "")) != SCHEMA:
		push_error("ProcedureLog: unsupported schema '%s'" % data.get("schema", ""))
		return ERR_INVALID_DATA
	if typeof(data.get("state")) != TYPE_DICTIONARY:
		push_error("ProcedureLog: session has no state block (version %s)" % data.get("version", "?"))
		return ERR_INVALID_DATA
	var state: Dictionary = data["state"]

	case_id = str(data.get("case_id", ""))
	airway_name = str(data.get("airway", ""))
	learner_id = str(data.get("learner_id", ""))
	scope_radius_mm = float(data.get("scope_radius_mm", 2.45))
	started_unix = int(data.get("started_unix", 0))

	events.clear()
	if data.get("events") is Array:
		for entry in data["events"]:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			var event: Dictionary = entry.duplicate(true)
			event["t_s"] = float(event.get("t_s", 0.0))
			if typeof(event.get("data")) != TYPE_DICTIONARY:
				event["data"] = {}
			events.append(event)

	_sim_time_s = float(state.get("sim_time_s", 0.0))
	_max_depth_mm = float(state.get("max_depth_mm", 0.0))
	_insert_travel_mm = float(state.get("insert_travel_mm", 0.0))
	_contact_events = int(state.get("contact_events", 0))
	_contact_mm = float(state.get("contact_mm", 0.0))
	_segments = _restore_float_dict(state.get("segments"))
	_tasks = _restore_task_dict(state.get("tasks"))
	_tools = _restore_int_dict(state.get("tools"))
	_tool_failures = _restore_int_dict(state.get("tool_failures"))
	_errors = _restore_string_array(state.get("errors"))
	_error_penalty = float(state.get("error_penalty", 0.0))
	_last_label = str(state.get("last_label", ""))
	_label_entered_at = float(state.get("label_entered_at", 0.0))
	_finished = bool(state.get("finished", false))
	segment_order = _restore_string_array(state.get("segment_order"))
	_segment_sequence = _restore_string_array(state.get("segment_sequence"))
	_segment_first_s = _restore_float_dict(state.get("segment_first_s"))
	_segment_visits = _restore_int_dict(state.get("segment_visits"))
	_mid_lumen_s = float(state.get("mid_lumen_s", 0.0))
	_timed_s = float(state.get("timed_s", 0.0))
	_in_contact = bool(state.get("in_contact", false))
	_contact_episode_mm = float(state.get("contact_episode_mm", 0.0))
	_contact_episode_start_s = float(state.get("contact_episode_start_s", 0.0))
	_contact_episode_label = str(state.get("contact_episode_label", ""))
	return OK


func load_json(path: String) -> Error:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return ERR_FILE_CANT_READ
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return ERR_PARSE_ERROR
	return load_from_dict(parsed)


func _restore_float_dict(value: Variant) -> Dictionary:
	var out := {}
	if typeof(value) == TYPE_DICTIONARY:
		for key in value:
			out[str(key)] = float(value[key])
	return out


func _restore_int_dict(value: Variant) -> Dictionary:
	var out := {}
	if typeof(value) == TYPE_DICTIONARY:
		for key in value:
			out[str(key)] = int(value[key])
	return out


func _restore_task_dict(value: Variant) -> Dictionary:
	var out := {}
	if typeof(value) == TYPE_DICTIONARY:
		for key in value:
			if typeof(value[key]) != TYPE_DICTIONARY:
				continue
			out[str(key)] = {
				"done": bool(value[key].get("done", false)),
				"time_s": float(value[key].get("time_s", 0.0)),
				"quality": float(value[key].get("quality", 1.0)),
			}
	return out


func _restore_string_array(value: Variant) -> Array[String]:
	var out: Array[String] = []
	if typeof(value) == TYPE_ARRAY:
		for entry in value:
			out.append(str(entry))
	return out


## Flat event CSV: easy to drop into a spreadsheet or stats package.
func save_events_csv(path: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_line("t_s,kind,payload_json")
	for event in events:
		var payload := JSON.stringify(event["data"])
		# CSV escaping: wrap the JSON field in quotes and double its quotes, so
		# the field remains valid JSON after a CSV parser unquotes it.
		file.store_line("%.3f,%s,\"%s\"" % [
			float(event["t_s"]),
			str(event["kind"]),
			payload.replace("\"", "\"\""),
		])
	file.close()
	return OK
