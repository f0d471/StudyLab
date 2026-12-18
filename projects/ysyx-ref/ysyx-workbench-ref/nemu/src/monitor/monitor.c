/***************************************************************************************
* Copyright (c) 2014-2024 Zihao Yu, Nanjing University
*
* NEMU is licensed under Mulan PSL v2.
* You can use this software according to the terms and conditions of the Mulan PSL v2.
* You may obtain a copy of Mulan PSL v2 at:
*          http://license.coscl.org.cn/MulanPSL2
*
* THIS SOFTWARE IS PROVIDED ON AN "AS IS" BASIS, WITHOUT WARRANTIES OF ANY KIND,
* EITHER EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO NON-INFRINGEMENT,
* MERCHANTABILITY OR FIT FOR A PARTICULAR PURPOSE.
*
* See the Mulan PSL v2 for more details.
***************************************************************************************/

#include <isa.h>
#include <memory/paddr.h>
#include "../utils/trace.h"

void init_rand();
void init_log(const char *log_file);
void init_mem();
void init_difftest(char *ref_so_file, long img_size, int port);
void init_device();
void init_sdb();
void init_disasm();

static void welcome() {
  Log("Trace: %s", MUXDEF(CONFIG_TRACE, ANSI_FMT("ON", ANSI_FG_GREEN), ANSI_FMT("OFF", ANSI_FG_RED)));
  IFDEF(CONFIG_TRACE, Log("If trace is enabled, a log file will be generated "
        "to record the trace. This may lead to a large log file. "
        "If it is not necessary, you can disable it in menuconfig"));
  Log("Build time: %s, %s", __TIME__, __DATE__);
  printf("Welcome to %s-NEMU!\n", ANSI_FMT(str(__GUEST_ISA__), ANSI_FG_YELLOW ANSI_BG_RED));
  printf("For help, type \"help\"\n");
}

#ifndef CONFIG_TARGET_AM
#include <getopt.h>

void sdb_set_batch_mode();

static char *log_file = NULL;
static char *diff_so_file = NULL;
static char *img_file = NULL;
static int difftest_port = 1234;

static long load_img() {
  if (img_file == NULL) {
    Log("No image is given. Use the default build-in image.");
    return 4096; // built-in image size
  }

  FILE *fp = fopen(img_file, "rb");
  Assert(fp, "Can not open '%s'", img_file);

  fseek(fp, 0, SEEK_END);
  long size = ftell(fp);

  Log("The image is %s, size = %ld", img_file, size);

  fseek(fp, 0, SEEK_SET);
  int ret = fread(guest_to_host(RESET_VECTOR), size, 1, fp);
  assert(ret == 1);

  fclose(fp);
  return size;
}

static int parse_u32_arg(const char *s, paddr_t *out) {
  char *end = NULL;
  unsigned long v = strtoul(s, &end, 0);
  if (end == s || *end != '\0' || v > 0xfffffffful) return -1;
  *out = (paddr_t)v;
  return 0;
}

