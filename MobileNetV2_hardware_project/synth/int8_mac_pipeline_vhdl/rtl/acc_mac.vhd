library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity acc_mac is 
    port(
        clk : in std_logic;
        rst : in std_logic;

        din_valid : in std_logic;
        din_act : in t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
        din_weight : in t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1)(C_WEIGHT_WIDTH - 1 downto 0);

        dout_valid : out std_logic;
        dout : out signed(C_DOUT_WIDTH - 1 downto 0)
    );

end entity acc_mac; 

architecture rtl of acc_mac is 
    -- component csa is
    --     generic(
    --         G_DIN_WIDTH : natural;
    --         G_DOUT_WIDTH : natural
    --     );
    --     port (
    --         clk : in std_logic;
    --         rst : in std_logic;

    --         din_valid : in std_logic;
    --         din : in t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1)(G_DIN_WIDTH - 1 downto 0);

    --         dout_valid : out std_logic;
    --         dout : out signed(C_DOUT_WIDTH - 1 downto 0)
    --     );
    -- end component csa;

    signal product_valid : std_logic;
    signal product : t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1)(C_DIN_WIDTH + C_WEIGHT_WIDTH - 1 downto 0);
    signal product_reg : t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1)(C_DIN_WIDTH + C_WEIGHT_WIDTH - 1 downto 0);
begin

--Multiply with kernel
gen_mul : for i in 0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1 generate 
    --product(i) <= resize((signed('0'&din_act(i))) * din_weight(i), C_DIN_WIDTH * 2);
    product(i) <= din_act(i) * din_weight(i); 
end generate;

p_multiply: process(clk)
    begin
        if rising_edge(clk) then

            product_valid <= din_valid;
            
            if din_valid = '1' then
                product_reg <= product;
            end if; 

            if rst = '1' then
                product_valid <= '0';
            end if;

        end if;
    end process;
 
accumulate :    entity work.csa(rtl) 
                generic map(
                            G_DIN_WIDTH     => C_DIN_WIDTH + C_WEIGHT_WIDTH,
                            G_DOUT_WIDTH    => C_DOUT_WIDTH
                    )

                    port map(
                            clk         => clk,
                            rst         => rst,
                            din_valid   => product_valid, 
                            din         => product_reg,
                            dout_valid  => dout_valid,
                            dout        => dout
                    );

end architecture rtl;    