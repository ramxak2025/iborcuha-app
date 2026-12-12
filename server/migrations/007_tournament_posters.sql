ALTER TABLE tournaments
    ADD COLUMN poster_url text CHECK (poster_url LIKE 'https://%'),
    ADD COLUMN poster_thumbnail_url text CHECK (poster_thumbnail_url LIKE 'https://%'),
    ADD COLUMN poster_priority_at timestamptz,
    ADD COLUMN poster_next_attempt_at timestamptz NOT NULL DEFAULT now(),
    ADD CHECK (poster_thumbnail_url IS NULL OR poster_url IS NOT NULL);

CREATE TABLE tournament_poster_cache (
    tournament_id text PRIMARY KEY REFERENCES tournaments(id) ON DELETE CASCADE,
    source_url text NOT NULL CHECK (source_url LIKE 'https://shakasports.com/images/%'),
    version text NOT NULL CHECK (version ~ '^[a-f0-9]{64}$'),
    content_type text NOT NULL CHECK (content_type IN ('image/jpeg','image/png','image/webp')),
    content bytea NOT NULL CHECK (octet_length(content) BETWEEN 12 AND 1000000)
);

UPDATE tournament_sources SET next_attempt_at=now(),attempt_id=NULL WHERE NOT last_attempt_failed;
