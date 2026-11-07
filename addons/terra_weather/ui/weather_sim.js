// Панель «Погода и вода» (перенос weather.js панели Weather Simulation из Mariner Simulator).
// godot.call(имя, ...) - методы TerraWeatherSimPanel (addons/terra_weather/runtime/weather_sim_panel.gd).
// Godot зовёт refresh(state) раз в полсекунды и после открытия - ползунки показывают текущее состояние мира.
// Тексты - по-русски (языки Mariner, Lang, в стенде не нужны). Подписи строк постоянные, значения - в .wval
// фиксированной ширины.

let ready = false;
let busy = 0;           // пока JS сам ставит значения - события change не уходят в игру
const touched = {};     // id -> время последнего движения ползунка рукой (refresh его 1.5 с не трогает)
let waterList = null;   // {groups: [[id, имя]], presets: {группа: [[id, имя, поиск]]}, custom}
let shownGroup = null;
let shownCustom = false;
let gamePreset = null;  // пресет воды по данным игры
let curTab = "wx";
let cloudSig = "";
let tlKey = "";

function $(id) { return document.getElementById(id); }
// Списки <select> RmlUi шлют change с опозданием (на обновлении документа, когда busy уже снят) - и при addOption, и
// при установке value из refresh. В игру - только выбор рукой: недавно была мышь / клавиша и значение не то, что
// у игры (gameSel - последнее значение игры).
let lastUser = 0;
const gameSel = {};
function selUser(id, v) { return ready && busy === 0 && Date.now() - lastUser < 2000 && String(v) !== String(gameSel[id]); }
function setSel(id, v) {
	gameSel[id] = String(v);
	const el = $(id);
	if (el && el.value !== String(v)) el.value = String(v);
}
function escRml(t) { return String(t).replace(/\u2212/g, "-").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"); }

// ---------- вкладки (свои: <tabset> RmlUi не выбирается из скрипта) ----------
const TABS = ["wx", "sc", "sky", "sea", "water"];
function showTab(id, quiet) {
	if (TABS.indexOf(id) < 0) id = "wx";
	curTab = id;
	for (const t of TABS) {
		$("tab_" + t).setClass("sel", t === id);
		$("pane_" + t).setClass("off", t !== id);
	}
	if (!quiet && ready) godot.call("set_tab", id);
	if (id === "sc") { tlKey = ""; refreshScenario(); }
}

// ---------- выпадающий список пресетов воды с поиском (в <select> RmlUi поле ввода не встроить) ----------
let wpGroup = null;
let wpOpen = false;
function presetName(id) {
	if (!waterList) return id;
	if (id === "custom") return waterList.custom || "Свой (правки)";
	for (const g of waterList.groups)
		for (const p of (waterList.presets[g[0]] || [])) if (p[0] === id) return p[1];
	return id;
}
function wpQuery() { return String($("wp_q").value || "").trim().toLowerCase(); }
// без запроса - пресеты группы (по алфавиту, сортирует игра), с запросом - совпадения во всех группах
function wpItems() {
	const q = wpQuery();
	const out = [];
	if (!waterList) return out;
	if (q === "") {
		for (const p of (waterList.presets[wpGroup] || [])) out.push([p[0], p[1], ""]);
		if (gamePreset === "custom") out.push(["custom", presetName("custom"), ""]);
		return out;
	}
	for (const g of waterList.groups)
		for (const p of (waterList.presets[g[0]] || []))
			if ((String(p[1]) + " " + String(p[2] || "")).toLowerCase().indexOf(q) >= 0) out.push([p[0], p[1], g[1]]);
	out.sort(function (a, b) { return a[1] < b[1] ? -1 : (a[1] > b[1] ? 1 : 0); });
	return out;
}
let wpShown = [];
function wpRender() {
	wpShown = wpItems();
	let rml = "";
	for (let i = 0; i < wpShown.length; i++) {
		const it = wpShown[i];
		rml += '<div class="combo-opt' + (it[0] === gamePreset ? " cur" : "") + '" id="wp_o' + i + '">' + escRml(it[1]) +
			(it[2] ? ' <span class="combo-grp">· ' + escRml(it[2]) + '</span>' : "") + '</div>';
	}
	if (wpShown.length === 0) rml = '<div class="combo-none">Ничего не найдено</div>';
	$("wp_list").innerRML = rml;
	for (let i = 0; i < wpShown.length; i++) {
		const id = wpShown[i][0];
		$("wp_o" + i).addEventListener("click", function () { wpPick(id); });
	}
}
function wpSetOpen(on) {
	wpOpen = on;
	$("wp").setClass("open", on);
	if (on) {
		$("wp_q").value = "";
		wpRender();
		$("wp_q").focus();
	} else {
		$("wp_q").blur();
		godot.call("set_typing", false);
	}
}
function wpPick(id) {
	wpSetOpen(false);
	if (!id || id === "custom" || id === gamePreset) return;
	gamePreset = id;
	$("wp_val").innerRML = escRml(presetName(id));
	send("w_preset", id);
}
// Enter в строке поиска - первый найденный, Esc - закрыть (клавиши ловит хозяин панели, пока идёт ввод)
function onEnter() { if (wpOpen && wpShown.length > 0) wpPick(wpShown[0][0]); }
function onEscape() { if (wpOpen) wpSetOpen(false); }
function fillPresets(group, current) {
	if (!waterList) return;
	wpGroup = group;
	shownGroup = group;
	shownCustom = current === "custom";
	if (current) $("wp_val").innerRML = escRml(presetName(current));
	if (wpOpen) wpRender();
}
function loadWater() {
	const wl = godot.call("water_presets");
	if (!wl) return;
	waterList = wl;
	busy++;
	const g = $("w_group").value;
	$("w_group").removeAllOptions();
	for (const it of wl.groups) $("w_group").addOption(it[1], it[0]);
	if (g) { $("w_group").value = g; fillPresets(g, gamePreset); }
	busy--;
}
function waterSave() {
	const r = godot.call("water_save", String($("w_name").value));
	$("w_save_val").innerRML = escRml(r || "");
	if (r && r.indexOf("сохранён") >= 0) { loadWater(); shownGroup = null; }
}

// ---------- облака: пресеты, слои неба, род слоя ----------
function loadClouds() {
	const c = godot.call("cloud_lists");
	if (!c) return;
	busy++;
	$("cl_preset").removeAllOptions();
	$("cl_preset").addOption("— по погоде / свои слои —", "");
	for (const it of c.presets) $("cl_preset").addOption(it[1], it[0]);
	$("cl_layer").removeAllOptions();
	for (const it of c.layers) $("cl_layer").addOption(it[1], String(it[0]));
	if (c.layers.length === 0) $("cl_layer").addOption("нет слоёв", "-1");
	if ($("cl_genus").value === "" || $("cl_genus").value === undefined) {
		$("cl_genus").removeAllOptions();
		for (const it of c.genera) $("cl_genus").addOption(it[1], it[0]);
	}
	setSel("cl_preset", c.preset);
	setSel("cl_layer", c.edit);
	if (c.genus) setSel("cl_genus", c.genus);
	busy--;
}
function cloudAdd() { godot.call("cloud_add", $("cl_genus").value); cloudSig = ""; }
function cloudRemove() { godot.call("cloud_remove"); cloudSig = ""; }

// ---------- палитра неба (UI1 Mariner) ----------
const SKY_COLORS = ["sk_z", "sk_h", "sk_r", "sk_l"];
function hsvHex(h, s) {
	const f = function (n) {
		const k = (n + h / 60) % 6;
		const v = 1 - s * Math.max(0, Math.min(k, 4 - k, 1));
		const x = Math.round(v * 255).toString(16);
		return x.length < 2 ? "0" + x : x;
	};
	return "#" + f(5) + f(3) + f(1);
}
function skySwatch(p) {
	const el = $(p + "_sw");
	if (el) el.setProperty("background-color", hsvHex(Number($(p + "h").value), Number($(p + "s").value) / 100));
}
function loadSky() {
	const l = godot.call("sky_lists");
	if (!l) return;
	busy++;
	const st = $("sk_state").value, pal = $("sk_pal").value;
	$("sk_state").removeAllOptions();
	for (const it of l.states) $("sk_state").addOption(it[1], it[0]);
	$("sk_pal").removeAllOptions();
	for (const it of l.palettes) $("sk_pal").addOption(it[1], it[0]);
	if (st) $("sk_state").value = st;
	if (pal) $("sk_pal").value = pal;
	busy--;
}
function skySave() {
	const r = godot.call("sky_save", $("sk_name").value);
	if (r) { loadSky(); setSel("sk_pal", r); }
}
function skyDelete() {
	godot.call("sky_delete", $("sk_pal").value);
	loadSky();
}
function skyResetState() { godot.call("sky_reset_state"); }
// время и дата точно (поле «Точно») и по часам компьютера
function dtSet() { $("dt_val").innerRML = godot.call("set_datetime", String($("dt_in").value)); }
function dtNow() { $("dt_val").innerRML = godot.call("set_datetime_now"); }

// ---------- сценарий: кнопки, шкала ±48 ч, «смотреть на», прогноз ----------
let scList = [];
function loadScenarios() {
	scList = godot.call("scenario_list") || [];
	let rml = "";
	for (let i = 0; i < scList.length; i++)
		rml += '<button class="scbtn" id="sc_' + escRml(scList[i][0]) + '">' + escRml(scList[i][1]) + '</button>';
	$("sc_grid").innerRML = rml;
	for (let i = 0; i < scList.length; i++) {
		const id = scList[i][0];
		$("sc_" + id).addEventListener("click", function () { godot.call("select_scenario", id); tlKey = ""; refreshScenario(); });
	}
}
function lookNow() { godot.call("set_look", 0); tlKey = ""; refreshScenario(); }
// строки шкалы: [верх dp, высота dp, подпись]
const TL_ROWS = [[0, 40, "Давление"], [40, 40, "Ветер"], [80, 40, "Осадки"], [120, 15, "Обл. верх"],
	[135, 15, "Обл. сред"], [150, 15, "Обл. низ"], [165, 15, "Обл. верт"]];
const TL_KIND = { rain: "#4f9be8", snow: "#e8eef5", hail: "#b48cf0" };
function tlBuild(n, from, to) {
	let ax = "";
	for (const h of [-48, -24, 0, 24, 48]) {
		const x = (h - from) / (to - from) * 100;
		ax += '<div class="tl-ax" style="left: ' + Math.min(Math.max(x - 3, 0), 92).toFixed(1) + '%;">' + (h > 0 ? "+" : (h < 0 ? "-" : "")) + Math.abs(h) + ' ч</div>';
	}
	let rml = '<div class="tl-plot" id="tl_plot"><div id="tl_data"></div>';
	for (const r of TL_ROWS) rml += '<div class="tl-row" style="top: ' + r[0] + 'dp; height: ' + r[1] + 'dp;"></div>';
	rml += '<div class="tl-now" id="tl_now"></div><div class="tl-cur" id="tl_cur"></div><div id="tl_hit"></div></div>';
	rml += '<div class="tl-axis">' + ax + '</div>';
	for (const r of TL_ROWS) rml += '<div class="tl-lab" style="top: ' + (r[0] + (r[1] > 20 ? 12 : 1)) + 'dp;">' + r[2] + '</div>';
	$("tl").innerRML = rml;
	let hit = "";
	const w = 100 / n;
	for (let i = 0; i < n; i++)
		hit += '<div class="tl-c" id="tlh' + i + '" style="left: ' + (i * w).toFixed(3) + '%; width: ' + w.toFixed(3) + '%; top: 0dp; height: 180dp;"></div>';
	$("tl_hit").innerRML = hit;
	for (let i = 0; i < n; i++) {
		const h = from + (to - from) * i / Math.max(n - 1, 1);
		$("tlh" + i).addEventListener("click", function () { godot.call("set_look", h); tlKey = ""; refreshScenario(); });
	}
}
let tlN = 0;
function tlDraw(d) {
	const s = d.samples;
	const n = s.length;
	if (n === 0) return;
	if (n !== tlN) { tlBuild(n, d.from, d.to); tlN = n; }
	const w = 100 / n;
	let rml = "";
	const plo = d.p_lo, phi = Math.max(d.p_hi, d.p_lo + 1), whi = Math.max(d.w_hi, 1);
	for (let i = 0; i < n; i++) {
		const x = (i * w).toFixed(3) + "%";
		const ww = w.toFixed(3) + "%";
		const p = s[i];
		// давление - точка; ветер - порывы (светлее) и ветер; осадки - столбик по виду, молнии - жёлтая метка
		const py = 2 + 34 * (1 - (p[1] - plo) / (phi - plo));
		rml += '<div class="tl-c" style="left: ' + x + '; width: ' + ww + '; top: ' + py.toFixed(1) + 'dp; height: 3dp; background-color: #c4d2df;"></div>';
		const gh = 36 * Math.min(p[3] / whi, 1), wh = 36 * Math.min(p[2] / whi, 1);
		rml += '<div class="tl-c" style="left: ' + x + '; width: ' + ww + '; top: ' + (78 - gh).toFixed(1) + 'dp; height: ' + gh.toFixed(1) + 'dp; background-color: #62b4ff40;"></div>';
		rml += '<div class="tl-c" style="left: ' + x + '; width: ' + ww + '; top: ' + (78 - wh).toFixed(1) + 'dp; height: ' + wh.toFixed(1) + 'dp; background-color: #62b4ffb0;"></div>';
		if (p[4] > 0.02) {
			const ph = 36 * Math.min(Math.sqrt(p[4] / 12), 1);
			rml += '<div class="tl-c" style="left: ' + x + '; width: ' + ww + '; top: ' + (118 - ph).toFixed(1) + 'dp; height: ' + ph.toFixed(1) + 'dp; background-color: ' + (TL_KIND[p[5]] || "#4f9be8") + ';"></div>';
		}
		if (p[6] > 0.1) rml += '<div class="tl-c" style="left: ' + x + '; width: ' + ww + '; top: 81dp; height: 4dp; background-color: #ffd84a;"></div>';
		for (let k = 0; k < 4; k++) {
			const c = Math.min(Math.max(p[7 + k], 0), 1);
			if (c < 0.03) continue;
			const a = Math.round(40 + 200 * c).toString(16);
			rml += '<div class="tl-c" style="left: ' + x + '; width: ' + ww + '; top: ' + (121 + 15 * k) + 'dp; height: 13dp; background-color: #dfe8f2' + (a.length < 2 ? "0" + a : a) + ';"></div>';
		}
	}
	$("tl_data").innerRML = rml;
	const xn = (0 - d.from) / (d.to - d.from) * 100;
	$("tl_now").setProperty("left", xn.toFixed(2) + "%");
	const xc = (d.off - d.from) / (d.to - d.from) * 100;
	$("tl_cur").setProperty("left", xc.toFixed(2) + "%");
	$("tl_cur").setClass("hidden", Math.abs(d.off) < 1e-4);
}
function refreshScenario() {
	if (!ready) return;
	const d = godot.call("scenario_state");
	if (!d) return;
	busy++;
	$("sc_status").innerRML = escRml(d.status).replace(/\n/g, "<br/>");
	for (const sc of scList) { const b = $("sc_" + sc[0]); if (b) b.setClass("on", sc[0] === d.scenario); }
	if (!(touched["look"] && Date.now() - touched["look"] < 1500)) { $("look").value = String(d.off); label("look"); }
	$("look_now").setClass("hidden", Math.abs(d.off) < 1e-4);
	$("sc_fc").innerRML = escRml(d.forecast).replace(/\n/g, "<br/>");
	$("sc_coming").innerRML = "Что придёт: " + escRml(d.coming);
	busy--;
	if (d.tl_key !== tlKey) {
		tlKey = d.tl_key;
		const t = godot.call("timeline_data");
		if (t) tlDraw(t);
	}
}

// ---------- форматы и шкалы ----------
const MONTHS = ["янв", "фев", "мар", "апр", "мая", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"];
const MDAYS = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
const DIRS16 = ["С", "ССВ", "СВ", "ВСВ", "В", "ВЮВ", "ЮВ", "ЮЮВ", "Ю", "ЮЮЗ", "ЮЗ", "ЗЮЗ", "З", "ЗСЗ", "СЗ", "ССЗ"];
function fmtDate(doy) {
	let d = Math.round(doy);
	for (let m = 0; m < 12; m++) {
		if (d <= MDAYS[m]) return d + " " + MONTHS[m];
		d -= MDAYS[m];
	}
	return "31 дек";
}
function fmtTime(h) {
	const hh = Math.floor(h);
	const mm = Math.floor((h - hh) * 60);
	return (hh < 10 ? "0" : "") + hh + ":" + (mm < 10 ? "0" : "") + mm;
}
function fmtOff(h) {
	const a = Math.abs(h);
	if (a < 1e-4) return "сейчас";
	const hh = Math.floor(a + 1e-6), mm = Math.round((a - hh) * 60);
	return (h < 0 ? "-" : "+") + hh + (mm > 0 ? ":" + (mm < 10 ? "0" : "") + mm : "") + " ч";
}
// логарифмические шкалы (как Mariner)
function depthFromSlider(v) { return 2 * Math.pow(3000, v / 100); }          // 2 м .. 6 км
function depthToSlider(d) { return 100 * Math.log(Math.max(d, 2) / 2) / Math.log(3000); }
// разгон 0.5 км .. 2000 км (логарифмически), 100 - открытый океан (0 в игре - без предела)
function fetchFromSlider(v) { return v >= 100 ? 0 : 0.5 * Math.pow(4000, v / 100); }
function fetchToSlider(f) { return f <= 0 ? 100 : Math.min(99.5, Math.max(0, 100 * Math.log(f / 0.5) / Math.log(4000))); }
function rogueFromSlider(v) { return 5 * Math.pow(240, v / 100); }           // 5 м .. 1200 м
function visFromSlider(v) { return 0.3 * Math.pow(300, v / 100); }            // 0.3 .. 90 м
function visToSlider(m) { return 100 * Math.log(Math.max(m, 0.3) / 0.3) / Math.log(300); }
// солёность: 0..80 ползунка - 0..45 ‰ (моря и океаны), 80..100 - 45..350 ‰ (рассолы, Мёртвое море)
function salFromSlider(v) { return v <= 80 ? v / 80 * 45 : 45 + (v - 80) / 20 * 305; }
function salToSlider(s) { return s <= 45 ? s / 45 * 80 : 80 + (s - 45) / 305 * 20; }
// температура воды -2..40 °C - линейно, 40..55 ползунка - 40..100 °C (горячие озёра, ×4)
function wtFromSlider(v) { return v <= 40 ? v : 40 + (v - 40) * 4; }
function wtToSlider(t) { return t <= 40 ? t : 40 + (t - 40) / 4; }
// число со знаком (минус - ASCII: знака U+2212 в шрифте RmlUi не видно); plus - ставить «+» у положительных
function fmtSigned(v, d, plus) { const a = Number(v); return (a < 0 ? "-" : (plus && a > 0 ? "+" : "")) + Math.abs(a).toFixed(d); }
function fmtM(m) { return m >= 1000 ? (m / 1000).toFixed(m >= 10000 ? 0 : 1) + " км" : (m >= 10 ? Math.round(m) : m.toFixed(1)) + " м"; }
function pct(v) { return Math.round(v) + " %"; }

const LABELS = {
	temp: function (v) { return fmtSigned(v, 1, false) + " °C"; },
	hum: pct,
	wind: function (v) { return Number(v).toFixed(1) + " м/с"; },
	wdir: function (v) { const a = Math.round(v); return (a < 10 ? "00" : a < 100 ? "0" : "") + a + "° " + DIRS16[Math.round(((a % 360) + 360) % 360 / 22.5) % 16]; },
	cl_cov: pct,
	cl_base: function (v) { return Math.round(v) + " м"; },
	cl_thick: function (v) { return fmtM(Number(v)); },
	cl_dens: pct,
	cl_speed: function (v) { return "x" + (Number(v) / 100).toFixed(1); },
	rain: function (v) { return Number(v).toFixed(1) + " мм/ч"; },
	look: function (v) { return fmtOff(Number(v)); },
	tod: function (v) { return fmtTime(Number(v)); },
	doy: function (v) { return fmtDate(Number(v)); },
	year: function (v) { return String(Math.round(v)); },
	lat: function (v) { const a = Number(v); return Math.abs(a).toFixed(1) + "° " + (a >= 0 ? "с.ш." : "ю.ш."); },
	lon: function (v) { const a = Number(v); return Math.abs(a).toFixed(1) + "° " + (a >= 0 ? "в.д." : "з.д."); },
	st_gain: pct, mw_gain: pct,
	cv_floor: pct, cv_powder: pct, cv_ms: pct, cv_amb: pct, cv_fwd: pct, cv_relief: pct, cv_warm: pct,
	lk_crown: pct, lk_top: pct, lk_gloss: pct, lk_haze: pct, lk_sun: pct, lk_ao: pct, lk_con: pct, lk_leaf: pct,
	lf_valley: pct, lf_water: pct, lf_forest: pct, lf_bounce: pct,
	lk_ev: function (v) { return (Number(v) > 0 ? "\u2212" : "") + (Number(v) / 100).toFixed(2) + " EV"; },
	sun_size: function (v) { return "x" + Number(v).toFixed(1); },
	moon_size: function (v) { return "x" + Number(v).toFixed(1); },
	sk_amt: pct, sk_sat: pct, sk_val: pct,
	sk_zh: null, sk_hh: null, sk_rh: null, sk_lh: null,
	sk_zs: function (v) { return Math.round($("sk_zh").value) + "° " + Math.round(v) + "%"; },
	sk_hs: function (v) { return Math.round($("sk_hh").value) + "° " + Math.round(v) + "%"; },
	sk_rs: function (v) { return Math.round($("sk_rh").value) + "° " + Math.round(v) + "%"; },
	sk_ls: function (v) { return Math.round($("sk_lh").value) + "° " + Math.round(v) + "%"; },
	wave: function (v) { return Number(v).toFixed(1) + " м"; },
	wv_spread: function (v) { return "cos^" + Number(v).toFixed(1); },
	wv_cross: pct, wv_swell: pct, wv_chop: pct, wv_facet: pct, wv_lean: pct, wv_foam: pct, wv_wcap: pct,
	wv_fpers: pct, wv_fdet: pct, wv_body: pct, wv_form: pct,
	depth: function (v) { return fmtM(depthFromSlider(Number(v))); },
	fetch: function (v) { const f = fetchFromSlider(Number(v)); return f <= 0 ? "океан" : fmtM(f * 1000); },
	rg_h: function (v) { return fmtM(rogueFromSlider(Number(v))); },
	rg_w: function (v) { return fmtM(Number(v)); },
	rg_l: function (v) { return Number(v) <= 0 ? "авто" : fmtM(Number(v)); },
	w_sal: function (v) { const s = salFromSlider(Number(v)); return s.toFixed(s < 10 ? 1 : 0) + " ‰"; },
	w_temp: function (v) { const t = wtFromSlider(Number(v)); return fmtSigned(t, t > 40 ? 0 : 1, false) + " °C"; },
	w_sh: function (v) { return Math.round(v) + "°"; }, w_ss: pct, w_sv: pct,
	w_uh: function (v) { return Math.round(v) + "°"; }, w_us: pct, w_uv: pct,
	w_vis: function (v) { return fmtM(visFromSlider(Number(v))); },
	w_turb: function (v) { return "x" + (Number(v) / 100).toFixed(2); },
	w_sand: pct, w_plank: pct, w_algae: pct, w_tannin: pct, w_patch: pct,
};
// ползунки, которые переводят «авто» в «вручную» (флажок) - как Mariner
const AUTO_OF = { temp: "temp_auto", hum: "hum_auto", wind: "wind_auto", wdir: "wind_auto", wave: "wave_auto",
	w_temp: "w_temp_auto", cl_cov: "cl_auto", cl_base: "cl_auto", cl_thick: "cl_auto", cl_dens: "cl_auto" };
// ползунки без отправки в игру (волна-убийца - по кнопке)
const LOCAL = { rg_h: 1, rg_w: 1, rg_l: 1 };
const CONVERT = { depth: depthFromSlider, fetch: fetchFromSlider, w_vis: visFromSlider, w_sal: salFromSlider, w_temp: wtFromSlider };

function label(id) {
	if (id.startsWith("sk_") && id.length === 5 && (id[4] === "h" || id[4] === "s")) {
		// тон и насыщенность одного цвета - одна подпись (у ползунка насыщенности) и образец
		const p = id.substring(0, 4);
		$(p + "s_val").innerRML = LABELS[p + "s"]($(p + "s").value);
		skySwatch(p);
		return;
	}
	const el = $(id + "_val");
	if (el && LABELS[id]) el.innerRML = LABELS[id]($(id).value);
}

function send(name, value) {
	if (ready && busy === 0) godot.call("set_value", name, value);
}

document.addEventListener("load", function () {
	for (const id in LABELS) {
		const el = $(id);
		if (!el) { console.error("weather_sim: no element " + id); continue; }
		el.addEventListener("change", function (e) {
			label(id);
			if (busy > 0) return;
			touched[id] = Date.now();
			if (LOCAL[id]) return;
			let v = Number(e.value);
			if (AUTO_OF[id] && $(AUTO_OF[id])) $(AUTO_OF[id]).checked = false;     // рукой - вручную (игра снимает «авто» сама)
			if (id === "rain") { busy++; $("rain_mode").value = "on"; busy--; }
			if (id === "look") { godot.call("set_look", v); tlKey = ""; return; }
			if (CONVERT[id]) v = CONVERT[id](v);
			send(id, v);
		});
	}
	for (const id of ["temp_auto", "hum_auto", "wind_auto", "w_temp_auto", "wave_auto", "cl_auto", "st_lines", "st_names", "sk_prev", "rg_auto"]) {
		if (!$(id)) continue;
		$(id).addEventListener("change", function () { if (busy === 0) send(id, $(id).checked); });
	}
	document.addEventListener("mousedown", function () { lastUser = Date.now(); });
	document.addEventListener("keydown", function () { lastUser = Date.now(); });
	const pick = function (id, fn) {
		$(id).addEventListener("change", function (e) {
			if (!selUser(id, e.value)) return;
			gameSel[id] = String(e.value);
			fn(e.value);
		});
	};
	pick("sk_state", function (v) { send("sk_state", v); });
	pick("sk_mode", function (v) { send("sk_mode", Number(v)); });
	pick("sk_pal", function (v) { godot.call("sky_apply", v); });
	pick("tscale", function (v) { send("tscale", Number(v)); });
	pick("rain_mode", function (v) { send("rain_mode", v); });
	pick("pkind", function (v) { send("pkind", v); });
	pick("cl_preset", function (v) { if (v !== "") { send("cl_preset", v); cloudSig = ""; } });
	pick("cl_layer", function (v) { send("cl_layer", Number(v)); cloudSig = ""; });
	pick("cl_genus", function (v) { send("cl_genus", v); cloudSig = ""; });
	// водоёмы: группа (океаны, моря, озёра, реки, особые, свои) -> пресеты группы
	$("w_group").addEventListener("change", function (e) {
		if (!waterList || !selUser("w_group", e.value)) return;
		gameSel["w_group"] = String(e.value);
		fillPresets(e.value, null);
		const first = (waterList.presets[e.value] || [])[0];
		if (first) { gamePreset = first[0]; godot.call("set_value", "w_preset", first[0]); }
	});
	// клик по голове и внутри списка не уходит документу; любой другой клик (в т.ч. по другому списку) - закрыть
	$("wp_head").addEventListener("click", function (e) { e.stopPropagation(); wpSetOpen(!wpOpen); });
	$("wp_pop").addEventListener("click", function (e) { e.stopPropagation(); });
	document.addEventListener("click", function () { if (wpOpen) wpSetOpen(false); });
	const sels = document.querySelectorAll("select");
	for (let i = 0; i < sels.length; i++)
		sels[i].addEventListener("mousedown", function () { if (wpOpen) wpSetOpen(false); });
	$("wp_q").addEventListener("change", function () { if (wpOpen) wpRender(); });
	// пока в поле ввода - клавиши игре не отдаём (set_typing)
	const texts = document.querySelectorAll("input");
	for (let i = 0; i < texts.length; i++) {
		const el = texts[i];
		if (el.getAttribute("type") !== "text") continue;
		el.addEventListener("focus", function () { godot.call("set_typing", true); });
		el.addEventListener("blur", function () { godot.call("set_typing", false); });
	}
	loadWater();
	loadSky();
	loadScenarios();
	ready = true;
	showTab(String(godot.call("get_tab") || "wx"), true);
	for (const id in LABELS) if ($(id)) label(id);
});

// состояние мира -> панель (ползунок, который тянут, не трогаем)
function refresh(s) {
	busy++;
	try {
		refreshInner(s);
	} catch (e) {
		console.error("weather_sim refresh: " + e);
	}
	busy--;
	if (curTab === "sc") refreshScenario();
}

function chk(id, v) { const el = $(id); if (el) el.checked = v; }

function refreshInner(s) {
	const set = function (id, v) {
		const el = $(id);
		if (el && !(touched[id] && Date.now() - touched[id] < 1500)) { el.value = String(v); label(id); }
	};
	// погода
	set("temp", s.temp); chk("temp_auto", s.temp_auto);
	set("hum", s.hum); chk("hum_auto", s.hum_auto);
	set("wind", s.wind); set("wdir", s.wdir); chk("wind_auto", s.wind_auto);
	if (s.cl_sig !== cloudSig) { cloudSig = s.cl_sig; loadClouds(); }
	chk("cl_auto", s.cl_auto);
	set("cl_cov", s.cl_cov); set("cl_base", s.cl_base); set("cl_thick", s.cl_thick); set("cl_dens", s.cl_dens);
	set("cl_speed", s.cl_speed);
	set("rain", s.rain);
	setSel("rain_mode", s.rain_mode);
	setSel("pkind", s.pkind);
	$("pkind_val").innerRML = escRml(s.pkind_now);
	// время и небо
	set("tod", s.tod); set("doy", s.doy); set("year", s.year); set("lat", s.lat); set("lon", s.lon);
	setSel("tscale", s.tscale);
	$("moon_val").innerRML = "луна " + Math.round(s.moon * 100) + " %";
	set("st_gain", s.st_gain); set("mw_gain", s.mw_gain); set("sun_size", s.sun_size); set("moon_size", s.moon_size);
	if (s.cv_floor !== undefined) {
		set("cv_floor", s.cv_floor); set("cv_powder", s.cv_powder); set("cv_ms", s.cv_ms); set("cv_amb", s.cv_amb);
		set("cv_fwd", s.cv_fwd); set("cv_relief", s.cv_relief); set("cv_warm", s.cv_warm);
	}
	if (s.lk_crown !== undefined) {
		set("lk_crown", s.lk_crown); set("lk_top", s.lk_top); set("lk_gloss", s.lk_gloss); set("lk_ev", s.lk_ev);
		set("lk_sun", s.lk_sun); set("lk_ao", s.lk_ao); set("lk_con", s.lk_con); set("lk_leaf", s.lk_leaf);
	}
	if (s.lk_haze !== undefined) set("lk_haze", s.lk_haze);
	if (s.lf_valley !== undefined) {
		set("lf_valley", s.lf_valley); set("lf_water", s.lf_water); set("lf_forest", s.lf_forest); set("lf_bounce", s.lf_bounce);
	}
	chk("st_lines", s.st_lines); chk("st_names", s.st_names);
	$("zone_val").innerRML = "UTC" + (s.zone >= 0 ? "+" : "-") + Math.abs(s.zone);
	if (s.sk_state !== undefined) {
		setSel("sk_state", s.sk_state);
		setSel("sk_pal", s.sk_pal);
		setSel("sk_mode", s.sk_mode);
		chk("sk_prev", s.sk_prev);
		set("sk_amt", s.sk_amt); set("sk_sat", s.sk_sat); set("sk_val", s.sk_val);
		for (const p of SKY_COLORS) { set(p + "h", s[p + "h"]); set(p + "s", s[p + "s"]); }
	}
	// море
	if (s.wave !== undefined) {
		set("wave", s.wave); chk("wave_auto", s.wave_auto);
		set("wv_spread", s.wv_spread); set("wv_cross", s.wv_cross); set("wv_swell", s.wv_swell); set("wv_chop", s.wv_chop);
		set("wv_facet", s.wv_facet); set("wv_lean", s.wv_lean); set("wv_foam", s.wv_foam); set("wv_wcap", s.wv_wcap);
		set("wv_fpers", s.wv_fpers); set("wv_fdet", s.wv_fdet); set("wv_body", s.wv_body); set("wv_form", s.wv_form);
		set("depth", depthToSlider(s.depth));
		set("fetch", fetchToSlider(s.fetch));
		chk("rg_auto", s.rg_auto);
		$("rg_val").innerRML = escRml(s.rg_text);
	}
	// вода
	if (s.w_preset !== undefined) {
		gamePreset = s.w_preset;
		if (s.w_group !== undefined && (shownGroup !== s.w_group || (s.w_preset === "custom") !== shownCustom)) {
			setSel("w_group", s.w_group);
			fillPresets(s.w_group, s.w_preset);
		}
		$("wp_val").innerRML = escRml(presetName(s.w_preset));
		set("w_sh", s.w_sh); set("w_ss", s.w_ss); set("w_sv", s.w_sv);
		set("w_uh", s.w_uh); set("w_us", s.w_us); set("w_uv", s.w_uv);
		set("w_vis", visToSlider(s.w_vis)); set("w_turb", s.w_turb);
		set("w_sal", salToSlider(s.w_sal));
		$("w_sal_val").innerRML = s.w_sal.toFixed(s.w_sal < 10 ? 1 : 0) + " ‰";
		$("w_rho_val").innerRML = s.w_rho.toFixed(1) + " кг/м³";
		set("w_temp", wtToSlider(s.w_temp)); chk("w_temp_auto", s.w_temp_auto);
		$("w_tf_val").innerRML = fmtSigned(s.w_tf, 1, false) + " °C";
		$("w_trend_val").innerRML = (s.w_temp_auto ? fmtSigned(s.w_trend, 2, true) + " °C/ч" : "вручную") +
			" · планктон ×" + s.w_bloom.toFixed(2);
		$("fog_val").innerRML = s.fog_regime === "none" ? "нет тумана" :
			(s.fog_regime === "steam" ? "парение" : "адвективный") + " " + Math.round(s.fog_amt) + " % · " +
			fmtM(s.fog_h) + " · вид. " + fmtM(s.fog_vis);
		set("w_sand", s.w_sand); set("w_plank", s.w_plank); set("w_algae", s.w_algae); set("w_tannin", s.w_tannin); set("w_patch", s.w_patch);
		$("w_sw_surf").setProperty("background-color", s.w_sw_surf);
		$("w_sw_under").setProperty("background-color", s.w_sw_under);
	}
	$("tab_sea").setClass("hidden", !s.has_ocean);
	$("tab_water").setClass("hidden", !s.has_ocean);
	$("tab_sc").setClass("hidden", !s.has_weather);
	$("pause").innerRML = s.paused ? "Продолжить" : "Пауза мира";
	$("pause").setClass("on", s.paused);
}

// Godot: узлы привязаны (bind) - списки заново
function reloadLists() {
	if (!ready) return;
	loadWater();
	loadSky();
	loadScenarios();
	cloudSig = "";
	shownGroup = null;
	tlKey = "";
}

function togglePause() { godot.call("toggle_pause"); }

function rogue() {
	godot.call("spawn_rogue", rogueFromSlider(Number($("rg_h").value)), Number($("rg_w").value), Number($("rg_l").value), $("rg_from").value, Number($("rg_kind").value));
}

// сброс: все ручные значения - к «авто» и к началу стенда (пресет воды, волны, облака)
function resetWorld() { godot.call("reset_world"); tlKey = ""; cloudSig = ""; }
