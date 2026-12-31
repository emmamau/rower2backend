/**
 * Service de gestion des courriels pour la plateforme Rower Race.
 * Intégration directe de l'API REST Resend (HTTPS) avec modèles Cyber/Sport responsive,
 * internationalisation complète (fr, en, de, es, it, pt) dans la langue choisie par le joueur
 * avec repli strict par défaut en anglais ("en"), et mode simulation pour dev/tests.
 */
import { UserPlatform } from "../utils/client-platform.util";
import { buildEmailActionUrl } from "../utils/email-link.util";
import {
  CalendarEventParams,
  generateGoogleCalendarUrl,
  generateIcsCalendar,
  generateOutlookCalendarUrl,
} from "../utils/calendar.util";
import {
  EMAIL_LOCALE_BY_LANG,
  EmailLang,
  getDefaultAnonymousRowerLabel,
  getDefaultRowerLabel,
  getEmailChromeCopy,
  getEmailTranslations,
  getGarminGuideCopy,
  getLocalizedPlanName,
  getLocalizedPlanPrice,
  normalizeEmailLang,
  resolveRecipientEmailLang,
} from "../utils/email-i18n.util";
import {
  ADMIN_EMAIL_CONTACT_ADDRESS,
  getAdminEmailSignatureCopy,
  sanitizeAdminEmailCtaUrl,
} from "../utils/admin-email-templates.util";

export {
  EmailLang,
  getLocalizedPlanName,
  getLocalizedPlanPrice,
  normalizeEmailLang,
  resolveRecipientEmailLang,
};

export interface EmailAttachment {
  filename: string;
  content: string; // Base64 ou contenu texte
  type?: string;
}

export interface EmailPayload {
  to: string;
  bcc?: string | string[];
  replyTo?: string;
  subject: string;
  text: string;
  html?: string;
  attachments?: EmailAttachment[];
}

export interface AdminDirectEmailParams {
  to: string;
  recipientName: string;
  subject: string;
  message: string;
  lang?: string;
  includeGreeting?: boolean;
  ctaText?: string;
  ctaUrl?: string;
  isTest?: boolean;
  bccAddress?: string;
}

export interface RenderedAdminDirectEmail {
  to: string;
  bcc?: string;
  replyTo: string;
  lang: EmailLang;
  subject: string;
  html: string;
  text: string;
  ctaText?: string;
  ctaUrl?: string;
}

export interface RoomInvitationEmailParams {
  to: string;
  organizerName: string;
  roomTitle: string;
  targetDistance: number;
  roomCode: string;
  roomPin: string;
  joinUrl: string;
  isDuel: boolean;
  scheduledStartTime?: string;
  timezone?: string;
  icsCalendarContent?: string;
  googleCalendarUrl?: string;
  outlookCalendarUrl?: string;
  lang?: string;
  targetPlatform?: UserPlatform;
}

export interface DuelInvitationNewUserParams {
  to: string;
  challengerName: string;
  challengerLogin: string;
  slotStart: string;
  slotEnd: string;
  timezone?: string;
  targetDistance: number;
  roomCode: string;
  roomPin: string;
  inviteToken: string;
  lang?: string;
  targetPlatform?: UserPlatform;
}

export interface EmailConfig {
  resendApiKey: string;
  fromEmail: string;
  frontendUrl: string;
  logoUrl: string;
}

/**
 * Palette de l'identité visuelle Rower Race (couleurs du logo kayak néon du site).
 */
export const BRAND_COLORS = {
  bg: "#060913",
  card: "#0c1a38",
  cyan: "#00f0ff",
  pink: "#ff0055",
  orange: "#ff6600",
  yellow: "#ffe600",
  text: "#e2e8f0",
  dim: "#94a3b8",
} as const;

export function getEmailConfig(): EmailConfig {
  const rawAppEnv = (process.env.APP_ENV || "").trim().toLowerCase();
  const isDev = rawAppEnv === "dev" || rawAppEnv === "development" || rawAppEnv === "staging";
  const isProd = !isDev && process.env.NODE_ENV === "production";
  const defaultFrontend = isProd
    ? "https://rowerrace.com"
    : isDev && process.env.RENDER
      ? "https://rowerrace-web-dev.onrender.com"
      : "http://localhost:4200";
  const frontendUrl = (process.env.FRONTEND_URL || defaultFrontend).trim().replace(/\/+$/, "");
  // Les clients mail (Gmail, Outlook) bloquent le SVG : logo PNG publié par le frontend.
  // En local, le logo de production est utilisé (localhost n'est pas joignable depuis un client mail).
  const logoOrigin = frontendUrl.includes("localhost") ? "https://rowerrace.com" : frontendUrl;
  return {
    resendApiKey: (process.env.RESEND_API_KEY || "").trim(),
    fromEmail: (process.env.EMAIL_FROM || "Rower Race <contact@rowerrace.com>").trim(),
    frontendUrl,
    logoUrl: (process.env.EMAIL_LOGO_URL || `${logoOrigin}/email/rowerrace-logo.png`).trim(),
  };
}

/**
 * Échappe les caractères HTML spéciaux pour prévenir l'injection HTML dans les courriels.
 */
