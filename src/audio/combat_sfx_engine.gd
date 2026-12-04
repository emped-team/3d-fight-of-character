class_name CombatSFXEngine
extends Node

## Pure-GDScript Procedural AudioStreamWAV Synthesizer & Voice Pool (0 external audio files).
## Synthesizes 14 lore-authentic Shanks & Lee Sin combat SFX at 22050 Hz 16-bit mono PCM.
## 100% headless-safe (zero crashes under Godot --headless Dummy audio driver).

const SAMPLE_RATE: int = 22050
const VOICE_POOL_SIZE: int = 12
const DEDUPE_WINDOW_MSEC: int = 38

const CORE_SFX_IDS: PackedStringArray = [
	"shanks_slash",
	"shanks_kamusari",
	"shanks_haki_wifi",
	"shanks_future_sight",
	"lee_martial_snap",
	"lee_sonic_ping",
	"lee_ward_hop",
	"lee_earth_slam",
	"lee_dragons_rage",
	"wall_bounce",
	"guard_clang",
	"tag_swap",
]

const EXTRA_SFX_IDS: PackedStringArray = [
	"just_guard",
	"guard_break",
]

var _streams: Dictionary = {}
var _voices: Array[AudioStreamPlayer] = []
var _next_voice_idx: int = 0
var _last_play_msec: Dictionary = {}
var _is_headless: bool = false
var _rng := RandomNumberGenerator.new()

# Optional Future Sight 450Hz LPF effect managed safely on Master bus (removed on _exit_tree)
var _lpf_effect: AudioEffectLowPassFilter
var _lpf_bus_idx: int = -1
var _lpf_effect_idx: int = -1
var _bullet_time_filter_active: bool = false


func _ready() -> void:
	_is_headless = DisplayServer.get_name().to_lower() == "headless"
	_rng.randomize()
	_setup_voice_pool()
	prewarm_all()


func _exit_tree() -> void:
	for v in _voices:
		if is_instance_valid(v):
			if v.playing:
				v.stop()
			v.stream = null
	_voices.clear()
	_streams.clear()
	_remove_bullet_time_filter()


func prewarm_all() -> void:
	for sfx_id in get_available_sfx_ids():
		if not _streams.has(sfx_id):
			_streams[sfx_id] = _synthesize_by_id(sfx_id)


func get_available_sfx_ids() -> PackedStringArray:
	var all_ids := PackedStringArray()
	for s in CORE_SFX_IDS:
		all_ids.append(s)
	for s in EXTRA_SFX_IDS:
		all_ids.append(s)
	return all_ids


func has_sfx(sfx_id: String) -> bool:
	return sfx_id in CORE_SFX_IDS or sfx_id in EXTRA_SFX_IDS or _streams.has(sfx_id)


func get_sfx_stream(sfx_id: String) -> AudioStreamWAV:
	if _streams.has(sfx_id):
		return _streams[sfx_id] as AudioStreamWAV
	if has_sfx(sfx_id):
		var wav := _synthesize_by_id(sfx_id)
		_streams[sfx_id] = wav
		return wav
	return null


func play_sfx(sfx_id: String, pitch_jitter: float = 0.06, volume_db: float = 0.0) -> bool:
	var wav := get_sfx_stream(sfx_id)
	if wav == null:
		return false

	var now_ms := Time.get_ticks_msec()
	var prev_ms := int(_last_play_msec.get(sfx_id, -1000))
	if now_ms - prev_ms < DEDUPE_WINDOW_MSEC:
		return false
	_last_play_msec[sfx_id] = now_ms

	if _voices.is_empty():
		_setup_voice_pool()
	if _voices.is_empty():
		return false

	var player := _voices[_next_voice_idx]
	_next_voice_idx = (_next_voice_idx + 1) % _voices.size()
	if not is_instance_valid(player):
		return false

	var jitter := clampf(absf(pitch_jitter), 0.0, 0.35)
	player.stream = wav
	player.pitch_scale = clampf(1.0 + _rng.randf_range(-jitter, jitter), 0.55, 1.85)
	player.volume_db = clampf(volume_db, -36.0, 6.0)
	# Headless Dummy AudioDriver has no mixing thread to drain playbacks; skip play() there to avoid exit leaks
	if not _is_headless and player.is_inside_tree():
		player.play()
	return true


