ALTER TABLE accounts ALTER COLUMN email DROP NOT NULL;
UPDATE accounts SET email=NULL WHERE deleted_at IS NOT NULL;
ALTER TABLE accounts ADD CONSTRAINT accounts_live_email
  CHECK ((email IS NOT NULL) = (deleted_at IS NULL));

-- Earlier verification links were issued without attempt-bound credentials.
UPDATE auth_tokens SET used_at=now() WHERE purpose='verify' AND used_at IS NULL;
UPDATE delivery_outbox SET discarded_at=now(),payload='{}'
  WHERE channel='mail' AND payload->>'purpose'='verify'
    AND delivered_at IS NULL AND discarded_at IS NULL;
UPDATE accounts SET password_hash='',name='Аккаунт ожидает подтверждения',
  is_coach=false,preferred_role='athlete'
  WHERE verified_at IS NULL AND deleted_at IS NULL;

ALTER TABLE auth_tokens ADD COLUMN attempt_digest text,
  ADD COLUMN registration_password_hash text,
  ADD COLUMN registration_name text,
  ADD COLUMN registration_is_coach boolean;
ALTER TABLE auth_tokens ADD CONSTRAINT auth_tokens_registration_credentials CHECK (
  (purpose='verify' AND used_at IS NULL
    AND attempt_digest IS NOT NULL AND registration_password_hash IS NOT NULL
    AND registration_name IS NOT NULL AND registration_is_coach IS NOT NULL)
  OR (attempt_digest IS NULL AND registration_password_hash IS NULL
    AND registration_name IS NULL AND registration_is_coach IS NULL)
    AND (purpose='reset' OR used_at IS NOT NULL)
);
CREATE UNIQUE INDEX auth_tokens_pending_attempt ON auth_tokens(attempt_digest) WHERE used_at IS NULL;
