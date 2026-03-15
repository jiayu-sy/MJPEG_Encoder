-------------------------------------------------------------------------------
-- File Name : yuyv_unpack.vhd
--
-- Module    : yuyv_unpack
--
-- Description :
--   AXI-Stream YUYV422 unpacker.
--   Accepts packed YUYV words (2 pixels per 32-bit word) from DMA and outputs
--   one pixel per beat in the format expected by mjpeg_encoder_top.
--
--   Input  (S_AXIS, 32-bit):  { V[31:24], Y1[23:16], U[15:8], Y0[7:0] }
--                              (little-endian byte order from ARM DMA)
--
--   Output (M_AXIS, 32-bit):  { 0x00, Cr[23:16], Cb[15:8], Y[7:0] }
--                              = { 0x00, V, U, Yn }  one pixel per beat
--
--   Phase 0: output pixel0 = { 0x00, V, U, Y0 }
--   Phase 1: output pixel1 = { 0x00, V, U, Y1 }  (from saved register)
--
--   Throughput: 2 output beats per input beat (halves input bandwidth req.)
--   Latency:    0 cycles for pixel0 (combinatorial pass-through)
--
-------------------------------------------------------------------------------
library ieee;
  use ieee.std_logic_1164.all;

entity yuyv_unpack is
  port (
    aclk          : in  std_logic;
    aresetn       : in  std_logic;

    -- AXI-Stream slave: packed YUYV input (32-bit)
    s_axis_tdata  : in  std_logic_vector(31 downto 0);
    s_axis_tvalid : in  std_logic;
    s_axis_tready : out std_logic;
    s_axis_tlast  : in  std_logic;

    -- AXI-Stream master: per-pixel output (32-bit, upper byte = 0x00)
    m_axis_tdata  : out std_logic_vector(31 downto 0);
    m_axis_tvalid : out std_logic;
    m_axis_tready : in  std_logic;
    m_axis_tlast  : out std_logic
  );
end entity yuyv_unpack;

architecture rtl of yuyv_unpack is

  ---------------------------------------------------------------------------
  -- Vivado IP Integrator interface attributes
  ---------------------------------------------------------------------------
  attribute X_INTERFACE_INFO      : string;
  attribute X_INTERFACE_PARAMETER : string;

  -- Clock
  attribute X_INTERFACE_INFO      of aclk : signal is
    "xilinx.com:signal:clock:1.0 aclk CLK";
  attribute X_INTERFACE_PARAMETER of aclk : signal is
    "ASSOCIATED_BUSIF S_AXIS:M_AXIS, ASSOCIATED_RESET aresetn, FREQ_HZ 100000000";

  -- Reset
  attribute X_INTERFACE_INFO      of aresetn : signal is
    "xilinx.com:signal:reset:1.0 aresetn RST";
  attribute X_INTERFACE_PARAMETER of aresetn : signal is
    "POLARITY ACTIVE_LOW";

  -- S_AXIS
  attribute X_INTERFACE_INFO of s_axis_tdata  : signal is "xilinx.com:interface:axis:1.0 S_AXIS TDATA";
  attribute X_INTERFACE_INFO of s_axis_tvalid : signal is "xilinx.com:interface:axis:1.0 S_AXIS TVALID";
  attribute X_INTERFACE_INFO of s_axis_tready : signal is "xilinx.com:interface:axis:1.0 S_AXIS TREADY";
  attribute X_INTERFACE_INFO of s_axis_tlast  : signal is "xilinx.com:interface:axis:1.0 S_AXIS TLAST";
  attribute X_INTERFACE_PARAMETER of s_axis_tdata : signal is
    "CLK_DOMAIN aclk, TDATA_NUM_BYTES 4, HAS_TREADY 1, HAS_TLAST 1";

  -- M_AXIS
  attribute X_INTERFACE_INFO of m_axis_tdata  : signal is "xilinx.com:interface:axis:1.0 M_AXIS TDATA";
  attribute X_INTERFACE_INFO of m_axis_tvalid : signal is "xilinx.com:interface:axis:1.0 M_AXIS TVALID";
  attribute X_INTERFACE_INFO of m_axis_tready : signal is "xilinx.com:interface:axis:1.0 M_AXIS TREADY";
  attribute X_INTERFACE_INFO of m_axis_tlast  : signal is "xilinx.com:interface:axis:1.0 M_AXIS TLAST";
  attribute X_INTERFACE_PARAMETER of m_axis_tdata : signal is
    "CLK_DOMAIN aclk, TDATA_NUM_BYTES 4, HAS_TREADY 1, HAS_TLAST 1";

  ---------------------------------------------------------------------------
  -- Internal signals
  ---------------------------------------------------------------------------
  signal phase      : std_logic := '0';  -- '0' = even pixel, '1' = odd pixel
  signal saved_v    : std_logic_vector(7 downto 0);
  signal saved_u    : std_logic_vector(7 downto 0);
  signal saved_y1   : std_logic_vector(7 downto 0);
  signal saved_last : std_logic;

begin

  ---------------------------------------------------------------------------
  -- FSM: alternates between even (phase 0) and odd (phase 1) pixel
  ---------------------------------------------------------------------------
  process(aclk)
  begin
    if rising_edge(aclk) then
      if aresetn = '0' then
        phase <= '0';
      else
        if phase = '0' then
          -- Even pixel: accepted when both input valid and output ready
          if s_axis_tvalid = '1' and m_axis_tready = '1' then
            saved_v    <= s_axis_tdata(31 downto 24);
            saved_u    <= s_axis_tdata(15 downto 8);
            saved_y1   <= s_axis_tdata(23 downto 16);
            saved_last <= s_axis_tlast;
            phase      <= '1';
          end if;
        else
          -- Odd pixel: output from saved register
          if m_axis_tready = '1' then
            phase <= '0';
          end if;
        end if;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- Output mux
  ---------------------------------------------------------------------------
  -- Phase 0 (even pixel): rearrange bits from input directly
  --   out = { 0x00, V=din[31:24], U=din[15:8], Y0=din[7:0] }
  -- Phase 1 (odd pixel): use saved register
  --   out = { 0x00, saved_V, saved_U, saved_Y1 }
  ---------------------------------------------------------------------------
  m_axis_tdata <= x"00" & s_axis_tdata(31 downto 24)
                        & s_axis_tdata(15 downto 8)
                        & s_axis_tdata(7 downto 0)
                  when phase = '0'
                  else x"00" & saved_v & saved_u & saved_y1;

  m_axis_tvalid <= s_axis_tvalid when phase = '0'
                   else '1';

  -- TLAST only on the odd (second) pixel of the last input word
  m_axis_tlast <= '0' when phase = '0'
                  else saved_last;

  -- Accept new input only during even phase
  s_axis_tready <= m_axis_tready when phase = '0'
                   else '0';

end architecture rtl;
