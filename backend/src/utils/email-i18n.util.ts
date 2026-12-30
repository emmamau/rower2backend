/**
 * Internationalisation centralisée des courriels sortants Rower Race.
 * Langues supportées : fr, en, de, es, it, pt, nl.
 * Repli strict par défaut : anglais ("en") lorsqu'aucune langue n'est définie ou reconnue.
 */

export type EmailLang = "fr" | "en" | "de" | "es" | "it" | "pt" | "nl";

export const SUPPORTED_EMAIL_LANGS: readonly EmailLang[] = [
  "fr",
  "en",
  "de",
  "es",
  "it",
  "pt",
  "nl",
];

export const EMAIL_LOCALE_BY_LANG: Record<EmailLang, string> = {
  fr: "fr-FR",
  en: "en-US",
  de: "de-DE",
  es: "es-ES",
  it: "it-IT",
  pt: "pt-PT",
  nl: "nl-NL",
};

const FRENCH_COUNTRY_HINTS = [
  "france",
  "belgique",
  "belgium",
  "suisse",
  "switzerland",
  "luxembourg",
  "monaco",
];

export function isFrenchCountryName(country?: string | null): boolean {
  const clean = String(country || "").toLowerCase().trim();
  if (!clean) return false;
  if (clean === "fr") return true;
  return FRENCH_COUNTRY_HINTS.some((hint) => clean.includes(hint));
}

/**
 * Normalise un code langue brut (ex. "fr-FR", "en_US", "de", "ES") vers une langue supportée.
 * Retourne "en" par défaut si absent, vide ou non supporté.
 */
export function normalizeEmailLang(raw?: string | null): EmailLang {
  if (!raw) return "en";
  const cleaned = String(raw).toLowerCase().trim();
  if (!cleaned) return "en";
  // Gère les en-têtes Accept-Language de type "de-DE,de;q=0.9,en;q=0.8"
  const primary = cleaned.split(",")[0]?.split(";")[0]?.trim() || "";
  const prefix = primary.split(/[-_]/)[0];
  if ((SUPPORTED_EMAIL_LANGS as readonly string[]).includes(prefix)) {
    return prefix as EmailLang;
  }
  return "en";
}

/**
 * Tente d'extraire une langue supportée uniquement si elle est explicitement présente.
 * Retourne null si absente ou non reconnue (permet de chaîner les fallbacks).
 */
export function parseExplicitEmailLang(raw?: string | null): EmailLang | null {
  if (!raw) return null;
  const cleaned = String(raw).toLowerCase().trim();
  if (!cleaned) return null;
  const primary = cleaned.split(",")[0]?.split(";")[0]?.trim() || "";
  const prefix = primary.split(/[-_]/)[0];
  if ((SUPPORTED_EMAIL_LANGS as readonly string[]).includes(prefix)) {
    return prefix as EmailLang;
  }
  return null;
}

/**
 * Résout la langue d'envoi d'un courriel destiné à un joueur/abonné.
 * Priorité :
 * 1. Langue explicitement choisie par le joueur (`user.language` ou `preferredLanguage`)
 * 2. Langue de repli explicite (ex. locale Stripe ou langue de l'organisateur pour un invité externe)
 * 3. Anglais ("en") par défaut absolu.
 */
export function resolveRecipientEmailLang(
  user?: { language?: string | null; preferredLanguage?: string | null } | null,
  fallbackLang?: string | null
): EmailLang {
  const fromUser = parseExplicitEmailLang(user?.language || user?.preferredLanguage);
  if (fromUser) return fromUser;
  const fromFallback = parseExplicitEmailLang(fallbackLang);
  if (fromFallback) return fromFallback;
  return "en";
}

/**
 * Retourne le nom d'affichage localisé d'un niveau d'abonnement.
 */
export function getLocalizedPlanName(tierOrName: string, lang: EmailLang): string {
  const raw = String(tierOrName || "").trim();
  const key = raw.toLowerCase();

  if (
    key === "club_elite" ||
    key === "premium" ||
    key === "pro" ||
    key === "elite_pro" ||
    key.includes("élite") ||
    key.includes("elite")
  ) {
    const map: Record<EmailLang, string> = {
      fr: "Club / Élite",
      en: "Club / Elite",
      de: "Club / Elite",
      es: "Club / Élite",
      it: "Club / Élite",
      pt: "Club / Elite",
      nl: "Club / Elite",
    };
    return map[lang];
  }

  if (
    key === "competitor" ||
    key === "intermediate" ||
    key === "standard" ||
    key === "club" ||
    key.includes("compétiteur") ||
    key.includes("competitor") ||
    key === "offre club"
  ) {
    const map: Record<EmailLang, string> = {
      fr: "Compétiteur",
      en: "Competitor",
      de: "Wettkämpfer",
      es: "Competidor",
      it: "Competitore",
      pt: "Competidor",
      nl: "Competitor",
    };
    return map[lang];
  }

  if (key === "free" || key === "decouverte" || key.includes("découverte") || key.includes("discovery")) {
    const map: Record<EmailLang, string> = {
      fr: "Découverte",
      en: "Discovery",
      de: "Entdeckung",
      es: "Descubrimiento",
      it: "Scoperta",
      pt: "Descoberta",
      nl: "Ontdekking",
    };
    return map[lang];
  }

  return raw || (lang === "fr" ? "Compétiteur" : "Competitor");
}

/**
 * Localise le libellé de tarif mensuel d'un abonnement (ex. "5,99 € / mois" -> "5.99 € / month").
 */
export function getLocalizedPlanPrice(priceEurOrFormatted: number | string, lang: EmailLang): string {
  const unitByLang: Record<EmailLang, string> = {
    fr: "€ / mois",
    en: "€ / month",
    de: "€ / Monat",
    es: "€ / mes",
    it: "€ / mese",
    pt: "€ / mês",
    nl: "€ / maand",
  };

  if (typeof priceEurOrFormatted === "number" && Number.isFinite(priceEurOrFormatted)) {
    const formattedNum =
      lang === "en"
        ? priceEurOrFormatted.toFixed(2)
        : priceEurOrFormatted.toFixed(2).replace(".", ",");
    return `${formattedNum} ${unitByLang[lang]}`;
  }

  const raw = String(priceEurOrFormatted || "").trim();
  if (!raw) return "";
  if (lang === "fr") return raw;
  return raw
    .replace(/€\s*\/\s*mois/i, unitByLang[lang])
    .replace(/(\d),(\d{2})/, lang === "en" ? "$1.$2" : "$1,$2");
}

export function getDefaultRowerLabel(lang: EmailLang): string {
  const map: Record<EmailLang, string> = {
    fr: "Rameur",
    en: "Rower",
    de: "Ruderer",
    es: "Remero",
    it: "Canottiere",
    pt: "Remador",
    nl: "Roeier",
  };
  return map[lang];
}

export function getDefaultAnonymousRowerLabel(lang: EmailLang): string {
  const map: Record<EmailLang, string> = {
    fr: "Un rameur",
    en: "A rower",
    de: "Ein Ruderer",
    es: "Un remero",
    it: "Un canottiere",
    pt: "Um remador",
    nl: "Een roeier",
  };
  return map[lang];
}

export function getDefaultOrganizerLabel(lang: EmailLang): string {
  const map: Record<EmailLang, string> = {
    fr: "L'organisateur",
    en: "The Organizer",
    de: "Der Organisator",
    es: "El organizador",
    it: "L'organizzatore",
    pt: "O organizador",
    nl: "De organisator",
  };
  return map[lang];
}

export function getEmailChromeCopy(lang: EmailLang): {
  subtitle: string;
  footer: string;
} {
  const year = new Date().getFullYear();
  switch (lang) {
    case "fr":
      return {
        subtitle: "Plateforme de Régates &amp; Entraînement Connecté",
        footer: `&copy; ${year} Rower Race &bull; Tous droits réservés.<br>Ce courriel vous a été envoyé automatiquement, merci de ne pas y répondre directement.`,
      };
    case "de":
      return {
        subtitle: "Plattform für vernetztes Indoor-Rudern &amp; Live-Regatten",
        footer: `&copy; ${year} Rower Race &bull; Alle Rechte vorbehalten.<br>Diese E-Mail wurde automatisch versendet, bitte antworte nicht direkt darauf.`,
      };
    case "es":
      return {
        subtitle: "Plataforma de Remo Indoor Conectado &amp; Regatas en Directo",
        footer: `&copy; ${year} Rower Race &bull; Todos los derechos reservados.<br>Este correo se envió automáticamente, por favor no respondas directamente.`,
      };
    case "it":
      return {
        subtitle: "Piattaforma di Canottaggio Indoor Connesso &amp; Regate Live",
        footer: `&copy; ${year} Rower Race &bull; Tutti i diritti riservati.<br>Questa email è stata inviata automaticamente, ti preghiamo di non rispondere direttamente.`,
      };
    case "pt":
      return {
        subtitle: "Plataforma de Remo Indoor Conectado &amp; Regatas ao Vivo",
        footer: `&copy; ${year} Rower Race &bull; Todos os direitos reservados.<br>Este e-mail foi enviado automaticamente, por favor não responda diretamente.`,
      };
    case "nl":
      return {
        subtitle: "Platform voor Verbonden Indoorroeien &amp; Live Regatta's",
        footer: `&copy; ${year} Rower Race &bull; Alle rechten voorbehouden.<br>Deze e-mail is automatisch verzonden, beantwoord deze niet rechtstreeks.`,
      };
    case "en":
    default:
      return {
        subtitle: "Connected Indoor Rowing &amp; Live Regatta Platform",
        footer: `&copy; ${year} Rower Race &bull; All rights reserved.<br>This email was sent automatically, please do not reply directly.`,
      };
  }
}

export function getGarminGuideCopy(lang: EmailLang): {
  title: string;
  step1Html: (appUrl: string) => string;
  step2Html: string;
  step3Html: (pinHtml: string) => string;
  step4Html: string;
  pinWithCodeHtml: (safePin: string) => string;
  pinNoCodeHtml: string;
  textHeader: string;
  textStep1: (appUrl: string) => string;
  textStep2: string;
  textStep3: (pinText: string) => string;
  textStep4: string;
  pinWithCodeText: (pin: string) => string;
  pinNoCodeText: string;
} {
  switch (lang) {
    case "fr":
      return {
        title: "Comment participer avec votre montre Garmin ?",
        step1Html: (appUrl) =>
          `<strong>Installez l'application Rower Race</strong> : Téléchargez et installez l'application <strong>« Rower Race »</strong> sur votre montre connectée Garmin depuis Garmin Connect IQ : <a href="${appUrl}" style="color: #00f0ff; text-decoration: underline;">${appUrl}</a>.`,
        step2Html:
          "<strong>Ouvrez l'application</strong> sur votre montre Garmin à proximité de votre rameur (Concept2 PM5, WaterRower, SmartRow ou ergomètre FTMS).",
        step3Html: (pinHtml) =>
          `<strong>Rejoignez la course avec le code PIN</strong> : Dans le menu principal de la montre, sélectionnez <strong>« Rejoindre un salon »</strong> (ou « Code Salon ») ${pinHtml}`,
        step4Html:
          "<strong>Prenez le départ !</strong> Vos capteurs (cadence, puissance en Watts, allure au 500m et fréquence cardiaque) se synchronisent automatiquement en direct sur le plan d'eau virtuel.",
        pinWithCodeHtml: (safePin) =>
          `et saisissez le code PIN : <span style="background-color: #131c31; border: 1px solid #ffe600; color: #ffe600; font-family: monospace; font-weight: bold; padding: 2px 8px; border-radius: 4px; font-size: 15px; letter-spacing: 1px;">${safePin}</span>.`,
        pinNoCodeHtml:
          "et saisissez le <strong>code PIN</strong> du salon affiché sur la plateforme.",
        textHeader: "COMMENT PARTICIPER AVEC VOTRE MONTRE GARMIN :",
        textStep1: (appUrl) => `1. Installez l'application 'Rower Race' sur votre montre Garmin : ${appUrl}`,
        textStep2:
          "2. Ouvrez l'application sur votre montre Garmin à proximité de votre rameur (Concept2 PM5, WaterRower, SmartRow ou ergomètre FTMS).",
        textStep3: (pinText) =>
          `3. Dans le menu principal de la montre, sélectionnez 'Rejoindre un salon' (ou 'Code Salon') ${pinText}.`,
        textStep4:
          "4. Vos métriques (Watts, cadence, allure /500m, FC) seront transmises en direct.",
        pinWithCodeText: (pin) => `et saisissez le code PIN : ${pin}`,
        pinNoCodeText: "et saisissez le code PIN du salon affiché sur la plateforme",
      };
    case "de":
      return {
        title: "Wie nehme ich mit meiner Garmin-Uhr teil?",
        step1Html: (appUrl) =>
          `<strong>Installiere die Rower Race App</strong>: Lade <strong>„Rower Race“</strong> aus dem Garmin Connect IQ Store auf deine Garmin-Uhr herunter: <a href="${appUrl}" style="color: #00f0ff; text-decoration: underline;">${appUrl}</a>.`,
        step2Html:
          "<strong>Öffne die App</strong> auf deiner Garmin-Uhr in der Nähe deines Rudergeräts (Concept2 PM5, WaterRower, SmartRow oder FTMS-Ergometer).",
        step3Html: (pinHtml) =>
          `<strong>Tritt dem Rennen mit dem PIN-Code bei</strong>: Wähle im Hauptmenü der Uhr <strong>„Raum beitreten“</strong> (oder „Room Code“) ${pinHtml}`,
        step4Html:
          "<strong>Bereit zum Start!</strong> Deine Sensoren (Schlagzahl, Leistung in Watt, 500m-Pace und Herzfrequenz) werden live auf die virtuelle Regattastrecke übertragen.",
        pinWithCodeHtml: (safePin) =>
          `und gib den PIN-Code ein: <span style="background-color: #131c31; border: 1px solid #ffe600; color: #ffe600; font-family: monospace; font-weight: bold; padding: 2px 8px; border-radius: 4px; font-size: 15px; letter-spacing: 1px;">${safePin}</span>.`,
        pinNoCodeHtml:
          "und gib den auf der Plattform angezeigten <strong>PIN-Code</strong> des Raums ein.",
        textHeader: "TEILNAHME MIT DEINER GARMIN-UHR:",
        textStep1: (appUrl) => `1. Installiere die 'Rower Race'-App auf deiner Garmin-Uhr: ${appUrl}`,
        textStep2:
          "2. Öffne die App auf deiner Garmin-Uhr in der Nähe deines Rudergeräts (Concept2 PM5, WaterRower, SmartRow oder FTMS).",
        textStep3: (pinText) =>
          `3. Wähle im Uhrenmenü 'Join Room' (oder 'Room Code') ${pinText}.`,
        textStep4:
          "4. Deine Werte (Watt, Schlagzahl, 500m-Pace, HF) werden live ins Rennen übertragen.",
        pinWithCodeText: (pin) => `und gib den PIN-Code ein: ${pin}`,
        pinNoCodeText: "und gib den PIN-Code des Raums auf der Plattform ein",
      };
    case "es":
      return {
        title: "¿Cómo participar con tu reloj Garmin?",
        step1Html: (appUrl) =>
          `<strong>Instala la app Rower Race</strong>: Descarga e instala <strong>«Rower Race»</strong> en tu reloj Garmin desde Garmin Connect IQ: <a href="${appUrl}" style="color: #00f0ff; text-decoration: underline;">${appUrl}</a>.`,
        step2Html:
          "<strong>Abre la aplicación</strong> en tu reloj Garmin cerca de tu máquina de remo (Concept2 PM5, WaterRower, SmartRow o ergómetro FTMS).",
        step3Html: (pinHtml) =>
          `<strong>Únete a la carrera con el código PIN</strong>: En el menú del reloj, selecciona <strong>«Unirse a sala»</strong> (o «Room Code») ${pinHtml}`,
        step4Html:
          "<strong>¡Listo para remar!</strong> Tus sensores (cadencia, potencia en vatios, ritmo /500m y frecuencia cardíaca) se sincronizarán en directo en la pista virtual.",
        pinWithCodeHtml: (safePin) =>
          `e introduce el código PIN: <span style="background-color: #131c31; border: 1px solid #ffe600; color: #ffe600; font-family: monospace; font-weight: bold; padding: 2px 8px; border-radius: 4px; font-size: 15px; letter-spacing: 1px;">${safePin}</span>.`,
        pinNoCodeHtml:
          "e introduce el <strong>código PIN</strong> de la sala mostrado en la plataforma.",
        textHeader: "CÓMO PARTICIPAR CON TU RELOJ GARMIN:",
        textStep1: (appUrl) => `1. Instala la app 'Rower Race' en tu reloj Garmin: ${appUrl}`,
        textStep2:
          "2. Abre la app en tu reloj Garmin cerca de tu máquina de remo (Concept2 PM5, WaterRower, SmartRow o ergómetro FTMS).",
        textStep3: (pinText) =>
          `3. En el menú del reloj, selecciona 'Join Room' (o 'Room Code') ${pinText}.`,
        textStep4:
          "4. Tus métricas (vatios, cadencia, ritmo /500m, FC) se transmitirán en directo.",
        pinWithCodeText: (pin) => `e introduce el código PIN: ${pin}`,
        pinNoCodeText: "e introduce el código PIN de la sala mostrado en la plataforma",
      };
    case "it":
      return {
        title: "Come partecipare con il tuo orologio Garmin?",
        step1Html: (appUrl) =>
          `<strong>Installa l'app Rower Race</strong>: Scarica e installa <strong>«Rower Race»</strong> sul tuo orologio Garmin da Garmin Connect IQ: <a href="${appUrl}" style="color: #00f0ff; text-decoration: underline;">${appUrl}</a>.`,
        step2Html:
          "<strong>Apri l'app</strong> sul tuo orologio Garmin vicino al tuo vogatore (Concept2 PM5, WaterRower, SmartRow o ergometro FTMS).",
        step3Html: (pinHtml) =>
          `<strong>Unisciti alla gara con il codice PIN</strong>: Nel menu dell'orologio, seleziona <strong>«Unisciti a una sala»</strong> (o «Room Code») ${pinHtml}`,
        step4Html:
          "<strong>Pronto a remare!</strong> I tuoi sensori (colpi al minuto, potenza in Watt, passo /500m e frequenza cardiaca) verranno trasmessi in diretta sul campo gara virtuale.",
        pinWithCodeHtml: (safePin) =>
          `e inserisci il codice PIN: <span style="background-color: #131c31; border: 1px solid #ffe600; color: #ffe600; font-family: monospace; font-weight: bold; padding: 2px 8px; border-radius: 4px; font-size: 15px; letter-spacing: 1px;">${safePin}</span>.`,
        pinNoCodeHtml:
          "e inserisci il <strong>codice PIN</strong> della sala mostrato sulla piattaforma.",
        textHeader: "COME PARTECIPARE CON IL TUO OROLOGIO GARMIN:",
        textStep1: (appUrl) => `1. Installa l'app 'Rower Race' sul tuo orologio Garmin: ${appUrl}`,
        textStep2:
          "2. Apri l'app sul tuo orologio Garmin vicino al tuo vogatore (Concept2 PM5, WaterRower, SmartRow o FTMS).",
        textStep3: (pinText) =>
          `3. Nel menu dell'orologio, seleziona 'Join Room' (o 'Room Code') ${pinText}.`,
        textStep4:
          "4. Le tue metriche (Watt, cadenza, passo /500m, FC) saranno trasmesse in diretta.",
        pinWithCodeText: (pin) => `e inserisci il codice PIN: ${pin}`,
        pinNoCodeText: "e inserisci il codice PIN della sala mostrato sulla piattaforma",
      };
    case "pt":
      return {
        title: "Como participar com o seu relógio Garmin?",
        step1Html: (appUrl) =>
          `<strong>Instale a app Rower Race</strong>: Transfira e instale a app <strong>«Rower Race»</strong> no seu relógio Garmin através da Garmin Connect IQ: <a href="${appUrl}" style="color: #00f0ff; text-decoration: underline;">${appUrl}</a>.`,
        step2Html:
          "<strong>Abra a aplicação</strong> no seu relógio Garmin perto do seu ergómetro de remo (Concept2 PM5, WaterRower, SmartRow ou ergómetro FTMS).",
        step3Html: (pinHtml) =>
          `<strong>Entre na corrida com o código PIN</strong>: No menu do relógio, selecione <strong>«Entrar na sala»</strong> (ou «Room Code») ${pinHtml}`,
        step4Html:
          "<strong>Pronto para remar!</strong> Os seus sensores (cadência, potência em Watts, ritmo /500m e frequência cardíaca) serão transmitidos em tempo real para a regata virtual.",
        pinWithCodeHtml: (safePin) =>
          `e introduza o código PIN: <span style="background-color: #131c31; border: 1px solid #ffe600; color: #ffe600; font-family: monospace; font-weight: bold; padding: 2px 8px; border-radius: 4px; font-size: 15px; letter-spacing: 1px;">${safePin}</span>.`,
        pinNoCodeHtml:
          "e introduza o <strong>código PIN</strong> da sala apresentado na plataforma.",
        textHeader: "COMO PARTICIPAR COM O SEU RELÓGIO GARMIN:",
        textStep1: (appUrl) => `1. Instale a app 'Rower Race' no seu relógio Garmin: ${appUrl}`,
        textStep2:
          "2. Abra a app no seu relógio Garmin perto do seu ergómetro (Concept2 PM5, WaterRower, SmartRow ou FTMS).",
        textStep3: (pinText) =>
          `3. No menu do relógio, selecione 'Join Room' (ou 'Room Code') ${pinText}.`,
        textStep4:
          "4. As suas métricas (Watts, cadência, ritmo /500m, FC) serão transmitidas em direto.",
        pinWithCodeText: (pin) => `e introduza o código PIN: ${pin}`,
        pinNoCodeText: "e introduza o código PIN da sala apresentado na plataforma",
      };
    case "nl":
      return {
        title: "Hoe neem je deel met je Garmin-horloge?",
        step1Html: (appUrl) =>
          `<strong>Installeer de Rower Race-app</strong>: Download en installeer <strong>«Rower Race»</strong> op je Garmin-horloge via Garmin Connect IQ: <a href="${appUrl}" style="color: #00f0ff; text-decoration: underline;">${appUrl}</a>.`,
        step2Html:
          "<strong>Open de app</strong> op je Garmin-horloge in de buurt van je roeitrainer (Concept2 PM5, WaterRower, SmartRow of FTMS-ergometer).",
        step3Html: (pinHtml) =>
          `<strong>Doe mee aan de race met de pincode</strong>: Selecteer in het hoofdmenu van je horloge <strong>«Kamer betreden»</strong> (of «Room Code») ${pinHtml}`,
        step4Html:
          "<strong>Klaar voor de start!</strong> Je sensoren (slagtempo, vermogen in watt, 500m-tempo en hartslag) worden live gesynchroniseerd op de virtuele regattabaan.",
        pinWithCodeHtml: (safePin) =>
          `en voer de pincode in: <span style="background-color: #131c31; border: 1px solid #ffe600; color: #ffe600; font-family: monospace; font-weight: bold; padding: 2px 8px; border-radius: 4px; font-size: 15px; letter-spacing: 1px;">${safePin}</span>.`,
        pinNoCodeHtml:
          "en voer de <strong>pincode</strong> van de kamer in zoals weergegeven op het platform.",
        textHeader: "HOE NEEM JE DEEL MET JE GARMIN-HORLOGE:",
        textStep1: (appUrl) => `1. Installeer de 'Rower Race'-app op je Garmin-horloge: ${appUrl}`,
        textStep2:
          "2. Open de app op je Garmin-horloge in de buurt van je roeitrainer (Concept2 PM5, WaterRower, SmartRow of FTMS-ergometer).",
        textStep3: (pinText) =>
          `3. Selecteer in het menu van je horloge 'Join Room' (of 'Room Code') ${pinText}.`,
        textStep4:
          "4. Je gegevens (watt, slagtempo, 500m-tempo, hartslag) worden live uitgezonden tijdens de race.",
        pinWithCodeText: (pin) => `en voer de pincode in: ${pin}`,
        pinNoCodeText: "en voer de pincode van de kamer in zoals weergegeven op het platform",
      };
    case "en":
    default:
      return {
        title: "How to join with your Garmin watch?",
        step1Html: (appUrl) =>
          `<strong>Install the Rower Race app</strong>: Download and install <strong>"Rower Race"</strong> on your Garmin watch from Garmin Connect IQ: <a href="${appUrl}" style="color: #00f0ff; text-decoration: underline;">${appUrl}</a>.`,
        step2Html:
          "<strong>Open the app</strong> on your Garmin watch near your rowing machine (Concept2 PM5, WaterRower, SmartRow, or FTMS ergometer).",
        step3Html: (pinHtml) =>
          `<strong>Join the race with the PIN code</strong>: In the watch menu, select <strong>"Join Room"</strong> (or "Room Code") ${pinHtml}`,
        step4Html:
          "<strong>Ready to row!</strong> Your sensors (stroke rate, power in Watts, 500m split pace, and heart rate) will broadcast in real-time to the live regatta track.",
        pinWithCodeHtml: (safePin) =>
          `and enter your watch PIN code: <span style="background-color: #131c31; border: 1px solid #ffe600; color: #ffe600; font-family: monospace; font-weight: bold; padding: 2px 8px; border-radius: 4px; font-size: 15px; letter-spacing: 1px;">${safePin}</span>.`,
        pinNoCodeHtml:
          "and enter the room <strong>PIN code</strong> shown on the platform.",
        textHeader: "HOW TO JOIN WITH YOUR GARMIN WATCH:",
        textStep1: (appUrl) => `1. Install the 'Rower Race' app on your Garmin watch: ${appUrl}`,
        textStep2:
          "2. Open the app on your Garmin watch near your rowing machine (Concept2 PM5, WaterRower, SmartRow, or FTMS ergometer).",
        textStep3: (pinText) =>
          `3. In the watch menu, select 'Join Room' (or 'Room Code') ${pinText}.`,
        textStep4:
          "4. Your metrics (Watts, stroke rate, 500m pace, HR) will stream live to the race.",
        pinWithCodeText: (pin) => `and enter your watch PIN code: ${pin}`,
        pinNoCodeText: "and enter the room PIN code shown on the platform",
      };
  }
}

