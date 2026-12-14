-- CreateEnum
CREATE TYPE "StoreOrderStatus" AS ENUM ('PENDING', 'CONFIRMED', 'READY', 'OUT_FOR_DELIVERY', 'DELIVERED', 'CANCELLED');

-- AlterEnum
-- This migration adds more than one value to an enum.
-- With PostgreSQL versions 11 and earlier, this is not possible
-- in a single migration. This can be worked around by creating
-- multiple migrations, each migration adding only one value to
-- the enum.


ALTER TYPE "OrgType" ADD VALUE 'MEDICAL_SUPPLY';
ALTER TYPE "OrgType" ADD VALUE 'BABY_STORE';

-- AlterTable
ALTER TABLE "doctor_profiles" ADD COLUMN     "academic_title" TEXT,
ADD COLUMN     "booking_mode" TEXT NOT NULL DEFAULT 'TIMED',
ADD COLUMN     "credential_docs" JSONB,
ADD COLUMN     "whatsapp_phone" TEXT;

-- AlterTable
ALTER TABLE "investigation_orders" ADD COLUMN     "document_ids" UUID[],
ADD COLUMN     "notes" TEXT,
ADD COLUMN     "target_org_id" UUID;

-- AlterTable
ALTER TABLE "organizations" ADD COLUMN     "landmark" TEXT;

-- CreateTable
CREATE TABLE "store_products" (
    "id" UUID NOT NULL,
    "org_id" UUID NOT NULL,
    "name" TEXT NOT NULL,
    "brand" TEXT,
    "category" TEXT,
    "unit" TEXT,
    "price_iqd" INTEGER NOT NULL,
    "in_stock" BOOLEAN NOT NULL DEFAULT true,
    "description" TEXT,
    "age_range" TEXT,
    "active" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL,

    CONSTRAINT "store_products_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "store_orders" (
    "id" UUID NOT NULL,
    "order_number" TEXT NOT NULL,
    "org_id" UUID NOT NULL,
    "buyer_user_id" UUID NOT NULL,
    "buyer_org_id" UUID,
    "items" JSONB NOT NULL,
    "total_iqd" INTEGER NOT NULL,
    "status" "StoreOrderStatus" NOT NULL DEFAULT 'PENDING',
    "fulfilment" TEXT NOT NULL DEFAULT 'PICKUP',
    "address" TEXT,
    "phone" TEXT NOT NULL,
    "note" TEXT,
    "payment" TEXT NOT NULL DEFAULT 'CASH',
    "cancel_reason" TEXT,
    "idempotency_key" TEXT,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL,

    CONSTRAINT "store_orders_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "store_products_org_id_active_idx" ON "store_products"("org_id", "active");

-- CreateIndex
CREATE UNIQUE INDEX "store_orders_order_number_key" ON "store_orders"("order_number");

-- CreateIndex
CREATE UNIQUE INDEX "store_orders_idempotency_key_key" ON "store_orders"("idempotency_key");

-- CreateIndex
CREATE INDEX "store_orders_org_id_status_created_at_idx" ON "store_orders"("org_id", "status", "created_at");

-- CreateIndex
CREATE INDEX "store_orders_buyer_user_id_created_at_idx" ON "store_orders"("buyer_user_id", "created_at");

-- CreateIndex
CREATE INDEX "investigation_orders_target_org_id_status_idx" ON "investigation_orders"("target_org_id", "status");
