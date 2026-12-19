library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity csa3 is
  generic(
    G_DIN_WIDTH  : natural
  );   
  port(
    a, b, c : in signed(G_DIN_WIDTH - 1 downto 0);
    s : out signed(G_DIN_WIDTH - 1 downto 0); 
    co : out signed(G_DIN_WIDTH - 1 downto 0)

  );
end entity csa3;

architecture rtl of csa3 is
    signal ab, bc, ac, carry : signed(G_DIN_WIDTH-1 downto 0);

begin
  ab <= a and b;
  bc <= b and c;
  ac <= a and c;

  s <= a xor b xor c;

  carry <= ab or bc or ac;
  co <= carry(carry'high-1 downto carry'low) & '0';

    

end architecture;