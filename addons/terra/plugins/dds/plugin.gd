@tool
extends TerraPlugin
## 23.11: DDS (DirectDraw Surface) для Terra — первый плагин точки «image». Разбор заголовка — по описанию формата
## Microsoft (DDS_HEADER, DDS_PIXELFORMAT, DDS_HEADER_DXT10, DXGI_FORMAT); блочные форматы (BC1–BC7) раскрывает
## движок (Image.decompress). Берётся первый уровень мип-карт и первая грань / слой (у куба, массива, объёма).
## Возвращает несжатую картинку: 8 бит — RGBA8 / L8 / R8 / RG8, 16 бит без знака — RF / RGF / RGBAF (0..1), float —
## как в файле. Не поддержаны: BC4 / BC5 со знаком (SNORM), упакованные 10:10:10:2, 5:6:5 и т. п. с масками ≠ 8 бит
## на канал читаются общим путём (медленнее: цикл GDScript).

const DDPF_ALPHAPIXELS := 0x1
const DDPF_ALPHA := 0x2
const DDPF_FOURCC := 0x4
const DDPF_RGB := 0x40
const DDPF_LUMINANCE := 0x20000

## сжатые блоками 4×4: формат → байт на блок
const BLOCK := {Image.FORMAT_DXT1: 8, Image.FORMAT_DXT3: 16, Image.FORMAT_DXT5: 16, Image.FORMAT_RGTC_R: 8,
	Image.FORMAT_RGTC_RG: 16, Image.FORMAT_BPTC_RGBA: 16, Image.FORMAT_BPTC_RGBF: 16, Image.FORMAT_BPTC_RGBFU: 16}
## как в файле: формат → байт на точку
const DIRECT := {Image.FORMAT_RGBA8: 4, Image.FORMAT_L8: 1, Image.FORMAT_R8: 1, Image.FORMAT_RG8: 2,
	Image.FORMAT_RF: 4, Image.FORMAT_RGF: 8, Image.FORMAT_RGBAF: 16, Image.FORMAT_RH: 2, Image.FORMAT_RGH: 4,
	Image.FORMAT_RGBAH: 8}
## DXGI_FORMAT → формат Image или преобразование (строка)
const DXGI := {2: Image.FORMAT_RGBAF, 10: Image.FORMAT_RGBAH, 11: "u16x4", 16: Image.FORMAT_RGF, 34: Image.FORMAT_RGH,
	35: "u16x2", 41: Image.FORMAT_RF, 54: Image.FORMAT_RH, 56: "u16x1", 61: Image.FORMAT_R8, 49: Image.FORMAT_RG8,
	27: Image.FORMAT_RGBA8, 28: Image.FORMAT_RGBA8, 29: Image.FORMAT_RGBA8, 87: "bgra8", 91: "bgra8", 88: "bgrx8",
	93: "bgrx8", 70: Image.FORMAT_DXT1, 71: Image.FORMAT_DXT1, 72: Image.FORMAT_DXT1, 73: Image.FORMAT_DXT3,
	74: Image.FORMAT_DXT3, 75: Image.FORMAT_DXT3, 76: Image.FORMAT_DXT5, 77: Image.FORMAT_DXT5, 78: Image.FORMAT_DXT5,
	79: Image.FORMAT_RGTC_R, 80: Image.FORMAT_RGTC_R, 82: Image.FORMAT_RGTC_RG, 83: Image.FORMAT_RGTC_RG,
	94: Image.FORMAT_BPTC_RGBFU, 95: Image.FORMAT_BPTC_RGBFU, 96: Image.FORMAT_BPTC_RGBF, 97: Image.FORMAT_BPTC_RGBA,
	98: Image.FORMAT_BPTC_RGBA, 99: Image.FORMAT_BPTC_RGBA}
## FourCC (строкой) → формат
const FOURCC := {"DXT1": Image.FORMAT_DXT1, "DXT2": Image.FORMAT_DXT3, "DXT3": Image.FORMAT_DXT3,
	"DXT4": Image.FORMAT_DXT5, "DXT5": Image.FORMAT_DXT5, "ATI1": Image.FORMAT_RGTC_R, "BC4U": Image.FORMAT_RGTC_R,
	"ATI2": Image.FORMAT_RGTC_RG, "BC5U": Image.FORMAT_RGTC_RG}
