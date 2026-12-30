import asyncio
import os
import sys
import unittest
from unittest.mock import AsyncMock

SIMULATOR_DIR = os.path.dirname(os.path.abspath(__file__))
if SIMULATOR_DIR not in sys.path:
    sys.path.insert(0, SIMULATOR_DIR)

from telegram_bot import (  # noqa: E402
    TelegramSimulatorBot,
    format_swarm_status_message,
    parse_allowed_chat_ids,
    parse_telegram_command,
)


class TestTelegramBotParsing(unittest.TestCase):
    def test_parse_sim_command_standard_and_bot_mention(self):
        cmd = parse_telegram_command("/sim a8k9z 15 1:55")
        self.assertEqual(cmd.action, "sim")
        self.assertIsNotNone(cmd.sim)
        self.assertEqual(cmd.sim.pin_code, "A8K9Z")
        self.assertEqual(cmd.sim.guest_count, 15)
        self.assertEqual(cmd.sim.max_pace, "1:55")
        self.assertEqual(cmd.sim.min_pace, "3:30")
        self.assertEqual(cmd.sim.max_pace_sec, 115.0)
        self.assertEqual(cmd.sim.min_pace_sec, 210.0)

        # 4 arguments explicites (allure max + allure min)
        cmd_range = parse_telegram_command("/sim A8K9Z 15 1:50 2:20")
        self.assertEqual(cmd_range.action, "sim")
        self.assertEqual(cmd_range.sim.max_pace, "1:50")
        self.assertEqual(cmd_range.sim.min_pace, "2:20")

        # Ordre inversé automatiquement corrigé (2:20 puis 1:50 -> 1:50..2:20)
        cmd_inverted = parse_telegram_command("/sim A8K9Z 15 2:20 1:50")
        self.assertEqual(cmd_inverted.action, "sim")
        self.assertEqual(cmd_inverted.sim.max_pace, "1:50")
        self.assertEqual(cmd_inverted.sim.min_pace, "2:20")

        # Format compact avec tiret
        cmd_dash = parse_telegram_command("/sim A8K9Z 10 1:55-2:15")
        self.assertEqual(cmd_dash.action, "sim")
        self.assertEqual(cmd_dash.sim.max_pace, "1:55")
        self.assertEqual(cmd_dash.sim.min_pace, "2:15")

        cmd_mention = parse_telegram_command("/sim@RowerSimBot perm1 100 01:45")
        self.assertEqual(cmd_mention.action, "sim")
        self.assertEqual(cmd_mention.sim.pin_code, "PERM1")
        self.assertEqual(cmd_mention.sim.guest_count, 100)
        self.assertEqual(cmd_mention.sim.max_pace, "1:45")

    def test_parse_short_mobile_format_without_slash(self):
        cmd = parse_telegram_command("AB12C 8 2:10")
        self.assertEqual(cmd.action, "sim")
        self.assertEqual(cmd.sim.pin_code, "AB12C")
        self.assertEqual(cmd.sim.guest_count, 8)
        self.assertEqual(cmd.sim.max_pace, "2:10")

        cmd_commas = parse_telegram_command("ab12c, 1, 3:30")
        self.assertEqual(cmd_commas.action, "sim")
        self.assertEqual(cmd_commas.sim.guest_count, 1)
        self.assertEqual(cmd_commas.sim.max_pace, "3:30")

        cmd_short_range = parse_telegram_command("AB12C 12 1:50 2:25")
        self.assertEqual(cmd_short_range.action, "sim")
        self.assertEqual(cmd_short_range.sim.max_pace, "1:50")
        self.assertEqual(cmd_short_range.sim.min_pace, "2:25")

        cmd_short_dash = parse_telegram_command("AB12C 12 1:50-2:25")
        self.assertEqual(cmd_short_dash.action, "sim")
        self.assertEqual(cmd_short_dash.sim.max_pace, "1:50")
        self.assertEqual(cmd_short_dash.sim.min_pace, "2:25")
        self.assertFalse(cmd_short_dash.sim.human_names)

    def test_parse_sim_human_names_variants(self):
        cmd1 = parse_telegram_command("/sim A8K9Z 15 1:50 2:20 humain")
        self.assertEqual(cmd1.action, "sim")
        self.assertEqual(cmd1.sim.max_pace, "1:50")
        self.assertEqual(cmd1.sim.min_pace, "2:20")
        self.assertTrue(cmd1.sim.human_names)

        cmd2 = parse_telegram_command("A8K9Z 15 1:50 2:20 human")
        self.assertEqual(cmd2.action, "sim")
        self.assertTrue(cmd2.sim.human_names)

        cmd3 = parse_telegram_command("A8K9Z 15 1:50-2:20 humain")
        self.assertEqual(cmd3.action, "sim")
        self.assertEqual(cmd3.sim.max_pace, "1:50")
        self.assertEqual(cmd3.sim.min_pace, "2:20")
        self.assertTrue(cmd3.sim.human_names)

        cmd4 = parse_telegram_command("A8K9Z 15 1:55 humain")
        self.assertEqual(cmd4.action, "sim")
        self.assertEqual(cmd4.sim.max_pace, "1:55")
        self.assertEqual(cmd4.sim.min_pace, "3:30")
        self.assertTrue(cmd4.sim.human_names)

        cmd5 = parse_telegram_command("/sim pin=A8K9Z count=10 max=1:55 min=2:15 human=true")
        self.assertEqual(cmd5.action, "sim")
        self.assertEqual(cmd5.sim.guest_count, 10)
        self.assertTrue(cmd5.sim.human_names)

        cmd6 = parse_telegram_command("/sim pin=A8K9Z count=10 max=1:55 min=2:15 humain=false")
        self.assertEqual(cmd6.action, "sim")
        self.assertFalse(cmd6.sim.human_names)

    def test_parse_sim_public_default_and_no_args(self):
        # /sim sans paramètre -> 1 joueur sur la course publique à 2:30
        cmd_empty = parse_telegram_command("/sim")
        self.assertEqual(cmd_empty.action, "sim")
        self.assertIsNotNone(cmd_empty.sim)
        self.assertTrue(cmd_empty.sim.is_public)
        self.assertEqual(cmd_empty.sim.pin_code, "PUBLIC")
        self.assertEqual(cmd_empty.sim.guest_count, 1)
        self.assertEqual(cmd_empty.sim.max_pace, "2:30")
        self.assertEqual(cmd_empty.sim.min_pace, "2:30")
        self.assertEqual(cmd_empty.sim.max_pace_sec, 150.0)
        self.assertFalse(cmd_empty.sim.human_names)

        # Raccourci "sim" sans slash ni paramètre
        cmd_short_sim = parse_telegram_command("sim")
        self.assertEqual(cmd_short_sim.action, "sim")
        self.assertTrue(cmd_short_sim.sim.is_public)
        self.assertEqual(cmd_short_sim.sim.guest_count, 1)
        self.assertEqual(cmd_short_sim.sim.max_pace, "2:30")

        # /sim humain -> 1 joueur humain sur la course publique à 2:30
        cmd_human_only = parse_telegram_command("/sim humain")
        self.assertEqual(cmd_human_only.action, "sim")
        self.assertTrue(cmd_human_only.sim.is_public)
        self.assertEqual(cmd_human_only.sim.guest_count, 1)
        self.assertEqual(cmd_human_only.sim.max_pace, "2:30")
        self.assertTrue(cmd_human_only.sim.human_names)

        # /sim <nb> -> N joueurs sur la course publique à 2:30
        cmd_count = parse_telegram_command("/sim 6")
        self.assertEqual(cmd_count.action, "sim")
        self.assertTrue(cmd_count.sim.is_public)
        self.assertEqual(cmd_count.sim.guest_count, 6)
        self.assertEqual(cmd_count.sim.max_pace, "2:30")
        self.assertEqual(cmd_count.sim.min_pace, "2:30")

        # /sim <allure> -> 1 joueur sur la course publique à l'allure demandée
        cmd_pace = parse_telegram_command("/sim 2:05")
        self.assertEqual(cmd_pace.action, "sim")
        self.assertTrue(cmd_pace.sim.is_public)
        self.assertEqual(cmd_pace.sim.guest_count, 1)
        self.assertEqual(cmd_pace.sim.max_pace, "2:05")
        self.assertEqual(cmd_pace.sim.min_pace, "2:05")

        # /sim <nb> <allure_max> [allure_min] [humain] -> course publique
        cmd_pub_2 = parse_telegram_command("/sim 8 2:00")
        self.assertEqual(cmd_pub_2.action, "sim")
        self.assertTrue(cmd_pub_2.sim.is_public)
        self.assertEqual(cmd_pub_2.sim.guest_count, 8)
        self.assertEqual(cmd_pub_2.sim.max_pace, "2:00")
        self.assertEqual(cmd_pub_2.sim.min_pace, "3:30")

        cmd_pub_3 = parse_telegram_command("/sim 8 1:55 2:20 humain")
        self.assertEqual(cmd_pub_3.action, "sim")
        self.assertTrue(cmd_pub_3.sim.is_public)
        self.assertEqual(cmd_pub_3.sim.guest_count, 8)
        self.assertEqual(cmd_pub_3.sim.max_pace, "1:55")
        self.assertEqual(cmd_pub_3.sim.min_pace, "2:20")
        self.assertTrue(cmd_pub_3.sim.human_names)

        # Format court sans slash et sans PIN : "10 1:55 2:20 humain"
        cmd_short_pub = parse_telegram_command("10 1:55 2:20 humain")
        self.assertEqual(cmd_short_pub.action, "sim")
        self.assertTrue(cmd_short_pub.sim.is_public)
        self.assertEqual(cmd_short_pub.sim.guest_count, 10)
        self.assertEqual(cmd_short_pub.sim.max_pace, "1:55")
        self.assertEqual(cmd_short_pub.sim.min_pace, "2:20")
        self.assertTrue(cmd_short_pub.sim.human_names)

        # Mot-clé explicite "public"
        cmd_explicit_pub = parse_telegram_command("/sim public 4 2:10")
        self.assertEqual(cmd_explicit_pub.action, "sim")
        self.assertTrue(cmd_explicit_pub.sim.is_public)
        self.assertEqual(cmd_explicit_pub.sim.guest_count, 4)
        self.assertEqual(cmd_explicit_pub.sim.max_pace, "2:10")

    def test_parse_sim_key_value_args(self):
        cmd = parse_telegram_command("/sim pin=XYZ99 count=12 max=1:50 min=2:20")
        self.assertEqual(cmd.action, "sim")
        self.assertEqual(cmd.sim.pin_code, "XYZ99")
        self.assertEqual(cmd.sim.guest_count, 12)
        self.assertEqual(cmd.sim.max_pace, "1:50")
        self.assertEqual(cmd.sim.min_pace, "2:20")

    def test_parse_sim_validation_errors(self):
        # Missing args
        self.assertEqual(parse_telegram_command("/sim AB12C 10").action, "error")
        # Invalid count bounds
        self.assertEqual(parse_telegram_command("/sim AB12C 0 2:00").action, "error")
        self.assertEqual(parse_telegram_command("/sim AB12C 101 2:00").action, "error")
        self.assertEqual(parse_telegram_command("/sim AB12C dix 2:00").action, "error")
        # Invalid pace format or out of range (1:45..3:30)
        self.assertEqual(parse_telegram_command("/sim AB12C 10 1:44").action, "error")
        self.assertEqual(parse_telegram_command("/sim AB12C 10 3:31").action, "error")
        self.assertEqual(parse_telegram_command("/sim AB12C 10 2:75").action, "error")
        # Invalid PIN
        self.assertEqual(parse_telegram_command("/sim !? 10 2:00").action, "error")

    def test_parse_utility_commands(self):
        self.assertEqual(parse_telegram_command("/status").action, "status")
        self.assertEqual(parse_telegram_command("/stop").action, "stop")
        self.assertEqual(parse_telegram_command("/help").action, "help")
        self.assertEqual(parse_telegram_command("/start").action, "help")
        self.assertEqual(parse_telegram_command("/id").action, "id")
        self.assertEqual(parse_telegram_command("/backend https://rower-api-service.onrender.com").action, "backend")
        self.assertEqual(parse_telegram_command("/key LTK-1234").action, "key")

    def test_parse_allowed_chat_ids(self):
        self.assertEqual(parse_allowed_chat_ids("12345, -98765; 42"), {"12345", "-98765", "42"})
        self.assertEqual(parse_allowed_chat_ids(""), set())


