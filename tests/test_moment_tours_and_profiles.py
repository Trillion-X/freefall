"""Tests for V80-3 & V80-4 thin glue in xdive:
1. `brain_tools.json` declares `let-an-ai-write-a-guided-tour-for-the-moment` and
   `person-profile` as `"from": "registry"` with clean non-duplicate structure.
2. Control socket ops `profile_get`, `profile_set_calibration`, `profile_set_gesture`,
   and `profile_returnable_setups` delegate cleanly to canonical `tools/person-profile`.
3. Control socket ops `moment_tour_brief` and `moment_tour_publish` delegate cleanly to
   canonical `tools/let-an-ai-write-a-guided-tour-for-the-moment`, register dynamic
   AI-written tours into xdive's returnable tour list, and run them through canonical
   `tools/guided-tours` with fail-closed validation.
"""

from __future__ import annotations

import asyncio
import json
import os
from importlib.resources import files
from pathlib import Path

import pytest

from xdive.server import Hub, profiles_and_moment_tours


class FakeSession:
    def __init__(self):
        self.events = []

    async def emit(self, event_type, **payload):
        self.events.append((event_type, payload))


async def _send_control(hub: Hub, req: dict) -> dict:
    reader = asyncio.StreamReader()
    reader.feed_data(json.dumps(req).encode() + b"\n")
    reader.feed_eof()
    chunks = bytearray()

    class FakeWriter:
        def write(self, data):
            chunks.extend(data)

        async def drain(self):
            pass

        def close(self):
            pass

    await hub.control(reader, FakeWriter())
    return json.loads(bytes(chunks).decode())


def _has_canonical_v80_tools() -> bool:
    try:
        profiles_and_moment_tours.moment_tour_script_path()
        profiles_and_moment_tours.person_profile_script_path()
        return True
    except FileNotFoundError:
        return False


def _registry_root() -> Path:
    return Path(os.environ.get("FREEFALL_TOOL_REGISTRY") or (Path.home() / "dev" / "tool-registry"))


# ---------------------------------------------------------------- 1. brain_tools.json declarations


def test_brain_tools_declares_moment_tours_and_person_profile_from_registry():
    raw_text = files("xdive").joinpath("brain_tools.json").read_text(encoding="utf-8")
    data = json.loads(raw_text)
    assert set(data.keys()) == {"_what", "tools"}
    tools = data["tools"]

    tour_row = tools["let-an-ai-write-a-guided-tour-for-the-moment"]
    assert tour_row["from"] == "registry"
    assert "do-work/compose-moment-tour.mjs" in tour_row["files"]
    assert "read-data/tour-authoring-prompt.json" in tour_row["files"]

    profile_row = tools["person-profile"]
    assert profile_row["from"] == "registry"
    assert "do-work/person-profile.mjs" in profile_row["files"]
    assert "read-data/profile-schema.json" in profile_row["files"]


def test_brain_tools_patterns_resolve_canonical_v80_files():
    if not _has_canonical_v80_tools():
        pytest.skip("canonical tool-registry checkout with V80-3/V80-4 tools is unavailable")

    reg_tools = _registry_root() / "tools"
    tools = json.loads(files("xdive").joinpath("brain_tools.json").read_text(encoding="utf-8"))["tools"]
    for name in ("let-an-ai-write-a-guided-tour-for-the-moment", "person-profile"):
        src = reg_tools / name
        assert src.is_dir(), f"missing {src}"
        for pattern in tools[name]["files"]:
            assert [p for p in src.glob(pattern) if p.is_file()], f"{name}: {pattern}"


# ---------------------------------------------------------------- 2. Unified Multimodal Actor Profiles


def test_profile_control_ops_calibrations_gestures_and_returnable_setups(tmp_path):
    if not _has_canonical_v80_tools():
        pytest.skip("canonical tool-registry checkout with V80-3/V80-4 tools is unavailable")
    asyncio.run(_test_profile_control_ops(tmp_path))


