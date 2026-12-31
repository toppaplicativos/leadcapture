BEGIN;
-- Internal annotations, not affiliate approval, payment or enrollment.
CREATE TABLE native_affiliate_review_pilot_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE native_affiliate_review_notes(
 user_id text NOT NULL,brand_id text NOT NULL,entity_kind text NOT NULL CHECK(entity_kind IN ('application','sale')),
 entity_id text NOT NULL,revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 disposition text NOT NULL CHECK(disposition IN ('needs_review','needs_evidence','ready_for_review','hold')),
 entity_revision text NOT NULL,note text NOT NULL,updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,entity_kind,entity_id)
);
CREATE TABLE native_affiliate_review_receipts(
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,fingerprint text NOT NULL,
 entity_kind text NOT NULL,entity_id text NOT NULL,revision integer NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_affiliate_review_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_affiliate_review_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_affiliate_review_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_affiliate_review_pilot_brands,native_affiliate_review_notes,native_affiliate_review_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
