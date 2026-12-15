class_name RemoteQr
extends RefCounted
## QR code encoder (ISO/IEC 18004): byte mode, error correction level M, versions 1–10 (up to 213 bytes —
## a LAN URL with a pairing token needs ~60). Pure GDScript, headless-safe. Usage:
##   var qr := RemoteQr.encode("http://192.168.1.20:8787/#k=…")   # {} if the text is too long
##   var tex := RemoteQr.texture(qr, 6)                              # ImageTexture (quiet zone included)
## qr = {version: int, size: int, mask: int, modules: PackedByteArray (size*size, 1 = dark, row-major)}.

const MAX_VERSION := 10
## Per version (index = version): [ec codewords per block, [[block count, data codewords per block], …]] for level M.
const BLOCKS_M := [
	[],
	[10, [[1, 16]]],
	[16, [[1, 28]]],
	[26, [[1, 44]]],
	[18, [[2, 32]]],
	[24, [[2, 43]]],
	[16, [[4, 27]]],
	[18, [[4, 31]]],
	[22, [[2, 38], [2, 39]]],
	[22, [[3, 36], [2, 37]]],
	[26, [[4, 43], [1, 44]]],
]
## Alignment pattern centres per version.
const ALIGN := [[], [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50]]
const FORMAT_BITS_M := 0          # EC level M = 00 in the format information


## Data codewords of a version at level M.
static func data_capacity(version: int) -> int:
	var n := 0
	for g: Array in BLOCKS_M[version][1]:
		n += int(g[0]) * int(g[1])
	return n


## Bytes that fit into a version in byte mode.
static func byte_capacity(version: int) -> int:
	var cci := 8 if version < 10 else 16
	return (data_capacity(version) * 8 - 4 - cci) / 8


static func encode(text: String, forced_mask: int = -1) -> Dictionary:
	return encode_bytes(text.to_utf8_buffer(), forced_mask)


static func encode_bytes(data: PackedByteArray, forced_mask: int = -1) -> Dictionary:
	var version := 0
	for v in range(1, MAX_VERSION + 1):
		if data.size() <= byte_capacity(v):
			version = v
			break
	if version == 0:
		return {}
	var size := version * 4 + 17
	var codewords := _codewords(data, version)
	var modules := PackedByteArray()
	modules.resize(size * size)
	var fn := PackedByteArray()
	fn.resize(size * size)
	_draw_function_patterns(modules, fn, size, version)
	_draw_codewords(modules, fn, size, codewords)
	var best := forced_mask
	if best < 0:
		var best_score := 1 << 30
		for m in 8:
			_apply_mask(modules, fn, size, m)
			_draw_format(modules, fn, size, m)
			var score := penalty(modules, size)
			if score < best_score:
				best_score = score
				best = m
			_apply_mask(modules, fn, size, m)   # XOR again = undo
	_apply_mask(modules, fn, size, best)
	_draw_format(modules, fn, size, best)
	return {"version": version, "size": size, "mask": best, "modules": modules}


## Image with a white quiet zone of `border` modules; `scale` px per module.
static func to_image(qr: Dictionary, scale: int = 6, border: int = 4, dark: Color = Color.BLACK, light: Color = Color.WHITE) -> Image:
	if qr.is_empty():
		return null
	var size := int(qr["size"])
	var modules: PackedByteArray = qr["modules"]
	var px := (size + border * 2) * scale
	var img := Image.create(px, px, false, Image.FORMAT_RGB8)
	img.fill(light)
	for y in size:
		for x in size:
			if modules[y * size + x] != 0:
				img.fill_rect(Rect2i((x + border) * scale, (y + border) * scale, scale, scale), dark)
	return img


static func texture(qr: Dictionary, scale: int = 6, border: int = 4) -> ImageTexture:
	var img := to_image(qr, scale, border)
	return ImageTexture.create_from_image(img) if img != null else null

# ================================================================ data

