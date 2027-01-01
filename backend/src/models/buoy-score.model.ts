import { Sequelize, DataTypes, Model, ModelStatic } from "sequelize";

/** Meilleur score « Chasse aux balises » : une seule ligne par joueur. */
export interface BuoyScoreAttributes {
  userId: string;
  userName: string;
  bestScore: number;
  bestLevel: number;
  bestBuoys: number;
  achievedAt: Date;
  createdAt?: Date;
  updatedAt?: Date;
}

export type BuoyScoreModel = ModelStatic<Model<BuoyScoreAttributes>>;

export default (sequelize: Sequelize, _DataTypesInstance: typeof DataTypes): BuoyScoreModel => {
  const BuoyScore = sequelize.define<Model<BuoyScoreAttributes>>(
    "BuoyScore",
    {
      userId: { type: DataTypes.STRING(64), primaryKey: true },
      userName: { type: DataTypes.STRING(128), allowNull: false },
      bestScore: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 0 },
      bestLevel: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 1 },
      bestBuoys: { type: DataTypes.INTEGER, allowNull: false, defaultValue: 0 },
      achievedAt: { type: DataTypes.DATE, allowNull: false },
    },
    {
      tableName: "rower_buoy_scores",
      timestamps: true,
      indexes: [{ fields: ["bestScore"] }],
    }
  );

  return BuoyScore;
};
