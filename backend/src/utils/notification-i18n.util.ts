export type NotificationLang = "fr" | "en" | "de" | "es" | "it" | "pt" | "nl";

export type PushNotificationType =
  | "INVITATION_ROOM"
  | "INVITATION_DUEL"
  | "ROOM_CANCELLED"
  | "DUEL_CANCELLED"
  | "FRIEND_REQUEST"
  | "FRIEND_ACCEPTED";

export interface NotificationTemplateParams {
  hostName?: string;
  challengerName?: string;
  opponentName?: string;
  friendName?: string;
  title?: string;
  distance?: number;
}

interface NotificationMessagePair {
  title: string;
  body: string;
}

const SUPPORTED_LANGS: readonly NotificationLang[] = [
  "fr",
  "en",
  "de",
  "es",
  "it",
  "pt",
  "nl",
];

export function normalizeNotificationLang(raw?: string | null): NotificationLang {
  if (!raw) return "en";
  const prefix = String(raw).toLowerCase().trim().split(/[-_]/)[0];
  if ((SUPPORTED_LANGS as readonly string[]).includes(prefix)) {
    return prefix as NotificationLang;
  }
  return "en";
}

function interpolate(
  template: string,
  params: Record<string, string | number>
): string {
  return template.replace(/\{(\w+)\}/g, (_match, key: string) =>
    params[key] !== undefined ? String(params[key]) : `{${key}}`
  );
}

const NOTIFICATION_TEMPLATES: Record<
  NotificationLang,
  Record<PushNotificationType, NotificationMessagePair>
