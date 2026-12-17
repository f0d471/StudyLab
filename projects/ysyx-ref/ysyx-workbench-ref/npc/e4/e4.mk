E4_DIR := obj_dir/e4
E4_RTL := $(E4_DIR)/rtl
E4_CHISEL := e4/chisel
E4_TOPS := E4Encoder E4Alu E4Shift E4Keyboard E4Vga E4Cpu
E4_VGA_MEMORY := $(E4_RTL)/picture_307200x12.sv
E4_RTL_FILES := $(addsuffix .sv,$(addprefix $(E4_RTL)/,$(E4_TOPS))) $(E4_VGA_MEMORY)
E4_IMAGE := $(E4_DIR)/image.ppm $(E4_DIR)/image.hex $(E4_DIR)/image.mif
E4_APP_LIST := $(foreach model,$(E4_TOPS),$(E4_DIR)/$(model)/run)
E4_BIND_LIST := $(foreach model,$(E4_TOPS),$(E4_DIR)/$(model)/auto_bind.cpp)
E4_SBT ?= /workspace/cache/e4-tools/sbt-launch.jar
E4_LOGISIM ?= /workspace/cache/e4-tools/logisim.jar
E4_REF := $(E4_DIR)/semu.o
E4_ROM := e4/rom/sum.hex
TOP ?= E4Cpu

.PHONY: e4-rtl e4-sim e4-build e4-check e4-semu e4-tools e4-logisim
e4-tools: $(E4_SBT) $(E4_LOGISIM)

$(E4_SBT):
	@mkdir -p $(@D)
	curl -fsSL --retry 2 https://repo.maven.apache.org/maven2/org/scala-sbt/sbt-launch/1.11.7/sbt-launch-1.11.7.jar -o $@.tmp
	mv $@.tmp $@

$(E4_LOGISIM):
	@mkdir -p $(@D)
	curl -fsSL --retry 2 https://github.com/logisim-evolution/logisim-evolution/releases/download/v3.8.0/logisim-evolution-3.8.0-all.jar -o $@.tmp
	mv $@.tmp $@

e4-logisim: $(E4_LOGISIM) e4/logisim/scpu.circ
	@mkdir -p $(E4_DIR)
	timeout 20s java -Djava.awt.headless=true -jar $(E4_LOGISIM) e4/logisim/scpu.circ -tty table > $(E4_DIR)/logisim.log
	awk 'NF==4 { final=$$1 $$2 $$3 $$4 } END { if (final!="0000011100110111") exit 1; print "Logisim F5: PC=7, R2=55" }' $(E4_DIR)/logisim.log

e4-rtl: $(E4_RTL_FILES)

$(E4_RTL_FILES) &: $(wildcard $(E4_CHISEL)/src/main/scala/*.scala) $(E4_CHISEL)/build.sbt $(E4_CHISEL)/project/build.properties $(E4_CHISEL)/repositories $(E4_ROM) $(E4_SBT)
	@mkdir -p $(E4_RTL)
	cd $(E4_CHISEL) && COURSIER_REPOSITORIES=https://repo.maven.apache.org/maven2 \
		java -XX:ActiveProcessorCount=2 -Xmx1400m -Dsbt.repository.config=$(abspath $(E4_CHISEL)/repositories) \
		-Dsbt.override.build.repos=true -Dsbt.log.noformat=true -jar $(abspath $(E4_SBT)) \
		"runMain Generate $(abspath $(E4_RTL)) $(abspath $(E4_ROM))"
	@for file in $(E4_RTL_FILES); do test -s "$$file" || { echo "Missing generated RTL: $$file" >&2; exit 1; }; done

$(E4_REF): e4/csrc/semu.c e4/csrc/semu.h
	@mkdir -p $(@D)
	$(CC) -std=c11 -O2 -Wall -Wextra -Werror -c $< -o $@

$(E4_DIR)/semu: e4/csrc/semu_main.c $(E4_REF) e4/csrc/semu.h
	$(CC) -std=c11 -O2 -Wall -Wextra -Werror $< $(E4_REF) -o $@

e4-semu: $(E4_DIR)/semu
	./$< $(E4_ROM)

$(E4_IMAGE) &: e4/image.py
	@mkdir -p $(E4_DIR)
	python3 $< $(E4_DIR)/image.ppm.tmp $(E4_DIR)/image.hex.tmp $(E4_DIR)/image.mif.tmp
	mv $(E4_DIR)/image.ppm.tmp $(E4_DIR)/image.ppm
	mv $(E4_DIR)/image.hex.tmp $(E4_DIR)/image.hex
	mv $(E4_DIR)/image.mif.tmp $(E4_DIR)/image.mif

ifneq ($(filter e4-sim e4-build e4-check,$(MAKECMDGOALS)),)
$(E4_BIND_LIST): $(E4_DIR)/%/auto_bind.cpp: constr/%.nxdc $(NVBOARD_HOME)/scripts/auto_pin_bind.py $(NVBOARD_HOME)/board/N4
	@mkdir -p $(@D)
	python3 $(NVBOARD_HOME)/scripts/auto_pin_bind.py $< $@.tmp
	mv $@.tmp $@

$(E4_DIR)/E4Cpu/run: $(E4_REF)
$(E4_DIR)/E4Vga/run: $(E4_VGA_MEMORY)

$(E4_APP_LIST): $(E4_DIR)/%/run: $(E4_RTL)/%.sv e4/csrc/board.cpp e4/csrc/semu.h $(E4_DIR)/%/auto_bind.cpp $(NVBOARD_ARCHIVE) e4/e4.mk
	verilator --cc --exe --build -j 2 -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
		--top-module $* --Mdir $(@D) -o run $(if $(filter E4Vga,$*),-DENABLE_INITIAL_MEM_) \
		-CFLAGS "$(BOARD_CFLAGS) -DE4_MODEL=V$* -DTEST_$*" \
		-LDFLAGS "$(abspath $(filter %.o,$^)) $(NVBOARD_ARCHIVE) $(LDFLAGS)" \
		$(abspath $(filter %.sv %.cpp,$^))

e4-build: $(E4_APP_LIST) $(E4_IMAGE) $(E4_DIR)/semu

e4-sim: $(E4_DIR)/$(TOP)/run $(if $(filter E4Vga,$(TOP)),$(E4_IMAGE))
	$(call git_commit, "sim RTL")
	./$< $(ARGS)

e4-check: e4-build e4-logisim
	bash e4/check.sh
endif
