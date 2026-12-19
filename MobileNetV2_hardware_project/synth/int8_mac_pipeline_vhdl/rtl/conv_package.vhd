library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package conv_package is
    -- Configuration constants (dynamically generated)
    constant C_KERNEL_SIZE : natural := 3;
    constant C_DIN_WIDTH : natural := 8;
    constant C_WEIGHT_WIDTH : natural := 8;
    constant C_DOUT_WIDTH : natural := 20;


    -- Array types (widths adjust automatically)
    type t_signed_array is array (natural range <>) of signed;
    type t_2D_signed_array is array(natural range <>) of t_signed_array;
    type t_3D_signed_array is array(natural range <>) of t_2D_signed_array;

    type t_unsigned_array is array (natural range <>) of unsigned;
    type t_2D_unsigned_array is array(natural range <>) of t_unsigned_array;
    type t_3D_unsigned_array is array(natural range <>) of t_2D_unsigned_array;

    type t_std_logic_vector_array is array (natural range <>) of std_logic_vector;

    type t_atanh_table is array(0 to 17) of signed(15 downto 0);

    -- arctanh table for CORDIC (precomputed values)
    constant atanh_table : t_atanh_table := (
        to_signed(2250, 16), -- atanh(2^-1) = atanh(0.5)
        to_signed(1046, 16), -- atanh(2^-2) = atanh(0.25)
        to_signed(515, 16), -- atanh(2^-3) = atanh(0.125)
        to_signed(256, 16), -- atanh(2^-4) = atanh(0.0625)
        to_signed(256, 16), -- atanh(2^-4) repeated for shift 4 and 5
        to_signed(128, 16), -- atanh(2^-5) = atanh(0.03125)
        to_signed(64, 16), -- atanh(2^-6) = atanh(0.015625)
        to_signed(32, 16), -- atanh(2^-7) = atanh(0.0078125)
        to_signed(16, 16), -- atanh(2^-8) = atanh(0.00390625)
        to_signed(8, 16), -- atanh(2^-9) = atanh(0.001953125)
        to_signed(4, 16), -- atanh(2^-10) = atanh(0.0009765625)
        to_signed(2, 16), -- atanh(2^-11) = atanh(0.00048828125)
        to_signed(1, 16), -- atanh(2^-12) = atanh(0.000244140625)
        to_signed(1, 16), -- atanh(2^-13) = atanh(0.0001220703125)
        to_signed(1, 16), -- atanh(2^-13) repeated for shift 13 and 14
        to_signed(0, 16),
        to_signed(0, 16), -- atanh(2^-14) = atanh(0.00006103515625)
        to_signed(0, 16)   -- atanh(2^-15) = atanh(0.000030517578125)
    );

    function clog2(N : natural) return natural;

    function requant(
        din    : signed(31 downto 0);
        scalar : signed(31 downto 0);
        dout_width : natural
    ) return signed;

    function requant_fc(
        din    : signed(31 downto 0);
        scalar : signed(31 downto 0);
        dout_width : natural
    ) return signed;

    function average_pool(
        din : t_signed_array
    ) return signed;

    function all_valid(sig : std_logic_vector) return std_logic;

    function argmax(
        din : t_signed_array
    ) return natural;

    function max(
        din : t_signed_array
    ) return signed;

    function clamp_q412(val : signed(31 downto 0)) return signed;

    function clamp_int4(val : signed) return signed;


end package conv_package;

