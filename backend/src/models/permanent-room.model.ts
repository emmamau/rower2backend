import { Sequelize, DataTypes, Model, ModelStatic } from "sequelize";

export type RecurrenceMode = "weekly" | "interval_days";

export interface PermanentRoomAttributes {
  id: string;
  pinCode: string;              // Strictly 5 uppercase alphanumeric chars (A-Z, 0-9), permanently reserved while room exists
  title: string;
  scenery: string;              // 'nature', 'paris', etc.
  targetDistance: number;       // meters (e.g. 10000)
  maxDurationMinutes: number;   // minutes (e.g. 60)
  maxParticipants: number;      // 1..100
  noShowTimeoutMinutes: number; // auto-expire if admin never starts (default 120)
  openBeforeStartMinutes?: number | null; // opening window duration in minutes before lock (default 30, 5..1440)
  autoStartEnabled?: boolean;   // if true, auto-starts at lockedAt (opensAt + openBeforeStartMinutes)
  isActive: boolean;
  recurrenceMode: RecurrenceMode;
  weekdays: number[];           // 0 = Sunday .. 6 = Saturday (for 'weekly')
  intervalDays?: number | null; // every X days (for 'interval_days')
  timeOfDay: string;            // "HH:mm"
  anchorDate?: string | null;   // "YYYY-MM-DD" reference date (for 'interval_days')
  timezone: string;             // IANA timezone, default "Europe/Paris"
  nextStartAt?: Date | null;    // Next scheduled opening timestamp (UTC)
  currentRaceId?: string | null;
  lastRaceId?: string | null;
  createdByUserId?: string | null;
  createdAt?: Date;
  updatedAt?: Date;
}

export type PermanentRoomModel = ModelStatic<Model<PermanentRoomAttributes>>;

export default (sequelize: Sequelize, _DataTypesInstance: typeof DataTypes): PermanentRoomModel => {
  const PermanentRoom = sequelize.define<Model<PermanentRoomAttributes>>(
    "PermanentRoom",
    {
      id: {
        type: DataTypes.STRING(64),
        primaryKey: true,
      },
      pinCode: {
        type: DataTypes.STRING(5),
        allowNull: false,
        unique: true,
      },
      title: {
        type: DataTypes.STRING(128),
        allowNull: false,
        defaultValue: "Événement RowerRace",
      },
      scenery: {
        type: DataTypes.STRING(32),
        allowNull: false,
        defaultValue: "nature",
      },
      targetDistance: {
        type: DataTypes.INTEGER,
        allowNull: false,
        defaultValue: 10000,
      },
      maxDurationMinutes: {
        type: DataTypes.INTEGER,
        allowNull: false,
        defaultValue: 60,
      },
      maxParticipants: {
        type: DataTypes.INTEGER,
        allowNull: false,
        defaultValue: 100,
      },
      noShowTimeoutMinutes: {
        type: DataTypes.INTEGER,
        allowNull: false,
        defaultValue: 120,
      },
      openBeforeStartMinutes: {
        type: DataTypes.INTEGER,
        allowNull: false,
        defaultValue: 30,
      },
      autoStartEnabled: {
        type: DataTypes.BOOLEAN,
        allowNull: false,
        defaultValue: false,
      },
      isActive: {
        type: DataTypes.BOOLEAN,
        allowNull: false,
        defaultValue: true,
      },
      recurrenceMode: {
        type: DataTypes.STRING(16),
        allowNull: false,
        defaultValue: "weekly",
      },
      weekdays: {
        type: DataTypes.JSONB,
        allowNull: false,
        defaultValue: [0], // Sunday
      },
      intervalDays: {
        type: DataTypes.INTEGER,
        allowNull: true,
      },
      timeOfDay: {
        type: DataTypes.STRING(5),
        allowNull: false,
        defaultValue: "10:00",
      },
      anchorDate: {
        type: DataTypes.STRING(10),
        allowNull: true,
      },
      timezone: {
        type: DataTypes.STRING(64),
        allowNull: false,
        defaultValue: "Europe/Paris",
      },
      nextStartAt: {
        type: DataTypes.DATE,
        allowNull: true,
      },
      currentRaceId: {
        type: DataTypes.STRING(64),
        allowNull: true,
      },
      lastRaceId: {
        type: DataTypes.STRING(64),
        allowNull: true,
      },
      createdByUserId: {
        type: DataTypes.STRING(64),
        allowNull: true,
      },
    },
    {
      tableName: "permanent_rooms",
      timestamps: true,
      indexes: [
        { unique: true, fields: ["pinCode"] },
        { fields: ["isActive", "nextStartAt"] },
      ],
    }
  );

  return PermanentRoom;
};
