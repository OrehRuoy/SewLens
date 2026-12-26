extends Screen
## Guided measuring, one measurement per page, in the person's units.
## params.keys: measurements to take. params.then: "draft" or "back".
## A draft pass that still has required keys after the core ends on a review page.

var keys: Array = []
var then := "back"
var index := 0
var _input: LineEdit
var _error: Label
var _diagram: BodyDiagram
var _on_summary := false
var _finetune_open := false
var _finished := false
var _abandon_logged := false
var _abandon_reason := ""
var _draft_text: Dictionary = {}
var _initial_text := ""
var _paused_interruption := false


func title_key() -> String:
	if _on_summary:
		return "title_measure_review"
	return "title_measure"


func enter(params: Dictionary) -> void:
	keys = params.get("keys", []).duplicate()
	then = str(params.get("then", "back"))
	index = 0
	_on_summary = false
	_finetune_open = false
	_finished = false
	_abandon_logged = false
	_abandon_reason = ""
	_draft_text = {}
	_initial_text = ""
	_paused_interruption = false
	if then == "draft":
		NativeBridge.log_pattern_started(session())
	if keys.is_empty():
		keys = DesignCatalog.ordered_measurement_keys()
	if not keys.is_empty():
		NativeBridge.log_event("measure_started", {
			"design": str(session().get("design", "")),
			"steps": _page_count(),
			"then": then,
		})
	_render()


func reload() -> void:
	if _on_summary:
		_render_summary()
		_refresh_title()
	elif not keys.is_empty():
		_save_current_draft()
		_render()


func resumed() -> void:
	_paused_interruption = false
	if _on_summary:
		_render_summary()
		_refresh_title()
	elif not keys.is_empty():
		_save_current_draft()
		_render()


## Header back sets the reason. The screen logs it on the way out, once.
func on_back() -> bool:
	if _finished:
		return false
	if _abandon_reason == "":
		_abandon_reason = "back"
	return false


func current_key() -> String:
	return str(keys[index])


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if visible and not _finished and not _paused_interruption:
			_paused_interruption = true
			_log_pause()
	elif what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_paused_interruption = false


func _exit_tree() -> void:
	if _finished or _abandon_logged:
		return
	_log_abandon(_abandon_reason if _abandon_reason != "" else "left")


func _render() -> void:
	var page := build_page()
	var key := current_key()
	var unit := LocaleService.units()
	var kind := DesignCatalog.kind(key)
	page.add_child(UI.caption(tr("fmt_step") % [index + 1, keys.size()]))
	page.add_child(UI.progress(float(index + 1) / keys.size()))
	page.add_child(UI.heading(DesignCatalog.measurement_name(key)))
	_diagram = BodyDiagram.new()
	_diagram.name = "Diagram"
	_diagram.unit = unit
	_diagram.measurement = key
	_diagram.value_mm = float(Profile.measurements.get(key, NAN))
	page.add_child(_diagram)
	page.add_child(UI.label(tr("how_" + key)))
	if index == 0:
		page.add_child(UI.caption(tr("measure_tip")))
	var row := UI.row()
	_input = LineEdit.new()
	_input.name = "ValueInput"
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER_DECIMAL
	_input.custom_minimum_size = Vector2(0, 56)
	var typical := float(DesignCatalog.measurement(key).get("typical", 0))
	_input.placeholder_text = Units.number_text(typical, unit, kind)
	if _draft_text.has(key):
		_input.text = str(_draft_text[key])
		var parsed := Units.parse(_input.text)
		_diagram.value_mm = NAN if is_nan(parsed) else Units.from_display(parsed, unit, kind)
	elif Profile.measurements.has(key):
		_input.text = Units.number_text(float(Profile.measurements[key]), unit, kind)
	_initial_text = _input.text
	_input.text_changed.connect(_on_text_changed)
	_input.text_submitted.connect(func(_text: String) -> void: _next())
	row.add_child(_input)
	var suffix := UI.label(Units.suffix(unit, kind), "TitleLabel")
	suffix.size_flags_horizontal = Control.SIZE_SHRINK_END
	suffix.autowrap_mode = TextServer.AUTOWRAP_OFF
	row.add_child(suffix)
	page.add_child(row)
	page.add_child(UI.caption(tr("fmt_typical") % Units.format(typical, unit, kind)))
	_error = UI.error_label()
	_error.name = "Error"
	page.add_child(_error)
	var buttons := UI.row()
	if index > 0:
		var previous := UI.button(tr("btn_previous"))
		previous.name = "PreviousButton"
		previous.pressed.connect(_previous)
		buttons.add_child(previous)
	var finishing := index == keys.size() - 1 and not _shows_summary()
	var next := UI.button(tr("btn_save") if finishing else tr("btn_next"), true)
	next.name = "NextButton"
	next.pressed.connect(_next)
	buttons.add_child(next)
	page.add_child(buttons)
	if then == "draft":
		var standard := UI.flat_button(tr("btn_use_standard_size"))
		standard.name = "StandardSizeButton"
		standard.pressed.connect(_use_standard_size)
		page.add_child(standard)


