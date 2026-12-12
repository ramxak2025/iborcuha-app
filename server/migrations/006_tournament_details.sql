ALTER TABLE tournaments
    ADD COLUMN facts jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(facts)='array'),
    ADD COLUMN registration_url text CHECK (registration_url LIKE 'https://%'),
    ADD COLUMN detail_facts jsonb CHECK (jsonb_typeof(detail_facts)='array'),
    ADD COLUMN detail_registration_url text CHECK (detail_registration_url LIKE 'https://%'),
    ADD COLUMN detail_registration_ends_on date,
    ADD COLUMN detail_checked_at timestamptz,
    ADD COLUMN detail_priority_at timestamptz,
    ADD COLUMN detail_next_attempt_at timestamptz NOT NULL DEFAULT now();

ALTER TABLE tournament_sources ADD COLUMN detail_next_attempt_at timestamptz NOT NULL DEFAULT now();

CREATE TABLE tournament_origin_requests (
    origin text PRIMARY KEY,
    next_request_at timestamptz NOT NULL
);

-- Respect a request by the previous worker during the release switch.
INSERT INTO tournament_origin_requests VALUES ('https://shakasports.com',now()+interval '60 seconds');

-- Refresh existing entries on the first new worker pass while preserving any requested backoff.
UPDATE tournament_sources SET next_attempt_at=now(),attempt_id=NULL WHERE NOT last_attempt_failed;
