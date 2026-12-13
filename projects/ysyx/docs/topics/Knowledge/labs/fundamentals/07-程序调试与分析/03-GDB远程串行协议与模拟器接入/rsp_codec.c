#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint8_t rsp_checksum(const char *payload) {
  unsigned int sum = 0;
  for (const unsigned char *p = (const unsigned char *)payload; *p; p++) {
    sum = (sum + *p) & 0xffU;
  }
  return (uint8_t)sum;
}

static void rsp_frame(const char *payload, char *out, size_t out_sz) {
  uint8_t csum = rsp_checksum(payload);
  snprintf(out, out_sz, "$%s#%02x", payload, csum);
}

static int rsp_verify(const char *frame) {
  if (frame[0] != '$') return 0;
  const char *hash = strchr(frame + 1, '#');
  if (!hash || strlen(hash) < 3) return 0;
  unsigned int sum = 0;
  for (const char *p = frame + 1; p < hash; p++) {
    sum = (sum + (unsigned char)*p) & 0xffU;
  }
  char hex[3] = {hash[1], hash[2], '\0'};
  unsigned int expected = (unsigned int)strtoul(hex, NULL, 16);
  return sum == expected;
}

static void encode_u32_le_hex(uint32_t v, char out[9]) {
  snprintf(out, 9, "%02x%02x%02x%02x",
           v & 0xffU, (v >> 8) & 0xffU, (v >> 16) & 0xffU, (v >> 24) & 0xffU);
}

static uint32_t decode_u32_le_hex(const char *hex) {
  unsigned int b0 = 0, b1 = 0, b2 = 0, b3 = 0;
  sscanf(hex, "%2x%2x%2x%2x", &b0, &b1, &b2, &b3);
  return (uint32_t)(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24));
}

int main(void) {
  const char *samples[] = {"?", "g", "vCont?", "qTStatus", "D"};
  char buf[128];
  for (size_t i = 0; i < sizeof(samples) / sizeof(samples[0]); i++) {
    rsp_frame(samples[i], buf, sizeof(buf));
    printf("frame=%s valid=%d\n", buf, rsp_verify(buf));
  }
  printf("bad_csum_valid=%d\n", rsp_verify("$g#68"));

  char hex[9];
  encode_u32_le_hex(0x00010074U, hex);
  printf("rv32_pc_le_hex=%s decoded=0x%08x\n", hex, decode_u32_le_hex(hex));

  /* RSP binary escape rule: '$', '#', '*', '}' -> '}' followed by (byte ^ 0x20) */
  unsigned char raw = '#';
  unsigned char esc = raw ^ 0x20U;
  printf("escape_hash=0x%02x->0x7d,0x%02x unescaped=0x%02x\n", raw, esc, esc ^ 0x20U);
  return 0;
}
