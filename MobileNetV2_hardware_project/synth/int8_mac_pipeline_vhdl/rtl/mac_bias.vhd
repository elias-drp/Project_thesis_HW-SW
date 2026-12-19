-- MAC + bias, treated as one unit (same boundary as uniform_int8_mac_w_bias in the Verilog design).
--
-- Source: Anette and Cecilie's code.
--   u_mac  : their acc_mac, unchanged.
--   p_bias : the bias stage from rtl/conv_layer/dws_conv_layer/depthwise_conv.vhd, reduced to one channel.
--            Output width is their C_DOUT_WIDTH + clog2(G_CHANNELS) + 1 with G_CHANNELS = 1.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity mac_bias is
    port (
        clk        : in std_logic;
        rst        : in std_logic;
        din_valid  : in std_logic;

        din_act    : in t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
        din_weight : in t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1)(C_WEIGHT_WIDTH - 1 downto 0);
        bias       : in signed(C_DOUT_WIDTH - 1 downto 0);

        dout_valid : out std_logic;
        dout       : out signed(C_DOUT_WIDTH downto 0)
    );
end entity mac_bias;

architecture rtl of mac_bias is

    constant C_BIAS_WIDTH : natural := C_DOUT_WIDTH + 1;

    signal mac_valid : std_logic;
    signal mac_dout  : signed(C_DOUT_WIDTH - 1 downto 0);

begin

    u_mac : entity work.acc_mac(rtl)
        port map (
            clk        => clk,
            rst        => rst,
            din_valid  => din_valid,
            din_act    => din_act,
            din_weight => din_weight,
            dout_valid => mac_valid,
            dout       => mac_dout
        );

    p_bias : process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                dout_valid <= '0';
            else
                dout_valid <= mac_valid;
                if mac_valid = '1' then
                    dout <= resize(mac_dout, C_BIAS_WIDTH) + resize(bias, C_BIAS_WIDTH);
                end if;
            end if;
        end if;
    end process;

end architecture rtl;
