"""Run with the bundled Windows vision interpreter, from the repository root."""
from pathlib import Path
import sys
import unittest
from types import SimpleNamespace

# Embedded Python can have a separate copy of vision.py on its module path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import vision


class VisionTests(unittest.TestCase):
    def test_latest_wins_and_disconnect_propagates(self):
        slot = vision.Latest()
        slot.put((1, "old"))
        slot.put((2, "new"))
        camera = vision.newest(slot)
        self.assertEqual(next(camera), (2, "new"))
        slot.put(RuntimeError("disconnect"))
        with self.assertRaises(RuntimeError):
            next(camera)

    def test_camera_and_inference_rates(self):
        for hz in [15, 20, 24, 30, 45, 60]:
            with self.subTest(hz=hz):
                # Round to a 16 ms clock to simulate uneven camera delivery.
                frames = iter((round(i * 1000 / 30 / 16) * 16_000_000, i) for i in range(300))
                slot = SimpleNamespace(take=lambda: next(frames, EOFError()))
                old = vision.rates
                try:
                    vision.rates = (hz, 15)
                    indices = []
                    with self.assertRaises(EOFError):
                        for _, index in vision.newest(slot):
                            indices.append(index)
                    self.assertAlmostEqual(len(indices), min(30, hz) * 10, delta=1)
                finally:
                    vision.rates = old

    def test_preview_uses_the_same_landmarks_without_blocking_control(self):
        points = [SimpleNamespace(x=.3, y=.2)] * 478
        points[473] = SimpleNamespace(x=.6, y=.4)
        blink = [SimpleNamespace(category_name="eyeBlink" + eye, score=.9)
                 for eye in ("Left", "Right")]
        face = SimpleNamespace(face_landmarks=[points], face_blendshapes=[blink])
        packet = vision.tracking_packet(face)
        frame = vision.np.zeros((480, 640, 3), dtype=vision.np.uint8)
        preview = vision.encode_preview(frame, face, packet)
        self.assertEqual(packet, {"eyes": [.7, .2, .4, .4], "closed": True})
        self.assertTrue(preview["preview"])
        self.assertEqual(preview["eyes"], packet["eyes"])
        self.assertEqual(preview["box"], [.4, .2, .7, .4])
        self.assertTrue(preview["image"])
        self.assertEqual(vision.tracking_packet(SimpleNamespace(face_landmarks=[])), {})


if __name__ == "__main__":
    unittest.main()
