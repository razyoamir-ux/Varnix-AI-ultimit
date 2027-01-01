# Varnix Full Backup

The repository's GitHub Actions workflow `.github/workflows/backup-varnix.yml` creates an encrypted downloadable backup. It includes the website source, full Git history, public database roles/schema/data, Auth and Storage schema/data, deployed Edge Function source, and private Storage object files.

## One-time setup (do not send credentials in chat)

In the GitHub repository, open **Settings → Secrets and variables → Actions → New repository secret** and add:

- `SUPABASE_DB_URL`: PostgreSQL connection string from the Supabase dashboard's **Connect** panel. Use the database password privately; a session-pooler URL is suitable for GitHub-hosted runners.
- `SUPABASE_ACCESS_TOKEN`: Supabase personal access token used by the workflow to download deployed Edge Functions.
- `SUPABASE_SERVICE_ROLE_KEY`: project server-side service-role key, used only to read private Storage objects.
- `BACKUP_ENCRYPTION_PASSWORD`: a long, unique password saved offline. The archive is encrypted with GPG AES-256.

Never put these values in source files, issues, commits, or chat. Because the backup contains private user data and password hashes, have a parent/guardian or trusted adult help manage the secrets and keep the archive private.

## Run the backup

Open **Actions → Varnix Full Backup → Run workflow**. When it succeeds, open the run and download the `varnix-full-backup` artifact. Keep the encryption password separately. GitHub keeps the artifact for 30 days, so download it to a safe local drive.

## What is and is not included

The workflow exports:
- Repository source and full Git history.
- Public database roles, schema and data.
- Auth and Storage schema plus their data, using PostgreSQL 17 `pg_dump` (the Supabase CLI's standard database dump intentionally omits these managed schemas).
- Deployed Edge Function source.
- Actual files from Storage buckets.

It does **not** export Supabase Vault secret values, SMTP configuration, OAuth provider secrets, JWT signing keys, or external provider credentials. Reconfigure those privately on the destination server.

## Restore warning

A static website upload alone will not restore chat, login, user data, or AI functions. Restore into a compatible self-hosted Supabase installation and review the generated restore notes carefully. The Auth/Storage schema dump is for reference and compatibility review; do not blindly replace the destination's managed Auth/Storage schema. Restore data only after matching the self-hosted Supabase version and reviewing dependencies, policies, triggers and extensions. Test login, chat, images, purchases, uploads, RLS and admin features before switching DNS.