static int parse_args(int argc, char *argv[]) {
  enum {
    OPT_MTRACE = 1000,
    OPT_FTRACE,
    OPT_IRINGBUF,
    OPT_IRINGBUF_DUMP,
    OPT_NO_ITRACE,
    OPT_DETECT_LOOP,
  };
  const struct option table[] = {
    {"batch"         , no_argument      , NULL, 'b'},
    {"log"           , required_argument, NULL, 'l'},
    {"diff"          , required_argument, NULL, 'd'},
    {"port"          , required_argument, NULL, 'p'},
    {"elf"           , required_argument, NULL, 'e'},
    {"mtrace"        , optional_argument, NULL, OPT_MTRACE},
    {"ftrace"        , no_argument      , NULL, OPT_FTRACE},
    {"iringbuf"      , no_argument      , NULL, OPT_IRINGBUF},
    {"iringbuf-dump" , no_argument      , NULL, OPT_IRINGBUF_DUMP},
    {"no-itrace"     , no_argument      , NULL, OPT_NO_ITRACE},
    {"detect-loop"   , no_argument      , NULL, OPT_DETECT_LOOP},
    {"help"          , no_argument      , NULL, 'h'},
    {0               , 0                , NULL,  0 },
  };
  int o;
  while ( (o = getopt_long(argc, argv, "-bhl:d:p:e:", table, NULL)) != -1) {
    switch (o) {
      case 'b': sdb_set_batch_mode(); break;
      case 'p':
        if (sscanf(optarg, "%d", &difftest_port) != 1 || difftest_port <= 0) {
          fprintf(stderr, "Invalid --port '%s'\n", optarg);
          exit(2);
        }
        break;
      case 'l': log_file = optarg; break;
      case 'd': diff_so_file = optarg; break;
      case 'e': g_trace_cfg.elf_path = optarg; break;
      case OPT_MTRACE:
        g_trace_cfg.mtrace = true;
        if (optarg != NULL && optarg[0] != '\0') {
          const char *comma = strchr(optarg, ',');
          if (comma == NULL) {
            fprintf(stderr, "Invalid --mtrace range '%s' (expected START,END)\n", optarg);
            exit(2);
          }
          char s1[32] = {0};
          size_t l1 = (size_t)(comma - optarg);
          if (l1 == 0 || l1 >= sizeof(s1)) {
            fprintf(stderr, "Invalid --mtrace start in '%s'\n", optarg);
            exit(2);
          }
          memcpy(s1, optarg, l1);
          if (parse_u32_arg(s1, &g_trace_cfg.mtrace_start) != 0 ||
              parse_u32_arg(comma + 1, &g_trace_cfg.mtrace_end) != 0 ||
              g_trace_cfg.mtrace_start > g_trace_cfg.mtrace_end) {
            fprintf(stderr, "Invalid --mtrace bounds '%s'\n", optarg);
            exit(2);
          }
        }
        break;
      case OPT_FTRACE: g_trace_cfg.ftrace = true; break;
      case OPT_IRINGBUF: g_trace_cfg.iringbuf = true; break;
      case OPT_IRINGBUF_DUMP:
        g_trace_cfg.iringbuf = true;
        g_trace_cfg.iringbuf_dump = true;
        break;
      case OPT_NO_ITRACE: g_trace_cfg.itrace_log = false; break;
      case OPT_DETECT_LOOP: g_trace_cfg.detect_loop = true; break;
      case 1: img_file = optarg; return 0;
      case 'h':
        printf("Usage: %s [OPTION...] IMAGE [args]\n\n", argv[0]);
        printf("\t-b,--batch              run with batch mode\n");
        printf("\t-l,--log=FILE           output log to FILE\n");
        printf("\t-d,--diff=REF_SO        run DiffTest with reference REF_SO\n");
        printf("\t-p,--port=PORT          run DiffTest with port PORT\n");
        printf("\t-e,--elf=FILE           ELF file for ftrace symbols\n");
        printf("\t   --mtrace[=S,E]       trace guest memory accesses (optional range)\n");
        printf("\t   --ftrace             trace function call/ret/tail events\n");
        printf("\t   --iringbuf           enable 16-entry instruction ring buffer\n");
        printf("\t   --iringbuf-dump      dump iringbuf even on GOOD TRAP\n");
        printf("\t   --no-itrace          disable per-instruction itrace log\n");
        printf("\t   --detect-loop        enable heuristic infinite-loop detector\n");
        printf("\n");
        exit(0);
      default:
        fprintf(stderr, "Invalid option. Use --help for usage.\n");
        exit(2);
    }
  }
  return 0;
}

void init_monitor(int argc, char *argv[]) {
  /* Perform some global initialization. */

  /* Parse arguments. */
  parse_args(argc, argv);

  /* Set random seed. */
  init_rand();

  /* Open the log file. */
  init_log(log_file);

  /* Initialize memory. */
  init_mem();

  /* Initialize devices. */
  IFDEF(CONFIG_DEVICE, init_device());

  /* Perform ISA dependent initialization. */
  init_isa();

  /* Load the image to memory. This will overwrite the built-in image. */
  long img_size = load_img();

  /* Initialize differential testing. */
  init_difftest(diff_so_file, img_size, difftest_port);

  /* Initialize ftrace symbols if requested. */
  if (g_trace_cfg.ftrace) {
    if (trace_ftrace_init(g_trace_cfg.elf_path) != 0) {
      exit(2);
    }
  }

  /* Initialize the simple debugger. */
  init_sdb();

  IFDEF(CONFIG_ITRACE, init_disasm());

  /* Display welcome message. */
  welcome();
}
#else // CONFIG_TARGET_AM
static long load_img() {
  extern char bin_start, bin_end;
  size_t size = &bin_end - &bin_start;
  Log("img size = %ld", size);
  memcpy(guest_to_host(RESET_VECTOR), &bin_start, size);
  return size;
}

void am_init_monitor() {
  init_rand();
  init_mem();
  init_isa();
  load_img();
  IFDEF(CONFIG_DEVICE, init_device());
  welcome();
}
#endif
