
set CWD [pwd]
set PATH_BASE "$CWD/.."

source $PATH_BASE/config_syn.tcl

# Setup logging
set_db -quiet / .information_level $GENERIC_INFORMATION_LEVEL
set_db -quiet [get_db messages *] .max_print 10
set_db -quiet / .verification_directory_naming_style fv/%s
if {$SUPER_THREAD_DEBUG} {
  set_db -quiet / .super_thread_debug_directory st_debug
}

# Set paths
set PATH_LIB "$PATH_LIB_BASE"
if {[string match "/*" $PATH_SRC_BASE]} {
    set PATH_SRC "$PATH_SRC_BASE"
} else {
    set PATH_SRC "$PATH_BASE/$PATH_SRC_BASE"
}
if {![string match "/*" $FILE_SOURCE_LIST]} {
    set FILE_SOURCE_LIST "$PATH_BASE/$FILE_SOURCE_LIST"
}
set PATH_TECHNOKIT "/eda/kits/asap/asap7/asap7sc7p5t_28/"
set PATH_TECH_LEF "${PATH_TECHNOKIT}/techlef_misc"
set PATH_LEF "${PATH_TECHNOKIT}/LEF"
set PATH_OUT $PATH_BASE/out/${LIB_VDD}V_${LIB_TEMP}C_${LIB_CORNER}_${TIMING_CLOCK_PERIOD}ps
set PATH_REPORTS $PATH_BASE/synthesis_reports/${LIB_VDD}V_${LIB_TEMP}C_${LIB_CORNER}_${TIMING_CLOCK_PERIOD}ps
file mkdir $PATH_OUT
file mkdir $PATH_REPORTS

# Setup super threading
set_db / .auto_partition true
set_db / .max_super_thread_cache_size $SUPER_THREAD_CACHE_SIZE
set_db / .max_cpus_per_server $SUPER_THREAD_SERVERS

# Create list of LIB files
# set LIB_NAME ${LIB}_${LIB_VDD}V_${LIB_TEMP}C_${LIB_CORNER}
set LIB_FILES {}
lappend LIB_FILES $PATH_LIB/asap7sc7p5t_AO_SLVT_TT_ccs_211120.lib.gz
lappend LIB_FILES $PATH_LIB/asap7sc7p5t_INVBUF_SLVT_TT_ccs_220122.lib.gz
lappend LIB_FILES $PATH_LIB/asap7sc7p5t_OA_SLVT_TT_ccs_211120.lib.gz
lappend LIB_FILES $PATH_LIB/asap7sc7p5t_SEQ_SLVT_TT_ccs_220123.lib.gz
lappend LIB_FILES $PATH_LIB/asap7sc7p5t_SIMPLE_SLVT_TT_ccs_211120.lib.gz

# Create list of LEF files
set LEF_FILES {}
lappend LEF_FILES $PATH_TECH_LEF/asap7_tech_4x_201209.lef
lappend LEF_FILES $PATH_LEF/asap7sc7p5t_28_SL_1x_220121a.lef

# Create list of QRC files
#set QRC_FILES {}
#lappend QRC_FILES $PATH_TECHNOKIT/QRC_TECHFILE/SigRCmax/qrcTechFile

# Setup design libraries
set_db / .library $LIB_FILES
set_db / .lef_library $LEF_FILES
#set_db / .qrc_tech_file $QRC_FILES

# Netlist naming settings
set_db / .hdl_use_if_generate_prefix $NAMING_USE_IF_GENERATE_PREFIX
set_db / .hdl_use_for_generate_prefix $NAMING_USE_FOR_GENERATE_PREFIX
set_db / .hdl_array_naming_style %s_%d_
set_db / .hdl_generate_separator "___"
set_db / .hdl_generate_index_style %s_G_%d_
set_db / .hdl_interface_separator "__"

# Other elaboration settings
set_db / .hdl_track_filename_row_col $GENERIC_TRACK_FILENAMES
set_db / .hdl_max_loop_limit $GENERIC_HDL_LOOP_LIMIT

# Clock gating
if {$CLOCK_GATING_ENABLE} {
  set_db / .lp_insert_clock_gating true
}

#Optimization for testing
#set_db design_power_effort low

# Read source files
# Their package uses unconstrained array element types (VHDL-2008)
set_db / .hdl_vhdl_read_version 2008
set fh [open $FILE_SOURCE_LIST r]
while {[gets ${fh} line]>=0} {
  puts $line
  puts "SEE LINE HERE"
  if {[string match "#*" $line]} {
    # Comment
  } elseif {[string match "*.vhdl" $line] || [string match "*.vhd" $line]} {
    read_hdl -vhdl $PATH_SRC/$line
  } elseif {[string match "*.v" $line]} {
    read_hdl $PATH_SRC/$line
  } elseif {[string match "*.sv" $line]} {
    read_hdl -sv $PATH_SRC/$line
  } else {
    puts "\nSCRIPT  : Invalid file type: $line.\n"
  }
}
close ${fh}

# Elaborate
puts "\nSCRIPT  : Starting elaboration at: [clock format [clock seconds] -format {%x %X}].\n"
elaborate $DESIGN_NAME
puts "\nSCRIPT  : Elaboration finished at: [clock format [clock seconds] -format {%x %X}]."
puts "SCRIPT  :   Runtime:      [get_db / .real_runtime] s"
puts "SCRIPT  :   Memory usage: [get_db / .memory_usage] MB\n"

