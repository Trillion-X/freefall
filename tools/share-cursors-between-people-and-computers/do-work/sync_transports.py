"""Hybrid Sync Transport Layer (Python) for `share-cursors-between-people-and-computers` (V80-19 #8).

Wire-compatible with `do-work/sync_transports.mjs` and governed by pure DATA in
`read-data/sync-policies.json`.

Transports:
- `local_only`: strict on-device dispatch; zero network egress.
- `tailscale_p2p`: zero-relay direct peer mesh over Tailscale (100.64.0.0/10,
  fd7a:115c:a1e0::/48, *.ts.net MagicDNS), RFC1918 LAN, or loopback with
  HMAC-SHA256 capability tokens & signed envelopes.
- `cloud_sync`: provider-agnostic signed delta & snapshot store (self-hosted or Elestio Postgres).
- `hybrid_failover`: prefers zero-COGS `tailscale_p2p`, fails over to `cloud_sync`
  when local mesh peers are unreachable, and recovers when peers return.
"""

from __future__ import annotations

import base64
import copy
import hashlib
import hmac
import ipaddress
import json
import re
import time
import uuid
from pathlib import Path
from typing import Any, Callable
from urllib.parse import urlparse

SYNC_PROTOCOL_VERSION = 1
CAPABILITY_TOKEN_PREFIX = "xdcap1"

POLICY_PATH = Path(__file__).resolve().parents[1] / "read-data" / "sync-policies.json"

_DNS_LABEL_RE = re.compile(r"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$")
_TAILSCALE_CGNAT = ipaddress.ip_network("100.64.0.0/10")
_TAILSCALE_IPV6 = ipaddress.ip_network("fd7a:115c:a1e0::/48")
_LAN_NETWORKS = (
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("192.168.0.0/16"),
)
_LOOPBACK_V4 = ipaddress.ip_network("127.0.0.0/8")


def load_sync_policies(path: Path | None = None) -> dict[str, Any]:
    target = Path(path) if path is not None else POLICY_PATH
    return json.loads(target.read_text(encoding="utf-8"))


DEFAULT_SYNC_POLICIES: dict[str, Any] = load_sync_policies()


class SyncTransportError(RuntimeError):
    def __init__(self, message: str, code: str = "SYNC_TRANSPORT_ERROR") -> None:
        super().__init__(message)
        self.code = code


class TransportAddressError(SyncTransportError):
    def __init__(self, message: str) -> None:
        super().__init__(message, code="INVALID_P2P_ADDRESS")


class EnvelopeVerificationError(SyncTransportError):
    def __init__(self, message: str, code: str = "ENVELOPE_VERIFICATION_FAILED") -> None:
        super().__init__(message, code=code)


class HeavyComputePolicyError(SyncTransportError):
    def __init__(self, message: str) -> None:
        super().__init__(message, code="HEAVY_COMPUTE_LEAK_BLOCKED")


class LocalOnlyPrivacyError(SyncTransportError):
    def __init__(self, message: str) -> None:
        super().__init__(message, code="LOCAL_ONLY_PRIVACY_VIOLATION")


def canonicalize_json(value: Any) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def sha256_hex(data: str | bytes) -> str:
    raw = data.encode("utf-8") if isinstance(data, str) else data
    return hashlib.sha256(raw).hexdigest()


def hmac_sha256_hex(secret: str, message: str | bytes) -> str:
    if not isinstance(secret, str) or not secret:
        raise EnvelopeVerificationError("HMAC secret must be a non-empty string", code="MISSING_SECRET")
    raw = message.encode("utf-8") if isinstance(message, str) else message
    return hmac.new(secret.encode("utf-8"), raw, hashlib.sha256).hexdigest()


def _b64url_encode(text: str) -> str:
    return base64.urlsafe_b64encode(text.encode("utf-8")).decode("ascii").rstrip("=")


def _b64url_decode(token: str) -> str:
    pad = "=" * ((4 - len(token) % 4) % 4)
    return base64.urlsafe_b64decode((token + pad).encode("ascii")).decode("utf-8")


