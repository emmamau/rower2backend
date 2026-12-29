#!/usr/bin/env python3
"""
Contrôleur Telegram (long-polling async via aiohttp) pour le simulateur RowerRace.

Permet de piloter l'essaim d'invités temporaires (1 à 100 kayaks) depuis Telegram :
  - /sim <PIN> <nb_joueurs> <mm:ss>  (ex. /sim A8K9Z 15 1:55)
  - Format rapide mobile sans slash  : A8K9Z 15 1:55
  - /status                          : état en direct de la simulation
  - /stop                            : arrêt immédiat et nettoyage des kayaks
  - /backend [url]                   : voir ou changer l'URL backend cible
  - /key [cle|clear]                 : définir ou effacer la clé admin anti-triche
  - /id                              : afficher son chat_id Telegram
  - /help                            : aide rapide
"""

from __future__ import annotations

import asyncio
import re
import time
from dataclasses import dataclass
from typing import Any, Awaitable, Callable, Dict, List, Optional, Set

import aiohttp

from guest_swarm import (
    FASTEST_PACE_SEC,
    MAX_GUESTS,
    MIN_GUESTS,
    SLOWEST_PACE_SEC,
    format_pace_mmss,
    parse_pace_mmss,
)

TELEGRAM_API_BASE = "https://api.telegram.org"

_PIN_REGEX = re.compile(r"^[A-Z0-9_-]{3,16}$")
_PACE_REGEX = re.compile(r"^\d{1,2}:[0-5]\d$")
_PACE_RANGE_REGEX = re.compile(r"^(\d{1,2}:[0-5]\d)\s*[-/→]\s*(\d{1,2}:[0-5]\d)$")

_HUMAN_FLAG_TOKENS = {
    "humain",
    "humains",
    "human",
    "humans",
    "real",
    "reel",
    "reels",
    "réel",
    "réels",
    "prenom",
    "prenoms",
    "prénom",
    "prénoms",
    "h",
    "-h",
    "--humans",
    "--human",
    "--humains",
    "--humain",
    "--human-names",
}


def _is_human_flag_token(token: str) -> Optional[bool]:
    clean = token.strip().lower()
    if clean in _HUMAN_FLAG_TOKENS:
        return True
    if "=" in clean:
        k, v = clean.split("=", 1)
        if k in ("human", "humans", "humain", "humains", "human_names", "real"):
            return v in ("1", "true", "yes", "oui", "on")
    return None


@dataclass
class ParsedSimRequest:
    pin_code: str
    guest_count: int
    max_pace: str
    max_pace_sec: float
    min_pace: str = "3:30"
    min_pace_sec: float = SLOWEST_PACE_SEC
    human_names: bool = False


@dataclass
class ParsedTelegramCommand:
    action: str  # "sim" | "status" | "stop" | "help" | "id" | "backend" | "key" | "error" | "ignore"
    sim: Optional[ParsedSimRequest] = None
    arg: Optional[str] = None
    error: Optional[str] = None


def parse_allowed_chat_ids(raw: Optional[str]) -> Set[str]:
    """Parse une liste de chat_id séparés par virgules, points-virgules ou espaces."""
    if not raw:
        return set()
    tokens = re.split(r"[\s,;]+", str(raw).strip())
    return {t.strip() for t in tokens if t.strip() and re.fullmatch(r"-?\d+", t.strip())}


