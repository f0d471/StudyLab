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

#ifndef __SDB_H__
#define __SDB_H__

#include <common.h>
#include <memory/paddr.h>

#define FMT_DEC MUXDEF(CONFIG_ISA64, "%" PRIu64, "%" PRIu32)

static inline bool in_pmem_range(paddr_t addr, size_t len) {
  return len > 0 && in_pmem(addr) && (size_t)(PMEM_RIGHT - addr) >= len - 1;
}

word_t expr(char *e, bool *success);

typedef struct watchpoint {
  int NO;
  struct watchpoint *next;
  char expr[512];
  word_t last_val;
  uint64_t hit_count;
} WP;

WP* new_wp(const char *expr_str, word_t init_val);
void free_wp(WP *wp);
bool delete_wp(int no);
void wp_display(void);
bool wp_difftest_check(vaddr_t pc);

#endif
