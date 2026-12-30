#!/usr/bin/env python3
"""
Simulateur CLI d'invités temporaires RowerRace (1 à 100 invités simultanés).

Chaque invité reproduit fidèlement le cycle de vie réel :
  1. Création / embarquement via POST /api/garmin/claim-ticket (deviceToken + ligne d'eau).
  2. Connexion Socket.IO individuelle (identify, join_race) et attente passive
     en WAITING / COUNTDOWN (AUCUN paquet FTMS envoyé avant le départ officiel).
  3. Dès le signal officiel RUNNING/RACING, émission FTMS temps réel sur /api/garmin/boost
     avec la physique Concept2 de store.py et un bruit naturel ±2.5%.
  4. Dès la confirmation serveur FINISHED (HTTP ou WS), arrêt immédiat de la télémétrie,
     leave_race + déconnexion Socket.IO + POST /api/rooms/leave + POST /api/garmin/reset.
  5. Nettoyage propre de tous les invités encore actifs sur Ctrl+C.
"""

from __future__ import annotations

import argparse
import asyncio
import collections
import json
import math
import os
import random
import re
import signal
import sys
import time
import unicodedata
from dataclasses import dataclass, field
from typing import Any, Deque, Dict, List, Optional, Tuple

import aiohttp

try:
    import socketio  # type: ignore
except ImportError:
    socketio = None

# Permet l'import direct de store.py depuis n'importe quel répertoire courant
_SIMULATOR_DIR = os.path.dirname(os.path.abspath(__file__))
if _SIMULATOR_DIR not in sys.path:
    sys.path.insert(0, _SIMULATOR_DIR)

from store import GARMIN_MODELS, ROWER_MODELS, split_to_watts  # noqa: E402

SLOWEST_PACE_SEC = 210.0  # 3:30 / 500m
FASTEST_PACE_SEC = 105.0  # 1:45 / 500m
DEFAULT_PUBLIC_PACE_SEC = 150.0  # 2:30 / 500m
PUBLIC_RACE_PIN = "PUBLIC"
MIN_GUESTS = 1
MAX_GUESTS = 100
DEFAULT_BACKEND_URL = "http://localhost:3000"


def is_public_race_pin(pin_code: Optional[str]) -> bool:
    clean = (pin_code or "").strip().upper()
    return clean in ("", "PUBLIC", "PUBLIQUE", "PUB")

# Vivier de 120 vrais prénoms internationaux (prénom, pays) pour le mode "humains"
INTERNATIONAL_HUMAN_FIRST_NAMES: List[Tuple[str, str]] = [
    # France
    ("Léa", "France"), ("Lucas", "France"), ("Camille", "France"), ("Hugo", "France"),
    ("Chloé", "France"), ("Théo", "France"), ("Manon", "France"), ("Arthur", "France"),
    ("Inès", "France"), ("Jules", "France"), ("Clara", "France"), ("Raphaël", "France"),
    ("Juliette", "France"), ("Antoine", "France"), ("Margaux", "France"), ("Maxime", "France"),
    # Royaume-Uni / Irlande
    ("Oliver", "United Kingdom"), ("Amelia", "United Kingdom"), ("George", "United Kingdom"),
    ("Isla", "United Kingdom"), ("Harry", "United Kingdom"), ("Poppy", "United Kingdom"),
    ("Jack", "United Kingdom"), ("Freya", "United Kingdom"), ("Charlie", "United Kingdom"),
    ("Emily", "United Kingdom"), ("Liam", "Ireland"), ("Aoife", "Ireland"),
    # États-Unis / Canada / Australie / Nouvelle-Zélande
    ("Noah", "United States"), ("Olivia", "United States"), ("Ethan", "United States"),
    ("Ava", "United States"), ("Mason", "United States"), ("Harper", "United States"),
    ("Logan", "Canada"), ("Charlotte", "Canada"), ("Owen", "Canada"), ("Maya", "Canada"),
    ("Lachlan", "Australia"), ("Ruby", "Australia"), ("Cooper", "Australia"), ("Zoe", "New Zealand"),
    # Allemagne / Autriche / Suisse
    ("Lukas", "Germany"), ("Hannah", "Germany"), ("Leon", "Germany"), ("Mia", "Germany"),
    ("Finn", "Germany"), ("Lena", "Germany"), ("Jonas", "Germany"), ("Sophie", "Germany"),
    ("Felix", "Austria"), ("Emilia", "Austria"), ("Moritz", "Switzerland"), ("Nina", "Switzerland"),
    # Espagne / Amérique Latine
    ("Mateo", "Spain"), ("Sofía", "Spain"), ("Alejandro", "Spain"), ("Lucía", "Spain"),
    ("Javier", "Spain"), ("Elena", "Spain"), ("Pablo", "Spain"), ("Carmen", "Spain"),
    ("Diego", "Mexico"), ("Valentina", "Mexico"), ("Santiago", "Argentina"), ("Camila", "Argentina"),
    ("Sebastián", "Colombia"), ("Isabella", "Colombia"), ("Andrés", "Chile"), ("Martina", "Chile"),
    # Italie
    ("Lorenzo", "Italy"), ("Giulia", "Italy"), ("Matteo", "Italy"), ("Chiara", "Italy"),
    ("Alessandro", "Italy"), ("Alice", "Italy"), ("Leonardo", "Italy"), ("Francesca", "Italy"),
    ("Marco", "Italy"), ("Beatrice", "Italy"),
    # Portugal / Brésil
    ("Tiago", "Portugal"), ("Beatriz", "Portugal"), ("João", "Portugal"), ("Mariana", "Portugal"),
    ("Diogo", "Portugal"), ("Lara", "Portugal"), ("Rafael", "Brazil"), ("Gabriela", "Brazil"),
    ("Pedro", "Brazil"), ("Luiza", "Brazil"),
    # Pays-Bas / Belgique / Nordiques
    ("Daan", "Netherlands"), ("Sanne", "Netherlands"), ("Bram", "Netherlands"), ("Lotte", "Netherlands"),
    ("Wouter", "Belgium"), ("Noor", "Belgium"), ("Sven", "Sweden"), ("Astrid", "Sweden"),
    ("Erik", "Norway"), ("Nora", "Norway"), ("Mikkel", "Denmark"), ("Maja", "Denmark"),
    ("Aino", "Finland"), ("Elias", "Finland"),
    # Europe Centrale / Grèce
    ("Jakub", "Poland"), ("Zuzanna", "Poland"), ("Marek", "Czechia"), ("Tereza", "Czechia"),
    ("Nikos", "Greece"), ("Eleni", "Greece"), ("Tomaž", "Slovenia"), ("Petra", "Croatia"),
    # Japon / Corée / Asie
    ("Kenji", "Japan"), ("Yuki", "Japan"), ("Haruto", "Japan"), ("Sakura", "Japan"),
    ("Sora", "Japan"), ("Hana", "Japan"), ("Minjun", "South Korea"), ("Jisoo", "South Korea"),
    ("Rohan", "India"), ("Ananya", "India"), ("Wei", "Singapore"), ("Mei", "Singapore"),
    # Afrique / Maghreb
    ("Youssef", "Morocco"), ("Amina", "Morocco"), ("Karim", "Tunisia"), ("Salma", "Morocco"),
    ("Tariq", "Egypt"), ("Nadia", "Algeria"), ("Kofi", "Ghana"), ("Amadou", "Senegal"),
]


