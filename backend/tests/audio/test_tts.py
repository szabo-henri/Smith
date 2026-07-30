import numpy as np

from jarvis_backend.audio import tts
from jarvis_backend.config import settings


def test_waveform_to_pcm16_normalizes_and_clips_to_int16_range():
    # 0.5 mid-range plus out-of-range values that must be clipped, not wrapped.
    waveform = np.array([0.0, 0.5, 1.0, -1.0, 2.0, -2.0], dtype=np.float32)

    pcm = tts.waveform_to_pcm16(waveform)
    samples = np.frombuffer(pcm, dtype="<i2")

    assert samples[0] == 0
    assert samples[1] == np.int16(0.5 * 32767)  # truncated, not rounded
    assert samples[2] == 32767
    assert samples[3] == -32767
    # Out-of-range inputs clip to the same bounds as +/-1.0, not overflow/wrap.
    assert samples[4] == 32767
    assert samples[5] == -32767


def test_synthesize_returns_empty_bytes_for_blank_text(monkeypatch):
    # Must short-circuit before touching the model — an empty/blank reply
    # shouldn't force a model load.
    def fail_if_called():
        raise AssertionError("_get_model must not be called for blank text")

    monkeypatch.setattr(tts, "_get_model", fail_if_called)

    assert tts.synthesize("") == b""
    assert tts.synthesize("   ") == b""


def test_synthesize_converts_model_waveform_to_pcm16(monkeypatch):
    class _FakeModel:
        def tts(self, text, language, speaker):
            assert text == "Bonjour Henri."
            assert language == settings.tts_language
            assert speaker == settings.tts_speaker
            return [0.0, 1.0, -1.0]

    monkeypatch.setattr(tts, "_get_model", lambda: _FakeModel())

    result = tts.synthesize("Bonjour Henri.")

    assert result == tts.waveform_to_pcm16([0.0, 1.0, -1.0])
