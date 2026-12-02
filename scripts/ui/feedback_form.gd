extends Control
const AppInfo := preload("res://scripts/core/app_info.gd")
## A short note to the maker. The message is required; email is optional
## so a reply is possible. Nothing else about the person is sent.

## Tests set this to capture the payload instead of calling Web3Forms.
static var deliver_for_test: Callable = Callable()

var _margin: MarginContainer
var _scroll: ScrollContainer
var _center: CenterContainer
var _card: PanelContainer
var _heading: Label
var _note: TextEdit
var _email_caption: Label
var _email: LineEdit
var _status: Label
var _spinner: Control
var _cancel: Button
var _send: Button
var _http: HTTPRequest
var _sending := false
var _thanks := false
var _failed := false
var _keyboard := -1.0
var _fitting := false


func _ready() -> void:
	z_index = 41
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	resized.connect(_fit)
	get_viewport().size_changed.connect(_on_viewport)
	_fit()
	call_deferred("_fit")
	set_process(DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD))


func _keyboard_height() -> float:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		return 0.0
	return float(DisplayServer.virtual_keyboard_get_height())


func _hide_keyboard() -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		DisplayServer.virtual_keyboard_hide()


func _process(_delta: float) -> void:
	var height := _keyboard_height()
	if absf(height - _keyboard) < 1.0:
		return
	_keyboard = height
	_fit()


func _on_viewport() -> void:
	_keyboard = -1.0
	_fit()


func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.04, 0.07, 0.12, 0.62)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	_margin = MarginContainer.new()
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_margin)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = true
	_margin.add_child(_scroll)

	_center = CenterContainer.new()
	_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_center)

	var box := UI.card()
	box.add_theme_constant_override("separation", 12)
	_card = UI.card_panel(box)
	_card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_center.add_child(_card)

	_heading = UI.heading(tr("feedback_title"))
	_heading.name = "FeedbackTitle"
	_heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_heading)

	_note = TextEdit.new()
	_note.name = "FeedbackMessage"
	_note.placeholder_text = tr("feedback_hint")
	_note.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_note.custom_minimum_size = Vector2(0, 120)
	_note.scroll_fit_content_height = false
	_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_note.focus_mode = Control.FOCUS_ALL
	_note.text_changed.connect(_refresh_send)
	_note.focus_entered.connect(_scroll_to_focus)
	box.add_child(_note)
	_style_note()

	_email_caption = UI.caption(tr("feedback_email"))
	_email_caption.name = "FeedbackEmailLabel"
	box.add_child(_email_caption)

	_email = LineEdit.new()
	_email.name = "FeedbackEmail"
	_email.placeholder_text = tr("feedback_email_hint")
	_email.custom_minimum_size = Vector2(0, UI.button_height() - 8.0)
	_email.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_email.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS
	_email.focus_entered.connect(_scroll_to_focus)
	box.add_child(_email)

	var status_row := UI.row(8)
	status_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_spinner = UI.Spinner.new()
	_spinner.name = "FeedbackSpinner"
	_spinner.visible = false
	status_row.add_child(_spinner)
	_status = UI.label("", "CaptionLabel")
	_status.name = "FeedbackStatus"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.visible = false
	status_row.add_child(_status)
	box.add_child(status_row)

	_send = UI.button(tr("btn_send"), true)
	_send.name = "SendButton"
	_send.pressed.connect(_on_send)
	box.add_child(_send)
	_cancel = UI.flat_button(tr("btn_cancel"))
	_cancel.name = "CancelButton"
	_cancel.pressed.connect(_on_cancel)
	box.add_child(_cancel)
	_refresh_send()


func _style_note() -> void:
	var sample := LineEdit.new()
	sample.visible = false
	sample.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(sample)
	var normal := sample.get_theme_stylebox("normal")
	if normal != null:
		var fill := normal.duplicate() as StyleBoxFlat
		var focus := fill.duplicate() as StyleBoxFlat
		focus.border_width_left = 3
		focus.border_width_top = 3
		focus.border_width_right = 3
		focus.border_width_bottom = 3
		focus.border_color = UI.GOLD
		_note.add_theme_stylebox_override("normal", fill)
		_note.add_theme_stylebox_override("focus", focus)
		_note.add_theme_stylebox_override("read_only", fill.duplicate())
	var font_color := sample.get_theme_color("font_color")
	var placeholder := sample.get_theme_color("font_placeholder_color")
	var caret := sample.get_theme_color("caret_color")
	_note.add_theme_color_override("font_color", font_color)
	_note.add_theme_color_override("font_placeholder_color", placeholder)
	_note.add_theme_color_override("caret_color", caret)
	sample.queue_free()