def _extract_host(raw_address: str) -> str | None:
    if not isinstance(raw_address, str):
        return None
    trimmed = raw_address.strip()
    if not trimmed or any(ch.isspace() for ch in trimmed) or "@" in trimmed:
        return None
    if "://" in trimmed:
        parsed = urlparse(trimmed)
        if parsed.username or parsed.password or not parsed.hostname:
            return None
        candidate = parsed.hostname
    elif trimmed.startswith("["):
        end = trimmed.find("]")
        if end < 2:
            return None
        after = trimmed[end + 1 :]
        if after and not re.match(r"^:\d{1,5}$", after):
            return None
        candidate = trimmed[1:end]
    else:
        if trimmed.count(":") == 1:
            host_part, port_part = trimmed.split(":", 1)
            if not port_part.isdigit() or not (1 <= int(port_part) <= 65535):
                return None
            candidate = host_part
        else:
            candidate = trimmed
        if "/" in candidate:
            return None
    return candidate.strip("[]").rstrip(".").lower() or None


def _is_valid_suffix_host(host: str, suffix: str) -> bool:
    if not host.endswith(suffix):
        return False
    prefix = host[: -len(suffix)]
    if not prefix:
        return False
    return all(_DNS_LABEL_RE.match(label) for label in prefix.split("."))


def classify_peer_address(address: str) -> dict[str, Any]:
    host = _extract_host(address)
    if not host:
        return {"ok": False, "host": None, "network": "invalid", "reason": "Malformed or empty peer address"}
    if host == "localhost":
        return {"ok": True, "host": host, "network": "loopback", "reason": "Loopback hostname"}

    # Strict IPv4 (no leading-zero octets)
    parts = host.split(".")
    if len(parts) == 4 and all(p.isdigit() for p in parts):
        if any(len(p) > 1 and p.startswith("0") for p in parts):
            return {"ok": False, "host": host, "network": "invalid", "reason": "Leading-zero IPv4 octet refused"}
        try:
            addr = ipaddress.IPv4Address(host)
        except ValueError:
            return {"ok": False, "host": host, "network": "invalid", "reason": "Invalid IPv4 address"}
        if addr in _TAILSCALE_CGNAT:
            return {"ok": True, "host": host, "network": "tailscale_cgnat", "reason": "Tailscale CGNAT 100.64.0.0/10"}
        if any(addr in net for net in _LAN_NETWORKS):
            return {"ok": True, "host": host, "network": "lan_rfc1918", "reason": "RFC1918 LAN"}
        if addr in _LOOPBACK_V4:
            return {"ok": True, "host": host, "network": "loopback", "reason": "IPv4 loopback"}
        return {
            "ok": False,
            "host": host,
            "network": "public_or_disallowed_ipv4",
            "reason": f"IPv4 {host} is outside Tailscale CGNAT, RFC1918 LAN, and loopback",
        }

    if ":" in host:
        try:
            addr6 = ipaddress.IPv6Address(host.split("%", 1)[0])
        except ValueError:
            return {"ok": False, "host": host, "network": "invalid", "reason": "Invalid IPv6 address"}
        if addr6.is_loopback:
            return {"ok": True, "host": host, "network": "loopback", "reason": "IPv6 loopback ::1"}
        if addr6 in _TAILSCALE_IPV6:
            return {"ok": True, "host": host, "network": "tailscale_ipv6", "reason": "Tailscale IPv6 fd7a:115c:a1e0::/48"}
        return {
            "ok": False,
            "host": host,
            "network": "public_or_disallowed_ipv6",
            "reason": f"IPv6 {host} is outside Tailscale ULA and loopback",
        }

    if _is_valid_suffix_host(host, ".ts.net"):
        return {"ok": True, "host": host, "network": "tailscale_magicdns", "reason": "Tailscale MagicDNS *.ts.net"}
    if _is_valid_suffix_host(host, ".local"):
        return {"ok": True, "host": host, "network": "lan_mdns", "reason": "Local mDNS *.local"}

    return {
        "ok": False,
        "host": host,
        "network": "public_or_disallowed_host",
        "reason": f"Host {host} is not Tailscale (*.ts.net), LAN (*.local), or loopback",
    }


def validate_local_mesh_address(address: str) -> dict[str, Any]:
    res = classify_peer_address(address)
    if not res["ok"]:
        raise TransportAddressError(res["reason"])
    return res