# Synthesis settings
set_db / .auto_ungroup $SYNTH_AUTO_UNGROUP

# Clock gating settings
#if {$CLOCK_GATING_ENABLE} {
#  set_db [get_lib_cells *CNHLS*_P0] .avoid false
#  set_db / .lp_clock_gating_prefix "CLKGATE"
#}

# Setup timing
create_clock -name $TIMING_CLOCK_PORT -period $TIMING_CLOCK_PERIOD [get_ports $TIMING_CLOCK_PORT]
set_input_delay -clock [get_clocks $TIMING_CLOCK_PORT] -name InputDelay $TIMING_INPUT_DELAY [get_ports -filter "direction==in && name != clk"]
set_output_delay -clock [get_clocks $TIMING_CLOCK_PORT] -name OutputDelay $TIMING_OUTPUT_DELAY [get_ports -filter "direction==out"]

# Retiming
if {$RETIMING_ENABLE} {
  set_db [get_design design:*] .retime true
  foreach e $RETIMING_DONT_RETIME {
    set_db [get_db insts $e*] .dont_retime true
  }
}

# Set multi sycle paths
foreach l $MULTI_CYCLE_PATHS {
  # Setup time
  set_multicycle_path -setup -from [get_db insts *[lindex $l 0]*] -to [get_db insts *[lindex $l 1]*] [lindex $l 2]
  # Hold time
  set_multicycle_path -hold - from [get_db insts *[lindex $l 0]*] -to [get_db insts *[lindex $l 1]*] [expr [lindex $l 2] - 1]
}

# Set cells to avoid
foreach l $CELLS_AVOID {
  set_db [get_lib_cells $l] .avoid true
}

# Syntesis settings
set_db / .syn_generic_effort $SYNTH_GENERIC_EFFORT
set_db / .syn_map_effort $SYNTH_MAP_EFFORT
set_db / .syn_opt_effort $SYNTH_OPT_EFFORT
if {$PHYSICAL_ENABLE} {
  set_db / .phys_checkout_innovus_license true
  set_db / .phys_flow_effort $PHYSICAL_EFFORT
  set_db [get_db designs] .utilization_threshold $PHYSICAL_UTILIZATION
  read_def -keep_all_instances $PATH_BASE/synthesis/$DESIGN_NAME/fp/${DESIGN_NAME}_fp.def
}

# Synthesis
puts "\nSCRIPT  : Starting generic synthesis at: [clock format [clock seconds] -format {%x %X}].\n"
if {$PHYSICAL_ENABLE} {
  syn_generic -physical
} else {
  syn_generic
}
report_dp > $PATH_REPORTS/datapath_generic.txt
puts "\nSCRIPT  : Generic synthesis finished at: [clock format [clock seconds] -format {%x %X}]."
puts "SCRIPT  :   Runtime:      [get_db / .real_runtime] s"
puts "SCRIPT  :   Memory usage: [get_db / .memory_usage] MB\n"

puts "\nSCRIPT  : Starting synthesis top mapped at: [clock format [clock seconds] -format {%x %X}].\n"
if {$PHYSICAL_ENABLE} {
  syn_map -physical
} else {
  syn_map
}
puts "\nSCRIPT  : Synthesis to mapped finished at: [clock format [clock seconds] -format {%x %X}]."
puts "SCRIPT  :   Runtime:      [get_db / .real_runtime] s"
puts "SCRIPT  :   Memory usage: [get_db / .memory_usage] MB\n"

puts "\nSCRIPT  : Starting gate level optimization at: [clock format [clock seconds] -format {%x %X}].\n"
if {$PHYSICAL_ENABLE} {
  syn_opt -physical
  syn_opt -physical -incremental
} else {
  syn_opt
  syn_opt -incremental
}
puts "\nSCRIPT  : Gate level optimization finished at: [clock format [clock seconds] -format {%x %X}]."
puts "SCRIPT  :   Runtime:      [get_db / .real_runtime] s"
puts "SCRIPT  :   Memory usage: [get_db / .memory_usage] MB\n"
puts "\nSCRIPT  : Starting generation of design files and reports at: [clock format [clock seconds] -format {%x %X}].\n"
write_hdl -pg > $PATH_OUT/$DESIGN_NAME.v
write_spef -power > $PATH_OUT/$DESIGN_NAME.spef
write_sdc > $PATH_OUT/$DESIGN_NAME.sdc.gz
write_design -base_name $PATH_OUT/session/$DESIGN_NAME

report_timing > $PATH_REPORTS/timing.txt
report_qor > $PATH_REPORTS/qor.txt
report_gates > $PATH_REPORTS/gates.txt
report_area > $PATH_REPORTS/area.txt
report_dp > $PATH_REPORTS/datapath.txt
report_power > $PATH_REPORTS/power.txt
report_sequential > $PATH_REPORTS/sequential.txt
if {$CLOCK_GATING_ENABLE} {
  report_clock_gates > $PATH_REPORTS/clock_gating.txt
}
puts "\nSCRIPT  : Output generation finished at: [clock format [clock seconds] -format {%x %X}]."
puts "SCRIPT  :   Runtime:      [get_db / .real_runtime] s"
puts "SCRIPT  :   Memory usage: [get_db / .memory_usage] MB\n"

exit
