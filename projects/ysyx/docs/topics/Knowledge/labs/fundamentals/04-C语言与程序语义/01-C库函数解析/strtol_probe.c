/* strtol_probe.c -- strtol(3) 契约实测：跳过前导空白、base=0 自动识别、endptr 停点、
 * 溢出置 ERANGE 并钳到 LONG_MAX/LONG_MIN。 */
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <limits.h>

static void try_parse(const char *label, const char *s, int base)
{
    char *end;
    errno = 0;
    long v = strtol(s, &end, base);
    printf("%s val=%ld consumed=%d endchar=%d errno=%d\n",
           label, v, (int)(end - s), (int)(unsigned char)*end, errno);
}

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "plain";
    if (mode[0] == 'o') {                     /* overflow */
        try_parse("ovf_big", "99999999999999999999999", 10);
        try_parse("ovf_small", "-99999999999999999999999", 10);
        return 0;
    }
    try_parse("plain_42", "42", 10);
    try_parse("space_42", "   42", 10);
    try_parse("tail_abc", "123abc", 10);
    try_parse("hex_auto", "0x1f", 0);
    try_parse("bin_auto", "0b101", 0);
    try_parse("oct_auto", "017", 0);
    try_parse("dec_auto", "42", 0);
    try_parse("base36", "zz", 36);
    try_parse("no_digit", "hello", 10);
    return 0;
}