func set_bullet_time_filter(active: bool) -> void:
	_bullet_time_filter_active = active
	if _is_headless:
		return
	if active:
		_ensure_bullet_time_filter()
		if _lpf_bus_idx >= 0 and _lpf_effect_idx >= 0:
			AudioServer.set_bus_effect_enabled(_lpf_bus_idx, _lpf_effect_idx, true)
	else:
		if _lpf_bus_idx >= 0 and _lpf_effect_idx >= 0 and _lpf_effect_idx < AudioServer.get_bus_effect_count(_lpf_bus_idx):
			AudioServer.set_bus_effect_enabled(_lpf_bus_idx, _lpf_effect_idx, false)


func is_bullet_time_filter_active() -> bool:
	return _bullet_time_filter_active


func reset() -> void:
	_last_play_msec.clear()
	set_bullet_time_filter(false)
	for v in _voices:
		if is_instance_valid(v) and v.playing:
			v.stop()


func play_for_hit(hit_info: Dictionary, attacker_roster_id: String = "") -> String:
	var just_guarded: bool = bool(hit_info.get("just_guarded", false))
	var guard_broken: bool = bool(hit_info.get("guard_broken", false))
	var guarded: bool = bool(hit_info.get("guarded", false))
	var move_id: String = str(hit_info.get("move_id", "")).to_lower()
	var behavior_tag: String = str(hit_info.get("behavior_tag", "")).to_lower()
	var vfx_tag: String = str(hit_info.get("vfx_tag", "")).to_lower()
	var roster_l: String = attacker_roster_id.to_lower()

	var chosen := "lee_martial_snap"
	if just_guarded:
		chosen = "just_guard"
	elif guard_broken:
		if move_id.contains("kamusari") or behavior_tag.contains("kamusari") or vfx_tag.contains("kamusari"):
			chosen = "shanks_kamusari"
		elif move_id.contains("conqueror") or move_id.contains("shanks_e") or behavior_tag.contains("conqueror"):
			chosen = "shanks_haki_wifi"
		elif move_id.contains("dragons_rage") or move_id.contains("lee_r") or behavior_tag.contains("dragons_rage"):
			chosen = "lee_dragons_rage"
		else:
			chosen = "guard_break"
	elif guarded:
		chosen = "guard_clang"
	elif move_id.contains("kamusari") or behavior_tag.contains("kamusari") or vfx_tag.contains("kamusari"):
		chosen = "shanks_kamusari"
	elif move_id.contains("shanks_e") or behavior_tag.contains("conqueror") or vfx_tag == "conqueror_haki_dome":
		chosen = "shanks_haki_wifi"
	elif move_id.contains("dragons_rage") or move_id.contains("lee_r") or behavior_tag.contains("dragons_rage") or vfx_tag.contains("dragons_rage"):
		chosen = "lee_dragons_rage"
	elif move_id.contains("tempest") or move_id.contains("lee_e") or behavior_tag.contains("tempest") or vfx_tag.contains("tempest"):
		chosen = "lee_earth_slam"
	elif move_id.contains("sonic") or move_id.contains("lee_q") or behavior_tag.contains("sonic") or vfx_tag.contains("sonic"):
		chosen = "lee_sonic_ping"
	elif roster_l == "shanks" or move_id.begins_with("shanks") or vfx_tag.contains("slash") or vfx_tag.contains("haki"):
		chosen = "shanks_slash"
	else:
		chosen = "lee_martial_snap"

	play_sfx(chosen)
	return chosen