export interface EmailTranslations {
  welcome: {
    subject: string;
    greeting: (name: string) => string;
    introHtml: string;
    loginLabel: string;
    garminTitle: string;
    garminInstallHtml: string;
    garminPinHtml: (login: string) => string;
    perksIntro: string;
    perk1Html: string;
    perk2Html: string;
    perk3Html: string;
    preheader: (login: string) => string;
    ctaWeb: string;
    ctaMobile: string;
    securityNote: string;
    text: (name: string, login: string, url: string) => string;
  };
  registrationConfirm: {
    subject: string;
    heading: (login: string) => string;
    p1: string;
    p2: string;
    preheader: (login: string) => string;
    ctaWeb: string;
    ctaMobile: string;
    text: (login: string, url: string) => string;
  };
  passwordReset: {
    subject: string;
    heading: string;
    p1Html: (login: string) => string;
    p2Html: string;
    preheader: (login: string) => string;
    ctaWeb: string;
    ctaMobile: string;
    securityNote: string;
    text: (login: string, url: string) => string;
  };
  roomInvite: {
    duelBadge: string;
    multiBadge: string;
    duelSubject: (org: string) => string;
    multiSubject: (title: string, org: string) => string;
    duelPreheader: (org: string, title: string, dist: number) => string;
    multiPreheader: (org: string, title: string, dist: number) => string;
    ctaWebDuel: string;
    ctaWebMulti: string;
    ctaMobileDuel: string;
    ctaMobileMulti: string;
    securityNote: (url: string) => string;
    greetingHtml: (org: string) => string;
    duelIntroHtml: string;
    multiIntroHtml: string;
    raceNameLabel: string;
    distanceLabel: string;
    metersUnit: string;
    webCodeLabel: string;
    garminCodeLabel: string;
    schedHeader: string;
    calGoogleLabel: string;
    calOutlookLabel: string;
    icsNoteHtml: string;
    schedTextLine: (date: string) => string;
    mobileOptionHtml: (isDuel: boolean, url: string) => string;
    text: (p: {
      org: string;
      title: string;
      dist: number;
      schedText: string;
      url: string;
      code: string;
      pin: string;
      guideText: string;
    }) => string;
  };
  subConfirm: {
    subject: (plan: string) => string;
    badge: string;
    heading: (name: string) => string;
    introHtml: (plan: string, price: string) => string;
    perksTitle: string;
    perksProHtml: string;
    perksStdHtml: string;
    billingNextHtml: (date: string) => string;
    billingRecurringHtml: string;
    manageHtml: string;
    preheader: (plan: string) => string;
    ctaWeb: string;
    ctaMobile: string;
    securityNote: string;
    text: (name: string, plan: string, price: string, url: string) => string;
  };
  subCancel: {
    subject: string;
    badge: string;
    greeting: (name: string) => string;
    introHtml: (plan: string) => string;
    dateEffectiveHtml: (date: string) => string;
    dateImmediateHtml: string;
    changesTitle: string;
    change1Html: string;
    change2Html: string;
    change3Html: string;
    preheader: (plan: string) => string;
    ctaWeb: string;
    ctaMobile: string;
    securityNote: string;
    text: (name: string, plan: string, url: string) => string;
  };
  accountClosure: {
    subject: string;
    badge: string;
    greeting: (name: string) => string;
    introHtml: string;
    bullet1Html: string;
    bullet2Html: string;
    farewellHtml: string;
    preheader: string;
    securityNote: string;
    text: (name: string) => string;
  };
  duelChallenge: {
    subject: (challenger: string) => string;
    badge: string;
    greeting: (name: string) => string;
    introHtml: (challenger: string, login: string) => string;
    slotLabel: string;
    distanceLabel: string;
    roomLabel: string;
    pinLabel: string;
    deadlineHtml: string;
    ctaLeadHtml: string;
    ctaWeb: string;
    ctaMobile: string;
    text: (p: {
      challengedName: string;
      challengerName: string;
      challengerLogin: string;
      slot: string;
      dist: number;
      code?: string;
      pin?: string;
      url: string;
      guideText: string;
    }) => string;
  };
  duelInviteNewUser: {
    subject: (challenger: string) => string;
    preheader: (challenger: string, dist: number) => string;
    calTitle: (challenger: string, dist: number) => string;
    calDescription: (p: {
      challenger: string;
      login: string;
      dist: number;
      code?: string;
      pin?: string;
      url: string;
    }) => string;
    calHeader: string;
    calGoogleLabel: string;
    icsNoteHtml: string;
    badge: string;
    headingHtml: (challenger: string) => string;
    introHtml: (challenger: string, login: string) => string;
    detailsTitle: string;
    distanceLabel: string;
    slotLabel: string;
    tzLabel: string;
    roomLabel: string;
    pinLabel: string;
    signupNoteHtml: string;
    ctaText: string;
    securityNote: (to: string, url: string) => string;
    text: (p: {
      challenger: string;
      login: string;
      dist: number;
      dateStr: string;
      slotTimeStr: string;
      tz: string;
      code?: string;
      pin?: string;
      url: string;
      gCal?: string;
      oCal?: string;
      guideText: string;
    }) => string;
  };
  duelResponse: {
    subjectAccepted: (challenged: string) => string;
    subjectDeclined: (challenged: string) => string;
    greeting: (challenger: string) => string;
    introHtml: (challenged: string, login: string, accepted: boolean, slot: string, dist: number) => string;
    acceptedNoteHtml: (pin?: string) => string;
    declinedNoteHtml: string;
    ctaWeb: string;
    ctaMobile: string;
    text: (p: {
      challenger: string;
      challenged: string;
      login: string;
      accepted: boolean;
      slot: string;
      dist: number;
    }) => string;
  };
  duelCancelled: {
    subjectForfeit: (by: string) => string;
    subjectNormal: (by: string) => string;
    greeting: (recipient: string) => string;
    introHtml: (by: string, login: string, slot: string) => string;
    forfeitNoteHtml: (points: number) => string;
    normalNoteHtml: string;
    ctaWeb: string;
    ctaMobile: string;
    text: (p: {
      recipient: string;
      by: string;
      login: string;
      slot: string;
      isForfeit: boolean;
      points: number;
    }) => string;
  };
  trialReminder: {
    subject: (plan: string) => string;
    greeting: (name: string) => string;
    introHtml: (plan: string, date: string) => string;
    detailHtml: string;
    ctaWeb: string;
    ctaMobile: string;
    text: (name: string, plan: string, date: string) => string;
  };
  trialExpired: {
    subject: (plan: string) => string;
    greeting: (name: string) => string;
    introHtml: (plan: string) => string;
    detailHtml: string;
    ctaWeb: string;
    ctaMobile: string;
    text: (name: string, plan: string, url: string) => string;
  };
  friendRequest: {
    subject: (requester: string) => string;
    greeting: (recipient: string) => string;
    introHtml: (requester: string, loginSuffix: string) => string;
    detailHtml: string;
    ctaWeb: string;
    ctaMobile: string;
    text: (recipient: string, requester: string, loginSuffix: string, url: string) => string;
  };
}

