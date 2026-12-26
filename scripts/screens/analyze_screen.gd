extends Screen
## Sends the photo to pickDesign, then hands over to the result screen.

const API_ERRORS := {
	"network": "err_api_network",
	"http": "err_design_finder",
	"unavailable": "err_design_finder",
	"limit": "err_api_limit",
	"input": "err_api_input",
}

var _status: Control
var _error: Label
var _retry: Button
var _manual: Button
var _busy := false


func title_key() -> String:
	return "title_analyze"


func enter(params: Dictionary) -> void:
	var page := build_page()
	page.add_child(UI.photo_rect(str(session().get("photo_path", "")), 280))
	_status = UI.spinner(tr("analyze_working"))
	page.add_child(_status)
	_error = UI.error_label()
	page.add_child(_error)
	_manual = UI.icon_button(tr("btn_pick_design_manual"), "grid", true)
	_manual.name = "ManualButton"
	_manual.pressed.connect(func() -> void: router.replace("designs"))
	page.add_child(_manual)
	_retry = UI.icon_button(tr("btn_retry"), "replay")
	_retry.name = "RetryButton"
	_retry.pressed.connect(_start)
	page.add_child(_retry)
	_set_busy(false)
	if params.get("autostart", true):
		_start()


func _set_busy(busy: bool) -> void:
	_busy = busy
	_status.visible = busy
	_retry.visible = not busy
	_manual.visible = not busy


func _start() -> void:
	if _busy:
		return
	if not Profile.photo_consent:
		_set_busy(false)
		return
	show_error(_error, "")
	var path := str(session().get("photo_path", ""))
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		NativeBridge.log_event("photo_design_result", {
			"result": "error",
			"stage": "photo_read",
			"code": "0",
			"error": "photo_read",
			"reason": "photo_read",
			"duration_ms": 0,
		})
		show_error(_error, "photo_failed")
		return
	_set_busy(true)
	var started := Time.get_ticks_msec()
	var result: Dictionary = await router.api.pick_design(bytes, UI.mime_for(path))
	var duration := Time.get_ticks_msec() - started
	if not result.get("ok", false):
		var kind := str(result.get("error", ""))
		NativeBridge.log_event("photo_design_result", {
			"result": "error",
			"stage": "pick_design",
			"code": str(int(result.get("code", 0))),
			"duration_ms": duration,
			"error": kind,
			"reason": kind,
		})
		if not is_inside_tree():
			return
		_set_busy(false)
		show_error(_error, API_ERRORS.get(kind, "err_api_server"))
		# Out of patterns with nothing bought: show the options instead of a dead end.
		if kind == "limit" and not Billing.has_unlimited() and Billing.pattern_credits() <= 0:
			router.go("paywall", {"source": "photo_limit"})
		return
	var design := str(result.get("design", ""))
	var code := str(int(result.get("code", 0)))
	if design != "" and DesignCatalog.has_design(design):
		NativeBridge.log_event("photo_design_result", {
			"result": "success",
			"stage": "complete",
			"code": code,
			"duration_ms": duration,
			"design": design,
		})
	else:
		NativeBridge.log_event("photo_design_result", {
			"result": "no_design",
			"stage": "design_selection",
			"code": code,
			"duration_ms": duration,
		})
	if not is_inside_tree():
		return
	_set_busy(false)
	session().pick = result
	if design != "" and DesignCatalog.has_design(design):
		session().design = design
		session().design_source = "photo"
		session().options = ResultFit.defaults_with(design, result.get("options", {}))
	else:
		session().design = ""
		session().options = {}
	router.replace("result")
