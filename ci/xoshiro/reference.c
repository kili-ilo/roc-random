/*
 * Reference outputs for package/Xoshiro.roc.
 *
 * The core generators below are copied from the reference implementations by
 * David Blackman and Sebastiano Vigna, which are dedicated to the public domain
 * (CC0, http://creativecommons.org/publicdomain/zero/1.0/):
 *   https://prng.di.unimi.it/xoshiro256plusplus.c
 *   https://prng.di.unimi.it/splitmix64.c
 * Only the global state was turned into a struct parameter.
 *
 * The derived generators (bounded ints, floats, bool) are written to the same
 * specification as package/Xoshiro.roc, independently of it.
 *
 * Build and run: cc -O2 -ffp-contract=off -o reference reference.c && ./reference
 * (-ffp-contract=off stops the compiler fusing `lo + width * ratio` into one
 * FMA, which rounds differently from Roc.)
 * The output format matches kat.roc, so the two can be diffed line by line
 * (check_reference.sh does that).
 */
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

/* ---- splitmix64.c ---- */

static uint64_t splitmix64_next(uint64_t *x) {
	uint64_t z = (*x += 0x9e3779b97f4a7c15);
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
	return z ^ (z >> 31);
}

/* ---- xoshiro256plusplus.c ---- */

typedef struct { uint64_t s[4]; } state;

static inline uint64_t rotl(const uint64_t x, int k) {
	return (x << k) | (x >> (64 - k));
}

static uint64_t next(state *st) {
	uint64_t *s = st->s;
	const uint64_t result = rotl(s[0] + s[3], 23) + s[0];

	const uint64_t t = s[1] << 17;

	s[2] ^= s[0];
	s[3] ^= s[1];
	s[1] ^= s[2];
	s[0] ^= s[3];

	s[2] ^= t;

	s[3] = rotl(s[3], 45);

	return result;
}

static void jump_with(state *st, const uint64_t poly[4]) {
	uint64_t s0 = 0, s1 = 0, s2 = 0, s3 = 0;
	for (int i = 0; i < 4; i++)
		for (int b = 0; b < 64; b++) {
			if (poly[i] & UINT64_C(1) << b) {
				s0 ^= st->s[0];
				s1 ^= st->s[1];
				s2 ^= st->s[2];
				s3 ^= st->s[3];
			}
			next(st);
		}
	st->s[0] = s0;
	st->s[1] = s1;
	st->s[2] = s2;
	st->s[3] = s3;
}

static void jump(state *st) {
	static const uint64_t JUMP[] = { 0x180ec6d33cfd0aba, 0xd5a61266f0c9392c, 0xa9582618e03fc9aa, 0x39abdc4529b1661c };
	jump_with(st, JUMP);
}

static void long_jump(state *st) {
	static const uint64_t LONG_JUMP[] = { 0x76e15d3efefdcbbf, 0xc5004e441c522fb3, 0x77710069854ee241, 0x39109bb02acbe635 };
	jump_with(st, LONG_JUMP);
}

/* ---- seeding, as in Rust's rand_xoshiro `seed_from_u64` ---- */

static state seed(uint64_t x) {
	state st;
	for (int i = 0; i < 4; i++) st.s[i] = splitmix64_next(&x);
	return st;
}

/* ---- derived generators ---- */

static uint32_t next_u32(state *st) { return (uint32_t)(next(st) >> 32); }

/* Lemire's nearly divisionless method, for 1 <= n. */
static uint64_t below(state *st, uint64_t n) {
	unsigned __int128 m = (unsigned __int128)next(st) * n;
	uint64_t lo = (uint64_t)m;
	if (lo < n) {
		uint64_t threshold = -n % n;
		while (lo < threshold) {
			m = (unsigned __int128)next(st) * n;
			lo = (uint64_t)m;
		}
	}
	return (uint64_t)(m >> 64);
}

static uint64_t bounded_u64(state *st, uint64_t lo, uint64_t hi) {
	if (hi - lo == UINT64_MAX) return next(st);
	return lo + below(st, hi - lo + 1);
}

static int64_t bounded_i64(state *st, int64_t lo, int64_t hi) {
	uint64_t span = (uint64_t)hi - (uint64_t)lo;
	if (span == UINT64_MAX) return (int64_t)next(st);
	return (int64_t)((uint64_t)lo + below(st, span + 1));
}

static double unit_f64(state *st) { return (double)(next(st) >> 11) * 0x1.0p-53; }
static float unit_f32(state *st) { return (float)(next(st) >> 40) * 0x1.0p-24f; }
static int bool_(state *st) { return next(st) >> 63; }

static uint64_t f64_bits(double x) { uint64_t b; memcpy(&b, &x, 8); return b; }
static uint32_t f32_bits(float x) { uint32_t b; memcpy(&b, &x, 4); return b; }

/* ---- output ---- */

#define LINE(name, st, count, fmt, expr)       \
	do {                                       \
		state s_ = (st);                       \
		printf("%s:", name);                   \
		for (int i_ = 0; i_ < (count); i_++) { \
			state *g = &s_;                    \
			printf(" " fmt, expr);             \
		}                                      \
		printf("\n");                          \
	} while (0)

int main(void) {
	state ref = { { 1, 2, 3, 4 } };
	state j = seed(7), lj = seed(7);
	jump(&j);
	long_jump(&lj);

	LINE("u64 state=1,2,3,4", ref, 10, "%" PRIu64, next(g));
	LINE("u64 seed=0", seed(0), 4, "%" PRIu64, next(g));
	LINE("u64 seed=42", seed(42), 4, "%" PRIu64, next(g));
	LINE("u64 seed=18446744073709551615", seed(UINT64_MAX), 4, "%" PRIu64, next(g));
	LINE("u32 seed=42", seed(42), 4, "%" PRIu32, next_u32(g));
	LINE("u64 seed=7 jump", j, 3, "%" PRIu64, next(g));
	LINE("u64 seed=7 long_jump", lj, 3, "%" PRIu64, next(g));
	LINE("bounded_u64(1,6) seed=42", seed(42), 10, "%" PRIu64, bounded_u64(g, 1, 6));
	LINE("bounded_u64(0,2^63) seed=1", seed(1), 5, "%" PRIu64, bounded_u64(g, 0, UINT64_C(1) << 63));
	LINE("bounded_i64(-1000,1000) seed=3", seed(3), 5, "%" PRId64, bounded_i64(g, -1000, 1000));
	/* Floats are printed as their IEEE 754 bit patterns, so the check is exact. */
	LINE("f64(0,1) bits seed=42", seed(42), 3, "%" PRIu64, f64_bits(unit_f64(g)));
	LINE("f32(0,1) bits seed=42", seed(42), 3, "%" PRIu32, f32_bits(unit_f32(g)));
	LINE("f64(-5,5) bits seed=8", seed(8), 3, "%" PRIu64, f64_bits(-5.0 + 10.0 * unit_f64(g)));
	LINE("bool seed=42", seed(42), 8, "%d", bool_(g));
	return 0;
}
