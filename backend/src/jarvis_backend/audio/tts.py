import logging
import os
import threading

import numpy as np

# Must be set before TTS.api ever tries to download the XTTS-v2 model — the
# alternative is an interactive `input()` prompt to accept Coqui's Public
# Model License (CPML, non-commercial), which would hang a non-interactive
# server process. Setting this constitutes agreeing to that license for
# JARVIS's personal, non-commercial use — see https://coqui.ai/cpml.
os.environ.setdefault("COQUI_TOS_AGREED", "1")

from TTS.api import TTS  # noqa: E402

from jarvis_backend.config import settings  # noqa: E402

logger = logging.getLogger(__name__)

# XTTS-v2's fixed output rate (confirmed via TTS.synthesizer.output_sample_rate)
# — not configurable per call, and the format api/tts.py streams to clients.
SAMPLE_RATE = 24000

_model_lock = threading.Lock()
_model: TTS | None = None


def _get_model() -> TTS:
    """Loads the XTTS-v2 model on first use and caches it — GPU model load
    takes real time and VRAM, so it must not happen at import time (would
    slow down every test run and dev-server reload whether or not voice is
    ever used).
    """
    global _model
    if _model is None:
        with _model_lock:
            if _model is None:
                logger.info("loading XTTS model (device=%s)", settings.tts_device)
                _model = TTS("tts_models/multilingual/multi-dataset/xtts_v2").to(
                    settings.tts_device
                )
    return _model


def waveform_to_pcm16(waveform) -> bytes:
    """Converts XTTS's float waveform output into little-endian 16-bit PCM
    bytes — the same wire format audio/stt.py consumes on the way in, so
    both directions of the voice pipeline share one audio representation.
    """
    samples = np.asarray(waveform, dtype=np.float32)
    clipped = np.clip(samples, -1.0, 1.0)
    return (clipped * 32767.0).astype("<i2").tobytes()


def synthesize(text: str) -> bytes:
    """Synthesizes `text` in one batch call and returns the full utterance as
    PCM16 mono, SAMPLE_RATE Hz bytes.

    Not incremental: XTTS does have a lower-level streaming inference API
    (`inference_stream`) that yields audio chunks as they're generated, but
    it trades away the simplicity/reliability of the standard `tts()` call
    for a latency win that wasn't worth the extra surface area for this
    pass. The caller (api/tts.py) still streams the *resulting* bytes to the
    client in chunks over the wire, which is what actually matters for that
    endpoint's client — generation itself just isn't incremental.
    """
    if not text.strip():
        return b""

    model = _get_model()
    waveform = model.tts(text=text, language=settings.tts_language, speaker=settings.tts_speaker)
    return waveform_to_pcm16(waveform)
