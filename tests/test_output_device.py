import sys

from freefall.audio import output_device


def _fake_device(monkeypatch, stream_latency=128):
    frames = {"ltnc": 512, "saft": 0, "fsiz": 64}
    monkeypatch.setattr(sys, "platform", "darwin")

    def fake_read(obj, selector, scope, ctype):
        if selector == "dOut":
            return 512
        if selector == "nsrt":
            return 48000.0
        if selector == "tran":
            return int.from_bytes(b"bltn", "big")
        if selector == "slat":
            if stream_latency is None:
                raise OSError("CoreAudio slat refused")
            return stream_latency
        return frames[selector]

    monkeypatch.setattr(output_device, "_read", fake_read)
    monkeypatch.setattr(output_device, "_stream_ids", lambda dev: [7])


def test_each_term_is_milliseconds_and_the_total_is_their_sum(monkeypatch):
    _fake_device(monkeypatch)
    info = output_device.route()
    assert info is not None
    assert info["transport"] == "bltn"
    assert info["terms_ms"]["device"] == round(512 / 48000 * 1000, 2)
    assert info["total_ms"] == round((512 + 0 + 64 + 128) / 48000 * 1000, 2)
    assert info["complete"] is True


def test_a_refused_stream_term_is_none_and_the_total_says_incomplete(monkeypatch):
    _fake_device(monkeypatch, stream_latency=None)
    info = output_device.route()
    assert info is not None
    assert info["terms_ms"]["stream"] is None
    assert info["total_ms"] == round((512 + 0 + 64) / 48000 * 1000, 2)
    assert info["complete"] is False


def test_matches_the_output_device_reading_on_this_mac():
    if sys.platform != "darwin":
        return
    assert output_device.output_transport() == output_device.output_transport()


def test_off_macos_nothing_is_read(monkeypatch):
    monkeypatch.setattr(sys, "platform", "linux")
    assert output_device.route() is None
