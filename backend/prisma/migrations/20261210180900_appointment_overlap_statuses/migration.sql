-- Slots held by requested and in-exam visits also block double booking.
-- (Separate migration: new enum values cannot be used in the transaction that adds them.)
ALTER TABLE "appointments" DROP CONSTRAINT "appointments_no_overlap";
ALTER TABLE "appointments" ADD CONSTRAINT "appointments_no_overlap"
  EXCLUDE USING gist ("doctor_user_id" WITH =, tstzrange("starts_at", "ends_at", '[)') WITH &&)
  WHERE ("status" IN ('REQUESTED', 'BOOKED', 'CHECKED_IN', 'IN_EXAM', 'COMPLETED'));