def _validate_sim_args(
    pin_raw: str,
    count_raw: str,
    pace_max_raw: str,
    pace_min_raw: Optional[str] = None,
    human_names: bool = False,
) -> ParsedTelegramCommand:
    pin = pin_raw.strip().upper()
    if not _PIN_REGEX.fullmatch(pin):
        return ParsedTelegramCommand(
            action="error",
            error=(
                f"Code PIN invalide : '{pin_raw}'.\n"
                "Attendu : 3 à 16 caractères alphanumériques (ex. A8K9Z).\n"
                "Exemple : /sim A8K9Z 15 1:50 2:20"
            ),
        )

    try:
        guest_count = int(count_raw.strip())
    except ValueError:
        return ParsedTelegramCommand(
            action="error",
            error=(
                f"Nombre de joueurs invalide : '{count_raw}'.\n"
                f"Attendu : un entier entre {MIN_GUESTS} et {MAX_GUESTS}.\n"
                "Exemple : /sim A8K9Z 15 1:50 2:20"
            ),
        )

    if guest_count < MIN_GUESTS or guest_count > MAX_GUESTS:
        return ParsedTelegramCommand(
            action="error",
            error=(
                f"Nombre de joueurs hors plage : {guest_count}.\n"
                f"Plage autorisée : {MIN_GUESTS} à {MAX_GUESTS} joueurs."
            ),
        )

    clean_max = pace_max_raw.strip()
    clean_min = pace_min_raw.strip() if pace_min_raw is not None and pace_min_raw.strip() else None

    # Supporte aussi la notation compacte "1:50-2:20" ou "1:50/2:20"
    if clean_min is None:
        range_match = _PACE_RANGE_REGEX.fullmatch(clean_max)
        if range_match:
            clean_max = range_match.group(1)
            clean_min = range_match.group(2)

    try:
        p1_sec = parse_pace_mmss(clean_max)
        p2_sec = parse_pace_mmss(clean_min) if clean_min is not None else SLOWEST_PACE_SEC
    except ValueError as exc:
        return ParsedTelegramCommand(
            action="error",
            error=f"{exc}\nExemple : /sim A8K9Z 15 1:50 2:20",
        )

    # Réordonne automatiquement : max_pace = plus rapide (sec plus petite), min_pace = plus lente
    fastest_sec = min(p1_sec, p2_sec)
    slowest_sec = max(p1_sec, p2_sec)

    return ParsedTelegramCommand(
        action="sim",
        sim=ParsedSimRequest(
            pin_code=pin,
            guest_count=guest_count,
            max_pace=format_pace_mmss(fastest_sec),
            max_pace_sec=fastest_sec,
            min_pace=format_pace_mmss(slowest_sec),
            min_pace_sec=slowest_sec,
            human_names=bool(human_names),
        ),
    )


def _extract_human_flag(tokens: List[str]) -> tuple[List[str], bool]:
    remaining: List[str] = []
    human_names = False
    for tok in tokens:
        flag = _is_human_flag_token(tok)
        if flag is not None:
            human_names = flag
        else:
            remaining.append(tok)
    return remaining, human_names


