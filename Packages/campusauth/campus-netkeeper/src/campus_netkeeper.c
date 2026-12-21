/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * Multi-Province NetKeeper / ShanXun / YiXun pppd 2.5+ Plugin & Standalone CLI
 * Cross-architecture clean-room implementation (x86_64 / aarch64 / armv7).
 */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* ---------------- Minimal RFC 1321 MD5 ---------------- */
typedef struct {
	uint32_t state[4];
	uint32_t count[2];
	uint8_t buffer[64];
} nk_md5_ctx;

static const uint32_t nk_md5_k[64] = {
	0xd76aa478,0xe8c7b756,0x242070db,0xc1bdceee,0xf57c0faf,0x4787c62a,0xa8304613,0xfd469501,
	0x698098d8,0x8b44f7af,0xffff5bb1,0x895cd7be,0x6b901122,0xfd987193,0xa679438e,0x49b40821,
	0xf61e2562,0xc040b340,0x265e5a51,0xe9b6c7aa,0xd62f105d,0x02441453,0xd8a1e681,0xe7d3fbc8,
	0x21e1cde6,0xc33707d6,0xf4d50d87,0x455a14ed,0xa9e3e905,0xfcefa3f8,0x676f02d9,0x8d2a4c8a,
	0xfffa3942,0x8771f681,0x6d9d6122,0xfde5380c,0xa4beea44,0x4bdecfa9,0xf6bb4b60,0xbebfbc70,
	0x289b7ec6,0xeaa127fa,0xd4ef3085,0x04881d05,0xd9d4d039,0xe6db99e5,0x1fa27cf8,0xc4ac5665,
	0xf4292244,0x432aff97,0xab9423a7,0xfc93a039,0x655b59c3,0x8f0ccc92,0xffeff47d,0x85845dd1,
	0x6fa87e4f,0xfe2ce6e0,0xa3014314,0x4e0811a1,0xf7537e82,0xbd3af235,0x2ad7d2bb,0xeb86d391
};

static const uint8_t nk_md5_s[64] = {
	7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
	5, 9,14,20,5, 9,14,20,5, 9,14,20,5, 9,14,20,
	4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
	6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21
};

static inline uint32_t nk_rol32(uint32_t x, uint8_t c) {
	return (x << c) | (x >> (32 - c));
}

static void nk_md5_transform(uint32_t state[4], const uint8_t block[64]) {
	uint32_t a = state[0], b = state[1], c = state[2], d = state[3], m[16];
	for (int i = 0; i < 16; i++) {
		m[i] = ((uint32_t)block[i*4]) | ((uint32_t)block[i*4+1] << 8) |
		       ((uint32_t)block[i*4+2] << 16) | ((uint32_t)block[i*4+3] << 24);
	}
	for (int i = 0; i < 64; i++) {
		uint32_t f, g;
		if (i < 16)      { f = (b & c) | ((~b) & d); g = (uint32_t)i; }
		else if (i < 32) { f = (d & b) | ((~d) & c); g = (uint32_t)(5*i + 1) & 15; }
		else if (i < 48) { f = b ^ c ^ d;            g = (uint32_t)(3*i + 5) & 15; }
		else             { f = c ^ (b | (~d));       g = (uint32_t)(7*i) & 15; }
		uint32_t tmp = d;
		d = c;
		c = b;
		b = b + nk_rol32(a + f + nk_md5_k[i] + m[g], nk_md5_s[i]);
		a = tmp;
	}
	state[0] += a; state[1] += b; state[2] += c; state[3] += d;
}

static void nk_md5_init(nk_md5_ctx *ctx) {
	ctx->count[0] = ctx->count[1] = 0;
	ctx->state[0] = 0x67452301; ctx->state[1] = 0xefcdab89;
	ctx->state[2] = 0x98badcfe; ctx->state[3] = 0x10325476;
}

static void nk_md5_update(nk_md5_ctx *ctx, const uint8_t *in, size_t len) {
	size_t idx = (ctx->count[0] >> 3) & 63;
	uint32_t bits = (uint32_t)(len << 3);
	ctx->count[0] += bits;
	if (ctx->count[0] < bits) ctx->count[1]++;
	ctx->count[1] += (uint32_t)(len >> 29);

	size_t part = 64 - idx, i = 0;
	if (len >= part) {
		memcpy(ctx->buffer + idx, in, part);
		nk_md5_transform(ctx->state, ctx->buffer);
		for (i = part; i + 63 < len; i += 64)
			nk_md5_transform(ctx->state, in + i);
		idx = 0;
	}
	memcpy(ctx->buffer + idx, in + i, len - i);
}

