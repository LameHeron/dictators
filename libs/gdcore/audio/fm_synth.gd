class_name FmSynth
extends RefCounted
## Two-operator FM synthesis in the style of the OPL2 chip (AdLib / Sound Blaster)
## that early-90s DOS strategy games used for music and effects.
## Instruments and sounds come from assets/sounds/*.yaml (built to sounds.json).

const MIX_RATE: int = 22050


static func _wave(kind: String, phase: float) -> float:
	var s: float = sin(phase)
	match kind:
		"half_sine":
			return maxf(s, 0.0)
		"abs_sine":
			return absf(s)
	return s


## ADSR level at time t (seconds) for a note released at t_off.
static func _env(op: Dictionary, t: float, t_off: float) -> float:
	var a: float = float(op.get("attack", 5)) / 1000.0
	var d: float = float(op.get("decay", 100)) / 1000.0
	var s: float = float(op.get("sustain", 0.7))
	var r: float = maxf(0.001, float(op.get("release", 50)) / 1000.0)
	var level: float
	var t_eval: float = minf(t, t_off)
	if t_eval < a:
		level = t_eval / maxf(a, 0.0001)
	elif t_eval < a + d:
		level = 1.0 - (1.0 - s) * (t_eval - a) / maxf(d, 0.0001)
	else:
		level = s
	if t > t_off:
		level *= maxf(0.0, 1.0 - (t - t_off) / r)
	return level


## Renders one sound description to mono samples in -1..1.
static func render(sound: Dictionary, rate: int = MIX_RATE) -> PackedFloat32Array:
	var voices: Array = sound.get("voices", [])
	var total_ms := 0.0
	for v: Dictionary in voices:
		var ms := 0.0
		for n: Dictionary in v.get("notes", []):
			ms += float(n.get("ms", 0))
		var inst: Dictionary = v.get("instrument", {})
		ms += float((inst.get("carrier", {}) as Dictionary).get("release", 50))
		total_ms = maxf(total_ms, ms)
	var out := PackedFloat32Array()
	out.resize(int(total_ms * float(rate) / 1000.0) + 1)
	for v2: Dictionary in voices:
		_render_voice(v2, rate, out)
	var volume: float = float(sound.get("volume", 0.5))
	for i: int in out.size():
		out[i] = tanh(out[i] * volume)
	return out


static func _render_voice(voice: Dictionary, rate: int, out: PackedFloat32Array) -> void:
	var inst: Dictionary = voice.get("instrument", {})
	var car: Dictionary = inst.get("carrier", {})
	var mod: Dictionary = inst.get("modulator", {})
	var fb: float = float(inst.get("feedback", 0.0))
	var car_ratio: float = float(car.get("ratio", 1.0))
	var mod_ratio: float = float(mod.get("ratio", 1.0))
	var mod_level: float = float(mod.get("level", 1.0))
	var car_wave: String = str(car.get("wave", "sine"))
	var mod_wave: String = str(mod.get("wave", "sine"))
	var release_s: float = float(car.get("release", 50)) / 1000.0
	var start := 0
	var inv_rate: float = 1.0 / float(rate)
	for n: Dictionary in voice.get("notes", []):
		var ms: float = float(n.get("ms", 0))
		var freq: float = float(n.get("freq", 0.0))
		var len_samples: int = int(ms * float(rate) / 1000.0)
		if freq > 0.0:
			var t_off: float = ms / 1000.0
			var tail: int = int((t_off + release_s) * float(rate))
			var pc := 0.0
			var pm := 0.0
			var prev := 0.0
			var dc: float = freq * car_ratio * inv_rate * TAU
			var dm: float = freq * mod_ratio * inv_rate * TAU
			for i: int in tail:
				var idx: int = start + i
				if idx >= out.size():
					break
				var t: float = float(i) * inv_rate
				var m: float = _wave(mod_wave, pm + prev * fb * PI) * mod_level * _env(mod, t, t_off)
				prev = m / maxf(mod_level, 0.001)
				out[idx] += _wave(car_wave, pc + m) * _env(car, t, t_off) * 0.35
				pc += dc
				pm += dm
		start += len_samples


## Wraps rendered samples into a playable 16-bit WAV stream.
static func to_stream(samples: PackedFloat32Array, rate: int = MIX_RATE) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i: int in samples.size():
		bytes.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = bytes
	return wav