## FourCC числом (D3DFORMAT) → формат
const D3DFMT := {111: Image.FORMAT_RH, 112: Image.FORMAT_RGH, 113: Image.FORMAT_RGBAH, 114: Image.FORMAT_RF,
	115: Image.FORMAT_RGF, 116: Image.FORMAT_RGBAF, 36: "u16x4"}

var last_info := ""                    ## что прочитано (для отладки): размер, формат


func plugin_id() -> String:
	return "dds"


func plugin_name() -> String:
	return "DDS (DirectDraw Surface)"


func provides() -> PackedStringArray:
	return PackedStringArray(["image"])


func image_extensions() -> PackedStringArray:
	return PackedStringArray(["dds"])


func load_image(path: String) -> Image:
	var buf := FileAccess.get_file_as_bytes(path)
	if buf.is_empty():
		push_warning("DDS: не открылся %s (%s)" % [path, error_string(FileAccess.get_open_error())])
		return null
	var img := decode(buf)
	if img == null and Image.new().has_method("load_dds_from_buffer"):     # загрузчик движка (если есть)
		var im := Image.new()
		if im.call("load_dds_from_buffer", buf) == OK and not im.is_empty():
			if im.is_compressed():
				im.decompress()
			img = im
	if img == null:
		push_warning("DDS: %s — %s" % [path, last_info])
	return img


## Разбор файла в памяти → несжатая картинка или null (причина — last_info).
func decode(buf: PackedByteArray) -> Image:
	last_info = ""
	if buf.size() < 128 or buf.slice(0, 4).get_string_from_ascii() != "DDS ":
		last_info = "не DDS (нет «DDS »)"
		return null
	var h := buf.decode_u32(12)
	var w := buf.decode_u32(16)
	var pf := buf.decode_u32(80)
	var fcc := buf.slice(84, 88).get_string_from_ascii()
	var fcn := buf.decode_u32(84)
	var bits := buf.decode_u32(88)
	var masks := [buf.decode_u32(92), buf.decode_u32(96), buf.decode_u32(100), buf.decode_u32(104)]
	var off := 128
	var fmt = null
	if pf & DDPF_FOURCC:
		if fcc == "DX10":
			if buf.size() < 148:
				last_info = "обрезан заголовок DX10"
				return null
			var dx := buf.decode_u32(128)
			off = 148
			fmt = DXGI.get(dx)
			if fmt == null:
				last_info = "DXGI_FORMAT %d не поддержан" % dx
				return null
		else:
			fmt = FOURCC.get(fcc, D3DFMT.get(fcn))
			if fmt == null:
				last_info = "FourCC «%s» (%d) не поддержан" % [fcc, fcn]
				return null
	elif bits == 32 and masks == [0xff, 0xff00, 0xff0000, 0xff000000]:
		fmt = Image.FORMAT_RGBA8
	elif bits == 8 and (pf & DDPF_LUMINANCE) and masks[0] == 0xff:
		fmt = Image.FORMAT_L8
	elif bits == 16 and (pf & DDPF_LUMINANCE) and masks[0] == 0xffff and masks[3] == 0:
		fmt = "u16x1"
	elif pf & (DDPF_RGB | DDPF_LUMINANCE | DDPF_ALPHA):
		fmt = "mask"
	else:
		last_info = "формат точки не распознан (флаги 0x%x)" % pf
		return null
	if w == 0 or h == 0 or w > 32768 or h > 32768:
		last_info = "размер %d×%d" % [w, h]
		return null
	var img: Image
	if fmt is int and BLOCK.has(fmt):
		var need: int = ((w + 3) / 4) * ((h + 3) / 4) * int(BLOCK[fmt])
		if off + need > buf.size():
			last_info = "данных меньше, чем нужно (%d из %d)" % [buf.size() - off, need]
			return null
		img = Image.create_from_data(w, h, false, fmt, buf.slice(off, off + need))
		if img == null or img.is_empty():
			last_info = "движок не создал картинку формата %d" % fmt
			return null
		if img.decompress() != OK:
			last_info = "движок не раскрыл формат %d" % fmt
			return null
	elif fmt is int:
		var need: int = w * h * int(DIRECT[fmt])
		if off + need > buf.size():
			last_info = "данных меньше, чем нужно (%d из %d)" % [buf.size() - off, need]
			return null
		img = Image.create_from_data(w, h, false, fmt, buf.slice(off, off + need))
	else:
		img = _convert(str(fmt), buf, off, w, h, bits, masks, pf)
	if img == null or img.is_empty():
		if last_info == "":
			last_info = "не прочиталось (%s)" % str(fmt)
		return null
	last_info = "%d×%d, формат Image %d (%s)" % [w, h, img.get_format(), "DX10" if off == 148 else (fcc if pf & DDPF_FOURCC else "маски")]
	return img


