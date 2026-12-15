import { Sequelize, DataTypes as DataTypesType, Model, ModelStatic } from "sequelize";

export interface PushDeviceTokenAttributes {
  id: string;
  userId: string;
  token: string;
  platform: "android" | "ios";
  deviceId: string | null;
  language: string;
  notificationsEnabled: boolean;
  lastSeenAt: Date;
  createdAt?: Date;
  updatedAt?: Date;
}

export interface PushDeviceTokenInstance
  extends Model<PushDeviceTokenAttributes>,
    PushDeviceTokenAttributes {}

export type PushDeviceTokenModel = ModelStatic<PushDeviceTokenInstance>;

export default (
  sequelize: Sequelize,
  DataTypes: typeof DataTypesType
): PushDeviceTokenModel => {
  const PushDeviceToken = sequelize.define<PushDeviceTokenInstance>(
    "rower_race_push_tokens",
    {
      id: {
        type: DataTypes.STRING(96),
        primaryKey: true,
      },
      userId: {
        type: DataTypes.STRING(64),
        allowNull: false,
      },
      token: {
        type: DataTypes.STRING(512),
        allowNull: false,
        unique: true,
      },
      platform: {
        type: DataTypes.STRING(16),
        allowNull: false,
        defaultValue: "android",
      },
      deviceId: {
        type: DataTypes.STRING(128),
        allowNull: true,
      },
      language: {
        type: DataTypes.STRING(8),
        allowNull: false,
        defaultValue: "fr",
      },
      notificationsEnabled: {
        type: DataTypes.BOOLEAN,
        allowNull: false,
        defaultValue: true,
      },
      lastSeenAt: {
        type: DataTypes.DATE,
        allowNull: false,
        defaultValue: DataTypes.NOW,
      },
    },
    {
      tableName: "rower_race_push_tokens",
      indexes: [
        {
          fields: ["userId"],
        },
        {
          unique: true,
          fields: ["token"],
        },
      ],
    }
  );

  return PushDeviceToken;
};
