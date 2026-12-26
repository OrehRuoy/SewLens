extends GutTest
## The purchase screen is reachable from home, the draft limit and Settings,
## shows a placeholder until the store price arrives, and offers a retry when it fails.

const Fixture := preload("res://test/support/screen_fixture.gd")
const Overflow := preload("res://test/support/overflow_check.gd")


class PriceStore:
	extends RefCounted
	var ok := true

	func load_prices() -> Dictionary:
		if not ok:
			return {"ok": false, "error": "unavailable"}
		return {"ok": true, "prices": {
			"orehruoy.sewlens.credit": "R$ 14,90",
			"orehruoy.sewlens.pack3": "R$ 34,90",
			"orehruoy.sewlens.pack5": "R$ 49,90",
			"orehruoy.sewlens.unlimited": "R$ 119,90",
		}}

	func purchase(_product_id: String) -> Dictionary:
		return {"ok": false, "error": "cancelled"}

	func restore() -> Dictionary:
		return {"ok": true, "receipts": []}

	func finish(_transaction_id: String) -> void:
		pass


var store: PriceStore


func before_each() -> void:
	store = PriceStore.new()
	Billing.store = store
	Billing.prices = {}
	Billing.price_state = "idle"
	Billing.credits = 0
	Billing.unlimited = false
	Fixture.prepare_profile()
	TranslationServer.set_locale("en")


func after_each() -> void:
	var pending := NativeBridge._pending_action == "billing"
	NativeBridge.hold_billing_for_test = false
	if pending:
		NativeBridge._finish_billing({"status": "error", "message": "test ended"})
		await get_tree().create_timer(0.15).timeout
	Billing.prices = {}
	Billing.price_state = "idle"
	Billing.price_diagnostic = ""
	Billing.show_price_diagnostic = true
	Billing.store = Billing.get_node_or_null("NativeStore")
	Fixture.use_locale("")
	Fixture.set_expanded(false)
	Fixture.restore_profile()


func test_prices_fill_in_from_the_store() -> void:
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	await _frames(2)
	assert_eq((main.find_child("CreditPrice", true, false) as Label).text, "R$ 14,90")
	assert_eq((main.find_child("Pack3Price", true, false) as Label).text, "R$ 34,90")
	assert_eq((main.find_child("Pack5Price", true, false) as Label).text, "R$ 49,90")
	assert_eq((main.find_child("UnlimitedPrice", true, false) as Label).text, "R$ 119,90")
	assert_false((main.find_child("BuyCredit", true, false) as Button).disabled)
	assert_false((main.find_child("BuyPack3", true, false) as Button).disabled)
	assert_false((main.find_child("BuyPack5", true, false) as Button).disabled)
	assert_false((main.find_child("PricesFailed", true, false) as Control).visible)
	assert_has(Fixture.visible_texts(main), "Pay once. No subscription.")
	main.queue_free()


func test_a_parsed_ios_result_fills_both_prices_and_enables_buy() -> void:
	NativeBridge.hold_billing_for_test = true
	Billing.store = Billing.get_node_or_null("NativeStore")
	Billing.prices = {}
	Billing.price_state = "idle"
	Billing.price_diagnostic = ""
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	await _frames(1)
	assert_eq(Billing.price_state, "loading")
	var started := Time.get_ticks_msec()
	NativeBridge._finish_billing({
		"status": "ok",
		"stage": "parsed",
		"platform": "ios",
		"responseCode": "0",
		"message": "",
		"productCount": 4,
		"bundleId": "com.sewlens.app",
		"productIds": [],
		"invalidProductIds": [],
		"validProductIds": ["orehruoy.sewlens.credit", "orehruoy.sewlens.pack3", "orehruoy.sewlens.pack5", "orehruoy.sewlens.unlimited"],
		"prices": {
			"orehruoy.sewlens.credit": "$4.99",
			"orehruoy.sewlens.pack3": "$11.99",
			"orehruoy.sewlens.pack5": "$16.99",
			"orehruoy.sewlens.unlimited": "$39.99",
		},
	})
	await get_tree().create_timer(0.3).timeout
	assert_lt(Time.get_ticks_msec() - started, 2000)
	assert_eq(Billing.price_state, "ready")
	assert_eq((main.find_child("CreditPrice", true, false) as Label).text, "$4.99")
	assert_eq((main.find_child("Pack3Price", true, false) as Label).text, "$11.99")
	assert_eq((main.find_child("Pack5Price", true, false) as Label).text, "$16.99")
	assert_eq((main.find_child("UnlimitedPrice", true, false) as Label).text, "$39.99")
	assert_false((main.find_child("BuyCredit", true, false) as Button).disabled)
	assert_false((main.find_child("BuyPack3", true, false) as Button).disabled)
	assert_false((main.find_child("BuyPack5", true, false) as Button).disabled)
	assert_false((main.find_child("BuyUnlimited", true, false) as Button).disabled)
	assert_false((main.find_child("PricesFailed", true, false) as Control).visible)
	assert_false(Billing.price_diagnostic.contains("timeout"))
	main.queue_free()


