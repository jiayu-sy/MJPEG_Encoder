"""
stream_pynq.py — Continuous MJPEG streaming from PYNQ to AWS IoT Core

Uses threading to overlap camera grab and FPGA encode for max fps.
Run on PYNQ:  python3 stream_pynq.py
"""

import numpy as np
import time
import base64
import threading
from pynq import Overlay, allocate
import cv2
import ssl
import paho.mqtt.client as mqtt

# ── MQTT config ──────────────────────────────────────────────────────────
ENDPOINT  = "a36qzdxn8uvgh3-ats.iot.eu-west-2.amazonaws.com"
PORT      = 8883
TOPIC     = "robot/video"
CLIENT_ID = "basicPubSub"
CA_CERT   = "/home/xilinx/root-ca.pem"
CERT_FILE = "/home/xilinx/device-cert.pem"
KEY_FILE  = "/home/xilinx/private-key.pem"

# ── Encoder config ───────────────────────────────────────────────────────
BITSTREAM = "mjpeg_enc.bit"
WIDTH, HEIGHT = 320, 240
QUALITY = 75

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
    # ── MQTT setup ───────────────────────────────────────────────────────
    mqttc = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=CLIENT_ID)
    mqttc.tls_set(
        ca_certs=CA_CERT,
        certfile=CERT_FILE,
        keyfile=KEY_FILE,
        tls_version=ssl.PROTOCOL_TLSv1_2,
    )
    # Gate: only publish next frame after previous one leaves socket buffer
    send_ready = threading.Event()
    send_ready.set()  # ready for first frame

    def on_publish(client, userdata, mid, reason_code=None, properties=None):
        send_ready.set()

    mqttc.on_publish = on_publish
    mqttc.connect(ENDPOINT, PORT)
    mqttc.loop_start()
    print(f"MQTT connected to {ENDPOINT}")

    # ── FPGA encoder setup ───────────────────────────────────────────────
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
    print(f"Encoder ready: {WIDTH}x{HEIGHT} q={QUALITY}")

    # ── Preproc mode + button setup ───────────────────────────────────────
    gpio_mode = ol.axi_gpio_mode
    btns = ol.btns_gpio
    MODE_NAMES = ["Normal", "Sharpen", "Blue Filter", "Binarize"]
    cur_mode = 0
    btn_prev = 0
    gpio_mode.write(0x0, cur_mode)
    print(f"Mode: {MODE_NAMES[cur_mode]}")

    # ── Camera setup ─────────────────────────────────────────────────────
    cap = cv2.VideoCapture(0, cv2.CAP_V4L2)
    fourcc = cv2.VideoWriter_fourcc('Y', 'U', 'Y', 'V')
    cap.set(cv2.CAP_PROP_FOURCC, fourcc)
    cap.set(cv2.CAP_PROP_CONVERT_RGB, 0)
    cap.set(cv2.CAP_PROP_FRAME_WIDTH, WIDTH)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, HEIGHT)
    cap.set(cv2.CAP_PROP_FPS, 30)
    print("Camera opened")

    frame_count = 0
    pub_count = 0
    skip_count = 0
    t_start = time.time()
    fps_window = []

    print("Streaming... Press Ctrl+C to stop\n")

    t0 = time.time()

    try:
        while True:
            # Poll BTN0 for mode toggle (rising edge)
            btn_val = btns.read(0x0) & 0x1
            if btn_val and not btn_prev:
                cur_mode = (cur_mode + 1) % 4
                gpio_mode.write(0x0, cur_mode)
                print(f"Mode: {MODE_NAMES[cur_mode]}")
            btn_prev = btn_val

            # Grab the latest frame (blocking, waits for next V-sync from camera)
            ret, frame = cap.read()
            if not ret:
                time.sleep(0.001)
                continue
            yuyv = frame.tobytes()

            # FPGA encode
            raw = np.frombuffer(yuyv, dtype=np.uint32)
            np.copyto(px_buf, raw)
            out_buf[:64] = 0
            dma.recvchannel.transfer(out_buf)
            ctrl.write(REG_ENC_START, 1)
            dma.sendchannel.transfer(px_buf)
            dma.sendchannel.wait()
            dma.recvchannel.wait()

            jpeg_len = ctrl.read(REG_ENC_LENGTH)
            if jpeg_len == 0 or jpeg_len > len(out_buf):
                print(f"  WARN: bad ENC_LENGTH={jpeg_len}, skipping")
                continue
            jpeg = bytes(out_buf[:jpeg_len])

            # Adaptive publish: only send if previous frame has left the buffer
            now = time.time()
            if send_ready.is_set():
                send_ready.clear()
                payload = base64.b64encode(jpeg).decode()
                mqttc.publish(TOPIC, payload)
                pub_count += 1
            else:
                skip_count += 1

            frame_count += 1
            dt = now - t0
            t0 = now
            fps_window.append(dt)
            if len(fps_window) > 30:
                fps_window.pop(0)

            if frame_count % 30 == 0:
                avg = sum(fps_window) / len(fps_window)
                fps = 1.0 / avg if avg > 0 else 0
                elapsed = now - t_start
                print(f"[{elapsed:6.1f}s] frame {frame_count:5d} | "
                      f"{len(jpeg):5d} bytes | {fps:.1f} fps | "
                      f"sent {pub_count} skip {skip_count}")

    except KeyboardInterrupt:
        print("\nStopping...")
    finally:
        cap.release()
        px_buf.freebuffer()
        out_buf.freebuffer()
        mqttc.loop_stop()
        mqttc.disconnect()
        elapsed = time.time() - t_start
        print(f"Total: {frame_count} frames in {elapsed:.1f}s "
              f"({frame_count/elapsed:.1f} avg fps)")


if __name__ == "__main__":
    main()
