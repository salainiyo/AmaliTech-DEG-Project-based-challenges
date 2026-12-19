#!/bin/sh
set -eu

: "${PROMETHEUS_NAME:?PROMETHEUS_NAME is required}"
: "${PROMETHEUS_PORT:?PROMETHEUS_PORT is required}"

provisioning_dir="${GF_PATHS_PROVISIONING:-/etc/grafana/provisioning}"
datasource_dir="${provisioning_dir}/datasources"
dashboard_dir="${provisioning_dir}/dashboards"

mkdir -p \
  "$datasource_dir" \
  "$dashboard_dir" \
  "${provisioning_dir}/alerting" \
  "${provisioning_dir}/plugins" \
  "${provisioning_dir}/notifiers"

sed \
  -e "s|__PROMETHEUS_NAME__|${PROMETHEUS_NAME}|g" \
  -e "s|__PROMETHEUS_PORT__|${PROMETHEUS_PORT}|g" \
  /etc/grafana/templates/datasources/prometheus.yml.tmpl \
  > "${datasource_dir}/prometheus.yml"

cp /etc/grafana/templates/dashboards/dashboards.yml \
  "${dashboard_dir}/dashboards.yml"

exec /run.sh "$@"