func test_the_price_diagnostic_is_hidden_outside_a_debug_build() -> void:
	var line := "android · plugin_missing"
	assert_false(Billing.price_diagnostic_allowed(false, true, "failed", line, false))
	assert_false(Billing.price_diagnostic_allowed(false, true, "loading", line, true))
	assert_false(Billing.price_diagnostic_allowed(false, false, "failed", line, false))
	assert_true(Billing.price_diagnostic_allowed(true, true, "failed", line, false))
	assert_true(Billing.price_diagnostic_allowed(true, true, "loading", line, true))
	assert_false(Billing.price_diagnostic_allowed(true, false, "failed", line, false))
	assert_false(Billing.price_diagnostic_allowed(true, true, "ready", line, false))
	assert_false(Billing.price_diagnostic_allowed(true, true, "failed", "", false))
	store.ok = false
	Billing.show_price_diagnostic = true
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	await _frames(2)
	var detail := main.find_child("PriceDiagnostic", true, false) as Label
	var copy := main.find_child("PriceDiagnosticCopy", true, false) as Button
	var expected: bool = Billing.price_diagnostic_allowed(OS.is_debug_build(), true, Billing.price_state, Billing.price_diagnostic, false)
	assert_eq(detail.visible, expected)
	assert_eq(copy.visible, expected)
	assert_false(Billing.price_diagnostic_allowed(false, true, Billing.price_state, Billing.price_diagnostic, false))
	assert_ne(Billing.price_diagnostic, "")
	main.queue_free()


func test_a_store_failure_shows_a_retry_and_no_price() -> void:
	store.ok = false
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	await _frames(2)
	assert_eq(Billing.price_state, "failed")
	assert_true((main.find_child("PricesFailed", true, false) as Control).visible)
	assert_has(Fixture.visible_texts(main), "Prices unavailable, tap to retry")
	var detail := main.find_child("PriceDiagnostic", true, false) as Label
	assert_true(detail.visible)
	assert_true(detail.text.contains("invalid: orehruoy.sewlens.credit"))
	assert_true((main.find_child("PriceDiagnosticCopy", true, false) as Button).visible)
	Billing.show_price_diagnostic = false
	Billing.updated.emit()
	assert_false(detail.visible)
	Billing.show_price_diagnostic = true
	Billing.updated.emit()
	assert_true(detail.visible)
	assert_eq((main.find_child("CreditPrice", true, false) as Label).text, "—")
	assert_true((main.find_child("BuyUnlimited", true, false) as Button).disabled)
	store.ok = true
	(main.find_child("PricesRetry", true, false) as Button).pressed.emit()
	await _frames(2)
	assert_eq(Billing.price_state, "ready")
	assert_false((main.find_child("PricesFailed", true, false) as Control).visible)
	main.queue_free()


func test_drags_scroll_past_buttons_and_sliders() -> void:
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	var paywall: Screen = main.current()
	var scroll := paywall.get_child(0) as ScrollContainer
	assert_eq(scroll.scroll_deadzone, Screen.DRAG_DEADZONE)
	assert_eq((paywall.find_child("BuyCredit", true, false) as Button).mouse_filter, Control.MOUSE_FILTER_PASS)
	var labels: Array = paywall.find_children("*", "Label", true, false)
	assert_gt(labels.size(), 0)
	assert_eq((labels[0] as Control).mouse_filter, Control.MOUSE_FILTER_IGNORE)
	main.queue_free()
	main = Fixture.make_main(self)
	Fixture.open(main, ["result", {}])
	var sliders := main.find_children("*", "HSlider", true, false)
	assert_gt(sliders.size(), 0)
	assert_eq((sliders[0] as HSlider).mouse_filter, Control.MOUSE_FILTER_PASS)
	main.queue_free()
	main = Fixture.make_main(self)
	Fixture.open(main, ["measure", {"keys": ["chest"], "then": "back"}])
	assert_eq((main.find_child("ValueInput", true, false) as LineEdit).mouse_filter, Control.MOUSE_FILTER_STOP)
	main.queue_free()


