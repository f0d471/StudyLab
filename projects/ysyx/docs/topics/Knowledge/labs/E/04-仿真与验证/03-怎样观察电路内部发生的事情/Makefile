BUILD_DIR := build/make_sim
BIN       := $(BUILD_DIR)/Vcnt
WAVE      := $(BUILD_DIR)/cnt.fst

.PHONY: sim clean

sim: $(WAVE)

$(BIN): cnt.v tb_wave.cpp
	mkdir -p $(BUILD_DIR)
	verilator --cc --exe --build --trace-fst -Wall -j 2 \
		-CFLAGS "-DUSE_FST" --Mdir $(BUILD_DIR) cnt.v tb_wave.cpp

$(WAVE): $(BIN)
	$(BIN) $(WAVE) post 200

clean:
	rm -rf $(BUILD_DIR)
