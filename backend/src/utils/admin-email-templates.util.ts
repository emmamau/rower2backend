import { EmailLang, normalizeEmailLang, SUPPORTED_EMAIL_LANGS } from "./email-i18n.util";

export const ADMIN_EMAIL_CONTACT_ADDRESS = "contact@rowerrace.com";

export type AdminEmailTemplateKey =
  | "custom"
  | "welcome_followup"
  | "garmin_setup"
  | "subscription_info"
  | "fair_play";

export interface AdminEmailTemplateContent {
  key: AdminEmailTemplateKey;
  label: string;
  subject: string;
  message: string;
  ctaText?: string;
  ctaUrl?: string;
}

export interface AdminEmailSignatureCopy {
  greeting: (name: string) => string;
  greetingHtml: (safeName: string) => string;
  closing: string;
  signerName: string;
  signerRole: string;
  replyNote: string;
}

const SIGNATURE_COPY: Record<EmailLang, AdminEmailSignatureCopy> = {
  fr: {
    greeting: (name) => `Bonjour ${name},`,
    greetingHtml: (safeName) => `Bonjour <span style="color: #00f0ff;">${safeName}</span>,`,
    closing: "Sportivement,",
    signerName: "Emma",
    signerRole: "Webmaster de rowerrace.com",
    replyNote: "Vous pouvez répondre directement à ce message pour échanger avec l'équipe RowerRace.",
  },
  en: {
    greeting: (name) => `Hello ${name},`,
    greetingHtml: (safeName) => `Hello <span style="color: #00f0ff;">${safeName}</span>,`,
    closing: "Best regards,",
    signerName: "Emma",
    signerRole: "Webmaster of rowerrace.com",
    replyNote: "You can reply directly to this email to get in touch with the RowerRace team.",
  },
  de: {
    greeting: (name) => `Hallo ${name},`,
    greetingHtml: (safeName) => `Hallo <span style="color: #00f0ff;">${safeName}</span>,`,
    closing: "Sportliche Grüße,",
    signerName: "Emma",
    signerRole: "Webmaster von rowerrace.com",
    replyNote: "Du kannst direkt auf diese E-Mail antworten, um mit dem RowerRace-Team Kontakt aufzunehmen.",
  },
  es: {
    greeting: (name) => `Hola ${name},`,
    greetingHtml: (safeName) => `Hola <span style="color: #00f0ff;">${safeName}</span>,`,
    closing: "Un saludo deportivo,",
    signerName: "Emma",
    signerRole: "Webmaster de rowerrace.com",
    replyNote: "Puedes responder directamente a este correo para contactar con el equipo de RowerRace.",
  },
  it: {
    greeting: (name) => `Ciao ${name},`,
    greetingHtml: (safeName) => `Ciao <span style="color: #00f0ff;">${safeName}</span>,`,
    closing: "Cordiali saluti,",
    signerName: "Emma",
    signerRole: "Webmaster di rowerrace.com",
    replyNote: "Puoi rispondere direttamente a questa e-mail per contattare il team RowerRace.",
  },
  pt: {
    greeting: (name) => `Olá ${name},`,
    greetingHtml: (safeName) => `Olá <span style="color: #00f0ff;">${safeName}</span>,`,
    closing: "Saudações desportivas,",
    signerName: "Emma",
    signerRole: "Webmaster de rowerrace.com",
    replyNote: "Podes responder diretamente a este e-mail para falar com a equipa RowerRace.",
  },
  nl: {
    greeting: (name) => `Hallo ${name},`,
    greetingHtml: (safeName) => `Hallo <span style="color: #00f0ff;">${safeName}</span>,`,
    closing: "Sportieve groeten,",
    signerName: "Emma",
    signerRole: "Webmaster van rowerrace.com",
    replyNote: "Je kunt direct op deze e-mail antwoorden om contact op te nemen met het RowerRace-team.",
  },
};

