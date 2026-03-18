"""
diag_timing.py — Diagnose per-stage timing for MJPEG streaming pipeline

Measures each stage independently to find bottlenecks:
  1. Camera grab (USB V4L2)
  2. FPGA encode (DMA + PL)
  3. MQTT publish (TLS + network) — optional, use --mqtt to enable

Run on PYNQ:
    python3 diag_timing.py              # camera + FPGA only
    python3 diag_timing.py --mqtt       # include MQTT timing
"""

import numpy as np
import time
import base64
import argparse
from pynq import Overlay, allocate
import cv2

# ── Encoder config ───────────────────────────────────────────────────────
BITSTREAM = "mjpeg_enc.bit"
WIDTH, HEIGHT = 320, 240
QUALITY = 75
N_FRAMES = 120

# ── Register map ─────────────────────────────────────────────────────────
REG_ENC_START  = 0x000
REG_IMAGE_SIZE = 0x004
REG_ENC_STS    = 0x00C
REG_COD_ADDR   = 0x010
REG_ENC_LENGTH = 0x014
REG_QUANT_LUM  = 0x100
REG_QUANT_CHR  = 0x200

STD_QUANT_LUM = np.array([
    16,11,10,16,24,40,51,61, 12,12,14,19,26,58,60,55,
    14,13,16,24,40,57,69,56, 14,17,22,29,51,87,80,62,
    18,22,37,56,68,109,103,77, 24,35,55,64,81,104,113,92,
    49,64,78,87,103,121,120,101, 72,92,95,98,112,100,103,99,
], dtype=np.uint8)

STD_QUANT_CHR = np.array([
    17,18,24,47,99,99,99,99, 18,21,26,66,99,99,99,99,
    24,26,56,99,99,99,99,99, 47,66,99,99,99,99,99,99,
    99,99,99,99,99,99,99,99, 99,99,99,99,99,99,99,99,
    99,99,99,99,99,99,99,99, 99,99,99,99,99,99,99,99,
], dtype=np.uint8)


