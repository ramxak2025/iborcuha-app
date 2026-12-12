CREATE TABLE tournament_sources (
    id text PRIMARY KEY,
    name text NOT NULL,
    last_success_at timestamptz,
    last_attempt_failed boolean NOT NULL DEFAULT false,
    next_attempt_at timestamptz NOT NULL DEFAULT now(),
    attempt_id uuid
);

INSERT INTO tournament_sources (id,name) VALUES
    ('shaka','Shaka Sports'),
    ('acbjj','ACBJJ'),
    ('sambo-russia','Всероссийская федерация самбо'),
    ('judo-russia','Федерация дзюдо Пензенской области · календарь ФДР');

CREATE TABLE tournaments (
    id text PRIMARY KEY,
    source_id text NOT NULL REFERENCES tournament_sources(id),
    source_key text NOT NULL,
    title text NOT NULL,
    sports text[] NOT NULL CHECK (cardinality(sports)>0 AND sports <@ ARRAY['bjj','grappling','sambo','judo','jujitsu','wrestling']),
    starts_on date NOT NULL,
    ends_on date CHECK (ends_on>=starts_on),
    location text,
    source_url text NOT NULL CHECK (source_url LIKE 'https://%'),
    organizer text,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (source_id,source_key)
);

CREATE INDEX tournaments_end_day ON tournaments ((COALESCE(ends_on,starts_on)));
