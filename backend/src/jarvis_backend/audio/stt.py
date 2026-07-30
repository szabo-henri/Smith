import ctypes
import glob
import importlib.resources
import logging
import sys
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
_cuda_libs_preloaded = False

# ctranslate2 (faster-whisper's backend) dlopens libcublas.so.12 /
# libcudnn*.so.9 by bare name when device="cuda" — it doesn't embed an RPATH
# to them. The nvidia-cublas-cu12 / nvidia-cudnn-cu12 wheels (pulled in
# transitively by ctranslate2) do ship those .so files, but inside this
# venv's site-packages, which is nowhere the system dynamic linker looks by
# default, so that dlopen fails with "Library libcublas.so.12 is not found".
_CUDA_LIB_PACKAGES = ("nvidia.cublas", "nvidia.cudnn")


def _preload_cuda_libs() -> None:
    """Works around the dlopen failure above without requiring
    LD_LIBRARY_PATH to be set in the launching shell.

    Setting os.environ["LD_LIBRARY_PATH"] from inside this process does NOT
    work — confirmed empirically — because glibc's dynamic linker parses
    that variable once at process startup, not on every dlopen() call, so a
    mid-process assignment is silently ignored by later dlopen calls.

    Preloading each .so by its *absolute* path with RTLD_GLOBAL instead
    works: once a library is resident in the process, ctranslate2's later
    bare-name dlopen("libcublas.so.12") for that same file resolves
    immediately against the already-loaded object, without consulting any
    search path at all. Each of these libraries also carries a `$ORIGIN`
    RPATH pointing at its own directory (confirmed via readelf -d), so
    loading them in any order is fine — sibling dependencies (e.g. cublas on
    cublasLt) resolve relative to wherever the file we loaded actually sits,
    not via a global search.

    Locating the lib directories through `importlib.resources` (rather than
    hardcoding a `.venv/lib/pythonX.Y/...` path) keeps this working if the
    Python version or venv location ever changes.
    """
    global _cuda_libs_preloaded
    if _cuda_libs_preloaded or settings.stt_device != "cuda" or sys.platform != "linux":
        return

    for package in _CUDA_LIB_PACKAGES:
        try:
            lib_dir = importlib.resources.files(package) / "lib"
        except ModuleNotFoundError:
            logger.warning("CUDA library package %s is not installed", package)
            continue

        for lib_path in sorted(glob.glob(str(lib_dir / "*.so*"))):
            try:
                ctypes.CDLL(lib_path, mode=ctypes.RTLD_GLOBAL)
            except OSError as exc:
                logger.warning("failed to preload CUDA library %s: %s", lib_path, exc)

    _cuda_libs_preloaded = True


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
                _preload_cuda_libs()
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
