CREATE TABLE clubs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 160),
    city text NOT NULL CHECK (char_length(btrim(city)) BETWEEN 1 AND 160),
    archived_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE accounts ADD COLUMN club_id uuid REFERENCES clubs(id);
ALTER TABLE accounts ADD CONSTRAINT accounts_club_coach CHECK (club_id IS NULL OR is_coach);
CREATE INDEX accounts_club ON accounts(club_id) WHERE club_id IS NOT NULL;
ALTER TABLE admin_audit ADD COLUMN club_id uuid REFERENCES clubs(id);
