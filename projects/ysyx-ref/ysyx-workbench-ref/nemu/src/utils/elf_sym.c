#include "elf_sym.h"

#include <elf.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void set_err(char *errbuf, size_t errlen, const char *msg) {
  if (errbuf != NULL && errlen > 0) {
    snprintf(errbuf, errlen, "%s", msg);
  }
}

static int range_ok(size_t total, uint64_t off, uint64_t len) {
  if (off > (uint64_t)total) return 0;
  if (len > (uint64_t)total - off) return 0;
  return 1;
}

static uint16_t read_u16_le(const uint8_t *p) {
  return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static uint32_t read_u32_le(const uint8_t *p) {
  return (uint32_t)p[0] |
         ((uint32_t)p[1] << 8) |
         ((uint32_t)p[2] << 16) |
         ((uint32_t)p[3] << 24);
}

void elf_sym_free(ElfSymTable *tbl) {
  if (tbl == NULL) return;
  for (size_t i = 0; i < tbl->count; i++) {
    free(tbl->funcs[i].name);
  }
  free(tbl->funcs);
  tbl->funcs = NULL;
  tbl->count = 0;
  tbl->cap = 0;
  tbl->stripped = 0;
}

static int push_func(ElfSymTable *tbl, uint32_t addr, uint32_t size, const char *name) {
  if (tbl->count == tbl->cap) {
    size_t ncap = tbl->cap == 0 ? 32 : tbl->cap * 2;
    ElfFuncSym *nf = realloc(tbl->funcs, ncap * sizeof(ElfFuncSym));
    if (nf == NULL) return -ENOMEM;
    tbl->funcs = nf;
    tbl->cap = ncap;
  }
  size_t nlen = strlen(name) + 1;
  char *dup = malloc(nlen);
  if (dup == NULL) return -ENOMEM;
  memcpy(dup, name, nlen);
  tbl->funcs[tbl->count].addr = addr;
  tbl->funcs[tbl->count].size = size;
  tbl->funcs[tbl->count].name = dup;
  tbl->count++;
  return 0;
}

static int cmp_func_sym(const void *a, const void *b) {
  const ElfFuncSym *sa = (const ElfFuncSym *)a;
  const ElfFuncSym *sb = (const ElfFuncSym *)b;
  if (sa->addr < sb->addr) return -1;
  if (sa->addr > sb->addr) return 1;
  if (sa->size > sb->size) return -1;
  if (sa->size < sb->size) return 1;
  return 0;
}

int elf_sym_load(ElfSymTable *tbl, const char *path, char *errbuf, size_t errlen) {
  memset(tbl, 0, sizeof(*tbl));
  if (path == NULL || path[0] == '\0') {
    set_err(errbuf, errlen, "empty ELF path");
    return -EINVAL;
  }

  FILE *fp = fopen(path, "rb");
  if (fp == NULL) {
    if (errbuf && errlen) snprintf(errbuf, errlen, "cannot open '%s': %s", path, strerror(errno));
    return -errno;
  }

  if (fseek(fp, 0, SEEK_END) != 0) {
    fclose(fp);
    set_err(errbuf, errlen, "fseek failed");
    return -EIO;
  }
  long fsize_l = ftell(fp);
  if (fsize_l < 0 || fseek(fp, 0, SEEK_SET) != 0) {
    fclose(fp);
    set_err(errbuf, errlen, "ftell/rewind failed");
    return -EIO;
  }
  size_t fsize = (size_t)fsize_l;
  if (fsize < 52) {
    fclose(fp);
    set_err(errbuf, errlen, "file too small for ELF32 header");
    return -EINVAL;
  }
  if (fsize > 64u * 1024u * 1024u) {
    fclose(fp);
    set_err(errbuf, errlen, "ELF file exceeds 64 MiB limit");
    return -EFBIG;
  }

  uint8_t *buf = malloc(fsize);
  if (buf == NULL) {
    fclose(fp);
    set_err(errbuf, errlen, "out of memory reading ELF");
    return -ENOMEM;
  }
  if (fread(buf, 1, fsize, fp) != fsize) {
    free(buf);
    fclose(fp);
    set_err(errbuf, errlen, "short read on ELF file");
    return -EIO;
  }
  fclose(fp);

  /* Validate ELF32 little-endian identification */
  if (buf[0] != ELFMAG0 || buf[1] != ELFMAG1 || buf[2] != ELFMAG2 || buf[3] != ELFMAG3) {
    free(buf);
    set_err(errbuf, errlen, "bad ELF magic");
    return -EINVAL;
  }
  if (buf[EI_CLASS] != ELFCLASS32) {
    free(buf);
    set_err(errbuf, errlen, "unsupported ELF class (expected ELF32)");
    return -EINVAL;
  }
  if (buf[EI_DATA] != ELFDATA2LSB) {
    free(buf);
    set_err(errbuf, errlen, "unsupported ELF endianness (expected little-endian)");
    return -EINVAL;
  }

  uint32_t e_shoff     = read_u32_le(buf + 32);
  uint16_t e_ehsize    = read_u16_le(buf + 40);
  uint16_t e_shentsize = read_u16_le(buf + 46);
  uint16_t e_shnum     = read_u16_le(buf + 48);

  if (e_ehsize < 52) {
    free(buf);
    set_err(errbuf, errlen, "invalid ELF32 e_ehsize");
    return -EINVAL;
  }
  if (e_shnum == 0 || e_shoff == 0) {
    free(buf);
    tbl->stripped = 1;
    return 0;
  }
  if (e_shentsize < 40) {
    free(buf);
    set_err(errbuf, errlen, "invalid ELF32 e_shentsize");
    return -EINVAL;
  }
  uint64_t sh_table_bytes = (uint64_t)e_shentsize * (uint64_t)e_shnum;
  if (!range_ok(fsize, e_shoff, sh_table_bytes)) {
    free(buf);
    set_err(errbuf, errlen, "section header table extends past EOF");
    return -EINVAL;
  }

  int found_symtab = 0;
  for (uint16_t i = 0; i < e_shnum; i++) {
    const uint8_t *sh = buf + e_shoff + (size_t)i * e_shentsize;
    uint32_t sh_type    = read_u32_le(sh + 4);
    uint32_t sh_offset  = read_u32_le(sh + 16);
    uint32_t sh_size    = read_u32_le(sh + 20);
    uint32_t sh_link    = read_u32_le(sh + 24);
    uint32_t sh_entsize = read_u32_le(sh + 36);

    if (sh_type != SHT_SYMTAB) continue;
    found_symtab = 1;

    if (sh_entsize < 16 || (sh_size % sh_entsize) != 0) {
      free(buf);
      elf_sym_free(tbl);
      set_err(errbuf, errlen, "invalid SHT_SYMTAB entry size");
      return -EINVAL;
    }
    if (!range_ok(fsize, sh_offset, sh_size)) {
      free(buf);
      elf_sym_free(tbl);
      set_err(errbuf, errlen, "SHT_SYMTAB extends past EOF");
      return -EINVAL;
    }
    if (sh_link >= e_shnum) {
      free(buf);
      elf_sym_free(tbl);
      set_err(errbuf, errlen, "SHT_SYMTAB sh_link out of range");
      return -EINVAL;
    }

    const uint8_t *str_sh = buf + e_shoff + (size_t)sh_link * e_shentsize;
    uint32_t str_type   = read_u32_le(str_sh + 4);
    uint32_t str_offset = read_u32_le(str_sh + 16);
    uint32_t str_size   = read_u32_le(str_sh + 20);

    if (str_type != SHT_STRTAB || !range_ok(fsize, str_offset, str_size)) {
      free(buf);
      elf_sym_free(tbl);
      set_err(errbuf, errlen, "linked SHT_STRTAB invalid or out of range");
      return -EINVAL;
    }

    const char *strtab = (const char *)(buf + str_offset);
    size_t nsyms = sh_size / sh_entsize;
    for (size_t j = 0; j < nsyms; j++) {
      const uint8_t *sym = buf + sh_offset + j * sh_entsize;
      uint32_t st_name  = read_u32_le(sym + 0);
      uint32_t st_value = read_u32_le(sym + 4);
      uint32_t st_size  = read_u32_le(sym + 8);
      uint8_t  st_info  = sym[12];
      uint16_t st_shndx = read_u16_le(sym + 14);

      if (ELF32_ST_TYPE(st_info) != STT_FUNC || st_shndx == SHN_UNDEF) continue;
      if (st_name >= str_size) {
        free(buf);
        elf_sym_free(tbl);
        set_err(errbuf, errlen, "symbol st_name exceeds strtab bounds");
        return -EINVAL;
      }
      /* Ensure NUL termination strictly inside strtab. */
      const char *name = strtab + st_name;
      if (memchr(name, '\0', str_size - st_name) == NULL) {
        free(buf);
        elf_sym_free(tbl);
        set_err(errbuf, errlen, "unterminated symbol string in strtab");
        return -EINVAL;
      }
      if (name[0] == '\0') continue;
      int rc = push_func(tbl, st_value, st_size, name);
      if (rc != 0) {
        free(buf);
        elf_sym_free(tbl);
        set_err(errbuf, errlen, "out of memory storing symbols");
        return rc;
      }
    }
  }

  free(buf);
  if (!found_symtab) {
    tbl->stripped = 1;
  }
  if (tbl->count > 1) {
    qsort(tbl->funcs, tbl->count, sizeof(ElfFuncSym), cmp_func_sym);
  }
  return 0;
}

const ElfFuncSym *elf_sym_find(const ElfSymTable *tbl, uint32_t addr) {
  if (tbl == NULL || tbl->count == 0) return NULL;
  /* Prefer exact sized range [start, start + size) first. */
  for (size_t i = 0; i < tbl->count; i++) {
    const ElfFuncSym *f = &tbl->funcs[i];
    if (f->size > 0) {
      uint64_t end = (uint64_t)f->addr + (uint64_t)f->size;
      if ((uint64_t)addr >= (uint64_t)f->addr && (uint64_t)addr < end) {
        return f;
      }
    }
  }
  /* Fallback for zero-sized function labels such as assembly _start. */
  for (size_t i = 0; i < tbl->count; i++) {
    const ElfFuncSym *f = &tbl->funcs[i];
    if (f->size == 0 && addr == f->addr) {
      return f;
    }
  }
  return NULL;
}
