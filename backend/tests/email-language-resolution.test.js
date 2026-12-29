const test = require("node:test");
const assert = require("node:assert/strict");
const http = require("node:http");
const express = require("express");

const initUserRoutes = require("../dist/routes/user.routes").default;
const initSubscriptionRoutes = require("../dist/routes/subscription.routes").default;
const initNotificationRoutes = require("../dist/routes/notification.routes").default;
const db = require("../dist/models").default;
const emailService = require("../dist/services/email.service").default;
const {
  normalizeEmailLang,
  resolveRecipientEmailLang,
} = require("../dist/services/email.service");
const userStore = require("../dist/services/user-store.service").default;
const promoTrialService = require("../dist/services/promo-trial.service").default;
const jwtService = require("../dist/services/jwt.service").default;

test.after(async () => {
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createTestServer() {
  const app = express();
  app.use(
    express.json({
      verify: (req, _res, buf) => {
        req.rawBody = buf;
      },
    })
  );
  initUserRoutes(app);
  initSubscriptionRoutes(app);
  initNotificationRoutes(app);

  const server = http.createServer(app);
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      const addr = server.address();
      resolve({
        server,
        baseUrl: `http://127.0.0.1:${addr.port}`,
        close: () =>
          new Promise((resClose) => {
            server.close(() => resClose());
          }),
      });
    });
  });
}

test("1. normalizeEmailLang & resolveRecipientEmailLang support all 6 languages and default strictly to English", () => {
  assert.equal(normalizeEmailLang(undefined), "en");
  assert.equal(normalizeEmailLang(null), "en");
  assert.equal(normalizeEmailLang(""), "en");
  assert.equal(normalizeEmailLang("ja-JP"), "en");
  assert.equal(normalizeEmailLang("zh"), "en");
  assert.equal(normalizeEmailLang("en-GB"), "en");
  assert.equal(normalizeEmailLang("fr-CA"), "fr");
  assert.equal(normalizeEmailLang("de-DE"), "de");
  assert.equal(normalizeEmailLang("es-ES"), "es");
  assert.equal(normalizeEmailLang("it-IT"), "it");
  assert.equal(normalizeEmailLang("pt-BR"), "pt");

  assert.equal(resolveRecipientEmailLang(null), "en");
  assert.equal(resolveRecipientEmailLang({}), "en");
  assert.equal(resolveRecipientEmailLang({ language: "" }), "en");
  assert.equal(resolveRecipientEmailLang({ language: "ko" }), "en");
  assert.equal(resolveRecipientEmailLang({ language: "de" }, "fr"), "de");
  assert.equal(resolveRecipientEmailLang({ language: "es" }, "fr"), "es");
  assert.equal(resolveRecipientEmailLang({ language: "fr" }, "en"), "fr");
  assert.equal(resolveRecipientEmailLang({ language: "" }, "it"), "it");
});

test("2. All emailService.send* methods default strictly to English when lang is omitted or unsupported", async () => {
  emailService.clearLog();
  const futureIso = new Date(Date.now() + 86400000).toISOString();
  const futureEndIso = new Date(Date.now() + 90000000).toISOString();

  await emailService.sendWelcomeEmail("def1@example.com", "Alex", "alex_1");
  await emailService.sendRegistrationConfirmationEmail("def2@example.com", "alex_2");
  await emailService.sendPasswordResetEmail("def3@example.com", "alex_3", "tok123");
  await emailService.sendRoomInvitationEmail({
    to: "def4@example.com",
    organizerName: "Host",
    roomTitle: "Sprint",
    targetDistance: 2000,
    roomCode: "ABCD",
    roomPin: "1234",
    joinUrl: "https://rowerrace.com/r/ABCD",
    isDuel: false,
  });
  await emailService.sendSubscriptionConfirmationEmail("def5@example.com", "Alex", "club_elite", "8.99 € / month");
  await emailService.sendSubscriptionCancellationEmail("def6@example.com", "Alex", "competitor");
  await emailService.sendAccountClosureEmail("def7@example.com", "Alex");
  await emailService.sendDuelChallengeEmail({
    to: "def8@example.com",
    challengerName: "Sam",
    challengerLogin: "sam",
    challengedName: "Alex",
    challengeId: "ch1",
    slotStart: futureIso,
    slotEnd: futureEndIso,
    targetDistance: 2000,
  });
  await emailService.sendDuelInvitationNewUserEmail({
    to: "def9@example.com",
    challengerName: "Sam",
    challengerLogin: "sam",
    slotStart: futureIso,
    slotEnd: futureEndIso,
    targetDistance: 2000,
    roomCode: "DUEL1",
    roomPin: "4321",
    inviteToken: "inv1",
  });
  await emailService.sendDuelResponseEmail({
    to: "def10@example.com",
    challengerName: "Sam",
    challengedName: "Alex",
    challengedLogin: "alex",
    challengeId: "ch1",
    accepted: true,
    slotStart: futureIso,
    slotEnd: futureEndIso,
    targetDistance: 2000,
  });
  await emailService.sendDuelCancelledEmail({
    to: "def11@example.com",
    recipientName: "Sam",
    cancelledByName: "Alex",
    cancelledByLogin: "alex",
    challengeId: "ch1",
    slotStart: futureIso,
    slotEnd: futureEndIso,
    isForfeit: false,
  });
  await emailService.sendTrialReminderEmail("def12@example.com", "Alex", "club_elite", new Date(futureIso));
  await emailService.sendTrialExpiredEmail("def13@example.com", "Alex", "club_elite", "ja");
  await emailService.sendFriendRequestEmail({
    to: "def14@example.com",
    recipientName: "Alex",
    requesterName: "Sam",
    requesterLogin: "sam",
    lang: "unknown_locale",
  });

  const sent = emailService.getSentEmails();
  assert.equal(sent.length, 14, "All 14 transactional emails should be logged");

  for (const mail of sent) {
    assert.ok(
      mail.html.includes('<html lang="en">'),
      `Expected <html lang="en"> for ${mail.to}, got subject: ${mail.subject}`
    );
  }
  assert.match(sent[0].subject, /Welcome to Rower Race/i);
  assert.match(sent[1].subject, /Registration Confirmed/i);
  assert.match(sent[2].subject, /Password Reset/i);
  assert.match(sent[3].subject, /Invitation to/i);
  assert.match(sent[4].subject, /Subscription Confirmed/i);
  assert.match(sent[5].subject, /Subscription Cancellation Confirmation/i);
  assert.match(sent[6].subject, /Permanent Account Closure/i);
  assert.match(sent[7].subject, /challenged to a 1v1 duel/i);
  assert.match(sent[8].subject, /challenged you to a duel/i);
  assert.match(sent[9].subject, /accepted your duel challenge/i);
  assert.match(sent[10].subject, /Duel cancelled by/i);
  assert.match(sent[11].subject, /trial ends soon/i);
  assert.match(sent[12].subject, /trial has ended/i);
  assert.match(sent[13].subject, /sent you a friend request/i);
});

