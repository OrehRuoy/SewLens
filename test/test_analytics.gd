extends GutTest
## Funnel events carry a locale, a language change redraws the screen,
## and the store review follows the first successful print, share, or save.

const Fixture := preload("res://test/support/screen_fixture.gd")
const MockTransport := preload("res://test/support/mock_transport.gd")
const AppInfo := preload("res://scripts/core/app_info.gd")
const FeedbackForm := preload("res://scripts/ui/feedback_form.gd")
const Overflow := preload("res://test/support/overflow_check.gd")


## A Godot 4 JNISingleton: Java methods are visible only to has_java_method.
class JavaOnlyPlugin:
	extends Object
	signal billing_finished(payload: String)

	func has_java_method(method_name: String) -> bool:
		return method_name == "queryProducts"


func before_each() -> void:
	NativeBridge.events.clear()
	Billing._logged_billing_stages = {}
	Fixture.prepare_profile()
	Billing.credits = 0
	Billing.unlimited = false
	Profile.successful_patterns = 0
	Profile.set_language("")
	Profile.set_large_text(false)
	TranslationServer.set_locale("en")


func after_each() -> void:
	Profile.set_language("")
	Profile.set_large_text(false)
	TranslationServer.set_locale("en")
	load("res://scripts/screens/settings_screen.gd").ios_for_test = null
	NativeBridge.android_for_test = null
	NativeBridge.review_available_for_test = null
	NativeBridge._review_pending = false
	NativeBridge.export_counts_for_review = true
	FeedbackForm.deliver_for_test = Callable()
	Fixture.restore_profile()


func test_funnel_events_include_locale() -> void:
	var main := Fixture.make_main(self)
	main.go("onboarding", {}, true)
	(main.find_child("SkipButton", true, false) as Button).pressed.emit()
	_assert_event("onboarding_done")
	main.session = Fixture.session()
	main.go("measure", {"keys": ["chest"], "then": "back"})
	(main.current().find_child("NextButton", true, false) as Button).pressed.emit()
	_assert_event("measure_done")
	_assert_no_event("pattern_started")
	main.go("home", {}, true)
	Profile.photo_consent = true
	(main.find_child("SampleButton", true, false) as Button).pressed.emit()
	_assert_event("photo_submitted", {"source": "sample"})
	_assert_event("pattern_started")
	var api := ApiClient.new()
	var transport := MockTransport.new()
	api.transport = transport
	api.install_path = "user://test_analytics_install"
	add_child_autofree(api)
	transport.queue_result({"design": "aaron", "designName": "Aaron", "options": {}, "locale": "en", "latency_ms": 4})
	var picked: Dictionary = await api.pick_design(PackedByteArray([1]), "image/jpeg")
	assert_true(picked.ok)
	_assert_event("pick_design", {"design": "aaron"})
	main.session = Fixture.session()
	main.session.erase("draft")
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": [], "latency_ms": 5})
	main.go("draft", {"autostart": true}, true)
	await _frames(6)
	_assert_event("pattern_drafted", {"design": "aaron"})
	main.session = Fixture.session()
	main.go("fit", {}, true)
	(main.find_child("Fit_chest_tight", true, false) as Button).pressed.emit()
	_assert_event("fit_feedback", {"complaint": "chest_tight"})
	main.queue_free()


func test_a_purchase_event_includes_the_product() -> void:
	var store := _Store.new()
	store.purchase_result = {"ok": true, "productId": "orehruoy.sewlens.credit", "transactionId": "tx-1"}
	Billing.store = store
	var api := ApiClient.new()
	var transport := MockTransport.new()
	api.transport = transport
	api.install_path = "user://test_analytics_install"
	add_child_autofree(api)
	transport.queue_result({"patternCount": 1, "credits": 1, "unlimited": false})
	var result: Dictionary = await Billing.buy("orehruoy.sewlens.credit", api)
	assert_true(result.ok)
	_assert_event("purchase_granted", {"product": "orehruoy.sewlens.credit", "product_id": "orehruoy.sewlens.credit"})
	_assert_event("purchase", {"product": "orehruoy.sewlens.credit", "product_id": "orehruoy.sewlens.credit"})
	NativeBridge.review_blocked = false
	NativeBridge.review_requests = 0
	Profile.review_version = ""
	Profile.review_asked_at = 0
	transport.queue_error("INVALID_ARGUMENT", "Play verification is not configured", 400)
	var failed: Dictionary = await Billing.buy("orehruoy.sewlens.credit", api)
	assert_false(failed.ok)
	_assert_event("purchase_grant_failed", {"product": "orehruoy.sewlens.credit", "product_id": "orehruoy.sewlens.credit", "error": "Play verification is not configured"})
	assert_true(NativeBridge.review_blocked, "a failed verify blocks review for the session")
	NativeBridge.note_pattern_export("save", "ok")
	assert_eq(NativeBridge.review_requests, 0)
	Billing.store = Billing.get_node_or_null("NativeStore")


func test_paywall_and_billing_errors_are_logged() -> void:
	var store := _Store.new()
	Billing.store = store
	Billing.prices = {}
	Billing.price_state = "idle"
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	await _frames(2)
	_assert_event("paywall_shown")
	_assert_event("shop_opened")
	_assert_event("billing_error", {
		"platform": Billing._store_platform(),
		"response_code": "unavailable",
		"message": "",
		"product_ids": "orehruoy.sewlens.credit,orehruoy.sewlens.pack3,orehruoy.sewlens.pack5,orehruoy.sewlens.unlimited",
	})
	main.queue_free()
	Billing.prices = {}
	Billing.price_state = "idle"
	Billing.price_diagnostic = ""
	Billing.store = Billing.get_node_or_null("NativeStore")


func test_zero_products_logs_billing_error_and_shows_the_store_text() -> void:
	var store := _Store.new()
	store.load_result = {
		"ok": true,
		"prices": {},
		"stage": "query",
		"platform": "ios",
		"responseCode": "0",
		"message": "0 products, invalid: orehruoy.sewlens.credit, orehruoy.sewlens.unlimited",
		"productCount": 0,
		"invalidProductIds": ["orehruoy.sewlens.credit", "orehruoy.sewlens.unlimited"],
		"validProductIds": [],
		"bundleId": "com.sewlens.app",
	}
	Billing.store = store
	Billing.prices = {}
	Billing.price_state = "idle"
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	await _frames(2)
	assert_eq(Billing.price_state, "failed")
	var detail := main.find_child("PriceDiagnostic", true, false) as Label
	assert_true(detail.visible)
	assert_true(detail.text.contains("0 products, invalid: orehruoy.sewlens.credit, orehruoy.sewlens.unlimited"))
	assert_true(detail.text.contains("bundle: com.sewlens.app"))
	_assert_event("billing_error", {
		"platform": "ios",
		"stage": "query",
		"response_code": "0",
		"invalid_ids": "orehruoy.sewlens.credit,orehruoy.sewlens.unlimited",
		"message": "0 products, invalid: orehruoy.sewlens.credit, orehruoy.sewlens.unlimited",
		"product_count": 0,
		"bundle_id": "com.sewlens.app",
	})
	main.queue_free()
	Billing.prices = {}
	Billing.price_state = "idle"
	Billing.price_diagnostic = ""
	Billing.store = Billing.get_node_or_null("NativeStore")