def assert_no_heavy_compute_leak(delta: dict[str, Any], policy: dict[str, Any] = DEFAULT_SYNC_POLICIES) -> dict[str, Any]:
    if not isinstance(delta, dict):
        raise HeavyComputePolicyError("Sync delta must be a dict")
    op = delta.get("op")
    allowed = set(policy.get("allowed_delta_operations", ()))
    forbidden = set(policy.get("forbidden_operations", ()))
    heavy = set((policy.get("heavy_compute_workloads") or {}).keys())

    if not isinstance(op, str) or not op.strip():
        raise HeavyComputePolicyError("Sync delta missing required op")
    if op in forbidden or op in heavy:
        raise HeavyComputePolicyError(f"Operation {op!r} is a local_device workload and may never traverse sync")
    if op not in allowed:
        raise HeavyComputePolicyError(f"Operation {op!r} is not an allowed delta operation")

    payload = delta.get("payload")
    if payload is None:
        payload = {}
    if not isinstance(payload, dict):
        raise HeavyComputePolicyError("Sync delta payload must be a dict")

    forbidden_keys = {k.lower() for k in policy.get("forbidden_payload_keys", ())}

    def _walk(node: Any, path: str, depth: int) -> None:
        if depth > 16:
            raise HeavyComputePolicyError(f"Delta payload nesting too deep at {path}")
        if isinstance(node, (bytes, bytearray, memoryview)):
            raise HeavyComputePolicyError(f"Raw binary bytes blocked at {path}")
        if isinstance(node, str):
            if re.match(r"^data:(audio/[^;]+|video/[^;]+|application/octet-stream);", node, re.IGNORECASE):
                raise HeavyComputePolicyError(f"Raw media data URI blocked at {path}")
            return
        if isinstance(node, list):
            for idx, item in enumerate(node):
                _walk(item, f"{path}[{idx}]", depth + 1)
            return
        if isinstance(node, dict):
            workload = node.get("workload")
            if isinstance(workload, str) and workload.lower() in heavy and node.get("execution") != "local_device":
                raise HeavyComputePolicyError(f"Heavy workload {workload!r} must stay execution='local_device'")
            for k, v in node.items():
                if str(k).lower() in forbidden_keys:
                    raise HeavyComputePolicyError(f"Forbidden heavy-compute field {k!r} blocked at {path}.{k}")
                _walk(v, f"{path}.{k}", depth + 1)

    _walk(payload, "payload", 0)

    max_bytes = int(policy.get("max_delta_payload_bytes", 16384))
    raw_len = len(canonicalize_json(payload).encode("utf-8"))
    if raw_len > max_bytes:
        raise HeavyComputePolicyError(f"Delta payload ({raw_len} bytes) exceeds cap ({max_bytes} bytes)")
    return {"ok": True, "op": op, "byte_length": raw_len}


def issue_room_capability_token(
    *,
    room_id: str,
    actor_id: str,
    secret: str,
    space_id: str | None = None,
    actor_kind: str = "person",
    role: str = "member",
    capabilities: tuple[str, ...] = ("read", "write"),
    issued_at: int | None = None,
    expires_at: int | None = None,
) -> str:
    now_ms = int(time.time() * 1000) if issued_at is None else int(issued_at)
    exp_ms = now_ms + 3600_000 if expires_at is None else int(expires_at)
    claims = {
        "v": SYNC_PROTOCOL_VERSION,
        "roomId": room_id,
        "spaceId": space_id or room_id,
        "actorId": actor_id,
        "actorKind": actor_kind,
        "role": role,
        "capabilities": sorted(set(capabilities)),
        "issuedAt": now_ms,
        "expiresAt": exp_ms,
    }
    encoded = _b64url_encode(canonicalize_json(claims))
    sig = hmac_sha256_hex(secret, f"{CAPABILITY_TOKEN_PREFIX}.{encoded}")
    return f"{CAPABILITY_TOKEN_PREFIX}.{encoded}.{sig}"