func test_the_paywall_has_restore_and_legal_links() -> void:
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	await _frames(2)
	assert_true((main.find_child("RestoreButton", true, false) as Button).is_visible_in_tree())
	assert_true((main.find_child("TermsLink", true, false) as Button).is_visible_in_tree())
	assert_true((main.find_child("PrivacyLink", true, false) as Button).is_visible_in_tree())
	main.queue_free()


func test_home_points_to_the_options_after_the_free_pattern() -> void:
	var main := Fixture.make_main(self)
	Fixture.open(main, ["home", {}])
	assert_null(main.find_child("PatternsCard", true, false))
	assert_eq((main.find_child("PatternsLeft", true, false) as Label).text, "1 free pattern left")
	assert_null(main.find_child("SeeOptionsButton", true, false))
	Profile.successful_patterns = 1
	Fixture.open(main, ["home", {}])
	var options := main.find_child("SeeOptionsButton", true, false) as Button
	assert_eq(options.text, "Buy more patterns")
	options.pressed.emit()
	assert_eq(main.current().name, "paywall")
	assert_eq(str(main.current().params.get("source", "")), "home")
	main.queue_free()


func test_a_known_credit_hides_the_home_card_until_it_is_used() -> void:
	Profile.successful_patterns = 1
	Profile.remember_entitlement(1, false)
	assert_false(Profile.needs_patterns())
	Profile.note_successful_pattern()
	assert_true(Profile.needs_patterns())
	Profile.remember_entitlement(0, true)
	assert_false(Profile.needs_patterns())


func test_settings_opens_the_purchase_screen() -> void:
	var main := Fixture.make_main(self)
	Fixture.open(main, ["settings", {}])
	(main.find_child("PatternsButton", true, false) as Button).pressed.emit()
	assert_eq(main.current().name, "paywall")
	assert_eq(str(main.current().params.get("source", "")), "settings")
	main.queue_free()


func test_home_shows_patterns_left_for_zero_one_many_and_unlimited() -> void:
	Profile.successful_patterns = 0
	Profile.known_credits = 0
	Billing.credits = 0
	assert_eq(Profile.patterns_left(), 1)
	var main := Fixture.make_main(self)
	Fixture.open(main, ["home", {}])
	assert_eq(_left_text(main), "1 free pattern left")
	assert_null(main.find_child("BuyMoreButton", true, false))
	Profile.successful_patterns = 1
	Billing.updated.emit()
	await _frames(2)
	assert_eq(Profile.patterns_left(), 0)
	assert_eq(_left_text(main), "0 patterns left")
	assert_not_null(main.find_child("PatternsCard", true, false))
	assert_null(main.find_child("BuyMoreButton", true, false))
	Profile.known_credits = 1
	Billing.credits = 1
	Billing.updated.emit()
	await _frames(2)
	assert_eq(Profile.patterns_left(), 1)
	assert_eq(_left_text(main), "1 pattern left")
	assert_null(main.find_child("PatternsCard", true, false))
	var buy := main.find_child("BuyMoreButton", true, false) as Button
	assert_eq(buy.text, "Buy more patterns")
	buy.pressed.emit()
	assert_eq(str(main.current().params.get("source", "")), "home")
	main.back()
	await _frames(2)
	Profile.known_credits = 4
	Billing.credits = 4
	Billing.updated.emit()
	await _frames(2)
	assert_eq(Profile.patterns_left(), 4)
	assert_eq(_left_text(main), "4 patterns left")
	assert_not_null(main.find_child("BuyMoreButton", true, false))
	Profile.known_unlimited = true
	Billing.unlimited = true
	Billing.updated.emit()
	await _frames(2)
	assert_null(main.find_child("PatternsLeft", true, false))
	assert_null(main.find_child("PatternsCard", true, false))
	assert_null(main.find_child("BuyMoreButton", true, false))
	main.queue_free()


