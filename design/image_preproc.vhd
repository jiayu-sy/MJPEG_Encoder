-------------------------------------------------------------------------------
-- image_preproc.vhd
--
-- AXI-Stream image preprocessing module
-- Sits between yuyv_unpack and mjpeg_encoder_top
--
-- Input/Output pixel format: {00, Cr, Cb, Y} (32-bit, lower 24 used)
--
-- Modes (active when enable='1'):
--   00 = Normal (pass-through)
--   01 = Sharpen (1D horizontal high-pass on Y, strong)
--   10 = Blue filter (shift Cb high, Cr low)
--   11 = Binarize (Y threshold → black/white, neutral chroma)
-------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity image_preproc is
  port (
    aclk          : in  std_logic;
    aresetn       : in  std_logic;

    -- Mode select (directly from GPIO)
    mode          : in  std_logic_vector(1 downto 0);

    -- AXI-Stream slave (from yuyv_unpack)
    s_axis_tdata  : in  std_logic_vector(31 downto 0);
    s_axis_tvalid : in  std_logic;
    s_axis_tready : out std_logic;
    s_axis_tlast  : in  std_logic;

    -- AXI-Stream master (to mjpeg_enc)
    m_axis_tdata  : out std_logic_vector(31 downto 0);
    m_axis_tvalid : out std_logic;
    m_axis_tready : in  std_logic;
    m_axis_tlast  : out std_logic
  );

  -- Vivado IP Integrator attributes
  attribute X_INTERFACE_INFO : string;
  attribute X_INTERFACE_INFO of aclk          : signal is "xilinx.com:signal:clock:1.0 aclk CLK";
  attribute X_INTERFACE_INFO of aresetn       : signal is "xilinx.com:signal:reset:1.0 aresetn RST";
  attribute X_INTERFACE_INFO of s_axis_tdata  : signal is "xilinx.com:interface:axis:1.0 S_AXIS TDATA";
  attribute X_INTERFACE_INFO of s_axis_tvalid : signal is "xilinx.com:interface:axis:1.0 S_AXIS TVALID";
  attribute X_INTERFACE_INFO of s_axis_tready : signal is "xilinx.com:interface:axis:1.0 S_AXIS TREADY";
  attribute X_INTERFACE_INFO of s_axis_tlast  : signal is "xilinx.com:interface:axis:1.0 S_AXIS TLAST";
  attribute X_INTERFACE_INFO of m_axis_tdata  : signal is "xilinx.com:interface:axis:1.0 M_AXIS TDATA";
  attribute X_INTERFACE_INFO of m_axis_tvalid : signal is "xilinx.com:interface:axis:1.0 M_AXIS TVALID";
  attribute X_INTERFACE_INFO of m_axis_tready : signal is "xilinx.com:interface:axis:1.0 M_AXIS TREADY";
  attribute X_INTERFACE_INFO of m_axis_tlast  : signal is "xilinx.com:interface:axis:1.0 M_AXIS TLAST";

  attribute X_INTERFACE_PARAMETER : string;
  attribute X_INTERFACE_PARAMETER of aclk    : signal is "ASSOCIATED_BUSIF S_AXIS:M_AXIS, ASSOCIATED_RESET aresetn";
  attribute X_INTERFACE_PARAMETER of aresetn : signal is "POLARITY ACTIVE_LOW";

end entity image_preproc;

architecture rtl of image_preproc is

  -- Extract pixel components from input
  signal y_in   : unsigned(7 downto 0);
  signal cb_in  : unsigned(7 downto 0);
  signal cr_in  : unsigned(7 downto 0);

  -- Processed components
  signal y_out  : unsigned(7 downto 0);
  signal cb_out : unsigned(7 downto 0);
  signal cr_out : unsigned(7 downto 0);

  -- Previous Y for sharpening
  signal prev_y : unsigned(7 downto 0);

  -- Sharpen intermediate (needs 11 bits for 3*Y - 2*prev)
  signal sharp_val : signed(10 downto 0);

  -- Handshake
  signal fire : std_logic;

begin

  -- Input decomposition: {00, Cr[23:16], Cb[15:8], Y[7:0]}
  y_in  <= unsigned(s_axis_tdata(7 downto 0));
  cb_in <= unsigned(s_axis_tdata(15 downto 8));
  cr_in <= unsigned(s_axis_tdata(23 downto 16));

  -- Combinatorial pass-through for handshake (zero latency)
  s_axis_tready <= m_axis_tready;
  m_axis_tvalid <= s_axis_tvalid;
  m_axis_tlast  <= s_axis_tlast;

  fire <= s_axis_tvalid and m_axis_tready;

  -- Sharpen: Y_out = clip(3*Y - 2*prev_Y)  [strong 1D high-pass]
  sharp_val <= signed("000" & y_in) + signed("000" & y_in) + signed("000" & y_in)
             - signed("000" & prev_y) - signed("000" & prev_y);

  -- Pixel processing (combinatorial)
  process(mode, y_in, cb_in, cr_in, sharp_val)
  begin
    case mode is
      when "01" =>
        -- Sharpen: boost Y, pass Cb/Cr
        if sharp_val < 0 then
          y_out <= (others => '0');
        elsif sharp_val > 255 then
          y_out <= to_unsigned(255, 8);
        else
          y_out <= unsigned(sharp_val(7 downto 0));
        end if;
        cb_out <= cb_in;
        cr_out <= cr_in;

      when "10" =>
        -- Blue filter: blend Cb toward 200, Cr toward 80
        y_out  <= y_in;
        cb_out <= unsigned(shift_right(("0" & cb_in) + to_unsigned(200, 9), 1)(7 downto 0));
        cr_out <= unsigned(shift_right(("0" & cr_in) + to_unsigned(80, 9), 1)(7 downto 0));

      when "11" =>
        -- Binarize: threshold Y at 128, neutral chroma
        if y_in >= 128 then
          y_out <= to_unsigned(235, 8);  -- white (broadcast-safe)
        else
          y_out <= to_unsigned(16, 8);   -- black (broadcast-safe)
        end if;
        cb_out <= to_unsigned(128, 8);   -- neutral blue
        cr_out <= to_unsigned(128, 8);   -- neutral red

      when others =>
        -- Normal: pass-through
        y_out  <= y_in;
        cb_out <= cb_in;
        cr_out <= cr_in;
    end case;
  end process;

  -- Output composition
  m_axis_tdata <= x"00" & std_logic_vector(cr_out) & std_logic_vector(cb_out) & std_logic_vector(y_out);

  -- Update prev_y on each pixel transfer (for sharpening)
  process(aclk)
  begin
    if rising_edge(aclk) then
      if aresetn = '0' then
        prev_y <= (others => '0');
      elsif fire = '1' then
        prev_y <= y_in;
      end if;
    end if;
  end process;

end architecture rtl;
