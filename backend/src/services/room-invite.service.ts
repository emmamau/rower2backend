import userStore, { StoredUser } from "./user-store.service";
import emailService, { getEmailConfig } from "./email.service";
import pushNotificationService from "./push-notification.service";
import { RaceManager } from "./race-manager.service";
import socketGateway from "../websocket/socket.gateway";
import { buildShareableRoomUrl } from "../utils/room-link.util";
import { buildEmailActionUrl } from "../utils/email-link.util";
import { resolveUserTargetPlatform, UserPlatform } from "../utils/client-platform.util";
import {
  generateIcsCalendar,
  generateGoogleCalendarUrl,
  generateOutlookCalendarUrl,
  CalendarEventParams,
} from "../utils/calendar.util";

export interface ResolvedInvitee {
  key: string;
  user: StoredUser | null;
  email: string | null;
  displayLabel: string;
  source: "email" | "user";
}

export interface ResolveInviteesResult {
  ok: boolean;
  invitees: ResolvedInvitee[];
  status?: number;
  code?: "UNKNOWN_INVITEE_USERNAME" | "SELF_INVITE_NOT_ALLOWED" | "NO_VALID_INVITEES" | "DUEL_INVITE_LIMIT" | "INVITE_QUOTA_EXCEEDED";
  error?: string;
  unknownUsers?: string[];
  maxAllowed?: number;
  submittedCount?: number;
}

const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function normalizeRawInviteeEntries(rawInvitees: unknown, rawEmails: unknown): string[] {
  const entries: string[] = [];

  const pushEntry = (val: unknown) => {
    if (val === null || val === undefined) return;
    if (typeof val === "string") {
      const trimmed = val.trim();
      if (trimmed) entries.push(trimmed);
      return;
    }
    if (typeof val === "object") {
      const obj = val as Record<string, unknown>;
      const candidate =
        (typeof obj.userId === "string" && obj.userId.trim()) ||
        (typeof obj.username === "string" && obj.username.trim()) ||
        (typeof obj.login === "string" && obj.login.trim()) ||
        (typeof obj.pseudo === "string" && obj.pseudo.trim()) ||
        (typeof obj.email === "string" && obj.email.trim()) ||
        "";
      if (candidate) entries.push(candidate);
    }
  };

  if (Array.isArray(rawInvitees)) {
    for (const item of rawInvitees) pushEntry(item);
  } else if (typeof rawInvitees === "string" && rawInvitees.trim()) {
    pushEntry(rawInvitees);
  }

  if (Array.isArray(rawEmails)) {
    for (const item of rawEmails) pushEntry(item);
  } else if (typeof rawEmails === "string" && rawEmails.trim()) {
    pushEntry(rawEmails);
  }

  return entries;
}

function isSelfUser(hostUser: StoredUser | null, hostUserId: string, candidateUser: StoredUser | null, candidateEmail: string | null): boolean {
  const hostIdLower = String(hostUser?.id || hostUserId || "").trim().toLowerCase();
  const hostLoginLower = String(hostUser?.login || "").trim().toLowerCase();
  const hostEmailLower = String(hostUser?.email || "").trim().toLowerCase();

  if (candidateUser) {
    const cId = String(candidateUser.id || "").trim().toLowerCase();
    const cLogin = String(candidateUser.login || "").trim().toLowerCase();
    if (hostIdLower && (cId === hostIdLower || cLogin === hostIdLower)) return true;
    if (hostLoginLower && (cId === hostLoginLower || cLogin === hostLoginLower)) return true;
  }

  if (candidateEmail && hostEmailLower && candidateEmail.toLowerCase() === hostEmailLower) {
    return true;
  }

  return false;
}

