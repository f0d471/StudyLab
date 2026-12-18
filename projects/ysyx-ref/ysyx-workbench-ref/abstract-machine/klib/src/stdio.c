#include <klib.h>
#include <stdint.h>

#if !defined(__ISA_NATIVE__) || defined(__NATIVE_USE_KLIB__)

typedef void (*emit_fn)(char ch, void *ctx);

struct buf_ctx {
  char *buf;
  size_t limit;   /* max chars including NUL when bounded */
  size_t written; /* total chars produced (excluding NUL) */
  int bounded;
};

static void emit_putch(char ch, void *ctx) {
  size_t *count = (size_t *)ctx;
  putch(ch);
  (*count)++;
}

static void emit_buf(char ch, void *ctx) {
  struct buf_ctx *c = (struct buf_ctx *)ctx;
  if (!c->bounded) {
    c->buf[c->written] = ch;
  } else if (c->limit > 0 && c->written + 1 < c->limit) {
    c->buf[c->written] = ch;
  }
  c->written++;
}

static unsigned int u64_divmod10(unsigned long long *v) {
  unsigned long long n = *v;
  unsigned long long q = 0;
  unsigned long long r = 0;
  for (int i = 63; i >= 0; i--) {
    r = (r << 1) | ((n >> i) & 1ULL);
    if (r >= 10ULL) {
      r -= 10ULL;
      q |= (1ULL << i);
    }
  }
  *v = q;
  return (unsigned int)r;
}

static int format_uint(char *tmp, unsigned long long val, unsigned int base, int upper, int is_64) {
  static const char digits_lo[] = "0123456789abcdef";
  static const char digits_hi[] = "0123456789ABCDEF";
  const char *digits = upper ? digits_hi : digits_lo;
  int len = 0;

  if (val == 0) {
    tmp[len++] = '0';
    return len;
  }

  if (base == 16) {
    while (val != 0) {
      tmp[len++] = digits[val & 0xfULL];
      val >>= 4;
    }
  } else if (base == 8) {
    while (val != 0) {
      tmp[len++] = digits[val & 0x7ULL];
      val >>= 3;
    }
  } else if (!is_64 && val <= 0xffffffffULL) {
    uint32_t v32 = (uint32_t)val;
    while (v32 != 0) {
      tmp[len++] = digits[v32 % 10u];
      v32 /= 10u;
    }
  } else {
    unsigned long long v64 = val;
    while (v64 != 0) {
      tmp[len++] = digits[u64_divmod10(&v64)];
    }
  }
  return len;
}

static int emit_pad(emit_fn emit, void *ctx, char ch, int count) {
  for (int i = 0; i < count; i++) {
    emit(ch, ctx);
  }
  return count > 0 ? count : 0;
}

