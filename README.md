# config-backup

Daily backup of homelab app configs to Google Cloud Storage (GCS), running as a Kubernetes CronJob in the local kind cluster.

**What gets backed up:**
- radarr, sonarr, prowlarr, qbittorrent — `configs/` directories (SQLite databases, XML configs, torrent resume files)
- home-assistant — `config/` directory (automations, blueprints, custom_components, SQLite DB) and `data/` directory (HA core registries, govee2mqtt cache + certs, matter-server credentials, mosquitto persistence DB)
- jellyfin — `configs/` directory (config XMLs, library database, plugins, metadata)

**Schedule:** 03:00 UTC daily.

---

## Setup Guide

### Step 1 — Create a GCP Project

1. Go to [console.cloud.google.com](https://console.cloud.google.com)
2. Click the project dropdown at the top → **New Project**
3. Enter a project name (e.g. `homelab`) and click **Create**
4. Note your **Project ID** (shown below the project name — looks like `homelab-123456`)

---

### Step 2 — Enable the Cloud Storage API

1. In your new project, go to **APIs & Services → Library**
2. Search for **Cloud Storage**
3. Click **Cloud Storage JSON API** → **Enable**

---

### Step 3 — Create a GCS Bucket

1. Go to **Cloud Storage → Buckets → Create**
2. **Name:** choose something unique, e.g. `homelab-config-backups-yourname`
3. **Region:** choose the region closest to you (e.g. `us-central1`)
4. **Storage class:** Standard
5. **Access control:** Uniform
6. Click **Create**

**Enable Object Versioning** (lets you restore previous versions of any file):
- Open your new bucket → **Protection** tab
- Under **Object versioning**, click **Enable**

---

### Step 4 — Create a Service Account

1. Go to **IAM & Admin → Service Accounts → Create Service Account**
2. **Name:** `config-backup-rclone`
3. **Description:** rclone backup service account for homelab configs
4. Click **Create and Continue**
5. Under **Grant this service account access to the project**, add the role:
   - **Storage Object Admin** (allows read/write to bucket objects)
6. Click **Continue** → **Done**

---

### Step 5 — Download the JSON Key

1. On the Service Accounts list, click `config-backup-rclone`
2. Go to the **Keys** tab
3. Click **Add Key → Create new key → JSON → Create**
4. A `.json` file downloads — rename it to `gcs-key.json`
5. Move it to `~/development/config-backup/gcs-key.json`

> This file is gitignored and must never be committed.

---

### Step 6 — Configure the .env File

Copy `.env.example` to `.env` in this directory:

```bash
cp .env.example .env
```

Edit `.env` and fill in your values:

```
RCLONE_CONFIG_REMOTE_TYPE=google cloud storage
RCLONE_CONFIG_REMOTE_PROJECT_NUMBER=homelab-123456   # your Project ID from Step 1
RCLONE_CONFIG_REMOTE_SERVICE_ACCOUNT_FILE=/secrets/gcs-key.json
BACKUP_BUCKET=homelab-config-backups-yourname        # your bucket name from Step 3
```

> `.env` is gitignored and must never be committed.

---

### Step 7 — One-Time: Migrate mosquitto into the data/ directory

Before deploying, move the mosquitto directory to sit alongside the other home-assistant sub-apps:

```bash
mv ~/development/home-assistant/mosquitto ~/development/home-assistant/data/mosquitto
```

Then update the two `hostPath` entries in `~/development/home-assistant/k8s/pvc.yaml` — change the path for both `mosquitto-data` and `mosquitto-log` PVs:

```
# Before:
path: /home/tostinat/development/home-assistant/mosquitto/data
path: /home/tostinat/development/home-assistant/mosquitto/log

# After:
path: /home/tostinat/development/home-assistant/data/mosquitto/data
path: /home/tostinat/development/home-assistant/data/mosquitto/log
```

Apply the updated PVCs and restart the mosquitto pod:

```bash
kubectl apply -f ~/development/home-assistant/k8s/pvc.yaml --context kind-kind
kubectl rollout restart deployment/mosquitto -n home-assistant --context kind-kind
```

---

### Step 8 — Deploy to the Cluster

From this directory (`~/development/config-backup/`):

```bash
# 1. Apply the namespace and CronJob manifests
just deploy

# 2. Create the Kubernetes secret from your .env and gcs-key.json
just secret
```

---

### Step 9 — Test the Backup

Trigger an immediate run (no need to wait for 3 AM):

```bash
just run-now
```

Follow the logs:

```bash
just logs
```

You should see rclone output like:
```
==> Starting config backup (Mon Apr  6 03:00:00 UTC 2026)
2026/04/06 03:00:01 INFO  : radarr.db: Copied (new)
2026/04/06 03:00:01 INFO  : config.xml: Copied (new)
...
==> Backup complete (Mon Apr  6 03:00:12 UTC 2026)
```

Verify the files landed in GCS:
- Open your bucket in the GCP console → you should see `radarr/`, `sonarr/`, `prowlarr/`, `qbittorrent/`, `home-assistant/`, `jellyfin/` folders

---

## Restoring from Backup

A `restore.sh` script is included for restoring configs from GCS back to the host.

**Prerequisites:**
- `rclone` installed locally (`sudo apt install rclone`)
- `gcs-key.json` present at `~/development/config-backup/gcs-key.json`
- `.env` present at `~/development/config-backup/.env`

**Usage:**

```bash
cd ~/development/config-backup

# Interactive — prompts to restore all apps or a single one
./restore.sh

# Restore everything
./restore.sh all

# Restore a single app
./restore.sh radarr
./restore.sh sonarr
./restore.sh prowlarr
./restore.sh qbittorrent
./restore.sh home-assistant/config
./restore.sh home-assistant/data
./restore.sh jellyfin
```

The script uses `rclone copy` so it will not delete any local files that aren't in GCS — it only adds/updates.

To restore a **previous version** of a specific file (requires object versioning to be enabled):
- Open the file in the GCP console → **Version history** tab → select the version → **Restore**

---

## Day-to-Day Operations

| Task | Command |
|---|---|
| Deploy / update manifests | `just deploy` |
| Update credentials | `just secret` |
| Trigger immediate backup | `just run-now` |
| View backup logs | `just logs` |
| Remove from cluster | `just teardown` |
