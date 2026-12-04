#!/usr/bin/env bash
STATE=$(cd "$(dirname "$0")" && pwd)
FM_HOME=$(dirname "$STATE")
export FM_HOME
exec "$FM_HOME/bin/fm-cf-access-preflight.sh" check
