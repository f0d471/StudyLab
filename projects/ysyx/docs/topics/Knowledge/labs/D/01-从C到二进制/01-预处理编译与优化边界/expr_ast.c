int calc(int a, int b) {
  int r = a + b * 2;
  return r;
}

#ifdef USE_UNDECLARED
int bad_var(int a) {
  return a + unknown_val;
}
#endif
