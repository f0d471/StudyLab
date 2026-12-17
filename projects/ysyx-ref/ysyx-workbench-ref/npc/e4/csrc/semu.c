#include "semu.h"
#include <stdio.h>
#include <string.h>

bool semu_load(const char *path, uint8_t rom[SEMU_ROM_SIZE]) {
    FILE *file = fopen(path, "r");
    if (!file) return false;

    memset(rom, 0, SEMU_ROM_SIZE);
    unsigned int byte;
    unsigned int size = 0;
    int status;
    while ((status = fscanf(file, "%x", &byte)) == 1) {
        if (size == SEMU_ROM_SIZE || byte > UINT8_MAX) {
            fclose(file);
            return false;
        }
        rom[size++] = byte;
    }
    bool ok = size != 0 && status == EOF && !ferror(file);
    fclose(file);
    return ok;
}

void semu_step(struct semu *cpu, const uint8_t rom[SEMU_ROM_SIZE]) {
    uint8_t instruction = rom[cpu->pc];
    unsigned int rd = instruction / 16 % 4;
    unsigned int rs1 = instruction / 4 % 4;
    unsigned int rs2 = instruction % 4;
    uint8_t next = cpu->pc + 1;
    unsigned int device = instruction % 8;

    switch (instruction / 64) {
    case 0:
        cpu->r[rd] = cpu->r[rs1] + cpu->r[rs2];
        break;
    case 1:
        if (instruction & 8) {
            if (device == 0) cpu->led = cpu->r[rd];
            if (device == 1) cpu->hex = cpu->r[rd];
        } else {
            cpu->r[rd] = device == 0 ? cpu->switches : 0;
        }
        break;
    case 2:
        cpu->r[rd] = rs2 << (2 * rs1);
        break;
    case 3:
        if (cpu->r[0] != cpu->r[rs2]) {
            int offset = (instruction / 4) % 16;
            if (offset >= 8) offset -= 16;
            next = cpu->pc + offset;
        }
        break;
    }
    cpu->pc = next;
}