func test_a_timeout_reports_the_last_billing_stage() -> void:
	NativeBridge.events.clear()
	var loaded := Billing.timeout_result("products", {"stage": "connecting", "platform": "android", "message": "calling startConnection"})
	assert_eq(loaded["stage"], "connecting")
	assert_eq(loaded["message"], "setup timeout, onBillingSetupFinished never called")
	var line := Billing.diagnostic_line(loaded)
	assert_true(line.begins_with("android · connecting · timeout"))
	assert_true(line.contains("setup timeout, onBillingSetupFinished never called"))
	var counted := Billing.timeout_result("products", {"stage": "connecting", "platform": "android", "message": "startConnection services=2"})
	assert_eq(counted["message"], "setup timeout, onBillingSetupFinished never called (services=2)")
	assert_true(Billing.diagnostic_line(counted).contains("services=2"))
	var missing := {
		"ok": false,
		"stage": "plugin_missing",
		"platform": "android",
		"responseCode": "plugin_missing",
		"message": "SewLensNative singleton is not loaded",
		"productIds": ["orehruoy.sewlens.credit", "orehruoy.sewlens.unlimited"],
		"productCount": 0,
	}
	assert_true(Billing.diagnostic_line(missing).contains("plugin_missing"))
	var probe := Node.new()
	var listed := NativeBridge.missing_plugin_method(probe, "queryProducts")
	assert_true(listed.begins_with("SewLensNative has no queryProducts method. methods:"))
	assert_true(listed.contains("get_class"))
	probe.free()
	Billing._log_billing_error(missing)
	_assert_event("billing_error", {
		"platform": "android",
		"stage": "plugin_missing",
		"response_code": "plugin_missing",
		"message": "SewLensNative singleton is not loaded",
	})


func test_a_java_singleton_passes_the_plugin_check() -> void:
	var fake := JavaOnlyPlugin.new()
	assert_false(fake.has_method("queryProducts"))
	assert_true(fake.has_java_method("queryProducts"))
	var previous: Object = NativeBridge._android
	NativeBridge._android = fake
	var result := NativeBridge.android_billing_plugin()
	if fake.is_connected("billing_finished", NativeBridge._on_android_billing):
		fake.disconnect("billing_finished", NativeBridge._on_android_billing)
	NativeBridge._android = previous
	assert_eq(result, "ok")
	fake.free()


func test_an_ios_timeout_names_the_storekit_stage() -> void:
	var loaded := Billing.timeout_result("products", {"stage": "requesting", "platform": "ios", "message": "Product.products", "bundleId": "com.sewlens.app"})
	assert_eq(loaded["stage"], "requesting")
	assert_eq(loaded["message"], "StoreKit Product.products did not return")
	var line := Billing.diagnostic_line(loaded)
	assert_true(line.begins_with("ios · requesting"))
	assert_true(line.contains("StoreKit Product.products did not return"))
	assert_true(line.contains("bundle: com.sewlens.app"))
	var missing := Billing.timeout_result("products", {"stage": "native_missing", "platform": "ios", "message": "waiting for SewLensStore"})
	assert_eq(missing["message"], "SewLensStore poller never started")
	assert_eq(missing["responseCode"], "native_missing")


func test_language_switch_rerenders_the_open_screen() -> void:
	var main := Fixture.make_main(self)
	Fixture.open(main, ["home", {}])
	Profile.set_language("de")
	main.reload_current()
	await get_tree().process_frame
	var texts := Fixture.visible_texts(main)
	assert_has(texts, "Schnittmuster erstellen")
	for text in texts:
		assert_eq(Fixture.looks_like_key(text), false, text)
	main.queue_free()


