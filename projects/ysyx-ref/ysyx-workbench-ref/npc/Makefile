all:
	@echo "Write this Makefile by your self."

sim:
	$(call git_commit, "sim RTL") # DO NOT REMOVE THIS LINE!!!
	verilator --cc --exe --build -j 2 --trace-fst vsrc/top.v csrc/main.cpp
	./obj_dir/Vtop

BOARD_DIR := obj_dir/board
BOARD_TOPS := top light
BOARD_BINS := $(foreach top,$(BOARD_TOPS),$(BOARD_DIR)/$(top)/run)
BOARD_BINDS := $(foreach top,$(BOARD_TOPS),$(BOARD_DIR)/$(top)/auto_bind.cpp)
BOARD_RTL_top := vsrc/top.v
BOARD_RTL_light := vsrc/light.v vsrc/Reg.v vsrc/MuxKey.v

.PHONY: lint
lint:
	verilator --lint-only -Wall --top-module top $(BOARD_RTL_top)
	verilator --lint-only -Wall --top-module light $(BOARD_RTL_light)

.PHONY: board-build board-switch board-light
board-build: $(BOARD_BINS)

board-switch: $(BOARD_DIR)/top/run
	$(call git_commit, "sim RTL")
	./$<

board-light: $(BOARD_DIR)/light/run
	$(call git_commit, "sim RTL")
	./$<

# Only board targets need SDL and the NVBoard library.
ifneq ($(filter board-% e4-sim e4-build e4-check,$(MAKECMDGOALS)),)
include $(NVBOARD_HOME)/scripts/nvboard.mk

BOARD_CFLAGS := $(addprefix -I,$(INC_PATH)) $(shell sdl2-config --cflags)

$(BOARD_BINDS): $(BOARD_DIR)/%/auto_bind.cpp: constr/%.nxdc $(NVBOARD_HOME)/scripts/auto_pin_bind.py $(NVBOARD_HOME)/board/N4
	@mkdir -p $(@D)
	python3 $(NVBOARD_HOME)/scripts/auto_pin_bind.py $< $@.tmp
	mv $@.tmp $@

.SECONDEXPANSION:
$(BOARD_BINS): $(BOARD_DIR)/%/run: $$(BOARD_RTL_$$*) csrc/board_%.cpp $(BOARD_DIR)/%/auto_bind.cpp $(NVBOARD_ARCHIVE) Makefile
	verilator --cc --exe --build -j 2 --top-module $* \
		--Mdir $(@D) -o run -CFLAGS "$(BOARD_CFLAGS)" -LDFLAGS "$(NVBOARD_ARCHIVE) $(LDFLAGS)" \
		$(abspath $(filter-out Makefile $(NVBOARD_ARCHIVE),$^))
endif

include e4/e4.mk
include npc.mk
include ../Makefile
