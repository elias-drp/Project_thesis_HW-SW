# VCD-based power estimate of a synthesized netlist. run_gate_power.sh sets the three environment variables.
set DESIGN_NAME $::env(DESIGN_NAME_OVERRIDE)
set VCD_SCOPE   $::env(VCD_SCOPE_OVERRIDE)
set VCD_FILE    $::env(VCD_FILE_OVERRIDE)
set NETLIST_DIR out/0.7V_25C_tt_1000ps

set PATH_LIB "/eda/kits/asap/asap7/asap7sc7p5t_28/LIB/CCS"
set_db / .library [list \
    $PATH_LIB/asap7sc7p5t_AO_SLVT_TT_ccs_211120.lib.gz \
    $PATH_LIB/asap7sc7p5t_INVBUF_SLVT_TT_ccs_220122.lib.gz \
    $PATH_LIB/asap7sc7p5t_OA_SLVT_TT_ccs_211120.lib.gz \
    $PATH_LIB/asap7sc7p5t_SEQ_SLVT_TT_ccs_220123.lib.gz \
    $PATH_LIB/asap7sc7p5t_SIMPLE_SLVT_TT_ccs_211120.lib.gz]

read_netlist $NETLIST_DIR/$DESIGN_NAME.v
read_sdc $NETLIST_DIR/$DESIGN_NAME.sdc
init_design

read_vcd $VCD_FILE -vcd_scope $VCD_SCOPE

set REPORT_DIR vcd_reports/$DESIGN_NAME
set TAG [clock format [clock seconds] -format "%Y%m%d_%H%M%S"]
file mkdir $REPORT_DIR
report_power > $REPORT_DIR/power_vcd_average_$TAG.rpt
report_power -by_hierarchy -levels 2 > $REPORT_DIR/power_hierarchy_$TAG.rpt
exit
