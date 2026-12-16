import { Sequelize, DataTypes, Model, ModelStatic } from "sequelize";

export interface RaceSessionAttributes {
  id: string;               // e.g. "RACE_20261103_1345"
  title: string;
  targetDistance: number;   // meters (default 10000m)
  startTime: Date;          // Scheduled start time
  intervalMinutes: number;  // Interval between races (default 15 mins)
  maxDurationMinutes: number; // Durée max de la course (55 mins)
  status: string;           // 'waiting' | 'in_progress' | 'finished' | 'cancelled'
  hasBots?: boolean;        // true si des joueurs virtuels sont engagés
  totalParticipants: number;
  winnerUserId?: string;
  winnerTimeSeconds?: number;
  hostUserId?: string;      // ID du créateur pour les salons privés
  scenery?: string;         // Décor 3D du salon privé ('nature' par défaut)
  permanentRoomId?: string | null; // ID du salon privé permanent parent (si applicable)
  createdAt?: Date;
  updatedAt?: Date;
}

export type RaceSessionModel = ModelStatic<Model<RaceSessionAttributes>>;

export default (sequelize: Sequelize, _DataTypesInstance: typeof DataTypes): RaceSessionModel => {
  const RaceSession = sequelize.define<Model<RaceSessionAttributes>>(
    "RaceSession",
    {
      id: {
        type: DataTypes.STRING(64),
        primaryKey: true,
      },
      title: {
        type: DataTypes.STRING(128),
        defaultValue: "Rower Race Championship",
      },
      targetDistance: {
        type: DataTypes.INTEGER,
        defaultValue: 10000,
      },
      startTime: {
        type: DataTypes.DATE,
        allowNull: false,
      },
      intervalMinutes: {
        type: DataTypes.INTEGER,
        defaultValue: 15,
      },
      maxDurationMinutes: {
        type: DataTypes.INTEGER,
        defaultValue: 55,
      },
      status: {
        type: DataTypes.STRING(32),
        defaultValue: "waiting",
      },
      hasBots: {
        type: DataTypes.BOOLEAN,
        defaultValue: false,
      },
      totalParticipants: {
        type: DataTypes.INTEGER,
        defaultValue: 0,
      },
      winnerUserId: {
        type: DataTypes.STRING(64),
        allowNull: true,
      },
      winnerTimeSeconds: {
        type: DataTypes.INTEGER,
        allowNull: true,
      },
      hostUserId: {
        type: DataTypes.STRING(64),
        allowNull: true,
      },
      scenery: {
        type: DataTypes.STRING(32),
        allowNull: false,
        defaultValue: "nature",
      },
      permanentRoomId: {
        type: DataTypes.STRING(64),
        allowNull: true,
      },
    },
    {
      tableName: "rower_race_sessions",
      timestamps: true,
      indexes: [
        { fields: ["status", "startTime"] },
        { fields: ["hostUserId"] },
        { fields: ["permanentRoomId"] },
      ],
    }
  );

  return RaceSession;
};
