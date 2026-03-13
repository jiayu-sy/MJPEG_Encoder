"""
mjpeg_driver.py — PYNQ driver for FPGA MJPEG encoder on PYNQ Z1

Usage:
    Upload mjpeg_enc.bit + mjpeg_enc.hwh to the PYNQ board,
    then run this script (or import MjpegEncoder in a Jupyter notebook).

    Quick test (no camera):
        encoder = MjpegEncoder("mjpeg_enc.bit")
        # feed a synthetic frame...

    Full pipeline (USB webcam + MQTT):
        python3 mjpeg_driver.py --broker mqtt.example.com --topic cam/jpeg
"""

import numpy as np
import time
import struct
from pynq import Overlay, allocate

# ---------------------------------------------------------------------------
# Register map (matches hostif.vhd / mjpeg_encoder_top.vhd)
# ---------------------------------------------------------------------------
REG_ENC_START   = 0x000   # bit[0] = SOF (write 1 to start)
REG_IMAGE_SIZE  = 0x004   # [31:16] = width, [15:0] = height
REG_ENC_STS     = 0x00C   # bit[1] = done, bit[0] = busy (read-only)
REG_COD_ADDR    = 0x010   # output base address (leave 0)
REG_ENC_LENGTH  = 0x014   # JPEG byte count (read-only, valid after done)
REG_QUANT_LUM   = 0x100   # luminance quant table  (64 x 32-bit)
REG_QUANT_CHR   = 0x200   # chrominance quant table (64 x 32-bit)

# ---------------------------------------------------------------------------
# Standard JPEG quantisation tables (ITU-T T.81, Annex K)
# ---------------------------------------------------------------------------
STD_QUANT_LUM = np.array([
    16,  11,  10,  16,  24,  40,  51,  61,
    12,  12,  14,  19,  26,  58,  60,  55,
    14,  13,  16,  24,  40,  57,  69,  56,
    14,  17,  22,  29,  51,  87,  80,  62,
    18,  22,  37,  56,  68, 109, 103,  77,
    24,  35,  55,  64,  81, 104, 113,  92,
    49,  64,  78,  87, 103, 121, 120, 101,
    72,  92,  95,  98, 112, 100, 103,  99,
], dtype=np.uint8)

STD_QUANT_CHR = np.array([
    17,  18,  24,  47,  99,  99,  99,  99,
    18,  21,  26,  66,  99,  99,  99,  99,
    24,  26,  56,  99,  99,  99,  99,  99,
    47,  66,  99,  99,  99,  99,  99,  99,
    99,  99,  99,  99,  99,  99,  99,  99,
    99,  99,  99,  99,  99,  99,  99,  99,
    99,  99,  99,  99,  99,  99,  99,  99,
    99,  99,  99,  99,  99,  99,  99,  99,
], dtype=np.uint8)