func test_review_follows_a_successful_export_not_the_pattern_count() -> void:
	NativeBridge.review_requests = 0
	NativeBridge.review_blocked = false
	NativeBridge.review_available_for_test = true
	NativeBridge._review_pending = false
	NativeBridge.opened_urls.clear()
	Profile.review_version = ""
	Profile.review_asked_at = 0
	Profile.successful_patterns = 0
	NativeBridge.events.clear()
	NativeBridge.note_pattern_export("share", "opened")
	NativeBridge.note_pattern_export("print", "started")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 0, "opening a chooser or print dialog does not ask")
	assert_eq(_event_count("review_prompt_requested"), 0)
	NativeBridge.note_pattern_export("print", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 1, "the free pattern's first print requests native review directly")
	assert_eq(Profile.successful_patterns, 0, "the ask does not depend on the pattern count")
	_assert_event("review_prompt_requested", {"source": "print", "platform": NativeBridge.analytics_platform()})
	assert_eq(_event_count("review_prompt_requested"), 1)
	assert_eq(NativeBridge.opened_urls.size(), 0, "automatic prompt never opens external store")
	NativeBridge.note_pattern_export("share", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 1, "once per app version")
	assert_eq(_event_count("review_prompt_requested"), 1)
	NativeBridge.review_blocked = false
	Profile.review_version = "1.0.19"
	Profile.review_asked_at = int(Time.get_unix_time_from_system()) - 10 * 86400
	NativeBridge.note_pattern_export("print", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 1, "30 days have not passed")
	Profile.review_asked_at = int(Time.get_unix_time_from_system()) - 40 * 86400
	NativeBridge.events.clear()
	NativeBridge.note_pattern_export("save", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 2, "a later version can ask after 30 days")
	_assert_event("review_prompt_requested", {"source": "save", "platform": NativeBridge.analytics_platform()})
	assert_eq(_event_count("review_prompt_requested"), 1)
	NativeBridge.review_blocked = false
	Profile.review_version = ""
	Profile.review_asked_at = 0
	NativeBridge.note_pattern_export("share", "cancelled")
	NativeBridge.note_pattern_export("print", "cancelled")
	NativeBridge.note_pattern_export("save", "cancelled")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 2, "a cancel does not ask")
	NativeBridge.note_pattern_export("share", "error")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 2)
	assert_true(NativeBridge.review_blocked)
	NativeBridge.note_pattern_export("print", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 2, "an error blocks the rest of the session")
	NativeBridge.review_blocked = false
	Profile.review_version = ""
	Profile.review_asked_at = 0
	Billing._logged_billing_stages = {}
	Billing._log_billing_error({"stage": "query", "status": "error", "message": "down"})
	NativeBridge.note_pattern_export("print", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 2, "a billing error blocks the session")
	NativeBridge.review_blocked = false
	Billing._log_billing_error({"status": "cancelled", "stage": "purchase"})
	assert_false(NativeBridge.review_blocked, "dismissing the store sheet is not a failure")
	NativeBridge.block_review()
	NativeBridge.note_pattern_export("save", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 2, "a purchase or restore blocks the session")
	# Unavailable native review skips request and analytics, with no external store fallback.
	NativeBridge.review_blocked = false
	NativeBridge.review_available_for_test = false
	Profile.review_version = ""
	Profile.review_asked_at = 0
	NativeBridge.events.clear()
	NativeBridge.opened_urls.clear()
	NativeBridge.note_pattern_export("save", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 2)
	assert_eq(_event_count("review_prompt_requested"), 0)
	assert_eq(NativeBridge.opened_urls.size(), 0)
	assert_eq(Profile.review_version, "")
	# iOS review failure/timeout fails silently without opening the external store.
	NativeBridge._ios_action = "review"
	NativeBridge._pending_action = "review"
	NativeBridge._fail_ios_request()
	assert_eq(NativeBridge.opened_urls.size(), 0)
	# No Enjoying SewLens? card ever appears after drafting or export.
	NativeBridge.review_available_for_test = true
	NativeBridge.review_blocked = false
	Profile.review_version = ""
	Profile.review_asked_at = 0
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.session.erase("draft")
	var draft := {"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []}
	main.api.transport.queue_result(draft)
	main.api.transport.queue_result(draft)
	main.go("draft", {"autostart": true}, true)
	await _frames(6)
	assert_null(main.find_child("ReviewCard", true, false))
	var screen: Screen = main.current()
	screen._start()
	await _frames(6)
	assert_null(main.find_child("ReviewCard", true, false))
	assert_eq(Profile.successful_patterns, 2)
	assert_does_not_have(Fixture.visible_texts(main), "Enjoying SewLens?")
	NativeBridge.events.clear()
	NativeBridge.opened_urls.clear()
	NativeBridge.note_pattern_export("share", "ok")
	await _frames(3)
	assert_null(main.find_child("ReviewCard", true, false))
	assert_does_not_have(Fixture.visible_texts(main), "Enjoying SewLens?")
	assert_eq(NativeBridge.review_requests, 3)
	_assert_event("review_prompt_requested", {"source": "share", "platform": NativeBridge.analytics_platform()})
	assert_eq(_event_count("review_prompt_requested"), 1)
	assert_eq(NativeBridge.opened_urls.size(), 0)
	main.queue_free()


func test_android_share_and_print_never_ask() -> void:
	NativeBridge.android_for_test = true
	NativeBridge.review_available_for_test = true
	NativeBridge._review_pending = false
	NativeBridge.review_requests = 0
	NativeBridge.review_blocked = false
	NativeBridge.events.clear()
	Profile.review_version = ""
	Profile.review_asked_at = 0
	NativeBridge.note_pattern_export("share", "opened")
	NativeBridge.note_pattern_export("share", "ok")
	NativeBridge.note_pattern_export("print", "started")
	NativeBridge.note_pattern_export("print", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 0, "android share and print cannot be confirmed")
	assert_eq(_event_count("review_prompt_requested"), 0)
	assert_eq(Profile.review_version, "")
	NativeBridge.note_pattern_export("save", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 1, "a confirmed save still asks")
	_assert_event("review_prompt_requested", {"source": "save", "platform": NativeBridge.analytics_platform()})
	NativeBridge.android_for_test = null


func test_a_fit_redraft_does_not_count_toward_review() -> void:
	NativeBridge.review_requests = 0
	NativeBridge.review_available_for_test = true
	NativeBridge._review_pending = false
	NativeBridge.review_blocked = false
	NativeBridge.events.clear()
	Profile.review_version = ""
	Profile.review_asked_at = 0
	Profile.successful_patterns = 0
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.session.erase("draft")
	main.session.fit_adjustment = true
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	main.go("draft", {"autostart": true}, true)
	await _frames(6)
	assert_eq(Profile.successful_patterns, 0)
	_assert_no_event("free_pattern_used")
	_assert_no_event("credit_pattern_spent")
	assert_false(NativeBridge.export_counts_for_review)
	NativeBridge.note_pattern_export("print", "ok")
	NativeBridge.note_pattern_export("share", "ok")
	NativeBridge.note_pattern_export("save", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 0, "a fit redraft does not ask")
	assert_eq(_event_count("review_prompt_requested"), 0)
	assert_eq(Profile.review_version, "")
	assert_eq(Profile.review_asked_at, 0)
	NativeBridge.export_counts_for_review = true
	NativeBridge.note_pattern_export("print", "ok")
	await _frames(2)
	assert_eq(NativeBridge.review_requests, 1, "the redraft did not use up the ask")
	_assert_event("review_prompt_requested", {"source": "print", "platform": NativeBridge.analytics_platform()})
	main.queue_free()


func test_pattern_drafted_fires_on_success_and_not_on_failure_or_a_saved_draft() -> void:
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.session.erase("draft")
	main.api.transport.queue_error("UNAVAILABLE", "down", 503)
	main.go("draft", {"autostart": true}, true)
	await _frames(6)
	_assert_no_event("pattern_drafted")
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	(main.find_child("RetryButton", true, false) as Button).pressed.emit()
	await _frames(6)
	_assert_event("pattern_drafted", {"design": "aaron"})
	NativeBridge.events.clear()
	main.go("draft", {}, true)
	await _frames(2)
	_assert_no_event("pattern_drafted")
	main.queue_free()


func test_the_clickety_row_shows_only_on_ios() -> void:
	var settings = load("res://scripts/screens/settings_screen.gd")
	var main := Fixture.make_main(self)
	settings.ios_for_test = false
	Fixture.open(main, ["settings", {}])
	var rate := main.find_child("RateButton", true, false) as Button
	assert_not_null(rate)
	assert_eq(rate.text, "Rate SewLens")
	assert_eq(str(rate.get_meta("url")), AppInfo.ANDROID_REVIEW_URL)
	NativeBridge.events.clear()
	NativeBridge.opened_urls.clear()
	rate.pressed.emit()
	assert_eq(NativeBridge.opened_urls.back(), AppInfo.ANDROID_REVIEW_URL)
	_assert_event("rate_tap")
	_assert_anonymous("rate_tap")
	assert_null(main.find_child("ClicketyButton", true, false))
	var android_more := main.find_child("MoreAppsButton", true, false) as Button
	assert_not_null(android_more)
	assert_eq(android_more.text, "More apps by me")
	assert_eq(str(android_more.get_meta("url")), settings.MORE_APPS_ANDROID)
	assert_has(Fixture.visible_texts(main), "Also by me")
	assert_has(Fixture.visible_texts(main), "Pattern engine: FreeSewing (MIT)")
	settings.ios_for_test = true
	main.go("settings", {}, true)
	await get_tree().process_frame
	var button := main.find_child("ClicketyButton", true, false) as Button
	assert_not_null(button)
	assert_eq(button.text, "Clickety, knitting row counter")
	var ios_more := main.find_child("MoreAppsButton", true, false) as Button
	assert_not_null(ios_more)
	assert_eq(str(ios_more.get_meta("url")), settings.MORE_APPS_IOS)
	var ios_rate := main.find_child("RateButton", true, false) as Button
	assert_eq(str(ios_rate.get_meta("url")), AppInfo.IOS_REVIEW_URL)
	assert_has(Fixture.visible_texts(main), "Also by me")
	settings.ios_for_test = null
	main.go("settings", {}, true)
	await get_tree().process_frame
	assert_null(main.find_child("ClicketyButton", true, false))
	assert_not_null(main.find_child("MoreAppsButton", true, false))
	main.queue_free()


func test_billing_error_logs_once_per_stage_and_skips_a_cancelled_purchase() -> void:
	Billing._logged_billing_stages = {}
	NativeBridge.events.clear()
	var failure := {
		"stage": "query",
		"platform": "ios",
		"responseCode": "0",
		"invalidProductIds": ["orehruoy.sewlens.credit"],
		"message": "none",
	}
	Billing._log_billing_error(failure)
	Billing._log_billing_error(failure)
	var logged := 0
	for event in NativeBridge.events:
		if str(event.get("name", "")) == "billing_error":
			logged += 1
			assert_eq(str(event.params.get("platform", "")), "ios")
			assert_eq(str(event.params.get("stage", "")), "query")
			assert_eq(str(event.params.get("response_code", "")), "0")
			assert_eq(str(event.params.get("invalid_ids", "")), "orehruoy.sewlens.credit")
	assert_eq(logged, 1)
	var store := _Store.new()
	store.purchase_result = {"ok": false, "error": "cancelled", "status": "cancelled", "stage": "purchase", "platform": "android", "responseName": "USER_CANCELED"}
	Billing.store = store
	var api := ApiClient.new()
	var transport := MockTransport.new()
	api.transport = transport
	api.install_path = "user://test_analytics_cancel"
	add_child_autofree(api)
	var result: Dictionary = await Billing.buy("orehruoy.sewlens.credit", api)
	assert_false(result.ok)
	_assert_event("purchase_canceled")
	for event in NativeBridge.events:
		if str(event.get("name", "")) == "billing_error":
			assert_ne(str(event.params.get("stage", "")), "purchase")
	Billing.store = Billing.get_node_or_null("NativeStore")


func test_a_new_pattern_starts_once_from_measurements_and_not_again() -> void:
	var main := Fixture.make_main(self)
	main.session = {}
	main.go("measure", {"keys": ["chest"], "then": "draft"}, true)
	_assert_event("pattern_started")
	assert_eq(_event_count("pattern_started"), 1)
	main.go("measure", {"keys": ["waist"], "then": "draft"}, true)
	assert_eq(_event_count("pattern_started"), 1)
	for event in NativeBridge.events:
		if str(event.get("name", "")) != "pattern_started":
			continue
		var params: Dictionary = event.get("params", {})
		assert_eq(params.keys(), ["locale"])
	main.queue_free()


func test_pdf_actions_log_only_the_platform() -> void:
	var platform := NativeBridge.analytics_platform()
	NativeBridge.share_file("user://missing-analytics.pdf", "application/pdf", "Aaron")
	NativeBridge.print_file("user://missing-analytics.pdf", "Aaron")
	NativeBridge.save_file("user://missing-analytics.pdf", "aaron.pdf")
	_assert_event("pdf_share", {"platform": platform})
	_assert_event("pdf_print", {"platform": platform})
	_assert_event("pdf_save", {"platform": platform})
	for event in NativeBridge.events:
		var name := str(event.get("name", ""))
		if name != "pdf_share" and name != "pdf_print" and name != "pdf_save":
			continue
		var params: Dictionary = event.get("params", {})
		assert_false(params.has("path"))
		assert_false(params.has("title"))
		assert_eq(params.keys(), ["platform", "locale"])


func test_buy_tapped_and_cancel_carry_product_id() -> void:
	var store := _Store.new()
	store.load_result = {"ok": true, "prices": {
		Billing.CREDIT: "$2.99",
		Billing.PACK3: "$6.99",
		Billing.PACK5: "$9.99",
		Billing.UNLIMITED: "$24.99",
	}}
	store.purchase_result = {"ok": false, "error": "cancelled", "status": "cancelled"}
	Billing.store = store
	Billing.prices = {}
	Billing.price_state = "idle"
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	await _frames(3)
	var cases := [
		["BuyCredit", Billing.CREDIT],
		["BuyPack3", Billing.PACK3],
		["BuyPack5", Billing.PACK5],
		["BuyUnlimited", Billing.UNLIMITED],
	]
	for entry in cases:
		NativeBridge.events.clear()
		var buy := main.find_child(entry[0], true, false) as Button
		assert_not_null(buy, entry[0])
		assert_false(buy.disabled, entry[0])
		buy.pressed.emit()
		await _frames(3)
		_assert_event("buy_tapped", {"product_id": entry[1]})
		assert_eq(_event_count("buy_tapped"), 1, entry[0])
		_assert_event("purchase_canceled", {"product_id": entry[1]})
		assert_lt(_event_at("buy_tapped"), _event_at("purchase_canceled"), entry[0])
		assert_eq(_event_count("purchase_failed"), 0)
		for event in NativeBridge.events:
			if str(event.get("name", "")) != "buy_tapped" and str(event.get("name", "")) != "purchase_canceled":
				continue
			var params: Dictionary = event.get("params", {})
			assert_false(params.has("receipt"))
			assert_false(params.has("transactionId"))
			assert_false(params.has("price"))
	main.queue_free()
	Billing.prices = {}
	Billing.price_state = "idle"
	Billing.store = Billing.get_node_or_null("NativeStore")


func test_design_finder_busy_offers_a_manual_choice_first() -> void:
	Profile.photo_consent = true
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.api.transport.queue_error("UNAVAILABLE", "busy", 503)
	main.go("analyze", {"autostart": true}, true)
	await _frames(4)
	var manual := main.find_child("ManualButton", true, false) as Button
	var retry := main.find_child("RetryButton", true, false) as Button
	assert_eq(manual.theme_type_variation, "PrimaryButton")
	assert_ne(retry.theme_type_variation, "PrimaryButton")
	assert_lt(manual.get_index(), retry.get_index())
	assert_eq(manual.text, "Choose a design myself")
	assert_eq(retry.text, "Try again")
	var error := ""
	for node in main.find_children("*", "Label", true, false):
		if str(node.text).begins_with("We couldn't find a match"):
			error = node.text
	assert_eq(error, "We couldn't find a match right now. Pick the closest design yourself, or try again.")
	main.queue_free()


func test_photo_http_error_shows_design_finder_copy_and_manual_choice() -> void:
	Profile.photo_consent = true
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.api.pick_retry_delay = 0.0
	main.api.transport.queue_raw(502, "<html>bad gateway</html>")
	main.api.transport.queue_raw(502, "<html>bad gateway</html>")
	main.go("analyze", {"autostart": true}, true)
	await _frames(6)
	var manual := main.find_child("ManualButton", true, false) as Button
	assert_true(manual.visible)
	assert_eq(manual.text, "Choose a design myself")
	var found := ""
	for node in main.find_children("*", "Label", true, false):
		if str(node.text).begins_with("We couldn't find a match"):
			found = node.text
	assert_eq(found, "We couldn't find a match right now. Pick the closest design yourself, or try again.")
	main.queue_free()


func test_licenses_keep_the_english_mit_notice() -> void:
	Profile.set_language("fr")
	var main := Fixture.make_main(self)
	Fixture.open(main, ["licenses", {}])
	var texts := Fixture.visible_texts(main)
	assert_has(texts, "Basé sur FreeSewing")
	assert_has(texts, "Licences open source")
	var notice := ""
	for text in texts:
		if "MIT License" in text:
			notice = text
	assert_true(notice.contains("Permission is hereby granted"))
	assert_true(notice.contains("FreeSewing"))
	var font_notice := ""
	for text in texts:
		if "SIL Open Font License" in text:
			font_notice = text
	assert_true(font_notice.contains("Copyright 2022 The Noto Project Authors"))
	assert_true(font_notice.contains("SIL OPEN FONT LICENSE Version 1.1"))
	assert_true(font_notice.contains("THE FONT SOFTWARE IS PROVIDED"))
	main.queue_free()


func test_feedback_sends_the_note_and_nothing_personal() -> void:
	assert_eq(AppInfo.WEB3FORMS_URL, "https://api.web3forms.com/submit")
	assert_eq(AppInfo.WEB3FORMS_ACCESS_KEY.length(), 36)
	assert_eq(AppInfo.IOS_REVIEW_URL, "https://apps.apple.com/app/id6830324321?action=write-review")
	assert_eq(AppInfo.ANDROID_REVIEW_URL, "https://play.google.com/store/apps/details?id=com.sewlens.app")
	var bare: Dictionary = FeedbackForm.make_payload("The hem is long", "  ")
	assert_false(bare.has("email"))
	assert_eq(bare["message"], "The hem is long")
	assert_eq(bare["app_name"], "SewLens")
	assert_eq(bare["app_version"], AppInfo.app_version())
	assert_eq(bare["platform"], NativeBridge.analytics_platform())
	assert_false(bare.has("measurements"))
	var with_email: Dictionary = FeedbackForm.make_payload("Hello", "a@b.co")
	assert_eq(with_email["email"], "a@b.co")
	Profile.review_version = ""
	Profile.review_asked_at = 0
	NativeBridge.review_blocked = false
	NativeBridge.events.clear()
	var main := Fixture.make_main(self)
	Fixture.open(main, ["settings", {}])
	await _frames(2)
	var feedback_btn := main.find_child("FeedbackButton", true, false) as Button
	assert_not_null(feedback_btn)
	assert_eq(feedback_btn.text, "Send feedback")
	feedback_btn.pressed.emit()
	await _frames(2)
	var form := main.find_child("FeedbackForm", true, false)
	assert_not_null(form)
	assert_null(main.find_child("ReviewCard", true, false))
	var send := form.find_child("SendButton", true, false) as Button
	assert_true(send.disabled)
	var note := form.find_child("FeedbackMessage", true, false) as TextEdit
	note.text = "   "
	note.text_changed.emit()
	assert_true(send.disabled)
	note.text = "The sleeve is tight"
	note.text_changed.emit()
	assert_false(send.disabled)
	var sent: Array = [{}]
	FeedbackForm.deliver_for_test = func(payload: Dictionary) -> void:
		sent[0] = payload
	send.pressed.emit()
	assert_eq((form.find_child("FeedbackStatus", true, false) as Label).text, "Sending...")
	assert_true((form.find_child("FeedbackSpinner", true, false) as CanvasItem).visible)
	assert_true(send.disabled)
	assert_eq(sent[0]["message"], "The sleeve is tight")
	assert_false(sent[0].has("email"))
	assert_false(sent[0].has("measurements"))
	form._on_result(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())
	assert_eq((form.find_child("FeedbackStatus", true, false) as Label).text, "That did not send. Please try again.")
	assert_eq(send.text, "Try again")
	assert_false(send.disabled)
	form._on_result(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), "{\"success\": true}".to_utf8_buffer())
	assert_eq((form.find_child("FeedbackTitle", true, false) as Label).text, "Thanks. Your note was sent.")
	assert_false(note.visible)
	assert_eq((form.find_child("CancelButton", true, false) as Button).text, "OK")
	main.queue_free()


