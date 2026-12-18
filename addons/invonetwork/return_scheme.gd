@tool
class_name InvoReturnScheme
extends EditorExportPlugin
## Registers the hosted approval's return address in Android and iOS exports.
##
## On phones the wallet opens INVO's approval page in the system browser
## (channel "app_browser"). When the player is done, the page sends the browser
## to invo-sdk-<game_id>://done, which carries nothing: it only brings your game
## back to the front, and the poll reads the result. That address cannot be
## changed, so the game must claim the invo-sdk-<game_id> scheme or the browser
## stops on an error page. This plugin adds it for every Game ID set in Project
## Settings (sandbox, production and the older single setting).
##
## Android: the intent filter goes into the main activity. Godot applies
## activity additions from plugins only with Gradle builds, so enable
## "Use Gradle Build" in the Android export preset; the export warns otherwise.
## iOS: a CFBundleURLTypes entry goes into Info.plist.

const SCHEME_PREFIX: String = "invo-sdk-"
const GAME_ID_SETTINGS: Array[String] = [
	"invonetwork/config/sandbox_game_id",
	"invonetwork/config/production_game_id",
	"invonetwork/config/game_id",
]


func _get_name() -> String:
	return "InvoReturnScheme"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	var os_name: String = platform.get_os_name()
	return os_name == "Android" or os_name == "iOS"


## Every scheme to register, one per distinct configured Game ID.
static func schemes() -> PackedStringArray:
	var out: PackedStringArray = []
	for setting: String in GAME_ID_SETTINGS:
		var scheme: String = scheme_for(str(ProjectSettings.get_setting(setting, "")))
		if not scheme.is_empty() and not (scheme in out):
			out.append(scheme)
	return out


## invo-sdk-<game_id>, or "" when the id is empty or not a valid scheme part.
static func scheme_for(game_id: String) -> String:
	var gid: String = game_id.strip_edges()
	if gid.is_empty():
		return ""
	var re: RegEx = RegEx.create_from_string("^[A-Za-z0-9.+-]+$")
	if re.search(gid) == null:
		return ""
	return (SCHEME_PREFIX + gid).to_lower()


## The <intent-filter> added inside the Android main activity.
static func android_intent_filters(p_schemes: PackedStringArray) -> String:
	var xml: String = ""
	for scheme: String in p_schemes:
		xml += ("\n<intent-filter>\n" +
				"    <action android:name=\"android.intent.action.VIEW\" />\n" +
				"    <category android:name=\"android.intent.category.DEFAULT\" />\n" +
				"    <category android:name=\"android.intent.category.BROWSABLE\" />\n" +
				"    <data android:scheme=\"%s\" />\n" +
				"</intent-filter>\n") % scheme
	return xml


## The Info.plist fragment (a key and its value) added on iOS.
static func ios_plist_content(p_schemes: PackedStringArray) -> String:
	if p_schemes.is_empty():
		return ""
	var items: String = ""
	for scheme: String in p_schemes:
		items += "\t\t\t\t<string>%s</string>\n" % scheme
	return ("<key>CFBundleURLTypes</key>\n" +
			"\t<array>\n" +
			"\t\t<dict>\n" +
			"\t\t\t<key>CFBundleURLName</key>\n" +
			"\t\t\t<string>network.invo.approval-return</string>\n" +
			"\t\t\t<key>CFBundleURLSchemes</key>\n" +
			"\t\t\t<array>\n" + items +
			"\t\t\t</array>\n" +
			"\t\t</dict>\n" +
			"\t</array>\n")


func _get_android_manifest_activity_element_contents(_platform: EditorExportPlatform,
		_debug: bool) -> String:
	return android_intent_filters(schemes())


func _export_begin(features: PackedStringArray, _is_debug: bool, _path: String,
		_flags: int) -> void:
	var list: PackedStringArray = schemes()
	if not ("android" in features or "ios" in features):
		return
	if list.is_empty():
		push_warning("[INVO] No Game ID is set, so this export cannot receive the return from " +
				"INVO's approval page (invo-sdk-<game_id>://done). Set the Game ID in the INVO dock.")
		return
	if "ios" in features:
		var plist: String = ios_plist_content(list)
		if has_method("add_apple_embedded_platform_plist_content"):
			call("add_apple_embedded_platform_plist_content", plist)
		else:
			call("add_ios_plist_content", plist)
	if "android" in features and has_method("get_option"):
		var gradle: Variant = call("get_option", "gradle_build/use_gradle_build")
		if gradle == false:
			push_warning("[INVO] Android export without Gradle build: the approval return scheme " +
					"(%s) is NOT registered, so a phone approval ends on a browser error page. " % ", ".join(list) +
					"Enable Gradle Build in the Android export preset, or add the intent filter " +
					"from the INVO README to your own manifest.")