static int format_core(emit_fn emit, void *ctx, const char *fmt, va_list ap) {
  int total = 0;

  for (const char *p = fmt; *p != '\0'; ) {
    if (*p != '%') {
      emit(*p++, ctx);
      total++;
      continue;
    }
    p++; /* skip '%' */

    /* Flags */
    int left = 0;
    int zero = 0;
    int plus = 0;
    int space = 0;
    int alt = 0;
    int parsing_flags = 1;
    while (parsing_flags) {
      switch (*p) {
        case '-': left = 1; p++; break;
        case '0': zero = 1; p++; break;
        case '+': plus = 1; p++; break;
        case ' ': space = 1; p++; break;
        case '#': alt = 1; p++; break;
        default: parsing_flags = 0; break;
      }
    }
    if (left) {
      zero = 0;
    }

    /* Field width */
    int width = 0;
    if (*p == '*') {
      width = va_arg(ap, int);
      if (width < 0) {
        left = 1;
        zero = 0;
        width = -width;
      }
      p++;
    } else {
      while (*p >= '0' && *p <= '9') {
        width = width * 10 + (*p - '0');
        p++;
      }
    }

    /* Precision */
    int has_prec = 0;
    int prec = 0;
    if (*p == '.') {
      has_prec = 1;
      p++;
      if (*p == '*') {
        prec = va_arg(ap, int);
        if (prec < 0) {
          has_prec = 0;
          prec = 0;
        }
        p++;
      } else {
        while (*p >= '0' && *p <= '9') {
          prec = prec * 10 + (*p - '0');
          p++;
        }
      }
    }

    /* Length modifiers */
    int len_mod = 0; /* 0=int, 1=h, 2=hh, 3=l, 4=ll, 5=z */
    if (*p == 'h') {
      p++;
      if (*p == 'h') {
        len_mod = 2;
        p++;
      } else {
        len_mod = 1;
      }
    } else if (*p == 'l') {
      p++;
      if (*p == 'l') {
        len_mod = 4;
        p++;
      } else {
        len_mod = 3;
      }
    } else if (*p == 'z') {
      len_mod = 5;
      p++;
    }

    char spec = *p;
    if (spec == '\0') {
      panic("klib stdio: trailing '%' in format string");
    }
    p++;

    if (spec == '%') {
      emit('%', ctx);
      total++;
      continue;
    }

    if (spec == 'c') {
      char ch = (char)va_arg(ap, int);
      int pad = width > 1 ? width - 1 : 0;
      if (!left) total += emit_pad(emit, ctx, ' ', pad);
      emit(ch, ctx);
      total++;
      if (left) total += emit_pad(emit, ctx, ' ', pad);
      continue;
    }

    if (spec == 's') {
      const char *s = va_arg(ap, const char *);
      if (s == NULL) {
        s = "(null)";
      }
      int slen = 0;
      while (s[slen] != '\0' && (!has_prec || slen < prec)) {
        slen++;
      }
      int pad = width > slen ? width - slen : 0;
      if (!left) total += emit_pad(emit, ctx, ' ', pad);
      for (int i = 0; i < slen; i++) {
        emit(s[i], ctx);
      }
      total += slen;
      if (left) total += emit_pad(emit, ctx, ' ', pad);
      continue;
    }

    if (spec == 'd' || spec == 'i' || spec == 'u' || spec == 'x' || spec == 'X' || spec == 'o' || spec == 'p') {
      int is_signed = (spec == 'd' || spec == 'i');
      int is_64 = 0;
      unsigned int base = 10;
      int upper = (spec == 'X');
      const char *prefix = "";
      int prefix_len = 0;
      unsigned long long uval = 0;

      if (spec == 'x' || spec == 'X' || spec == 'p') base = 16;
      else if (spec == 'o') base = 8;

      if (spec == 'p') {
        uintptr_t pv = (uintptr_t)va_arg(ap, void *);
        uval = (unsigned long long)pv;
        is_64 = (sizeof(uintptr_t) > 4);
        prefix = "0x";
        prefix_len = 2;
      } else if (is_signed) {
        long long sval = 0;
        if (len_mod == 4) { sval = va_arg(ap, long long); is_64 = 1; }
        else if (len_mod == 3) { sval = va_arg(ap, long); is_64 = (sizeof(long) > 4); }
        else if (len_mod == 5) { sval = (long long)va_arg(ap, size_t); is_64 = (sizeof(size_t) > 4); }
        else if (len_mod == 1) { sval = (short)va_arg(ap, int); }
        else if (len_mod == 2) { sval = (signed char)va_arg(ap, int); }
        else { sval = va_arg(ap, int); }

        if (sval < 0) {
          prefix = "-";
          prefix_len = 1;
          /* Unsigned negation avoids signed overflow UB on INT_MIN / LLONG_MIN. */
          uval = 0ULL - (unsigned long long)sval;
        } else {
          uval = (unsigned long long)sval;
          if (plus) { prefix = "+"; prefix_len = 1; }
          else if (space) { prefix = " "; prefix_len = 1; }
        }
      } else {
        if (len_mod == 4) { uval = va_arg(ap, unsigned long long); is_64 = 1; }
        else if (len_mod == 3) { uval = va_arg(ap, unsigned long); is_64 = (sizeof(unsigned long) > 4); }
        else if (len_mod == 5) { uval = (unsigned long long)va_arg(ap, size_t); is_64 = (sizeof(size_t) > 4); }
        else if (len_mod == 1) { uval = (unsigned short)va_arg(ap, unsigned int); }
        else if (len_mod == 2) { uval = (unsigned char)va_arg(ap, unsigned int); }
        else { uval = va_arg(ap, unsigned int); }

        if (alt && uval != 0) {
          if (spec == 'x') { prefix = "0x"; prefix_len = 2; }
          else if (spec == 'X') { prefix = "0X"; prefix_len = 2; }
          else if (spec == 'o') { prefix = "0"; prefix_len = 1; }
        }
      }

      char tmp[32];
      int dlen = 0;
      if (!(has_prec && prec == 0 && uval == 0 && spec != 'p')) {
        dlen = format_uint(tmp, uval, base, upper, is_64);
      }
      int zero_prec = (has_prec && prec > dlen) ? (prec - dlen) : 0;
      int core_len = prefix_len + zero_prec + dlen;
      int pad = (width > core_len) ? (width - core_len) : 0;
      int use_zero_pad = (zero && !left && !has_prec);

      if (!left && !use_zero_pad) {
        total += emit_pad(emit, ctx, ' ', pad);
      }
      for (int i = 0; i < prefix_len; i++) {
        emit(prefix[i], ctx);
      }
      total += prefix_len;
      if (!left && use_zero_pad) {
        total += emit_pad(emit, ctx, '0', pad);
      }
      total += emit_pad(emit, ctx, '0', zero_prec);
      for (int i = dlen - 1; i >= 0; i--) {
        emit(tmp[i], ctx);
      }
      total += dlen;
      if (left) {
        total += emit_pad(emit, ctx, ' ', pad);
      }
      continue;
    }

    panic("klib stdio: unsupported format specifier");
  }

  return total;
}

