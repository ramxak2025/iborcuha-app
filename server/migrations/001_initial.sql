CREATE TABLE accounts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    email text NOT NULL UNIQUE,
    password_hash text NOT NULL,
    name text NOT NULL,
    phone text,
    is_coach boolean NOT NULL DEFAULT false,
    is_superadmin boolean NOT NULL DEFAULT false,
    preferred_role text NOT NULL DEFAULT 'athlete' CHECK (preferred_role IN ('athlete','coach')),
    verified_at timestamptz,
    disabled_at timestamptz,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (preferred_role != 'coach' OR is_coach)
);

CREATE TABLE auth_tokens (
    digest text PRIMARY KEY,
    account_id uuid NOT NULL REFERENCES accounts(id),
    purpose text NOT NULL CHECK (purpose IN ('verify','reset')),
    expires_at timestamptz NOT NULL,
    used_at timestamptz
);
CREATE INDEX auth_tokens_account ON auth_tokens(account_id, purpose);

CREATE TABLE sessions_auth (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id uuid NOT NULL REFERENCES accounts(id),
    channel text NOT NULL CHECK (channel IN ('native','admin')),
    csrf_token text,
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz
);
CREATE INDEX sessions_auth_account ON sessions_auth(account_id);
CREATE TABLE refresh_tokens (
    digest text PRIMARY KEY,
    session_id uuid NOT NULL REFERENCES sessions_auth(id) ON DELETE CASCADE,
    rotated_at timestamptz
);
CREATE TABLE access_tokens (
    digest text PRIMARY KEY,
    session_id uuid NOT NULL REFERENCES sessions_auth(id) ON DELETE CASCADE,
    expires_at timestamptz NOT NULL
);
CREATE INDEX access_tokens_session ON access_tokens(session_id);
CREATE INDEX refresh_tokens_session ON refresh_tokens(session_id);

CREATE TABLE connections (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    coach_id uuid NOT NULL REFERENCES accounts(id),
    athlete_id uuid NOT NULL REFERENCES accounts(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    revoked_at timestamptz,
    UNIQUE (coach_id, athlete_id),
    CHECK (coach_id != athlete_id)
);
CREATE INDEX connections_athlete ON connections(athlete_id) WHERE revoked_at IS NULL;

CREATE TABLE training_groups (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    coach_id uuid NOT NULL REFERENCES accounts(id),
    name text NOT NULL,
    sport text NOT NULL,
    location text NOT NULL,
    schedule_text text NOT NULL,
    archived_at timestamptz,
    UNIQUE (id,coach_id)
);
CREATE INDEX groups_coach ON training_groups(coach_id);

CREATE TABLE group_members (
    group_id uuid NOT NULL,
    coach_id uuid NOT NULL,
    athlete_id uuid NOT NULL,
    PRIMARY KEY (group_id, athlete_id),
    FOREIGN KEY (group_id, coach_id) REFERENCES training_groups(id,coach_id),
    FOREIGN KEY (coach_id,athlete_id) REFERENCES connections(coach_id,athlete_id)
);
CREATE INDEX group_members_athlete ON group_members(athlete_id);

CREATE TABLE invitations (
    digest text PRIMARY KEY,
    coach_id uuid NOT NULL REFERENCES accounts(id),
    group_id uuid,
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz,
    FOREIGN KEY (group_id,coach_id) REFERENCES training_groups(id,coach_id)
);

CREATE TABLE training_sessions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id uuid NOT NULL,
    coach_id uuid NOT NULL,
    starts_at timestamptz NOT NULL,
    ends_at timestamptz NOT NULL,
    location text NOT NULL,
    status text NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','cancelled')),
    UNIQUE (id,coach_id),
    FOREIGN KEY (group_id,coach_id) REFERENCES training_groups(id,coach_id),
    CHECK (ends_at > starts_at)
);
CREATE INDEX sessions_coach ON training_sessions(coach_id,starts_at);
CREATE INDEX sessions_group ON training_sessions(group_id,starts_at);

CREATE TABLE memberships (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    coach_id uuid NOT NULL,
    athlete_id uuid NOT NULL,
    group_id uuid,
    title text NOT NULL,
    type text NOT NULL,
    price_minor integer NOT NULL CHECK (price_minor >= 0),
    starts_on date NOT NULL,
    ends_on date,
    visits_total integer,
    visits_remaining integer,
    UNIQUE (id,coach_id,athlete_id),
    FOREIGN KEY (coach_id,athlete_id) REFERENCES connections(coach_id,athlete_id),
    FOREIGN KEY (group_id,coach_id) REFERENCES training_groups(id,coach_id),
    CHECK (ends_on IS NULL OR ends_on >= starts_on),
    CHECK (
        (type = 'period' AND ends_on IS NOT NULL AND visits_total IS NULL AND visits_remaining IS NULL)
        OR (type = 'visits' AND visits_total IS NOT NULL AND visits_remaining IS NOT NULL
            AND visits_total > 0 AND visits_remaining BETWEEN 0 AND visits_total)
    )
);
CREATE INDEX memberships_account ON memberships(coach_id,athlete_id,starts_on);
CREATE INDEX memberships_athlete ON memberships(athlete_id);

