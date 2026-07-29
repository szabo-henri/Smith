import logging
import threading

import numpy as np
from faster_whisper import WhisperModel

from jarvis_backend.config import settings

logger = logging.getLogger(__name__)

# The wire-level audio format the client always sends (see api/voice.py) —
# fixed by the recording side, not something a caller can vary per request.
SAMPLE_RATE = 16000

_model_lock = threading.Lock()
_model: WhisperModel | None = None


def _get_model() -> WhisperModel:
    """Loads the faster-whisper model on first use and caches it — GPU model
    load takes real time and VRAM, so it must not happen at import time
    (would slow down every test run and dev-server reload whether or not
    voice is ever used).
    """
    global _model
    if _model is None:
        with _model_lock:
            if _model is None:
                logger.info(
                    "loading faster-whisper model %s (device=%s, compute_type=%s)",
                    settings.stt_model_size,
                    settings.stt_device,
                    settings.stt_compute_type,
                )
                _model = WhisperModel(
                    settings.stt_model_size,
                    device=settings.stt_device,
                    compute_type=settings.stt_compute_type,
                )
    return _model


def pcm16_to_waveform(audio_bytes: bytes) -> np.ndarray:
    """Converts little-endian 16-bit PCM samples into the normalized float32
    waveform faster-whisper expects.
    """
    samples = np.frombuffer(audio_bytes, dtype="<i2")
    return samples.astype(np.float32) / 32768.0


def transcribe_pcm16(audio_bytes: bytes) -> str:
    """Runs one-shot transcription over a complete recorded utterance (raw
    PCM16 mono, SAMPLE_RATE Hz). Not incremental: faster-whisper has no true
    partial-decoding mode, so the caller (api/voice.py) buffers a whole
    utterance and calls this once at the end rather than streaming interim
    results.
    """
    if not audio_bytes:
        return ""

    waveform = pcm16_to_waveform(audio_bytes)
    segments, _info = _get_model().transcribe(waveform, language=settings.stt_language)
    return "".join(segment.text for segment in segments).strip()
