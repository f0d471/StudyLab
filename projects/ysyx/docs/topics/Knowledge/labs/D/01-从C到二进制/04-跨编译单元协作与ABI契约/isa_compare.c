int add_vals(int a, int b) {
  return a + b;
}

int mul_vals(int a, int b) {
  return a * b;
}

int branch_pick(int a, int b) {
  if (a > b) {
    return a - b;
  }
  return b - a;
}

__attribute__((noinline))
int leaf_step(int x) {
  return x + 7;
}

int call_chain(int a, int b) {
  int t = mul_vals(a, b);
  return leaf_step(t) + add_vals(a, b);
}
