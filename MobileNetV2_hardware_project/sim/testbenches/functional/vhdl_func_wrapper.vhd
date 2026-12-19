-- Testbench-only wrapper: SystemVerilog cannot drive VHDL array ports, so this exposes mac_bias (MAC + bias)
-- and mac_req (MAC + bias + requantizer) with flat ports. Element i is bits (8*i+7 downto 8*i).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity vhdl_func_wrapper is
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;
        din_valid   : in  std_logic;
        act_flat    : in  std_logic_vector(71 downto 0);
        weight_flat : in  std_logic_vector(71 downto 0);
        bias        : in  std_logic_vector(19 downto 0);
        scalar      : in  std_logic_vector(31 downto 0);
        mac_out     : out std_logic_vector(20 downto 0);
        mac_valid   : out std_logic;
        dout        : out std_logic_vector(7 downto 0);
        dout_valid  : out std_logic
    );
end entity vhdl_func_wrapper;

architecture tb of vhdl_func_wrapper is
    signal act, wgt : t_signed_array(0 to 8)(7 downto 0);
    signal sum      : signed(20 downto 0);
    signal q        : signed(7 downto 0);
begin
    gen_unpack : for i in 0 to 8 generate
        act(i) <= signed(act_flat(8*i + 7 downto 8*i));
        wgt(i) <= signed(weight_flat(8*i + 7 downto 8*i));
    end generate;

    mac_out <= std_logic_vector(sum);
    dout    <= std_logic_vector(q);

    u_mac : entity work.mac_bias(rtl)
        port map (clk => clk, rst => rst, din_valid => din_valid, din_act => act, din_weight => wgt,
                  bias => signed(bias), dout_valid => mac_valid, dout => sum);

    u_mac_requant : entity work.mac_req(rtl)
        port map (clk => clk, rst => rst, din_valid => din_valid, din_act => act, din_weight => wgt,
                  bias => signed(bias), scalar => signed(scalar), dout => q, dout_valid => dout_valid);
end architecture tb;
