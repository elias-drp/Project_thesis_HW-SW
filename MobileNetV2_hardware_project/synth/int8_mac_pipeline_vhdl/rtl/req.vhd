library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity req is
    generic(
        G_DIN_WIDTH : natural := 32
    );
    port (
        clk        : in std_logic;
        rst        : in std_logic;
        din_valid  : in std_logic;
        din        : in signed(G_DIN_WIDTH - 1 downto 0);
        scalar     : in signed(31 downto 0);
        dout       : out signed(C_DIN_WIDTH - 1 downto 0);
        dout_valid : out std_logic
    );
end entity req;

architecture rtl of req is

    constant C_K : natural := 31;

    -- 0.5 i Q31-format
    constant C_HALF : unsigned(C_K-1 downto 0) := to_unsigned(2**(C_K-1), C_K);

    constant MUL_WIDTH : natural := G_DIN_WIDTH + 32; 
    signal mult_result_reg : signed(MUL_WIDTH - 1 downto 0);
    signal rounded_reg     : signed(32 downto 0);

    signal valid_pipe1     : std_logic;
    signal valid_pipe2     : std_logic;

begin
    p_mul : process(clk)
    begin 
        if rising_edge(clk) then 
            if rst = '1' then 
                valid_pipe1 <= '0';
            else 
                valid_pipe1 <= '0';
                if din_valid = '1' then 
                    mult_result_reg <= din * scalar; 
                    valid_pipe1 <= '1'; 
                end if; 
            end if; 
        end if; 
    end process; 

    p_shift_round : process(clk)
        variable frac_part   : unsigned(C_K-1 downto 0);
        variable shifted_val : signed(32 downto 0);
    begin 
        if rising_edge(clk) then 
            if rst = '1' then 
                valid_pipe2 <= '0';
            else 
                valid_pipe2 <= '0';
                if valid_pipe1 = '1' then 
                    -- heltallsdelen etter deling på 2^31
                    shifted_val := shift_right(mult_result_reg, C_K)(32 downto 0);

                    -- fractional part = de nederste 31 bitene
                    frac_part := unsigned(mult_result_reg(C_K-1 downto 0));

                    if frac_part > C_HALF then
                        shifted_val := shifted_val + 1;
                    elsif frac_part = C_HALF then
                        -- ties-to-even
                        if shifted_val(0) = '1' then
                            shifted_val := shifted_val + 1;
                        end if;
                    end if;
                    rounded_reg <= shifted_val;
                    valid_pipe2 <= '1'; 
                end if; 
            end if; 
        end if; 
    end process; 

    p_round : process(clk)
    begin 
        if rising_edge(clk) then 
            if rst = '1' then 
                dout_valid <= '0';
            else 
                dout_valid <= '0'; 
                if valid_pipe2 = '1' then 
                    if rounded_reg < to_signed(0, rounded_reg'length) then 
                        dout <= (others => '0');
                    elsif rounded_reg > to_signed(127, rounded_reg'length) then 
                        dout <= to_signed(127, C_DIN_WIDTH);
                    else
                        dout <= resize(rounded_reg, C_DIN_WIDTH);
                    end if; 
                    dout_valid <= '1'; 
                end if; 
            end if; 
        end if; 
    end process; 

end architecture;