def _slugify_id(raw: str) -> str:
    norm = unicodedata.normalize("NFKD", (raw or "").strip())
    ascii_only = "".join(ch for ch in norm if not unicodedata.combining(ch))
    cleaned = re.sub(r"[^a-zA-Z0-9]+", "", ascii_only.lower())
    return cleaned or "rower"


def generate_international_human_identities(
    count: int,
    rng: Optional[random.Random] = None,
) -> List[Tuple[str, str]]:
    """
    Tire `count` prénoms internationaux réalistes et uniques avec leur pays associé.
    """
    if count < MIN_GUESTS or count > MAX_GUESTS:
        raise ValueError(f"count doit être compris entre {MIN_GUESTS} et {MAX_GUESTS}.")
    gen = rng or random
    pool = list(INTERNATIONAL_HUMAN_FIRST_NAMES)
    gen.shuffle(pool)

    chosen: List[Tuple[str, str]] = []
    seen_names: Dict[str, int] = {}
    for i in range(count):
        first_name, country = pool[i % len(pool)]
        key = first_name.lower()
        occ = seen_names.get(key, 0)
        seen_names[key] = occ + 1
        display_name = first_name if occ == 0 else f"{first_name} {occ + 1}"
        chosen.append((display_name, country))
    return chosen


def parse_pace_mmss(value: str) -> float:
    """Parse une allure 'mm:ss' et valide qu'elle est dans [1:45, 3:30]."""
    raw = value.strip()
    match = re.fullmatch(r"(\d{1,2}):([0-5]\d)", raw)
    if not match:
        raise ValueError(
            f"Format d'allure invalide : '{value}'. Attendu : mm:ss (ex. 1:45 ou 3:30)."
        )
    minutes = int(match.group(1))
    seconds = int(match.group(2))
    total_sec = float(minutes * 60 + seconds)
    if total_sec < FASTEST_PACE_SEC or total_sec > SLOWEST_PACE_SEC:
        raise ValueError(
            f"Allure hors plage : '{value}'. Plage autorisée : 1:45 (plus rapide) à 3:30 (plus lente)."
        )
    return total_sec


def format_pace_mmss(split_sec: float) -> str:
    """Formate une allure en secondes/500m vers 'm:ss'."""
    total = max(0, int(round(split_sec)))
    return f"{total // 60}:{total % 60:02d}"


def compute_guest_paces(
    guest_count: int,
    max_pace_sec: float,
    min_pace_sec: float = SLOWEST_PACE_SEC,
) -> List[float]:
    """
    Répartit linéairement les allures cibles entre l'allure la plus rapide (max_pace_sec)
    et l'allure la plus lente (min_pace_sec, défaut 3:30).
    Si les deux bornes sont inversées, elles sont réordonnées automatiquement.
    - guest_count == 1 -> [fastest]
    - guest_count > 1  -> du plus rapide (fastest) au plus lent (slowest) inclus.
    """
    if guest_count < MIN_GUESTS or guest_count > MAX_GUESTS:
        raise ValueError(f"guestCount doit être compris entre {MIN_GUESTS} et {MAX_GUESTS}.")
    if max_pace_sec < FASTEST_PACE_SEC or max_pace_sec > SLOWEST_PACE_SEC:
        raise ValueError("maxPace doit être compris entre 1:45 et 3:30.")
    if min_pace_sec < FASTEST_PACE_SEC or min_pace_sec > SLOWEST_PACE_SEC:
        raise ValueError("minPace doit être compris entre 1:45 et 3:30.")
    fastest = min(max_pace_sec, min_pace_sec)
    slowest = max(max_pace_sec, min_pace_sec)
    if guest_count == 1:
        return [round(fastest, 1)]
    step = (slowest - fastest) / float(guest_count - 1)
    return [round(fastest + i * step, 1) for i in range(guest_count)]


def load_default_backend_url() -> str:
    """Lit backend_url depuis virtual_watches.json s'il existe, sinon localhost:3000."""
    candidates = [
        os.path.join(_SIMULATOR_DIR, "virtual_watches.json"),
        os.path.join(_SIMULATOR_DIR, "simulator", "virtual_watches.json"),
    ]
    for path in candidates:
        if os.path.exists(path):
            try:
                with open(path, "r", encoding="utf-8") as f:
                    data = json.load(f)
                url = str(data.get("backend_url") or "").strip().rstrip("/")
                if url:
                    return url
            except Exception:
                pass
    return DEFAULT_BACKEND_URL


class SwarmMetrics:
    """Collecteur léger de débit HTTP, latences et erreurs HTTP/WS."""

    def __init__(self, window_sec: float = 3.0):
        self.window_sec = window_sec
        self.req_ts: Deque[float] = collections.deque()
        self.latencies_ms: Deque[float] = collections.deque(maxlen=600)
        self.http_errors: int = 0
        self.http_429: int = 0
        self.ws_errors: int = 0
        self.last_error: str = ""

    def record_http(self, status: int, rtt_ms: float, detail: str = "") -> None:
        now = time.time()
        self.req_ts.append(now)
        self.latencies_ms.append(rtt_ms)
        if status >= 400:
            self.http_errors += 1
            if status == 429:
                self.http_429 += 1
            if detail:
                self.last_error = f"HTTP {status}: {detail}"

    def record_http_exception(self, exc: Exception) -> None:
        self.http_errors += 1
        detail = str(exc).strip()
        label = f"{type(exc).__name__}: {detail}" if detail else type(exc).__name__
        self.last_error = f"HTTP ERR: {label[:60]}"

    def record_ws_error(self, detail: str) -> None:
        self.ws_errors += 1
        self.last_error = f"WS ERR: {detail[:60]}"

    def snapshot(self) -> Dict[str, Any]:
        now = time.time()
        while self.req_ts and now - self.req_ts[0] > self.window_sec:
            self.req_ts.popleft()
        rps = len(self.req_ts) / max(0.5, self.window_sec)
        p95 = 0.0
        if self.latencies_ms:
            s = sorted(self.latencies_ms)
            p95 = s[min(int(len(s) * 0.95), len(s) - 1)]
        return {
            "rps": round(rps, 1),
            "p95_ms": round(p95, 1),
            "http_errors": self.http_errors,
            "http_429": self.http_429,
            "ws_errors": self.ws_errors,
            "last_error": self.last_error,
        }