package body conv_package is

    function clog2(N : natural) return natural is
        variable result : natural := 0;
        variable value  : natural;
    begin
        if N <= 1 then
            return 0;
        end if;

        value := N - 1;

        while value > 0 loop
            result := result + 1;
            value  := value / 2;
        end loop;

        return result;
    end function;


    function requant(
        din    : signed(31 downto 0);
        scalar : signed(31 downto 0);
        dout_width : natural
    ) return signed is
        constant K : natural := 31; -- antall bits vi skal shift for å dele på 2^31
        constant HALF : unsigned(K-1 downto 0) := to_unsigned(2**(K-1), K); -- 0.5 i Q31 format
        variable frac_part : unsigned(K-1 downto 0);
        variable mult_result : signed(din'length + 31 downto 0);
        variable rounding_result : signed(din'length + 31 downto 0);
        variable shifted_result : signed(din'length - 1 downto 0);
        variable out_val : integer;
    begin
        -- antar at din er > 0, pga Relu
        mult_result := din * scalar; 

        -- round-to-nearest-even (python bruker det)
        rounding_result := shift_right(mult_result, K); -- del på 2^31, fjerner frac delen 

        frac_part := unsigned(mult_result(K-1 downto 0));

        if frac_part > HALF then -- hvis frac delen er større enn 0.5, rund opp
            rounding_result := rounding_result + 1;

        elsif frac_part = HALF then -- hvis frac delen er 0.5, rund opp hvis resultatet er oddetall
            if rounding_result(0) = '1' then -- sjekker signed bit
                rounding_result := rounding_result + 1;
            end if;
        end if;

        -- denne implementasjonen er bare round up ikke round to nearest even
        -- rounding_result := mult_result + shift_left(to_signed(1, mult_result'length), 30);
        -- shifted_result := resize(shift_right(rounding_result, 31), din'length);
        

        if rounding_result < to_signed(0, rounding_result'length) then
            rounding_result := to_signed(0, rounding_result'length);
        elsif rounding_result > to_signed(127, rounding_result'length) then
            rounding_result := to_signed(127, rounding_result'length);
        end if;

        return resize(rounding_result, dout_width);
    end function;

    function requant_fc(
        din    : signed(31 downto 0);
        scalar : signed(31 downto 0);
        dout_width : natural
    ) return signed is
        variable mult_result : signed(din'length + 31 downto 0);
        variable rounding_result : signed(din'length + 31 downto 0);
        variable shifted_result : signed(din'length - 1 downto 0);
        variable out_val : integer;
    begin
        mult_result := din * scalar;
        rounding_result := mult_result + shift_left(to_signed(1, mult_result'length), 30);
        shifted_result := resize(shift_right(rounding_result, 31), din'length);
        
        return resize(shifted_result, dout_width);
    end function;

    function argmax(
        din : t_signed_array
    ) return natural is
        variable max_index : natural := 0;
    begin
        for i in 0 to din'length - 1 loop
            if din(i) > din(max_index) then
                max_index := i;
            end if;
        end loop;
        return max_index;
    end function;

    -- only works for power of 2, since we shift 
    function average_pool(
        din : t_signed_array
    ) return signed is
        constant K : natural := clog2(din'length);
        variable sum : signed(din(0)'length + K downto 0) := (others => '0');
        variable res : signed(sum'range);
    begin
        for i in 0 to din'length - 1 loop
            sum := sum + resize(din(i), sum'length);
        end loop;

        res := shift_right(sum, K);

        -- round-to-nearest-even (python bruker det)
        if unsigned(sum(K-1 downto 0)) > to_unsigned(2**(K-1), K) then -- hvis resten er større enn halvparten av divisor, rund opp
            res := res + 1;

        elsif unsigned(sum(K-1 downto 0)) = to_unsigned(2**(K-1), K) then -- hvis resten er nøyaktig halvparten av divisor, rund opp hvis res er oddetall
            if res(0) = '1' then
                res := res + 1;
            end if;
        end if;

        return resize(res, din(0)'length);
    end function;

    function all_valid(sig : std_logic_vector) return std_logic is
    begin
        for i in sig'range loop
            if sig(i) /= '1' then
                return '0';
            end if;
        end loop;
        return '1';
    end function;

    function max(
        din : t_signed_array
    ) return signed is
        variable temp_max : signed(din(0)'length - 1 downto 0);
    begin
        temp_max := din(0);
        for i in 1 to din'length - 1 loop
            if din(i) > temp_max then
                temp_max := din(i);
            end if;
        end loop;
        return temp_max;
    end function;

    function clamp_q412(val : signed(31 downto 0)) return signed is
        variable temp_out : signed(31 downto 0);
    begin
        if val > to_signed(0, 32) then
            temp_out := to_signed(0, 32);
        elsif val < to_signed(-32768, 32) then
            temp_out := to_signed(-32768, 32);
        else
            temp_out := val;
        end if;
        return temp_out;
    end function;

    function clamp_int4(val : signed) return signed is
    begin
        if val > to_signed(0, val'length) then
            return to_signed(0, 4);
        elsif val < to_signed(-8, val'length) then
            return to_signed(-8, 4);
        else
            return resize(val, 4);
        end if;
    end function;

    
end package body conv_package;
