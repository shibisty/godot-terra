#pragma once
// Math of JavaScript (V8 as in Node 22: fdlibm) for the sound runtime: the same results bit for bit as the web
// program, and the same on every platform (the C runtimes of MSVC and glibc round differently).
// fdlibm: Copyright (C) 1993-2004 by Sun Microsystems, Inc. (see bp_jsmath.cpp); V8: BSD-3-Clause.
#include <cmath>
#include <cstdint>

namespace bp_jsmath {
double acos(double x);
double acosh(double x);
double asin(double x);
double asinh(double x);
double atan(double x);
double atan2(double y, double x);
double cos(double x);
double sin(double x);
double tan(double x);
double exp(double x);
double expm1(double x);
double atanh(double x);
double log(double x);
double log1p(double x);
double log2(double x);
double log10(double x);
double cbrt(double x);
double pow(double x, double y);
double cosh(double x);
double sinh(double x);
double tanh(double x);
} // namespace bp_jsmath

// JavaScript semantics on top of the functions above.
namespace js {
inline bool nan(double x) { return x != x; }
inline double exp(double x) { return bp_jsmath::exp(x); }
inline double log(double x) { return bp_jsmath::log(x); }
inline double log2(double x) { return bp_jsmath::log2(x); }
inline double log10(double x) { return bp_jsmath::log10(x); }
inline double sin(double x) { return bp_jsmath::sin(x); }
inline double cos(double x) { return bp_jsmath::cos(x); }
inline double asin(double x) { return bp_jsmath::asin(x); }
inline double atan2(double y, double x) { return bp_jsmath::atan2(y, x); }
inline double cbrt(double x) { return bp_jsmath::cbrt(x); }
inline double sqrt(double x) { return std::sqrt(x); }
inline double abs(double x) { return std::fabs(x); }
inline double floor(double x) { return std::floor(x); }
inline double ceil(double x) { return std::ceil(x); }
/** Math.pow: 1 ** NaN and (±1) ** ±Infinity are NaN in JavaScript. */
inline double pow(double x, double y) {
	if (nan(y)) return NAN;
	if (std::isinf(y) && (x == 1 || x == -1)) return NAN;
	return bp_jsmath::pow(x, y);
}
/** Math.round: half up, -0 kept. */
inline double round(double x) {
	if (nan(x) || std::isinf(x)) return x;
	double r = std::floor(x);
	if (x - r >= 0.5) r += 1;
	if (r == 0 && (x < 0 || std::signbit(x))) return -0.0;
	return r;
}
/** Math.max / Math.min: NaN wins, +0 > -0. */
inline double max(double a, double b) {
	if (nan(a) || nan(b)) return NAN;
	if (a == 0 && b == 0) return std::signbit(a) ? b : a;
	return a > b ? a : b;
}
inline double min(double a, double b) {
	if (nan(a) || nan(b)) return NAN;
	if (a == 0 && b == 0) return std::signbit(a) ? a : b;
	return a < b ? a : b;
}
inline double sign(double x) { return nan(x) ? NAN : x > 0 ? 1 : x < 0 ? -1 : x; }
/** Math.hypot as V8 computes it: scaled by the largest value, Kahan-compensated sum of squares. */
inline double hypot(int n, const double *v) {
	double mx = 0;
	bool any_nan = false;
	for (int i = 0; i < n; i++) {
		double a = std::fabs(v[i]);
		if (std::isinf(a)) return INFINITY;
		if (nan(a)) any_nan = true;
		else if (a > mx) mx = a;
	}
	if (any_nan) return NAN;
	if (mx == 0) return 0;
	double sum = 0, comp = 0;
	for (int i = 0; i < n; i++) {
		double x = std::fabs(v[i]) / mx;
		double s = x * x - comp;
		double p = sum + s;
		comp = (p - sum) - s;
		sum = p;
	}
	return std::sqrt(sum) * mx;
}
inline double hypot(double a, double b) { double v[2] = {a, b}; return hypot(2, v); }
inline double hypot(double a, double b, double c) { double v[3] = {a, b, c}; return hypot(3, v); }
/** x === x ? a : b style tests. */
inline bool truthy(double x) { return x != 0 && !nan(x); }
} // namespace js