test("3. Simulate checkout & Stripe webhook respect subscriber chosen language (fixes EN->FR precedence bug, supports DE/ES/IT/PT/FR, defaults EN)", async () => {
  const ctx = await createTestServer();
  try {
    const ts = Date.now();
    const cases = [
      { code: "en", lang: "en", expectedSubject: /Subscription Confirmed: Club \/ Elite/i, expectedHtmlLang: 'lang="en"' },
      { code: "fr", lang: "fr", expectedSubject: /Confirmation de votre abonnement Club \/ Élite/i, expectedHtmlLang: 'lang="fr"' },
      { code: "de", lang: "de", expectedSubject: /Bestätigung deines Abonnements: Club \/ Elite/i, expectedHtmlLang: 'lang="de"' },
      { code: "es", lang: "es", expectedSubject: /Confirmación de tu suscripción: Club \/ Élite/i, expectedHtmlLang: 'lang="es"' },
      { code: "it", lang: "it", expectedSubject: /Conferma del tuo abbonamento: Club \/ Élite/i, expectedHtmlLang: 'lang="it"' },
      { code: "pt", lang: "pt", expectedSubject: /Confirmação da sua subscrição: Club \/ Elite/i, expectedHtmlLang: 'lang="pt"' },
      { code: "none", lang: undefined, expectedSubject: /Subscription Confirmed: Club \/ Elite/i, expectedHtmlLang: 'lang="en"' },
    ];

    for (const tc of cases) {
      emailService.clearLog();
      const uid = `sub_lang_${tc.code}_${ts}`;
      const email = `${uid}@example.com`;
      await userStore.createUser({
        id: uid,
        login: uid,
        name: `Player ${tc.code}`,
        email,
        language: tc.lang,
      });

      const res = await fetch(`${ctx.baseUrl}/api/v1/subscriptions/simulate-checkout`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ userId: uid, tier: "club_elite" }),
      });
      assert.equal(res.status, 200);

      const sent = emailService.getSentEmails().find((e) => e.to === email);
      assert.ok(sent, `Confirmation email should be sent for case ${tc.code}`);
      assert.match(sent.subject, tc.expectedSubject, `Wrong subject for ${tc.code}: ${sent.subject}`);
      assert.ok(sent.html.includes(tc.expectedHtmlLang), `Wrong html lang for ${tc.code}`);
    }
  } finally {
    await ctx.close();
  }
});

