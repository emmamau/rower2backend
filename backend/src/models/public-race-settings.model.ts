import { Sequelize, DataTypes, Model, ModelStatic } from "sequelize";

export const RACE_CANVAS_MODES = ["global_fit", "follow_camera"] as const;
export type RaceCanvasMode = (typeof RACE_CANVAS_MODES)[number];
export const DEFAULT_RACE_CANVAS_MODE: RaceCanvasMode = "follow_camera";

export interface PublicRaceSettingsAttributes {
  id: number;
  isEnabled: boolean;
  raceDistanceM: number;
  maxDurationSec: number;
  maxPlayers: number;
  botCount: number;
  interRaceDelaySec: number;
  overtakeThresholdM: number;
  inactivityAbandonSec: number;
  inactivityAbandonSoloSec: number;
  inactivityAbandonPublicSec: number;
  raceCanvasMode: RaceCanvasMode;
  createdAt?: Date;
  updatedAt?: Date;
}

export type PublicRaceSettingsModel = ModelStatic<Model<PublicRaceSettingsAttributes>>;

export default (sequelize: Sequelize, _DataTypesInstance: typeof DataTypes): PublicRaceSettingsModel => {
  const PublicRaceSettings = sequelize.define<Model<PublicRaceSettingsAttributes>>(
    "PublicRaceSettings",
    {
      id: {
        type: DataTypes.INTEGER,
        primaryKey: true,
        defaultValue: 1,
      },
      isEnabled: {
        type: DataTypes.BOOLEAN,
        field: "is_enabled",
        defaultValue: true,
      },
      raceDistanceM: {
        type: DataTypes.INTEGER,
        field: "race_distance_m",
        defaultValue: 1000,
      },
      maxDurationSec: {
        type: DataTypes.INTEGER,
        field: "max_duration_sec",
        defaultValue: 600,
      },
      maxPlayers: {
        type: DataTypes.INTEGER,
        field: "max_players",
        defaultValue: 6,
      },
      botCount: {
        type: DataTypes.INTEGER,
        field: "bot_count",
        defaultValue: 2,
      },
      interRaceDelaySec: {
        type: DataTypes.INTEGER,
        field: "inter_race_delay_sec",
        defaultValue: 120,
      },
      overtakeThresholdM: {
        type: DataTypes.INTEGER,
        field: "overtake_threshold_m",
        defaultValue: 5,
      },
      inactivityAbandonSec: {
        type: DataTypes.INTEGER,
        field: "inactivity_abandon_sec",
        defaultValue: 60,
      },
      inactivityAbandonSoloSec: {
        type: DataTypes.INTEGER,
        field: "inactivity_abandon_solo_sec",
        defaultValue: 120,
      },
      inactivityAbandonPublicSec: {
        type: DataTypes.INTEGER,
        field: "inactivity_abandon_public_sec",
        defaultValue: 60,
      },
      raceCanvasMode: {
        type: DataTypes.STRING(20),
        field: "race_canvas_mode",
        allowNull: false,
        defaultValue: DEFAULT_RACE_CANVAS_MODE,
        validate: { isIn: [RACE_CANVAS_MODES as unknown as string[]] },
      },
    },
    {
      tableName: "public_race_settings",
      timestamps: true,
    }
  );

  return PublicRaceSettings;
};