const FR_COPY: EmailTranslations = {
  welcome: {
    subject: "Bienvenue sur Rower Race - Votre compte abonné est créé",
    greeting: (name) => `Bonjour <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: `Merci d'avoir rejoint <strong>Rower Race</strong> ! Votre compte abonné a été créé et activé avec succès.`,
    loginLabel: "Votre identifiant de connexion unique :",
    garminTitle: "⌚ Appairage Montre Garmin Connect IQ",
    garminInstallHtml: `Installez l'application <strong>Rower Race</strong> sur votre montre Garmin depuis l'application Garmin (Garmin Connect IQ) ou sur <a href="https://apps.garmin.com" style="color: #00f0ff; text-decoration: underline;">apps.garmin.com</a>.`,
    garminPinHtml: (login) =>
      `Saisissez votre identifiant unique <strong>${login}</strong> ou utilisez la liaison par code PIN pour synchroniser votre télémétrie en temps réel (Watts, cadence, allure /500m, FC).`,
    perksIntro: "En tant qu'abonné, vous profitez dès aujourd'hui de tous vos avantages exclusifs :",
    perk1Html: `<strong>Salons privés illimités :</strong> organisez des régates en direct avec vos amis ou votre club.`,
    perk2Html: `<strong>Appairage montre Garmin :</strong> synchronisation instantanée de votre télémétrie rameur.`,
    perk3Html: `<strong>Ligues et classements :</strong> mesurez-vous à la communauté mondiale dans les divisions hebdomadaires.`,
    preheader: (login) => `Bienvenue sur Rower Race ! Votre login unique est : ${login}`,
    ctaWeb: "Accéder à Rower Race",
    ctaMobile: "Ouvrir dans l'application",
    securityNote:
      "Conservez précieusement votre login, il vous sera demandé lors de l'appairage avec votre application montre Garmin Connect IQ.",
    text: (name, login, url) =>
      `Bonjour ${name},\n\nMerci pour votre inscription ! Votre compte abonné Rower Race est prêt.\nVotre login unique : ${login}\n\nAppairage montre Garmin : Installez l'application Rower Race sur votre montre Garmin depuis l'application Garmin (Garmin Connect IQ ou apps.garmin.com) et saisissez votre identifiant pour synchroniser vos métriques.\n\nAccédez à la plateforme : ${url}\n\nSportivement,\nL'équipe Rower Race`,
  },
  registrationConfirm: {
    subject: "Rower Race - Inscription confirmée par votre montre Garmin",
    heading: (login) => `Félicitations <span style="color: #00f0ff;">${login}</span> !`,
    p1: "Votre inscription et l'appairage de votre montre Garmin Connect IQ ont bien été validés.",
    p2: "Vos capteurs sont désormais directement reliés au tableau de bord en direct de vos courses. Vous pouvez organiser vos régates privées dès maintenant.",
    preheader: (login) => `Votre montre Garmin est appairée avec le compte ${login}`,
    ctaWeb: "Lancer une régate",
    ctaMobile: "Ouvrir dans l'application",
    text: (login, url) =>
      `Félicitations !\n\nVotre inscription avec le login ${login} a bien été validée depuis votre montre Garmin Connect IQ.\nVous pouvez dès maintenant organiser vos régates privées sur : ${url}\n\nL'équipe Rower Race`,
  },
  passwordReset: {
    subject: "Rower Race - Réinitialisation de votre mot de passe",
    heading: "Réinitialisation de mot de passe",
    p1Html: (login) =>
      `Une demande de réinitialisation de mot de passe a été formulée pour le compte <strong style="color: #00f0ff;">${login}</strong>.`,
    p2Html: `Pour choisir un nouveau mot de passe sécurisé, cliquez sur le bouton ci-dessous. Ce lien à usage unique est valable pendant <strong>1 heure</strong>.`,
    preheader: (login) => `Réinitialisation de votre mot de passe pour le compte ${login}`,
    ctaWeb: "Réinitialiser mon mot de passe",
    ctaMobile: "Réinitialiser dans l'application",
    securityNote:
      "Si vous n'êtes pas à l'origine de cette demande, vous pouvez ignorer cet e-mail en toute sécurité. Votre mot de passe actuel reste inchangé.",
    text: (login, url) =>
      `Bonjour,\n\nUne demande de réinitialisation de mot de passe a été formulée pour le compte ${login}.\nPour définir un nouveau mot de passe, veuillez utiliser le lien sécurisé suivant (valable 1 heure) :\n${url}\n\nSi vous n'êtes pas à l'origine de cette demande, vous pouvez ignorer cet e-mail en toute sécurité.\n\nSportivement,\nL'équipe Rower Race`,
  },
  roomInvite: {
    duelBadge: "⚔️ Duel 1 vs 1",
    multiBadge: "🚣 Régate Multijoueurs",
    duelSubject: (org) => `⚔️ Rower Race - Invitation au Duel 1v1 de ${org}`,
    multiSubject: (title, org) => `🚣 Rower Race - Invitation au salon privé "${title}" par ${org}`,
    duelPreheader: (org, _title, dist) => `${org} vous défie en duel 1v1 (${dist}m)`,
    multiPreheader: (org, title, dist) => `${org} vous invite au salon privé ${title} (${dist}m)`,
    ctaWebDuel: "Confirmer le duel",
    ctaWebMulti: "Accéder au salon",
    ctaMobileDuel: "Ouvrir le duel dans l'app",
    ctaMobileMulti: "Rejoindre dans l'application",
    securityNote: (url) => `Ce salon est privé et sécurisé. Votre lien de connexion direct : ${url}`,
    greetingHtml: (org) => `Bonjour,<br><span style="color: #00f0ff;">${org}</span> vous invite à ramer !`,
    duelIntroHtml: `Vous avez été défié(e) en duel direct 1 contre 1 sur <strong>Rower Race</strong>.`,
    multiIntroHtml: `Vous êtes convié(e) à prendre le départ d'une régate privée multijoueur sur <strong>Rower Race</strong>.`,
    raceNameLabel: "Nom de la course :",
    distanceLabel: "Distance officielle :",
    metersUnit: "mètres",
    webCodeLabel: "Code Salon Web",
    garminCodeLabel: "Code Montre Garmin",
    schedHeader: "⏰ Démarrage Planifié",
    calGoogleLabel: "📅 Google Agenda",
    calOutlookLabel: "📅 Outlook / Office 365",
    icsNoteHtml: "📎 Un fichier rendez-vous <strong>.ics</strong> est joint à ce courriel pour intégrer directement votre calendrier.",
    schedTextLine: (date) => `\n⏰ Démarrage planifié : ${date}\n`,
    mobileOptionHtml: (isDuel, url) =>
      `📱 <strong>Participer depuis votre smartphone, ordinateur ou tablette :</strong> Cliquez sur le bouton ci-dessous pour accéder directement à la vue détail du salon ${isDuel ? "et confirmer le duel" : ""} : <a href="${url}" style="color: #00f0ff; text-decoration: underline;">${url}</a>.`,
    text: (p) =>
      `Bonjour,\n\n${p.org} vous invite à une course connectée Rower Race !\n\nCourse : ${p.title}\nDistance : ${p.dist}m\n${p.schedText}\nLien direct vers le salon : ${p.url}\nCode Salon Web : ${p.code}\nCode Montre Garmin : ${p.pin}\n\n${p.guideText}\n\nSportivement,\nL'équipe Rower Race`,
  },
  subConfirm: {
    subject: (plan) => `🚣 Rower Race - Confirmation de votre abonnement ${plan}`,
    badge: "✓ Abonnement Activé",
    heading: (name) => `Félicitations <span style="color: #00f0ff;">${name}</span> !`,
    introHtml: (plan, price) =>
      `Nous vous confirmons l'activation immédiate de votre abonnement <strong>${plan}</strong> (${price}).`,
    perksTitle: "Vos avantages débloqués :",
    perksProHtml: `
      <li style="margin-bottom: 8px;"><strong>Salons privés jusqu'à 10 coureurs</strong> et <strong>10 000 m (10 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Jusqu'à 5 bots virtuels</strong> avec régulation d'allure avancée.</li>
      <li style="margin-bottom: 8px;"><strong>Historique et analyses statistiques illimités</strong> avec export de données.</li>
      <li style="margin-bottom: 8px;"><strong>Planification de courses à l'heure</strong> et accès prioritaire aux nouveautés.</li>
    `,
    perksStdHtml: `
      <li style="margin-bottom: 8px;"><strong>Salons privés jusqu'à 5 coureurs</strong> et <strong>5 000 m (5 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Jusqu'à 3 bots virtuels</strong> d'entraînement configurables.</li>
      <li style="margin-bottom: 8px;"><strong>Historique et analyses statistiques illimités</strong> de vos courses.</li>
      <li style="margin-bottom: 8px;"><strong>Départ instantané ou programmé à l'heure</strong>.</li>
    `,
    billingNextHtml: (date) =>
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Votre prochain renouvellement mensuel interviendra le <strong>${date}</strong>.</p>`,
    billingRecurringHtml:
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Abonnement mensuel renouvelable automatiquement sans engagement de durée.</p>`,
    manageHtml:
      "Vous pouvez gérer vos coordonnées de paiement ou résilier à tout moment en un simple clic depuis votre espace « Mon Compte » ou sur votre portail client sécurisé Stripe.",
    preheader: (plan) => `Votre abonnement ${plan} est activé sur Rower Race !`,
    ctaWeb: "Accéder à la plateforme",
    ctaMobile: "Ouvrir dans l'application",
    securityNote:
      "Votre paiement a été traité de manière sécurisée par Stripe Payments (certifié PCI-DSS Niveau 1). Aucun numéro de carte n'est stocké sur nos serveurs.",
    text: (name, plan, price, url) =>
      `Bonjour ${name},\n\nNous vous confirmons l'activation de votre abonnement ${plan} (${price}) sur Rower Race !\n\nVos nouveaux avantages sont immédiatement accessibles sur la plateforme : ${url}\n\nVous pouvez gérer votre abonnement à tout moment depuis votre profil.\n\nSportivement,\nL'équipe Rower Race`,
  },
  subCancel: {
    subject: "Rower Race - Confirmation de résiliation de votre abonnement",
    badge: "ℹ️ Clôture d'Abonnement",
    greeting: (name) => `Bonjour <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) =>
      `Nous vous confirmons la résiliation de votre abonnement <strong>${plan}</strong> sur Rower Race.`,
    dateEffectiveHtml: (date) =>
      `<p style="margin-bottom: 16px;">Votre résiliation prendra effet le <strong>${date}</strong>, à l'issue de votre période mensuelle déjà réglée.</p>`,
    dateImmediateHtml:
      `<p style="margin-bottom: 16px;">Votre résiliation a bien été prise en compte et aucun prélèvement ultérieur ne sera effectué.</p>`,
    changesTitle: "Ce qui change pour votre compte :",
    change1Html:
      `<strong>Vous conservez votre compte :</strong> vos identifiants et votre appairage Garmin restent actifs.`,
    change2Html:
      `<strong>Passage automatique en Offre Gratuite :</strong> vous continuez d'accéder aux courses et à vos 10 derniers jours de statistiques.`,
    change3Html:
      `<strong>Aucun engagement :</strong> vous pouvez vous réabonner à tout moment pour retrouver vos quotas illimités.`,
    preheader: (plan) => `Votre résiliation d'abonnement ${plan} a bien été enregistrée.`,
    ctaWeb: "Accéder à mon compte",
    ctaMobile: "Mon compte dans l'app",
    securityNote:
      "Votre abonnement récurrent auprès de Stripe a été clôturé. Aucun prélèvement futur ne sera effectué.",
    text: (name, plan, url) =>
      `Bonjour ${name},\n\nNous vous confirmons la résiliation de votre abonnement ${plan}.\nVotre compte reste actif sous la formule gratuite, et aucun prélèvement ultérieur ne sera effectué.\n\nAccéder à votre compte : ${url}\n\nSportivement,\nL'équipe Rower Race`,
  },
  accountClosure: {
    subject: "Rower Race - Confirmation de fermeture définitive de votre compte",
    badge: "✕ Compte Fermé",
    greeting: (name) => `Au revoir <span style="color: #00f0ff;">${name}</span>,`,
    introHtml:
      `Nous vous confirmons la suppression définitive de votre compte utilisateur <strong>Rower Race</strong> ainsi que la purge complète de l'ensemble de vos données associées, conformément à l'article 17 du RGPD (Droit à l'effacement).`,
    bullet1Html:
      `<strong>Abonnements clôturés :</strong> tout abonnement récurrent en cours a été immédiatement résilié et ne fera l'objet d'aucun prélèvement ultérieur.`,
    bullet2Html:
      `<strong>Purge des données :</strong> votre historique de courses, données télémétriques, appairages de montres Garmin et identifiants ont été effacés de manière irréversible.`,
    farewellHtml:
      "Nous vous remercions sincèrement pour l'ensemble des courses et coups de rame partagés au sein de la communauté. Si vous souhaitez reprendre les régates à l'avenir, vous pourrez créer un nouveau compte à tout moment.",
    preheader: "Votre compte Rower Race et vos données ont été définitivement supprimés.",
    securityNote:
      "Conformité RGPD Art. 17 respectée. Cette action est irréversible et vos données ont été purgées de nos serveurs.",
    text: (name) =>
      `Bonjour ${name},\n\nNous vous confirmons la fermeture définitive de votre compte Rower Race et la suppression irréversible de l'ensemble de vos données sportives et personnelles (RGPD Art. 17).\nTous vos abonnements ont été immédiatement résiliés sans prélèvement ultérieur.\n\nMerci pour votre parcours sportif à nos côtés,\nL'équipe Rower Race`,
  },
  duelChallenge: {
    subject: (c) => `⚔️ Rower Race - Vous avez été pris en duel par ${c} !`,
    badge: "⚔️ Nouveau Défi 1 contre 1",
    greeting: (name) => `Bonjour <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login) =>
      `Vous avez été <strong>pris en duel 1 contre 1</strong> par <strong>${c}</strong> (<code style="color:#00f0ff;">@${login}</code>) sur <strong>Rower Race</strong> !`,
    slotLabel: "Créneau proposé :",
    distanceLabel: "Distance :",
    roomLabel: "Salon du duel :",
    pinLabel: "Code Montre Garmin :",
    deadlineHtml:
      `⏱️ <strong>Délai de réponse : vous avez 72 heures</strong> pour répondre (accepter ou refuser ce duel). Passé ce délai, le défi sera automatiquement expiré et le créneau libéré.`,
    ctaLeadHtml: "Rendez-vous directement sur le salon du duel ci-dessous pour accepter ou refuser le défi :",
    ctaWeb: "Confirmer le duel",
    ctaMobile: "Ouvrir le duel dans l'app",
    text: (p) =>
      `Bonjour ${p.challengedName},\n\nVous avez été pris en duel 1v1 par ${p.challengerName} (@${p.challengerLogin}) sur Rower Race !\n\nCréneau proposé : ${p.slot}\nDistance : ${p.dist} m\n${p.code ? `Salon : ${p.code}\n` : ""}${p.pin ? `Code Montre Garmin : ${p.pin}\n` : ""}\n⏱️ DÉLAI DE RÉPONSE : Vous avez 72 heures pour répondre (accepter ou refuser). Passé ce délai, le défi sera automatiquement expiré.\n\nAccédez au salon du duel pour accepter ou refuser :\n${p.url}\n\n${p.guideText}`,
  },
  duelInviteNewUser: {
    subject: (c) => `⚔️ ${c} vous défie en duel sur Rower Race !`,
    preheader: (c, d) => `Relevez le défi de ${c} sur ${d}m !`,
    calTitle: (c, d) => `⚔️ Duel Rower Race : ${c} (${d}m)`,
    calDescription: (p) =>
      `Défi duel 1v1 sur Rower Race (${p.dist}m) lancé par ${p.challenger} (@${p.login}).${p.code ? `\nSalon : ${p.code}` : ""}${p.pin ? ` | Code Garmin : ${p.pin}` : ""}\nCréer votre compte et relever le défi : ${p.url}`,
    calHeader: "📅 Ajouter à votre calendrier",
    calGoogleLabel: "📅 Google Agenda",
    icsNoteHtml: "📎 Un fichier rendez-vous <strong>.ics</strong> est joint à ce courriel pour intégrer directement votre agenda.",
    badge: "⚔️ Défi Duel 1 contre 1",
    headingHtml: (c) => `Vous êtes défié(e) par <span style="color: #00f0ff;">${c}</span> !`,
    introHtml: (c, login) =>
      `Votre ami(e) <strong>${c}</strong> (<code style="color: #00f0ff;">${login}</code>) vous invite à le rejoindre sur <strong>Rower Race</strong>, la plateforme connectée d'aviron indoor et de régates en direct !`,
    detailsTitle: "Détails du duel proposé",
    distanceLabel: "Distance :",
    slotLabel: "Créneau proposé :",
    tzLabel: "Fuseau horaire :",
    roomLabel: "Salon du duel :",
    pinLabel: "Code Montre Garmin :",
    signupNoteHtml:
      "🚀 Créez votre compte gratuit en 1 clic pour bloquer votre place et défier votre ami en direct sur l'eau.",
    ctaText: "Créer mon compte et confirmer le duel",
    securityNote: (to, url) => `Cette invitation personnelle est destinée à ${to}. Lien d'inscription direct : ${url}`,
    text: (p) =>
      `Bonjour,\n\nVotre ami(e) ${p.challenger} (${p.login}) vous invite à le rejoindre sur Rower Race, la plateforme connectée d'aviron indoor et de régates en direct !\n\nDistance : ${p.dist} m\nCréneau proposé : ${p.dateStr} (${p.slotTimeStr})\nFuseau horaire : ${p.tz}\n${p.code ? `Salon : ${p.code}\n` : ""}${p.pin ? `Code Montre Garmin : ${p.pin}\n` : ""}\nCréez votre compte gratuit en 1 clic pour bloquer votre place et défier votre ami en direct sur l'eau :\n${p.url}${p.gCal ? `\n\nGoogle Agenda : ${p.gCal}` : ""}${p.oCal ? `\nOutlook : ${p.oCal}` : ""}\n\n${p.guideText}\n\nSportivement,\nL'équipe Rower Race`,
  },
  duelResponse: {
    subjectAccepted: (c) => `✅ Rower Race - ${c} a accepté votre défi en duel !`,
    subjectDeclined: (c) => `❌ Rower Race - ${c} a refusé votre défi en duel`,
    greeting: (name) => `Bonjour <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login, acc, slot, dist) =>
      `<strong>${c}</strong> (<code>${login}</code>) a <strong>${acc ? "accepté" : "refusé"}</strong> votre défi en duel 1 contre 1 prévu le <strong>${slot}</strong> (${dist}m).`,
    acceptedNoteHtml: (pin) =>
      `Le créneau est désormais bloqué pour vous deux. ${pin ? `Code PIN montre Garmin : <strong>${pin}</strong>.` : ""}`,
    declinedNoteHtml:
      "Le créneau reste libre. Vous pouvez défier un autre abonné depuis le classement ou les salons privés.",
    ctaWeb: "Ouvrir Rower Race",
    ctaMobile: "Ouvrir dans l'application",
    text: (p) =>
      `Bonjour ${p.challenger},\n\n${p.challenged} (${p.login}) a ${p.accepted ? "accepté" : "refusé"} votre défi en duel du ${p.slot} (${p.dist}m).`,
  },
  duelCancelled: {
    subjectForfeit: (by) => `🏆 Rower Race - Duel annulé dans les 24h (Forfait de ${by})`,
    subjectNormal: (by) => `🚫 Rower Race - Duel annulé par ${by} (Créneau libéré)`,
    greeting: (name) => `Bonjour <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (by, login, slot) =>
      `<strong>${by}</strong> (<code>${login}</code>) a annulé le duel prévu le <strong>${slot}</strong>.`,
    forfeitNoteHtml: (pts) =>
      `L'annulation étant intervenue à moins de 24h du duel, elle est comptabilisée comme un <strong>forfait</strong> de votre adversaire : vous remportez la victoire (+${pts} points) et votre créneau horaire est libéré.`,
    normalNoteHtml: "Votre créneau horaire est immédiatement libéré et redevient disponible pour d'autres défis.",
    ctaWeb: "Accéder à Rower Race",
    ctaMobile: "Ouvrir dans l'application",
    text: (p) =>
      `Bonjour ${p.recipient},\n\n${p.by} (${p.login}) a annulé le duel du ${p.slot}. Votre créneau a été libéré.${p.isForfeit ? ` Forfait appliqué (+${p.points} points).` : ""}`,
  },
  trialReminder: {
    subject: (plan) => `Rower Race - Votre mois gratuit ${plan} se termine bientôt`,
    greeting: (name) => `Bonjour <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan, date) =>
      `Votre mois d'essai gratuit pour l'offre <strong>${plan}</strong> arrive à échéance le <strong>${date}</strong>.`,
    detailHtml:
      `Pour conserver tous vos avantages sans interruption, souscrivez dès maintenant un abonnement depuis votre espace Mon Compte. À défaut, votre compte repassera automatiquement sur l'offre gratuite <strong>Découverte</strong>.`,
    ctaWeb: "Souscrire un abonnement",
    ctaMobile: "Voir mon abonnement dans l'app",
    text: (name, plan, date) =>
      `Bonjour ${name},\n\nVotre mois gratuit ${plan} se termine le ${date}. Souscrivez un abonnement pour conserver vos avantages, sinon votre compte repassera sur l'offre Découverte.`,
  },
  trialExpired: {
    subject: (plan) => `Rower Race - Fin de votre mois gratuit ${plan}`,
    greeting: (name) => `Bonjour <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) =>
      `Votre mois d'essai gratuit sur l'offre <strong>${plan}</strong> est arrivé à expiration.`,
    detailHtml:
      `Votre compte est désormais revenu sur l'offre gratuite <strong>Découverte</strong>. Vous pouvez à tout moment souscrire un abonnement Compétiteur ou Club / Élite depuis votre espace personnel.`,
    ctaWeb: "Voir les abonnements",
    ctaMobile: "Voir les offres dans l'app",
    text: (name, plan, url) =>
      `Bonjour ${name},\n\nVotre mois gratuit ${plan} est terminé. Votre compte est revenu sur l'offre Découverte. Vous pouvez souscrire un abonnement à tout moment sur ${url}.`,
  },
  friendRequest: {
    subject: (req) => `Rower Race - ${req} vous a envoyé une demande d'ami`,
    greeting: (rec) => `Bonjour <span style="color: #00f0ff;">${rec}</span>,`,
    introHtml: (req, suffix) =>
      `<strong>${req}</strong>${suffix} souhaite vous ajouter à sa liste d'amis sur <strong>Rower Race</strong>.`,
    detailHtml:
      "Acceptez cette invitation pour suivre votre classement entre amis, consulter vos statistiques face-à-face et lancer des duels en un clic.",
    ctaWeb: "Voir mes invitations",
    ctaMobile: "Voir mes invitations dans l'app",
    text: (rec, req, suffix, url) =>
      `Bonjour ${rec},\n\n${req}${suffix} souhaite vous ajouter en ami sur Rower Race.\n\nConsultez et gérez vos invitations : ${url}`,
  },
};

const EN_COPY: EmailTranslations = {
  welcome: {
    subject: "Welcome to Rower Race - Your subscriber account is active",
    greeting: (name) => `Hello <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: `Thank you for joining <strong>Rower Race</strong>! Your subscriber account is created and fully activated.`,
    loginLabel: "Your unique login ID:",
    garminTitle: "⌚ Garmin Connect IQ Watch Pairing",
    garminInstallHtml: `Install the <strong>Rower Race</strong> app on your Garmin watch from the Garmin app (Garmin Connect IQ) or at <a href="https://apps.garmin.com" style="color: #00f0ff; text-decoration: underline;">apps.garmin.com</a>.`,
    garminPinHtml: (login) =>
      `Enter your unique login ID <strong>${login}</strong> or use web PIN pairing to stream your real-time telemetry (Watts, cadence, 500m split, HR).`,
    perksIntro: "As a subscriber, unlock all exclusive privileges right away:",
    perk1Html: `<strong>Unlimited private rooms:</strong> host live regattas with friends or rowing clubs.`,
    perk2Html: `<strong>Garmin watch pairing:</strong> instant synchronization of your rowing metrics.`,
    perk3Html: `<strong>Leagues and leaderboards:</strong> compete with global rowers in weekly divisions.`,
    preheader: (login) => `Welcome to Rower Race! Your unique login is: ${login}`,
    ctaWeb: "Open Rower Race",
    ctaMobile: "Open in the app",
    securityNote: "Keep your login secure; you can use it to link your Garmin watch app.",
    text: (name, login, url) =>
      `Hello ${name},\n\nThank you for signing up! Your Rower Race subscriber account is ready.\nYour unique login: ${login}\n\nGarmin watch pairing: Install the Rower Race app on your Garmin watch from the Garmin app (Garmin Connect IQ or apps.garmin.com) and use your login to sync your metrics.\n\nAccess the platform: ${url}\n\nBest regards,\nThe Rower Race Team`,
  },
  registrationConfirm: {
    subject: "Rower Race - Registration Confirmed by your Garmin Watch",
    heading: (login) => `Congratulations <span style="color: #00f0ff;">${login}</span>!`,
    p1: "Your registration and Garmin Connect IQ watch pairing have been verified.",
    p2: "Your rower sensors are now directly connected to your live race dashboard. You can create private regattas right now.",
    preheader: (login) => `Your Garmin watch is paired with account ${login}`,
    ctaWeb: "Start a Regatta",
    ctaMobile: "Open in the app",
    text: (login, url) =>
      `Congratulations!\n\nYour registration with login ${login} has been verified from your Garmin Connect IQ watch.\nYou can now host private regattas at: ${url}\n\nThe Rower Race Team`,
  },
  passwordReset: {
    subject: "Rower Race - Password Reset",
    heading: "Password Reset",
    p1Html: (login) =>
      `A password reset request was made for account <strong style="color: #00f0ff;">${login}</strong>.`,
    p2Html: `To choose a new secure password, click the button below. This single-use link is valid for <strong>1 hour</strong>.`,
    preheader: (login) => `Password reset for account ${login}`,
    ctaWeb: "Reset My Password",
    ctaMobile: "Reset in the app",
    securityNote:
      "If you did not request this password reset, you can safely ignore this email. Your current password remains unchanged.",
    text: (login, url) =>
      `Hello,\n\nA password reset request was submitted for account ${login}.\nTo set a new password, please use the following secure link (valid for 1 hour):\n${url}\n\nIf you did not request this, you can safely ignore this message.\n\nBest regards,\nThe Rower Race Team`,
  },
  roomInvite: {
    duelBadge: "⚔️ 1 vs 1 Duel",
    multiBadge: "🚣 Multiplayer Regatta",
    duelSubject: (org) => `⚔️ Rower Race - 1v1 Duel Invitation from ${org}`,
    multiSubject: (title, org) => `🚣 Rower Race - Invitation to "${title}" by ${org}`,
    duelPreheader: (org, title, dist) => `${org} invites you to a 1v1 duel in ${title} (${dist}m)`,
    multiPreheader: (org, title, dist) => `${org} invites you to private room ${title} (${dist}m)`,
    ctaWebDuel: "Confirm Duel",
    ctaWebMulti: "Access Room",
    ctaMobileDuel: "Open duel in the app",
    ctaMobileMulti: "Join in the app",
    securityNote: (url) => `This room is private and secure. Your direct access link: ${url}`,
    greetingHtml: (org) => `Hello,<br><span style="color: #00f0ff;">${org}</span> invites you to row!`,
    duelIntroHtml: `You have been challenged to a head-to-head 1v1 duel on <strong>Rower Race</strong>.`,
    multiIntroHtml: `You are invited to join the starting line of a private multiplayer regatta on <strong>Rower Race</strong>.`,
    raceNameLabel: "Race Name:",
    distanceLabel: "Official Distance:",
    metersUnit: "meters",
    webCodeLabel: "Web Room Code",
    garminCodeLabel: "Garmin Watch Code",
    schedHeader: "⏰ Scheduled Start",
    calGoogleLabel: "📅 Google Calendar",
    calOutlookLabel: "📅 Outlook / Office 365",
    icsNoteHtml: "📎 An <strong>.ics</strong> appointment file is attached to this email to add this event to your calendar.",
    schedTextLine: (date) => `\n⏰ Scheduled Start: ${date}\n`,
    mobileOptionHtml: (isDuel, url) =>
      `📱 <strong>Join from your smartphone, computer or tablet:</strong> Click the button below to view room details ${isDuel ? "and confirm the duel" : ""}: <a href="${url}" style="color: #00f0ff; text-decoration: underline;">${url}</a>.`,
    text: (p) =>
      `Hello,\n\n${p.org} invites you to a connected race on Rower Race!\n\nRace: ${p.title}\nDistance: ${p.dist}m\n${p.schedText}\nDirect room details link: ${p.url}\nWeb Room Code: ${p.code}\nGarmin Watch Code: ${p.pin}\n\n${p.guideText}\n\nBest regards,\nThe Rower Race Team`,
  },
  subConfirm: {
    subject: (plan) => `🚣 Rower Race - Subscription Confirmed: ${plan}`,
    badge: "✓ Subscription Active",
    heading: (name) => `Congratulations <span style="color: #00f0ff;">${name}</span>!`,
    introHtml: (plan, price) =>
      `We confirm the immediate activation of your <strong>${plan}</strong> plan (${price}).`,
    perksTitle: "Unlocked Benefits:",
    perksProHtml: `
      <li style="margin-bottom: 8px;"><strong>Private rooms up to 10 athletes</strong> and <strong>10,000 m (10 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Up to 5 virtual training bots</strong> with advanced pacing.</li>
      <li style="margin-bottom: 8px;"><strong>Unlimited race history and analytics</strong> with data export.</li>
      <li style="margin-bottom: 8px;"><strong>Scheduled start times</strong> and priority feature access.</li>
    `,
    perksStdHtml: `
      <li style="margin-bottom: 8px;"><strong>Private rooms up to 5 athletes</strong> and <strong>5,000 m (5 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Up to 3 configurable virtual bots</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Unlimited race history and analytics</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Instant or scheduled race starts</strong>.</li>
    `,
    billingNextHtml: (date) =>
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Your next billing renewal date is <strong>${date}</strong>.</p>`,
    billingRecurringHtml:
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Monthly recurring subscription with no commitment.</p>`,
    manageHtml:
      `You can manage your payment details or cancel anytime from "My Account" or your secure Stripe customer portal.`,
    preheader: (plan) => `Your ${plan} subscription is active on Rower Race!`,
    ctaWeb: "Open Platform",
    ctaMobile: "Open in the app",
    securityNote: "Payment securely processed via Stripe Payments (PCI-DSS Level 1 certified).",
    text: (name, plan, price, url) =>
      `Hello ${name},\n\nYour subscription to ${plan} (${price}) is active on Rower Race!\n\nAccess your new benefits now: ${url}\n\nBest regards,\nThe Rower Race Team`,
  },
  subCancel: {
    subject: "Rower Race - Subscription Cancellation Confirmation",
    badge: "ℹ️ Subscription Cancellation",
    greeting: (name) => `Hello <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) =>
      `We confirm the cancellation of your <strong>${plan}</strong> plan on Rower Race.`,
    dateEffectiveHtml: (date) =>
      `<p style="margin-bottom: 16px;">Your cancellation will take effect on <strong>${date}</strong>, at the end of your already paid billing cycle.</p>`,
    dateImmediateHtml:
      `<p style="margin-bottom: 16px;">Your cancellation has been processed and no further charges will occur.</p>`,
    changesTitle: "Account Changes:",
    change1Html:
      `<strong>Your account remains active:</strong> your credentials and Garmin pairing are preserved.`,
    change2Html:
      `<strong>Automatic switch to Free Tier:</strong> you retain access to public races and your last 10 days of stats.`,
    change3Html:
      `<strong>No commitment:</strong> you can resubscribe anytime to regain unlimited quotas.`,
    preheader: (plan) => `Your subscription cancellation for ${plan} is confirmed.`,
    ctaWeb: "Go to My Account",
    ctaMobile: "Open My Account in app",
    securityNote: "Your Stripe recurring subscription has ended. No further charges will be made.",
    text: (name, plan, url) =>
      `Hello ${name},\n\nWe confirm the cancellation of your ${plan} subscription.\nYour account remains active on the free plan, with no further charges.\n\nAccount: ${url}\n\nBest regards,\nThe Rower Race Team`,
  },
  accountClosure: {
    subject: "Rower Race - Confirmation of Permanent Account Closure",
    badge: "✕ Account Closed",
    greeting: (name) => `Farewell <span style="color: #00f0ff;">${name}</span>,`,
    introHtml:
      `We confirm the permanent deletion of your <strong>Rower Race</strong> user account and the complete erasure of all associated data, pursuant to Article 17 of GDPR (Right to erasure).`,
    bullet1Html:
      `<strong>Subscriptions terminated:</strong> any recurring plan has been immediately cancelled with no further charges.`,
    bullet2Html:
      `<strong>Data purge:</strong> race history, telemetry, Garmin watch pairings, and credentials have been permanently deleted.`,
    farewellHtml:
      "We thank you for rowing with our global community. Should you wish to compete again in the future, you may register a new account at any time.",
    preheader: "Your Rower Race account and data have been permanently deleted.",
    securityNote: "GDPR Art. 17 compliant. This action is irreversible.",
    text: (name) =>
      `Hello ${name},\n\nWe confirm the permanent deletion of your Rower Race account and personal data (GDPR Art. 17).\nAll subscriptions have been cancelled with no further charges.\n\nThank you for rowing with us,\nThe Rower Race Team`,
  },
  duelChallenge: {
    subject: (c) => `⚔️ Rower Race - You have been challenged to a 1v1 duel by ${c}!`,
    badge: "⚔️ New 1v1 Duel Challenge",
    greeting: (name) => `Hello <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login) =>
      `You have been <strong>challenged to a 1v1 duel</strong> by <strong>${c}</strong> (<code style="color:#00f0ff;">@${login}</code>) on <strong>Rower Race</strong>!`,
    slotLabel: "Proposed slot:",
    distanceLabel: "Distance:",
    roomLabel: "Duel room:",
    pinLabel: "Garmin Watch PIN:",
    deadlineHtml:
      `⏱️ <strong>Response deadline: you have 72 hours</strong> to accept or decline this duel. After that, the challenge will expire automatically.`,
    ctaLeadHtml: "Go directly to the duel room below to accept or decline the challenge:",
    ctaWeb: "Confirm Duel",
    ctaMobile: "Open duel in the app",
    text: (p) =>
      `Hello ${p.challengedName},\n\nYou have been challenged to a 1v1 duel by ${p.challengerName} (@${p.challengerLogin}) on Rower Race!\n\nProposed slot: ${p.slot}\nDistance: ${p.dist} m\n${p.code ? `Room: ${p.code}\n` : ""}${p.pin ? `Garmin Watch PIN: ${p.pin}\n` : ""}\n⏱️ RESPONSE DEADLINE: You have 72 hours to respond (accept or decline). After that, the challenge expires automatically.\n\nJoin the duel room to accept or decline:\n${p.url}\n\n${p.guideText}`,
  },
  duelInviteNewUser: {
    subject: (c) => `⚔️ ${c} challenged you to a duel on Rower Race!`,
    preheader: (c, d) => `Take up ${c}'s challenge on ${d}m!`,
    calTitle: (c, d) => `⚔️ Rower Race Duel: ${c} (${d}m)`,
    calDescription: (p) =>
      `1v1 duel challenge on Rower Race (${p.dist}m) from ${p.challenger} (@${p.login}).${p.code ? `\nRoom: ${p.code}` : ""}${p.pin ? ` | Garmin PIN: ${p.pin}` : ""}\nCreate your account & accept challenge: ${p.url}`,
    calHeader: "📅 Add to your calendar",
    calGoogleLabel: "📅 Google Calendar",
    icsNoteHtml: "📎 An <strong>.ics</strong> appointment file is attached to this email to add this duel directly to your calendar.",
    badge: "⚔️ 1v1 Duel Challenge",
    headingHtml: (c) => `<span style="color: #00f0ff;">${c}</span> challenged you!`,
    introHtml: (c, login) =>
      `Your friend <strong>${c}</strong> (<code style="color: #00f0ff;">${login}</code>) invites you to join <strong>Rower Race</strong>, the connected indoor rowing and live regatta platform!`,
    detailsTitle: "Proposed Duel Details",
    distanceLabel: "Distance:",
    slotLabel: "Proposed slot:",
    tzLabel: "Timezone:",
    roomLabel: "Duel room:",
    pinLabel: "Garmin Watch PIN:",
    signupNoteHtml:
      "🚀 Create your free account in 1 click to lock in your spot and race your friend live on the water.",
    ctaText: "Create account and confirm duel",
    securityNote: (to, url) => `This personal invitation is intended for ${to}. Direct signup link: ${url}`,
    text: (p) =>
      `Hello,\n\nYour friend ${p.challenger} (${p.login}) invites you to join Rower Race, the connected indoor rowing and live regatta platform!\n\nDistance: ${p.dist} m\nProposed slot: ${p.dateStr} (${p.slotTimeStr})\nTimezone: ${p.tz}\n${p.code ? `Room: ${p.code}\n` : ""}${p.pin ? `Garmin Watch PIN: ${p.pin}\n` : ""}\nCreate your free account in 1 click to lock in your spot and race your friend live on the water:\n${p.url}${p.gCal ? `\n\nGoogle Calendar: ${p.gCal}` : ""}${p.oCal ? `\nOutlook: ${p.oCal}` : ""}\n\n${p.guideText}\n\nBest regards,\nThe Rower Race Team`,
  },
  duelResponse: {
    subjectAccepted: (c) => `✅ Rower Race - ${c} accepted your duel challenge!`,
    subjectDeclined: (c) => `❌ Rower Race - ${c} declined your duel challenge`,
    greeting: (name) => `Hello <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login, acc, slot, dist) =>
      `<strong>${c}</strong> (<code>${login}</code>) has <strong>${acc ? "accepted" : "declined"}</strong> your 1v1 duel challenge scheduled for <strong>${slot}</strong> (${dist}m).`,
    acceptedNoteHtml: (pin) =>
      `The time slot is now blocked for both players. ${pin ? `Garmin Watch PIN: <strong>${pin}</strong>.` : ""}`,
    declinedNoteHtml: "The slot remains free. You can challenge another subscriber at any time.",
    ctaWeb: "Open Rower Race",
    ctaMobile: "Open in the app",
    text: (p) =>
      `Hello ${p.challenger},\n\n${p.challenged} (${p.login}) ${p.accepted ? "accepted" : "declined"} your duel challenge on ${p.slot} (${p.dist}m).`,
  },
  duelCancelled: {
    subjectForfeit: (by) => `🏆 Rower Race - Duel cancelled within 24h (Forfeit by ${by})`,
    subjectNormal: (by) => `🚫 Rower Race - Duel cancelled by ${by} (Slot freed)`,
    greeting: (name) => `Hello <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (by, login, slot) =>
      `<strong>${by}</strong> (<code>${login}</code>) cancelled the duel scheduled for <strong>${slot}</strong>.`,
    forfeitNoteHtml: (pts) =>
      `Because the cancellation occurred within 24 hours of the duel, it counts as a <strong>forfeit</strong>: you win (+${pts} points) and your time slot has been freed.`,
    normalNoteHtml: "Your time slot has been freed and is available again.",
    ctaWeb: "Open Rower Race",
    ctaMobile: "Open in the app",
    text: (p) =>
      `Hello ${p.recipient},\n\n${p.by} (${p.login}) cancelled the duel on ${p.slot}. Your slot has been freed.${p.isForfeit ? ` Forfeit applied (+${p.points} points).` : ""}`,
  },
  trialReminder: {
    subject: (plan) => `Rower Race - Your free ${plan} trial ends soon`,
    greeting: (name) => `Hello <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan, date) =>
      `Your 1-month free trial for the <strong>${plan}</strong> plan ends on <strong>${date}</strong>.`,
    detailHtml:
      `To keep all your benefits without interruption, subscribe now from your Account / Subscription page. Otherwise, your account will automatically return to the free <strong>Discovery</strong> plan.`,
    ctaWeb: "Choose a subscription",
    ctaMobile: "View subscription in app",
    text: (name, plan, date) =>
      `Hello ${name},\n\nYour free ${plan} trial ends on ${date}. Subscribe to keep your benefits, otherwise your account will return to the Discovery plan.`,
  },
  trialExpired: {
    subject: (plan) => `Rower Race - Your free ${plan} trial has ended`,
    greeting: (name) => `Hello <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) => `Your 1-month free trial of the <strong>${plan}</strong> plan has expired.`,
    detailHtml:
      `Your account has returned to the free <strong>Discovery</strong> plan. You can subscribe to Competitor or Club / Elite anytime from your account.`,
    ctaWeb: "View subscriptions",
    ctaMobile: "View plans in the app",
    text: (name, plan, url) =>
      `Hello ${name},\n\nYour free ${plan} trial has ended. Your account has returned to the Discovery plan. You can subscribe anytime at ${url}.`,
  },
  friendRequest: {
    subject: (req) => `Rower Race - ${req} sent you a friend request`,
    greeting: (rec) => `Hello <span style="color: #00f0ff;">${rec}</span>,`,
    introHtml: (req, suffix) =>
      `<strong>${req}</strong>${suffix} wants to add you as a friend on <strong>Rower Race</strong>.`,
    detailHtml:
      "Accept this request to compare your friends leaderboard, track head-to-head stats, and launch duels in one click.",
    ctaWeb: "View invitations",
    ctaMobile: "View invitations in the app",
    text: (rec, req, suffix, url) =>
      `Hello ${rec},\n\n${req}${suffix} wants to add you as a friend on Rower Race.\n\nView and manage your invitations: ${url}`,
  },
};

