#!/bin/bash
# RTL tests.   Usage: sim/run_functional.sh [int8|pot3|pot4|requant|equivalence|vhdl|all]
set -e

SIM_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$SIM_DIR/.." && pwd)
TB=$SIM_DIR/testbenches/functional
WHICH=${1:-all}

[[ -f "$ROOT/setup/setup_user" ]] && source "$ROOT/setup/setup_user"

run() {   # name, top module, source files...
    local name=$1 top=$2
    shift 2
    [[ $WHICH == "$name" || $WHICH == all ]] || return 0
    mkdir -p "$SIM_DIR/work/$name"
    (cd "$SIM_DIR/work/$name" && xrun -v200x -sv -q +access+r -timescale 1ns/1ps +incdir+"$TB" "$@" -top "$top" -log xrun.log)
}

sources() {   # synthesis folder
    sed "s#^#$ROOT/synth/$1/rtl/#" "$ROOT/synth/$1/rtl/sources.txt"
}

INT8=$(sources int8_mac_pipeline_verilog)
POT=$(sources pot_mac_pipeline_verilog)
VHDL=$(sources int8_mac_pipeline_vhdl)

run int8        tb_func_int8_verilog $INT8 "$TB/tb_func_int8_verilog.sv"
run pot3        tb_func_pot_3bit     $POT  "$TB/tb_func_pot_3bit.sv"
run pot4        tb_func_pot_4bit     $POT  "$TB/tb_func_pot_4bit.sv"
run requant     tb_requant           "$ROOT/synth/int8_mac_pipeline_verilog/rtl/requantizer.sv" \
                                     "$ROOT/synth/pot_mac_pipeline_verilog/rtl/PoT_requantizer.sv" "$TB/tb_requant.sv"
run equivalence tb_equivalence       $INT8 $POT "$TB/tb_equivalence.sv"
run vhdl        tb_func_int8_vhdl    $VHDL "$TB/vhdl_func_wrapper.vhd" "$TB/tb_func_int8_vhdl.sv"
