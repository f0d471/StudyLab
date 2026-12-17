#include <stdio.h>

__attribute__((noinline)) static int sum(const int *a, int n) {
    int result = 0;
#ifdef FIXED
    for (int i = 0; i < n; ++i) {
#else
    for (int i = 0; i <= n; ++i) {
#endif
        result += a[i];  /* PROBE */
    }
    return result;
}
int main(int argc, char **argv) {
    if (argc != 2) return 2;
    int data[] = {10, 20, 30, 40, argv[1][0] == 'z' ? 0 : 77};
    printf("sum=%d\n", sum(data, 4));
    return 0;
}
