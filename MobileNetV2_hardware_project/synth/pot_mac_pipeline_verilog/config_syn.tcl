# Paths
set PATH_LIB_BASE "/eda/kits/asap/asap7/asap7sc7p5t_28/LIB/CCS";
set PATH_SRC_BASE "./rtl";

if {[info exists ::env(DESIGN_NAME_OVERRIDE)]} {
	set DESIGN_NAME $::env(DESIGN_NAME_OVERRIDE)
} else {
	set DESIGN_NAME "pot3_mac_requant"
}
set LIB_VDD 0.7
set LIB_TEMP 25
set LIB_CORNER tt

# Files
set FILE_SOURCE_LIST "./rtl/sources.txt"; # List of source files

# Technokit settings
set TECHNOKIT_VERSION "v6.0";

# Super thread settings
set SUPER_THREAD_CACHE_SIZE 32000; # Super thread servers chache size (Mb)
set SUPER_THREAD_SERVERS 20;       # Number of super thread servers to use
set SUPER_THREAD_DEBUG false;      # Write separate log file for each server

# Generic settings
set GENERIC_INFORMATION_LEVEL 11;  # {0 to 11}
set GENERIC_TRACK_FILENAMES false; # {true | false}
set GENERIC_HDL_LOOP_LIMIT 20000;

# Naming settings
set NAMING_USE_IF_GENERATE_PREFIX true;  # {true | false}
set NAMING_USE_FOR_GENERATE_PREFIX true; # {true | false}

# Timing (ps)
set TIMING_CLOCK_PORT "clk"
set TIMING_CLOCK_PERIOD 1000
set TIMING_INPUT_DELAY 50
set TIMING_OUTPUT_DELAY 0

# General synthesis settings
set SYNTH_AUTO_UNGROUP none;   # {none | both}
set SYNTH_GENERIC_EFFORT high; # {high | low | medium | express | none}
set SYNTH_MAP_EFFORT high;     # {high | low | medium | express | none}
set SYNTH_OPT_EFFORT low;      # {high | low | medium | express | none}

# Physical flow settings (synth-to-placed)
set PHYSICAL_ENABLE false
set PHYSICAL_EFFORT high
set PHYSICAL_UTILIZATION 0.65

# Clock gating
#set CLOCK_GATING_ENABLE true; # {true | false}
set CLOCK_GATING_ENABLE false; # {true | false}

# Retiming
set RETIMING_ENABLE false;   # {true | false}
set RETIMING_DONT_RETIME {}; # List of registers to avoid moving when retiming

# List of cells to avoid.
set CELLS_AVOID { "*_tall*" }

# Multi cycle paths (list of 3 element lists {"from_inst" "to_inst" cycles})
set MULTI_CYCLE_PATHS {}