def verify_room_capability_token(
    token: str,
    *,
    secret: str,
    expected_room_id: str | None = None,
    required_capability: str | None = None,
    now_ms: int | None = None,
) -> dict[str, Any]:
    if not isinstance(token, str):
        raise EnvelopeVerificationError("Token must be a string", code="MALFORMED_TOKEN")
    parts = token.split(".")
    if len(parts) != 3 or parts[0] != CAPABILITY_TOKEN_PREFIX:
        raise EnvelopeVerificationError("Malformed capability token", code="MALFORMED_TOKEN")
    _, encoded, provided_sig = parts
    expected_sig = hmac_sha256_hex(secret, f"{CAPABILITY_TOKEN_PREFIX}.{encoded}")
    if not hmac.compare_digest(provided_sig, expected_sig):
        raise EnvelopeVerificationError("Capability token signature mismatch", code="INVALID_SIGNATURE")
    claims = json.loads(_b64url_decode(encoded))
    ts = int(time.time() * 1000) if now_ms is None else int(now_ms)
    if ts > int(claims["expiresAt"]):
        raise EnvelopeVerificationError("Capability token expired", code="TOKEN_EXPIRED")
    if expected_room_id and claims.get("roomId") != expected_room_id:
        raise EnvelopeVerificationError("Capability token room mismatch", code="ROOM_MISMATCH")
    if required_capability and required_capability not in (claims.get("capabilities") or []):
        raise EnvelopeVerificationError(f"Missing capability {required_capability!r}", code="MISSING_CAPABILITY")
    return claims


def sign_sync_envelope(
    delta: dict[str, Any],
    *,
    secret: str,
    room_id: str,
    actor_id: str,
    space_id: str | None = None,
    actor_kind: str = "person",
    made_by: str | None = None,
    seq: int = 1,
    sent_at: int | None = None,
    envelope_id: str | None = None,
    capability_token: str | None = None,
    policy: dict[str, Any] = DEFAULT_SYNC_POLICIES,
) -> dict[str, Any]:
    assert_no_heavy_compute_leak(delta, policy)
    payload = copy.deepcopy(delta.get("payload") or {})
    core: dict[str, Any] = {
        "version": SYNC_PROTOCOL_VERSION,
        "envelopeId": envelope_id or f"env:{uuid.uuid4()}",
        "roomId": delta.get("roomId") or room_id,
        "spaceId": delta.get("spaceId") or space_id or room_id,
        "op": delta["op"],
        "actorId": delta.get("actorId") or actor_id,
        "actorKind": delta.get("actorKind") or actor_kind,
        "madeBy": delta.get("madeBy") or made_by or delta.get("actorId") or actor_id,
        "seq": int(seq),
        "sentAt": int(time.time() * 1000) if sent_at is None else int(sent_at),
        "payloadHash": "sha256:" + sha256_hex(canonicalize_json(payload)),
        "payload": payload,
    }
    if capability_token:
        core["capabilityToken"] = capability_token
    sig = "hmac-sha256:" + hmac_sha256_hex(secret, canonicalize_json(core))
    return {**core, "signature": sig}


def verify_sync_envelope(
    envelope: dict[str, Any],
    *,
    secret: str,
    expected_room_id: str | None = None,
    require_capability_token: bool = False,
    now_ms: int | None = None,
    policy: dict[str, Any] = DEFAULT_SYNC_POLICIES,
) -> dict[str, Any]:
    if not isinstance(envelope, dict) or envelope.get("version") != SYNC_PROTOCOL_VERSION:
        raise EnvelopeVerificationError("Malformed envelope", code="MALFORMED_ENVELOPE")
    sig = envelope.get("signature")
    if not isinstance(sig, str) or not sig.startswith("hmac-sha256:"):
        raise EnvelopeVerificationError("Missing hmac-sha256 signature", code="MISSING_SIGNATURE")
    unsigned = {k: v for k, v in envelope.items() if k != "signature"}
    expected_sig = hmac_sha256_hex(secret, canonicalize_json(unsigned))
    if not hmac.compare_digest(sig[len("hmac-sha256:") :], expected_sig):
        raise EnvelopeVerificationError("Envelope HMAC signature mismatch", code="INVALID_SIGNATURE")
    expected_hash = "sha256:" + sha256_hex(canonicalize_json(unsigned.get("payload") or {}))
    if not hmac.compare_digest(str(unsigned.get("payloadHash") or ""), expected_hash):
        raise EnvelopeVerificationError("Payload hash mismatch", code="PAYLOAD_HASH_MISMATCH")
    if expected_room_id and unsigned.get("roomId") != expected_room_id:
        raise EnvelopeVerificationError("Envelope room mismatch", code="ROOM_MISMATCH")
    ts = int(time.time() * 1000) if now_ms is None else int(now_ms)
    skew = int(policy.get("max_envelope_clock_skew_ms", 300_000))
    if abs(ts - int(unsigned.get("sentAt", 0))) > skew:
        raise EnvelopeVerificationError("Clock skew exceeded", code="CLOCK_SKEW_EXCEEDED")
    if require_capability_token or unsigned.get("capabilityToken"):
        claims = verify_room_capability_token(
            str(unsigned.get("capabilityToken") or ""),
            secret=secret,
            expected_room_id=expected_room_id or unsigned.get("roomId"),
            required_capability="write",
            now_ms=ts,
        )
        if claims.get("actorId") != unsigned.get("actorId"):
            raise EnvelopeVerificationError("Envelope actor does not match capability token", code="ACTOR_MISMATCH")
    assert_no_heavy_compute_leak(unsigned, policy)
    return {"ok": True, "envelope": envelope}


