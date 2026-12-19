#ifndef MINIRV_EMU_H
#define MINIRV_EMU_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
  MINIRV_RUNNING = 0,
  MINIRV_GOOD_TRAP = 1,
  MINIRV_BAD_TRAP = 2,
  MINIRV_FAULT = 3,
  MINIRV_STEP_LIMIT = 4
} MinirvStopReason;

typedef enum {
  MINIRV_FAULT_NONE = 0,
  MINIRV_FAULT_IFETCH = 1,
  MINIRV_FAULT_ILLEGAL = 2,
  MINIRV_FAULT_TARGET_MISALIGN = 3,
  MINIRV_FAULT_DATA_MISALIGN = 4,
  MINIRV_FAULT_LOAD = 5,
  MINIRV_FAULT_STORE = 6
} MinirvFaultCause;

typedef struct {
  int valid;
  int trap;
  int fault;
  uint32_t pc;
  uint32_t inst;
  uint32_t next_pc;
  int rd_write;
  uint8_t rd_addr;
  uint32_t rd_data;
  int mem_valid;
  int mem_write;
  uint8_t mem_size;   /* 0=1B, 1=2B, 2=4B */
  uint32_t mem_addr;
  uint8_t mem_wmask;
  uint32_t mem_wdata;
  uint32_t mem_rdata;
  uint32_t trap_code;
  uint8_t fault_cause;
  uint32_t fault_addr;
} MinirvCommit;

typedef int (*MinirvMmioReadFn)(void *ctx, uint32_t word_addr, uint8_t mask, uint32_t *out_word);
typedef int (*MinirvMmioWriteFn)(void *ctx, uint32_t word_addr, uint32_t wdata, uint8_t mask);

typedef struct {
  uint32_t pc;
  uint32_t reset_pc;
  uint32_t gpr[16];
  uint32_t base_addr;
  size_t mem_size;
  uint8_t *mem;
  int owns_mem;
  MinirvStopReason stop;
  MinirvFaultCause fault_cause;
  uint32_t fault_addr;
  uint32_t trap_code;
  uint64_t retired;
  MinirvMmioReadFn mmio_read;
  MinirvMmioWriteFn mmio_write;
  void *mmio_ctx;
} MinirvEmu;

int minirv_init(MinirvEmu *e, uint32_t base_addr, size_t mem_size, uint32_t reset_pc);
void minirv_free(MinirvEmu *e);
void minirv_reset(MinirvEmu *e);
int minirv_load_image(MinirvEmu *e, const uint8_t *data, size_t len, uint32_t addr);
int minirv_load_file(MinirvEmu *e, const char *path, uint32_t addr, size_t *out_len);
int minirv_peek_word(const MinirvEmu *e, uint32_t word_addr, uint32_t *out_word);
int minirv_step(MinirvEmu *e, MinirvCommit *out_commit);
void minirv_dump_regs(const MinirvEmu *e);

#ifdef __cplusplus
}
#endif

#endif
