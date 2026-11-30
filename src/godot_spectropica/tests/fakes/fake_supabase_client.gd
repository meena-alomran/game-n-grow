extends Node
## Test double for the SupabaseClient autoload. It never touches the network: it records
## every call and answers from a queue the test fills in advance. Same public surface as
## Auth/supabase_client.gd (request, failure). Used only by the isolated test project
## that tests/run_auth_tests.ps1 builds.

## One entry per request: {"method", "path", "body", "token", "headers"}
var calls: Array = []
## Dictionaries returned by request(), first in first out.
var queue: Array = []


func request(method: HTTPClient.Method, path: String, body: Variant = null,
		access_token: String = "", extra_headers: PackedStringArray = PackedStringArray()) -> Dictionary:
	calls.append({"method": method, "path": path, "body": body, "token": access_token,
		"headers": extra_headers})
	await get_tree().process_frame # behave like a real asynchronous request
	if queue.is_empty():
		return failure(0, "network", "fake: nothing queued", true)
	return queue.pop_front()


func reset() -> void:
	calls.clear()
	queue.clear()


static func failure(status: int, error_code: String, message: String, network_error: bool = false) -> Dictionary:
	return {"ok": false, "status": status, "data": null, "error_code": error_code,
		"message": message, "network_error": network_error}


static func success(data: Variant, status: int = 200) -> Dictionary:
	return {"ok": true, "status": status, "data": data, "error_code": "",
		"message": "", "network_error": false}
