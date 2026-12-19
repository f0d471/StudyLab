#include "minirv_emu.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int mem_range_ok(const MinirvEmu *e, uint32_t addr, uint32_t len) {
  if (addr < e->base_addr) return 0;
  uint32_t off = addr - e->base_addr;
  if ((uint64_t)off > (uint64_t)e->mem_size) return 0;
  if ((uint64_t)len > (uint64_t)e->mem_size - (uint64_t)off) return 0;
  return 1;
}

static uint32_t read_le32_raw(const uint8_t *p) {
  return (uint32_t)p[0] |
         ((uint32_t)p[1] << 8) |
         ((uint32_t)p[2] << 16) |
         ((uint32_t)p[3] << 24);
}

static int32_t sext12(uint32_t x) {
  return (int32_t)(x << 20) >> 20;
}

static int32_t sext8(uint32_t x) {
  return (int32_t)(x << 24) >> 24;
}

int minirv_init(MinirvEmu *e, uint32_t base_addr, size_t mem_size, uint32_t reset_pc) {
  memset(e, 0, sizeof(*e));
  e->mem = (uint8_t *)calloc(1, mem_size);
  if (e->mem == NULL) return -1;
  e->base_addr = base_addr;
  e->mem_size = mem_size;
  e->reset_pc = reset_pc;
  e->owns_mem = 1;
  minirv_reset(e);
  return 0;
}

void minirv_free(MinirvEmu *e) {
  if (e == NULL) return;
  if (e->owns_mem) free(e->mem);
  memset(e, 0, sizeof(*e));
}

void minirv_reset(MinirvEmu *e) {
  e->pc = e->reset_pc;
  memset(e->gpr, 0, sizeof(e->gpr));
  e->stop = MINIRV_RUNNING;
  e->fault_cause = MINIRV_FAULT_NONE;
  e->fault_addr = 0;
  e->trap_code = 0;
  e->retired = 0;
}

int minirv_load_image(MinirvEmu *e, const uint8_t *data, size_t len, uint32_t addr) {
  if (len == 0 || !mem_range_ok(e, addr, (uint32_t)len)) return -1;
  memcpy(e->mem + (addr - e->base_addr), data, len);
  return 0;
}

int minirv_load_file(MinirvEmu *e, const char *path, uint32_t addr, size_t *out_len) {
  FILE *fp = fopen(path, "rb");
  if (fp == NULL) return -1;
  if (fseek(fp, 0, SEEK_END) != 0) {
    fclose(fp);
    return -1;
  }
  long sz = ftell(fp);
  if (sz <= 0 || fseek(fp, 0, SEEK_SET) != 0) {
    fclose(fp);
    return -1;
  }
  if (!mem_range_ok(e, addr, (uint32_t)sz)) {
    fclose(fp);
    return -1;
  }
  size_t n = fread(e->mem + (addr - e->base_addr), 1, (size_t)sz, fp);
  fclose(fp);
  if (n != (size_t)sz) return -1;
  if (out_len != NULL) *out_len = n;
  return 0;
}

int minirv_peek_word(const MinirvEmu *e, uint32_t word_addr, uint32_t *out_word) {
  uint32_t aligned = word_addr & ~3u;
  if (!mem_range_ok(e, aligned, 4)) return -1;
  *out_word = read_le32_raw(e->mem + (aligned - e->base_addr));
  return 0;
}

static int bus_read_word(MinirvEmu *e, uint32_t word_addr, uint8_t mask, uint32_t *out_word) {
  if (mem_range_ok(e, word_addr, 4)) {
    *out_word = read_le32_raw(e->mem + (word_addr - e->base_addr));
    return 0;
  }
  if (e->mmio_read != NULL) {
    return e->mmio_read(e->mmio_ctx, word_addr, mask, out_word);
  }
  return -1;
}

static int bus_write_word(MinirvEmu *e, uint32_t word_addr, uint32_t wdata, uint8_t mask) {
  if (mem_range_ok(e, word_addr, 4)) {
    uint8_t *dst = e->mem + (word_addr - e->base_addr);
    for (int lane = 0; lane < 4; lane++) {
      if ((mask >> lane) & 1u) {
        dst[lane] = (uint8_t)((wdata >> (lane * 8)) & 0xffu);
      }
    }
    return 0;
  }
  if (e->mmio_write != NULL) {
    return e->mmio_write(e->mmio_ctx, word_addr, wdata, mask);
  }
  return -1;
}

