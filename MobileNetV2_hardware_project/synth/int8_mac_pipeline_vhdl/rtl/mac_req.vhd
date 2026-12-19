-- Top level of the VHDL INT8 reference: MAC + bias -> ReLU register -> requantizer.
--
-- Source: Anette and Cecilie's depthwise convolution path, reduced to one channel.
--   u_mac         : acc_mac + bias stage (mac_bias.vhd)
--   p_relu_to_req : copied from depthwise_conv.vhd
--   u_req         : their pipelined requantizer (req.vhd), unchanged
--
-- Number formats (theirs): signed 8-bit activations and weights (their Python keeps activations in
-- 0..127 after ReLU), 20-bit accumulator and bias, Q31 scalar, round half to even, output 0..127.
-- Latency: 10 clock cycles, one result per cycle.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity mac_req is
    port (
        clk        : in std_logic;
        rst        : in std_logic;
        din_valid  : in std_logic;

        din_act    : in t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
        din_weight : in t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1)(C_WEIGHT_WIDTH - 1 downto 0);
        bias       : in signed(C_DOUT_WIDTH - 1 downto 0);
        scalar     : in signed(31 downto 0);

        dout       : out signed(C_DIN_WIDTH - 1 downto 0);
        dout_valid : out std_logic
    );
end entity mac_req;

architecture rtl of mac_req is

    signal bias_valid    : std_logic;
    signal bias_dout     : signed(C_DOUT_WIDTH downto 0);

    signal req_din       : signed(31 downto 0);
    signal req_din_valid : std_logic;

begin

    u_mac : entity work.mac_bias(rtl)
        port map (
            clk        => clk,
            rst        => rst,
            din_valid  => din_valid,
            din_act    => din_act,
            din_weight => din_weight,
            bias       => bias,
            dout_valid => bias_valid,
            dout       => bias_dout
        );

    p_relu_to_req : process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                req_din_valid <= '0';
            else
                req_din_valid <= bias_valid;
                if bias_valid = '1' then
                    if bias_dout < 0 then
                        req_din <= (others => '0');
                    else
                        req_din <= resize(bias_dout, 32);
                    end if;
                end if;
            end if;
        end if;
    end process;

    u_req : entity work.req(rtl)
        generic map (
            G_DIN_WIDTH => 32
        )
        port map (
            clk        => clk,
            rst        => rst,
            din_valid  => req_din_valid,
            din        => req_din,
            scalar     => scalar,
            dout       => dout,
            dout_valid => dout_valid
        );

end architecture rtl;
