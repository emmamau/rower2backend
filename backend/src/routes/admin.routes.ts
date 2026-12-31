import { Application, Router } from "express";
import requireAdmin from "../middleware/admin-auth.middleware";
import AdminController from "../controllers/admin.controller";

export default (app: Application): void => {
  const router = Router();

  // Toutes les routes /api/admin/* sont protégées par le middleware strict RBAC requireAdmin
  router.use(requireAdmin);

  // 1. Gestion des courses publiques (Pilote Automatique)
  router.get("/public-races/settings", AdminController.getPublicRaceSettings);
  router.put("/public-races/settings", AdminController.updatePublicRaceSettings);
  router.post("/public-races/toggle", AdminController.togglePublicRaces);
  router.post("/public-races/abort-and-reset", AdminController.abortAndResetPublicRace);

  // 2. Gestion des utilisateurs
  router.get("/users", AdminController.getUsers);
  router.post("/users/purge-anonymous", AdminController.purgeAnonymousUsers);
  router.get("/users/:id/details", AdminController.getUserDetails);
  router.get("/users/:id/emails", AdminController.getUserSentEmails);
  router.post("/users/:id/preview-email", AdminController.previewUserEmail);
  router.post("/users/:id/send-email", AdminController.sendUserEmail);
  router.delete("/users/:id", AdminController.deleteUser);
  router.patch("/users/:id/revoke", AdminController.revokeUser);
  router.patch("/users/:id/password", AdminController.resetUserPassword);
  router.patch("/users/:id/role", AdminController.updateUserRole);
  router.patch("/users/:id/tester", AdminController.updateUserTester);
  router.patch("/users/:id/plan", AdminController.updateUserPlan);
  router.patch("/users/:id/room-quotas", AdminController.updateUserRoomQuotas);

  // 3. Gestion des salons (privés & historiques)
  router.get("/rooms/active", AdminController.getActiveRooms);
  router.post("/rooms/:code/terminate", AdminController.terminateRoom);
  router.post("/rooms/purge-inactive", AdminController.purgeInactiveRooms);
  router.get("/rooms/history", AdminController.getRoomsHistory);

  // 4. Supervision globale & Système
  router.get("/system/metrics", AdminController.getSystemMetrics);
  router.post("/system/trigger-league-cycle", AdminController.triggerLeagueCycle);

  // 5. Statistiques & Analyse Plateforme
  router.get("/stats", AdminController.getPlatformStats);

  // 6. Gestion des offres & quotas
  router.get("/plans", AdminController.getPlans);
  router.post("/plans", AdminController.createPlan);
  router.put("/plans/:id", AdminController.updatePlan);
  router.patch("/plans/:id/toggle", AdminController.togglePlan);
  router.delete("/plans/:id", AdminController.deletePlan);

  // 7. Gestion de l'Anti-Triche & Mode Tests de Charge
  router.get("/anti-cheat/status", AdminController.getAntiCheatStatus);
  router.post("/anti-cheat/open-load-test", AdminController.openLoadTest);
  router.post("/anti-cheat/close-load-test", AdminController.closeLoadTest);
  router.post("/anti-cheat/toggle", AdminController.toggleAntiCheat);
  router.post("/anti-cheat/reset-stats", AdminController.resetAntiCheatStats);

  // 8. Configuration des e-mails (Copie cachée BCC & modèles admin)
  router.get("/email/settings", AdminController.getEmailSettings);
  router.put("/email/settings", AdminController.updateEmailSettings);
  router.get("/email/templates", AdminController.getAdminEmailTemplates);

  // 9. Mode Test de la plateforme (Rameur virtuel)
  router.get("/test-mode/settings", AdminController.getTestModeSettings);
  router.put("/test-mode/settings", AdminController.updateTestModeSettings);

  // 9b. Marquage immergé rowerrace.com + logo au fond de l'eau (Vue 3D Flutter)
  router.get("/water-branding/settings", AdminController.getWaterBrandingSettings);
  router.put("/water-branding/settings", AdminController.updateWaterBrandingSettings);

  // 10. Codes promo de bienvenue (WELCOME_CLUB, WELCOME_COMPET)
  router.get("/promo-codes/settings", AdminController.getPromoCodeSettings);
  router.put("/promo-codes/settings", AdminController.updatePromoCodeSettings);

  // 11. Salons privés permanents (réservés à l'administrateur)
  router.get("/permanent-rooms", AdminController.getPermanentRooms);
  router.post("/permanent-rooms", AdminController.createPermanentRoom);
  router.put("/permanent-rooms/:id", AdminController.updatePermanentRoom);
  router.patch("/permanent-rooms/:id/toggle", AdminController.togglePermanentRoom);
  router.delete("/permanent-rooms/:id", AdminController.deletePermanentRoom);
  router.post("/permanent-rooms/:id/start", AdminController.startPermanentRoom);
  router.post("/permanent-rooms/:id/skip-next", AdminController.skipPermanentRoomOccurrence);

  app.use("/api/admin", router);
};
