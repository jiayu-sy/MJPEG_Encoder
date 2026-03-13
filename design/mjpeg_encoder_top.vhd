-------------------------------------------------------------------------------
-- File Name : mjpeg_encoder_top.vhd
--
-- Module    : mjpeg_encoder_top
--
-- Description :
--   AXI wrapper for mkjpeg JpegEnc core (PYNQ Z1 / Zynq XC7Z020).
--
--   Interfaces:
--     S_AXI  (AXI-Lite, 12-bit addr) : control  -> JpegEnc OPB registers
--     S_AXIS (AXI-Stream, 32-bit)    : pixel in  [xx|Cr(23:16)|Cb(15:8)|Y(7:0)]
--     M_AXIS (AXI-Stream,  8-bit)    : JPEG out, TLAST on last byte (FF D9)
--
--   Register map (identical to JpegEnc OPB, see hostif.vhd):
--     0x000  ENC_START_REG   bit[0]=SOF  write 1 to start
--     0x004  IMAGE_SIZE_REG  [31:16]=width [15:0]=height
--     0x00C  ENC_STS_REG     bit[1]=done  bit[0]=busy  (read-only)
--     0x010  COD_DATA_ADDR   output base addr (leave at 0)
--     0x014  ENC_LENGTH_REG  JPEG byte count (read after done)
--     0x100-0x1FF  QUANT_LUM  luminance quantisation table
--     0x200-0x2FF  QUANT_CHR  chrominance quantisation table
--
--   YUYV422 packing (32-bit word, upper byte ignored):
--     Pixel0 = 0x00 & V & U & Y0,  Pixel1 = 0x00 & V & U & Y1
--     (Cr=V, Cb=U)
--
--   PS Python flow (per frame):
--     ctrl.write(0x004, 640<<16 | 480)       # once
--     out_buf = allocate(200000, np.uint8)
--     dma.recvchannel.transfer(out_buf)       # arm S2MM
--     ctrl.write(0x000, 1)                   # SOF
--     dma.sendchannel.transfer(px_buf)        # MM2S
--     dma.recvchannel.wait()                  # waits for TLAST (EOI)
--     n = ctrl.read(0x014)                   # ENC_LENGTH_REG
--     jpeg = bytes(out_buf[:n])
--
--   IMPORTANT: set C_YUV_INPUT='1' in JPEG_PKG.vhd before synthesis.
--
-------------------------------------------------------------------------------
library ieee;
  use ieee.std_logic_1164.all;
  use ieee.numeric_std.all;

library work;
  use work.JPEG_PKG.all;

-------------------------------------------------------------------------------
entity mjpeg_encoder_top is
  port (
    aclk             : in  std_logic;
    aresetn          : in  std_logic;   -- active-low AXI reset

    -- AXI-Lite slave (12-bit byte address, 32-bit data)
    s_axi_awaddr     : in  std_logic_vector(11 downto 0);
    s_axi_awprot     : in  std_logic_vector(2 downto 0);
    s_axi_awvalid    : in  std_logic;
    s_axi_awready    : out std_logic;
    s_axi_wdata      : in  std_logic_vector(31 downto 0);
    s_axi_wstrb      : in  std_logic_vector(3 downto 0);
    s_axi_wvalid     : in  std_logic;
    s_axi_wready     : out std_logic;
    s_axi_bresp      : out std_logic_vector(1 downto 0);
    s_axi_bvalid     : out std_logic;
    s_axi_bready     : in  std_logic;
    s_axi_araddr     : in  std_logic_vector(11 downto 0);
    s_axi_arprot     : in  std_logic_vector(2 downto 0);
    s_axi_arvalid    : in  std_logic;
    s_axi_arready    : out std_logic;
    s_axi_rdata      : out std_logic_vector(31 downto 0);
    s_axi_rresp      : out std_logic_vector(1 downto 0);
    s_axi_rvalid     : out std_logic;
    s_axi_rready     : in  std_logic;

    -- AXI-Stream slave: pixel input (32-bit, lower 24 used)
    s_axis_tdata     : in  std_logic_vector(31 downto 0);
    s_axis_tvalid    : in  std_logic;
    s_axis_tready    : out std_logic;
    s_axis_tlast     : in  std_logic;

    -- AXI-Stream master: JPEG byte output (TLAST on last byte)
    m_axis_tdata     : out std_logic_vector(7 downto 0);
    m_axis_tvalid    : out std_logic;
    m_axis_tready    : in  std_logic;
    m_axis_tlast     : out std_logic
  );
