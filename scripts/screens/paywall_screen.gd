extends Screen
## Buys a pattern credit or unlimited, restores purchases, and redeems a creator code.
## The price labels use the store string only; until it arrives they show a dash.

const MARK := preload("res://assets/branding/logo_mark_256.png")
const PRICE_PLACEHOLDER := "—"


func title_key() -> String:
	return "title_paywall"


func shows_back() -> bool:
	return true


## Settings opens this screen, so the header gear stays hidden here. No Settings-Paywall loops.
func shows_settings() -> bool:
	return false


func enter(params: Dictionary) -> void:
	var source := str(params.get("source", ""))
	NativeBridge.log_event("paywall_shown", {"source": source})
	NativeBridge.log_event("shop_opened", {"source": source})
	if source == "post_free":
		NativeBridge.log_event("out_of_patterns_shown", {"surface": "post_free"})
	var page := build_page()
	var mark := TextureRect.new()
	mark.texture = MARK
	mark.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.custom_minimum_size = Vector2(0, 64)
	page.add_child(mark)
	var heading := UI.heading(tr("pay_heading"))
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(heading)
	var balance := UI.caption("")
	balance.name = "CreditBalance"
	balance.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	balance.visible = false
	page.add_child(balance)
	var body := UI.caption(tr("pay_body"))
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(body)
	var entitlement := UI.notice_label()
	entitlement.name = "Entitlement"
	page.add_child(entitlement)

	var loading := UI.spinner(tr("pay_price_loading"))
	loading.name = "PriceLoading"
	loading.visible = false
	page.add_child(loading)
	var live := UI.caption("")
	live.name = "PriceStage"
	live.add_theme_font_size_override("font_size", 13)
	live.add_theme_color_override("font_color", Color(0.4, 0.43, 0.47))
	live.visible = false
	page.add_child(live)
	var failed := UI.card()
	failed.add_child(UI.bullet(tr("pay_prices_failed"), "alert"))
	var diagnostic := UI.caption("")
	diagnostic.name = "PriceDiagnostic"
	diagnostic.add_theme_font_size_override("font_size", 13)
	diagnostic.add_theme_color_override("font_color", Color(0.4, 0.43, 0.47))
	diagnostic.visible = false
	failed.add_child(diagnostic)
	var copy := UI.flat_button("Copy", "TextLink")
	copy.name = "PriceDiagnosticCopy"
	copy.visible = false
	copy.pressed.connect(func() -> void: DisplayServer.clipboard_set(Billing.price_diagnostic))
	failed.add_child(copy)
	var retry := UI.flat_button(tr("btn_retry"), "TextLink")
	retry.name = "PricesRetry"
	retry.pressed.connect(func() -> void: Billing.refresh_prices())
	failed.add_child(retry)
	var failed_panel := UI.card_panel(failed)
	failed_panel.name = "PricesFailed"
	failed_panel.visible = false
	page.add_child(failed_panel)

	page.add_child(_product("Credit", tr("pay_credit"), tr("pay_credit_kind"), ["pay_credit_point1", "pay_credit_point2"], _buy_credit))
	page.add_child(_product("Pack3", tr("pay_pack3"), tr("pay_pack3_kind"), ["pay_pack3_point1", "pay_pack3_point2"], _buy_pack3))
	page.add_child(_product("Pack5", tr("pay_pack5"), tr("pay_pack5_kind"), ["pay_pack5_point1", "pay_pack5_point2"], _buy_pack5))
	page.add_child(_product("Unlimited", tr("pay_unlimited"), tr("pay_unlimited_kind"), ["pay_unlimited_point1", "pay_unlimited_point2", "pay_unlimited_point3"], _buy_unlimited))

	var status := UI.notice_label()
	status.name = "PayStatus"
	page.add_child(status)
	var error := UI.error_label()
	error.name = "PayError"
	page.add_child(error)
	var restore := UI.icon_button(tr("btn_restore"), "restore")
	restore.name = "RestoreButton"
	restore.pressed.connect(_restore)
	page.add_child(restore)

	page.add_child(UI.spacer(4))
	var promo := UI.card()
	var promo_title := UI.row(10)
	promo_title.add_child(LineIcon.new("tag", UI.GOLD))
	var promo_label := UI.label(tr("pay_promo_heading"), "TitleLabel")
	promo_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	promo_title.add_child(promo_label)
	promo.add_child(promo_title)
	var entry := _flow_row(10)
	var code := LineEdit.new()
	code.name = "PromoCode"
	code.placeholder_text = tr("pay_promo_placeholder")
	code.custom_minimum_size = Vector2(0, UI.button_height())
	code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	code.size_flags_stretch_ratio = 3.0
	entry.add_child(code)
	var redeem := UI.button(tr("btn_redeem"))
	redeem.name = "RedeemButton"
	redeem.autowrap_mode = TextServer.AUTOWRAP_OFF
	redeem.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	redeem.pressed.connect(func() -> void: _redeem(code.text))
	entry.add_child(redeem)
	promo.add_child(entry)
	if OS.has_feature("ios"):
		var offer := UI.flat_button(tr("btn_offer_code"), "TextLink")
		offer.name = "OfferButton"
		offer.pressed.connect(func() -> void: Billing.present_offer())
		promo.add_child(offer)
	page.add_child(UI.card_panel(promo))

	var legal := UI.caption(tr("pay_legal"))
	legal.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(legal)
	var links := VBoxContainer.new()
	links.add_theme_constant_override("separation", 0)
	var terms := UI.link(tr("link_terms"), UI.TERMS_URL)
	terms.name = "TermsLink"
	links.add_child(terms)
	var privacy := UI.link(tr("btn_privacy_policy"), UI.PRIVACY_URL)
	privacy.name = "PrivacyLink"
	links.add_child(privacy)
	page.add_child(links)

	if not Billing.updated.is_connected(_refresh):
		Billing.updated.connect(_refresh)
	if not Profile.changed.is_connected(_refresh):
		Profile.changed.connect(_refresh)
	_refresh()
	Billing.refresh_prices()


