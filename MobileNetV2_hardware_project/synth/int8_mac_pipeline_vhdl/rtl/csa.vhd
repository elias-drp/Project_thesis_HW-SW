library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;  -- assumes t_signed_array is defined as signed(G_DIN_WIDTH-1 downto 0)

-- 9-input CSA adder tree with optional truncation of K LSBs per operand before accumulation.
entity csa is
  generic(
    G_DIN_WIDTH  : natural;     -- width of the output from multiplier so 8x8 = 16 bits
    G_DOUT_WIDTH : natural    -- accumulator/output width, for 8x8 this is 20 bits
  );
  port(
    clk        : in  std_logic;
    rst        : in  std_logic;

    din_valid  : in  std_logic;
    din        : in  t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE-1)(G_DIN_WIDTH - 1 downto 0);

    dout_valid : out std_logic;
    dout       : out signed(C_DOUT_WIDTH-1 downto 0)
  );
end entity csa;

architecture rtl of csa is
  -- Internal accumulator width (use the output width)
  constant W0 : natural := G_DIN_WIDTH;
  constant W1 : natural := G_DIN_WIDTH + clog2(3);
  constant W2 : natural := G_DIN_WIDTH + clog2(6);
  constant W3 : natural := G_DIN_WIDTH + clog2(C_KERNEL_SIZE*C_KERNEL_SIZE);
  -- Stage 0: 9 -> 6 (3 CSAs)
  signal s10, c10, s11, c11, s12, c12 : signed(W0-1 downto 0);
  signal s10_r, c10_r, s11_r, c11_r, s12_r, c12_r : signed(W0-1 downto 0);

  -- Stage 1: 6 -> 4 (2 CSAs)
  signal t20, t21, t22, t23 : signed(W1-1 downto 0);
  signal t20_r, t21_r, t22_r, t23_r : signed(W1-1 downto 0);
  -- Stage 2: 4 -> 3 (1 CSA + pass-through)
  signal u30, u31 : signed(W2-1 downto 0);
  signal u30_r, u31_r, t23_r2    : signed(W2-1 downto 0);

  -- Stage 3: 3 -> 2 (1 CSA)
  signal v40, v41 : signed(W3-1 downto 0);

  -- Final CPA register
  signal dout_r : signed(C_DOUT_WIDTH-1 downto 0);

  -- Valid pipeline (4 stages: S0, S1, S2, CPA)
  signal valid_reg : std_logic_vector(3 downto 0);

  -- Per-stage clock enables derived from valid pipeline
  signal ce0, ce1, ce2, ce3 : std_logic;

  -- CSA3 procedure