func _save_current_draft() -> void:
	if _input == null or not is_instance_valid(_input) or index < 0 or index >= keys.size():
		return
	var key := current_key()
	if _draft_text.has(key) or _input.text != _initial_text:
		_draft_text[key] = _input.text


func _on_text_changed(text: String) -> void:
	_paused_interruption = false
	_draft_text[current_key()] = text
	_error.visible = false
	var value := Units.parse(text)
	_diagram.value_mm = NAN if is_nan(value) else Units.from_display(value, LocaleService.units(), DesignCatalog.kind(current_key()))


## Validates and stores the typed value. Returns the error string key or "".
func commit() -> String:
	var key := current_key()
	var parsed := Units.parse(_input.text)
	if is_nan(parsed):
		return "err_not_number"
	var value_mm := Units.from_display(parsed, LocaleService.units(), DesignCatalog.kind(key))
	var error := DesignCatalog.validate(key, value_mm)
	if error != "":
		return error
	var trial := Profile.measurements.duplicate()
	trial[key] = value_mm
	var related: Dictionary = DesignCatalog.validate_all(trial)
	if related.get(key, "") == "err_order":
		return "err_order"
	return Profile.set_measurement(key, value_mm)


func _show(error: String) -> void:
	if error == "err_order":
		_error.text = tr("err_order") % _related_name(current_key())
		_error.visible = true
	else:
		show_error(_error, error)


func _related_name(key: String) -> String:
	for pair in DesignCatalog.ORDERED_PAIRS:
		if pair[0] == key:
			return DesignCatalog.measurement_name(pair[1])
	return ""


func _next() -> void:
	_paused_interruption = false
	var error := commit()
	if error != "":
		_show(error)
		return
	_draft_text.erase(current_key())
	Profile.save()
	NativeBridge.log_event("measure_field_completed", {
		"field": current_key(),
		"index": index + 1,
		"total": keys.size(),
		"design": str(session().get("design", "")),
	})
	if index < keys.size() - 1:
		index += 1
		_render()
		return
	if _shows_summary():
		_show_summary()
		return
	_finish()


func _previous() -> void:
	_paused_interruption = false
	if index > 0:
		_save_current_draft()
		index -= 1
		_render()


func _shows_summary() -> bool:
	return not _optional_keys().is_empty()


## Key pages, plus the review page when this draft pass still has keys to estimate.
func _page_count() -> int:
	return keys.size() + (1 if _shows_summary() else 0)