func test_feedback_form_from_settings_fits_long_languages() -> void:
	for locale in ["de", "fr"]:
		for expanded in [false, true]:
			Fixture.use_locale(locale)
			Fixture.set_expanded(expanded)
			Profile.large_text = expanded
			var main := Fixture.make_main(self)
			main.simulate_insets(Vector4(59, 0, 34, 0))
			Fixture.open(main, ["settings", {}])
			await _frames(3)
			var where := "%s %s" % [locale, "130%" if expanded else "plain"]
			var feedback_btn := main.find_child("FeedbackButton", true, false) as Button
			assert_not_null(feedback_btn, where)
			feedback_btn.pressed.emit()
			await _frames(4)
			var form := main.find_child("FeedbackForm", true, false)
			assert_not_null(form, where)
			assert_eq(Overflow.find(form, Fixture.screen_rect()), [], "%s form" % where)
			main.queue_free()
			await get_tree().process_frame
	Fixture.use_locale("")
	Fixture.set_expanded(false)
	Profile.large_text = false


func test_the_store_export_keeps_the_android_plugin_and_review_bridge() -> void:
	var cfg := FileAccess.get_file_as_string("res://export_presets.cfg")
	assert_eq(cfg.count("plugins/SewLensAndroid=true"), 2)
	var plugin := FileAccess.get_file_as_string("res://addons/sewlens_android/export_plugin.gd")
	assert_true(plugin.contains("sewlens_android/sewlens_android.aar"))
	var aar := FileAccess.open("res://addons/sewlens_android/sewlens_android.aar", FileAccess.READ)
	assert_not_null(aar)
	assert_gt(aar.get_length(), 1000)
	aar.close()
	var workflow := FileAccess.get_file_as_string("res://.github/workflows/ios-testflight.yml")
	assert_true(workflow.contains("inject_native_source.py"))
	assert_true(workflow.contains("SewLensNative.m in Sources"))
	var native := FileAccess.get_file_as_string("res://ios/native/SewLensNative.m")
	assert_true(native.contains("@\"review\""))
	assert_true(native.contains("requestReviewInScene"))


