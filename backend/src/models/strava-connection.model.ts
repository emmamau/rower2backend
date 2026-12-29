import { Sequelize, DataTypes as DataTypesType, Model, ModelStatic } from "sequelize";

export interface StravaConnectionAttributes {
  id: string;
  userId: string;
  athleteId: string;
  athleteName: string | null;
  athleteUsername: string | null;
  athleteAvatarUrl: string | null;
  accessTokenEnc: string;
  refreshTokenEnc: string;
  expiresAt: number; // Unix timestamp in seconds
  scope: string;
  autoSync: boolean;
  lastSyncAt: Date | null;
  lastSyncError: string | null;
  createdAt?: Date;
  updatedAt?: Date;
}

export interface StravaConnectionInstance
  extends Model<StravaConnectionAttributes>,
    StravaConnectionAttributes {}

export type StravaConnectionModel = ModelStatic<StravaConnectionInstance>;

export default (
  sequelize: Sequelize,
  DataTypes: typeof DataTypesType
): StravaConnectionModel => {
  const StravaConnection = sequelize.define<StravaConnectionInstance>(
    "rower_race_strava_connections",
    {
      id: {
        type: DataTypes.STRING(96),
        primaryKey: true,
      },
      userId: {
        type: DataTypes.STRING(64),
        field: "user_id",
        allowNull: false,
        unique: true,
      },
      athleteId: {
        type: DataTypes.STRING(64),
        field: "athlete_id",
        allowNull: false,
      },
      athleteName: {
        type: DataTypes.STRING(128),
        field: "athlete_name",
        allowNull: true,
      },
      athleteUsername: {
        type: DataTypes.STRING(128),
        field: "athlete_username",
        allowNull: true,
      },
      athleteAvatarUrl: {
        type: DataTypes.STRING(512),
        field: "athlete_avatar_url",
        allowNull: true,
      },
      accessTokenEnc: {
        type: DataTypes.TEXT,
        field: "access_token_enc",
        allowNull: false,
      },
      refreshTokenEnc: {
        type: DataTypes.TEXT,
        field: "refresh_token_enc",
        allowNull: false,
      },
      expiresAt: {
        type: DataTypes.BIGINT,
        field: "expires_at",
        allowNull: false,
      },
      scope: {
        type: DataTypes.STRING(255),
        allowNull: false,
        defaultValue: "read,activity:write",
      },
      autoSync: {
        type: DataTypes.BOOLEAN,
        field: "auto_sync",
        allowNull: false,
        defaultValue: true,
      },
      lastSyncAt: {
        type: DataTypes.DATE,
        field: "last_sync_at",
        allowNull: true,
      },
      lastSyncError: {
        type: DataTypes.STRING(512),
        field: "last_sync_error",
        allowNull: true,
      },
    },
    {
      tableName: "rower_race_strava_connections",
      timestamps: true,
      indexes: [
        { unique: true, fields: ["user_id"] },
        { fields: ["athlete_id"] },
      ],
    }
  );

  return StravaConnection;
};
