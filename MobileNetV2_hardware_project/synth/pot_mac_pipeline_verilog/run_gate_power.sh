#!/bin/bash
# PoT (3bit or 4bit): synthesis, gate-level simulation and VCD-based power estimate
set -e

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)

case "${1:-3bit}" in
  3bit) N=pot3 ;;
  4bit) N=pot4 ;;
  *) echo "Usage: $0 [3bit|4bit]" >&2; exit 2 ;;
esac
DESIGN=${N}_mac_requant
TOP=tb_${N}_mac_requant_gate
VCD=${N}_mac_requant_gate
TB=${N}_mac_requant_gate_power_tb.sv

[[ -f "$ROOT/setup/setup_user" ]] && source "$ROOT/setup/setup_user"
cd "$SCRIPT_DIR"

export DESIGN_NAME_OVERRIDE=$DESIGN
export VCD_SCOPE_OVERRIDE=$TOP/dut
export VCD_FILE_OVERRIDE="$ROOT/sim/vcd/$VCD.vcd"
OUT=out/0.7V_25C_tt_1000ps

mkdir -p out/genus_logs synthesis_reports/0.7V_25C_tt_1000ps "$ROOT/sim/vcd"
rm -f "$OUT/$DESIGN".*                      # never simulate an old netlist
./run_genus
gunzip -kf "$OUT/$DESIGN.sdc.gz"

CELL_DIR=/eda/kits/asap/asap7/asap7sc7p5t_28/Verilog
xrun -sv -q +access+r -timescale 1ns/1ps \
  +incdir+"$ROOT/sim/testbenches/VCD_testbenches" \
  "$CELL_DIR"/asap7sc7p5t_AO_SLVT_TT_201020.v \
  "$CELL_DIR"/asap7sc7p5t_INVBUF_SLVT_TT_201020.v \
  "$CELL_DIR"/asap7sc7p5t_OA_SLVT_TT_201020.v \
  "$CELL_DIR"/asap7sc7p5t_SEQ_SLVT_TT_220101.v \
  "$CELL_DIR"/asap7sc7p5t_SIMPLE_SLVT_TT_201020.v \
  "$OUT/$DESIGN.v" "$ROOT/sim/testbenches/VCD_testbenches/$TB" -top "$TOP" \
  -log out/genus_logs/xrun_${DESIGN}_gate.log

genus -batch -f power_vcd.tcl -log out/genus_logs/power_${DESIGN}_genus.log
find . -maxdepth 1 -type f -name 'genus.cmd*' -exec mv -t out/genus_logs {} +