async def _test_profile_control_ops(tmp_path: Path):
    profiles_file = tmp_path / "actor-profiles.json"
    hub = Hub(cfg=None, profiles_path=profiles_file)

    # 1. Create & retrieve human profile (defaults to Apache-2.0 caramel-2 0.2s TTFA)
    created = await _send_control(
        hub,
        {
            "op": "profile_get",
            "display_name": "Ana Ruiz",
            "actor_kind": "human",
            "talk_shortcut": "⌥X",
            "create": True,
        },
    )
    assert "error" not in created, created
    profile = created["value"]["profile"]
    actor_id = profile["actor_id"]
    assert actor_id == "human:ana-ruiz"
    assert profile["talk_shortcut"] == "⌥X"
    assert profile["voice_signature"]["preferred_tts_engine"] == "caramel-2"
    assert profile["voice_signature"]["tts_config"]["license"] == "Apache-2.0"
    assert profile["voice_signature"]["tts_config"]["ttfa_seconds"] == 0.2
    assert profile["silent_speech_model_ref"]["tool_id"] == "tool:read-silently-mouthed-words-from-headphone-motion"

    # 2. Check returnable setups (1/5 done via talk_shortcut)
    setups1 = await _send_control(hub, {"op": "profile_returnable_setups", "actor_id": actor_id})
    assert "error" not in setups1, setups1
    assert setups1["value"]["completed_count"] == 1
    assert setups1["value"]["total_count"] == 5

    # 3. Calibrate voice_signature, silent_speech, face_gaze, hand_gestures
    cal_voice = await _send_control(
        hub,
        {
            "op": "profile_set_calibration",
            "actor_id": actor_id,
            "kind": "voice_signature",
            "data": {
                "harmonic_bands": [{"hz": 250, "gain_db": 1.0}, {"hz": 1000, "gain_db": -0.5}],
                "fundamental_hz": 180,
                "preferred_tts_engine": "caramel-2",
                "tts_tone": "warm",
            },
        },
    )
    assert "error" not in cal_voice, cal_voice
    assert cal_voice["value"]["profile"]["voice_signature"]["calibrated"] is True

    cal_silent = await _send_control(
        hub,
        {
            "op": "profile_set_calibration",
            "actor_id": actor_id,
            "kind": "silent_speech",
            "data": {
                "model_ref": "files:blake3:deadbeef",
                "trained_words": ["yes", "stop"],
                "confidence_threshold": 0.85,
            },
        },
    )
    assert "error" not in cal_silent, cal_silent
    assert cal_silent["value"]["profile"]["silent_speech_model_ref"]["model_ref"] == "files:blake3:deadbeef"

    cal_gaze = await _send_control(
        hub,
        {
            "op": "profile_set_calibration",
            "actor_id": actor_id,
            "kind": "face_gaze",
            "data": {
                "affine_matrix": [[1.0, 0.0, 5.0], [0.0, 1.0, -3.0]],
                "accuracy_receipt": {"sample_count": 9, "mean_error_px": 12.5},
            },
        },
    )
    assert "error" not in cal_gaze, cal_gaze
    assert cal_gaze["value"]["profile"]["face_gaze_calibration"]["calibrated"] is True

    cal_gestures = await _send_control(
        hub,
        {
            "op": "profile_set_calibration",
            "actor_id": actor_id,
            "kind": "hand_gestures",
            "data": {},
        },
    )
    assert "error" not in cal_gestures, cal_gestures
    assert cal_gestures["value"]["setups"]["completed_count"] == 5
    assert cal_gestures["value"]["setups"]["all_complete"] is True

    # 4. Custom editable gesture binding
    gest = await _send_control(
        hub,
        {
            "op": "profile_set_gesture",
            "actor_id": actor_id,
            "gesture_id": "snap-mute",
            "action_spec": {"label": "Snap to mute", "action": "pause_mic", "trigger_modality": "audio_gesture"},
        },
    )
    assert "error" not in gest, gest
    assert gest["value"]["profile"]["gesture_bindings"]["snap-mute"]["custom"] is True

    # 5. Fail-closed rejections propagate cleanly
    bad_cal = await _send_control(
        hub,
        {
            "op": "profile_set_calibration",
            "actor_id": actor_id,
            "kind": "face_gaze",
            "data": {"affine_matrix": [[1, 2]]},
        },
    )
    assert "error" in bad_cal

    bad_gest = await _send_control(
        hub,
        {
            "op": "profile_set_gesture",
            "actor_id": actor_id,
            "gesture_id": "bad",
            "action_spec": {"action": "noop", "shell": "rm -rf /"},
        },
    )
    assert "error" in bad_gest

    # 6. Re-calibration bumps revision & AI actors use the exact same unified schema
    recal = await _send_control(
        hub,
        {
            "op": "profile_set_calibration",
            "actor_id": actor_id,
            "calibration_kind": "talk_shortcut",
            "data": {"shortcut": "Fn", "mode": "toggle"},
        },
    )
    assert "error" not in recal, recal
    assert recal["value"]["profile"]["talk_shortcut"] == "Fn"
    assert recal["value"]["profile"]["completed_calibrations"]["talk_shortcut"]["revision"] == 2

    ai_created = await _send_control(
        hub,
        {
            "op": "profile_get",
            "display_name": "Neon",
            "actor_id": "ai:neon",
            "actor_kind": "ai",
            "create": True,
            "activate": False,
        },
    )
    assert "error" not in ai_created, ai_created
    assert ai_created["value"]["profile"]["actor_kind"] == "ai"
    assert sorted(ai_created["value"]["profile"].keys()) == sorted(profile.keys())

    # 7. Persistence across Hub restart
    hub2 = Hub(cfg=None, profiles_path=profiles_file)
    restored = await _send_control(hub2, {"op": "profile_get"})
    assert "error" not in restored, restored
    assert restored["value"]["profile"]["actor_id"] == actor_id
    assert "snap-mute" in restored["value"]["profile"]["gesture_bindings"]