func resumed() -> void:
	_refresh()


## A row that moves its last item onto a new line when long text (German, Larger text) needs the width.
func _flow_row(separation: int) -> HFlowContainer:
	var node := HFlowContainer.new()
	node.add_theme_constant_override("h_separation", separation)
	node.add_theme_constant_override("v_separation", 8)
	node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return node


func _product(node_name: String, title: String, kind: String, points: Array, handler: Callable) -> Control:
	var card := UI.card()
	card.name = node_name + "Card"
	card.add_theme_constant_override("separation", 10)
	var top := _flow_row(12)
	var names := VBoxContainer.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.add_theme_constant_override("separation", 6)
	names.add_child(UI.label(title, "TitleLabel"))
	names.add_child(UI.badge(kind))
	top.add_child(names)
	var price := Label.new()
	price.name = node_name + "Price"
	price.theme_type_variation = "PriceLabel"
	price.text = PRICE_PLACEHOLDER
	price.size_flags_horizontal = Control.SIZE_SHRINK_END
	price.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top.add_child(price)
	card.add_child(top)
	card.add_child(UI.divider())
	for point in points:
		card.add_child(UI.bullet(tr(point)))
	var buy := UI.button(tr("btn_buy"), true)
	buy.name = "Buy" + node_name
	buy.disabled = true
	buy.pressed.connect(handler)
	card.add_child(buy)
	return UI.card_panel(card)


