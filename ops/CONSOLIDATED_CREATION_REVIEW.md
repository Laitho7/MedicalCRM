# Consolidated creation review

Retry is disabled in the entry point until the read-only verifier is reviewed.
No production connection or migration was performed during implementation.

## Read-only post-attempt command (repository root)

```powershell
& .\backend\venv\Scripts\python.exe .\ops\verify_consolidated_attempt_read_only.py
if ($LASTEXITCODE -ne 0) { throw 'Verification failed; stop. Do not retry apply.' }
```

The script always prompts for the PostgreSQL URL using getpass, ignores environment
credentials, loads only the exact approved preflight bytes, and verifies 43 rows.
It runs REPEATABLE READ READ ONLY and rolls back. Its report is
`reconciliation/consolidated-add-candidate-apply-verification/post-attempt-read-only.json`.
No candidate matches is not proof that the previous transaction rolled back.
CONFIRMED_UNCHANGED requires an actual pre-attempt full CRM/auth snapshot supplied
through `--before-snapshot`, matching the preflight hash, an identical current
snapshot, and no possible candidate matches. Without that evidence the outcome
is UNCERTAIN_REQUIRES_REVIEW. Do not use a newly captured snapshot as a historical one.
Sequence increments are not evidence of committed customer inserts.

## Model and constraint review

| Fields | Creation behavior |
| --- | --- |
| Doctor/Pharmacy ID | Auto-generated primary key |
| name | Required approved source value, max 150; no inferred default |
| representative, area | Frozen positive IDs required despite nullable models; full_clean verifies foreign keys |
| rating | Explicit frozen A+/A/B/C/UNRATED required; model default B never substitutes for absent source rating |
| operational_status | OPERATIONAL_STATUS_ACTIVE from models, canonical stored value ACTIVE, max 32 |
| interested_in_social_media | ORM model default False, non-null |
| is_supportive | ORM model default None, nullable; allow this database value despite blank=False form validation |
| phone | Explicit source value or null, max 50 |
| address | Explicit source value or null |
| Doctor specialty | Explicit source value or null, max 150 |
| Doctor profile, nearest pharmacy | Nullable, left empty; foreign keys unchanged |
| Doctor related pharmacies | No relationships added; existing through-table rows preserved |
| Doctor clinic_hours, location_notes | Nullable, left empty |
| Pharmacy pharmacist_name | Nullable, left empty, max 150 |
| operational_status_note, not_supportive_reason | Nullable, left empty |

Neither Doctor nor Pharmacy has a model Meta check/unique constraint beyond primary
and foreign keys in the inspected migration chain through 0020. All declared field,
unique and check validators run before creation. New required fields without an
approved value or explicit model/database default exclude the row with a reason;
the batch aborts, rather than silently shrinking the approved 43-row scope.
Runtime PostgreSQL introspection refuses unknown non-null columns without defaults.
Unanticipated database constraints also abort the atomic transaction. Live schema
has not been inspected here; database-specific checks remain unexecuted.

ORM force_insert supplies all model defaults. Production runs require the approved
hash, exclusions, 43/27/16 scope, fresh matching backup manifest/archive, archive
listing verification and exact confirmation. No raw customer INSERT remains.
The transaction locks CRM/auth tables, validates all rows and duplicate identities
before inserts, and compares complete CRM/auth rows, including reports, dates,
gifts, notifications, events and M2M links before committing. It verifies actual
created fields and repeats preservation verification read-only after commit.
Concurrent legitimate changes after commit can cause verification to fail; this
is an uncertain outcome requiring investigation, not permission to retry.

Tests run in a migrated in-memory SQLite database using isolated settings without
loading .env. They create 27 Doctors and 16 Pharmacies, verify defaults and existing
records, force a real NOT NULL failure after a successful insert, and simulate a
report mutation to verify rollback. PostgreSQL locking/schema paths have not been
executed against production.
