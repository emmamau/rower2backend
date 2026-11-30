import { Sequelize, DataTypes, Model, ModelStatic } from "sequelize";

export interface RaceTraceSample {
  t: number;     // elapsed seconds
  d: number;     // netDistance (m)
  p: number;     // power (W)
  v: number;     // speed (km/h)
  pace: number;  // pace (sec / 500m)
  spm: number;   // stroke rate (SPM)
  hr: number;    // heart rate (bpm)
  kcal: number;  // cumulative calories (kcal)
  kj: number;    // cumulative mechanical work (kJ)
}

export interface LastRaceTraceAttributes {
  userId: string;
  activityId: string;
  raceDate: Date;
  targetDistance: number;
  netDistance: number;
  elapsedTime: number;
  avgPower: number;
  avgPace: number;
  avgSpeedKmh: number;
  avgStrokeRate: number;
  avgHeartRate: number;
  maxHeartRate: number;
  totalEnergy: number;
  totalWorkKj: number;
  finalRank?: number | null;
  samplesJson: string;
  createdAt?: Date;
  updatedAt?: Date;
}

export type LastRaceTraceModel = ModelStatic<Model<LastRaceTraceAttributes>>;

export default (sequelize: Sequelize, _DataTypesInstance: typeof DataTypes): LastRaceTraceModel => {
  const LastRaceTrace = sequelize.define<Model<LastRaceTraceAttributes>>(
    "LastRaceTrace",
    {
      userId: {
        type: DataTypes.STRING(64),
        field: "user_id",
        primaryKey: true,
      },
      activityId: {
        type: DataTypes.STRING(64),
        field: "activity_id",
        allowNull: false,
      },
      raceDate: {
        type: DataTypes.DATE,
        field: "race_date",
        allowNull: false,
      },
      targetDistance: {
        type: DataTypes.INTEGER,
        field: "target_distance",
        defaultValue: 2000,
      },
      netDistance: {
        type: DataTypes.INTEGER,
        field: "net_distance",
        defaultValue: 0,
      },
      elapsedTime: {
        type: DataTypes.INTEGER,
        field: "elapsed_time",
        defaultValue: 0,
      },
      avgPower: {
        type: DataTypes.INTEGER,
        field: "avg_power",
        defaultValue: 0,
      },
      avgPace: {
        type: DataTypes.INTEGER,
        field: "avg_pace",
        defaultValue: 0,
      },
      avgSpeedKmh: {
        type: DataTypes.FLOAT,
        field: "avg_speed_kmh",
        defaultValue: 0,
      },
      avgStrokeRate: {
        type: DataTypes.FLOAT,
        field: "avg_stroke_rate",
        defaultValue: 0,
      },
      avgHeartRate: {
        type: DataTypes.INTEGER,
        field: "avg_heart_rate",
        defaultValue: 0,
      },
      maxHeartRate: {
        type: DataTypes.INTEGER,
        field: "max_heart_rate",
        defaultValue: 0,
      },
      totalEnergy: {
        type: DataTypes.INTEGER,
        field: "total_energy",
        defaultValue: 0,
      },
      totalWorkKj: {
        type: DataTypes.FLOAT,
        field: "total_work_kj",
        defaultValue: 0,
      },
      finalRank: {
        type: DataTypes.INTEGER,
        field: "final_rank",
        allowNull: true,
      },
      samplesJson: {
        type: DataTypes.TEXT,
        field: "samples_json",
        allowNull: false,
        defaultValue: "[]",
      },
    },
    {
      tableName: "rower_last_race_traces",
      timestamps: true,
    }
  );

  return LastRaceTrace;
};