const DE_COPY: EmailTranslations = {
  welcome: {
    subject: "Willkommen bei Rower Race - Dein Konto ist aktiv",
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: `Vielen Dank für deine Anmeldung bei <strong>Rower Race</strong>! Dein Konto wurde erfolgreich erstellt und aktiviert.`,
    loginLabel: "Deine eindeutige Login-ID:",
    garminTitle: "⌚ Garmin Connect IQ Uhr koppeln",
    garminInstallHtml: `Installiere die <strong>Rower Race</strong> App auf deiner Garmin-Uhr über Garmin Connect IQ oder unter <a href="https://apps.garmin.com" style="color: #00f0ff; text-decoration: underline;">apps.garmin.com</a>.`,
    garminPinHtml: (login) =>
      `Gib deine Login-ID <strong>${login}</strong> ein oder nutze den PIN-Code, um deine Telemetrie in Echtzeit (Watt, Schlagzahl, 500m-Pace, HF) zu synchronisieren.`,
    perksIntro: "Entdecke ab sofort alle Funktionen von Rower Race:",
    perk1Html: `<strong>Private Räume:</strong> organisiere Live-Regatten mit Freunden oder deinem Verein.`,
    perk2Html: `<strong>Garmin-Uhr-Kopplung:</strong> sofortige Synchronisierung deiner Ruderdaten.`,
    perk3Html: `<strong>Ligen &amp; Ranglisten:</strong> miss dich weltweit in wöchentlichen Divisionen.`,
    preheader: (login) => `Willkommen bei Rower Race! Dein Login lautet: ${login}`,
    ctaWeb: "Rower Race öffnen",
    ctaMobile: "In der App öffnen",
    securityNote: "Bewahre dein Login sicher auf, du kannst es zum Koppeln deiner Garmin-Uhr verwenden.",
    text: (name, login, url) =>
      `Hallo ${name},\n\nVielen Dank für deine Registrierung bei Rower Race!\nDein eindeutiges Login: ${login}\n\nPlattform öffnen: ${url}\n\nSportliche Grüße,\nDas Rower Race Team`,
  },
  registrationConfirm: {
    subject: "Rower Race - Registrierung durch deine Garmin-Uhr bestätigt",
    heading: (login) => `Herzlichen Glückwunsch <span style="color: #00f0ff;">${login}</span>!`,
    p1: "Deine Registrierung und die Kopplung deiner Garmin Connect IQ Uhr wurden bestätigt.",
    p2: "Deine Rudersensoren sind nun direkt mit deinem Live-Renn-Dashboard verbunden.",
    preheader: (login) => `Deine Garmin-Uhr ist mit dem Konto ${login} gekoppelt`,
    ctaWeb: "Regatta starten",
    ctaMobile: "In der App öffnen",
    text: (login, url) =>
      `Herzlichen Glückwunsch!\n\nDeine Registrierung mit dem Login ${login} wurde über deine Garmin Connect IQ Uhr bestätigt.\nStarte jetzt auf: ${url}\n\nDas Rower Race Team`,
  },
  passwordReset: {
    subject: "Rower Race - Passwort zurücksetzen",
    heading: "Passwort zurücksetzen",
    p1Html: (login) =>
      `Für das Konto <strong style="color: #00f0ff;">${login}</strong> wurde eine Zurücksetzung des Passworts angefordert.`,
    p2Html: `Klicke unten auf den Button, um ein neues sicheres Passwort festzulegen. Dieser einmalige Link ist <strong>1 Stunde</strong> gültig.`,
    preheader: (login) => `Passwort zurücksetzen für das Konto ${login}`,
    ctaWeb: "Passwort zurücksetzen",
    ctaMobile: "In der App zurücksetzen",
    securityNote:
      "Wenn du diese Anfrage nicht gestellt hast, kannst du diese E-Mail ignorieren. Dein aktuelles Passwort bleibt unverändert.",
    text: (login, url) =>
      `Hallo,\n\nFür das Konto ${login} wurde ein neues Passwort angefordert.\nVerwende diesen sicheren Link (1 Stunde gültig):\n${url}\n\nDas Rower Race Team`,
  },
  roomInvite: {
    duelBadge: "⚔️ 1-gegen-1-Duell",
    multiBadge: "🚣 Multiplayer-Regatta",
    duelSubject: (org) => `⚔️ Rower Race - 1v1-Duell-Einladung von ${org}`,
    multiSubject: (title, org) => `🚣 Rower Race - Einladung zu "${title}" von ${org}`,
    duelPreheader: (org, title, dist) => `${org} fordert dich zu einem 1v1-Duell in ${title} (${dist}m) heraus`,
    multiPreheader: (org, title, dist) => `${org} lädt dich zum privaten Raum ${title} (${dist}m) ein`,
    ctaWebDuel: "Duell bestätigen",
    ctaWebMulti: "Raum öffnen",
    ctaMobileDuel: "Duell in der App öffnen",
    ctaMobileMulti: "In der App beitreten",
    securityNote: (url) => `Dieser Raum ist privat und geschützt. Dein direkter Zugangslink: ${url}`,
    greetingHtml: (org) => `Hallo,<br><span style="color: #00f0ff;">${org}</span> lädt dich zum Rudern ein!`,
    duelIntroHtml: `Du wurdest zu einem direkten 1-gegen-1-Duell auf <strong>Rower Race</strong> herausgefordert.`,
    multiIntroHtml: `Du bist eingeladen, an einer privaten Multiplayer-Regatta auf <strong>Rower Race</strong> teilzunehmen.`,
    raceNameLabel: "Rennname:",
    distanceLabel: "Offizielle Distanz:",
    metersUnit: "Meter",
    webCodeLabel: "Web-Raumcode",
    garminCodeLabel: "Garmin-Uhr-PIN",
    schedHeader: "⏰ Geplanter Start",
    calGoogleLabel: "📅 Google Kalender",
    calOutlookLabel: "📅 Outlook / Office 365",
    icsNoteHtml: "📎 Eine <strong>.ics</strong>-Kalenderdatei ist dieser E-Mail angehängt.",
    schedTextLine: (date) => `\n⏰ Geplanter Start: ${date}\n`,
    mobileOptionHtml: (isDuel, url) =>
      `📱 <strong>Über Smartphone, Computer oder Tablet teilnehmen:</strong> Klicke unten, um die Raumdetails anzuzeigen ${isDuel ? "und das Duell zu bestätigen" : ""}: <a href="${url}" style="color: #00f0ff; text-decoration: underline;">${url}</a>.`,
    text: (p) =>
      `Hallo,\n\n${p.org} lädt dich zu einem vernetzten Rennen auf Rower Race ein!\n\nRennen: ${p.title}\nDistanz: ${p.dist}m\n${p.schedText}\nDirekter Link: ${p.url}\nWeb-Raumcode: ${p.code}\nGarmin-Uhr-PIN: ${p.pin}\n\n${p.guideText}\n\nSportliche Grüße,\nDas Rower Race Team`,
  },
  subConfirm: {
    subject: (plan) => `🚣 Rower Race - Bestätigung deines Abonnements: ${plan}`,
    badge: "✓ Abonnement aktiv",
    heading: (name) => `Herzlichen Glückwunsch <span style="color: #00f0ff;">${name}</span>!`,
    introHtml: (plan, price) =>
      `Wir bestätigen die sofortige Aktivierung deines Abonnements <strong>${plan}</strong> (${price}).`,
    perksTitle: "Deine freigeschalteten Vorteile:",
    perksProHtml: `
      <li style="margin-bottom: 8px;"><strong>Private Räume bis 10 Athleten</strong> und <strong>10.000 m (10 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Bis zu 5 virtuelle Trainings-Bots</strong> mit erweitertem Pacing.</li>
      <li style="margin-bottom: 8px;"><strong>Unbegrenzter Verlauf &amp; Statistiken</strong> inkl. Datenexport.</li>
      <li style="margin-bottom: 8px;"><strong>Geplante Startzeiten</strong> und bevorzugter Zugang zu Neuheiten.</li>
    `,
    perksStdHtml: `
      <li style="margin-bottom: 8px;"><strong>Private Räume bis 5 Athleten</strong> und <strong>5.000 m (5 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Bis zu 3 konfigurierbare Trainings-Bots</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Unbegrenzter Rennverlauf und Analysen</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Sofortiger oder geplanter Rennstart</strong>.</li>
    `,
    billingNextHtml: (date) =>
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Deine nächste monatliche Verlängerung erfolgt am <strong>${date}</strong>.</p>`,
    billingRecurringHtml:
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Monatlich verlängerbares Abonnement ohne Mindestlaufzeit.</p>`,
    manageHtml:
      "Du kannst deine Zahlungsdaten oder Kündigung jederzeit in „Mein Konto“ oder im sicheren Stripe-Kundenportal verwalten.",
    preheader: (plan) => `Dein ${plan}-Abonnement ist auf Rower Race aktiv!`,
    ctaWeb: "Plattform öffnen",
    ctaMobile: "In der App öffnen",
    securityNote: "Zahlung sicher verarbeitet über Stripe Payments (PCI-DSS Level 1 zertifiziert).",
    text: (name, plan, price, url) =>
      `Hallo ${name},\n\nDein Abonnement ${plan} (${price}) ist jetzt auf Rower Race aktiv!\n\nZu deinen Vorteilen: ${url}\n\nSportliche Grüße,\nDas Rower Race Team`,
  },
  subCancel: {
    subject: "Rower Race - Bestätigung deiner Abonnement-Kündigung",
    badge: "ℹ️ Abonnement gekündigt",
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) =>
      `Wir bestätigen die Kündigung deines Abonnements <strong>${plan}</strong> bei Rower Race.`,
    dateEffectiveHtml: (date) =>
      `<p style="margin-bottom: 16px;">Deine Kündigung wird am <strong>${date}</strong> zum Ende deines bezahlten Zeitraums wirksam.</p>`,
    dateImmediateHtml:
      `<p style="margin-bottom: 16px;">Deine Kündigung wurde verarbeitet und es erfolgen keine weiteren Abbuchungen.</p>`,
    changesTitle: "Was sich für dein Konto ändert:",
    change1Html:
      `<strong>Dein Konto bleibt aktiv:</strong> Zugangsdaten und Garmin-Kopplung bleiben erhalten.`,
    change2Html:
      `<strong>Automatischer Wechsel zum kostenlosen Tarif:</strong> du hast weiterhin Zugang zu öffentlichen Rennen und den letzten 10 Tagen Statistiken.`,
    change3Html:
      `<strong>Keine Bindung:</strong> du kannst jederzeit erneut abonnieren.`,
    preheader: (plan) => `Deine Kündigung für ${plan} wurde bestätigt.`,
    ctaWeb: "Zu meinem Konto",
    ctaMobile: "Mein Konto in der App öffnen",
    securityNote: "Dein wiederkehrendes Stripe-Abonnement wurde beendet. Es erfolgen keine weiteren Abbuchungen.",
    text: (name, plan, url) =>
      `Hallo ${name},\n\nWir bestätigen die Kündigung deines Abonnements ${plan}.\nDein Konto bleibt im kostenlosen Tarif aktiv, ohne weitere Abbuchungen.\n\nMein Konto: ${url}\n\nSportliche Grüße,\nDas Rower Race Team`,
  },
  accountClosure: {
    subject: "Rower Race - Bestätigung der endgültigen Kontolöschung",
    badge: "✕ Konto geschlossen",
    greeting: (name) => `Auf Wiedersehen <span style="color: #00f0ff;">${name}</span>,`,
    introHtml:
      `Wir bestätigen die endgültige Löschung deines <strong>Rower Race</strong>-Kontos sowie aller zugehörigen Daten gemäß Art. 17 DSGVO (Recht auf Löschung).`,
    bullet1Html:
      `<strong>Abonnements beendet:</strong> alle laufenden Abonnements wurden sofort gekündigt.`,
    bullet2Html:
      `<strong>Datenlöschung:</strong> Rennverlauf, Telemetrie, Garmin-Kopplungen und Zugangsdaten wurden unwiderruflich entfernt.`,
    farewellHtml:
      "Vielen Dank, dass du mit unserer Community gerudert bist. Du kannst jederzeit ein neues Konto erstellen.",
    preheader: "Dein Rower Race Konto und deine Daten wurden endgültig gelöscht.",
    securityNote: "DSGVO Art. 17 konform. Diese Aktion ist unwiderruflich.",
    text: (name) =>
      `Hallo ${name},\n\nWir bestätigen die endgültige Löschung deines Rower Race Kontos und deiner Daten (DSGVO Art. 17).\nAlle Abonnements wurden sofort beendet.\n\nDas Rower Race Team`,
  },
  duelChallenge: {
    subject: (c) => `⚔️ Rower Race - ${c} fordert dich zum 1v1-Duell heraus!`,
    badge: "⚔️ Neue 1v1-Duell-Herausforderung",
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login) =>
      `Du wurdest von <strong>${c}</strong> (<code style="color:#00f0ff;">@${login}</code>) zu einem <strong>1-gegen-1-Duell</strong> auf <strong>Rower Race</strong> herausgefordert!`,
    slotLabel: "Vorgeschlagener Zeitraum:",
    distanceLabel: "Distanz:",
    roomLabel: "Duell-Raum:",
    pinLabel: "Garmin-Uhr-PIN:",
    deadlineHtml:
      `⏱️ <strong>Antwortfrist: Du hast 72 Stunden</strong>, um das Duell anzunehmen oder abzulehnen. Danach läuft die Herausforderung automatisch ab.`,
    ctaLeadHtml: "Öffne den Duell-Raum unten, um die Herausforderung anzunehmen oder abzulehnen:",
    ctaWeb: "Duell bestätigen",
    ctaMobile: "Duell in der App öffnen",
    text: (p) =>
      `Hallo ${p.challengedName},\n\n${p.challengerName} (@${p.challengerLogin}) hat dich zum 1v1-Duell auf Rower Race herausgefordert!\n\nZeitraum: ${p.slot}\nDistanz: ${p.dist} m\n${p.code ? `Raum: ${p.code}\n` : ""}${p.pin ? `Garmin-Uhr-PIN: ${p.pin}\n` : ""}\nAntwortfrist: 72 Stunden.\n\nLink zum Duell:\n${p.url}\n\n${p.guideText}`,
  },
  duelInviteNewUser: {
    subject: (c) => `⚔️ ${c} fordert dich zu einem Duell auf Rower Race heraus!`,
    preheader: (c, d) => `Nimm die Herausforderung von ${c} über ${d}m an!`,
    calTitle: (c, d) => `⚔️ Rower Race Duell: ${c} (${d}m)`,
    calDescription: (p) =>
      `1v1-Duell-Herausforderung auf Rower Race (${p.dist}m) von ${p.challenger} (@${p.login}).${p.code ? `\nRaum: ${p.code}` : ""}${p.pin ? ` | Garmin-PIN: ${p.pin}` : ""}\nKonto erstellen & annehmen: ${p.url}`,
    calHeader: "📅 Zum Kalender hinzufügen",
    calGoogleLabel: "📅 Google Kalender",
    icsNoteHtml: "📎 Eine <strong>.ics</strong>-Kalenderdatei ist dieser E-Mail angehängt.",
    badge: "⚔️ 1v1-Duell-Herausforderung",
    headingHtml: (c) => `<span style="color: #00f0ff;">${c}</span> fordert dich heraus!`,
    introHtml: (c, login) =>
      `Dein Freund <strong>${c}</strong> (<code style="color: #00f0ff;">${login}</code>) lädt dich zu <strong>Rower Race</strong> ein, der Plattform für vernetztes Indoor-Rudern und Live-Regatten!`,
    detailsTitle: "Details des vorgeschlagenen Duells",
    distanceLabel: "Distanz:",
    slotLabel: "Vorgeschlagener Zeitraum:",
    tzLabel: "Zeitzone:",
    roomLabel: "Duell-Raum:",
    pinLabel: "Garmin-Uhr-PIN:",
    signupNoteHtml:
      "🚀 Erstelle mit einem Klick dein kostenloses Konto, um dir deinen Platz zu sichern und live zu rudern.",
    ctaText: "Konto erstellen und Duell bestätigen",
    securityNote: (to, url) => `Diese persönliche Einladung ist bestimmt für ${to}. Direkter Link: ${url}`,
    text: (p) =>
      `Hallo,\n\n${p.challenger} (${p.login}) lädt dich zu einem Duell auf Rower Race ein!\n\nDistanz: ${p.dist} m\nZeitraum: ${p.dateStr} (${p.slotTimeStr})\nZeitzone: ${p.tz}\n${p.code ? `Raum: ${p.code}\n` : ""}${p.pin ? `Garmin-Uhr-PIN: ${p.pin}\n` : ""}\nKonto erstellen:\n${p.url}${p.gCal ? `\n\nGoogle Kalender: ${p.gCal}` : ""}${p.oCal ? `\nOutlook: ${p.oCal}` : ""}\n\n${p.guideText}\n\nDas Rower Race Team`,
  },
  duelResponse: {
    subjectAccepted: (c) => `✅ Rower Race - ${c} hat dein Duell angenommen!`,
    subjectDeclined: (c) => `❌ Rower Race - ${c} hat dein Duell abgelehnt`,
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login, acc, slot, dist) =>
      `<strong>${c}</strong> (<code>${login}</code>) hat dein 1v1-Duell am <strong>${slot}</strong> (${dist}m) <strong>${acc ? "angenommen" : "abgelehnt"}</strong>.`,
    acceptedNoteHtml: (pin) =>
      `Der Zeitraum ist nun für euch beide reserviert. ${pin ? `Garmin-Uhr-PIN: <strong>${pin}</strong>.` : ""}`,
    declinedNoteHtml: "Der Zeitraum bleibt frei. Du kannst jederzeit einen anderen Spieler herausfordern.",
    ctaWeb: "Rower Race öffnen",
    ctaMobile: "In der App öffnen",
    text: (p) =>
      `Hallo ${p.challenger},\n\n${p.challenged} (${p.login}) hat dein Duell am ${p.slot} (${p.dist}m) ${p.accepted ? "angenommen" : "abgelehnt"}.`,
  },
  duelCancelled: {
    subjectForfeit: (by) => `🏆 Rower Race - Duell innerhalb von 24h abgesagt (Aufgabe durch ${by})`,
    subjectNormal: (by) => `🚫 Rower Race - Duell von ${by} abgesagt (Zeitraum frei)`,
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (by, login, slot) =>
      `<strong>${by}</strong> (<code>${login}</code>) hat das Duell am <strong>${slot}</strong> abgesagt.`,
    forfeitNoteHtml: (pts) =>
      `Da die Absage weniger als 24 Stunden vor dem Duell erfolgte, gilt sie als <strong>Aufgabe</strong>: Du gewinnst (+${pts} Punkte) und dein Zeitraum wurde freigegeben.`,
    normalNoteHtml: "Dein Zeitraum wurde wieder freigegeben.",
    ctaWeb: "Rower Race öffnen",
    ctaMobile: "In der App öffnen",
    text: (p) =>
      `Hallo ${p.recipient},\n\n${p.by} (${p.login}) hat das Duell am ${p.slot} abgesagt.${p.isForfeit ? ` Sieg durch Aufgabe (+${p.points} Punkte).` : ""}`,
  },
  trialReminder: {
    subject: (plan) => `Rower Race - Dein kostenloser Probemonat ${plan} endet bald`,
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan, date) =>
      `Dein kostenloser Probemonat für <strong>${plan}</strong> endet am <strong>${date}</strong>.`,
    detailHtml:
      `Schließe jetzt ein Abonnement ab, um alle Vorteile ohne Unterbrechung zu behalten. Andernfalls wechselt dein Konto automatisch in den kostenlosen Tarif <strong>Entdeckung</strong>.`,
    ctaWeb: "Abonnement wählen",
    ctaMobile: "Abo in der App ansehen",
    text: (name, plan, date) =>
      `Hallo ${name},\n\nDein kostenloser Probemonat ${plan} endet am ${date}. Abonniere jetzt, um deine Vorteile zu behalten.`,
  },
  trialExpired: {
    subject: (plan) => `Rower Race - Dein kostenloser Probemonat ${plan} ist beendet`,
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) => `Dein kostenloser Probemonat für <strong>${plan}</strong> ist abgelaufen.`,
    detailHtml:
      `Dein Konto befindet sich nun wieder im kostenlosen Tarif <strong>Entdeckung</strong>. Du kannst jederzeit ein Abonnement abschließen.`,
    ctaWeb: "Abonnements ansehen",
    ctaMobile: "Angebote in der App ansehen",
    text: (name, plan, url) =>
      `Hallo ${name},\n\nDein kostenloser Probemonat ${plan} ist beendet. Du kannst jederzeit ein Abonnement abschließen: ${url}`,
  },
  friendRequest: {
    subject: (req) => `Rower Race - ${req} hat dir eine Freundschaftsanfrage gesendet`,
    greeting: (rec) => `Hallo <span style="color: #00f0ff;">${rec}</span>,`,
    introHtml: (req, suffix) =>
      `<strong>${req}</strong>${suffix} möchte dich auf <strong>Rower Race</strong> als Freund hinzufügen.`,
    detailHtml:
      "Nimm die Anfrage an, um eure Freundes-Rangliste zu vergleichen und mit einem Klick Duelle zu starten.",
    ctaWeb: "Einladungen ansehen",
    ctaMobile: "Einladungen in der App ansehen",
    text: (rec, req, suffix, url) =>
      `Hallo ${rec},\n\n${req}${suffix} möchte dich auf Rower Race als Freund hinzufügen.\n\nEinladungen verwalten: ${url}`,
  },
};

