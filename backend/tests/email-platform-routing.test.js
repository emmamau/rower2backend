const test = require("node:test");
const assert = require("node:assert/strict");

const {
  detectRequestPlatform,
  resolveUserTargetPlatform,
  MOBILE_ACTIVITY_WINDOW_MS,
} = require("../dist/utils/client-platform.util");
const { buildEmailActionUrl } = require("../dist/utils/email-link.util");
const emailService = require("../dist/services/email.service").default;

test("detectRequestPlatform: identifies Flutter mobile requests and defaults to web", () => {
  assert.equal(detectRequestPlatform(undefined), "web");
  assert.equal(detectRequestPlatform({ headers: {} }), "web");
  assert.equal(detectRequestPlatform({ headers: { "x-client-platform": "web" } }), "web");
  assert.equal(detectRequestPlatform({ headers: { "x-client-platform": "mobile" } }), "mobile");
  assert.equal(detectRequestPlatform({ headers: { "x-client-platform": "Flutter" } }), "mobile");
  assert.equal(
    detectRequestPlatform({
      headers: {
        "x-device-id": "dev-123",
        "x-flutter-signature": "abc123",
      },
    }),
    "mobile"
  );
});

test("resolveUserTargetPlatform: follows priority rules accurately", () => {
  const now = new Date("2026-12-15T10:00:00.000Z");

  // Unknown / guest -> web
  assert.equal(resolveUserTargetPlatform(null, now), "web");
  assert.equal(resolveUserTargetPlatform({}, now), "web");

  // Explicit lastLoginPlatform
  assert.equal(resolveUserTargetPlatform({ lastLoginPlatform: "mobile" }, now), "mobile");
  assert.equal(resolveUserTargetPlatform({ lastLoginPlatform: "web" }, now), "web");

  // Recent mobile activity (< 30 days) overrides old web login
  const recentMobile = new Date(now.getTime() - 2 * 24 * 60 * 60 * 1000);
  assert.equal(
    resolveUserTargetPlatform({ lastLoginPlatform: "web", lastMobileSeenAt: recentMobile }, now),
    "mobile"
  );

  // Stale mobile activity (> 30 days) falls back to web
  const staleMobile = new Date(now.getTime() - MOBILE_ACTIVITY_WINDOW_MS - 1000);
  assert.equal(
    resolveUserTargetPlatform({ lastLoginPlatform: "web", lastMobileSeenAt: staleMobile }, now),
    "web"
  );

  // Registered on mobile with no subsequent web login -> mobile
  assert.equal(resolveUserTargetPlatform({ registrationPlatform: "mobile" }, now), "mobile");

  // Registered on mobile but later logged in on web with no recent mobile seen -> web
  assert.equal(
    resolveUserTargetPlatform({ registrationPlatform: "mobile", lastLoginPlatform: "web" }, now),
    "web"
  );

  // fallbackPlatform: used for unknown/guest users when no explicit preference exists
  assert.equal(resolveUserTargetPlatform(null, now, "mobile"), "mobile");
  assert.equal(resolveUserTargetPlatform({}, now, "mobile"), "mobile");
  assert.equal(resolveUserTargetPlatform({ lastLoginPlatform: "web" }, now, "mobile"), "web");
  assert.equal(resolveUserTargetPlatform({ registrationPlatform: "web" }, now, "mobile"), "web");
  assert.equal(resolveUserTargetPlatform({ lastLoginPlatform: "mobile" }, now, "web"), "mobile");
});