static void record_fault(MinirvEmu *e, MinirvCommit *c, MinirvFaultCause cause, uint32_t addr, uint32_t inst) {
  c->valid = 0;
  c->trap = 0;
  c->fault = 1;
  c->pc = e->pc;
  c->inst = inst;
  c->next_pc = e->pc;
  c->fault_cause = (uint8_t)cause;
  c->fault_addr = addr;
  e->stop = MINIRV_FAULT;
  e->fault_cause = cause;
  e->fault_addr = addr;
}

int minirv_step(MinirvEmu *e, MinirvCommit *out_commit) {
  MinirvCommit c;
  memset(&c, 0, sizeof(c));
  if (e->stop != MINIRV_RUNNING) {
    if (out_commit) *out_commit = c;
    return (int)e->stop;
  }

  uint32_t pc = e->pc;
  c.pc = pc;
  if ((pc & 3u) != 0 || !mem_range_ok(e, pc, 4)) {
    record_fault(e, &c, MINIRV_FAULT_IFETCH, pc, 0);
    if (out_commit) *out_commit = c;
    return (int)e->stop;
  }

  uint32_t inst = read_le32_raw(e->mem + (pc - e->base_addr));
  c.inst = inst;

  uint32_t opcode = inst & 0x7fu;
  uint32_t rd     = (inst >> 7) & 0x1fu;
  uint32_t funct3 = (inst >> 12) & 0x7u;
  uint32_t rs1    = (inst >> 15) & 0x1fu;
  uint32_t rs2    = (inst >> 20) & 0x1fu;
  uint32_t funct7 = (inst >> 25) & 0x7fu;

  /* Platform ebreak */
  if (inst == 0x00100073u) {
    uint32_t code = e->gpr[10];
    c.valid = 0;
    c.trap = 1;
    c.fault = 0;
    c.next_pc = pc;
    c.trap_code = code;
    e->trap_code = code;
    e->stop = (code == 0) ? MINIRV_GOOD_TRAP : MINIRV_BAD_TRAP;
    if (out_commit) *out_commit = c;
    return (int)e->stop;
  }

  uint32_t next_pc = pc + 4u;
  int writes_rd = 0;
  uint32_t rd_data = 0;

  /* Check opcode + funct3/funct7 + RV32E bit4 ONLY on used register fields. */
  if (opcode == 0x33u && funct3 == 0x0u && funct7 == 0x00u) {
    /* ADD (R-type) */
    if (rs1 >= 16 || rs2 >= 16 || rd >= 16) {
      record_fault(e, &c, MINIRV_FAULT_ILLEGAL, pc, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    writes_rd = 1;
    rd_data = e->gpr[rs1] + e->gpr[rs2];
  } else if (opcode == 0x13u && funct3 == 0x0u) {
    /* ADDI (I-type) */
    if (rs1 >= 16 || rd >= 16) {
      record_fault(e, &c, MINIRV_FAULT_ILLEGAL, pc, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    int32_t imm = sext12((inst >> 20) & 0xfffu);
    writes_rd = 1;
    rd_data = e->gpr[rs1] + (uint32_t)imm;
  } else if (opcode == 0x37u) {
    /* LUI (U-type) */
    if (rd >= 16) {
      record_fault(e, &c, MINIRV_FAULT_ILLEGAL, pc, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    writes_rd = 1;
    rd_data = inst & 0xfffff000u;
  } else if (opcode == 0x67u && funct3 == 0x0u) {
    /* JALR (I-type) */
    if (rs1 >= 16 || rd >= 16) {
      record_fault(e, &c, MINIRV_FAULT_ILLEGAL, pc, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    int32_t imm = sext12((inst >> 20) & 0xfffu);
    uint32_t target = (e->gpr[rs1] + (uint32_t)imm) & ~1u;
    if ((target & 3u) != 0) {
      record_fault(e, &c, MINIRV_FAULT_TARGET_MISALIGN, target, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    next_pc = target;
    writes_rd = 1;
    rd_data = pc + 4u;
  } else if (opcode == 0x03u && (funct3 == 0x2u || funct3 == 0x4u)) {
    /* LW (funct3=2) / LBU (funct3=4) */
    if (rs1 >= 16 || rd >= 16) {
      record_fault(e, &c, MINIRV_FAULT_ILLEGAL, pc, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    int32_t imm = sext12((inst >> 20) & 0xfffu);
    uint32_t ea = e->gpr[rs1] + (uint32_t)imm;
    uint32_t lane = ea & 3u;
    uint32_t word_addr = ea & ~3u;
    if (funct3 == 0x2u && lane != 0) {
      record_fault(e, &c, MINIRV_FAULT_DATA_MISALIGN, ea, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    uint8_t mask = (funct3 == 0x2u) ? 0xfu : (uint8_t)(1u << lane);
    uint32_t rword = 0;
    if (bus_read_word(e, word_addr, mask, &rword) != 0) {
      record_fault(e, &c, MINIRV_FAULT_LOAD, ea, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    c.mem_valid = 1;
    c.mem_write = 0;
    c.mem_size = (funct3 == 0x2u) ? 2 : 0;
    c.mem_addr = ea;
    c.mem_wmask = mask;
    c.mem_rdata = rword;
    writes_rd = 1;
    rd_data = (funct3 == 0x2u) ? rword : ((rword >> (lane * 8u)) & 0xffu);
  } else if (opcode == 0x23u && (funct3 == 0x2u || funct3 == 0x0u)) {
    /* SW (funct3=2) / SB (funct3=0) */
    if (rs1 >= 16 || rs2 >= 16) {
      record_fault(e, &c, MINIRV_FAULT_ILLEGAL, pc, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    uint32_t imm12 = ((inst >> 25) << 5) | ((inst >> 7) & 0x1fu);
    int32_t imm = sext12(imm12);
    uint32_t ea = e->gpr[rs1] + (uint32_t)imm;
    uint32_t lane = ea & 3u;
    uint32_t word_addr = ea & ~3u;
    if (funct3 == 0x2u && lane != 0) {
      record_fault(e, &c, MINIRV_FAULT_DATA_MISALIGN, ea, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    uint8_t mask = (funct3 == 0x2u) ? 0xfu : (uint8_t)(1u << lane);
    uint32_t wdata = (funct3 == 0x2u) ? e->gpr[rs2] : ((e->gpr[rs2] & 0xffu) << (lane * 8u));
    if (bus_write_word(e, word_addr, wdata, mask) != 0) {
      record_fault(e, &c, MINIRV_FAULT_STORE, ea, inst);
      if (out_commit) *out_commit = c;
      return (int)e->stop;
    }
    c.mem_valid = 1;
    c.mem_write = 1;
    c.mem_size = (funct3 == 0x2u) ? 2 : 0;
    c.mem_addr = ea;
    c.mem_wmask = mask;
    c.mem_wdata = wdata;
  } else {
    record_fault(e, &c, MINIRV_FAULT_ILLEGAL, pc, inst);
    if (out_commit) *out_commit = c;
    return (int)e->stop;
  }

  /* Commit architectural state */
  c.valid = 1;
  c.next_pc = next_pc;
  if (writes_rd && rd != 0) {
    e->gpr[rd] = rd_data;
    c.rd_write = 1;
    c.rd_addr = (uint8_t)rd;
    c.rd_data = rd_data;
  }
  e->gpr[0] = 0;
  e->pc = next_pc;
  e->retired++;
  (void)sext8;
  if (out_commit) *out_commit = c;
  return (int)MINIRV_RUNNING;
}

void minirv_dump_regs(const MinirvEmu *e) {
  static const char *names[16] = {
    "zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
    "s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5"
  };
  for (int i = 0; i < 16; i++) {
    printf("x%-2d(%-4s) = 0x%08x\n", i, names[i], e->gpr[i]);
  }
  printf("pc        = 0x%08x\n", e->pc);
}