static void nk_md5_final(uint8_t digest[16], nk_md5_ctx *ctx) {
	uint8_t bits[8];
	for (int i = 0; i < 4; i++) {
		bits[i]     = (uint8_t)((ctx->count[0] >> (i*8)) & 0xff);
		bits[i + 4] = (uint8_t)((ctx->count[1] >> (i*8)) & 0xff);
	}
	size_t idx = (ctx->count[0] >> 3) & 63;
	size_t pad = (idx < 56) ? (56 - idx) : (120 - idx);
	uint8_t padding[64] = { 0x80 };
	nk_md5_update(ctx, padding, pad);
	nk_md5_update(ctx, bits, 8);
	for (int i = 0; i < 4; i++) {
		digest[i*4]     = (uint8_t)(ctx->state[i] & 0xff);
		digest[i*4 + 1] = (uint8_t)((ctx->state[i] >> 8) & 0xff);
		digest[i*4 + 2] = (uint8_t)((ctx->state[i] >> 16) & 0xff);
		digest[i*4 + 3] = (uint8_t)((ctx->state[i] >> 24) & 0xff);
	}
}

/* ---------------- Province Table ---------------- */
typedef struct {
	const char *name;
	const char *radius;
	char prefix1;
	int mode; /* 0 = standard sxplugin, 1 = nk4 (prefix '\r'+'1'), 2 = hainan (prefix '\r'+'\n' + hex) */
} nk_profile_t;

static const nk_profile_t nk_profiles[] = {
	{ "chongqing",         "cqxinliradius002",                  '\n', 0 },
	{ "chongqing0094",     "xianxinli1radius",                  '\n', 0 },
	{ "chongqing4",        "xianxinli1radiusGJxDpkZLtSEFarOM",  '1',  1 },
	{ "hubei",             "hubtxinli01",                       '\n', 0 },
	{ "zhejiang_xiaoyuan", "singlenet01",                       '\n', 0 },
	{ "zhejiang_qiye",     "zjxinlisx02",                       '\n', 0 },
	{ "shandong",          "shandongmobile13",                  '\n', 0 },
	{ "shandong49",        "",                                  '\n', 0 },
	{ "hebei",             "hebeicncxinli002",                  '\n', 0 },
	{ "shanxi",            "sh_xi@xiaoyuan01",                  '\n', 0 },
	{ "gansu",             "xiaoyuanyixun001",                  '\n', 0 },
	{ "ningxia",           "n_x@xiaoyuanwang",                  '\n', 0 },
	{ "xinjiang",          "xinjiang@0724",                     '\n', 0 },
	{ "qinghai",           "shd@xiaoyuan0002",                  '\n', 0 },
	{ "hainan",            "hainanxinli001",                    '\n', 2 },
	{ NULL, NULL, 0, 0 }
};

static const nk_profile_t *nk_find_profile(const char *name) {
	if (!name || !*name) return &nk_profiles[0];
	for (int i = 0; nk_profiles[i].name != NULL; i++) {
		if (strcmp(nk_profiles[i].name, name) == 0)
			return &nk_profiles[i];
	}
	return NULL;
}