func play_for_skill(behavior_tag: String, roster_id: String = "") -> String:
	var tag := behavior_tag.to_lower()
	var chosen := ""
	if tag.contains("kamusari"):
		chosen = "shanks_kamusari"
	elif tag.contains("conqueror"):
		chosen = "shanks_haki_wifi"
	elif tag.contains("observation") or tag.contains("future_sight"):
		chosen = "shanks_future_sight"
	elif tag.contains("red_hair_rush"):
		chosen = "shanks_slash"
	elif tag.contains("sonic_wave"):
		chosen = "lee_sonic_ping"
	elif tag.contains("safeguard") or tag.contains("ward"):
		chosen = "lee_ward_hop"
	elif tag.contains("tempest"):
		chosen = "lee_earth_slam"
	elif tag.contains("dragons_rage"):
		chosen = "lee_dragons_rage"
	elif roster_id.to_lower() == "shanks":
		chosen = "shanks_slash"
	else:
		chosen = "lee_martial_snap"

	play_sfx(chosen)
	return chosen


func _setup_voice_pool() -> void:
	if not _voices.is_empty():
		return
	for i in range(VOICE_POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.name = "SFXVoice_%d" % i
		p.bus = "Master"
		add_child(p)
		_voices.append(p)


func _ensure_bullet_time_filter() -> void:
	if _lpf_effect != null:
		return
	var master_idx := AudioServer.get_bus_index("Master")
	if master_idx < 0:
		return
	_lpf_effect = AudioEffectLowPassFilter.new()
	_lpf_effect.cutoff_hz = 450.0
	_lpf_effect.resonance = 0.62
	AudioServer.add_bus_effect(master_idx, _lpf_effect)
	_lpf_bus_idx = master_idx
	_lpf_effect_idx = AudioServer.get_bus_effect_count(master_idx) - 1


func _remove_bullet_time_filter() -> void:
	if _lpf_bus_idx >= 0 and _lpf_effect_idx >= 0:
		if _lpf_bus_idx < AudioServer.get_bus_count() and _lpf_effect_idx < AudioServer.get_bus_effect_count(_lpf_bus_idx):
			AudioServer.remove_bus_effect(_lpf_bus_idx, _lpf_effect_idx)
	_lpf_effect = null
	_lpf_bus_idx = -1
	_lpf_effect_idx = -1
	_bullet_time_filter_active = false


func _synthesize_by_id(sfx_id: String) -> AudioStreamWAV:
	match sfx_id:
		"shanks_slash":
			return _synth_shanks_slash()
		"shanks_kamusari":
			return _synth_shanks_kamusari()
		"shanks_haki_wifi":
			return _synth_shanks_haki_wifi()
		"shanks_future_sight":
			return _synth_shanks_future_sight()
		"lee_martial_snap":
			return _synth_lee_martial_snap()
		"lee_sonic_ping":
			return _synth_lee_sonic_ping()
		"lee_ward_hop":
			return _synth_lee_ward_hop()
		"lee_earth_slam":
			return _synth_lee_earth_slam()
		"lee_dragons_rage":
			return _synth_lee_dragons_rage()
		"wall_bounce":
			return _synth_wall_bounce()
		"guard_clang":
			return _synth_guard_clang()
		"tag_swap":
			return _synth_tag_swap()
		"just_guard":
			return _synth_just_guard()
		"guard_break":
			return _synth_guard_break()
		_:
			return _synth_lee_martial_snap()


func _pack_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var n := samples.size()
	var pcm := PackedByteArray()
	pcm.resize(n * 2)
	for i in range(n):
		var v := clampf(samples[i], -1.0, 1.0)
		pcm.encode_s16(i * 2, clampi(int(round(v * 32767.0)), -32768, 32767))

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
	wav.data = pcm
	return wav


## 1. shanks_slash: Heavy low-mid Gryphon blade cleave + subtle Haki static crackle (no thin high ping)
func _synth_shanks_slash() -> AudioStreamWAV:
	var dur := 0.27
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 104729
	var lp := 0.0
	var ph_low := 0.0
	var ph_mid := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		var env := minf(t / 0.008, 1.0) * exp(-t * 10.5)
		var f_low := lerpf(250.0, 68.0, minf(t / 0.19, 1.0))
		var f_mid := lerpf(430.0, 155.0, minf(t / 0.22, 1.0))
		ph_low += TAU * f_low / float(SAMPLE_RATE)
		ph_mid += TAU * f_mid / float(SAMPLE_RATE)

		var cutoff := lerpf(0.28, 0.06, minf(t / 0.22, 1.0))
		lp += (noise - lp) * cutoff
		var body := sin(ph_low) * 0.56 + sin(ph_mid) * 0.24
		var crackle := 0.0
		if t < 0.18 and absf(noise) > 0.94:
			crackle = signf(noise) * 0.52 * exp(-t * 8.0)

		out[i] = tanh((body * 0.85 + lp * 1.15) * env + crackle) * 0.90
	return _pack_wav(out)


## 2. shanks_kamusari: 60ms vacuum silence -> dimensional sub-bass rupture + Conqueror's thunderbolt
func _synth_shanks_kamusari() -> AudioStreamWAV:
	var dur := 0.72
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 339911
	var lp := 0.0
	var hp_prev := 0.0
	var ph_sub := 0.0
	var ph_tear := 0.0
	var ph_mod := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		# 60ms pre-impact vacuum audio ducking (near-silent reverse breath)
		if t < 0.060:
			var inhale := (t / 0.060) * (t / 0.060)
			lp += (noise - lp) * 0.08
			out[i] = lp * inhale * 0.025
			continue

		var te := t - 0.060
		var attack := minf(te / 0.005, 1.0)
		var sub_env := attack * exp(-te * 3.8)
		var f_sub := lerpf(124.0, 30.0, minf(te / 0.34, 1.0))
		var f_tear := lerpf(240.0, 58.0, minf(te / 0.28, 1.0))
		ph_sub += TAU * f_sub / float(SAMPLE_RATE)
		ph_tear += TAU * f_tear / float(SAMPLE_RATE)
		ph_mod += TAU * 37.0 / float(SAMPLE_RATE)

		var sub := sin(ph_sub) * 0.85 + sin(ph_tear + sin(ph_mod) * 1.6) * 0.38
		lp += (noise - lp) * lerpf(0.32, 0.05, minf(te / 0.55, 1.0))
		var hp := noise - hp_prev
		hp_prev = noise

		# High-voltage crimson-black lightning crackle clusters
		var bolt := 0.0
		if te < 0.42 and absf(noise) > 0.87:
			bolt = hp * 0.65 * exp(-te * 4.5)
		var rumble := lp * 1.25 * exp(-te * 4.2)

		out[i] = tanh((sub * sub_env * 1.35 + rumble + bolt) * 1.15) * 0.95
	return _pack_wav(out)


## 3. shanks_haki_wifi: Scabbard metallic click (0..50ms) + 55Hz oppressive sub-bass Conqueror wave
func _synth_shanks_haki_wifi() -> AudioStreamWAV:
	var dur := 0.82
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 771123
	var lp := 0.0
	var ph_sub := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		# Dual metallic scabbard "철컥!" at t=0.002s and t=0.024s
		var click := 0.0
		if t < 0.065:
			var e1 := exp(-maxf(t - 0.002, 0.0) * 145.0) if t >= 0.002 else 0.0
			var e2 := exp(-maxf(t - 0.024, 0.0) * 120.0) if t >= 0.024 else 0.0
			var metal := sin(TAU * 1680.0 * t) * 0.45 + sin(TAU * 2520.0 * t) * 0.35 + sin(TAU * 3840.0 * t) * 0.25
			click = (e1 * 0.65 + e2 * 0.92) * (metal + noise * 0.25)

		# 55Hz sub-bass Conqueror pressure wave with slow 5.5Hz ominous pulse
		var pressure := 0.0
		if t >= 0.048:
			var tw := t - 0.048
			var env := minf(tw / 0.035, 1.0) * exp(-tw * 2.15)
			var pulse := 0.72 + 0.28 * sin(TAU * 5.5 * tw)
			ph_sub += TAU * 55.0 / float(SAMPLE_RATE)
			var sub := sin(ph_sub) * 0.78 + sin(ph_sub * 2.0) * 0.30 + sin(ph_sub * 0.5) * 0.24
			lp += (noise - lp) * 0.09
			var crackle := (signf(noise) * 0.35 if absf(noise) > 0.93 else 0.0)
			pressure = (sub * pulse + lp * 0.45 + crackle * 0.45) * env

		out[i] = tanh((click + pressure * 1.25)) * 0.93
	return _pack_wav(out)


## 4. shanks_future_sight: Sharp 2.8kHz eye-glint "Shing!" + time-dilation shimmer drop
func _synth_shanks_future_sight() -> AudioStreamWAV:
	var dur := 0.48
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 884421
	var lp := 0.0
	var ph_drop := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		# Razor 2.8kHz red eye-glint "Shing!"
		var glint_env := minf(t / 0.003, 1.0) * exp(-t * 9.5)
		var glint := (
			sin(TAU * 2800.0 * t) * 0.62
			+ sin(TAU * 5600.0 * t) * 0.22
			+ sin(TAU * 4210.0 * t) * 0.24
		) * glint_env

		# Time-dilation descending warp
		var f_drop := lerpf(860.0, 125.0, minf(t / 0.42, 1.0))
		ph_drop += TAU * f_drop / float(SAMPLE_RATE)
		var warp_env := minf(t / 0.015, 1.0) * exp(-t * 4.8)
		var warp := sin(ph_drop) * 0.34 * warp_env

		lp += (noise - lp) * 0.16
		var air := lp * 0.28 * exp(-t * 7.5)
		out[i] = tanh((glint + warp + air) * 1.1) * 0.88
	return _pack_wav(out)


## 5. lee_martial_snap: Crisp dry bone-and-leather martial arts impact (Dry Martial Snap)
func _synth_lee_martial_snap() -> AudioStreamWAV:
	var dur := 0.17
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 229937
	var lp := 0.0
	var hp_prev := 0.0
	var ph_thump := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		var f_thump := lerpf(210.0, 52.0, minf(t / 0.085, 1.0))
		ph_thump += TAU * f_thump / float(SAMPLE_RATE)
		var thump := sin(ph_thump) * exp(-t * 24.0) * 0.78

		lp += (noise - lp) * 0.38
		var bp := lp - hp_prev * 0.65
		hp_prev = lp
		var snap := bp * exp(-t * 44.0) * 1.35

		out[i] = tanh((thump + snap) * 1.25) * 0.92
	return _pack_wav(out)


## 6. lee_sonic_ping: Pure Ionian singing-bowl / resonant temple bell wave
func _synth_lee_sonic_ping() -> AudioStreamWAV:
	var dur := 0.52
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var attack := minf(t / 0.004, 1.0)
		var beat := 0.86 + 0.14 * sin(TAU * 7.5 * t)
		var p1 := sin(TAU * 880.0 * t) * exp(-t * 5.2) * 0.56
		var p2 := sin(TAU * 1768.0 * t) * exp(-t * 8.4) * 0.28
		var p3 := sin(TAU * 2652.0 * t) * exp(-t * 13.0) * 0.16
		var warm := sin(TAU * 440.0 * t) * exp(-t * 6.5) * 0.24
		out[i] = tanh((p1 + p2 + p3 + warm) * attack * beat * 1.15) * 0.88
	return _pack_wav(out)


## 7. lee_ward_hop: Spirit ward anchor thud + golden chime + fast dash wind whoosh
func _synth_lee_ward_hop() -> AudioStreamWAV:
	var dur := 0.30
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 556677
	var lp := 0.0
	var hp_prev := 0.0
	var ph_thud := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		# Fast air hop sweep
		var whoosh_env := sin(clampf(t / 0.24, 0.0, 1.0) * PI)
		lp += (noise - lp) * lerpf(0.12, 0.38, whoosh_env)
		var bp := lp - hp_prev * 0.55
		hp_prev = lp
		var whoosh := bp * whoosh_env * 0.65

		# Ward plant resonance + Ionian gold chime
		ph_thud += TAU * lerpf(240.0, 88.0, minf(t / 0.10, 1.0)) / float(SAMPLE_RATE)
		var plant := sin(ph_thud) * exp(-t * 22.0) * 0.45
		var chime := (sin(TAU * 1046.5 * t) * 0.36 + sin(TAU * 1568.0 * t) * 0.22) * minf(t / 0.006, 1.0) * exp(-t * 10.5)

		out[i] = tanh((whoosh + plant + chime) * 1.15) * 0.88
	return _pack_wav(out)


## 8. lee_earth_slam: Ground-shattering Tempest palm smash + seismic stone rumble
func _synth_lee_earth_slam() -> AudioStreamWAV:
	var dur := 0.46
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 612349
	var lp := 0.0
	var ph_sub := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		var attack := minf(t / 0.004, 1.0)
		var f_sub := lerpf(142.0, 32.0, minf(t / 0.22, 1.0))
		ph_sub += TAU * f_sub / float(SAMPLE_RATE)
		var sub := sin(ph_sub) * exp(-t * 6.5) * 0.88

		lp += (noise - lp) * lerpf(0.36, 0.06, minf(t / 0.38, 1.0))
		var crunch := lp * exp(-t * 7.2) * 1.25
		var ring := sin(TAU * 320.0 * t) * exp(-t * 11.0) * 0.24

		out[i] = tanh((sub + crunch + ring) * attack * 1.2) * 0.94
	return _pack_wav(out)


## 9. lee_dragons_rage: "HIKU!" ki-kiai formant burst + cannonball dragon kick explosion
func _synth_lee_dragons_rage() -> AudioStreamWAV:
	var dur := 0.64
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 994411
	var lp := 0.0
	var ph_glottal := 0.0
	var ph_kick := 0.0
	var ph_dragon := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		# Short vocal ki-shout formant ("ee" -> "ku" energetic contour) in 0..0.22s
		var kiai := 0.0
		if t < 0.24:
			var f0 := lerpf(210.0, 325.0, minf(t / 0.07, 1.0)) if t < 0.08 else lerpf(325.0, 235.0, (t - 0.08) / 0.16)
			ph_glottal += TAU * f0 / float(SAMPLE_RATE)
			var f1 := lerpf(360.0, 480.0, minf(t / 0.18, 1.0))
			var f2 := lerpf(2150.0, 960.0, minf(t / 0.18, 1.0))
			var vocal_env := minf(t / 0.012, 1.0) * exp(-maxf(t - 0.06, 0.0) * 14.0)
			var raw_v := sin(ph_glottal) + 0.55 * sin(ph_glottal * 2.0) + 0.35 * sin(ph_glottal * 3.0)
			kiai = (raw_v * 0.35 + sin(TAU * f1 * t) * 0.30 + sin(TAU * f2 * t) * 0.18) * vocal_env

		# Cannonball dragon kick impact at t >= 0.042s
		var boom := 0.0
		if t >= 0.042:
			var tk := t - 0.042
			var att := minf(tk / 0.004, 1.0)
			ph_kick += TAU * lerpf(165.0, 34.0, minf(tk / 0.25, 1.0)) / float(SAMPLE_RATE)
			ph_dragon += TAU * lerpf(580.0, 1180.0, minf(tk / 0.32, 1.0)) / float(SAMPLE_RATE)
			var sub := sin(ph_kick) * exp(-tk * 4.6) * 0.95
			var dragon_chi := sin(ph_dragon) * exp(-tk * 7.8) * 0.26
			lp += (noise - lp) * lerpf(0.42, 0.08, minf(tk / 0.45, 1.0))
			var blast := lp * exp(-tk * 5.4) * 1.25
			boom = (sub + dragon_chi + blast) * att

		out[i] = tanh((kiai * 0.65 + boom * 1.25)) * 0.95
	return _pack_wav(out)


## 10. wall_bounce: Heavy rock impact + staggered shattering stone debris cracks
func _synth_wall_bounce() -> AudioStreamWAV:
	var dur := 0.42
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 447719
	var lp := 0.0
	var ph_sub := 0.0
	var taps := [0.0, 0.036, 0.078, 0.132, 0.188]

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		ph_sub += TAU * lerpf(118.0, 29.0, minf(t / 0.18, 1.0)) / float(SAMPLE_RATE)
		var thud := sin(ph_sub) * minf(t / 0.003, 1.0) * exp(-t * 8.5) * 0.85

		var crack_env := 0.0
		for tap_t in taps:
			if t >= tap_t:
				crack_env += exp(-(t - tap_t) * 42.0) * 0.55

		lp += (noise - lp) * 0.26
		var debris := (noise * 0.45 + lp * 0.85) * minf(crack_env, 1.35)
		out[i] = tanh((thud + debris * 0.85) * 1.15) * 0.93
	return _pack_wav(out)


## 11. guard_clang: Crisp damped metallic/chi block deflection
func _synth_guard_clang() -> AudioStreamWAV:
	var dur := 0.22
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 314159
	var ph_body := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		var att := minf(t / 0.002, 1.0)
		ph_body += TAU * lerpf(240.0, 96.0, minf(t / 0.08, 1.0)) / float(SAMPLE_RATE)
		var thump := sin(ph_body) * exp(-t * 26.0) * 0.42
		var clang := (
			sin(TAU * 1140.0 * t) * 0.42 * exp(-t * 16.0)
			+ sin(TAU * 1715.0 * t) * 0.34 * exp(-t * 21.0)
			+ sin(TAU * 2590.0 * t) * 0.24 * exp(-t * 27.0)
			+ sin(TAU * 3480.0 * t) * 0.16 * exp(-t * 34.0)
		)
		var spark := noise * exp(-t * 55.0) * 0.35
		out[i] = tanh((thump + clang + spark) * att * 1.2) * 0.88
	return _pack_wav(out)


## 12. tag_swap: Energetic mercenary tag-in wind swoosh + two-note accent chime
func _synth_tag_swap() -> AudioStreamWAV:
	var dur := 0.30
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 192837
	var lp := 0.0
	var hp_prev := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		var sweep := sin(clampf(t / 0.26, 0.0, 1.0) * PI)
		lp += (noise - lp) * lerpf(0.09, 0.42, minf(t / 0.16, 1.0))
		var bp := lp - hp_prev * 0.58
		hp_prev = lp
		var wind := bp * sweep * 0.72

		var n1 := sin(TAU * 660.0 * t) * minf(t / 0.005, 1.0) * exp(-t * 14.0) * 0.34
		var n2 := 0.0
		if t >= 0.075:
			var t2 := t - 0.075
			n2 = (sin(TAU * 990.0 * t2) * 0.38 + sin(TAU * 1485.0 * t2) * 0.18) * minf(t2 / 0.005, 1.0) * exp(-t2 * 11.0)

		out[i] = tanh((wind + n1 + n2) * 1.15) * 0.88
	return _pack_wav(out)


## 13. just_guard: High-clarity golden parry ring
func _synth_just_guard() -> AudioStreamWAV:
	var dur := 0.34
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var att := minf(t / 0.002, 1.0)
		var ring := (
			sin(TAU * 1568.0 * t) * 0.46 * exp(-t * 9.5)
			+ sin(TAU * 2349.3 * t) * 0.34 * exp(-t * 12.5)
			+ sin(TAU * 3136.0 * t) * 0.22 * exp(-t * 16.0)
			+ sin(TAU * 523.25 * t) * 0.24 * exp(-t * 18.0)
		)
		out[i] = tanh(ring * att * 1.2) * 0.90
	return _pack_wav(out)


## 14. guard_break: Shattering chi/steel barrier crack + deep drop
func _synth_guard_break() -> AudioStreamWAV:
	var dur := 0.40
	var n := int(dur * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var state: int = 665544
	var lp := 0.0
	var ph_sub := 0.0

	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		state = (state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise := (float(state) / 1073741823.5) - 1.0

		ph_sub += TAU * lerpf(150.0, 38.0, minf(t / 0.20, 1.0)) / float(SAMPLE_RATE)
		var drop := sin(ph_sub) * exp(-t * 8.0) * 0.72
		var shatter := (
			sin(TAU * 2410.0 * t) * 0.28
			+ sin(TAU * 3690.0 * t) * 0.24
			+ noise * 0.55
		) * exp(-t * 15.0)
		lp += (noise - lp) * 0.25
		var grit := lp * exp(-t * 9.0) * 0.55
		out[i] = tanh((drop + shatter + grit) * 1.15) * 0.92
	return _pack_wav(out)
