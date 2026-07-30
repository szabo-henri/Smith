import numpy as np

from jarvis_backend.audio import stt
from jarvis_backend.config import settings


class _FakeTraversable:
    """Minimal stand-in for what `importlib.resources.files()` returns —
    just enough `/` support to build a fake "lib" subdirectory path.
    """

    def __init__(self, path: str) -> None:
        self.path = path

    def __truediv__(self, other: str) -> "_FakeTraversable":
        return _FakeTraversable(f"{self.path}/{other}")

    def __str__(self) -> str:
        return self.path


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


def test_preload_cuda_libs_skips_on_non_cuda_device(monkeypatch):
    monkeypatch.setattr(settings, "stt_device", "cpu")
    monkeypatch.setattr(stt, "_cuda_libs_preloaded", False)
    monkeypatch.setattr(
        stt.ctypes, "CDLL", lambda *a, **k: (_ for _ in ()).throw(AssertionError("must not load"))
    )

    stt._preload_cuda_libs()

    assert stt._cuda_libs_preloaded is False


def test_preload_cuda_libs_is_idempotent(monkeypatch):
    monkeypatch.setattr(settings, "stt_device", "cuda")
    monkeypatch.setattr(stt, "_cuda_libs_preloaded", True)
    monkeypatch.setattr(
        stt.ctypes, "CDLL", lambda *a, **k: (_ for _ in ()).throw(AssertionError("must not load"))
    )

    stt._preload_cuda_libs()  # must not raise — already-preloaded short-circuit


def test_preload_cuda_libs_loads_every_so_file_by_absolute_path_in_sorted_order(monkeypatch):
    monkeypatch.setattr(settings, "stt_device", "cuda")
    monkeypatch.setattr(stt, "_cuda_libs_preloaded", False)

    monkeypatch.setattr(
        stt.importlib.resources, "files", lambda pkg: _FakeTraversable(f"/fake/{pkg}")
    )
    monkeypatch.setattr(
        stt.glob,
        "glob",
        lambda pattern: {
            "/fake/nvidia.cublas/lib/*.so*": [
                "/fake/nvidia.cublas/lib/libcublasLt.so.12",
                "/fake/nvidia.cublas/lib/libcublas.so.12",
            ],
            "/fake/nvidia.cudnn/lib/*.so*": ["/fake/nvidia.cudnn/lib/libcudnn.so.9"],
        }[pattern],
    )

    loaded: list[tuple[str, int]] = []
    monkeypatch.setattr(
        stt.ctypes, "CDLL", lambda path, mode: loaded.append((path, mode))
    )

    stt._preload_cuda_libs()

    # sorted() within the implementation, not insertion order — "libcublas.so.12"
    # sorts before "libcublasLt.so.12" ('.' < 'L').
    assert loaded == [
        ("/fake/nvidia.cublas/lib/libcublas.so.12", stt.ctypes.RTLD_GLOBAL),
        ("/fake/nvidia.cublas/lib/libcublasLt.so.12", stt.ctypes.RTLD_GLOBAL),
        ("/fake/nvidia.cudnn/lib/libcudnn.so.9", stt.ctypes.RTLD_GLOBAL),
    ]
    assert stt._cuda_libs_preloaded is True


def test_preload_cuda_libs_continues_past_missing_package_and_load_errors(monkeypatch):
    monkeypatch.setattr(settings, "stt_device", "cuda")
    monkeypatch.setattr(stt, "_cuda_libs_preloaded", False)

    def fake_files(pkg: str) -> _FakeTraversable:
        if pkg == "nvidia.cublas":
            raise ModuleNotFoundError(pkg)
        return _FakeTraversable(f"/fake/{pkg}")

    monkeypatch.setattr(stt.importlib.resources, "files", fake_files)
    monkeypatch.setattr(
        stt.glob,
        "glob",
        lambda pattern: [
            "/fake/nvidia.cudnn/lib/bad.so.9",
            "/fake/nvidia.cudnn/lib/good.so.9",
        ],
    )

    def fake_cdll(path: str, mode: int) -> None:
        if "bad" in path:
            raise OSError("boom")

    monkeypatch.setattr(stt.ctypes, "CDLL", fake_cdll)

    stt._preload_cuda_libs()  # must not raise despite the missing package + bad.so failure

    assert stt._cuda_libs_preloaded is True
