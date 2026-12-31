-- Akari v1, migration 1, empty database only. Times are UTC milliseconds.
PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;
PRAGMA synchronous = FULL;
BEGIN IMMEDIATE;
CREATE TABLE account (
  id INTEGER PRIMARY KEY CHECK(id=1), akari_id TEXT NOT NULL UNIQUE,
  actor_id TEXT NOT NULL UNIQUE, issuer TEXT NOT NULL, subject TEXT NOT NULL,
  created_at INTEGER NOT NULL
) STRICT;
CREATE TABLE sessions (
  token_digest BLOB PRIMARY KEY, actor_id TEXT NOT NULL REFERENCES account(actor_id),
  csrf_digest BLOB NOT NULL, created_at INTEGER NOT NULL, touched_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL, revoked_at INTEGER
) STRICT;
CREATE INDEX sessions_expiry ON sessions(expires_at);
CREATE TABLE content (
  id TEXT PRIMARY KEY, owner TEXT NOT NULL CHECK(owner IN ('owner','akari','system')),
  scope TEXT NOT NULL CHECK(scope IN ('private','shared','self')),
  purposes TEXT NOT NULL CHECK(json_valid(purposes)), body TEXT,
  created_at INTEGER NOT NULL, expires_at INTEGER, revoked_at INTEGER,
  CHECK((revoked_at IS NULL AND body IS NOT NULL) OR (revoked_at IS NOT NULL AND body IS NULL))
) STRICT;
CREATE TABLE dependencies (
  parent_id TEXT NOT NULL REFERENCES content, child_id TEXT NOT NULL REFERENCES content,
  PRIMARY KEY(parent_id,child_id), CHECK(parent_id<>child_id)
) STRICT;
CREATE INDEX dependencies_child ON dependencies(child_id);
CREATE TRIGGER dependencies_no_cycle BEFORE INSERT ON dependencies BEGIN
  SELECT RAISE(ABORT,'dependency cycle') WHERE EXISTS (
    WITH RECURSIVE descendants(id) AS (
      SELECT NEW.child_id
      UNION
      SELECT d.child_id FROM dependencies d JOIN descendants r ON d.parent_id=r.id
    )
    SELECT 1 FROM descendants WHERE id=NEW.parent_id
  );
END;
CREATE TRIGGER dependencies_no_update BEFORE UPDATE ON dependencies BEGIN
  SELECT RAISE(ABORT,'replace dependency through delete and insert');
