export type FriendRelationState =
  | 'self'
  | 'none'
  | 'pending_sent'
  | 'pending_received'
  | 'accepted';

export type FriendsLeaderboardSort = 'points' | 'winRate' | 'wins';

export interface FriendUserSummary {
  userId: string;
  name: string;
  login: string;
  country?: string;
  currentLeague: string;
  totalCareerPoints: number;
  points: number;
  totalRaces: number;
  totalWins: number;
  podiums: number;
  acceptsDuels: boolean;
  isAbsent: boolean;
  allowFriendRequests?: boolean;
}

export interface FriendListEntry extends FriendUserSummary {
  friendshipId: string;
  since: string;
}

export interface FriendRequestEntry {
  id: string;
  direction: 'received' | 'sent';
  status: 'PENDING' | 'ACCEPTED';
  user: FriendUserSummary;
  createdAt: string;
}

export interface HeadToHeadStats {
  racesTogether: number;
  wins: number;
  losses: number;
  draws: number;
  winRate: number;
}

export interface FriendsLeaderboardEntry extends FriendUserSummary {
  rank: number;
  isMe: boolean;
  headToHead: HeadToHeadStats | null;
}

export interface RelationshipStatusItem {
  userId: string;
  status: FriendRelationState;
  requestId?: string;
  allowFriendRequests?: boolean;
}

export interface FriendSearchResult {
  userId: string;
  login: string;
  name: string;
  currentLeague: string;
  country?: string;
  allowFriendRequests: boolean;
  relationshipStatus: FriendRelationState;
  requestId?: string;
  busy?: boolean;
}
