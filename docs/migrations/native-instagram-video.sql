-- Metadata and small posters only; video bytes live in private object storage.
BEGIN;
CREATE TABLE IF NOT EXISTS native_instagram_video_brands(user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,PRIMARY KEY(user_id,brand_id));
CREATE TABLE IF NOT EXISTS native_instagram_video_assets(
 user_id text NOT NULL,brand_id text NOT NULL,id text NOT NULL,operation_id text NOT NULL,
 name text NOT NULL,kind text NOT NULL CHECK(kind IN ('REELS','VIDEO','STORY')),
 object_key text NOT NULL,expected_size int NOT NULL CHECK(expected_size BETWEEN 1 AND 6291456),expected_sha text NOT NULL,
 status text NOT NULL CHECK(status IN ('pending','ready','rejected')),
 width int,height int,duration_ms int,poster bytea,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id),UNIQUE(user_id,brand_id,operation_id),UNIQUE(object_key),
 CHECK(poster IS NULL OR octet_length(poster)<=131072)
);
ALTER TABLE native_instagram_video_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_instagram_video_assets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_instagram_video_brands,native_instagram_video_assets FROM PUBLIC,anon,authenticated;
COMMIT;