func test_purchase_prompt_shows_once_and_persists() -> void:
	var main := Fixture.make_main(self)
	await _finish_on_home(main)
	assert_eq(Profile.successful_patterns, 1)
	assert_true(Profile.should_prompt_purchase())
	assert_eq(main.current().name, "draft")
	main.back()
	assert_true(Profile.purchase_prompt_shown)
	assert_false(Profile.should_prompt_purchase())
	assert_eq(main.screen_names(), ["home", "paywall"])
	assert_eq(str(main.current().params.get("source", "")), "post_free")
	var saved = JSON.parse_string(FileAccess.get_file_as_string(Profile.path))
	assert_eq(bool(saved["purchasePromptShown"]), true)
	Profile.load_profile()
	assert_true(Profile.purchase_prompt_shown)
	assert_eq(Profile.successful_patterns, 1)
	await _finish_on_home(main)
	(main.find_child("NewPatternButton", true, false) as Button).pressed.emit()
	assert_eq(main.screen_names(), ["home"])
	assert_true(Profile.purchase_prompt_shown)
	main.queue_free()


func test_no_purchase_prompt_while_drafting_or_with_review_up() -> void:
	var main := Fixture.make_main(self)
	Fixture.open(main, ["home", {}])
	main.session = Fixture.session()
	main.session.erase("draft")
	main.session.fit_adjustment = true
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	main.go("draft", {"autostart": true})
	await _frames(6)
	assert_eq(Profile.successful_patterns, 0, "a fit redraft does not count")
	(main.find_child("NewPatternButton", true, false) as Button).pressed.emit()
	assert_false(Profile.purchase_prompt_shown)
	assert_eq(main.screen_names(), ["home"])
	await _finish_on_home(main)
	var drafting: Screen = main.current()
	drafting._busy = true
	main.back()
	assert_false(Profile.purchase_prompt_shown)
	assert_eq(main.screen_names(), ["home"])
	await _finish_on_home(main)
	NativeBridge.review_blocked = false
	Profile.review_version = ""
	Profile.review_asked_at = 0
	NativeBridge.note_pattern_export("print", "ok")
	assert_null(main.find_child("ReviewCard", true, false))
	var form := Node.new()
	form.name = "FeedbackForm"
	main.add_child(form)
	main.back()
	assert_false(Profile.purchase_prompt_shown)
	assert_eq(main.screen_names(), ["home"])
	form.free()
	await _finish_on_home(main)
	main.session.awaiting_purchase = true
	main.back()
	assert_false(Profile.purchase_prompt_shown)
	assert_eq(main.current().name, "home")
	main.queue_free()


func test_home_fits_in_german_with_larger_text() -> void:
	Fixture.use_locale("de")
	Fixture.set_expanded(true)
	Profile.large_text = true
	var main := Fixture.make_main(self)
	main.simulate_insets(Vector4(59, 0, 34, 0))
	for state in ["free", "zero", "one", "many", "unlimited"]:
		_set_balance(state)
		Fixture.open(main, ["home", {}])
		await _frames(4)
		assert_eq(Overflow.find(main, Fixture.screen_rect()), [], state)
		if state == "unlimited":
			assert_null(main.find_child("PatternsLeft", true, false))
		elif state == "free":
			assert_eq(_left_text(main), tr("home_left_free"))
		elif state == "zero":
			assert_eq(_left_text(main), tr("home_left_zero"))
			assert_eq((main.find_child("SeeOptionsButton", true, false) as Button).text, tr("btn_buy_more"))
		elif state == "one":
			assert_eq(_left_text(main), tr("home_left_one"))
		else:
			assert_eq(_left_text(main), tr("home_left_many") % 4)
	main.queue_free()
	Fixture.set_expanded(false)
	Fixture.use_locale("")
	Profile.large_text = false


func test_the_larger_text_switch_saves_the_setting() -> void:
	var main := Fixture.make_main(self)
	Fixture.open(main, ["settings", {}])
	var toggle := main.find_child("TextSizeButton", true, false) as Button
	assert_false(toggle.button_pressed)
	toggle.button_pressed = true
	await _frames(2)
	assert_true(Profile.large_text)
	Profile.large_text = false
	main.apply_text_size()
	main.queue_free()