static void nk_generate_pin(const char *raw_user, const char *radius, char prefix1,
                            int mode, time_t ts, char *out, size_t out_sz) {
	uint8_t temp[32] = {0};
	uint8_t time_byte[4];
	uint8_t before_md5[256] = {0};
	uint8_t after_md5[16];
	uint8_t time_hash[4];
	uint8_t pin27[6];
	char md501[3];
	nk_md5_ctx md5;

	uint32_t tdiv5 = (uint32_t)(ts / 5);
	for (int i = 0; i < 4; i++)
		time_byte[i] = (uint8_t)((tdiv5 >> (8 * (3 - i))) & 0xff);

	/* before_md5 = time_byte(4) + user_prefix_before_@ + radius */
	size_t ulen = strcspn(raw_user, "@");
	if (ulen > 128) ulen = 128;
	size_t rlen = strlen(radius);
	if (rlen > 100) rlen = 100;

	memcpy(before_md5, time_byte, 4);
	memcpy(before_md5 + 4, raw_user, ulen);
	memcpy(before_md5 + 4 + ulen, radius, rlen);

	nk_md5_init(&md5);
	nk_md5_update(&md5, before_md5, 4 + ulen + rlen);
	nk_md5_final(after_md5, &md5);

	snprintf(md501, sizeof(md501), "%x%x", (after_md5[0] >> 4) & 0xf, after_md5[0] & 0xf);

	uint8_t tb_copy[4];
	memcpy(tb_copy, time_byte, 4);
	for (int i = 0; i < 32; i++) {
		temp[i] = tb_copy[(31 - i) / 8] & 1;
		tb_copy[(31 - i) / 8] >>= 1;
	}
	for (int i = 0; i < 4; i++) {
		time_hash[i] = (uint8_t)(
			temp[i] * 128 + temp[4 + i] * 64 + temp[8 + i] * 32 +
			temp[12 + i] * 16 + temp[16 + i] * 8 + temp[20 + i] * 4 +
			temp[24 + i] * 2 + temp[28 + i]);
	}

	if (mode == 2) {
		/* Hainan sxplugin hex PIN format: \r\n + 8-hex(time_hash) + 4-hex(md5[0..1]) + raw_user */
		if (out_sz < 16 + strlen(raw_user)) {
			memset(out, 0, out_sz);
			return;
		}
		snprintf(out, out_sz, "\r%c%02x%02x%02x%02x%02x%02x%s",
			prefix1,
			time_hash[0], time_hash[1], time_hash[2], time_hash[3],
			after_md5[0], after_md5[1],
			raw_user);
		return;
	}

	temp[1] = (uint8_t)((time_hash[0] & 3) << 4);
	temp[0] = (uint8_t)((time_hash[0] >> 2) & 0x3f);
	temp[2] = (uint8_t)((time_hash[1] & 0x0f) << 2);
	temp[1] = (uint8_t)(((time_hash[1] >> 4) & 0x0f) + temp[1]);
	temp[3] = (uint8_t)(time_hash[2] & 0x3f);
	temp[2] = (uint8_t)(((time_hash[2] >> 6) & 3) + temp[2]);
	temp[5] = (uint8_t)((time_hash[3] & 3) << 4);
	temp[4] = (uint8_t)((time_hash[3] >> 2) & 0x3f);

	for (int i = 0; i < 6; i++) {
		pin27[i] = (uint8_t)(temp[i] + 0x20);
		if (pin27[i] >= 0x40) pin27[i]++;
	}

	if (out_sz < 12 + strlen(raw_user)) {
		memset(out, 0, out_sz);
		return;
	}
	out[0] = '\r';
	out[1] = prefix1;
	memcpy(out + 2, pin27, 6);
	out[8] = md501[0];
	out[9] = md501[1];
	strncpy(out + 10, raw_user, out_sz - 11);
	out[out_sz - 1] = '\0';
}

#ifdef STANDALONE_CLI
int main(int argc, char **argv) {
	if (argc == 2 && strcmp(argv[1], "--list") == 0) {
		for (int i = 0; nk_profiles[i].name != NULL; i++)
			printf("%s\t%s\n", nk_profiles[i].name, nk_profiles[i].radius);
		return 0;
	}
	if (argc < 3) {
		fprintf(stderr, "Usage: %s <province|custom:RADIUS> <username> [timestamp]\n", argv[0]);
		fprintf(stderr, "       %s --list\n", argv[0]);
		return 1;
	}
	const char *prov = argv[1];
	const char *uname = argv[2];
	time_t ts = (argc >= 4) ? (time_t)strtoll(argv[3], NULL, 10) : time(NULL);

	const char *radius = NULL;
	char prefix1 = '\n';
	int mode = 0;
	if (strncmp(prov, "custom:", 7) == 0) {
		radius = prov + 7;
	} else {
		const nk_profile_t *p = nk_find_profile(prov);
		if (!p) {
			fprintf(stderr, "Unknown province: %s\n", prov);
			return 2;
		}
		radius = p->radius;
		prefix1 = p->prefix1;
		mode = p->mode;
	}

	char pin[256] = {0};
	nk_generate_pin(uname, radius, prefix1, mode, ts, pin, sizeof(pin));
	/* Print both escaped representation and raw length for clean verification */
	for (size_t i = 0; pin[i] != '\0'; i++) {
		unsigned char c = (unsigned char)pin[i];
		if (c == '\r') fputs("\\r", stdout);
		else if (c == '\n') fputs("\\n", stdout);
		else if (c < 0x20 || c >= 0x7f) printf("\\x%02x", c);
		else putchar(c);
	}
	putchar('\n');
	return 0;
}
#else
/* ---------------- pppd 2.5+ Plugin Entry ---------------- */
#include <pppd/pppd.h>
#include <pppd/options.h>
#include <pppd/upap.h>
#include <pppd/chap.h>

extern char user[MAXNAMELEN];
extern char passwd[MAXSECRETLEN];
extern char our_name[MAXNAMELEN];

char pppd_version[] = PPPD_VERSION;

static char opt_province[64] = "chongqing";
static char opt_radius[128] = "";
static char opt_prefix[8] = "";
static char opt_rawuser[MAXNAMELEN] = "";
static char opt_passfile[256] = "";

