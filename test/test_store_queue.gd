extends GutTest
## 1.0.26: one store request at a time, owners never see a buy offer,
## restores do not count as purchases, and Settings opens once.

const Fixture := preload("res://test/support/screen_fixture.gd")


class OwnerStore:
	extends RefCounted
	var restore_result := {"ok": true, "receipts": []}

	func load_prices() -> Dictionary:
		return {"ok": true, "prices": {
			"orehruoy.sewlens.credit": "2,99 €",
			"orehruoy.sewlens.pack3": "6,99 €",
			"orehruoy.sewlens.pack5": "9,99 €",
			"orehruoy.sewlens.unlimited": "24,99 €",
		}}

	func purchase(_product_id: String) -> Dictionary:
		return {"ok": false, "error": "cancelled"}

	func restore() -> Dictionary:
		return restore_result

	func finish(_transaction_id: String) -> void:
		pass


var store: OwnerStore


func before_each() -> void:
	store = OwnerStore.new()
	Billing.store = store
	Billing.prices = {}
	Billing.credits = 0
	Billing.unlimited = false
	Billing._logged_billing_stages = {}
	Fixture.prepare_profile()
	TranslationServer.set_locale("en")
	NativeBridge.events.clear()


func after_each() -> void:
	NativeBridge.hold_billing_for_test = false
	if NativeBridge._pending_action == "billing":
		NativeBridge._finish_billing({"status": "error", "message": "test ended"})
		await get_tree().create_timer(0.15).timeout
	NativeBridge._pending_action = ""
	Billing.prices = {}
	Billing.credits = 0
	Billing.unlimited = false
	Billing.store = Billing.get_node_or_null("NativeStore")
	Fixture.restore_profile()
	TranslationServer.set_locale("en")


func test_store_requests_run_one_at_a_time_first_in_first_out() -> void:
	NativeBridge.hold_billing_for_test = true
	var native = Billing.get_node("NativeStore")
	var done: Array = []
	var first := func() -> void:
		var found: Dictionary = await native.restore()
		done.append(["restore", found.get("ok", false)])
	var second := func() -> void:
		await native.finish("tx-1")
		done.append(["finish", true])
	first.call()
	second.call()
	await _wait(0.2)
	assert_eq(native.pending_count(), 2, "restore runs, finish waits")
	assert_eq(done.size(), 0)
	NativeBridge._finish_billing({"status": "ok", "action": "restore", "receipts": []})
	await _wait(0.3)
	assert_eq(done.size(), 1)
	assert_eq(done[0], ["restore", true], "finish did not replace the running restore")
	assert_eq(native.pending_count(), 1)
	NativeBridge._finish_billing({"status": "ok", "action": "finish"})
	await _wait(0.3)
	assert_eq(done.size(), 2)
	assert_eq(done[1][0], "finish")
	assert_eq(native.pending_count(), 0)


func test_a_busy_bridge_never_returns_a_bare_error() -> void:
	var seen: Array = []
	var listener := func(payload: Dictionary) -> void: seen.append(payload)
	NativeBridge.billing_finished.connect(listener)
	NativeBridge._pending_action = "photo"
	NativeBridge.billing_request("restore")
	NativeBridge.billing_finished.disconnect(listener)
	NativeBridge._pending_action = ""
	assert_eq(seen.size(), 1)
	var payload: Dictionary = seen[0]
	assert_eq(str(payload.get("stage", "")), "busy")
	assert_eq(str(payload.get("responseCode", "")), "busy")
	assert_ne(str(payload.get("message", "")), "")
	assert_ne(str(payload.get("message", "")), "error")


func test_owner_paywall_after_relaunch_offers_nothing_to_buy() -> void:
	Profile.successful_patterns = 1
	Profile.remember_entitlement(0, true)
	Billing.unlimited = false
	var main := Fixture.make_main(self)
	Fixture.open(main, ["paywall", {}])
	await _frames(4)
	assert_true((main.find_child("BuyUnlimited", true, false) as Button).disabled)
	assert_true((main.find_child("BuyCredit", true, false) as Button).disabled)
	assert_true((main.find_child("BuyPack3", true, false) as Button).disabled)
	assert_true((main.find_child("BuyPack5", true, false) as Button).disabled)
	assert_has(Fixture.visible_texts(main), "SewLens Unlimited is active on this phone.")
	assert_false((main.find_child("SettingsButton", true, false) as Button).visible)
	main.queue_free()


func test_settings_row_says_restore_for_owners() -> void:
	var main := Fixture.make_main(self)
	Fixture.open(main, ["settings", {}])
	await _frames(2)
	var row := main.find_child("PatternsButton", true, false) as Button
	assert_eq(row.text, "Get Unlimited or buy a credit")
	Billing._remember({"credits": 0, "unlimited": true})
	await _frames(2)
	row = main.find_child("PatternsButton", true, false) as Button
	assert_eq(row.text, "Restore Purchases")
	main.queue_free()


func test_settings_opens_once() -> void:
	var main := Fixture.make_main(self)
	main._open_settings()
	main.go("paywall", {"source": "settings"})
	main._open_settings()
	await _frames(2)
	var keys: Array = []
	for name in main.screen_names():
		keys.append(name)
	assert_eq(keys.count("settings"), 1)
	assert_eq(main.screen_key(main.current()), "settings")
	for event in NativeBridge.events:
		if str(event.get("name", "")) == "screen_view":
			assert_false(str(event.params.get("screen_name", "")).begins_with("@"))
	main.queue_free()


func test_restore_logs_restore_granted_not_purchase() -> void:
	var main := Fixture.make_main(self)
	store.restore_result = {"ok": true, "receipts": [{
		"platform": "ios",
		"productId": Billing.UNLIMITED,
		"transactionId": "tx-u",
		"signedTransaction": "signed",
	}]}
	main.api.transport.queue_result({"patternCount": 1, "credits": 0, "unlimited": true})
	await Billing.restore(main.api)
	assert_eq(_count("purchase"), 0)
	assert_eq(_count("purchase_granted"), 0)
	assert_eq(_count("restore_granted"), 1)
	NativeBridge.events.clear()
	main.api.transport.queue_result({"patternCount": 1, "credits": 0, "unlimited": true})
	await Billing.recover_owned(main.api)
	assert_eq(NativeBridge.events.size(), 0, "the launch check is quiet")
	assert_true(Billing.unlimited)
	main.queue_free()


func test_photo_limit_opens_the_paywall_unless_owned() -> void:
	Profile.photo_consent = true
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.api.transport.queue_error("RESOURCE_EXHAUSTED", "free pattern already used", 429)
	main.go("analyze", {"autostart": true}, true)
	await _frames(4)
	assert_eq(main.screen_key(main.current()), "paywall")
	var logged := false
	for event in NativeBridge.events:
		if str(event.get("name", "")) == "photo_design_result":
			assert_eq(event.params.get("reason"), "limit")
			assert_eq(int(event.params.get("code", 0)), 429)
			logged = true
	assert_true(logged)
	main.queue_free()
	Profile.remember_entitlement(0, true)
	main = Fixture.make_main(self)
	main.session = Fixture.session()
	main.api.transport.queue_error("RESOURCE_EXHAUSTED", "free pattern already used", 429)
	main.go("analyze", {"autostart": true}, true)
	await _frames(4)
	assert_eq(main.screen_key(main.current()), "analyze")
	main.queue_free()


func _count(event_name: String) -> int:
	var total := 0
	for event in NativeBridge.events:
		if str(event.get("name", "")) == event_name:
			total += 1
	return total


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _frames(count: int) -> void:
	for _index in count:
		await get_tree().process_frame