class HybridSyncCoordinator:
    """Lightweight Python coordinator matching `HybridSyncTransport` in `sync_transports.mjs`."""

    def __init__(
        self,
        *,
        mode: str = "tailscale_p2p",
        room_id: str = "room:local",
        actor_id: str = "actor:local",
        actor_kind: str = "person",
        secret: str | None = None,
        policy: dict[str, Any] = DEFAULT_SYNC_POLICIES,
    ) -> None:
        if mode not in policy.get("transport_modes", {}):
            raise SyncTransportError(f"Unknown transport mode {mode!r}", code="INVALID_TRANSPORT_MODE")
        self.mode = mode
        self.room_id = room_id
        self.actor_id = actor_id
        self.actor_kind = actor_kind
        self.secret = secret
        self.policy = policy
        self.active_transport = "local_only" if mode == "local_only" else ("cloud_sync" if mode == "cloud_sync" else "tailscale_p2p")
        self._peers: dict[str, dict[str, Any]] = {}
        self._cloud_rows: list[dict[str, Any]] = []
        self._seq = 0
        self._capability = (
            issue_room_capability_token(room_id=room_id, actor_id=actor_id, actor_kind=actor_kind, secret=secret)
            if secret and mode != "local_only"
            else None
        )

    def add_peer(self, peer_id: str, address: str, *, send_fn: Callable[[dict[str, Any]], None] | None = None) -> dict[str, Any]:
        if self.mode == "local_only":
            raise LocalOnlyPrivacyError("Cannot add remote peer in local_only mode")
        info = validate_local_mesh_address(address)
        rec = {"peer_id": peer_id, "address": address, "network": info["network"], "send_fn": send_fn, "status": "connected"}
        self._peers[peer_id] = rec
        return {k: v for k, v in rec.items() if k != "send_fn"}

    def send_delta(self, delta: dict[str, Any]) -> dict[str, Any]:
        assert_no_heavy_compute_leak(delta, self.policy)
        self._seq += 1
        if self.mode == "local_only":
            return {"ok": True, "transport": "local_only", "network_egress": False, "seq": self._seq, "delta": delta}
        assert self.secret is not None
        env = sign_sync_envelope(
            delta,
            secret=self.secret,
            room_id=self.room_id,
            actor_id=self.actor_id,
            actor_kind=self.actor_kind,
            seq=self._seq,
            capability_token=self._capability,
            policy=self.policy,
        )
        if self.active_transport == "tailscale_p2p":
            delivered = []
            for pid, peer in self._peers.items():
                try:
                    if peer["send_fn"] is not None:
                        peer["send_fn"](env)
                    delivered.append(pid)
                except Exception:
                    peer["status"] = "offline"
            if delivered:
                return {"ok": True, "transport": "tailscale_p2p", "delivered_to": delivered, "envelope": env}
            if self.mode == "hybrid_failover":
                self.active_transport = "cloud_sync"
                self._cloud_rows.append(env)
                return {"ok": True, "transport": "cloud_sync", "failovered_from": "tailscale_p2p", "envelope": env}
            return {"ok": False, "transport": "tailscale_p2p", "delivered_to": [], "envelope": env}
        self._cloud_rows.append(env)
        return {"ok": True, "transport": "cloud_sync", "envelope": env}