func _optional_keys() -> Array:
	if then != "draft" or router == null:
		return []
	var design := str(session().get("design", ""))
	if not DesignCatalog.has_design(design):
		return []
	var core := {}
	for key in DesignCatalog.core_keys(design):
		core[str(key)] = true
	var optional: Array = []
	for key in DesignCatalog.required_measurements(design):
		if not core.has(str(key)):
			optional.append(str(key))
	return optional


func _show_summary() -> void:
	_on_summary = true
	_render_summary()
	_refresh_title()


func _render_summary() -> void:
	var page := build_page()
	var draft := UI.button(tr("btn_draft"), true)
	draft.name = "DraftButton"
	draft.pressed.connect(_finish)
	page.add_child(draft)
	var toggle := UI.button(tr("measure_finetune"))
	toggle.name = "FineTuneButton"
	toggle.pressed.connect(_toggle_finetune)
	page.add_child(toggle)
	if then == "draft":
		var standard := UI.flat_button(tr("btn_use_standard_size"))
		standard.name = "StandardSizeButton"
		standard.pressed.connect(_use_standard_size)
		page.add_child(standard)
	if not _finetune_open:
		return
	page.add_child(UI.caption(tr("measure_finetune_note")))
	var design := str(session().get("design", ""))
	var estimated := DesignCatalog.estimate(design, Profile.measurements)
	var unit := LocaleService.units()
	var rows: Array = []
	for key in _optional_keys():
		var value := Units.format(float(estimated.get(key, 0)), unit, DesignCatalog.kind(key))
		var state := tr("measure_saved") if _is_saved(key) else tr("measure_estimated")
		var entry := UI.list_row(tr("fmt_finetune_row") % [DesignCatalog.measurement_name(key), value, state])
		entry.name = "Tune_" + key
		entry.pressed.connect(_tune.bind(key))
		rows.append(entry)
	if not rows.is_empty():
		page.add_child(UI.group(rows))


func _toggle_finetune() -> void:
	_finetune_open = not _finetune_open
	_render_summary()


func _tune(key: String) -> void:
	router.go("measure", {"keys": [key], "then": "back"})


func _is_saved(key: String) -> bool:
	return Profile.measurements.has(key) and DesignCatalog.validate(key, float(Profile.measurements[key])) == ""


func _estimated_count(design: String) -> int:
	if not DesignCatalog.has_design(design):
		return 0
	var count := 0
	for key in DesignCatalog.required_measurements(design):
		if not _is_saved(str(key)):
			count += 1
	return count


func _finish() -> void:
	_finished = true
	var design := str(session().get("design", ""))
	NativeBridge.log_event("measure_done", {"design": design, "estimated": _estimated_count(design)})
	if then == "draft":
		router.replace("draft")
	else:
		router.back()


func _refresh_title() -> void:
	if router and router.has_method("_refresh_header"):
		router._refresh_header()


func _use_standard_size() -> void:
	_abandon_reason = "standard_size"
	if router != null:
		session()["use_standard_size"] = true
	_log_abandon("standard_size")
	if router == null:
		return
	if router.screen_names().has("result"):
		router.back_to("result")
	else:
		router.replace("result")


func _log_pause() -> void:
	if _finished or keys.is_empty():
		return
	var field := ""
	var page := keys.size() + 1
	if not _on_summary and index >= 0 and index < keys.size():
		field = str(keys[index])
		page = index + 1
	NativeBridge.log_event("measure_paused", {
		"design": str(session().get("design", "")) if router != null else "",
		"field": field,
		"index": page,
		"total": _page_count(),
	})


func _log_abandon(reason: String) -> void:
	if _finished or _abandon_logged or keys.is_empty():
		return
	_abandon_logged = true
	var field := ""
	var page := keys.size() + 1
	if not _on_summary and index >= 0 and index < keys.size():
		field = str(keys[index])
		page = index + 1
	NativeBridge.log_event("measure_abandoned", {
		"design": str(session().get("design", "")) if router != null else "",
		"field": field,
		"index": page,
		"total": _page_count(),
		"reason": reason,
	})
