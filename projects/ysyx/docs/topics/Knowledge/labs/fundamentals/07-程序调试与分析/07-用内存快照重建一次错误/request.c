struct Request { unsigned n; int a[5]; };
__attribute__((noinline)) int collect(const struct Request *r) {
  int total = 0;
  for (unsigned i=0; i <= r->n; ++i) {
    total += r->a[i]; /* READ */
  }
  return total;
}
int main(void) {
  struct Request req = {4, {10,20,30,40,77}};
  return collect(&req);
}
