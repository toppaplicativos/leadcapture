BEGIN;
CREATE TABLE native_gallery_pilot_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE native_gallery_private_assets(
 user_id text NOT NULL,brand_id text NOT NULL,id text NOT NULL,
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 120),folder text NOT NULL,
 tags jsonb NOT NULL DEFAULT '[]',width int NOT NULL CHECK(width BETWEEN 1 AND 1800),
 height int NOT NULL CHECK(height BETWEEN 1 AND 1800),
 bytes bytea NOT NULL CHECK(octet_length(bytes) BETWEEN 1 AND 3145728),
 thumb bytea NOT NULL CHECK(octet_length(thumb) BETWEEN 1 AND 131072),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 archived boolean NOT NULL DEFAULT false,created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(user_id,brand_id,id)
);
CREATE TABLE native_gallery_receipts(
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,
 payload_hash text,item_id text,outcome text NOT NULL CHECK(outcome IN ('committed','retired')),
 revision int,created_at timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(user_id,brand_id,operation_id),
 CHECK((outcome='committed' AND item_id IS NOT NULL AND revision IS NOT NULL AND payload_hash IS NOT NULL)
 OR (outcome='retired' AND item_id IS NULL AND revision IS NULL AND payload_hash IS NULL))
);
CREATE INDEX native_gallery_assets_recent_idx ON native_gallery_private_assets(user_id,brand_id,archived,created_at DESC,id);
ALTER TABLE native_gallery_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_gallery_private_assets ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_gallery_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_gallery_pilot_brands,native_gallery_private_assets,native_gallery_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