@dataclass
class GuestRacer:
    index: int
    user_id: str
    user_name: str
    device_id: str
    target_split: float
    target_power: int
    watch_model: str
    rower_model: str
    country: Optional[str] = None

    # Session & salon
    device_token: Optional[str] = None
    race_id: Optional[str] = None
    race_pin: Optional[str] = None
    lane: int = 0
    target_distance: int = 2000

    # État du cycle de vie :
    # INIT -> CREATING -> WAITING -> COUNTDOWN -> RACING -> FINISHED -> CLEANED | ERROR
    state: str = "INIT"
    error_message: Optional[str] = None
    created: bool = False
    cleaned: bool = False
    server_finished: bool = False
    server_dist: float = 0.0
    wait_next_public: bool = False

    # Télémétrie temps réel
    current_distance: float = 0.0
    elapsed_time: float = 0.0
    stroke_count: int = 0
    packet_seq: int = 0
    current_power: float = 0.0
    current_split: float = 0.0
    current_spm: float = 24.0
    current_hr: int = 132
    last_sync_ts: float = 0.0

    # Synchronisation asynchrone
    sio: Any = None
    ws_connected: bool = False
    start_event: asyncio.Event = field(default_factory=asyncio.Event)
    finish_event: asyncio.Event = field(default_factory=asyncio.Event)
    abort_event: asyncio.Event = field(default_factory=asyncio.Event)
    _cleanup_lock: asyncio.Lock = field(default_factory=asyncio.Lock)


