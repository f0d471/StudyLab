# Parameterized NPC Build, Simulation, Lint, Synthesis & Test Rules (E5 / E6 / D6 / D8)
# Preserves all existing E4 targets untouched.

PROFILE     ?= e5-minirv
BUILD_ROOT  ?= build
NPC_DIR     := $(abspath $(CURDIR))
NPC_OUT     := $(BUILD_ROOT)/$(PROFILE)
NPC_RTL_DIR := $(NPC_OUT)/rtl
NPC_CORE_SV := $(NPC_RTL_DIR)/core/NpcCore.sv
NPC_SIM_SV  := $(NPC_RTL_DIR)/sim/SimTop.sv
NPC_OBJ_DIR := $(NPC_OUT)/obj_dir
NPC_SIM_BIN := $(NPC_OUT)/bin/npc-sim
MINIRV_EMU  := $(BUILD_ROOT)/minirv-emu

NPC_CHISEL  := chisel
NPC_SBT     ?= /workspace/cache/e4-tools/sbt-launch.jar
NPC_FIRTOOL_DIR ?= /workspace/cache/llvm-firtool/1.160.0/bin
CAPSTONE_SO ?= $(abspath $(NEMU_HOME)/tools/capstone/repo/libcapstone.so.5)

IMG         ?=
ELF         ?=
FST         ?=
LOG         ?=
REF_MODE    ?= none
REF_SO      ?=
SEED        ?= 1
TIMEOUT     ?= 50000000
EXTRA_ARGS  ?=

