int plus_one_greater(int x) { return x + 1 > x; }

int plus_one_greater_u(unsigned x) { return x + 1 > x; }

int deref_then_check(int *p) {
  int v = *p;
  if (p == 0) return -1;
  return v;
}

int count_up(int n) {
  int k = 0;
  for (int i = n; i > 0; i++) k++;
  return k;
}