def scale_quant_table(base_table, quality):
    """Scale a quantisation table by JPEG quality factor (1-100).
    quality=50 gives the baseline table, higher = better quality."""
    quality = max(1, min(100, quality))
    if quality < 50:
        scale = 5000 // quality
    else:
        scale = 200 - quality * 2
    table = ((base_table.astype(np.int32) * scale + 50) // 100).clip(1, 255)
    return table.astype(np.uint8)


class MjpegEncoder:
    """FPGA MJPEG encoder driver for PYNQ Z1.

    Parameters
    ----------
    bitstream : str
        Path to the .bit file (e.g. "mjpeg_enc.bit").
        The matching .hwh must be next to it.
    width, height : int
        Frame dimensions (must be multiples of 16 and 8 respectively).
    quality : int
        JPEG quality 1-100 (default 75).
    """

    def __init__(self, bitstream, width=640, height=480, quality=75):
        assert width % 16 == 0, f"width must be multiple of 16, got {width}"
        assert height % 8 == 0, f"height must be multiple of 8, got {height}"

        self.width  = width
        self.height = height
        self.n_pixels = width * height

        # Load overlay
        self.ol  = Overlay(bitstream)
        self.dma = self.ol.axi_dma
        self.ctrl = self.ol.mjpeg_enc

        # Allocate DMA buffers (physically contiguous)
        # Pixel input: 1 uint32 per pixel
        self.px_buf  = allocate(shape=(self.n_pixels,), dtype=np.uint32)
        # JPEG output: generous upper bound
        max_jpeg = max(200000, self.n_pixels)
        self.out_buf = allocate(shape=(max_jpeg,), dtype=np.uint8)

        # Configure encoder
        self.ctrl.write(REG_COD_ADDR, 0)
        self.ctrl.write(REG_IMAGE_SIZE, (width << 16) | height)
        self._write_quant_tables(quality)

    def _write_quant_tables(self, quality):
        """Write scaled quantisation tables to the encoder."""
        lum = scale_quant_table(STD_QUANT_LUM, quality)
        chm = scale_quant_table(STD_QUANT_CHR, quality)
        for i in range(64):
            self.ctrl.write(REG_QUANT_LUM + i * 4, int(lum[i]))
            self.ctrl.write(REG_QUANT_CHR + i * 4, int(chm[i]))

    def set_quality(self, quality):
        """Change JPEG quality (1-100) between frames."""
        self._write_quant_tables(quality)

    def yuyv_to_pixels(self, yuyv_frame):
        """Convert a raw YUYV422 frame (bytes or uint8 array) into the
        packed uint32 pixel buffer expected by the encoder.

        YUYV byte order: Y0, U, Y1, V  (for every 2 pixels)
        Encoder wants:   [00 | V | U | Y] per pixel (little-endian uint32)

        Parameters
        ----------
        yuyv_frame : bytes or np.ndarray (uint8, length = width*height*2)

        Returns
        -------
        np.ndarray of uint32, shape (width*height,)
        """
        raw = np.frombuffer(yuyv_frame, dtype=np.uint8)
        expected = self.n_pixels * 2
        assert len(raw) == expected, \
            f"YUYV frame size mismatch: got {len(raw)}, expected {expected}"

        # Reshape to (n_pixel_pairs, 4): [Y0, U, Y1, V]
        yuyv = raw.reshape(-1, 4)
        y0 = yuyv[:, 0].astype(np.uint32)
        u  = yuyv[:, 1].astype(np.uint32)
        y1 = yuyv[:, 2].astype(np.uint32)
        v  = yuyv[:, 3].astype(np.uint32)

        # Pack: pixel = V<<16 | U<<8 | Y
        pix0 = (v << 16) | (u << 8) | y0
        pix1 = (v << 16) | (u << 8) | y1

        # Interleave pixel0, pixel1
        pixels = np.empty(self.n_pixels, dtype=np.uint32)
        pixels[0::2] = pix0
        pixels[1::2] = pix1
        return pixels

    def encode_frame(self, pixels):
        """Encode one frame through the FPGA and return JPEG bytes.

        Parameters
        ----------
        pixels : np.ndarray of uint32, shape (n_pixels,)
            Packed pixel data (from yuyv_to_pixels or manual packing).

        Returns
        -------
        bytes : the JPEG-compressed frame
        """
        # Copy pixel data into the DMA buffer
        np.copyto(self.px_buf, pixels)

        # Clear output buffer
        self.out_buf[:64] = 0

        # Arm S2MM (receive JPEG output) FIRST
        self.dma.recvchannel.transfer(self.out_buf)

        # Start encoder (write SOF)
        self.ctrl.write(REG_ENC_START, 1)

        # Start MM2S (send pixels)
        self.dma.sendchannel.transfer(self.px_buf)

        # Wait for both DMA channels to complete
        # S2MM finishes when M_AXIS TLAST (JPEG EOI) is received
        self.dma.sendchannel.wait()
        self.dma.recvchannel.wait()

        # Read JPEG byte count from encoder
        jpeg_len = self.ctrl.read(REG_ENC_LENGTH)
        if jpeg_len == 0 or jpeg_len > len(self.out_buf):
            raise RuntimeError(
                f"Unexpected ENC_LENGTH={jpeg_len}, "
                f"status=0x{self.ctrl.read(REG_ENC_STS):08x}"
            )

        return bytes(self.out_buf[:jpeg_len])

    def encode_yuyv(self, yuyv_frame):
        """Convenience: YUYV bytes in -> JPEG bytes out."""
        pixels = self.yuyv_to_pixels(yuyv_frame)
        return self.encode_frame(pixels)

    def close(self):
        """Free DMA buffers."""
        self.px_buf.freebuffer()
        self.out_buf.freebuffer()

    def __del__(self):
        try:
            self.close()
        except Exception:
            pass


# ---------------------------------------------------------------------------
# USB webcam capture via OpenCV (V4L2 backend)
# ---------------------------------------------------------------------------
def open_camera(device=0, width=640, height=480):
    """Open USB camera returning raw YUYV422 frames."""
    import cv2
    cap = cv2.VideoCapture(device, cv2.CAP_V4L2)
    if not cap.isOpened():
        raise RuntimeError(f"Cannot open camera {device}")
    # Request YUYV format, disable RGB conversion
    fourcc = cv2.VideoWriter_fourcc('Y', 'U', 'Y', 'V')
    cap.set(cv2.CAP_PROP_FOURCC, fourcc)
    cap.set(cv2.CAP_PROP_CONVERT_RGB, 0)
    cap.set(cv2.CAP_PROP_FRAME_WIDTH, width)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, height)
    return cap


