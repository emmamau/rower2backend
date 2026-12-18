import { Application, Router } from "express";
import TelemetryController from "../controllers/telemetry.controller";
import RoomController from "../controllers/room.controller";

export default (app: Application): void => {
  const router = Router();

  // POST /api/v1/telemetry (Stroke-by-stroke ingestion with compact sync response)
  router.post("/telemetry", TelemetryController.ingestTelemetry);

  // GET /api/v1/races/current (Status + PIN + countdown)
  router.get("/races/current", TelemetryController.getCurrentRace);

  // POST /api/v1/races/private (Meet-style private race generator)
  router.post("/races/private", TelemetryController.createPrivateRace);

  // GET /api/v1/races/private/limits (Quotas de salons restants & vérification montre)
  router.get("/races/private/limits", TelemetryController.getPrivateRoomLimits);

  // GET /api/v1/races/private (List private salons for host or known codes)
  router.get("/races/private", TelemetryController.listPrivateRaces);

  // POST /api/v1/races/private/cleanup (Idempotent purge of obsolete private rooms & duels for user)
  router.post("/races/private/cleanup", TelemetryController.cleanupPrivateRoomsAndDuels);

  // GET /api/v1/races/my-active (Lookup active private salon or duel for user / watch)
  router.get("/races/my-active", TelemetryController.getMyActiveRace);
  router.get("/races/private/active/me", TelemetryController.getMyActiveRace);

  // GET /api/v1/races/user-enrolled (List all enrolled private salons and duels for user / watch)
  router.get("/races/user-enrolled", TelemetryController.getUserEnrolledRaces);

  // GET /api/v1/races/private/:identifier (Lookup private salon by Meet code, raceId, or 4-digit PIN)
  router.get("/races/private/:identifier", TelemetryController.getPrivateRace);

  // POST /api/v1/races/private/:identifier/join (Join private salon / register starting lane)
  router.post("/races/private/:identifier/join", TelemetryController.joinPrivateRace);

  // POST /api/v1/races/private/:roomId/guest-ticket (Parcours 2 : Ticket Invité 5 caractères)
  router.post("/races/private/:roomId/guest-ticket", RoomController.createGuestTicket);

  // POST /api/v1/races/private/:roomId/status (Machine à États BLE : Notification READY)
  router.post("/races/private/:roomId/status", RoomController.updateParticipantStatus);

  // POST /api/v1/races/private/:identifier/start (Host starts countdown or resets private salon)
  router.post("/races/private/:identifier/start", TelemetryController.startPrivateRace);

  // POST /api/v1/races/private/:identifier/regenerate-pin (Rotate 4-digit Garmin PIN)
  router.post("/races/private/:identifier/regenerate-pin", TelemetryController.regeneratePrivatePin);

  // POST /api/v1/races/private/:identifier/regenerate-code (Rotate Meet code & share URL)
  router.post("/races/private/:identifier/regenerate-code", TelemetryController.regeneratePrivateCode);

  // POST /api/v1/races/private/:identifier/toggle-approval (Organizer toggles approval requirement)
  router.post("/races/private/:identifier/toggle-approval", TelemetryController.toggleApprovalRequirement);

  // POST /api/v1/races/private/:identifier/approve-participant (Organizer approves or rejects participant)
  router.post("/races/private/:identifier/approve-participant", TelemetryController.approveParticipant);

  // GET /api/v1/races/private/:identifier/participant-status (Participant status polling)
  router.get("/races/private/:identifier/participant-status", TelemetryController.getParticipantStatus);

  // POST /api/v1/races/private/:identifier/invite (Send room invitations by email with calendar)
  router.post("/races/private/:identifier/invite", RoomController.inviteToRoom);

  // DELETE /api/v1/races/private/:identifier (Close private salon & revoke codes)
  router.delete("/races/private/:identifier", TelemetryController.closePrivateRace);

  // GET /api/v1/races/pin/:pin (Watch PIN verification)
  router.get("/races/pin/:pin", TelemetryController.getRaceByPin);

  app.use("/api/v1", router);
};

