ALTER TABLE tournaments
    ADD COLUMN poster_thumbnail_next_attempt_at timestamptz NOT NULL DEFAULT now();

-- Retain the single-poster cache and its conflict target for the previous worker during rollback.
CREATE TABLE tournament_poster_variants (
    tournament_id text NOT NULL REFERENCES tournaments(id) ON DELETE CASCADE,
    source_url text NOT NULL CHECK (source_url LIKE 'https://shakasports.com/images/%'),
    version text NOT NULL CHECK (version ~ '^[a-f0-9]{64}$'),
    content_type text NOT NULL CHECK (content_type IN ('image/jpeg','image/png','image/webp')),
    content bytea NOT NULL CHECK (octet_length(content) BETWEEN 12 AND 6291456),
    PRIMARY KEY (tournament_id, source_url)
);

INSERT INTO tournament_poster_variants (tournament_id,source_url,version,content_type,content)
    SELECT tournament_id,source_url,version,content_type,content FROM tournament_poster_cache;

UPDATE tournament_sources SET next_attempt_at=now()
    WHERE id IN ('shaka', 'acbjj') AND attempt_id IS NULL AND NOT last_attempt_failed;
