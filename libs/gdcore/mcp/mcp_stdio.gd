class_name McpStdio
extends Node
## MCP over standard input and output: one JSON-RPC message per line.
## Godot prints its banner and any print() to stdout, so the process must run
## with --quiet: stdout stays silent and only this transport writes to it
## (it switches Engine.print_to_stdout on for its own lines).
## Lines are read on a thread; messages are handled on the main thread.

signal closed

const BUFFER: int = 16 * 1024 * 1024   # longest line read at once
const EOF_EMPTY_READS: int = 64        # empty reads in a row that mean the input closed

var server: McpServer

var _thread: Thread
var _mutex := Mutex.new()
var _lines: PackedStringArray = []
var _eof: bool = false
var _partial: String = ""


func _ready() -> void:
	Engine.print_to_stdout = false
	_thread = Thread.new()
	_thread.start(_read_loop)


func _read_loop() -> void:
	# read_string_from_stdin works like fgets: it strips the line break, gives a
	# long line in pieces of BUFFER - 1 bytes and gives "" both for an empty
	# line and at the end of input; the end is a burst of empty reads.
	var empties := 0
	while true:
		var s: String = OS.read_string_from_stdin(BUFFER)
		if s.is_empty():
			empties += 1
			if empties >= EOF_EMPTY_READS:
				break
			continue
		empties = 0
		var whole: String = _partial + s
		if s.to_utf8_buffer().size() >= BUFFER - 1:
			_partial = whole
			continue
		_partial = ""
		_mutex.lock()
		_lines.append(whole)
		_mutex.unlock()
	_mutex.lock()
	_eof = true
	_mutex.unlock()


func _process(_delta: float) -> void:
	_mutex.lock()
	var batch: PackedStringArray = _lines
	_lines = []
	var eof: bool = _eof
	_mutex.unlock()
	for line: String in batch:
		var l: String = line.strip_edges()
		if not l.is_empty():
			server.handle_text(l, write)
	if eof:
		set_process(false)
		_thread.wait_to_finish()
		closed.emit()


## Writes one message line to stdout.
func write(text: String) -> void:
	Engine.print_to_stdout = true
	print(text)   # JSON.stringify output has no raw line breaks
	Engine.print_to_stdout = false


func _exit_tree() -> void:
	# The reading thread blocks on stdin: it is left to end with the process.
	pass
