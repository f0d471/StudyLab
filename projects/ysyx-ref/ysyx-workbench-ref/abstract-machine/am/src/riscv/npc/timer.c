#include <am.h>
#include <stdint.h>

#define RTC_LO_ADDR 0x20000000u
#define RTC_HI_ADDR 0x20000004u

void __am_timer_init() {
}

void __am_timer_uptime(AM_TIMER_UPTIME_T *uptime) {
  uint32_t hi1, lo, hi2;
  do {
    hi1 = *(volatile uint32_t *)RTC_HI_ADDR;
    lo  = *(volatile uint32_t *)RTC_LO_ADDR;
    hi2 = *(volatile uint32_t *)RTC_HI_ADDR;
  } while (hi1 != hi2);
  uptime->us = ((uint64_t)hi1 << 32) | (uint64_t)lo;
}

void __am_timer_rtc(AM_TIMER_RTC_T *rtc) {
  rtc->second = 0;
  rtc->minute = 0;
  rtc->hour   = 0;
  rtc->day    = 0;
  rtc->month  = 0;
  rtc->year   = 1900;
}
