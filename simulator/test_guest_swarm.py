import asyncio
import os
import sys
import unittest
from unittest.mock import AsyncMock

SIMULATOR_DIR = os.path.dirname(os.path.abspath(__file__))
if SIMULATOR_DIR not in sys.path:
    sys.path.insert(0, SIMULATOR_DIR)

from guest_swarm import (  # noqa: E402
    FASTEST_PACE_SEC,
    INTERNATIONAL_HUMAN_FIRST_NAMES,
    SLOWEST_PACE_SEC,
    GuestSwarmSimulator,
    build_arg_parser,
    compute_guest_paces,
    format_pace_mmss,
    generate_international_human_identities,
    parse_pace_mmss,
)


class TestGuestSwarm(unittest.TestCase):
    def test_parse_pace_mmss_valid(self):
        self.assertEqual(parse_pace_mmss("1:45"), FASTEST_PACE_SEC)
        self.assertEqual(parse_pace_mmss("3:30"), SLOWEST_PACE_SEC)
        self.assertEqual(parse_pace_mmss("2:05"), 125.0)
        self.assertEqual(format_pace_mmss(105.0), "1:45")
        self.assertEqual(format_pace_mmss(210.0), "3:30")

    def test_parse_pace_mmss_invalid(self):
        for bad in ("1:44", "3:31", "0:50", "abc", "2:60", ""):
            with self.assertRaises(ValueError, msg=f"Should reject {bad}"):
                parse_pace_mmss(bad)

    def test_compute_guest_paces_single(self):
        self.assertEqual(compute_guest_paces(1, 120.0), [120.0])

    def test_compute_guest_paces_distribution_10_and_100(self):
        p10 = compute_guest_paces(10, FASTEST_PACE_SEC)
        self.assertEqual(len(p10), 10)
        self.assertEqual(p10[0], FASTEST_PACE_SEC)
        self.assertEqual(p10[-1], SLOWEST_PACE_SEC)
        self.assertEqual(len(set(p10)), 10)

        p100 = compute_guest_paces(100, FASTEST_PACE_SEC)
        self.assertEqual(len(p100), 100)
        self.assertEqual(p100[0], FASTEST_PACE_SEC)
        self.assertEqual(p100[-1], SLOWEST_PACE_SEC)
        self.assertEqual(len(set(p100)), 100)

    def test_compute_guest_paces_custom_min_max_and_auto_order(self):
        # 5 kayaks répartis entre 1:50 (110s) et 2:30 (150s)
        p5 = compute_guest_paces(5, 110.0, 150.0)
        self.assertEqual(p5, [110.0, 120.0, 130.0, 140.0, 150.0])

        # Même résultat si l'utilisateur inverse les deux bornes (2:30 puis 1:50)
        p5_inv = compute_guest_paces(5, 150.0, 110.0)
        self.assertEqual(p5_inv, [110.0, 120.0, 130.0, 140.0, 150.0])

        # Même allure max et min -> tous les kayaks à la même allure
        p3_same = compute_guest_paces(3, 120.0, 120.0)
        self.assertEqual(p3_same, [120.0, 120.0, 120.0])

    def test_compute_guest_paces_bounds(self):
        with self.assertRaises(ValueError):
            compute_guest_paces(0, 120.0)
        with self.assertRaises(ValueError):
            compute_guest_paces(101, 120.0)
        with self.assertRaises(ValueError):
            compute_guest_paces(5, 120.0, 211.0)

    def test_arg_parser_defaults(self):
        parser = build_arg_parser()
        args = parser.parse_args(["--pin", "ab12c"])
        self.assertEqual(args.pin, "ab12c")
        self.assertEqual(args.count, 10)
        self.assertEqual(args.max_pace, "3:30")
        self.assertEqual(args.min_pace, "3:30")
        self.assertEqual(args.stagger_ms, 100)
        self.assertFalse(args.human_names)

        args_humans = parser.parse_args(["--pin", "ab12c", "--humans"])
        self.assertTrue(args_humans.human_names)

    def test_generate_international_human_identities_unique_and_diverse(self):
        self.assertGreaterEqual(len(INTERNATIONAL_HUMAN_FIRST_NAMES), 100)
        identities = generate_international_human_identities(100)
        self.assertEqual(len(identities), 100)
        names = [name for name, _country in identities]
        countries = {country for _name, country in identities}
        self.assertEqual(len(set(names)), 100)
        self.assertGreaterEqual(len(countries), 15)
        for name, country in identities:
            self.assertTrue(name and not name.startswith("SimGuest_"))
            self.assertTrue(country)

    def test_guest_swarm_simulator_human_names_mode(self):
        sim = GuestSwarmSimulator(
            pin_code="A8K9Z",
            guest_count=12,
            max_pace_sec=110.0,
            min_pace_sec=140.0,
            backend_url="http://localhost:3000",
            human_names=True,
        )
        self.assertTrue(sim.human_names)
        names = [g.user_name for g in sim.guests]
        self.assertEqual(len(set(names)), 12)
        for g in sim.guests:
            self.assertFalse(g.user_name.startswith("SimGuest_"))
            self.assertTrue(g.country)
            self.assertGreaterEqual(g.target_split, 110.0)
            self.assertLessEqual(g.target_split, 140.0)
            self.assertTrue(g.device_id.startswith("GARMIN_"))
        snap = sim.get_status_snapshot()
        self.assertTrue(snap["human_names"])
        self.assertEqual(len(snap["sample_names"]), 6)
        self.assertEqual(snap["sample_names"], names[:6])

    def test_no_ftms_sent_during_waiting_until_start(self):
        async def _run():
            sim = GuestSwarmSimulator(
                pin_code="ABC12",
                guest_count=2,
                max_pace_sec=120.0,
                backend_url="http://localhost:3000",
            )
            guest = sim.guests[0]
            guest.race_id = "race_1"
            guest.ws_connected = True
            sim._send_ftms = AsyncMock()
            sim._poll_race_status = AsyncMock(return_value={"status": "WAITING"})

            wait_task = asyncio.create_task(sim._wait_for_start(guest))
            await asyncio.sleep(0.05)
            # Aucun FTMS tant que la course est en WAITING
            sim._send_ftms.assert_not_called()
            # Déclenchement du signal officiel
            guest.state = "RACING"
            guest.start_event.set()
            started = await wait_task
            self.assertTrue(started)
            sim._send_ftms.assert_not_called()

        asyncio.run(_run())

    def test_run_race_uses_real_wall_clock_under_http_latency(self):
        """
        Vérifie que la latence réseau de _send_ftms ne ralentit PAS la progression réelle :
        à 1:50/500m (~4.545 m/s), un kayak doit couvrir ~4.5 m/s en temps réel même si
        les requêtes HTTP prennent du temps, et envoyer seq strictement croissant + elapsedTimeMs.
        """
        async def _run():
            sim = GuestSwarmSimulator(
                pin_code="FAST1",
                guest_count=1,
                max_pace_sec=110.0,  # 1:50 / 500m -> ~4.545 m/s
                min_pace_sec=110.0,
                backend_url="http://localhost:3000",
            )
            guest = sim.guests[0]
            guest.race_id = "race_fast"
            guest.device_token = "tok_1"
            guest.target_distance = 10  # ~2.2s à 4.545 m/s

            sent_payloads = []

            class _FakeResp:
                def __init__(self, payload):
                    self.status = 200
                    self._payload = payload

                async def __aenter__(self):
                    return self

                async def __aexit__(self, *args):
                    return False

                async def json(self, content_type=None):
                    is_done = self._payload.get("status") == "finished"
                    return {
                        "accepted": True,
                        "normDistM": self._payload.get("currentDistance", 0),
                        "isFinished": is_done,
                    }

            class _FakeSession:
                def post(self, url, json=None, headers=None):
                    sent_payloads.append(dict(json))
                    return _FakeResp(dict(json))

            sim.session = _FakeSession()
            orig_send = sim._send_ftms

            async def slow_send(g, status):
                # Simule une latence réseau de 0.35s par paquet HTTP
                await asyncio.sleep(0.35)
                await orig_send(g, status)

            sim._send_ftms = slow_send  # type: ignore[method-assign]

            t0 = asyncio.get_running_loop().time()
            await asyncio.wait_for(sim._run_race(guest), timeout=6.0)
            wall_sec = asyncio.get_running_loop().time() - t0

            # 10 m à ~4.545 m/s doit finir en ~2.2s (avec marge jitter/latence finale < 3.5s)
            self.assertLess(wall_sec, 3.5)
            self.assertGreaterEqual(len(sent_payloads), 2)
            # seq strictement croissant (jamais de stalePacket)
            seqs = [p["seq"] for p in sent_payloads]
            self.assertEqual(seqs, list(range(1, len(seqs) + 1)))
            # elapsedTimeMs présent et cohérent avec le temps réel
            self.assertIn("elapsedTimeMs", sent_payloads[-1])
            self.assertGreaterEqual(sent_payloads[-1]["elapsedTimeMs"], 1500)
            self.assertTrue(guest.server_finished)

        asyncio.run(_run())

    def test_guest_waits_for_server_finish_and_skips_room_leave_when_finished(self):
        """
        Vérifie qu'un kayak simulé ne quitte PAS prématurément avant `isFinished: true`
        du serveur (même si le serveur renvoie encore 980m sur le 1er paquet `finished`),
        et n'appelle PAS `/api/rooms/leave` après une arrivée officielle (évite les faux DNF).
        """
        async def _run():
            sim = GuestSwarmSimulator(
                pin_code="FIN99",
                guest_count=1,
                max_pace_sec=110.0,
                min_pace_sec=110.0,
                backend_url="http://localhost:3000",
            )
            guest = sim.guests[0]
            guest.created = True
            guest.race_id = "race_fin99"
            guest.device_token = "tok_fin99"
            guest.target_distance = 5

            called_urls = []
            finish_attempts = 0

            class _FakeResp:
                def __init__(self, body):
                    self.status = 200
                    self._body = body

                async def __aenter__(self):
                    return self

                async def __aexit__(self, *args):
                    return False

                async def json(self, content_type=None):
                    return self._body

                async def read(self):
                    return b"{}"

            class _FakeSession:
                def post(self, url, json=None, headers=None):
                    nonlocal finish_attempts
                    called_urls.append(url)
                    if url.endswith("/api/garmin/boost"):
                        if (json or {}).get("status") == "finished":
                            finish_attempts += 1
                            # 1ère tentative : serveur encore juste derrière la ligne (4m/5m)
                            if finish_attempts == 1:
                                return _FakeResp({"accepted": True, "normDistM": 4, "isFinished": False})
                            # 2ème tentative : serveur confirme le franchissement
                            return _FakeResp({"accepted": True, "normDistM": 5, "isFinished": True})
                        return _FakeResp({"accepted": True, "normDistM": 3, "isFinished": False})
                    return _FakeResp({"success": True})

            sim.session = _FakeSession()
            await asyncio.wait_for(sim._run_race(guest), timeout=6.0)
            self.assertGreaterEqual(finish_attempts, 2)
            self.assertTrue(guest.server_finished)
            self.assertEqual(guest.state, "FINISHED")

            await sim._cleanup_guest(guest)
            # Aucun POST /api/rooms/leave ne doit être envoyé après une arrivée confirmée
            self.assertFalse(any(u.endswith("/api/rooms/leave") for u in called_urls))
            # Le deviceToken temporaire reste révoqué proprement
            self.assertTrue(any(u.endswith("/api/garmin/reset") for u in called_urls))
            self.assertEqual(guest.state, "FINISHED")

        asyncio.run(_run())

    def test_init_session_uses_force_close_and_claim_retries_once_on_timeout(self):
        """
        Vérifie que le connecteur aiohttp active force_close=True (évite les blocages
        TLS keep-alive sur Windows/Render) et que _claim_guest retente 1 fois sur TimeoutError.
        """
        async def _run():
            sim = GuestSwarmSimulator(
                pin_code="NET01",
                guest_count=1,
                max_pace_sec=120.0,
                min_pace_sec=120.0,
                backend_url="https://rower-api-service.onrender.com",
            )
            await sim._init_session()
            try:
                self.assertIsNotNone(sim.session)
                self.assertTrue(sim.session.connector.force_close)
            finally:
                await sim._close_session()

            attempts = 0

            class _FlakyResp:
                status = 200

                async def __aenter__(self):
                    nonlocal attempts
                    attempts += 1
                    if attempts == 1:
                        raise asyncio.TimeoutError()
                    return self

                async def __aexit__(self, *args):
                    return False

                async def json(self, content_type=None):
                    return {
                        "success": True,
                        "deviceToken": "tok_retry",
                        "userId": "u_retry",
                        "userName": "RetryRower",
                        "raceId": "PRIV_retry",
                        "lane": 1,
                        "targetDistance": 500,
                        "internalStatus": "LOBBY",
                    }

            class _FlakySession:
                def post(self, url, json=None, headers=None):
                    return _FlakyResp()

            sim.session = _FlakySession()
            ok = await sim._claim_guest(sim.guests[0])
            self.assertTrue(ok)
            self.assertEqual(attempts, 2)
            self.assertTrue(sim.guests[0].created)
            self.assertEqual(sim.guests[0].state, "WAITING")

        asyncio.run(_run())

    def test_public_race_default_provisions_device_token_joins_polls_and_boosts(self):
        async def _run():
            sim = GuestSwarmSimulator(
                pin_code="PUBLIC",
                guest_count=1,
                max_pace_sec=150.0,
                min_pace_sec=150.0,
                backend_url="http://fake-backend",
            )
            self.assertTrue(sim.is_public_race)
            self.assertEqual(sim.pin_code, "PUBLIC")
            self.assertEqual(sim.guests[0].target_split, 150.0)

            called_urls = []
            join_payloads = []
            boost_payloads = []
            boost_headers = []

            class _Resp:
                def __init__(self, status, data):
                    self.status = status
                    self._data = data

                async def __aenter__(self):
                    return self

                async def __aexit__(self, *args):
                    return False

                async def json(self, content_type=None):
                    return self._data

                async def read(self):
                    return b"{}"

            class _FakeSession:
                def post(self, url, json=None, headers=None):
                    called_urls.append(("POST", url))
                    if url.endswith("/api/session/code"):
                        self.assert_body_type = json.get("type")
                        return _Resp(
                            200,
                            {
                                "success": True,
                                "code": "K8F2M",
                                "type": "guest_cockpit",
                                "playerName": json["playerName"],
                            },
                        )
                    if url.endswith("/api/session/claim"):
                        return _Resp(
                            200,
                            {
                                "success": True,
                                "deviceToken": "tok_public_guest_1",
                                "userId": "guest_k8f2m",
                                "userName": json["pseudo"],
                                "playerName": json["pseudo"],
                            },
                        )
                    if url.endswith("/api/race/join"):
                        join_payloads.append((dict(json), dict(headers or {})))
                        return _Resp(
                            200,
                            {
                                "success": True,
                                "raceId": "RACE_PUB_1",
                                "userId": json["userId"],
                                "userName": json["userName"],
                                "deviceToken": json["deviceToken"],
                                "lane": 2,
                                "race": {
                                    "id": "RACE_PUB_1",
                                    "pinCode": "99887",
                                    "targetDistance": 1000,
                                    "internalStatus": "LOBBY",
                                },
                            },
                        )
                    if url.endswith("/api/garmin/boost"):
                        boost_payloads.append(dict(json))
                        boost_headers.append(dict(headers or {}))
                        return _Resp(200, {"normDistM": 500, "isFinished": False})
                    if url.endswith("/api/rooms/leave") or url.endswith("/api/garmin/reset"):
                        return _Resp(200, {"success": True})
                    raise AssertionError(f"Unexpected POST {url}")

                def get(self, url, headers=None):
                    called_urls.append(("GET", url))
                    if url.endswith("/api/race/next"):
                        return _Resp(
                            200,
                            {
                                "race": {
                                    "id": "RACE_PUB_1",
                                    "internalStatus": "RUNNING",
                                    "targetDistance": 1000,
                                },
                                "isPostRacePause": False,
                            },
                        )
                    raise AssertionError(f"Unexpected GET {url}")

            sim.session = _FakeSession()
            guest = sim.guests[0]

            ok = await sim._claim_guest(guest)
            self.assertTrue(ok)
            self.assertEqual(guest.device_token, "tok_public_guest_1")
            self.assertEqual(guest.user_id, "guest_k8f2m")
            self.assertEqual(guest.race_id, "RACE_PUB_1")
            self.assertEqual(guest.lane, 2)
            self.assertEqual(guest.state, "WAITING")
            self.assertEqual(len(join_payloads), 1)
            self.assertEqual(join_payloads[0][0]["deviceToken"], "tok_public_guest_1")
            self.assertEqual(join_payloads[0][1]["x-device-token"], "tok_public_guest_1")
            self.assertEqual(join_payloads[0][1]["Authorization"], "Bearer tok_public_guest_1")

            info = await sim._poll_race_status(guest)
            self.assertEqual(info["status"], "RUNNING")
            self.assertEqual(info["raceId"], "RACE_PUB_1")

            guest.current_distance = 500.0
            await sim._send_ftms(guest, status="in_progress")
            self.assertEqual(len(boost_payloads), 1)
            self.assertEqual(boost_payloads[0]["raceId"], "RACE_PUB_1")
            self.assertEqual(boost_payloads[0]["deviceToken"], "tok_public_guest_1")
            self.assertEqual(boost_payloads[0]["userId"], "guest_k8f2m")
            self.assertEqual(boost_headers[0]["x-device-token"], "tok_public_guest_1")

            await sim._cleanup_guest(guest)
            self.assertTrue(any(u.endswith("/api/garmin/reset") for _m, u in called_urls))

        asyncio.run(_run())

    def test_send_ftms_aborts_and_marks_error_on_401(self):
        async def _run():
            sim = GuestSwarmSimulator(
                pin_code="PUBLIC",
                guest_count=1,
                max_pace_sec=150.0,
                min_pace_sec=150.0,
                backend_url="http://fake-backend",
            )
            guest = sim.guests[0]
            guest.race_id = "RACE_PUB_1"
            guest.device_token = "expired_tok"
            guest.state = "RACING"

            class _Resp401:
                status = 401

                async def __aenter__(self):
                    return self

                async def __aexit__(self, *args):
                    return False

                async def json(self, content_type=None):
                    return {"error": "Unauthorized", "message": "Jeton de montre invalide"}

            class _FakeSession:
                def post(self, url, json=None, headers=None):
                    return _Resp401()

            sim.session = _FakeSession()
            await sim._send_ftms(guest, status="in_progress")
            self.assertTrue(guest.abort_event.is_set())
            self.assertEqual(guest.state, "ERROR")
            self.assertIn("Jeton de montre invalide", guest.error_message)

        asyncio.run(_run())


if __name__ == "__main__":
    unittest.main()
