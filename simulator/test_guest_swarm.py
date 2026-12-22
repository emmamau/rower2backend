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
    SLOWEST_PACE_SEC,
    GuestSwarmSimulator,
    build_arg_parser,
    compute_guest_paces,
    format_pace_mmss,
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

    def test_compute_guest_paces_bounds(self):
        with self.assertRaises(ValueError):
            compute_guest_paces(0, 120.0)
        with self.assertRaises(ValueError):
            compute_guest_paces(101, 120.0)

    def test_arg_parser_defaults(self):
        parser = build_arg_parser()
        args = parser.parse_args(["--pin", "ab12c"])
        self.assertEqual(args.pin, "ab12c")
        self.assertEqual(args.count, 10)
        self.assertEqual(args.max_pace, "3:30")
        self.assertEqual(args.stagger_ms, 100)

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


if __name__ == "__main__":
    unittest.main()
