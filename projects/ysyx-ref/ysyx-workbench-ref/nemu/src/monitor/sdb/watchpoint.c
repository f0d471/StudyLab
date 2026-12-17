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

#include "sdb.h"

#define NR_WP 32

static WP wp_pool[NR_WP] = {};
static WP *head = NULL, *free_ = NULL;

void init_wp_pool() {
  for (int i = 0; i < NR_WP; i++) {
    wp_pool[i].NO = i;
    wp_pool[i].next = (i == NR_WP - 1 ? NULL : &wp_pool[i + 1]);
    wp_pool[i].expr[0] = '\0';
    wp_pool[i].last_val = 0;
    wp_pool[i].hit_count = 0;
  }

  head = NULL;
  free_ = wp_pool;
}

WP* new_wp(const char *expr_str, word_t init_val) {
  if (expr_str == NULL || strlen(expr_str) >= sizeof(wp_pool[0].expr)) {
    printf("Watchpoint expression too long (limit %zu bytes)\n", sizeof(wp_pool[0].expr) - 1);
    return NULL;
  }
  if (free_ == NULL) {
    printf("Watchpoint pool exhausted (max %d)\n", NR_WP);
    return NULL;
  }

  WP *wp = free_;
  free_ = free_->next;

  snprintf(wp->expr, sizeof(wp->expr), "%s", expr_str);
  wp->last_val = init_val;
  wp->hit_count = 0;
  wp->next = NULL;

  /* Append to tail of active list so watchpoints stay ordered by creation. */
  if (head == NULL) {
    head = wp;
  } else {
    WP *cur = head;
    while (cur->next != NULL) {
      cur = cur->next;
    }
    cur->next = wp;
  }

  return wp;
}

void free_wp(WP *wp) {
  if (wp == NULL) {
    return;
  }

  if (head == wp) {
    head = wp->next;
  } else {
    WP *prev = head;
    while (prev != NULL && prev->next != wp) {
      prev = prev->next;
    }
    if (prev == NULL) {
      return;
    }
    prev->next = wp->next;
  }

  wp->expr[0] = '\0';
  wp->next = free_;
  free_ = wp;
}

bool delete_wp(int no) {
  for (WP *cur = head; cur != NULL; cur = cur->next) {
    if (cur->NO == no) {
      free_wp(cur);
      return true;
    }
  }
  return false;
}

void wp_display(void) {
  if (head == NULL) {
    printf("No watchpoints.\n");
    return;
  }

  printf("%-4s  %-10s  %-12s  %s\n", "Num", "Value(Hex)", "Hits", "What");
  for (WP *cur = head; cur != NULL; cur = cur->next) {
    printf("%-4d  " FMT_WORD "  %-12" PRIu64 "  %s\n",
           cur->NO, cur->last_val, cur->hit_count, cur->expr);
  }
}

bool wp_difftest_check(vaddr_t pc) {
  bool triggered = false;
  for (WP *cur = head; cur != NULL; cur = cur->next) {
    bool ok = false;
    word_t val = expr(cur->expr, &ok);
    if (!ok) {
      continue;
    }
    if (val != cur->last_val) {
      cur->hit_count++;
      printf("Watchpoint %d triggered at pc = " FMT_WORD ": %s\n", cur->NO, pc, cur->expr);
      printf("  Old value = " FMT_WORD " (" FMT_DEC ")\n", cur->last_val, cur->last_val);
      printf("  New value = " FMT_WORD " (" FMT_DEC ")\n", val, val);
      cur->last_val = val;
      triggered = true;
    }
  }
  return triggered;
}
