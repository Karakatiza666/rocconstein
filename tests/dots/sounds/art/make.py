"""Two clicks for tests/dots/sounds.mjs: each starts at full height on its first sample."""

import os
import struct
import wave

here = os.path.dirname(os.path.abspath(__file__))
for name, height in (("low", 8000), ("high", 24000)):
    with wave.open(os.path.join(here, name + ".wav"), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(48000)
        f.writeframes(b"".join(struct.pack("<h", int(height * (1 - i / 240))) for i in range(240)))