func test_free_pattern_and_spent_credit_are_logged() -> void:
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.session.erase("draft")
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	main.go("draft", {"autostart": true}, true)
	await _frames(6)
	assert_eq(Profile.successful_patterns, 1)
	assert_eq(main.current().name, "draft")
	_assert_event("free_pattern_used", {"design": "aaron"})
	assert_eq(_event_count("free_pattern_used"), 1)
	assert_eq(_event_count("credit_pattern_spent"), 0)
	Profile.remember_entitlement(3, false)
	Billing.credits = 3
	main.session.erase("draft")
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	main.go("draft", {"autostart": true}, true)
	await _frames(6)
	assert_eq(Profile.successful_patterns, 2)
	assert_eq(_event_count("free_pattern_used"), 1)
	_assert_event("credit_pattern_spent", {"patterns_left": 2})
	main.queue_free()


func test_paywall_source_and_out_of_patterns_events() -> void:
	var main := Fixture.make_main(self)
	Profile.successful_patterns = 1
	NativeBridge.events.clear()
	Fixture.open(main, ["home", {}])
	_assert_event("out_of_patterns_shown", {"surface": "home"})
	(main.find_child("SeeOptionsButton", true, false) as Button).pressed.emit()
	_assert_event("buy_more_tapped", {"surface": "home"})
	_assert_event("paywall_shown", {"source": "home"})
	_assert_event("shop_opened", {"source": "home"})
	NativeBridge.events.clear()
	Fixture.open(main, ["settings", {}])
	(main.find_child("PatternsButton", true, false) as Button).pressed.emit()
	_assert_event("paywall_shown", {"source": "settings"})
	_assert_event("shop_opened", {"source": "settings"})
	assert_eq(_event_count("buy_more_tapped"), 0)
	NativeBridge.events.clear()
	main.session = Fixture.session()
	main.session.erase("draft")
	main.api.transport.queue_error("RESOURCE_EXHAUSTED", "free pattern already used", 429)
	main.go("draft", {"autostart": true}, true)
	await _frames(6)
	_assert_event("out_of_patterns_shown", {"surface": "draft_limit"})
	(main.find_child("PatternsButton", true, false) as Button).pressed.emit()
	_assert_event("buy_more_tapped", {"surface": "draft_limit"})
	_assert_event("paywall_shown", {"source": "draft_limit"})
	_assert_event("shop_opened", {"source": "draft_limit"})
	assert_true(bool(main.session.get("awaiting_purchase", false)))
	Profile.purchase_prompt_shown = false
	Profile.successful_patterns = 1
	Profile.known_credits = 0
	Profile.known_unlimited = false
	Billing.credits = 0
	Billing.unlimited = false
	Fixture.open(main, ["home", {}])
	main.session = Fixture.session()
	main.session.draft = Fixture.session().draft
	NativeBridge.events.clear()
	main.go("draft", {"autostart": false})
	main.back()
	_assert_event("paywall_shown", {"source": "post_free"})
	_assert_event("shop_opened", {"source": "post_free"})
	var saw_post_free := false
	for event in NativeBridge.events:
		if str(event.get("name", "")) != "out_of_patterns_shown":
			continue
		if str(event.get("params", {}).get("surface", "")) == "post_free":
			saw_post_free = true
	assert_true(saw_post_free, "post_free out_of_patterns_shown")
	assert_true(Profile.purchase_prompt_shown)
	main.queue_free()