static struct option nk_options[] = {
	{ "nk_province", o_string, opt_province, "NetKeeper province preset",
	  OPT_STATIC, NULL, sizeof(opt_province) - 1, 0, NULL, 0, 0 },
	{ "nk_radius", o_string, opt_radius, "Custom NetKeeper RADIUS secret",
	  OPT_STATIC, NULL, sizeof(opt_radius) - 1, 0, NULL, 0, 0 },
	{ "nk_prefix", o_string, opt_prefix, "Custom NetKeeper 2nd prefix byte",
	  OPT_STATIC, NULL, sizeof(opt_prefix) - 1, 0, NULL, 0, 0 },
	{ "nk_rawuser", o_string, opt_rawuser, "Original unencrypted NetKeeper username",
	  OPT_STATIC, NULL, sizeof(opt_rawuser) - 1, 0, NULL, 0, 0 },
	{ "nk_passfile", o_string, opt_passfile, "Path to 0600 NetKeeper password file",
	  OPT_STATIC, NULL, sizeof(opt_passfile) - 1, 0, NULL, 0, 0 },
	{ NULL, 0, NULL, NULL, 0, NULL, 0, 0, NULL, 0, 0 }
};

static int nk_check(void) {
	return 1;
}

static int nk_read_passfile(char *out, size_t out_sz) {
	if (opt_passfile[0] == '\0' || !out || out_sz == 0) return 0;
	FILE *fp = fopen(opt_passfile, "r");
	if (!fp) return 0;
	int ok = 0;
	if (fgets(out, (int)out_sz, fp)) {
		size_t n = strcspn(out, "\r\n");
		out[n] = '\0';
		ok = (out[0] != '\0');
	}
	fclose(fp);
	return ok;
}

static void nk_fill_credentials(char *u, char *p, const char *proto_tag) {
	const char *base_user = (opt_rawuser[0] != '\0') ? opt_rawuser : (u && u[0] ? u : user);
	const char *radius = opt_radius;
	char prefix1 = '\n';
	int mode = 0;

	if (!radius[0]) {
		const nk_profile_t *prof = nk_find_profile(opt_province);
		if (prof) {
			radius = prof->radius;
			prefix1 = prof->prefix1;
			mode = prof->mode;
		} else {
			radius = "cqxinliradius002";
		}
	}
	if (opt_prefix[0] != '\0')
		prefix1 = opt_prefix[0];

	char pin[MAXNAMELEN] = {0};
	nk_generate_pin(base_user, radius, prefix1, mode, time(NULL), pin, sizeof(pin));
	if (pin[0] == '\0') {
		error("campus_netkeeper: raw username too long for PIN buffer");
		return;
	}

	if (u) {
		strncpy(u, pin, MAXNAMELEN - 1);
		u[MAXNAMELEN - 1] = '\0';
	}
	strncpy(user, pin, MAXNAMELEN - 1);
	user[MAXNAMELEN - 1] = '\0';
	/* pppd 2.5+ CHAP caches cs->name = our_name in chap_auth_with_peer() before
	 * chap_passwd_hook() runs; update our_name in-place so CHAP_RESPONSE sends the dynamic PIN. */
	strncpy(our_name, pin, MAXNAMELEN - 1);
	our_name[MAXNAMELEN - 1] = '\0';

	/* Write passfile password ONLY into callback buffer `p` (never global `passwd`),
	 * because pppd 2.5+ auth.c skips chap_passwd_hook on re-challenges if global passwd[0] != 0. */
	if (p) {
		char passbuf[MAXSECRETLEN] = {0};
		if (nk_read_passfile(passbuf, sizeof(passbuf))) {
			strncpy(p, passbuf, MAXSECRETLEN - 1);
			p[MAXSECRETLEN - 1] = '\0';
		} else if (passwd[0] != '\0') {
			strncpy(p, passwd, MAXSECRETLEN - 1);
			p[MAXSECRETLEN - 1] = '\0';
		}
		memset(passbuf, 0, sizeof(passbuf));
	}

	info("campus_netkeeper: generated %s PIN for province=%s (len=%zu)", proto_tag, opt_province, strlen(pin));
}

/* pppd PAP hook contract: return 1 on success */
static int nk_pap_passwd_cb(char *u, char *p) {
	nk_fill_credentials(u, p, "PAP");
	return 1;
}

/* pppd CHAP hook contract (pppd 2.5+ chap.h): return 0 on success */
static int nk_chap_passwd_cb(char *u, char *p) {
	nk_fill_credentials(u, p, "CHAP");
	return 0;
}

void plugin_init(void) {
	info("campus_netkeeper: initializing pppd %s multi-province NetKeeper plugin (PAP+CHAP)", pppd_version);
	ppp_add_options(nk_options);
	pap_check_hook = nk_check;
	chap_check_hook = nk_check;
	pap_passwd_hook = nk_pap_passwd_cb;
	chap_passwd_hook = nk_chap_passwd_cb;
}
#endif
