import numpy as np

from jarvis_backend.audio import stt


def test_pcm16_to_waveform_normalizes_to_float32_range():
    # int16 extremes plus zero — must map to [-1.0, ~1.0], not stay as raw ints.
    audio_bytes = np.array([0, 32767, -32768], dtype="<i2").tobytes()

    waveform = stt.pcm16_to_waveform(audio_bytes)

    assert waveform.dtype == np.float32
    assert waveform[0] == 0.0
    assert waveform[1] == np.float32(32767 / 32768)
    assert waveform[2] == np.float32(-1.0)


def test_transcribe_pcm16_returns_empty_string_for_empty_buffer(monkeypatch):
    # Must short-circuit before touching the model — an empty utterance
    # (e.g. the user tapped stop immediately) shouldn't force a model load.
    def fail_if_called():
        raise AssertionError("_get_model must not be called for empty audio")

    monkeypatch.setattr(stt, "_get_model", fail_if_called)

    assert stt.transcribe_pcm16(b"") == ""


def test_transcribe_pcm16_joins_segment_text(monkeypatch):
    class _FakeSegment:
        def __init__(self, text: str) -> None:
            self.text = text

    class _FakeModel:
        def transcribe(self, waveform, language):
            assert language == "fr"
            assert waveform.dtype == np.float32
            return [_FakeSegment(" Bonjour"), _FakeSegment(" Nemo.")], object()

    monkeypatch.setattr(stt, "_get_model", lambda: _FakeModel())

    audio_bytes = np.zeros(10, dtype="<i2").tobytes()
    assert stt.transcribe_pcm16(audio_bytes) == "Bonjour Nemo."