static func _codewords(data: PackedByteArray, version: int) -> PackedByteArray:
	var bits: Array[int] = []
	_append_bits(bits, 0b0100, 4)                                  # byte mode
	_append_bits(bits, data.size(), 8 if version < 10 else 16)     # character count
	for b in data:
		_append_bits(bits, b, 8)
	var cap_bits := data_capacity(version) * 8
	_append_bits(bits, 0, mini(4, cap_bits - bits.size()))         # terminator
	_append_bits(bits, 0, (8 - bits.size() % 8) % 8)
	var out := PackedByteArray()
	for i in range(0, bits.size(), 8):
		var v := 0
		for j in 8:
			v = (v << 1) | bits[i + j]
		out.append(v)
	var pad := 0xEC
	while out.size() < data_capacity(version):
		out.append(pad)
		pad = 0x11 if pad == 0xEC else 0xEC
	# split into blocks, add Reed-Solomon ECC, interleave
	var ec := int(BLOCKS_M[version][0])
	var divisor := rs_divisor(ec)
	var blocks: Array[PackedByteArray] = []
	var eccs: Array[PackedByteArray] = []
	var k := 0
	for g: Array in BLOCKS_M[version][1]:
		for _n in int(g[0]):
			var blk := out.slice(k, k + int(g[1]))
			k += int(g[1])
			blocks.append(blk)
			eccs.append(rs_remainder(blk, divisor))
	var result := PackedByteArray()
	var longest := 0
	for blk in blocks:
		longest = maxi(longest, blk.size())
	for i in longest:
		for blk in blocks:
			if i < blk.size():
				result.append(blk[i])
	for i in ec:
		for e in eccs:
			result.append(e[i])
	return result


static func _append_bits(bits: Array[int], value: int, count: int) -> void:
	for i in range(count - 1, -1, -1):
		bits.append((value >> i) & 1)

# ================================================================ Reed-Solomon (GF(256), poly 0x11D)

static func gf_mul(x: int, y: int) -> int:
	var z := 0
	for i in range(7, -1, -1):
		z = (z << 1) ^ ((z >> 7) * 0x11D)
		z ^= ((y >> i) & 1) * x
	return z & 0xFF


static func rs_divisor(degree: int) -> PackedByteArray:
	var result := PackedByteArray()
	result.resize(degree)
	result[degree - 1] = 1
	var root := 1
	for _i in degree:
		for j in degree:
			result[j] = gf_mul(result[j], root)
			if j + 1 < degree:
				result[j] ^= result[j + 1]
		root = gf_mul(root, 0x02)
	return result


static func rs_remainder(data: PackedByteArray, divisor: PackedByteArray) -> PackedByteArray:
	var result := PackedByteArray()
	result.resize(divisor.size())
	for b in data:
		var factor := b ^ result[0]
		for i in range(0, result.size() - 1):
			result[i] = result[i + 1]
		result[result.size() - 1] = 0
		for i in divisor.size():
			result[i] ^= gf_mul(divisor[i], factor)
	return result

# ================================================================ matrix

static func _set_fn(modules: PackedByteArray, fn: PackedByteArray, size: int, x: int, y: int, dark: bool) -> void:
	modules[y * size + x] = 1 if dark else 0
	fn[y * size + x] = 1


static func _draw_function_patterns(modules: PackedByteArray, fn: PackedByteArray, size: int, version: int) -> void:
	for i in size:
		_set_fn(modules, fn, size, 6, i, i % 2 == 0)
		_set_fn(modules, fn, size, i, 6, i % 2 == 0)
	for c: Vector2i in [Vector2i(3, 3), Vector2i(size - 4, 3), Vector2i(3, size - 4)]:
		for dy in range(-4, 5):
			for dx in range(-4, 5):
				var x := c.x + dx
				var y := c.y + dy
				if x >= 0 and x < size and y >= 0 and y < size:
					var dist := maxi(absi(dx), absi(dy))
					_set_fn(modules, fn, size, x, y, dist != 2 and dist != 4)
	var pos: Array = ALIGN[version]
	var n := pos.size()
	for i in n:
		for j in n:
			if (i == 0 and j == 0) or (i == 0 and j == n - 1) or (i == n - 1 and j == 0):
				continue
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					_set_fn(modules, fn, size, int(pos[i]) + dx, int(pos[j]) + dy, maxi(absi(dx), absi(dy)) != 1)
	_draw_format(modules, fn, size, 0)   # reserves the format areas (real bits drawn after masking)
	if version >= 7:
		var rem := version
		for _i in 12:
			rem = (rem << 1) ^ ((rem >> 11) * 0x1F25)
		var bits := (version << 12) | rem
		for i in 18:
			var bit := ((bits >> i) & 1) != 0
			var a := size - 11 + i % 3
			var b := i / 3
			_set_fn(modules, fn, size, a, b, bit)
			_set_fn(modules, fn, size, b, a, bit)


