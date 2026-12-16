class_name AiFriendScreen
extends Node
## Main menu -> "AI friend (MCP)": how to connect an AI (Claude, ChatGPT, Grok)
## to the game's MCP seat (libs/gdcore/mcp, docs/mcp.md). Shows the exact
## command for this copy of the game, ready to copy, short steps for each AI
## and a link to the full guide on GitHub.

const GUIDE_URL: String = "https://github.com/LameHeron/dictators/blob/main/docs/mcp.md"
const AIS: Array[String] = ["claude", "chatgpt", "grok"]

var app: Node
var _box: VBoxContainer
var _tab_box: VBoxContainer
var _tabs: HBoxContainer
var _ai: String = "claude"
var _name_edit: LineEdit


static func open(parent: Node, app_: Node) -> AiFriendScreen:
	var box: VBoxContainer = UiKit.modal(parent, Vector2(760, 0))
	var s := AiFriendScreen.new()
	s.name = "AiFriend"
	s.app = app_
	s._box = box
	# The node sits on the modal's root: _build() clears the box.
	var n: Node = box
	while n != null and n.name != "Modal":
		n = n.get_parent()
	(n if n != null else parent).add_child(s)
	s._build()
	return s


## The program and arguments that start the MCP seat of this copy of the game.
static func launch_args(player_name: String) -> PackedStringArray:
	var out: PackedStringArray = [program_path(), "--headless", "--quiet"]
	# An exported game carries its project; the editor binary needs the folder.
	if not OS.has_feature("template"):
		out.append_array(["--path", ProjectSettings.globalize_path("res://").trim_suffix("/")])
	out.append_array(["--", "--mcp"])
	if not player_name.strip_edges().is_empty():
		out.append("--mcp-name=" + player_name.strip_edges())
	return out


## The program an AI app starts. On Windows the game is a window program
## without standard input and output, so the console wrapper exported next to
## it (Dictators.console.exe, or Godot's *_console.exe) is used.
static func program_path() -> String:
	var exe: String = OS.get_executable_path()
	if OS.get_name() == "Windows":
		var base: String = exe.get_basename()
		for c: String in [base + ".console.exe", base + "_console.exe"]:
			if FileAccess.file_exists(c):
				return c
	return exe


## Arguments as one shell line (quoted where needed): POSIX shells, or
## PowerShell and cmd on Windows (plain double quotes, backslashes kept).
static func shell_line(args: PackedStringArray) -> String:
	var windows: bool = OS.get_name() == "Windows"
	var parts: PackedStringArray = []
	for a: String in args:
		if a.is_empty() or a.contains(" ") or a.contains("'") or a.contains("\"") or a.contains("$") or a.contains("&") or a.contains("("):
			if windows:
				parts.append("\"%s\"" % a.replace("\"", "\\\""))
			else:
				parts.append("\"%s\"" % a.replace("\\", "\\\\").replace("\"", "\\\"").replace("$", "\\$"))
		else:
			parts.append(a)
	return " ".join(parts)


## The mcpServers entry of a JSON config (Claude Desktop and others).
static func json_config(args: PackedStringArray) -> String:
	var rest: Array = Array(args.slice(1))
	return JSON.stringify({"mcpServers": {"dictators": {"command": args[0], "args": rest}}}, "  ", false)


## Where Claude Desktop keeps its config on this system.
static func claude_config_path() -> String:
	match OS.get_name():
		"Windows":
			return "%APPDATA%\\Claude\\claude_desktop_config.json"
		"macOS":
			return "~/Library/Application Support/Claude/claude_desktop_config.json"
	return "~/.config/Claude/claude_desktop_config.json"