def grab_yuyv(cap):
    """Grab one raw YUYV frame from the camera."""
    ret, frame = cap.read()
    if not ret:
        raise RuntimeError("Failed to grab frame")
    return frame.tobytes()


# ---------------------------------------------------------------------------
# Main: capture -> FPGA encode -> MQTT publish loop
# ---------------------------------------------------------------------------
def main():
    import argparse
    parser = argparse.ArgumentParser(description="FPGA MJPEG encoder")
    parser.add_argument("--bit",     default="mjpeg_enc.bit", help="Bitstream")
    parser.add_argument("--device",  type=int, default=0,     help="Camera /dev/videoN")
    parser.add_argument("--width",   type=int, default=640)
    parser.add_argument("--height",  type=int, default=480)
    parser.add_argument("--quality", type=int, default=75,    help="JPEG quality 1-100")
    parser.add_argument("--fps",     type=int, default=15,    help="Target FPS cap")
    parser.add_argument("--broker",  default=None,            help="MQTT broker address")
    parser.add_argument("--port",    type=int, default=1883,  help="MQTT broker port")
    parser.add_argument("--topic",   default="pynq/jpeg",     help="MQTT topic")
    parser.add_argument("--save",    default=None,            help="Save frames to dir")
    parser.add_argument("--count",   type=int, default=0,     help="Number of frames (0=infinite)")
    args = parser.parse_args()

    # MQTT client (optional)
    mqtt_client = None
    if args.broker:
        import paho.mqtt.client as mqtt
        mqtt_client = mqtt.Client()
        mqtt_client.connect(args.broker, args.port)
        mqtt_client.loop_start()
        print(f"MQTT connected to {args.broker}:{args.port}")

    # Save directory (optional)
    if args.save:
        import os
        os.makedirs(args.save, exist_ok=True)

    # Init FPGA encoder
    encoder = MjpegEncoder(args.bit, args.width, args.height, args.quality)
    print(f"Encoder ready: {args.width}x{args.height}, quality={args.quality}")

    # Open camera
    cap = open_camera(args.device, args.width, args.height)
    print(f"Camera opened: /dev/video{args.device}")

    frame_interval = 1.0 / args.fps
    frame_count = 0

    try:
        while True:
            t0 = time.time()

            # Grab raw YUYV frame
            yuyv = grab_yuyv(cap)

            # FPGA encode
            jpeg = encoder.encode_yuyv(yuyv)

            # Publish via MQTT
            if mqtt_client:
                mqtt_client.publish(args.topic, jpeg)

            # Save to disk
            if args.save:
                fname = f"{args.save}/frame_{frame_count:06d}.jpg"
                with open(fname, "wb") as f:
                    f.write(jpeg)

            frame_count += 1
            dt = time.time() - t0
            actual_fps = 1.0 / dt if dt > 0 else 0

            if frame_count % 30 == 0:
                print(f"Frame {frame_count}: {len(jpeg)} bytes, "
                      f"{actual_fps:.1f} fps")

            # FPS cap
            sleep_time = frame_interval - dt
            if sleep_time > 0:
                time.sleep(sleep_time)

            if args.count > 0 and frame_count >= args.count:
                break

    except KeyboardInterrupt:
        print("\nStopped.")
    finally:
        cap.release()
        encoder.close()
        if mqtt_client:
            mqtt_client.loop_stop()
            mqtt_client.disconnect()

    print(f"Total frames: {frame_count}")


if __name__ == "__main__":
    main()
