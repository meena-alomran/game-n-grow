extends SceneTree
## Tests the REAL Auth/supabase_client.gd against tests/fakes/mock_supabase_server.py on
## 127.0.0.1:8765 (started by tests/run_auth_tests.ps1). Never touches Supabase.

var _passed := 0
var _failed := 0
var _client: Node


func _initialize() -> void:
	_run()


func _ok(condition: bool, label: String) -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: " + label)


func _run() -> void:
	await process_frame # let the tree finish starting before using nodes
	_client = root.get_node("SupabaseClient")

	var ok_reply: Dictionary = await _client.request(HTTPClient.METHOD_GET, "/auth/v1/ok")
	_ok(ok_reply["ok"] and ok_reply["status"] == 200, "200 is ok")
	_ok(ok_reply["data"] is Dictionary and ok_reply["data"]["hello"] == "world", "JSON body is parsed")
	_ok(ok_reply["error_code"] == "" and not ok_reply["network_error"], "no error fields on success")

	var empty: Dictionary = await _client.request(HTTPClient.METHOD_POST, "/auth/v1/empty")
	_ok(empty["ok"] and empty["status"] == 204 and empty["data"] == null, "204 with no body is ok and data is null")

	var dup: Dictionary = await _client.request(HTTPClient.METHOD_POST, "/auth/v1/dup", {"a": 1})
	_ok(not dup["ok"] and dup["status"] == 422, "422 is not ok")
	_ok(dup["error_code"] == "user_already_exists", "Auth error_code is used (not the numeric code)")
	_ok(dup["message"] == "User already registered" and not dup["network_error"], "msg is extracted")

	var denied: Dictionary = await _client.request(HTTPClient.METHOD_GET, "/rest/v1/denied")
	_ok(not denied["ok"] and denied["status"] == 403 and denied["error_code"] == "42501",
		"data-API string code is used as error_code")

	var limit: Dictionary = await _client.request(HTTPClient.METHOD_POST, "/auth/v1/limit")
	_ok(limit["status"] == 429 and limit["error_code"] == "over_request_rate_limit",
		"429 without a code becomes over_request_rate_limit")

	var text: Dictionary = await _client.request(HTTPClient.METHOD_GET, "/auth/v1/text")
	_ok(text["ok"] and text["data"] == null, "a non-JSON 200 body does not crash; data is null")

	var boom: Dictionary = await _client.request(HTTPClient.METHOD_GET, "/auth/v1/boom")
	_ok(not boom["ok"] and boom["status"] == 500 and boom["error_code"] == "", "500 with an HTML body")

	var missing: Dictionary = await _client.request(HTTPClient.METHOD_GET, "/rest/v1/nothing")
	_ok(missing["status"] == 404 and missing["error_code"] == "PGRST125", "404 maps the data-API code")

	# Headers actually sent
	var anon: Dictionary = await _client.request(HTTPClient.METHOD_GET, "/auth/v1/echo")
	_ok(anon["data"]["apikey"] == "test-key-not-real", "apikey header is the publishable key")
	_ok(anon["data"]["authorization"] == "Bearer test-key-not-real", "no user token -> the publishable key is the bearer")
	_ok(anon["data"]["content_type"] == "application/json", "content type is JSON")
	_ok(anon["data"]["body"] == "", "a null body sends nothing")

	var signed: Dictionary = await _client.request(HTTPClient.METHOD_POST, "/auth/v1/echo",
		{"email": "a@example.com", "n": 1}, "user-token-123", PackedStringArray(["Prefer: return=representation"]))
	_ok(signed["data"]["authorization"] == "Bearer user-token-123", "a user token replaces the bearer")
	_ok(signed["data"]["apikey"] == "test-key-not-real", "apikey stays the publishable key")
	_ok(signed["data"]["prefer"] == "return=representation", "extra headers are sent")
	_ok(signed["data"]["method"] == "POST", "method is POST")
	var echoed = JSON.parse_string(signed["data"]["body"])
	_ok(echoed is Dictionary and echoed["email"] == "a@example.com", "request body round-trips as JSON")

	# Server gone: a clean network error, no crash.
	await _client.request(HTTPClient.METHOD_POST, "/__quit")
	await create_timer(0.5).timeout
	var gone: Dictionary = await _client.request(HTTPClient.METHOD_GET, "/auth/v1/ok")
	_ok(not gone["ok"] and gone["network_error"] and gone["error_code"] == "network" and gone["status"] == 0,
		"an unreachable server gives network_error / code 'network' / status 0")

	print("supabase_client_test: %d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
