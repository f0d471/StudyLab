struct mix {
  char c;
  double d;
  short s;
};

int sz_int = sizeof(int);
int sz_long = sizeof(long);
int sz_ptr = sizeof(void *);
int sz_llong = sizeof(long long);
int al_double = _Alignof(double);
int sz_mix = sizeof(struct mix);
int off_d = __builtin_offsetof(struct mix, d);
int off_s = __builtin_offsetof(struct mix, s);
int char_ff = (char)0xff;
