import { Sequelize, DataTypes, Model, ModelStatic } from "sequelize";

export type FriendshipStatus = "PENDING" | "ACCEPTED";

export interface FriendshipAttributes {
  id: string;
  requesterUserId: string;
  recipientUserId: string;
  status: FriendshipStatus;
  acceptedAt?: Date | null;
  createdAt?: Date;
  updatedAt?: Date;
}

export type FriendshipModel = ModelStatic<Model<FriendshipAttributes>>;

export default (sequelize: Sequelize, _DataTypesInstance: typeof DataTypes): FriendshipModel => {
  const Friendship = sequelize.define<Model<FriendshipAttributes>>(
    "Friendship",
    {
      id: {
        type: DataTypes.STRING(64),
        primaryKey: true,
      },
      requesterUserId: {
        type: DataTypes.STRING(64),
        allowNull: false,
      },
      recipientUserId: {
        type: DataTypes.STRING(64),
        allowNull: false,
      },
      status: {
        type: DataTypes.STRING(24),
        allowNull: false,
        defaultValue: "PENDING",
      },
      acceptedAt: {
        type: DataTypes.DATE,
        allowNull: true,
      },
    },
    {
      tableName: "rower_friendships",
      timestamps: true,
      indexes: [
        { fields: ["requesterUserId", "status"] },
        { fields: ["recipientUserId", "status"] },
        {
          unique: true,
          fields: ["requesterUserId", "recipientUserId"],
        },
      ],
    }
  );

  return Friendship;
};
