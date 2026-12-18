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
#include <cpu/cpu.h>
#include <memory/paddr.h>
#include <memory/vaddr.h>
#include <errno.h>
#include <limits.h>
#include <readline/readline.h>
#include <readline/history.h>
#include "sdb.h"

static int is_batch_mode = false;

void init_regex();
void init_wp_pool();

/* We use the `readline' library to provide more flexibility to read from stdin. */
static char* rl_gets() {
  static char *line_read = NULL;

  if (line_read) {
    free(line_read);
    line_read = NULL;
  }

  line_read = readline("(nemu) ");

  if (line_read && *line_read) {
    add_history(line_read);
  }

  return line_read;
}

static int cmd_c(char *args) {
  cpu_exec(-1);
  return 0;
}

static int cmd_q(char *args) {
  nemu_state.state = NEMU_QUIT;
  return -1;
}

static int cmd_si(char *args) {
  uint64_t n = 1;
  if (args != NULL) {
    while (*args == ' ') args++;
    if (*args != '\0') {
      errno = 0;
      char *endptr = NULL;
      unsigned long long parsed = strtoull(args, &endptr, 10);
      while (endptr != NULL && *endptr == ' ') endptr++;
      if (errno == ERANGE || endptr == args || (endptr != NULL && *endptr != '\0') ||
          args[0] == '-' || parsed == 0) {
        printf("Usage: si [N] (N must be a positive integer)\n");
        return 0;
      }
      n = (uint64_t)parsed;
    }
  }
  cpu_exec(n);
  return 0;
}

static int cmd_info(char *args) {
  if (args == NULL) {
    printf("Usage: info r | info w\n");
    return 0;
  }
  char *saveptr = NULL;
  char *subcmd = strtok_r(args, " ", &saveptr);
  char *extra = strtok_r(NULL, " ", &saveptr);
  if (subcmd == NULL || extra != NULL) {
    printf("Usage: info r | info w\n");
    return 0;
  }
  if (strcmp(subcmd, "r") == 0) {
    isa_reg_display();
  } else if (strcmp(subcmd, "w") == 0) {
    wp_display();
  } else {
    printf("Unknown info subcommand '%s' (expected 'r' or 'w')\n", subcmd);
  }
  return 0;
}

static int cmd_x(char *args) {
  if (args == NULL) {
    printf("Usage: x N EXPR\n");
    return 0;
  }
  char *saveptr = NULL;
  char *n_str = strtok_r(args, " ", &saveptr);
  if (n_str == NULL) {
    printf("Usage: x N EXPR\n");
    return 0;
  }
  errno = 0;
  char *endptr = NULL;
  long n = strtol(n_str, &endptr, 10);
  if (errno == ERANGE || endptr == n_str || *endptr != '\0' || n <= 0 || n > (long)(CONFIG_MSIZE / 4)) {
    printf("Invalid word count '%s' (expected positive integer within memory size)\n", n_str);
    return 0;
  }

  char *expr_str = saveptr;
  if (expr_str == NULL) {
    printf("Usage: x N EXPR\n");
    return 0;
  }
  while (*expr_str == ' ') expr_str++;
  if (*expr_str == '\0') {
    printf("Usage: x N EXPR\n");
    return 0;
  }

  bool ok = false;
  word_t base = expr(expr_str, &ok);
  if (!ok) {
    printf("Failed to evaluate address expression '%s'\n", expr_str);
    return 0;
  }

  for (long i = 0; i < n; i++) {
    paddr_t addr = (paddr_t)(base + (word_t)i * 4u);
    if (!in_pmem_range(addr, 4)) {
      printf("Address " FMT_PADDR " is out of physical memory bounds [" FMT_PADDR ", " FMT_PADDR "]\n",
             addr, PMEM_LEFT, PMEM_RIGHT);
      return 0;
    }
    word_t val = 0;
    if (!paddr_peek(addr, 4, &val)) {
      printf("Address " FMT_PADDR " is out of physical memory bounds [" FMT_PADDR ", " FMT_PADDR "]\n",
             addr, PMEM_LEFT, PMEM_RIGHT);
      return 0;
    }
    printf(FMT_PADDR ": " FMT_WORD "\n", addr, val);
  }
  return 0;
}

static int cmd_p(char *args) {
  if (args == NULL) {
    printf("Usage: p EXPR\n");
    return 0;
  }
  bool ok = false;
  word_t val = expr(args, &ok);
  if (!ok) {
    printf("Invalid expression: %s\n", args);
    return 0;
  }
  printf(FMT_WORD "  " FMT_DEC "\n", val, val);
  return 0;
}

