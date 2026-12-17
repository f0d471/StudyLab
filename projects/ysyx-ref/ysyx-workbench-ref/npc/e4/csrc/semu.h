#ifndef E4_SEMU_H
#define E4_SEMU_H
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

enum { SEMU_ROM_SIZE = 256, SEMU_SUM_CYCLES = 48 };
struct semu {
    uint8_t pc;
    uint8_t r[4];
    uint8_t switches;
    uint8_t led;
    uint8_t hex;
};

bool semu_load(const char *path, uint8_t rom[SEMU_ROM_SIZE]);
void semu_step(struct semu *cpu, const uint8_t rom[SEMU_ROM_SIZE]);

#ifdef __cplusplus
}
#endif
#endif
