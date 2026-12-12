-- CreateEnum
CREATE TYPE "BloodUrgency" AS ENUM ('CRITICAL', 'URGENT', 'SCHEDULED');

-- CreateEnum
CREATE TYPE "BloodRequestStatus" AS ENUM ('OPEN', 'FULFILLED', 'CANCELLED', 'EXPIRED');

-- CreateEnum
CREATE TYPE "BloodPledgeStatus" AS ENUM ('PLEDGED', 'ARRIVED', 'DONATED', 'CANCELLED');

-- AlterEnum
ALTER TYPE "OrgType" ADD VALUE 'BLOOD_BANK';

-- CreateTable
CREATE TABLE "blood_donors" (
    "id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "donor_code" TEXT NOT NULL,
    "blood_type" TEXT NOT NULL,
    "sex" TEXT NOT NULL,
    "governorate" TEXT NOT NULL,
    "city" TEXT,
    "last_donation_at" DATE,
    "available" BOOLEAN NOT NULL DEFAULT true,
    "notify_compatible_only" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL,

    CONSTRAINT "blood_donors_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "blood_requests" (
    "id" UUID NOT NULL,
    "org_id" UUID NOT NULL,
    "created_by_id" UUID NOT NULL,
    "blood_type" TEXT NOT NULL,
    "units" INTEGER NOT NULL,
    "units_secured" INTEGER NOT NULL DEFAULT 0,
    "urgency" "BloodUrgency" NOT NULL,
    "department" TEXT,
    "case_ref" TEXT,
    "note" TEXT,
    "governorate" TEXT NOT NULL,
    "status" "BloodRequestStatus" NOT NULL DEFAULT 'OPEN',
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "expires_at" TIMESTAMPTZ NOT NULL,
    "closed_at" TIMESTAMPTZ,

    CONSTRAINT "blood_requests_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "blood_pledges" (
    "id" UUID NOT NULL,
    "request_id" UUID NOT NULL,
    "donor_user_id" UUID NOT NULL,
    "pass_code" TEXT NOT NULL,
    "status" "BloodPledgeStatus" NOT NULL DEFAULT 'PLEDGED',
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL,

    CONSTRAINT "blood_pledges_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "blood_inventory" (
    "org_id" UUID NOT NULL,
    "blood_type" TEXT NOT NULL,
    "units" INTEGER NOT NULL DEFAULT 0,
    "updated_by_id" UUID,
    "updated_at" TIMESTAMPTZ NOT NULL,

    CONSTRAINT "blood_inventory_pkey" PRIMARY KEY ("org_id","blood_type")
);

-- CreateIndex
CREATE UNIQUE INDEX "blood_donors_user_id_key" ON "blood_donors"("user_id");

-- CreateIndex
CREATE UNIQUE INDEX "blood_donors_donor_code_key" ON "blood_donors"("donor_code");

-- CreateIndex
CREATE INDEX "blood_donors_governorate_blood_type_available_idx" ON "blood_donors"("governorate", "blood_type", "available");

-- CreateIndex
CREATE INDEX "blood_requests_status_governorate_created_at_idx" ON "blood_requests"("status", "governorate", "created_at");

-- CreateIndex
CREATE INDEX "blood_requests_org_id_created_at_idx" ON "blood_requests"("org_id", "created_at");

-- CreateIndex
CREATE INDEX "blood_pledges_donor_user_id_created_at_idx" ON "blood_pledges"("donor_user_id", "created_at");

-- CreateIndex
CREATE UNIQUE INDEX "blood_pledges_request_id_donor_user_id_key" ON "blood_pledges"("request_id", "donor_user_id");

-- AddForeignKey
ALTER TABLE "blood_pledges" ADD CONSTRAINT "blood_pledges_request_id_fkey" FOREIGN KEY ("request_id") REFERENCES "blood_requests"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "blood_requests" ADD CONSTRAINT "blood_requests_units_chk" CHECK ("units" BETWEEN 1 AND 50 AND "units_secured" >= 0);
ALTER TABLE "blood_inventory" ADD CONSTRAINT "blood_inventory_units_chk" CHECK ("units" >= 0);
