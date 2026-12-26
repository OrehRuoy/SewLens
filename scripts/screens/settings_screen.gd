extends Screen
const AppInfo := preload("res://scripts/core/app_info.gd")
const FeedbackFormScript := preload("res://scripts/ui/feedback_form.gd")
## Language, text size, units and paper overrides, purchases, the intro,
## licenses, legal links and the privacy summary, in grouped sections.

const CLICKETY_URL := "https://apps.apple.com/us/app/clickety-knitting-row-counter/id6817437890"
const MORE_APPS_IOS := "https://apps.apple.com/us/developer/brock-james-hall/id6789963001"
const MORE_APPS_ANDROID := "https://play.google.com/store/apps/dev?id=6471292801536294378"
## Tests set this to true or false. Left unset, the row follows the iOS export feature.
static var ios_for_test: Variant = null


static func more_apps_url(on_ios: bool) -> String:
	return MORE_APPS_IOS if on_ios else MORE_APPS_ANDROID


func title_key() -> String:
	return "title_settings"


func shows_settings() -> bool:
	return false


func enter(_params: Dictionary) -> void:
	if not Billing.updated.is_connected(_render):
		Billing.updated.connect(_render)
	_render()


func resumed() -> void:
	_render()


func _render() -> void:
	var page := build_page()
	page.add_theme_constant_override("separation", 10)
	page.add_child(UI.section(tr("section_display")))
	var language := UI.picker_row(tr("settings_language"), "globe", _choice("LanguageOption", [
		[tr("lang_system"), ""],
		["English", "en"],
		["Deutsch", "de"],
		["Français", "fr"],
		["Español", "es"],
		["Português (Brasil)", "pt_BR"],
		["日本語", "ja"],
		["Italiano", "it"],
		["Nederlands", "nl"],
	], Profile.language_override, _on_language))
	var text_size := UI.list_row(tr("btn_large_text"), "text", "switch")
	text_size.name = "TextSizeButton"
	text_size.toggle_mode = true
	text_size.set_pressed_no_signal(Profile.large_text)
	text_size.toggled.connect(_on_text_size)
	page.add_child(UI.group([language, text_size]))

	page.add_child(_gap())
	page.add_child(UI.section(tr("section_measuring")))
	var auto_unit := tr("units_inch_long" if LocaleService.units_for(LocaleService.current_locale()) == "inch" else "units_cm_long")
	var units := UI.picker_row(tr("settings_units"), "ruler", _choice("UnitsOption", [
		[tr("fmt_automatic") % auto_unit, ""],
		[tr("units_cm_long"), "cm"],
		[tr("units_inch_long"), "inch"],
	], Profile.units_override, _on_units))
	var auto_paper := tr("paper_letter" if LocaleService.paper_for(LocaleService.current_locale()) == "Letter" else "paper_a4")
	var paper := UI.picker_row(tr("settings_paper"), "page", _choice("PaperOption", [
		[tr("fmt_automatic") % auto_paper, ""],
		[tr("paper_a4"), "A4"],
		[tr("paper_letter"), "Letter"],
	], Profile.paper_override, _on_paper))
	var size_items: Array = []
	for label in SizePresets.SIZES:
		size_items.append([label, label])
	var default_size := UI.picker_row(tr("settings_default_size"), "tag", _choice("DefaultSizeOption", size_items, Profile.size_label, _on_default_size))
	var default_fit := UI.picker_row(tr("settings_default_fit"), "tape", _choice("DefaultFitOption", [
		[tr("size_fit_women"), "women"],
		[tr("size_fit_men"), "men"],
	], Profile.size_fit, _on_default_fit))
	var exact := UI.list_row(tr("settings_exact_measurements"), "tape", "switch")
	exact.name = "ExactMeasurementsButton"
	exact.toggle_mode = true
	exact.set_pressed_no_signal(Profile.use_exact_measurements)
	exact.toggled.connect(_on_exact_measurements)
	var exact_note_margin := MarginContainer.new()
	for side in ["left", "right"]:
		exact_note_margin.add_theme_constant_override("margin_" + side, 16)
	exact_note_margin.add_theme_constant_override("margin_top", 0)
	exact_note_margin.add_theme_constant_override("margin_bottom", 12)
	var exact_note := UI.caption(tr("settings_exact_measurements_body"))
	exact_note.name = "ExactMeasurementsNote"
	exact_note_margin.add_child(exact_note)
	var exact_row := VBoxContainer.new()
	exact_row.add_theme_constant_override("separation", 0)
	exact_row.set_meta("divider_inset", 56.0)
	exact_row.add_child(exact)
	exact_row.add_child(exact_note_margin)
	var measurements := UI.list_row(tr("btn_my_measurements"), "tape")
	measurements.name = "MeasurementsButton"
	measurements.pressed.connect(func() -> void: router.go("measurements"))
	var saved := UI.list_row(tr("btn_my_patterns"), "page")
	saved.name = "MyPatternsButton"
	saved.pressed.connect(func() -> void: router.go("patterns"))
	page.add_child(UI.group([units, paper, default_size, default_fit, exact_row, measurements, saved]))

	page.add_child(_gap())
	page.add_child(UI.section(tr("section_purchases")))
	# Owners see Restore Purchases here, not an offer to buy Unlimited again.
	var patterns := UI.list_row(tr("btn_restore") if Billing.has_unlimited() else tr("btn_get_unlimited"), "star")
	patterns.name = "PatternsButton"
	patterns.pressed.connect(func() -> void: router.go("paywall", {"source": "settings"}))
	var purchase_rows: Array = [patterns]
	var status := _entitlement_text()
	if status != "":
		var note := MarginContainer.new()
		for side in ["left", "right"]:
			note.add_theme_constant_override("margin_" + side, 16)
		note.add_theme_constant_override("margin_top", 12)
		note.add_theme_constant_override("margin_bottom", 12)
		note.add_child(UI.bullet(status, "check"))
		purchase_rows.push_front(note)
	page.add_child(UI.group(purchase_rows))

	page.add_child(_gap())
	page.add_child(UI.section(tr("section_about")))
	var rate := UI.list_row(tr("btn_rate"), "star", "")
	rate.name = "RateButton"
	rate.set_meta("url", AppInfo.store_review_url(_on_ios()))
	rate.pressed.connect(_on_rate)
	var feedback := UI.list_row(tr("btn_send_feedback"), "chat")
	feedback.name = "FeedbackButton"
	feedback.pressed.connect(_on_feedback)
	var intro := UI.list_row(tr("btn_show_intro"), "replay")
	intro.name = "IntroButton"
	intro.pressed.connect(func() -> void: router.go("onboarding", {}, true))
	var licenses := UI.list_row(tr("btn_licenses"), "code")
	licenses.name = "LicensesButton"
	licenses.pressed.connect(func() -> void: router.go("licenses"))
	var privacy := UI.list_row(tr("btn_privacy_policy"), "shield", "")
	privacy.name = "PrivacyButton"
	privacy.pressed.connect(func() -> void: NativeBridge.open_url(UI.PRIVACY_URL))
	var terms := UI.list_row(tr("link_terms"), "doc", "")
	terms.name = "TermsButton"
	terms.pressed.connect(func() -> void: NativeBridge.open_url(UI.TERMS_URL))
	page.add_child(UI.group([rate, feedback, intro, licenses, privacy, terms]))
	var engine := UI.caption(tr("about_pattern_engine"))
	engine.name = "PatternEngineCredit"
	page.add_child(engine)

	page.add_child(_gap())
	page.add_child(UI.section(tr("section_also_by_me")))
	var also: Array = []
	if _on_ios():
		var clickety := UI.list_row(tr("btn_clickety"), "globe", "")
		clickety.name = "ClicketyButton"
		clickety.pressed.connect(func() -> void: NativeBridge.open_url(CLICKETY_URL))
		also.append(clickety)
	var more_url := more_apps_url(_on_ios())
	var more := UI.list_row(tr("btn_more_apps"), "globe", "")
	more.name = "MoreAppsButton"
	more.set_meta("url", more_url)
	more.pressed.connect(func() -> void: NativeBridge.open_url(more_url))
	also.append(more)
	page.add_child(UI.group(also))

	page.add_child(_gap())
	if Profile.photo_consent:
		var withdraw := UI.list_row(tr("btn_withdraw_consent"), "lock", "")
		withdraw.name = "WithdrawConsentButton"
		withdraw.pressed.connect(_withdraw_consent)
		page.add_child(UI.group([withdraw]))
		page.add_child(_gap())
	var card := UI.card()
	var heading := UI.row(12)
	heading.add_child(LineIcon.new("lock", UI.GOLD))
	var title := UI.label(tr("settings_privacy_heading"), "TitleLabel")
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	heading.add_child(title)
	card.add_child(heading)
	card.add_child(UI.caption(tr("settings_privacy_body")))
	page.add_child(UI.card_panel(card))
	var version := UI.caption(tr("fmt_version") % str(ProjectSettings.get_setting("application/config/version", "")))
	version.name = "Version"
	version.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	version.mouse_filter = Control.MOUSE_FILTER_STOP
	version.gui_input.connect(_on_version_tap)
	page.add_child(version)


