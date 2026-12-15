extends Node
## Opt-in check of the macOS keychain backend of SyncSecrets (writes ONE generic password under the
## service "Table Imp test" into the login keychain and deletes it again):
##   DMC_TEST_KEYCHAIN=1 tools/godot.sh -s res://tools/test.gd -- res://tests/sync_keychain_test.gd
## Without DMC_TEST_KEYCHAIN=1 (or off macOS) it only checks that the keychain is NOT used.

var failures := 0


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func run() -> void:
	if OS.get_environment("DMC_TEST_KEYCHAIN") != "1" or OS.get_name() != "macOS":
		eq(SyncSecrets.backend(), "settings", "keychain unused in isolated runs")
		print("sync_keychain_test: skipped (set DMC_TEST_KEYCHAIN=1 on macOS)")
		return
	eq(SyncSecrets.backend(), "keychain", "keychain backend")
	var id := "kc-test-%d" % (randi() % 1000000)
	eq(SyncSecrets.put(id, "token", "ntn_kc \"quoted\" äö"), "keychain", "put goes to the keychain")
	eq(SyncSecrets.fetch(id, "token"), "ntn_kc \"quoted\" äö", "fetch from the keychain")
	eq((App.get_setting(SyncSecrets.SETTING, {}) as Dictionary).has(id + ":token"), false, "no copy in the settings")
	SyncSecrets.put(id, "token", "second")
	eq(SyncSecrets.fetch(id, "token"), "second", "update (-U) replaces the value")
	SyncSecrets.remove(id, "token")
	eq(SyncSecrets.fetch(id, "token"), "", "removed from the keychain")
	print("sync_keychain_test: %s" % ("ok" if failures == 0 else "FAILED"))