end entity mjpeg_encoder_top;

-------------------------------------------------------------------------------
architecture rtl of mjpeg_encoder_top is

  ---------------------------------------------------------------------------
  -- Vivado IP Integrator interface attributes
  ---------------------------------------------------------------------------
  attribute X_INTERFACE_INFO      : string;
  attribute X_INTERFACE_PARAMETER : string;

  -- Clock
  attribute X_INTERFACE_INFO      of aclk : signal is
    "xilinx.com:signal:clock:1.0 aclk CLK";
  attribute X_INTERFACE_PARAMETER of aclk : signal is
    "ASSOCIATED_BUSIF S_AXI:S_AXIS:M_AXIS, ASSOCIATED_RESET aresetn, FREQ_HZ 100000000";

  -- Reset
  attribute X_INTERFACE_INFO      of aresetn : signal is
    "xilinx.com:signal:reset:1.0 aresetn RST";
  attribute X_INTERFACE_PARAMETER of aresetn : signal is
    "POLARITY ACTIVE_LOW";

  -- S_AXI (AXI4-Lite slave)
  attribute X_INTERFACE_INFO of s_axi_awaddr  : signal is "xilinx.com:interface:aximm:1.0 S_AXI AWADDR";
  attribute X_INTERFACE_INFO of s_axi_awprot  : signal is "xilinx.com:interface:aximm:1.0 S_AXI AWPROT";
  attribute X_INTERFACE_INFO of s_axi_awvalid : signal is "xilinx.com:interface:aximm:1.0 S_AXI AWVALID";
  attribute X_INTERFACE_INFO of s_axi_awready : signal is "xilinx.com:interface:aximm:1.0 S_AXI AWREADY";
  attribute X_INTERFACE_INFO of s_axi_wdata   : signal is "xilinx.com:interface:aximm:1.0 S_AXI WDATA";
  attribute X_INTERFACE_INFO of s_axi_wstrb   : signal is "xilinx.com:interface:aximm:1.0 S_AXI WSTRB";
  attribute X_INTERFACE_INFO of s_axi_wvalid  : signal is "xilinx.com:interface:aximm:1.0 S_AXI WVALID";
  attribute X_INTERFACE_INFO of s_axi_wready  : signal is "xilinx.com:interface:aximm:1.0 S_AXI WREADY";
  attribute X_INTERFACE_INFO of s_axi_bresp   : signal is "xilinx.com:interface:aximm:1.0 S_AXI BRESP";
  attribute X_INTERFACE_INFO of s_axi_bvalid  : signal is "xilinx.com:interface:aximm:1.0 S_AXI BVALID";
  attribute X_INTERFACE_INFO of s_axi_bready  : signal is "xilinx.com:interface:aximm:1.0 S_AXI BREADY";
  attribute X_INTERFACE_INFO of s_axi_araddr  : signal is "xilinx.com:interface:aximm:1.0 S_AXI ARADDR";
  attribute X_INTERFACE_INFO of s_axi_arprot  : signal is "xilinx.com:interface:aximm:1.0 S_AXI ARPROT";
  attribute X_INTERFACE_INFO of s_axi_arvalid : signal is "xilinx.com:interface:aximm:1.0 S_AXI ARVALID";
  attribute X_INTERFACE_INFO of s_axi_arready : signal is "xilinx.com:interface:aximm:1.0 S_AXI ARREADY";
  attribute X_INTERFACE_INFO of s_axi_rdata   : signal is "xilinx.com:interface:aximm:1.0 S_AXI RDATA";
  attribute X_INTERFACE_INFO of s_axi_rresp   : signal is "xilinx.com:interface:aximm:1.0 S_AXI RRESP";
  attribute X_INTERFACE_INFO of s_axi_rvalid  : signal is "xilinx.com:interface:aximm:1.0 S_AXI RVALID";
  attribute X_INTERFACE_INFO of s_axi_rready  : signal is "xilinx.com:interface:aximm:1.0 S_AXI RREADY";
  attribute X_INTERFACE_PARAMETER of s_axi_awaddr : signal is
    "CLK_DOMAIN aclk, PROTOCOL AXI4LITE, ADDR_WIDTH 12, DATA_WIDTH 32";

  -- S_AXIS (AXI4-Stream slave, 32-bit pixel input)
  attribute X_INTERFACE_INFO of s_axis_tdata  : signal is "xilinx.com:interface:axis:1.0 S_AXIS TDATA";
  attribute X_INTERFACE_INFO of s_axis_tvalid : signal is "xilinx.com:interface:axis:1.0 S_AXIS TVALID";
  attribute X_INTERFACE_INFO of s_axis_tready : signal is "xilinx.com:interface:axis:1.0 S_AXIS TREADY";
  attribute X_INTERFACE_INFO of s_axis_tlast  : signal is "xilinx.com:interface:axis:1.0 S_AXIS TLAST";
  attribute X_INTERFACE_PARAMETER of s_axis_tdata : signal is
    "CLK_DOMAIN aclk, TDATA_NUM_BYTES 4, HAS_TREADY 1, HAS_TLAST 1";

  -- M_AXIS (AXI4-Stream master, 8-bit JPEG output)
  attribute X_INTERFACE_INFO of m_axis_tdata  : signal is "xilinx.com:interface:axis:1.0 M_AXIS TDATA";
  attribute X_INTERFACE_INFO of m_axis_tvalid : signal is "xilinx.com:interface:axis:1.0 M_AXIS TVALID";
  attribute X_INTERFACE_INFO of m_axis_tready : signal is "xilinx.com:interface:axis:1.0 M_AXIS TREADY";
  attribute X_INTERFACE_INFO of m_axis_tlast  : signal is "xilinx.com:interface:axis:1.0 M_AXIS TLAST";
  attribute X_INTERFACE_PARAMETER of m_axis_tdata : signal is
    "CLK_DOMAIN aclk, TDATA_NUM_BYTES 1, HAS_TREADY 1, HAS_TLAST 1";

  ---------------------------------------------------------------------------
  -- Output FIFO parameters.
  -- 2048 x 9-bit (8 data + 1 tlast).  Combinatorial read -> distributed RAM
  ---------------------------------------------------------------------------
  constant FIFO_LOG2   : integer := 11;
  constant FIFO_DEPTH  : integer := 2**FIFO_LOG2;
  constant FIFO_AFULL  : integer := FIFO_DEPTH - 256;

  ---------------------------------------------------------------------------
  -- OPB bus wires to JpegEnc
  ---------------------------------------------------------------------------
  signal opb_abus      : std_logic_vector(31 downto 0);
  signal opb_be        : std_logic_vector(3 downto 0);
  signal opb_dbus_in   : std_logic_vector(31 downto 0);
  signal opb_rnw       : std_logic;
  signal opb_select    : std_logic;
  signal opb_dbus_out  : std_logic_vector(31 downto 0);
  signal opb_xferack   : std_logic;
  signal opb_retry     : std_logic;
  signal opb_toutsup   : std_logic;
  signal opb_errack    : std_logic;

  ---------------------------------------------------------------------------
  -- JpegEnc pixel / output ports
  ---------------------------------------------------------------------------
  signal iram_wdata      : std_logic_vector(C_PIXEL_BITS-1 downto 0);
  signal iram_wren       : std_logic;
  signal iram_fifo_afull : std_logic;
  signal ram_byte        : std_logic_vector(7 downto 0);
  signal ram_wren        : std_logic;
  signal ram_wraddr      : std_logic_vector(23 downto 0);
  signal outif_afull     : std_logic;

  ---------------------------------------------------------------------------
  -- Output FIFO (FWFT, distributed RAM)
  ---------------------------------------------------------------------------
  type t_fifo9 is array (0 to FIFO_DEPTH-1) of std_logic_vector(8 downto 0);
  signal fifo_mem   : t_fifo9 := (others => (others => '0'));
  signal fifo_wptr  : unsigned(FIFO_LOG2 downto 0) := (others => '0');
  signal fifo_rptr  : unsigned(FIFO_LOG2 downto 0) := (others => '0');
  signal fifo_count : unsigned(FIFO_LOG2 downto 0);
  signal fifo_dout  : std_logic_vector(8 downto 0);

  signal prev_ff    : std_logic := '0';

  ---------------------------------------------------------------------------
  -- AXI-Lite <-> OPB bridge FSM
  ---------------------------------------------------------------------------
  type t_axi_st is (
    ST_IDLE,
    ST_WR_WAIT_W,
    ST_WR_OPB,
    ST_WR_RESP,
    ST_RD_OPB,
    ST_RD_RESP
  );
  signal axi_st      : t_axi_st := ST_IDLE;

  signal aw_addr_r   : std_logic_vector(11 downto 0);
  signal w_data_r    : std_logic_vector(31 downto 0);
  signal w_strb_r    : std_logic_vector(3 downto 0);
  signal rdata_r     : std_logic_vector(31 downto 0);

  signal awready_r   : std_logic := '0';
  signal wready_r    : std_logic := '0';
  signal bvalid_r    : std_logic := '0';
  signal arready_r   : std_logic := '0';
  signal rvalid_r    : std_logic := '0';

  signal rst         : std_logic;