END;
CREATE TABLE revocations (
  seq INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, target_id TEXT NOT NULL,
  revision INTEGER NOT NULL, revoked_at INTEGER NOT NULL, exported_at INTEGER,
  UNIQUE(kind,target_id,revision)
) STRICT;
CREATE TABLE control (
  id INTEGER PRIMARY KEY CHECK(id=1), revision INTEGER NOT NULL CHECK(revision>0),
  stop_generation INTEGER NOT NULL DEFAULT 0, stopped INTEGER NOT NULL CHECK(stopped IN (0,1)),
  autonomy INTEGER NOT NULL CHECK(autonomy IN (0,1)), contact TEXT NOT NULL CHECK(contact IN ('all','requested','none')),
  zone TEXT NOT NULL, window_start INTEGER CHECK(window_start BETWEEN 0 AND 1439),
  window_end INTEGER CHECK(window_end BETWEEN 0 AND 1439), override_until INTEGER,
  restore_contact TEXT CHECK(restore_contact IN ('all','requested','none')),
  CHECK((override_until IS NULL)=(restore_contact IS NULL)),
  CHECK((window_start IS NULL)=(window_end IS NULL)), CHECK(window_start<>window_end)
) STRICT;
CREATE TABLE self_state (
  id INTEGER PRIMARY KEY CHECK(id=1), revision INTEGER NOT NULL, evaluated_at INTEGER NOT NULL,
  profile_revision INTEGER NOT NULL, profile_ref TEXT REFERENCES content,
  energy REAL NOT NULL CHECK(energy BETWEEN 0 AND 1), mood REAL NOT NULL CHECK(mood BETWEEN -1 AND 1),
  focus_ref TEXT REFERENCES content, needs TEXT NOT NULL CHECK(json_valid(needs))
) STRICT;
CREATE TABLE traits (
  scope TEXT NOT NULL CHECK(scope IN ('temperament','value','preference','habit','relationship','confidence')),
  subject_id TEXT NOT NULL, axis TEXT NOT NULL,
  initial REAL NOT NULL CHECK(initial BETWEEN 0 AND 1), current REAL NOT NULL CHECK(current BETWEEN 0 AND 1),
  plasticity REAL NOT NULL CHECK(plasticity BETWEEN 0 AND 1), config_revision INTEGER NOT NULL,
  PRIMARY KEY(scope,subject_id,axis)
) STRICT;
CREATE TABLE threads (
  id TEXT PRIMARY KEY, title_ref TEXT NOT NULL REFERENCES content, space_id TEXT NOT NULL,
  revision INTEGER NOT NULL, last_answered INTEGER NOT NULL DEFAULT 0, updated_at INTEGER NOT NULL,
  constraints_ref TEXT REFERENCES content
) STRICT;
CREATE TABLE inbox (
  seq INTEGER PRIMARY KEY AUTOINCREMENT, source TEXT NOT NULL, source_id TEXT NOT NULL,
  actor_id TEXT NOT NULL, thread_id TEXT REFERENCES threads, kind TEXT NOT NULL,
  body_ref TEXT REFERENCES content, occurred_at INTEGER NOT NULL, zone TEXT NOT NULL, received_at INTEGER NOT NULL,
  priority INTEGER NOT NULL, generation INTEGER NOT NULL, processed_at INTEGER,
  UNIQUE(source,source_id)
) STRICT;
CREATE INDEX inbox_ready ON inbox(priority,seq) WHERE processed_at IS NULL;
CREATE TABLE receipts (
  id TEXT PRIMARY KEY, actor_id TEXT NOT NULL REFERENCES account(actor_id), idempotency_key TEXT NOT NULL,
  request_digest BLOB NOT NULL, input_seq INTEGER NOT NULL REFERENCES inbox,
  state TEXT NOT NULL CHECK(state IN ('accepted','running','done','cancelled','failed')),
  revision INTEGER NOT NULL, response_status INTEGER NOT NULL, response_ref TEXT REFERENCES content,
  result_ref TEXT REFERENCES content, created_at INTEGER NOT NULL, UNIQUE(actor_id,idempotency_key)
) STRICT;
CREATE TABLE messages (
  id TEXT PRIMARY KEY, thread_id TEXT NOT NULL REFERENCES threads, sequence INTEGER NOT NULL,
  role TEXT NOT NULL CHECK(role IN ('owner','akari','system')), body_ref TEXT NOT NULL REFERENCES content,
  receipt_id TEXT REFERENCES receipts, reply_to TEXT, created_at INTEGER NOT NULL,
  UNIQUE(thread_id,sequence), UNIQUE(thread_id,id), FOREIGN KEY(thread_id,reply_to) REFERENCES messages(thread_id,id)
) STRICT;
CREATE TABLE emotions (
  input_seq INTEGER NOT NULL REFERENCES inbox, target_id TEXT NOT NULL, kind TEXT NOT NULL,
  cause_ref TEXT NOT NULL REFERENCES content, intensity REAL NOT NULL CHECK(intensity BETWEEN 0 AND 1),
  updated_at INTEGER NOT NULL, PRIMARY KEY(input_seq,target_id,kind)
) STRICT;
CREATE TABLE memories (
  id TEXT PRIMARY KEY, revision INTEGER NOT NULL, subject_id TEXT NOT NULL, kind TEXT NOT NULL,
  source_seq INTEGER NOT NULL REFERENCES inbox, body_ref TEXT NOT NULL REFERENCES content,
  confidence REAL NOT NULL CHECK(confidence BETWEEN 0 AND 1), occurred_at INTEGER NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('active','superseded','forgotten')), supersedes TEXT REFERENCES memories
) STRICT;
CREATE INDEX memories_active ON memories(subject_id,occurred_at DESC) WHERE status='active';
CREATE TABLE evidence (
  id TEXT PRIMARY KEY, source_seq INTEGER NOT NULL REFERENCES inbox, source_ref TEXT NOT NULL REFERENCES content,
  scope TEXT NOT NULL, subject_id TEXT NOT NULL, axis TEXT NOT NULL, context_id TEXT NOT NULL, peer_id TEXT,
  target REAL NOT NULL CHECK(target BETWEEN 0 AND 1), reliability REAL NOT NULL CHECK(reliability BETWEEN 0 AND 1),
  plasticity REAL NOT NULL CHECK(plasticity BETWEEN 0 AND 1), rule_version INTEGER NOT NULL,
  config_revision INTEGER NOT NULL, before_value REAL NOT NULL CHECK(before_value BETWEEN 0 AND 1),
  after_value REAL NOT NULL CHECK(after_value BETWEEN 0 AND 1), invalidated_at INTEGER,
  FOREIGN KEY(scope,subject_id,axis) REFERENCES traits, UNIQUE(source_seq,scope,subject_id,axis)
) STRICT;
CREATE TABLE goals (
  id TEXT PRIMARY KEY, revision INTEGER NOT NULL, origin TEXT NOT NULL CHECK(origin IN ('self','owner')),
  thread_id TEXT REFERENCES threads, detail_ref TEXT NOT NULL REFERENCES content, checkpoint_ref TEXT REFERENCES content,
  status TEXT NOT NULL CHECK(status IN ('proposed','accepted','waiting','active','paused','completed','cancelled','declined','expired','failed')),
  updated_at INTEGER NOT NULL
) STRICT;
CREATE TABLE artifacts (
  artifact_id TEXT NOT NULL, version INTEGER NOT NULL, goal_id TEXT NOT NULL REFERENCES goals,
  body_ref TEXT NOT NULL REFERENCES content, created_at INTEGER NOT NULL, PRIMARY KEY(artifact_id,version)
) STRICT;
CREATE TABLE commitments (
  id TEXT PRIMARY KEY, goal_id TEXT NOT NULL UNIQUE REFERENCES goals, revision INTEGER NOT NULL,
  actor_id TEXT NOT NULL REFERENCES account(actor_id), instruction_ref TEXT NOT NULL REFERENCES content,
  schedule TEXT NOT NULL CHECK(json_valid(schedule)), zone TEXT NOT NULL, created_at INTEGER NOT NULL
) STRICT;
CREATE TABLE occurrences (
  commitment_id TEXT NOT NULL REFERENCES commitments, occurrence INTEGER NOT NULL CHECK(occurrence>0),
  revision INTEGER NOT NULL, due_at INTEGER NOT NULL, expires_at INTEGER NOT NULL CHECK(expires_at>due_at),
  state TEXT NOT NULL CHECK(state IN ('pending','held','delivered','cancelled','expired','failed')),
  body_ref TEXT NOT NULL REFERENCES content, PRIMARY KEY(commitment_id,occurrence)
) STRICT;
CREATE TABLE wakeups (
  owner_kind TEXT NOT NULL, owner_id TEXT NOT NULL, generation INTEGER NOT NULL,
  occurrence INTEGER NOT NULL, due_at INTEGER NOT NULL, expires_at INTEGER, consumed_at INTEGER,
  PRIMARY KEY(owner_kind,owner_id,generation,occurrence)
) STRICT;
CREATE INDEX wakeups_next ON wakeups(due_at) WHERE consumed_at IS NULL;
CREATE TABLE jobs (
  id TEXT PRIMARY KEY, input_seq INTEGER NOT NULL REFERENCES inbox, purpose TEXT NOT NULL, attempt INTEGER NOT NULL,
  versions TEXT NOT NULL CHECK(json_valid(versions)), deadline INTEGER NOT NULL, lease_until INTEGER,
  state TEXT NOT NULL CHECK(state IN ('ready','running','done','failed','cancelled')),
  output_ref TEXT REFERENCES content, UNIQUE(input_seq,purpose,attempt)
) STRICT;
CREATE TABLE grants (
  id TEXT PRIMARY KEY, revision INTEGER NOT NULL, scope TEXT NOT NULL CHECK(scope IN ('model','autonomy','notify')),
  target_id TEXT NOT NULL, target_revision INTEGER NOT NULL CHECK(target_revision>0),
  conditions_ref TEXT NOT NULL REFERENCES content, source_seq INTEGER NOT NULL REFERENCES inbox,
  valid_until INTEGER, revoked_at INTEGER
) STRICT;
CREATE TABLE operations (
  id TEXT PRIMARY KEY, commitment_id TEXT NOT NULL, occurrence INTEGER NOT NULL,
  revision INTEGER NOT NULL, step TEXT NOT NULL, grant_id TEXT NOT NULL REFERENCES grants,
  state TEXT NOT NULL CHECK(state IN ('queued','started','accepted','succeeded','failed','unknown','cancelled')),
  result_ref TEXT REFERENCES content, updated_at INTEGER NOT NULL,
  FOREIGN KEY(commitment_id,occurrence) REFERENCES occurrences,
  UNIQUE(commitment_id,occurrence,revision,step)
) STRICT;
CREATE TABLE notifications (
  id TEXT PRIMARY KEY, commitment_id TEXT NOT NULL, occurrence INTEGER NOT NULL, purpose TEXT NOT NULL,
  revision INTEGER NOT NULL, actor_id TEXT NOT NULL REFERENCES account(actor_id),
  body_ref TEXT NOT NULL REFERENCES content, delivered_at INTEGER NOT NULL, read_at INTEGER,
  CHECK(read_at IS NULL OR read_at>=delivered_at),
  FOREIGN KEY(commitment_id,occurrence) REFERENCES occurrences, UNIQUE(commitment_id,occurrence,purpose)
) STRICT;
CREATE INDEX notifications_lookup ON notifications(delivered_at DESC,id);
CREATE TABLE budget_limits (
  bucket TEXT PRIMARY KEY CHECK(bucket IN ('total','owner','self')),
  day_limit INTEGER NOT NULL CHECK(day_limit>=0), month_limit INTEGER NOT NULL CHECK(month_limit>=0),
  per_call INTEGER NOT NULL CHECK(per_call>=0), revision INTEGER NOT NULL
) STRICT;
-- The total limit is checked against the sum of all owner and self rows.
CREATE TABLE usage_ledger (
  job_id TEXT PRIMARY KEY REFERENCES jobs, bucket TEXT NOT NULL REFERENCES budget_limits CHECK(bucket IN ('owner','self')),
  reserved INTEGER NOT NULL CHECK(reserved>=0), actual INTEGER CHECK(actual>=0),
  tariff TEXT NOT NULL, reserved_at INTEGER NOT NULL, settled_at INTEGER, CHECK((actual IS NULL)=(settled_at IS NULL))
) STRICT;
CREATE INDEX usage_window ON usage_ledger(reserved_at,bucket);
CREATE TABLE changes (
  seq INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, resource_id TEXT NOT NULL,
  revision INTEGER NOT NULL, created_at INTEGER NOT NULL
) STRICT;
CREATE TABLE audit (
  seq INTEGER PRIMARY KEY AUTOINCREMENT, actor_id TEXT NOT NULL, action TEXT NOT NULL, target_id TEXT NOT NULL,
  outcome TEXT NOT NULL, reason_code TEXT NOT NULL, created_at INTEGER NOT NULL
) STRICT;
PRAGMA user_version=1;
COMMIT;