func test_purchase_failures_carry_product_id_and_are_not_deduped() -> void:
	var store := _Store.new()
	Billing.store = store
	Billing._logged_billing_stages = {}
	var api := ApiClient.new()
	var transport := MockTransport.new()
	api.transport = transport
	api.install_path = "user://test_analytics_failed"
	add_child_autofree(api)
	store.purchase_result = {"ok": false, "status": "error"}
	var pending: Dictionary = await Billing.buy(Billing.CREDIT, api)
	assert_false(pending.ok)
	var again: Dictionary = await Billing.buy(Billing.CREDIT, api)
	assert_false(again.ok)
	assert_eq(_event_count("purchase_failed"), 2)
	assert_eq(_event_count("billing_error"), 1)
	_assert_event("purchase_failed", {"product_id": Billing.CREDIT, "stage": "purchase", "response_code": "error"})
	NativeBridge.events.clear()
	Billing._logged_billing_stages = {}
	store.purchase_result = {"ok": false, "status": "timeout", "stage": "timeout", "responseCode": "timeout"}
	await Billing.buy(Billing.UNLIMITED, api)
	_assert_event("purchase_failed", {"product_id": Billing.UNLIMITED, "stage": "timeout", "response_code": "timeout"})
	NativeBridge.events.clear()
	store.purchase_result = {"ok": false, "status": "unavailable", "stage": "connected", "responseCode": 3}
	await Billing.buy(Billing.CREDIT, api)
	_assert_event("purchase_failed", {"product_id": Billing.CREDIT, "stage": "connected", "response_code": "3"})
	NativeBridge.events.clear()
	store.purchase_result = {"ok": false, "status": "error", "stage": "purchase", "responseCode": "6", "responseName": "ERROR"}
	await Billing.buy(Billing.CREDIT, api)
	_assert_event("purchase_failed", {"product_id": Billing.CREDIT, "stage": "purchase", "response_code": "6"})
	assert_eq(_event_count("purchase_failed"), 1)
	NativeBridge.events.clear()
	store.purchase_result = {"ok": false, "status": "cancelled", "error": "cancelled", "responseName": "USER_CANCELED"}
	await Billing.buy(Billing.CREDIT, api)
	_assert_event("purchase_canceled", {"product_id": Billing.CREDIT})
	assert_eq(_event_count("purchase_failed"), 0)
	Billing.store = Billing.get_node_or_null("NativeStore")


func test_restore_result_is_restored_empty_or_failed() -> void:
	var store := _Store.new()
	store.load_result = {"ok": true, "prices": {"orehruoy.sewlens.credit": "$2.99", "orehruoy.sewlens.unlimited": "$24.99"}}
	Billing.store = store
	Billing.prices = {}
	Billing.price_state = "idle"
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	await _frames(3)
	NativeBridge.events.clear()
	(main.find_child("RestoreButton", true, false) as Button).pressed.emit()
	await _frames(4)
	_assert_event("restore_tapped")
	_assert_event("restore_result", {"result": "empty"})
	assert_lt(_event_at("restore_tapped"), _event_at("restore_result"))
	NativeBridge.events.clear()
	store.restore_result = {"ok": false, "error": "unavailable", "status": "error"}
	(main.find_child("RestoreButton", true, false) as Button).pressed.emit()
	await _frames(4)
	_assert_event("restore_result", {"result": "failed"})
	NativeBridge.events.clear()
	store.restore_result = {"ok": true, "receipts": [{
		"platform": "ios",
		"productId": Billing.CREDIT,
		"transactionId": "tx-restore",
		"signedTransaction": "signed",
	}]}
	main.api.transport.queue_result({"patternCount": 1, "credits": 1, "unlimited": false})
	(main.find_child("RestoreButton", true, false) as Button).pressed.emit()
	await _frames(6)
	_assert_event("restore_result", {"result": "restored"})
	_assert_event("restore_granted", {"product": Billing.CREDIT, "product_id": Billing.CREDIT, "revoked": false})
	assert_eq(_event_count("purchase"), 0, "a restore is not a sale")
	assert_eq(_event_count("purchase_granted"), 0)
	main.queue_free()
	Billing.prices = {}
	Billing.price_state = "idle"
	Billing.store = Billing.get_node_or_null("NativeStore")