def parse_telegram_command(text: Optional[str]) -> ParsedTelegramCommand:
    """
    Parse un message texte Telegram vers une action simulateur.
    Formats acceptés :
      - /sim <PIN> <nb_joueurs> <allure_max> [allure_min] [humain]
      - /sim <PIN> <nb_joueurs> <allure_max>-<allure_min> [humain]
      - <PIN> <nb_joueurs> <allure_max> [allure_min] [humain]  (raccourci sans slash)
      - /status, /stop, /help, /start, /id
      - /backend [url], /key [cle|clear]
    """
    raw = (text or "").strip()
    if not raw:
        return ParsedTelegramCommand(action="ignore")

    # Normalise les virgules / barres verticales utilisées comme séparateurs sur mobile
    parts = [p for p in re.split(r"[\s,|;]+", raw) if p]
    if not parts:
        return ParsedTelegramCommand(action="ignore")

    first = parts[0]
    if first.startswith("/"):
        cmd = first.split("@", 1)[0].lower()
        args = parts[1:]

        if cmd in ("/start", "/help", "/aide"):
            return ParsedTelegramCommand(action="help")
        if cmd == "/id":
            return ParsedTelegramCommand(action="id")
        if cmd in ("/status", "/statut"):
            return ParsedTelegramCommand(action="status")
        if cmd in ("/stop", "/arret", "/cancel"):
            return ParsedTelegramCommand(action="stop")
        if cmd == "/backend":
            return ParsedTelegramCommand(action="backend", arg=args[0].strip() if args else "")
        if cmd == "/key":
            return ParsedTelegramCommand(action="key", arg=args[0].strip() if args else "")
        if cmd in ("/sim", "/simulate", "/swarm"):
            filtered_args, human_names = _extract_human_flag(args)
            if len(filtered_args) < 3:
                return ParsedTelegramCommand(
                    action="error",
                    error=(
                        "Paramètres manquants.\n"
                        "Usage : /sim <PIN> <nb_joueurs> <allure_max> [allure_min] [humain]\n"
                        "Exemple : /sim A8K9Z 15 1:50 2:20 humain\n"
                        f"(joueurs : {MIN_GUESTS}..{MAX_GUESTS}, allures /500m : "
                        f"{format_pace_mmss(FASTEST_PACE_SEC)}..{format_pace_mmss(SLOWEST_PACE_SEC)})"
                    ),
                )
            # Supporte aussi pin=A8K9Z count=15 max=1:50 min=2:20 human=true
            cleaned = [a.split("=", 1)[1] if "=" in a else a for a in filtered_args[:4]]
            pace_min_arg = cleaned[3] if len(cleaned) >= 4 else None
            return _validate_sim_args(cleaned[0], cleaned[1], cleaned[2], pace_min_arg, human_names=human_names)

        return ParsedTelegramCommand(
            action="error",
            error="Commande inconnue. Envoyez /help pour voir les commandes disponibles.",
        )

    # Format court sans slash : "<PIN> <nb_joueurs> <allure_max> [allure_min] [humain]"
    short_parts, human_names = _extract_human_flag(parts)
    if len(short_parts) == 3 and (
        _PACE_REGEX.fullmatch(short_parts[2].strip()) or _PACE_RANGE_REGEX.fullmatch(short_parts[2].strip())
    ):
        return _validate_sim_args(short_parts[0], short_parts[1], short_parts[2], human_names=human_names)
    if (
        len(short_parts) == 4
        and _PACE_REGEX.fullmatch(short_parts[2].strip())
        and _PACE_REGEX.fullmatch(short_parts[3].strip())
    ):
        return _validate_sim_args(
            short_parts[0],
            short_parts[1],
            short_parts[2],
            short_parts[3],
            human_names=human_names,
        )

    return ParsedTelegramCommand(
        action="error",
        error=(
            "Format non reconnu.\n"
            "Envoyez : /sim <PIN> <nb_joueurs> <allure_max> [allure_min] [humain]\n"
            "Ou directement : A8K9Z 15 1:50 2:20 humain\n"
            "Tapez /help pour l'aide complète."
        ),
    )


def format_swarm_status_message(status_data: Dict[str, Any]) -> str:
    running = bool(status_data.get("running"))
    elapsed = status_data.get("elapsed_sec", 0.0)
    err = status_data.get("error")
    snap = status_data.get("snapshot") or {}

    if not snap:
        return "ℹ️ Aucune simulation d'essaim en cours ou récente."

    counts = snap.get("counts") or {}
    metrics = snap.get("metrics") or {}
    pin = snap.get("pin_code", "?")
    total = snap.get("guest_count", 0)
    max_pace = snap.get("max_pace", "?")
    min_pace = snap.get("min_pace", format_pace_mmss(SLOWEST_PACE_SEC))
    state_label = "🟢 En cours" if running else "🏁 Terminée"

    waiting_total = int(counts.get("waiting", 0)) + int(counts.get("countdown", 0))
    errors_total = int(counts.get("errors", counts.get("error", 0)))
    lines = [
        f"🚣 Simulation {state_label} — PIN {pin}",
        f"• Joueurs : {counts.get('created', 0)}/{total} créés (allures {max_pace} → {min_pace}/500m)",
        f"• En attente : {waiting_total} (WS connectés : {counts.get('ws_connected', 0)})",
        f"• En course : {counts.get('racing', 0)} | Arrivés : {counts.get('finished', 0)}",
        f"• Erreurs : {errors_total} | HTTP 429 : {metrics.get('http_429', 0)}",
        f"• Durée : {elapsed}s | Débit : {metrics.get('rps', 0)} req/s (p95 {metrics.get('p95_ms', 0)} ms)",
    ]
    if err:
        lines.append(f"⚠️ Erreur : {err}")
    elif metrics.get("last_error"):
        lines.append(f"⚠️ Dernier avertissement : {metrics.get('last_error')}")
    return "\n".join(lines)


