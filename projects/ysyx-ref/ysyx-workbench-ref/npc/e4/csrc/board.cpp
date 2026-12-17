#include <SDL.h>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <nvboard.h>
#include <stdexcept>
#include <string>
#include <string_view>

#define E4_STRING_IMPL(x) #x
#define E4_STRING(x) E4_STRING_IMPL(x)
#include E4_STRING(E4_MODEL.h)

#ifdef TEST_E4Cpu
#include "semu.h"
#endif

using Model = E4_MODEL;
void nvboard_bind_all_pins(Model* dut);

static void expect(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

#if defined(TEST_E4Shift) || defined(TEST_E4Keyboard) || defined(TEST_E4Vga) || defined(TEST_E4Cpu)
static void tick(Model& model) {
    model.clock = 0;
    model.eval();
    model.clock = 1;
    model.eval();
}

static void reset(Model& model) {
#ifdef TEST_E4Keyboard
    model.ps2_clk = 1;
    model.ps2_data = 1;
#elif defined(TEST_E4Shift)
    model.step = 0;
#elif defined(TEST_E4Cpu)
    model.test_fault = 0;
#endif
    model.reset = 1;
    tick(model);
    model.reset = 0;
}
#else
static void tick(Model& model) { model.eval(); }
static void reset(Model& model) { model.eval(); }
#endif

struct Options {
    bool check = false;
    bool preview = false;
    bool gprOnly = false;
    unsigned fault = 0;
};

static Options parse(int argc, char** argv) {
    Options options;
    for (int i = 1; i < argc; ++i) {
        const std::string_view argument(argv[i]);
        if (argument == "--check") options.check = true;
        else if (argument == "--preview") options.preview = true;
#ifdef TEST_E4Cpu
        else if (argument == "--gpr-only") options.gprOnly = true;
        else if (argument == "--fault=rd") options.fault = 1;
        else if (argument == "--fault=pc") options.fault = 2;
#endif
        else throw std::runtime_error("Unknown E4 option: " + std::string(argument));
    }
    expect(!(options.check && options.preview), "Choose either --check or --preview");
    expect(options.check || (!options.gprOnly && options.fault == 0),
           "Fault and comparison options require --check");
    expect(!options.gprOnly || options.fault == 2, "--gpr-only demonstrates the PC fault");
    return options;
}

#if defined(TEST_E4Encoder)
static void checks(Model& model, const Options&) {
    for (unsigned enabled = 0; enabled < 2; ++enabled) {
        for (unsigned value = 0; value < 256; ++value) {
            model.enable = enabled;
            model.input_bits = value;
            model.decode_sel = value % 8;
            tick(model);
            unsigned high = 0;
            for (unsigned index = 0; index < 8; ++index)
                if (value & (1u << index)) high = index;
            const unsigned wanted = enabled && value ? 16 + high : 0;
            const unsigned decoded = enabled ? 1u << (value % 8) : 0;
            expect(model.result == wanted && model.decoded == decoded, "encoder/decoder mismatch");
        }
    }
    model.input_bits = 0x0e;
    model.enable = 1;
    tick(model);
    expect(model.result == 0x13 && model.seg0 == 0x0d, "priority digit 3 was not displayed");
    std::puts("Encoder: 512 input/enable cases, priority and eight decoder lines pass");
}
static void preview(Model& model) {
    model.input_bits = 0x0e;
    model.enable = 1;
    model.decode_sel = 3;
}
#elif defined(TEST_E4Alu)
static int signed4(unsigned value) {
    return value < 8 ? static_cast<int>(value) : static_cast<int>(value) - 16;
}
static void checks(Model& model, const Options&) {
    for (unsigned a = 0; a < 16; ++a) {
        for (unsigned b = 0; b < 16; ++b) {
            for (unsigned op = 0; op < 8; ++op) {
                unsigned result = 0;
                bool carry = false;
                bool overflow = false;
                if (op <= 1) {
                    int signedResult = op ? signed4(a) - signed4(b) : signed4(a) + signed4(b);
                    overflow = signedResult < -8 || signedResult > 7;
                    carry = op ? a >= b : (a + b >= 16);
                    result = static_cast<unsigned>(signedResult) & 15;
                } else {
                    switch (op) {
                    case 2: result = 15 - a; break;
                    case 3: result = a & b; break;
                    case 4: result = a | b; break;
                    case 5: result = a ^ b; break;
                    case 6: result = signed4(a) < signed4(b); break;
                    case 7: result = a == b; break;
                    }
                }
                model.a = a;
                model.b = b;
                model.op = op;
                tick(model);
                const unsigned wanted = result | ((result == 0) << 4) | (overflow << 5) | (carry << 6);
                expect(model.flags_result == wanted, "ALU arithmetic, flags or comparison mismatch");
            }
        }
    }
    std::puts("ALU: all 2048 cases pass, including signed overflow and subtraction carry");
}
static void preview(Model& model) {
    model.a = 7;
    model.b = 3;
    model.op = 0;
}
#elif defined(TEST_E4Shift)
static void pulse(Model& model) {
    model.step = 0;
    tick(model);
    model.step = 1;
    tick(model);
    model.step = 0;
    tick(model);
}
static void checks(Model& model, const Options&) {
    for (unsigned value = 0; value < 256; ++value) {
        for (unsigned shift = 0; shift < 8; ++shift) {
            for (unsigned control = 0; control < 4; ++control) {
                model.data = value;
                model.amount = shift;
                model.left = control / 2;
                model.arithmetic = control % 2;
                tick(model);
                const unsigned padding = (control == 1 && value >= 128) ? 255u << (8 - shift) : 0;
                const unsigned wanted = (control >= 2 ? value << shift : (value >> shift) | padding) & 255;
                expect(model.barrel == wanted, "barrel-shifter mismatch");
            }
        }
    }
    const unsigned wanted[] = {0x00, 0x91, 0x48, 0x22, 0xc8, 0xc8, 0xc8, 0x23};
    for (unsigned mode = 0; mode < 8; ++mode) {
        model.data = 0x91;
        model.mode = 1;
        pulse(model);
        model.mode = mode;
        pulse(model);
        expect(model.shifted == wanted[mode], "shift register mode mismatch");
    }
    reset(model);
    std::array<bool, 256> seen{};
    for (unsigned i = 0; i < 255; ++i) {
        const unsigned pattern = model.random;
        expect(pattern != 0 && !seen[pattern], "LFSR repeated before 255 steps or reached zero");
        seen[pattern] = true;
        const unsigned high = ((pattern >> 4) ^ (pattern >> 3) ^ (pattern >> 2) ^ pattern) & 1;
        pulse(model);
        expect(model.random == (pattern / 2 + 128 * high), "LFSR feedback mismatch");
    }
    expect(model.random == 1, "LFSR does not return to its seed");
    model.mode = 0;
    model.step = 1;
    tick(model);
    const unsigned first = model.random;
    tick(model);
    tick(model);
    expect(model.random == first, "held button advanced the LFSR twice");
    std::puts("Shift: all 8192 barrel cases, 8 register modes, 255 LFSR states and held-button behavior pass");
}
static void preview(Model& model) {
    model.data = 0x91;
    model.mode = 1;
    model.amount = 2;
    model.left = 1;
    pulse(model);
}
#elif defined(TEST_E4Keyboard)
static void queueAKey(Uint32 type) {
    SDL_Event event{};
    event.type = type;
    event.key.state = type == SDL_KEYDOWN ? SDL_PRESSED : SDL_RELEASED;
    event.key.keysym.scancode = SDL_SCANCODE_A;
    event.key.keysym.sym = SDLK_a;
    expect(SDL_PushEvent(&event) == 1, "could not queue NVBoard keyboard event");
}
static void waitForBoardKey(Model& model, bool pressed) {
    const auto deadline = SDL_GetTicks64() + 1500;
    while (SDL_GetTicks64() < deadline && bool(model.pressed) != pressed) {
        nvboard_update();
        tick(model);
    }
    expect(bool(model.pressed) == pressed, "NVBoard did not transmit the PS/2 key event");
}
static void frame(Model& model, unsigned code, bool badParity = false) {
    const unsigned parity = 1 ^ __builtin_parity(code) ^ badParity;
    const unsigned bits = (1u << 10) | (parity << 9) | (code << 1);
    for (unsigned bit = 0; bit < 11; ++bit) {
        model.ps2_data = (bits >> bit) & 1;
        for (unsigned clock : {1u, 0u, 1u}) {
            model.ps2_clk = clock;
            for (int i = 0; i < 4; ++i) tick(model);
        }
    }
}
static void checks(Model& model, const Options&) {
    frame(model, 0x1c, true);
    expect(!model.pressed && !model.count_bcd, "parity error accepted");
    const unsigned letters[] = {
        0x1c, 0x32, 0x21, 0x23, 0x24, 0x2b, 0x34, 0x33, 0x43, 0x3b, 0x42, 0x4b, 0x3a,
        0x31, 0x44, 0x4d, 0x15, 0x2d, 0x1b, 0x2c, 0x3c, 0x2a, 0x1d, 0x22, 0x35, 0x1a
    };
    const unsigned digits[] = {0x45, 0x16, 0x1e, 0x26, 0x25, 0x2e, 0x36, 0x3d, 0x3e, 0x46};
    const unsigned hex[] = {0xfc, 0x60, 0xda, 0xf2, 0x66, 0xb6, 0xbe, 0xe0,
                            0xfe, 0xf6, 0xee, 0x3e, 0x9c, 0x7a, 0x9e, 0x8e};
    for (unsigned index = 0; index < 105; ++index) {
        const unsigned key = index % 36;
        const unsigned scan = key < 26 ? letters[key] : digits[key - 26];
        const unsigned ascii = key < 26 ? 'a' + key : '0' + (key - 26);
        frame(model, scan);
        frame(model, scan);
        const unsigned count = (index + 1) % 100;
        expect(model.pressed && model.scan_code == scan && model.ascii == ascii,
               "PS/2 make or ASCII mismatch");
        expect(model.count_bcd == ((count / 10) * 16 + count % 10),
               "PS/2 key count, repeated make or decimal wrap mismatch");
        expect(model.seg0 == (255 ^ hex[scan % 16]) && model.seg1 == (255 ^ hex[scan / 16]) &&
               model.seg2 == (255 ^ hex[ascii % 16]) && model.seg3 == (255 ^ hex[ascii / 16]) &&
               model.seg4 == (255 ^ hex[count % 10]) && model.seg5 == (255 ^ hex[count / 10]),
               "PS/2 seven-segment readout mismatch");
        frame(model, 0xf0);
        frame(model, scan);
        expect(!model.pressed && (model.seg0 & model.seg1 & model.seg2 & model.seg3) == 255,
               "PS/2 break failed to blank the low four digits");
    }
    reset(model);
    queueAKey(SDL_KEYDOWN);
    waitForBoardKey(model, true);
    expect(model.scan_code == 0x1c && model.ascii == 'a' && model.count_bcd == 1,
           "NVBoard event-to-PS/2 input mismatch");
    queueAKey(SDL_KEYUP);
    waitForBoardKey(model, false);
    expect(model.count_bcd == 1, "NVBoard release changed the press count");
    std::puts("Keyboard: 36 mappings, parity, repeat/release, display, wrap and NVBoard event path pass");
}
static void preview(Model&) {}
#elif defined(TEST_E4Vga)
static void checks(Model& model, const Options&) {
    std::ifstream ppm("obj_dir/e4/image.ppm", std::ios::binary);
    std::string type;
    int width, height, max;
    expect(static_cast<bool>(ppm >> type >> width >> height >> max)
           && type == "P6" && width == 640 && height == 480 && max == 255 && ppm.get() == '\n',
           "invalid reference PPM image");

    for (unsigned y = 0; y < 525; ++y) {
        for (unsigned x = 0; x < 800; ++x) {
            tick(model);
            const bool active = x < 640 && y < 480;
            expect(model.active == active && model.hsync == !(x >= 656 && x < 752) &&
                   model.vsync == !(y >= 490 && y < 492), "VGA raster timing mismatch");
            const int red = active ? ppm.get() : 0;
            const int green = active ? ppm.get() : 0;
            const int blue = active ? ppm.get() : 0;
            if (model.red != (red & 240) || model.green != (green & 240) ||
                model.blue != (blue & 240)) {
                std::fprintf(stderr, "VGA image mismatch at (%u,%u)\n", x, y);
                throw std::runtime_error("VGA raster differs from input image");
            }
        }
    }
    expect(ppm.get() == EOF, "reference image length mismatch");
    tick(model);
    expect(model.active && model.hsync && model.vsync && model.red == 48 && model.green == 208,
           "VGA did not wrap to the first pixel");
    std::puts("VGA: one 800x525 raster, all 307200 active pixels, sync and wrap pass");
}
static void preview(Model&) {}
#elif defined(TEST_E4Cpu)
static bool difference(Model& model, const semu& reference, unsigned step,
                       unsigned oldPc, unsigned instruction, bool comparePc) {
    bool changed = comparePc && model.pc != reference.pc;
    for (unsigned i = 0; i < 4; ++i)
        changed |= ((model.regs >> (i * 8)) & 255) != reference.r[i];
    changed |= model.led != reference.led;
    if (!changed) return false;

    std::fprintf(stderr, "DIFF step=%u pc-before=%02x opcode=%02x\n", step, oldPc, instruction);
    if (model.pc != reference.pc)
        std::fprintf(stderr, "  PC: RTL=%02x REF=%02x\n", unsigned(model.pc), reference.pc);
    for (unsigned i = 0; i < 4; ++i) {
        const unsigned actual = (model.regs >> (i * 8)) & 255;
        if (actual != reference.r[i])
            std::fprintf(stderr, "  GPR r%u: RTL=%02x REF=%02x\n", i, actual, reference.r[i]);
    }
    if (model.led != reference.led)
        std::fprintf(stderr, "  LED: RTL=%02x REF=%02x\n", unsigned(model.led), reference.led);
    return true;
}
static void checks(Model& model, const Options& options) {
    uint8_t rom[SEMU_ROM_SIZE];
    expect(semu_load("e4/rom/sum.hex", rom), "could not load sISA ROM for reference");
    semu reference{};
    model.switches = 0;
    model.test_fault = options.fault;
    const unsigned steps = options.gprOnly ? 9 : SEMU_SUM_CYCLES;
    for (unsigned step = 0; step < steps; ++step) {
        const unsigned oldPc = reference.pc;
        const unsigned instruction = rom[oldPc];
        expect(model.instruction == instruction, "RTL fetched different ROM contents");
        tick(model);
        semu_step(&reference, rom);
        if (difference(model, reference, step + 1, oldPc, instruction, !options.gprOnly))
            throw std::runtime_error("sCPU and sEMU differ");
    }

    if (options.gprOnly) {
        expect(model.pc != reference.pc, "PC injection did not change the branch target");
        std::puts("GPR-only comparison missed the injected branch error at step 9");
        return;
    }
    expect(options.fault == 0, "a DUT fault escaped DiffTest");
    expect(reference.pc == 10 && reference.r[2] == 55 && model.led == 55,
           "sum program did not finish with the expected PC, accumulator and LED");
    std::printf("sCPU and sEMU agree for %u steps: PC=%02x R2=%u LED=%u\n",
                steps, reference.pc, reference.r[2], unsigned(model.led));
}
static void preview(Model&) {}
#endif

int main(int argc, char** argv) {
    try {
        const auto options = parse(argc, argv);
        Model model;
        reset(model);
        nvboard_bind_all_pins(&model);
        nvboard_init();
        if (options.check) {
            nvboard_update();
            checks(model, options);
            model.final();
            nvboard_quit();
            return 0;
        }
        if (options.preview) preview(model);
        std::puts("NVBoard E4 ready");
        std::fflush(stdout);
#ifdef TEST_E4Cpu
        for (unsigned cycle = 0; cycle < SEMU_SUM_CYCLES; ++cycle) {
            nvboard_update();
            tick(model);
        }
        std::printf("LED=%u after %u cycles\n", unsigned(model.led), SEMU_SUM_CYCLES);
        std::fflush(stdout);
#endif
#ifdef TEST_E4Keyboard
        unsigned lastKey = 0;
        unsigned demoPhase = 0;
        const auto demoStart = SDL_GetTicks64();
#endif
        for (;;) {
            nvboard_update();
#ifndef TEST_E4Cpu
            tick(model);
#endif
#ifdef TEST_E4Keyboard
            if (options.preview && demoPhase < 2 &&
                SDL_GetTicks64() - demoStart >= (demoPhase == 0 ? 1600 : 3400)) {
                queueAKey(demoPhase == 0 ? SDL_KEYDOWN : SDL_KEYUP);
                ++demoPhase;
            }
            if (model.scan_code != lastKey) {
                lastKey = model.scan_code;
                std::printf("PS/2 %s scan=%02x ascii=%02x count=%02x\n",
                            model.pressed ? "press" : "release", lastKey,
                            unsigned(model.ascii), unsigned(model.count_bcd));
                std::fflush(stdout);
            }
#elif !defined(TEST_E4Vga)
            SDL_Delay(2);
#endif
        }
    } catch (const std::exception& error) {
        std::fprintf(stderr, "E4 check failed: %s\n", error.what());
        return 1;
    }
}