export function escapeHtml(str: string): string {
  return String(str ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

const GARMIN_APP_ID = "1a93aebb-cb01-4d7c-8f10-9c3ccead7734";

function resolveLangParam(langOrIsFr?: boolean | string | null): EmailLang {
  if (typeof langOrIsFr === "boolean") {
    return langOrIsFr ? "fr" : "en";
  }
  return normalizeEmailLang(langOrIsFr);
}

export function getGarminAppUrl(langOrIsFr: boolean | string = "en"): string {
  const lang = resolveLangParam(langOrIsFr);
  const locale = EMAIL_LOCALE_BY_LANG[lang] || "en-US";
  return `https://apps.garmin.com/${locale}/apps/${GARMIN_APP_ID}`;
}

/**
 * Génère le bloc HTML et texte expliquant comment installer l'application Rower Race
 * sur la montre Garmin et rejoindre une course avec le code PIN.
 */
export function buildGarminWatchGuideBlock(
  langOrIsFr: boolean | string = "en",
  roomPin?: string
): { html: string; text: string } {
  const lang = resolveLangParam(langOrIsFr);
  const copy = getGarminGuideCopy(lang);
  const appUrl = getGarminAppUrl(lang);
  const trimmedPin = (roomPin || "").trim();
  const safePin = trimmedPin ? escapeHtml(trimmedPin) : "";

  const pinInstructionHtml = safePin
    ? copy.pinWithCodeHtml(safePin)
    : copy.pinNoCodeHtml;
  const pinInstructionText = trimmedPin
    ? copy.pinWithCodeText(trimmedPin)
    : copy.pinNoCodeText;

  const html = `
        <!-- GARMIN WATCH PAIRING GUIDE (CONNECT IQ STORE) -->
        <div style="background-color: #0b1528; border: 1px solid rgba(0, 240, 255, 0.35); border-radius: 8px; padding: 18px; margin: 24px 0;">
          <div style="display: flex; align-items: center; margin-bottom: 12px;">
            <span style="font-size: 20px; margin-right: 8px;">⌚</span>
            <span style="font-size: 14px; font-weight: bold; text-transform: uppercase; letter-spacing: 1px; color: #00f0ff;">
              ${copy.title}
            </span>
          </div>
          <ol style="margin: 0; padding-left: 20px; color: #cbd5e1; font-size: 14px; line-height: 1.6;">
            <li style="margin-bottom: 10px;">
              ${copy.step1Html(appUrl)}
            </li>
            <li style="margin-bottom: 10px;">
              ${copy.step2Html}
            </li>
            <li style="margin-bottom: 10px;">
              ${copy.step3Html(pinInstructionHtml)}
            </li>
            <li style="margin-bottom: 4px;">
              ${copy.step4Html}
            </li>
          </ol>
        </div>`;

  const text = `${copy.textHeader}\n${copy.textStep1(appUrl)}\n${copy.textStep2}\n${copy.textStep3(pinInstructionText)}\n${copy.textStep4}`;

  return { html, text };
}

/**
 * Générateur de gabarit HTML responsive aux couleurs Cyber / Sport de Rower Race.
 */
export function renderCyberEmailHtml(params: {
  title: string;
  preheader: string;
  bodyContentHtml: string;
  ctaText?: string;
  ctaUrl?: string;
  securityNote?: string;
  lang?: string;
}): string {
  const htmlLang = normalizeEmailLang(params.lang);
  const chrome = getEmailChromeCopy(htmlLang);
  const emailConfig = getEmailConfig();
  const logoUrl = emailConfig.logoUrl;
  const logoLinkUrl = emailConfig.frontendUrl;
  const safeTitle = escapeHtml(params.title);
  const safePreheader = escapeHtml(params.preheader);

  const ctaBlock = params.ctaUrl && params.ctaText ? `
    <div style="text-align: center; margin: 32px 0 24px 0;">
      <a href="${params.ctaUrl}" style="background-color: ${BRAND_COLORS.pink}; background-image: linear-gradient(90deg, ${BRAND_COLORS.pink} 0%, ${BRAND_COLORS.orange} 55%, ${BRAND_COLORS.yellow} 100%); color: #ffffff; font-weight: 800; text-decoration: none; padding: 15px 30px; border-radius: 8px; display: inline-block; font-size: 15px; letter-spacing: 0.8px; text-transform: uppercase; text-shadow: 0 1px 2px rgba(0, 0, 0, 0.35); box-shadow: 0 0 18px rgba(255, 0, 85, 0.45);">
        ${params.ctaText}
      </a>
    </div>
  ` : "";

  const securityBlock = params.securityNote ? `
    <div style="background-color: rgba(0, 240, 255, 0.05); border-left: 3px solid #00f0ff; padding: 12px 16px; margin-top: 24px; border-radius: 4px; font-size: 13px; color: #94a3b8; line-height: 1.5;">
      ${params.securityNote}
    </div>
  ` : "";

  return `<!DOCTYPE html>
<html lang="${htmlLang}">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>${safeTitle}</title>
</head>
<body style="margin: 0; padding: 0; background-color: #060913; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif; color: #f1f5f9;">
  <div style="display: none; font-size: 1px; color: #060913; line-height: 1px; max-height: 0px; max-width: 0px; opacity: 0; overflow: hidden;">
    ${safePreheader}
  </div>
  <table role="presentation" border="0" cellpadding="0" cellspacing="0" width="100%" style="background-color: #060913; padding: 30px 15px;">
    <tr>
      <td align="center">
        <table role="presentation" border="0" cellpadding="0" cellspacing="0" width="100%" style="max-width: 580px; background-color: #0b1226; border: 1px solid rgba(0, 240, 255, 0.35); border-radius: 12px; overflow: hidden; box-shadow: 0 10px 30px rgba(0,0,0,0.5);">
          <!-- Header Branding -->
          <tr>
            <td style="padding: 26px 30px 20px 30px; text-align: center; background-color: ${BRAND_COLORS.bg}; background-image: linear-gradient(180deg, rgba(0, 240, 255, 0.10) 0%, rgba(6, 9, 19, 0) 100%);">
              <a href="${logoLinkUrl}" style="text-decoration: none;" title="ROWER RACE">
                <img src="${logoUrl}" width="76" height="76" alt="ROWER RACE" style="display: block; margin: 0 auto 10px auto; width: 76px; height: 76px; border: 0; outline: none;">
              </a>
              <div style="font-size: 26px; font-weight: 900; letter-spacing: 3px; text-transform: uppercase; line-height: 1.1;">
                <span style="color: ${BRAND_COLORS.cyan};">ROWER</span> <span style="color: ${BRAND_COLORS.pink};">RACE</span>
              </div>
              <div style="font-size: 12px; color: ${BRAND_COLORS.dim}; letter-spacing: 1px; text-transform: uppercase; margin-top: 6px;">
                ${chrome.subtitle}
              </div>
            </td>
          </tr>
          <!-- Barre aux couleurs de la coque du logo -->
          <tr>
            <td style="height: 4px; line-height: 4px; font-size: 0; background-color: ${BRAND_COLORS.orange}; background-image: linear-gradient(90deg, ${BRAND_COLORS.pink} 0%, ${BRAND_COLORS.orange} 50%, ${BRAND_COLORS.yellow} 100%);">&nbsp;</td>
          </tr>
          <!-- Content Body -->
          <tr>
            <td style="padding: 30px; font-size: 15px; line-height: 1.6; color: #cbd5e1;">
              ${params.bodyContentHtml}
              ${ctaBlock}
              ${securityBlock}
            </td>
          </tr>
          <!-- Footer -->
          <tr>
            <td style="padding: 20px 30px; text-align: center; font-size: 12px; color: #64748b; border-top: 1px solid rgba(255, 255, 255, 0.05);">
              ${chrome.footer}
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`;
}

export class EmailService {
  private static instance: EmailService;
  private sentEmailsLog: EmailPayload[] = [];
  private bccEnabled = false;
  private bccAddress = "contact@rowerrace.com";

  private constructor() {}

  public static getInstance(): EmailService {
    if (!EmailService.instance) {
      EmailService.instance = new EmailService();
    }
    return EmailService.instance;
  }

  public setBccSettings(settings: { emailBccEnabled?: boolean; emailBccAddress?: string }): void {
    if (typeof settings.emailBccEnabled === "boolean") {
      this.bccEnabled = settings.emailBccEnabled;
    }
    if (typeof settings.emailBccAddress === "string") {
      const trimmed = settings.emailBccAddress.trim();
      if (trimmed) {
        this.bccAddress = trimmed;
      }
    }
  }

  public getBccSettings(): { emailBccEnabled: boolean; emailBccAddress: string } {
    return {
      emailBccEnabled: this.bccEnabled,
      emailBccAddress: this.bccAddress,
    };
  }

  /**
   * Envoi d'un courriel via l'API REST HTTPS Resend (ou simulation si non configuré)
   */
  public async sendEmail(payload: EmailPayload): Promise<{ success: boolean; messageId: string }> {
    const messageId = `msg_${Date.now()}_${Math.random().toString(36).substring(2, 7)}`;

    const normalizedTo = (payload.to || "").trim().toLowerCase();
    let effectiveBcc: string | string[] | undefined = payload.bcc;
    if (effectiveBcc) {
      if (Array.isArray(effectiveBcc)) {
        const filtered = effectiveBcc
          .map((addr) => String(addr || "").trim())
          .filter((addr) => addr.length > 0 && addr.toLowerCase() !== normalizedTo);
        effectiveBcc = filtered.length > 0 ? filtered : undefined;
      } else {
        const trimmedBcc = String(effectiveBcc).trim();
        effectiveBcc =
          trimmedBcc.length > 0 && trimmedBcc.toLowerCase() !== normalizedTo
            ? trimmedBcc
            : undefined;
      }
    } else if (this.bccEnabled && this.bccAddress) {
      const normalizedBcc = this.bccAddress.trim().toLowerCase();
      if (normalizedBcc && normalizedTo !== normalizedBcc) {
        effectiveBcc = this.bccAddress.trim();
      }
    }

    const loggedPayload: EmailPayload = effectiveBcc ? { ...payload, bcc: effectiveBcc } : { ...payload, bcc: undefined };
    this.sentEmailsLog.push(loggedPayload);

    const config = getEmailConfig();

    if (config.resendApiKey && process.env.NODE_ENV !== "test") {
      try {
        const reqBody: Record<string, any> = {
          from: config.fromEmail,
          to: payload.to,
          subject: payload.subject,
          text: payload.text,
          html: payload.html || payload.text.replace(/\n/g, "<br>"),
        };
        if (effectiveBcc) {
          reqBody.bcc = effectiveBcc;
        }
        if (payload.replyTo) {
          reqBody.reply_to = payload.replyTo;
        }
        if (payload.attachments && payload.attachments.length > 0) {
          reqBody.attachments = payload.attachments.map((att) => ({
            filename: att.filename,
            content: att.content,
          }));
        }

        const response = await fetch("https://api.resend.com/emails", {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            Authorization: `Bearer ${config.resendApiKey}`,
          },
          body: JSON.stringify(reqBody),
        });

        if (response.ok) {
          const data = (await response.json()) as any;
          return { success: true, messageId: data.id || messageId };
        } else {
          const errText = await response.text();
          console.error(`[EmailService/Resend] Erreur envoi: ${response.status} - ${errText}`);
        }
      } catch (err) {
        console.error("[EmailService/Resend] Exception envoi courriel:", err);
      }
    } else {
      const bccLog = effectiveBcc ? ` | BCC: ${Array.isArray(effectiveBcc) ? effectiveBcc.join(",") : effectiveBcc}` : "";
      console.log(`[EmailService] Mode simulation (RESEND_API_KEY absente) vers: ${payload.to}${bccLog} | Sujet: ${payload.subject}`);
    }

    return { success: true, messageId };
  }

  /**
   * Envoi d'un courriel de bienvenue lors de la création d'un compte abonné
   */
  public async sendWelcomeEmail(
    to: string,
    userName: string,
    login: string,
    lang: string = "en",
    targetPlatform: UserPlatform = "web"
  ): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, t } = getEmailTranslations(lang);
    const isMobile = targetPlatform === "mobile";
    const actionUrl = buildEmailActionUrl("home", {}, targetPlatform, config.frontendUrl);
    const displayName = (userName || login).trim();
    const w = t.welcome;

    const subject = w.subject;
    const bodyContentHtml = `
      <h2 style="color: #ffffff; font-size: 20px; margin-top: 0; margin-bottom: 16px;">
        ${w.greeting(displayName)}
      </h2>
      <p style="margin-bottom: 20px;">
        ${w.introHtml}
      </p>

      <div style="background-color: #0d1527; border: 1px solid rgba(0, 240, 255, 0.3); border-radius: 8px; padding: 18px; margin: 20px 0;">
        <div style="font-size: 13px; text-transform: uppercase; letter-spacing: 1px; color: #94a3b8; margin-bottom: 6px;">
          ${w.loginLabel}
        </div>
        <div style="font-size: 20px; font-weight: bold; color: #00f0ff; font-family: monospace;">
          ${login}
        </div>
      </div>

      <div style="background-color: rgba(0, 240, 255, 0.05); border: 1px solid rgba(0, 240, 255, 0.2); border-radius: 8px; padding: 16px; margin: 20px 0;">
        <div style="font-size: 14px; font-weight: bold; color: #00f0ff; margin-bottom: 8px;">
          ${w.garminTitle}
        </div>
        <p style="margin: 0 0 8px 0; font-size: 13px; color: #cbd5e1; line-height: 1.5;">
          ${w.garminInstallHtml}
        </p>
        <p style="margin: 0; font-size: 13px; color: #94a3b8; line-height: 1.5;">
          ${w.garminPinHtml(login)}
        </p>
      </div>

      <p style="margin-bottom: 12px;">
        ${w.perksIntro}
      </p>
      <ul style="padding-left: 20px; margin-bottom: 24px; color: #cbd5e1;">
        <li style="margin-bottom: 8px;">${w.perk1Html}</li>
        <li style="margin-bottom: 8px;">${w.perk2Html}</li>
        <li style="margin-bottom: 8px;">${w.perk3Html}</li>
      </ul>
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: w.preheader(login),
      bodyContentHtml,
      ctaText: isMobile ? w.ctaMobile : w.ctaWeb,
      ctaUrl: actionUrl,
      securityNote: w.securityNote,
      lang: resolvedLang,
    });

    const text = w.text(displayName, login, actionUrl);
    const res = await this.sendEmail({ to, subject, text, html });
    return res.success;
  }

  /**
   * Envoi d'un courriel de confirmation d'inscription via l'application Garmin
   */
  public async sendRegistrationConfirmationEmail(
    to: string,
    login: string,
    lang: string = "en",
    targetPlatform: UserPlatform = "web"
  ): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, t } = getEmailTranslations(lang);
    const isMobile = targetPlatform === "mobile";
    const actionUrl = buildEmailActionUrl("home", {}, targetPlatform, config.frontendUrl);
    const c = t.registrationConfirm;

    const subject = c.subject;
    const bodyContentHtml = `
      <h2 style="color: #ffffff; font-size: 20px; margin-top: 0; margin-bottom: 16px;">
        ${c.heading(login)}
      </h2>
      <p style="margin-bottom: 20px;">
        ${c.p1}
      </p>
      <p style="margin-bottom: 24px;">
        ${c.p2}
      </p>
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: c.preheader(login),
      bodyContentHtml,
      ctaText: isMobile ? c.ctaMobile : c.ctaWeb,
      ctaUrl: actionUrl,
      lang: resolvedLang,
    });

    const text = c.text(login, actionUrl);
    const res = await this.sendEmail({ to, subject, text, html });
    return res.success;
  }

  /**
   * Envoi d'un courriel de réinitialisation de mot de passe sécurisé
   */
  public async sendPasswordResetEmail(
    to: string,
    login: string,
    resetToken: string,
    lang: string = "en",
    targetPlatform: UserPlatform = "web"
  ): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, t } = getEmailTranslations(lang);
    const isMobile = targetPlatform === "mobile";
    const resetUrl = buildEmailActionUrl("reset_password", { token: resetToken }, targetPlatform, config.frontendUrl);
    const c = t.passwordReset;

    const subject = c.subject;
    const bodyContentHtml = `
      <h2 style="color: #ffffff; font-size: 20px; margin-top: 0; margin-bottom: 16px;">
        ${c.heading}
      </h2>
      <p style="margin-bottom: 16px;">
        ${c.p1Html(login)}
      </p>
      <p style="margin-bottom: 20px;">
        ${c.p2Html}
      </p>
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: c.preheader(login),
      bodyContentHtml,
      ctaText: isMobile ? c.ctaMobile : c.ctaWeb,
      ctaUrl: resetUrl,
      securityNote: c.securityNote,
      lang: resolvedLang,
    });

    const text = c.text(login, resetUrl);
    const res = await this.sendEmail({ to, subject, text, html });
    return res.success;
  }

  /**
   * Envoi d'une invitation à une régate ou un duel 1v1 avec codes, lien direct canonique (/r/:code),
   * explications détaillées d'installation et d'appairage montre Garmin Connect IQ Store,
   * et rendez-vous d'agenda iCalendar (.ics) si planifié.
   * Langue : celle du joueur invité (si inscrit), sinon celle de l'organisateur, sinon anglais par défaut.
   */
  public async sendRoomInvitationEmail(params: RoomInvitationEmailParams): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, locale, t } = getEmailTranslations(params.lang);
    const c = t.roomInvite;

    const targetPlatform: UserPlatform = params.targetPlatform || "web";
    const isMobile = targetPlatform === "mobile";
    const code = params.roomCode || "";
    const canonicalJoinUrl = buildEmailActionUrl(
      "room",
      {
        code,
        pin: isMobile ? params.roomPin : undefined,
        email: params.to,
      },
      targetPlatform,
      config.frontendUrl
    );

    const orgName = (params.organizerName || getDefaultAnonymousRowerLabel(resolvedLang)).trim();

    let scheduleSectionHtml = "";
    let scheduleSectionText = "";
    if (params.scheduledStartTime) {
      const d = new Date(params.scheduledStartTime);
      const tz = params.timezone || "Europe/Paris";
      let formattedDate = params.scheduledStartTime;
      try {
        const dtf = new Intl.DateTimeFormat(locale, {
          weekday: "long",
          day: "numeric",
          month: "long",
          year: "numeric",
          hour: "2-digit",
          minute: "2-digit",
          timeZone: tz,
        });
        formattedDate = `${dtf.format(d)} (${tz})`;
      } catch {}

      const calButtonsHtml = (params.googleCalendarUrl || params.outlookCalendarUrl) ? `
        <div style="margin-top: 14px; display: flex; flex-wrap: wrap; gap: 10px;">
          ${params.googleCalendarUrl ? `<a href="${params.googleCalendarUrl}" style="background-color: #1e293b; color: #38bdf8; border: 1px solid rgba(56, 189, 248, 0.4); text-decoration: none; padding: 8px 14px; border-radius: 6px; font-size: 13px; font-weight: 600; display: inline-block;">${c.calGoogleLabel}</a>` : ""}
          ${params.outlookCalendarUrl ? `<a href="${params.outlookCalendarUrl}" style="background-color: #1e293b; color: #38bdf8; border: 1px solid rgba(56, 189, 248, 0.4); text-decoration: none; padding: 8px 14px; border-radius: 6px; font-size: 13px; font-weight: 600; display: inline-block;">${c.calOutlookLabel}</a>` : ""}
        </div>
      ` : "";

      scheduleSectionHtml = `
        <div style="background-color: #0b1329; border-left: 3px solid #f59e0b; padding: 14px 18px; border-radius: 6px; margin: 18px 0;">
          <div style="font-size: 12px; font-weight: bold; text-transform: uppercase; letter-spacing: 1px; color: #f59e0b; margin-bottom: 4px;">
            ${c.schedHeader}
          </div>
          <div style="font-size: 16px; font-weight: bold; color: #ffffff;">
            ${formattedDate}
          </div>
          ${calButtonsHtml}
          ${params.icsCalendarContent ? `<div style="font-size: 12px; color: #94a3b8; margin-top: 8px;">${c.icsNoteHtml}</div>` : ""}
        </div>
      `;
      scheduleSectionText = c.schedTextLine(formattedDate);
    }

    const modeBadge = params.isDuel ? c.duelBadge : c.multiBadge;
    const subject = params.isDuel
      ? c.duelSubject(orgName)
      : c.multiSubject(params.roomTitle, orgName);
    const preheader = params.isDuel
      ? c.duelPreheader(orgName, params.roomTitle, params.targetDistance)
      : c.multiPreheader(orgName, params.roomTitle, params.targetDistance);
    const ctaText = isMobile
      ? (params.isDuel ? c.ctaMobileDuel : c.ctaMobileMulti)
      : (params.isDuel ? c.ctaWebDuel : c.ctaWebMulti);
    const securityNote = c.securityNote(canonicalJoinUrl);
    const garminGuide = buildGarminWatchGuideBlock(resolvedLang, params.roomPin);

    const bodyContentHtml = `
      <div style="display: inline-block; background-color: rgba(0, 240, 255, 0.12); border: 1px solid #00f0ff; color: #00f0ff; font-size: 12px; font-weight: bold; text-transform: uppercase; padding: 4px 12px; border-radius: 20px; margin-bottom: 16px; letter-spacing: 1px;">
        ${modeBadge}
      </div>
      <h2 style="color: #ffffff; font-size: 22px; margin-top: 0; margin-bottom: 14px; line-height: 1.3;">
        ${c.greetingHtml(orgName)}
      </h2>
      <p style="margin-bottom: 18px; color: #cbd5e1; font-size: 15px;">
        ${params.isDuel ? c.duelIntroHtml : c.multiIntroHtml}
      </p>

      <!-- RACE SUMMARY & CODES CARD -->
      <div style="background-color: #0d1527; border: 1px solid rgba(0, 240, 255, 0.25); border-radius: 8px; padding: 18px; margin: 20px 0;">
        <table role="presentation" border="0" cellpadding="0" cellspacing="0" width="100%">
          <tr>
            <td style="padding-bottom: 10px;">
              <span style="font-size: 12px; text-transform: uppercase; color: #94a3b8; letter-spacing: 0.5px;">${c.raceNameLabel}</span>
              <div style="font-size: 17px; font-weight: bold; color: #ffffff; margin-top: 2px;">${params.roomTitle}</div>
            </td>
          </tr>
          <tr>
            <td style="padding-bottom: 12px;">
              <span style="font-size: 12px; text-transform: uppercase; color: #94a3b8; letter-spacing: 0.5px;">${c.distanceLabel}</span>
              <div style="font-size: 16px; font-weight: bold; color: #00f0ff; margin-top: 2px;">${params.targetDistance} ${c.metersUnit}</div>
            </td>
          </tr>
          <tr>
            <td style="padding-top: 10px; border-top: 1px solid rgba(255, 255, 255, 0.08);">
              <table role="presentation" border="0" cellpadding="0" cellspacing="0" width="100%">
                <tr>
                  <td width="50%" style="vertical-align: top;">
                    <div style="font-size: 11px; text-transform: uppercase; color: #94a3b8;">${c.webCodeLabel}</div>
                    <div style="font-size: 18px; font-weight: bold; color: #00f0ff; font-family: monospace; letter-spacing: 1px;">${params.roomCode}</div>
                  </td>
                  <td width="50%" style="vertical-align: top;">
                    <div style="font-size: 11px; text-transform: uppercase; color: #94a3b8;">${c.garminCodeLabel}</div>
                    <div style="font-size: 18px; font-weight: bold; color: #ffe600; font-family: monospace; letter-spacing: 2px;">${params.roomPin}</div>
                  </td>
                </tr>
              </table>
            </td>
          </tr>
        </table>
      </div>

      ${scheduleSectionHtml}

      ${garminGuide.html}

      <!-- SMARTPHONE & WEB BROWSER OPTION -->
      <div style="background-color: rgba(255, 255, 255, 0.03); border-left: 3px solid #00f0ff; padding: 12px 16px; margin: 18px 0; border-radius: 4px; font-size: 13px; color: #cbd5e1; line-height: 1.5;">
        ${c.mobileOptionHtml(params.isDuel, canonicalJoinUrl)}
      </div>
    `;

    const text = c.text({
      org: orgName,
      title: params.roomTitle,
      dist: params.targetDistance,
      schedText: scheduleSectionText,
      url: canonicalJoinUrl,
      code: params.roomCode,
      pin: params.roomPin,
      guideText: garminGuide.text,
    });

    const html = renderCyberEmailHtml({
      title: subject,
      preheader,
      bodyContentHtml,
      ctaText,
      ctaUrl: canonicalJoinUrl,
      securityNote,
      lang: resolvedLang,
    });

    const attachments: EmailAttachment[] = [];
    if (params.icsCalendarContent) {
      attachments.push({
        filename: `invitation-regate-${params.roomCode}.ics`,
        content: Buffer.from(params.icsCalendarContent, "utf-8").toString("base64"),
        type: "text/calendar",
      });
    }

    const res = await this.sendEmail({
      to: params.to,
      subject,
      text,
      html,
      attachments: attachments.length > 0 ? attachments : undefined,
    });
    return res.success;
  }

  /**
   * Envoi d'un courriel de confirmation de souscription à un abonnement payant (Compétiteur ou Club / Élite)
   */
  public async sendSubscriptionConfirmationEmail(
    to: string,
    userName: string,
    planName: string,
    priceFormatted: string,
    nextBillingDate?: string,
    lang: string = "en",
    targetPlatform: UserPlatform = "web"
  ): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, t } = getEmailTranslations(lang);
    const c = t.subConfirm;
    const isMobile = targetPlatform === "mobile";
    const actionUrl = buildEmailActionUrl("subscription", {}, targetPlatform, config.frontendUrl);
    const displayName = (userName || getDefaultRowerLabel(resolvedLang)).trim();
    const localizedPlan = getLocalizedPlanName(planName, resolvedLang);
    const localizedPrice = getLocalizedPlanPrice(priceFormatted, resolvedLang);

    const subject = c.subject(localizedPlan);
    const planLower = (planName || localizedPlan).toLowerCase();
    const isPro =
      planLower.includes("élite") ||
      planLower.includes("elite") ||
      planLower.includes("pro") ||
      planLower.includes("premium");
    const perksHtml = isPro ? c.perksProHtml : c.perksStdHtml;
    const billingInfo = nextBillingDate
      ? c.billingNextHtml(nextBillingDate)
      : c.billingRecurringHtml;

    const bodyContentHtml = `
      <div style="display: inline-block; background-color: rgba(16, 185, 129, 0.15); border: 1px solid #10b981; color: #10b981; font-size: 12px; font-weight: bold; text-transform: uppercase; padding: 4px 12px; border-radius: 20px; margin-bottom: 16px; letter-spacing: 1px;">
        ${c.badge}
      </div>
      <h2 style="color: #ffffff; font-size: 22px; margin-top: 0; margin-bottom: 14px;">
        ${c.heading(displayName)}
      </h2>
      <p style="margin-bottom: 16px; color: #cbd5e1; font-size: 15px;">
        ${c.introHtml(localizedPlan, localizedPrice)}
      </p>

      <div style="background-color: #0d1527; border: 1px solid rgba(0, 240, 255, 0.3); border-radius: 8px; padding: 18px; margin: 20px 0;">
        <div style="font-size: 13px; text-transform: uppercase; letter-spacing: 1px; color: #00f0ff; font-weight: bold; margin-bottom: 10px;">
          ${c.perksTitle}
        </div>
        <ul style="padding-left: 20px; margin: 0; color: #cbd5e1; font-size: 14px; line-height: 1.6;">
          ${perksHtml}
        </ul>
      </div>

      ${billingInfo}
      <p style="margin-bottom: 12px; font-size: 13px; color: #94a3b8;">
        ${c.manageHtml}
      </p>
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: c.preheader(localizedPlan),
      bodyContentHtml,
      ctaText: isMobile ? c.ctaMobile : c.ctaWeb,
      ctaUrl: actionUrl,
      securityNote: c.securityNote,
      lang: resolvedLang,
    });

    const text = c.text(displayName, localizedPlan, localizedPrice, actionUrl);
    const res = await this.sendEmail({ to, subject, text, html });
    return res.success;
  }

  /**
   * Envoi d'un courriel de confirmation de clôture / résiliation d'un abonnement
   */
  public async sendSubscriptionCancellationEmail(
    to: string,
    userName: string,
    planName: string,
    effectiveDate?: string,
    lang: string = "en",
    targetPlatform: UserPlatform = "web"
  ): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, t } = getEmailTranslations(lang);
    const c = t.subCancel;
    const isMobile = targetPlatform === "mobile";
    const actionUrl = buildEmailActionUrl("account", {}, targetPlatform, config.frontendUrl);
    const displayName = (userName || getDefaultRowerLabel(resolvedLang)).trim();
    const localizedPlan = getLocalizedPlanName(planName, resolvedLang);

    const subject = c.subject;
    const dateNote = effectiveDate
      ? c.dateEffectiveHtml(effectiveDate)
      : c.dateImmediateHtml;

    const bodyContentHtml = `
      <div style="display: inline-block; background-color: rgba(245, 158, 11, 0.15); border: 1px solid #f59e0b; color: #f59e0b; font-size: 12px; font-weight: bold; text-transform: uppercase; padding: 4px 12px; border-radius: 20px; margin-bottom: 16px; letter-spacing: 1px;">
        ${c.badge}
      </div>
      <h2 style="color: #ffffff; font-size: 22px; margin-top: 0; margin-bottom: 14px;">
        ${c.greeting(displayName)}
      </h2>
      <p style="margin-bottom: 16px; color: #cbd5e1; font-size: 15px;">
        ${c.introHtml(localizedPlan)}
      </p>

      ${dateNote}

      <div style="background-color: #0d1527; border: 1px solid rgba(255, 255, 255, 0.1); border-radius: 8px; padding: 18px; margin: 20px 0;">
        <div style="font-size: 13px; text-transform: uppercase; letter-spacing: 1px; color: #94a3b8; font-weight: bold; margin-bottom: 8px;">
          ${c.changesTitle}
        </div>
        <ul style="padding-left: 20px; margin: 0; color: #cbd5e1; font-size: 14px; line-height: 1.6;">
          <li style="margin-bottom: 6px;">${c.change1Html}</li>
          <li style="margin-bottom: 6px;">${c.change2Html}</li>
          <li style="margin-bottom: 6px;">${c.change3Html}</li>
        </ul>
      </div>
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: c.preheader(localizedPlan),
      bodyContentHtml,
      ctaText: isMobile ? c.ctaMobile : c.ctaWeb,
      ctaUrl: actionUrl,
      securityNote: c.securityNote,
      lang: resolvedLang,
    });

    const text = c.text(displayName, localizedPlan, actionUrl);
    const res = await this.sendEmail({ to, subject, text, html });
    return res.success;
  }

  /**
   * Envoi d'un courriel de confirmation de fermeture et suppression définitive d'un compte (RGPD Art. 17)
   */
  public async sendAccountClosureEmail(to: string, userName: string, lang: string = "en"): Promise<boolean> {
    const { lang: resolvedLang, t } = getEmailTranslations(lang);
    const c = t.accountClosure;
    const displayName = (userName || getDefaultRowerLabel(resolvedLang)).trim();

    const subject = c.subject;
    const bodyContentHtml = `
      <div style="display: inline-block; background-color: rgba(239, 68, 68, 0.15); border: 1px solid #ef4444; color: #ef4444; font-size: 12px; font-weight: bold; text-transform: uppercase; padding: 4px 12px; border-radius: 20px; margin-bottom: 16px; letter-spacing: 1px;">
        ${c.badge}
      </div>
      <h2 style="color: #ffffff; font-size: 22px; margin-top: 0; margin-bottom: 14px;">
        ${c.greeting(displayName)}
      </h2>
      <p style="margin-bottom: 16px; color: #cbd5e1; font-size: 15px;">
        ${c.introHtml}
      </p>

      <div style="background-color: #0d1527; border: 1px solid rgba(239, 68, 68, 0.3); border-radius: 8px; padding: 18px; margin: 20px 0;">
        <ul style="padding-left: 20px; margin: 0; color: #cbd5e1; font-size: 14px; line-height: 1.6;">
          <li style="margin-bottom: 8px;">${c.bullet1Html}</li>
          <li style="margin-bottom: 8px;">${c.bullet2Html}</li>
        </ul>
      </div>

      <p style="margin-bottom: 12px; color: #94a3b8; font-size: 14px;">
        ${c.farewellHtml}
      </p>
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: c.preheader,
      bodyContentHtml,
      securityNote: c.securityNote,
      lang: resolvedLang,
    });

    const text = c.text(displayName);
    const res = await this.sendEmail({ to, subject, text, html });
    return res.success;
  }

  public async sendDuelChallengeEmail(params: {
    to: string;
    challengerName: string;
    challengerLogin: string;
    challengedName: string;
    challengeId: string;
    slotStart: string;
    slotEnd: string;
    timezone?: string;
    targetDistance: number;
    roomCode?: string;
    roomPin?: string;
    lang?: string;
    targetPlatform?: UserPlatform;
  }): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, locale, t } = getEmailTranslations(params.lang);
    const c = t.duelChallenge;
    const targetPlatform: UserPlatform = params.targetPlatform || "web";
    const isMobile = targetPlatform === "mobile";
    const tz = params.timezone || "Europe/Paris";
    let slotFormatted = `${params.slotStart} - ${params.slotEnd}`;
    try {
      const startD = new Date(params.slotStart);
      const endD = new Date(params.slotEnd);
      const dateStr = new Intl.DateTimeFormat(locale, {
        weekday: "long",
        day: "numeric",
        month: "long",
        year: "numeric",
        timeZone: tz,
      }).format(startD);
      const startHour = new Intl.DateTimeFormat(locale, {
        hour: "2-digit",
        minute: "2-digit",
        timeZone: tz,
      }).format(startD);
      const endHour = new Intl.DateTimeFormat(locale, {
        hour: "2-digit",
        minute: "2-digit",
        timeZone: tz,
      }).format(endD);
      slotFormatted = `${dateStr} • ${startHour} - ${endHour} (${tz})`;
    } catch {}

    const targetUrl = buildEmailActionUrl(
      "duel_challenge",
      {
        code: params.roomCode,
        challengeId: params.challengeId,
        pin: isMobile ? params.roomPin : undefined,
        email: params.to,
      },
      targetPlatform,
      config.frontendUrl
    );
    const safeChallengerName = escapeHtml(params.challengerName);
    const safeChallengerLogin = escapeHtml(params.challengerLogin);
    const safeChallengedName = escapeHtml(params.challengedName);
    const safeRoomCode = escapeHtml(params.roomCode || "");
    const safeRoomPin = escapeHtml(params.roomPin || "");
    const safeSlotFormatted = escapeHtml(slotFormatted);
    const subject = c.subject(params.challengerName);
    const garminGuide = buildGarminWatchGuideBlock(resolvedLang, params.roomPin);

    const bodyContentHtml = `
      <div style="display: inline-block; background-color: rgba(255, 0, 85, 0.15); border: 1px solid #ff0055; color: #ff0055; font-size: 12px; font-weight: bold; text-transform: uppercase; padding: 4px 12px; border-radius: 20px; margin-bottom: 16px;">
        ${c.badge}
      </div>
      <h2 style="color: #ffffff; font-size: 21px; margin-top: 0; margin-bottom: 14px;">
        ${c.greeting(safeChallengedName)}
      </h2>
      <p style="margin-bottom: 16px; color: #cbd5e1; font-size: 16px;">
        ${c.introHtml(safeChallengerName, safeChallengerLogin)}
      </p>
      <div style="background-color: #0d1527; border: 1px solid rgba(0, 240, 255, 0.3); border-radius: 8px; padding: 16px; margin: 18px 0;">
        <div style="margin-bottom: 8px;"><span style="color:#94a3b8;">${c.slotLabel}</span> <strong style="color:#ffe600;">${safeSlotFormatted}</strong></div>
        <div style="margin-bottom: 8px;"><span style="color:#94a3b8;">${c.distanceLabel}</span> <strong style="color:#00f0ff;">${params.targetDistance} m</strong></div>
        ${safeRoomCode ? `<div style="margin-bottom: 8px;"><span style="color:#94a3b8;">${c.roomLabel}</span> <strong style="color:#00f0ff;">${safeRoomCode}</strong></div>` : ""}
        ${safeRoomPin ? `<div><span style="color:#94a3b8;">${c.pinLabel}</span> <strong style="color:#ffffff;">${safeRoomPin}</strong></div>` : ""}
      </div>
      <div style="background-color: rgba(255, 102, 0, 0.12); border-left: 4px solid #ff6600; padding: 12px 16px; border-radius: 4px; margin: 18px 0; color: #f8fafc;">
        ${c.deadlineHtml}
      </div>
      <p style="margin-bottom: 12px; color: #94a3b8; font-size: 14px;">
        ${c.ctaLeadHtml}
      </p>
      ${garminGuide.html}
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: subject,
      bodyContentHtml,
      ctaText: isMobile ? c.ctaMobile : c.ctaWeb,
      ctaUrl: targetUrl,
      lang: resolvedLang,
    });

    const text = c.text({
      challengedName: params.challengedName,
      challengerName: params.challengerName,
      challengerLogin: params.challengerLogin,
      slot: slotFormatted,
      dist: params.targetDistance,
      code: params.roomCode,
      pin: params.roomPin,
      url: targetUrl,
      guideText: garminGuide.text,
    });

    const res = await this.sendEmail({ to: params.to, subject, text, html });
    return res.success;
  }

  /**
   * Envoi d'une invitation à un duel 1v1 pour un ami non encore inscrit sur Rower Race.
   */
  public async sendDuelInvitationNewUserEmail(params: DuelInvitationNewUserParams): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, locale, t } = getEmailTranslations(params.lang);
    const c = t.duelInviteNewUser;
    const targetPlatform: UserPlatform = params.targetPlatform || "web";
    const tz = params.timezone || "Europe/Paris";
    const signupUrl = buildEmailActionUrl(
      "duel_invite",
      {
        code: params.roomCode,
        inviteToken: params.inviteToken,
        email: params.to,
        pin: targetPlatform === "mobile" ? params.roomPin : undefined,
      },
      targetPlatform,
      config.frontendUrl
    );

    let dateStr = params.slotStart;
    let slotTimeStr = `${params.slotStart} - ${params.slotEnd}`;
    let durationMinutes = 30;
    try {
      const startD = new Date(params.slotStart);
      const endD = new Date(params.slotEnd);
      if (!isNaN(startD.getTime()) && !isNaN(endD.getTime())) {
        dateStr = new Intl.DateTimeFormat(locale, {
          weekday: "long",
          day: "numeric",
          month: "long",
          year: "numeric",
          timeZone: tz,
        }).format(startD);
        const startHour = new Intl.DateTimeFormat(locale, {
          hour: "2-digit",
          minute: "2-digit",
          timeZone: tz,
        }).format(startD);
        const endHour = new Intl.DateTimeFormat(locale, {
          hour: "2-digit",
          minute: "2-digit",
          timeZone: tz,
        }).format(endD);
        slotTimeStr = `${startHour} - ${endHour}`;
        const diffMins = Math.round((endD.getTime() - startD.getTime()) / 60000);
        if (Number.isFinite(diffMins) && diffMins > 0) {
          durationMinutes = diffMins;
        }
      }
    } catch {}

    let icsContent = "";
    let googleCalendarUrl = "";
    let outlookCalendarUrl = "";
    try {
      const calParams: CalendarEventParams = {
        eventId: `duel-${params.inviteToken || params.roomCode || Date.now()}`,
        title: c.calTitle(params.challengerName, params.targetDistance),
        description: c.calDescription({
          challenger: params.challengerName,
          login: params.challengerLogin,
          dist: params.targetDistance,
          code: params.roomCode,
          pin: params.roomPin,
          url: signupUrl,
        }),
        url: signupUrl,
        startTime: params.slotStart,
        durationMinutes,
        organizerName: params.challengerName,
      };
      icsContent = generateIcsCalendar(calParams);
      googleCalendarUrl = generateGoogleCalendarUrl(calParams);
      outlookCalendarUrl = generateOutlookCalendarUrl(calParams);
    } catch {}

    const subject = c.subject(params.challengerName);
    const preheader = c.preheader(params.challengerName, params.targetDistance);

    const calButtonsHtml = (googleCalendarUrl || outlookCalendarUrl) ? `
      <div style="margin-top: 12px; display: flex; flex-wrap: wrap; gap: 10px;">
        ${googleCalendarUrl ? `<a href="${googleCalendarUrl}" style="background-color: #1e293b; color: #38bdf8; border: 1px solid rgba(56, 189, 248, 0.4); text-decoration: none; padding: 8px 14px; border-radius: 6px; font-size: 13px; font-weight: 600; display: inline-block;">${c.calGoogleLabel}</a>` : ""}
        ${outlookCalendarUrl ? `<a href="${outlookCalendarUrl}" style="background-color: #1e293b; color: #38bdf8; border: 1px solid rgba(56, 189, 248, 0.4); text-decoration: none; padding: 8px 14px; border-radius: 6px; font-size: 13px; font-weight: 600; display: inline-block;">📅 Outlook / Office 365</a>` : ""}
      </div>
    ` : "";

    const calendarBlockHtml = (calButtonsHtml || icsContent) ? `
      <div style="background-color: #0b1329; border-left: 3px solid ${BRAND_COLORS.orange}; padding: 14px 18px; border-radius: 6px; margin: 18px 0;">
        <div style="font-size: 12px; font-weight: bold; text-transform: uppercase; letter-spacing: 1px; color: ${BRAND_COLORS.orange}; margin-bottom: 4px;">
          ${c.calHeader}
        </div>
        ${calButtonsHtml}
        ${icsContent ? `<div style="font-size: 12px; color: ${BRAND_COLORS.dim}; margin-top: 10px;">${c.icsNoteHtml}</div>` : ""}
      </div>
    ` : "";

    const safeChallengerName = escapeHtml(params.challengerName);
    const safeChallengerLogin = escapeHtml(params.challengerLogin);
    const safeTz = escapeHtml(tz);
    const safeTo = escapeHtml(params.to);
    const safeRoomCode = escapeHtml(params.roomCode || "");
    const safeRoomPin = escapeHtml(params.roomPin || "");
    const safeDateStr = escapeHtml(dateStr);
    const safeSlotTimeStr = escapeHtml(slotTimeStr);
    const safeSignupUrl = escapeHtml(signupUrl);
    const garminGuide = buildGarminWatchGuideBlock(resolvedLang, params.roomPin);

    const bodyContentHtml = `
      <div style="display: inline-block; background-color: rgba(255, 0, 85, 0.15); border: 1px solid ${BRAND_COLORS.pink}; color: ${BRAND_COLORS.pink}; font-size: 12px; font-weight: bold; text-transform: uppercase; padding: 4px 12px; border-radius: 20px; margin-bottom: 16px; letter-spacing: 1px;">
        ${c.badge}
      </div>
      <h2 style="color: #ffffff; font-size: 22px; margin-top: 0; margin-bottom: 14px; line-height: 1.3;">
        ${c.headingHtml(safeChallengerName)}
      </h2>
      <p style="margin-bottom: 18px; color: #cbd5e1; font-size: 15px;">
        ${c.introHtml(safeChallengerName, safeChallengerLogin)}
      </p>

      <div style="background-color: #0d1527; border: 1px solid rgba(0, 240, 255, 0.3); border-radius: 8px; padding: 18px; margin: 20px 0;">
        <div style="font-size: 12px; text-transform: uppercase; letter-spacing: 1px; color: ${BRAND_COLORS.cyan}; font-weight: bold; margin-bottom: 12px;">
          ${c.detailsTitle}
        </div>
        <div style="margin-bottom: 8px;">
          <span style="color: ${BRAND_COLORS.dim};">${c.distanceLabel}</span>
          <strong style="color: ${BRAND_COLORS.cyan};">${params.targetDistance} m</strong>
        </div>
        <div style="margin-bottom: 8px;">
          <span style="color: ${BRAND_COLORS.dim};">${c.slotLabel}</span>
          <strong style="color: ${BRAND_COLORS.yellow};">${safeDateStr} (${safeSlotTimeStr})</strong>
        </div>
        <div${safeRoomCode || safeRoomPin ? ` style="margin-bottom: 8px;"` : ""}>
          <span style="color: ${BRAND_COLORS.dim};">${c.tzLabel}</span>
          <strong style="color: #ffffff;">${safeTz}</strong>
        </div>
        ${safeRoomCode ? `<div${safeRoomPin ? ` style="margin-bottom: 8px;"` : ""}><span style="color: ${BRAND_COLORS.dim};">${c.roomLabel}</span> <strong style="color: ${BRAND_COLORS.cyan}; font-family: monospace;">${safeRoomCode}</strong></div>` : ""}
        ${safeRoomPin ? `<div><span style="color: ${BRAND_COLORS.dim};">${c.pinLabel}</span> <strong style="color: ${BRAND_COLORS.yellow}; font-family: monospace;">${safeRoomPin}</strong></div>` : ""}
      </div>

      <div style="background-color: rgba(0, 240, 255, 0.05); border-left: 3px solid ${BRAND_COLORS.cyan}; padding: 12px 16px; border-radius: 4px; margin: 18px 0; color: ${BRAND_COLORS.text}; font-size: 14px;">
        ${c.signupNoteHtml}
      </div>

      ${garminGuide.html}

      ${calendarBlockHtml}
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader,
      bodyContentHtml,
      ctaText: c.ctaText,
      ctaUrl: signupUrl,
      securityNote: c.securityNote(safeTo, safeSignupUrl),
      lang: resolvedLang,
    });

    const text = c.text({
      challenger: params.challengerName,
      login: params.challengerLogin,
      dist: params.targetDistance,
      dateStr,
      slotTimeStr,
      tz,
      code: params.roomCode,
      pin: params.roomPin,
      url: signupUrl,
      gCal: googleCalendarUrl || undefined,
      oCal: outlookCalendarUrl || undefined,
      guideText: garminGuide.text,
    });

    const attachments: EmailAttachment[] = [];
    if (icsContent) {
      attachments.push({
        filename: "invitation-duel-rowerrace.ics",
        content: Buffer.from(icsContent, "utf-8").toString("base64"),
        type: "text/calendar",
      });
    }

    const res = await this.sendEmail({
      to: params.to,
      subject,
      text,
      html,
      attachments: attachments.length > 0 ? attachments : undefined,
    });
    return res.success;
  }

  public async sendDuelResponseEmail(params: {
    to: string;
    challengerName: string;
    challengedName: string;
    challengedLogin: string;
    challengeId: string;
    accepted: boolean;
    slotStart: string;
    slotEnd: string;
    timezone?: string;
    targetDistance: number;
    roomCode?: string;
    roomPin?: string;
    lang?: string;
    targetPlatform?: UserPlatform;
  }): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, locale, t } = getEmailTranslations(params.lang);
    const c = t.duelResponse;
    const targetPlatform: UserPlatform = params.targetPlatform || "web";
    const isMobile = targetPlatform === "mobile";
    const actionUrl = params.accepted && params.roomCode
      ? buildEmailActionUrl(
          "room",
          {
            code: params.roomCode,
            pin: isMobile ? params.roomPin : undefined,
            email: params.to,
          },
          targetPlatform,
          config.frontendUrl
        )
      : buildEmailActionUrl("duels", {}, targetPlatform, config.frontendUrl);
    const tz = params.timezone || "Europe/Paris";
    let slotFormatted = `${params.slotStart}`;
    try {
      slotFormatted = new Intl.DateTimeFormat(locale, {
        weekday: "long",
        day: "numeric",
        month: "long",
        hour: "2-digit",
        minute: "2-digit",
        timeZone: tz,
      }).format(new Date(params.slotStart));
    } catch {}

    const subject = params.accepted
      ? c.subjectAccepted(params.challengedName)
      : c.subjectDeclined(params.challengedName);

    const safeChallengerName = escapeHtml(params.challengerName);
    const safeChallengedName = escapeHtml(params.challengedName);
    const safeChallengedLogin = escapeHtml(params.challengedLogin);
    const safeRoomPin = escapeHtml(params.roomPin || "");
    const safeSlotFormatted = escapeHtml(slotFormatted);

    const bodyContentHtml = `
      <h2 style="color: #ffffff; font-size: 20px; margin-top: 0;">
        ${c.greeting(safeChallengerName)}
      </h2>
      <p style="color: #cbd5e1;">
        ${c.introHtml(safeChallengedName, safeChallengedLogin, params.accepted, safeSlotFormatted, params.targetDistance)}
      </p>
      ${params.accepted
        ? `<p style="color: #10b981;">${c.acceptedNoteHtml(safeRoomPin || undefined)}</p>`
        : `<p style="color: #94a3b8;">${c.declinedNoteHtml}</p>`}
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: subject,
      bodyContentHtml,
      ctaText: isMobile ? c.ctaMobile : c.ctaWeb,
      ctaUrl: actionUrl,
      lang: resolvedLang,
    });

    const text = c.text({
      challenger: params.challengerName,
      challenged: params.challengedName,
      login: params.challengedLogin,
      accepted: params.accepted,
      slot: slotFormatted,
      dist: params.targetDistance,
    });

    const res = await this.sendEmail({ to: params.to, subject, text, html });
    return res.success;
  }

  public async sendDuelCancelledEmail(params: {
    to: string;
    recipientName: string;
    cancelledByName: string;
    cancelledByLogin: string;
    challengeId: string;
    slotStart: string;
    slotEnd: string;
    timezone?: string;
    isForfeit: boolean;
    pointsAwarded?: number;
    lang?: string;
    targetPlatform?: UserPlatform;
  }): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, locale, t } = getEmailTranslations(params.lang);
    const c = t.duelCancelled;
    const targetPlatform: UserPlatform = params.targetPlatform || "web";
    const isMobile = targetPlatform === "mobile";
    const actionUrl = buildEmailActionUrl("duels", {}, targetPlatform, config.frontendUrl);
    const tz = params.timezone || "Europe/Paris";
    let slotFormatted = `${params.slotStart}`;
    try {
      slotFormatted = new Intl.DateTimeFormat(locale, {
        weekday: "long",
        day: "numeric",
        month: "long",
        hour: "2-digit",
        minute: "2-digit",
        timeZone: tz,
      }).format(new Date(params.slotStart));
    } catch {}

    const subject = params.isForfeit
      ? c.subjectForfeit(params.cancelledByName)
      : c.subjectNormal(params.cancelledByName);

    const safeRecipientName = escapeHtml(params.recipientName);
    const safeCancelledByName = escapeHtml(params.cancelledByName);
    const safeCancelledByLogin = escapeHtml(params.cancelledByLogin);
    const safeSlotFormatted = escapeHtml(slotFormatted);
    const points = params.pointsAwarded ?? 10;

    const bodyContentHtml = `
      <h2 style="color: #ffffff; font-size: 20px; margin-top: 0;">
        ${c.greeting(safeRecipientName)}
      </h2>
      <p style="color: #cbd5e1;">
        ${c.introHtml(safeCancelledByName, safeCancelledByLogin, safeSlotFormatted)}
      </p>
      ${params.isForfeit
        ? `<p style="color: #10b981;">${c.forfeitNoteHtml(points)}</p>`
        : `<p style="color: #94a3b8;">${c.normalNoteHtml}</p>`}
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: subject,
      bodyContentHtml,
      ctaText: isMobile ? c.ctaMobile : c.ctaWeb,
      ctaUrl: actionUrl,
      lang: resolvedLang,
    });

    const text = c.text({
      recipient: params.recipientName,
      by: params.cancelledByName,
      login: params.cancelledByLogin,
      slot: slotFormatted,
      isForfeit: params.isForfeit,
      points,
    });

    const res = await this.sendEmail({ to: params.to, subject, text, html });
    return res.success;
  }

  /**
   * Envoie un e-mail de rappel avant la fin du mois d'essai gratuit (code promo).
   */
  public async sendTrialReminderEmail(
    to: string,
    userName: string,
    planName: string,
    expiresAt: Date,
    lang: string = "en",
    targetPlatform: UserPlatform = "web"
  ): Promise<boolean> {
    if (!to) return false;
    const config = getEmailConfig();
    const { lang: resolvedLang, locale, t } = getEmailTranslations(lang);
    const c = t.trialReminder;
    const isMobile = targetPlatform === "mobile";
    const actionUrl = buildEmailActionUrl("subscription", {}, targetPlatform, config.frontendUrl);
    const safeName = escapeHtml(userName || getDefaultRowerLabel(resolvedLang));
    const localizedPlan = getLocalizedPlanName(planName, resolvedLang);
    const safePlan = escapeHtml(localizedPlan);
    const formattedDate = expiresAt.toLocaleDateString(locale, {
      day: "numeric",
      month: "long",
      year: "numeric",
    });

    const subject = c.subject(localizedPlan);

    const bodyContentHtml = `
      <h2 style="color: #ffffff; font-size: 20px; margin-top: 0;">
        ${c.greeting(safeName)}
      </h2>
      <p style="color: #cbd5e1;">
        ${c.introHtml(safePlan, escapeHtml(formattedDate))}
      </p>
      <p style="color: #94a3b8;">
        ${c.detailHtml}
      </p>
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: subject,
      bodyContentHtml,
      ctaText: isMobile ? c.ctaMobile : c.ctaWeb,
      ctaUrl: actionUrl,
      lang: resolvedLang,
    });

    const text = c.text(userName || getDefaultRowerLabel(resolvedLang), localizedPlan, formattedDate);
    const res = await this.sendEmail({ to, subject, text, html });
    return res.success;
  }

  /**
   * Envoie un e-mail informant que le mois d'essai gratuit est terminé et que le compte est revenu en Découverte.
   */
  public async sendTrialExpiredEmail(
    to: string,
    userName: string,
    planName: string,
    lang: string = "en",
    targetPlatform: UserPlatform = "web"
  ): Promise<boolean> {
    if (!to) return false;
    const config = getEmailConfig();
    const { lang: resolvedLang, t } = getEmailTranslations(lang);
    const c = t.trialExpired;
    const isMobile = targetPlatform === "mobile";
    const actionUrl = buildEmailActionUrl("subscription", {}, targetPlatform, config.frontendUrl);
    const safeName = escapeHtml(userName || getDefaultRowerLabel(resolvedLang));
    const localizedPlan = getLocalizedPlanName(planName, resolvedLang);
    const safePlan = escapeHtml(localizedPlan);

    const subject = c.subject(localizedPlan);

    const bodyContentHtml = `
      <h2 style="color: #ffffff; font-size: 20px; margin-top: 0;">
        ${c.greeting(safeName)}
      </h2>
      <p style="color: #cbd5e1;">
        ${c.introHtml(safePlan)}
      </p>
      <p style="color: #94a3b8;">
        ${c.detailHtml}
      </p>
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: subject,
      bodyContentHtml,
      ctaText: isMobile ? c.ctaMobile : c.ctaWeb,
      ctaUrl: actionUrl,
      lang: resolvedLang,
    });

    const text = c.text(userName || getDefaultRowerLabel(resolvedLang), localizedPlan, actionUrl);
    const res = await this.sendEmail({ to, subject, text, html });
    return res.success;
  }

  public async sendFriendRequestEmail(params: {
    to: string;
    recipientName?: string;
    requesterName: string;
    requesterLogin?: string;
    lang?: string;
    targetPlatform?: UserPlatform;
  }): Promise<boolean> {
    const config = getEmailConfig();
    const { lang: resolvedLang, t } = getEmailTranslations(params.lang);
    const c = t.friendRequest;
    const isMobile = params.targetPlatform === "mobile";
    const actionUrl = buildEmailActionUrl(
      "friends",
      { tab: "received" },
      params.targetPlatform || "web",
      config.frontendUrl
    );
    const fallbackRecipient = getDefaultRowerLabel(resolvedLang);
    const safeRecipient = escapeHtml(params.recipientName || fallbackRecipient);
    const safeRequester = escapeHtml(params.requesterName || "RowerRace");
    const safeLogin = params.requesterLogin ? ` (@${escapeHtml(params.requesterLogin)})` : "";
    const plainLogin = params.requesterLogin ? ` (@${params.requesterLogin})` : "";

    const subject = c.subject(params.requesterName);

    const bodyContentHtml = `
      <h2 style="color: #ffffff; font-size: 20px; margin-top: 0;">
        ${c.greeting(safeRecipient)}
      </h2>
      <p style="color: #cbd5e1;">
        ${c.introHtml(safeRequester, safeLogin)}
      </p>
      <p style="color: #94a3b8;">
        ${c.detailHtml}
      </p>
    `;

    const html = renderCyberEmailHtml({
      title: subject,
      preheader: subject,
      bodyContentHtml,
      ctaText: isMobile ? c.ctaMobile : c.ctaWeb,
      ctaUrl: actionUrl,
      lang: resolvedLang,
    });

    const text = c.text(
      params.recipientName || fallbackRecipient,
      params.requesterName,
      plainLogin,
      actionUrl
    );

    const res = await this.sendEmail({ to: params.to, subject, text, html });
    return res.success;
  }

  /**
   * Prépare le rendu HTML (gabarit Cyber/Sport + logo RowerRace) et texte d'un e-mail
   * envoyé directement par l'administrateur à un joueur, avec signature Emma et CCI contact@rowerrace.com.
   */
  public renderAdminDirectEmail(params: AdminDirectEmailParams): RenderedAdminDirectEmail {
    const config = getEmailConfig();
    const resolvedLang = normalizeEmailLang(params.lang);
    const sig = getAdminEmailSignatureCopy(resolvedLang);
    const includeGreeting = params.includeGreeting !== false;
    const rawRecipientName = (params.recipientName || "").trim() || getDefaultRowerLabel(resolvedLang);
    const safeRecipientName = escapeHtml(rawRecipientName);

    const cleanSubject = String(params.subject || "").trim();
    const finalSubject = params.isTest ? `[TEST] ${cleanSubject}` : cleanSubject;
    const normalizedMessage = String(params.message || "").replace(/\r\n/g, "\n").trim();

    const paragraphs = normalizedMessage
      .split(/\n{2,}/)
      .map((p) => p.trim())
      .filter((p) => p.length > 0);

    const messageHtml = paragraphs
      .map(
        (p) =>
          `<p style="margin: 0 0 16px 0; color: #e2e8f0; line-height: 1.65;">${escapeHtml(p).replace(/\n/g, "<br>")}</p>`
      )
      .join("\n");

    const greetingHtml = includeGreeting
      ? `<h2 style="color: #ffffff; font-size: 20px; margin-top: 0; margin-bottom: 18px;">${sig.greetingHtml(safeRecipientName)}</h2>`
      : "";

    const signatureHtml = `
      <div style="margin-top: 26px; padding-top: 18px; border-top: 1px solid rgba(0, 240, 255, 0.22);">
        <p style="margin: 0 0 6px 0; color: #94a3b8; font-size: 14px;">${escapeHtml(sig.closing)}</p>
        <p style="margin: 0; color: #ffffff; font-size: 16px; font-weight: 800; letter-spacing: 0.4px;">
          ${escapeHtml(sig.signerName)}
        </p>
        <p style="margin: 2px 0 0 0; color: ${BRAND_COLORS.cyan}; font-size: 13px; font-weight: 600;">
          ${escapeHtml(sig.signerRole)}
        </p>
      </div>
    `;

    const safeCtaText = String(params.ctaText || "").trim();
    const safeCtaUrl = sanitizeAdminEmailCtaUrl(params.ctaUrl, config.frontendUrl);
    const hasCta = Boolean(safeCtaText && safeCtaUrl);

    const preheaderText = normalizedMessage.replace(/\s+/g, " ").slice(0, 140) || cleanSubject;
    const html = renderCyberEmailHtml({
      title: finalSubject,
      preheader: preheaderText,
      bodyContentHtml: `${greetingHtml}${messageHtml}${signatureHtml}`,
      ctaText: hasCta ? escapeHtml(safeCtaText) : undefined,
      ctaUrl: hasCta && safeCtaUrl ? safeCtaUrl : undefined,
      securityNote: escapeHtml(sig.replyNote),
      lang: resolvedLang,
    });

    const textParts: string[] = [];
    if (includeGreeting) {
      textParts.push(sig.greeting(rawRecipientName));
    }
    textParts.push(normalizedMessage);
    if (hasCta && safeCtaUrl) {
      textParts.push(`${safeCtaText}: ${safeCtaUrl}`);
    }
    textParts.push(`${sig.closing}\n${sig.signerName}\n${sig.signerRole}`);
    const text = textParts.join("\n\n");

    const targetContact = (params.bccAddress || ADMIN_EMAIL_CONTACT_ADDRESS).trim() || ADMIN_EMAIL_CONTACT_ADDRESS;
    const effectiveTo = params.isTest ? targetContact : params.to.trim();
    const effectiveBcc =
      params.isTest || effectiveTo.toLowerCase() === targetContact.toLowerCase()
        ? undefined
        : targetContact;

    return {
      to: effectiveTo,
      bcc: effectiveBcc,
      replyTo: targetContact,
      lang: resolvedLang,
      subject: finalSubject,
      html,
      text,
      ctaText: hasCta ? safeCtaText : undefined,
      ctaUrl: hasCta && safeCtaUrl ? safeCtaUrl : undefined,
    };
  }

  /**
   * Envoie un e-mail personnalisé de l'administrateur vers un joueur (avec CCI contact@rowerrace.com).
   */
  public async sendAdminDirectEmail(
    params: AdminDirectEmailParams
  ): Promise<{ success: boolean; messageId: string; rendered: RenderedAdminDirectEmail }> {
    const rendered = this.renderAdminDirectEmail(params);
    const res = await this.sendEmail({
      to: rendered.to,
      bcc: rendered.bcc,
      replyTo: rendered.replyTo,
      subject: rendered.subject,
      text: rendered.text,
      html: rendered.html,
    });
    return {
      success: res.success,
      messageId: res.messageId,
      rendered,
    };
  }

  public getSentEmails(): EmailPayload[] {
    return [...this.sentEmailsLog];
  }

  public clearLog(): void {
    this.sentEmailsLog = [];
  }
}

export default EmailService.getInstance();
