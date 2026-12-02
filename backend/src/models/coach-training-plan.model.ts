import { Sequelize, DataTypes, Model, ModelStatic } from "sequelize";

export interface CoachTrainingPlanAttributes {
  id: string;
  userId: string;
  title: string;
  warmupDurationSec: number;
  warmupTargetJson?: string | null;
  blocksJson: string;
  cooldownDurationSec: number;
  cooldownTargetJson?: string | null;
  estimatedDurationSec: number;
  estimatedDistanceM: number;
  createdAt?: Date;
  updatedAt?: Date;
}

export type CoachTrainingPlanModel = ModelStatic<Model<CoachTrainingPlanAttributes>>;

export default (sequelize: Sequelize, _DataTypesInstance: typeof DataTypes): CoachTrainingPlanModel => {
  const CoachTrainingPlan = sequelize.define<Model<CoachTrainingPlanAttributes>>(
    "CoachTrainingPlan",
    {
      id: {
        type: DataTypes.STRING(64),
        primaryKey: true,
      },
      userId: {
        type: DataTypes.STRING(64),
        field: "user_id",
        allowNull: false,
      },
      title: {
        type: DataTypes.STRING(100),
        allowNull: false,
      },
      warmupDurationSec: {
        type: DataTypes.INTEGER,
        field: "warmup_duration_sec",
        defaultValue: 0,
      },
      warmupTargetJson: {
        type: DataTypes.TEXT,
        field: "warmup_target_json",
        allowNull: true,
      },
      blocksJson: {
        type: DataTypes.TEXT,
        field: "blocks_json",
        allowNull: false,
      },
      cooldownDurationSec: {
        type: DataTypes.INTEGER,
        field: "cooldown_duration_sec",
        defaultValue: 0,
      },
      cooldownTargetJson: {
        type: DataTypes.TEXT,
        field: "cooldown_target_json",
        allowNull: true,
      },
      estimatedDurationSec: {
        type: DataTypes.INTEGER,
        field: "estimated_duration_sec",
        defaultValue: 0,
      },
      estimatedDistanceM: {
        type: DataTypes.INTEGER,
        field: "estimated_distance_m",
        defaultValue: 2000,
      },
    },
    {
      tableName: "coach_training_plans",
      timestamps: true,
      indexes: [{ fields: ["user_id"] }],
    }
  );

  return CoachTrainingPlan;
};
