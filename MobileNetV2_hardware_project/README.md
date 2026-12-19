# Nine-input MAC with requantization: INT8 vs. power-of-two quantization

Each design computes `bias + sum(activation[i] * weight[i])` for one 3x3 depthwise convolution window and
requantizes the result to 8 bit. Two pipeline stages, one output per clock cycle, 1 GHz, ASAP7 7.5T SLVT,
0.7 V, TT, 25 C.

| Top module | Weights | Accumulator and bias | Requantization | Folder |
|---|---|---|---|---|
| `int8_mac_requant` | signed 8 bit | 24 bit | Q31 multiplier (32 bit) | `synth/int8_mac_pipeline_verilog` |
| `pot3_mac_requant` | sign, 3-bit shift (0-7) | 24 bit | right shift, 5 bit | `synth/pot_mac_pipeline_verilog` |
| `pot4_mac_requant` | sign, 4-bit shift (0-15) | 32 bit | right shift, 6 bit | `synth/pot_mac_pipeline_verilog` |

All three round half up and clip to `0..out_hi` (ReLU / ReLU6).

Hardware parameters from software:

- PoT weight shift is the largest exponent minus the weight exponent. There is no zero weight.
- PoT requantization shift is `min(shift, ACC_WIDTH)`. It must not be negative.
- `requant_scale` is `round(M * 2^31)` and must fit in a signed 32-bit number.

## VHDL reference design (code by Anette and Cecilie)

`synth/int8_mac_pipeline_vhdl` is a VHDL INT8 MAC with bias and requantizer that was not written by me.
It comes from the master thesis of Anette Lyche Knudsen and Cecilie von Krogh Fagtun, *Design and
Implementation of Convolutional Neural Networks in a FinFET Technology* (NTNU, June 2026,
[link](https://api.nva.unit.no/publication/01a0c7ea65ae-949fc0a4-57ff-4ec2-bbe8-a0d4913858c6)).
It is kept as a reference for the INT8 SystemVerilog design. The arithmetic is theirs and is not
changed, so the synthesized area and power are those of their design. The numbers are not part of the
comparison in the project thesis.

| File | Origin |
|---|---|
| `acc_mac.vhd`, `csa.vhd`, `csa3.vhd`, `conv_package.vhd`, `req.vhd` | Copied unchanged from their code (checked to be identical). |
| `mac_bias.vhd` | Assembled for this project: their `acc_mac` plus the bias stage of their `depthwise_conv.vhd`, reduced to one channel. |
| `mac_req.vhd` | Assembled for this project: MAC and bias, the ReLU register from their `depthwise_conv.vhd`, and their `req.vhd`. |
| `sim/testbenches/functional/tb_func_int8_vhdl.sv`, `vhdl_func_wrapper.vhd`, `sim/testbenches/VCD_testbenches/mac_req_vhdl_gate_power_tb.sv` | Written for this project. |

All rights to their files remain with the original authors.

Differences from the SystemVerilog INT8 design, which is why the two are a reference and not a
like-for-like comparison:

| | VHDL reference | SystemVerilog INT8 |
|---|---|---|
| Activations | signed 8 bit (0..127 after ReLU) | unsigned 8 bit |
| Accumulator | 20-bit MAC output, 21 bit after bias, bias in a separate stage | 24 bit, bias added in the MAC stage |
| Requantization | Q31 scalar, round half to even, output 0..127 | Q31 scalar, round half up, output 0..`out_hi` |
| Latency | 10 clock cycles | 2 clock cycles |

Both produce one result per clock cycle.

## Running

RTL tests:

    bash sim/run_functional.sh all

Synthesis only:

    cd synth/int8_mac_pipeline_verilog && ./run_genus
    cd synth/pot_mac_pipeline_verilog  && DESIGN_NAME_OVERRIDE=pot3_mac_requant ./run_genus
    cd synth/pot_mac_pipeline_verilog  && DESIGN_NAME_OVERRIDE=pot4_mac_requant ./run_genus
    cd synth/int8_mac_pipeline_vhdl    && ./run_genus

Synthesis, gate-level simulation and power:

    synth/int8_mac_pipeline_verilog/run_gate_power.sh
    synth/pot_mac_pipeline_verilog/run_gate_power.sh 3bit
    synth/pot_mac_pipeline_verilog/run_gate_power.sh 4bit
    synth/int8_mac_pipeline_vhdl/run_gate_power.sh

The scripts read tool paths and licence settings from `setup/setup_user` if that file exists. It is
specific to the NTNU servers and is not included.

## Results

The synthesis and power reports used in the thesis are in `../hardware_result_files/`, one folder per
design (`synthesis_reports_*` and `vcd_based_power_reports_*`). Running the scripts above writes new
reports to `synth/<design>/synthesis_reports/` and `synth/<design>/vcd_reports/`.
