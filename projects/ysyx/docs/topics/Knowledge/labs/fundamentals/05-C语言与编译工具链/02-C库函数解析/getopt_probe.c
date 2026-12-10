/* getopt_probe.c -- getopt_long(3) 契约实测：optind/optarg 推进、长选项两种写法、
 * 未知选项返回 '?'、缺参数返回 '?'（默认 opterr 开）、'--' 之后全是非选项。 */
#include <stdio.h>
#include <stdlib.h>
#include <getopt.h>

int main(int argc, char **argv)
{
    int n = -1;
    char *xval = NULL;
    int help = 0;
    static struct option longopts[] = {
        {"help",  no_argument,       NULL, 'h'},
        {"input", required_argument, NULL, 'i'},
        {NULL,    0,                 NULL,  0 },
    };
    int c;
    while ((c = getopt_long(argc, argv, "n:x:h", longopts, NULL)) != -1) {
        if (c == 'n') {
            n = atoi(optarg);
        } else if (c == 'x') {
            xval = optarg;
        } else if (c == 'i') {
            xval = optarg;
        } else if (c == 'h') {
            help = 1;
        } else if (c == '?') {
            printf("unknown_opt char=%c\n", optopt);
        }
    }
    printf("n=%d x=%s help=%d\n", n, xval ? xval : "none", help);
    printf("first_nonopt=%s\n", optind < argc ? argv[optind] : "none");
    printf("optind=%d\n", optind);
    return 0;
}