CHISEL_SRCS := $(wildcard $(NPC_CHISEL)/src/main/scala/npc/*.scala) \
               $(NPC_CHISEL)/build.sbt \
               $(NPC_CHISEL)/project/build.properties \
               $(NPC_CHISEL)/repositories

NPC_CPP_SRCS := csrc/npc/options.cpp csrc/npc/sdb.cpp csrc/npc/expr.cpp \
                csrc/npc/sim_main.cpp \
                csrc/npc/mem_device.cpp \
                csrc/npc/difftest_host.cpp \
                csrc/npc/trace_sdb.cpp

NPC_C_OBJS   := $(NPC_OUT)/obj_c/minirv_emu.o \
                $(NPC_OUT)/obj_c/elf_sym.o

NPC_CPP_HDRS := csrc/npc/sdb.hpp csrc/npc/sim_state.hpp \
                csrc/npc/mem_device.hpp \
                csrc/npc/difftest_host.hpp \
                csrc/npc/trace_sdb.hpp \
                emu/minirv_emu.h \
                ../nemu/src/utils/elf_sym.h

.PHONY: help rtl npc-lint npc-build npc-run npc-sim npc-emu check mutate synth npc-clean

help:
	@echo "NPC Targets (E5/E6/D6/D8, E4 targets e4-* preserved):"
	@echo "  make rtl       PROFILE=<e5-minirv|minirv-npc|riscv32e-npc> [BUILD_ROOT=build]"
	@echo "  make npc-lint  PROFILE=<...>"
	@echo "  make npc-build PROFILE=<...>"
	@echo "  make npc-emu   (standalone C minirvEMU)"
	@echo "  make npc-run   PROFILE=<...> IMG=<bin> [ELF=<elf>] [REF_MODE=none|minirv|nemu] [REF_SO=<so>] [FST=<fst>] [TIMEOUT=<cycles>] [SEED=<n>] [EXTRA_ARGS=...]"
	@echo "  make npc-sim   (alias of npc-run with tracer git_commit marker)"
	@echo "  make check     PROFILE=<...>"
	@echo "  make mutate"
	@echo "  make synth     PROFILE=<minirv-npc|riscv32e-npc>"

$(NPC_CORE_SV) $(NPC_SIM_SV) &: $(CHISEL_SRCS)
	@mkdir -p $(NPC_RTL_DIR)
	@test -f $(NPC_SBT) || { echo "Missing sbt-launch.jar at $(NPC_SBT)" >&2; exit 2; }
	@test -x $(NPC_FIRTOOL_DIR)/firtool || { echo "Missing firtool at $(NPC_FIRTOOL_DIR)/firtool" >&2; exit 2; }
	cd $(NPC_CHISEL) && \
		PATH="$(NPC_FIRTOOL_DIR):$$PATH" \
		COURSIER_REPOSITORIES=https://repo.maven.apache.org/maven2 \
		java -XX:ActiveProcessorCount=2 -Xmx1400m \
			-Dsbt.repository.config=$(abspath $(NPC_CHISEL)/repositories) \
			-Dsbt.override.build.repos=true -Dsbt.log.noformat=true \
			-jar $(abspath $(NPC_SBT)) \
			"runMain npc.Generate $(PROFILE) $(abspath $(NPC_RTL_DIR))"
	@test -s $(NPC_CORE_SV) && test -s $(NPC_SIM_SV)

rtl: $(NPC_CORE_SV) $(NPC_SIM_SV)

npc-lint: $(NPC_CORE_SV) $(NPC_SIM_SV) vsrc/dpi/SimMemBridge.sv
	verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -y $(NPC_RTL_DIR)/core --top-module NpcCore $(NPC_CORE_SV)
	verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
		-y $(NPC_RTL_DIR)/sim --top-module SimTop $(NPC_SIM_SV) vsrc/dpi/SimMemBridge.sv

$(MINIRV_EMU): emu/minirv_emu.c emu/minirv_emu.h emu/minirv_emu_main.c
	@mkdir -p $(@D)
	gcc -std=c11 -O2 -Wall -Wextra -Werror -o $@ emu/minirv_emu.c emu/minirv_emu_main.c

npc-emu: $(MINIRV_EMU)

$(NPC_OUT)/obj_c/minirv_emu.o: emu/minirv_emu.c emu/minirv_emu.h
	@mkdir -p $(@D)
	gcc -std=c11 -O2 -Wall -Wextra -Werror -c -o $@ $<

$(NPC_OUT)/obj_c/elf_sym.o: ../nemu/src/utils/elf_sym.c ../nemu/src/utils/elf_sym.h
	@mkdir -p $(@D)
	gcc -std=c11 -O2 -Wall -Wextra -Werror -c -o $@ $<

$(NPC_SIM_BIN): $(NPC_SIM_SV) vsrc/dpi/SimMemBridge.sv $(NPC_CPP_SRCS) $(NPC_C_OBJS) $(NPC_CPP_HDRS) npc.mk
	@mkdir -p $(@D) $(NPC_OBJ_DIR)
	verilator --cc --exe --build -j 2 --trace-fst \
		-Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
		--top-module SimTop --Mdir $(NPC_OBJ_DIR) -o $(abspath $@) \
		-y $(abspath $(NPC_RTL_DIR)/sim) \
		-CFLAGS "-std=c++17 -O2 -Wall -Wextra -I$(NPC_DIR)/csrc/npc -I$(abspath $(NEMU_HOME)/tools/capstone/repo/include)" \
		-LDFLAGS "$(abspath $(NPC_C_OBJS)) -ldl" \
		$(abspath $(NPC_SIM_SV)) \
		$(abspath vsrc/dpi/SimMemBridge.sv) \
		$(abspath $(NPC_CPP_SRCS))

npc-build: $(NPC_SIM_BIN) $(MINIRV_EMU)

NPC_RUN_CMD = $(NPC_SIM_BIN) --profile=$(PROFILE) --img=$(IMG) --max-cycles=$(TIMEOUT) --seed=$(SEED) \
	--capstone=$(CAPSTONE_SO) \
	$(if $(ELF),--elf=$(ELF)) \
	$(if $(FST),--fst=$(FST)) \
	$(if $(LOG),--log=$(LOG)) \
	$(if $(filter-out none,$(REF_MODE)),--ref-mode=$(REF_MODE)) \
	$(if $(REF_SO),--ref-so=$(REF_SO)) \
	$(EXTRA_ARGS)

npc-run: $(NPC_SIM_BIN)
	@test -n "$(IMG)" || { echo "ERROR: IMG=<path> is required" >&2; exit 2; }
	$(NPC_RUN_CMD)

npc-sim: $(NPC_SIM_BIN)
	$(call git_commit, "sim RTL")
	@test -n "$(IMG)" || { echo "ERROR: IMG=<path> is required" >&2; exit 2; }
	$(NPC_RUN_CMD)

check: npc-build
ifeq ($(PROFILE),e5-minirv)
	@bash tests/check-e5.sh
else ifeq ($(PROFILE),minirv-npc)
	@bash tests/check-e6.sh
else ifeq ($(PROFILE),riscv32e-npc)
	@bash tests/check-d8-phase-a.sh && bash tests/check-d8.sh
else
	@echo "ERROR: unknown PROFILE=$(PROFILE)" >&2; exit 2
endif

mutate:
	@bash tests/mutate-npc.sh

synth: rtl
	@bash synth/run-synth.sh $(PROFILE)

npc-clean:
	rm -rf $(BUILD_ROOT)
