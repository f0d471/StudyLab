#ifndef YSYX_ELF_SYM_H
#define YSYX_ELF_SYM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  uint32_t addr;
  uint32_t size;
  char *name;
} ElfFuncSym;

typedef struct {
  ElfFuncSym *funcs;
  size_t count;
  size_t cap;
  int stripped;
} ElfSymTable;

/* Load STT_FUNC symbols from a 32-bit little-endian ELF file.
 * Returns 0 on success (including stripped ELFs with stripped=1, count=0).
 * Returns negative error code on malformed/truncated/OOB/non-ELF32-LE files
 * and writes a diagnostic message to errbuf (if non-NULL).
 */
int elf_sym_load(ElfSymTable *tbl, const char *path, char *errbuf, size_t errlen);

/* Look up function containing addr. Matches [addr, addr+size) when size > 0,
 * or exact equality when size == 0. Returns NULL if no match.
 */
const ElfFuncSym *elf_sym_find(const ElfSymTable *tbl, uint32_t addr);

/* Free all memory owned by tbl and reset it to empty. */
void elf_sym_free(ElfSymTable *tbl);

#ifdef __cplusplus
}
#endif

#endif