static int cmd_w(char *args) {
  if (args == NULL) {
    printf("Usage: w EXPR\n");
    return 0;
  }
  while (*args == ' ') args++;
  if (*args == '\0') {
    printf("Usage: w EXPR\n");
    return 0;
  }

#ifndef CONFIG_WATCHPOINT
  printf("Warning: CONFIG_WATCHPOINT is disabled in menuconfig; watchpoint will not pause execution.\n");
#endif

  bool ok = false;
  word_t init_val = expr(args, &ok);
  if (!ok) {
    printf("Cannot set watchpoint on invalid expression: %s\n", args);
    return 0;
  }

  WP *wp = new_wp(args, init_val);
  if (wp != NULL) {
    printf("Watchpoint %d: %s (initial value = " FMT_WORD " / " FMT_DEC ")\n",
           wp->NO, wp->expr, wp->last_val, wp->last_val);
  }
  return 0;
}

static int cmd_d(char *args) {
  if (args == NULL) {
    printf("Usage: d N\n");
    return 0;
  }
  char *saveptr = NULL;
  char *no_str = strtok_r(args, " ", &saveptr);
  char *extra = strtok_r(NULL, " ", &saveptr);
  if (no_str == NULL || extra != NULL) {
    printf("Usage: d N\n");
    return 0;
  }
  errno = 0;
  char *endptr = NULL;
  long no = strtol(no_str, &endptr, 10);
  if (errno == ERANGE || endptr == no_str || *endptr != '\0' || no < 0 || no > INT_MAX) {
    printf("Invalid watchpoint number '%s'\n", no_str);
    return 0;
  }
  if (delete_wp((int)no)) {
    printf("Deleted watchpoint %ld\n", no);
  } else {
    printf("No watchpoint number %ld\n", no);
  }
  return 0;
}

static int cmd_help(char *args);

static struct {
  const char *name;
  const char *description;
  int (*handler) (char *);
} cmd_table [] = {
  { "help", "Display information about all supported commands", cmd_help },
  { "c", "Continue the execution of the program", cmd_c },
  { "q", "Exit NEMU", cmd_q },
  { "si", "Step N instructions exactly (default 1): si [N]", cmd_si },
  { "info", "Print program state: info r (registers) | info w (watchpoints)", cmd_info },
  { "x", "Scan guest memory: x N EXPR", cmd_x },
  { "p", "Evaluate expression: p EXPR", cmd_p },
  { "w", "Set a watchpoint: w EXPR", cmd_w },
  { "d", "Delete watchpoint N: d N", cmd_d },
};

#define NR_CMD ARRLEN(cmd_table)

static int cmd_help(char *args) {
  char *saveptr = NULL;
  char *arg = (args != NULL) ? strtok_r(args, " ", &saveptr) : NULL;
  int i;

  if (arg == NULL) {
    for (i = 0; i < NR_CMD; i ++) {
      printf("%s - %s\n", cmd_table[i].name, cmd_table[i].description);
    }
  }
  else {
    for (i = 0; i < NR_CMD; i ++) {
      if (strcmp(arg, cmd_table[i].name) == 0) {
        printf("%s - %s\n", cmd_table[i].name, cmd_table[i].description);
        return 0;
      }
    }
    printf("Unknown command '%s'\n", arg);
  }
  return 0;
}

void sdb_set_batch_mode() {
  is_batch_mode = true;
}

void sdb_mainloop() {
  if (is_batch_mode) {
    cmd_c(NULL);
    return;
  }

  for (char *str; (str = rl_gets()) != NULL; ) {
    char *str_end = str + strlen(str);
    char *saveptr = NULL;

    /* extract the first token as the command */
    char *cmd = strtok_r(str, " ", &saveptr);
    if (cmd == NULL) { continue; }

    /* treat the remaining string as the arguments,
     * which may need further parsing
     */
    char *args = cmd + strlen(cmd) + 1;
    if (args >= str_end) {
      args = NULL;
    }

#ifdef CONFIG_DEVICE
    extern void sdl_clear_event_queue();
    sdl_clear_event_queue();
#endif

    int i;
    for (i = 0; i < NR_CMD; i ++) {
      if (strcmp(cmd, cmd_table[i].name) == 0) {
        if (cmd_table[i].handler(args) < 0) { return; }
        break;
      }
    }

    if (i == NR_CMD) { printf("Unknown command '%s'\n", cmd); }
  }
}

void init_sdb() {
  /* Compile the regular expressions. */
  init_regex();

  /* Initialize the watchpoint pool. */
  init_wp_pool();
}
