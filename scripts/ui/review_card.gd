extends Control
## "Enjoying SewLens?" after the first confirmed pattern export.
## Yes opens the store review, No opens feedback, and X snoozes.

const FeedbackFormScript := preload("res://scripts/ui/feedback_form.gd")

var _margin: MarginContainer
var _scroll: ScrollContainer
var _center: CenterContainer
var _card: PanelContainer
var _fitting := false


func _ready() -> void:
	z_index = 40
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	resized.connect(_fit)
	_fit()
	call_deferred("_fit")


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
	box.add_theme_constant_override("separation", 14)
	_card = UI.card_panel(box)
	_card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_center.add_child(_card)

	var header := UI.row(0)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(spacer)
	var close := Button.new()
	close.name = "ReviewSnooze"
	close.text = "×"
	close.theme_type_variation = "FlatButton"
	close.custom_minimum_size = Vector2(44, 44)
	close.size_flags_horizontal = Control.SIZE_SHRINK_END
	close.focus_mode = Control.FOCUS_ALL
	close.tooltip_text = tr("btn_review_snooze")
	close.add_theme_font_size_override("font_size", 22)
	close.pressed.connect(_on_snooze)
	header.add_child(close)
	box.add_child(header)

	var star_row := CenterContainer.new()
	star_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	star_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	star_row.add_child(LineIcon.new("star", UI.GOLD, 28))
	box.add_child(star_row)

	var title := UI.heading(tr("review_title"))
	title.name = "ReviewTitle"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	var actions := UI.row(12)
	var no := UI.button(tr("btn_no"))
	no.name = "ReviewNo"
	no.pressed.connect(_on_no)
	var yes := UI.button(tr("btn_yes"), true)
	yes.name = "ReviewYes"
	yes.pressed.connect(_on_yes)
	actions.add_child(no)
	actions.add_child(yes)
	box.add_child(actions)


func _fit() -> void:
	if _fitting or _margin == null or _card == null or _center == null or _scroll == null:
		return
	_fitting = true
	var insets := UI.safe_insets(self)
	_margin.add_theme_constant_override("margin_left", int(insets.w + 12))
	_margin.add_theme_constant_override("margin_top", int(insets.x + 12))
	_margin.add_theme_constant_override("margin_right", int(insets.y + 12))
	_margin.add_theme_constant_override("margin_bottom", int(insets.z + 12))
	var width := size.x - insets.w - insets.y - 24.0
	if width < 40.0:
		_fitting = false
		return
	_card.custom_minimum_size.x = minf(400.0, width)
	var need := _card.get_combined_minimum_size().y
	_center.custom_minimum_size = Vector2(_scroll.size.x, maxf(_scroll.size.y, need))
	_fitting = false


func _on_yes() -> void:
	NativeBridge.log_event("enjoy_yes", {})
	var host := get_parent()
	queue_free()
	if host == null:
		return
	if not NativeBridge.request_review():
		NativeBridge.open_store_review()


func _on_no() -> void:
	NativeBridge.log_event("enjoy_no", {})
	var host := get_parent()
	if host == null:
		queue_free()
		return
	var form := FeedbackFormScript.new()
	form.name = "FeedbackForm"
	queue_free()
	host.add_child(form)


func _on_snooze() -> void:
	queue_free()