func _refresh() -> void:
	if not is_inside_tree():
		return
	_price("Credit", Billing.CREDIT)
	_price("Pack3", Billing.PACK3)
	_price("Pack5", Billing.PACK5)
	_price("Unlimited", Billing.UNLIMITED)
	var state := Billing.price_state
	(find_child("PriceLoading", true, false) as Control).visible = state == "loading"
	(find_child("PricesFailed", true, false) as Control).visible = state == "failed"
	var diagnostic := find_child("PriceDiagnostic", true, false) as Label
	var copy := find_child("PriceDiagnosticCopy", true, false) as Button
	var show_detail := Billing.price_diagnostic_allowed(OS.is_debug_build(), Billing.show_price_diagnostic, state, Billing.price_diagnostic, false)
	if diagnostic:
		diagnostic.text = Billing.price_diagnostic
		diagnostic.visible = show_detail
	if copy:
		copy.visible = show_detail
	var live := find_child("PriceStage", true, false) as Label
	if live:
		live.text = Billing.price_diagnostic
		live.visible = Billing.price_diagnostic_allowed(OS.is_debug_build(), Billing.show_price_diagnostic, state, Billing.price_diagnostic, true)
	var balance := find_child("CreditBalance", true, false) as Label
	if balance:
		var balance_text := _credit_balance_text()
		balance.text = balance_text
		balance.visible = balance_text != ""
	var entitlement := find_child("Entitlement", true, false) as Label
	var owned := Billing.has_unlimited()
	var text := ""
	if owned:
		text = tr("pay_status_unlimited")
	elif Billing.credits > 0:
		text = tr("pay_status_credits") % Billing.credits
	elif Profile.successful_patterns >= 1:
		text = tr("pay_status_used")
	entitlement.text = text
	entitlement.visible = text != ""
	# Owners keep the saved flag after a relaunch, so no Buy button invites a second purchase.
	if owned:
		for node_name in ["BuyUnlimited", "BuyCredit", "BuyPack3", "BuyPack5"]:
			var buy := find_child(node_name, true, false) as Button
			if buy:
				buy.disabled = true


## Hidden on the unused free pattern when nothing has been bought.
func _credit_balance_text() -> String:
	if Billing.has_unlimited():
		return tr("pay_balance_unlimited")
	var count := Billing.pattern_credits()
	if count == 0 and Profile.successful_patterns < 1:
		return ""
	return tr("pay_balance_credits") % count


func _price(node_name: String, product_id: String) -> void:
	var label := find_child(node_name + "Price", true, false) as Label
	var buy := find_child("Buy" + node_name, true, false) as Button
	if label == null:
		return
	var text := Billing.price_text(product_id)
	label.text = text if text != "" else PRICE_PLACEHOLDER
	if buy:
		buy.disabled = text == ""


func _buy_credit() -> void:
	await _buy(Billing.CREDIT)


func _buy_pack3() -> void:
	await _buy(Billing.PACK3)


func _buy_pack5() -> void:
	await _buy(Billing.PACK5)


func _buy_unlimited() -> void:
	await _buy(Billing.UNLIMITED)


func _buy(product_id: String) -> void:
	NativeBridge.log_event("buy_tapped", {"product_id": product_id})
	var result: Dictionary = await Billing.buy(product_id, router.api)
	if result.get("ok", false):
		_done("pay_bought")
	else:
		_fail(result)


func _restore() -> void:
	NativeBridge.log_event("restore_tapped", {})
	var result: Dictionary = await Billing.restore(router.api)
	if result.get("empty", false):
		NativeBridge.log_event("restore_result", {"result": "empty"})
		_note("pay_nothing")
	elif result.get("ok", false):
		NativeBridge.log_event("restore_result", {"result": "restored"})
		_done("pay_restored" if Billing.has_unlimited() or Billing.credits > 0 else "pay_revoked")
	else:
		NativeBridge.log_event("restore_result", {"result": "failed"})
		_fail(result)


func _redeem(code: String) -> void:
	var result: Dictionary = await Billing.redeem(code, router.api)
	if result.get("ok", false):
		_done("pay_bought")
	else:
		_fail(result)


func _done(key: String) -> void:
	_note(key)
	if session().get("awaiting_purchase", false):
		session().retry_draft = true
		session().erase("awaiting_purchase")
		router.back()


func _note(key: String) -> void:
	var status := find_child("PayStatus", true, false) as Label
	if status:
		status.text = tr(key)
		status.visible = key != ""
	show_error(find_child("PayError", true, false), "")


func _fail(result: Dictionary) -> void:
	var cancelled := Billing.is_user_cancelled(result)
	if not cancelled and (result.has("stage") or result.has("responseCode") or result.has("platform")):
		Billing._log_billing_error(result)
	var key := "err_pay_code" if str(result.get("error", "")) == "input" else "err_pay_verify"
	if cancelled:
		key = ""
	show_error(find_child("PayError", true, false), key)
