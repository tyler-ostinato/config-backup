# Claude Instructions — config-backup

## Purpose

Daily CronJob that syncs app config directories from six homelab apps (radarr, sonarr, prowlarr, qbittorrent, home-assistant, jellyfin) to a private GCS bucket. Runs at 03:00 UTC in the `config-backup` namespace of the local kind cluster.

Also includes a local `restore.sh` script for restoring any app's configs from GCS back to the host machine.

## File Structure

```
~/development/config-backup/
├── CLAUDE.md              ← this file
├── README.md              ← user-facing GCS setup guide
├── .env.example           ← credential template (copy to .env, never commit)
├── .gitignore             ← excludes .env and gcs-key.json
├── justfile               ← deploy, secret, run-now, logs, teardown
├── restore.sh             ← local restore script (all apps or single app)
└── k8s/
    ├── namespace.yaml     ← Namespace: config-backup
    ├── configmap.yaml     ← ConfigMap: config-backup-filter (rclone filter rules)
    └── cronjob.yaml       ← CronJob: config-backup (schedule: 0 3 * * *)
```

## Conventions (matches cluster-wide rules in ~/development/kubernetes/CLAUDE.md)

| Thing | Value |
|---|---|
| Kubernetes namespace | `config-backup` |
| Secret names | `config-backup-env` (env vars), `config-backup-gcs-key` (key file) |
| Image | `rclone/rclone:latest` (no custom Dockerfile) |
| Cluster context | `kind-kind` |
| Secret creation | Imperatively via `just secret` (never a secret.yaml) |

## Credentials

Two files are required locally (both gitignored):
- `.env` — rclone env vars + bucket name (copy from `.env.example`)
- `gcs-key.json` — GCS service account JSON key (download from GCP console)

The `just secret` recipe creates two Kubernetes Secrets (kubectl does not allow `--from-env-file` and `--from-file` in the same command):
- `config-backup-env` — env vars injected via `envFrom: secretRef` in the CronJob
- `config-backup-gcs-key` — JSON key file projected as `/secrets/gcs-key.json` via a volume mount

## rclone Remote Naming

The remote is named `remote`. rclone env vars follow the pattern `RCLONE_CONFIG_<REMOTE_NAME>_<KEY>`:
- `RCLONE_CONFIG_REMOTE_TYPE=google cloud storage`
- `RCLONE_CONFIG_REMOTE_PROJECT_NUMBER=<gcp-project-id>`
- `RCLONE_CONFIG_REMOTE_SERVICE_ACCOUNT_FILE=/secrets/gcs-key.json`

The sync commands in `cronjob.yaml` use `remote:${BACKUP_BUCKET}/<app>`.

## Updating Filter Rules

To change which files are excluded from backups:
1. Edit `k8s/configmap.yaml` — update the `filter.txt` data key
2. Run `just deploy` to re-apply the ConfigMap
3. The next CronJob run will use the updated rules

## Adding a New App's configs/ to the Backup

1. Confirm the path is listed in `extraMounts` in `~/development/kubernetes/kind-config.yaml`
2. Add a new `hostPath` volume entry in `k8s/cronjob.yaml` under `spec.jobTemplate.spec.template.spec.volumes`
3. Add a corresponding `volumeMount` in the container spec
4. Add a new `rclone sync` line in the container `args` script
5. Run `just deploy`

## Justfile Recipes

| Recipe | What it does |
|---|---|
| `just deploy` | `kubectl apply -f k8s/` — applies all manifests |
| `just secret` | Creates/updates `config-backup-env` secret from `.env` + `gcs-key.json` |
| `just run-now` | Creates a one-off Job from the CronJob for immediate testing |
| `just logs` | Streams logs from the most recently created pod |
| `just teardown` | Deletes all resources from the cluster |

## Hostpath Volume Sources

The entire `~/development/` directory is already mounted into the kind node via a single `extraMounts` entry in `kind-config.yaml` — no per-app entries are needed and no cluster reset is required when adding new apps.

