class_name McpFriend
extends Node
## An AI friend's seat: a FriendSeat with its MCP tools served over stdio
## and/or HTTP. Started by the game with
##   godot --headless --quiet --path apps/desktop -- --mcp [--mcp-http=PORT] [--mcp-join=<link>] [--mcp-name=Claude]
## (see docs/mcp.md). --mcp serves stdio (the AI client launches the process);
## --mcp-http=PORT serves http://127.0.0.1:PORT/mcp (start it yourself; with
## --mcp-http alone stdin is not read).

var data: GameData
var stdio: bool = true
var http_port: int = -1               # -1: no HTTP
var join_link: String = ""
var player_name: String = "AI friend"
var lang: String = "en"
var version: String = ""

var server: McpServer
var seat: FriendSeat
var tools: FriendTools
var http: McpHttp = null


func _ready() -> void:
	seat = FriendSeat.new()
	seat.name = "Seat"
	seat.data = data
	seat.player_name = player_name
	add_child(seat)
	server = McpServer.new()
	server.server_name = "dictators"
	server.server_version = version
	tools = FriendTools.new()
	tools.seat = seat
	tools.lang = lang
	tools.register(server)
	if stdio:
		var io := McpStdio.new()
		io.name = "Stdio"
		io.server = server
		# The client closed the pipe: the seat is no longer played.
		io.closed.connect(func() -> void: get_tree().quit())
		add_child(io)
	if http_port >= 0:
		http = McpHttp.new()
		http.name = "Http"
		http.server = server
		add_child(http)
		var err: Error = http.listen(http_port)
		if err != OK:
			push_error("MCP: cannot listen on port %d (%s)" % [http_port, error_string(err)])
		else:
			printerr("MCP: http://127.0.0.1:%d/mcp" % http.port)
	if not join_link.is_empty():
		var e: String = seat.join(join_link, player_name)
		if not e.is_empty():
			push_error("MCP: cannot join %s: %s" % [join_link, e])


func _process(_delta: float) -> void:
	tools.poll()


## Reads --mcp* options from the user arguments (key -> value, as App parses them).
func configure(args: Dictionary) -> void:
	stdio = args.has("mcp") or not args.has("mcp-http")
	if args.has("mcp-http"):
		http_port = int(str(args["mcp-http"]))
	join_link = str(args.get("mcp-join", ""))
	if args.has("mcp-name"):
		player_name = str(args["mcp-name"])
	if args.has("lang"):
		lang = str(args["lang"])
