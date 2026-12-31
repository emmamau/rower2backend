import { Sequelize, DataTypes, Model, ModelStatic } from "sequelize";

export interface AdminSentEmailAttributes {
  id?: number;
  userId: string;
  recipientEmail: string;
  bccEmail?: string | null;
  lang: string;
  subject: string;
  bodyPreview: string;
  ctaText?: string | null;
  ctaUrl?: string | null;
  templateKey?: string | null;
  isTest: boolean;
  sentByAdminId?: string | null;
  resendMessageId?: string | null;
  createdAt?: Date;
  updatedAt?: Date;
}

export type AdminSentEmailModel = ModelStatic<Model<AdminSentEmailAttributes>>;

export default (sequelize: Sequelize, _DataTypesInstance: typeof DataTypes): AdminSentEmailModel => {
  const AdminSentEmail = sequelize.define<Model<AdminSentEmailAttributes>>(
    "AdminSentEmail",
    {
      id: {
        type: DataTypes.INTEGER,
        autoIncrement: true,
        primaryKey: true,
      },
      userId: {
        type: DataTypes.STRING(64),
        field: "user_id",
        allowNull: false,
      },
      recipientEmail: {
        type: DataTypes.STRING(255),
        field: "recipient_email",
        allowNull: false,
      },
      bccEmail: {
        type: DataTypes.STRING(255),
        field: "bcc_email",
        allowNull: true,
      },
      lang: {
        type: DataTypes.STRING(8),
        allowNull: false,
        defaultValue: "en",
      },
      subject: {
        type: DataTypes.STRING(255),
        allowNull: false,
      },
      bodyPreview: {
        type: DataTypes.TEXT,
        field: "body_preview",
        allowNull: false,
      },
      ctaText: {
        type: DataTypes.STRING(120),
        field: "cta_text",
        allowNull: true,
      },
      ctaUrl: {
        type: DataTypes.STRING(500),
        field: "cta_url",
        allowNull: true,
      },
      templateKey: {
        type: DataTypes.STRING(64),
        field: "template_key",
        allowNull: true,
      },
      isTest: {
        type: DataTypes.BOOLEAN,
        field: "is_test",
        allowNull: false,
        defaultValue: false,
      },
      sentByAdminId: {
        type: DataTypes.STRING(64),
        field: "sent_by_admin_id",
        allowNull: true,
      },
      resendMessageId: {
        type: DataTypes.STRING(128),
        field: "resend_message_id",
        allowNull: true,
      },
    },
    {
      tableName: "admin_sent_emails",
      timestamps: true,
      indexes: [
        { fields: ["user_id"] },
        { fields: ["createdAt"] },
      ],
    }
  );

  return AdminSentEmail;
};
