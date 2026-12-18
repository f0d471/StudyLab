#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../../src/utils/elf_sym.h"

int main(int argc, char **argv) {
  assert(argc >= 3);
  const char *good_elf = argv[1];
  const char *stripped_elf = argv[2];
  char err[256] = {0};

  /* 1. Good ELF must load functions and resolve known symbol */
  ElfSymTable t = {0};
  int rc = elf_sym_load(&t, good_elf, err, sizeof(err));
  assert(rc == 0);
  assert(t.stripped == 0);
  assert(t.count > 0);
  elf_sym_free(&t);

  /* 2. Stripped ELF must succeed gracefully with stripped=1, count=0 */
  rc = elf_sym_load(&t, stripped_elf, err, sizeof(err));
  assert(rc == 0);
  assert(t.stripped == 1);
  assert(t.count == 0);
  assert(elf_sym_find(&t, 0x80000000u) == NULL);
  elf_sym_free(&t);

  /* 3. Truncated ELF (first 32 bytes, first 64 bytes) must return error without crash */
  FILE *fp = fopen(good_elf, "rb");
  assert(fp != NULL);
  uint8_t buf[128];
  size_t n = fread(buf, 1, sizeof(buf), fp);
  fclose(fp);
  assert(n == sizeof(buf));

  const char *tmp = "/tmp/elf-sym-fuzz.bin";
  size_t cuts[] = { 0, 4, 16, 32, 52, 64, 128 };
  for (size_t i = 0; i < sizeof(cuts) / sizeof(cuts[0]); i++) {
    FILE *out = fopen(tmp, "wb");
    assert(out != NULL);
    if (cuts[i] > 0) fwrite(buf, 1, cuts[i], out);
    fclose(out);
    rc = elf_sym_load(&t, tmp, err, sizeof(err));
    assert(rc < 0);
    elf_sym_free(&t);
  }

  /* 4. Bogus e_shoff overflow must be rejected cleanly */
  uint8_t bad[64];
  memcpy(bad, buf, 64);
  bad[32] = 0xff; bad[33] = 0xff; bad[34] = 0xff; bad[35] = 0xff; /* e_shoff = 0xffffffff */
  FILE *out = fopen(tmp, "wb");
  assert(out != NULL);
  fwrite(bad, 1, 64, out);
  fclose(out);
  rc = elf_sym_load(&t, tmp, err, sizeof(err));
  assert(rc < 0);
  elf_sym_free(&t);

  /* 5. Wrong ELF class (64-bit) rejected */
  memcpy(bad, buf, 64);
  bad[4] = 2; /* ELFCLASS64 */
  out = fopen(tmp, "wb");
  assert(out != NULL);
  fwrite(bad, 1, 64, out);
  fclose(out);
  rc = elf_sym_load(&t, tmp, err, sizeof(err));
  assert(rc < 0);
  elf_sym_free(&t);

  /* 6. Nonexistent file rejected */
  rc = elf_sym_load(&t, "/tmp/definitely-does-not-exist-12345.elf", err, sizeof(err));
  assert(rc < 0);
  elf_sym_free(&t);

  remove(tmp);
  printf("ELF_SYM_ASAN_OK\n");
  return 0;
}
