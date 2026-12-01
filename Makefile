IVERILOG ?= iverilog
VVP ?= vvp
VERILATOR ?= verilator
VERILATOR_COVERAGE ?= verilator_coverage
CXX ?= c++
CXXFLAGS ?= -O2 -Wall -Wextra -Wpedantic
OCTAVE ?= octave
YOSYS ?= yosys

ifeq ($(OS),Windows_NT)
EXEEXT := .exe
endif

TOP := tb_axis_filter_bank
RTL := rtl/cic_decimator.sv rtl/spi_filter_select.sv rtl/axis_filter_bank.sv
TB := tb/axis_test_filter.sv tb/tb_axis_filter_bank.sv

.PHONY: all sim wave lint coverage plots synth clean
all: sim

build:
	mkdir -p $@

build/make_stimulus$(EXEEXT): tools/make_stimulus.cpp | build
	$(CXX) $(CXXFLAGS) -std=c++17 $< -o $@

build/stimulus/.generated: build/make_stimulus$(EXEEXT)
	$< build/stimulus
	touch $@

build/sim.vvp: $(RTL) $(TB) | build
	$(IVERILOG) -g2012 -Wall -Wno-timescale -s $(TOP) -o $@ $^

sim: build/sim.vvp build/stimulus/.generated
	$(VVP) build/sim.vvp $(SIM_ARGS)

wave: build/sim.vvp build/stimulus/.generated
	$(VVP) build/sim.vvp +vcd_short

lint:
	$(VERILATOR) --lint-only -Wall --top-module axis_filter_bank $(RTL)

build/obj/V$(TOP): $(RTL) $(TB) | build
	$(VERILATOR) --binary --timing --timescale 1ps/1fs --coverage-line --coverage-toggle \
	    --top-module $(TOP) --Mdir build/obj -j 2 $^

coverage: build/obj/V$(TOP) build/stimulus/.generated
	build/obj/V$(TOP) +verilator+coverage+file+build/coverage.dat
	$(VERILATOR_COVERAGE) --annotate build/coverage --annotate-all --annotate-min 1 build/coverage.dat
	$(VERILATOR_COVERAGE) --write-info build/coverage.info build/coverage.dat

plots: sim
	$(OCTAVE) --quiet --no-history --no-gui --eval "addpath('tools'); analyze_cic"

synth: | build
	$(YOSYS) -Q -l build/synth.log -p 'read_verilog -sv $(RTL); synth -top axis_filter_bank; stat'

clean:
	rm -rf build