func _fit() -> void:
	if _fitting or _margin == null or _card == null or _scroll == null or _center == null:
		return
	_fitting = true
	var insets := UI.safe_insets(self)
	var keyboard := _keyboard_height()
	var bottom := insets.z
	if keyboard > 0.0:
		bottom = maxf(insets.z, float(keyboard) + 8.0)
	_margin.add_theme_constant_override("margin_left", int(insets.w + 12))
	_margin.add_theme_constant_override("margin_top", int(insets.x + 12))
	_margin.add_theme_constant_override("margin_right", int(insets.y + 12))
	_margin.add_theme_constant_override("margin_bottom", int(bottom + 12))
	var width := size.x - insets.w - insets.y - 24.0
	if width < 40.0:
		_fitting = false
		return
	_card.custom_minimum_size.x = minf(400.0, width)
	if _note != null and not _thanks and _scroll.size.y > 40.0:
		var other := _card.get_combined_minimum_size().y - _note.custom_minimum_size.y
		var note_h := clampf(_scroll.size.y - other - 8.0, 88.0, 160.0)
		if absf(_note.custom_minimum_size.y - note_h) > 1.0:
			_note.custom_minimum_size.y = note_h
	var need := _card.get_combined_minimum_size().y
	_center.custom_minimum_size = Vector2(_scroll.size.x, maxf(_scroll.size.y, need))
	_scroll_to_focus()
	_fitting = false


func _scroll_to_focus() -> void:
	if _scroll == null:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is Control and _scroll.is_ancestor_of(focus):
		_scroll.ensure_control_visible(focus)


## The body Web3Forms receives. Email is included only when the person typed one.
static func make_payload(message: String, email: String) -> Dictionary:
	var payload := {
		"access_key": AppInfo.WEB3FORMS_ACCESS_KEY,
		"subject": "SewLens feedback",
		"from_name": "SewLens",
		"message": message,
		"app_name": "SewLens",
		"app_version": AppInfo.app_version(),
		"platform": NativeBridge.analytics_platform(),
	}
	var reply := email.strip_edges()
	if reply != "":
		payload["email"] = reply
	return payload


func _refresh_send() -> void:
	if _send == null or _note == null:
		return
	_send.disabled = _sending or _thanks or _note.text.strip_edges() == ""
	if _thanks:
		return
	_send.text = tr("btn_retry") if _failed and not _sending else tr("btn_send")


func _set_status(text: String, problem: bool) -> void:
	_status.text = text
	_status.visible = text != ""
	_status.theme_type_variation = "ErrorLabel" if problem else "CaptionLabel"
	_spinner.visible = _sending


func _on_cancel() -> void:
	if _http != null:
		_http.cancel_request()
	_hide_keyboard()
	queue_free()


func _on_send() -> void:
	var message := _note.text.strip_edges()
	if message == "" or _sending or _thanks:
		return
	_sending = true
	_failed = false
	_refresh_send()
	_set_status(tr("feedback_sending"), false)
	_post(make_payload(message, _email.text))


func _post(payload: Dictionary) -> void:
	if deliver_for_test.is_valid():
		deliver_for_test.call(payload)
		return
	_http = HTTPRequest.new()
	_http.timeout = 20.0
	add_child(_http)
	_http.request_completed.connect(_on_result)
	var err := _http.request(
		AppInfo.WEB3FORMS_URL,
		PackedStringArray(["Content-Type: application/json", "Accept: application/json"]),
		HTTPClient.METHOD_POST,
		JSON.stringify(payload)
	)
	if err != OK:
		_fail()


func _on_result(result: int, _code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var ok := false
	if result == HTTPRequest.RESULT_SUCCESS:
		var parsed = JSON.parse_string(body.get_string_from_utf8())
		ok = typeof(parsed) == TYPE_DICTIONARY and (parsed as Dictionary).get("success") == true
	_clear_http()
	if ok:
		_show_thanks()
		return
	_fail()


func _fail() -> void:
	_sending = false
	_failed = true
	_clear_http()
	_set_status(tr("feedback_error"), true)
	_refresh_send()
	call_deferred("_fit")


func _show_thanks() -> void:
	_sending = false
	_thanks = true
	_failed = false
	_hide_keyboard()
	_note.visible = false
	_email_caption.visible = false
	_email.visible = false
	_send.visible = false
	_heading.text = tr("feedback_thanks")
	_set_status("", false)
	_cancel.text = tr("btn_ok")
	_refresh_send()
	call_deferred("_fit")


func _clear_http() -> void:
	if _http == null:
		return
	var http := _http
	_http = null
	if is_instance_valid(http):
		http.queue_free()