test("4. Trial expiration & Stripe subscription deletion use subscriber chosen language or default to English", async () => {
  const ctx = await createTestServer();
  try {
    const ts = Date.now();

    // A. Expired trial with NO language chosen -> English
    emailService.clearLog();
    const uidDefault = `trial_def_${ts}`;
    const userDefault = await userStore.createUser({
      id: uidDefault,
      login: uidDefault,
      name: "Default Athlete",
      email: `${uidDefault}@example.com`,
      subscriptionTier: "competitor",
      subscriptionStatus: "trial",
      isSubscriber: true,
      trialTier: "competitor",
      trialExpiresAt: new Date(Date.now() - 3600000),
    });
    await promoTrialService.ensureTrialFreshness(userDefault);
    await new Promise((r) => setTimeout(r, 40));
    const defaultMail = emailService.getSentEmails().find((e) => e.to === userDefault.email);
    assert.ok(defaultMail, "Trial expired email must be sent");
    assert.match(defaultMail.subject, /Your free Competitor trial has ended/i);
    assert.ok(defaultMail.html.includes('<html lang="en">'));

    // B. Expired trial with German language chosen -> German
    emailService.clearLog();
    const uidDe = `trial_de_${ts}`;
    const userDe = await userStore.createUser({
      id: uidDe,
      login: uidDe,
      name: "Klaus",
      email: `${uidDe}@example.com`,
      language: "de",
      subscriptionTier: "competitor",
      subscriptionStatus: "trial",
      isSubscriber: true,
      trialTier: "competitor",
      trialExpiresAt: new Date(Date.now() - 3600000),
    });
    await promoTrialService.ensureTrialFreshness(userDe);
    await new Promise((r) => setTimeout(r, 40));
    const deMail = emailService.getSentEmails().find((e) => e.to === userDe.email);
    assert.ok(deMail, "German trial expired email must be sent");
    assert.match(deMail.subject, /Dein kostenloser Probemonat Wettkämpfer ist beendet/i);
    assert.ok(deMail.html.includes('<html lang="de">'));

    // C. Stripe subscription deleted for Spanish subscriber -> Spanish
    emailService.clearLog();
    const uidEs = `stripe_del_es_${ts}`;
    await userStore.createUser({
      id: uidEs,
      login: uidEs,
      name: "Carlos",
      email: `${uidEs}@example.com`,
      language: "es",
      isSubscriber: true,
      subscriptionTier: "competitor",
      subscriptionStatus: "active",
      stripeCustomerId: `cus_es_${ts}`,
      stripeSubscriptionId: `sub_es_${ts}`,
    });
    const delRes = await fetch(`${ctx.baseUrl}/api/v1/subscriptions/stripe/webhook`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        type: "customer.subscription.deleted",
        data: { object: { id: `sub_es_${ts}`, customer: `cus_es_${ts}`, metadata: { userId: uidEs } } },
      }),
    });
    assert.equal(delRes.status, 200);
    const esCancelMail = emailService.getSentEmails().find((e) => e.to === `${uidEs}@example.com`);
    assert.ok(esCancelMail, "Spanish cancellation email must be sent");
    assert.match(esCancelMail.subject, /Confirmación de cancelación/i);
    assert.ok(esCancelMail.html.includes('<html lang="es">'));
  } finally {
    await ctx.close();
  }
});

test("5. Registration preserves non-FR/EN chosen language (e.g. de) and defaults to English when omitted; notification prefs sync user.language", async () => {
  const ctx = await createTestServer();
  try {
    const ts = Date.now();

    // A. Registration with German chosen
    emailService.clearLog();
    const loginDe = `reg_de_${ts}`;
    const resDe = await fetch(`${ctx.baseUrl}/api/user/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        nom: "Weber",
        prenom: "Lukas",
        anneeNaissance: 1991,
        sexe: "M",
        pays: "Germany",
        language: "de",
        login: loginDe,
        email: `${loginDe}@example.com`,
        password: "Password123!",
      }),
    });
    assert.equal(resDe.status, 201);
    const dataDe = await resDe.json();
    assert.equal(dataDe.user.language, "de");
    await new Promise((r) => setTimeout(r, 60));
    const mailDe = emailService.getSentEmails().find((e) => e.to === `${loginDe}@example.com`);
    assert.ok(mailDe);
    assert.match(mailDe.subject, /Willkommen bei Rower Race/i);

    // B. Registration with no language and non-French country -> defaults to English
    emailService.clearLog();
    const loginDef = `reg_def_${ts}`;
    const resDef = await fetch(`${ctx.baseUrl}/api/user/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        nom: "Tanaka",
        prenom: "Ken",
        anneeNaissance: 1993,
        sexe: "M",
        pays: "Japan",
        login: loginDef,
        email: `${loginDef}@example.com`,
        password: "Password123!",
      }),
    });
    assert.equal(resDef.status, 201);
    const dataDef = await resDef.json();
    assert.equal(dataDef.user.language, "en");
    await new Promise((r) => setTimeout(r, 60));
    const mailDef = emailService.getSentEmails().find((e) => e.to === `${loginDef}@example.com`);
    assert.ok(mailDef);
    assert.match(mailDef.subject, /Welcome to Rower Race/i);

    // C. PUT /api/notifications/preferences syncs user.language in userStore
    const token = jwtService.sign({
      userId: loginDef,
      login: loginDef,
      role: "USER",
      isRevoked: false,
    });
    const prefRes = await fetch(`${ctx.baseUrl}/api/notifications/preferences`, {
      method: "PUT",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({ language: "it" }),
    });
    assert.equal(prefRes.status, 200);
    await new Promise((r) => setTimeout(r, 40));
    const fresh = await userStore.findUser(loginDef);
    assert.equal(fresh?.language, "it");
  } finally {
    await ctx.close();
  }
});