const ES_COPY: EmailTranslations = {
  welcome: {
    subject: "Bienvenido a Rower Race - Tu cuenta está activa",
    greeting: (name) => `Hola <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: `¡Gracias por unirte a <strong>Rower Race</strong>! Tu cuenta ha sido creada y activada correctamente.`,
    loginLabel: "Tu identificador único de acceso:",
    garminTitle: "⌚ Vinculación con reloj Garmin Connect IQ",
    garminInstallHtml: `Instala la app <strong>Rower Race</strong> en tu reloj Garmin desde Garmin Connect IQ o en <a href="https://apps.garmin.com" style="color: #00f0ff; text-decoration: underline;">apps.garmin.com</a>.`,
    garminPinHtml: (login) =>
      `Introduce tu identificador <strong>${login}</strong> o usa el código PIN para sincronizar tu telemetría en tiempo real (vatios, cadencia, ritmo /500m, FC).`,
    perksIntro: "Disfruta desde hoy de todas las ventajas de Rower Race:",
    perk1Html: `<strong>Salas privadas:</strong> organiza regatas en directo con amigos o tu club.`,
    perk2Html: `<strong>Vinculación reloj Garmin:</strong> sincronización instantánea de tus métricas.`,
    perk3Html: `<strong>Ligas y clasificaciones:</strong> compite en divisiones semanales.`,
    preheader: (login) => `¡Bienvenido a Rower Race! Tu login único es: ${login}`,
    ctaWeb: "Abrir Rower Race",
    ctaMobile: "Abrir en la app",
    securityNote: "Guarda bien tu login, podrás usarlo para vincular tu reloj Garmin.",
    text: (name, login, url) =>
      `Hola ${name},\n\n¡Gracias por registrarte en Rower Race!\nTu login único: ${login}\n\nAccede a la plataforma: ${url}\n\nEl equipo de Rower Race`,
  },
  registrationConfirm: {
    subject: "Rower Race - Registro confirmado por tu reloj Garmin",
    heading: (login) => `¡Enhorabuena <span style="color: #00f0ff;">${login}</span>!`,
    p1: "Tu registro y la vinculación de tu reloj Garmin Connect IQ han sido verificados.",
    p2: "Tus sensores ya están conectados directamente al panel de carrera en vivo.",
    preheader: (login) => `Tu reloj Garmin está vinculado a la cuenta ${login}`,
    ctaWeb: "Iniciar una regata",
    ctaMobile: "Abrir en la app",
    text: (login, url) =>
      `¡Enhorabuena!\n\nTu registro con el login ${login} ha sido verificado desde tu reloj Garmin Connect IQ.\nAccede ahora: ${url}\n\nEl equipo de Rower Race`,
  },
  passwordReset: {
    subject: "Rower Race - Restablecimiento de contraseña",
    heading: "Restablecer contraseña",
    p1Html: (login) =>
      `Se ha solicitado restablecer la contraseña para la cuenta <strong style="color: #00f0ff;">${login}</strong>.`,
    p2Html: `Haz clic abajo para elegir una nueva contraseña segura. Este enlace de un solo uso caduca en <strong>1 hora</strong>.`,
    preheader: (login) => `Restablecimiento de contraseña para la cuenta ${login}`,
    ctaWeb: "Restablecer mi contraseña",
    ctaMobile: "Restablecer en la app",
    securityNote:
      "Si no solicitaste este cambio, puedes ignorar este correo. Tu contraseña actual no cambiará.",
    text: (login, url) =>
      `Hola,\n\nSe solicitó restablecer la contraseña para la cuenta ${login}.\nEnlace seguro (válido 1 hora):\n${url}\n\nEl equipo de Rower Race`,
  },
  roomInvite: {
    duelBadge: "⚔️ Duelo 1 vs 1",
    multiBadge: "🚣 Regata Multijugador",
    duelSubject: (org) => `⚔️ Rower Race - Invitación a Duelo 1v1 de ${org}`,
    multiSubject: (title, org) => `🚣 Rower Race - Invitación a "${title}" por ${org}`,
    duelPreheader: (org, title, dist) => `${org} te desafía a un duelo 1v1 en ${title} (${dist}m)`,
    multiPreheader: (org, title, dist) => `${org} te invita a la sala privada ${title} (${dist}m)`,
    ctaWebDuel: "Confirmar duelo",
    ctaWebMulti: "Acceder a la sala",
    ctaMobileDuel: "Abrir duelo en la app",
    ctaMobileMulti: "Unirse en la app",
    securityNote: (url) => `Esta sala es privada y segura. Tu enlace directo: ${url}`,
    greetingHtml: (org) => `Hola,<br><span style="color: #00f0ff;">${org}</span> te invita a remar!`,
    duelIntroHtml: `Has sido desafiado a un duelo 1 contra 1 en <strong>Rower Race</strong>.`,
    multiIntroHtml: `Has sido invitado a participar en una regata privada multijugador en <strong>Rower Race</strong>.`,
    raceNameLabel: "Nombre de la carrera:",
    distanceLabel: "Distancia oficial:",
    metersUnit: "metros",
    webCodeLabel: "Código Sala Web",
    garminCodeLabel: "Código Reloj Garmin",
    schedHeader: "⏰ Inicio Programado",
    calGoogleLabel: "📅 Google Calendar",
    calOutlookLabel: "📅 Outlook / Office 365",
    icsNoteHtml: "📎 Se adjunta un archivo <strong>.ics</strong> para añadir este evento a tu calendario.",
    schedTextLine: (date) => `\n⏰ Inicio programado: ${date}\n`,
    mobileOptionHtml: (isDuel, url) =>
      `📱 <strong>Participar desde tu móvil, ordenador o tablet:</strong> Haz clic abajo para ver los detalles de la sala ${isDuel ? "y confirmar el duelo" : ""}: <a href="${url}" style="color: #00f0ff; text-decoration: underline;">${url}</a>.`,
    text: (p) =>
      `Hola,\n\n${p.org} te invita a una carrera conectada en Rower Race!\n\nCarrera: ${p.title}\nDistancia: ${p.dist}m\n${p.schedText}\nEnlace directo: ${p.url}\nCódigo Sala Web: ${p.code}\nCódigo Reloj Garmin: ${p.pin}\n\n${p.guideText}\n\nEl equipo de Rower Race`,
  },
  subConfirm: {
    subject: (plan) => `🚣 Rower Race - Confirmación de tu suscripción: ${plan}`,
    badge: "✓ Suscripción Activa",
    heading: (name) => `¡Enhorabuena <span style="color: #00f0ff;">${name}</span>!`,
    introHtml: (plan, price) =>
      `Confirmamos la activación inmediata de tu suscripción <strong>${plan}</strong> (${price}).`,
    perksTitle: "Tus ventajas desbloqueadas:",
    perksProHtml: `
      <li style="margin-bottom: 8px;"><strong>Salas privadas hasta 10 deportistas</strong> y <strong>10.000 m (10 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Hasta 5 bots virtuales</strong> con ritmo avanzado.</li>
      <li style="margin-bottom: 8px;"><strong>Historial y estadísticas ilimitadas</strong> con exportación de datos.</li>
      <li style="margin-bottom: 8px;"><strong>Inicio programado</strong> y acceso prioritario a novedades.</li>
    `,
    perksStdHtml: `
      <li style="margin-bottom: 8px;"><strong>Salas privadas hasta 5 deportistas</strong> y <strong>5.000 m (5 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Hasta 3 bots virtuales configurables</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Historial y estadísticas ilimitadas</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Inicio inmediato o programado</strong>.</li>
    `,
    billingNextHtml: (date) =>
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Tu próxima renovación mensual será el <strong>${date}</strong>.</p>`,
    billingRecurringHtml:
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Suscripción mensual renovable automáticamente sin permanencia.</p>`,
    manageHtml:
      "Puedes gestionar tus datos de pago o cancelar en cualquier momento desde «Mi Cuenta» o en el portal seguro de Stripe.",
    preheader: (plan) => `¡Tu suscripción ${plan} está activa en Rower Race!`,
    ctaWeb: "Abrir plataforma",
    ctaMobile: "Abrir en la app",
    securityNote: "Pago procesado de forma segura mediante Stripe Payments (certificación PCI-DSS Nivel 1).",
    text: (name, plan, price, url) =>
      `Hola ${name},\n\nTu suscripción a ${plan} (${price}) ya está activa en Rower Race.\n\nAccede a tus ventajas: ${url}\n\nEl equipo de Rower Race`,
  },
  subCancel: {
    subject: "Rower Race - Confirmación de cancelación de suscripción",
    badge: "ℹ️ Suscripción Cancelada",
    greeting: (name) => `Hola <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) =>
      `Confirmamos la cancelación de tu suscripción <strong>${plan}</strong> en Rower Race.`,
    dateEffectiveHtml: (date) =>
      `<p style="margin-bottom: 16px;">Tu cancelación será efectiva el <strong>${date}</strong>, al finalizar el ciclo ya pagado.</p>`,
    dateImmediateHtml:
      `<p style="margin-bottom: 16px;">Tu cancelación se ha procesado y no se realizarán más cargos.</p>`,
    changesTitle: "Qué cambia en tu cuenta:",
    change1Html:
      `<strong>Tu cuenta sigue activa:</strong> tus credenciales y tu reloj Garmin se conservan.`,
    change2Html:
      `<strong>Cambio automático al plan gratuito:</strong> mantienes acceso a carreras públicas y tus últimos 10 días de estadísticas.`,
    change3Html:
      `<strong>Sin compromiso:</strong> puedes volver a suscribirte en cualquier momento.`,
    preheader: (plan) => `Se confirmó la cancelación de tu suscripción ${plan}.`,
    ctaWeb: "Ir a Mi Cuenta",
    ctaMobile: "Abrir Mi Cuenta en la app",
    securityNote: "Tu suscripción recurrente en Stripe ha finalizado. No habrá más cobros.",
    text: (name, plan, url) =>
      `Hola ${name},\n\nConfirmamos la cancelación de tu suscripción ${plan}.\nTu cuenta permanece activa en el plan gratuito sin nuevos cobros.\n\nMi Cuenta: ${url}\n\nEl equipo de Rower Race`,
  },
  accountClosure: {
    subject: "Rower Race - Confirmación de cierre definitivo de cuenta",
    badge: "✕ Cuenta Cerrada",
    greeting: (name) => `Hasta pronto <span style="color: #00f0ff;">${name}</span>,`,
    introHtml:
      `Confirmamos la eliminación definitiva de tu cuenta de <strong>Rower Race</strong> y el borrado completo de todos tus datos asociados, conforme al Art. 17 del RGPD.`,
    bullet1Html: `<strong>Suscripciones canceladas:</strong> cualquier plan activo ha sido cancelado sin cargos adicionales.`,
    bullet2Html: `<strong>Borrado de datos:</strong> tu historial, telemetría, vinculación Garmin y credenciales fueron eliminados de forma irreversible.`,
    farewellHtml: "Gracias por haber remado con nuestra comunidad. Siempre podrás crear una nueva cuenta cuando quieras.",
    preheader: "Tu cuenta Rower Race y tus datos han sido eliminados definitivamente.",
    securityNote: "Conforme al RGPD Art. 17. Esta acción es irreversible.",
    text: (name) =>
      `Hola ${name},\n\nConfirmamos la eliminación definitiva de tu cuenta Rower Race y tus datos personales (RGPD Art. 17).\n\nEl equipo de Rower Race`,
  },
  duelChallenge: {
    subject: (c) => `⚔️ Rower Race - ¡${c} te ha desafiado a un duelo 1v1!`,
    badge: "⚔️ Nuevo Desafío 1v1",
    greeting: (name) => `Hola <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login) =>
      `¡Has sido <strong>desafiado a un duelo 1 contra 1</strong> por <strong>${c}</strong> (<code style="color:#00f0ff;">@${login}</code>) en <strong>Rower Race</strong>!`,
    slotLabel: "Franja propuesta:",
    distanceLabel: "Distancia:",
    roomLabel: "Sala del duelo:",
    pinLabel: "PIN Reloj Garmin:",
    deadlineHtml:
      `⏱️ <strong>Plazo de respuesta: tienes 72 horas</strong> para aceptar o rechazar este duelo. Después caducará automáticamente.`,
    ctaLeadHtml: "Accede directamente a la sala del duelo para aceptar o rechazar el desafío:",
    ctaWeb: "Confirmar duelo",
    ctaMobile: "Abrir duelo en la app",
    text: (p) =>
      `Hola ${p.challengedName},\n\n${p.challengerName} (@${p.challengerLogin}) te desafió a un duelo 1v1 en Rower Race.\n\nFranja: ${p.slot}\nDistancia: ${p.dist} m\n${p.code ? `Sala: ${p.code}\n` : ""}${p.pin ? `PIN Garmin: ${p.pin}\n` : ""}\nPlazo: 72 horas.\n\nEnlace:\n${p.url}\n\n${p.guideText}`,
  },
  duelInviteNewUser: {
    subject: (c) => `⚔️ ¡${c} te desafía a un duelo en Rower Race!`,
    preheader: (c, d) => `¡Acepta el reto de ${c} en ${d}m!`,
    calTitle: (c, d) => `⚔️ Duelo Rower Race: ${c} (${d}m)`,
    calDescription: (p) =>
      `Desafío 1v1 en Rower Race (${p.dist}m) de ${p.challenger} (@${p.login}).${p.code ? `\nSala: ${p.code}` : ""}${p.pin ? ` | PIN Garmin: ${p.pin}` : ""}\nCrear cuenta y aceptar: ${p.url}`,
    calHeader: "📅 Añadir a tu calendario",
    calGoogleLabel: "📅 Google Calendar",
    icsNoteHtml: "📎 Se adjunta un archivo <strong>.ics</strong> para añadir este duelo a tu calendario.",
    badge: "⚔️ Desafío Duelo 1v1",
    headingHtml: (c) => `¡<span style="color: #00f0ff;">${c}</span> te ha desafiado!`,
    introHtml: (c, login) =>
      `Tu amigo <strong>${c}</strong> (<code style="color: #00f0ff;">${login}</code>) te invita a unirte a <strong>Rower Race</strong>, la plataforma de remo indoor conectado y regatas en directo.`,
    detailsTitle: "Detalles del duelo propuesto",
    distanceLabel: "Distancia:",
    slotLabel: "Franja propuesta:",
    tzLabel: "Zona horaria:",
    roomLabel: "Sala del duelo:",
    pinLabel: "PIN Reloj Garmin:",
    signupNoteHtml:
      "🚀 Crea tu cuenta gratuita en 1 clic para reservar tu plaza y competir en directo.",
    ctaText: "Crear cuenta y confirmar duelo",
    securityNote: (to, url) => `Invitación personal para ${to}. Enlace directo: ${url}`,
    text: (p) =>
      `Hola,\n\n${p.challenger} (${p.login}) te invita a un duelo en Rower Race.\n\nDistancia: ${p.dist} m\nFranja: ${p.dateStr} (${p.slotTimeStr})\nZona horaria: ${p.tz}\n${p.code ? `Sala: ${p.code}\n` : ""}${p.pin ? `PIN Garmin: ${p.pin}\n` : ""}\nCrear cuenta:\n${p.url}${p.gCal ? `\n\nGoogle Calendar: ${p.gCal}` : ""}${p.oCal ? `\nOutlook: ${p.oCal}` : ""}\n\n${p.guideText}\n\nEl equipo de Rower Race`,
  },
  duelResponse: {
    subjectAccepted: (c) => `✅ Rower Race - ¡${c} aceptó tu desafío en duelo!`,
    subjectDeclined: (c) => `❌ Rower Race - ${c} rechazó tu desafío en duelo`,
    greeting: (name) => `Hola <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login, acc, slot, dist) =>
      `<strong>${c}</strong> (<code>${login}</code>) ha <strong>${acc ? "aceptado" : "rechazado"}</strong> tu duelo 1v1 programado para <strong>${slot}</strong> (${dist}m).`,
    acceptedNoteHtml: (pin) =>
      `La franja horaria está reservada para ambos. ${pin ? `PIN reloj Garmin: <strong>${pin}</strong>.` : ""}`,
    declinedNoteHtml: "La franja queda libre. Puedes desafiar a otro jugador en cualquier momento.",
    ctaWeb: "Abrir Rower Race",
    ctaMobile: "Abrir en la app",
    text: (p) =>
      `Hola ${p.challenger},\n\n${p.challenged} (${p.login}) ${p.accepted ? "aceptó" : "rechazó"} tu duelo del ${p.slot} (${p.dist}m).`,
  },
  duelCancelled: {
    subjectForfeit: (by) => `🏆 Rower Race - Duelo cancelado en menos de 24h (Abandono de ${by})`,
    subjectNormal: (by) => `🚫 Rower Race - Duelo cancelado por ${by} (Franja liberada)`,
    greeting: (name) => `Hola <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (by, login, slot) =>
      `<strong>${by}</strong> (<code>${login}</code>) ha cancelado el duelo programado para <strong>${slot}</strong>.`,
    forfeitNoteHtml: (pts) =>
      `Al cancelarse con menos de 24 horas de antelación, cuenta como <strong>abandono</strong>: ganas el duelo (+${pts} puntos) y tu franja queda libre.`,
    normalNoteHtml: "Tu franja horaria ha quedado libre de nuevo.",
    ctaWeb: "Abrir Rower Race",
    ctaMobile: "Abrir en la app",
    text: (p) =>
      `Hola ${p.recipient},\n\n${p.by} (${p.login}) canceló el duelo del ${p.slot}.${p.isForfeit ? ` Victoria por abandono (+${p.points} puntos).` : ""}`,
  },
  trialReminder: {
    subject: (plan) => `Rower Race - Tu mes gratis de ${plan} termina pronto`,
    greeting: (name) => `Hola <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan, date) =>
      `Tu mes de prueba gratuita del plan <strong>${plan}</strong> finaliza el <strong>${date}</strong>.`,
    detailHtml:
      `Suscríbete ahora para conservar todas tus ventajas sin interrupción. De lo contrario, tu cuenta volverá automáticamente al plan gratuito <strong>Descubrimiento</strong>.`,
    ctaWeb: "Elegir una suscripción",
    ctaMobile: "Ver suscripción en la app",
    text: (name, plan, date) =>
      `Hola ${name},\n\nTu prueba gratuita de ${plan} termina el ${date}. Suscríbete para conservar tus ventajas.`,
  },
  trialExpired: {
    subject: (plan) => `Rower Race - Tu mes gratis de ${plan} ha finalizado`,
    greeting: (name) => `Hola <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) => `Tu mes de prueba gratuita del plan <strong>${plan}</strong> ha expirado.`,
    detailHtml:
      `Tu cuenta ha vuelto al plan gratuito <strong>Descubrimiento</strong>. Puedes suscribirte en cualquier momento desde tu cuenta.`,
    ctaWeb: "Ver suscripciones",
    ctaMobile: "Ver planes en la app",
    text: (name, plan, url) =>
      `Hola ${name},\n\nTu prueba gratuita de ${plan} ha finalizado. Puedes suscribirte cuando quieras en ${url}.`,
  },
  friendRequest: {
    subject: (req) => `Rower Race - ${req} te envió una solicitud de amistad`,
    greeting: (rec) => `Hola <span style="color: #00f0ff;">${rec}</span>,`,
    introHtml: (req, suffix) =>
      `<strong>${req}</strong>${suffix} quiere añadirte como amigo en <strong>Rower Race</strong>.`,
    detailHtml:
      "Acepta la solicitud para comparar vuestra clasificación de amigos y lanzar duelos en un clic.",
    ctaWeb: "Ver invitaciones",
    ctaMobile: "Ver invitaciones en la app",
    text: (rec, req, suffix, url) =>
      `Hola ${rec},\n\n${req}${suffix} quiere añadirte como amigo en Rower Race.\n\nGestionar invitaciones: ${url}`,
  },
};

const IT_COPY: EmailTranslations = {
  welcome: {
    subject: "Benvenuto su Rower Race - Il tuo account è attivo",
    greeting: (name) => `Ciao <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: `Grazie per esserti unito a <strong>Rower Race</strong>! Il tuo account è stato creato e attivato con successo.`,
    loginLabel: "Il tuo ID di accesso univoco:",
    garminTitle: "⌚ Abbinamento Orologio Garmin Connect IQ",
    garminInstallHtml: `Installa l'app <strong>Rower Race</strong> sul tuo orologio Garmin da Garmin Connect IQ o su <a href="https://apps.garmin.com" style="color: #00f0ff; text-decoration: underline;">apps.garmin.com</a>.`,
    garminPinHtml: (login) =>
      `Inserisci il tuo ID <strong>${login}</strong> o usa il codice PIN per sincronizzare la telemetria in tempo reale (Watt, cadenza, passo /500m, FC).`,
    perksIntro: "Scopri subito tutti i vantaggi di Rower Race:",
    perk1Html: `<strong>Sale private:</strong> organizza regate live con amici o il tuo club.`,
    perk2Html: `<strong>Abbinamento Garmin:</strong> sincronizzazione istantanea dei tuoi dati.`,
    perk3Html: `<strong>Leghe e classifiche:</strong> gareggia nelle divisioni settimanali.`,
    preheader: (login) => `Benvenuto su Rower Race! Il tuo login univoco è: ${login}`,
    ctaWeb: "Apri Rower Race",
    ctaMobile: "Apri nell'app",
    securityNote: "Conserva il tuo login: potrai usarlo per collegare il tuo orologio Garmin.",
    text: (name, login, url) =>
      `Ciao ${name},\n\nGrazie per la registrazione su Rower Race!\nIl tuo login: ${login}\n\nAccedi alla piattaforma: ${url}\n\nIl team Rower Race`,
  },
  registrationConfirm: {
    subject: "Rower Race - Registrazione confermata dal tuo orologio Garmin",
    heading: (login) => `Congratulazioni <span style="color: #00f0ff;">${login}</span>!`,
    p1: "La tua registrazione e l'abbinamento del tuo orologio Garmin Connect IQ sono stati verificati.",
    p2: "I tuoi sensori sono ora collegati direttamente alla dashboard live delle gare.",
    preheader: (login) => `Il tuo orologio Garmin è abbinato all'account ${login}`,
    ctaWeb: "Avvia una regata",
    ctaMobile: "Apri nell'app",
    text: (login, url) =>
      `Congratulazioni!\n\nLa registrazione con login ${login} è stata confermata dal tuo orologio Garmin.\nAccedi ora: ${url}\n\nIl team Rower Race`,
  },
  passwordReset: {
    subject: "Rower Race - Reimpostazione password",
    heading: "Reimpostazione password",
    p1Html: (login) =>
      `È stata richiesta la reimpostazione della password per l'account <strong style="color: #00f0ff;">${login}</strong>.`,
    p2Html: `Clicca qui sotto per scegliere una nuova password sicura. Questo link monouso è valido per <strong>1 ora</strong>.`,
    preheader: (login) => `Reimpostazione password per l'account ${login}`,
    ctaWeb: "Reimposta password",
    ctaMobile: "Reimposta nell'app",
    securityNote:
      "Se non hai richiesto questa operazione, puoi ignorare questa email. La tua password attuale non cambierà.",
    text: (login, url) =>
      `Ciao,\n\nÈ stata richiesta la reimpostazione della password per l'account ${login}.\nLink sicuro (valido 1 ora):\n${url}\n\nIl team Rower Race`,
  },
  roomInvite: {
    duelBadge: "⚔️ Duello 1 vs 1",
    multiBadge: "🚣 Regata Multigiocatore",
    duelSubject: (org) => `⚔️ Rower Race - Invito a un Duello 1v1 da ${org}`,
    multiSubject: (title, org) => `🚣 Rower Race - Invito a "${title}" da ${org}`,
    duelPreheader: (org, title, dist) => `${org} ti sfida a un duello 1v1 in ${title} (${dist}m)`,
    multiPreheader: (org, title, dist) => `${org} ti invita nella sala privata ${title} (${dist}m)`,
    ctaWebDuel: "Conferma duello",
    ctaWebMulti: "Accedi alla sala",
    ctaMobileDuel: "Apri duello nell'app",
    ctaMobileMulti: "Unisciti nell'app",
    securityNote: (url) => `Questa sala è privata e sicura. Link diretto: ${url}`,
    greetingHtml: (org) => `Ciao,<br><span style="color: #00f0ff;">${org}</span> ti invita a remare!`,
    duelIntroHtml: `Sei stato sfidato a un duello 1 contro 1 su <strong>Rower Race</strong>.`,
    multiIntroHtml: `Sei stato invitato a partecipare a una regata privata multigiocatore su <strong>Rower Race</strong>.`,
    raceNameLabel: "Nome gara:",
    distanceLabel: "Distanza ufficiale:",
    metersUnit: "metri",
    webCodeLabel: "Codice Sala Web",
    garminCodeLabel: "Codice Orologio Garmin",
    schedHeader: "⏰ Partenza Programmata",
    calGoogleLabel: "📅 Google Calendar",
    calOutlookLabel: "📅 Outlook / Office 365",
    icsNoteHtml: "📎 Un file calendario <strong>.ics</strong> è allegato a questa email.",
    schedTextLine: (date) => `\n⏰ Partenza programmata: ${date}\n`,
    mobileOptionHtml: (isDuel, url) =>
      `📱 <strong>Partecipa da smartphone, computer o tablet:</strong> Clicca qui sotto per vedere i dettagli della sala ${isDuel ? "e confermare il duello" : ""}: <a href="${url}" style="color: #00f0ff; text-decoration: underline;">${url}</a>.`,
    text: (p) =>
      `Ciao,\n\n${p.org} ti invita a una gara connessa su Rower Race!\n\nGara: ${p.title}\nDistanza: ${p.dist}m\n${p.schedText}\nLink diretto: ${p.url}\nCodice Sala Web: ${p.code}\nCodice Orologio Garmin: ${p.pin}\n\n${p.guideText}\n\nIl team Rower Race`,
  },
  subConfirm: {
    subject: (plan) => `🚣 Rower Race - Conferma del tuo abbonamento: ${plan}`,
    badge: "✓ Abbonamento Attivo",
    heading: (name) => `Congratulazioni <span style="color: #00f0ff;">${name}</span>!`,
    introHtml: (plan, price) =>
      `Confermiamo l'attivazione immediata del tuo piano <strong>${plan}</strong> (${price}).`,
    perksTitle: "I tuoi vantaggi sbloccati:",
    perksProHtml: `
      <li style="margin-bottom: 8px;"><strong>Sale private fino a 10 atleti</strong> e <strong>10.000 m (10 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Fino a 5 bot virtuali</strong> con regolazione avanzata del passo.</li>
      <li style="margin-bottom: 8px;"><strong>Storico e analisi statistiche illimitati</strong> con esportazione dati.</li>
      <li style="margin-bottom: 8px;"><strong>Partenze programmate</strong> e accesso prioritario alle novità.</li>
    `,
    perksStdHtml: `
      <li style="margin-bottom: 8px;"><strong>Sale private fino a 5 atleti</strong> e <strong>5.000 m (5 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Fino a 3 bot virtuali configurabili</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Storico e analisi statistiche illimitati</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Partenza immediata o programmata</strong>.</li>
    `,
    billingNextHtml: (date) =>
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Il prossimo rinnovo mensile avverrà il <strong>${date}</strong>.</p>`,
    billingRecurringHtml:
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Abbonamento mensile a rinnovo automatico senza vincoli.</p>`,
    manageHtml:
      "Puoi gestire i dati di pagamento o disdire in qualsiasi momento da «Il mio account» o dal portale sicuro Stripe.",
    preheader: (plan) => `Il tuo abbonamento ${plan} è attivo su Rower Race!`,
    ctaWeb: "Apri piattaforma",
    ctaMobile: "Apri nell'app",
    securityNote: "Pagamento elaborato in sicurezza da Stripe Payments (certificato PCI-DSS Livello 1).",
    text: (name, plan, price, url) =>
      `Ciao ${name},\n\nIl tuo abbonamento ${plan} (${price}) è ora attivo su Rower Race!\n\nAccedi subito ai vantaggi: ${url}\n\nIl team Rower Race`,
  },
  subCancel: {
    subject: "Rower Race - Conferma di disdetta dell'abbonamento",
    badge: "ℹ️ Abbonamento Disdetto",
    greeting: (name) => `Ciao <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) =>
      `Confermiamo la disdetta del tuo abbonamento <strong>${plan}</strong> su Rower Race.`,
    dateEffectiveHtml: (date) =>
      `<p style="margin-bottom: 16px;">La disdetta avrà effetto dal <strong>${date}</strong>, al termine del ciclo già pagato.</p>`,
    dateImmediateHtml:
      `<p style="margin-bottom: 16px;">La disdetta è stata registrata e non verranno effettuati ulteriori addebiti.</p>`,
    changesTitle: "Cosa cambia per il tuo account:",
    change1Html:
      `<strong>Il tuo account resta attivo:</strong> credenziali e abbinamento Garmin sono preservati.`,
    change2Html:
      `<strong>Passaggio automatico al piano gratuito:</strong> mantieni l'accesso alle gare pubbliche e agli ultimi 10 giorni di statistiche.`,
    change3Html:
      `<strong>Nessun vincolo:</strong> puoi riabbonarti in qualsiasi momento.`,
    preheader: (plan) => `La disdetta del tuo abbonamento ${plan} è confermata.`,
    ctaWeb: "Vai al mio account",
    ctaMobile: "Apri account nell'app",
    securityNote: "Il tuo abbonamento ricorrente Stripe è terminato. Nessun altro addebito sarà effettuato.",
    text: (name, plan, url) =>
      `Ciao ${name},\n\nConfermiamo la disdetta del tuo abbonamento ${plan}.\nIl tuo account rimane attivo nel piano gratuito senza ulteriori addebiti.\n\nAccount: ${url}\n\nIl team Rower Race`,
  },
  accountClosure: {
    subject: "Rower Race - Conferma di chiusura definitiva dell'account",
    badge: "✕ Account Chiuso",
    greeting: (name) => `Arrivederci <span style="color: #00f0ff;">${name}</span>,`,
    introHtml:
      `Confermiamo l'eliminazione definitiva del tuo account <strong>Rower Race</strong> e la cancellazione di tutti i dati associati ai sensi dell'Art. 17 GDPR.`,
    bullet1Html: `<strong>Abbonamenti terminati:</strong> eventuali piani ricorrenti sono stati annullati immediatamente.`,
    bullet2Html: `<strong>Eliminazione dati:</strong> storico gare, telemetria, abbinamenti Garmin e credenziali sono stati eliminati irreversibilmente.`,
    farewellHtml: "Grazie per aver remato con la nostra community. Potrai sempre creare un nuovo account in futuro.",
    preheader: "Il tuo account Rower Race e i tuoi dati sono stati eliminati definitivamente.",
    securityNote: "Conforme al GDPR Art. 17. Questa azione è irreversibile.",
    text: (name) =>
      `Ciao ${name},\n\nConfermiamo l'eliminazione definitiva del tuo account Rower Race e dei tuoi dati (GDPR Art. 17).\n\nIl team Rower Race`,
  },
  duelChallenge: {
    subject: (c) => `⚔️ Rower Race - ${c} ti ha sfidato a un duello 1v1!`,
    badge: "⚔️ Nuova Sfida 1v1",
    greeting: (name) => `Ciao <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login) =>
      `Sei stato <strong>sfidato a un duello 1 contro 1</strong> da <strong>${c}</strong> (<code style="color:#00f0ff;">@${login}</code>) su <strong>Rower Race</strong>!`,
    slotLabel: "Fascia proposta:",
    distanceLabel: "Distanza:",
    roomLabel: "Sala del duello:",
    pinLabel: "PIN Orologio Garmin:",
    deadlineHtml:
      `⏱️ <strong>Tempo per rispondere: hai 72 ore</strong> per accettare o rifiutare questo duello. Dopo scadrà automaticamente.`,
    ctaLeadHtml: "Vai alla sala del duello qui sotto per accettare o rifiutare la sfida:",
    ctaWeb: "Conferma duello",
    ctaMobile: "Apri duello nell'app",
    text: (p) =>
      `Ciao ${p.challengedName},\n\n${p.challengerName} (@${p.challengerLogin}) ti ha sfidato a un duello 1v1 su Rower Race!\n\nFascia: ${p.slot}\nDistanza: ${p.dist} m\n${p.code ? `Sala: ${p.code}\n` : ""}${p.pin ? `PIN Garmin: ${p.pin}\n` : ""}\nScadenza: 72 ore.\n\nLink:\n${p.url}\n\n${p.guideText}`,
  },
  duelInviteNewUser: {
    subject: (c) => `⚔️ ${c} ti sfida a un duello su Rower Race!`,
    preheader: (c, d) => `Accetta la sfida di ${c} sui ${d}m!`,
    calTitle: (c, d) => `⚔️ Duello Rower Race: ${c} (${d}m)`,
    calDescription: (p) =>
      `Sfida 1v1 su Rower Race (${p.dist}m) da ${p.challenger} (@${p.login}).${p.code ? `\nSala: ${p.code}` : ""}${p.pin ? ` | PIN Garmin: ${p.pin}` : ""}\nCrea account e accetta: ${p.url}`,
    calHeader: "📅 Aggiungi al calendario",
    calGoogleLabel: "📅 Google Calendar",
    icsNoteHtml: "📎 Un file <strong>.ics</strong> è allegato per aggiungere questo duello al tuo calendario.",
    badge: "⚔️ Sfida Duello 1v1",
    headingHtml: (c) => `<span style="color: #00f0ff;">${c}</span> ti ha sfidato!`,
    introHtml: (c, login) =>
      `Il tuo amico <strong>${c}</strong> (<code style="color: #00f0ff;">${login}</code>) ti invita su <strong>Rower Race</strong>, la piattaforma di canottaggio indoor connesso e regate live!`,
    detailsTitle: "Dettagli del duello proposto",
    distanceLabel: "Distanza:",
    slotLabel: "Fascia proposta:",
    tzLabel: "Fuso orario:",
    roomLabel: "Sala del duello:",
    pinLabel: "PIN Orologio Garmin:",
    signupNoteHtml:
      "🚀 Crea il tuo account gratuito in 1 clic per bloccare il posto e sfidare il tuo amico in diretta.",
    ctaText: "Crea account e conferma duello",
    securityNote: (to, url) => `Invito personale per ${to}. Link diretto: ${url}`,
    text: (p) =>
      `Ciao,\n\n${p.challenger} (${p.login}) ti invita a un duello su Rower Race!\n\nDistanza: ${p.dist} m\nFascia: ${p.dateStr} (${p.slotTimeStr})\nFuso orario: ${p.tz}\n${p.code ? `Sala: ${p.code}\n` : ""}${p.pin ? `PIN Garmin: ${p.pin}\n` : ""}\nCrea account:\n${p.url}${p.gCal ? `\n\nGoogle Calendar: ${p.gCal}` : ""}${p.oCal ? `\nOutlook: ${p.oCal}` : ""}\n\n${p.guideText}\n\nIl team Rower Race`,
  },
  duelResponse: {
    subjectAccepted: (c) => `✅ Rower Race - ${c} ha accettato la tua sfida!`,
    subjectDeclined: (c) => `❌ Rower Race - ${c} ha rifiutato la tua sfida`,
    greeting: (name) => `Ciao <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login, acc, slot, dist) =>
      `<strong>${c}</strong> (<code>${login}</code>) ha <strong>${acc ? "accettato" : "rifiutato"}</strong> la tua sfida 1v1 prevista per <strong>${slot}</strong> (${dist}m).`,
    acceptedNoteHtml: (pin) =>
      `La fascia oraria è ora bloccata per entrambi. ${pin ? `PIN orologio Garmin: <strong>${pin}</strong>.` : ""}`,
    declinedNoteHtml: "La fascia resta libera. Puoi sfidare un altro giocatore in qualsiasi momento.",
    ctaWeb: "Apri Rower Race",
    ctaMobile: "Apri nell'app",
    text: (p) =>
      `Ciao ${p.challenger},\n\n${p.challenged} (${p.login}) ha ${p.accepted ? "accettato" : "rifiutato"} il tuo duello del ${p.slot} (${p.dist}m).`,
  },
  duelCancelled: {
    subjectForfeit: (by) => `🏆 Rower Race - Duello annullato entro 24h (Forfait di ${by})`,
    subjectNormal: (by) => `🚫 Rower Race - Duello annullato da ${by} (Fascia liberata)`,
    greeting: (name) => `Ciao <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (by, login, slot) =>
      `<strong>${by}</strong> (<code>${login}</code>) ha annullato il duello previsto per <strong>${slot}</strong>.`,
    forfeitNoteHtml: (pts) =>
      `Poiché l'annullamento è avvenuto a meno di 24 ore dal duello, vale come <strong>forfait</strong>: vinci (+${pts} punti) e la fascia è stata liberata.`,
    normalNoteHtml: "La tua fascia oraria è di nuovo libera.",
    ctaWeb: "Apri Rower Race",
    ctaMobile: "Apri nell'app",
    text: (p) =>
      `Ciao ${p.recipient},\n\n${p.by} (${p.login}) ha annullato il duello del ${p.slot}.${p.isForfeit ? ` Vittoria per forfait (+${p.points} punti).` : ""}`,
  },
  trialReminder: {
    subject: (plan) => `Rower Race - Il tuo mese gratuito ${plan} sta per scadere`,
    greeting: (name) => `Ciao <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan, date) =>
      `Il tuo mese di prova gratuita per il piano <strong>${plan}</strong> termina il <strong>${date}</strong>.`,
    detailHtml:
      `Abbonati ora per mantenere tutti i vantaggi senza interruzioni. Altrimenti il tuo account tornerà automaticamente al piano gratuito <strong>Scoperta</strong>.`,
    ctaWeb: "Scegli un abbonamento",
    ctaMobile: "Vedi abbonamento nell'app",
    text: (name, plan, date) =>
      `Ciao ${name},\n\nLa prova gratuita di ${plan} termina il ${date}. Abbonati ora per mantenere i tuoi vantaggi.`,
  },
  trialExpired: {
    subject: (plan) => `Rower Race - Il tuo mese gratuito ${plan} è terminato`,
    greeting: (name) => `Ciao <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) => `Il tuo mese di prova gratuita per il piano <strong>${plan}</strong> è scaduto.`,
    detailHtml:
      `Il tuo account è tornato al piano gratuito <strong>Scoperta</strong>. Puoi abbonarti in qualsiasi momento dal tuo account.`,
    ctaWeb: "Vedi abbonamenti",
    ctaMobile: "Vedi piani nell'app",
    text: (name, plan, url) =>
      `Ciao ${name},\n\nLa prova gratuita di ${plan} è terminata. Puoi abbonarti in qualsiasi momento su ${url}.`,
  },
  friendRequest: {
    subject: (req) => `Rower Race - ${req} ti ha inviato una richiesta di amicizia`,
    greeting: (rec) => `Ciao <span style="color: #00f0ff;">${rec}</span>,`,
    introHtml: (req, suffix) =>
      `<strong>${req}</strong>${suffix} vuole aggiungerti agli amici su <strong>Rower Race</strong>.`,
    detailHtml:
      "Accetta la richiesta per confrontare la classifica tra amici e lanciare duelli in un clic.",
    ctaWeb: "Vedi inviti",
    ctaMobile: "Vedi inviti nell'app",
    text: (rec, req, suffix, url) =>
      `Ciao ${rec},\n\n${req}${suffix} vuole aggiungerti agli amici su Rower Race.\n\nGestisci inviti: ${url}`,
  },
};