## 15 format bits (EC level M + mask) with BCH code and XOR mask.
static func format_bits(mask: int) -> int:
	var data := (FORMAT_BITS_M << 3) | mask
	var rem := data
	for _i in 10:
		rem = (rem << 1) ^ ((rem >> 9) * 0x537)
	return ((data << 10) | rem) ^ 0x5412


static func _draw_format(modules: PackedByteArray, fn: PackedByteArray, size: int, mask: int) -> void:
	var bits := format_bits(mask)
	for i in range(0, 6):
		_set_fn(modules, fn, size, 8, i, ((bits >> i) & 1) != 0)
	_set_fn(modules, fn, size, 8, 7, ((bits >> 6) & 1) != 0)
	_set_fn(modules, fn, size, 8, 8, ((bits >> 7) & 1) != 0)
	_set_fn(modules, fn, size, 7, 8, ((bits >> 8) & 1) != 0)
	for i in range(9, 15):
		_set_fn(modules, fn, size, 14 - i, 8, ((bits >> i) & 1) != 0)
	for i in range(0, 8):
		_set_fn(modules, fn, size, size - 1 - i, 8, ((bits >> i) & 1) != 0)
	for i in range(8, 15):
		_set_fn(modules, fn, size, 8, size - 15 + i, ((bits >> i) & 1) != 0)
	_set_fn(modules, fn, size, 8, size - 8, true)   # dark module


## Visit the data modules in placement order (two-column zig-zag from the bottom right).
static func data_positions(fn: PackedByteArray, size: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var right := size - 1
	while right >= 1:
		if right == 6:
			right = 5
		for vert in size:
			for j in 2:
				var x := right - j
				var upward := ((right + 1) & 2) == 0
				var y := size - 1 - vert if upward else vert
				if fn[y * size + x] == 0:
					out.append(y * size + x)
		right -= 2
	return out


static func _draw_codewords(modules: PackedByteArray, fn: PackedByteArray, size: int, data: PackedByteArray) -> void:
	var pos := data_positions(fn, size)
	var total := data.size() * 8
	for i in pos.size():
		modules[pos[i]] = ((data[i >> 3] >> (7 - (i & 7))) & 1) if i < total else 0


static func mask_bit(mask: int, x: int, y: int) -> bool:
	match mask:
		0: return (x + y) % 2 == 0
		1: return y % 2 == 0
		2: return x % 3 == 0
		3: return (x + y) % 3 == 0
		4: return (x / 3 + y / 2) % 2 == 0
		5: return x * y % 2 + x * y % 3 == 0
		6: return (x * y % 2 + x * y % 3) % 2 == 0
		_: return ((x + y) % 2 + x * y % 3) % 2 == 0


static func _apply_mask(modules: PackedByteArray, fn: PackedByteArray, size: int, mask: int) -> void:
	for y in size:
		for x in size:
			if fn[y * size + x] == 0 and mask_bit(mask, x, y):
				modules[y * size + x] ^= 1

# ================================================================ mask penalty (ISO 18004 §7.8.3)

static func penalty(modules: PackedByteArray, size: int) -> int:
	var score := 0
	var dark := 0
	for pass_i in 2:
		for a in size:
			var run := 0
			var prev := -1
			var line := PackedByteArray()
			line.resize(size)
			for b in size:
				var v := modules[a * size + b] if pass_i == 0 else modules[b * size + a]
				line[b] = v
				if v == prev:
					run += 1
				else:
					if run >= 5:
						score += 3 + run - 5
					run = 1
					prev = v
			if run >= 5:
				score += 3 + run - 5
			# finder-like 1:1:3:1:1 with four light modules on one side
			for b in range(0, size - 6):
				if line[b] == 1 and line[b + 1] == 0 and line[b + 2] == 1 and line[b + 3] == 1 and line[b + 4] == 1 and line[b + 5] == 0 and line[b + 6] == 1:
					var before := b >= 4 and line[b - 1] == 0 and line[b - 2] == 0 and line[b - 3] == 0 and line[b - 4] == 0
					var after := b + 10 < size and line[b + 7] == 0 and line[b + 8] == 0 and line[b + 9] == 0 and line[b + 10] == 0
					if before or after:
						score += 40
	for y in size - 1:
		for x in size - 1:
			var c := modules[y * size + x]
			if c == modules[y * size + x + 1] and c == modules[(y + 1) * size + x] and c == modules[(y + 1) * size + x + 1]:
				score += 3
	for v in modules:
		dark += v
	var total := size * size
	var k := absi(dark * 20 - total * 10) / total   # 5 % steps away from 50 %
	score += k * 10
	return score