| App | Host path | Pod mount path | GCS prefix |
|---|---|---|---|
| radarr | `~/development/radarr/configs` | `/source/radarr` | `radarr/` |
| sonarr | `~/development/sonarr/configs` | `/source/sonarr` | `sonarr/` |
| prowlarr | `~/development/prowlarr/configs` | `/source/prowlarr` | `prowlarr/` |
| qbittorrent | `~/development/qbittorrent/configs` | `/source/qbittorrent` | `qbittorrent/` |
| home-assistant (config) | `~/development/home-assistant/config` | `/source/home-assistant/config` | `home-assistant/config/` |
| home-assistant (data) | `~/development/home-assistant/data` | `/source/home-assistant/data` | `home-assistant/data/` |
| jellyfin | `~/development/jellyfin/configs` | `/source/jellyfin` | `jellyfin/` |

### home-assistant/data layout

The `data/` directory is a shared mount used by multiple sub-apps. After the one-time mosquitto migration (see below), it contains:

```
data/
├── govee2mqtt/      ← govee2mqtt SQLite cache + IoT certs
├── homeassistant/   ← HA core registry files (entities, areas, config entries, etc.)
├── matter-server/   ← Matter server credentials and chip config
└── mosquitto/       ← mosquitto MQTT broker persistence DB (data/ subdir only)
```

The entire `data/` directory is backed up as one unit. The mosquitto `log/` subdirectory is excluded via filter rules.

### mosquitto migration (one-time prerequisite)

Before deploying the updated backup CronJob, `mosquitto/` must be moved from its current standalone location into `data/`:

```bash
mv ~/development/home-assistant/mosquitto ~/development/home-assistant/data/mosquitto
```

Then update the two hostPath entries in `~/development/home-assistant/k8s/pvc.yaml`:
- `mosquitto-data` PV: change path from `.../home-assistant/mosquitto/data` → `.../home-assistant/data/mosquitto/data`
- `mosquitto-log` PV: change path from `.../home-assistant/mosquitto/log` → `.../home-assistant/data/mosquitto/log`

Then restart the mosquitto pod:
```bash
kubectl rollout restart deployment/mosquitto -n home-assistant --context kind-kind
```

> mosquitto's `config/` directory is served from a Kubernetes ConfigMap and is not backed up from the filesystem.

## Excluded Files (filter rules)

| Pattern | Reason |
|---|---|
| `*.pid`, `lockfile`, `ipc-socket` | Runtime-only, meaningless after restart |
| `*.db-shm`, `*.db-wal` | SQLite WAL/shared-memory — unsafe to back up mid-write |
| `logs/**` | Logs are ephemeral, not needed for restore |
| `Sentry/**`, `asp/**` | Telemetry/crash data, not needed for restore |
| `MediaCover/**` | Image cache re-downloaded automatically — large, unnecessary |
| `GeoDB/**` | GeoIP database re-downloaded automatically |
| `.cache/**` | Application cache, re-built automatically |
| `home-assistant.log*` | HA log files — ephemeral |
| `tts/**` | TTS audio cache — re-generated automatically |
| `deps/**` | Python dependencies — re-installed automatically on HA startup |
| `*/log/**` | Covers mosquitto log subdir and any other log directories |
| `transcodes/**` | Jellyfin temp transcode files — large, ephemeral |
| `metadata/**` | Jellyfin artwork (posters/backdrops) — re-downloaded automatically by library scan |
| `hacs_frontend/**` | HACS compiled JS/CSS frontend — re-downloaded by HACS on startup |

The main SQLite databases (`radarr.db`, `sonarr.db`, `home-assistant_v2.db`, `jellyfin.db`, etc.) ARE included — they are the primary restore artifact.

## Restore Script

`restore.sh` is a local bash script for pulling configs from GCS back to the host. It requires:
- `rclone` installed locally
- `gcs-key.json` present at `~/development/config-backup/gcs-key.json`
- `.env` sourced for `BACKUP_BUCKET`

Usage:
```bash
./restore.sh           # interactive: prompts to restore all or a single app
./restore.sh all       # restore all apps
./restore.sh radarr    # restore single app (radarr, sonarr, prowlarr, qbittorrent,
                       #   home-assistant/config, home-assistant/data, jellyfin)
```

The script uses `rclone copy` (not sync) so it will not delete local files not present in GCS.
