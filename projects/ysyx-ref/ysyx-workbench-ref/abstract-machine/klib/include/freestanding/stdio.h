#ifndef __FREESTANDING_STDIO_H__
#define __FREESTANDING_STDIO_H__

#include <klib.h>

#ifdef __cplusplus
extern "C" {
#endif

#ifndef __KLIB_SSIZE_T_DEFINED
#define __KLIB_SSIZE_T_DEFINED
typedef long ssize_t;
#endif

typedef struct __klib_FILE {
  const uint8_t *base;
  uint32_t size;
  uint32_t pos;
  int used;
} FILE;

#ifndef EOF
#define EOF (-1)
#endif
#ifndef SEEK_SET
#define SEEK_SET 0
#endif
#ifndef SEEK_CUR
#define SEEK_CUR 1
#endif
#ifndef SEEK_END
#define SEEK_END 2
#endif

extern FILE *stdin;
extern FILE *stdout;
extern FILE *stderr;

FILE *fopen(const char *path, const char *mode);
int fclose(FILE *fp);
size_t fread(void *ptr, size_t size, size_t nmemb, FILE *fp);
int fseek(FILE *fp, long offset, int whence);
long ftell(FILE *fp);
int fflush(FILE *fp);

#ifdef __cplusplus
}
#endif

#endif