func _withdraw_consent() -> void:
	Profile.withdraw_photo_consent()
	_render()


func _on_rate() -> void:
	NativeBridge.log_event("rate_tap", {})
	NativeBridge.open_url(AppInfo.store_review_url(_on_ios()))


func _on_feedback() -> void:
	if router == null or not router.is_inside_tree():
		return
	if router.get_node_or_null("FeedbackForm") != null:
		return
	var form := FeedbackFormScript.new()
	form.name = "FeedbackForm"
	router.add_child(form)


func _on_ios() -> bool:
	if ios_for_test != null:
		return bool(ios_for_test)
	return OS.has_feature("ios")


func _gap() -> Control:
	return UI.spacer(6)


func _entitlement_text() -> String:
	if Billing.has_unlimited():
		return tr("pay_status_unlimited")
	var credits := Billing.pattern_credits()
	if credits > 0:
		return tr("pay_status_credits") % credits
	return ""


func _choice(node_name: String, items: Array, selected: String, handler: Callable) -> OptionButton:
	var option := OptionButton.new()
	option.name = node_name
	option.custom_minimum_size = Vector2(0, UI.button_height() - 4.0)
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option.fit_to_longest_item = false
	option.clip_text = true
	for index in items.size():
		option.add_item(items[index][0], index)
		option.set_item_metadata(index, items[index][1])
		if items[index][1] == selected:
			option.select(index)
	option.item_selected.connect(func(index: int) -> void: handler.call(str(option.get_item_metadata(index))))
	return option


func _on_units(unit: String) -> void:
	Profile.set_units_override(unit)
	Profile.save()


func _on_paper(paper: String) -> void:
	Profile.set_paper_override(paper)
	Profile.save()


func _on_default_size(size_label: String) -> void:
	Profile.set_size_preset(Profile.size_fit, size_label)
	Profile.save()


func _on_default_fit(fit: String) -> void:
	Profile.set_size_preset(fit, Profile.size_label)
	Profile.save()


func _on_language(language: String) -> void:
	Profile.set_language(language)
	Profile.save()
	router.reload_current.call_deferred()


func _on_text_size(enabled: bool) -> void:
	Profile.set_large_text(enabled)
	Profile.save()
	router.reload_current.call_deferred()


func _on_exact_measurements(enabled: bool) -> void:
	Profile.set_use_exact_measurements(enabled)
	Profile.save()


var _version_taps := 0


func _on_version_tap(event: InputEvent) -> void:
	if not OS.is_debug_build():
		return
	if event is InputEventMouseButton and event.pressed:
		_version_taps += 1
		if _version_taps >= 5:
			NativeBridge.test_crash()
