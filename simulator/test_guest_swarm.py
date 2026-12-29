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
                status = 200

                async def __aenter__(self):
                    return self

                async def __aexit__(self, *args):
                    return False

                async def json(self, content_type=None):
                    return {"accepted": True}

            class _FakeSession:
                def post(self, url, json=None, headers=None):
                    sent_payloads.append(dict(json))
                    return _FakeResp()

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

        asyncio.run(_run())


if __name__ == "__main__":
    unittest.main()
