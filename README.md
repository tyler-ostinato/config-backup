# config-backup (retired)

This repo used to run a daily Kubernetes CronJob that synced homelab app
configs to GCS with rclone. It was retired on 2026-11-26.

Backups now run as rclone jobs in **system-manager**
(`~/development/system-manager`):

- Manage the jobs on the Backups page, at Settings → rclone, or through `/api/rclone/jobs`.
- Restore with `scripts/restore.sh` in the system-manager repo.
- The rclone config and GCS key are in `~/.config/rclone/`.

The old CronJob, ConfigMap, secrets and `config-backup` namespace have been
removed from the kind cluster. The old files are still in git history.