func _build() -> void:
	UiKit.clear(_box)
	_box.add_child(UiKit.title(Data.t("ai_title")))
	_box.add_child(_text(Data.t("ai_intro"), 14))
	var name_row := UiKit.hbox(8)
	name_row.add_child(UiKit.label(Data.t("ai_name"), 14))
	_name_edit = LineEdit.new()
	_name_edit.text = "Claude" if _ai == "claude" else ("ChatGPT" if _ai == "chatgpt" else "Grok")
	_name_edit.custom_minimum_size.x = 220
	_name_edit.text_changed.connect(func(_t: String) -> void: _fill_tab())
	name_row.add_child(_name_edit)
	_box.add_child(name_row)
	_tabs = UiKit.hbox(6)
	_box.add_child(_tabs)
	for ai: String in AIS:
		var b: Button = UiKit.primary(Data.t("ai_tab_" + ai), func() -> void: _pick(ai)) if ai == _ai else UiKit.button(Data.t("ai_tab_" + ai), func() -> void: _pick(ai))
		b.custom_minimum_size.x = 140
		_tabs.add_child(b)
	_tab_box = UiKit.vbox(8)
	_box.add_child(_tab_box)
	_fill_tab()
	_box.add_child(UiKit.divider())
	_box.add_child(UiKit.label(Data.t("ai_then"), 15, UiKit.ACCENT))
	_box.add_child(_text(Data.t("ai_steps"), 13))
	var row := UiKit.hbox(8)
	_box.add_child(row)
	row.add_child(UiKit.primary(Data.t("ai_host_now"), func() -> void:
		_close()
		app.call("show_multiplayer", "")))
	row.add_child(UiKit.button(Data.t("ai_guide"), func() -> void: OS.shell_open(GUIDE_URL)))
	row.add_child(UiKit.button(Data.t("menu_back"), _close))


func _pick(ai: String) -> void:
	_ai = ai
	_build()


func _fill_tab() -> void:
	if _tab_box == null:
		return
	UiKit.clear(_tab_box)
	var args: PackedStringArray = launch_args(_name_edit.text)
	var line: String = shell_line(args)
	match _ai:
		"claude":
			_tab_box.add_child(UiKit.label(Data.t("ai_claude_code"), 14, UiKit.ACCENT))
			_copy_field("claude mcp add dictators -- " + line)
			if OS.get_name() == "Linux":
				_tab_box.add_child(_text(Data.t("ai_claude_desktop_linux"), 12, UiKit.MUTED))
			else:
				_tab_box.add_child(UiKit.label(Data.t("ai_claude_desktop"), 14, UiKit.ACCENT))
				_tab_box.add_child(_text(Data.t("ai_config_file", [claude_config_path()]), 12, UiKit.MUTED))
				_copy_field(json_config(args), true)
		"chatgpt":
			_tab_box.add_child(UiKit.label(Data.t("ai_chatgpt_desktop"), 14, UiKit.ACCENT))
			_copy_field(line)
			_tab_box.add_child(UiKit.label(Data.t("ai_chatgpt_codex"), 14, UiKit.ACCENT))
			_copy_field("codex mcp add dictators -- " + line)
		"grok":
			_tab_box.add_child(UiKit.label(Data.t("ai_grok_cli"), 14, UiKit.ACCENT))
			_copy_field("grok mcp add dictators -- " + line)
			_tab_box.add_child(_text(Data.t("ai_grok_web"), 12, UiKit.MUTED))
	_tab_box.add_child(_text(Data.t("ai_note_" + _ai), 12, UiKit.MUTED))
	_tab_box.add_child(_text(Data.t("ai_http_note"), 12, UiKit.MUTED))


## A read-only field (one line or a block) with a Copy button.
func _copy_field(text: String, multi: bool = false) -> void:
	var row := UiKit.hbox(8)
	var field: Control
	if multi:
		var te := TextEdit.new()
		te.text = text
		te.editable = false
		te.custom_minimum_size = Vector2(600, 150)
		field = te
	else:
		var le := LineEdit.new()
		le.text = text
		le.editable = false
		le.custom_minimum_size.x = 600
		le.caret_column = 0
		field = le
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(field)
	var copy: Button = UiKit.button(Data.t("net_copy_text"), func() -> void: DisplayServer.clipboard_set(text))
	copy.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(copy)
	_tab_box.add_child(row)


func _text(t: String, size: int, color: Color = UiKit.TEXT) -> Label:
	var l := UiKit.label(t, size, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 700
	return l


func _close() -> void:
	NetPlay.close_modal(_box)