> = {
  fr: {
    INVITATION_ROOM: {
      title: "Invitation à un salon privé",
      body: "{hostName} vous invite dans le salon « {title} » ({distance} m).",
    },
    INVITATION_DUEL: {
      title: "Nouveau duel 1v1",
      body: "{challengerName} vous défie sur {distance} m.",
    },
    ROOM_CANCELLED: {
      title: "Salon privé annulé",
      body: "L'organisateur a annulé le salon « {title} ».",
    },
    DUEL_CANCELLED: {
      title: "Duel annulé",
      body: "{opponentName} a annulé votre duel sur {distance} m.",
    },
    FRIEND_REQUEST: {
      title: "Nouvelle demande d'ami",
      body: "{friendName} souhaite vous ajouter en ami sur RowerRace.",
    },
    FRIEND_ACCEPTED: {
      title: "Demande d'ami acceptée",
      body: "{friendName} a accepté votre demande d'ami.",
    },
  },
  en: {
    INVITATION_ROOM: {
      title: "Private room invitation",
      body: "{hostName} invited you to the room \"{title}\" ({distance} m).",
    },
    INVITATION_DUEL: {
      title: "New 1v1 duel",
      body: "{challengerName} challenged you to a {distance} m duel.",
    },
    ROOM_CANCELLED: {
      title: "Private room cancelled",
      body: "The organizer cancelled the room \"{title}\".",
    },
    DUEL_CANCELLED: {
      title: "Duel cancelled",
      body: "{opponentName} cancelled your {distance} m duel.",
    },
    FRIEND_REQUEST: {
      title: "New friend request",
      body: "{friendName} wants to add you as a friend on RowerRace.",
    },
    FRIEND_ACCEPTED: {
      title: "Friend request accepted",
      body: "{friendName} accepted your friend request.",
    },
  },
  de: {
    INVITATION_ROOM: {
      title: "Einladung in einen privaten Raum",
      body: "{hostName} hat dich in den Raum „{title}“ ({distance} m) eingeladen.",
    },
    INVITATION_DUEL: {
      title: "Neues 1v1-Duell",
      body: "{challengerName} fordert dich über {distance} m heraus.",
    },
    ROOM_CANCELLED: {
      title: "Privater Raum abgesagt",
      body: "Der Organisator hat den Raum „{title}“ abgesagt.",
    },
    DUEL_CANCELLED: {
      title: "Duell abgesagt",
      body: "{opponentName} hat euer Duell über {distance} m abgesagt.",
    },
    FRIEND_REQUEST: {
      title: "Neue Freundschaftsanfrage",
      body: "{friendName} möchte dich bei RowerRace als Freund hinzufügen.",
    },
    FRIEND_ACCEPTED: {
      title: "Freundschaftsanfrage angenommen",
      body: "{friendName} hat deine Freundschaftsanfrage angenommen.",
    },
  },
  es: {
    INVITATION_ROOM: {
      title: "Invitación a una sala privada",
      body: "{hostName} te invitó a la sala «{title}» ({distance} m).",
    },
    INVITATION_DUEL: {
      title: "Nuevo duelo 1v1",
      body: "{challengerName} te reta a un duelo de {distance} m.",
    },
    ROOM_CANCELLED: {
      title: "Sala privada cancelada",
      body: "El organizador canceló la sala «{title}».",
    },
    DUEL_CANCELLED: {
      title: "Duelo cancelado",
      body: "{opponentName} canceló tu duelo de {distance} m.",
    },
    FRIEND_REQUEST: {
      title: "Nueva solicitud de amistad",
      body: "{friendName} quiere agregarte como amigo en RowerRace.",
    },
    FRIEND_ACCEPTED: {
      title: "Solicitud de amistad aceptada",
      body: "{friendName} aceptó tu solicitud de amistad.",
    },
  },
  it: {
    INVITATION_ROOM: {
      title: "Invito a una stanza privata",
      body: "{hostName} ti ha invitato nella stanza «{title}» ({distance} m).",
    },
    INVITATION_DUEL: {
      title: "Nuovo duello 1v1",
      body: "{challengerName} ti sfida su {distance} m.",
    },
    ROOM_CANCELLED: {
      title: "Stanza privata annullata",
      body: "L'organizzatore ha annullato la stanza «{title}».",
    },
    DUEL_CANCELLED: {
      title: "Duello annullato",
      body: "{opponentName} ha annullato il tuo duello su {distance} m.",
    },
    FRIEND_REQUEST: {
      title: "Nuova richiesta di amicizia",
      body: "{friendName} vuole aggiungerti agli amici su RowerRace.",
    },
    FRIEND_ACCEPTED: {
      title: "Richiesta di amicizia accettata",
      body: "{friendName} ha accettato la tua richiesta di amicizia.",
    },
  },
  pt: {
    INVITATION_ROOM: {
      title: "Convite para sala privada",
      body: "{hostName} convidou você para a sala «{title}» ({distance} m).",
    },
    INVITATION_DUEL: {
      title: "Novo duelo 1v1",
      body: "{challengerName} desafiou você para um duelo de {distance} m.",
    },
    ROOM_CANCELLED: {
      title: "Sala privada cancelada",
      body: "O organizador cancelou a sala «{title}».",
    },
    DUEL_CANCELLED: {
      title: "Duelo cancelado",
      body: "{opponentName} cancelou o seu duelo de {distance} m.",
    },
    FRIEND_REQUEST: {
      title: "Novo pedido de amizade",
      body: "{friendName} quer adicionar você como amigo no RowerRace.",
    },
    FRIEND_ACCEPTED: {
      title: "Pedido de amizade aceito",
      body: "{friendName} aceitou seu pedido de amizade.",
    },
  },
  nl: {
    INVITATION_ROOM: {
      title: "Uitnodiging voor privékamer",
      body: "{hostName} nodigt je uit voor de kamer «{title}» ({distance} m).",
    },
    INVITATION_DUEL: {
      title: "Nieuw 1v1-duel",
      body: "{challengerName} daagt je uit voor een duel over {distance} m.",
    },
    ROOM_CANCELLED: {
      title: "Privékamer geannuleerd",
      body: "De organisator heeft de kamer «{title}» geannuleerd.",
    },
    DUEL_CANCELLED: {
      title: "Duel geannuleerd",
      body: "{opponentName} heeft jullie duel over {distance} m geannuleerd.",
    },
    FRIEND_REQUEST: {
      title: "Nieuw vriendschapsverzoek",
      body: "{friendName} wil je toevoegen als vriend op RowerRace.",
    },
    FRIEND_ACCEPTED: {
      title: "Vriendschapsverzoek geaccepteerd",
      body: "{friendName} heeft je vriendschapsverzoek geaccepteerd.",
    },
  },
};

export function renderPushNotificationText(
  type: PushNotificationType,
  lang: string | null | undefined,
  params: NotificationTemplateParams
): NotificationMessagePair {
  const normalizedLang = normalizeNotificationLang(lang);
  const template =
    NOTIFICATION_TEMPLATES[normalizedLang]?.[type] ??
    NOTIFICATION_TEMPLATES.en[type];

  const safeParams: Record<string, string | number> = {
    hostName: params.hostName?.trim() || "RowerRace",
    challengerName: params.challengerName?.trim() || "RowerRace",
    opponentName: params.opponentName?.trim() || "RowerRace",
    friendName: params.friendName?.trim() || "RowerRace",
    title: params.title?.trim() || "RowerRace",
    distance: params.distance ?? 2000,
  };

  return {
    title: interpolate(template.title, safeParams),
    body: interpolate(template.body, safeParams),
  };
}