# ---------------------------------------------------------------- 3. AI-Conjured Moment Tours


def test_moment_tour_brief_publish_list_and_live_run(tmp_path):
    if not _has_canonical_v80_tools():
        pytest.skip("canonical tool-registry checkout with V80-3/V80-4 tools is unavailable")
    asyncio.run(_test_moment_tour_flow(tmp_path))


async def _test_moment_tour_flow(tmp_path: Path):
    tours_file = tmp_path / "moment-tours.json"
    hub = Hub(cfg=None, dynamic_tours_path=tours_file)
    session = FakeSession()
    hub.sessions.add(session)

    # Create active profile first so moment_tour_brief reads it automatically
    await _send_control(
        hub,
        {
            "op": "profile_get",
            "display_name": "Nadia Patel",
            "actor_kind": "human",
            "talk_shortcut": "Fn",
            "create": True,
        },
    )

    # 1. moment_tour_brief auto-reads installed capabilities + active profile
    brief_res = await _send_control(
        hub,
        {
            "op": "moment_tour_brief",
            "current_context": {"active_app": "Cursor", "goal": "Review PRs hands-free"},
        },
    )
    assert "error" not in brief_res, brief_res
    brief = brief_res["value"]["brief"]
    assert brief["human_context"]["profile"]["display_name"] == "Nadia Patel"
    assert len(brief["installed_capabilities"]) >= 5
    assert brief["demo_count_range"] == [2, 3]
    assert "conjure 2-3 personally applicable live demos" in brief["prompt_text"]

    # 2. Fail-closed rejection of unsafe / invalid AI-authored tour
    unsafe_res = await _send_control(
        hub,
        {
            "op": "moment_tour_publish",
            "spec": {
                "title": "Unsafe Tour",
                "category": "onboarding",
                "steps": [{"title": "Bad", "body": "<script>alert(1)</script>"}],
            },
        },
    )
    assert "error" in unsafe_res

    bad_cat = await _send_control(
        hub,
        {
            "op": "moment_tour_publish",
            "spec": {
                "title": "Bad Category",
                "category": "not-a-category",
                "steps": [{"title": "Ok", "body": "Ok body"}],
            },
        },
    )
    assert "error" in bad_cat

    # 3. Publish valid AI-authored tour into returnable category -> appears in op:tour list & runs live!
    pub_res = await _send_control(
        hub,
        {
            "op": "moment_tour_publish",
            "authored_by": "ai:neon",
            "spec": {
                "title": "Hands-Free Cursor Review",
                "summary": "2 live demos for Nadia's current review session.",
                "category": "voice-and-gestures",
                "steps": [
                    {
                        "id": "try-fn-voice",
                        "title": "1/2 · Try Fn Voice Wake",
                        "body": "Tap Fn and speak one sentence.",
                        "advance_condition": {
                            "op": "any-of",
                            "args": {
                                "of": [
                                    {"op": "surface-completed", "args": {"completion_ref": "xdive:heard"}},
                                    {"op": "tap-next", "args": {}},
                                ]
                            },
                        },
                    },
                    {
                        "id": "try-pin-note",
                        "title": "2/2 · Pin a Review Note",
                        "body": "Pin a note to screen while reviewing.",
                        "advance_condition": {"op": "tap-next", "args": {}},
                    },
                ],
            },
        },
    )
    assert "error" not in pub_res, pub_res
    tour_id = pub_res["value"]["tour_id"]
    assert tour_id == "moment:hands-free-cursor-review"
    assert pub_res["value"]["category"] == "voice-and-gestures"
    assert pub_res["value"]["returnable"] is True

    # Listed directly inside xdive's returnable tours alongside static tours.json
    listed = await _send_control(hub, {"op": "tour", "action": "list"})
    assert "error" not in listed, listed
    by_id = {t["id"]: t for t in listed["value"]["tours"]}
    assert tour_id in by_id
    assert by_id[tour_id]["category"] == "voice-and-gestures"
    assert by_id[tour_id]["steps"] == 2

    # Start & advance live via canonical tools/guided-tours
    started = await _send_control(hub, {"op": "tour", "action": "start", "tour_id": tour_id})
    assert "error" not in started, started
    assert started["value"]["step"]["id"] == "try-fn-voice"

    advanced = await hub.record_tour_signal("xdive:heard")
    assert advanced is not None
    assert advanced["step"]["id"] == "try-pin-note"

    # Persistence across Hub restart
    hub2 = Hub(cfg=None, dynamic_tours_path=tours_file)
    assert tour_id in hub2.dynamic_tours
    assert hub2.get_tour(tour_id)["title"] == "Hands-Free Cursor Review"