def scale_quant(base, quality):
    q = max(1, min(100, quality))
    s = 5000 // q if q < 50 else 200 - q * 2
    return ((base.astype(np.int32) * s + 50) // 100).clip(1, 255).astype(np.uint8)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--mqtt", action="store_true", help="Include MQTT publish timing")
    parser.add_argument("--frames", type=int, default=N_FRAMES, help="Number of frames")
    args = parser.parse_args()
    n_frames = args.frames

    # ── MQTT (optional) ──────────────────────────────────────────────────
    mqttc = None
    if args.mqtt:
        import ssl
        import paho.mqtt.client as mqtt
        ENDPOINT  = "a36qzdxn8uvgh3-ats.iot.eu-west-2.amazonaws.com"
        PORT      = 8883
        CA_CERT   = "/home/xilinx/root-CA.crt"
        CERT_FILE = "/home/xilinx/camera_with_pink_encoder.cert.pem"
        KEY_FILE  = "/home/xilinx/camera_with_pink_encoder.private.key"

        print("Connecting to MQTT (10s timeout)...")
        mqttc = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id="diagTiming")
        mqttc.tls_set(ca_certs=CA_CERT, certfile=CERT_FILE, keyfile=KEY_FILE,
                      tls_version=ssl.PROTOCOL_TLSv1_2)
        mqttc.connect(ENDPOINT, PORT)
        mqttc.loop_start()
        time.sleep(1)  # let TLS handshake finish
        print("MQTT connected")

    # ── FPGA setup ───────────────────────────────────────────────────────
    print("Loading overlay...")
    ol   = Overlay(BITSTREAM)
    dma  = ol.axi_dma
    ctrl = ol.mjpeg_enc
    n_pixels = WIDTH * HEIGHT

    px_buf  = allocate(shape=(n_pixels // 2,), dtype=np.uint32)
    out_buf = allocate(shape=(max(200000, n_pixels),), dtype=np.uint8)

    ctrl.write(REG_COD_ADDR, 0)
    ctrl.write(REG_IMAGE_SIZE, (WIDTH << 16) | HEIGHT)
    lum = scale_quant(STD_QUANT_LUM, QUALITY)
    chm = scale_quant(STD_QUANT_CHR, QUALITY)
    for i in range(64):
        ctrl.write(REG_QUANT_LUM + i * 4, int(lum[i]))
        ctrl.write(REG_QUANT_CHR + i * 4, int(chm[i]))
    print(f"Encoder ready: {WIDTH}x{HEIGHT}")

    # ── Camera setup ─────────────────────────────────────────────────────
    print("Opening camera...")
    cap = cv2.VideoCapture(0, cv2.CAP_V4L2)
    fourcc = cv2.VideoWriter_fourcc('Y', 'U', 'Y', 'V')
    cap.set(cv2.CAP_PROP_FOURCC, fourcc)
    cap.set(cv2.CAP_PROP_CONVERT_RGB, 0)
    cap.set(cv2.CAP_PROP_FRAME_WIDTH, WIDTH)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, HEIGHT)
    cap.set(cv2.CAP_PROP_FPS, 30)

    # Warm up
    for _ in range(10):
        cap.read()
    print(f"Camera ready, running {n_frames} frames...\n")

    # ── Timing arrays ────────────────────────────────────────────────────
    t_grab   = []
    t_copy   = []
    t_encode = []
    t_b64    = []
    t_pub    = []
    t_total  = []
    jpeg_sizes = []
    queue_lens = []

    for i in range(n_frames):
        t0 = time.time()

        # 1. Camera grab
        ta = time.time()
        ret, frame = cap.read()
        tb = time.time()
        t_grab.append(tb - ta)
        if not ret:
            print(f"  [{i}] grab failed")
            continue
        yuyv = frame.tobytes()

        # 2. Copy to DMA buffer
        ta = time.time()
        raw = np.frombuffer(yuyv, dtype=np.uint32)
        np.copyto(px_buf, raw)
        out_buf[:64] = 0
        tb = time.time()
        t_copy.append(tb - ta)

        # 3. FPGA encode
        ta = time.time()
        dma.recvchannel.transfer(out_buf)
        ctrl.write(REG_ENC_START, 1)
        dma.sendchannel.transfer(px_buf)
        dma.sendchannel.wait()
        dma.recvchannel.wait()
        tb = time.time()
        t_encode.append(tb - ta)

        jpeg_len = ctrl.read(REG_ENC_LENGTH)
        if jpeg_len == 0 or jpeg_len > len(out_buf):
            print(f"  [{i}] bad ENC_LENGTH={jpeg_len}")
            continue
        jpeg = bytes(out_buf[:jpeg_len])
        jpeg_sizes.append(jpeg_len)

        # 4. Base64
        ta = time.time()
        payload = base64.b64encode(jpeg).decode()
        tb = time.time()
        t_b64.append(tb - ta)

        # 5. MQTT publish (optional)
        if mqttc:
            with mqttc._out_message_mutex:
                qlen = len(mqttc._out_messages)
            queue_lens.append(qlen)

            ta = time.time()
            mqttc.publish("sdk/test/python", payload)
            tb = time.time()
            t_pub.append(tb - ta)

        t_total.append(time.time() - t0)

        # Progress
        if (i + 1) % 30 == 0:
            print(f"  {i+1}/{n_frames} frames done")

    # ── Cleanup ──────────────────────────────────────────────────────────
    cap.release()
    px_buf.freebuffer()
    out_buf.freebuffer()
    if mqttc:
        time.sleep(0.5)
        mqttc.loop_stop()
        mqttc.disconnect()

    # ── Report ───────────────────────────────────────────────────────────
    def stats(name, arr):
        if not arr:
            return
        a = np.array(arr) * 1000  # to ms
        print(f"  {name:20s}:  avg={a.mean():7.2f}  min={a.min():7.2f}  "
              f"max={a.max():7.2f}  std={a.std():6.2f}  ms")

    print(f"\n{'='*70}")
    print(f"  TIMING RESULTS  ({len(t_total)} frames, {WIDTH}x{HEIGHT})")
    print(f"{'='*70}")
    stats("Camera grab",    t_grab)
    stats("DMA buf copy",   t_copy)
    stats("FPGA encode",    t_encode)
    stats("Base64 encode",  t_b64)
    if t_pub:
        stats("MQTT publish()", t_pub)
    stats("Total loop",     t_total)

    if jpeg_sizes:
        print(f"\n  {'JPEG size':20s}:  avg={np.mean(jpeg_sizes):7.0f}  "
              f"min={np.min(jpeg_sizes):7.0f}  max={np.max(jpeg_sizes):7.0f}  bytes")

    if queue_lens:
        ql = np.array(queue_lens)
        print(f"  {'MQTT queue depth':20s}:  avg={ql.mean():7.1f}  "
              f"min={ql.min():7.0f}  max={ql.max():7.0f}  msgs")

    # Diagnosis
    print(f"\n{'='*70}")
    print("  DIAGNOSIS")
    print(f"{'='*70}")

    grab_ms = np.array(t_grab) * 1000
    enc_ms  = np.array(t_encode) * 1000
    total_ms = np.array(t_total) * 1000

    print(f"  Camera:  {grab_ms.mean():.1f}ms avg, {grab_ms.max():.1f}ms max"
          f"{'  [!] SPIKES' if grab_ms.max() > 50 else '  [OK]'}")
    print(f"  Encode:  {enc_ms.mean():.1f}ms avg, {enc_ms.max():.1f}ms max"
          f"{'  [!] SLOW' if enc_ms.mean() > 5 else '  [OK]'}")

    if queue_lens:
        qmax = np.max(queue_lens)
        print(f"  MQTT Q:  max depth={qmax}"
              f"{'  [!] BACKLOG' if qmax > 3 else '  [OK]'}")

    fps = 1000.0 / total_ms.mean()
    bw = np.mean(jpeg_sizes) * 1.33 * fps / 1024
    print(f"\n  Effective: {fps:.1f} fps, ~{bw:.0f} KB/s upload needed")
    print()


if __name__ == "__main__":
    main()