func test_photo_design_result_and_design_shown() -> void:
	Profile.photo_consent = true
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.api.transport.queue_result({"design": "aaron", "designName": "Aaron", "options": {}, "locale": "en"})
	NativeBridge.events.clear()
	main.go("analyze", {"autostart": true}, true)
	await _frames(4)
	_assert_event("photo_design_result", {"result": "success", "stage": "complete", "code": "200", "design": "aaron"})
	_assert_event("design_shown", {"design": "aaron", "source": "photo"})
	for event in NativeBridge.events:
		if str(event.get("name", "")) != "photo_design_result":
			continue
		var params: Dictionary = event.params
		assert_typeof(params.code, TYPE_STRING)
		assert_typeof(params.duration_ms, TYPE_INT)
		assert_gte(int(params.duration_ms), 0)
		assert_false(params.has("error"))
	assert_eq(_event_count("design_shown"), 1)
	main.reload_current()
	await _frames(2)
	assert_eq(_event_count("design_shown"), 1, "reload does not log the design again")
	NativeBridge.events.clear()
	(main.find_child("ChooseButton", true, false) as Button).pressed.emit()
	(main.find_child("Design_bella", true, false) as Button).pressed.emit()
	await _frames(2)
	_assert_event("design_shown", {"design": "bella", "source": "manual"})
	assert_eq(_event_count("design_shown"), 1, "a second design is logged once")
	main.queue_free()
	main = Fixture.make_main(self)
	main.session = Fixture.session()
	main.api.transport.queue_result({"design": "not-a-real-design", "options": {}})
	NativeBridge.events.clear()
	main.go("analyze", {"autostart": true}, true)
	await _frames(4)
	_assert_event("photo_design_result", {"result": "no_design", "stage": "design_selection", "code": "200"})
	for event in NativeBridge.events:
		if str(event.get("name", "")) != "photo_design_result":
			continue
		assert_typeof(event.params.code, TYPE_STRING)
		assert_false(event.params.has("design"))
		assert_false(event.params.has("error"))
		assert_gte(int(event.params.duration_ms), 0)
	assert_eq(_event_count("design_shown"), 0)
	main.queue_free()
	main = Fixture.make_main(self)
	main.session = Fixture.session()
	main.api.transport.queue_error("UNAVAILABLE", "busy", 503)
	NativeBridge.events.clear()
	main.go("analyze", {"autostart": true}, true)
	await _frames(4)
	_assert_event("photo_design_result", {"result": "error", "stage": "pick_design", "code": "503", "error": "unavailable", "reason": "unavailable"})
	for event in NativeBridge.events:
		if str(event.get("name", "")) != "photo_design_result":
			continue
		assert_typeof(event.params.code, TYPE_STRING)
		assert_false(event.params.has("design"))
		assert_gte(int(event.params.duration_ms), 0)
	main.queue_free()
	# Network failure (no response received): code is "0".
	main = Fixture.make_main(self)
	main.session = Fixture.session()
	main.api.pick_retry_delay = 0.0
	NativeBridge.events.clear()
	main.go("analyze", {"autostart": true}, true)
	await _frames(5)
	_assert_event("photo_design_result", {"result": "error", "stage": "pick_design", "code": "0", "error": "network", "reason": "network"})
	main.queue_free()
	# Local photo read failure logs stage "photo_read" and code "0" with duration 0.
	main = Fixture.make_main(self)
	main.session = Fixture.session()
	main.session.photo_path = "user://missing-photo-analytics.jpg"
	NativeBridge.events.clear()
	main.go("analyze", {"autostart": true}, true)
	await _frames(2)
	_assert_event("photo_design_result", {"result": "error", "stage": "photo_read", "code": "0", "error": "photo_read", "reason": "photo_read", "duration_ms": 0})
	main.queue_free()
	# Missing consent logs nothing.
	Profile.photo_consent = false
	main = Fixture.make_main(self)
	main.session = Fixture.session()
	NativeBridge.events.clear()
	main.go("analyze", {"autostart": true}, true)
	await _frames(2)
	_assert_no_event("photo_design_result")
	main.queue_free()
	main = Fixture.make_main(self)
	main.session = {}
	NativeBridge.events.clear()
	main.go("designs", {}, true)
	(main.find_child("Design_florent", true, false) as Button).pressed.emit()
	_assert_event("design_shown", {"design": "florent", "source": "manual"})
	main.queue_free()


func test_continue_asks_only_for_missing_core_keys() -> void:
	Profile.use_exact_measurements = true
	var main := Fixture.make_main(self)
	Profile.measurements = {"chest": 1000.0, "neck": 380.0}
	main.session = Fixture.session()
	NativeBridge.events.clear()
	main.go("result", {}, true)
	assert_has(Fixture.visible_texts(main), "1 of 3 measurements saved")
	(main.find_child("ContinueButton", true, false) as Button).pressed.emit()
	_assert_event("design_continue_tapped", {"design": "aaron", "missing": 2})
	assert_eq(main.current().name, "measure")
	assert_eq(main.current().get("keys"), ["hips", "hpsToWaistBack"])
	_assert_event("measure_started", {"design": "aaron", "steps": 3, "then": "draft"})
	var saved := {}
	for key in DesignCatalog.required_measurements("penelope"):
		saved[key] = float(DesignCatalog.measurement(key).typical)
	saved.erase("seat")
	Profile.measurements = saved
	main.session = Fixture.session()
	main.session.design = "penelope"
	main.session.erase("shown_designs")
	NativeBridge.events.clear()
	main.go("result", {}, true)
	assert_has(Fixture.visible_texts(main), "4 of 5 measurements saved")
	(main.find_child("ContinueButton", true, false) as Button).pressed.emit()
	_assert_event("design_continue_tapped", {"design": "penelope", "missing": 1})
	assert_eq(main.current().get("keys"), ["seat"])
	assert_eq((main.find_child("NextButton", true, false) as Button).text, "Save")
	assert_null(main.find_child("FineTuneButton", true, false))
	for key in DesignCatalog.core_keys("aaron"):
		Profile.measurements[key] = float(DesignCatalog.measurement(key).typical)
	main.session = Fixture.session()
	main.session.erase("shown_designs")
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	NativeBridge.events.clear()
	main.go("result", {}, true)
	(main.find_child("ContinueButton", true, false) as Button).pressed.emit()
	_assert_event("design_continue_tapped", {"design": "aaron", "missing": 0})
	assert_eq(main.current().name, "draft")
	main.queue_free()


func test_review_page_estimates_without_saving_and_logs_the_pass() -> void:
	Profile.set_units_override("cm")
	Profile.measurements = {"chest": 1000.0, "hips": 950.0, "hpsToWaistBack": 440.0}
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	NativeBridge.events.clear()
	var screen = main.go("measure", {"keys": ["chest", "hips", "hpsToWaistBack"], "then": "draft"}, true)
	_assert_event("measure_started", {"design": "aaron", "steps": 4, "then": "draft"})
	for step in 3:
		(screen.find_child("NextButton", true, false) as Button).pressed.emit()
		await _frames(2)
		if step == 0:
			_assert_event("measure_field_completed", {"field": "chest", "index": 1, "total": 3, "design": "aaron"})
	assert_not_null(screen.find_child("DraftButton", true, false))
	assert_null(screen.find_child("Tune_biceps", true, false))
	assert_false(Profile.measurements.has("biceps"))
	(screen.find_child("FineTuneButton", true, false) as Button).pressed.emit()
	await _frames(2)
	var row := screen.find_child("Tune_biceps", true, false) as Button
	assert_not_null(row)
	assert_true(row.text.ends_with("estimated"))
	assert_has(Fixture.visible_texts(main), "Estimated from your other measurements. Change any you know for a closer fit.")
	row.pressed.emit()
	var edit: LineEdit = main.find_child("ValueInput", true, false)
	edit.text = "32"
	NativeBridge.events.clear()
	(main.find_child("NextButton", true, false) as Button).pressed.emit()
	await _frames(2)
	assert_almost_eq(float(Profile.measurements.biceps), 320.0, 0.01)
	assert_false(Profile.measurements.has("neck"), "an estimate is not written onto the profile")
	row = main.find_child("Tune_biceps", true, false) as Button
	assert_true(row.text.ends_with("saved"))
	_assert_event("measure_field_completed", {"field": "biceps", "index": 1, "total": 1, "design": "aaron"})
	_assert_event("measure_done", {"design": "aaron", "estimated": 6})
	main.session.erase("draft")
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	(main.find_child("DraftButton", true, false) as Button).pressed.emit()
	await _frames(4)
	_assert_event("measure_done", {"design": "aaron", "estimated": 6})
	assert_eq(_event_count("measure_abandoned"), 0)
	var sent: Dictionary = main.api.transport.last_data().measurements
	for key in DesignCatalog.required_measurements("aaron"):
		assert_true(sent.has(key), key)
	assert_almost_eq(float(sent.biceps), 32.0, 0.001)
	assert_almost_eq(float(sent.neck), 37.0, 0.001, "neck is the typical size, in centimetres")
	assert_false(Profile.measurements.has("neck"))
	main.queue_free()