class TestTelegramBotLifecycle(unittest.TestCase):
    def _build_bot(self, allowed_chats="111"):
        state = {
            "backend_url": "https://rower-api-service.onrender.com",
            "load_test_key": "",
            "started_args": None,
            "on_complete": None,
            "stopped": False,
        }

        async def start_cb(pin, count, pace_max, pace_min, human_names, on_complete):
            state["started_args"] = (pin, count, pace_max, pace_min, human_names)
            state["on_complete"] = on_complete
            return {
                "success": True,
                "message": f"Started {count} on {pin}",
                "status": {
                    "human_names": human_names,
                    "sample_names": ["Kenji", "Sofía", "Lukas"] if human_names else ["SimGuest_001"],
                },
            }

        async def stop_cb():
            state["stopped"] = True
            return {"success": True, "message": "Essaim arrêté."}

        async def status_cb():
            return {
                "running": True,
                "elapsed_sec": 18.5,
                "error": None,
                "snapshot": {
                    "pin_code": "A8K9Z",
                    "guest_count": 12,
                    "max_pace": "1:55",
                    "counts": {
                        "created": 12,
                        "waiting": 2,
                        "countdown": 0,
                        "ws_connected": 12,
                        "racing": 10,
                        "finished": 0,
                        "errors": 0,
                    },
                    "metrics": {"rps": 10.2, "p95_ms": 42.0, "http_429": 0},
                },
            }

        def set_backend(url):
            state["backend_url"] = url.rstrip("/")
            return state["backend_url"]

        def set_key(key):
            state["load_test_key"] = key
            return key

        bot = TelegramSimulatorBot(
            start_swarm_cb=start_cb,
            stop_swarm_cb=stop_cb,
            get_status_cb=status_cb,
            get_backend_url_cb=lambda: state["backend_url"],
            set_backend_url_cb=set_backend,
            set_load_test_key_cb=set_key,
            bot_token="123456:TESTTOKEN",
            allowed_chat_ids_raw=allowed_chats,
        )
        bot.send_message = AsyncMock()
        return bot, state

    def test_whitelist_blocks_unauthorized_chat_but_allows_id(self):
        async def _run():
            bot, state = self._build_bot(allowed_chats="111")

            reply_denied = await bot.handle_message({"chat": {"id": 999}, "text": "/sim A8K9Z 10 2:00"})
            self.assertIn("Accès refusé", reply_denied)
            self.assertIsNone(state["started_args"])

            reply_id = await bot.handle_message({"chat": {"id": 999}, "text": "/id"})
            self.assertIn("999", reply_id)

        asyncio.run(_run())

    def test_full_sim_status_completion_and_stop_flow(self):
        async def _run():
            bot, state = self._build_bot(allowed_chats="111")

            # Launch public default with /sim (no args)
            reply_pub = await bot.handle_message({"chat": {"id": 111}, "text": "/sim"})
            self.assertEqual(state["started_args"], ("PUBLIC", 1, "2:30", "2:30", False))
            self.assertIn("Course publique", reply_pub)
            self.assertIn("2:30/500m", reply_pub)

            # Launch with short format (no slash) with max and min pace
            reply_sim = await bot.handle_message({"chat": {"id": 111}, "text": "A8K9Z 12 1:55 2:20"})
            self.assertEqual(state["started_args"], ("A8K9Z", 12, "1:55", "2:20", False))
            self.assertIn("Simulation lancée", reply_sim)
            self.assertIn("1:55 → 2:20/500m", reply_sim)
            self.assertIn("Invités standard", reply_sim)

            # Launch in human mode with international names
            reply_human = await bot.handle_message({"chat": {"id": 111}, "text": "A8K9Z 12 1:50-2:15 humain"})
            self.assertEqual(state["started_args"], ("A8K9Z", 12, "1:50", "2:15", True))
            self.assertIn("Humains internationaux", reply_human)
            self.assertIn("Kenji", reply_human)

            # Status query
            reply_status = await bot.handle_message({"chat": {"id": 111}, "text": "/status"})
            self.assertIn("PIN A8K9Z", reply_status)
            self.assertIn("En course : 10", reply_status)

            # Simulate completion callback -> sends summary to originating chat
            self.assertIsNotNone(state["on_complete"])
            await state["on_complete"](
                {
                    "running": False,
                    "elapsed_sec": 410.0,
                    "error": None,
                    "snapshot": {
                        "pin_code": "A8K9Z",
                        "guest_count": 12,
                        "max_pace": "1:55",
                        "counts": {"created": 12, "waiting": 0, "countdown": 0, "ws_connected": 0, "racing": 0, "finished": 12, "errors": 0},
                        "metrics": {"rps": 0.0, "p95_ms": 38.0, "http_429": 0},
                    },
                }
            )
            last_call = bot.send_message.call_args_list[-1]
            self.assertEqual(last_call.args[0], "111")
            self.assertIn("Terminée", last_call.args[1])
            self.assertIn("Arrivés : 12", last_call.args[1])

            # Stop command
            reply_stop = await bot.handle_message({"chat": {"id": 111}, "text": "/stop"})
            self.assertTrue(state["stopped"])
            self.assertIn("Essaim arrêté", reply_stop)

            # Backend & key commands
            await bot.handle_message({"chat": {"id": 111}, "text": "/backend http://localhost:3000"})
            self.assertEqual(state["backend_url"], "http://localhost:3000")
            await bot.handle_message({"chat": {"id": 111}, "text": "/key LTK-ABC99"})
            self.assertEqual(state["load_test_key"], "LTK-ABC99")

        asyncio.run(_run())

    def test_format_status_empty(self):
        msg = format_swarm_status_message({"running": False, "snapshot": None})
        self.assertIn("Aucune simulation", msg)


if __name__ == "__main__":
    unittest.main()