--   procedure csa3(
--     a, b, c : in  signed;
--     signal s  : out signed;
--     signal co : out signed
-- ) is
--   -- alt inni bruker samme bredde som s/co
--     variable a_ext, b_ext, c_ext : signed(s'range);
--     variable ab, bc, ac, carry   : signed(s'range);
--   begin
--     -- sign-extend (eller truncate) inn-data til s'lengde
--     a_ext := resize(a, s'length);
--     b_ext := resize(b, s'length);
--     c_ext := resize(c, s'length);

--     ab    := a_ext and b_ext;
--     bc    := b_ext and c_ext;
--     ac    := a_ext and c_ext;

--     s     <= a_ext xor b_ext xor c_ext;

--     carry := ab or bc or ac;
--     co    <= carry(carry'high-1 downto carry'low) & '0';  -- shift left 1
--   end procedure;

begin

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        valid_reg <= (others => '0');
      else
        valid_reg <= valid_reg(2 downto 0) & din_valid;  -- shift in din_valid
          -- ce0 <= din_valid;          -- stage 0 registers update when new inputs arrive
          -- ce1 <= valid_reg(0);       -- stage 1 registers update one cycle later
          -- ce2 <= valid_reg(1);       -- stage 2 registers update two cycles later
          -- ce3 <= valid_reg(2);       -- CPA register updates three cycles later
          -- dout_valid <= valid_reg(3);
      end if;
    end if;
  end process;

  ce0 <= din_valid;          -- stage 0 registers update when new inputs arrive
  ce1 <= valid_reg(0);       -- stage 1 registers update one cycle later
  ce2 <= valid_reg(1);       -- stage 2 registers update two cycles later
  ce3 <= valid_reg(2);       -- CPA register updates three cycles later
  dout_valid <= valid_reg(3);

  -- Stage 0 (combinational) + registers
  -- csa3(din(0), din(1), din(2), s10, c10);
  -- csa3(din(3), din(4), din(5), s11, c11);
  -- csa3(din(6), din(7), din(8), s12, c12);
  csa0_0 : entity work.csa3(rtl)
    generic map(
      G_DIN_WIDTH => W0
    )
    port map(
      a  => din(0),
      b  => din(1),
      c  => din(2),
      s  => s10,
      co => c10
    );

  csa0_1 : entity work.csa3(rtl)
    generic map(
      G_DIN_WIDTH => W0
    )
    port map(
      a  => din(3),
      b  => din(4),
      c  => din(5),
      s  => s11,
      co => c11
    );

  csa0_2 : entity work.csa3(rtl)
    generic map(
      G_DIN_WIDTH => W0
    )
    port map(
      a  => din(6),
      b  => din(7),
      c  => din(8),
      s  => s12,
      co => c12
    );

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        s10_r <= (others => '0');  c10_r <= (others => '0');
        s11_r <= (others => '0');  c11_r <= (others => '0');
        s12_r <= (others => '0');  c12_r <= (others => '0');
      elsif ce0 = '1' then
        s10_r <= s10;  c10_r <= c10;
        s11_r <= s11;  c11_r <= c11;
        s12_r <= s12;  c12_r <= c12;
      end if;
    end if;
  end process;

  -- Stage 1 (combinational) + registers
  -- csa3(s10_r, c10_r, s11_r, t20, t21);
  -- csa3(c11_r, s12_r, c12_r, t22, t23);
  csa1_0 : entity work.csa3(rtl)
    generic map(
      G_DIN_WIDTH => W1
    )
    port map(
      a  => resize(s10_r, W1),
      b  => resize(c10_r, W1),
      c  => resize(s11_r, W1),
      s  => t20,
      co => t21
    );

  csa1_1 : entity work.csa3(rtl)
    generic map(
      G_DIN_WIDTH => W1
    )
    port map(
      a  => resize(c11_r, W1),
      b  => resize(s12_r, W1),
      c  => resize(c12_r, W1),
      s  => t22,
      co => t23
    );


  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        t20_r <= (others => '0');  t21_r <= (others => '0');
        t22_r <= (others => '0');  t23_r <= (others => '0');
      elsif ce1 = '1' then
        t20_r <= t20;  t21_r <= t21;
        t22_r <= t22;  t23_r <= t23;
      end if;
    end if;
  end process;

  -- Stage 2 (combinational) + registers
  --csa3(t20_r, t21_r, t22_r, u30, u31);
  csa2_0 : entity work.csa3(rtl)
    generic map(
      G_DIN_WIDTH => W2
    )
    port map(
      a  => resize(t20_r, W2),
      b  => resize(t21_r, W2),
      c  => resize(t22_r, W2),
      s  => u30,
      co => u31
    );

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        u30_r <= (others => '0');  u31_r <= (others => '0');  t23_r2 <= (others => '0');
      elsif ce2 = '1' then
        u30_r <= u30;
        u31_r <= u31;
        t23_r2 <= resize(t23_r, W2);
      end if;
    end if;
  end process;

  -- Stage 3 (combinational)
  --csa3(u30_r, u31_r, t23_r2, v40, v41);
  csa3_0 : entity work.csa3(rtl)
    generic map(
      G_DIN_WIDTH => W3
    )
    port map(
      a  => resize(u30_r, W3),
      b  => resize(u31_r, W3),
      c  => resize(t23_r2, W3),
      s  => v40,
      co => v41
    );

  -- Final CPA (registered) and output
  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        --dout_r <= (others => '0');
      elsif ce3 = '1' then
        dout_r <= resize(v40 + v41, C_DOUT_WIDTH);
      end if;
    end if;
  end process;

  dout <= dout_r;

end architecture;
