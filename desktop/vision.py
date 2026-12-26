"""Windows vision worker. Tracking only includes images on explicit preview requests."""
import base64
import json
import os
from pathlib import Path
import sys
import threading
import time

import cv2
import numpy as np


def send(data):
    line = json.dumps(data, separators=(",", ":"))
    with output:
        print(line, flush=True)


def segment(path):
    import mediapipe as mp
    vision = mp.tasks.vision
    options = vision.ImageSegmenterOptions(
        base_options=mp.tasks.BaseOptions(model_asset_buffer=Path("selfie.tflite").read_bytes()),
        output_confidence_masks=True,
    )
    with vision.ImageSegmenter.create_from_options(options) as model:
        frame = cv2.imdecode(np.fromfile(path, np.uint8), cv2.IMREAD_COLOR)
        # Return a compact mask; Flutter does the full-resolution compositing.
        frame = cv2.resize(frame, (256, 256), interpolation=cv2.INTER_AREA)
        image = mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(frame, cv2.COLOR_BGR2RGB))
        scores = model.segment(image).confidence_masks[0].numpy_view()
        sys.stdout.buffer.write(np.clip(scores * 255, 0, 255).astype(np.uint8).tobytes())


# Only the camera thread owns VideoCapture. The detector and JPEG encoder
# have independent single-slot inboxes, so slow consumers never build a FIFO.
class Latest:
    def __init__(self):
        self.ready = threading.Condition()
        self.item = None

    def put(self, item):
        with self.ready:
            self.item = item
            self.ready.notify()

    def take(self):
        with self.ready:
            self.ready.wait_for(lambda: self.item is not None)
            item, self.item = self.item, None
            return item


show_monitor = threading.Event()
rates = (30, 15)
output = threading.Lock()


def tracking_packet(result):
    packet = {}
    if result.face_landmarks:
        points = result.face_landmarks[0]
        left, right = points[468], points[473]
        blink = {s.category_name: s.score for s in result.face_blendshapes[0]}
        packet["eyes"] = [1 - left.x, left.y, 1 - right.x, right.y]
        packet["closed"] = min(blink["eyeBlinkLeft"], blink["eyeBlinkRight"]) > .5
    return packet


def encode_preview(frame, result, packet):
    data = dict(packet, preview=True)
    if result.face_landmarks:
        points = result.face_landmarks[0]
        xs = [1 - p.x for p in points]
        ys = [p.y for p in points]
        data["box"] = [min(xs), min(ys), max(xs), max(ys)]
    width = min(frame.shape[1], 320)
    height = round(frame.shape[0] * width / frame.shape[1])
    small = cv2.resize(frame, (width, height), interpolation=cv2.INTER_LINEAR)
    ok, jpeg = cv2.imencode(".jpg", cv2.flip(small, 1), [cv2.IMWRITE_JPEG_QUALITY, 72])
    if ok:
        data["image"] = base64.b64encode(jpeg).decode("ascii")
        return data


def previews(jobs):
    while True:
        frame, result, packet = jobs.take()
        if show_monitor.is_set():
            try:
                data = encode_preview(frame, result, packet)
                if data and show_monitor.is_set():
                    send(data)
            except cv2.error:
                continue


def track(frames, jobs=None):
    import mediapipe as mp
    vision = mp.tasks.vision
    options = vision.FaceLandmarkerOptions(
        base_options=mp.tasks.BaseOptions(model_asset_buffer=Path("face.task").read_bytes()),
        running_mode=vision.RunningMode.VIDEO,
        output_face_blendshapes=True,
        num_faces=1,
    )
    last = -1
    next_preview = 0
    with vision.FaceLandmarker.create_from_options(options) as model:
        for captured, frame in frames:
            timestamp = max(last + 1, captured // 1_000_000)
            last = timestamp
            image = mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(frame, cv2.COLOR_BGR2RGB))
            result = model.detect_for_video(image, timestamp)
            packet = tracking_packet(result)
            packet["ratio"] = frame.shape[0] / frame.shape[1]
            send(packet)
            if jobs and show_monitor.is_set():
                now = time.perf_counter_ns()
                period = 1_000_000_000 // rates[1]
                if now + period // 8 >= next_preview:
                    jobs.put((frame, result, packet))
                    if next_preview < now - period:
                        next_preview = now
                    next_preview += period
            else:
                next_preview = 0


def stop_on_disconnect():
    global rates
    # Windows doesn't automatically terminate children when the app exits.
    for command in sys.stdin.buffer:
        parts = command.split()
        if parts == [b"show"]:
            show_monitor.set()
        elif parts == [b"hide"]:
            show_monitor.clear()
        elif len(parts) == 3 and parts[0] == b"rate":
            try:
                hz, preview = map(int, parts[1:])
                rates = max(10, min(60, hz)), max(5, min(30, preview))
            except ValueError:
                pass
    os._exit(0)


def camera(preview):
    stream = cv2.VideoCapture(0, cv2.CAP_DSHOW)
    if not stream.isOpened():
        stream.release()
        stream = cv2.VideoCapture(0, cv2.CAP_MSMF)
    try:
        stream.set(cv2.CAP_PROP_FRAME_WIDTH, 1280 if preview else 640)
        stream.set(cv2.CAP_PROP_FRAME_HEIGHT, 720 if preview else 480)
        while True:
            start = time.perf_counter()
            ok, frame = stream.read()
            if not ok:
                raise RuntimeError("camera unavailable")
            yield frame
            if preview:
                time.sleep(max(0, .084 - (time.perf_counter() - start)))
    finally:
        stream.release()


def acquire(slot):
    try:
        for frame in camera(False):
            slot.put((time.perf_counter_ns(), frame))
    except Exception as error:
        slot.put(error)


def newest(slot):
    deadline = 0
    while True:
        item = slot.take()
        if isinstance(item, Exception):
            raise item
        # Gate on arrival, not a second timer competing with the sensor.
        # The Windows camera driver can deliver 30 Hz as 32/47 ms intervals.
        captured = item[0]
        period = 1_000_000_000 // rates[0]
        if captured + period // 2 < deadline:
            continue
        if deadline < captured - period:
            deadline = captured
        deadline += period
        yield item


def live():
    cv2.setNumThreads(1)
    frames, jobs = Latest(), Latest()
    threading.Thread(target=acquire, args=(frames,), daemon=True).start()
    threading.Thread(target=previews, args=(jobs,), daemon=True).start()
    track(newest(frames), jobs)


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode == "mask":
        segment(sys.argv[2])
    elif mode == "sample":
        track([(time.perf_counter_ns(), cv2.imdecode(np.fromfile(sys.argv[2], np.uint8), cv2.IMREAD_COLOR))])
    elif mode in ("preview", "track"):
        threading.Thread(target=stop_on_disconnect, daemon=True).start()
        if mode == "track":
            live()
        else:
            for frame in camera(True):
                jpeg = cv2.imencode(".jpg", cv2.flip(frame, 1), [cv2.IMWRITE_JPEG_QUALITY, 91])[1]
                print(base64.b64encode(jpeg).decode("ascii"), flush=True)
    else:
        raise ValueError("unknown command")
