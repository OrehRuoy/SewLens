class_name AppInfo
extends RefCounted
## Store review links and the feedback endpoint.
## Do not print or log WEB3FORMS_ACCESS_KEY.

const WEB3FORMS_URL := "https://api.web3forms.com/submit"
const WEB3FORMS_ACCESS_KEY := "ca517ec5-94bf-4b80-a332-8010cb6cc4f9"
const IOS_REVIEW_URL := "https://apps.apple.com/app/id6830324321?action=write-review"
const ANDROID_REVIEW_URL := "https://play.google.com/store/apps/details?id=com.sewlens.app"


static func app_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", ""))


static func store_review_url(on_ios: bool) -> String:
	return IOS_REVIEW_URL if on_ios else ANDROID_REVIEW_URL