const TEMPLATES_BY_LANG: Record<EmailLang, AdminEmailTemplateContent[]> = {
  fr: [
    {
      key: "custom",
      label: "Message libre",
      subject: "",
      message: "",
    },
    {
      key: "welcome_followup",
      label: "Suivi & bienvenue",
      subject: "Bienvenue sur RowerRace — Comment se passent vos premières séances ?",
      message:
        "Merci d'avoir rejoint la communauté RowerRace !\n\nJe prends quelques nouvelles pour savoir si tout fonctionne bien avec votre rameur et votre montre ou l'application mobile.\n\nSi vous avez la moindre question ou suggestion d'amélioration, n'hésitez surtout pas à me répondre directement.",
      ctaText: "Accéder à RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "garmin_setup",
      label: "Aide connexion Garmin / rameur",
      subject: "RowerRace — Besoin d'aide pour connecter votre montre ou votre rameur ?",
      message:
        "J'ai vu que vous aviez créé votre compte sur RowerRace et je voulais m'assurer que la connexion avec votre rameur Bluetooth ou votre montre Garmin fonctionne sans souci.\n\nJe peux vous guider étape par étape si vous rencontrez une difficulté lors de l'appairage ou du départ de votre première course.",
      ctaText: "Ouvrir RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "subscription_info",
      label: "Suivi abonnement / offre",
      subject: "RowerRace — Information concernant votre abonnement",
      message:
        "Je vous contacte au sujet de votre abonnement sur RowerRace.\n\nSi vous avez des questions sur les fonctionnalités incluses (salons privés, duels 1v1, vue 3D ou quotas), je reste à votre entière disposition.",
      ctaText: "Gérer mon compte",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "fair_play",
      label: "Rappel fair-play",
      subject: "RowerRace — Message important concernant vos courses",
      message:
        "Nous veillons à garantir des courses équitables et agréables pour tous les rameurs de la plateforme.\n\nJe souhaitais faire un point avec vous suite à une anomalie constatée sur votre compte ou vos dernières séances. Merci de me répondre afin que nous puissions en discuter ensemble.",
    },
  ],
  en: [
    {
      key: "custom",
      label: "Custom message",
      subject: "",
      message: "",
    },
    {
      key: "welcome_followup",
      label: "Welcome & follow-up",
      subject: "Welcome to RowerRace — How are your first sessions going?",
      message:
        "Thank you for joining the RowerRace community!\n\nI just wanted to check in and make sure everything works smoothly with your rowing machine, Garmin watch, or mobile app.\n\nFeel free to reply directly to this email if you have any questions or feedback.",
      ctaText: "Open RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "garmin_setup",
      label: "Garmin / rower setup help",
      subject: "RowerRace — Need help connecting your Garmin watch or rower?",
      message:
        "I noticed you recently joined RowerRace and wanted to make sure connecting your Bluetooth rower or Garmin watch went smoothly.\n\nIf you need step-by-step help pairing your device or starting your first race, just reply to this email and I'll gladly help.",
      ctaText: "Open RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "subscription_info",
      label: "Subscription follow-up",
      subject: "RowerRace — Update regarding your subscription",
      message:
        "I am reaching out regarding your RowerRace subscription.\n\nIf you have any questions about included features (private rooms, 1v1 duels, 3D regatta view, or quotas), please reply anytime.",
      ctaText: "Manage my account",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "fair_play",
      label: "Fair-play reminder",
      subject: "RowerRace — Important message regarding your races",
      message:
        "We work hard to keep races fair and enjoyable for every rower on the platform.\n\nI wanted to check in with you following an anomaly noticed on your account or recent sessions. Please reply to this email so we can review it together.",
    },
  ],
  de: [
    {
      key: "custom",
      label: "Freie Nachricht",
      subject: "",
      message: "",
    },
    {
      key: "welcome_followup",
      label: "Willkommen & Rückfrage",
      subject: "Willkommen bei RowerRace — Wie laufen deine ersten Einheiten?",
      message:
        "Vielen Dank, dass du Teil der RowerRace-Community bist!\n\nIch wollte kurz nachfragen, ob alles mit deinem Rudergerät, deiner Garmin-Uhr oder der App reibungslos funktioniert.\n\nAntworte mir gern direkt auf diese E-Mail, falls du Fragen oder Feedback hast.",
      ctaText: "RowerRace öffnen",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "garmin_setup",
      label: "Hilfe Garmin / Rudergerät",
      subject: "RowerRace — Brauchst du Hilfe beim Verbinden deiner Uhr oder deines Rudergeräts?",
      message:
        "Ich wollte sicherstellen, dass die Verbindung mit deinem Bluetooth-Rudergerät oder deiner Garmin-Uhr problemlos klappt.\n\nFalls du Unterstützung beim Koppeln oder beim ersten Rennen brauchst, antworte mir einfach direkt.",
      ctaText: "RowerRace öffnen",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "subscription_info",
      label: "Abo-Information",
      subject: "RowerRace — Information zu deinem Abonnement",
      message:
        "Ich melde mich bezüglich deines Abonnements auf RowerRace.\n\nBei Fragen zu den enthaltenen Funktionen (Privaträume, 1v1-Duelle, 3D-Ansicht oder Kontingente) stehe ich dir jederzeit zur Verfügung.",
      ctaText: "Mein Konto verwalten",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "fair_play",
      label: "Fair-Play-Hinweis",
      subject: "RowerRace — Wichtige Mitteilung zu deinen Rennen",
      message:
        "Wir achten darauf, faire und angenehme Rennen für alle Ruderer auf der Plattform zu gewährleisten.\n\nIch möchte mich wegen einer Auffälligkeit bei deinem Konto oder deinen letzten Einheiten mit dir abstimmen. Bitte antworte kurz auf diese Nachricht.",
    },
  ],
  es: [
    {
      key: "custom",
      label: "Mensaje libre",
      subject: "",
      message: "",
    },
    {
      key: "welcome_followup",
      label: "Bienvenida y seguimiento",
      subject: "Bienvenido a RowerRace — ¿Qué tal tus primeras sesiones?",
      message:
        "¡Gracias por unirte a la comunidad de RowerRace!\n\nQuería saber si todo funciona correctamente con tu máquina de remo, reloj Garmin o aplicación móvil.\n\nSi tienes cualquier duda o sugerencia, puedes responder directamente a este correo.",
      ctaText: "Abrir RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "garmin_setup",
      label: "Ayuda conexión Garmin / remo",
      subject: "RowerRace — ¿Necesitas ayuda para conectar tu reloj o tu remo?",
      message:
        "Quería asegurarme de que la conexión con tu remo Bluetooth o tu reloj Garmin funcione sin problemas.\n\nSi necesitas ayuda paso a paso para emparejar tu equipo o iniciar tu primera regata, respóndeme directamente.",
      ctaText: "Abrir RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "subscription_info",
      label: "Seguimiento suscripción",
      subject: "RowerRace — Información sobre tu suscripción",
      message:
        "Me pongo en contacto contigo en relación con tu suscripción en RowerRace.\n\nSi tienes preguntas sobre las funciones incluidas (salas privadas, duelos 1v1, vista 3D o cuotas), quedo a tu disposición.",
      ctaText: "Gestionar mi cuenta",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "fair_play",
      label: "Recordatorio fair-play",
      subject: "RowerRace — Mensaje importante sobre tus carreras",
      message:
        "Trabajamos para garantizar regatas justas y agradables para todos los remeros de la plataforma.\n\nQuería comentar contigo una anomalía detectada en tu cuenta o en tus últimas sesiones. Por favor, responde a este correo para revisarlo juntos.",
    },
  ],
  it: [
    {
      key: "custom",
      label: "Messaggio libero",
      subject: "",
      message: "",
    },
    {
      key: "welcome_followup",
      label: "Benvenuto e riscontro",
      subject: "Benvenuto su RowerRace — Come vanno le tue prime sessioni?",
      message:
        "Grazie per esserti unito alla community di RowerRace!\n\nVolevo sapere se tutto funziona bene con il tuo vogatore, l'orologio Garmin o l'app mobile.\n\nSe hai domande o suggerimenti, rispondi pure direttamente a questa e-mail.",
      ctaText: "Apri RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "garmin_setup",
      label: "Aiuto connessione Garmin / vogatore",
      subject: "RowerRace — Hai bisogno di aiuto per collegare orologio o vogatore?",
      message:
        "Volevo assicurarmi che il collegamento del tuo vogatore Bluetooth o del tuo orologio Garmin funzioni senza problemi.\n\nSe hai bisogno di assistenza passo dopo passo, rispondi direttamente a questo messaggio.",
      ctaText: "Apri RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "subscription_info",
      label: "Info abbonamento",
      subject: "RowerRace — Informazioni sul tuo abbonamento",
      message:
        "Ti contatto in merito al tuo abbonamento su RowerRace.\n\nPer qualsiasi domanda sulle funzionalità incluse (stanze private, duelli 1v1, vista 3D o quote), rimango a tua disposizione.",
      ctaText: "Gestisci account",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "fair_play",
      label: "Promemoria fair-play",
      subject: "RowerRace — Messaggio importante sulle tue gare",
      message:
        "Ci impegniamo a garantire gare eque e piacevoli per tutti i vogatori della piattaforma.\n\nDesideravo confrontarmi con te su un'anomalia rilevata sul tuo account o sulle ultime sessioni. Rispondi a questa e-mail per verificarla insieme.",
    },
  ],
  pt: [
    {
      key: "custom",
      label: "Mensagem livre",
      subject: "",
      message: "",
    },
    {
      key: "welcome_followup",
      label: "Boas-vindas e acompanhamento",
      subject: "Bem-vindo ao RowerRace — Como estão a correr as primeiras sessões?",
      message:
        "Obrigado por te juntares à comunidade RowerRace!\n\nQueria saber se tudo funciona bem com a tua máquina de remo, relógio Garmin ou aplicação móvel.\n\nSe tiveres alguma dúvida ou sugestão, responde diretamente a este e-mail.",
      ctaText: "Abrir RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "garmin_setup",
      label: "Ajuda ligação Garmin / remo",
      subject: "RowerRace — Precisas de ajuda para ligar o relógio ou o remo?",
      message:
        "Queria garantir que a ligação com o teu remo Bluetooth ou relógio Garmin está a funcionar sem dificuldades.\n\nSe precisares de ajuda passo a passo para o emparelhamento ou para a primeira corrida, responde-me diretamente.",
      ctaText: "Abrir RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "subscription_info",
      label: "Acompanhamento subscrição",
      subject: "RowerRace — Informação sobre a tua subscrição",
      message:
        "Contacto-te a respeito da tua subscrição no RowerRace.\n\nSe tiveres dúvidas sobre as funcionalidades incluídas (salas privadas, duelos 1v1, vista 3D ou quotas), estou à disposição.",
      ctaText: "Gerir a minha conta",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "fair_play",
      label: "Aviso de fair-play",
      subject: "RowerRace — Mensagem importante sobre as tuas corridas",
      message:
        "Trabalhamos para garantir corridas justas e agradáveis para todos os remadores da plataforma.\n\nGostaria de falar contigo acerca de uma anomalia detetada na tua conta ou nas tuas últimas sessões. Por favor responde a este e-mail para analisarmos em conjunto.",
    },
  ],
  nl: [
    {
      key: "custom",
      label: "Vrij bericht",
      subject: "",
      message: "",
    },
    {
      key: "welcome_followup",
      label: "Welkom & opvolging",
      subject: "Welkom bij RowerRace — Hoe gaan je eerste sessies?",
      message:
        "Bedankt dat je lid bent geworden van de RowerRace-community!\n\nIk wilde even vragen of alles goed werkt met je roeitrainer, Garmin-horloge of mobiele app.\n\nHeb je vragen of feedback? Antwoord gerust direct op deze e-mail.",
      ctaText: "Open RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "garmin_setup",
      label: "Hulp bij Garmin / roeitrainer",
      subject: "RowerRace — Hulp nodig bij het verbinden van je horloge of roeitrainer?",
      message:
        "Ik wilde even nagaan of het verbinden van je Bluetooth-roeitrainer of Garmin-horloge probleemloos is gelukt.\n\nAls je stap-voor-stap hulp wilt bij het koppelen of je eerste race, antwoord dan direct op deze e-mail.",
      ctaText: "Open RowerRace",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "subscription_info",
      label: "Abonnementsinformatie",
      subject: "RowerRace — Bericht over je abonnement",
      message:
        "Ik neem contact met je op over je RowerRace-abonnement.\n\nHeb je vragen over de inbegrepen functies (privékamers, 1v1-duels, 3D-weergave of quota), dan help ik je graag verder.",
      ctaText: "Mijn account beheren",
      ctaUrl: "https://rowerrace.com",
    },
    {
      key: "fair_play",
      label: "Fair-play herinnering",
      subject: "RowerRace — Belangrijk bericht over je races",
      message:
        "We zorgen graag voor eerlijke en plezierige races voor alle roeiers op het platform.\n\nIk wil graag even met je afstemmen over een afwijking die we bij je account of recente sessies hebben opgemerkt. Antwoord op deze e-mail zodat we het samen kunnen bekijken.",
    },
  ],
};

