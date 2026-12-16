extends SceneTree
## Runs the local signaling server (development, LAN parties without Internet):
##   godot --headless --path apps/desktop -s res://addons/gdcore/net/signaling_main.gd -- [port]
## Then host with the signaling server ws://<this computer>:<port>.

func _initialize() -> void:
	var port: int = 8787
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() > 0 and args[0].is_valid_int():
		port = int(args[0])
	var server := SignalingServer.new()
	root.add_child(server)
	if server.start(port) != OK:
		printerr("Signaling: cannot listen on port %d" % port)
		quit(1)
		return
	print("Signaling server on ws://0.0.0.0:%d (Ctrl+C to stop)" % port)
