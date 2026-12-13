-- AlterTable
ALTER TABLE "appointments" ADD COLUMN     "early_reminder_sent_at" TIMESTAMPTZ,
ADD COLUMN     "follow_up_of_id" UUID,
ADD COLUMN     "whatsapp_sent_at" TIMESTAMPTZ;

-- AlterTable
ALTER TABLE "organizations" ADD COLUMN     "audience" TEXT,
ADD COLUMN     "bio" TEXT,
ADD COLUMN     "category" TEXT,
ADD COLUMN     "chat_contact_user_id" UUID,
ADD COLUMN     "chat_enabled" BOOLEAN NOT NULL DEFAULT false,
ADD COLUMN     "hours" TEXT,
ADD COLUMN     "latitude" DOUBLE PRECISION,
ADD COLUMN     "longitude" DOUBLE PRECISION,
ADD COLUMN     "map_url" TEXT,
ADD COLUMN     "services" JSONB,
ADD COLUMN     "whatsapp" TEXT;

-- AlterTable
ALTER TABLE "patients" ADD COLUMN     "whatsapp_reminders" BOOLEAN NOT NULL DEFAULT true;
