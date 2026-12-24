"""In-memory speech preparation for Pro requests."""

import base64
import io
import struct
import wave


def has_signal(pcm):
    # Reject silence before any upload, even if a client bypasses the keyboard's
    # stricter capture check. Require 60 ms above a low RMS floor in 20 ms frames.
    voiced = 0
    for offset in range(0, len(pcm) - 639, 640):
        samples = struct.unpack_from("<320h", pcm, offset)
        if sum(x * x for x in samples) > 320 * (0.003 * 32768) ** 2:
            voiced += 1
            if voiced >= 3:
                return True
    return False


def wav_data(pcm):
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as f:
        f.setparams((1, 2, 16000, 0, "NONE", ""))
        f.writeframes(pcm)
    return {"format": "wav", "data": base64.b64encode(buffer.getvalue()).decode("ascii")}