export async function resolveRoomInvitees(params: {
  rawInvitees?: unknown;
  rawEmails?: unknown;
  hostUser: StoredUser | null;
  hostUserId: string;
  isDuel: boolean;
  maxAllowedInvitations: number;
  planName?: string;
  isHostAdmin?: boolean;
  requireAtLeastOne?: boolean;
}): Promise<ResolveInviteesResult> {
  const {
    rawInvitees,
    rawEmails,
    hostUser,
    hostUserId,
    isDuel,
    maxAllowedInvitations,
    planName = "Gratuite",
    isHostAdmin = false,
    requireAtLeastOne = true,
  } = params;

  const entries = normalizeRawInviteeEntries(rawInvitees, rawEmails);
  if (entries.length === 0) {
    if (!requireAtLeastOne) {
      return { ok: true, invitees: [] };
    }
    return {
      ok: false,
      status: 400,
      code: "NO_VALID_INVITEES",
      error: "Aucune adresse e-mail ou pseudo valide fourni.",
      invitees: [],
    };
  }

  const resolved: ResolvedInvitee[] = [];
  const seenUserIds = new Set<string>();
  const seenEmails = new Set<string>();
  const unknownUsers: string[] = [];

  for (const rawEntry of entries) {
    const trimmed = rawEntry.trim();
    if (!trimmed) continue;

    if (trimmed.includes("@")) {
      const emailLower = trimmed.toLowerCase();
      if (!EMAIL_REGEX.test(emailLower)) {
        unknownUsers.push(trimmed);
        continue;
      }

      const targetPlayer = await userStore.findUserByEmail(emailLower);

      if (isSelfUser(hostUser, hostUserId, targetPlayer, emailLower)) {
        return {
          ok: false,
          status: 400,
          code: "SELF_INVITE_NOT_ALLOWED",
          error: "Vous ne pouvez pas vous inviter vous-même.",
          invitees: [],
        };
      }

      const targetIdLower = targetPlayer?.id ? String(targetPlayer.id).toLowerCase() : null;
      if (seenEmails.has(emailLower) || (targetIdLower && seenUserIds.has(targetIdLower))) {
        continue;
      }

      seenEmails.add(emailLower);
      if (targetIdLower) seenUserIds.add(targetIdLower);

      resolved.push({
        key: targetIdLower ? `user:${targetIdLower}` : `email:${emailLower}`,
        user: targetPlayer || null,
        email: emailLower,
        displayLabel: targetPlayer ? (targetPlayer.login || targetPlayer.name || emailLower) : emailLower,
        source: targetPlayer ? "user" : "email",
      });
    } else {
      const targetPlayer = await userStore.findUserByPseudo(trimmed);
      if (!targetPlayer) {
        unknownUsers.push(trimmed);
        continue;
      }

      const targetEmail = targetPlayer.email ? String(targetPlayer.email).trim().toLowerCase() : null;
      if (isSelfUser(hostUser, hostUserId, targetPlayer, targetEmail)) {
        return {
          ok: false,
          status: 400,
          code: "SELF_INVITE_NOT_ALLOWED",
          error: "Vous ne pouvez pas vous inviter vous-même.",
          invitees: [],
        };
      }

      const targetIdLower = String(targetPlayer.id).toLowerCase();
      if (seenUserIds.has(targetIdLower) || (targetEmail && seenEmails.has(targetEmail))) {
        continue;
      }

      seenUserIds.add(targetIdLower);
      if (targetEmail) seenEmails.add(targetEmail);

      resolved.push({
        key: `user:${targetIdLower}`,
        user: targetPlayer,
        email: targetEmail && EMAIL_REGEX.test(targetEmail) ? targetEmail : null,
        displayLabel: targetPlayer.login || targetPlayer.name || targetPlayer.id,
        source: "user",
      });
    }
  }

  if (unknownUsers.length > 0) {
    return {
      ok: false,
      status: 400,
      code: "UNKNOWN_INVITEE_USERNAME",
      error: `Joueur introuvable : ${unknownUsers.join(", ")}`,
      unknownUsers,
      invitees: [],
    };
  }

  if (resolved.length === 0) {
    if (!requireAtLeastOne) {
      return { ok: true, invitees: [] };
    }
    return {
      ok: false,
      status: 400,
      code: "NO_VALID_INVITEES",
      error: "Aucune adresse e-mail ou pseudo valide fourni.",
      invitees: [],
    };
  }

  if (isDuel && resolved.length > 1) {
    return {
      ok: false,
      status: 400,
      code: "DUEL_INVITE_LIMIT",
      error: "En mode Duel 1 vs 1, un seul joueur peut être invité à la fois.",
      maxAllowed: 1,
      submittedCount: resolved.length,
      invitees: [],
    };
  }

  if (!isDuel && resolved.length > maxAllowedInvitations) {
    return {
      ok: false,
      status: 403,
      code: "INVITE_QUOTA_EXCEEDED",
      error: `Votre forfait (${isHostAdmin ? "Administrateur" : planName}) autorise au maximum ${maxAllowedInvitations} invitation(s). Veuillez réduire le nombre de destinataires ou surclasser votre abonnement.`,
      maxAllowed: maxAllowedInvitations,
      submittedCount: resolved.length,
      invitees: [],
    };
  }

  return { ok: true, invitees: resolved };
}