class TelegramSimulatorBot:
    """
    Client Telegram Bot API (long-polling async via aiohttp) branché sur les actions
    d'essaim du serveur FastAPI simulateur.
    """

    def __init__(
        self,
        start_swarm_cb: Callable[[str, int, str, str, bool, Optional[Callable[[Dict[str, Any]], Awaitable[None]]]], Awaitable[Dict[str, Any]]],
        stop_swarm_cb: Callable[[], Awaitable[Dict[str, Any]]],
        get_status_cb: Callable[[], Awaitable[Dict[str, Any]]],
        get_backend_url_cb: Callable[[], str],
        set_backend_url_cb: Callable[[str], str],
        set_load_test_key_cb: Callable[[str], str],
        bot_token: str = "",
        allowed_chat_ids_raw: str = "",
    ):
        self.start_swarm_cb = start_swarm_cb
        self.stop_swarm_cb = stop_swarm_cb
        self.get_status_cb = get_status_cb
        self.get_backend_url_cb = get_backend_url_cb
        self.set_backend_url_cb = set_backend_url_cb
        self.set_load_test_key_cb = set_load_test_key_cb

        self.bot_token: str = (bot_token or "").strip()
        self.allowed_chat_ids_raw: str = (allowed_chat_ids_raw or "").strip()
        self.allowed_chat_ids: Set[str] = parse_allowed_chat_ids(self.allowed_chat_ids_raw)

        self._session: Optional[aiohttp.ClientSession] = None
        self._poll_task: Optional[asyncio.Task] = None
        self._stop_event = asyncio.Event()
        self._update_offset: Optional[int] = None

        self.connected: bool = False
        self.bot_username: Optional[str] = None
        self.last_error: Optional[str] = None
        self.last_command_at: Optional[float] = None
        self.last_command_summary: Optional[str] = None

    @property
    def configured(self) -> bool:
        return bool(self.bot_token)

    def get_status(self) -> Dict[str, Any]:
        masked_token = ""
        if self.bot_token:
            masked_token = (
                f"{self.bot_token[:6]}...{self.bot_token[-4:]}"
                if len(self.bot_token) > 12
                else "***"
            )
        return {
            "configured": self.configured,
            "running": self._poll_task is not None and not self._poll_task.done(),
            "connected": self.connected,
            "bot_username": self.bot_username,
            "token_masked": masked_token,
            "allowed_chat_ids": self.allowed_chat_ids_raw,
            "allowed_count": len(self.allowed_chat_ids),
            "last_error": self.last_error,
            "last_command_at": self.last_command_at,
            "last_command_summary": self.last_command_summary,
        }

    def is_chat_allowed(self, chat_id: str) -> bool:
        if not self.allowed_chat_ids:
            return True
        return str(chat_id).strip() in self.allowed_chat_ids

    async def start(self) -> None:
        if not self.bot_token:
            self.connected = False
            self.bot_username = None
            return
        if self._poll_task is not None and not self._poll_task.done():
            return
        self._stop_event.clear()
        self.last_error = None
        if self._session is None or self._session.closed:
            timeout = aiohttp.ClientTimeout(total=35.0, connect=8.0)
            connector = aiohttp.TCPConnector(force_close=True)
            self._session = aiohttp.ClientSession(timeout=timeout, connector=connector)
        self._poll_task = asyncio.create_task(self._poll_loop())

    async def stop(self) -> None:
        self._stop_event.set()
        if self._poll_task is not None and not self._poll_task.done():
            self._poll_task.cancel()
            try:
                await self._poll_task
            except asyncio.CancelledError:
                pass
        self._poll_task = None
        self.connected = False
        if self._session is not None and not self._session.closed:
            await self._session.close()
        self._session = None

    async def reconfigure(self, bot_token: Optional[str] = None, allowed_chat_ids_raw: Optional[str] = None) -> Dict[str, Any]:
        token_changed = False
        if bot_token is not None:
            clean_token = bot_token.strip()
            if clean_token != self.bot_token:
                self.bot_token = clean_token
                token_changed = True
        if allowed_chat_ids_raw is not None:
            self.allowed_chat_ids_raw = allowed_chat_ids_raw.strip()
            self.allowed_chat_ids = parse_allowed_chat_ids(self.allowed_chat_ids_raw)

        if token_changed:
            await self.stop()
            self._update_offset = None
            self.bot_username = None
            self.last_error = None
            if self.bot_token:
                await self.start()
        elif self.bot_token and (self._poll_task is None or self._poll_task.done()):
            await self.start()

        return self.get_status()

    async def _api_call(self, method: str, payload: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        if not self.bot_token:
            raise RuntimeError("Token Telegram non configuré.")
        if self._session is None or self._session.closed:
            connector = aiohttp.TCPConnector(force_close=True)
            self._session = aiohttp.ClientSession(
                timeout=aiohttp.ClientTimeout(total=35.0, connect=8.0),
                connector=connector,
            )
        url = f"{TELEGRAM_API_BASE}/bot{self.bot_token}/{method}"
        async with self._session.post(url, json=payload or {}) as resp:
            data = await resp.json(content_type=None)
            if resp.status >= 400 or not data.get("ok"):
                desc = data.get("description") or f"HTTP {resp.status}"
                raise RuntimeError(f"Telegram API {method} failed: {desc}")
            return data

    async def send_message(self, chat_id: str, text: str) -> None:
        try:
            await self._api_call(
                "sendMessage",
                {
                    "chat_id": chat_id,
                    "text": text[:4000],
                    "disable_web_page_preview": True,
                },
            )
        except Exception as exc:
            self.last_error = str(exc)

    def _build_help_text(self) -> str:
        return (
            "🚣 Simulateur RowerRace — Commandes Telegram\n\n"
            "• Lancer une simulation :\n"
            "  /sim <PIN> <nb_joueurs> <allure_max> [allure_min] [humain]\n"
            "  ou directement : A8K9Z 15 1:50 2:20 humain\n"
            "  ou avec tiret  : A8K9Z 15 1:50-2:20 humain\n"
            f"  (joueurs : {MIN_GUESTS}..{MAX_GUESTS} | allures /500m : "
            f"{format_pace_mmss(FASTEST_PACE_SEC)}..{format_pace_mmss(SLOWEST_PACE_SEC)}, défaut min 3:30)\n"
            "  Ajoutez « humain » (ou « human ») pour utiliser de vrais prénoms internationaux.\n\n"
            "• /status — Suivi en direct de la simulation\n"
            "• /stop — Arrêter et nettoyer les kayaks simulés\n"
            "• /backend [url] — Voir ou changer le serveur cible\n"
            "• /key [cle|clear] — Définir la clé test de charge admin\n"
            "• /id — Afficher votre chat_id Telegram\n\n"
            f"Backend actuel : {self.get_backend_url_cb()}"
        )

    async def handle_message(self, message: Dict[str, Any]) -> Optional[str]:
        """Traite un objet Message Telegram, exécute la commande et répond au chat."""
        chat = message.get("chat") or {}
        chat_id_raw = chat.get("id")
        if chat_id_raw is None:
            return None
        chat_id = str(chat_id_raw)
        text = str(message.get("text") or "").strip()
        if not text:
            return None

        parsed = parse_telegram_command(text)
        if parsed.action == "ignore":
            return None

        # /id est toujours autorisé pour permettre la configuration initiale de la liste blanche
        if parsed.action == "id":
            reply = f"🆔 Votre chat_id Telegram : {chat_id}"
            await self.send_message(chat_id, reply)
            return reply

        if not self.is_chat_allowed(chat_id):
            reply = f"⛔ Accès refusé (chat_id {chat_id} non autorisé)."
            await self.send_message(chat_id, reply)
            return reply

        self.last_command_at = time.time()
        self.last_command_summary = text[:80]

        if parsed.action == "help":
            reply = self._build_help_text()
            await self.send_message(chat_id, reply)
            return reply

        if parsed.action == "error":
            reply = f"❌ {parsed.error}"
            await self.send_message(chat_id, reply)
            return reply

        if parsed.action == "status":
            status_data = await self.get_status_cb()
            reply = format_swarm_status_message(status_data)
            await self.send_message(chat_id, reply)
            return reply

        if parsed.action == "stop":
            res = await self.stop_swarm_cb()
            reply = f"⏹ {res.get('message', 'Simulation arrêtée.')}"
            await self.send_message(chat_id, reply)
            return reply

        if parsed.action == "backend":
            if not parsed.arg:
                reply = f"🌐 Backend cible actuel : {self.get_backend_url_cb()}"
            elif not (parsed.arg.startswith("http://") or parsed.arg.startswith("https://")):
                reply = "❌ URL invalide. Elle doit commencer par http:// ou https://"
            else:
                updated = self.set_backend_url_cb(parsed.arg)
                reply = f"✅ Backend cible mis à jour : {updated}"
            await self.send_message(chat_id, reply)
            return reply

        if parsed.action == "key":
            if not parsed.arg:
                reply = "🔑 Usage : /key <LTK-XXXX> ou /key clear"
            else:
                val = "" if parsed.arg.lower() == "clear" else parsed.arg
                self.set_load_test_key_cb(val)
                reply = "🔓 Clé test de charge effacée." if not val else "✅ Clé test de charge enregistrée."
            await self.send_message(chat_id, reply)
            return reply

        if parsed.action == "sim" and parsed.sim is not None:
            sim_req = parsed.sim

            async def _on_complete(final_status: Dict[str, Any]) -> None:
                msg = format_swarm_status_message(final_status)
                await self.send_message(chat_id, msg)

            try:
                res = await self.start_swarm_cb(
                    sim_req.pin_code,
                    sim_req.guest_count,
                    sim_req.max_pace,
                    sim_req.min_pace,
                    sim_req.human_names,
                    _on_complete,
                )
            except Exception as exc:
                detail = getattr(exc, "detail", None) or str(exc)
                reply = f"⚠️ Impossible de lancer la simulation : {detail}"
                await self.send_message(chat_id, reply)
                return reply

            pace_range = (
                f"{sim_req.max_pace}/500m"
                if sim_req.guest_count == 1 or sim_req.max_pace == sim_req.min_pace
                else f"{sim_req.max_pace} → {sim_req.min_pace}/500m"
            )
            sample_names = (res.get("status") or {}).get("sample_names") or []
            mode_line = (
                f"• Mode : 👤 Humains internationaux ({', '.join(sample_names[:5])}{'…' if sim_req.guest_count > 5 else ''})\n"
                if sim_req.human_names
                else "• Mode : 🤖 Invités standard (SimGuest_001…)\n"
            )
            reply = (
                f"🚀 Simulation lancée !\n"
                f"• Code PIN : {sim_req.pin_code}\n"
                f"• Joueurs simulés : {sim_req.guest_count}\n"
                f"• Plage d'allures : {pace_range}\n"
                f"{mode_line}"
                f"• Serveur : {self.get_backend_url_cb()}\n\n"
                f"Utilisez /status pour suivre ou /stop pour arrêter."
            )
            if not res.get("success", True) and res.get("message"):
                reply = f"⚠️ {res['message']}"
            await self.send_message(chat_id, reply)
            return reply

        return None

    async def _poll_loop(self) -> None:
        backoff_sec = 2.0
        while not self._stop_event.is_set():
            try:
                if not self.connected:
                    me = await self._api_call("getMe")
                    result = me.get("result") or {}
                    self.bot_username = result.get("username")
                    self.connected = True
                    self.last_error = None
                    print(f"[TelegramBot] Connecté en tant que @{self.bot_username or 'bot'}")
                    # Ignorer les anciens messages en attente au premier démarrage
                    if self._update_offset is None:
                        init_res = await self._api_call(
                            "getUpdates",
                            {"timeout": 0, "limit": 100, "allowed_updates": ["message"]},
                        )
                        init_updates = init_res.get("result") or []
                        if init_updates:
                            self._update_offset = int(init_updates[-1]["update_id"]) + 1

                payload: Dict[str, Any] = {
                    "timeout": 25,
                    "allowed_updates": ["message"],
                }
                if self._update_offset is not None:
                    payload["offset"] = self._update_offset

                res = await self._api_call("getUpdates", payload)
                backoff_sec = 2.0
                for upd in res.get("result") or []:
                    uid = int(upd.get("update_id", 0))
                    self._update_offset = uid + 1
                    msg = upd.get("message")
                    if isinstance(msg, dict):
                        try:
                            await self.handle_message(msg)
                        except Exception as msg_exc:
                            self.last_error = str(msg_exc)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                self.connected = False
                self.last_error = str(exc)
                print(f"[TelegramBot] Erreur polling ({backoff_sec:.0f}s): {exc}")
                try:
                    await asyncio.wait_for(self._stop_event.wait(), timeout=backoff_sec)
                except asyncio.TimeoutError:
                    pass
                backoff_sec = min(30.0, backoff_sec * 1.5)
