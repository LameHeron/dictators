class_name McpServer
extends RefCounted
## A Model Context Protocol server (JSON-RPC 2.0) with tools only. Transports
## (McpStdio, McpHttp) pass it the text of each message; it answers through
## the callable they give. A tool may answer later (async), e.g. one that waits
## for the player's turn.
##
## Tool callables: sync  fn(args: Dictionary) -> Variant
##                 async fn(args: Dictionary, done: Callable) -> void, done.call(result)
## A result is a String (sent as is) or anything JSON-safe (sent as JSON text).
## A Dictionary with "error" marks the call as failed (isError).

const PROTOCOLS: Array[String] = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

var server_name: String = "dictators"
var server_version: String = ""
var instructions: String = ""
var tools: Array[Dictionary] = []      # { name, description, schema, fn, async }


## Registers a tool. props: JSON Schema properties; required: names of required ones.
func add_tool(tool_name: String, description: String, props: Dictionary, required: Array, fn: Callable, is_async: bool = false) -> void:
	var schema: Dictionary = {"type": "object", "properties": props}
	if not required.is_empty():
		schema["required"] = required
	tools.append({"name": tool_name, "description": description, "schema": schema, "fn": fn, "async": is_async})


func find_tool(tool_name: String) -> Dictionary:
	for t: Dictionary in tools:
		if str(t["name"]) == tool_name:
			return t
	return {}


## Handles the text of one message (or a batch); `reply` gets the response text
## (never called for notifications). Malformed JSON gets a parse error.
func handle_text(text: String, reply: Callable) -> void:
	var json := JSON.new()   # an instance: bad input is answered, not logged as an engine error
	var parsed: Variant = json.data if json.parse(text) == OK else null
	if parsed == null:
		reply.call(JSON.stringify(_error_msg(null, -32700, "Parse error")))
		return
	if parsed is Array:
		var batch: Array = parsed
		var pending: Array = [batch.size()]
		var out: Array = []
		if batch.is_empty():
			reply.call(JSON.stringify(_error_msg(null, -32600, "Invalid Request")))
			return
		for m: Variant in batch:
			handle(m, func(r: Variant) -> void:
				if r != null:
					out.append(r)
				pending[0] -= 1
				if int(pending[0]) == 0 and not out.is_empty():
					reply.call(JSON.stringify(out)))
		return
	handle(parsed, func(r: Variant) -> void:
		if r != null:
			reply.call(JSON.stringify(r)))


## Handles one parsed message; `reply` gets the response Dictionary, or null
## for a notification (nothing to send).
func handle(msg: Variant, reply: Callable) -> void:
	if not msg is Dictionary:
		reply.call(_error_msg(null, -32600, "Invalid Request"))
		return
	var m: Dictionary = msg
	var method: String = str(m.get("method", ""))
	var is_note: bool = not m.has("id")
	var id: Variant = m.get("id")
	if id is float and float(id) == floorf(float(id)):
		id = int(id)   # JSON numbers parse as floats: answer 1, not 1.0
	var params: Dictionary = m.get("params", {}) as Dictionary if m.get("params") is Dictionary else {}
	if method.is_empty():
		# A response from the client (we send no requests) or garbage.
		reply.call(null if is_note else _error_msg(id, -32600, "Invalid Request"))
		return
	if is_note:
		reply.call(null)
		return
	match method:
		"initialize":
			var want: String = str(params.get("protocolVersion", ""))
			var res: Dictionary = {
				"protocolVersion": want if PROTOCOLS.has(want) else PROTOCOLS[0],
				"capabilities": {"tools": {"listChanged": false}},
				"serverInfo": {"name": server_name, "version": server_version},
			}
			if not instructions.is_empty():
				res["instructions"] = instructions
			reply.call(_result(id, res))
		"ping":
			reply.call(_result(id, {}))
		"tools/list":
			var list: Array = []
			for t: Dictionary in tools:
				list.append({"name": t["name"], "description": t["description"], "inputSchema": t["schema"]})
			reply.call(_result(id, {"tools": list}))
		"tools/call":
			var t2: Dictionary = find_tool(str(params.get("name", "")))
			if t2.is_empty():
				reply.call(_error_msg(id, -32602, "Unknown tool: %s" % str(params.get("name", ""))))
				return
			var args: Dictionary = params.get("arguments", {}) as Dictionary if params.get("arguments") is Dictionary else {}
			var finish := func(r: Variant) -> void: reply.call(_result(id, tool_result(r)))
			if bool(t2["async"]):
				(t2["fn"] as Callable).call(args, finish)
			else:
				finish.call((t2["fn"] as Callable).call(args))
		"resources/list":
			reply.call(_result(id, {"resources": []}))
		"prompts/list":
			reply.call(_result(id, {"prompts": []}))
		_:
			reply.call(_error_msg(id, -32601, "Method not found: %s" % method))


## The CallToolResult for a tool's return value.
static func tool_result(r: Variant) -> Dictionary:
	var failed: bool = r is Dictionary and (r as Dictionary).has("error")
	var text: String = r if r is String else JSON.stringify(plain_numbers(r))
	return {"content": [{"type": "text", "text": text}], "isError": failed}


## Whole floats become ints (JSON numbers parse as floats in Godot: 30, not 30.0).
static func plain_numbers(v: Variant) -> Variant:
	if v is float and is_finite(float(v)) and float(v) == floorf(float(v)) and absf(float(v)) < 9.0e15:
		return int(v)
	if v is Dictionary:
		var out: Dictionary = {}
		for k: Variant in v:
			out[k] = plain_numbers((v as Dictionary)[k])
		return out
	if v is Array:
		return (v as Array).map(func(x: Variant) -> Variant: return plain_numbers(x))
	return v


static func _result(id: Variant, res: Dictionary) -> Dictionary:
	return {"jsonrpc": "2.0", "id": id, "result": res}


static func _error_msg(id: Variant, code: int, text: String) -> Dictionary:
	return {"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": text}}