func test_a_finished_draft_sends_saved_measurements_unchanged() -> void:
	Profile.set_units_override("cm")
	var saved := {}
	for key in DesignCatalog.required_measurements("aaron"):
		saved[key] = float(DesignCatalog.measurement(key).typical)
	Profile.measurements = saved
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.session.erase("draft")
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	main.go("draft", {"autostart": true}, true)
	await _frames(4)
	var sent: Dictionary = main.api.transport.last_data().measurements
	assert_almost_eq(float(sent.chest), 100.0, 0.001)
	assert_eq(float(sent.shoulderSlope), 13.0)
	assert_eq(sent.size(), DesignCatalog.required_measurements("aaron").size())
	main.queue_free()


func test_measure_abandon_reasons() -> void:
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.go("result", {}, true)
	NativeBridge.events.clear()
	main.go("measure", {"keys": ["chest", "waist"], "then": "back"})
	main.back()
	await _frames(2)
	_assert_event("measure_abandoned", {"design": "aaron", "field": "chest", "index": 1, "total": 2, "reason": "back"})
	assert_eq(_event_count("measure_abandoned"), 1)
	NativeBridge.events.clear()
	main.go("measure", {"keys": ["waist"], "then": "back"})
	main.go("home", {}, true)
	await _frames(2)
	_assert_event("measure_abandoned", {"design": "aaron", "field": "waist", "index": 1, "total": 1, "reason": "left"})
	assert_eq(_event_count("measure_abandoned"), 1)
	main.session = Fixture.session()
	var screen = main.go("measure", {"keys": ["hips"], "then": "back"})
	NativeBridge.events.clear()
	screen.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_assert_event("measure_paused", {"design": "aaron", "field": "hips", "index": 1, "total": 1})
	assert_eq(_event_count("measure_paused"), 1)
	assert_eq(_event_count("measure_abandoned"), 0, "pausing does not abandon")
	screen.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_eq(_event_count("measure_paused"), 1, "pause and focus-out in one interruption log once")
	screen.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	screen.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	assert_eq(_event_count("measure_paused"), 2, "a new interruption logs measure_paused again")
	main.go("home", {}, true)
	await _frames(2)
	_assert_event("measure_abandoned", {"design": "aaron", "field": "hips", "index": 1, "total": 1, "reason": "left"})
	assert_eq(_event_count("measure_abandoned"), 1, "leaving after a pause still logs abandonment")
	Profile.measurements = {"chest": 1000.0, "hips": 950.0, "hpsToWaistBack": 440.0}
	main.session = Fixture.session()
	main.go("result", {}, true)
	screen = main.go("measure", {"keys": ["chest", "hips", "hpsToWaistBack"], "then": "draft"})
	for _step in 3:
		(screen.find_child("NextButton", true, false) as Button).pressed.emit()
		await _frames(2)
	NativeBridge.events.clear()
	main.back()
	await _frames(2)
	_assert_event("measure_abandoned", {"design": "aaron", "field": "", "index": 4, "total": 4, "reason": "back"})
	main.queue_free()


func test_screen_view_uses_the_router_names() -> void:
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	var names := ["onboarding", "home", "analyze", "consent", "result", "designs", "measure", "measurements", "draft", "guide", "fit", "paywall", "licenses", "settings", "patterns"]
	for screen_name in names:
		var params := {}
		if screen_name == "analyze" or screen_name == "draft":
			params = {"autostart": false}
		elif screen_name == "measure":
			params = {"keys": ["chest"], "then": "back"}
		NativeBridge.events.clear()
		main.go(screen_name, params, true)
		_assert_event("screen_view", {"screen_name": screen_name, "screen_class": "SewLens"})
		for event in NativeBridge.events:
			if str(event.get("name", "")) != "screen_view":
				continue
			if str(event.params.get("screen_name", "")) != screen_name:
				continue
			assert_eq(event.params.get("screen_class"), "SewLens")
			assert_eq(event.params.has("locale"), true)
	NativeBridge.events.clear()
	main.go("settings", {}, true)
	main.go("licenses")
	NativeBridge.events.clear()
	main.back()
	_assert_event("screen_view", {"screen_name": "settings", "screen_class": "SewLens"})
	assert_eq(_event_count("screen_view"), 1)
	main.queue_free()


func _event_count(event_name: String) -> int:
	var count := 0
	for event in NativeBridge.events:
		if str(event.get("name", "")) == event_name:
			count += 1
	return count


func _event_at(event_name: String) -> int:
	for index in NativeBridge.events.size():
		if str(NativeBridge.events[index].get("name", "")) == event_name:
			return index
	return -1


func _assert_no_event(event_name: String) -> void:
	for event in NativeBridge.events:
		assert_ne(str(event.get("name", "")), event_name)


func _assert_event(event_name: String, expected: Dictionary = {}) -> void:
	var found := false
	for event in NativeBridge.events:
		if str(event.get("name", "")) != event_name:
			continue
		found = true
		var params: Dictionary = event.get("params", {})
		assert_eq(str(params.get("locale", "")), "en")
		for key in expected:
			assert_eq(params.get(key), expected[key])
	assert_true(found, event_name)


func _assert_anonymous(event_name: String) -> void:
	for event in NativeBridge.events:
		if str(event.get("name", "")) != event_name:
			continue
		var params: Dictionary = event.get("params", {})
		assert_eq(params.keys(), ["locale"])
		for banned in ["email", "message", "measurements", "photo", "path"]:
			assert_false(params.has(banned), banned)


func _frames(count: int) -> void:
	for _index in count:
		await get_tree().process_frame


class _Store:
	extends RefCounted
	var purchase_result := {"ok": false}
	var load_result: Dictionary = {}
	var restore_result := {"ok": true, "receipts": []}
	func load_prices() -> Dictionary:
		if not load_result.is_empty():
			return load_result
		return {"ok": false}
	func purchase(_product_id: String) -> Dictionary:
		return purchase_result
	func restore() -> Dictionary:
		return restore_result
	func finish(_transaction_id: String) -> void:
		pass