begin

  rst <= not aresetn;

  ---------------------------------------------------------------------------
  -- AXI handshake outputs
  ---------------------------------------------------------------------------
  s_axi_awready <= awready_r;
  s_axi_wready  <= wready_r;
  s_axi_bvalid  <= bvalid_r;
  s_axi_bresp   <= "00";
  s_axi_arready <= arready_r;
  s_axi_rvalid  <= rvalid_r;
  s_axi_rdata   <= rdata_r;
  s_axi_rresp   <= "00";

  ---------------------------------------------------------------------------
  -- JpegEnc core
  ---------------------------------------------------------------------------
  U_JpegEnc : entity work.JpegEnc
    port map (
      CLK               => aclk,
      RST               => rst,
      OPB_ABus          => opb_abus,
      OPB_BE            => opb_be,
      OPB_DBus_in       => opb_dbus_in,
      OPB_RNW           => opb_rnw,
      OPB_select        => opb_select,
      OPB_DBus_out      => opb_dbus_out,
      OPB_XferAck       => opb_xferack,
      OPB_retry         => opb_retry,
      OPB_toutSup       => opb_toutsup,
      OPB_errAck        => opb_errack,
      iram_wdata        => iram_wdata,
      iram_wren         => iram_wren,
      iram_fifo_afull   => iram_fifo_afull,
      ram_byte          => ram_byte,
      ram_wren          => ram_wren,
      ram_wraddr        => ram_wraddr,
      outif_almost_full => outif_afull
    );

  ---------------------------------------------------------------------------
  -- Pixel input: 32-bit S_AXIS -> lower 24 bits to JpegEnc
  ---------------------------------------------------------------------------
  iram_wdata    <= s_axis_tdata(C_PIXEL_BITS-1 downto 0);
  iram_wren     <= s_axis_tvalid and (not iram_fifo_afull);
  s_axis_tready <= not iram_fifo_afull;

  ---------------------------------------------------------------------------
  -- Output FIFO combinatorics
  ---------------------------------------------------------------------------
  fifo_count <= fifo_wptr - fifo_rptr;
  outif_afull <= '1' when fifo_count >= to_unsigned(FIFO_AFULL, FIFO_LOG2+1)
                     else '0';
  fifo_dout   <= fifo_mem(to_integer(fifo_rptr(FIFO_LOG2-1 downto 0)));

  ---------------------------------------------------------------------------
  -- Output FIFO write: capture JpegEnc bytes, tag last byte with TLAST
  ---------------------------------------------------------------------------
  p_fifo_wr : process(aclk)
    variable tlast_v : std_logic;
  begin
    if rising_edge(aclk) then
      if rst = '1' then
        fifo_wptr <= (others => '0');
        prev_ff   <= '0';
      elsif ram_wren = '1' then
        if prev_ff = '1' and ram_byte = x"D9" then
          tlast_v := '1';
        else
          tlast_v := '0';
        end if;
        fifo_mem(to_integer(fifo_wptr(FIFO_LOG2-1 downto 0))) <=
            tlast_v & ram_byte;
        fifo_wptr <= fifo_wptr + 1;
        if ram_byte = x"FF" then
          prev_ff <= '1';
        else
          prev_ff <= '0';
        end if;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- Output FIFO read -> M_AXIS
  ---------------------------------------------------------------------------
  m_axis_tdata  <= fifo_dout(7 downto 0);
  m_axis_tvalid <= '1' when fifo_count > 0 else '0';
  m_axis_tlast  <= fifo_dout(8);

  p_fifo_rd : process(aclk)
  begin
    if rising_edge(aclk) then
      if rst = '1' then
        fifo_rptr <= (others => '0');
      elsif fifo_count > 0 and m_axis_tready = '1' then
        fifo_rptr <= fifo_rptr + 1;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- AXI-Lite <-> OPB bridge
  ---------------------------------------------------------------------------
  p_axi : process(aclk)
  begin
    if rising_edge(aclk) then
      if rst = '1' then
        axi_st     <= ST_IDLE;
        awready_r  <= '0';
        wready_r   <= '0';
        bvalid_r   <= '0';
        arready_r  <= '0';
        rvalid_r   <= '0';
        rdata_r    <= (others => '0');
        opb_select <= '0';
        opb_rnw    <= '0';
        opb_abus   <= (others => '0');
        opb_dbus_in<= (others => '0');
        opb_be     <= (others => '0');
        aw_addr_r  <= (others => '0');
        w_data_r   <= (others => '0');
        w_strb_r   <= (others => '0');
      else
        awready_r <= '0';
        wready_r  <= '0';
        arready_r <= '0';

        case axi_st is

          when ST_IDLE =>
            opb_select <= '0';

            if s_axi_awvalid = '1' then
              aw_addr_r <= s_axi_awaddr;
              awready_r <= '1';
              if s_axi_wvalid = '1' then
                w_data_r    <= s_axi_wdata;
                w_strb_r    <= s_axi_wstrb;
                wready_r    <= '1';
                axi_st      <= ST_WR_OPB;
              else
                axi_st <= ST_WR_WAIT_W;
              end if;

            elsif s_axi_arvalid = '1' then
              arready_r          <= '1';
              opb_abus           <= (others => '0');
              opb_abus(11 downto 0) <= s_axi_araddr;
              opb_be             <= "1111";
              opb_rnw            <= '1';
              opb_select         <= '1';
              axi_st             <= ST_RD_OPB;
            end if;

          when ST_WR_WAIT_W =>
            if s_axi_wvalid = '1' then
              w_data_r <= s_axi_wdata;
              w_strb_r <= s_axi_wstrb;
              wready_r <= '1';
              axi_st   <= ST_WR_OPB;
            end if;

          when ST_WR_OPB =>
            opb_abus           <= (others => '0');
            opb_abus(11 downto 0) <= aw_addr_r;
            opb_dbus_in        <= w_data_r;
            opb_be             <= w_strb_r;
            opb_rnw            <= '0';
            opb_select         <= '1';
            if opb_xferack = '1' then
              opb_select <= '0';
              bvalid_r   <= '1';
              axi_st     <= ST_WR_RESP;
            end if;

          when ST_WR_RESP =>
            if s_axi_bready = '1' then
              bvalid_r <= '0';
              axi_st   <= ST_IDLE;
            end if;

          when ST_RD_OPB =>
            opb_select <= '1';
            if opb_xferack = '1' then
              opb_select <= '0';
              rdata_r    <= opb_dbus_out;
              rvalid_r   <= '1';
              axi_st     <= ST_RD_RESP;
            end if;

          when ST_RD_RESP =>
            if s_axi_rready = '1' then
              rvalid_r <= '0';
              axi_st   <= ST_IDLE;
            end if;

          when others =>
            axi_st <= ST_IDLE;

        end case;
      end if;
    end if;
  end process;

end architecture rtl;
-------------------------------------------------------------------------------