export function getAdminEmailSignatureCopy(lang?: string | null): AdminEmailSignatureCopy {
  const normalized = normalizeEmailLang(lang);
  return SIGNATURE_COPY[normalized];
}

export function getAdminEmailTemplatesForLang(lang?: string | null): AdminEmailTemplateContent[] {
  const normalized = normalizeEmailLang(lang);
  return TEMPLATES_BY_LANG[normalized];
}

export function getAllAdminEmailTemplates(): Record<EmailLang, AdminEmailTemplateContent[]> {
  const result = {} as Record<EmailLang, AdminEmailTemplateContent[]>;
  for (const lang of SUPPORTED_EMAIL_LANGS) {
    result[lang] = TEMPLATES_BY_LANG[lang];
  }
  return result;
}

/**
 * Valide et normalise une URL de bouton CTA (autorise uniquement http(s):// ou chemin relatif /...).
 * Retourne null si vide ou protocole non sûr (ex: javascript:, data:).
 */
export function sanitizeAdminEmailCtaUrl(rawUrl: string | undefined | null, frontendUrl: string): string | null {
  const trimmed = String(rawUrl || "").trim();
  if (!trimmed) return null;
  if (trimmed.startsWith("/")) {
    const base = frontendUrl.replace(/\/+$/, "");
    return `${base}${trimmed}`;
  }
  try {
    const parsed = new URL(trimmed);
    if (parsed.protocol === "https:" || parsed.protocol === "http:") {
      return parsed.toString();
    }
    return null;
  } catch {
    return null;
  }
}
