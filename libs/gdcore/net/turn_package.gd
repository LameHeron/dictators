class_name TurnPackage
extends RefCounted
## A signed turn of a network game, the same for play by email and direct play.
##
## Envelope (zstd-compressed JSON): { "body": <JSON text>, "sig": <base64> }.
## The signature covers the exact body text, so no re-encoding can change it.
## Body: {
##   v, kind: "start" | "turn" | "skip", game: NetGame.meta(), seq, prev (hash of the
##   previous body), from (seat that sent it), turn, current (player to move next),
##   sent, deadline (unix seconds, 0 = no limit), commands (what `from` did, see
##   Commands), key (the sender's public key, PEM), state (canonical JSON of the
##   world after the turn), state_sha (SHA-256 of the state text), state_hash
##   (Commands.state_hash: the rules state, used to check a replay) }
## Text form for mail bodies and files: base64 between BEGIN/END lines.

const VERSION: int = 1
const BEGIN: String = "-----BEGIN DICTATORS TURN-----"
const END: String = "-----END DICTATORS TURN-----"
const FILE_EXT: String = "cdturn"
const LINE: int = 76


static func new_key() -> CryptoKey:
	return Crypto.new().generate_rsa(2048)


static func public_pem(key: CryptoKey) -> String:
	return key.save_to_string(true)


static func sign_text(text: String, key: CryptoKey) -> String:
	return Marshalls.raw_to_base64(Crypto.new().sign(HashingContext.HASH_SHA256, text.sha256_buffer(), key))


static func verify_text(text: String, sig_b64: String, pem: String) -> bool:
	if pem.is_empty() or sig_b64.is_empty():
		return false
	var pub := CryptoKey.new()
	if pub.load_from_string(pem, true) != OK:
		return false
	return Crypto.new().verify(HashingContext.HASH_SHA256, text.sha256_buffer(), Marshalls.base64_to_raw(sig_b64), pub)


## Signs a body and packs it into envelope bytes.
static func seal(body: Dictionary, key: CryptoKey) -> PackedByteArray:
	var text: String = Commands.canonical_json(body)
	var env: Dictionary = {"body": text, "sig": sign_text(text, key)}
	return pack_bytes(JSON.stringify(env).to_utf8_buffer())


## Unpacks envelope bytes: { body_text, body, sig, hash } or {} when they are damaged.
static func open(bytes: PackedByteArray) -> Dictionary:
	var raw: PackedByteArray = unpack_bytes(bytes)
	if raw.is_empty():
		return {}
	var env: Variant = JSON.parse_string(raw.get_string_from_utf8())
	if not env is Dictionary or not (env as Dictionary).has("body"):
		return {}
	var text: String = str((env as Dictionary)["body"])
	var body: Variant = JSON.parse_string(text)
	if not body is Dictionary:
		return {}
	return {"body_text": text, "body": body, "sig": str((env as Dictionary).get("sig", "")), "hash": text.sha256_text()}


static func verify(pkg: Dictionary, pem: String) -> bool:
	return verify_text(str(pkg.get("body_text", "")), str(pkg.get("sig", "")), pem)


## zstd with the plain size in front (4 bytes, little endian).
static func pack_bytes(raw: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(4)
	out.encode_u32(0, raw.size())
	out.append_array(raw.compress(FileAccess.COMPRESSION_ZSTD))
	return out


static func unpack_bytes(bytes: PackedByteArray) -> PackedByteArray:
	if bytes.size() < 5:
		return PackedByteArray()
	var size: int = bytes.decode_u32(0)
	if size <= 0 or size > 512 * 1024 * 1024:
		return PackedByteArray()
	return bytes.slice(4).decompress(size, FileAccess.COMPRESSION_ZSTD)


## Text form: a header line for people, then base64 lines.
static func armor(bytes: PackedByteArray, header: String = "") -> String:
	var b64: String = Marshalls.raw_to_base64(bytes)
	var lines: PackedStringArray = [BEGIN]
	if not header.is_empty():
		lines.append(header.replace("\n", " "))
	var i := 0
	while i < b64.length():
		lines.append(b64.substr(i, LINE))
		i += LINE
	lines.append(END)
	return "\n".join(lines) + "\n"


## Envelope bytes from text pasted from a mail (quotes and line breaks of mail
## clients are tolerated); empty when there is no turn in the text.
static func dearmor(text: String) -> PackedByteArray:
	var start: int = text.find(BEGIN)
	if start < 0:
		return PackedByteArray()
	var stop: int = text.find(END, start)
	if stop < 0:
		return PackedByteArray()
	var b64 := ""
	for line: String in text.substr(start + BEGIN.length(), stop - start - BEGIN.length()).split("\n"):
		var l: String = line.strip_edges().lstrip("> ").strip_edges()
		if l.is_empty() or l.contains(" ") or l.contains(":"):
			continue
		b64 += l
	if b64.is_empty():
		return PackedByteArray()
	return Marshalls.base64_to_raw(b64)


## A file or pasted text: armored text or raw envelope bytes.
static func read_any(bytes: PackedByteArray) -> PackedByteArray:
	var head: String = bytes.slice(0, mini(bytes.size(), 4096)).get_string_from_utf8()
	if head.contains(BEGIN) or bytes.get_string_from_utf8().contains(BEGIN):
		return dearmor(bytes.get_string_from_utf8())
	return bytes