func test_all_22_pattern_previews_load_and_display() -> void:
	var names := DesignCatalog.design_names()
	assert_eq(names.size(), 22)
	assert_null(DesignCatalog.preview_texture(""))
	assert_null(DesignCatalog.preview_texture("does-not-exist"))
	for design in names:
		var tex := DesignCatalog.preview_texture(design)
		assert_not_null(tex, "preview missing for %s" % design)
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	Fixture.open(main, ["designs", {}])
	await _frames(2)
	for design in names:
		var row := main.find_child("Design_" + design, true, false) as Button
		assert_not_null(row, design)
		var rect := row.find_child("Preview", true, false) as TextureRect
		assert_not_null(rect, "Design_%s missing Preview" % design)
		assert_eq(rect.texture, DesignCatalog.preview_texture(design), design)
		assert_eq(rect.mouse_filter, Control.MOUSE_FILTER_IGNORE, design)
	# Result screen displays finished-garment preview, caption, and updates on change.
	main.session = Fixture.session()
	main.go("result", {}, true)
	await _frames(2)
	var res_preview := main.find_child("DesignPreview", true, false) as TextureRect
	var res_caption := main.find_child("DesignPreviewCaption", true, false) as Label
	assert_not_null(res_preview)
	assert_not_null(res_caption)
	assert_eq(res_preview.texture, DesignCatalog.preview_texture("aaron"))
	assert_eq(res_caption.text, "Finished garment example")
	assert_eq(res_preview.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	main.go("designs")
	(main.find_child("Design_sasha", true, false) as Button).pressed.emit()
	await _frames(2)
	res_preview = main.find_child("DesignPreview", true, false) as TextureRect
	assert_eq(res_preview.texture, DesignCatalog.preview_texture("sasha"))
	# Saved patterns screen displays thumbnail.
	var prev_dir := PatternLibrary.directory
	var test_dir := "user://test_preview_patterns"
	DirAccess.make_dir_recursive_absolute(test_dir)
	PatternLibrary.directory = test_dir
	var pdf := test_dir.path_join("SewLens-hugo-20261226-120000.pdf")
	var file := FileAccess.open(pdf, FileAccess.WRITE)
	file.store_string("%PDF-1.4 preview")
	file.close()
	PatternLibrary.write_meta(pdf, {"design": "hugo", "date": "2026-12-26 12:00:00", "paper": "A4", "summary": ""})
	Fixture.use_locale("de")
	Fixture.set_expanded(true)
	Fixture.set_large_text(main, true)
	main.go("patterns", {}, true)
	await _frames(4)
	var pat_preview := main.find_child("PatternPreview", true, false) as TextureRect
	assert_not_null(pat_preview)
	assert_eq(pat_preview.texture, DesignCatalog.preview_texture("hugo"))
	assert_eq(Overflow.find(main, Fixture.screen_rect()), [], "patterns de 130% large text")
	# Measure screen (then == draft) fits in German 130% large text.
	main.session = Fixture.session()
	main.go("measure", {"keys": ["chest", "waist"], "then": "draft"}, true)
	await _frames(4)
	assert_eq(Overflow.find(main, Fixture.screen_rect()), [], "measure draft de 130% large text")
	PatternLibrary.remove(pdf)
	PatternLibrary.directory = prev_dir
	Fixture.set_expanded(false)
	Fixture.use_locale("")
	Profile.large_text = false
	main.queue_free()


func _left_text(main: Node) -> String:
	return (main.find_child("PatternsLeft", true, false) as Label).text


func _set_balance(state: String) -> void:
	Profile.successful_patterns = 0
	Profile.known_credits = 0
	Profile.known_unlimited = false
	Billing.credits = 0
	Billing.unlimited = false
	match state:
		"zero":
			Profile.successful_patterns = 1
		"one":
			Profile.successful_patterns = 1
			Profile.known_credits = 1
			Billing.credits = 1
		"many":
			Profile.successful_patterns = 1
			Profile.known_credits = 4
			Billing.credits = 4
		"unlimited":
			Profile.successful_patterns = 2
			Profile.known_unlimited = true
			Billing.unlimited = true


func _finish_on_home(main: Control) -> void:
	await _frames(2)
	Fixture.open(main, ["home", {}])
	main.session = Fixture.session()
	main.session.erase("draft")
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	main.go("draft", {"autostart": true})
	await _frames(6)


func _frames(count: int) -> void:
	for _index in count:
		await get_tree().process_frame
