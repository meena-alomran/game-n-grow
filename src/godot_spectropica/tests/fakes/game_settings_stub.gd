extends Node
## Stand-in for the GameSettings autoload in the isolated test project. Only what the
## auth code reads: the project URL / key constants and is_remote_configured().
## Never connects anywhere.

const SUPABASE_URL := "http://127.0.0.1:8765" # the local mock server used by the gateway test
const SUPABASE_ANON_KEY := "test-key-not-real"


func is_remote_configured() -> bool:
	return true