class GuestSwarmSimulator:
    def __init__(
        self,
        pin_code: str,
        guest_count: int,
        max_pace_sec: float,
        backend_url: str,
        min_pace_sec: float = SLOWEST_PACE_SEC,
        human_names: bool = False,
        load_test_key: str = "",
        spoof_signature: bool = False,
        stagger_ms: int = 100,
        send_ready: bool = True,
    ):
        self.is_public_race = is_public_race_pin(pin_code)
        self.pin_code = PUBLIC_RACE_PIN if self.is_public_race else pin_code.strip().upper()
        self.guest_count = guest_count
        self.max_pace_sec = min(max_pace_sec, min_pace_sec)
        self.min_pace_sec = max(max_pace_sec, min_pace_sec)
        self.human_names = bool(human_names)
        self.backend_url = backend_url.rstrip("/")
        self.load_test_key = load_test_key.strip()
        self.spoof_signature = spoof_signature
        self.stagger_sec = max(0.0, stagger_ms / 1000.0)
        self.send_ready = send_ready

        self.run_tag = f"{int(time.time()) % 100000}"
        self.metrics = SwarmMetrics()
        self.stop_event = asyncio.Event()
        self.capacity_reached = False
        self.session: Optional[aiohttp.ClientSession] = None
        self._poll_cache: Dict[str, Dict[str, Any]] = {}
        self._poll_lock = asyncio.Lock()

        paces = compute_guest_paces(guest_count, self.max_pace_sec, self.min_pace_sec)
        if self.human_names:
            random.shuffle(paces)
            identities = generate_international_human_identities(guest_count)
            self.guests: List[GuestRacer] = [
                GuestRacer(
                    index=i + 1,
                    user_id=f"{_slugify_id(name)}_{self.run_tag}_{i + 1:02d}",
                    user_name=name,
                    device_id=f"GARMIN_{self.run_tag}_{i + 1:03d}",
                    target_split=pace,
                    target_power=split_to_watts(pace),
                    watch_model=GARMIN_MODELS[i % len(GARMIN_MODELS)],
                    rower_model=ROWER_MODELS[i % len(ROWER_MODELS)],
                    country=country,
                    current_power=float(split_to_watts(pace)),
                    current_split=pace,
                )
                for i, (pace, (name, country)) in enumerate(zip(paces, identities))
            ]
        else:
            self.guests = [
                GuestRacer(
                    index=i + 1,
                    user_id=f"simguest_{self.run_tag}_{i + 1:03d}",
                    user_name=f"SimGuest_{i + 1:03d}",
                    device_id=f"SIM_GUEST_{self.run_tag}_{i + 1:03d}",
                    target_split=pace,
                    target_power=split_to_watts(pace),
                    watch_model=GARMIN_MODELS[i % len(GARMIN_MODELS)],
                    rower_model=ROWER_MODELS[i % len(ROWER_MODELS)],
                    current_power=float(split_to_watts(pace)),
                    current_split=pace,
                )
                for i, pace in enumerate(paces)
            ]

    def _headers(self, guest: Optional[GuestRacer] = None) -> Dict[str, str]:
        headers = {"Content-Type": "application/json"}
        if self.spoof_signature:
            headers["x-garmin-signature"] = "CIQ_OFFICIAL_ROWER_V1"
        if self.load_test_key:
            headers["x-load-test-key"] = self.load_test_key
        if guest:
            headers["x-device-id"] = guest.device_id
            if guest.device_token:
                headers["Authorization"] = f"Bearer {guest.device_token}"
                headers["x-device-token"] = guest.device_token
        return headers

    async def _init_session(self) -> None:
        if self.session is None or self.session.closed:
            limit = max(200, self.guest_count * 3)
            timeout = aiohttp.ClientTimeout(total=10.0, connect=5.0)
            # Sur Windows (ProactorEventLoop), la réutilisation de sockets TLS keep-alive
            # derrière le proxy Render/Cloudflare provoque des blocages jusqu'au TimeoutError.
            # force_close=True garantit des connexions fraîches (<200ms).
            connector = aiohttp.TCPConnector(
                limit=limit,
                limit_per_host=limit,
                force_close=True,
            )
            self.session = aiohttp.ClientSession(timeout=timeout, connector=connector)

    async def _close_session(self) -> None:
        if self.session and not self.session.closed:
            await self.session.close()
            self.session = None

    async def _provision_public_device_token(self, guest: GuestRacer) -> bool:
        """
        Provisionne un jeton de montre temporaire (deviceToken) via le parcours officiel
        POST /api/session/code (guest_cockpit) -> POST /api/session/claim afin que
        POST /api/garmin/boost soit authentifié par verifyDeviceToken sur la course publique.
        """
        assert self.session is not None
        code_url = f"{self.backend_url}/api/session/code"
        code_payload: Dict[str, Any] = {
            "type": "guest_cockpit",
            "playerName": guest.user_name,
        }
        session_code = ""
        last_exc: Optional[Exception] = None
        for attempt in range(2):
            try:
                t0 = time.perf_counter()
                async with self.session.post(code_url, json=code_payload, headers=self._headers(guest)) as resp:
                    rtt = (time.perf_counter() - t0) * 1000
                    data = await resp.json(content_type=None)
                    msg = str(data.get("message") or data.get("error") or "") if isinstance(data, dict) else ""
                    self.metrics.record_http(resp.status, rtt, msg)
                    if resp.status == 200 and isinstance(data, dict) and data.get("success", True):
                        session_code = str(data.get("code") or "").strip().upper()
                        if session_code:
                            break
                    guest.state = "ERROR"
                    guest.error_message = msg or f"HTTP {resp.status} (/api/session/code)"
                    return False
            except Exception as exc:
                last_exc = exc
                if attempt == 0 and not self.stop_event.is_set():
                    await asyncio.sleep(0.4)
                    continue
                self.metrics.record_http_exception(exc)
                guest.state = "ERROR"
                guest.error_message = str(exc)[:60] or type(exc).__name__
                return False

        if not session_code:
            if last_exc is not None:
                self.metrics.record_http_exception(last_exc)
            guest.state = "ERROR"
            guest.error_message = "Code session invité manquant (/api/session/code)"
            return False

        claim_url = f"{self.backend_url}/api/session/claim"
        claim_payload: Dict[str, Any] = {
            "code": session_code,
            "deviceId": guest.device_id,
            "pseudo": guest.user_name,
            "playerName": guest.user_name,
        }
        last_exc = None
        for attempt in range(2):
            try:
                t0 = time.perf_counter()
                async with self.session.post(claim_url, json=claim_payload, headers=self._headers(guest)) as resp:
                    rtt = (time.perf_counter() - t0) * 1000
                    data = await resp.json(content_type=None)
                    msg = str(data.get("message") or data.get("error") or "") if isinstance(data, dict) else ""
                    self.metrics.record_http(resp.status, rtt, msg)
                    if resp.status == 200 and isinstance(data, dict) and data.get("success", True):
                        device_token = str(data.get("deviceToken") or "").strip()
                        if device_token:
                            guest.device_token = device_token
                            if data.get("userId"):
                                guest.user_id = str(data["userId"])
                            claimed_name = data.get("userName") or data.get("playerName")
                            if claimed_name:
                                guest.user_name = str(claimed_name)
                            return True
                    guest.state = "ERROR"
                    guest.error_message = msg or f"HTTP {resp.status} (/api/session/claim)"
                    return False
            except Exception as exc:
                last_exc = exc
                if attempt == 0 and not self.stop_event.is_set():
                    await asyncio.sleep(0.4)
                    continue
                self.metrics.record_http_exception(exc)
                guest.state = "ERROR"
                guest.error_message = str(exc)[:60] or type(exc).__name__
                return False

        if last_exc is not None:
            self.metrics.record_http_exception(last_exc)
        guest.state = "ERROR"
        guest.error_message = "Jeton deviceToken manquant (/api/session/claim)"
        return False

    async def _join_public_guest(self, guest: GuestRacer) -> bool:
        """Étape 1 (Course publique) : appairage invité (deviceToken) puis engagement via POST /api/race/join."""
        assert self.session is not None
        if self.capacity_reached:
            guest.state = "ERROR"
            guest.error_message = "Capacité maximale atteinte pour la course publique"
            return False
        guest.state = "CREATING"
        if not guest.device_token:
            ok_pair = await self._provision_public_device_token(guest)
            if not ok_pair:
                return False
        url = f"{self.backend_url}/api/race/join"
        payload: Dict[str, Any] = {
            "userId": guest.user_id,
            "userName": guest.user_name,
            "deviceId": guest.device_id,
            "deviceToken": guest.device_token,
            "action": "join",
        }
        if guest.country:
            payload["country"] = guest.country
        last_exc: Optional[Exception] = None
        for attempt in range(2):
            try:
                t0 = time.perf_counter()
                async with self.session.post(url, json=payload, headers=self._headers(guest)) as resp:
                    rtt = (time.perf_counter() - t0) * 1000
                    data = await resp.json(content_type=None)
                    msg = str(data.get("message") or data.get("error") or "") if isinstance(data, dict) else ""
                    self.metrics.record_http(resp.status, rtt, msg)

                    if resp.status == 200 and isinstance(data, dict) and data.get("success", True):
                        guest.device_token = data.get("deviceToken") or guest.device_token
                        guest.user_id = str(data.get("userId") or guest.user_id)
                        guest.user_name = str(data.get("userName") or guest.user_name)
                        race_obj = data.get("race") if isinstance(data.get("race"), dict) else {}
                        action = str(data.get("action") or "").strip().lower()
                        guest.created = True
                        guest.race_pin = str(race_obj.get("pinCode") or PUBLIC_RACE_PIN)

                        td = data.get("targetDistance") or race_obj.get("targetDistance")
                        if isinstance(td, (int, float)) and td > 0:
                            guest.target_distance = int(td)

                        if action == "wait_next":
                            # Course publique déjà en cours ou en pause : pré-inscrit pour le prochain départ
                            guest.wait_next_public = True
                            guest.race_id = str(data.get("raceId") or race_obj.get("id") or "")
                            guest.state = "WAITING"
                            return True

                        guest.wait_next_public = False
                        guest.race_id = str(data.get("raceId") or race_obj.get("id") or PUBLIC_RACE_PIN)
                        guest.lane = int(data.get("lane") or guest.index)
                        initial_status = str(
                            race_obj.get("internalStatus")
                            or data.get("internalStatus")
                            or race_obj.get("status")
                            or data.get("status")
                            or ""
                        ).upper()
                        if data.get("isRaceInProgress") is True or initial_status in ("RUNNING", "RACING", "IN_PROGRESS"):
                            guest.state = "RACING"
                            guest.start_event.set()
                        elif initial_status == "COUNTDOWN":
                            guest.state = "COUNTDOWN"
                        else:
                            guest.state = "WAITING"
                        return True

                    guest.state = "ERROR"
                    guest.error_message = msg or f"HTTP {resp.status}"
                    if "capacit" in msg.lower() or "complet" in msg.lower() or "full" in msg.lower():
                        self.capacity_reached = True
                    return False
            except Exception as exc:
                last_exc = exc
                if attempt == 0 and not self.stop_event.is_set():
                    await asyncio.sleep(0.4)
                    continue
                self.metrics.record_http_exception(exc)
                guest.state = "ERROR"
                guest.error_message = str(exc)[:60] or type(exc).__name__
                return False
        if last_exc is not None:
            self.metrics.record_http_exception(last_exc)
            guest.state = "ERROR"
            guest.error_message = str(last_exc)[:60] or type(last_exc).__name__
        return False

    async def _claim_guest(self, guest: GuestRacer) -> bool:
        """Étape 1 : Création de session invité et embarquement (course publique ou salon via PIN)."""
        if self.is_public_race:
            return await self._join_public_guest(guest)
        assert self.session is not None
        if self.capacity_reached:
            guest.state = "ERROR"
            guest.error_message = "Capacité maximale atteinte pour ce salon"
            return False
        guest.state = "CREATING"
        url = f"{self.backend_url}/api/garmin/claim-ticket"
        payload = {
            "pin": self.pin_code,
            "ticketPin": self.pin_code,
            "code": self.pin_code,
            "deviceId": guest.device_id,
            "userId": guest.user_id,
            "userName": guest.user_name,
            "guestName": guest.user_name,
        }
        if guest.country:
            payload["country"] = guest.country
        last_exc: Optional[Exception] = None
        for attempt in range(2):
            try:
                t0 = time.perf_counter()
                async with self.session.post(url, json=payload, headers=self._headers(guest)) as resp:
                    rtt = (time.perf_counter() - t0) * 1000
                    data = await resp.json(content_type=None)
                    msg = str(data.get("message") or data.get("error") or "") if isinstance(data, dict) else ""
                    self.metrics.record_http(resp.status, rtt, msg)

                    if resp.status == 200 and isinstance(data, dict) and data.get("success"):
                        guest.device_token = data.get("deviceToken")
                        guest.user_id = str(data.get("userId") or guest.user_id)
                        guest.user_name = str(data.get("userName") or data.get("guestName") or guest.user_name)
                        race_obj = data.get("race") or {}
                        guest.race_id = str(data.get("raceId") or data.get("roomId") or race_obj.get("id") or self.pin_code)
                        guest.race_pin = str(data.get("pinCode") or race_obj.get("pinCode") or self.pin_code)
                        guest.lane = int(data.get("lane") or guest.index)
                        td = data.get("targetDistance") or race_obj.get("targetDistance")
                        if isinstance(td, (int, float)) and td > 0:
                            guest.target_distance = int(td)
                        guest.created = True

                        initial_status = str(data.get("internalStatus") or data.get("status") or race_obj.get("internalStatus") or "").upper()
                        if initial_status in ("RUNNING", "RACING", "IN_PROGRESS"):
                            guest.state = "RACING"
                            guest.start_event.set()
                        elif initial_status == "COUNTDOWN":
                            guest.state = "COUNTDOWN"
                        else:
                            guest.state = "WAITING"
                        return True

                    guest.state = "ERROR"
                    guest.error_message = msg or f"HTTP {resp.status}"
                    if "capacit" in msg.lower() or "complet" in msg.lower() or "full" in msg.lower():
                        self.capacity_reached = True
                    return False
            except Exception as exc:
                last_exc = exc
                if attempt == 0 and not self.stop_event.is_set():
                    await asyncio.sleep(0.4)
                    continue
                self.metrics.record_http_exception(exc)
                guest.state = "ERROR"
                guest.error_message = str(exc)[:60] or type(exc).__name__
                return False
        if last_exc is not None:
            self.metrics.record_http_exception(last_exc)
            guest.state = "ERROR"
            guest.error_message = str(last_exc)[:60] or type(last_exc).__name__
        return False

    async def _notify_ready(self, guest: GuestRacer) -> None:
        """Notifie éventuellement le salon que le rameur est READY sans envoyer de télémétrie FTMS."""
        if self.is_public_race or not self.send_ready or not guest.race_id or self.session is None:
            return
        url = f"{self.backend_url}/api/rooms/{guest.race_id}/status"
        payload = {
            "roomId": guest.race_id,
            "raceId": guest.race_id,
            "userId": guest.user_id,
            "ready": True,
        }
        if guest.device_token:
            payload["deviceToken"] = guest.device_token
        try:
            t0 = time.perf_counter()
            async with self.session.post(url, json=payload, headers=self._headers(guest)) as resp:
                rtt = (time.perf_counter() - t0) * 1000
                self.metrics.record_http(resp.status, rtt)
                if resp.status == 200:
                    data = await resp.json(content_type=None)
                    if isinstance(data, dict):
                        st = str(data.get("internalStatus") or data.get("status") or "").upper()
                        if st in ("RUNNING", "RACING", "IN_PROGRESS"):
                            guest.start_event.set()
                        elif st == "COUNTDOWN" and guest.state == "WAITING":
                            guest.state = "COUNTDOWN"
        except Exception as exc:
            self.metrics.record_http_exception(exc)

    async def _connect_ws(self, guest: GuestRacer) -> None:
        """Étape 2a : Connexion Socket.IO individuelle + identify + join_race."""
        if socketio is None or not guest.race_id:
            return
        sio = socketio.AsyncClient(
            reconnection=True,
            reconnection_attempts=5,
            reconnection_delay=1,
            logger=False,
            engineio_logger=False,
        )
        guest.sio = sio

        @sio.event
        async def connect():
            guest.ws_connected = True
            try:
                await sio.emit("identify", guest.user_id)
                await sio.emit("join_race", {"raceId": guest.race_id, "userId": guest.user_id})
            except Exception as exc:
                self.metrics.record_ws_error(f"{guest.user_name}: {exc}")

        @sio.event
        async def disconnect():
            guest.ws_connected = False

        @sio.event
        async def connect_error(data):
            guest.ws_connected = False
            self.metrics.record_ws_error(f"{guest.user_name}: connect_error")

        @sio.on("race:status_change")
        async def on_status_change(payload):
            if not isinstance(payload, dict):
                return
            ev_race_id = str(payload.get("raceId") or "")
            if ev_race_id and guest.race_id and ev_race_id != guest.race_id:
                return
            st = str(payload.get("status") or "").upper()
            if st in ("RUNNING", "RACING", "IN_PROGRESS"):
                if not guest.finish_event.is_set() and not guest.abort_event.is_set():
                    guest.state = "RACING"
                    guest.start_event.set()
            elif st == "COUNTDOWN" and guest.state == "WAITING":
                guest.state = "COUNTDOWN"
            elif st in ("COMPLETED", "ABANDONED", "STOPPED"):
                guest.abort_event.set()

        async def _on_player_finished(payload):
            if not isinstance(payload, dict):
                return
            ev_race_id = str(payload.get("raceId") or "")
            if ev_race_id and guest.race_id and ev_race_id != guest.race_id:
                return
            if str(payload.get("userId") or "") == guest.user_id:
                guest.server_finished = True
                guest.server_dist = float(guest.target_distance)
                guest.current_distance = float(guest.target_distance)
                guest.state = "FINISHED"
                guest.finish_event.set()

        sio.on("race:player_finished", _on_player_finished)
        sio.on("player_finished", _on_player_finished)

        try:
            await sio.connect(
                self.backend_url,
                transports=["websocket"],
                wait_timeout=6,
            )
        except Exception as exc:
            guest.ws_connected = False
            self.metrics.record_ws_error(f"{guest.user_name}: {exc}")

    async def _poll_race_status(self, guest: GuestRacer) -> Optional[Dict[str, Any]]:
        """Fallback HTTP léger avec cache partagé (1.2s) pour détecter RUNNING/COMPLETED si WS indisponible."""
        if self.session is None:
            return None
        if not self.is_public_race and not guest.race_id:
            return None
        cache_key = "__PUBLIC__" if self.is_public_race else str(guest.race_id)
        now = time.time()
        async with self._poll_lock:
            cached = self._poll_cache.get(cache_key)
            if cached and (now - cached.get("_ts", 0.0) < 1.2):
                return cached

            url = (
                f"{self.backend_url}/api/race/next"
                if self.is_public_race
                else f"{self.backend_url}/api/v1/races/private/{guest.race_id}"
            )
            try:
                t0 = time.perf_counter()
                async with self.session.get(url, headers=self._headers(guest)) as resp:
                    rtt = (time.perf_counter() - t0) * 1000
                    self.metrics.record_http(resp.status, rtt)
                    if resp.status == 200:
                        data = await resp.json(content_type=None)
                        race = data.get("race") if isinstance(data, dict) else {}
                        if not isinstance(race, dict):
                            race = data if isinstance(data, dict) else {}
                        info = {
                            "_ts": now,
                            "raceId": str(race.get("id") or data.get("raceId") or ""),
                            "isPostRacePause": bool(data.get("isPostRacePause") if isinstance(data, dict) else False),
                            "status": str(race.get("internalStatus") or data.get("internalStatus") or race.get("status") or data.get("status") or "").upper(),
                            "targetDistance": race.get("targetDistance") or data.get("targetDistance"),
                        }
                        self._poll_cache[cache_key] = info
                        return info
            except Exception as exc:
                self.metrics.record_http_exception(exc)
        return None

    async def _wait_for_start(self, guest: GuestRacer) -> bool:
        """Étape 2b : Attente passive stricte (ZERO télémétrie FTMS) jusqu'à RUNNING."""
        while not self.stop_event.is_set() and not guest.start_event.is_set() and not guest.abort_event.is_set():
            poll_interval = 3.0 if (guest.ws_connected and not guest.wait_next_public) else 1.2
            try:
                await asyncio.wait_for(guest.start_event.wait(), timeout=poll_interval)
                break
            except asyncio.TimeoutError:
                pass

            if self.stop_event.is_set() or guest.abort_event.is_set():
                return False

            info = await self._poll_race_status(guest)
            if not info:
                continue
            td = info.get("targetDistance")
            if isinstance(td, (int, float)) and td > 0:
                guest.target_distance = int(td)
            st = info.get("status") or ""
            live_race_id = str(info.get("raceId") or "")

            if self.is_public_race and guest.wait_next_public:
                # Pré-inscrit sur le prochain départ : adopter la nouvelle course dès qu'elle entre en LOBBY/COUNTDOWN
                if (
                    live_race_id
                    and not info.get("isPostRacePause")
                    and live_race_id != guest.race_id
                    and st in ("LOBBY", "WAITING", "COUNTDOWN")
                ):
                    guest.race_id = live_race_id
                    guest.wait_next_public = False
                    guest.state = "COUNTDOWN" if st == "COUNTDOWN" else "WAITING"
                    if guest.sio is not None and guest.ws_connected:
                        try:
                            await guest.sio.emit("join_race", {"raceId": guest.race_id, "userId": guest.user_id})
                        except Exception:
                            pass
                    elif guest.sio is None:
                        await self._connect_ws(guest)
                continue

            if self.is_public_race and live_race_id and guest.race_id and guest.race_id != PUBLIC_RACE_PIN and live_race_id != guest.race_id:
                guest.abort_event.set()
                return False

            if st in ("RUNNING", "RACING", "IN_PROGRESS"):
                guest.state = "RACING"
                guest.start_event.set()
                break
            elif st == "COUNTDOWN" and guest.state == "WAITING":
                guest.state = "COUNTDOWN"
            elif st in ("COMPLETED", "ABANDONED", "STOPPED"):
                guest.abort_event.set()
                return False

        return guest.start_event.is_set() and not self.stop_event.is_set() and not guest.abort_event.is_set()

    def _adaptive_send_interval(self) -> float:
        """Cadence d'envoi FTMS adaptée au nombre de kayaks pour éviter de saturer le backend."""
        if self.guest_count <= 25:
            return 1.5
        if self.guest_count <= 50:
            return 2.5
        return 3.5

    async def _send_ftms(self, guest: GuestRacer, status: str) -> None:
        """Envoie un paquet FTMS temps réel sur POST /api/garmin/boost."""
        if self.session is None or not guest.race_id or not guest.device_token:
            return
        url = f"{self.backend_url}/api/garmin/boost"
        send_dist = float(guest.target_distance) if (status == "finished" or guest.current_distance >= guest.target_distance) else guest.current_distance
        send_power = round(guest.current_power)
        send_split = round(guest.current_split)
        send_spm = round(guest.current_spm, 1)
        guest.packet_seq += 1
        elapsed_ms = max(0, int(round(guest.elapsed_time * 1000.0)))

        payload = {
            "raceId": guest.race_id,
            "userId": guest.user_id,
            "userName": guest.user_name,
            "deviceId": guest.device_id,
            "seq": guest.packet_seq,
            "timestamp": int(time.time() * 1000),
            "elapsedTime": round(guest.elapsed_time, 2),
            "elapsedTimeMs": elapsed_ms,
            "currentDistance": round(send_dist),
            "instantPower": send_power,
            "instantPace": send_split,
            "strokeRate": send_spm,
            "spm": send_spm,
            "status": status,
            "targetDistance": guest.target_distance,
            "metrics": {
                "distanceM": round(send_dist),
                "splitSec": send_split,
                "powerWatts": send_power,
                "strokeRate": send_spm,
                "spm": send_spm,
                "heartRate": guest.current_hr,
            },
            "watchModel": guest.watch_model,
            "rowerModel": guest.rower_model,
        }
        if guest.device_token:
            payload["deviceToken"] = guest.device_token
        if guest.country:
            payload["country"] = guest.country
        try:
            t0 = time.perf_counter()
            async with self.session.post(url, json=payload, headers=self._headers(guest)) as resp:
                rtt = (time.perf_counter() - t0) * 1000
                data = await resp.json(content_type=None)
                msg = str(data.get("message") or data.get("error") or "") if isinstance(data, dict) else ""
                self.metrics.record_http(resp.status, rtt, msg)
                guest.last_sync_ts = time.monotonic()

                if resp.status == 200 and isinstance(data, dict):
                    server_dist = data.get("normDistM")
                    if isinstance(server_dist, (int, float)):
                        guest.server_dist = float(server_dist)
                        if server_dist > guest.current_distance:
                            guest.current_distance = float(server_dist)
                    if data.get("isFinished"):
                        guest.server_finished = True
                        guest.server_dist = float(guest.target_distance)
                        guest.current_distance = float(guest.target_distance)
                        guest.state = "FINISHED"
                        guest.finish_event.set()
                elif resp.status in (401, 403, 410):
                    guest.state = "ERROR"
                    guest.error_message = msg or f"HTTP {resp.status}"
                    guest.abort_event.set()
        except Exception as exc:
            self.metrics.record_http_exception(exc)

    async def _run_race(self, guest: GuestRacer) -> None:
        """
        Étape 3 : Simulation FTMS autonome (Concept2 + bruit ±2.5%) jusqu'à FINISHED.
        Utilise l'horloge murale réelle (time.monotonic) afin que la latence HTTP
        ne ralentisse jamais la progression réelle des kayaks.
        """
        guest.state = "RACING"
        guest.elapsed_time = 0.0
        guest.current_distance = 0.0
        guest.server_dist = 0.0
        guest.server_finished = False
        guest.stroke_count = 0
        guest.packet_seq = 0
        guest.last_sync_ts = 0.0

        send_interval = self._adaptive_send_interval()
        # Étale le 1er paquet (>= 0.2s pour avoir elapsedTimeMs > 0 et éviter un pic à t=0)
        initial_jitter = (
            random.uniform(0.2, min(1.5, send_interval * 0.5))
            if self.guest_count > 10
            else random.uniform(0.2, 0.4)
        )
        race_start_mono = time.monotonic()
        last_tick_mono = race_start_mono
        next_send_mono = race_start_mono + initial_jitter
        local_finish_reached_mono: Optional[float] = None
        tick_period = 0.5

        while not self.stop_event.is_set() and not guest.finish_event.is_set() and not guest.abort_event.is_set():
            now_mono = time.monotonic()
            real_dt = max(0.0, now_mono - last_tick_mono)
            last_tick_mono = now_mono

            # Physique Concept2 + fluctuation naturelle ±2.5%
            jitter = 1.0 + random.gauss(0.0, 0.025)
            guest.current_power = max(40.0, min(1000.0, float(guest.target_power) * jitter))
            v = math.pow(guest.current_power / 2.80, 1.0 / 3.0)
            guest.current_split = round(500.0 / max(0.5, v), 1)
            spm_base = 18.0 + 0.45 * math.sqrt(guest.current_power)
            guest.current_spm = max(18.0, min(38.0, spm_base + random.uniform(-0.8, 0.8)))

            if real_dt > 0.0:
                if random.random() < min(1.0, (guest.current_spm / 60.0) * real_dt):
                    guest.stroke_count += 1
                guest.current_distance += v * real_dt

            guest.elapsed_time = max(0.0, now_mono - race_start_mono)
            progress = min(1.0, guest.current_distance / max(100, guest.target_distance))
            guest.current_hr = int(130 + 45.0 * progress + random.randint(-1, 1))

            local_reached_target = guest.current_distance >= guest.target_distance
            if local_reached_target:
                guest.current_distance = float(guest.target_distance)
                if local_finish_reached_mono is None:
                    local_finish_reached_mono = now_mono

            # Si le serveur est encore derrière la ligne, on continue de ramer et d'envoyer
            # des paquets (status="finished" uniquement quand on a atteint target_distance)
            # jusqu'à confirmation autoritaire `isFinished: true` du serveur (plafond sécurité 45s).
            should_send = (now_mono >= next_send_mono) or (
                local_reached_target and local_finish_reached_mono == now_mono
            )
            if should_send:
                await self._send_ftms(
                    guest,
                    status="finished" if local_reached_target else "in_progress",
                )
                if guest.finish_event.is_set() or guest.server_finished:
                    guest.state = "FINISHED"
                    guest.finish_event.set()
                    break
                if local_finish_reached_mono is not None and (time.monotonic() - local_finish_reached_mono) >= 45.0:
                    # Garde-fou anti-boucle infinie si le backend ne confirme jamais après 45s
                    guest.error_message = (
                        f"Finish timeout (server_dist={guest.server_dist:.0f}/{guest.target_distance}m)"
                    )
                    guest.state = "ERROR"
                    guest.abort_event.set()
                    break
                send_done_mono = time.monotonic()
                send_duration = send_done_mono - now_mono
                # Une fois la distance locale atteinte, cadence accélérée (1.5s) pour obtenir vite isFinished=true
                target_cadence = 1.5 if local_reached_target else send_interval
                remaining_budget = max(0.5, min(target_cadence, 7.0 - send_duration))
                next_send_mono = send_done_mono + remaining_budget * random.uniform(0.9, 1.1)

            sleep_for = min(tick_period, max(0.05, next_send_mono - time.monotonic()))
            await asyncio.sleep(sleep_for)

    async def _cleanup_guest(self, guest: GuestRacer) -> None:
        """
        Étape 4 : Nettoyage propre côté simulateur :
          - leave_race + déconnexion Socket.IO
          - POST /api/rooms/leave
          - POST /api/garmin/reset (révocation du deviceToken temporaire)
        """
        async with guest._cleanup_lock:
            if guest.cleaned:
                return
            guest.cleaned = True

            # 1. WebSocket leave_race + disconnect
            if guest.sio is not None:
                try:
                    if guest.ws_connected and guest.race_id:
                        await guest.sio.emit("leave_race", {"raceId": guest.race_id})
                except Exception:
                    pass
                try:
                    await guest.sio.disconnect()
                except Exception:
                    pass
                guest.sio = None
                guest.ws_connected = False

            if self.session is None:
                return

            # 2. Quitter le salon via HTTP UNIQUEMENT si le kayak a été créé et n'a PAS déjà terminé officiellement
            #    (un kayak qui a franchi la ligne doit rester classé FINISHED sur le podium sans risquer un DNF).
            if guest.created and guest.race_id and not guest.server_finished:
                try:
                    url = f"{self.backend_url}/api/rooms/leave"
                    payload = {
                        "roomId": guest.race_id,
                        "code": guest.race_pin or self.pin_code,
                        "userId": guest.user_id,
                    }
                    if guest.device_token:
                        payload["deviceToken"] = guest.device_token
                    async with self.session.post(url, json=payload, headers=self._headers(guest)) as resp:
                        await resp.read()
                except Exception:
                    pass

            # 3. Révoquer l'appairage temporaire
            if guest.device_token:
                try:
                    url = f"{self.backend_url}/api/garmin/reset"
                    payload = {
                        "deviceToken": guest.device_token,
                        "userId": guest.user_id,
                    }
                    async with self.session.post(url, json=payload, headers=self._headers(guest)) as resp:
                        await resp.read()
                except Exception:
                    pass

            if guest.server_finished:
                guest.state = "FINISHED"
            elif guest.state != "ERROR":
                guest.state = "CLEANED"

    async def _run_guest_lifecycle(self, guest: GuestRacer, start_delay: float) -> None:
        if start_delay > 0:
            try:
                await asyncio.wait_for(self.stop_event.wait(), timeout=start_delay)
                return
            except asyncio.TimeoutError:
                pass

        try:
            ok = await self._claim_guest(guest)
            if not ok or self.stop_event.is_set():
                return

            await self._connect_ws(guest)
            await self._notify_ready(guest)

            started = await self._wait_for_start(guest)
            if started:
                await self._run_race(guest)
        except asyncio.CancelledError:
            pass
        except Exception as exc:
            guest.state = "ERROR"
            guest.error_message = str(exc)[:60]
        finally:
            await self._cleanup_guest(guest)

    def _counts(self) -> Dict[str, int]:
        counts = {
            "created": 0,
            "waiting": 0,
            "countdown": 0,
            "racing": 0,
            "finished": 0,
            "cleaned": 0,
            "errors": 0,
            "ws_connected": 0,
        }
        for g in self.guests:
            if g.created:
                counts["created"] += 1
            if g.cleaned and g.created:
                counts["cleaned"] += 1
            if g.ws_connected:
                counts["ws_connected"] += 1
            if g.state == "WAITING":
                counts["waiting"] += 1
            elif g.state == "COUNTDOWN":
                counts["countdown"] += 1
            elif g.state == "RACING":
                counts["racing"] += 1
            elif g.state == "FINISHED":
                counts["finished"] += 1
            elif g.state == "ERROR":
                counts["errors"] += 1
        return counts

    def get_status_snapshot(self) -> Dict[str, Any]:
        """Retourne un instantané JSON prêt pour l'API web du simulateur."""
        counts = self._counts()
        metrics = self.metrics.snapshot()
        error_samples = [
            f"{g.user_name}: {g.error_message}"
            for g in self.guests
            if g.state == "ERROR" and g.error_message
        ][:5]
        return {
            "pin_code": self.pin_code,
            "is_public_race": self.is_public_race,
            "guest_count": self.guest_count,
            "max_pace": format_pace_mmss(self.max_pace_sec),
            "min_pace": format_pace_mmss(self.min_pace_sec),
            "human_names": self.human_names,
            "sample_names": [g.user_name for g in self.guests[:6]],
            "backend_url": self.backend_url,
            "counts": counts,
            "metrics": metrics,
            "error_samples": error_samples,
        }

    async def _monitor_loop(self) -> None:
        """Affiche un suivi synthétique en temps réel toutes les secondes."""
        while not self.stop_event.is_set():
            c = self._counts()
            m = self.metrics.snapshot()
            line = (
                f"\r[PIN {self.pin_code}] "
                f"Créés: {c['created']:3d}/{self.guest_count:3d} | "
                f"WS: {c['ws_connected']:3d} | "
                f"Attente: {c['waiting']:3d} | "
                f"Countdown: {c['countdown']:3d} | "
                f"RACING: {c['racing']:3d} | "
                f"FINISHED: {c['finished']:3d} | "
                f"Nettoyés: {c['cleaned']:3d} | "
                f"Err HTTP/WS: {m['http_errors']}/{m['ws_errors']} (429:{m['http_429']}) | "
                f"{m['rps']:5.1f} req/s | p95: {m['p95_ms']:5.0f}ms"
            )
            sys.stdout.write(line + "   ")
            sys.stdout.flush()
            await asyncio.sleep(1.0)

    async def run(self) -> int:
        print("=" * 78)
        print("  SIMULATEUR D'INVITÉS TEMPORAIRES ROWERRACE")
        print(f"  Backend cible  : {self.backend_url}")
        print(f"  Code PIN       : {self.pin_code}")
        print(f"  Invités        : {self.guest_count} (SimGuest_001 -> SimGuest_{self.guest_count:03d})")
        print(f"  Plage d'allure : {format_pace_mmss(self.max_pace_sec)} -> {format_pace_mmss(self.min_pace_sec)} / 500m")
        print(f"  Échelonnement  : {int(self.stagger_sec * 1000)} ms")
        if socketio is None:
            print("  [ATTENTION] python-socketio absent -> fallback polling HTTP uniquement.")
        print("=" * 78)

        await self._init_session()
        monitor_task = asyncio.create_task(self._monitor_loop())
        guest_tasks = [
            asyncio.create_task(self._run_guest_lifecycle(g, i * self.stagger_sec))
            for i, g in enumerate(self.guests)
        ]

        try:
            await asyncio.gather(*guest_tasks, return_exceptions=True)
        except asyncio.CancelledError:
            pass
        finally:
            self.stop_event.set()
            monitor_task.cancel()
            try:
                await monitor_task
            except asyncio.CancelledError:
                pass
            # Nettoyage de sécurité pour tout invité encore actif (ex. Ctrl+C)
            await asyncio.gather(
                *(self._cleanup_guest(g) for g in self.guests if not g.cleaned),
                return_exceptions=True,
            )
            await self._close_session()

        c = self._counts()
        m = self.metrics.snapshot()
        print("\n" + "=" * 78)
        print(
            f"  TERMINE | Créés: {c['created']}/{self.guest_count} | "
            f"Nettoyés: {c['cleaned']} | Erreurs invités: {c['errors']} | "
            f"Err HTTP/WS: {m['http_errors']}/{m['ws_errors']} (429: {m['http_429']})"
        )
        if m["last_error"]:
            print(f"  Dernière erreur : {m['last_error']}")
        error_samples = [g for g in self.guests if g.state == "ERROR" and g.error_message][:5]
        for g in error_samples:
            print(f"    - {g.user_name}: {g.error_message}")
        print("=" * 78)
        return 0 if c["errors"] == 0 else 1


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Simule de 1 à 100 invités temporaires rejoignant une course RowerRace via code PIN."
    )
    parser.add_argument("--pin", required=True, help="Code PIN obligatoire du salon / de la course cible.")
    parser.add_argument(
        "--count",
        type=int,
        default=10,
        help="Nombre d'invités temporaires à simuler (1 à 100, défaut: 10).",
    )
    parser.add_argument(
        "--max-pace",
        default="3:30",
        help="Allure maximale (la plus rapide) au format mm:ss entre 1:45 et 3:30 (défaut: 3:30).",
    )
    parser.add_argument(
        "--min-pace",
        default="3:30",
        help="Allure minimale (la plus lente) au format mm:ss entre 1:45 et 3:30 (défaut: 3:30).",
    )
    parser.add_argument(
        "--humans",
        "--human-names",
        dest="human_names",
        action="store_true",
        help="Utilise de vrais prénoms internationaux aléatoires (au lieu de SimGuest_001..).",
    )
    parser.add_argument(
        "--backend-url",
        default=load_default_backend_url(),
        help="URL du backend RowerRace (défaut: virtual_watches.json ou http://localhost:3000).",
    )
    parser.add_argument(
        "--load-test-key",
        default=os.environ.get("LOAD_TEST_KEY", ""),
        help="Clé de test de charge admin (en-tête x-load-test-key) pour le bouclier anti-triche.",
    )
    parser.add_argument(
        "--spoof-signature",
        action="store_true",
        help="Ajoute l'en-tête x-garmin-signature pour le mode camouflage Garmin.",
    )
    parser.add_argument(
        "--stagger-ms",
        type=int,
        default=100,
        help="Délai en ms entre chaque embarquement d'invité (défaut: 100).",
    )
    parser.add_argument(
        "--no-ready",
        action="store_true",
        help="Ne pas envoyer POST /api/rooms/:id/status (ready=true) après l'embarquement.",
    )
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)

    if args.count < MIN_GUESTS or args.count > MAX_GUESTS:
        parser.error(f"--count doit être compris entre {MIN_GUESTS} et {MAX_GUESTS}.")
    try:
        max_pace_sec = parse_pace_mmss(args.max_pace)
        min_pace_sec = parse_pace_mmss(args.min_pace)
    except ValueError as exc:
        parser.error(str(exc))

    simulator = GuestSwarmSimulator(
        pin_code=args.pin,
        guest_count=args.count,
        max_pace_sec=max_pace_sec,
        min_pace_sec=min_pace_sec,
        human_names=bool(args.human_names),
        backend_url=args.backend_url,
        load_test_key=args.load_test_key,
        spoof_signature=bool(args.spoof_signature),
        stagger_ms=args.stagger_ms,
        send_ready=not args.no_ready,
    )

    loop = asyncio.new_event_loop()
    asyncio.set_event_loop(loop)

    def _request_stop():
        if not simulator.stop_event.is_set():
            sys.stdout.write("\n[Ctrl+C] Arrêt demandé, nettoyage propre des invités actifs...\n")
            sys.stdout.flush()
            simulator.stop_event.set()
            for g in simulator.guests:
                g.abort_event.set()

    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, _request_stop)
        except NotImplementedError:
            # Windows ProactorEventLoop fallback
            signal.signal(sig, lambda _s, _f: _request_stop())

    try:
        return loop.run_until_complete(simulator.run())
    except KeyboardInterrupt:
        _request_stop()
        return 130
    finally:
        loop.close()


if __name__ == "__main__":
    raise SystemExit(main())
