#include <am.h>
#include <klib.h>
#include <limits.h>
#include <stdint.h>

/* Independent byte helpers: do NOT rely on klib functions under test. */
static void fail_code(int code) {
  halt(code);
  while (1) {
  }
}

static size_t raw_strlen(const char *s) {
  size_t n = 0;
  while (s[n] != '\0') n++;
  return n;
}

static int raw_mem_eq(const uint8_t *a, const uint8_t *b, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (a[i] != b[i]) return 0;
  }
  return 1;
}

static int raw_str_eq(const char *a, const char *b) {
  size_t i = 0;
  while (a[i] != '\0' && b[i] != '\0') {
    if (a[i] != b[i]) return 0;
    i++;
  }
  return a[i] == b[i];
}

static int sign_of(int x) {
  if (x < 0) return -1;
  if (x > 0) return 1;
  return 0;
}

#define N 24
static uint8_t data[N];
static uint8_t src_buf[N];

static void reset_data(void) {
  for (int i = 0; i < N; i++) {
    data[i] = (uint8_t)(i + 1);
    src_buf[i] = (uint8_t)(0x40 + i);
  }
}

static void check_seq(int l, int r, uint8_t val, int code) {
  for (int i = l; i < r; i++) {
    if (data[i] != (uint8_t)(val + (i - l))) {
      fail_code(code);
    }
  }
}

static void check_eq(int l, int r, uint8_t val, int code) {
  for (int i = l; i < r; i++) {
    if (data[i] != val) {
      fail_code(code);
    }
  }
}

static void test_memset(void) {
  /* n = 0 boundary */
  reset_data();
  void *ret0 = memset(data + 5, 0xaa, 0);
  if (ret0 != data + 5) fail_code(10);
  check_seq(0, N, 1, 11);

  for (int l = 0; l < N; l++) {
    for (int r = l + 1; r <= N; r++) {
      reset_data();
      uint8_t val = (uint8_t)((l * 7 + r * 3 + 0x80) & 0xff);
      void *ret = memset(data + l, (int)val | 0x300, (size_t)(r - l));
      if (ret != data + l) fail_code(12);
      check_seq(0, l, 1, 13);
      check_eq(l, r, val, 14);
      check_seq(r, N, (uint8_t)(r + 1), 15);
    }
  }
}

static void test_memcpy(void) {
  /* n = 0 */
  reset_data();
  if (memcpy(data + 3, src_buf + 1, 0) != data + 3) fail_code(20);
  check_seq(0, N, 1, 21);

  for (int len = 1; len <= 12; len++) {
    for (int off = 0; off + len <= N; off++) {
      reset_data();
      void *ret = memcpy(data + off, src_buf + 2, (size_t)len);
      if (ret != data + off) fail_code(22);
      check_seq(0, off, 1, 23);
      if (!raw_mem_eq(data + off, src_buf + 2, (size_t)len)) fail_code(24);
      check_seq(off + len, N, (uint8_t)(off + len + 1), 25);
    }
  }
}

static void test_memmove(void) {
  /* same address & n = 0 */
  reset_data();
  if (memmove(data + 4, data + 4, 8) != data + 4) fail_code(30);
  check_seq(0, N, 1, 31);
  if (memmove(data + 4, data + 1, 0) != data + 4) fail_code(32);
  check_seq(0, N, 1, 33);

  /* forward (dst < src), backward (dst > src), and disjoint overlaps */
  for (int s = 0; s <= 12; s++) {
    for (int d = 0; d <= 12; d++) {
      for (int len = 0; len <= 10; len++) {
        if (s + len > N || d + len > N) continue;
        reset_data();
        uint8_t expected[N];
        for (int i = 0; i < N; i++) expected[i] = data[i];
        for (int i = 0; i < len; i++) expected[d + i] = (uint8_t)(s + i + 1);
        void *ret = memmove(data + d, data + s, (size_t)len);
        if (ret != data + d) fail_code(34);
        if (!raw_mem_eq(data, expected, N)) fail_code(35);
      }
    }
  }
}

static void test_memcmp(void) {
  uint8_t a[8] = { 0x00, 0x10, 0x7f, 0x80, 0xfe, 0xff, 0x01, 0x02 };
  uint8_t b[8] = { 0x00, 0x10, 0x7f, 0x80, 0xfe, 0xff, 0x01, 0x02 };
  if (memcmp(a, b, 0) != 0) fail_code(40);
  if (memcmp(a, b, 8) != 0) fail_code(41);

  /* Unsigned byte order: 0x7f < 0x80 < 0xff */
  b[3] = 0x7f;
  if (sign_of(memcmp(a, b, 8)) <= 0) fail_code(42);
  if (sign_of(memcmp(b, a, 8)) >= 0) fail_code(43);
  if (memcmp(a, b, 3) != 0) fail_code(44);

  b[3] = 0x80;
  b[5] = 0x01;
  if (sign_of(memcmp(a, b, 8)) <= 0) fail_code(45);
  if (sign_of(memcmp(b, a, 8)) >= 0) fail_code(46);

  /* Last-byte diff */
  b[5] = 0xff;
  b[7] = 0x05;
  if (sign_of(memcmp(a, b, 8)) >= 0) fail_code(47);
  if (memcmp(a, b, 7) != 0) fail_code(48);
}

