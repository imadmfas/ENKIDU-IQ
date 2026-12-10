-- CreateEnum
CREATE TYPE "InvestigationKind" AS ENUM ('LAB', 'RADIOLOGY', 'ULTRASOUND', 'ECG', 'OTHER');

-- CreateEnum
CREATE TYPE "InvestigationStatus" AS ENUM ('ORDERED', 'IN_PROGRESS', 'RESULT_READY', 'REVIEWED', 'CANCELLED');

-- AlterEnum
-- This migration adds more than one value to an enum.
-- With PostgreSQL versions 11 and earlier, this is not possible
-- in a single migration. This can be worked around by creating
-- multiple migrations, each migration adding only one value to
-- the enum.


ALTER TYPE "AppointmentStatus" ADD VALUE 'REQUESTED';
ALTER TYPE "AppointmentStatus" ADD VALUE 'WAITLISTED';
ALTER TYPE "AppointmentStatus" ADD VALUE 'IN_EXAM';

-- AlterTable
ALTER TABLE "appointments" ADD COLUMN     "arrived_at" TIMESTAMPTZ,
ADD COLUMN     "completed_at" TIMESTAMPTZ,
ADD COLUMN     "exam_started_at" TIMESTAMPTZ,
ADD COLUMN     "fee_iqd" INTEGER,
ADD COLUMN     "paid" BOOLEAN NOT NULL DEFAULT false,
ADD COLUMN     "visit_type" TEXT NOT NULL DEFAULT 'NEW';

-- AlterTable
ALTER TABLE "doctor_profiles" ADD COLUMN     "auto_accept_bookings" BOOLEAN NOT NULL DEFAULT true;

-- CreateTable
CREATE TABLE "clinic_closures" (
    "id" UUID NOT NULL,
    "doctor_user_id" UUID NOT NULL,
    "from_date" DATE NOT NULL,
    "to_date" DATE NOT NULL,
    "reason" TEXT,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "clinic_closures_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "agenda_items" (
    "id" UUID NOT NULL,
    "doctor_user_id" UUID NOT NULL,
    "kind" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "location" TEXT,
    "at" TIMESTAMPTZ NOT NULL,
    "remind_minutes" INTEGER NOT NULL DEFAULT 60,
    "reminded_at" TIMESTAMPTZ,
    "notes" TEXT,
    "done_at" TIMESTAMPTZ,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "agenda_items_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "investigation_orders" (
    "id" UUID NOT NULL,
    "patient_id" UUID NOT NULL,
    "ordered_by_id" UUID NOT NULL,
    "org_id" UUID NOT NULL,
    "encounter_id" UUID,
    "kind" "InvestigationKind" NOT NULL,
    "name" TEXT NOT NULL,
    "urgent" BOOLEAN NOT NULL DEFAULT false,
    "status" "InvestigationStatus" NOT NULL DEFAULT 'ORDERED',
    "result_summary" TEXT,
    "result_document_id" UUID,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL,

    CONSTRAINT "investigation_orders_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "clinic_expenses" (
    "id" UUID NOT NULL,
    "org_id" UUID NOT NULL,
    "period" TEXT NOT NULL,
    "category" TEXT NOT NULL,
    "amount_iqd" INTEGER NOT NULL,
    "note" TEXT,
    "created_by_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "clinic_expenses_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "clinic_closures_doctor_user_id_from_date_idx" ON "clinic_closures"("doctor_user_id", "from_date");

-- CreateIndex
CREATE INDEX "agenda_items_doctor_user_id_at_idx" ON "agenda_items"("doctor_user_id", "at");

-- CreateIndex
CREATE INDEX "investigation_orders_ordered_by_id_status_idx" ON "investigation_orders"("ordered_by_id", "status");

-- CreateIndex
CREATE INDEX "investigation_orders_patient_id_created_at_idx" ON "investigation_orders"("patient_id", "created_at");

-- CreateIndex
CREATE INDEX "clinic_expenses_org_id_period_idx" ON "clinic_expenses"("org_id", "period");