test("buildEmailActionUrl: generates correct Web and Mobile App Link URLs for all route types", () => {
  const origin = "https://rowerrace.com";

  // home
  assert.equal(buildEmailActionUrl("home", {}, "web", origin), "https://rowerrace.com");
  assert.equal(buildEmailActionUrl("home", {}, "mobile", origin), "https://rowerrace.com/app/home");

  // room
  assert.equal(
    buildEmailActionUrl("room", { code: "KRMWZXQPL", pin: "4829", email: "Player@Example.com" }, "web", origin),
    "https://rowerrace.com/r/krm-wzx-qpl?email=player%40example.com"
  );
  assert.equal(
    buildEmailActionUrl("room", { code: "KRMWZXQPL", pin: "4829", email: "Player@Example.com" }, "mobile", origin),
    "https://rowerrace.com/app/r/krm-wzx-qpl?pin=4829&email=player%40example.com"
  );

  // duel_challenge
  assert.equal(
    buildEmailActionUrl(
      "duel_challenge",
      { code: "abc-def-ghi", challengeId: "duel_99", pin: "1234", email: "op@test.com" },
      "web",
      origin
    ),
    "https://rowerrace.com/r/abc-def-ghi?duelChallenge=duel_99&email=op%40test.com"
  );
  assert.equal(
    buildEmailActionUrl(
      "duel_challenge",
      { code: "abc-def-ghi", challengeId: "duel_99", pin: "1234", email: "op@test.com" },
      "mobile",
      origin
    ),
    "https://rowerrace.com/app/duels/duel_99?code=abc-def-ghi&pin=1234&email=op%40test.com"
  );

  // duel_invite
  assert.equal(
    buildEmailActionUrl("duel_invite", { code: "abc-def-ghi", inviteToken: "tok1", email: "new@test.com" }, "web", origin),
    "https://rowerrace.com/r/abc-def-ghi?duelInviteToken=tok1&email=new%40test.com"
  );
  assert.equal(
    buildEmailActionUrl("duel_invite", { code: "abc-def-ghi", inviteToken: "tok1", email: "new@test.com", pin: "7777" }, "mobile", origin),
    "https://rowerrace.com/app/r/abc-def-ghi?duelInviteToken=tok1&email=new%40test.com&pin=7777"
  );

  // reset_password
  assert.equal(
    buildEmailActionUrl("reset_password", { token: "sec_tok" }, "web", origin),
    "https://rowerrace.com/reset-password?token=sec_tok"
  );
  assert.equal(
    buildEmailActionUrl("reset_password", { token: "sec_tok" }, "mobile", origin),
    "https://rowerrace.com/app/reset-password?token=sec_tok"
  );

  // account / subscription / leaderboard / duels
  assert.equal(buildEmailActionUrl("account", {}, "mobile", origin), "https://rowerrace.com/app/account");
  assert.equal(buildEmailActionUrl("subscription", {}, "mobile", origin), "https://rowerrace.com/app/subscription");
  assert.equal(buildEmailActionUrl("leaderboard", {}, "mobile", origin), "https://rowerrace.com/app/leaderboard");
  assert.equal(buildEmailActionUrl("duels", {}, "mobile", origin), "https://rowerrace.com/app/duels");
});

test("EmailService: renders mobile App Links and mobile CTA labels (FR/EN) when targetPlatform is mobile", async () => {
  emailService.clearLog();

  await emailService.sendRoomInvitationEmail({
    to: "mob.fr@example.com",
    organizerName: "Emma",
    roomTitle: "Régate Test",
    targetDistance: 2000,
    roomCode: "abc-def-ghi",
    roomPin: "4829",
    joinUrl: "https://rowerrace.com/r/abc-def-ghi",
    isDuel: false,
    lang: "fr",
    targetPlatform: "mobile",
  });

  await emailService.sendPasswordResetEmail("mob.en@example.com", "john", "tok_xyz", "en", "mobile");

  await emailService.sendDuelChallengeEmail({
    to: "duel.mob@example.com",
    challengerName: "Alice",
    challengerLogin: "alice",
    challengedName: "Bob",
    challengeId: "duel_42",
    slotStart: "2026-12-20T14:00:00.000Z",
    slotEnd: "2026-12-20T15:00:00.000Z",
    targetDistance: 2000,
    roomCode: "xyz-uvw-rst",
    roomPin: "9988",
    lang: "fr",
    targetPlatform: "mobile",
  });

  const sent = emailService.getSentEmails();
  assert.equal(sent.length, 3);

  assert.ok(sent[0].html.includes("/app/r/abc-def-ghi?pin=4829&email=mob.fr%40example.com"));
  assert.ok(sent[0].html.includes("Rejoindre dans l'application"));

  assert.ok(sent[1].html.includes("/app/reset-password?token=tok_xyz"));
  assert.ok(sent[1].html.includes("Reset in the app"));

  assert.ok(sent[2].html.includes("/app/duels/duel_42?code=xyz-uvw-rst&pin=9988&email=duel.mob%40example.com"));
  assert.ok(sent[2].html.includes("Ouvrir le duel dans l'app"));
});