static void test_strings(void) {
  char buf[32];

  /* strlen */
  if (strlen("") != 0) fail_code(50);
  if (strlen("a") != 1) fail_code(51);
  if (strlen("hello, world") != 12) fail_code(52);

  /* strcpy with sentinel check */
  for (int i = 0; i < 32; i++) buf[i] = (char)0x5a;
  if (strcpy(buf + 2, "") != buf + 2) fail_code(53);
  if (buf[1] != 0x5a || buf[2] != '\0' || buf[3] != 0x5a) fail_code(54);
  if (strcpy(buf + 2, "abc") != buf + 2) fail_code(55);
  if (!raw_str_eq(buf + 2, "abc") || buf[1] != 0x5a || buf[6] != 0x5a) fail_code(56);

  /* strncpy: n=0, shorter than src (NO NUL!), exact, longer than src (NUL padded) */
  for (int i = 0; i < 32; i++) buf[i] = (char)0x77;
  if (strncpy(buf + 2, "hello", 0) != buf + 2) fail_code(57);
  if (buf[2] != 0x77) fail_code(58);
  strncpy(buf + 2, "hello", 3);
  if (buf[2] != 'h' || buf[3] != 'e' || buf[4] != 'l' || buf[5] != 0x77) fail_code(59);
  strncpy(buf + 2, "hi", 5);
  if (buf[2] != 'h' || buf[3] != 'i' || buf[4] != '\0' || buf[5] != '\0' || buf[6] != '\0' || buf[7] != 0x77) {
    fail_code(60);
  }
  strncpy(buf + 2, "xy", 2);
  if (buf[2] != 'x' || buf[3] != 'y' || buf[4] != '\0') fail_code(61);

  /* strcat */
  for (int i = 0; i < 32; i++) buf[i] = (char)0x66;
  buf[1] = '\0';
  if (strcat(buf + 1, "foo") != buf + 1) fail_code(62);
  if (strcat(buf + 1, "") != buf + 1) fail_code(63);
  if (strcat(buf + 1, "bar") != buf + 1) fail_code(64);
  if (!raw_str_eq(buf + 1, "foobar") || buf[0] != 0x66 || buf[8] != 0x66) fail_code(65);

  /* strcmp & strncmp including unsigned 0x80/0xff */
  const char hi1[] = { (char)0x80, '\0' };
  const char hi2[] = { (char)0x7f, '\0' };
  const char hi3[] = { (char)0xff, '\0' };
  if (strcmp("", "") != 0) fail_code(66);
  if (sign_of(strcmp("abc", "abcd")) >= 0) fail_code(67);
  if (sign_of(strcmp("abcd", "abc")) <= 0) fail_code(68);
  if (sign_of(strcmp(hi1, hi2)) <= 0) fail_code(69);
  if (sign_of(strcmp(hi3, hi1)) <= 0) fail_code(70);
  if (strncmp("abc", "xyz", 0) != 0) fail_code(71);
  if (strncmp("abc", "abd", 2) != 0) fail_code(72);
  if (sign_of(strncmp("abc", "abd", 3)) >= 0) fail_code(73);
  if (strncmp("ab", "ab", 10) != 0) fail_code(74);
  if (sign_of(strncmp(hi1, hi2, 1)) <= 0) fail_code(75);
}

static void check_fmt(int code, const char *expected, const char *actual, int ret) {
  size_t elen = raw_strlen(expected);
  if (ret != (int)elen) fail_code(code);
  if (!raw_str_eq(expected, actual)) fail_code(code + 100);
}

static void test_stdio(void) {
  char out[128];

  /* Empty format */
  for (int i = 0; i < 128; i++) out[i] = (char)0x55;
  int r = sprintf(out, "");
  check_fmt(80, "", out, r);
  if (out[1] != 0x55) fail_code(81);

  /* Mixed multi-arg, %%, 0, negative, INT_MIN, INT_MAX */
  r = sprintf(out, "%s:%d:%d:%d:%d:%%:%s", "k", 0, -42, INT_MIN, INT_MAX, "");
  check_fmt(82, "k:0:-42:-2147483648:2147483647:%:", out, r);

  /* Tail sentinel intact */
  for (int i = 0; i < 128; i++) out[i] = (char)0x33;
  r = sprintf(out, "x=%x,X=%X,u=%u,c=%c", 0x1a2b, 0x1a2b, 42u, 'Z');
  check_fmt(83, "x=1a2b,X=1A2B,u=42,c=Z", out, r);
  if (out[raw_strlen("x=1a2b,X=1A2B,u=42,c=Z") + 1] != 0x33) fail_code(84);

  /* Width / zero-pad / left-align */
  r = sprintf(out, "%05d|%-4s|%4x", 7, "ab", 0x1f);
  check_fmt(85, "00007|ab  |  1f", out, r);

  /* snprintf: capacity 0, 1, exact, truncated */
  for (int i = 0; i < 16; i++) out[i] = (char)0x6a;
  r = snprintf(out, 0, "abcdef");
  if (r != 6 || out[0] != 0x6a) fail_code(86);

  r = snprintf(out, 1, "abcdef");
  if (r != 6 || out[0] != '\0' || out[1] != 0x6a) fail_code(87);

  for (int i = 0; i < 16; i++) out[i] = (char)0x6a;
  r = snprintf(out, 4, "abcdef");
  if (r != 6 || !raw_str_eq(out, "abc") || out[4] != 0x6a) fail_code(88);

  for (int i = 0; i < 16; i++) out[i] = (char)0x6a;
  r = snprintf(out, 7, "abcdef");
  if (r != 6 || !raw_str_eq(out, "abcdef") || out[7] != 0x6a) fail_code(89);

  /* Keep one volatile call to silence unused warnings if any */
  volatile size_t sink = raw_strlen(out);
  (void)sink;
}

int main(const char *args) {
  (void)args;
  test_memset();
  test_memcpy();
  test_memmove();
  test_memcmp();
  test_strings();
  test_stdio();
  return 0;
}
