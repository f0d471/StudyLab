#include <klib.h>

#if !defined(__ISA_NATIVE__) && (defined(__ARCH_MINIRV_NPC) || defined(__ARCH_RISCV32E_NPC))
#include <stdio.h>

struct __am_ramdisk_file {
  const char *name;
  uint8_t *base;
  uint32_t size;
};

__attribute__((weak)) struct __am_ramdisk_file *__am_filelist = NULL;

static FILE k_stdin_obj, k_stdout_obj, k_stderr_obj;
FILE *stdin  = &k_stdin_obj;
FILE *stdout = &k_stdout_obj;
FILE *stderr = &k_stderr_obj;

#define MAX_RAMDISK_FILES 16
static FILE g_files[MAX_RAMDISK_FILES];

FILE *fopen(const char *path, const char *mode) {
  if (!mode || (strcmp(mode, "r") && strcmp(mode, "rb"))) return NULL;
  if (path == NULL || __am_filelist == NULL) return NULL;
  for (int i = 0; __am_filelist[i].name != NULL; i++) {
    if (strcmp(__am_filelist[i].name, path) == 0) {
      for (int s = 0; s < MAX_RAMDISK_FILES; s++) {
        if (!g_files[s].used) {
          g_files[s].base = __am_filelist[i].base;
          g_files[s].size = __am_filelist[i].size;
          g_files[s].pos  = 0;
          g_files[s].used = 1;
          return &g_files[s];
        }
      }
      return NULL;
    }
  }
  return NULL;
}

int fclose(FILE *fp) {
  if (!fp || !fp->used) return EOF;
  fp->used = 0;
  fp->base = NULL;
  fp->size = 0;
  fp->pos  = 0;
  return 0;
}

size_t fread(void *ptr, size_t size, size_t nmemb, FILE *fp) {
  if (ptr == NULL || fp == NULL || fp->base == NULL || size == 0 || nmemb == 0) return 0;
  uint32_t avail = (fp->pos < fp->size) ? (fp->size - fp->pos) : 0;
  size_t max_items = avail / size;
  size_t to_read = (nmemb < max_items) ? nmemb : max_items;
  size_t bytes = to_read * size;
  if (bytes > 0) {
    memcpy(ptr, fp->base + fp->pos, bytes);
    fp->pos += (uint32_t)bytes;
  }
  return to_read;
}

int fseek(FILE *fp, long offset, int whence) {
  if (fp == NULL || fp->base == NULL) return -1;
  int64_t target = 0;
  if (whence == SEEK_SET) target = (int64_t)offset;
  else if (whence == SEEK_CUR) target = (int64_t)fp->pos + (int64_t)offset;
  else if (whence == SEEK_END) target = (int64_t)fp->size + (int64_t)offset;
  else return -1;
  if (target < 0 || (uint64_t)target > (uint64_t)fp->size) return -1;
  fp->pos = (uint32_t)target;
  return 0;
}

long ftell(FILE *fp) {
  if (fp == NULL || fp->base == NULL) return -1;
  return (long)fp->pos;
}

int fflush(FILE *fp) {
  // putch is unbuffered. Input streams cannot be flushed here.
  return (!fp || fp == stdout || fp == stderr) ? 0 : EOF;
}
#endif
