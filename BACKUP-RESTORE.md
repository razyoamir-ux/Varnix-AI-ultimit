# Varnix Full Backup

The repository's GitHub Actions workflow `.github/workflows/backup-varnix.yml` creates an encrypted, downloadable backup. It includes the site source, full Git history, PostgreSQL dump, Auth records, deployed Edge Functions, and private Storage objects.

## One-time setup (do not send credentials in chat)

In the GitHub repository, open **Settings → Secrets and variables → Actions → New repository secret** and add:

- `SUPABASE_DB_URL`: the PostgreSQL connection string from the Supabase dashboard's **Connect** panel. Use the database password privately.
- `SUPABASE_ACCESS_TOKEN`: a Supabase personal access token used only by the workflow to download deployed Edge Functions.
- `SUPABASE_SERVICE_ROLE_KEY`: the project's server-side service-role key, used only to read private Storage objects.
- `BACKUP_ENCRYPTION_PASSWORD`: a long, unique password that you save offline. The archive is encrypted with AES-256.

Never put these values in source files, issues, commits, or chat. Because the backup contains user data and password hashes, ask a parent/guardian or trusted adult to help manage the secrets and keep the archive private.

## Run the backup

Open **Actions → Varnix Full Backup → Run workflow**. When it succeeds, open the run and download the `varnix-full-backup` artifact. Keep the encryption password separately. GitHub keeps the artifact for 30 days, so download it to a safe local drive.

## Important

A static website upload alone will not restore chat, login, user data, or AI functions. Use the included `README-RESTORE.txt` and the official Supabase platform-to-self-hosted guide. The archive includes database users and password hashes, but not Vault secret values, SMTP settings, OAuth provider secrets, JWT signing keys, or external provider credentials. Those must be reconfigured privately on the new server. Storage object bytes are included by the storage backup step.
