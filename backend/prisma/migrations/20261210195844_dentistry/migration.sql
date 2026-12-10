-- CreateEnum
CREATE TYPE "ToothCondition" AS ENUM ('SOUND', 'CARIES', 'FILLED', 'ROOT_CANAL', 'CROWN', 'BRIDGE', 'IMPLANT', 'MISSING', 'FRACTURED', 'MOBILE', 'IMPACTED', 'NEEDS_EXTRACTION');

-- CreateEnum
CREATE TYPE "DentalTreatmentStatus" AS ENUM ('PLANNED', 'IN_PROGRESS', 'DONE', 'CANCELLED');

-- AlterTable
ALTER TABLE "appointments" ADD COLUMN     "chair" INTEGER;

-- AlterTable
ALTER TABLE "doctor_profiles" ADD COLUMN     "chairs" INTEGER NOT NULL DEFAULT 2;

-- CreateTable
CREATE TABLE "dental_tooth_records" (
    "id" UUID NOT NULL,
    "patient_id" UUID NOT NULL,
    "org_id" UUID,
    "tooth" INTEGER NOT NULL,
    "condition" "ToothCondition" NOT NULL,
    "surfaces" TEXT,
    "diagnosis" TEXT,
    "note" TEXT,
    "details" JSONB,
    "treatment_id" UUID,
    "recorded_by_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "dental_tooth_records_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "dental_treatments" (
    "id" UUID NOT NULL,
    "patient_id" UUID NOT NULL,
    "org_id" UUID NOT NULL,
    "dentist_user_id" UUID NOT NULL,
    "tooth" INTEGER,
    "procedure" TEXT NOT NULL,
    "status" "DentalTreatmentStatus" NOT NULL DEFAULT 'PLANNED',
    "fee_iqd" INTEGER,
    "sessions_planned" INTEGER NOT NULL DEFAULT 1,
    "sessions_done" INTEGER NOT NULL DEFAULT 0,
    "diagnosis" TEXT,
    "notes" TEXT,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL,
    "completed_at" TIMESTAMPTZ,

    CONSTRAINT "dental_treatments_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "dental_payments" (
    "id" UUID NOT NULL,
    "treatment_id" UUID NOT NULL,
    "org_id" UUID NOT NULL,
    "amount_iqd" INTEGER NOT NULL,
    "received_by_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "dental_payments_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "dental_exams" (
    "id" UUID NOT NULL,
    "patient_id" UUID NOT NULL,
    "org_id" UUID NOT NULL,
    "dentist_user_id" UUID NOT NULL,
    "data" JSONB NOT NULL,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "dental_exams_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "dental_tooth_records_patient_id_tooth_created_at_idx" ON "dental_tooth_records"("patient_id", "tooth", "created_at");

-- CreateIndex
CREATE INDEX "dental_treatments_patient_id_created_at_idx" ON "dental_treatments"("patient_id", "created_at");

-- CreateIndex
CREATE INDEX "dental_treatments_org_id_status_idx" ON "dental_treatments"("org_id", "status");

-- CreateIndex
CREATE INDEX "dental_payments_org_id_created_at_idx" ON "dental_payments"("org_id", "created_at");

-- CreateIndex
CREATE INDEX "dental_exams_patient_id_created_at_idx" ON "dental_exams"("patient_id", "created_at");

-- AddForeignKey
ALTER TABLE "dental_payments" ADD CONSTRAINT "dental_payments_treatment_id_fkey" FOREIGN KEY ("treatment_id") REFERENCES "dental_treatments"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
