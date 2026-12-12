-- CreateEnum
CREATE TYPE "GrantScope" AS ENUM ('CLINICAL', 'FRONT_DESK');

-- AlterTable
ALTER TABLE "appointments" ADD COLUMN     "walk_in" BOOLEAN NOT NULL DEFAULT false;

-- AlterTable
ALTER TABLE "care_grants" ADD COLUMN     "scope" "GrantScope" NOT NULL DEFAULT 'CLINICAL';

-- AlterTable
ALTER TABLE "doctor_profiles" ADD COLUMN     "share_reason_with_staff" BOOLEAN NOT NULL DEFAULT false;

-- AlterTable
ALTER TABLE "sessions" ADD COLUMN     "pin_unlocked_at" TIMESTAMPTZ;

-- AlterTable
ALTER TABLE "users" ADD COLUMN     "pin_failures" INTEGER NOT NULL DEFAULT 0,
ADD COLUMN     "pin_hash" TEXT,
ADD COLUMN     "pin_locked_until" TIMESTAMPTZ;

-- Walk-in patients join the queue without holding a bookable slot.
ALTER TABLE "appointments" DROP CONSTRAINT "appointments_no_overlap";
ALTER TABLE "appointments" ADD CONSTRAINT "appointments_no_overlap"
  EXCLUDE USING gist ("doctor_user_id" WITH =, tstzrange("starts_at", "ends_at", '[)') WITH &&)
  WHERE ("status" IN ('REQUESTED', 'BOOKED', 'CHECKED_IN', 'IN_EXAM', 'COMPLETED') AND NOT "walk_in");
