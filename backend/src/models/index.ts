import { Sequelize, DataTypes } from "sequelize";
import { BDD } from "../config";
import defineActivities, { ActivityModel } from "./activity.model";
import defineRaces, { RaceSessionModel } from "./race.model";
import defineUsers, { UserModel } from "./user.model";
import defineLoginRequests, { LoginRequestModel } from "./login-request.model";
import definePairings, { PairingModel } from "./pairing.model";
import definePublicRaceSettings, { PublicRaceSettingsModel } from "./public-race-settings.model";
import definePlatformSettings, { PlatformSettingsModel } from "./platform-settings.model";
import defineSubscriptionPlans, { SubscriptionPlanModel } from "./subscription-plan.model";
import defineDuelChallenges, { DuelChallengeModel } from "./duel-challenge.model";
import definePlanUpgradeInterests, { PlanUpgradeInterestModel } from "./plan-upgrade-interest.model";
import defineLastRaceTraces, { LastRaceTraceModel } from "./last-race-trace.model";
import defineCoachTrainingPlans, { CoachTrainingPlanModel } from "./coach-training-plan.model";
import definePushTokens, { PushDeviceTokenModel } from "./push-token.model";
import definePermanentRooms, { PermanentRoomModel } from "./permanent-room.model";
import defineFriendships, { FriendshipModel } from "./friendship.model";
import defineStravaConnections, { StravaConnectionModel } from "./strava-connection.model";
import defineAdminSentEmails, { AdminSentEmailModel } from "./admin-sent-email.model";
import defineBuoyScores, { BuoyScoreModel } from "./buoy-score.model";

const connectionUrl =
  process.env.DATABASE_URL ||
  `postgres://${BDD.user}:${BDD.password}@${BDD.host}:${BDD.port}/${BDD.bdname}`;

const isLocalHost = connectionUrl.includes("localhost") || connectionUrl.includes("127.0.0.1");
const useSsl =
  process.env.DB_SSL === "true" ||
  (process.env.DB_SSL !== "false" && !isLocalHost);

export const sequelize = new Sequelize(connectionUrl, {
  dialect: "postgres",
  protocol: "postgres",
  logging: process.env.NODE_ENV === "development" ? console.log : false,
  pool: {
    max: Math.max(5, Number(process.env.DB_POOL_MAX || 15)),
    min: 2,
    acquire: 15000,
    idle: 10000,
  },
  dialectOptions: useSsl
    ? {
        ssl: {
          require: true,
          rejectUnauthorized: false,
        },
      }
    : {},
  define: {
    timestamps: true,
  },
});

export interface Database {
  Sequelize: typeof Sequelize;
  sequelize: Sequelize;
  activities: ActivityModel;
  races: RaceSessionModel;
  users: UserModel;
  loginRequests: LoginRequestModel;
  pairings: PairingModel;
  publicRaceSettings: PublicRaceSettingsModel;
  platformSettings: PlatformSettingsModel;
  subscriptionPlans: SubscriptionPlanModel;
  duelChallenges: DuelChallengeModel;
  planUpgradeInterests: PlanUpgradeInterestModel;
  lastRaceTraces: LastRaceTraceModel;
  coachTrainingPlans: CoachTrainingPlanModel;
  pushTokens: PushDeviceTokenModel;
  permanentRooms: PermanentRoomModel;
  friendships: FriendshipModel;
  stravaConnections: StravaConnectionModel;
  adminSentEmails: AdminSentEmailModel;
  buoyScores: BuoyScoreModel;
}

export const db: Database = {
  Sequelize,
  sequelize,
  activities: defineActivities(sequelize, DataTypes),
  races: defineRaces(sequelize, DataTypes),
  users: defineUsers(sequelize, DataTypes),
  loginRequests: defineLoginRequests(sequelize, DataTypes),
  pairings: definePairings(sequelize, DataTypes),
  publicRaceSettings: definePublicRaceSettings(sequelize, DataTypes),
  platformSettings: definePlatformSettings(sequelize, DataTypes),
  subscriptionPlans: defineSubscriptionPlans(sequelize, DataTypes),
  duelChallenges: defineDuelChallenges(sequelize, DataTypes),
  planUpgradeInterests: definePlanUpgradeInterests(sequelize, DataTypes),
  lastRaceTraces: defineLastRaceTraces(sequelize, DataTypes),
  coachTrainingPlans: defineCoachTrainingPlans(sequelize, DataTypes),
  pushTokens: definePushTokens(sequelize, DataTypes),
  permanentRooms: definePermanentRooms(sequelize, DataTypes),
  friendships: defineFriendships(sequelize, DataTypes),
  stravaConnections: defineStravaConnections(sequelize, DataTypes),
  adminSentEmails: defineAdminSentEmails(sequelize, DataTypes),
  buoyScores: defineBuoyScores(sequelize, DataTypes),
};

export default db;