int vprintf(const char *fmt, va_list ap) {
  size_t count = 0;
  int r = format_core(emit_putch, &count, fmt, ap);
  return r;
}

int printf(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  int r = vprintf(fmt, ap);
  va_end(ap);
  return r;
}

int vsprintf(char *out, const char *fmt, va_list ap) {
  struct buf_ctx ctx = { .buf = out, .limit = 0, .written = 0, .bounded = 0 };
  int r = format_core(emit_buf, &ctx, fmt, ap);
  out[ctx.written] = '\0';
  return r;
}

int sprintf(char *out, const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  int r = vsprintf(out, fmt, ap);
  va_end(ap);
  return r;
}

int vsnprintf(char *out, size_t n, const char *fmt, va_list ap) {
  struct buf_ctx ctx = { .buf = out, .limit = n, .written = 0, .bounded = 1 };
  int r = format_core(emit_buf, &ctx, fmt, ap);
  if (n > 0) {
    size_t pos = ctx.written < n - 1 ? ctx.written : n - 1;
    out[pos] = '\0';
  }
  return r;
}

int snprintf(char *out, size_t n, const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  int r = vsnprintf(out, n, fmt, ap);
  va_end(ap);
  return r;
}

int __am_vsscanf_internal(const char *str, const char **end_pstr, const char *fmt, va_list ap) {
  const char *pstr = str;
  const char *pfmt = fmt;
  int item = -1;
  while (*pfmt) {
    char ch = *pfmt++;
    if (isspace(ch)) {
      for (ch = *pfmt; isspace(ch); ch = *(++pfmt));
      for (ch = *pstr; isspace(ch); ch = *(++pstr));
      item++;
      continue;
    }
    switch (ch) {
      case '%': break;
      default:
        if (*pstr == ch) {
          pstr++;
          item++;
          continue;
        }
        goto end;
    }

    char *p;
    ch = *pfmt++;
    switch (ch) {
      case 'd':
        *(va_arg(ap, int *)) = strtol(pstr, &p, 10);
        if (p == pstr) goto end;
        pstr = p;
        item++;
        break;

      case 'c':
        *(va_arg(ap, char *)) = *pstr++;
        item++;
        break;

      default:
        printf("Unsupported conversion specifier '%c'\n", ch);
        assert(0);
    }
  }

end:
  if (end_pstr) {
    *end_pstr = pstr;
  }
  return item;
}

int vsscanf(const char *str, const char *fmt, va_list ap) {
  return __am_vsscanf_internal(str, NULL, fmt, ap);
}

int sscanf(const char *str, const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  int r = vsscanf(str, fmt, ap);
  va_end(ap);
  return r;
}

int __isoc99_sscanf(const char *str, const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  int r = vsscanf(str, fmt, ap);
  va_end(ap);
  return r;
}

#endif