## Форматы, которых у Image нет: 16 бит без знака → float 0..1; BGRA → RGBA; общий путь по маскам.
func _convert(kind: String, buf: PackedByteArray, off: int, w: int, h: int, bits: int, masks: Array, pf: int) -> Image:
	var n := w * h
	match kind:
		"u16x1", "u16x2", "u16x4":
			var c := int(kind.right(1))
			if off + n * c * 2 > buf.size():
				last_info = "данных меньше, чем нужно"
				return null
			var f := PackedFloat32Array()
			f.resize(n * c)
			for i in n * c:
				f[i] = float(buf.decode_u16(off + i * 2)) / 65535.0
			var fm := Image.FORMAT_RF if c == 1 else (Image.FORMAT_RGF if c == 2 else Image.FORMAT_RGBAF)
			return Image.create_from_data(w, h, false, fm, f.to_byte_array())
		"bgra8", "bgrx8":
			if off + n * 4 > buf.size():
				last_info = "данных меньше, чем нужно"
				return null
			var d := buf.slice(off, off + n * 4)
			var x := kind == "bgrx8"
			for i in n:
				var j := i * 4
				var b := d[j]
				d[j] = d[j + 2]
				d[j + 2] = b
				if x:
					d[j + 3] = 255
			return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, d)
		"mask":
			return _masked(buf, off, w, h, bits, masks, pf)
	last_info = "преобразование «%s» не сделано" % kind
	return null


## Общий путь: каждая точка — bits/8 байт, каналы по маскам; больше 8 бит в канале — RGBAF, иначе RGBA8.
func _masked(buf: PackedByteArray, off: int, w: int, h: int, bits: int, masks: Array, pf: int) -> Image:
	var bpp := bits / 8
	if bpp < 1 or bpp > 4:
		last_info = "бит на точку: %d" % bits
		return null
	var n := w * h
	if off + n * bpp > buf.size():
		last_info = "данных меньше, чем нужно"
		return null
	var lum := (pf & DDPF_LUMINANCE) != 0
	var alpha_only := (pf & DDPF_ALPHA) != 0 and not (pf & (DDPF_RGB | DDPF_LUMINANCE))
	var sh := []
	var mx := []
	var wide := false
	for m in masks:
		var s := 0
		var mm := int(m)
		if mm != 0:
			while ((mm >> s) & 1) == 0:
				s += 1
		sh.append(s)
		var top := (mm >> s) if mm != 0 else 0
		mx.append(float(top))
		wide = wide or top > 255
	var f := PackedFloat32Array()
	f.resize(n * 4)
	for i in n:
		var p := off + i * bpp
		var v := 0
		for k in bpp:
			v |= buf[p + k] << (8 * k)
		var ch := [0.0, 0.0, 0.0, 1.0]
		for c in 4:
			if mx[c] > 0.0:
				ch[c] = float((v & int(masks[c])) >> int(sh[c])) / float(mx[c])
		if lum:
			ch[1] = ch[0]
			ch[2] = ch[0]
		if alpha_only:
			ch[0] = ch[3]
			ch[1] = ch[3]
			ch[2] = ch[3]
		var j := i * 4
		f[j] = ch[0]
		f[j + 1] = ch[1]
		f[j + 2] = ch[2]
		f[j + 3] = ch[3]
	if wide:
		return Image.create_from_data(w, h, false, Image.FORMAT_RGBAF, f.to_byte_array())
	var d := PackedByteArray()
	d.resize(n * 4)
	for i in n * 4:
		d[i] = int(roundf(clampf(f[i], 0.0, 1.0) * 255.0))
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, d)
