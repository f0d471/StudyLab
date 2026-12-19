#include "minirv_emu.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint32_t parse_u32(const char *s) {
  errno = 0;
  char *end = NULL;
  unsigned long v = strtoul(s, &end, 0);
  if (errno != 0 || end == s || *end != '\0' || v > 0xfffffffful) {
    fprintf(stderr, "invalid u32 argument: %s\n", s);
    exit(2);
  }
  return (uint32_t)v;
}

static uint64_t parse_u64(const char *s) {
  errno = 0;
  char *end = NULL;
  unsigned long long v = strtoull(s, &end, 0);
  if (errno != 0 || end == s || *end != '\0') {
    fprintf(stderr, "invalid u64 argument: %s\n", s);
    exit(2);
  }
  return (uint64_t)v;
}

int main(int argc, char **argv) {
  const char *img = NULL;
  uint32_t base = 0;
  uint32_t mem_size = 1024u * 1024u;
  uint64_t max_steps = 10000000ULL;
  int trace = 0;

  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--base") == 0 && i + 1 < argc) {
      base = parse_u32(argv[++i]);
    } else if (strcmp(argv[i], "--size") == 0 && i + 1 < argc) {
      mem_size = parse_u32(argv[++i]);
    } else if (strcmp(argv[i], "--steps") == 0 && i + 1 < argc) {
      max_steps = parse_u64(argv[++i]);
    } else if (strcmp(argv[i], "--trace") == 0) {
      trace = 1;
    } else if (argv[i][0] != '-') {
      img = argv[i];
    } else {
      fprintf(stderr, "usage: %s [--base ADDR] [--size BYTES] [--steps N] [--trace] IMAGE\n", argv[0]);
      return 2;
    }
  }

  if (img == NULL) {
    fprintf(stderr, "error: missing IMAGE path\n");
    return 2;
  }

  MinirvEmu emu;
  if (minirv_init(&emu, base, mem_size, base) != 0) {
    fprintf(stderr, "error: failed to allocate memory (%u bytes)\n", mem_size);
    return 2;
  }

  size_t len = 0;
  if (minirv_load_file(&emu, img, base, &len) != 0) {
    fprintf(stderr, "error: failed to load '%s' at 0x%08x\n", img, base);
    minirv_free(&emu);
    return 2;
  }

  MinirvCommit c;
  uint64_t steps = 0;
  while (steps < max_steps) {
    int st = minirv_step(&emu, &c);
    if (trace) {
      printf("step=%llu pc=0x%08x inst=0x%08x next=0x%08x v=%d t=%d f=%d rd=%u:%08x\n",
             (unsigned long long)steps, c.pc, c.inst, c.next_pc,
             c.valid, c.trap, c.fault, c.rd_addr, c.rd_data);
    }
    if (st != MINIRV_RUNNING) break;
    steps++;
  }

  if (emu.stop == MINIRV_RUNNING) {
    emu.stop = MINIRV_STEP_LIMIT;
  }

  int rc = 0;
  if (emu.stop == MINIRV_GOOD_TRAP) {
    printf("minirvEMU: HIT GOOD TRAP at pc=0x%08x (retired=%llu, code=%u)\n",
           emu.pc, (unsigned long long)emu.retired, emu.trap_code);
    rc = 0;
  } else if (emu.stop == MINIRV_BAD_TRAP) {
    printf("minirvEMU: HIT BAD TRAP at pc=0x%08x (retired=%llu, code=%u)\n",
           emu.pc, (unsigned long long)emu.retired, emu.trap_code);
    rc = (int)(emu.trap_code & 0xffu);
    if (rc == 0) rc = 1;
  } else if (emu.stop == MINIRV_FAULT) {
    printf("minirvEMU: FAULT cause=%d addr=0x%08x at pc=0x%08x (retired=%llu)\n",
           (int)emu.fault_cause, emu.fault_addr, emu.pc, (unsigned long long)emu.retired);
    rc = 3;
  } else {
    printf("minirvEMU: STEP_LIMIT at pc=0x%08x (retired=%llu, a0=%u)\n",
           emu.pc, (unsigned long long)emu.retired, emu.gpr[10]);
    rc = 4;
  }

  minirv_dump_regs(&emu);
  minirv_free(&emu);
  return rc;
}
