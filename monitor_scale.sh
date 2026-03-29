#!/bin/bash

set -u

# ==============================
# CONFIGURATION
# ==============================
CPU_THRESHOLD=75
MEM_THRESHOLD=75
PRESSURE_TRIGGER=75

HIGH_SUSTAIN_REQUIRED=4
LOW_PRESSURE_THRESHOLD=40
LOW_SUSTAIN_REQUIRED=5

CHECK_INTERVAL=8
COOLDOWN_SECONDS=180
MIN_UPTIME_SECONDS=180

ZONE="asia-south1-a"
MACHINE_TYPE="e2-micro"
IMAGE_FAMILY="debian-12"
IMAGE_PROJECT="debian-cloud"
INSTANCE_PREFIX="burst-node"

LOCAL_ENDPOINT="http://localhost:8000"
ACTIVE_ENDPOINT_FILE="$HOME/active_endpoint"

LOG_FILE="$HOME/hybrid_burst.log"
ACTIVE_INSTANCE_FILE="$HOME/.active_burst_instance"

# ==============================
# HELPERS
# ==============================
log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

get_cpu_usage() {
  PREV_IDLE=$(awk '/^cpu / {print $5}' /proc/stat)
  PREV_TOTAL=$(awk '/^cpu / {sum=0; for(i=2;i<=NF;i++) sum+=$i; print sum}' /proc/stat)
  sleep 1
  CUR_IDLE=$(awk '/^cpu / {print $5}' /proc/stat)
  CUR_TOTAL=$(awk '/^cpu / {sum=0; for(i=2;i<=NF;i++) sum+=$i; print sum}' /proc/stat)

  DIFF_IDLE=$((CUR_IDLE - PREV_IDLE))
  DIFF_TOTAL=$((CUR_TOTAL - PREV_TOTAL))

  echo $((100 * (DIFF_TOTAL - DIFF_IDLE) / DIFF_TOTAL))
}

get_mem_usage() {
  TOTAL=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
  AVAIL=$(awk '/MemAvailable/ {print $2}' /proc/meminfo)
  USED=$((TOTAL - AVAIL))
  echo $((100 * USED / TOTAL))
}

get_pressure() {
  echo $(((6 * $1 + 4 * $2) / 10))
}

get_instance_ip() {
  gcloud compute instances describe "$1" \
    --zone="$ZONE" \
    --format='get(networkInterfaces[0].accessConfigs[0].natIP)'
}

set_cloud_endpoint() {
  echo "http://$1:8000" > "$ACTIVE_ENDPOINT_FILE"
  log "Redirected traffic to CLOUD → $1"
}

set_local_endpoint() {
  echo "$LOCAL_ENDPOINT" > "$ACTIVE_ENDPOINT_FILE"
  log "Fallback to LOCAL → $LOCAL_ENDPOINT"
}

local_app_ok() {
  curl -s --max-time 2 "$LOCAL_ENDPOINT" >/dev/null
}

# ==============================
# CLOUD OPERATIONS
# ==============================
launch_instance() {
  NAME="$1"

  log "Launching cloud instance: $NAME"

  gcloud compute instances create "$NAME" \
    --zone="$ZONE" \
    --machine-type="$MACHINE_TYPE" \
    --image-family="$IMAGE_FAMILY" \
    --image-project="$IMAGE_PROJECT" \
    --tags=http-server \
    --metadata-from-file startup-script="$HOME/cloud_startup.sh" \
    2>&1 | tee -a "$LOG_FILE"

  return ${PIPESTATUS[0]}
}

delete_instance() {
  NAME="$1"

  log "Deleting cloud instance: $NAME"

  gcloud compute instances delete "$NAME" \
    --zone="$ZONE" \
    --quiet \
    2>&1 | tee -a "$LOG_FILE"

  return ${PIPESTATUS[0]}
}

# ==============================
# INIT
# ==============================
echo "$LOCAL_ENDPOINT" > "$ACTIVE_ENDPOINT_FILE"
touch "$LOG_FILE"

log "Hybrid Burst Controller Started"

HIGH_COUNT=0
LOW_COUNT=0
LAST_LAUNCH=0

# ==============================
# MAIN LOOP
# ==============================
while true; do
  CPU=$(get_cpu_usage)
  MEM=$(get_mem_usage)
  PRESSURE=$(get_pressure "$CPU" "$MEM")

  log "CPU=$CPU% MEM=$MEM% PRESSURE=$PRESSURE"

  NOW=$(date +%s)

  # --------------------------
  # HIGH PRESSURE
  # --------------------------
  if [ "$CPU" -ge "$CPU_THRESHOLD" ] || \
     [ "$MEM" -ge "$MEM_THRESHOLD" ] || \
     [ "$PRESSURE" -ge "$PRESSURE_TRIGGER" ]; then

    HIGH_COUNT=$((HIGH_COUNT + 1))
    LOW_COUNT=0
    log "High pressure count: $HIGH_COUNT"

  else
    HIGH_COUNT=0
  fi

  # SCALE OUT
  if [ "$HIGH_COUNT" -ge "$HIGH_SUSTAIN_REQUIRED" ]; then

    if [ -f "$ACTIVE_INSTANCE_FILE" ]; then
      log "Instance already running. Skip."
    elif [ $((NOW - LAST_LAUNCH)) -lt "$COOLDOWN_SECONDS" ]; then
      log "Cooldown active. Skip."
    else
      NAME="${INSTANCE_PREFIX}-$(date +%H%M%S)"

      if launch_instance "$NAME"; then
        echo "$NAME" > "$ACTIVE_INSTANCE_FILE"
        LAST_LAUNCH=$NOW

        sleep 10

        IP=$(get_instance_ip "$NAME")
        [ -n "$IP" ] && set_cloud_endpoint "$IP"
      else
        log "Launch failed."
      fi
    fi

    HIGH_COUNT=0
  fi

  # --------------------------
  # LOW PRESSURE
  # --------------------------
  if [ -f "$ACTIVE_INSTANCE_FILE" ]; then

    if [ "$PRESSURE" -lt "$LOW_PRESSURE_THRESHOLD" ]; then
      LOW_COUNT=$((LOW_COUNT + 1))
      log "Low pressure count: $LOW_COUNT"
    else
      LOW_COUNT=0
    fi

    if [ "$LOW_COUNT" -ge "$LOW_SUSTAIN_REQUIRED" ]; then
      NAME=$(cat "$ACTIVE_INSTANCE_FILE")

      if delete_instance "$NAME"; then
        rm -f "$ACTIVE_INSTANCE_FILE"

        if local_app_ok; then
          set_local_endpoint
        fi
      fi

      LOW_COUNT=0
    fi
  fi

  sleep "$CHECK_INTERVAL"
done