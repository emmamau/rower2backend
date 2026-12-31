import { Sequelize, DataTypes, Model, ModelStatic } from "sequelize";

export const DEFAULT_EMAIL_BCC_ADDRESS = "contact@rowerrace.com";

export interface PlatformSettingsAttributes {
  id: number;
  emailBccEnabled: boolean;
  emailBccAddress: string;
  testModeEnabled?: boolean;
  welcomeClubEnabled?: boolean;
  welcomeCompetEnabled?: boolean;
  waterBrandingEnabled?: boolean;
  createdAt?: Date;
  updatedAt?: Date;
}

export type PlatformSettingsModel = ModelStatic<Model<PlatformSettingsAttributes>>;

export default (sequelize: Sequelize, _DataTypesInstance: typeof DataTypes): PlatformSettingsModel => {
  const PlatformSettings = sequelize.define<Model<PlatformSettingsAttributes>>(
    "PlatformSettings",
    {
      id: {
        type: DataTypes.INTEGER,
        primaryKey: true,
        defaultValue: 1,
      },
      emailBccEnabled: {
        type: DataTypes.BOOLEAN,
        field: "email_bcc_enabled",
        allowNull: false,
        defaultValue: false,
      },
      emailBccAddress: {
        type: DataTypes.STRING(255),
        field: "email_bcc_address",
        allowNull: false,
        defaultValue: DEFAULT_EMAIL_BCC_ADDRESS,
      },
      testModeEnabled: {
        type: DataTypes.BOOLEAN,
        field: "test_mode_enabled",
        allowNull: false,
        defaultValue: false,
      },
      welcomeClubEnabled: {
        type: DataTypes.BOOLEAN,
        field: "welcome_club_enabled",
        allowNull: false,
        defaultValue: true,
      },
      welcomeCompetEnabled: {
        type: DataTypes.BOOLEAN,
        field: "welcome_compet_enabled",
        allowNull: false,
        defaultValue: true,
      },
      waterBrandingEnabled: {
        type: DataTypes.BOOLEAN,
        field: "water_branding_enabled",
        allowNull: false,
        defaultValue: true,
      },
    },
    {
      tableName: "platform_settings",
      timestamps: true,
    }
  );

  return PlatformSettings;
};