const PT_COPY: EmailTranslations = {
  welcome: {
    subject: "Bem-vindo ao Rower Race - A sua conta está ativa",
    greeting: (name) => `Olá <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: `Obrigado por se juntar ao <strong>Rower Race</strong>! A sua conta foi criada e ativada com sucesso.`,
    loginLabel: "O seu identificador único de acesso:",
    garminTitle: "⌚ Emparelhamento com Relógio Garmin Connect IQ",
    garminInstallHtml: `Instale a app <strong>Rower Race</strong> no seu relógio Garmin a partir da Garmin Connect IQ ou em <a href="https://apps.garmin.com" style="color: #00f0ff; text-decoration: underline;">apps.garmin.com</a>.`,
    garminPinHtml: (login) =>
      `Introduza o seu login <strong>${login}</strong> ou utilize o código PIN para sincronizar a telemetria em tempo real (Watts, cadência, ritmo /500m, FC).`,
    perksIntro: "Aproveite desde já todas as funcionalidades do Rower Race:",
    perk1Html: `<strong>Salas privadas:</strong> organize regatas em direto com amigos ou com o seu clube.`,
    perk2Html: `<strong>Relógio Garmin:</strong> sincronização instantânea dos seus dados de remo.`,
    perk3Html: `<strong>Ligas e classificações:</strong> compita em divisões semanais.`,
    preheader: (login) => `Bem-vindo ao Rower Race! O seu login único é: ${login}`,
    ctaWeb: "Abrir Rower Race",
    ctaMobile: "Abrir na app",
    securityNote: "Guarde o seu login em segurança para ligar a app do seu relógio Garmin.",
    text: (name, login, url) =>
      `Olá ${name},\n\nObrigado por se registar no Rower Race!\nO seu login único: ${login}\n\nAceder à plataforma: ${url}\n\nA equipa Rower Race`,
  },
  registrationConfirm: {
    subject: "Rower Race - Registo confirmado pelo seu relógio Garmin",
    heading: (login) => `Parabéns <span style="color: #00f0ff;">${login}</span>!`,
    p1: "O seu registo e o emparelhamento do seu relógio Garmin Connect IQ foram validados.",
    p2: "Os seus sensores estão agora ligados diretamente ao painel de corrida em direto.",
    preheader: (login) => `O seu relógio Garmin está ligado à conta ${login}`,
    ctaWeb: "Iniciar uma regata",
    ctaMobile: "Abrir na app",
    text: (login, url) =>
      `Parabéns!\n\nO registo com o login ${login} foi validado pelo seu relógio Garmin Connect IQ.\nAceda agora: ${url}\n\nA equipa Rower Race`,
  },
  passwordReset: {
    subject: "Rower Race - Redefinição de palavra-passe",
    heading: "Redefinir palavra-passe",
    p1Html: (login) =>
      `Foi feito um pedido de redefinição de palavra-passe para a conta <strong style="color: #00f0ff;">${login}</strong>.`,
    p2Html: `Clique no botão abaixo para definir uma nova palavra-passe segura. Esta ligação única é válida por <strong>1 hora</strong>.`,
    preheader: (login) => `Redefinição de palavra-passe para a conta ${login}`,
    ctaWeb: "Redefinir palavra-passe",
    ctaMobile: "Redefinir na app",
    securityNote:
      "Se não solicitou esta alteração, pode ignorar este e-mail. A sua palavra-passe atual permanece inalterada.",
    text: (login, url) =>
      `Olá,\n\nFoi solicitada a redefinição da palavra-passe para a conta ${login}.\nLigação segura (válida por 1 hora):\n${url}\n\nA equipa Rower Race`,
  },
  roomInvite: {
    duelBadge: "⚔️ Duelo 1 vs 1",
    multiBadge: "🚣 Regata Multijogador",
    duelSubject: (org) => `⚔️ Rower Race - Convite para Duelo 1v1 de ${org}`,
    multiSubject: (title, org) => `🚣 Rower Race - Convite para "${title}" por ${org}`,
    duelPreheader: (org, title, dist) => `${org} desafia-o para um duelo 1v1 em ${title} (${dist}m)`,
    multiPreheader: (org, title, dist) => `${org} convida-o para a sala privada ${title} (${dist}m)`,
    ctaWebDuel: "Confirmar duelo",
    ctaWebMulti: "Aceder à sala",
    ctaMobileDuel: "Abrir duelo na app",
    ctaMobileMulti: "Entrar na app",
    securityNote: (url) => `Esta sala é privada e segura. A sua ligação direta: ${url}`,
    greetingHtml: (org) => `Olá,<br><span style="color: #00f0ff;">${org}</span> convida-o a remar!`,
    duelIntroHtml: `Foi desafiado para um duelo 1 contra 1 no <strong>Rower Race</strong>.`,
    multiIntroHtml: `Foi convidado a participar numa regata privada multijogador no <strong>Rower Race</strong>.`,
    raceNameLabel: "Nome da corrida:",
    distanceLabel: "Distância oficial:",
    metersUnit: "metros",
    webCodeLabel: "Código Sala Web",
    garminCodeLabel: "Código Relógio Garmin",
    schedHeader: "⏰ Partida Programada",
    calGoogleLabel: "📅 Google Calendar",
    calOutlookLabel: "📅 Outlook / Office 365",
    icsNoteHtml: "📎 Um ficheiro de calendário <strong>.ics</strong> segue em anexo.",
    schedTextLine: (date) => `\n⏰ Partida programada: ${date}\n`,
    mobileOptionHtml: (isDuel, url) =>
      `📱 <strong>Participar no telemóvel, computador ou tablet:</strong> Clique abaixo para ver os detalhes da sala ${isDuel ? "e confirmar o duelo" : ""}: <a href="${url}" style="color: #00f0ff; text-decoration: underline;">${url}</a>.`,
    text: (p) =>
      `Olá,\n\n${p.org} convida-o para uma corrida conectada no Rower Race!\n\nCorrida: ${p.title}\nDistância: ${p.dist}m\n${p.schedText}\nLigação direta: ${p.url}\nCódigo Sala Web: ${p.code}\nCódigo Relógio Garmin: ${p.pin}\n\n${p.guideText}\n\nA equipa Rower Race`,
  },
  subConfirm: {
    subject: (plan) => `🚣 Rower Race - Confirmação da sua subscrição: ${plan}`,
    badge: "✓ Subscrição Ativa",
    heading: (name) => `Parabéns <span style="color: #00f0ff;">${name}</span>!`,
    introHtml: (plan, price) =>
      `Confirmamos a ativação imediata do seu plano <strong>${plan}</strong> (${price}).`,
    perksTitle: "As suas vantagens desbloqueadas:",
    perksProHtml: `
      <li style="margin-bottom: 8px;"><strong>Salas privadas até 10 atletas</strong> e <strong>10.000 m (10 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Até 5 bots virtuais</strong> com controlo avançado de ritmo.</li>
      <li style="margin-bottom: 8px;"><strong>Histórico e estatísticas ilimitados</strong> com exportação de dados.</li>
      <li style="margin-bottom: 8px;"><strong>Partidas programadas</strong> e acesso prioritário a novidades.</li>
    `,
    perksStdHtml: `
      <li style="margin-bottom: 8px;"><strong>Salas privadas até 5 atletas</strong> e <strong>5.000 m (5 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Até 3 bots virtuais configuráveis</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Histórico e estatísticas ilimitados</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Partida imediata ou programada</strong>.</li>
    `,
    billingNextHtml: (date) =>
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">A sua próxima renovação mensal será a <strong>${date}</strong>.</p>`,
    billingRecurringHtml:
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Subscrição mensal renovável automaticamente sem fidelização.</p>`,
    manageHtml:
      "Pode gerir os dados de pagamento ou cancelar a qualquer momento em «A Minha Conta» ou no portal seguro Stripe.",
    preheader: (plan) => `A sua subscrição ${plan} está ativa no Rower Race!`,
    ctaWeb: "Abrir plataforma",
    ctaMobile: "Abrir na app",
    securityNote: "Pagamento processado em segurança via Stripe Payments (certificado PCI-DSS Nível 1).",
    text: (name, plan, price, url) =>
      `Olá ${name},\n\nA sua subscrição ${plan} (${price}) está ativa no Rower Race!\n\nAceda às suas vantagens: ${url}\n\nA equipa Rower Race`,
  },
  subCancel: {
    subject: "Rower Race - Confirmação de cancelamento da subscrição",
    badge: "ℹ️ Subscrição Cancelada",
    greeting: (name) => `Olá <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) =>
      `Confirmamos o cancelamento da sua subscrição <strong>${plan}</strong> no Rower Race.`,
    dateEffectiveHtml: (date) =>
      `<p style="margin-bottom: 16px;">O cancelamento produzirá efeitos a <strong>${date}</strong>, no final do ciclo já pago.</p>`,
    dateImmediateHtml:
      `<p style="margin-bottom: 16px;">O cancelamento foi processado e não serão efetuadas mais cobranças.</p>`,
    changesTitle: "O que muda na sua conta:",
    change1Html:
      `<strong>A sua conta permanece ativa:</strong> credenciais e emparelhamento Garmin mantêm-se ativos.`,
    change2Html:
      `<strong>Mudança automática para o plano gratuito:</strong> mantém acesso a corridas públicas e aos últimos 10 dias de estatísticas.`,
    change3Html:
      `<strong>Sem compromisso:</strong> pode voltar a subscrever em qualquer altura.`,
    preheader: (plan) => `O cancelamento da sua subscrição ${plan} foi confirmado.`,
    ctaWeb: "Ir para A Minha Conta",
    ctaMobile: "Abrir conta na app",
    securityNote: "A sua subscrição recorrente Stripe foi encerrada. Não haverá mais cobranças.",
    text: (name, plan, url) =>
      `Olá ${name},\n\nConfirmamos o cancelamento da sua subscrição ${plan}.\nA sua conta mantém-se ativa no plano gratuito sem novas cobranças.\n\nConta: ${url}\n\nA equipa Rower Race`,
  },
  accountClosure: {
    subject: "Rower Race - Confirmação de encerramento definitivo da conta",
    badge: "✕ Conta Encerrada",
    greeting: (name) => `Até breve <span style="color: #00f0ff;">${name}</span>,`,
    introHtml:
      `Confirmamos a eliminação definitiva da sua conta <strong>Rower Race</strong> e a remoção completa de todos os dados associados, nos termos do Art. 17.º do RGPD.`,
    bullet1Html: `<strong>Subscrições encerradas:</strong> qualquer plano recorrente foi imediatamente cancelado.`,
    bullet2Html: `<strong>Remoção de dados:</strong> histórico, telemetria, emparelhamentos Garmin e credenciais foram apagados irreversivelmente.`,
    farewellHtml: "Obrigado por remar connosco. Poderá sempre criar uma nova conta no futuro.",
    preheader: "A sua conta Rower Race e os seus dados foram eliminados definitivamente.",
    securityNote: "Em conformidade com o RGPD Art. 17.º. Esta ação é irreversível.",
    text: (name) =>
      `Olá ${name},\n\nConfirmamos a eliminação definitiva da sua conta Rower Race e dos seus dados (RGPD Art. 17.º).\n\nA equipa Rower Race`,
  },
  duelChallenge: {
    subject: (c) => `⚔️ Rower Race - ${c} desafiou-o para um duelo 1v1!`,
    badge: "⚔️ Novo Desafio 1v1",
    greeting: (name) => `Olá <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login) =>
      `Foi <strong>desafiado para um duelo 1 contra 1</strong> por <strong>${c}</strong> (<code style="color:#00f0ff;">@${login}</code>) no <strong>Rower Race</strong>!`,
    slotLabel: "Horário proposto:",
    distanceLabel: "Distância:",
    roomLabel: "Sala do duelo:",
    pinLabel: "PIN Relógio Garmin:",
    deadlineHtml:
      `⏱️ <strong>Prazo de resposta: tem 72 horas</strong> para aceitar ou recusar este duelo. Após esse prazo, expirará automaticamente.`,
    ctaLeadHtml: "Aceda diretamente à sala do duelo abaixo para aceitar ou recusar:",
    ctaWeb: "Confirmar duelo",
    ctaMobile: "Abrir duelo na app",
    text: (p) =>
      `Olá ${p.challengedName},\n\n${p.challengerName} (@${p.challengerLogin}) desafiou-o para um duelo 1v1 no Rower Race!\n\nHorário: ${p.slot}\nDistância: ${p.dist} m\n${p.code ? `Sala: ${p.code}\n` : ""}${p.pin ? `PIN Garmin: ${p.pin}\n` : ""}\nPrazo: 72 horas.\n\nLigação:\n${p.url}\n\n${p.guideText}`,
  },
  duelInviteNewUser: {
    subject: (c) => `⚔️ ${c} desafia-o para um duelo no Rower Race!`,
    preheader: (c, d) => `Aceite o desafio de ${c} nos ${d}m!`,
    calTitle: (c, d) => `⚔️ Duelo Rower Race: ${c} (${d}m)`,
    calDescription: (p) =>
      `Desafio 1v1 no Rower Race (${p.dist}m) de ${p.challenger} (@${p.login}).${p.code ? `\nSala: ${p.code}` : ""}${p.pin ? ` | PIN Garmin: ${p.pin}` : ""}\nCriar conta e aceitar: ${p.url}`,
    calHeader: "📅 Adicionar ao calendário",
    calGoogleLabel: "📅 Google Calendar",
    icsNoteHtml: "📎 Um ficheiro <strong>.ics</strong> segue em anexo para adicionar este duelo ao seu calendário.",
    badge: "⚔️ Desafio Duelo 1v1",
    headingHtml: (c) => `<span style="color: #00f0ff;">${c}</span> desafiou-o!`,
    introHtml: (c, login) =>
      `O seu amigo <strong>${c}</strong> (<code style="color: #00f0ff;">${login}</code>) convida-o a juntar-se ao <strong>Rower Race</strong>, a plataforma de remo indoor conectado e regatas ao vivo!`,
    detailsTitle: "Detalhes do duelo proposto",
    distanceLabel: "Distância:",
    slotLabel: "Horário proposto:",
    tzLabel: "Fuso horário:",
    roomLabel: "Sala do duelo:",
    pinLabel: "PIN Relógio Garmin:",
    signupNoteHtml:
      "🚀 Crie a sua conta gratuita em 1 clique para reservar o seu lugar e competir ao vivo.",
    ctaText: "Criar conta e confirmar duelo",
    securityNote: (to, url) => `Convite pessoal destinado a ${to}. Ligação direta: ${url}`,
    text: (p) =>
      `Olá,\n\n${p.challenger} (${p.login}) convida-o para um duelo no Rower Race!\n\nDistância: ${p.dist} m\nHorário: ${p.dateStr} (${p.slotTimeStr})\nFuso horário: ${p.tz}\n${p.code ? `Sala: ${p.code}\n` : ""}${p.pin ? `PIN Garmin: ${p.pin}\n` : ""}\nCriar conta:\n${p.url}${p.gCal ? `\n\nGoogle Calendar: ${p.gCal}` : ""}${p.oCal ? `\nOutlook: ${p.oCal}` : ""}\n\n${p.guideText}\n\nA equipa Rower Race`,
  },
  duelResponse: {
    subjectAccepted: (c) => `✅ Rower Race - ${c} aceitou o seu desafio!`,
    subjectDeclined: (c) => `❌ Rower Race - ${c} recusou o seu desafio`,
    greeting: (name) => `Olá <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login, acc, slot, dist) =>
      `<strong>${c}</strong> (<code>${login}</code>) <strong>${acc ? "aceitou" : "recusou"}</strong> o seu desafio 1v1 agendado para <strong>${slot}</strong> (${dist}m).`,
    acceptedNoteHtml: (pin) =>
      `O horário está agora reservado para ambos. ${pin ? `PIN relógio Garmin: <strong>${pin}</strong>.` : ""}`,
    declinedNoteHtml: "O horário permanece livre. Pode desafiar outro jogador em qualquer altura.",
    ctaWeb: "Abrir Rower Race",
    ctaMobile: "Abrir na app",
    text: (p) =>
      `Olá ${p.challenger},\n\n${p.challenged} (${p.login}) ${p.accepted ? "aceitou" : "recusou"} o seu duelo de ${p.slot} (${p.dist}m).`,
  },
  duelCancelled: {
    subjectForfeit: (by) => `🏆 Rower Race - Duelo cancelado em menos de 24h (Desistência de ${by})`,
    subjectNormal: (by) => `🚫 Rower Race - Duelo cancelado por ${by} (Horário livre)`,
    greeting: (name) => `Olá <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (by, login, slot) =>
      `<strong>${by}</strong> (<code>${login}</code>) cancelou o duelo agendado para <strong>${slot}</strong>.`,
    forfeitNoteHtml: (pts) =>
      `Como o cancelamento ocorreu a menos de 24 horas do duelo, conta como <strong>desistência</strong>: vence (+${pts} pontos) e o seu horário foi libertado.`,
    normalNoteHtml: "O seu horário foi novamente libertado.",
    ctaWeb: "Abrir Rower Race",
    ctaMobile: "Abrir na app",
    text: (p) =>
      `Olá ${p.recipient},\n\n${p.by} (${p.login}) cancelou o duelo de ${p.slot}.${p.isForfeit ? ` Vitória por desistência (+${p.points} pontos).` : ""}`,
  },
  trialReminder: {
    subject: (plan) => `Rower Race - O seu mês gratuito ${plan} termina em breve`,
    greeting: (name) => `Olá <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan, date) =>
      `O seu mês de avaliação gratuita do plano <strong>${plan}</strong> termina a <strong>${date}</strong>.`,
    detailHtml:
      `Subscreva agora para manter todas as suas vantagens sem interrupção. Caso contrário, a sua conta regressará automaticamente ao plano gratuito <strong>Descoberta</strong>.`,
    ctaWeb: "Escolher subscrição",
    ctaMobile: "Ver subscrição na app",
    text: (name, plan, date) =>
      `Olá ${name},\n\nA sua avaliação gratuita de ${plan} termina a ${date}. Subscreva para manter as suas vantagens.`,
  },
  trialExpired: {
    subject: (plan) => `Rower Race - O seu mês gratuito ${plan} terminou`,
    greeting: (name) => `Olá <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) => `O seu mês de avaliação gratuita do plano <strong>${plan}</strong> expirou.`,
    detailHtml:
      `A sua conta regressou ao plano gratuito <strong>Descoberta</strong>. Pode subscrever a qualquer momento na sua conta.`,
    ctaWeb: "Ver subscrições",
    ctaMobile: "Ver planos na app",
    text: (name, plan, url) =>
      `Olá ${name},\n\nA sua avaliação gratuita de ${plan} terminou. Pode subscrever a qualquer momento em ${url}.`,
  },
  friendRequest: {
    subject: (req) => `Rower Race - ${req} enviou-lhe um pedido de amizade`,
    greeting: (rec) => `Olá <span style="color: #00f0ff;">${rec}</span>,`,
    introHtml: (req, suffix) =>
      `<strong>${req}</strong>${suffix} quer adicioná-lo como amigo no <strong>Rower Race</strong>.`,
    detailHtml:
      "Aceite este pedido para comparar a classificação entre amigos e lançar duelos num clique.",
    ctaWeb: "Ver convites",
    ctaMobile: "Ver convites na app",
    text: (rec, req, suffix, url) =>
      `Olá ${rec},\n\n${req}${suffix} quer adicioná-lo como amigo no Rower Race.\n\nGerir convites: ${url}`,
  },
};

const NL_COPY: EmailTranslations = {
  welcome: {
    subject: "Welkom bij Rower Race - Je account is actief",
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: `Bedankt voor je aanmelding bij <strong>Rower Race</strong>! Je account is succesvol aangemaakt en geactiveerd.`,
    loginLabel: "Je unieke login-ID:",
    garminTitle: "⌚ Garmin Connect IQ-horloge koppelen",
    garminInstallHtml: `Installeer de <strong>Rower Race</strong>-app op je Garmin-horloge via Garmin Connect IQ of op <a href="https://apps.garmin.com" style="color: #00f0ff; text-decoration: underline;">apps.garmin.com</a>.`,
    garminPinHtml: (login) =>
      `Voer je unieke login-ID <strong>${login}</strong> in of gebruik de pincode-koppeling om je telemetrie in realtime te synchroniseren (watt, slagtempo, 500m-tempo, hartslag).`,
    perksIntro: "Ontdek vanaf vandaag alle functies van Rower Race:",
    perk1Html: `<strong>Privékamers:</strong> organiseer live regatta's met vrienden of je roeivereniging.`,
    perk2Html: `<strong>Garmin-horlogekoppeling:</strong> directe synchronisatie van je roeigegevens.`,
    perk3Html: `<strong>Competities &amp; ranglijsten:</strong> neem het wereldwijd op tegen andere roeiers in wekelijkse divisies.`,
    preheader: (login) => `Welkom bij Rower Race! Je unieke login is: ${login}`,
    ctaWeb: "Open Rower Race",
    ctaMobile: "Open in de app",
    securityNote: "Bewaar je login goed; je kunt deze gebruiken om je Garmin-horloge te koppelen.",
    text: (name, login, url) =>
      `Hallo ${name},\n\nBedankt voor je aanmelding bij Rower Race! Je account is klaar voor gebruik.\nJe unieke login: ${login}\n\nGarmin-horloge koppelen: Installeer de Rower Race-app op je Garmin-horloge via Garmin Connect IQ (apps.garmin.com) en gebruik je login om je gegevens te synchroniseren.\n\nOpen het platform: ${url}\n\nSportieve groeten,\nHet Rower Race-team`,
  },
  registrationConfirm: {
    subject: "Rower Race - Registratie bevestigd door je Garmin-horloge",
    heading: (login) => `Gefeliciteerd <span style="color: #00f0ff;">${login}</span>!`,
    p1: "Je registratie en de koppeling met je Garmin Connect IQ-horloge zijn bevestigd.",
    p2: "Je roeisensoren zijn nu rechtstreeks verbonden met je live racedashboard. Je kunt meteen privéregatta's organiseren.",
    preheader: (login) => `Je Garmin-horloge is gekoppeld aan account ${login}`,
    ctaWeb: "Start een regatta",
    ctaMobile: "Open in de app",
    text: (login, url) =>
      `Gefeliciteerd!\n\nJe registratie met login ${login} is bevestigd vanaf je Garmin Connect IQ-horloge.\nJe kunt nu privéregatta's organiseren op: ${url}\n\nHet Rower Race-team`,
  },
  passwordReset: {
    subject: "Rower Race - Wachtwoord opnieuw instellen",
    heading: "Wachtwoord opnieuw instellen",
    p1Html: (login) =>
      `Er is een verzoek ingediend om het wachtwoord opnieuw in te stellen voor account <strong style="color: #00f0ff;">${login}</strong>.`,
    p2Html: `Klik op de knop hieronder om een nieuw veilig wachtwoord te kiezen. Deze eenmalige link is <strong>1 uur</strong> geldig.`,
    preheader: (login) => `Wachtwoord opnieuw instellen voor account ${login}`,
    ctaWeb: "Wachtwoord opnieuw instellen",
    ctaMobile: "Opnieuw instellen in de app",
    securityNote:
      "Als je dit verzoek niet hebt ingediend, kun je deze e-mail veilig negeren. Je huidige wachtwoord blijft ongewijzigd.",
    text: (login, url) =>
      `Hallo,\n\nEr is een verzoek ingediend om het wachtwoord opnieuw in te stellen voor account ${login}.\nGebruik de volgende beveiligde link (1 uur geldig) om een nieuw wachtwoord in te stellen:\n${url}\n\nAls je dit niet hebt aangevraagd, kun je dit bericht negeren.\n\nSportieve groeten,\nHet Rower Race-team`,
  },
  roomInvite: {
    duelBadge: "⚔️ 1-tegen-1-duel",
    multiBadge: "🚣 Multiplayer-regatta",
    duelSubject: (org) => `⚔️ Rower Race - Uitnodiging voor 1v1-duel van ${org}`,
    multiSubject: (title, org) => `🚣 Rower Race - Uitnodiging voor "${title}" door ${org}`,
    duelPreheader: (org, title, dist) => `${org} daagt je uit voor een 1v1-duel in ${title} (${dist}m)`,
    multiPreheader: (org, title, dist) => `${org} nodigt je uit voor privékamer ${title} (${dist}m)`,
    ctaWebDuel: "Duel bevestigen",
    ctaWebMulti: "Naar de kamer",
    ctaMobileDuel: "Open duel in de app",
    ctaMobileMulti: "Deelnemen in de app",
    securityNote: (url) => `Deze kamer is privé en beveiligd. Je directe toegangslink: ${url}`,
    greetingHtml: (org) => `Hallo,<br><span style="color: #00f0ff;">${org}</span> nodigt je uit om te roeien!`,
    duelIntroHtml: `Je bent uitgedaagd voor een rechtstreeks 1-tegen-1-duel op <strong>Rower Race</strong>.`,
    multiIntroHtml: `Je bent uitgenodigd aan de startlijn van een privé multiplayer-regatta op <strong>Rower Race</strong>.`,
    raceNameLabel: "Naam van de race:",
    distanceLabel: "Officiële afstand:",
    metersUnit: "meter",
    webCodeLabel: "Webkamercode",
    garminCodeLabel: "Garmin-horlogecode",
    schedHeader: "⏰ Geplande start",
    calGoogleLabel: "📅 Google Agenda",
    calOutlookLabel: "📅 Outlook / Office 365",
    icsNoteHtml: "📎 Een <strong>.ics</strong>-agendabestand is bij deze e-mail gevoegd om dit evenement aan je agenda toe te voegen.",
    schedTextLine: (date) => `\n⏰ Geplande start: ${date}\n`,
    mobileOptionHtml: (isDuel, url) =>
      `📱 <strong>Deelnemen vanaf je smartphone, computer of tablet:</strong> Klik hieronder om de kamerdetails te bekijken ${isDuel ? "en het duel te bevestigen" : ""}: <a href="${url}" style="color: #00f0ff; text-decoration: underline;">${url}</a>.`,
    text: (p) =>
      `Hallo,\n\n${p.org} nodigt je uit voor een verbonden race op Rower Race!\n\nRace: ${p.title}\nAfstand: ${p.dist}m\n${p.schedText}\nDirecte link naar de kamer: ${p.url}\nWebkamercode: ${p.code}\nGarmin-horlogecode: ${p.pin}\n\n${p.guideText}\n\nSportieve groeten,\nHet Rower Race-team`,
  },
  subConfirm: {
    subject: (plan) => `🚣 Rower Race - Bevestiging van je abonnement: ${plan}`,
    badge: "✓ Abonnement actief",
    heading: (name) => `Gefeliciteerd <span style="color: #00f0ff;">${name}</span>!`,
    introHtml: (plan, price) =>
      `We bevestigen de directe activering van je <strong>${plan}</strong>-abonnement (${price}).`,
    perksTitle: "Je ontgrendelde voordelen:",
    perksProHtml: `
      <li style="margin-bottom: 8px;"><strong>Privékamers tot 10 roeiers</strong> en <strong>10.000 m (10 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Tot 5 virtuele trainingsbots</strong> met geavanceerde temporegeling.</li>
      <li style="margin-bottom: 8px;"><strong>Onbeperkte racegeschiedenis en analyses</strong> inclusief gegevensexport.</li>
      <li style="margin-bottom: 8px;"><strong>Geplande starttijden</strong> en voorrang op nieuwe functies.</li>
    `,
    perksStdHtml: `
      <li style="margin-bottom: 8px;"><strong>Privékamers tot 5 roeiers</strong> en <strong>5.000 m (5 km)</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Tot 3 instelbare virtuele bots</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Onbeperkte racegeschiedenis en analyses</strong>.</li>
      <li style="margin-bottom: 8px;"><strong>Directe of geplande racestart</strong>.</li>
    `,
    billingNextHtml: (date) =>
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Je volgende maandelijkse verlenging vindt plaats op <strong>${date}</strong>.</p>`,
    billingRecurringHtml:
      `<p style="margin-top: 16px; font-size: 13px; color: #94a3b8;">Maandelijks automatisch verlengbaar abonnement zonder verplichting.</p>`,
    manageHtml:
      `Je kunt je betaalgegevens beheren of op elk moment opzeggen via «Mijn account» of je beveiligde Stripe-klantenportaal.`,
    preheader: (plan) => `Je ${plan}-abonnement is actief op Rower Race!`,
    ctaWeb: "Open platform",
    ctaMobile: "Open in de app",
    securityNote: "Betaling veilig verwerkt via Stripe Payments (PCI-DSS Niveau 1-gecertificeerd).",
    text: (name, plan, price, url) =>
      `Hallo ${name},\n\nJe abonnement ${plan} (${price}) is nu actief op Rower Race!\n\nBekijk direct je voordelen op het platform: ${url}\n\nSportieve groeten,\nHet Rower Race-team`,
  },
  subCancel: {
    subject: "Rower Race - Bevestiging van opzegging van je abonnement",
    badge: "ℹ️ Abonnement opgezegd",
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) =>
      `We bevestigen de opzegging van je <strong>${plan}</strong>-abonnement op Rower Race.`,
    dateEffectiveHtml: (date) =>
      `<p style="margin-bottom: 16px;">Je opzegging gaat in op <strong>${date}</strong>, aan het einde van je reeds betaalde factureringsperiode.</p>`,
    dateImmediateHtml:
      `<p style="margin-bottom: 16px;">Je opzegging is verwerkt en er vinden geen verdere afschrijvingen plaats.</p>`,
    changesTitle: "Wat verandert er voor je account:",
    change1Html:
      `<strong>Je account blijft actief:</strong> je inloggegevens en Garmin-koppeling blijven behouden.`,
    change2Html:
      `<strong>Automatische overstap naar het gratis pakket:</strong> je behoudt toegang tot openbare races en je statistieken van de laatste 10 dagen.`,
    change3Html:
      `<strong>Geen verplichtingen:</strong> je kunt op elk moment opnieuw een abonnement afsluiten.`,
    preheader: (plan) => `De opzegging van je ${plan}-abonnement is bevestigd.`,
    ctaWeb: "Ga naar Mijn account",
    ctaMobile: "Open Mijn account in de app",
    securityNote: "Je terugkerende Stripe-abonnement is beëindigd. Er worden geen kosten meer in rekening gebracht.",
    text: (name, plan, url) =>
      `Hallo ${name},\n\nWe bevestigen de opzegging van je ${plan}-abonnement.\nJe account blijft actief op het gratis pakket, zonder verdere afschrijvingen.\n\nMijn account: ${url}\n\nSportieve groeten,\nHet Rower Race-team`,
  },
  accountClosure: {
    subject: "Rower Race - Bevestiging van definitieve sluiting van je account",
    badge: "✕ Account gesloten",
    greeting: (name) => `Tot ziens <span style="color: #00f0ff;">${name}</span>,`,
    introHtml:
      `We bevestigen de definitieve verwijdering van je <strong>Rower Race</strong>-gebruikersaccount en het volledig wissen van alle bijbehorende gegevens, conform artikel 17 van de AVG (Recht op gegevenswissing).`,
    bullet1Html:
      `<strong>Abonnementen beëindigd:</strong> eventuele lopende abonnementen zijn direct stopgezet zonder verdere kosten.`,
    bullet2Html:
      `<strong>Gegevens verwijderd:</strong> je racegeschiedenis, telemetrie, Garmin-horlogekoppelingen en inloggegevens zijn onomkeerbaar gewist.`,
    farewellHtml:
      "Bedankt dat je met onze community hebt geroeid. Als je in de toekomst weer mee wilt doen, kun je op elk moment een nieuw account aanmaken.",
    preheader: "Je Rower Race-account en gegevens zijn definitief verwijderd.",
    securityNote: "Conform AVG art. 17. Deze actie is onomkeerbaar.",
    text: (name) =>
      `Hallo ${name},\n\nWe bevestigen de definitieve verwijdering van je Rower Race-account en persoonlijke gegevens (AVG art. 17).\nAlle abonnementen zijn direct stopgezet zonder verdere kosten.\n\nBedankt voor het roeien met ons,\nHet Rower Race-team`,
  },
  duelChallenge: {
    subject: (c) => `⚔️ Rower Race - ${c} daagt je uit voor een 1v1-duel!`,
    badge: "⚔️ Nieuwe 1v1-dueluitdaging",
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login) =>
      `Je bent uitgedaagd voor een <strong>1-tegen-1-duel</strong> door <strong>${c}</strong> (<code style="color:#00f0ff;">@${login}</code>) op <strong>Rower Race</strong>!`,
    slotLabel: "Voorgesteld tijdslot:",
    distanceLabel: "Afstand:",
    roomLabel: "Duelkamer:",
    pinLabel: "Garmin-horlogepin:",
    deadlineHtml:
      `⏱️ <strong>Reactietermijn: je hebt 72 uur</strong> om dit duel te accepteren of te weigeren. Daarna verloopt de uitdaging automatisch.`,
    ctaLeadHtml: "Ga rechtstreeks naar de duelkamer hieronder om de uitdaging te accepteren of te weigeren:",
    ctaWeb: "Duel bevestigen",
    ctaMobile: "Open duel in de app",
    text: (p) =>
      `Hallo ${p.challengedName},\n\n${p.challengerName} (@${p.challengerLogin}) heeft je uitgedaagd voor een 1v1-duel op Rower Race!\n\nVoorgesteld tijdslot: ${p.slot}\nAfstand: ${p.dist} m\n${p.code ? `Kamer: ${p.code}\n` : ""}${p.pin ? `Garmin-horlogepin: ${p.pin}\n` : ""}\n⏱️ REACTIETERMIJN: Je hebt 72 uur om te reageren (accepteren of weigeren). Daarna verloopt de uitdaging automatisch.\n\nGa naar de duelkamer om te reageren:\n${p.url}\n\n${p.guideText}`,
  },
  duelInviteNewUser: {
    subject: (c) => `⚔️ ${c} daagt je uit voor een duel op Rower Race!`,
    preheader: (c, d) => `Ga de uitdaging van ${c} aan over ${d}m!`,
    calTitle: (c, d) => `⚔️ Rower Race-duel: ${c} (${d}m)`,
    calDescription: (p) =>
      `1v1-dueluitdaging op Rower Race (${p.dist}m) van ${p.challenger} (@${p.login}).${p.code ? `\nKamer: ${p.code}` : ""}${p.pin ? ` | Garmin-pin: ${p.pin}` : ""}\nAccount aanmaken & accepteren: ${p.url}`,
    calHeader: "📅 Toevoegen aan je agenda",
    calGoogleLabel: "📅 Google Agenda",
    icsNoteHtml: "📎 Een <strong>.ics</strong>-agendabestand is bijgevoegd om dit duel direct aan je agenda toe te voegen.",
    badge: "⚔️ 1v1-dueluitdaging",
    headingHtml: (c) => `<span style="color: #00f0ff;">${c}</span> heeft je uitgedaagd!`,
    introHtml: (c, login) =>
      `Je vriend(in) <strong>${c}</strong> (<code style="color: #00f0ff;">${login}</code>) nodigt je uit op <strong>Rower Race</strong>, het platform voor verbonden indoorroeien en live regatta's!`,
    detailsTitle: "Details van het voorgestelde duel",
    distanceLabel: "Afstand:",
    slotLabel: "Voorgesteld tijdslot:",
    tzLabel: "Tijdzone:",
    roomLabel: "Duelkamer:",
    pinLabel: "Garmin-horlogepin:",
    signupNoteHtml:
      "🚀 Maak in 1 klik je gratis account aan om je plek vast te leggen en live tegen je vriend(in) te racen.",
    ctaText: "Account aanmaken en duel bevestigen",
    securityNote: (to, url) => `Deze persoonlijke uitnodiging is bestemd voor ${to}. Directe aanmeldlink: ${url}`,
    text: (p) =>
      `Hallo,\n\nJe vriend(in) ${p.challenger} (${p.login}) nodigt je uit voor een duel op Rower Race!\n\nAfstand: ${p.dist} m\nVoorgesteld tijdslot: ${p.dateStr} (${p.slotTimeStr})\nTijdzone: ${p.tz}\n${p.code ? `Kamer: ${p.code}\n` : ""}${p.pin ? `Garmin-horlogepin: ${p.pin}\n` : ""}\nMaak je gratis account aan om mee te doen:\n${p.url}${p.gCal ? `\n\nGoogle Agenda: ${p.gCal}` : ""}${p.oCal ? `\nOutlook: ${p.oCal}` : ""}\n\n${p.guideText}\n\nHet Rower Race-team`,
  },
  duelResponse: {
    subjectAccepted: (c) => `✅ Rower Race - ${c} heeft je dueluitdaging geaccepteerd!`,
    subjectDeclined: (c) => `❌ Rower Race - ${c} heeft je dueluitdaging geweigerd`,
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (c, login, acc, slot, dist) =>
      `<strong>${c}</strong> (<code>${login}</code>) heeft je 1v1-dueluitdaging voor <strong>${slot}</strong> (${dist}m) <strong>${acc ? "geaccepteerd" : "geweigerd"}</strong>.`,
    acceptedNoteHtml: (pin) =>
      `Het tijdslot is nu voor jullie beiden gereserveerd. ${pin ? `Garmin-horlogepin: <strong>${pin}</strong>.` : ""}`,
    declinedNoteHtml: "Het tijdslot blijft vrij. Je kunt op elk moment een andere speler uitdagen.",
    ctaWeb: "Open Rower Race",
    ctaMobile: "Open in de app",
    text: (p) =>
      `Hallo ${p.challenger},\n\n${p.challenged} (${p.login}) heeft je dueluitdaging op ${p.slot} (${p.dist}m) ${p.accepted ? "geaccepteerd" : "geweigerd"}.`,
  },
  duelCancelled: {
    subjectForfeit: (by) => `🏆 Rower Race - Duel binnen 24 uur geannuleerd (Opgaaf door ${by})`,
    subjectNormal: (by) => `🚫 Rower Race - Duel geannuleerd door ${by} (Tijdslot vrijgegeven)`,
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (by, login, slot) =>
      `<strong>${by}</strong> (<code>${login}</code>) heeft het duel gepland op <strong>${slot}</strong> geannuleerd.`,
    forfeitNoteHtml: (pts) =>
      `Omdat de annulering binnen 24 uur voor het duel plaatsvond, telt dit als een <strong>reglementaire opgave</strong>: jij wint (+${pts} punten) en je tijdslot is vrijgegeven.`,
    normalNoteHtml: "Je tijdslot is weer vrijgegeven en opnieuw beschikbaar.",
    ctaWeb: "Open Rower Race",
    ctaMobile: "Open in de app",
    text: (p) =>
      `Hallo ${p.recipient},\n\n${p.by} (${p.login}) heeft het duel op ${p.slot} geannuleerd. Je tijdslot is vrijgegeven.${p.isForfeit ? ` Reglementaire winst (+${p.points} punten).` : ""}`,
  },
  trialReminder: {
    subject: (plan) => `Rower Race - Je gratis proefmaand ${plan} loopt bijna af`,
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan, date) =>
      `Je gratis proefmaand voor het <strong>${plan}</strong>-abonnement loopt af op <strong>${date}</strong>.`,
    detailHtml:
      `Sluit nu een abonnement af via Mijn account om al je voordelen zonder onderbreking te behouden. Anders schakelt je account automatisch terug naar het gratis pakket <strong>Ontdekking</strong>.`,
    ctaWeb: "Kies een abonnement",
    ctaMobile: "Bekijk abonnement in de app",
    text: (name, plan, date) =>
      `Hallo ${name},\n\nJe gratis proefmaand ${plan} eindigt op ${date}. Sluit een abonnement af om je voordelen te behouden, anders keert je account terug naar het Ontdekking-pakket.`,
  },
  trialExpired: {
    subject: (plan) => `Rower Race - Je gratis proefmaand ${plan} is afgelopen`,
    greeting: (name) => `Hallo <span style="color: #00f0ff;">${name}</span>,`,
    introHtml: (plan) => `Je gratis proefmaand voor het <strong>${plan}</strong>-abonnement is verlopen.`,
    detailHtml:
      `Je account is teruggezet naar het gratis pakket <strong>Ontdekking</strong>. Je kunt op elk moment een Competitor- of Club / Elite-abonnement afsluiten vanuit je account.`,
    ctaWeb: "Bekijk abonnementen",
    ctaMobile: "Bekijk pakketten in de app",
    text: (name, plan, url) =>
      `Hallo ${name},\n\nJe gratis proefmaand ${plan} is afgelopen. Je account staat weer op het Ontdekking-pakket. Je kunt op elk moment een abonnement afsluiten via ${url}.`,
  },
  friendRequest: {
    subject: (req) => `Rower Race - ${req} heeft je een vriendschapsverzoek gestuurd`,
    greeting: (rec) => `Hallo <span style="color: #00f0ff;">${rec}</span>,`,
    introHtml: (req, suffix) =>
      `<strong>${req}</strong>${suffix} wil je toevoegen als vriend op <strong>Rower Race</strong>.`,
    detailHtml:
      "Accepteer dit verzoek om jullie vriendenranglijst te vergelijken, onderlinge statistieken te bekijken en met één klik duels te starten.",
    ctaWeb: "Uitnodigingen bekijken",
    ctaMobile: "Bekijk uitnodigingen in de app",
    text: (rec, req, suffix, url) =>
      `Hallo ${rec},\n\n${req}${suffix} wil je toevoegen als vriend op Rower Race.\n\nBekijk en beheer je uitnodigingen: ${url}`,
  },
};

export const EMAIL_TRANSLATIONS: Record<EmailLang, EmailTranslations> = {
  fr: FR_COPY,
  en: EN_COPY,
  de: DE_COPY,
  es: ES_COPY,
  it: IT_COPY,
  pt: PT_COPY,
  nl: NL_COPY,
};

export function getEmailTranslations(lang?: string | null): {
  lang: EmailLang;
  locale: string;
  t: EmailTranslations;
} {
  const normalized = normalizeEmailLang(lang);
  return {
    lang: normalized,
    locale: EMAIL_LOCALE_BY_LANG[normalized],
    t: EMAIL_TRANSLATIONS[normalized],
  };
}
