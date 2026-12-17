#include "semu.h"
#include <stdio.h>

int main(int argc, char **argv) {
    const char *program = argc == 2 ? argv[1] : "e4/rom/sum.hex";
    uint8_t rom[SEMU_ROM_SIZE];
    if (argc > 2 || !semu_load(program, rom)) {
        fprintf(stderr, "Cannot load sISA image: %s\n", program);
        return 2;
    }
    struct semu cpu = {0};
    for (unsigned step = 0; step < SEMU_SUM_CYCLES; ++step) {
        semu_step(&cpu, rom);
    }
    printf("sEMU: pc=%02x r0=%u r1=%u r2=%u r3=%u LED=%u after %u instructions\n",
           cpu.pc, cpu.r[0], cpu.r[1], cpu.r[2], cpu.r[3], cpu.led, SEMU_SUM_CYCLES);
    return cpu.pc == 10 && cpu.r[2] == 55 && cpu.led == 55 ? 0 : 1;
}
