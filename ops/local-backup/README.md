# Local production PostgreSQL backup preparation

These scripts prepare a local-only backup workflow for Windows. They do not run automatically merely by being present in the repository.

State is stored outside Git at:

`%USERPROFILE%\Documents\MedicalCRM-Backups`

The setup script stores the external production `DATABASE_URL` as a Windows user-scoped DPAPI value. The URL is never printed, logged, committed, or passed as a command-line argument. The daily script creates a short-lived user-only `pgpass` file, forces `sslmode=require`, and removes it in `finally` cleanup.

The daily and local verification scripts resolve PostgreSQL tools from `PATH` first. If a tool is not there, they check `C:\Program Files\PostgreSQL\<configured-major-version>\bin\`. They then require each discovered tool's major version to be at least the configured production major version and fail with the searched location if no compatible executable is found.

## Files

- `setup-local-backup.ps1` — interactive, does not connect; prompts for the URL and known production PostgreSQL major version.
- `daily-local-backup.ps1` — creates a `-Fc` archive, verifies it with `pg_restore --list`, writes a SHA-256 manifest, and retains the latest 30 successful pairs.
- `verify-backup-archive.ps1` — local-only `pg_restore --list` check; it has no database URL input.
- `register-daily-backup-task.ps1` — creates a 02:00 local-time task for the current Windows user with `StartWhenAvailable`. It is not run by setup.

## Intended manual sequence

After reviewing the scripts and installing compatible PostgreSQL client tools separately, run setup manually from this directory. Then test one daily backup manually, inspect the sanitized log, and only then consider running the task-registration script manually.

Backups are written atomically: the archive is built under `tmp`, locally verified, hashed, and renamed into `archives`; only after that succeeds is the manifest renamed into `manifests`. Pruning older archives happens only after a successful archive and manifest have been created.

The scripts intentionally do not install tools, access Render, run migrations, create a task during preparation, or perform any restore operation that changes data.
