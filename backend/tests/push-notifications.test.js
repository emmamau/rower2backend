const test = require("node:test");
const assert = require("node:assert/strict");

const { pushNotificationService } = require("../dist/services/push-notification.service");
const { renderPushNotificationText, normalizeNotificationLang } = require("../dist/utils/notification-i18n.util");
const userStore = require("../dist/services/user-store.service").default;

test("normalizeNotificationLang supports all 6 RowerRace languages", () => {
  assert.equal(normalizeNotificationLang("fr-FR"), "fr");
  assert.equal(normalizeNotificationLang("en_US"), "en");
  assert.equal(normalizeNotificationLang("de"), "de");
  assert.equal(normalizeNotificationLang("es-ES"), "es");
  assert.equal(normalizeNotificationLang("it"), "it");
  assert.equal(normalizeNotificationLang("pt-BR"), "pt");
  assert.equal(normalizeNotificationLang("ja"), "en");
  assert.equal(normalizeNotificationLang(undefined), "en");
});

test("renderPushNotificationText renders localized invitation and cancellation copy", () => {
  const frRoom = renderPushNotificationText("INVITATION_ROOM", "fr", {
    hostName: "Alice",
    title: "Session Matin",
    distance: 2000,
  });
  assert.match(frRoom.title, /Invitation/i);
  assert.match(frRoom.body, /Alice/);
  assert.match(frRoom.body, /Session Matin/);

  const enDuelCancel = renderPushNotificationText("DUEL_CANCELLED", "en", {
    opponentName: "Bob",
    distance: 1000,
  });
  assert.match(enDuelCancel.title, /cancelled/i);
  assert.match(enDuelCancel.body, /Bob/);

  const deRoomCancel = renderPushNotificationText("ROOM_CANCELLED", "de", {
    title: "Regatta",
  });
  assert.match(deRoomCancel.title, /abgesagt/i);
});

test("pushNotificationService registers, skips bots, honors preferences, and cleans invalid tokens", async () => {
  pushNotificationService.clearMemoryCacheForTests();

  // Créer deux utilisateurs de test dans le store mémoire
  const aliceId = `notif_alice_${Date.now()}`;
  const bobId = `notif_bob_${Date.now()}`;
  await userStore.createUser({
    id: aliceId,
    login: aliceId,
    name: "Alice Notif",
    email: `${aliceId}@test.local`,
    passwordHash: "hash",
    passwordSalt: "salt",
    language: "fr",
  });
  await userStore.createUser({
    id: bobId,
    login: bobId,
    name: "Bob Notif",
    email: `${bobId}@test.local`,
    passwordHash: "hash",
    passwordSalt: "salt",
    language: "en",
  });

  // Enregistrer tokens pour Alice et Bob
  await pushNotificationService.registerToken({
    userId: aliceId,
    token: "fcm_token_alice_valid_12345",
    platform: "android",
    language: "fr",
    notificationsEnabled: true,
  });
  await pushNotificationService.registerToken({
    userId: bobId,
    token: "fcm_token_bob_invalid_99999",
    platform: "ios",
    language: "en",
    notificationsEnabled: true,
  });

  // Simuler un token expiré pour Bob
  pushNotificationService.setInvalidTokenHandlerForTests((tok) => tok.includes("invalid"));

  const outcome = await pushNotificationService.sendToUsers(
    [aliceId, bobId, "bot_rower_1", "sim_ghost_2", aliceId],
    {
      type: "INVITATION_ROOM",
      roomId: "PRIV_TEST123",
      roomCode: "abc-def-ghi",
      pin: "12345",
      scheduledAt: new Date(Date.now() + 60 * 60 * 1000).toISOString(),
      title: "Morning Row",
      hostName: "Coach",
      params: { hostName: "Coach", title: "Morning Row", distance: 2000 },
    }
  );

  // Alice reçoit 1 notification simulée, Bob a son token nettoyé, les bots sont ignorés
  assert.equal(outcome.sent, 1);
  assert.equal(outcome.simulated, 1);
  assert.equal(outcome.cleanedTokens, 1);

  const sent = pushNotificationService.getSentNotifications();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].userId, aliceId);
  assert.equal(sent[0].language, "fr");
  assert.equal(sent[0].data.type, "INVITATION_ROOM");
  assert.equal(sent[0].data.roomId, "PRIV_TEST123");
  assert.equal(sent[0].data.pin, "12345");

  // Vérifier que le token invalide de Bob a été supprimé
  const bobTokens = await pushNotificationService.getActiveTokensForUser(bobId);
  assert.equal(bobTokens.length, 0);

  // Désactiver les préférences d'Alice -> aucune notification envoyée
  pushNotificationService.clearSentNotifications();
  await pushNotificationService.updatePreferences(aliceId, { notificationsEnabled: false });
  const outcomeDisabled = await pushNotificationService.sendToUsers([aliceId], {
    type: "ROOM_CANCELLED",
    roomId: "PRIV_TEST123",
    title: "Morning Row",
  });
  assert.equal(outcomeDisabled.sent, 0);

  // Nettoyage
  await pushNotificationService.unregisterToken({ userId: aliceId });
  pushNotificationService.clearMemoryCacheForTests();
});