export function detectOrganizerLang(params: {
  requestedLang?: string;
  hostUser?: StoredUser | null;
  acceptLanguage?: string;
}): string {
  const requested = String(params.requestedLang || "").toLowerCase().trim();
  if (requested) {
    return requested.startsWith("fr") ? "fr" : "en";
  }
  if (params.hostUser) {
    const userLang = String(params.hostUser.language || (params.hostUser as any).preferredLanguage || "").toLowerCase().trim();
    const userCountry = String(params.hostUser.country || (params.hostUser as any).pays || "").toLowerCase().trim();
    const isFrenchCountry = ["france", "fr", "belgique", "belgium", "suisse", "switzerland", "canada", "luxembourg"].some((c) =>
      userCountry.includes(c)
    );
    if (userLang.startsWith("fr") || isFrenchCountry) {
      return "fr";
    }
  }
  if (String(params.acceptLanguage || "").toLowerCase().startsWith("fr")) {
    return "fr";
  }
  return "en";
}

export async function dispatchRoomInvitations(params: {
  race: any;
  invitees: ResolvedInvitee[];
  hostUser: StoredUser | null;
  hostUserId: string;
  isDuel: boolean;
  includeCalendarInvite: boolean;
  organizerLang: string;
  identifierFallback?: string;
  senderPlatform?: UserPlatform;
}): Promise<{
  sentRecipients: string[];
  hasCalendarInvite: boolean;
}> {
  const {
    race,
    invitees,
    hostUser,
    hostUserId,
    isDuel,
    includeCalendarInvite,
    organizerLang,
    identifierFallback,
    senderPlatform = "web",
  } = params;

  const emailConfig = getEmailConfig();
  const origin = emailConfig.frontendUrl;
  const codeOrIdent = race.code || identifierFallback || race.id;
  const joinUrl = buildShareableRoomUrl(origin, codeOrIdent);
  const organizerDisplayName =
    race.hostUserName ||
    hostUser?.name ||
    hostUserId ||
    (organizerLang.startsWith("fr") ? "L'organisateur" : "The Organizer");

  let frCalIcs: string | undefined;
  let frGoogleCalUrl: string | undefined;
  let frOutlookCalUrl: string | undefined;
  let enCalIcs: string | undefined;
  let enGoogleCalUrl: string | undefined;
  let enOutlookCalUrl: string | undefined;

  if (includeCalendarInvite && race.startMode === "scheduled" && race.scheduledStartTime) {
    const calParamsFr: CalendarEventParams = {
      eventId: race.id,
      title: `Régate Rower Race : ${race.title}`,
      description: `Régate connectée Rower Race (${race.targetDistance}m).\nOrganisée par ${organizerDisplayName}.\nLien direct : ${joinUrl}\nCode salon : ${codeOrIdent}\nCode Garmin : ${race.pinCode}`,
      url: joinUrl,
      startTime: race.scheduledStartTime,
      durationMinutes: 45,
      organizerName: organizerDisplayName,
      organizerEmail: hostUser?.email || "contact@rowerrace.com",
    };
    frCalIcs = generateIcsCalendar(calParamsFr);
    frGoogleCalUrl = generateGoogleCalendarUrl(calParamsFr);
    frOutlookCalUrl = generateOutlookCalendarUrl(calParamsFr);

    const calParamsEn: CalendarEventParams = {
      eventId: race.id,
      title: `Rower Race Regatta: ${race.title}`,
      description: `Connected Rower Race Regatta (${race.targetDistance}m).\nHosted by ${organizerDisplayName}.\nDirect link: ${joinUrl}\nWeb room code: ${codeOrIdent}\nGarmin watch code: ${race.pinCode}`,
      url: joinUrl,
      startTime: race.scheduledStartTime,
      durationMinutes: 45,
      organizerName: organizerDisplayName,
      organizerEmail: hostUser?.email || "contact@rowerrace.com",
    };
    enCalIcs = generateIcsCalendar(calParamsEn);
    enGoogleCalUrl = generateGoogleCalendarUrl(calParamsEn);
    enOutlookCalUrl = generateOutlookCalendarUrl(calParamsEn);
  }

  const sentRecipients: string[] = [];

  for (const invitee of invitees) {
    try {
      const targetPlayer = invitee.user;
      if (targetPlayer) {
        RaceManager.getInstance().addInvitedUserToRace(race, targetPlayer);
      }
      let recipientLang = organizerLang;
      if (targetPlayer) {
        const playerLang = String(targetPlayer.language || (targetPlayer as any).preferredLanguage || "").toLowerCase().trim();
        if (playerLang) {
          recipientLang = playerLang.startsWith("fr") ? "fr" : "en";
        }
      }

      const recipientPlatform = resolveUserTargetPlatform(
        targetPlayer,
        new Date(),
        senderPlatform
      );
      const isRecipientFr = recipientLang.startsWith("fr");

      // Send email only if an email address is available
      if (invitee.email) {
        const recipientJoinUrl = buildEmailActionUrl(
          "room",
          {
            code: codeOrIdent,
            pin: recipientPlatform === "mobile" ? race.pinCode || "" : undefined,
            email: invitee.email,
          },
          recipientPlatform,
          origin
        );
        const icsContent = isRecipientFr ? frCalIcs : enCalIcs;
        const googleCalUrl = isRecipientFr ? frGoogleCalUrl : enGoogleCalUrl;
        const outlookCalUrl = isRecipientFr ? frOutlookCalUrl : enOutlookCalUrl;

        await emailService.sendRoomInvitationEmail({
          to: invitee.email,
          organizerName: organizerDisplayName,
          roomTitle: race.title,
          targetDistance: race.targetDistance,
          roomCode: race.code || codeOrIdent,
          roomPin: race.pinCode || "",
          joinUrl: recipientJoinUrl,
          isDuel,
          scheduledStartTime:
            race.startMode === "scheduled" && race.scheduledStartTime
              ? race.scheduledStartTime instanceof Date
                ? race.scheduledStartTime.toISOString()
                : String(race.scheduledStartTime)
              : undefined,
          timezone: race.timezone,
          icsCalendarContent: icsContent,
          googleCalendarUrl: googleCalUrl,
          outlookCalendarUrl: outlookCalUrl,
          lang: recipientLang,
          targetPlatform: recipientPlatform,
        });
      }

      // Always send push notification & socket event if target is a registered human user
      if (targetPlayer && !pushNotificationService.isBotOrNonHumanUser(targetPlayer.id)) {
        const scheduledIso =
          race.startMode === "scheduled" && race.scheduledStartTime
            ? race.scheduledStartTime instanceof Date
              ? race.scheduledStartTime.toISOString()
              : String(race.scheduledStartTime)
            : undefined;

        pushNotificationService
          .sendToUsers([targetPlayer.id], {
            type: isDuel ? "INVITATION_DUEL" : "INVITATION_ROOM",
            roomId: race.id,
            roomCode: race.code || codeOrIdent,
            pin: race.pinCode || "",
            scheduledAt: scheduledIso,
            title: race.title,
            hostName: organizerDisplayName,
            params: {
              hostName: organizerDisplayName,
              challengerName: organizerDisplayName,
              title: race.title,
              distance: race.targetDistance,
            },
          })
          .catch(() => {});

        socketGateway.emitToUser(targetPlayer.id, "room:invitation_received", {
          roomId: race.id,
          roomCode: race.code || codeOrIdent,
          pin: race.pinCode || "",
          title: race.title,
          hostName: organizerDisplayName,
          targetDistance: race.targetDistance,
          isDuel,
          scheduledAt: scheduledIso,
        });
      }

      sentRecipients.push(invitee.displayLabel);
    } catch (err) {
      console.error(`[RoomInviteService] Erreur envoi invitation vers ${invitee.displayLabel}:`, err);
    }
  }

  return {
    sentRecipients,
    hasCalendarInvite: Boolean(frCalIcs || enCalIcs),
  };
}
