-- AlterTable
ALTER TABLE "patients" ADD COLUMN     "birth_date_estimated" BOOLEAN NOT NULL DEFAULT false;

-- AlterTable
ALTER TABLE "prescriptions" ADD COLUMN     "chief_complaint" TEXT,
ADD COLUMN     "diagnosis" TEXT;
