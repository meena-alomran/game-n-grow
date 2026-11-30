extends Node
## Thin gateway to the Supabase REST APIs (Auth under /auth/v1, data under /rest/v1).
## One place that adds the headers, applies a timeout, parses the reply and normalises
## errors, so the rest of the app never touches raw HTTP.
##
## Rules this file keeps:
##  * Never prints or logs headers, request bodies or response bodies (they can hold
##    passwords and tokens).
##  * Every call returns a Dictionary and never throws.
##  * The project URL and publishable key are read from GameSettings, so they still
##    live in one place. GameSettings and RunLog keep their own calls for now; they
##    are folded into this gateway when the game tables are locked down.
##
## Result: {
##   "ok": bool,              true for HTTP 2xx
##   "status": int,           HTTP status, 0 if there was no response
##   "data": Variant,         parsed JSON (Dictionary/Array) or null
##   "error_code": String,    Auth "error_code", else data-API "code", else "" ("network" /
##                            "not_configured" are set by this class)
##   "message": String,       server text, for debugging only, never shown to users as is
##   "network_error": bool,   true when there was no usable HTTP response
## }

const TIMEOUT_SEC := 15.0


## method is an HTTPClient.Method (e.g. HTTPClient.METHOD_POST). path starts with
## "/auth/v1/..." or "/rest/v1/...". access_token is the signed-in user's JWT; when empty
## the publishable key is used (anonymous role).
func request(method: HTTPClient.Method, path: String, body: Variant = null,
		access_token: String = "", extra_headers: PackedStringArray = PackedStringArray()) -> Dictionary:
	if not GameSettings.is_remote_configured():
		return failure(0, "not_configured", "Supabase is not configured.", true)

	var http := HTTPRequest.new()
	http.timeout = TIMEOUT_SEC
	add_child(http)

	var bearer := access_token if not access_token.is_empty() else GameSettings.SUPABASE_ANON_KEY
	var headers := PackedStringArray([
		"apikey: " + GameSettings.SUPABASE_ANON_KEY,
		"Authorization: Bearer " + bearer,
		"Content-Type: application/json",
	])
	headers.append_array(extra_headers)
	var payload := "" if body == null else JSON.stringify(body)

	var err := http.request(GameSettings.SUPABASE_URL + path, headers, method, payload)
	if err != OK:
		http.queue_free()
		return failure(0, "network", "Request could not start.", true)

	var response: Array = await http.request_completed
	http.queue_free()

	var result_code: int = response[0]
	var status: int = response[1]
	var raw: PackedByteArray = response[3]
	if result_code != HTTPRequest.RESULT_SUCCESS:
		return failure(0, "network", "No response from the server.", true)

	var data: Variant = null
	var text := raw.get_string_from_utf8()
	if not text.is_empty():
		var json := JSON.new() # unlike JSON.parse_string, a non-JSON body doesn't log an engine error
		if json.parse(text) == OK:
			data = json.data

	var ok := status >= 200 and status < 300
	if ok:
		return {"ok": true, "status": status, "data": data, "error_code": "",
			"message": "", "network_error": false}

	var code := _error_code_of(data)
	if code.is_empty() and status == 429:
		code = "over_request_rate_limit"
	return {"ok": false, "status": status, "data": data, "error_code": code,
		"message": _message_of(data), "network_error": false}


static func failure(status: int, error_code: String, message: String, network_error: bool = false) -> Dictionary:
	return {"ok": false, "status": status, "data": null, "error_code": error_code,
		"message": message, "network_error": network_error}


static func _error_code_of(data: Variant) -> String:
	if data is Dictionary:
		var dict: Dictionary = data
		# Auth errors carry a string error_code and an integer code (the HTTP status);
		# data-API errors carry a string code such as "42501".
		if dict.get("error_code") is String:
			return dict["error_code"]
		if dict.get("code") is String:
			return dict["code"]
	return ""


static func _message_of(data: Variant) -> String:
	if data is Dictionary:
		var dict: Dictionary = data
		for key in ["msg", "message", "error_description"]:
			if dict.get(key) is String:
				return dict[key]
	return ""