CREATE TABLE payments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    membership_id uuid NOT NULL,
    coach_id uuid NOT NULL,
    athlete_id uuid NOT NULL,
    amount_minor integer NOT NULL CHECK (amount_minor >= 0),
    paid_at timestamptz NOT NULL,
    note text NOT NULL DEFAULT '',
    FOREIGN KEY (membership_id,coach_id,athlete_id) REFERENCES memberships(id,coach_id,athlete_id)
);
CREATE INDEX payments_coach ON payments(coach_id,paid_at);
CREATE INDEX payments_athlete ON payments(athlete_id,paid_at);

CREATE TABLE attendance (
    session_id uuid NOT NULL,
    coach_id uuid NOT NULL,
    athlete_id uuid NOT NULL,
    present boolean NOT NULL DEFAULT true,
    charged_membership_id uuid,
    accounting text NOT NULL CHECK (accounting IN ('period','visit','uncharged','absent')),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (session_id,athlete_id),
    FOREIGN KEY (session_id,coach_id) REFERENCES training_sessions(id,coach_id),
    FOREIGN KEY (coach_id,athlete_id) REFERENCES connections(coach_id,athlete_id),
    FOREIGN KEY (charged_membership_id,coach_id,athlete_id) REFERENCES memberships(id,coach_id,athlete_id),
    CHECK ((charged_membership_id IS NOT NULL) = (accounting = 'visit')),
    CHECK (present = (accounting != 'absent'))
);
CREATE INDEX attendance_athlete ON attendance(athlete_id,session_id);
CREATE TABLE visit_ledger (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    session_id uuid NOT NULL,
    coach_id uuid NOT NULL,
    athlete_id uuid NOT NULL,
    membership_id uuid NOT NULL,
    delta smallint NOT NULL CHECK (delta IN (-1, 1)),
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (session_id,athlete_id) REFERENCES attendance(session_id,athlete_id),
    FOREIGN KEY (membership_id,coach_id,athlete_id) REFERENCES memberships(id,coach_id,athlete_id)
);

CREATE TABLE financial_keys (
    coach_id uuid NOT NULL REFERENCES accounts(id),
    operation text NOT NULL,
    key uuid NOT NULL,
    request_digest text NOT NULL,
    response jsonb,
    PRIMARY KEY (coach_id,operation,key)
);

CREATE TABLE materials (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    coach_id uuid NOT NULL REFERENCES accounts(id),
    title text NOT NULL,
    url text NOT NULL,
    category text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (id,coach_id)
);
CREATE INDEX materials_coach ON materials(coach_id);
CREATE TABLE material_groups (
    material_id uuid NOT NULL,
    coach_id uuid NOT NULL,
    group_id uuid NOT NULL,
    PRIMARY KEY (material_id,group_id),
    FOREIGN KEY (material_id,coach_id) REFERENCES materials(id,coach_id) ON DELETE CASCADE,
    FOREIGN KEY (group_id,coach_id) REFERENCES training_groups(id,coach_id)
);

CREATE TABLE announcements (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    coach_id uuid NOT NULL REFERENCES accounts(id),
    title text NOT NULL,
    body text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (id,coach_id)
);
CREATE INDEX announcements_coach ON announcements(coach_id);
CREATE TABLE announcement_groups (
    announcement_id uuid NOT NULL,
    coach_id uuid NOT NULL,
    group_id uuid NOT NULL,
    PRIMARY KEY (announcement_id,group_id),
    FOREIGN KEY (announcement_id,coach_id) REFERENCES announcements(id,coach_id) ON DELETE CASCADE,
    FOREIGN KEY (group_id,coach_id) REFERENCES training_groups(id,coach_id)
);
CREATE TABLE announcement_reads (
    announcement_id uuid NOT NULL REFERENCES announcements(id) ON DELETE CASCADE,
    account_id uuid NOT NULL REFERENCES accounts(id),
    read_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (announcement_id,account_id)
);

CREATE TABLE progress_entries (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id uuid NOT NULL REFERENCES accounts(id),
    kind text NOT NULL CHECK (kind IN ('weight','rank','achievement')),
    value text NOT NULL,
    sport text,
    occurred_on date NOT NULL,
    note text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX progress_account ON progress_entries(account_id,occurred_on);

CREATE TABLE devices (
    token text PRIMARY KEY,
    account_id uuid NOT NULL REFERENCES accounts(id),
    session_id uuid NOT NULL REFERENCES sessions_auth(id) ON DELETE CASCADE,
    environment text NOT NULL CHECK (environment IN ('sandbox','production')),
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX devices_account ON devices(account_id);
CREATE INDEX devices_session ON devices(session_id);
CREATE TABLE notification_settings (
    account_id uuid PRIMARY KEY REFERENCES accounts(id),
    announcements boolean NOT NULL DEFAULT true,
    schedule boolean NOT NULL DEFAULT true,
    payments boolean NOT NULL DEFAULT true
);

CREATE TABLE delivery_outbox (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    channel text NOT NULL CHECK (channel IN ('mail','push')),
    account_id uuid NOT NULL REFERENCES accounts(id),
    payload jsonb NOT NULL,
    device_token text,
    attempts integer NOT NULL DEFAULT 0,
    next_attempt_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL,
    delivered_at timestamptz,
    discarded_at timestamptz,
    last_error text,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX outbox_pending ON delivery_outbox(channel,next_attempt_at)
    WHERE delivered_at IS NULL AND discarded_at IS NULL;

CREATE TABLE admin_audit (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    actor_id uuid NOT NULL REFERENCES accounts(id),
    target_id uuid REFERENCES accounts(id),
    action text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
