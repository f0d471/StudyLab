extern int ext_effect(void);
extern int ext_query(int k);
extern void sink_pair(int x, int y);

__attribute__((const))
extern int pure_calc(int n);

int sum_plain(void) {
  int x = 10;
  int y = 20;
  return x + y;
}

int sum_volatile(void) {
  volatile int x = 10;
  volatile int y = 20;
  return x + y;
}

int test_dead_store_ext(void) {
  int a = 3;
  a = ext_effect();
  a = 7;
  a = 10;
  return a;
}

int test_dead_store_const(int n) {
  int a = 3;
  a = pure_calc(n);
  a = 7;
  a = 10;
  return a;
}

int test_licm_ext(int k) {
  int acc = 0;
  for (int i = 0; i < 10; i++) {
    int v = ext_query(k);
    acc += v + i;
  }
  return acc;
}

int test_licm_const(int k) {
  int acc = 0;
  for (int i = 0; i < 10; i++) {
    int v = pure_calc(k);
    acc += v + i;
  }
  return acc;
}

int exported_add(int x, int y) {
  return x + y;
}

static int local_add(int x, int y) {
  return x + y;
}

int call_exported(int x) {
  return exported_add(x, 3);
}

int call_local(int x) {
  return local_add(x, 3);
}

void test_cse(int a, int b) {
  int x = a * b - 1;
  int y = a * b * 2;
  sink_pair(x, y);
}
